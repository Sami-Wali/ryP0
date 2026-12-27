import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Favorites And Releases

extension LibraryFeatureTests {

    // MARK: - Fixtures and helpers

    private func app(_ id: String, versions: [[String: Any]]) throws -> RepositoryApp {
        let data = try JSONSerialization.data(withJSONObject: ["name": id, "bundleIdentifier": id,
            "developerName": "Example", "iconURL": "https://example.com/icon.png", "versions": versions])
        return try JSONDecoder().decode(RepositoryApp.self, from: data)
    }
    private func version(_ name: String, date: String, channel: String) -> [String: Any] {
        ["version": name, "date": date, "releaseChannel": channel,
         "downloadURL": "https://example.com/\(name).ipa", "size": 4]
    }

    // MARK: - Test cases

    @MainActor func testFavoritesPersistAndAreIsolatedBySource() throws {
        let suite = "ryp0-tests-favorites-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FavoritesStore(defaults: defaults)
        store.toggle("com.example.app", source: "https://one.test/repo.json")
        XCTAssertTrue(store.contains("com.example.app", source: "https://one.test/repo.json"))
        XCTAssertFalse(store.contains("com.example.app", source: "https://two.test/repo.json"))
        XCTAssertTrue(FavoritesStore(defaults: defaults).contains("com.example.app", source: "https://one.test/repo.json"))
        store.toggle("com.example.app", source: "https://one.test/repo.json")
        XCTAssertTrue(store.keys.isEmpty)
    }

    @MainActor func testFavoritesFilterKeepsCatalogOrderAndRespectsSearchCategoryAndSource() throws {
        let suite = "ryp0-tests-favorites-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FavoritesStore(defaults: defaults)
        let data = Data("""
        {"name":"Sample","identifier":"sample","apps":[
          {"name":"First","bundleIdentifier":"first","developerName":"Example",
           "iconURL":"https://example.com/icon.png","category":"Games","versions":[]},
          {"name":"Second","bundleIdentifier":"second","developerName":"Example",
           "iconURL":"https://example.com/icon.png","category":"Tools","versions":[]},
          {"name":"Third","bundleIdentifier":"third","developerName":"Example",
           "iconURL":"https://example.com/icon.png","category":"Games","versions":[]}
        ]}
        """.utf8)
        let repository = try JSONDecoder().decode(Repository.self, from: data)
        let index = CatalogBrowseIndex(repository: repository)
        let source = "https://one.test/repo.json"

        XCTAssertTrue(store.favorites(in: repository.apps, source: source).isEmpty)
        store.toggle("third", source: source)
        store.toggle("first", source: source)
        store.toggle("second", source: "https://two.test/repo.json")
        XCTAssertEqual(store.favorites(in: repository.apps, source: source).map(\.id), ["first", "third"])
        XCTAssertEqual(store.favorites(in: index.apps(in: "Games", matching: "THIRD"), source: source).map(\.id), ["third"])
        XCTAssertTrue(store.favorites(in: index.apps(in: "Tools", matching: ""), source: source).isEmpty)
        XCTAssertEqual(store.favorites(in: repository.apps, source: "https://two.test/repo.json").map(\.id), ["second"])
        store.toggle("first", source: source)
        XCTAssertEqual(store.favorites(in: repository.apps, source: source).map(\.id), ["third"])
    }

