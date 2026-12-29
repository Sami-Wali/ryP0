import XCTest
import SwiftUI
@testable import ryP0

final class PackagePreferenceTests: XCTestCase {
    private func version(_ format: AppPackageFormat, number: String = "2", date: String = "2026-11-01",
                         channel: String = "release", bundle: String? = nil) -> AppVersion {
        AppVersion(version: number, buildVersion: nil, date: date,
                   downloadURL: "https://example.com/App-\(number).\(format.rawValue)", size: 10,
                   sha256: nil, localizedDescription: nil, minOSVersion: nil, releaseChannel: channel,
                   ipaBundleIdentifier: bundle, sourceAppName: "Example")
    }

    private func app(_ versions: [AppVersion], project: Bool = false, category: String? = nil) -> RepositoryApp {
        RepositoryApp(name: "Example", bundleIdentifier: "org.example.app", developerName: "Developer",
                      subtitle: nil, localizedDescription: nil, iconURL: "https://example.com/icon.png",
                      tintColor: nil, category: category, updatePolicy: nil, githubURL: "https://github.com/example/app",
                      screenshots: nil, screenshotURLs: nil, automation: nil, importSource: nil,
                      status: nil, versions: versions, appPermissions: nil, githubProjectCard: project)
    }

    func testTIPABadgeDoesNotDependOnPreferredPackage() {
        let ipa = version(.ipa)
        let tipa = version(.tipa, number: "1")
        XCTAssertFalse(CatalogCardData(app: app([]), index: 0).hasTIPA)
        XCTAssertFalse(CatalogCardData(app: app([ipa]), index: 0).hasTIPA)
        XCTAssertTrue(CatalogCardData(app: app([tipa]), index: 0).hasTIPA)
        XCTAssertTrue(CatalogCardData(app: app([ipa, tipa], project: true), index: 0).hasTIPA)
    }

    @MainActor func testTIPABadgeFitsCompactCard() async throws {
        XCTAssertNotNil(MenuIcons.trollStore)
        let entry = app([version(.ipa), version(.tipa)], category: "Exploit")
        let card = CatalogAppCard(app: entry, index: 0, onOpen: {})
            .environmentObject(CatalogStore())
            .tint(.mint)
            .frame(width: 320)
        // A hosted window renders the native install menu alongside the badge.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: card)
        host.safeAreaRegions = []
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        let size = host.sizeThatFits(in: CGSize(width: 320, height: 200))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let bounds = host.view.bounds
            host.view.drawHierarchy(in: bounds.offsetBy(dx: (size.width - bounds.width) / 2,
                                                        dy: (size.height - bounds.height) / 2),
                                    afterScreenUpdates: true)
        }
        XCTAssertEqual(image.size.width, 320)
        XCTAssertEqual(image.size.height, 100)
        let attachment = XCTAttachment(image: image)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDefaultIPAAndSavedTIPAPrioritySurviveReload() throws {
        let suite = "package-priority-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppPackageFormat.preferred(in: defaults), .ipa)
        defaults.set(true, forKey: AppPackageFormat.preferenceKey)
        XCTAssertEqual(AppPackageFormat.preferred(in: try XCTUnwrap(UserDefaults(suiteName: suite))), .tipa)
    }

    func testPriorityOverridesSourceOrderAndFallsBackWithoutHidingFiles() {
        let ipa = version(.ipa)
        let tipa = version(.tipa, date: "2026-11-02")
        for versions in [[tipa, ipa], [ipa, tipa]] {
            let entry = app(versions)
            XCTAssertEqual(entry.preferredInstallVersion?.downloadURL, ipa.downloadURL)
            XCTAssertEqual(entry.preferredInstallVersion(format: .tipa)?.downloadURL, tipa.downloadURL)
            XCTAssertEqual(ReleaseVersionSelection.latest(for: entry, liveHistory: nil,
                           managedCatalog: true, preferredFormat: .tipa)?.downloadURL, tipa.downloadURL)
            XCTAssertEqual(ReleaseVersionSelection.versions(for: entry, liveHistory: nil, managedCatalog: true).count, 2)
        }
        XCTAssertEqual(app([tipa]).preferredInstallVersion?.downloadURL, tipa.downloadURL)
        XCTAssertEqual(app([ipa]).preferredInstallVersion(format: .tipa)?.downloadURL, ipa.downloadURL)
        XCTAssertNil(app([]).preferredInstallVersion)
    }

