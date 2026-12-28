import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Release Feed Index Tests

final class ReleaseFeedIndexTests: XCTestCase {

    // MARK: - Test cases

    func testPreparedFeedPreservesDatesChannelsDeduplicationAndTieOrdering() throws {
        let beta = version("beta", date: "2026-10-08T23:00:00-02:00", channel: "beta")
        let apps = try [
            app("one", versions: [version("old", date: "2026-10-01"), beta, beta,
                version("alpha", date: "2026-10-08T12:00:00Z", channel: "alpha"),
                version("invalid", date: "not a date"),
                version("unsafe", date: "2026-10-20", url: "http://example.com/unsafe.ipa"),
                version("credentialed", date: "2026-10-20", url: "https://user:secret@example.com/private.ipa"),
                version("local", date: "2026-10-20", url: "file:///fixture/app.ipa")]),
            app("two", versions: [version("nightly", date: "2026-10-09T00:30:00.000Z", channel: "nightly")]),
            app("three", versions: [version("day", date: "2026-10-09")]),
            app("tie", versions: [version("equal-b", date: "2026-10-07"), version("equal-a", date: "2026-10-07")])
        ]
        let index = ReleaseFeedIndex(apps: apps)
        XCTAssertEqual(index.latestEntries.map(\.version.version), ["beta", "nightly", "day", "equal-a"])
        XCTAssertEqual(index.entries().map(\.id), index.latestEntries.map(\.id))
        XCTAssertEqual(index.entries(latestPerApp: false).map(\.version.version),
                       ["beta", "nightly", "day", "alpha", "equal-a", "equal-b", "old"])
        XCTAssertEqual(index.entries(channel: .release).map(\.version.version), ["day", "equal-a", "old"])
        for channel in VersionChannel.allCases {
            for latest in [true, false] {
                let expected = legacyEntries(apps: apps, channel: channel, latestPerApp: latest)
                let actual = index.entries(channel: channel, latestPerApp: latest)
                XCTAssertEqual(signatures(actual), signatures(expected), "Channel \(channel), latest=\(latest)")
            }
        }
    }

    func testPreparedFeedQueryAndFavoritesPreserveOriginalDuplicateAndProjectMetadataSemantics() throws {
        let sharedOld = version("shared", date: "2026-10-01", url: "https://example.com/shared.ipa")
        let sharedNew = version("shared", date: "2026-10-09", url: "https://example.com/shared.ipa")
        let apps = try [
            app("same", name: "Old Label", developer: "Old Team", versions: [sharedOld]),
            app("same", name: "New Label", developer: "New Team", versions: [sharedNew,
                version("new-only", date: "2026-10-08")]),
            app("project", name: "Project", project: true, versions: [
                version("project-latest", date: "2026-10-10", member: "New Member", bundle: "org.example.new"),
                version("project-old", date: "2026-10-02", member: "Legacy Tunnel", bundle: "org.example.legacy")])
        ]
        let index = ReleaseFeedIndex(apps: apps)
        XCTAssertEqual(index.entries().map(\.version.version), ["project-latest", "new-only"])
        XCTAssertEqual(index.entries(query: "Old Label").map(\.version.version), ["shared"])
        XCTAssertEqual(index.entries(query: "Old Label").first?.app.name, "Old Label")
        XCTAssertEqual(index.entries(query: "New Label").map(\.version.version), ["shared"])
        XCTAssertEqual(index.entries(query: "New Label").first?.publishedAt,
                       legacyEntries(apps: apps, query: "New Label").first?.publishedAt)
        XCTAssertEqual(index.entries(query: "Legacy Tunnel").map(\.version.version), ["project-latest"])
        XCTAssertEqual(index.entries(query: "org.example.legacy").map(\.version.version), ["project-latest"])
        XCTAssertTrue(index.entries(favoriteIDs: []).isEmpty)
        let favorites: [Set<String>?] = [nil, [], ["same"], ["project"]]
        for ids in favorites {
            for query in ["", "old label", "NEW TEAM", "same", "Legacy Tunnel", "org.example.legacy", "  "] {
                for latest in [true, false] {
                    XCTAssertEqual(signatures(index.entries(favoriteIDs: ids, query: query, latestPerApp: latest)),
                                   signatures(legacyEntries(apps: apps, favoriteIDs: ids, query: query, latestPerApp: latest)),
                                   "Query=\(query), favorites=\(String(describing: ids)), latest=\(latest)")
                }
            }
        }
    }

