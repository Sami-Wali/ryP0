import XCTest
@testable import ryP0

final class KaguraAppScannerTests: XCTestCase {
    private var home: URL!
    private var documents: URL { home.appendingPathComponent("Documents", isDirectory: true) }
    private var bindfs: URL { documents.appendingPathComponent("bindfs", isDirectory: true) }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("KaguraScanner-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    private func session(extensionMode: Bool = false) -> LiveContainerSession {
        LiveContainerSession(homePath: extensionMode ? home.appendingPathComponent("Extension").path : home.path,
            hostScheme: "sbhost", kaguraBindfsPath: extensionMode ? bindfs.path : nil)
    }

    private func roots(extensionMode: Bool = false) -> [LiveContainerScanRoot] {
        let session = session(extensionMode: extensionMode)
        return LiveContainerAppScanner.hostedRoots(for: .kagura, session: session,
            homePath: extensionMode ? home.appendingPathComponent("Extension").path : home.path)
    }

    @discardableResult private func app(_ name: String, in relative: String, id: String = "org.example.app",
                                      version: String = "1", build: String = "10", executable: Bool = true) throws -> URL {
        let bundle = documents.appendingPathComponent(relative, isDirectory: true)
            .appendingPathComponent(name + ".app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleDisplayName": name,
                                  "CFBundleShortVersionString": version, "CFBundleVersion": build,
                                  "CFBundleExecutable": "Executable"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            .write(to: bundle.appendingPathComponent("Info.plist"))
        if executable { try Data([0]).write(to: bundle.appendingPathComponent("Executable")) }
        let snapshot = bundle.deletingLastPathComponent().appendingPathComponent(KaguraUninstallState.filename)
        if !FileManager.default.fileExists(atPath: snapshot.path) {
            try state([], revision: 1, in: [relative])
        }
        return bundle
    }

    private func state(_ ids: [String], revision: Int = 1, in folders: [String]) throws {
        let data = try JSONSerialization.data(withJSONObject: ["format": "kagura-uninstall-state", "version": 1,
            "revision": revision, "uninstalledBundleIdentifiers": ids])
        for folder in folders {
            let path = documents.appendingPathComponent(folder).appendingPathComponent(KaguraUninstallState.filename)
            try data.write(to: path, options: .atomic)
        }
    }

    func testExtensionHostPathIdentifiesKaguraWhenMainBundleIsTheGuest() {
        let guest = LiveContainerSession(homePath: "/extension", hostBundleIdentifier: "com.ry0.ryP0",
                                        kaguraBindfsPath: "/host/Documents/bindfs")
        XCTAssertEqual(guest.hostInstaller, .kagura)
        XCTAssertEqual(InstalledAppContainer.current(in: guest), .kagura)
        XCTAssertEqual(guest.kaguraBindfsRoot?.path, "/host/Documents/bindfs")
        for invalid in ["relative/Documents/bindfs", "https://example.com/Documents/bindfs",
                        "/host/Other/bindfs", "/host/Documents/../Documents/bindfs"] {
            XCTAssertNil(LiveContainerSession(homePath: "/extension", kaguraBindfsPath: invalid).kaguraBindfsRoot)
        }
        let standalone = LiveContainerSession(homePath: nil, kaguraBindfsPath: "/host/Documents/bindfs")
        XCTAssertFalse(standalone.isHosted)
        XCTAssertNil(standalone.hostInstaller)
    }

    func testHostedAndExtensionModesUseRealHostFoldersAndKeepOtherContainersSeparate() {
        for mode in [false, true] {
            let roots = roots(extensionMode: mode)
            XCTAssertEqual(roots.map(\.url.path), [
                bindfs.appendingPathComponent("var/jb/Applications").path,
                bindfs.appendingPathComponent("Applications").path,
                documents.appendingPathComponent("Applications").path
            ])
            XCTAssertTrue(roots.allSatisfy { $0.container == .kagura })
            for other in InstalledAppContainer.allCases where other != .kagura {
                XCTAssertTrue(LiveContainerAppScanner.hostedRoots(for: other, session: session(extensionMode: mode),
                    homePath: home.path).isEmpty)
            }
        }
    }

    func testCanonicalAppsDisplaceStagingCopiesAndRetainInstalledVersionAndBuild() throws {
        let canonical = try app("Current", in: "bindfs/var/jb/Applications", version: "3", build: "30")
        try app("Rooted Copy", in: "bindfs/Applications", version: "2")
        try app("Staging Copy", in: "Applications", version: "1")
        try app("Other Rooted App", in: "bindfs/Applications", id: "org.example.rooted")
        try app("Other IPA", in: "Applications", id: "org.example.ipa")
        let result = try LiveContainerAppScanner.scan(roots: roots())
        XCTAssertEqual(result.apps.count, 3)
        let installed = try XCTUnwrap(result.apps.first { $0.bundleIdentifier == "org.example.app" })
        XCTAssertEqual(installed.version, "3")
        XCTAssertEqual(installed.buildVersion, "30")
        XCTAssertEqual(installed.bundleURL, canonical.resolvingSymlinksInPath())
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testExtensionScanDoesNotReportCachedGuestPayloadAsInstalledLibrary() throws {
        try app("Real Host App", in: "Applications", id: "org.example.host")
        try app("Cached Guest", in: "../Extension/Documents/Applications", id: "org.example.cached")
        let result = try LiveContainerAppScanner.scan(roots: roots(extensionMode: true))
        XCTAssertEqual(result.apps.map(\.bundleIdentifier), ["org.example.host"])
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testOptionalLayoutsAreQuietButMissingLibrariesAndBrokenAppsFailVisibly() throws {
        XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: roots()))
        try app("Incomplete", in: "Applications", executable: false)
        XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: roots()))
        try app("Working", in: "Applications", id: "org.example.working")
        let result = try LiveContainerAppScanner.scan(roots: roots())
        XCTAssertEqual(result.apps.map(\.bundleIdentifier), ["org.example.working"])
        XCTAssertEqual(result.warnings.count, 1)
        try app("TweakSettingsGuest", in: "Applications", id: "org.example.helper")
        XCTAssertEqual(try LiveContainerAppScanner.scan(roots: roots()).apps.count, 1)
    }

    func testFolderConnectionsDiscoverAllKaguraLayoutsWithinTheirGrant() throws {
        try app("Rootless", in: "bindfs/var/jb/Applications", id: "org.example.rootless")
        try app("Rooted", in: "bindfs/Applications", id: "org.example.rooted")
        try app("IPA", in: "Applications", id: "org.example.ipa")
        for selected in [home!, documents] {
            let selectedRoots = try LiveContainerAppScanner.roots(forSelectedFolder: selected, container: .kagura)
            XCTAssertEqual(selectedRoots.count, 3)
            XCTAssertEqual(try LiveContainerAppScanner.scan(roots: selectedRoots).apps.count, 3)
        }
        let bindfsRoots = try LiveContainerAppScanner.roots(forSelectedFolder: bindfs, container: .kagura)
        XCTAssertEqual(try LiveContainerAppScanner.scan(roots: bindfsRoots).apps.count, 2)
        let single = try LiveContainerAppScanner.roots(forSelectedFolder: documents.appendingPathComponent("Applications"),
                                                                   container: .kagura)
        XCTAssertEqual(try LiveContainerAppScanner.scan(roots: single).apps.map(\.bundleIdentifier), ["org.example.ipa"])
    }

    func testKaguraLinksCannotReadOutsideTheSelectedFolder() throws {
        try app("Outside", in: "Applications")
        let selection = home.appendingPathComponent("Separate/Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: selection, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: selection.appendingPathComponent("bindfs"), withDestinationURL: bindfs)
        try app("Canonical", in: "bindfs/var/jb/Applications")
        XCTAssertThrowsError(try LiveContainerAppScanner.roots(forSelectedFolder: selection, container: .kagura))
        let unsafe = try app("Unsafe", in: "Applications", id: "org.example.unsafe")
        try FileManager.default.removeItem(at: unsafe.appendingPathComponent("Executable"))
        try FileManager.default.createSymbolicLink(at: unsafe.appendingPathComponent("Executable"),
                                                  withDestinationURL: home.appendingPathComponent("outside"))
        XCTAssertEqual(try LiveContainerAppScanner.scan(roots: roots()).apps.count, 1)
    }

    func testUninstallMarkersExcludeEveryLeftoverCopyEvenWithAValidReceipt() throws {
        let folders = ["bindfs/var/jb/Applications", "bindfs/Applications", "Applications"]
        for folder in folders {
            let bundle = try app("Removed", in: folder)
            let receipt: [String: Any] = ["LCOrignalBundleIdentifier": "org.example.app", "LCDataUUID": "old-container"]
            try PropertyListSerialization.data(fromPropertyList: receipt, format: .binary, options: 0)
                .write(to: bundle.appendingPathComponent("LCAppInfo.plist"))
        }
        try state(["org.example.app"], revision: 2, in: folders)
        let before = try folders.map { try Data(contentsOf: documents.appendingPathComponent($0)
            .appendingPathComponent(KaguraUninstallState.filename)) }
        let result = try LiveContainerAppScanner.scan(roots: roots(extensionMode: true))
        XCTAssertTrue(result.apps.isEmpty, "Uninstall markers are authoritative until Kagura clears them.")
        XCTAssertTrue(result.warnings.isEmpty, "An intentionally empty installed list is a successful scan.")
        XCTAssertEqual(try folders.map { try Data(contentsOf: documents.appendingPathComponent($0)
            .appendingPathComponent(KaguraUninstallState.filename)) }, before, "ryP0 must never clear Kagura's markers.")
    }

    func testNewestStateAppliesAcrossStaleCopiesAndAllowsAnExplicitReinstall() throws {
        try app("Canonical", in: "bindfs/var/jb/Applications", version: "2")
        try app("Staging", in: "Applications", version: "1")
        try state(["org.example.app"], revision: 2, in: ["bindfs/var/jb/Applications"])
        XCTAssertTrue(try LiveContainerAppScanner.scan(roots: roots()).apps.isEmpty)
        try state([], revision: 3, in: ["Applications"])
        let reinstalled = try LiveContainerAppScanner.scan(roots: roots())
        XCTAssertEqual(reinstalled.apps.count, 1)
        XCTAssertEqual(reinstalled.apps.first?.version, "2")
    }

    func testSingleFolderGrantReadsOnlyItsLocalStateAndOtherContainersIgnoreMarkers() throws {
        try app("Removed", in: "Applications")
        try state(["org.example.app"], revision: 2, in: ["Applications"])
        let selected = try LiveContainerAppScanner.roots(forSelectedFolder: documents.appendingPathComponent("Applications"),
                                                        container: .kagura)
        XCTAssertTrue(try LiveContainerAppScanner.scan(roots: selected).apps.isEmpty)
        let live = LiveContainerScanRoot(url: documents.appendingPathComponent("Applications"), name: "LiveContainer")
        XCTAssertEqual(try LiveContainerAppScanner.scan(roots: [live]).apps.count, 1)
    }

    func testInvalidOrEscapingUninstallStateCannotProduceVerifiedInstalledResults() throws {
        try app("Example", in: "Applications")
        let file = documents.appendingPathComponent("Applications").appendingPathComponent(KaguraUninstallState.filename)
        for content in ["broken", #"{"format":"other","version":1,"revision":1,"uninstalledBundleIdentifiers":[]}"#,
                        #"{"format":"kagura-uninstall-state","version":2,"revision":1,"uninstalledBundleIdentifiers":[]}"#,
                        #"{"format":"kagura-uninstall-state","version":1,"revision":-1,"uninstalledBundleIdentifiers":[]}"#,
                        #"{"format":"kagura-uninstall-state","version":1,"revision":1,"uninstalledBundleIdentifiers":[42]}"#,
                        String(repeating: "x", count: 1_048_577)] {
            try Data(content.utf8).write(to: file)
            XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: roots()))
        }
        let outside = home.appendingPathComponent("outside.json")
        try Data(#"{"format":"kagura-uninstall-state","version":1,"revision":1,"uninstalledBundleIdentifiers":[]}"#.utf8)
            .write(to: outside)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
        XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: roots()))
    }

    func testMissingStateIsReportedWithoutReadingPrivateHostPreferences() throws {
        try app("Example", in: "Applications")
        let file = documents.appendingPathComponent("Applications").appendingPathComponent(KaguraUninstallState.filename)
        try FileManager.default.removeItem(at: file)
        let preferences = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        try FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["KAGURAUninstalledBundleIDs": ["org.example.app"]],
            format: .binary, options: 0).write(to: preferences.appendingPathComponent("jp.amania.kagura.plist"))
        let result = try LiveContainerAppScanner.scan(roots: roots())
        XCTAssertEqual(result.apps.count, 1)
        XCTAssertEqual(result.warnings.count, 1, "Older Kagura builds must report that uninstall state is unavailable.")
    }

    @MainActor func testAutomaticKaguraScanFeedsUpdatesAndRescansChangedAndRemovedApps() async throws {
        let bundle = try app("Installed", in: "bindfs/var/jb/Applications")
        let suite = "kagura-scan-updates-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = Data(#"{"name":"Source","identifier":"source","apps":[{"name":"Example","bundleIdentifier":"org.example.app","developerName":"Example","iconURL":"https://example.com/icon.png","versions":[{"version":"2","date":"2026-11-01","size":10,"downloadURL":"https://example.com/app.ipa"}]}]}"#.utf8)
        let loader = CatalogFixtureLoader(cached: nil, fresh: data)
        let store = InstalledAppsStore(container: .kagura, client: loader, defaults: defaults,
                                       hostedRoots: roots(extensionMode: true), session: session(extensionMode: true))
        XCTAssertTrue(store.usingHostedFolders)
        await store.refresh(sources: [.builtIn], force: false)
        XCTAssertEqual(store.entries.first?.status, .updateAvailable)
        XCTAssertEqual(store.updateCount, 1)
        try app("Installed", in: "bindfs/var/jb/Applications", version: "2", build: "10")
        await store.refresh(sources: [.builtIn], force: false)
        XCTAssertEqual(store.entries.first?.status, .upToDate)
        try state(["org.example.app"], revision: 2, in: ["bindfs/var/jb/Applications"])
        await store.refresh(sources: [.builtIn], force: false)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.updateCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.path), "Leftover files must not resurrect removed apps.")
        try state([], revision: 3, in: ["bindfs/var/jb/Applications"])
        await store.refresh(sources: [.builtIn], force: false)
        XCTAssertEqual(store.entries.first?.status, .upToDate)
        try FileManager.default.removeItem(at: bundle)
        await store.refresh(sources: [.builtIn], force: false)
        XCTAssertTrue(store.entries.isEmpty)
        let fetches = await loader.fetches
        XCTAssertEqual(fetches, 1, "Foreground scans must refresh installed metadata without unnecessary source requests.")
    }
}
