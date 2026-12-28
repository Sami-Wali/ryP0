import XCTest
@testable import ryP0

// MARK: - Live Container App Scanner Tests

final class LiveContainerAppScannerTests: XCTestCase {

    // MARK: - Test state

    private var container: URL!
    private var applications: URL!

    // MARK: - Fixtures and helpers

    override func setUpWithError() throws {
        container = FileManager.default.temporaryDirectory.appendingPathComponent("LCScanner-\(UUID().uuidString)", isDirectory: true)
        applications = container.appendingPathComponent("Documents/Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: container)
    }

    private var root: LiveContainerScanRoot { LiveContainerScanRoot(url: applications, name: "Fixture apps") }

    @discardableResult
    private func app(_ folder: String, info: [String: Any] = [
        "CFBundleIdentifier": "com.example.app", "CFBundleDisplayName": "Example", "CFBundleShortVersionString": "1.2"
    ], lcInfo: [String: Any]? = nil) throws -> URL {
        let bundle = applications.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try write(info, to: bundle.appendingPathComponent("Info.plist"))
        if let lcInfo { try write(lcInfo, to: bundle.appendingPathComponent("LCAppInfo.plist")) }
        return bundle
    }

    private func write(_ plist: [String: Any], to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: url)
    }

    // MARK: - Test cases

    func testContainerIdentityRequiresRecognizedCurrentHost() {
        for scheme in ["livecontainer", "livecontainer2", "livecontainer3", "liveprocess"] {
            XCTAssertEqual(InstalledAppContainer.current(in: .init(homePath: "/host", hostScheme: scheme)), .liveContainer)
        }
        XCTAssertEqual(InstalledAppContainer.current(in: .init(homePath: "/host", hostScheme: "ZContainer")), .zContainer)
        XCTAssertNil(InstalledAppContainer.current(in: .init(homePath: "/host", hostScheme: "unknown")))
        XCTAssertNil(InstalledAppContainer.current(in: .init(homePath: "/host")))
        XCTAssertNil(InstalledAppContainer.current(in: .init(homePath: nil, hostScheme: "zcontainer")))
    }

    func testHostedRootsBelongOnlyToMatchingContainerAndKeepInheritedSharedPath() {
        for kind in [InstalledAppContainer.liveContainer, .zContainer] {
            let session = LiveContainerSession(homePath: "/host", hostScheme: kind == .liveContainer ? "livecontainer" : "zcontainer")
            let roots = LiveContainerAppScanner.hostedRoots(for: kind, session: session,
                homePath: "/host", sharedPath: "/shared")
            XCTAssertEqual(roots.map(\.url.path), ["/host/Documents/Applications", "/shared/LiveContainer/Applications"])
            XCTAssertEqual(roots.map(\.name), ["\(kind.title) private apps", "\(kind.title) shared apps"])
            let other: InstalledAppContainer = kind == .liveContainer ? .zContainer : .liveContainer
            XCTAssertTrue(LiveContainerAppScanner.hostedRoots(for: other, session: session,
                homePath: "/host", sharedPath: "/shared").isEmpty)
        }
        let unknown = LiveContainerSession(homePath: "/host", hostScheme: "unknown")
        for kind in InstalledAppContainer.allCases {
            XCTAssertTrue(LiveContainerAppScanner.hostedRoots(for: kind, session: unknown,
                homePath: "/host", sharedPath: "/shared").isEmpty)
        }
    }

    func testDeviceLocationNeverUsesContainerFolders() throws {
        let session = LiveContainerSession(homePath: "/host", hostScheme: "livecontainer")
        XCTAssertTrue(LiveContainerAppScanner.hostedRoots(for: .onDevice, session: session,
            homePath: "/host", sharedPath: "/shared").isEmpty)
        XCTAssertThrowsError(try LiveContainerAppScanner.roots(forSelectedFolder: container, container: .onDevice))
        XCTAssertEqual(Set(InstalledAppContainer.allCases.map(\.bookmarkKey)).count, 5)
        XCTAssertEqual(Set(InstalledAppContainer.allCases.map(\.choicesKey)).count, 5)
    }

    func testStrataAndKaguraKeepTheirOwnHostedRootsWithInheritedSchemes() {
        for (name, location) in [("Strata", InstalledAppContainer.strata), ("Kagura", .kagura)] {
            for scheme in ["livecontainer", "liveprocess"] {
                let session = LiveContainerSession(homePath: "/host", hostScheme: scheme, hostDisplayName: name)
                XCTAssertEqual(InstalledAppContainer.current(in: session), location)
                for other in InstalledAppContainer.allCases {
                    let roots = LiveContainerAppScanner.hostedRoots(for: other, session: session,
                                                                   homePath: "/host", sharedPath: "/shared")
                    XCTAssertEqual(roots.count, other == location ? (location == .kagura ? 3 : 2) : 0)
                    if other == location {
                        XCTAssertEqual(roots[0].url.path, location == .kagura
                            ? "/host/Documents/bindfs/var/jb/Applications" : "/host/Documents/Applications")
                        XCTAssertTrue(roots.allSatisfy { $0.name.contains(name) })
                    }
                }
            }
        }
        XCTAssertEqual(InstalledAppContainer.current(in: .init(homePath: "/host", hostScheme: "sbhost")), .kagura)
    }