    @MainActor func testPreparedFeedPublishesAtomicallyOffMainAndUnchangedRefreshIsQuiet() async throws {
        let first = try catalogData(version: "1", count: 3)
        let loader = ReleaseIndexFixtureLoader(data: [RepositorySource.builtIn.url: first])
        let catalog = CatalogStore(client: loader, defaults: try preferences())
        await catalog.refreshAndWait()
        XCTAssertEqual(catalog.releaseFeedIndex?.latestEntries.count, 3)
        var publications = 0
        let observer = catalog.$repository.dropFirst().sink { repository in
            guard let repository else { return }
            publications += 1
            XCTAssertEqual(catalog.releaseFeedIndex?.latestEntries.map(\.id),
                           ReleaseFeedIndex(apps: repository.apps).latestEntries.map(\.id),
                           "The prepared feed must already match the repository when its publication reaches a view.")
            XCTAssertTrue(catalog.releaseFeedIndex?.latestEntries.allSatisfy { $0.version.version == "2" } == true)
        }
        defer { observer.cancel() }
        await loader.setData(try catalogData(version: "2", count: 4), for: RepositorySource.builtIn.url)
        await catalog.refreshAndWait()
        XCTAssertEqual(publications, 1)
        var invalidations = 0
        let changes = catalog.objectWillChange.sink { invalidations += 1 }
        defer { changes.cancel() }
        await catalog.refreshAndWait()
        XCTAssertEqual(invalidations, 0, "An unchanged catalog must not replay a prepared feed into the scrolling UI.")
        XCTAssertEqual(publications, 1)
        let preparedOnMain = await loader.preparedOnMainThread
        XCTAssertFalse(preparedOnMain, "Feed date parsing and index preparation must stay on the loader actor.")
    }

    @MainActor func testChangingSourceClearsAndReplacesThePreparedFeedWithoutNetwork() async throws {
        let secondURL = "https://example.com/fixture-second.json"
        let loader = ReleaseIndexFixtureLoader(data: [RepositorySource.builtIn.url: try catalogData(version: "first", count: 2),
                                                     secondURL: try catalogData(version: "second", count: 5)])
        let catalog = CatalogStore(client: loader, defaults: try preferences())
        await catalog.refreshAndWait()
        XCTAssertEqual(catalog.releaseFeedIndex?.latestEntries.count, 2)
        let failures = await catalog.addSources(from: secondURL)
        XCTAssertTrue(failures.isEmpty)
        let source = try XCTUnwrap(catalog.sources.first(where: { $0.url == secondURL }))
        let observer = catalog.$repository.dropFirst().sink { repository in
            if repository == nil {
                XCTAssertNil(catalog.releaseFeedIndex, "A different source must not briefly display the previous source's feed.")
            } else {
                XCTAssertTrue(catalog.releaseFeedIndex?.latestEntries.allSatisfy { $0.version.version == "second" } == true)
            }
        }
        defer { observer.cancel() }
        catalog.selectSource(source)
        XCTAssertNil(catalog.repository)
        XCTAssertNil(catalog.releaseFeedIndex)
        await catalog.refreshAndWait()
        XCTAssertEqual(catalog.releaseFeedIndex?.latestEntries.count, 5)
        XCTAssertTrue(catalog.releaseFeedIndex?.latestEntries.allSatisfy { $0.version.version == "second" } == true)
    }

