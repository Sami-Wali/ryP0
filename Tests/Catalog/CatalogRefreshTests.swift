import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Catalog Refresh Tests

final class CatalogRefreshTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func data(version: String, count: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "name": "ryP0", "identifier": "test-source", "categories": ["Tools"],
            "apps": (0..<count).map { index in [
                "name": "App \(index)", "bundleIdentifier": "com.example.app\(index)",
                "developerName": "Example", "category": "Tools",
                "iconURL": "https://example.com/icon\(index).png",
                "versions": [["version": version, "date": "2026-10-10",
                    "downloadURL": "https://example.com/app\(index).ipa", "size": 100]]
            ] }
        ], options: [.sortedKeys])
    }

    @MainActor private func store(_ loader: CatalogFixtureLoader) -> CatalogStore {
        let defaults = UserDefaults(suiteName: "ryp0-refresh-tests-\(UUID())")!
        return CatalogStore(client: loader, defaults: defaults)
    }

    // MARK: - Test cases

    func testCompactTabHeaderIsLimitedToRegularIPadWithTopTabs() {
        XCTAssertTrue(AppTabHeaderLayout.prefersCompactTitle(isPad: true, sizeClass: .regular, hasTopTabs: true))
        XCTAssertFalse(AppTabHeaderLayout.prefersCompactTitle(isPad: true, sizeClass: .compact, hasTopTabs: true))
        XCTAssertFalse(AppTabHeaderLayout.prefersCompactTitle(isPad: true, sizeClass: .regular, hasTopTabs: false))
        XCTAssertFalse(AppTabHeaderLayout.prefersCompactTitle(isPad: false, sizeClass: .regular, hasTopTabs: true))
        XCTAssertFalse(AppTabHeaderLayout.prefersCompactTitle(isPad: true, sizeClass: nil, hasTopTabs: true))
    }

    func testModernIPadTabsKeepNativeLargeTitle() {
        XCTAssertFalse(AppTabHeaderLayout.prefersCompactTitle(isPad: true, sizeClass: .regular,
                                                              hasTopTabs: true, usesModernTabs: true))
        XCTAssertFalse(AppTabHeaderLayout.prefersCompactTitle(isPad: false, sizeClass: .compact,
                                                              hasTopTabs: false, usesModernTabs: false))
    }

    @MainActor func testUnchangedPullRefreshDoesNotInvalidateOrReplayTheVisibleCatalog() async throws {
        let loader = CatalogFixtureLoader(cached: try data(version: "old"), fresh: try data(version: "new", count: 500))
        let catalog = store(loader)
        await catalog.refreshAndWait()
        XCTAssertEqual(catalog.repository?.apps.first?.latestVersion?.version, "new")
        var invalidations = 0
        let observer = catalog.objectWillChange.sink { invalidations += 1 }
        defer { observer.cancel() }
        for _ in 0..<3 { await catalog.refreshAndWait() }
        let cachedReads = await loader.cachedReads
        let fetches = await loader.fetches
        let preparedOnMain = await loader.preparedOnMainThread
        XCTAssertEqual(cachedReads, 1, "Disk cache is only a cold-start fallback, not a refresh animation step")
        XCTAssertEqual(fetches, 4)
        XCTAssertEqual(invalidations, 0, "Unchanged pulls must not trigger list diffing or rebuild 500 rows")
        XCTAssertEqual(catalog.browseIndex?.apps(in: "Tools", matching: "").count, 500)
        XCTAssertFalse(preparedOnMain, "Catalog decoding/hash/index preparation must stay off the scrolling thread")
        XCTAssertFalse(catalog.isLoading)
        XCTAssertFalse(catalog.isRefreshing)
    }

    @MainActor func testCatalogListingReuseSearchAndInvalidation() async throws {
        let loader = CatalogFixtureLoader(cached: nil, fresh: try data(version: "1", count: 150))
        let catalog = store(loader)
        await catalog.refreshAndWait()
        let first = catalog.listing(in: nil)
        XCTAssertTrue(first === catalog.listing(in: nil))
        let category = catalog.listing(in: "Tools")
        XCTAssertTrue(first === catalog.listing(in: nil))
        XCTAssertTrue(category === catalog.listing(in: "Tools"))
        XCTAssertTrue(first.entries[0].card === category.entries[0].card)
        XCTAssertTrue(first.entries[0].card === catalog.app(for: first.entries[0].id)?.card)
        let matches = try await first.search("  APP 149 ")
        XCTAssertEqual(matches.map(\.app.name), ["App 149"])
        XCTAssertTrue(matches.first?.card === first.entries.last?.card)
        await catalog.refreshAndWait()
        XCTAssertTrue(first === catalog.listing(in: nil))

        await loader.setFresh(try data(version: "2", count: 2))
        await catalog.refreshAndWait()
        let second = catalog.listing(in: nil)
        XCTAssertFalse(first === second)
        XCTAssertFalse(category === catalog.listing(in: "Tools"))
        XCTAssertEqual(second.entries.count, 2)
        XCTAssertEqual(first.entries.first?.id, second.entries.first?.id)
        XCTAssertFalse(first.entries.first?.card === second.entries.first?.card)
        XCTAssertEqual(second.entries.first?.card.displayVersion, "2")
        XCTAssertTrue(catalog.listing(in: "No such category").entries.isEmpty)
        XCTAssertEqual(catalog.listing(in: "Tools").entries.count, 2)
    }

    func testPreparedCardsPreserveDisplayIdentityAndPortClassification() throws {
        let data = Data(#"""
        {"name":"Demo","identifier":"demo","apps":[
          {"name":"Build","bundleIdentifier":"example.build","developerName":"Dev","iconURL":"",
           "category":" Ports ","githubURL":"https://github.com/example/repo","versions":[]},
          {"name":"Download","bundleIdentifier":"example.project","developerName":"Dev","iconURL":"",
           "category":"ports","subtitle":"  ","localizedDescription":"  A test app  ","githubProjectCard":true,
           "versions":[
            {"version":"1","date":"2026-10-01","size":1,"downloadURL":"https://example.com/old.ipa"},
            {"version":"2","date":"2026-10-02","size":1,"downloadURL":"https://example.com/new.ipa",
             "ipaBundleIdentifier":"example.package"}]}
        ]}
        """#.utf8)
        let repository = try JSONDecoder().decode(Repository.self, from: data)
        let index = CatalogBrowseIndex(repository: repository)
        let cards = index.cards(in: "PORTS")
        XCTAssertEqual(cards.map(\.index), [0, 1])
        XCTAssertEqual(cards[0].category, "Ports")
        XCTAssertTrue(cards[0].isSourceOnlyPort)
        XCTAssertNil(cards[0].displayVersion)
        XCTAssertEqual(cards[1].portSection, .readyIPA)
        XCTAssertEqual(cards[1].displayVersion, "2")
        XCTAssertEqual(cards[1].bundleID, "example.package")
        XCTAssertEqual(cards[1].subtitle, "A test app")
    }

    @MainActor func testSupersededSearchIsCancelledAndEmptyQueryRestoresAllRows() async throws {
        let catalog = store(CatalogFixtureLoader(cached: nil, fresh: try data(version: "1", count: 150)))
        await catalog.refreshAndWait()
        let listing = catalog.listing(in: nil)
        let stale = Task { @MainActor in try await listing.search("App 1") }
        // Both calls are on the main actor. Cancellation happens before the first
        // task can run, independent of the test device's scheduler speed.
        stale.cancel()
        do {
            _ = try await stale.value
            XCTFail("A superseded query must not publish results.")
        } catch is CancellationError {}
        let newest = try await listing.search("App 148")
        XCTAssertEqual(newest.map(\.index), [148])
        let cleared = try await listing.search("   ")
        XCTAssertEqual(cleared.map(\.id), listing.entries.map(\.id))
    }

    @MainActor func testInstallerSearchRequiresBothDownloadAndPackageIdentity() async throws {
        let bytes = Data(#"""
        {"name":"Search","identifier":"search","apps":[
          {"name":"Demo A","bundleIdentifier":"org.example.a","developerName":"Dev","iconURL":"",
           "versions":[{"version":"1","date":"2026-10-10","size":100,"downloadURL":"https://example.com/a.ipa"}]},
          {"name":"Demo B","bundleIdentifier":"org.example.b","developerName":"Dev","iconURL":"",
           "versions":[{"version":"1","date":"2026-10-10","size":100,"downloadURL":"http://example.com/b.ipa"}]},
          {"name":"Demo C","bundleIdentifier":"org.example.c","developerName":"Dev","iconURL":"","githubProjectCard":true,
           "versions":[{"version":"1","date":"2026-10-10","size":100,"downloadURL":"https://example.com/c.ipa"}]}
        ]}
        """#.utf8)
        let catalog = store(CatalogFixtureLoader(cached: nil, fresh: bytes))
        await catalog.refreshAndWait()
        let listing = catalog.listing(in: nil)
        let regular = try await listing.search("demo")
        let installable = try await listing.search("demo", installableOnly: true)
        XCTAssertEqual(regular.count, 3)
        XCTAssertEqual(installable.map(\.app.name), ["Demo A"])
    }

    @MainActor func testChangedCatalogPublishesOnePreparedSnapshotWithMatchingIndex() async throws {
        let original = try data(version: "1")
        let loader = CatalogFixtureLoader(cached: original, fresh: original)
        let catalog = store(loader)
        await catalog.refreshAndWait()
        await loader.setFresh(try data(version: "2", count: 2))
        var versions: [String] = []
        var invalidations = 0
        let changes = catalog.objectWillChange.sink { invalidations += 1 }
        let observer = catalog.$repository.dropFirst().sink { value in
            versions.append(value?.apps.first?.latestVersion?.version ?? "nil")
            XCTAssertEqual(catalog.browseIndex?.apps.count, value?.apps.count)
            XCTAssertEqual(catalog.browseIndex?.apps.first?.latestVersion?.version, value?.apps.first?.latestVersion?.version)
        }
        defer { observer.cancel(); changes.cancel() }
        await catalog.refreshAndWait()
        XCTAssertEqual(versions, ["2"])
        XCTAssertEqual(invalidations, 1)
        XCTAssertNil(catalog.errorMessage)
    }

    @MainActor func testProgrammaticAndPullRefreshShareOneInFlightRequest() async throws {
        let original = try data(version: "1")
        let loader = CatalogFixtureLoader(cached: original, fresh: original)
        let catalog = store(loader)
        await catalog.refreshAndWait()
        let started = expectation(description: "Refresh request started")
        await loader.pauseNextFetch { started.fulfill() }
        catalog.refresh()
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(catalog.isRefreshing)
        catalog.refresh()
        catalog.refresh()
        let joined = expectation(description: "Pull joined the programmatic refresh")
        let waiter = Task { @MainActor in
            joined.fulfill()
            await catalog.refreshAndWait()
        }
        await fulfillment(of: [joined], timeout: 2)
        await loader.resume()
        await waiter.value
        let fetches = await loader.fetches
        XCTAssertEqual(fetches, 2, "Initial load plus one shared refresh, not repeated cancellations")
        XCTAssertFalse(catalog.isRefreshing)
    }

    @MainActor func testOfflineRefreshPreservesTheCurrentListInsteadOfRollingBackToDisk() async throws {
        let loader = CatalogFixtureLoader(cached: try data(version: "old"), fresh: try data(version: "new"))
        let catalog = store(loader)
        await catalog.refreshAndWait()
        await loader.failNextFetch()
        await catalog.refreshAndWait()
        let cachedReads = await loader.cachedReads
        XCTAssertEqual(cachedReads, 1)
        XCTAssertEqual(catalog.repository?.apps.first?.latestVersion?.version, "new")
        XCTAssertEqual(catalog.browseIndex?.apps.first?.latestVersion?.version, "new")
        XCTAssertNotNil(catalog.errorMessage)
        XCTAssertFalse(catalog.isRefreshing)
    }


    @MainActor func testCompactTabHeaderUsesNativeInlineTitleLikeUpdates() async throws {
        let loader = CatalogFixtureLoader(cached: nil, fresh: try data(version: "1", count: 30))
        let catalog = store(loader)
        await catalog.refreshAndWait()
        let host = UIHostingController(rootView: AppsScreen(liveContainer: LiveContainerSession(homePath: nil))
            .environmentObject(catalog)
            .environment(\.appVisualTheme, .standard)
            .environment(\.appCompactTabHeader, true))
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(650))
        host.view.layoutIfNeeded()

        func findNavigation(_ controller: UIViewController) -> UINavigationController? {
            if let navigation = controller as? UINavigationController { return navigation }
            return controller.children.lazy.compactMap { findNavigation($0) }.first
        }
        let navigation = try XCTUnwrap(findNavigation(host))
        let item = try XCTUnwrap(navigation.topViewController?.navigationItem)
        XCTAssertFalse((item.title ?? "").isEmpty, "The navigation item owns the catalog title.")
        XCTAssertEqual(item.largeTitleDisplayMode, .never, "The top-tab layout must not allocate an additional large-title row.")
    }

    @MainActor func testAppsNativeLargeTitleCollapsesAndProgrammaticRefreshPreservesLayout() async throws {
        for (theme, count) in [(AppVisualTheme.standard, 80), (.ios3, 1), (.standard, 0), (.aurora, 20), (.orbit, 20)] {
            let original = try data(version: "1", count: count)
            let loader = CatalogFixtureLoader(cached: nil, fresh: original)
            let catalog = store(loader)
            await catalog.refreshAndWait()
            let host = UIHostingController(rootView: AppsScreen(liveContainer: LiveContainerSession(homePath: nil))
                .environmentObject(catalog)
                .environment(\.appVisualTheme, theme).preferredColorScheme(theme == .ios3 ? .light : .dark))
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(650))
            host.view.layoutIfNeeded()

            func refreshScrolls(_ view: UIView) -> [UIScrollView] {
                let own = (view as? UIScrollView).flatMap { $0.refreshControl == nil ? nil : $0 }.map { [$0] } ?? []
                return own + view.subviews.flatMap { refreshScrolls($0) }
            }
            let scrolls = refreshScrolls(host.view)
            XCTAssertEqual(scrolls.count, 1, "One native refresh control must own the pull gesture")
            let scroll = try XCTUnwrap(scrolls.first)
            func findNavigation(_ controller: UIViewController) -> UINavigationController? {
                if let navigation = controller as? UINavigationController { return navigation }
                return controller.children.lazy.compactMap { findNavigation($0) }.first
            }
            let navigation = try XCTUnwrap(findNavigation(host))
            let item = try XCTUnwrap(navigation.topViewController?.navigationItem)
            XCTAssertTrue(item.leftBarButtonItems?.isEmpty ?? true,
                          "The standalone Apps header should have no leading refresh button.")
            let titleMode = navigation.topViewController?.navigationItem.largeTitleDisplayMode
            XCTAssertEqual(titleMode, theme == .ios3 ? .never : .always,
                           "Apple must own the large title transition; classic keeps its compact title")
            XCTAssertEqual(navigation.topViewController?.navigationItem.title, "ryP0",
                           "Keep a single native navigation title rather than toggling a content-title copy")
            XCTAssertTrue(scroll is UICollectionView || scroll is UITableView,
                          "One native list must own the large title, app rows, and refresh layout")
            XCTAssertTrue(scroll.alwaysBounceVertical, "Pull to refresh must also work with an empty or short catalog")
            let control = try XCTUnwrap(scroll.refreshControl)
            let top = -scroll.adjustedContentInset.top
            let restingBarHeight = navigation.navigationBar.frame.height
            if theme != .ios3 {
                XCTAssertTrue(navigation.navigationBar.prefersLargeTitles)
                if count >= 20 {
                    for distance: CGFloat in [160, 1200] {
                        scroll.setContentOffset(CGPoint(x: 0, y: top + distance), animated: true)
                        try await Task.sleep(for: .milliseconds(500))
                        host.view.layoutIfNeeded()
                        XCTAssertEqual(navigation.topViewController?.navigationItem.title, "ryP0",
                                       "The same native title remains set throughout the system transition")
                        XCTAssertLessThan(navigation.navigationBar.frame.height, restingBarHeight - 20,
                                          "The native navigation bar must collapse while browsing")
                        XCTAssertEqual(navigation.topViewController?.navigationItem.largeTitleDisplayMode, .always)
                    }
                    let collapsedImage = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                        host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                    }
                    try XCTUnwrap(collapsedImage.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-apps-native-title-collapsed-\(theme).png"))
                    scroll.setContentOffset(CGPoint(x: 0, y: top), animated: true)
                    try await Task.sleep(for: .milliseconds(500))
                    host.view.layoutIfNeeded()
                    XCTAssertEqual(navigation.navigationBar.frame.height, restingBarHeight, accuracy: 2,
                                   "Returning to the top must restore the system large title")
                }
            }
            // Like Updates, a pull reveals the system search drawer. Compare
            // refreshes against that expanded state, not the initial hidden drawer.
            let searchController = try XCTUnwrap(item.searchController)
            XCTAssertTrue(item.hidesSearchBarWhenScrolling)
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top - 80), animated: true)
            try await Task.sleep(for: .milliseconds(400))
            host.view.layoutIfNeeded()
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: true)
            try await Task.sleep(for: .milliseconds(400))
            host.view.layoutIfNeeded()
            let restingTopInset = scroll.adjustedContentInset.top
            let expandedBarHeight = navigation.navigationBar.frame.height
            for pull in 1...2 {
                if pull == 2 {
                    await loader.setFresh(try data(version: "2", count: count == 0 ? 1 : max(1, count / 2)))
                }
                let started = expectation(description: "Apps pull \(pull) started")
                await loader.pauseNextFetch { started.fulfill() }
                // A programmatic refresh does not release a synthetic drag.
                // Model the residual position explicitly to exercise recovery;
                // genuine gesture behavior still needs device validation.
                scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top - 180), animated: false)
                control.beginRefreshing()
                control.sendActions(for: .valueChanged)
                await fulfillment(of: [started], timeout: 2)
                XCTAssertTrue(control.isRefreshing, "The system indicator stays active while the request is pending")
                await loader.resume()
                for _ in 0..<40 {
                    if !control.isRefreshing { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                for _ in 0..<60 {
                    if abs(scroll.contentOffset.y + scroll.adjustedContentInset.top) <= 2 { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                // The native title transition can finish after the offset has
                // reached its destination. Inspect the settled presentation.
                try await Task.sleep(for: .milliseconds(500))
                XCTAssertFalse(control.isRefreshing)
                XCTAssertEqual(scroll.contentOffset.y, -scroll.adjustedContentInset.top, accuracy: 2,
                               "Unchanged and changed programmatic refreshes must preserve the resting position")
                XCTAssertEqual(scroll.adjustedContentInset.top, restingTopInset, accuracy: 2,
                               "The expanded native title must retain its resting safe-area inset")
                XCTAssertEqual(navigation.navigationBar.frame.height, expandedBarHeight, accuracy: 2)
                XCTAssertTrue(item.searchController === searchController, "Refresh must keep the native search controller")
                XCTAssertEqual(control.transform, .identity)
                XCTAssertTrue(refreshScrolls(host.view).first === scroll, "Refresh must not replace the scrolling view")
                XCTAssertEqual(navigation.topViewController?.navigationItem.largeTitleDisplayMode, titleMode)
            }
            let fetches = await loader.fetches
            XCTAssertEqual(fetches, 3, "One initial load and one request per pull")
            XCTAssertEqual(catalog.repository?.apps.first?.latestVersion?.version, "2")
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Apps native refresh - \(theme) - \(count) apps"; attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-apps-native-refresh-\(theme)-\(count).png"))
        }
    }

    @MainActor func testAppsNavigationBarSnapshotsPreserveUpdatesPresentationAndNativeTitleMode() async throws {
        for theme in [AppVisualTheme.standard, .aurora, .orbit, .ios3] {
            let loader = CatalogFixtureLoader(cached: nil, fresh: try data(version: "1", count: 30))
            let catalog = store(loader)
            await catalog.refreshAndWait()
            let host = UIHostingController(rootView: AppsScreen(liveContainer: LiveContainerSession(homePath: nil))
                .environmentObject(catalog)
                .environment(\.appVisualTheme, theme).preferredColorScheme(theme == .ios3 ? .light : .dark))
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(650))
            host.view.layoutIfNeeded()
            func findScroll(_ view: UIView) -> UIScrollView? {
                if let scroll = view as? UIScrollView, scroll.refreshControl != nil { return scroll }
                return view.subviews.lazy.compactMap { findScroll($0) }.first
            }
            func findNavigation(_ controller: UIViewController) -> UINavigationController? {
                if let navigation = controller as? UINavigationController { return navigation }
                return controller.children.lazy.compactMap { findNavigation($0) }.first
            }
            let scroll = try XCTUnwrap(findScroll(host.view))
            let navigation = try XCTUnwrap(findNavigation(host))
            scroll.setContentOffset(CGPoint(x: 0, y: 400), animated: true)
            try await Task.sleep(for: .milliseconds(500))
            host.view.layoutIfNeeded()
            XCTAssertEqual(navigation.topViewController?.navigationItem.title, "ryP0")
            XCTAssertEqual(navigation.topViewController?.navigationItem.largeTitleDisplayMode, theme == .ios3 ? .never : .always)
            // Apps uses the same themed/system navigation presentation as
            // Updates, with no forced full-width Material background.
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Apps system toolbar - \(theme)"; attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-apps-toolbar-blur-\(theme).png"))
        }
    }

    @MainActor func testStockNativeAnimatedReturnDiagnostic() async throws {
        for useList in [false, true] {
            let loader = CatalogFixtureLoader(cached: nil, fresh: try data(version: "1", count: 80))
            let catalog = store(loader)
            await catalog.refreshAndWait()
            let rows = ForEach(0..<80) { index in Text("App \(index)").frame(height: 80) }
            let body = useList ? AnyView(List { rows }.listStyle(.plain)) : AnyView(ScrollView { VStack { rows } })
            let host = UIHostingController(rootView: NavigationStack {
                body.navigationTitle("ryP0").navigationBarTitleDisplayMode(.large)
                    .refreshable { await catalog.refreshAndWait() }
            })
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(300))
            host.view.layoutIfNeeded()
            func findScroll(_ view: UIView) -> UIScrollView? {
                if let scroll = view as? UIScrollView, scroll.refreshControl != nil { return scroll }
                return view.subviews.lazy.compactMap { findScroll($0) }.first
            }
            func findNavigation(_ controller: UIViewController) -> UINavigationController? {
                if let navigation = controller as? UINavigationController { return navigation }
                return controller.children.lazy.compactMap { findNavigation($0) }.first
            }
            let scroll = try XCTUnwrap(findScroll(host.view))
            let navigation = try XCTUnwrap(findNavigation(host))
            let top = -scroll.adjustedContentInset.top
            let bar = navigation.navigationBar.frame.height
            for y in [top + 160, top + 1200, top] {
                scroll.setContentOffset(CGPoint(x: 0, y: y), animated: true)
                try await Task.sleep(for: .milliseconds(500))
            }
            print("STOCK_RETURN list=\(useList) initialTop=\(top) initialBar=\(bar) offset=\(scroll.contentOffset.y) inset=\(scroll.adjustedContentInset.top) bar=\(navigation.navigationBar.frame.height)")
            let control = try XCTUnwrap(scroll.refreshControl)
            let started = expectation(description: "Stock native programmatic refresh")
            await loader.pauseNextFetch { started.fulfill() }
            control.beginRefreshing(); control.sendActions(for: .valueChanged)
            await fulfillment(of: [started], timeout: 2)
            await loader.resume()
            try await Task.sleep(for: .milliseconds(1500))
            print("STOCK_REFRESH list=\(useList) offset=\(scroll.contentOffset.y) inset=\(scroll.adjustedContentInset.top) bar=\(navigation.navigationBar.frame.height)")
        }
    }

    @MainActor func testNativePullRefreshDoesNotInjectGestureOrTransformState() {
        let controller = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = controller
        let scroll = UIScrollView(frame: window.bounds)
        scroll.contentSize = CGSize(width: 600, height: 1800)
        scroll.contentInset.top = 20
        let control = UIRefreshControl()
        scroll.refreshControl = control
        let nativePanDelegate = scroll.panGestureRecognizer.delegate
        let recognizers = scroll.gestureRecognizers?.map(ObjectIdentifier.init)
        controller.view.addSubview(scroll)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let top = -scroll.adjustedContentInset.top
        for distance: CGFloat in [0, 20, 80, 128, 300, 600, 1000] {
            scroll.setContentOffset(CGPoint(x: 24, y: top - distance), animated: false)
            XCTAssertEqual(scroll.contentOffset.x, 24, accuracy: 0.5)
            XCTAssertEqual(scroll.contentOffset.y, top - distance, accuracy: 0.5,
                           "No custom pull limiter may change UIKit's native offset")
            XCTAssertEqual(control.transform, .identity,
                           "The system refresh indicator must keep its own presentation")
        }
        scroll.setContentOffset(CGPoint(x: 24, y: 500), animated: false)
        XCTAssertEqual(scroll.contentOffset.y, 500, accuracy: 0.5, "Normal downward browsing is unrestricted")
        XCTAssertEqual(control.transform, .identity)
        XCTAssertTrue(scroll.refreshControl === control)
        XCTAssertTrue(scroll.panGestureRecognizer.delegate === nativePanDelegate)
        XCTAssertEqual(scroll.gestureRecognizers?.map(ObjectIdentifier.init), recognizers,
                       "Do not intercept the native pan gesture or add a competing drag recognizer")
    }
}
