import Foundation

// MARK: - Prepared release feed

struct ReleaseFeedEntry: Identifiable, Sendable {
    let app: RepositoryApp
    let version: AppVersion
    let publishedAt: Date
    var id: String { app.id + "|" + version.id }
    var patchNotes: String? {
        guard let notes = version.localizedDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
              !notes.isEmpty else { return nil }
        return notes
    }

    static func entries(apps: [RepositoryApp], channel: VersionChannel? = nil,
                        favoriteIDs: Set<String>? = nil, query: String = "", latestPerApp: Bool = true) -> [Self] {
        ReleaseFeedIndex(apps: apps).entries(channel: channel, favoriteIDs: favoriteIDs,
                                            query: query, latestPerApp: latestPerApp)
    }
}

// MARK: - Prepared release index

/// Parse and validate release histories once on the catalog loader's actor.
/// Page switches and ordinary favorite filtering only read the prepared winners.
struct ReleaseFeedIndex: Sendable {
    private struct DatedVersion: Sendable {
        let offset: Int
        let date: Date
        let id: String
        let channel: VersionChannel
    }

    private struct AppReleases: Sendable {
        let app: RepositoryApp
        let versions: [DatedVersion]
    }

    private let apps: [AppReleases]
    let latestEntries: [ReleaseFeedEntry]

    // MARK: - Date parsing and index preparation

    init(apps: [RepositoryApp]) {
        let normal = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"
        day.isLenient = false
        let prepared = apps.filter { !$0.isSourceOnlyPort }.map { app in
            AppReleases(app: app, versions: app.versions.enumerated().compactMap { offset, version in
                guard CatalogClient.secureURL(version.downloadURL) != nil,
                      let date = fractional.date(from: version.date) ?? normal.date(from: version.date)
                        ?? (version.date.count == 10 ? day.date(from: version.date) : nil) else { return nil }
                return DatedVersion(offset: offset, date: date, id: app.id + "|" + version.id,
                                    channel: VersionChannel(version.releaseChannel))
            })
        }
        self.apps = prepared
        latestEntries = Self.select(prepared, channel: nil, favoriteIDs: nil, query: "", latestPerApp: true)
    }

    // MARK: - Channel favorite and search selection

    func entries(channel: VersionChannel? = nil, favoriteIDs: Set<String>? = nil,
                 query: String = "", latestPerApp: Bool = true) -> [ReleaseFeedEntry] {
        if channel == nil && query.isEmpty && latestPerApp {
            guard let favoriteIDs else { return latestEntries }
            return latestEntries.filter { favoriteIDs.contains($0.app.id) }
        }
        return Self.select(apps, channel: channel, favoriteIDs: favoriteIDs, query: query, latestPerApp: latestPerApp)
    }

    private static func select(_ apps: [AppReleases], channel: VersionChannel?, favoriteIDs: Set<String>?,
                               query: String, latestPerApp: Bool) -> [ReleaseFeedEntry] {
        var seen = Set<String>()
        var newest: [String: ReleaseFeedEntry] = [:]
        var history: [ReleaseFeedEntry] = []
        for prepared in apps {
            let app = prepared.app
            guard favoriteIDs?.contains(app.id) ?? true, query.isEmpty || app.matches(query) else { continue }
            for dated in prepared.versions {
                guard channel == nil || dated.channel == channel, seen.insert(dated.id).inserted else { continue }
                if latestPerApp, let previous = newest[app.id],
                   previous.publishedAt > dated.date || (previous.publishedAt == dated.date && previous.id <= dated.id) {
                    continue
                }
                let entry = ReleaseFeedEntry(app: app, version: app.versions[dated.offset], publishedAt: dated.date)
                if latestPerApp {
                    newest[app.id] = entry
                } else {
                    history.append(entry)
                }
            }
        }
        return (latestPerApp ? Array(newest.values) : history).sorted {
            if $0.publishedAt != $1.publishedAt { return $0.publishedAt > $1.publishedAt }
            return $0.id < $1.id
        }
    }
}
