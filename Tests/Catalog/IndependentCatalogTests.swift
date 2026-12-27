import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Independent Catalog Tests

final class IndependentCatalogTests: XCTestCase {

    // MARK: - Test state

    private let one = "app-11111111111111111111111111111111"
    private let two = "app-22222222222222222222222222222222"

    // MARK: - Fixtures and helpers

    private func sourceApp(_ identifier: String? = nil, owner: String = "fork") -> [String: Any] {
        var app: [String: Any] = ["name": "MX Launcher", "bundleIdentifier": "com.example.mx",
            "developerName": "Developer", "iconURL": "https://example.com/icon.png", "category": "Tools",
            "versions": [["version": "1", "date": "2026-10-01T00:00:00Z", "size": 100,
                          "downloadURL": "https://github.com/\(owner)/MX/releases/download/v1/MX.ipa"]]]
        if let identifier { app["catalogID"] = identifier }
        return app
    }

    private func data(_ apps: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["name": "Test", "identifier": "test", "apps": apps])
    }

    private func encodedFile(_ apps: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["sha": "current", "content": try data(apps).base64EncodedString()])
    }

    // MARK: - Test cases

    func testSourceExtractionSkipsMalformedEntriesAndDeduplicatesExactRows() throws {
        let valid = sourceApp()
        let bytes = try JSONSerialization.data(withJSONObject: ["apps": [
            valid, ["name": 42, "bundleIdentifier": "bad"], NSNull(), valid,
            sourceApp(owner: "another"), ["name": "  ", "bundleIdentifier": "org.blank"],
        ]])
        let candidates = try SourceImportClient.candidates(from: bytes)
        XCTAssertEqual(candidates.count, 2)
        XCTAssertNotEqual(candidates[0].id, candidates[1].id)
        XCTAssertThrowsError(try SourceImportClient.candidates(from: Data("{\"apps\":null}".utf8)))
    }

    func testExplicitCatalogIDsDecodeSeparatelyFromUnmodifiedBundleIdentifier() throws {
        let repository = try CatalogClient.decodeCatalog(data([sourceApp(one), sourceApp(two)]))
        XCTAssertEqual(repository.apps.map(\.id), [one, two])
        XCTAssertEqual(repository.apps.map(\.bundleIdentifier), ["com.example.mx", "com.example.mx"])
        let index = CatalogBrowseIndex(repository: repository)
        XCTAssertEqual(index.appsByID.count, 2)
        XCTAssertEqual(ReleaseFeedEntry.entries(apps: repository.apps).count, 2)
    }

    func testLegacyOriginalAndNewForkRemainSeparate() throws {
        let repository = try CatalogClient.decodeCatalog(data([sourceApp(), sourceApp(one)]))
        XCTAssertEqual(repository.apps.map(\.id), ["com.example.mx", one])
    }

    func testExternalSourceForksWithoutCatalogIDsHaveStableIndependentRows() throws {
        let apps = [sourceApp(owner: "original"), sourceApp(owner: "fork")]
        let first = try CatalogClient.decodeCatalog(data(apps))
        let reordered = try CatalogClient.decodeCatalog(data(apps.reversed()))
        XCTAssertEqual(Set(first.apps.map(\.id)).count, 2)
        XCTAssertEqual(first.apps.map(\.id), reordered.apps.reversed().map(\.id))
        XCTAssertTrue(first.apps.allSatisfy { $0.bundleIdentifier == "com.example.mx" })
    }

    func testSourceExtractionKeepsBothSameNameSameBundleForksAndExactSelectors() throws {
        let apps = [sourceApp(owner: "original"), sourceApp(owner: "fork")]
        let candidates = try SourceImportClient.candidates(from: data(apps))
        XCTAssertEqual(candidates.count, 2)
        XCTAssertNotEqual(candidates[0].id, candidates[1].id)
        let expected = "entry-" + SHA256.hash(data: Data("com.example.mx\nMX Launcher\nDeveloper\n\ngithub.com/fork/mx".utf8))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(candidates[1].id, expected)
        var draft = AppRequestDraft(method: .repository, category: "Tools", sourceURL: "https://example.com/source.json")
        draft.select(candidates[1])
        XCTAssertEqual(try draft.submission.validated(requireSelectedApp: true).selector, expected)
        var selection = SourceAppRequestSelection()
        selection.load(candidates, sourceURL: draft.sourceURL, allowedCategories: ["Tools"], defaultCategory: "Tools")
        selection.selectShown()
        XCTAssertEqual(try selection.submissions(allowedCategories: ["Tools"]).count, 2)
        selection.record(AppRequestReceipt(id: 1, duplicate: false), for: candidates[0].id)
        XCTAssertEqual(try selection.submissions(allowedCategories: ["Tools"]).map(\.selector), [expected])
    }

    func testSourceSelectorSurvivesNewReleaseURLAndUsesUpstreamCatalogIDWhenAvailable() {
        let args = ("com.example.mx", "MX Launcher", "Developer")
        let first = SourceEntryIdentity.selector(bundleID: args.0, name: args.1, developer: args.2,
            downloadURL: "https://github.com/fork/MX/releases/download/v1/MX.ipa")
        let second = SourceEntryIdentity.selector(bundleID: args.0, name: args.1, developer: args.2,
            downloadURL: "https://github.com/fork/MX/releases/download/v2/MX.ipa")
        XCTAssertEqual(first, second)
        XCTAssertEqual(SourceEntryIdentity.selector(bundleID: args.0, name: args.1, developer: args.2, catalogID: one),
            SourceEntryIdentity.selector(bundleID: "changed", name: "Renamed", developer: "New", catalogID: one))
    }

    @MainActor func testFavoritesAndDownloadsDoNotLinkEvenWhenFileURLIsIdentical() throws {
        let suite = "independent-catalog-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let favorites = FavoritesStore(defaults: defaults)
        favorites.toggle(one, source: "source")
        XCTAssertTrue(favorites.contains(one, source: "source"))
        XCTAssertFalse(favorites.contains(two, source: "source"))
        let store = DownloadStore(directory: directory, fetch: { _, _ in throw URLError(.cancelled) })
        let first = store.enqueue(name: "Original", appID: one, source: "source", version: "1", url: "https://example.com/app.ipa")
        let second = store.enqueue(name: "Fork", appID: two, source: "source", version: "1", url: "https://example.com/app.ipa")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(store.records.count, 2)
        store.cancel(first); store.cancel(second)
    }




    func testDuplicateExplicitCatalogIDIsRejected() throws {
        XCTAssertThrowsError(try CatalogClient.decodeCatalog(data([sourceApp(one), sourceApp(one)])))
    }


    func testFailedLiveCheckNeverUsesSharedBundleOrOtherForkBackup() async throws {
        let app = try XCTUnwrap(CatalogClient.decodeCatalog(data([sourceApp(one)])).apps.first)
        let identifier = one
        let other = two
        let bundle = app.bundleIdentifier
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = HTTPStubURLProtocol.session { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/releases/tags/live-github-backups") {
                return (200, Data("{\"id\":99}".utf8))
            }
            if path.hasSuffix("/releases/99/assets") {
                let assets = [bundle, other, identifier].map { key in
                    ["name": "live-\(key)-v1-123.ipa", "size": 4096, "state": "uploaded",
                     "created_at": "2026-10-12T00:00:00Z",
                     "browser_download_url": "https://example.com/\(key).ipa"] as [String: Any]
                }
                return (200, try JSONSerialization.data(withJSONObject: assets))
            }
            return (503, Data())
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = GitHubReleaseClient(session: session, cacheDirectory: directory)
        let history = try await client.history(for: app, force: true, managedCatalog: false)
        XCTAssertEqual(history?.versions.map(\.downloadURL), ["https://example.com/\(identifier).ipa"])
    }
}