    func testSelectedZContainerUsesItsOwnLabelAndInstalledMetadata() throws {
        try app("example.app")
        let roots = try LiveContainerAppScanner.roots(forSelectedFolder: container, container: .zContainer)
        let result = try LiveContainerAppScanner.scan(roots: roots)
        XCTAssertEqual(result.scannedLocations, ["Selected zContainer folder"])
        XCTAssertEqual(result.apps.first?.locationName, "Selected zContainer folder")
        XCTAssertEqual(result.apps.first?.version, "1.2")
        XCTAssertTrue(LiveContainerScanError.noLocations.message(for: .zContainer).contains("inside zContainer"))
        XCTAssertTrue(LiveContainerScanError.unrecognizedFolder.message(for: .zContainer).contains("zContainer folder"))
    }

    func testReadsOriginalIdentifierAndBothVersionsWithoutChangingMetadata() throws {
        let bundle = try app("patched.app", info: [
            "CFBundleIdentifier": "com.kdt.livecontainer", "CFBundleDisplayName": "Patched App",
            "CFBundleShortVersionString": "2.9", "CFBundleVersion": "432"
        ], lcInfo: ["doUseLCBundleId": true, "LCOrignalBundleIdentifier": "com.example.original"])
        let before = try Data(contentsOf: bundle.appendingPathComponent("LCAppInfo.plist"))
        let result = try LiveContainerAppScanner.scan(roots: [root])
        let installed = try XCTUnwrap(result.apps.first)
        XCTAssertEqual(installed.bundleIdentifier, "com.example.original")
        XCTAssertEqual(installed.name, "Patched App")
        XCTAssertEqual(installed.version, "2.9")
        XCTAssertEqual(installed.buildVersion, "432")
        XCTAssertEqual(installed.id, bundle.resolvingSymlinksInPath().path)
        XCTAssertEqual(installed.locationName, "Fixture apps")
        XCTAssertEqual(result.scannedLocations, ["Fixture apps"])
        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent("LCAppInfo.plist")), before)
    }

    func testLegacyOriginalIdentifierAndUnpatchedIdentifierFollowLCSettings() throws {
        try app("legacy.app", info: ["CFBundleIdentifier": "host", "doUseLCBundleId": true,
                                    "LCOrignalBundleIdentifier": "original"])
        try app("unpatched.app", info: ["CFBundleIdentifier": "actual"], lcInfo: [
            "doUseLCBundleId": false, "LCOrignalBundleIdentifier": "stale-value"
        ])
        let result = try LiveContainerAppScanner.scan(roots: [root])
        XCTAssertEqual(Set(result.apps.map(\.bundleIdentifier)), ["original", "actual"])
    }

    func testDuplicateIdentifiersKeepSeparateFolderIdentitiesAndBuildOnlyVersion() throws {
        try app("one.app")
        try app("two.app", info: ["CFBundleIdentifier": "com.example.app", "CFBundleVersion": "777"])
        let result = try LiveContainerAppScanner.scan(roots: [root, root])
        XCTAssertEqual(result.apps.count, 2)
        XCTAssertEqual(Set(result.apps.map(\.id)).count, 2)
        XCTAssertEqual(Set(result.apps.map(\.bundleIdentifier)), ["com.example.app"])
        let buildOnly = try XCTUnwrap(result.apps.first { $0.buildVersion == "777" })
        XCTAssertNil(buildOnly.version)
        XCTAssertEqual(buildOnly.name, "two")
        XCTAssertEqual(result.scannedLocations.count, 1)
    }

    func testMissingCorruptAndUnsafeOriginalMetadataAreSkippedWithWarnings() throws {
        try app("valid.app")
        let missing = try app("missing.app")
        try FileManager.default.removeItem(at: missing.appendingPathComponent("Info.plist"))
        let corrupt = try app("corrupt.app")
        try Data("broken plist".utf8).write(to: corrupt.appendingPathComponent("Info.plist"))
        try app("unknown-original.app", lcInfo: ["doUseLCBundleId": true])
        let badLCInfo = try app("corrupt-lc.app")
        try Data("broken LC plist".utf8).write(to: badLCInfo.appendingPathComponent("LCAppInfo.plist"))
        let result = try LiveContainerAppScanner.scan(roots: [root])
        XCTAssertEqual(result.apps.count, 1)
        XCTAssertEqual(result.warnings.count, 4)
    }

    func testAllCorruptAppsAndAllUnavailableRootsDoNotReportEmptySuccess() throws {
        try app("broken.app", info: [:])
        XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: [root]))
        let missing = LiveContainerScanRoot(url: container.appendingPathComponent("gone/Applications"), name: "Missing")
        XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: [missing]))
        XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: []))
    }

    func testEmptyRecognizedFolderSucceedsAndPartialRootFailureIsVisible() throws {
        let missing = LiveContainerScanRoot(url: container.appendingPathComponent("gone/Applications"), name: "Missing")
        let result = try LiveContainerAppScanner.scan(roots: [root, missing])
        XCTAssertTrue(result.apps.isEmpty)
        XCTAssertEqual(result.scannedLocations, ["Fixture apps"])
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testSelectedContainerDocumentsAndApplicationsResolveToSameRoot() throws {
        for selected in [container!, container.appendingPathComponent("Documents", isDirectory: true), applications!] {
            let roots = try LiveContainerAppScanner.roots(forSelectedFolder: selected)
            XCTAssertEqual(roots.count, 1)
            XCTAssertEqual(roots[0].url.path, applications.resolvingSymlinksInPath().path)
        }
        let shared = container.appendingPathComponent("Shared/LiveContainer", isDirectory: true)
        try FileManager.default.createDirectory(at: shared.appendingPathComponent("Applications"), withIntermediateDirectories: true)
        XCTAssertEqual(try LiveContainerAppScanner.roots(forSelectedFolder: shared).count, 1)
    }

    func testUnrecognizedAndMissingSelectionsAreRejected() throws {
        let random = container.appendingPathComponent("Unrelated", isDirectory: true)
        try FileManager.default.createDirectory(at: random, withIntermediateDirectories: true)
        XCTAssertThrowsError(try LiveContainerAppScanner.roots(forSelectedFolder: random))
        XCTAssertThrowsError(try LiveContainerAppScanner.roots(forSelectedFolder: random.appendingPathComponent("missing")))
        XCTAssertThrowsError(try LiveContainerAppScanner.roots(forSelectedFolder: URL(string: "https://example.com/Applications")!))
        XCTAssertThrowsError(try LiveContainerAppScanner.scan(roots: [LiveContainerScanRoot(url: random, name: "Unrelated")]))
    }

    func testSymlinkBundlesAndPlistsCannotEscapeTheSelectedFolder() throws {
        try app("valid.app")
        let outside = container.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try write(["CFBundleIdentifier": "outside"], to: outside.appendingPathComponent("Info.plist"))
        try FileManager.default.createSymbolicLink(at: applications.appendingPathComponent("linked.app"), withDestinationURL: outside)
        let linkedMetadata = try app("linked-metadata.app")
        try FileManager.default.removeItem(at: linkedMetadata.appendingPathComponent("Info.plist"))
        try FileManager.default.createSymbolicLink(at: linkedMetadata.appendingPathComponent("Info.plist"), withDestinationURL: outside.appendingPathComponent("Info.plist"))
        let result = try LiveContainerAppScanner.scan(roots: [root])
        XCTAssertEqual(result.apps.count, 1)
        XCTAssertEqual(result.warnings.count, 2)
        let linkedRoot = container.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkedRoot, withDestinationURL: applications)
        XCTAssertThrowsError(try LiveContainerAppScanner.roots(forSelectedFolder: linkedRoot))
    }

    func testSelectedContainerRejectsApplicationsEscapingThroughSymlink() throws {
        let fake = container.appendingPathComponent("FakeContainer", isDirectory: true)
        try FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fake.appendingPathComponent("Documents"), withDestinationURL: container.appendingPathComponent("Documents"))
        XCTAssertThrowsError(try LiveContainerAppScanner.roots(forSelectedFolder: fake))
    }

    func testOversizedPlistIsSkippedAndOnlyDirectAppChildrenAreScanned() throws {
        try app("valid.app")
        let oversized = try app("large.app")
        try write(["CFBundleIdentifier": "large", "padding": String(repeating: "x", count: 1_048_577)], to: oversized.appendingPathComponent("Info.plist"))
        let nested = applications.appendingPathComponent("archive/nested.app", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try write(["CFBundleIdentifier": "nested"], to: nested.appendingPathComponent("Info.plist"))
        let result = try LiveContainerAppScanner.scan(roots: [root])
        XCTAssertEqual(result.apps.count, 1)
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testDeclaredLocalIconIsReadAndEscapingIconIsIgnored() throws {
        let valid = try app("valid.app", info: ["CFBundleIdentifier": "valid", "CFBundleIcons": [
            "CFBundlePrimaryIcon": ["CFBundleIconFiles": ["AppIcon60x60"]]
        ]])
        try Data([1]).write(to: valid.appendingPathComponent("AppIcon60x60@3x.png"))
        try app("unsafe-icon.app", info: ["CFBundleIdentifier": "unsafe", "CFBundleIconFile": "../outside.png"])
        let result = try LiveContainerAppScanner.scan(roots: [root])
        XCTAssertEqual(result.apps.first { $0.bundleIdentifier == "valid" }?.iconURL?.lastPathComponent, "AppIcon60x60@3x.png")
        XCTAssertNil(result.apps.first { $0.bundleIdentifier == "unsafe" }?.iconURL)
    }
}
