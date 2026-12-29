import XCTest
import SwiftUI
import Combine
@testable import ryP0

// MARK: - Installed Scan Probe

private final class InstalledScanProbe: @unchecked Sendable {

    // MARK: - Test state

    private let lock = NSLock()
    private var apps: [InstalledApplication]
    private var failure = false
    private var scanCount = 0

    init(apps: [InstalledApplication]) { self.apps = apps }

    // MARK: - Fixtures and helpers

    func replaceApps(_ apps: [InstalledApplication]) {
        lock.lock()
        defer { lock.unlock() }
        self.apps = apps
    }

    func setFailure(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        failure = value
    }

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return scanCount
    }

    func scan(_ roots: [LiveContainerScanRoot]) throws -> LiveContainerScanResult {
        lock.lock()
        defer { lock.unlock() }
        scanCount += 1
        if failure { throw CocoaError(.fileReadNoPermission) }
        return LiveContainerScanResult(apps: apps, warnings: [], scannedLocations: roots.map(\.name))
    }
}

// MARK: - Installed Match Probe

private final class InstalledMatchProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var matchCount = 0
    private var usedMainThread = false
    private var timedOut = false
    private var pauseNext = false
    private var started: (@Sendable () -> Void)?
    private var gate: DispatchSemaphore?

    func pauseNextMatch(started: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        pauseNext = true
        self.started = started
        gate = DispatchSemaphore(value: 0)
    }

    func resume() {
        lock.lock()
        let waiting = gate
        gate = nil
        lock.unlock()
        waiting?.signal()
    }

    func state() -> (count: Int, usedMainThread: Bool, timedOut: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (matchCount, usedMainThread, timedOut)
    }

    func match(_ installed: [InstalledApplication], _ catalogs: [InstalledCatalogSnapshot],
               _ choices: [String: String]) -> [InstalledAppUpdate] {
        lock.lock()
        matchCount += 1
        usedMainThread = usedMainThread || Thread.isMainThread
        let waiting = pauseNext ? gate : nil
        let began = pauseNext ? started : nil
        pauseNext = false
        started = nil
        lock.unlock()
        began?()
        if let waiting, waiting.wait(timeout: .now() + 3) == .timedOut {
            lock.lock()
            timedOut = true
            lock.unlock()
        }
        return InstalledAppUpdateMatcher.updates(for: installed, catalogs: catalogs, choices: choices)
    }
}

// MARK: - Installed Store Catalog Loader

private actor InstalledStoreCatalogLoader: CatalogLoading {
    private var fresh: [String: Data]
    private var cached: [String: Data]
    private var isOffline = false
    private var fetchCount = 0
    private var pauseNext = false
    private var started: (@Sendable () -> Void)?
    private var continuation: CheckedContinuation<Void, Never>?

    init(fresh: [String: Data], cached: [String: Data] = [:]) {
        self.fresh = fresh
        self.cached = cached
    }

    private func snapshot(_ data: Data) throws -> CatalogSnapshot {
        CatalogSnapshot(repository: try JSONDecoder().decode(Repository.self, from: data), data: data)
    }

    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? {
        cached[source.url].flatMap { try? snapshot($0) }
    }

    func fetchSnapshot(for source: RepositorySource) async throws -> CatalogSnapshot {
        fetchCount += 1
        if pauseNext {
            pauseNext = false
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                started?()
                started = nil
            }
        }
        if isOffline { throw URLError(.notConnectedToInternet) }
        guard let data = fresh[source.url] else { throw RepositoryError.invalidCatalog }
        return try snapshot(data)
    }

    func fetchCatalog(for source: RepositorySource) async throws -> Repository {
        try await fetchSnapshot(for: source).repository
    }

    func storeCommittedCatalog(_ data: Data, for source: RepositorySource) { cached[source.url] = data }
    func clearCache() { cached = [:] }
    func importLocalCatalog(_ data: Data) async throws -> LocalCatalogImport { throw RepositoryError.invalidCatalog }
    func localCatalogData(for source: RepositorySource) async throws -> Data { throw RepositoryError.invalidCatalog }
    func removeLocalCatalog(for source: RepositorySource) { cached.removeValue(forKey: source.url) }
    func setOffline(_ value: Bool) { isOffline = value }
    func replaceData(_ data: Data, for source: RepositorySource) { fresh[source.url] = data }
    func fetches() -> Int { fetchCount }
    func pauseNextFetch(started: @escaping @Sendable () -> Void) {
        pauseNext = true
        self.started = started
    }
    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

// MARK: - Installed Apps Store Tests

final class InstalledAppsStoreTests: XCTestCase {

    // MARK: - Test state

    private let bookmarkKey = "ryp0.native.livecontainer-folder.v1"

    // MARK: - Fixtures and helpers

    private func source(_ name: String = "One") -> RepositorySource {
        RepositorySource(id: name, name: name, url: "https://example.com/\(name).json", iconURL: nil, isBuiltIn: false)
    }

