import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Download Actions

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor func testPermanentDownloadDeletionRemovesOnlyItsGeneratedFileAndHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let first = try await store.download(url: "https://example.com/one.ipa", name: "One", progress: { _, _ in })
        let second = try await store.download(url: "https://example.com/two.ipa", name: "Two", progress: { _, _ in })
        let id = try XCTUnwrap(store.records.first(where: { $0.name == "One" })?.id)
        try await store.delete(id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(store.records.map(\.name), ["Two"])
        XCTAssertEqual(DownloadStore(directory: directory).records.map(\.name), ["Two"])
        try await store.delete(id) // Repeating deletion is harmless.
    }

    @MainActor func testDeletionCancelsActiveDownloadWithoutRecreatingItsFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { _, _ in
            try await Task.sleep(for: .seconds(10))
            throw InstallerError.invalidDownload
        }
        let task = Task { try await store.download(url: "https://example.com/test.ipa", name: "App", progress: { _, _ in }) }
        while store.records.isEmpty { await Task.yield() }
        let id = try XCTUnwrap(store.records.first?.id)
        try await store.delete(id)
        do { _ = try await task.value; XCTFail("Deletion must cancel the transfer") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertTrue(DownloadStore(directory: directory).records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(id.uuidString + ".ipa").path))
    }

    @MainActor func testDownloadNotificationBadgeTracksActiveAndUnseenDownloadsUntilViewed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertEqual(store.badgeCount, 0)
        XCTAssertEqual(store.recentNotificationRevision, 0)

        _ = try await store.download(url: "https://example.com/one.ipa", name: "Example IPA", progress: { _, _ in })
        XCTAssertEqual(store.badgeCount, 1)
        XCTAssertEqual(store.recentNotificationTitle, "Example IPA")
        XCTAssertEqual(store.recentNotificationRevision, 1)

        store.markDownloadsViewed()
        XCTAssertEqual(store.badgeCount, 0)
    }
}
