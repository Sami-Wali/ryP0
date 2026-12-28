import CryptoKit
import Foundation
import ImageIO
import UIKit

// MARK: - App icon memory and disk caches

/// Immutable, display-ready artwork and its palette travel together. Computing
/// either in a row's image callback adds work to the scrolling main thread.
final class CachedAppIcon: @unchecked Sendable {
    let image: UIImage
    let theme: AppCardTheme?
    private let lock = NSLock()
    private var checkedAtStorage: Date?
    private static let freshnessInterval: TimeInterval = 24 * 60 * 60

    init(image: UIImage, theme: AppCardTheme?, checkedAt: Date? = nil) {
        self.image = image
        self.theme = theme
        self.checkedAtStorage = checkedAt
    }

    var isFresh: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let checkedAtStorage else { return false }
        return Date().timeIntervalSince(checkedAtStorage) < Self.freshnessInterval
    }

    func markChecked(at date: Date = Date()) {
        lock.lock()
        checkedAtStorage = date
        lock.unlock()
    }
}

// MARK: - Thread-safe memory cache

/// The only cross-executor state is NSCache's thread-safe storage of immutable
/// values. Keep its configuration and the underlying cache private.
private final class IconMemoryCache: @unchecked Sendable {
    private let storage = NSCache<NSString, CachedAppIcon>()

    init() {
        storage.countLimit = 200
        storage.totalCostLimit = 64 * 1024 * 1024
    }

    func icon(for url: String) -> CachedAppIcon? { storage.object(forKey: url as NSString) }
    func remember(_ icon: CachedAppIcon, for url: String) {
        let image = icon.image
        storage.setObject(icon, forKey: url as NSString,
                          cost: (image.cgImage?.bytesPerRow ?? 256 * 4) * (image.cgImage?.height ?? 256))
    }
    func removeAll() { storage.removeAllObjects() }
}

// MARK: - Disk-backed icon client