    private func data(version: String = "2", bundleID: String = "com.example.app") throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "name": "Fixture", "identifier": "fixture", "apps": [[
                "name": "Example", "bundleIdentifier": bundleID, "developerName": "Example",
                "iconURL": "", "versions": [[
                    "version": version, "date": "2026-10-18", "size": 100,
                    "releaseChannel": "release", "downloadURL": "https://example.com/\(bundleID).ipa"
                ]]
            ]]
        ])
    }

    private func installed(version: String = "1", bundleID: String = "com.example.app") -> InstalledApplication {
        let url = URL(fileURLWithPath: "/fixture/Applications/\(bundleID).app", isDirectory: true)
        return InstalledApplication(id: url.path, name: bundleID, bundleIdentifier: bundleID, version: version,
                                    buildVersion: nil, bundleURL: url, iconURL: nil, locationName: "Fixture")
    }

    private func defaults() throws -> UserDefaults {
        let suite = "ryp0-installed-store-tests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor
    private func store(_ loader: InstalledStoreCatalogLoader, probe: InstalledScanProbe,
                       defaults: UserDefaults? = nil, hosted: Bool = true,
                       container: InstalledAppContainer = .liveContainer,
                       matcher: InstalledMatchProbe? = nil) throws -> InstalledAppsStore {
        InstalledAppsStore(container: container, client: loader, defaults: try defaults ?? self.defaults(),
                           hostedRoots: hosted ? [LiveContainerScanRoot(url: URL(fileURLWithPath: "/fixture/Applications"), name: "Fixture")] : [],
                           matchUpdates: { installed, catalogs, choices in
                               if let matcher { return matcher.match(installed, catalogs, choices) }
                               return InstalledAppUpdateMatcher.updates(for: installed, catalogs: catalogs, choices: choices)
                           },
                           scan: { try probe.scan($0) })
    }

    @MainActor
    private func waitForCompletedScans(_ expected: Int, store: InstalledAppsStore,
                                       probe: InstalledScanProbe) async throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if probe.count() >= expected && !store.isChecking { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThanOrEqual(probe.count(), expected, "The requested follow-up scan must run.")
        XCTAssertFalse(store.isChecking, "The bounded follow-up scan must finish.")
    }

    // MARK: - Test cases

    private func actionsData(_ hash: String, date: String) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data(version: hash)) as? [String: Any])
        var apps = try XCTUnwrap(object["apps"] as? [[String: Any]])
        var versions = try XCTUnwrap(apps[0]["versions"] as? [[String: Any]])
        versions[0]["releaseChannel"] = "actions"
        versions[0]["date"] = date
        apps[0]["versions"] = versions
        object["apps"] = apps
        return try JSONSerialization.data(withJSONObject: object)
    }

    @MainActor
    func testAllReleaseTrackingImmediatelyOffersActionsAcrossLaunchesAndRefreshes() async throws {
        let defaults = try defaults(), source = source()
        defaults.set(true, forKey: InstalledReleaseTracking.preferenceKey)
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try actionsData("abcdef0", date: "2026-10-01")])
        let probe = InstalledScanProbe(apps: [installed(version: "unidentified-build")])
        func makeStore() -> InstalledAppsStore {
            InstalledAppsStore(client: loader, defaults: defaults,
                hostedRoots: [LiveContainerScanRoot(url: URL(fileURLWithPath: "/fixture"), name: "Fixture")],
                scan: { try probe.scan($0) })
        }
        let first = makeStore()
        await first.refresh(sources: [source])
        XCTAssertEqual(first.entries.first?.status, .updateAvailable)
        XCTAssertEqual(first.updateCount, 1)
        await loader.replaceData(try actionsData("0000001", date: "2026-10-02"), for: source)
        let relaunched = makeStore()
        relaunched.reloadReleaseTrackingPreference()
        await relaunched.refresh(sources: [source])
        XCTAssertEqual(relaunched.entries.first?.selectedCandidate?.channel, .actions)
        XCTAssertEqual(relaunched.updateCount, 1)
        await relaunched.refresh(sources: [source])
        XCTAssertEqual(relaunched.updateCount, 1, "Checking/downloading is not proof of installation.")
        defaults.set(false, forKey: InstalledReleaseTracking.preferenceKey)
        relaunched.reloadReleaseTrackingPreference()
        XCTAssertEqual(relaunched.updateCount, 0)
        XCTAssertFalse(try XCTUnwrap(relaunched.entries.first).tracksAllReleases)
        defaults.set(true, forKey: InstalledReleaseTracking.preferenceKey)
        relaunched.reloadReleaseTrackingPreference()
        XCTAssertEqual(relaunched.updateCount, 1)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 3, "Changing the setting must reuse the loaded sources.")
        probe.replaceApps([installed(version: "0000001")])
        await relaunched.refresh(sources: [source], force: false)
        XCTAssertEqual(relaunched.entries.first?.status, .upToDate)
        XCTAssertEqual(relaunched.updateCount, 0)
    }

    @MainActor
    func testAllReleaseTrackingOffersCachedActionsAndRefreshesToTheNewestOnlineBuild() async throws {
        let defaults = try defaults(), source = source()
        defaults.set(true, forKey: InstalledReleaseTracking.preferenceKey)
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try actionsData("newhash", date: "2026-10-02")],
            cached: [source.url: try actionsData("oldhash", date: "2026-10-01")])
        let probe = InstalledScanProbe(apps: [installed(version: "unidentified-build")])
        let store = InstalledAppsStore(client: loader, defaults: defaults,
            hostedRoots: [LiveContainerScanRoot(url: URL(fileURLWithPath: "/fixture"), name: "Fixture")],
            scan: { try probe.scan($0) })
        await loader.setOffline(true)
        await store.refresh(sources: [source])
        XCTAssertEqual(store.entries.first?.status, .updateAvailable)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.version.version, "oldhash")
        await loader.setOffline(false)
        await store.refresh(sources: [source])
        XCTAssertEqual(store.entries.first?.status, .updateAvailable)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.version.version, "newhash")
    }

    @MainActor
    func testInFlightMatchCannotUndoAReleaseTrackingSettingChange() async throws {
        let defaults = try defaults(), source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try actionsData("abcdef0", date: "2026-10-01")])
        let probe = InstalledScanProbe(apps: [installed(version: "1")])
        let matcher = InstalledMatchProbe()
        let store = try store(loader, probe: probe, defaults: defaults, matcher: matcher)
        await store.refresh(sources: [source])
        let started = expectation(description: "Matching started")
        matcher.pauseNextMatch { started.fulfill() }
        let refresh = Task { await store.refresh(sources: [source], force: false) }
        await fulfillment(of: [started], timeout: 2)
        defaults.set(true, forKey: InstalledReleaseTracking.preferenceKey)
        store.reloadReleaseTrackingPreference()
        matcher.resume()
        await refresh.value
        XCTAssertTrue(try XCTUnwrap(store.entries.first).tracksAllReleases)
    }

    @MainActor
    func testAllReleaseSettingFitsNarrowScreensAndLargeText() async throws {
        let defaults = try defaults()
        defaults.set(true, forKey: InstalledReleaseTracking.preferenceKey)
        let catalog = CatalogStore(client: InstalledStoreCatalogLoader(fresh: [:]), defaults: defaults)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap { descendants($0) } }
        for size in [DynamicTypeSize.large, .accessibility3] {
            let host = UIHostingController(rootView: SettingsScreen().environmentObject(catalog)
                .defaultAppStorage(defaults).dynamicTypeSize(size))
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 320, height: 852)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(450))
            host.view.layoutIfNeeded()
            let form = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIScrollView }
                .max { $0.contentSize.height < $1.contentSize.height })
            func releaseSwitch() -> UISwitch? { descendants(form).compactMap { $0 as? UISwitch }.first }
            // Large text pushes the Updates tile below the first screen, where the grid is still lazy.
            while releaseSwitch() == nil, form.contentOffset.y + form.bounds.height < form.contentSize.height {
                form.contentOffset.y += form.bounds.height / 2
                try await Task.sleep(for: .milliseconds(100))
                host.view.layoutIfNeeded()
            }
            let toggle = try XCTUnwrap(releaseSwitch())
            form.scrollRectToVisible(toggle.convert(toggle.bounds, to: form).insetBy(dx: 0, dy: -60), animated: false)
            try await Task.sleep(for: .milliseconds(350))
            host.view.layoutIfNeeded()
            XCTAssertTrue(toggle.isOn, "The Settings switch must reflect the persisted release-tracking preference.")
            let frame = toggle.convert(toggle.bounds, to: window)
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, window.bounds.width)
            XCTAssertLessThanOrEqual(form.contentSize.width, form.bounds.width + 1)
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Track All Releases settings \(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/ryp0-all-releases-settings-\(size).png"))
        }
    }

    @MainActor
    func testSandboxedDeviceTrackingDiscardsRetiredRecordsAndReportsUnavailableWithoutScanning() async throws {
        let defaults = try defaults(), source = source()
        let retiredKey = "ryp0.native.device-manual-apps.v1"
        defaults.set(try JSONSerialization.data(withJSONObject: [[
            "bundleIdentifier": "com.example.app", "name": "Retired record", "version": "1"
        ]]), forKey: retiredKey)
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults,
            deviceAccess: { false }, deviceScan: { try probe.scan([]) })
        XCTAssertTrue(store.isDeviceTracking)
        XCTAssertFalse(store.canAutomaticallyScanDevice)
        XCTAssertTrue(store.canScan)
        XCTAssertNil(defaults.data(forKey: retiredKey))
        XCTAssertTrue(store.entries.isEmpty)
        await store.refresh(sources: [source])
        XCTAssertEqual(probe.count(), 0, "TrollStore presence must not bypass ryP0's own permission gate")
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNil(store.lastCheckedAt, "Unavailable access cannot count as a successful check")
        XCTAssertEqual(store.deviceTrackingStatus, "Unavailable")
        XCTAssertTrue(store.errorMessage?.contains("TrollStore edition") == true)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 0, "No catalog request is needed without installed-app access")
    }

    @MainActor
    func testAutomaticDeviceRescanConfirmsVersionsAndFailuresClearStaleResults() async throws {
        let source = source(), defaults = try defaults()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        func scanned(_ version: String) -> InstalledApplication {
            let app = installed(version: version)
            return InstalledApplication(id: app.id, name: app.name, bundleIdentifier: app.bundleIdentifier,
                version: app.version, buildVersion: app.buildVersion, bundleURL: app.bundleURL, iconURL: app.iconURL,
                locationName: InstalledAppContainer.onDevice.title, trackingOrigin: .trollStoreScan)
        }
        let probe = InstalledScanProbe(apps: [scanned("1")])
        let store = InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults,
            deviceAccess: { true }, deviceScan: { try probe.scan([]) })
        await store.refresh(sources: [source])
        XCTAssertEqual(store.updateCount, 1)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.deviceTrackingStatus, "Automatic scan")
        XCTAssertNotNil(store.lastCheckedAt)
        await store.refresh(sources: [source], force: false)
        XCTAssertEqual(store.updateCount, 1)
        probe.replaceApps([scanned("2")])
        await store.refresh(sources: [source], force: false)
        XCTAssertEqual(store.entries.first?.status, .upToDate)
        XCTAssertEqual(store.entries.first?.installed.trackingOrigin, .trollStoreScan)
        probe.setFailure(true)
        await store.refresh(sources: [source], force: false)
        XCTAssertTrue(store.deviceScanFailed)
        XCTAssertEqual(store.deviceTrackingStatus, "Could Not Scan")
        XCTAssertNotNil(store.errorMessage)
        XCTAssertNil(store.lastCheckedAt)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.updateCount, 0)
        probe.setFailure(false)
        await store.refresh(sources: [source], force: false)
        XCTAssertFalse(store.deviceScanFailed)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertNotNil(store.lastCheckedAt)
    }

    @MainActor
    func testSuccessfulEmptyDeviceScanIsDistinctFromUnavailableAccess() async throws {
        let source = source(), defaults = try defaults()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [])
        let store = InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults,
            deviceAccess: { true }, deviceScan: { try probe.scan([]) })
        await store.refresh(sources: [source])
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(store.deviceScanFailed)
        XCTAssertNil(store.errorMessage)
        XCTAssertNotNil(store.lastCheckedAt)
        XCTAssertEqual(probe.count(), 1)
    }

    @MainActor
    func testDeviceScannedAppsAndChoicesStaySeparateFromContainerStores() async throws {
        let source = source(), second = self.source("Two"), defaults = try defaults()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data(), second.url: try data(version: "3")])
        let probe = InstalledScanProbe(apps: [installed()])
        let live = try store(loader, probe: probe, defaults: defaults)
        let device = InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults,
            deviceAccess: { true }, deviceScan: { try probe.scan([]) })
        await device.refresh(sources: [source, second])
        let entry = try XCTUnwrap(device.entries.first), candidate = try XCTUnwrap(entry.candidates.first)
        device.chooseCandidate(candidate.id, for: entry.id)
        XCTAssertNotNil(defaults.dictionary(forKey: InstalledAppContainer.onDevice.choicesKey))
        XCTAssertNil(defaults.dictionary(forKey: InstalledAppContainer.liveContainer.choicesKey))
        XCTAssertNil(defaults.dictionary(forKey: InstalledAppContainer.zContainer.choicesKey))
        XCTAssertTrue(live.entries.isEmpty)
        XCTAssertFalse(live.isDeviceTracking)
        device.disconnectFolder()
        XCTAssertEqual(device.entries.count, 1, "Folder controls must not alter device scan results")
    }

    @MainActor
    func testTabVisitsReuseRecentScansWithoutSuppressingForegroundOrNewSources() async throws {
        let first = source("First"), other = source("Other")
        let loader = InstalledStoreCatalogLoader(fresh: [first.url: try data(), other.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe)
        await store.refresh(sources: [first], force: false)
        let checked = try XCTUnwrap(store.lastCheckedAt)
        await store.refreshOnTabVisit(sources: [first, first], now: checked.addingTimeInterval(2))
        XCTAssertEqual(probe.count(), 1)
        await store.refreshOnTabVisit(sources: [first], now: checked.addingTimeInterval(15))
        XCTAssertEqual(probe.count(), 2)
        await store.refreshOnTabVisit(sources: [other])
        XCTAssertEqual(probe.count(), 3)
        await store.refresh(sources: [other], force: false, rescanAfterCurrent: true)
        await store.refresh(sources: [other], force: true)
        XCTAssertEqual(probe.count(), 5)
    }

    @MainActor
    func testDuplicateNonforcedRefreshesCoalesceForTheSameSourceSet() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe)
        let began = expectation(description: "Initial source request is in flight")
        await loader.pauseNextFetch { began.fulfill() }
        let checking = Task { await store.refresh(sources: [source], force: false) }
        await fulfillment(of: [began], timeout: 3)
        XCTAssertTrue(store.isChecking)
        // Duplicate URLs do not turn the same logical source set into new work.
        await store.refresh(sources: [source, source], force: false)
        await store.refresh(sources: [source], force: false)
        await loader.resume()
        await checking.value
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(probe.count(), 1)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 1)
        XCTAssertFalse(store.isChecking)
        XCTAssertEqual(store.updateCount, 1)
    }

    @MainActor
    func testForcedRefreshRemainsQueuedWhenAnotherForegroundDuplicateArrives() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe)
        let began = expectation(description: "Initial foreground refresh is in flight")
        await loader.pauseNextFetch { began.fulfill() }
        let checking = Task { await store.refresh(sources: [source], force: false) }
        await fulfillment(of: [began], timeout: 3)
        await store.refresh(sources: [source], force: true)
        await store.refresh(sources: [source], force: false)
        await loader.resume()
        await checking.value
        try await waitForCompletedScans(2, store: store, probe: probe)
        XCTAssertEqual(probe.count(), 2)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 2, "An explicit refresh must still bypass the source-fetch throttle.")
    }

    @MainActor
    func testChangedSourceRefreshRemainsQueuedWhileMatchingForegroundRequestsCoalesce() async throws {
        let one = source("One"), two = source("Two")
        let loader = InstalledStoreCatalogLoader(fresh: [one.url: try data(version: "2"), two.url: try data(version: "3")])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe)
        let began = expectation(description: "Original source refresh is in flight")
        await loader.pauseNextFetch { began.fulfill() }
        let checking = Task { await store.refresh(sources: [one], force: false) }
        await fulfillment(of: [began], timeout: 3)
        await store.refresh(sources: [two], force: false)
        await store.refresh(sources: [one], force: false)
        await loader.resume()
        await checking.value
        try await waitForCompletedScans(2, store: store, probe: probe)
        XCTAssertEqual(probe.count(), 2)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.source.url, two.url)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.version.version, "3")
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 2)
    }

    @MainActor
    func testRefreshMatchingRunsOffMainThreadAndThrottledFetchDoesNotMatchTwice() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let matcher = InstalledMatchProbe()
        let store = try store(loader, probe: probe, matcher: matcher)
        await store.refresh(sources: [source])
        XCTAssertEqual(matcher.state().count, 2, "Initial scan and fresh catalog each update their visible results.")
        await store.refresh(sources: [source], force: false)
        XCTAssertEqual(matcher.state().count, 3, "A throttled source fetch needs only one matching pass.")
        XCTAssertFalse(matcher.state().usedMainThread)
        XCTAssertEqual(probe.count(), 2, "Separate handoff/foreground checks must still re-read installed bundles.")
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(store.updateCount, 1)
    }

    @MainActor
    func testCandidateChoiceCannotBeOverwrittenByAnOlderDetachedMatch() async throws {
        let one = source("One"), two = source("Two")
        let loader = InstalledStoreCatalogLoader(fresh: [one.url: try data(version: "2"), two.url: try data(version: "3")])
        let probe = InstalledScanProbe(apps: [installed()])
        let matcher = InstalledMatchProbe()
        let store = try store(loader, probe: probe, matcher: matcher)
        await store.refresh(sources: [one, two])
        let entry = try XCTUnwrap(store.entries.first)
        let first = try XCTUnwrap(entry.candidates.first(where: { $0.source.url == one.url }))
        let second = try XCTUnwrap(entry.candidates.first(where: { $0.source.url == two.url }))
        store.chooseCandidate(first.id, for: entry.id)
        let began = expectation(description: "Detached matcher holds the old choice")
        matcher.pauseNextMatch { began.fulfill() }
        let checking = Task { await store.refresh(sources: [one, two], force: false) }
        await fulfillment(of: [began], timeout: 3)
        store.chooseCandidate(second.id, for: entry.id)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.id, second.id)
        matcher.resume()
        await checking.value
        XCTAssertEqual(store.entries.first?.selectedCandidate?.id, second.id)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.source.url, two.url)
        XCTAssertFalse(matcher.state().usedMainThread)
        XCTAssertFalse(matcher.state().timedOut)
    }

    @MainActor
    func testPrunedSourceCandidatesDisappearBeforeDetachedMatchingFinishes() async throws {
        let one = source("One"), two = source("Two")
        let loader = InstalledStoreCatalogLoader(fresh: [one.url: try data(version: "2"), two.url: try data(version: "3")])
        let probe = InstalledScanProbe(apps: [installed()])
        let matcher = InstalledMatchProbe()
        let store = try store(loader, probe: probe, matcher: matcher)
        await store.refresh(sources: [one, two])
        XCTAssertTrue(store.entries.first?.candidates.contains(where: { $0.source.url == one.url }) == true)
        let began = expectation(description: "Matching continues after the removed source is pruned")
        matcher.pauseNextMatch { began.fulfill() }
        let checking = Task { await store.refresh(sources: [two], force: false) }
        await fulfillment(of: [began], timeout: 3)
        XCTAssertTrue(store.entries.isEmpty,
                      "Removed-source candidates must not remain actionable while background matching runs.")
        matcher.resume()
        await checking.value
        XCTAssertEqual(store.entries.first?.selectedCandidate?.source.url, two.url)
        XCTAssertFalse(store.entries.flatMap(\.candidates).contains(where: { $0.source.url == one.url }))
        XCTAssertFalse(matcher.state().timedOut)
    }

    @MainActor
    func testDisconnectDiscardsAnInFlightDetachedMatchBeforeFetchingSources() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let matcher = InstalledMatchProbe()
        let store = try store(loader, probe: probe, matcher: matcher)
        let began = expectation(description: "Detached matcher is in flight")
        matcher.pauseNextMatch { began.fulfill() }
        let checking = Task { await store.refresh(sources: [source]) }
        await fulfillment(of: [began], timeout: 3)
        store.disconnectFolder()
        matcher.resume()
        await checking.value
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNil(store.lastCheckedAt)
        XCTAssertFalse(store.isChecking)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(matcher.state().timedOut)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 0, "A disconnected generation cannot continue into source fetching.")
    }

    @MainActor
    func testContainerFolderGrantsResultsAndDisconnectRemainIndependent() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("installed-containers-\(UUID())", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: parent) }
        let defaults = try defaults(), source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data(version: "3")])
        func folder(_ name: String, version: String) throws -> URL {
            let documents = parent.appendingPathComponent("\(name)/Documents", isDirectory: true)
            let bundle = documents.appendingPathComponent("Applications/Example.app", isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.app",
                "CFBundleDisplayName": "Example", "CFBundleShortVersionString": version], format: .binary, options: 0)
                .write(to: bundle.appendingPathComponent("Info.plist"))
            return documents
        }
        let live = InstalledAppsStore(client: loader, defaults: defaults, hostedRoots: [])
        let z = InstalledAppsStore(container: .zContainer, client: loader, defaults: defaults, hostedRoots: [])
        let strata = InstalledAppsStore(container: .strata, defaults: defaults, hostedRoots: [])
        let kagura = InstalledAppsStore(container: .kagura, defaults: defaults, hostedRoots: [])
        let device = InstalledAppsStore(container: .onDevice, defaults: defaults, hostedRoots: [])
        let compatibility = TrollStoreCompatibility(version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        func availability(for z: InstalledAppsStore) -> InstallerAvailability {
            let containers = InstalledAppContainersStore(liveContainer: live, zContainer: z, onDevice: device,
                                                         strata: strata, kagura: kagura)
            return InstallerAvailability(session: .init(homePath: nil), kaguraRuntimeAvailable: { false },
                                         containers: containers, defaults: defaults, canOpen: { _ in false })
        }
        let installers = availability(for: z)
        XCTAssertTrue(installers.visibleInstallers(showAll: false, compatibility: compatibility).isEmpty)
        await live.linkFolder(try folder("LC", version: "1"), sources: [source])
        XCTAssertEqual(installers.visibleInstallers(showAll: false, compatibility: compatibility), [.liveContainer])
        await z.linkFolder(try folder("ZC", version: "2"), sources: [source])
        installers.refresh()
        XCTAssertEqual(installers.visibleInstallers(showAll: false, compatibility: compatibility), [.liveContainer, .zContainer])
        XCTAssertTrue(installers.installers.isEmpty)
        XCTAssertNil(live.errorMessage)
        XCTAssertNil(z.errorMessage)
        XCTAssertEqual(live.entries.first?.installed.version, "1")
        XCTAssertEqual(z.entries.first?.installed.version, "2")
        XCTAssertEqual(live.entries.first?.installed.locationName, "Selected LiveContainer folder")
        XCTAssertEqual(z.entries.first?.installed.locationName, "Selected zContainer folder")
        XCTAssertNotEqual(live.entries.first?.id, z.entries.first?.id)
        XCTAssertNotNil(defaults.data(forKey: bookmarkKey))
        let zBookmark = try XCTUnwrap(defaults.data(forKey: InstalledAppContainer.zContainer.bookmarkKey))

        live.disconnectFolder()
        XCTAssertEqual(installers.visibleInstallers(showAll: false, compatibility: compatibility), [.zContainer])
        XCTAssertFalse(live.canScan)
        XCTAssertTrue(live.entries.isEmpty)
        XCTAssertNil(defaults.data(forKey: bookmarkKey))
        XCTAssertEqual(defaults.data(forKey: InstalledAppContainer.zContainer.bookmarkKey), zBookmark)
        XCTAssertEqual(z.updateCount, 1)
        let restored = InstalledAppsStore(container: .zContainer, client: loader, defaults: defaults, hostedRoots: [])
        XCTAssertEqual(availability(for: restored).visibleInstallers(showAll: false, compatibility: compatibility), [.zContainer])
        await restored.refresh(sources: [source])
        XCTAssertEqual(restored.entries.first?.installed.version, "2")
        XCTAssertTrue(restored.canScan)
        XCTAssertFalse(restored.usingHostedFolders)
    }

    @MainActor
    func testContainerSourceChoicesPersistIndependentlyEvenForSameInstalledID() async throws {
        let defaults = try defaults(), one = source("One"), two = source("Two")
        let loader = InstalledStoreCatalogLoader(fresh: [one.url: try data(), two.url: try data(version: "3")])
        let probe = InstalledScanProbe(apps: [installed()])
        let live = try store(loader, probe: probe, defaults: defaults)
        let z = try store(loader, probe: probe, defaults: defaults, container: .zContainer)
        await live.refresh(sources: [one, two])
        await z.refresh(sources: [one, two])
        let liveEntry = try XCTUnwrap(live.entries.first), zEntry = try XCTUnwrap(z.entries.first)
        XCTAssertEqual(liveEntry.status, .needsSelection)
        XCTAssertEqual(zEntry.status, .needsSelection)
        let liveChoice = try XCTUnwrap(liveEntry.candidates.first { $0.source.id == one.id })
        let zChoice = try XCTUnwrap(zEntry.candidates.first { $0.source.id == two.id })
        live.chooseCandidate(liveChoice.id, for: liveEntry.id)
        z.chooseCandidate(zChoice.id, for: zEntry.id)
        XCTAssertEqual(live.entries.first?.selectedCandidate?.source.id, one.id)
        XCTAssertEqual(z.entries.first?.selectedCandidate?.source.id, two.id)
        XCTAssertNotEqual(defaults.dictionary(forKey: InstalledAppContainer.liveContainer.choicesKey) as? [String: String],
                          defaults.dictionary(forKey: InstalledAppContainer.zContainer.choicesKey) as? [String: String])
        let restoredZ = try store(loader, probe: probe, defaults: defaults, container: .zContainer)
        await restoredZ.refresh(sources: [one, two])
        XCTAssertEqual(restoredZ.entries.first?.selectedCandidate?.source.id, two.id)
        live.clearChoice(for: liveEntry.id)
        XCTAssertEqual(live.entries.first?.status, .needsSelection)
        XCTAssertEqual(z.entries.first?.selectedCandidate?.source.id, two.id)
    }

    @MainActor func testStrataAndKaguraUpdatesContributeToTheCombinedBadgeAndKeepChoicesSeparate() async throws {
        let defaults = try defaults(), one = source("One"), two = source("Two")
        let loader = InstalledStoreCatalogLoader(fresh: [one.url: try data(), two.url: try data(version: "3")])
        let probe = InstalledScanProbe(apps: [installed()])
        let strata = try store(loader, probe: probe, defaults: defaults, container: .strata)
        let kagura = try store(loader, probe: probe, defaults: defaults, container: .kagura)
        let containers = InstalledAppContainersStore(
            liveContainer: InstalledAppsStore(defaults: defaults, hostedRoots: []),
            zContainer: InstalledAppsStore(container: .zContainer, defaults: defaults, hostedRoots: []),
            onDevice: InstalledAppsStore(container: .onDevice, defaults: defaults, deviceAccess: { false }),
            strata: strata, kagura: kagura)
        await containers.refresh(sources: [one, two])
        for (store, source) in [(strata, one), (kagura, two)] {
            let entry = try XCTUnwrap(store.entries.first)
            let candidate = try XCTUnwrap(entry.candidates.first { $0.source.id == source.id })
            store.chooseCandidate(candidate.id, for: entry.id)
        }
        XCTAssertEqual(containers.allStores.count, 5)
        XCTAssertTrue(containers.store(for: .strata) === strata)
        XCTAssertTrue(containers.store(for: .kagura) === kagura)
        XCTAssertEqual(containers.updateCount, 2)
        XCTAssertNotEqual(defaults.dictionary(forKey: InstalledAppContainer.strata.choicesKey) as? [String: String],
                          defaults.dictionary(forKey: InstalledAppContainer.kagura.choicesKey) as? [String: String])
        strata.disconnectFolder()
        XCTAssertEqual(containers.updateCount, 1)
        XCTAssertEqual(kagura.updateCount, 1)
    }

    @MainActor
    func testLegacyBookmarkIsPreservedOnlyInLiveContainerStoreAndZErrorsNameZContainer() async throws {
        let defaults = try defaults(), legacy = Data("legacy invalid bookmark".utf8)
        defaults.set(legacy, forKey: bookmarkKey)
        let loader = InstalledStoreCatalogLoader(fresh: [:])
        let probe = InstalledScanProbe(apps: [])
        let live = try store(loader, probe: probe, defaults: defaults, hosted: false)
        let z = try store(loader, probe: probe, defaults: defaults, hosted: false, container: .zContainer)
        XCTAssertTrue(live.canScan)
        XCTAssertFalse(z.canScan)
        XCTAssertEqual(defaults.data(forKey: bookmarkKey), legacy)
        XCTAssertNil(defaults.data(forKey: InstalledAppContainer.zContainer.bookmarkKey))
        await z.linkFolder(URL(string: "https://example.com/Applications")!, sources: [])
        XCTAssertTrue(z.errorMessage?.contains("zContainer folder") == true)
        XCTAssertFalse(z.errorMessage?.contains("LiveContainer") == true)
    }

    @MainActor
    func testAggregateRefreshAndBadgeObserveAllIndependentStores() async throws {
        let source = source(), defaults = try defaults()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let liveProbe = InstalledScanProbe(apps: [installed()])
        let zProbe = InstalledScanProbe(apps: [installed(version: "2")])
        let live = try store(loader, probe: liveProbe, defaults: defaults)
        let z = try store(loader, probe: zProbe, defaults: defaults, container: .zContainer)
        let deviceProbe = InstalledScanProbe(apps: [installed(version: "2")])
        let device = InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults,
            deviceAccess: { true }, deviceScan: { try deviceProbe.scan([]) })
        let containers = InstalledAppContainersStore(liveContainer: live, zContainer: z, onDevice: device)
        var notifications = 0
        let token = containers.objectWillChange.sink { notifications += 1 }
        await containers.refresh(sources: [source])
        XCTAssertTrue(containers.store(for: .liveContainer) === live)
        XCTAssertTrue(containers.store(for: .zContainer) === z)
        XCTAssertTrue(containers.store(for: .onDevice) === device)
        XCTAssertEqual(containers.updateCount, 1)
        XCTAssertEqual(live.entries.first?.status, .updateAvailable)
        XCTAssertEqual(z.entries.first?.status, .upToDate)
        XCTAssertEqual(liveProbe.count(), 1)
        XCTAssertEqual(zProbe.count(), 1)
        XCTAssertGreaterThan(notifications, 0)
        zProbe.replaceApps([installed()])
        await containers.refresh(sources: [source], force: false)
        XCTAssertEqual(containers.updateCount, 2)
        deviceProbe.replaceApps([installed()])
        await containers.refresh(sources: [source], force: false)
        XCTAssertEqual(containers.updateCount, 3)
        deviceProbe.replaceApps([])
        await containers.refresh(sources: [source], force: false)
        XCTAssertEqual(containers.updateCount, 2)
        live.disconnectFolder()
        XCTAssertEqual(containers.updateCount, 1)
        withExtendedLifetime(token) {}
    }

    @MainActor
    func testFailedScanClearsOldUpdateBadgeAndLastCheck() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe)
        await store.refresh(sources: [source])
        XCTAssertEqual(store.updateCount, 1)
        XCTAssertNotNil(store.lastCheckedAt)

        probe.setFailure(true)
        await store.refresh(sources: [source], force: false)
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNil(store.lastCheckedAt)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.isChecking)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 1)
    }

    @MainActor
    func testReturnFromInstallerQueuesFreshDeviceScanWhileSourceRequestIsStillRunning() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed(version: "1")])
        let store = InstalledAppsStore(container: .onDevice, client: loader, defaults: try defaults(),
            deviceAccess: { true }, deviceScan: { try probe.scan([]) })
        let began = expectation(description: "Source is loading after the first local scan")
        await loader.pauseNextFetch { began.fulfill() }
        let checking = Task { await store.refresh(sources: [source], force: false) }
        await fulfillment(of: [began], timeout: 3)
        XCTAssertEqual(probe.count(), 1)
        probe.replaceApps([installed(version: "2")])
        await store.refresh(sources: [source], force: false, rescanAfterCurrent: true)
        await loader.resume()
        await checking.value
        try await waitForCompletedScans(2, store: store, probe: probe)
        XCTAssertEqual(store.entries.first?.installed.version, "2")
        XCTAssertEqual(store.entries.first?.status, .upToDate)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 1, "Return from installation requires a fresh local scan without refetching a current source")
    }

    @MainActor
    func testOfflineCachedEqualityNeverClaimsUpToDate() async throws {
        let source = source(), catalog = try data()
        let loader = InstalledStoreCatalogLoader(fresh: [:], cached: [source.url: catalog])
        await loader.setOffline(true)
        let probe = InstalledScanProbe(apps: [installed(version: "2")])
        let store = try store(loader, probe: probe)
        await store.refresh(sources: [source])
        XCTAssertEqual(store.entries.first?.status, .unknownVersion)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.isCached, true)
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertFalse(store.warnings.isEmpty)
        XCTAssertNil(store.errorMessage)

        await store.refresh(sources: [source], force: false)
        XCTAssertEqual(store.entries.first?.status, .unknownVersion)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 1)
    }

    @MainActor
    func testOfflineFailureMarksPreviouslyFetchedEqualityAsUnverified() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed(version: "2")])
        let store = try store(loader, probe: probe)
        await store.refresh(sources: [source])
        XCTAssertEqual(store.entries.first?.status, .upToDate)
        await loader.setOffline(true)
        await store.refresh(sources: [source], force: true)
        XCTAssertEqual(store.entries.first?.status, .unknownVersion)
        XCTAssertEqual(store.entries.first?.selectedCandidate?.isCached, true)
    }

    @MainActor
    func testRemovedSourceStopsProvidingUpdatesEvenDuringFetchThrottle() async throws {
        let one = source("One"), two = source("Two")
        let loader = InstalledStoreCatalogLoader(fresh: [
            one.url: try data(bundleID: "com.example.one"), two.url: try data(bundleID: "com.example.two")
        ])
        let probe = InstalledScanProbe(apps: [installed(bundleID: "com.example.one"), installed(bundleID: "com.example.two")])
        let store = try store(loader, probe: probe)
        await store.refresh(sources: [one, two])
        XCTAssertEqual(store.updateCount, 2)
        await store.refresh(sources: [one], force: false)
        XCTAssertEqual(store.updateCount, 1)
        let removed = try XCTUnwrap(store.entries.first { $0.installed.bundleIdentifier == "com.example.two" })
        XCTAssertEqual(removed.status, .noSource)
        XCTAssertTrue(removed.candidates.isEmpty)
        await store.refresh(sources: [], force: false)
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertTrue(store.entries.allSatisfy { $0.status == .noSource && $0.candidates.isEmpty })
    }

    @MainActor
    func testForegroundRecheckKeepsUpdateUntilInstalledBundleActuallyChanges() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe)
        await store.refresh(sources: [source])
        XCTAssertEqual(store.updateCount, 1)
        // Returning from a download or handoff still sees the old installed IPA.
        await store.refresh(sources: [source], force: false)
        XCTAssertEqual(store.updateCount, 1)
        XCTAssertEqual(store.entries.first?.installed.version, "1")
        // Only the subsequent scan of the changed app clears the update.
        probe.replaceApps([installed(version: "2")])
        await store.refresh(sources: [source], force: false)
        XCTAssertEqual(store.entries.first?.status, .upToDate)
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertEqual(probe.count(), 3)
        let fetches = await loader.fetches()
        XCTAssertEqual(fetches, 1)
    }

    @MainActor
    func testUnreadableBookmarkDoesNotSilentlyFallBackToHostedFolders() async throws {
        let defaults = try defaults()
        defaults.set(Data("invalid bookmark".utf8), forKey: bookmarkKey)
        let loader = InstalledStoreCatalogLoader(fresh: [:])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe, defaults: defaults)
        XCTAssertTrue(store.canScan)
        XCTAssertFalse(store.usingHostedFolders)
        XCTAssertNotNil(store.errorMessage)
        await store.refresh(sources: [])
        XCTAssertEqual(probe.count(), 0)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNotNil(store.errorMessage)
    }

    @MainActor
    func testLinkedFolderBookmarkRestoresAndDisconnectRemovesAccessAndResults() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("installed-store-folder-\(UUID())", isDirectory: true)
        let documents = folder.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents.appendingPathComponent("Applications"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let defaults = try defaults(), source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe, defaults: defaults, hosted: false)
        XCTAssertFalse(store.canScan)
        await store.linkFolder(documents, sources: [source])
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.canScan)
        XCTAssertEqual(store.linkedFolderName, "Documents")
        XCTAssertEqual(store.updateCount, 1)
        XCTAssertNotNil(defaults.data(forKey: bookmarkKey))

        let restored = try self.store(loader, probe: probe, defaults: defaults, hosted: false)
        XCTAssertEqual(restored.linkedFolderName, "Documents")
        await restored.refresh(sources: [source])
        XCTAssertEqual(restored.updateCount, 1)
        restored.disconnectFolder()
        store.disconnectFolder()
        XCTAssertFalse(store.canScan)
        XCTAssertNil(store.linkedFolderName)
        XCTAssertNil(defaults.data(forKey: bookmarkKey))
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNil(store.lastCheckedAt)
    }

    @MainActor
    func testDisconnectDiscardsInFlightRefreshResults() async throws {
        let source = source()
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try data()])
        let probe = InstalledScanProbe(apps: [installed()])
        let store = try store(loader, probe: probe)
        let started = expectation(description: "Source request paused")
        await loader.pauseNextFetch { started.fulfill() }
        let checking = Task { await store.refresh(sources: [source]) }
        await fulfillment(of: [started], timeout: 3)
        store.disconnectFolder()
        await loader.resume()
        await checking.value
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertNil(store.lastCheckedAt)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.isChecking)
    }

    // MARK: - Fixtures and helpers

    @MainActor
    private func cardParityFixture() async throws -> (InstalledAppsStore, CatalogStore, RepositoryApp, InstalledAppUpdate) {
        let source = source("Community Releases")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data(version: "2.3.0")) as? [String: Any])
        var apps = try XCTUnwrap(object["apps"] as? [[String: Any]])
        apps[0]["name"] = "Amethyst — Community Edition"
        apps[0]["developerName"] = "Community Team"
        apps[0]["subtitle"] = "Personalize your everyday apps."
        apps[0]["category"] = "Utilities"
        apps[0]["tintColor"] = "7B5CF5"
        var versions = try XCTUnwrap(apps[0]["versions"] as? [[String: Any]])
        versions[0]["localizedDescription"] = "Improved startup and restored saved preferences."
        apps[0]["versions"] = versions
        object["apps"] = apps
        let loader = InstalledStoreCatalogLoader(fresh: [source.url: try JSONSerialization.data(withJSONObject: object)])
        let original = installed(version: "1.4.2")
        let local = InstalledApplication(id: original.id, name: "Amethyst — Community Edition",
            bundleIdentifier: original.bundleIdentifier, version: original.version, buildVersion: "108",
            bundleURL: original.bundleURL, iconURL: nil, locationName: original.locationName)
        let store = try store(loader, probe: InstalledScanProbe(apps: [local]))
        await store.refresh(sources: [source])
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(entry.status, .updateAvailable)
        let app = try XCTUnwrap(entry.selectedCandidate?.app)
        XCTAssertEqual(app.name, entry.installed.name)
        XCTAssertTrue(app.iconURL.isEmpty, "Card previews must not fetch remote artwork")
        return (store, CatalogStore(client: loader, defaults: try defaults()), app, entry)
    }

    @MainActor
    private func parityCardContent<V: View>(_ content: V, catalog: CatalogStore,
                                           appearance: AppAppearance, size: DynamicTypeSize) -> AnyView {
        let content = content.environmentObject(catalog)
            .environment(\.appVisualTheme, appearance.visualTheme)
            .dynamicTypeSize(size)
            .preferredColorScheme(appearance.colorScheme)
        return AnyView(content)
    }

    // MARK: - Test cases

    @MainActor
    func testInstalledUpdateCardExtendsAppsCardLayoutAcrossThemesAndLargeType() async throws {
        let (store, catalog, app, entry) = try await cardParityFixture()
        for appearance in AppAppearance.allCases {
            for size in [DynamicTypeSize.large, .accessibility2] {
                let label = "\(appearance.title), \(size)"
                let update = InstalledAppUpdateRow(entry: entry, store: store)
                func fittingSize<V: View>(_ view: V) -> CGSize {
                    let host = UIHostingController(rootView: parityCardContent(view, catalog: catalog,
                        appearance: appearance, size: size))
                    return host.sizeThatFits(in: CGSize(width: 358, height: 2_000))
                }
                let appsSize = fittingSize(CatalogAppCard(app: app, index: 0, onOpen: {}))
                let fullSize = fittingSize(update)
                XCTAssertEqual(fullSize.width, appsSize.width, accuracy: 0.5,
                               "Source and patch notes must extend the Apps card without widening it in \(label)")
                XCTAssertGreaterThan(fullSize.height, appsSize.height,
                                     "Installed version, source and patch notes must extend below the Apps layout in \(label)")
            }
        }
    }

    @MainActor
    func testInstalledUpdateCardsRenderBesideAppsCardsAcrossThemes() async throws {
        let (store, catalog, app, entry) = try await cardParityFixture()
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        for appearance in AppAppearance.allCases {
            let sizes: [DynamicTypeSize] = appearance == .ios3 ? [.large, .accessibility2] : [.large]
            for size in sizes {
                let themeName = appearance == .ios3 ? "classic" : String(describing: appearance)
                let name = themeName + (size.isAccessibilitySize ? "-large-type" : "")
                let comparison = VStack(alignment: .leading, spacing: 20) {
                    Text("Apps").font(.system(size: 16, weight: .semibold))
                    CatalogAppCard(app: app, index: 0, onOpen: {})
                    Text("Updates").font(.system(size: 16, weight: .semibold))
                    InstalledAppUpdateRow(entry: entry, store: store)
                }
                .padding(16)
                .background { AppCanvasBackground() }
                .ignoresSafeArea()
                let host = UIHostingController(rootView: parityCardContent(comparison, catalog: catalog,
                    appearance: appearance, size: size))
                let fitted = host.sizeThatFits(in: CGSize(width: 390, height: 2_000))
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: 390, height: ceil(fitted.height))
                window.overrideUserInterfaceStyle = .light
                window.rootViewController = host
                window.makeKeyAndVisible()
                defer { window.isHidden = true; previous?.makeKeyAndVisible() }
                try await Task.sleep(for: .milliseconds(250))
                host.view.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                    XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Apps and Updates card parity \(name)"
                attachment.lifetime = .keepAlways
                add(attachment)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-update-card-parity-\(name).png"))
            }
        }
    }

    @MainActor
    func testInstalledUpdatesRenderScrollableStatesAcrossThemesAndLargeType() async throws {
        let first = source("Community Releases — Verified LiveContainer Applications")
        let second = source("Alternative Releases — Community Maintained Applications")
        var firstObject = try XCTUnwrap(JSONSerialization.jsonObject(with: data(bundleID: "com.example.update")) as? [String: Any])
        let choiceObject = try XCTUnwrap(JSONSerialization.jsonObject(with: data(bundleID: "com.example.choice")) as? [String: Any])
        firstObject["apps"] = (firstObject["apps"] as? [[String: Any]] ?? []) + (choiceObject["apps"] as? [[String: Any]] ?? [])
        var cards = try XCTUnwrap(firstObject["apps"] as? [[String: Any]])
        cards[0]["name"] = "Amethyst — Community Edition for LiveContainer"
        cards[0]["tintColor"] = "7B5CF5"
        var versions = try XCTUnwrap(cards[0]["versions"] as? [[String: Any]])
        versions[0]["version"] = "2.3.0"
        versions[0]["buildVersion"] = "245"
        let notes = "Improved performance and fixed startup issues.\n\nUpdated controller support and restored saved preferences."
        versions[0]["localizedDescription"] = notes
        cards[0]["versions"] = versions
        firstObject["apps"] = cards
        let loader = InstalledStoreCatalogLoader(fresh: [
            first.url: try JSONSerialization.data(withJSONObject: firstObject),
            second.url: try data(bundleID: "com.example.choice")
        ])
        let samples = [installed(version: "1.4.2", bundleID: "com.example.update"),
            installed(bundleID: "com.example.choice"), installed(bundleID: "com.example.unmatched")]
        let names = ["Amethyst — Community Edition for LiveContainer", "Example App", "Local App Without a Matching Source"]
        let probe = InstalledScanProbe(apps: zip(samples, names).map { app, name in
            InstalledApplication(id: app.id, name: name, bundleIdentifier: app.bundleIdentifier,
                version: app.version, buildVersion: app.bundleIdentifier == "com.example.update" ? "108" : nil, bundleURL: app.bundleURL,
                iconURL: app.iconURL, locationName: app.locationName)
        })
        let store = try store(loader, probe: probe)
        await store.refresh(sources: [first, second])
        XCTAssertEqual(Set(store.entries.map(\.status)), [.updateAvailable, .needsSelection, .noSource])
        let selected = try XCTUnwrap(store.entries.first(where: { $0.status == .updateAvailable })?.selectedCandidate)
        XCTAssertEqual(selected.displayVersion, "2.3.0 (245)")
        XCTAssertEqual(selected.version.localizedDescription, notes)
        // Every catalog fetch stays inside the fixture loader, including an accidental refresh.
        let catalog = CatalogStore(client: loader, defaults: try defaults())
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        func descendants(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        for appearance in AppAppearance.allCases {
            for size in [DynamicTypeSize.large, .accessibility2] {
                let theme = appearance.visualTheme
                let themeName = appearance == .ios3 ? "classic" : String(describing: appearance)
                let name = themeName + (size.isAccessibilitySize ? "-large-type" : "")
                let content = UpdatesScreen(installedApps: store)
                    .environmentObject(catalog)
                    .environment(\.appVisualTheme, theme)
                    .dynamicTypeSize(size)
                    .preferredColorScheme(appearance.colorScheme)
                let host = UIHostingController(rootView: content)
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
                // System exercises the unforced standard appearance with a deterministic light trait.
                window.overrideUserInterfaceStyle = .light
                window.rootViewController = host
                window.makeKeyAndVisible()
                defer { window.isHidden = true; previous?.makeKeyAndVisible() }
                try await Task.sleep(for: .milliseconds(450))
                host.view.layoutIfNeeded()
                func refreshScrolls(_ view: UIView) -> [UIScrollView] {
                    let own = (view as? UIScrollView).flatMap { $0.refreshControl == nil ? nil : $0 }.map { [$0] } ?? []
                    return own + view.subviews.flatMap { refreshScrolls($0) }
                }
                let scrolls = refreshScrolls(host.view)
                XCTAssertEqual(scrolls.count, 1, "Installed updates must have one refresh owner in \(name)")
                let scroll = try XCTUnwrap(scrolls.first)
                let refreshControl = try XCTUnwrap(scroll.refreshControl)
                let refreshViews = descendants(host.view).compactMap { $0 as? UIRefreshControl } + scrolls.compactMap(\.refreshControl)
                XCTAssertEqual(Set(refreshViews.map(ObjectIdentifier.init)).count, 1,
                               "A nested refresh control must not compete for the pull gesture in \(name)")
                XCTAssertLessThanOrEqual(scroll.contentSize.width, scroll.bounds.width + 1,
                                         "Cards should wrap without horizontal scrolling in \(name)")
                for (position, offset) in [("top", -scroll.adjustedContentInset.top),
                                           ("lower", max(-scroll.adjustedContentInset.top,
                                                         scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom))] {
                    scroll.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                    try await Task.sleep(for: .milliseconds(150))
                    host.view.layoutIfNeeded()
                    let visibleCells = descendants(scroll).filter {
                        ($0 is UICollectionViewCell || $0 is UITableViewCell)
                            && $0.convert($0.bounds, to: scroll).intersects(scroll.bounds)
                    }
                    XCTAssertFalse(visibleCells.isEmpty, "The installed-app list should remain visible at \(name) \(position)")
                    for cell in visibleCells {
                        let frame = cell.convert(cell.bounds, to: scroll)
                        XCTAssertGreaterThanOrEqual(frame.minX, scroll.bounds.minX - 1,
                                                    "The leading card edge must remain visible at \(name) \(position)")
                        XCTAssertLessThanOrEqual(frame.maxX, scroll.bounds.maxX + 1,
                                                 "The trailing card edge must remain visible at \(name) \(position)")
                    }
                    XCTAssertTrue(scroll.refreshControl === refreshControl,
                                  "Scrolling must preserve the single refresh owner in \(name)")
                    let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                        XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
                    }
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "Installed updates \(name) \(position)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-installed-apps-\(name)-\(position).png"))
                }
            }
        }
    }
}
