import Foundation

// MARK: - Installed update state

enum InstalledUpdateStatus: String, Sendable {
    case updateAvailable, upToDate, newerInstalled, noSource, needsSelection, unknownVersion
}

struct InstalledCatalogSnapshot: Sendable {
    let source: RepositorySource
    let repository: Repository
    let isCached: Bool
}

struct InstalledUpdateCandidate: Identifiable, Sendable {
    let id: String
    let source: RepositorySource
    let app: RepositoryApp
    let version: AppVersion
    let channel: VersionChannel
    let isCached: Bool
    let entryID: String
    let history: [AppVersion]

    var displayVersion: String {
        guard let marketing = InstalledVersionComparison.nonempty(version.version) else {
            return InstalledVersionComparison.nonempty(version.buildVersion).map { String(localized: "Build \($0)") } ?? String(localized: "Unknown version")
        }
        if let build = InstalledVersionComparison.nonempty(version.buildVersion) {
            return "\(marketing) (\(build))"
        }
        return version.displayVersion
    }
}

struct InstalledAppUpdate: Identifiable, Sendable {
    var id: String { installed.id }
    let installed: InstalledApplication
    let candidates: [InstalledUpdateCandidate]
    let selectedCandidate: InstalledUpdateCandidate?
    let status: InstalledUpdateStatus
    let note: String?
    var tracksAllReleases: Bool = false
}