    @MainActor func testMultipleSourcesAreOptInAndKeepDuplicateAppsDistinctAfterRelaunch() async throws {
        let secondURL = "https://example.com/fixture-second.json"
        let thirdURL = "https://example.com/fixture-third.json"
        let loader = ReleaseIndexFixtureLoader(data: [RepositorySource.builtIn.url: try catalogData(version: "first", count: 1),
                                                     secondURL: try catalogData(version: "second", count: 1),
                                                     thirdURL: try catalogData(version: "third", count: 1)])
        let defaults = try preferences()
        let catalog = CatalogStore(client: loader, defaults: defaults)
        let failures = await catalog.addSources(from: "\(secondURL)\n\(thirdURL)")
        XCTAssertTrue(failures.isEmpty)
        await catalog.refreshAndWait()
        XCTAssertEqual(catalog.appEntries(matching: "App 0").map(\.source.url), [RepositorySource.builtIn.url])

        let second = try XCTUnwrap(catalog.sources.first { $0.url == secondURL })
        catalog.setVisibleSources([RepositorySource.builtIn.id, second.id])
        await catalog.refreshAndWait()
        let entries = catalog.appEntries(matching: "App 0")
        XCTAssertEqual(entries.map(\.app.id), ["org.example.feed-0", "org.example.feed-0"])
        XCTAssertEqual(Set(entries.map(\.id)).count, 2)
        XCTAssertEqual(entries.compactMap { catalog.app(for: $0.id)?.app.latestVersion?.version }, ["first", "second"])
        XCTAssertTrue(catalog.isShowingMultipleSources)

        let restored = CatalogStore(client: loader, defaults: defaults)
        await restored.bootstrap()
        await restored.refreshAndWait()
        XCTAssertEqual(restored.appEntries(matching: "App 0").map(\.id), entries.map(\.id))
        restored.selectSource(second)
        XCTAssertEqual(restored.appEntries(matching: "").map(\.source.url), [secondURL])
        XCTAssertNil(restored.app(for: try XCTUnwrap(entries.first).id))
    }

    @MainActor func testFailedSourceLeavesOtherSourcesVisibleAndCanRecoverOnRefresh() async throws {
        let secondURL = "https://example.com/fixture-second.json"
        let loader = ReleaseIndexFixtureLoader(data: [RepositorySource.builtIn.url: try catalogData(version: "first", count: 1),
                                                     secondURL: try catalogData(version: "second", count: 2)])
        let catalog = CatalogStore(client: loader, defaults: try preferences())
        let failures = await catalog.addSources(from: secondURL)
        XCTAssertTrue(failures.isEmpty)
        let second = try XCTUnwrap(catalog.sources.first { $0.url == secondURL })
        await loader.removeData(for: RepositorySource.builtIn.url)
        catalog.showAllSources()
        await catalog.refreshAndWait()
        XCTAssertTrue(catalog.hasVisibleCatalog)
        XCTAssertEqual(catalog.visibleErrorMessage, String(localized: "Some sources couldn’t refresh."))
        XCTAssertEqual(catalog.appEntries(matching: "").map(\.source.url), [secondURL, secondURL])

        await loader.setData(try catalogData(version: "recovered", count: 1), for: RepositorySource.builtIn.url)
        await catalog.refreshAndWait()
        XCTAssertNil(catalog.visibleErrorMessage)
        XCTAssertEqual(catalog.appEntries(matching: "").count, 3)
        try await catalog.deleteSource(.builtIn)
        XCTAssertEqual(catalog.selectedSourceIDs, [second.id])
        XCTAssertEqual(catalog.repository?.apps.count, 2)
    }

    @MainActor func testReleaseSearchKeepsFavoritesAndMatchingBundleIDsScopedToTheirSource() async throws {
        let secondURL = "https://example.com/second.json"
        let loader = ReleaseIndexFixtureLoader(data: [
            RepositorySource.builtIn.url: try catalogData(version: "one", count: 3),
            secondURL: try catalogData(version: "two", count: 3)
        ])
        let catalog = CatalogStore(client: loader, defaults: try preferences())
        _ = await catalog.addSources(from: secondURL)
        catalog.showAllSources()
        await catalog.refreshAndWait()
        let all = ReleaseFeedRequest(catalogs: catalog.visibleCatalogs, favorites: nil, query: "APP 1")
        let matches = try await all.load()
        XCTAssertEqual(Set(matches.map(\.id)).count, 2)
        XCTAssertEqual(matches.map(\.id), matches.map(\.id).sorted())
        let favorites = ReleaseFeedRequest(catalogs: catalog.visibleCatalogs,
            favorites: [FavoritesStore.key(source: secondURL, appID: "org.example.feed-1")], query: "App 1")
        let saved = try await favorites.load()
        XCTAssertEqual(saved.map(\.source.url), [secondURL])
        XCTAssertEqual(saved.map(\.entry.version.version), ["two"])
        XCTAssertFalse(favorites.canReuseRows(from: all))
        catalog.selectSource(.builtIn)
        let single = ReleaseFeedRequest(catalogs: catalog.visibleCatalogs, favorites: nil, query: "APP 1")
        XCTAssertFalse(single.canReuseRows(from: all))
        let singleRows = try await single.load()
        XCTAssertEqual(singleRows.map(\.entry.version.version), ["one"])
    }

