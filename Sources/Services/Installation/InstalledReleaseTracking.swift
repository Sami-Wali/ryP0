import Foundation

// MARK: - Opt-in tracking of every release channel

enum InstalledReleaseTracking {
    static let preferenceKey = "ryp0.native.track-all-installed-releases"

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: preferenceKey)
    }

    /// Reuse formatters throughout a match rather than creating them per app.
    struct Dates {
        private let normal = ISO8601DateFormatter()
        private let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions.insert(.withFractionalSeconds)
            return formatter
        }()
        private let day: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd"
            formatter.isLenient = false
            return formatter
        }()

        func date(for version: AppVersion) -> Date? {
            fractional.date(from: version.date) ?? normal.date(from: version.date)
                ?? (version.date.count == 10 ? day.date(from: version.date) : nil)
        }
    }

    static func matches(_ version: AppVersion, installed: InstalledApplication) -> Bool {
        if InstalledVersionComparison.compare(version, to: installed) == .orderedSame { return true }
        // Hashes can be equal, but their lexical/numeric order means nothing.
        guard let remote = InstalledVersionComparison.nonempty(version.version) else {
            guard let build = InstalledVersionComparison.nonempty(version.buildVersion) else { return false }
            return build == InstalledVersionComparison.nonempty(installed.buildVersion)
        }
        guard remote == InstalledVersionComparison.nonempty(installed.version) else { return false }
        guard let build = InstalledVersionComparison.nonempty(version.buildVersion) else { return true }
        return build == InstalledVersionComparison.nonempty(installed.buildVersion)
    }

    static func comparison(candidate: InstalledUpdateCandidate, installed: InstalledApplication) -> ComparisonResult {
        if let result = InstalledVersionComparison.compare(candidate.version, to: installed) { return result }
        if matches(candidate.version, installed: installed) { return .orderedSame }
        // This opt-in mode offers the newest release immediately, including CI
        // commits and custom labels that cannot be ordered against IPA metadata.
        return .orderedDescending
    }

    static func newestVersion(in versions: [AppVersion], preferredFormat: AppPackageFormat) -> AppVersion? {
        let ordered = VersionChannelGrouping(versions: versions).versions
        guard let latest = ordered.first else { return nil }
        // Prefer IPA/TIPA among assets of the newest release, never an older
        // release merely because it has the preferred package extension.
        let variants = ordered.filter {
            $0.version == latest.version && $0.buildVersion == latest.buildVersion && $0.date == latest.date
        }
        return preferredFormat.preferredVersions(in: variants).first
    }
}
