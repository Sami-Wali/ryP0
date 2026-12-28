import CryptoKit
import Foundation

// MARK: - Installed app catalog matching

enum InstalledAppUpdateMatcher {

    // MARK: - Installed copy matching

    static func updates(for installed: [InstalledApplication], catalogs: [InstalledCatalogSnapshot],
                        choices: [String: String] = [:], preferredFormat: AppPackageFormat = .ipa,
                        trackAllReleases: Bool = false) -> [InstalledAppUpdate] {
        guard !installed.isEmpty else { return [] }
        let dates = InstalledReleaseTracking.Dates()
        // Index once across all configured sources; the visible catalog tab does
        // not determine which source is used for an installed application's update.
        var indexed: [String: [InstalledUpdateCandidate]] = [:]
        let installedIDs = Set(installed.map(\.bundleIdentifier))
        for catalog in catalogs {
            for app in catalog.repository.apps {
                guard app.versions.contains(where: {
                    app.installationIdentity(for: $0).map { installedIDs.contains($0.bundleIdentifier) } ?? false
                }) else { continue }
                let identity = SourceEntryIdentity.selector(bundleID: app.bundleIdentifier, name: app.name,
                    developer: app.developerName, githubURL: app.githubURL, catalogID: app.catalogID,
                    downloadURL: app.versions.first?.downloadURL)
                let entryID = digest([catalog.source.url, identity])
                var groups: [String: [AppVersion]] = [:]
                for version in app.versions {
                    guard validDownload(version.downloadURL),
                          let ipa = app.installationIdentity(for: version), installedIDs.contains(ipa.bundleIdentifier) else { continue }
                    let key = ipa.bundleIdentifier + "\n" + VersionChannel(version.releaseChannel).rawValue
                    groups[key, default: []].append(version)
                }
                for versions in groups.values {
                    let latest = trackAllReleases
                        ? InstalledReleaseTracking.newestVersion(in: versions, preferredFormat: preferredFormat)
                        : newest(preferredFormat.preferredVersions(in: versions))
                    guard let latest, let ipa = app.installationIdentity(for: latest) else { continue }
                    let channel = VersionChannel(latest.releaseChannel)
                    let candidate = InstalledUpdateCandidate(
                        id: digest([entryID, ipa.bundleIdentifier, channel.rawValue]), source: catalog.source,
                        app: app, version: latest, channel: channel, isCached: catalog.isCached,
                        entryID: entryID, history: versions)
                    indexed[ipa.bundleIdentifier, default: []].append(candidate)
                }
            }
        }
        return installed.map { local in
            var seen = Set<String>()
            let candidates = (indexed[local.bundleIdentifier] ?? []).filter { seen.insert($0.id).inserted }.sorted {
                if $0.source.name != $1.source.name { return $0.source.name.localizedStandardCompare($1.source.name) == .orderedAscending }
                if $0.app.name != $1.app.name { return $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
                return $0.channel.rawValue < $1.channel.rawValue
            }
            guard !candidates.isEmpty else {
                return InstalledAppUpdate(installed: local, candidates: [], selectedCandidate: nil,
                    status: .noSource, note: String(localized: "No matching IPA in the available sources."), tracksAllReleases: trackAllReleases)
            }
            let selected: InstalledUpdateCandidate?
            if trackAllReleases {
                let entryID: String?
                if let chosenID = choices[local.id] {
                    // Keep the chosen source even if its previously chosen
                    // channel disappears from a later catalog snapshot.
                    entryID = candidates.first { candidate in
                        VersionChannel.allCases.contains { channel in
                            digest([candidate.entryID, local.bundleIdentifier, channel.rawValue]) == chosenID
                        }
                    }?.entryID
                } else {
                    entryID = Set(candidates.map(\.entryID)).count == 1 ? candidates.first?.entryID : nil
                }
                let eligible = candidates.filter { $0.entryID == entryID }.sorted { lhs, rhs in
                    // Date-only sources can publish several builds in one day.
                    // Preserve their history order when timestamps are equal.
                    let left = dates.date(for: lhs.version), right = dates.date(for: rhs.version)
                    if left != right { return (left ?? .distantPast) > (right ?? .distantPast) }
                    return (lhs.app.versions.firstIndex { $0.id == lhs.version.id } ?? .max)
                        < (rhs.app.versions.firstIndex { $0.id == rhs.version.id } ?? .max)
                }
                selected = eligible.first
            } else if let chosenID = choices[local.id] {
                selected = candidates.first { $0.id == chosenID }
            } else if Set(candidates.map(\.entryID)).count == 1 {
                if candidates.count == 1 { selected = candidates[0] }
                else {
                    // An exact historical version can identify a channel, but
                    // it cannot identify the source of a fork sharing a bundle ID.
                    let matches = candidates.filter { candidate in
                        candidate.history.contains { InstalledVersionComparison.compare($0, to: local) == .orderedSame }
                    }
                    selected = matches.count == 1 ? matches[0] : nil
                }
            } else { selected = nil }
            guard let selected else {
                return InstalledAppUpdate(installed: local, candidates: candidates, selectedCandidate: nil,
                    status: .needsSelection, note: trackAllReleases
                        ? String(localized: "Choose the source for this installed copy. All release channels will be tracked.")
                        : String(localized: "Choose the source and channel for this installed copy."), tracksAllReleases: trackAllReleases)
            }
            let versionResult = InstalledVersionComparison.compare(selected.version, to: local)
            let result = trackAllReleases
                ? InstalledReleaseTracking.comparison(candidate: selected, installed: local) : versionResult
            let status: InstalledUpdateStatus
            let note: String?
            switch result {
            case .orderedDescending?:
                status = .updateAvailable
                note = selected.isCached ? String(localized: "Using saved source data. A newer version is available in this snapshot.") : nil
            case .orderedSame?:
                status = selected.isCached ? .unknownVersion : .upToDate
                note = selected.isCached ? String(localized: "Using saved source data. Refresh online to verify.") : nil
            case .orderedAscending?:
                status = selected.isCached ? .unknownVersion : .newerInstalled
                note = selected.isCached ? String(localized: "Using saved source data. Refresh online to verify.") : String(localized: "Installed version is newer than this source.")
            case nil:
                status = .unknownVersion
                note = String(localized: "The source version cannot be compared with the installed version.")
            }
            return InstalledAppUpdate(installed: local, candidates: candidates, selectedCandidate: selected,
                                      status: status, note: note, tracksAllReleases: trackAllReleases)
        }.sorted {
            let ranks: [InstalledUpdateStatus: Int] = [.updateAvailable: 0, .needsSelection: 1, .unknownVersion: 2,
                                                       .upToDate: 3, .newerInstalled: 4, .noSource: 5]
            let a = ranks[$0.status] ?? 9, b = ranks[$1.status] ?? 9
            if a != b { return a < b }
            let order = $0.installed.name.localizedStandardCompare($1.installed.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    // MARK: - Comparable candidate selection

    private static func newest(_ versions: [AppVersion]) -> AppVersion? {
        let dated = VersionChannelGrouping(versions: versions).versions
        guard var best = dated.first else { return nil }
        if dated.allSatisfy({ $0.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
           VersionChannel(best.releaseChannel) != .actions {
            // Some sources supply only CFBundleVersion. Do not let a recently
            // republished older build displace the highest comparable build.
            guard let initial = best.buildVersion,
                  InstalledVersionComparison.compare(initial, to: initial) != nil else { return best }
            for version in dated.dropFirst() {
                if let build = version.buildVersion, let current = best.buildVersion,
                   InstalledVersionComparison.compare(build, to: current) == .orderedDescending { best = version }
            }
            return best
        }
        guard VersionChannel(best.releaseChannel) != .actions,
              InstalledVersionComparison.compare(best.version, to: best.version) != nil else { return best }
        for version in dated.dropFirst() {
            guard let comparison = InstalledVersionComparison.compare(version.version, to: best.version) else { continue }
            if comparison == .orderedDescending { best = version }
            else if comparison == .orderedSame, let build = version.buildVersion, let bestBuild = best.buildVersion,
                    InstalledVersionComparison.compare(build, to: bestBuild) == .orderedDescending { best = version }
        }
        return best
    }

    private static func validDownload(_ raw: String) -> Bool {
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else { return false }
        return true
    }

    // MARK: - Stable candidate identity

    private static func digest(_ fields: [String]) -> String {
        let data = (try? JSONEncoder().encode(fields)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