    func testTwentyThousandVersionsColdPreparationAndTwentyHotLookupsTiming() throws {
        let apps = try largeCatalogApps()
        XCTAssertEqual(apps.count, 100)
        XCTAssertEqual(apps.reduce(0) { $0 + $1.versions.count }, 20_000)
        let baselineStart = ProcessInfo.processInfo.systemUptime
        let baseline = legacyEntries(apps: apps)
        let baselineMilliseconds = (ProcessInfo.processInfo.systemUptime - baselineStart) * 1_000
        var coldMilliseconds: [Double] = []
        var prepared: ReleaseFeedIndex?
        for _ in 0..<3 {
            let start = ProcessInfo.processInfo.systemUptime
            let next = ReleaseFeedIndex(apps: apps)
            coldMilliseconds.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
            XCTAssertEqual(signatures(next.latestEntries), signatures(baseline))
            prepared = next
        }
        let index = try XCTUnwrap(prepared)
        let favorites = Set(apps.prefix(50).map(\.id))
        let queries = ["", "App 5", "org.example.feed-9", "Developer 7"]
        var hotMilliseconds: [Double] = []
        var checksum = 0
        for _ in 0..<5 {
            let start = ProcessInfo.processInfo.systemUptime
            for lookup in 0..<20 {
                checksum += index.entries(favoriteIDs: lookup.isMultiple(of: 2) ? nil : favorites,
                                          query: queries[lookup % queries.count]).count
            }
            hotMilliseconds.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
        }
        XCTAssertGreaterThan(checksum, 0)
        XCTAssertTrue((coldMilliseconds + hotMilliseconds + [baselineMilliseconds]).allSatisfy { $0.isFinite && $0 >= 0 })
        let coldMedian = coldMilliseconds.sorted()[coldMilliseconds.count / 2]
        let hotMedian = hotMilliseconds.sorted()[hotMilliseconds.count / 2]
        let attachment = XCTAttachment(string: "Synthetic fixture: 100 apps, 20,000 versions; decode excluded.\nLegacy reference full-feed pass: \(baselineMilliseconds) ms.\nCold prepared-index construction median (3): \(coldMedian) ms.\nTwenty hot mixed default/query/favorites lookups median (5 batches): \(hotMedian) ms.\nCold samples: \(coldMilliseconds)\nHot samples: \(hotMilliseconds)\nThese are host/build-specific observations, not an iPhone FPS guarantee or a flaky absolute time budget.")
        attachment.name = "Release feed cold preparation versus cached UI lookup timings"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Fixtures and helpers

    private func version(_ label: String, date: String, channel: String = "release", url: String? = nil,
                         member: String? = nil, bundle: String? = nil) -> [String: Any] {
        var object: [String: Any] = ["version": label, "date": date, "releaseChannel": channel,
            "downloadURL": url ?? "https://example.com/\(label).ipa", "size": 100]
        if let member { object["sourceAppName"] = member }
        if let bundle { object["ipaBundleIdentifier"] = bundle }
        return object
    }

    private func app(_ id: String, name: String? = nil, developer: String = "Developer", project: Bool = false,
                     versions: [[String: Any]]) throws -> RepositoryApp {
        let object: [String: Any] = ["name": name ?? id, "bundleIdentifier": id, "developerName": developer,
                                   "iconURL": "", "githubProjectCard": project, "versions": versions]
        return try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func catalogData(version: String, count: Int) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["name": "Fixture", "identifier": "release-feed-fixture",
            "apps": (0..<count).map { index in
                ["name": "App \(index)", "bundleIdentifier": "org.example.feed-\(index)", "developerName": "Developer",
                 "iconURL": "", "versions": [self.version(version, date: "2026-10-20")]]
            }])
    }

