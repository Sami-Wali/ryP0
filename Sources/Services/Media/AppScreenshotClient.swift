import CryptoKit
import Foundation
import ImageIO
import UIKit

// MARK: - Screenshot artwork loading

final class CachedAppScreenshot: @unchecked Sendable {
    let image: UIImage
    init(_ image: UIImage) { self.image = image }
}

// MARK: - Cached screenshot client

/// Public, read-only discovery. No admin credentials are sent to artwork hosts.
actor AppScreenshotClient {
    static let shared = AppScreenshotClient()
    private struct Listing: Codable {
        let images: [AppScreenshot]
        let checkedAt: Date
    }
    private struct ReadmeDocument {
        let html: String
        let checkedAt: Date
    }
    private let directory: URL
    private let session: URLSession
    private let memory = NSCache<NSString, CachedAppScreenshot>()
    private var listings: [String: Listing] = [:]
    private var pendingLists: [String: Task<[AppScreenshot], Never>] = [:]
    private var pendingImages: [String: Task<CachedAppScreenshot?, Never>] = [:]
    private var readmeDocuments: [String: ReadmeDocument] = [:]
    private var pendingReadmes: [String: Task<String, Error>] = [:]
    private var retryAfter: [String: Date] = [:]
    private var limitedUntil = Date.distantPast
    private var revision = 0
    private let lifetime: TimeInterval = 24 * 60 * 60

    init(session: URLSession? = nil,
         directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppScreenshots", isDirectory: true)) {
        self.directory = directory
        if let session { self.session = session }
        else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpMaximumConnectionsPerHost = 3
            configuration.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: configuration)
        }
        memory.countLimit = 40
        memory.totalCostLimit = 64 * 1024 * 1024
    }

    func clearCache() throws {
        revision += 1
        pendingLists.values.forEach { $0.cancel() }
        pendingImages.values.forEach { $0.cancel() }
        pendingReadmes.values.forEach { $0.cancel() }
        pendingLists.removeAll(); pendingImages.removeAll()
        readmeDocuments.removeAll(); pendingReadmes.removeAll()
        listings.removeAll(); retryAfter.removeAll(); memory.removeAllObjects()
        try CacheFiles.removeIfPresent(at: directory)
    }

    // MARK: - Source and discovered screenshots

    func screenshots(for app: RepositoryApp, isPad: Bool, force: Bool = false) async -> [AppScreenshot] {
        let declared = app.sourceScreenshots(isPad: isPad)
        if !declared.isEmpty { return declared }
        guard let project = GitHubReleaseClient.projectURL(for: app) else { return [] }
        let key = project.absoluteString.lowercased()
        let saved = listings[key] ?? readListing(key)
        if !force, let saved,
           Date().timeIntervalSince(saved.checkedAt) < (saved.images.isEmpty ? 5 * 60 : lifetime) { return saved.images }
        if !force, let retry = retryAfter[key], retry > Date() { return saved?.images ?? [] }
        let generation = revision
        if let task = pendingLists[key] {
            let images = await task.value
            return generation == revision && !Task.isCancelled ? images : []
        }
        let task = Task { await self.discover(project: project, key: key, saved: saved, generation: generation, force: force) }
        pendingLists[key] = task
        let images = await task.value
        guard generation == revision else { return [] }
        pendingLists[key] = nil
        return Task.isCancelled ? [] : images
    }

    // MARK: - Artwork loading

    func image(for screenshot: AppScreenshot) async -> CachedAppScreenshot? {
        guard let url = AppScreenshot.secureImageURL(screenshot.imageURL) else { return nil }
        let key = url.absoluteString
        if let image = memory.object(forKey: key as NSString) { return image }
        let generation = revision
        if let task = pendingImages[key] {
            let image = await task.value
            return generation == revision && !Task.isCancelled ? image : nil
        }
        let task = Task { await self.loadImage(url, generation: generation) }
        pendingImages[key] = task
        let image = await task.value
        guard generation == revision else { return nil }
        pendingImages[key] = nil
        return Task.isCancelled ? nil : image
    }

    private func discover(project: URL, key: String, saved: Listing?, generation: Int, force: Bool) async -> [AppScreenshot] {
        do {
            let html = try await readmeHTML(project: project, force: force)
            let images = GitHubScreenshotParser.images(in: html, project: project)
            guard generation == revision, !Task.isCancelled else { return [] }
            let listing = Listing(images: images, checkedAt: Date())
            listings[key] = listing
            retryAfter[key] = nil
            if let encoded = try? JSONEncoder().encode(listing) { save(encoded, to: file(key, suffix: ".json")) }
            return images
        } catch {
            guard generation == revision, !Task.isCancelled else { return [] }
            retryAfter[key] = Date().addingTimeInterval(5 * 60)
            return saved?.images ?? []
        }
    }

    // MARK: - README discovery

    /// Share the same bounded, anonymous README read between artwork and app descriptions.
    /// A small memory-only cache avoids retaining entire repository documents on disk.
    func readmeHTML(project: URL, force: Bool = false) async throws -> String {
        let parts = project.pathComponents.filter { $0 != "/" }
        guard CatalogClient.secureURL(project.absoluteString) != nil,
              project.host?.lowercased() == "github.com", project.port == nil,
              project.query == nil, project.fragment == nil, parts.count == 2,
              parts.allSatisfy({ $0.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$", options: .regularExpression) != nil })
        else { throw URLError(.badURL) }
        let key = project.absoluteString.lowercased()
        let generation = revision
        if !force, let document = readmeDocuments[key],
           Date().timeIntervalSince(document.checkedAt) < 60 { return document.html }
        if let task = pendingReadmes[key] {
            let html = try await task.value
            guard generation == revision, !Task.isCancelled else { throw CancellationError() }
            return html
        }
        let task = Task { try await self.fetchReadmeHTML(project: project) }
        pendingReadmes[key] = task
        do {
            let html = try await task.value
            guard generation == revision, !Task.isCancelled else { throw CancellationError() }
            pendingReadmes[key] = nil
            if readmeDocuments.count >= 6,
               let oldest = readmeDocuments.min(by: { $0.value.checkedAt < $1.value.checkedAt })?.key {
                readmeDocuments[oldest] = nil
            }
            readmeDocuments[key] = ReadmeDocument(html: html, checkedAt: Date())
            return html
        } catch {
            if generation == revision { pendingReadmes[key] = nil }
            throw error
        }
    }

    private func fetchReadmeHTML(project: URL) async throws -> String {
        if limitedUntil <= Date() {
            do {
                let endpoint = URL(string: "https://api.github.com/repos\(project.path)/readme")!
                var request = URLRequest(url: endpoint)
                request.setValue("application/vnd.github.html+json", forHTTPHeaderField: "Accept")
                request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
                let (data, response) = try await boundedData(request, maximum: 1024 * 1024)
                if response.statusCode == 200 { return String(decoding: data, as: UTF8.self) }
                if response.statusCode == 404 { return "" }
                if [403, 429].contains(response.statusCode) {
                    limitedUntil = Date().addingTimeInterval(30 * 60)
                }
            } catch {
                try Task.checkCancellation()
            }
        }
        // Public README pages remain accessible when the anonymous API is limited.
        // Parse only their rendered README, never scripts or unrelated page images.
        try Task.checkCancellation()
        var request = URLRequest(url: project)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let (data, response) = try await boundedData(request, maximum: 2 * 1024 * 1024)
        let html = String(decoding: data, as: UTF8.self)
        guard response.statusCode == 200, GitHubScreenshotParser.readmeArticle(in: html) != nil else {
            throw URLError(.badServerResponse)
        }
        return html
    }

    private func loadImage(_ url: URL, generation: Int) async -> CachedAppScreenshot? {
        let target = file(url.absoluteString, suffix: ".image")
        let saved = readImage(target)
        let modified = (try? target.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let saved, let modified, Date().timeIntervalSince(modified) < lifetime {
            return remember(saved, key: url.absoluteString)
        }
        do {
            let (data, response) = try await boundedData(URLRequest(url: url), maximum: 12 * 1024 * 1024)
            guard generation == revision, !Task.isCancelled else { return nil }
            guard response.statusCode == 200, let image = Self.decodeImage(data) else {
                return saved.map { remember($0, key: url.absoluteString) }
            }
            save(data, to: target)
            return remember(image, key: url.absoluteString)
        } catch {
            guard generation == revision, !Task.isCancelled else { return nil }
            return saved.map { remember($0, key: url.absoluteString) }
        }
    }

    // MARK: - Bounded image transport

    private func boundedData(_ input: URLRequest, maximum: Int) async throws -> (Data, HTTPURLResponse) {
        var request = input
        request.timeoutInterval = 20
        request.setValue("ryP0", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse,
              CatalogClient.secureURL(http.url?.absoluteString) != nil,
              response.expectedContentLength <= maximum else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximum else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        return (data, http)
    }

    private static func decodeImage(_ data: Data) -> CachedAppScreenshot? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width >= 80, height >= 80, width * height <= 80_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else { return nil }
        return CachedAppScreenshot(UIImage(cgImage: image))
    }

    private func remember(_ image: CachedAppScreenshot, key: String) -> CachedAppScreenshot {
        let cgImage = image.image.cgImage
        memory.setObject(image, forKey: key as NSString, cost: (cgImage?.bytesPerRow ?? 0) * (cgImage?.height ?? 0))
        return image
    }

    // MARK: - Disk cache

    private func file(_ key: String, suffix: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest + suffix)
    }

    private func readListing(_ key: String) -> Listing? {
        let target = file(key, suffix: ".json")
        guard let size = (try? target.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 1024 * 1024,
              let data = try? Data(contentsOf: target),
              let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return nil }
        listings[key] = listing
        return listing
    }

    private func readImage(_ url: URL) -> CachedAppScreenshot? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 12 * 1024 * 1024,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return Self.decodeImage(data)
    }

    private func save(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - README screenshot parsing

/// GitHub renders Markdown and HTML images for us; never execute the README.
/// Only explicit screenshot/preview artwork is considered, not arbitrary repo assets.
enum GitHubScreenshotParser {
    static func readmeArticle(in html: String) -> String? {
        matches("<article\\b[^>]*>[\\s\\S]*?</article\\s*>", in: html).first { article in
            guard let tag = matches("<article\\b[^>]*>", in: article).first else { return false }
            return (attributes(tag)["class"] ?? "").split(separator: " ").contains("markdown-body")
        }
    }

    static func images(in html: String, project: URL) -> [AppScreenshot] {
        let html = html.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        let pathTag = matches("<div\\b[^>]*\\bdata-path=[^>]*>", in: html).first ?? ""
        let readmePath = attributes(pathTag)["data-path"] ?? "README.md"
        let root = URL(string: "https://raw.githubusercontent.com\(project.path)/HEAD/")!
        let readme = URL(string: readmePath, relativeTo: root)?.absoluteURL ?? root.appendingPathComponent("README.md")
        let base = readme.deletingLastPathComponent().appendingPathComponent("")
        var screenshotHeading: Int?
        var images: [AppScreenshot] = []
        for tag in matches("<h[1-6]\\b[^>]*>[\\s\\S]*?</h[1-6]\\s*>|<img\\b[^>]*>", in: readmeArticle(in: html) ?? html) {
            if tag.lowercased().hasPrefix("<h") {
                let level = Int(String(tag.dropFirst(2).prefix(1))) ?? 6
                let title = tag.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                if isScreenshot(title) { screenshotHeading = level }
                else if let active = screenshotHeading, level <= active { screenshotHeading = nil }
                continue
            }
            let fields = attributes(tag)
            let raw = fields["data-canonical-src"] ?? fields["src"] ?? ""
            let description = (raw + " " + (fields["alt"] ?? "")).lowercased()
            guard !["badge", "shields.io", "logo", "icon", "avatar", "sponsor", "banner", ".svg"]
                .contains(where: { description.contains($0) }),
                  screenshotHeading != nil || isScreenshot(description) else { continue }
            let url: URL?
            if raw.hasPrefix("/"), !raw.hasPrefix("//") {
                // GitHub file links are site-relative; other paths are repo-relative.
                url = raw.hasPrefix(project.path + "/")
                    ? URL(string: "https://github.com" + raw)
                    : URL(string: String(raw.dropFirst()), relativeTo: root)?.absoluteURL
            } else { url = URL(string: raw, relativeTo: base)?.absoluteURL }
            if let url, let image = AppScreenshot(imageURL: url.absoluteString) { images.append(image) }
        }
        return AppScreenshot.unique(images)
    }

    private static func isScreenshot(_ text: String) -> Bool {
        ["screenshot", "screen shot", "screen-shot", "screen_shot", "preview", "gallery", "截图", "لقطات"]
            .contains { text.localizedCaseInsensitiveContains($0) }
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static func attributes(_ tag: String) -> [String: String] {
        let pattern = #"([a-z][a-z0-9_-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [:] }
        var fields: [String: String] = [:]
        for match in expression.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let key = Range(match.range(at: 1), in: tag),
                  let value = Range(match.range(at: match.range(at: 2).location == NSNotFound ? 3 : 2), in: tag) else { continue }
            fields[String(tag[key]).lowercased()] = String(tag[value])
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
        }
        return fields
    }
}
