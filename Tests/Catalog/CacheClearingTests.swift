import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Cache Clearing Tests

final class CacheClearingTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func workspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ryp0-cache-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Test cases

    func testClearingCatalogCacheKeepsUnrelatedFilesAndIsRepeatable() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("CatalogCache")
        let preserved = root.appendingPathComponent("keep.ipa")
        try Data("IPA sentinel".utf8).write(to: preserved)
        let source = RepositorySource.builtIn
        let client = CatalogClient(cacheDirectory: directory)
        let data = Data("{\"name\":\"Test\",\"identifier\":\"test\",\"apps\":[]}".utf8)
        try await client.storeCommittedCatalog(data, for: source)
        let before = await client.cachedCatalog(for: source)
        XCTAssertNotNil(before)
        try await client.clearCache()
        let after = await client.cachedCatalog(for: source)
        XCTAssertNil(after)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertEqual(try Data(contentsOf: preserved), Data("IPA sentinel".utf8))
        try await client.clearCache()
    }

    func testClearingImageCacheRemovesDiskAndMemoryCopies() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("CachedAppIcons")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = "https://example.com/icon.png"
        let data = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { _ in
            UIColor.red.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        try data.write(to: directory.appendingPathComponent("\(digest(url)).png"))
        let cache = IconImageCache(directory: directory)
        let before = await cache.cachedImage(for: url)
        XCTAssertNotNil(before)
        try await cache.clearCache()
        let after = await cache.cachedImage(for: url)
        XCTAssertNil(after)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        try await cache.clearCache()
    }


    func testClearingReleaseCacheRemovesMemoryHistoryBeforeNextRead() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("github-releases")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = Data("""
        {"name":"Test","bundleIdentifier":"com.test.app","developerName":"Test",
         "iconURL":"https://example.com/icon.png","githubURL":"https://github.com/example/project",
         "versions":[{"version":"1","date":"2026-10-01","downloadURL":"https://example.com/app.ipa","size":1}]}
        """.utf8)
        let app = try JSONDecoder().decode(RepositoryApp.self, from: data)
        let history = GitHubReleaseHistory(projectURL: URL(string: "https://github.com/example/project")!,
                                          versions: app.versions, preferredVersion: app.latestVersion, fetchedAt: Date())
        let key = "https://github.com/example/project|https://example.com/app.ipa|direct"
        try JSONEncoder().encode(history).write(to: directory.appendingPathComponent("\(digest(key)).json"))
        var reads = 0
        let session = HTTPStubURLProtocol.session { request in
            XCTAssertEqual(request.httpMethod, "GET")
            reads += 1
            return (200, Data("[]".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = GitHubReleaseClient(session: session, cacheDirectory: directory)
        let before = try await client.history(for: app, managedCatalog: false)
        XCTAssertEqual(before?.versions.count, 1)
        XCTAssertEqual(reads, 0)
        try await client.clearCache()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let after = try await client.history(for: app, managedCatalog: false)
        XCTAssertEqual(after?.versions.count, 0)
        XCTAssertGreaterThan(reads, 0)
    }

    func testCacheRemovalReportsFailureInsteadOfClaimingSuccess() throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let parentFile = root.appendingPathComponent("not-a-directory")
        try Data().write(to: parentFile)
        XCTAssertThrowsError(try CacheFiles.removeIfPresent(at: parentFile.appendingPathComponent("cache")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: parentFile.path))
    }
}