    func testReleaseFeedSortsRealDatesFiltersChannelsAndDeduplicates() throws {
        let apps = try [app("one", versions: [
            version("old", date: "2026-10-01", channel: "release"),
            version("beta", date: "2026-10-08T23:00:00-02:00", channel: "beta"),
            version("beta", date: "2026-10-08T23:00:00-02:00", channel: "beta"),
            version("invalid", date: "not a date", channel: "release")]),
            app("two", versions: [version("nightly", date: "2026-10-09T00:30:00.000Z", channel: "nightly")])]
        XCTAssertEqual(ReleaseFeedEntry.entries(apps: apps).map(\.version.version), ["beta", "nightly"])
        XCTAssertEqual(ReleaseFeedEntry.entries(apps: apps, latestPerApp: false).map(\.version.version), ["beta", "nightly", "old"])
        XCTAssertEqual(ReleaseFeedEntry.entries(apps: apps, channel: .release).map(\.version.version), ["old"])
        XCTAssertEqual(ReleaseFeedEntry.entries(apps: apps, favoriteIDs: ["two"]).map(\.version.version), ["nightly"])
        XCTAssertTrue(ReleaseFeedEntry.entries(apps: apps, favoriteIDs: []).isEmpty)
        XCTAssertEqual(ReleaseFeedEntry.entries(apps: apps, query: "TWO").count, 1)
    }

    func testActionsCommitUsesShortDisplayVersionWithoutChangingStoredVersion() throws {
        let sha = "4dbe0f9a626de801184a42c0be8d2cb105058e3d"
        let item = try app("actions", versions: [version(sha, date: "2026-10-09", channel: "actions")])
        let actionsVersion = try XCTUnwrap(item.versions.first)
        XCTAssertEqual(actionsVersion.version, sha)
        XCTAssertEqual(actionsVersion.displayVersion, "4dbe0f9")
        XCTAssertEqual(AppVersion.displayVersion(sha, releaseChannel: "release"), sha)
        XCTAssertEqual(AppVersion.displayVersion("nightly", releaseChannel: "actions"), "nightly")
    }

    // MARK: - Fixtures and helpers

    private func updateEntry(name: String = "The Simpsons Game", tag: String = "0.2.4",
                             channel: String = "release", notes: String? = nil) throws -> ReleaseFeedEntry {
        var release = version(tag, date: "2026-10-08", channel: channel)
        release["localizedDescription"] = notes
        let data = try JSONSerialization.data(withJSONObject: [
            "name": name, "bundleIdentifier": name, "developerName": "Example",
            "iconURL": "", "versions": [release]
        ])
        let app = try JSONDecoder().decode(RepositoryApp.self, from: data)
        return try XCTUnwrap(ReleaseFeedEntry.entries(apps: [app]).first)
    }

    // MARK: - Test cases

    func testUpdatePatchNotesComeFromTheSelectedReleaseAndIgnoreBlankContent() throws {
        for notes in [nil, "", " \n\t "] as [String?] {
            XCTAssertNil(try updateEntry(notes: notes).patchNotes)
        }
        let notes = "First release.\n\nImproved performance.\nFixed controller input."
        XCTAssertEqual(try updateEntry(notes: " \n" + notes + "\n ").patchNotes, notes)
        XCTAssertEqual(try updateEntry(tag: "0.2.3", notes: "Older release notes").patchNotes,
                       "Older release notes")
    }

    @MainActor func testReleaseUpdateCardFitsLongNamesTagsAndAccessibilityText() throws {
        let entry = try updateEntry(name: "The Simpsons Game — Experimental Edition",
                                    tag: "nightly-experimental-20261008-build-123456789",
                                    notes: String(repeating: "Complete patch notes.\n", count: 100))
        for scheme: ColorScheme in [.light, .dark] {
            for direction: LayoutDirection in [.leftToRight, .rightToLeft] {
                for fontSize: DynamicTypeSize in [.large, .accessibility3] {
                    for width: CGFloat in [280, 320, 353, 393] {
                        let host = UIHostingController(rootView: ReleaseUpdateCard(entry: entry, onShowNotes: {})
                            .padding(16)
                            .environment(\.dynamicTypeSize, fontSize)
                            .environment(\.layoutDirection, direction)
                            .environment(\.colorScheme, scheme))
                        let size = host.sizeThatFits(in: CGSize(width: width, height: 2000))
                        XCTAssertEqual(size.width, width, accuracy: 0.5)
                        XCTAssertGreaterThan(size.height, 120)
                        XCTAssertLessThan(size.height, 1200, "Show notes on demand, not inside the card")
                    }
                }
            }
        }
    }

