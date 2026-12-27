import Foundation

// MARK: - Owned cache cleanup

// Only pass the specific cache file/directory owned by a cache client, never an app root.
enum CacheFiles {
    static func removeIfPresent(at url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch CocoaError.fileNoSuchFile { }
    }
}

struct CacheClearingError: LocalizedError {
    let failures: [String]
    var errorDescription: String? {
        String(localized: "Some cached files could not be cleared. Try again.\n") + failures.joined(separator: "\n")
    }
}

extension Notification.Name {
    static let ryp0CacheCleared = Notification.Name("ryp0.cache-cleared")
}
