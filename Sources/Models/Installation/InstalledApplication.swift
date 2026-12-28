import Foundation

// MARK: - Installed application identity

enum InstalledApplicationOrigin: String, Sendable {
    case containerScan, trollStoreScan
}

struct InstalledApplication: Identifiable, Hashable, Sendable {
    /// A bundle identifier can belong to several installed versions in LC.
    let id: String
    let name: String
    let bundleIdentifier: String
    let version: String?
    let buildVersion: String?
    let bundleURL: URL
    let iconURL: URL?
    let locationName: String
    let trackingOrigin: InstalledApplicationOrigin

    init(id: String, name: String, bundleIdentifier: String, version: String?, buildVersion: String?,
         bundleURL: URL, iconURL: URL?, locationName: String,
         trackingOrigin: InstalledApplicationOrigin = .containerScan) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.buildVersion = buildVersion
        self.bundleURL = bundleURL
        self.iconURL = iconURL
        self.locationName = locationName
        self.trackingOrigin = trackingOrigin
    }
}
