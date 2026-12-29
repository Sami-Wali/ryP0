import CryptoKit
import Foundation

// MARK: - GitHub project descriptions

struct GitHubAppDescription: Codable, Equatable, Sendable {
    let description: String
    let subtitle: String
}

/// A source's own description is authoritative, even when it is short. Only
/// missing copy and import placeholders need a GitHub lookup. The request key
/// also prevents a late response from a different source or variant appearing.
struct AppDetailCopy: Equatable, Sendable {
    let id: CatalogAppID
    let name: String
    let project: URL?
    let rawDescription: String?
    let rawSubtitle: String?
    let revision: Int
    let description: String?
    let subtitle: String?
    let needsLookup: Bool

    init(app: RepositoryApp, source: RepositorySource, revision: Int, discoveryEnabled: Bool) {
        id = CatalogAppID(sourceID: source.id, sourceURL: source.url, appID: app.id)
        name = app.name
        project = GitHubReleaseClient.projectURL(for: app)
        rawDescription = app.localizedDescription
        rawSubtitle = app.subtitle
        self.revision = revision
        description = GitHubDescriptionParser.catalogCopy(rawDescription, name: app.name)
        subtitle = GitHubDescriptionParser.catalogCopy(rawSubtitle, name: app.name)
        needsLookup = discoveryEnabled && project != nil && description == nil
    }

    struct Response: Sendable {
        let request: AppDetailCopy
        let summary: GitHubAppDescription?
    }

    enum About: Equatable {
        case loading, unavailable, text(String)
    }

    func about(_ response: Response?) -> About? {
        if let description { return .text(description) }
        guard needsLookup else { return subtitle.map(About.text) }
        guard let response, response.request == self else { return .loading }
        if let text = response.summary?.description ?? subtitle { return .text(text) }
        return .unavailable
    }
}

// MARK: - Cached GitHub description client

/// Read-only public metadata. Generated text is extracted from the project's
/// own introduction and features; no credentials or external AI service are used.
actor AppDescriptionClient {
    static let shared = AppDescriptionClient()

    private struct Listing: Codable {
        let summary: GitHubAppDescription?
        let checkedAt: Date
    }

    private struct RepositoryAbout: Decodable {
        let description: String?
    }

    private let session: URLSession
    private let screenshotClient: AppScreenshotClient
    private let directory: URL
    private var listings: [String: Listing] = [:]
    private var pending: [String: Task<GitHubAppDescription?, Never>] = [:]
    private var retryAfter: [String: Date] = [:]
    private var limitedUntil = Date.distantPast
    private var revision = 0
    private let lifetime: TimeInterval = 24 * 60 * 60

    // MARK: - Client configuration

    init(session: URLSession? = nil, screenshotClient: AppScreenshotClient = .shared,
         directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppDescriptions", isDirectory: true)) {
        self.screenshotClient = screenshotClient
        self.directory = directory
        if let session { self.session = session }
        else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpMaximumConnectionsPerHost = 2
            configuration.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: configuration)
        }
    }

    func clearCache() throws {
        revision += 1
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        listings.removeAll()
        retryAfter.removeAll()
        try CacheFiles.removeIfPresent(at: directory)
    }

    // MARK: - Description discovery

    func description(for app: RepositoryApp, force: Bool = false) async -> GitHubAppDescription? {
        guard GitHubDescriptionParser.shouldImprove(description: app.localizedDescription,
                                                     subtitle: app.subtitle, name: app.name),
              let project = GitHubReleaseClient.projectURL(for: app) else { return nil }
        // Include the source's text, not merely its bundle ID. Two variants can
        // share a project or bundle while deliberately carrying different copy.
        let key = [project.absoluteString.lowercased(), app.id, app.name,
                   app.localizedDescription ?? "", app.subtitle ?? ""].joined(separator: "\n")
        let saved = listings[key] ?? readListing(key)
        if !force, let saved,
           Date().timeIntervalSince(saved.checkedAt) < (saved.summary == nil ? 5 * 60 : lifetime) {
            return saved.summary
        }
        if !force, let retry = retryAfter[key], retry > Date() { return saved?.summary }
        let generation = revision
        if let task = pending[key] {
            let summary = await task.value
            return generation == revision && !Task.isCancelled ? summary : nil
        }
        let task = Task {
            await self.discover(project: project, app: app, key: key, saved: saved,
                                generation: generation, force: force)
        }
        pending[key] = task
        let summary = await task.value
        guard generation == revision else { return nil }
        pending[key] = nil
        return Task.isCancelled ? nil : summary
    }

    private func discover(project: URL, app: RepositoryApp, key: String, saved: Listing?,
                          generation: Int, force: Bool) async -> GitHubAppDescription? {
        // The screenshot client shares its bounded README response with artwork
        // discovery so opening one details screen doesn't fetch the README twice.
        async let aboutResult = try? repositoryAbout(project)
        async let readmeResult = try? screenshotClient.readmeHTML(project: project, force: force)
        let (about, html) = await (aboutResult, readmeResult)
        guard generation == revision, !Task.isCancelled else { return nil }
        guard about != nil || html != nil else {
            retryAfter[key] = Date().addingTimeInterval(5 * 60)
            return saved?.summary
        }
        let summary = GitHubDescriptionParser.summary(about: about?.description,
                                                      readmeHTML: html ?? "", name: app.name,
                                                      existingDescription: GitHubDescriptionParser.sourceText(
                                                        description: app.localizedDescription, subtitle: app.subtitle))
        // An unavailable README must not replace a richer saved explanation with
        // a short About tagline during a transient network error.
        if html == nil, let old = saved?.summary,
           (summary?.description.count ?? 0) < old.description.count {
            retryAfter[key] = Date().addingTimeInterval(5 * 60)
            return old
        }
        let listing = Listing(summary: summary, checkedAt: Date())
        listings[key] = listing
        retryAfter[key] = nil
        if let data = try? JSONEncoder().encode(listing) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file(key), options: .atomic)
        }
        return summary
    }

    // MARK: - Repository API and local cache

    private func repositoryAbout(_ project: URL) async throws -> RepositoryAbout {
        guard limitedUntil <= Date() else { throw URLError(.resourceUnavailable) }
        let endpoint = URL(string: "https://api.github.com/repos\(project.path)")!
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ryP0", forHTTPHeaderField: "User-Agent")
        let maximum = 128 * 1024
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse,
              CatalogClient.secureURL(response.url?.absoluteString) != nil,
              response.expectedContentLength <= maximum else { throw URLError(.badServerResponse) }
        if [403, 429].contains(response.statusCode) {
            limitedUntil = Date().addingTimeInterval(30 * 60)
        }
        guard response.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximum else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try JSONDecoder().decode(RepositoryAbout.self, from: data)
    }

    private func file(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest + ".json")
    }

    private func readListing(_ key: String) -> Listing? {
        let url = file(key)
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size <= 16 * 1024, let data = try? Data(contentsOf: url),
              let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return nil }
        listings[key] = listing
        return listing
    }
}

