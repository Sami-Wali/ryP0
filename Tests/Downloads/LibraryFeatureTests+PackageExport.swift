import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Package Export

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor func testSaveUsesTheCompletedLocalIPAAndOpensTheFilesExporter() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data([0x50, 0x4B, 0x03, 0x04, 0x01])
        let fetches = DownloadFetchCounter()
        let store = DownloadStore(directory: directory) { url, _ in
            await fetches.increment()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try bytes.write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let saved = try await store.download(url: "https://example.com/app.ipa", name: "AltStore", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        let history = try Data(contentsOf: directory.appendingPathComponent("history.json"))
        let export = try PackageFileExport.savedDownload(record.id, from: store)
        XCTAssertNotEqual(export.url, saved, "Files must receive a readable filename without renaming the stored package.")
        XCTAssertEqual(export.url.lastPathComponent, "AltStore.ipa")
        XCTAssertTrue(export.url.isFileURL)
        XCTAssertEqual(try Data(contentsOf: export.url), bytes)
        XCTAssertEqual(export.url.pathExtension, "ipa")
        XCTAssertEqual(store.file(for: record), saved)
        XCTAssertEqual(record.filename, saved.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: saved), bytes)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("history.json")), history)
        let copy = directory.appendingPathComponent("exported-copy.ipa")
        try FileManager.default.copyItem(at: export.url, to: copy)
        try Data([0x01, 0x02]).write(to: copy)
        XCTAssertEqual(try Data(contentsOf: saved), bytes, "Changing the exported copy must preserve the original download.")
        XCTAssertEqual(try Data(contentsOf: export.url), bytes)
        // UIKit has no replacement getter for checking the export-as-copy mode.
        XCTAssertEqual(export.makeDocumentPicker().documentPickerMode, .exportToService)
        let count = await fetches.value
        XCTAssertEqual(count, 1, "Save must reuse the file, not download it again")
        try FileManager.default.removeItem(at: saved)
        XCTAssertThrowsError(try PackageFileExport.savedDownload(record.id, from: store),
                             "A retained history entry cannot export a missing source package.")
        XCTAssertEqual(try Data(contentsOf: export.url), bytes,
                       "The active export must retain its staged file until the exporter closes.")
        try await store.delete(record.id)
        XCTAssertThrowsError(try PackageFileExport.savedDownload(record.id, from: store))
        XCTAssertThrowsError(try PackageFileExport.savedDownload(UUID(), from: store))
    }

    @MainActor func testFilesExporterCancellationKeepsTheOriginalAndClearsThePresentation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = try await store.download(url: "https://example.com/app.ipa", name: "App", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        let original = try XCTUnwrap(store.file(for: record))
        let bytes = try Data(contentsOf: original)
        let export = try PackageFileExport.savedDownload(record.id, from: store)
        var finished = 0
        let delegate = PackageFileExportSheet.Coordinator { finished += 1 }
        delegate.documentPickerWasCancelled(export.makeDocumentPicker())
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(store.file(for: record), original)
        XCTAssertNotEqual(export.url, original)
        XCTAssertEqual(export.url.lastPathComponent, "App.ipa")
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try Data(contentsOf: export.url), bytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.url.path))
    }

    @MainActor func testFilesExporterKeepsReadableNamesAndOriginalPackageExtensions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data([0x50, 0x4B, 0x03, 0x04, 0x09])
        let fetches = DownloadFetchCounter()
        let store = DownloadStore(directory: directory) { url, _ in
            await fetches.increment()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try bytes.write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        for (name, ext) in [("My App", "ipa"), ("تطبيقي المفضل", "tipa")] {
            let original = try await store.download(url: "https://example.com/package.\(ext)", name: name,
                                                    progress: { _, _ in })
            let record = try XCTUnwrap(store.records.first { $0.name == name })
            let history = try Data(contentsOf: directory.appendingPathComponent("history.json"))
            let export = try PackageFileExport.savedDownload(record.id, from: store)
            XCTAssertEqual(export.url.lastPathComponent, "\(name).\(ext)")
            XCTAssertEqual(export.url.pathExtension, ext)
            XCTAssertNotEqual(export.url, original)
            XCTAssertEqual(try Data(contentsOf: export.url), bytes)
            XCTAssertEqual(try Data(contentsOf: original), bytes)
            XCTAssertEqual(store.file(for: record), original)
            XCTAssertEqual(original.lastPathComponent, "\(record.id.uuidString).\(ext)",
                           "Readable export names must not replace the UUID used by Downloads.")
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("history.json")), history)
        }
        let requests = await fetches.value
        XCTAssertEqual(requests, 2, "Exporting must reuse each completed package.")
    }

    @MainActor func testFilesExporterSanitizesUnsafeAndEmptyNamesWithoutChangingTheStoredDownload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data([0x50, 0x4B, 0x03, 0x04, 0x0A])
        let fetches = DownloadFetchCounter()
        let store = DownloadStore(directory: directory) { url, _ in
            await fetches.increment()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try bytes.write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let names = ["../../Outside\\Target:\nName\u{0000}", "", " \n\t ", ".", "..", "../"]
        for (index, name) in names.enumerated() {
            let remote = "https://example.com/unsafe-\(index).tipa"
            let original = try await store.download(url: remote, name: name, progress: { _, _ in })
            let record = try XCTUnwrap(store.records.first { $0.remoteURL == remote })
            let export = try PackageFileExport.savedDownload(record.id, from: store)
            let filename = export.url.lastPathComponent
            let basename = export.url.deletingPathExtension().lastPathComponent
            XCTAssertEqual(export.url.pathExtension, "tipa")
            XCTAssertFalse(basename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse([".", ".."].contains(basename))
            XCTAssertFalse(filename.contains("/"))
            XCTAssertFalse(filename.contains("\\"))
            XCTAssertNil(filename.rangeOfCharacter(from: .controlCharacters))
            XCTAssertEqual(export.url.path, export.url.standardizedFileURL.path,
                           "App names must not introduce path traversal components.")
            XCTAssertTrue(export.url.path.hasPrefix(FileManager.default.temporaryDirectory.path))
            XCTAssertNotEqual(export.url.deletingLastPathComponent(), original.deletingLastPathComponent())
            XCTAssertEqual(try Data(contentsOf: export.url), bytes)
            XCTAssertEqual(try Data(contentsOf: original), bytes)
            XCTAssertEqual(store.file(for: record), original)
            XCTAssertEqual(store.records.first { $0.id == record.id }?.name, name)
        }
        let requests = await fetches.value
        XCTAssertEqual(requests, names.count)
    }

    @MainActor func testFilesExporterIsolatesSameNamedAppsAndPreservesTheirDifferentBytes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstBytes = Data([0x50, 0x4B, 0x03, 0x04, 0x01])
        let secondBytes = Data([0x50, 0x4B, 0x03, 0x04, 0x02])
        let fetches = DownloadFetchCounter()
        let store = DownloadStore(directory: directory) { url, _ in
            await fetches.increment()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try (url.lastPathComponent == "first.ipa" ? firstBytes : secondBytes).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let first = try await store.download(url: "https://example.com/first.ipa", name: "Same App", progress: { _, _ in })
        let firstRecord = try XCTUnwrap(store.records.first)
        let firstExport = try PackageFileExport.savedDownload(firstRecord.id, from: store)
        let second = try await store.download(url: "https://example.com/second.ipa", name: "Same App", progress: { _, _ in })
        let secondRecord = try XCTUnwrap(store.records.first { $0.id != firstRecord.id })
        let history = try Data(contentsOf: directory.appendingPathComponent("history.json"))
        let secondExport = try PackageFileExport.savedDownload(secondRecord.id, from: store)
        XCTAssertEqual(firstExport.url.lastPathComponent, "Same App.ipa")
        XCTAssertEqual(secondExport.url.lastPathComponent, "Same App.ipa")
        XCTAssertNotEqual(firstExport.url.deletingLastPathComponent(), secondExport.url.deletingLastPathComponent())
        XCTAssertEqual(try Data(contentsOf: firstExport.url), firstBytes,
                       "A second export with the same visible filename must not overwrite the first.")
        XCTAssertEqual(try Data(contentsOf: secondExport.url), secondBytes)
        XCTAssertEqual(try Data(contentsOf: first), firstBytes)
        XCTAssertEqual(try Data(contentsOf: second), secondBytes)
        XCTAssertEqual(store.file(for: firstRecord), first)
        XCTAssertEqual(store.file(for: secondRecord), second)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("history.json")), history)
        let requests = await fetches.value
        XCTAssertEqual(requests, 2)
    }

    @MainActor func testFilesExporterReleasesOnlyItsOwnTemporaryDirectory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data([0x50, 0x4B, 0x03, 0x04, 0x0B])
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try bytes.write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let original = try await store.download(url: "https://example.com/app.ipa", name: "My App", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        var export: PackageFileExport? = try PackageFileExport.savedDownload(record.id, from: store)
        let staged = try XCTUnwrap(export?.url)
        let ownedDirectory = staged.deletingLastPathComponent()
        let anotherExport = try PackageFileExport.savedDownload(record.id, from: store)
        XCTAssertNotEqual(ownedDirectory, anotherExport.url.deletingLastPathComponent())
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))

        export = nil

        XCTAssertFalse(FileManager.default.fileExists(atPath: ownedDirectory.path),
                       "Closing one export must release its temporary package and directory.")
        XCTAssertEqual(try Data(contentsOf: anotherExport.url), bytes,
                       "Cleanup must not affect another active export of the same app.")
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(store.file(for: record), original)
        XCTAssertEqual(store.records.first?.phase, .completed)
    }

    @MainActor func testSavePresentsNativeFilesInsteadOfAnInstallerOrShareChooser() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = try await store.download(url: "https://example.com/app.ipa", name: "AltStore", progress: { _, _ in })
        let export = try PackageFileExport.savedDownload(XCTUnwrap(store.records.first?.id), from: store)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: DownloadedPackageSavePreview(export: export))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { host.dismiss(animated: false); window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(700))
        func picker(in controller: UIViewController) -> UIDocumentPickerViewController? {
            if let controller = controller as? UIDocumentPickerViewController { return controller }
            for child in controller.children {
                if let found = picker(in: child) { return found }
            }
            return controller.presentedViewController.flatMap { picker(in: $0) }
        }
        let files = try XCTUnwrap(picker(in: host), "Save must open the Files exporter, not the activity sheet")
        XCTAssertNotNil(files.view.window)
        XCTAssertNotNil(files.delegate)
        files.delegate?.documentPickerWasCancelled?(files)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(picker(in: host), "Cancel must reset Save so it can be used again")
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.url.path))
    }
}
