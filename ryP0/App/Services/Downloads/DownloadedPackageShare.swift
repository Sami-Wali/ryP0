import Foundation
import UIKit

// MARK: - Saved package sharing

/// Only a completed, currently saved file can enter the Downloads handoff flow.
/// No remote URL is retained or supplied to an installer.
struct DownloadedPackageShare: Identifiable {
    static let typeIdentifier = "com.apple.itunes.ipa"
    static let tipaTypeIdentifier = "com.opa334.trollstore.tipa"

    static func typeIdentifier(for file: URL) -> String {
        file.pathExtension.lowercased() == "tipa" ? tipaTypeIdentifier : typeIdentifier
    }

    var packageType: String { url.pathExtension.uppercased() }
    let id = UUID()
    let url: URL
    let name: String
    let installer: LocalIPAInstaller?

    // MARK: - Validated saved-file selection

    @MainActor
    init(recordID: UUID, downloads: DownloadStore, installer: LocalIPAInstaller? = nil) throws {
        guard let record = downloads.records.first(where: { $0.id == recordID }),
              let file = downloads.file(for: record),
              file.isFileURL,
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isReadableFile(atPath: file.path) else {
            throw InstallerError.savedFileUnavailable
        }
        url = file
        name = record.name
        self.installer = installer
    }

    // MARK: - File-backed activity item

    /// File-backed delivery lets iOS grant the receiving app access across sandboxes
    /// without loading a large IPA into memory or sending an unusable file:// link.
    func itemProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        let file = url
        provider.registerFileRepresentation(forTypeIdentifier: Self.typeIdentifier(for: file), visibility: .all) { completion in
            guard FileManager.default.isReadableFile(atPath: file.path),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                completion(nil, false, InstallerError.savedFileUnavailable)
                return nil
            }
            completion(file, false, nil)
            return nil
        }
        return provider
    }

    // MARK: - System sharing presentation

    @MainActor
    func activityConfiguration() -> UIActivityItemsConfiguration {
        let configuration = UIActivityItemsConfiguration(itemProviders: [itemProvider()])
        let title = installer.map { String(localized: "Choose \($0.rawValue) to install \(name)") } ?? String(localized: "\(name) \(packageType)")
        configuration.metadataProvider = { key in key == .title ? title : nil }
        return configuration
    }

    @MainActor
    func makeActivityController(completion: @escaping @MainActor (Error?) -> Void) -> UIActivityViewController {
        LiveContainerFilePickerCompatibility.prepare()
        let controller = UIActivityViewController(activityItemsConfiguration: activityConfiguration())
        controller.completionWithItemsHandler = { _, _, _, error in
            // Sharing an IPA is not confirmation that the receiving app installed it.
            Task { @MainActor in completion(error) }
        }
        return controller
    }
}
