import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Source Transfer Tests

final class SourceTransferTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func workspace() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ryp0-source-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    @MainActor private func preferences() -> UserDefaults {
        let suite = "ryp0-source-tests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func data(version: String = "1", identifier: String = "example-source") -> Data {
        Data("""
        {"name":"Example Source","identifier":"\(identifier)","apps":[
          {"name":"Example App","bundleIdentifier":"com.example.app","developerName":"Example",
           "iconURL":"https://example.com/icon.png","versions":[
             {"version":"\(version)","date":"2026-10-11","size":10,"downloadURL":"https://example.com/app.ipa"}
           ]}
        ]}
        """.utf8)
    }

    private func urls(_ entries: [SourceFileEntry]) -> [String] {
        entries.compactMap { if case .remote(let url, _) = $0 { return url }; return nil }
    }

    // MARK: - Test cases

    @MainActor func testAddingSourceValidatesDeduplicatesAndPersistsWithoutSwitchingSource() async throws {
        let data = Data(#"{"name":"Official Example","identifier":"example","apps":[]}"#.utf8)
        let loader = CatalogFixtureLoader(cached: nil, fresh: data)
        let suite = "source-subscription-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(client: loader, defaults: defaults)
        let sourceURL = "https://example.com/source.json"
        let failures = await catalog.addSources(from: sourceURL)
        XCTAssertTrue(failures.isEmpty)
        XCTAssertTrue(catalog.sources.contains { $0.url == sourceURL })
        XCTAssertEqual(catalog.activeSourceID, RepositorySource.builtIn.id)
        let again = await catalog.addSources(from: sourceURL)
        XCTAssertTrue(again.isEmpty)
        XCTAssertEqual(catalog.sources.count, 2)
        let restored = CatalogStore(client: loader, defaults: defaults)
        await restored.bootstrap()
        XCTAssertTrue(restored.sources.contains { $0.url == sourceURL })
        XCTAssertEqual(restored.sources.last?.name, "Official Example")
    }

    @MainActor func testFailedSourceIsNotMarkedAdded() async throws {
        let loader = CatalogFixtureLoader(cached: nil, fresh: Data())
        await loader.failNextFetch()
        let suite = "source-subscription-failure-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(client: loader, defaults: defaults)
        let sourceURL = "https://example.com/source.json"
        let failures = await catalog.addSources(from: sourceURL)
        XCTAssertFalse(failures.isEmpty)
        XCTAssertFalse(catalog.sources.contains { $0.url == sourceURL })
        XCTAssertEqual(catalog.sources.count, 1)
    }

    func testReadsTextLinksJSONArraysAndExistingSavedSourceLists() throws {
        let expected = ["https://example.com/one.json", "https://example.com/two.json"]
        let text = "\u{FEFF}My sources:\n- \(expected[0])\nOther source: \(expected[1])"
        XCTAssertEqual(urls(try SourceFileCodec.decode(Data(text.utf8))), expected)
        XCTAssertEqual(urls(try SourceFileCodec.decode(JSONSerialization.data(withJSONObject: expected))), expected)
        let oldBackup: [String: Any] = ["activeSourceID": "untrusted", "sources": [
            ["id": "untrusted", "name": "One", "url": expected[0], "isBuiltIn": true], ["sourceURL": expected[1]]
        ]]
        XCTAssertEqual(urls(try SourceFileCodec.decode(JSONSerialization.data(withJSONObject: oldBackup))), expected)
        XCTAssertEqual(urls(try SourceFileCodec.decode(Data("\"\(expected[0])\"".utf8))), [expected[0]])
    }

    func testCatalogFileIsNeverScannedForDownloadOrArtworkLinks() throws {
        let entries = try SourceFileCodec.decode(data())
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(urls(entries).isEmpty)
        guard case .catalog(let catalog, _) = entries[0] else { return XCTFail("Expected a catalog") }
        XCTAssertEqual(try CatalogClient.decodeCatalog(catalog).apps.first?.name, "Example App")
        let invalid = try SourceFileCodec.decode(Data(#"{"apps":"bad","url":"https://example.com/should-not-fetch.json"}"#.utf8))
        XCTAssertTrue(urls(invalid).isEmpty)
    }

    func testRejectsMalformedEmptyUnsupportedAndOversizedFiles() throws {
        for bytes in [Data(), Data("No sources here".utf8), Data([0, 1, 2, 3]),
                      Data(#"{"apps": ["https://example.com/app.ipa""#.utf8), Data("[]".utf8),
                      Data(#"{"format":"ryp0-sources","version":99,"sources":["https://example.com/repo.json"]}"#.utf8)] {
            XCTAssertThrowsError(try SourceFileCodec.decode(bytes))
        }
        let tooMany = try JSONSerialization.data(withJSONObject: Array(repeating: "https://example.com/repo.json", count: 501))
        XCTAssertThrowsError(try SourceFileCodec.decode(tooMany))
        let file = try workspace().appendingPathComponent("large.json")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(CatalogClient.maximumBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try SourceFileCodec.read(file))
    }

    @MainActor func testRemoteImportMergesNormalizesDeduplicatesAndReportsUnsafeEntries() async throws {
        let loader = CatalogFixtureLoader(cached: nil, fresh: data())
        let store = CatalogStore(client: loader, defaults: preferences())
        let input: [String: Any] = ["sources": [
            ["name": "My custom name", "url": "https://github.com/example/source/blob/main/repo.json",
             "id": "ryp0-default", "isBuiltIn": true],
            "https://raw.githubusercontent.com/example/source/main/repo.json",
            RepositorySource.builtIn.url,
            "http://example.com/unsafe.json",
            "https://user:password@example.com/unsafe.json",
            ["notASource": "https://example.com/app.ipa"]
        ]]
        var progress: [(Int, Int)] = []
        let report = try await store.importSources(data: JSONSerialization.data(withJSONObject: input)) {
            progress.append(($0, $1))
        }
        XCTAssertEqual(report.added, 1)
        XCTAssertEqual(report.skipped, 2)
        XCTAssertEqual(report.failures.count, 3)
        XCTAssertEqual(store.sources.count, 2)
        XCTAssertEqual(store.activeSourceID, RepositorySource.builtIn.id)
        XCTAssertEqual(store.sources.last?.name, "My custom name")
        XCTAssertFalse(try XCTUnwrap(store.sources.last).isManagedCatalog)
        XCTAssertFalse(try XCTUnwrap(store.sources.last).isBuiltIn)
        let fetches = await loader.fetches
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(progress.last?.0, 6)
        XCTAssertEqual(progress.last?.1, 6)
    }

    func testLocalSourceSurvivesCacheClearingAndReloadsWithoutNetwork() async throws {
        let root = try workspace()
        let client = CatalogClient(cacheDirectory: root.appendingPathComponent("cache"),
                                      localDirectory: root.appendingPathComponent("sources"))
        let imported = try await client.importLocalCatalog(data())
        XCTAssertTrue(imported.didChange)
        XCTAssertTrue(imported.source.isLocal)
        XCTAssertFalse(imported.source.isManagedCatalog)
        try await client.clearCache()
        let cached = await client.cachedSnapshot(for: imported.source)
        let fresh = try await client.fetchSnapshot(for: imported.source)
        XCTAssertEqual(cached?.repository.apps.first?.name, "Example App")
        XCTAssertEqual(fresh.repository.apps.first?.latestVersion?.version, "1")
        let bytes = try await client.localCatalogData(for: imported.source)
        XCTAssertEqual(bytes, data())
    }

    @MainActor func testExportAndImportRoundTripPreservesLocalCatalogsNamesAndBuiltInBoundary() async throws {
        let root = try workspace()
        let first = CatalogStore(client: CatalogClient(cacheDirectory: root.appendingPathComponent("cache-a"),
                                  localDirectory: root.appendingPathComponent("sources-a")), defaults: preferences())
        let report = try await first.importSources(data: data())
        XCTAssertEqual(report.added, 1)
        let source = try XCTUnwrap(first.sources.last)
        try await first.editSource(source, name: "My local source", urlText: source.url)
        let backup = try await first.exportSources()
        let text = String(decoding: backup, as: UTF8.self)
        XCTAssertTrue(text.contains("My local source"))
        for privateValue in ["isBuiltIn", "activeSourceID", "ryp0-local://", "sources-a", "file://"] {
            XCTAssertFalse(text.contains(privateValue))
        }
        let secondDefaults = preferences()
        let secondClient = CatalogClient(cacheDirectory: root.appendingPathComponent("cache-b"),
                                            localDirectory: root.appendingPathComponent("sources-b"))
        let second = CatalogStore(client: secondClient, defaults: secondDefaults)
        let restored = try await second.importSources(data: backup)
        XCTAssertEqual(restored.added, 1)
        XCTAssertEqual(restored.skipped, 1)
        XCTAssertTrue(restored.failures.isEmpty)
        let local = try XCTUnwrap(second.sources.last)
        XCTAssertEqual(local.name, "My local source")
        XCTAssertTrue(local.isLocal)
        XCTAssertFalse(local.isBuiltIn)
        second.selectSource(local)
        await second.refreshAndWait()
        XCTAssertEqual(second.repository?.apps.first?.latestVersion?.version, "1")
        let relaunched = CatalogStore(client: secondClient, defaults: secondDefaults)
        await relaunched.bootstrap()
        await relaunched.refreshAndWait()
        XCTAssertEqual(relaunched.activeSourceID, local.id)
        XCTAssertEqual(relaunched.repository?.apps.first?.name, "Example App")
    }

    @MainActor func testReimportUpdatesLocalCatalogInPlaceWithoutDuplicatingOrChangingSelection() async throws {
        let root = try workspace()
        let store = CatalogStore(client: CatalogClient(cacheDirectory: root.appendingPathComponent("cache"),
                                 localDirectory: root.appendingPathComponent("sources")), defaults: preferences())
        _ = try await store.importSources(data: data())
        let source = try XCTUnwrap(store.sources.last)
        store.selectSource(source)
        await store.refreshAndWait()
        let duplicate = try await store.importSources(data: data())
        XCTAssertEqual(duplicate.skipped, 1)
        let updated = try await store.importSources(data: data(version: "2"))
        await store.refreshAndWait()
        XCTAssertEqual(updated.updated, 1)
        XCTAssertEqual(store.sources.count, 2)
        XCTAssertEqual(store.activeSourceID, source.id)
        XCTAssertEqual(store.sources.last?.url, source.url)
        XCTAssertEqual(store.repository?.apps.first?.latestVersion?.version, "2")
    }

    @MainActor func testImportedFileIsCopiedAndDeleteRemovesOnlyItsOwnedCopy() async throws {
        let root = try workspace(), local = root.appendingPathComponent("sources")
        let original = root.appendingPathComponent("repo.json")
        try data().write(to: original)
        let client = CatalogClient(cacheDirectory: root.appendingPathComponent("cache"), localDirectory: local)
        let store = CatalogStore(client: client, defaults: preferences())
        let report = try await store.importSources(from: original)
        XCTAssertEqual(report.added, 1)
        let source = try XCTUnwrap(store.sources.last)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.path).count, 1)
        try await store.deleteSource(source)
        XCTAssertEqual(store.sources.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: local.path).isEmpty)
    }

    func testLocalPathForgeryAndInvalidCatalogCannotReadOrWriteFiles() async throws {
        let root = try workspace(), local = root.appendingPathComponent("sources")
        let client = CatalogClient(cacheDirectory: root.appendingPathComponent("cache"), localDirectory: local)
        for url in ["file:///etc/passwd", "ryp0-local://../../private", "ryp0-local://" + String(repeating: "a", count: 65)] {
            let source = RepositorySource(id: "forged", name: "Forged", url: url, iconURL: nil, isBuiltIn: false)
            XCTAssertFalse(source.isLocal)
            do { _ = try await client.localCatalogData(for: source); XCTFail("Untrusted path was read") }
            catch RepositoryError.invalidURL { }
            do { try await client.removeLocalCatalog(for: source); XCTFail("Untrusted path was removed") }
            catch RepositoryError.invalidURL { }
        }
        let unsafe = Data(String(decoding: data(), as: UTF8.self).replacingOccurrences(of: "https://example.com/app.ipa",
                                                                                   with: "http://example.com/app.ipa").utf8)
        do { _ = try await client.importLocalCatalog(unsafe); XCTFail("Unsafe catalog was imported") }
        catch RepositoryError.invalidCatalog { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
    }

    func testBackupEncodingDoesNotAllowCredentialedOrFileURLs() throws {
        for url in ["http://example.com/repo.json", "https://user:secret@example.com/repo.json", "file:///tmp/repo.json"] {
            XCTAssertThrowsError(try SourceFileCodec.encode([.remote(url: url, name: nil)]))
        }
    }

    @MainActor func testSourceTransferControlsPreviewInDarkLightAndClassicThemes() async throws {
        for (label, theme, scheme) in [("dark", AppVisualTheme.standard, ColorScheme.dark),
                                       ("light", .standard, .light), ("classic", .ios3, .light)] {
            let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data()), defaults: preferences())
            let host = UIHostingController(rootView: SourcesScreen(asSheet: true)
                .environmentObject(catalog).environment(\.appVisualTheme, theme).environment(\.colorScheme, scheme).tint(.teal))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(300))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Source transfer \(label)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-source-transfer-\(label).png"))
        }
    }
}