    func testPublishedReleaseStillTakesPriorityOverActions() {
        let published = version(.ipa)
        let actions = version(.tipa, date: "2026-11-03", channel: "actions")
        XCTAssertEqual(app([actions, published]).preferredInstallVersion(format: .tipa)?.downloadURL, published.downloadURL)
        XCTAssertEqual(app([actions]).preferredInstallVersion?.downloadURL, actions.downloadURL)
    }

    func testProjectQuickInstallUsesPriorityWithinEachApp() throws {
        let ipa = version(.ipa, bundle: "org.example.app")
        let tipa = version(.tipa, bundle: "org.example.app")
        let entry = app([tipa, ipa], project: true)
        for format in AppPackageFormat.allCases {
            let members = entry.projectInstallMembers(in: entry.versions, preferredFormat: format)
            XCTAssertEqual(members.count, 1)
            XCTAssertEqual(members.first?.preferredInstallVersion(format: format)?.packageFormat, format)
        }
    }

    func testProjectVariantsWithDifferentBundleIDsRespectFormatBeforeNameDeduplication() {
        let ipa = version(.ipa, bundle: "org.example.standard")
        let tipa = version(.tipa, date: "2026-11-02", bundle: "org.example.trollstore")
        let entry = app([tipa, ipa], project: true)
        for format in AppPackageFormat.allCases {
            let members = entry.projectInstallMembers(in: entry.versions, preferredFormat: format)
            XCTAssertEqual(members.count, 1)
            XCTAssertEqual(members.first?.preferredInstallVersion(format: format)?.packageFormat, format)
        }
    }

    func testPackageMetadataRecognizesMirroredAndUppercaseTIPA() {
        var mirrored = version(.ipa)
        mirrored.sourceAssetName = "App.TIPA"
        XCTAssertEqual(mirrored.packageFormat, .tipa)
        mirrored.sourceAssetName = nil
        mirrored.upstreamAssetURL = "https://example.com/App.TIPA?download=1"
        XCTAssertEqual(mirrored.packageFormat, .tipa)
    }

    func testInstalledUpdatesUsePriorityAndPreserveCandidateSelection() throws {
        let entry = app([version(.tipa), version(.ipa)])
        let catalog = InstalledCatalogSnapshot(source: .builtIn,
            repository: Repository(name: "Example", identifier: "example", sourceURL: nil, iconURL: nil,
                                   categories: nil, news: nil, apps: [entry]), isCached: false)
        let installed = InstalledApplication(id: "copy", name: "Example", bundleIdentifier: entry.bundleIdentifier,
            version: "1", buildVersion: nil, bundleURL: URL(fileURLWithPath: "/tmp/Example.app"),
            iconURL: nil, locationName: "LiveContainer")
        let ipa = try XCTUnwrap(InstalledAppUpdateMatcher.updates(for: [installed], catalogs: [catalog]).first)
        let selectedID = try XCTUnwrap(ipa.selectedCandidate?.id)
        let tipa = try XCTUnwrap(InstalledAppUpdateMatcher.updates(for: [installed], catalogs: [catalog],
            choices: [installed.id: selectedID], preferredFormat: .tipa).first)
        XCTAssertEqual(ipa.status, .updateAvailable)
        XCTAssertEqual(ipa.selectedCandidate?.version.packageFormat, .ipa)
        XCTAssertEqual(tipa.selectedCandidate?.id, selectedID)
        XCTAssertEqual(tipa.selectedCandidate?.version.packageFormat, .tipa)
        XCTAssertEqual(tipa.selectedCandidate?.history.count, 2)
    }