    private func largeCatalogApps() throws -> [RepositoryApp] {
        var objects: [[String: Any]] = []
        for appIndex in 0..<100 {
            let versions: [[String: Any]] = (0..<200).map { index in
                let day = String(format: "%02d", index % 28 + 1)
                let date = index % 3 == 0 ? "2026-09-\(day)" : (index % 3 == 1
                    ? "2026-09-\(day)T12:00:00Z" : "2026-09-\(day)T12:00:00.123Z")
                return version("version-\(index)", date: date, channel: index.isMultiple(of: 3) ? "beta" : "release",
                               url: "https://example.com/\(appIndex)/\(index).ipa")
            }
            objects.append(["name": "App \(appIndex)", "bundleIdentifier": "org.example.feed-\(appIndex)",
                            "developerName": "Developer \(appIndex % 10)", "iconURL": "", "versions": versions])
        }
        return try JSONDecoder().decode(Repository.self, from: JSONSerialization.data(withJSONObject: [
            "name": "Large Fixture", "identifier": "large-feed-fixture", "apps": objects])).apps
    }

    private func signatures(_ entries: [ReleaseFeedEntry]) -> [String] {
        entries.map { "\($0.id)|\($0.app.name)|\($0.publishedAt.timeIntervalSinceReferenceDate)" }
    }

    private func preferences() throws -> UserDefaults {
        let suite = "ryp0-release-index-tests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    /// Frozen pre-index semantics, independent of the production index under test.
    private func legacyEntries(apps: [RepositoryApp], channel: VersionChannel? = nil,
        favoriteIDs: Set<String>? = nil, query: String = "", latestPerApp: Bool = true) -> [ReleaseFeedEntry] {
        let normal = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX"); day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"; day.isLenient = false
        var seen = Set<String>(), seenApps = Set<String>()
        return apps.filter {
            (favoriteIDs == nil || favoriteIDs!.contains($0.id)) && (query.isEmpty || $0.matches(query))
        }.flatMap { app in
            app.versions.compactMap { version -> ReleaseFeedEntry? in
                guard channel == nil || VersionChannel(version.releaseChannel) == channel,
                      CatalogClient.secureURL(version.downloadURL) != nil,
                      let date = fractional.date(from: version.date) ?? normal.date(from: version.date)
                        ?? (version.date.count == 10 ? day.date(from: version.date) : nil) else { return nil }
                let entry = ReleaseFeedEntry(app: app, version: version, publishedAt: date)
                return seen.insert(entry.id).inserted ? entry : nil
            }
        }.sorted {
            $0.publishedAt != $1.publishedAt ? $0.publishedAt > $1.publishedAt : $0.id < $1.id
        }.filter { !latestPerApp || seenApps.insert($0.app.id).inserted }
    }
}

// MARK: - Release Index Fixture Loader

actor ReleaseIndexFixtureLoader: CatalogLoading {
    private var data: [String: Data]
    private(set) var preparedOnMainThread = false

    init(data: [String: Data]) { self.data = data }

    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? { nil }
    func fetchSnapshot(for source: RepositorySource) throws -> CatalogSnapshot {
        guard let bytes = data[source.url] else { throw RepositoryError.invalidCatalog }
        preparedOnMainThread = preparedOnMainThread || Thread.isMainThread
        return CatalogSnapshot(repository: try JSONDecoder().decode(Repository.self, from: bytes), data: bytes)
    }
    func fetchCatalog(for source: RepositorySource) throws -> Repository { try fetchSnapshot(for: source).repository }
    func setData(_ bytes: Data, for url: String) { data[url] = bytes }
    func removeData(for url: String) { data.removeValue(forKey: url) }
    func storeCommittedCatalog(_ bytes: Data, for source: RepositorySource) { data[source.url] = bytes }
    func clearCache() {}
    func importLocalCatalog(_ data: Data) throws -> LocalCatalogImport { throw RepositoryError.invalidCatalog }
    func localCatalogData(for source: RepositorySource) throws -> Data { throw RepositoryError.invalidCatalog }
    func removeLocalCatalog(for source: RepositorySource) throws { throw RepositoryError.invalidCatalog }
}