// MARK: - README summary parsing

/// A deliberately extractive parser: keep facts the project actually publishes,
/// not its badges, installation instructions or contributor boilerplate.
enum GitHubDescriptionParser {
    private enum Section { case introduction, features, ignored }
    private static let ignoredHeadings = [
        "install", "download", "build", "compil", "contribut", "sponsor", "donat", "license", "licence",
        "credit", "acknowledg", "requirement", "dependenc", "setup", "set up", "getting started",
        "release", "changelog", "change log", "what's new", "roadmap", "todo", "to do", "faq",
        "troubleshoot", "known issue", "support", "contact", "community", "discord", "screenshot",
        "preview", "demo", "usage", "how to", "disclaimer", "warning", "important", "note"
    ]
    private static let noisePhrases = [
        "click here", "download here", "download the latest", "latest release", "join our", "join the discord",
        "buy me a coffee", "support this project", "support the project", "star this", "give us a star",
        "pull request", "git clone", "xcodebuild", "npm install", "brew install", "pod install",
        "work in progress", "coming soon", "under development", "all rights reserved",
        "licensed under", "copyright", "read the wiki", "see the wiki", "check out the wiki",
        "app requested", "submitted by", "imported from", "request from", "uploaded ipa", "direct ipa link",
        "github project request", "github source request", "ipa link request", "app request:"
    ]

