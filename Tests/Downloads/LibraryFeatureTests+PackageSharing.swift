import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Package Sharing

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor func testDownloadedInstallerHandoffExportsTheSavedIPAWithoutDownloadingAgain() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data([0x50, 0x4B, 0x03, 0x04, 0x12, 0x34])
        let fetchCount = DownloadFetchCounter()
        let store = DownloadStore(directory: directory) { url, _ in
            await fetchCount.increment()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try bytes.write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let saved = try await store.download(url: "https://example.com/app.ipa", name: "AltStore", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        for installer in LocalIPAInstaller.allCases {
            let share = try DownloadedPackageShare(recordID: record.id, downloads: store, installer: installer)
            XCTAssertEqual(share.url, saved)
            XCTAssertTrue(share.url.isFileURL)
            XCTAssertEqual(share.installer, installer)
            let provider = share.itemProvider()
            XCTAssertEqual(provider.registeredTypeIdentifiers, ["com.apple.itunes.ipa"])
            XCTAssertFalse(provider.hasItemConformingToTypeIdentifier(UTType.url.identifier), "Share a file, never an install/download URL")
            let delivered: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: DownloadedPackageShare.typeIdentifier) { file, error in
                    do {
                        if let error { throw error }
                        guard let file, file.isFileURL else { throw InstallerError.savedFileUnavailable }
                        // The system's temporary copy must be read inside this callback.
                        continuation.resume(returning: try Data(contentsOf: file))
                    } catch { continuation.resume(throwing: error) }
                }
            }
            XCTAssertEqual(delivered, bytes)
            XCTAssertEqual(try Data(contentsOf: saved), bytes, "Keep the original Downloads file")
        }
        let requests = await fetchCount.value
        XCTAssertEqual(requests, 1, "All installer handoffs must reuse the one completed download")
        XCTAssertEqual(store.records.first?.phase, .completed)
    }

    @MainActor func testDownloadedInstallerShareRejectsMissingDeletedAndUnfinishedFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertThrowsError(try DownloadedPackageShare(recordID: UUID(), downloads: store))
        let saved = try await store.download(url: "https://example.com/app.ipa", name: "App", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        let share = try DownloadedPackageShare(recordID: record.id, downloads: store)
        let provider = share.itemProvider()
        try FileManager.default.removeItem(at: saved)
        XCTAssertThrowsError(try DownloadedPackageShare(recordID: record.id, downloads: store))
        let missingFile = expectation(description: "Missing file fails, with no remote URL fallback")
        provider.loadFileRepresentation(forTypeIdentifier: DownloadedPackageShare.typeIdentifier) { file, error in
            XCTAssertNil(file)
            XCTAssertNotNil(error)
            missingFile.fulfill()
        }
        await fulfillment(of: [missingFile], timeout: 3)
        try await store.delete(record.id)
        XCTAssertThrowsError(try DownloadedPackageShare(recordID: record.id, downloads: store))

        let unfinished = DownloadStore(directory: directory) { _, _ in
            try await Task.sleep(for: .seconds(10))
            throw CancellationError()
        }
        let transfer = Task { try await unfinished.download(url: "https://example.com/unfinished.ipa", name: "App", progress: { _, _ in }) }
        while unfinished.records.isEmpty { await Task.yield() }
        let unfinishedID = try XCTUnwrap(unfinished.records.first?.id)
        XCTAssertThrowsError(try DownloadedPackageShare(recordID: unfinishedID, downloads: unfinished))
        unfinished.cancel(unfinishedID)
        _ = try? await transfer.value
    }

    @MainActor func testDownloadedInstallerShareConfiguresTheNativeChooserAndCustomSymbols() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let saved = try await store.download(url: "https://example.com/app.ipa", name: "Example", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        XCTAssertEqual(LocalIPAInstaller.allCases.map(\.title), ["Install in Kagura", "Install with TrollStore", "Install in LiveContainer", "Install in Strata", "Install in zContainer", "Install in AltStore", "Install in SideStore", "Install in Zeus", "Install in Feather"])
        let symbols = [MenuIcons.kagura, MenuIcons.trollStore, MenuIcons.liveContainer, MenuIcons.strata, MenuIcons.zContainer, MenuIcons.altStore, MenuIcons.sideStore, MenuIcons.zeus, MenuIcons.feather]
        for (installer, symbol) in zip(LocalIPAInstaller.allCases, symbols) {
            XCTAssertTrue(try XCTUnwrap(MenuIcons.icon(for: installer)) === XCTUnwrap(symbol))
            let share = try DownloadedPackageShare(recordID: record.id, downloads: store, installer: installer)
            let configuration = share.activityConfiguration()
            XCTAssertEqual(configuration.itemProvidersForActivityItemsConfiguration.count, 1)
            XCTAssertEqual(configuration.metadataProvider?(.title) as? String, "Choose \(installer.rawValue) to install Example")
            let completed = expectation(description: "Native chooser dismisses after sharing or cancellation")
            let controller = share.makeActivityController { error in
                XCTAssertNil(error)
                completed.fulfill()
            }
            controller.completionWithItemsHandler?(nil, false, nil, nil)
            await fulfillment(of: [completed], timeout: 3)
            XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path), "Cancelling sharing must preserve the saved IPA")
        }
        let declarations = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UTImportedTypeDeclarations") as? [[String: Any]])
        XCTAssertTrue(declarations.contains { $0["UTTypeIdentifier"] as? String == DownloadedPackageShare.typeIdentifier })
        XCTAssertEqual(UTType(filenameExtension: "ipa")?.identifier, DownloadedPackageShare.typeIdentifier)
    }

    @MainActor func testDownloadedInstallerNativeFileSheetPresentsOnDevice() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = try await store.download(url: "https://example.com/app.ipa", name: "AltStore", progress: { _, _ in })
        let share = try DownloadedPackageShare(recordID: XCTUnwrap(store.records.first?.id), downloads: store, installer: .altStore)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: DownloadedPackageSharePreview(share: share))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            previous?.makeKeyAndVisible()
        }
        try await Task.sleep(for: .milliseconds(700))
        func activity(in controller: UIViewController) -> UIActivityViewController? {
            if let controller = controller as? UIActivityViewController { return controller }
            for child in controller.children {
                if let found = activity(in: child) { return found }
            }
            return controller.presentedViewController.flatMap { activity(in: $0) }
        }
        let chooser = try XCTUnwrap(activity(in: host), "SwiftUI must present the native file share chooser")
        XCTAssertNotNil(chooser.view.window)
        XCTAssertGreaterThan(chooser.view.bounds.width, 0)
        XCTAssertGreaterThan(chooser.view.bounds.height, 0)
    }
}