    @MainActor func testReleaseUpdateCardOnlyAddsFooterWhenPatchNotesExist() throws {
        let empty = try updateEntry(notes: " \n ")
        let filled = try updateEntry(notes: "Updated the emulator core.")
        func height(_ entry: ReleaseFeedEntry) -> CGFloat {
            let host = UIHostingController(rootView: ReleaseUpdateCard(entry: entry, onShowNotes: {})
                .environment(\.dynamicTypeSize, .large))
            return host.sizeThatFits(in: CGSize(width: 320, height: 800)).height
        }
        XCTAssertGreaterThanOrEqual(height(filled) - height(empty), 44)
    }

    @MainActor func testSeparateUpdateCardsAndPatchNotesPreview() async throws {
        let entries = try [updateEntry(name: "Husk", tag: "1.1.0"),
                           updateEntry(notes: "First release, with improved controller support and performance."),
                           updateEntry(name: "ARMSX2 (Nightly)", tag: "Nightly-2026.10.08", channel: "nightly",
                                       notes: "Updated the emulator core.")]
        for appearance in [AppAppearance.light, .dark, .winter] {
            let scheme = appearance.colorScheme ?? .light
            let host = UIHostingController(rootView: NavigationStack {
                List {
                    ForEach(entries) { entry in
                        Section {
                            ReleaseUpdateCard(entry: entry, onShowNotes: {})
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }
                }
                .listStyle(.insetGrouped).listSectionSpacing(12)
                .modifier(AppThemedScreen())
                .navigationTitle("New Releases")
            }.environment(\.colorScheme, scheme).environment(\.appVisualTheme, appearance.visualTheme).tint(.teal))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(200))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Separate update cards - \(appearance)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-update-cards-\(appearance).png"))
        }
        let notes = UIHostingController(rootView: ReleasePatchNotesSheet(entry: entries[1]))
        let size = notes.sizeThatFits(in: CGSize(width: 320, height: 600))
        XCTAssertEqual(size.width, 320, accuracy: 0.5)
        XCTAssertLessThanOrEqual(size.height, 600)
    }

    @MainActor func testUpdatesHeaderSpacingAndMarginsPreview() async throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "name": "ryP0", "identifier": "updates-layout", "apps": [[
                "name": "Example App", "bundleIdentifier": "com.example.updates-layout",
                "developerName": "Example", "iconURL": "", "versions": [[
                    "version": "1.0", "date": "2026-10-10", "releaseChannel": "release",
                    "downloadURL": "https://example.com/app.ipa", "size": 100,
                    "localizedDescription": "Updated the app."
                ]]
            ]]
        ])
        let suite = "ryp0-updates-layout-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data), defaults: defaults)
        await catalog.refreshAndWait()
        let repository = try XCTUnwrap(catalog.repository)
        XCTAssertEqual(ReleaseFeedEntry.entries(apps: repository.apps, favoriteIDs: nil, query: "").count, 1)

        for scheme: ColorScheme in [.light, .dark] {
            let host = UIHostingController(rootView: TabView {
                UpdatesScreen().environmentObject(catalog)
                    .tabItem { Label("Updates", systemImage: "clock.arrow.circlepath") }
            }.environment(\.colorScheme, scheme).tint(.teal))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Updates header margins and spacing - \(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
            func descendants(of view: UIView) -> [UIView] {
                [view] + view.subviews.flatMap { descendants(of: $0) }
            }
            let views = descendants(of: host.view)
            for view in views where view is UISearchTextField || view is UISegmentedControl || view is UICollectionViewCell {
                print("Updates layout: \(type(of: view)) \(view.convert(view.bounds, to: window))")
            }
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-updates-spacing-\(scheme).png"))
        }
    }
}
