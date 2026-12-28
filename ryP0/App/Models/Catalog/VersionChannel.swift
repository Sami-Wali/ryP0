import Foundation

// MARK: - Release channels and grouping

/// Catalog labels, not guesses based on a version's name. Missing/unknown
/// channels stay visible under Other rather than being called stable releases.
enum VersionChannel: String, CaseIterable, Identifiable, Sendable {
    case release, beta, alpha, nightly, prerelease, tag, actions, other
    var id: String { rawValue }

    init(_ raw: String?) {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "release", "stable": self = .release
        case "beta": self = .beta
        case "alpha": self = .alpha
        case "nightly": self = .nightly
        case "prerelease", "pre-release", "pre_release": self = .prerelease
        case "tag", "tags": self = .tag
        case "actions", "action", "actions-build", "actions_build": self = .actions
        default: self = .other
        }
    }

    var title: String {
        switch self {
        case .release: String(localized: "Release")
        case .beta: String(localized: "Beta")
        case .alpha: String(localized: "Alpha")
        case .nightly: String(localized: "Nightly")
        case .prerelease: String(localized: "Pre-release")
        case .tag: String(localized: "Tag")
        case .actions: String(localized: "Actions")
        case .other: String(localized: "Other")
        }
    }
}

// MARK: - Ordered channel groups

struct VersionChannelGrouping {
    let versions: [AppVersion]
    let channels: [VersionChannel]
    private let grouped: [VersionChannel: [AppVersion]]

    /// The default All tab intentionally excludes CI artifacts. Actions builds
    /// remain available only from their dedicated Actions tab.
    var allVersions: [AppVersion] {
        versions.filter { VersionChannel($0.releaseChannel) != .actions }
    }

    init(versions: [AppVersion]) {
        let normal = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let dated = versions.enumerated().map { index, version in
            (index: index, version: version,
             date: fractional.date(from: version.date) ?? normal.date(from: version.date)
                ?? normal.date(from: "\(version.date.prefix(10))T00:00:00Z"))
        }
        self.versions = dated.sorted { lhs, rhs in
            if let left = lhs.date, let right = rhs.date, left != right { return left > right }
            if lhs.date != nil && rhs.date == nil { return true }
            if lhs.date == nil && rhs.date != nil { return false }
            return lhs.index < rhs.index
        }.map(\.version)
        let groups = Dictionary(grouping: self.versions) { VersionChannel($0.releaseChannel) }
        grouped = groups
        channels = VersionChannel.allCases.filter { groups[$0] != nil }
    }

    func count(for channel: VersionChannel) -> Int { grouped[channel]?.count ?? 0 }

    func filtered(by channel: VersionChannel?) -> [AppVersion] {
        guard let channel else { return allVersions }
        guard let matches = grouped[channel] else { return allVersions }
        return matches
    }
}