    @MainActor func testStoredPriorityUpdatesExistingInstalledResultsWithoutNetworkRefresh() async throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "name": "Example", "identifier": "example", "apps": [[
                "name": "Example", "bundleIdentifier": "org.example.app", "developerName": "Developer",
                "iconURL": "https://example.com/icon.png", "versions": [
                    ["version": "2", "date": "2026-11-01", "size": 10, "downloadURL": "https://example.com/App.tipa"],
                    ["version": "2", "date": "2026-11-01", "size": 10, "downloadURL": "https://example.com/App.ipa"]
                ]
            ]]
        ])
        let loader = CatalogFixtureLoader(cached: nil, fresh: data)
        let suite = "stored-package-priority-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let installed = InstalledApplication(id: "copy", name: "Example", bundleIdentifier: "org.example.app",
            version: "1", buildVersion: nil, bundleURL: URL(fileURLWithPath: "/tmp/Example.app"),
            iconURL: nil, locationName: "Device")
        let store = InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults,
            deviceAccess: { true }, deviceScan: {
                LiveContainerScanResult(apps: [installed], warnings: [], scannedLocations: ["Device"])
            })
        await store.refresh(sources: [.builtIn])
        XCTAssertEqual(store.entries.first?.selectedCandidate?.version.packageFormat, .ipa)
        defaults.set(true, forKey: AppPackageFormat.preferenceKey)
        store.reloadPackagePreference()
        XCTAssertEqual(store.entries.first?.selectedCandidate?.version.packageFormat, .tipa)
        let fetches = await loader.fetches
        XCTAssertEqual(fetches, 1)
    }

    @MainActor func testQuickInstallMenuReactsToSavedPriority() async throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("Native menu activation requires iOS 17.4.") }
        let suite = "quick-install-priority-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let entry = app([version(.tipa), version(.ipa)])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let content = CatalogAppCard(app: entry, index: 0, onOpen: {})
            .environmentObject(CatalogStore())
            .defaultAppStorage(defaults)
            .environment(\.appVisualTheme, .standard)

        let host = UIHostingController(rootView: content)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        for format in AppPackageFormat.allCases {
            defaults.set(format == .tipa, forKey: AppPackageFormat.preferenceKey)
            try await Task.sleep(for: .milliseconds(350))
            host.view.layoutIfNeeded()
            let trigger = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIButton }.first { $0.menu != nil })
            trigger.performPrimaryAction()
            try await Task.sleep(for: .milliseconds(200))
            let menu = try XCTUnwrap(trigger.menu)
            let titles = actions(menu).map(\.title)
            XCTAssertTrue(titles.contains(version(format).packageDownloadTitle), "Quick Install must follow the saved format.")
            for interaction in trigger.interactions.compactMap({ $0 as? UIContextMenuInteraction }) {
                interaction.dismissMenu()
            }
        }
    }

    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor private func actions(_ menu: UIMenu) -> [UIAction] {
        menu.children.flatMap { element in
            if let action = element as? UIAction { return [action] }
            if let submenu = element as? UIMenu { return actions(submenu) }
            return []
        }
    }

    func testLiveHistoryRetainsBothFormatsAndCanSwitchPriorityWithoutRefetching() async throws {
        let session = HTTPStubURLProtocol.session { _ in
            let assets = ["App.ipa", "App.TIPA", "App.zip"].map { name in
                ["name": name, "size": 10, "browser_download_url": "https://example.com/\(name)"] as [String: Any]
            }
            return (200, try JSONSerialization.data(withJSONObject: [["tag_name": "v2", "published_at": "2026-11-01",
                "assets": assets]]))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let client = GitHubReleaseClient(session: session, cacheDirectory: cache)
        let entry = app([version(.ipa)])
        let fetched = try await client.history(for: entry, managedCatalog: false)
        let history = try XCTUnwrap(fetched)
        XCTAssertEqual(Set(history.versions.map(\.packageFormat)), Set(AppPackageFormat.allCases))
        for format in AppPackageFormat.allCases {
            XCTAssertEqual(ReleaseVersionSelection.latest(for: entry, liveHistory: history,
                managedCatalog: false, preferredFormat: format)?.packageFormat, format)
        }
    }
}
