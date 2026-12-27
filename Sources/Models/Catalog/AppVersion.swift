import Foundation

// MARK: - Published app version

struct AppVersion: Codable, Identifiable, Sendable {
    var id: String {
        let legacyID = "\(version)|\(downloadURL)"
        guard let ipaBundleIdentifier, !ipaBundleIdentifier.isEmpty else { return legacyID }
        return "\(legacyID)|\(ipaBundleIdentifier)"
    }
    let version: String
    let buildVersion: String?
    let date: String
    let downloadURL: String
    let size: Double
    let sha256: String?
    let localizedDescription: String?
    let minOSVersion: String?
    let releaseChannel: String?
    var sourceAssetName: String? = nil
    var ipaBundleIdentifier: String? = nil
    var sourceAppName: String? = nil
    var upstreamAssetURL: String? = nil

    var displayVersion: String {
        Self.displayVersion(version, releaseChannel: releaseChannel,
                            downloadURL: downloadURL, upstreamAssetURL: upstreamAssetURL)
    }

    // MARK: - Release Labels and Package Metadata

    static func displayVersion(_ value: String, releaseChannel: String?,
                               downloadURL: String? = nil, upstreamAssetURL: String? = nil) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if VersionChannel(releaseChannel) == .actions {
            guard trimmed.range(of: "^[0-9a-fA-F]{40}$", options: .regularExpression) != nil else {
                return value
            }
            return String(trimmed.prefix(7)).lowercased()
        }
        for assetURL in [upstreamAssetURL, downloadURL].compactMap({ $0 }) {
            if let release = extendedReleaseVersion(trimmed, assetURL: assetURL) { return release }
        }
        return value
    }

    /// A maintainer may publish 2.1.6.2 while the IPA still reports 2.1.6.
    /// Keep the package version/build intact for installed-app comparisons.
    private static func extendedReleaseVersion(_ version: String, assetURL: String) -> String? {
        guard let url = URL(string: assetURL), url.scheme?.lowercased() == "https",
              ["github.com", "www.github.com"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              ["ipa", "tipa"].contains(url.pathExtension.lowercased()) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 6, parts[2] == "releases", parts[3] == "download" else { return nil }
        let package = version.replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
        let release = parts[4].replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
        let numericVersion = "^[0-9]+(?:\\.[0-9]+)+$"
        // Project releases can contain independently versioned apps. Only an
        // additional numeric revision of this package's version is applicable.
        guard package.range(of: numericVersion, options: .regularExpression) != nil,
              release.range(of: numericVersion, options: .regularExpression) != nil,
              release.hasPrefix(package + ".") else {
            return nil
        }
        return release
    }
}
