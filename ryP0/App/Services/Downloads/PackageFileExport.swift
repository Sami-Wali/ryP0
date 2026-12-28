import Foundation
import UIKit

// MARK: - Named package file export

struct PackageFileExport: Identifiable {
    let id = UUID()
    let url: URL
    private let namedFile: NamedPackageExportFile?

    init(url: URL) {
        self.url = url
        namedFile = nil
    }

    private init(namedFile: NamedPackageExportFile) {
        self.url = namedFile.url
        self.namedFile = namedFile
    }

    // MARK: - Named saved-download export

    @MainActor
    static func savedDownload(_ recordID: UUID, from downloads: DownloadStore) throws -> Self {
        let saved = try DownloadedPackageShare(recordID: recordID, downloads: downloads)
        return Self(namedFile: try NamedPackageExportFile(source: saved.url, appName: saved.name))
    }

    @MainActor
    func makeDocumentPicker() -> UIDocumentPickerViewController {
        LiveContainerFilePickerCompatibility.prepare()
        return UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
}

// MARK: - Temporary export-file lifetime

/// Give Files a readable name without changing the download's stored identity.
/// The export owns this folder until its last presentation reference is released.
private final class NamedPackageExportFile {
    let url: URL
    private let directory: URL

    init(source: URL, appName: String) throws {
        guard let format = AppPackageFormat.filenameExtension(source.lastPathComponent) else {
            throw InstallerError.savedFileUnavailable
        }
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("ryp0-export-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        let destination = directory.appendingPathComponent(Self.filename(appName, format: format), isDirectory: false)
        do {
            do {
                // Completed packages are immutable. A hard link avoids copying a large IPA for naming alone.
                try files.linkItem(at: source, to: destination)
            } catch {
                try files.copyItem(at: source, to: destination)
            }
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
        self.directory = directory
        self.url = destination
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    // MARK: - Readable safe filenames

    private static func filename(_ appName: String, format: AppPackageFormat) -> String {
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        let edgeCharacters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        var name = String(appName.unicodeScalars.map { forbidden.contains($0) ? "-" : String($0) }.joined())
            .trimmingCharacters(in: edgeCharacters)
        if AppPackageFormat.filenameExtension(name) != nil {
            name = (name as NSString).deletingPathExtension
        }
        // Leave room for the extension and preserve whole Unicode characters.
        var shortened = "", bytes = 0
        for character in name {
            let count = String(character).utf8.count
            guard bytes + count <= 240 else { break }
            shortened.append(character)
            bytes += count
        }
        shortened = shortened.trimmingCharacters(in: edgeCharacters)
        return (shortened.isEmpty ? "App" : shortened) + "." + format.rawValue
    }
}
