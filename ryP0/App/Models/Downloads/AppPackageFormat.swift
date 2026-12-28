import Foundation

// MARK: - Application package formats

/// IPA and TIPA are ZIP-based application packages. Retain only recognized
/// extensions; response filenames are never used as paths inside Downloads.
enum AppPackageFormat: String, CaseIterable, Sendable {
    case ipa, tipa

    static let preferenceKey = "ryp0.native.prefer-tipa"

    static func preferred(in defaults: UserDefaults = .standard) -> Self {
        defaults.bool(forKey: preferenceKey) ? .tipa : .ipa
    }

    /// Keep every version available for manual selection. Automatic choices use
    /// the preferred format when present, falling back to the available format.
    func preferredVersions(in versions: [AppVersion]) -> [AppVersion] {
        let matches = versions.filter { $0.packageFormat == self }
        return matches.isEmpty ? versions : matches
    }

    static func filenameExtension(_ filename: String?) -> Self? {
        filename.flatMap { Self(rawValue: ($0 as NSString).pathExtension.lowercased()) }
    }

    static func forDownload(_ url: String, response: URLResponse? = nil) -> Self {
        filenameExtension(response?.suggestedFilename)
            ?? (response?.mimeType?.lowercased() == "application/trollstore-ipa" ? .tipa : nil)
            ?? filenameExtension(response?.url?.lastPathComponent)
            ?? filenameExtension(URL(string: url)?.lastPathComponent)
            ?? .ipa
    }
}

extension AppVersion {
    var packageFormat: AppPackageFormat {
        AppPackageFormat.filenameExtension(sourceAssetName)
            ?? AppPackageFormat.filenameExtension(URL(string: upstreamAssetURL ?? "")?.lastPathComponent)
            ?? AppPackageFormat.forDownload(downloadURL)
    }

    var packageDownloadTitle: String { String(localized: "Download \(AppPackageFormat.forDownload(downloadURL).rawValue.uppercased())") }
}