/// Decoding, palette extraction and disk access run on this actor, not in rows.
actor IconImageCache {
    static let shared = IconImageCache()

    private struct Metadata: Codable {
        var checkedAt: Date
        var etag: String?
        var lastModified: String?
    }

    // NSCache is thread-safe. The read-only fast path avoids an actor hop and
    // a placeholder frame whenever List recycles an already-loaded row.
    private nonisolated let icons = IconMemoryCache()
    private let metadataCache = NSCache<NSString, MetadataBox>()
    private var pending: [String: Task<CachedAppIcon?, Never>] = [:]
    private let refreshInterval: TimeInterval = 24 * 60 * 60
    private let directory: URL
    private let session: URLSession
    private let prepareTheme: @Sendable (UIImage) -> AppCardTheme?
    private var cacheRevision = 0

    private final class MetadataBox {
        let value: Metadata
        init(_ value: Metadata) { self.value = value }
    }

    // MARK: - Cache configuration

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CachedAppIcons", isDirectory: true), session: URLSession? = nil,
         prepareTheme: @escaping @Sendable (UIImage) -> AppCardTheme? = { AppCardTheme.fromIcon($0) }) {
        self.directory = directory
        self.prepareTheme = prepareTheme
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.httpMaximumConnectionsPerHost = 4
            configuration.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: configuration)
        }
        metadataCache.countLimit = 200
    }

    func clearCache() throws {
        cacheRevision += 1
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        icons.removeAll()
        metadataCache.removeAllObjects()
        try CacheFiles.removeIfPresent(at: directory)
    }

    // MARK: - Prepared icon lookup

    nonisolated func memoryIcon(for text: String) -> CachedAppIcon? {
        // Only validated absolute HTTPS URLs are stored. Most rows already
        // supply that exact key. Keep normalization for escaped URL variants.
        if let hit = icons.icon(for: text) { return hit }
        guard let url = CatalogClient.secureURL(text), url.absoluteString != text else { return nil }
        return icons.icon(for: url.absoluteString)
    }

    func cachedIcon(for text: String) -> CachedAppIcon? {
        guard !Task.isCancelled, let url = CatalogClient.secureURL(text) else { return nil }
        if let icon = icons.icon(for: url.absoluteString) { return icon }
        let key = cacheKey(for: url)
        guard let data = try? Data(contentsOf: imageURL(for: key), options: .mappedIfSafe),
              let image = downsample(data) else { return nil }
        let checkedAt = readMetadata(for: key)?.checkedAt
        return remember(image, for: url, checkedAt: checkedAt)
    }

    func cachedImage(for text: String) -> UIImage? { cachedIcon(for: text)?.image }
    func refreshedImage(for text: String) async -> UIImage? { await refreshedIcon(for: text)?.image }

    // MARK: - Conditional icon refresh

    func refreshedIcon(for text: String) async -> CachedAppIcon? {
        guard !Task.isCancelled else { return nil }
        let revision = cacheRevision
        if let fast = memoryIcon(for: text), fast.isFresh { return fast }
        guard let url = CatalogClient.secureURL(text) else { return nil }
        let key = cacheKey(for: url)
        let saved = cachedIcon(for: text)
        if let saved, saved.isFresh { return saved }
        let metadata = readMetadata(for: key)
        if let saved, let metadata,
           Date().timeIntervalSince(metadata.checkedAt) < refreshInterval {
            saved.markChecked(at: metadata.checkedAt)
            return saved
        }
        if let task = pending[key] {
            let result = await task.value
            guard revision == cacheRevision, !Task.isCancelled else { return nil }
            return result ?? saved
        }

        let task = Task<CachedAppIcon?, Never> { [self] in
            await download(url: url, key: key, metadata: metadata, saved: saved)
        }
        pending[key] = task
        let result = await task.value
        guard revision == cacheRevision else { return nil }
        pending[key] = nil
        guard !Task.isCancelled else { return nil }
        return result ?? saved
    }

    // MARK: - Artwork transport and preparation

    private func download(url: URL, key: String, metadata: Metadata?, saved: CachedAppIcon?) async -> CachedAppIcon? {
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if saved != nil, let etag = metadata?.etag {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            } else if saved != nil, let modified = metadata?.lastModified {
                request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
            }
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled else { return nil }
            guard let http = response as? HTTPURLResponse,
                  http.url?.scheme?.lowercased() == "https" else { return saved }
            if http.statusCode == 304, let saved {
                let now = Date()
                writeMetadata(Metadata(checkedAt: now, etag: metadata?.etag,
                                       lastModified: metadata?.lastModified), for: key)
                saved.markChecked(at: now)
                return saved
            }
            guard (200..<300).contains(http.statusCode),
                  !data.isEmpty, data.count <= 5 * 1024 * 1024,
                  let image = downsample(data), let png = image.pngData() else { return saved }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: imageURL(for: key), options: .atomic)
            let now = Date()
            writeMetadata(Metadata(checkedAt: now,
                                   etag: http.value(forHTTPHeaderField: "ETag"),
                                   lastModified: http.value(forHTTPHeaderField: "Last-Modified")), for: key)
            return remember(image, for: url, checkedAt: now)
        } catch { return saved }
    }

    private func downsample(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }

    private func remember(_ image: UIImage, for url: URL, checkedAt: Date? = nil) -> CachedAppIcon {
        let icon = CachedAppIcon(image: image, theme: prepareTheme(image), checkedAt: checkedAt)
        icons.remember(icon, for: url.absoluteString)
        return icon
    }

    // MARK: - Disk-cache metadata

    private func cacheKey(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private func imageURL(for key: String) -> URL { directory.appendingPathComponent("\(key).png") }
    private func metadataURL(for key: String) -> URL { directory.appendingPathComponent("\(key).json") }

    private func readMetadata(for key: String) -> Metadata? {
        if let cached = metadataCache.object(forKey: key as NSString) { return cached.value }
        guard let data = try? Data(contentsOf: metadataURL(for: key)),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: data) else { return nil }
        metadataCache.setObject(MetadataBox(metadata), forKey: key as NSString)
        return metadata
    }

    private func writeMetadata(_ metadata: Metadata, for key: String) {
        metadataCache.setObject(MetadataBox(metadata), forKey: key as NSString)
        guard let data = try? JSONEncoder().encode(metadata) else { return }
        try? data.write(to: metadataURL(for: key), options: .atomic)
    }
}
