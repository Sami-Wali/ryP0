import Foundation

// MARK: - Saved download metadata

struct DownloadRecord: Codable, Identifiable {
    let id: UUID
    let name: String
    let appID: String
    let source: String
    let iconURL: String?
    let version: String
    let channel: String?
    let remoteURL: String
    let createdAt: Date
    var phase: DownloadPhase
    var received: Int64 = 0
    var expected: Int64 = 0
    var error: String?
    var filename: String?
    var attemptID: UUID?
    var transport: DownloadTransport?
    var buildVersion: String?
    var ipaBundleIdentifier: String? = nil

    var displayVersion: String {
        let label = AppVersion.displayVersion(version, releaseChannel: channel, downloadURL: remoteURL)
        guard let buildVersion, !buildVersion.isEmpty else { return label }
        return label.isEmpty ? String(localized: "Build \(buildVersion)") : "\(label) (\(buildVersion))"
    }
}

extension DownloadRecord {
    var packageType: String {
        (AppPackageFormat.filenameExtension(filename) ?? AppPackageFormat.forDownload(remoteURL)).rawValue.uppercased()
    }
}
