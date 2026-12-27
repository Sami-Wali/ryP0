import Foundation

// MARK: - Container scan inputs and results

struct LiveContainerScanRoot: Sendable {
    let url: URL
    let name: String
    var container: InstalledAppContainer = .liveContainer
    var isOptional = false
    var kaguraLibraryID: String? = nil
}

struct LiveContainerScanResult: Sendable {
    let apps: [InstalledApplication]
    let warnings: [String]
    let scannedLocations: [String]
}

enum LiveContainerScanError: LocalizedError {
    case noLocations
    case unrecognizedFolder
    case unavailableFolder(String)
    case noReadableLocations([String])
    case noReadableApplications([String])
    case invalidMetadata(String)

    var errorDescription: String? { message(for: .liveContainer) }

    func message(for container: InstalledAppContainer) -> String {
        switch self {
        case .noLocations:
            return String(localized: "Open ryP0 inside \(container.title) or choose its Documents or Applications folder.")
        case .unrecognizedFolder:
            return String(localized: "This folder is not a recognized \(container.title) folder. Choose its Documents or Applications folder.")
        case .unavailableFolder(let name):
            return String(localized: "The folder \(name) is unavailable or cannot be read. Choose the folder again.")
        case .noReadableLocations(let warnings):
            return String(localized: "Could not read the selected \(container.title) folders. ") + warnings.prefix(3).joined(separator: " ")
        case .noReadableApplications(let warnings):
            return String(localized: "App folders were found, but their installed versions could not be read. ") + warnings.prefix(3).joined(separator: " ")
        case .invalidMetadata(let reason):
            return reason
        }
    }
}
