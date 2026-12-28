import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Download Persistence

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor func testDownloadsSaveDeduplicateAndRestoreFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, progress in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            progress(4, 4)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let file = try await store.download(url: "https://example.com/test.ipa", name: "Example", progress: { _, _ in })
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let again = try await store.download(url: "https://example.com/test.ipa", name: "Example", progress: { _, _ in })
        XCTAssertEqual(file, again)
        XCTAssertEqual(store.records.count, 1)
        // run() persists before resuming its caller on the main actor.
        let restored = DownloadStore(directory: directory)
        XCTAssertEqual(restored.records.first?.phase, .completed)
        XCTAssertEqual(restored.file(for: try XCTUnwrap(restored.records.first)), file)
    }

    @MainActor func testDownloadsRejectHTMLAndCanRetry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("<html>Not an IPA</html>".utf8).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        do {
            _ = try await store.download(url: "https://example.com/test.ipa", name: "Example", progress: { _, _ in })
            XCTFail("HTML is not an IPA")
        } catch { XCTAssertTrue(error is InstallerError) }
        let record = try XCTUnwrap(store.records.first)
        XCTAssertEqual(record.phase, .failed)
        XCTAssertNil(store.file(for: record))
        store.retry(record.id)
        XCTAssertEqual(store.records.first?.phase, .queued)
        store.cancel(record.id)
    }

    @MainActor func testInterruptedDownloadsRecoverAndQueuedCancellationPersists() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = DownloadRecord(id: UUID(), name: "Example", appID: "example", source: "one", iconURL: nil,
                                    version: "1.0", channel: "release", remoteURL: "https://example.com/test.ipa",
                                    createdAt: Date(), phase: .downloading)
        try JSONEncoder().encode([record]).write(to: directory.appendingPathComponent("history.json"))
        let store = DownloadStore(directory: directory)
        XCTAssertEqual(store.records.first?.phase, .failed)
        store.retry(record.id)
        store.cancel(record.id)
        XCTAssertEqual(store.records.first?.phase, .cancelled)
        XCTAssertEqual(DownloadStore(directory: directory).records.first?.phase, .cancelled)
    }

    @MainActor func testNewVersionAtSameURLIsNotAnOldCachedDownload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let first = try await store.download(url: "https://example.com/latest.ipa", name: "App", version: "1", progress: { _, _ in })
        let second = try await store.download(url: "https://example.com/latest.ipa", name: "App", version: "2", progress: { _, _ in })
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(store.records.count, 2)
    }

    @MainActor func testCancellationUnblocksDownloadWaiter() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { _, _ in
            try await Task.sleep(for: .seconds(10))
            throw InstallerError.invalidDownload
        }
        let task = Task { try await store.download(url: "https://example.com/test.ipa", name: "App", progress: { _, _ in }) }
        await Task.yield()
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(store.records.first?.phase, .cancelled)
    }
}