    static func catalogCopy(_ value: String?, name: String) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.caseInsensitiveCompare(name) != .orderedSame else { return nil }
        let intro = String(text.prefix(512))
        guard !containsNoise(intro), !isGenericRepository(intro), !isReleaseNote(intro) else { return nil }
        return text
    }

    static func shouldImprove(description: String?, subtitle: String?, name: String) -> Bool {
        let raw = sourceText(description: description, subtitle: subtitle) ?? ""
        let clean = text(raw)
        if clean.isEmpty || normalized(clean) == normalized(name) { return true }
        if raw.contains("<") || raw.contains("![") || raw.contains("](") || raw.contains("```") { return true }
        if clean.count > 3_000 || containsNoise(clean) || isReleaseNote(clean) || isGenericRepository(clean) { return true }
        if matches("(?im)^\\s*(?:#{1,6}\\s|[-*]\\s|https?://|v?\\d+\\.\\d+)", raw).count >= 2 { return true }
        // Short About-style text can remain the introduction while the README
        // supplies the missing explanation. Longer curated source copy wins.
        return clean.count < 180
    }

    static func sourceText(description: String?, subtitle: String?) -> String? {
        for value in [description, subtitle] {
            if let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: - Description assembly

    static func summary(about: String?, readmeHTML: String, name: String,
                        existingDescription: String? = nil) -> GitHubAppDescription? {
        let content = GitHubScreenshotParser.readmeArticle(in: readmeHTML) ?? readmeHTML
        var html = String(content.prefix(1_048_576))
        for pattern in ["<!--[\\s\\S]*?-->", "<(?:script|style|pre|table|svg)\\b[^>]*>[\\s\\S]*?</(?:script|style|pre|table|svg)\\s*>"] {
            html = replacing(pattern, in: html, with: " ")
        }
        var section = Section.introduction
        var ignoredLevel: Int?
        var introductions: [String] = []
        var features: [String] = []
        var caveats: [String] = []
        for block in matches("<h[1-6]\\b[^>]*>[\\s\\S]*?</h[1-6]\\s*>|<(?:p|li)\\b[^>]*>[\\s\\S]*?</(?:p|li)\\s*>", html) {
            if block.lowercased().hasPrefix("<h") {
                let level = Int(String(block.dropFirst(2).prefix(1))) ?? 6
                let heading = text(block).lowercased()
                if let ignoredLevel, level > ignoredLevel { continue }
                ignoredLevel = nil
                if ignoredHeadings.contains(where: heading.contains) {
                    section = .ignored
                    ignoredLevel = level
                } else if ["feature", "capabilit", "functionality", "what it does", "highlights"].contains(where: heading.contains) {
                    section = .features
                } else if level == 1 || ["about", "overview", "introduction", "description", "what is"].contains(where: heading.contains) {
                    section = .introduction
                } else {
                    section = .ignored
                }
                continue
            }
            let value = text(block)
            // Product limitations are not contributor boilerplate. Keep facts
            // such as needing your own game files or JIT even under Warning /
            // Requirements, without importing a compiler setup checklist.
            if essentialCaveat(value), caveats.count < 2 {
                appendUnique(value, to: &caveats)
            }
            guard section != .ignored else { continue }
            guard useful(value, name: name) else { continue }
            if section == .features || block.lowercased().hasPrefix("<li") {
                if features.count < 8 { features.append(value) }
            } else if introductions.count < 6 {
                introductions.append(value)
            }
        }

        let aboutText = text(about ?? "")
        let existing = text(existingDescription ?? "")
        let readmeIntro = introductions.first
        var intro: [String] = []
        // Preserve source-authored fork/variant context. If source text merely
        // repeats GitHub About, prefer the README's fuller purpose statement.
        let sourceHasMarkup = ["<", "![", "](", "```"].contains { (existingDescription ?? "").contains($0) }
        if !sourceHasMarkup, useful(existing, name: name), normalized(existing) != normalized(aboutText) {
            appendUnique(existing, to: &intro)
        }
        if let readmeIntro { appendUnique(readmeIntro, to: &intro) }
        if intro.isEmpty, useful(aboutText, name: name) { appendUnique(aboutText, to: &intro) }
        if intro.isEmpty, useful(existing, name: name) { appendUnique(existing, to: &intro) }
        guard !intro.isEmpty else { return nil }

        // Keep two compact paragraphs. More feature bullets are not necessarily
        // a better explanation, especially on a phone-sized About card.
        var details: [String] = []
        for candidate in caveats + introductions.dropFirst() + features {
            guard details.count < 3,
                  !intro.contains(where: { overlaps($0, candidate) }) else { continue }
            appendUnique(candidate, to: &details)
        }
        let first = bounded(intro.map(sentence).joined(separator: " "), maximum: 500)
        let remaining = max(0, 850 - first.count - 2)
        let second = bounded(details.map(sentence).joined(separator: " "), maximum: remaining)
        let result = second.isEmpty ? first : first + "\n\n" + second
        return GitHubAppDescription(description: result, subtitle: bounded(intro.first ?? first, maximum: 140))
    }

    static func text(_ raw: String) -> String {
        var value = String(raw.prefix(32_768))
        value = replacing("<img\\b[^>]*>", in: value, with: " ")
        value = replacing("!\\[[^\\]]*\\]\\([^)]*\\)", in: value, with: " ")
        value = replacing("\\[([^\\]]+)\\]\\([^)]*\\)", in: value, with: "$1")
        value = replacing("<[^>]*>", in: value, with: " ")
        value = replacing("https?://\\S+", in: value, with: " ")
        let entities = ["&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'",
                        "&lt;": "<", "&gt;": ">", "&ndash;": "–", "&mdash;": "—", "&hellip;": "…"]
        for (entity, replacement) in entities { value = value.replacingOccurrences(of: entity, with: replacement) }
        for entity in matches("&#(?:[xX][0-9a-fA-F]+|[0-9]+);", value) {
            let code = String(entity.dropFirst(2).dropLast())
            let number = code.lowercased().hasPrefix("x") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
            if let number, let scalar = UnicodeScalar(number) {
                value = value.replacingOccurrences(of: entity, with: String(scalar))
            }
        }
        value = replacing("[*_`~]", in: value, with: "")
        value = replacing("\\s+", in: value, with: " ")
        return value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#|•-")))
    }

    // MARK: - Content relevance and noise filtering

    private static func useful(_ value: String, name: String) -> Bool {
        guard value.count >= 28, value.split(separator: " ").count >= 4,
              normalized(value) != normalized(name), !containsNoise(value),
              !isReleaseNote(value), !isGenericRepository(value),
              matches("[A-Za-z0-9+/]{40,}", value).isEmpty else { return false }
        let lower = value.lowercased()
        if ["badge", "build status", "test status", "license:", "version:", "platform:"].contains(where: lower.contains) { return false }
        return true
    }

    private static func isGenericRepository(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.contains("repository") &&
            (lower.hasPrefix("official ") || value.split(separator: " ").count < 8)
    }

    private static func isReleaseNote(_ value: String) -> Bool {
        !matches("^(?:what['’]s new|changelog|change log|release notes?|bug fixes?|fixed\\b|updated\\b|removed\\b|added\\b|improved\\b|v?\\d+\\.\\d+(?:\\.\\d+)?\\s*[:–-])", value).isEmpty
    }

    private static func essentialCaveat(_ value: String) -> Bool {
        guard value.count >= 25, value.count <= 400 else { return false }
        let lower = value.lowercased()
        guard !["compil", "xcode", "build this", "build the", "cmake", "dependency"].contains(where: lower.contains) else { return false }
        if ["does not include games", "not include any games", "your own game", "own rom", "own bios",
            "requires jit", "require jit", "jit is required", "not a standalone", "is experimental"].contains(where: lower.contains) { return true }
        if ["requires ", "require ", "needs ", "you need ", "only works ", "not supported ", "incompatible ", "does not work "].contains(where: lower.contains) {
            return ["ios", "jit", "game", "rom", "bios", "account", "subscription", "server", "jailbreak",
                    "trollstore", "hardware", "internet", "network"].contains(where: lower.contains)
        }
        return false
    }

    private static func containsNoise(_ value: String) -> Bool {
        let lower = value.lowercased()
        return noisePhrases.contains(where: lower.contains)
    }

    private static func sentence(_ value: String) -> String {
        guard let last = value.last, !".!?。！？:;".contains(last) else { return value }
        return value + "."
    }

    private static func appendUnique(_ value: String, to values: inout [String]) {
        if !values.contains(where: { overlaps($0, value) }) { values.append(value) }
    }

    private static func overlaps(_ first: String, _ second: String) -> Bool {
        let a = normalized(first), b = normalized(second)
        if a.contains(b) || b.contains(a) { return true }
        let one = Set(a.split(separator: " ")), two = Set(b.split(separator: " "))
        return !one.isEmpty && !two.isEmpty && Double(one.intersection(two).count) / Double(min(one.count, two.count)) > 0.8
    }

    private static func normalized(_ value: String) -> String {
        replacing("[^\\p{L}\\p{N}]+", in: value.lowercased(), with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func bounded(_ value: String, maximum: Int) -> String {
        guard maximum >= 28 else { return "" }
        guard value.count > maximum else { return value }
        let prefix = String(value.prefix(maximum - 1))
        // Prefer a finished sentence, otherwise a whole word and an ellipsis.
        if let end = prefix.range(of: "[.!?](?=\\s|$)", options: .regularExpression, range: nil, locale: nil),
           prefix.distance(from: prefix.startIndex, to: end.upperBound) >= maximum / 2 {
            return String(prefix[..<end.upperBound])
        }
        if let space = prefix.lastIndex(of: " ") { return String(prefix[..<space]) + "…" }
        return prefix + "…"
    }

    // MARK: - HTML text helpers

    private static func replacing(_ pattern: String, in value: String, with replacement: String) -> String {
        value.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
    }

    private static func matches(_ pattern: String, _ value: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(value.startIndex..., in: value)
        return expression.matches(in: value, range: range).compactMap {
            Range($0.range, in: value).map { String(value[$0]) }
        }
    }
}
