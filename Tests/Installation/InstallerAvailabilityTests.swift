import XCTest
import SwiftUI
import UIKit
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Installer Availability Tests

final class InstallerAvailabilityTests: XCTestCase {
    private let testDefaults = UserDefaults(suiteName: "ryp0-installer-\(UUID())")!

    // MARK: - Test cases

    @MainActor func testSavedSetupChoiceShowsInstallerWithoutClaimingDetection() throws {
        let suite = "ryp0-installer-setup-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: defaults,
                                                 canOpen: { $0.scheme == "zeus" })
        defaults.set("zContainer", forKey: InstallerAvailability.setupContainerPreferenceKey)
        availability.refresh()
        XCTAssertEqual(availability.visibleInstallers(showAll: false), [.zContainer, .zeus])
        XCTAssertFalse(availability.contains(.zContainer))

        defaults.set("Strata", forKey: InstallerAvailability.setupContainerPreferenceKey)
        availability.refresh()
        XCTAssertEqual(availability.visibleInstallers(showAll: false), [.strata, .zeus])
    }

    @MainActor func testActualCatalogMenuUpdatesWhenZContainerFolderIsLinked() async throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("Native menu activation requires iOS 17.4.") }
        let suite = "ryp0-installer-menu-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = parent.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = Data(#"{"name":"Test","identifier":"test","apps":[{"name":"Example","bundleIdentifier":"example.install","developerName":"Example","iconURL":"","versions":[{"version":"1.0","date":"2026-10-10","size":100,"downloadURL":"https://example.com/app.ipa"}]}]}"#.utf8)
        let loader = CatalogFixtureLoader(cached: data, fresh: data)
        let catalog = CatalogStore(client: loader, defaults: defaults)
        await catalog.refreshAndWait()
        let app = try XCTUnwrap(catalog.appEntries(matching: "Example").first?.app)
        let zContainer = InstalledAppsStore(container: .zContainer, defaults: defaults, hostedRoots: [])
        let containers = InstalledAppContainersStore(zContainer: zContainer)
        let availability = InstallerAvailability(session: .init(homePath: "/private/host", hostScheme: "sbhost"), kaguraRuntimeAvailable: { false },
                                                 containers: containers, defaults: defaults, canOpen: { _ in false })
        let registry = RegisteredInstallerStore(defaults: defaults)
        let view = CatalogAppCard(app: app, index: 0, onOpen: {}, installerAvailability: availability, registeredInstallerStore: registry)
            .padding().environmentObject(catalog).defaultAppStorage(defaults)
        let host = UIHostingController(rootView: view)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        func menuTitles(in host: UIViewController) async throws -> [String] {
            try await Task.sleep(for: .milliseconds(400))
            host.view.layoutIfNeeded()
            func menuButton(in view: UIView) -> UIButton? {
                if let button = view as? UIButton, button.menu != nil { return button }
                return view.subviews.lazy.compactMap { menuButton(in: $0) }.first
            }
            let trigger = try XCTUnwrap(menuButton(in: host.view))
            let interaction = try XCTUnwrap(trigger.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
            defer { interaction.dismissMenu() }
            trigger.performPrimaryAction()
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertTrue(trigger.isHeld)
            func titles(in menu: UIMenu) -> [String] {
                menu.children.flatMap { element in
                    if let action = element as? UIAction { return [action.title] }
                    if let child = element as? UIMenu { return titles(in: child) }
                    return []
                }
            }
            return titles(in: try XCTUnwrap(trigger.menu))
        }

        let before = try await menuTitles(in: host)
        XCTAssertTrue(before.contains(LocalIPAInstaller.liveContainer.title))
        XCTAssertFalse(before.contains(LocalIPAInstaller.zContainer.title))
        let alpha = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=com.example.alpha&name=Alpha&formats=ipa"))
        let beta = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=org.example.beta&name=Beta&formats=tipa"))
        XCTAssertTrue(registry.receive(alpha, scheme: "ryp0"))
        XCTAssertTrue(registry.receive(beta, scheme: "ryp0"))
        let beforeConsent = try await menuTitles(in: host)
        XCTAssertFalse(beforeConsent.contains(String(localized: "Install in \("Alpha")")))
        registry.approve(try XCTUnwrap(registry.pending))
        registry.approve(try XCTUnwrap(registry.pending))
        let filtered = try await menuTitles(in: host)
        XCTAssertTrue(filtered.contains(String(localized: "Install in \("Alpha")")))
        XCTAssertFalse(filtered.contains(String(localized: "Install in \("Beta")")))
        let newBeta = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=org.example.beta&name=Beta&formats=ipa,tipa"))
        XCTAssertTrue(registry.receive(newBeta, scheme: "ryp0"))
        registry.approve(try XCTUnwrap(registry.pending))
        let dynamic = try await menuTitles(in: host)
        XCTAssertTrue(dynamic.contains(String(localized: "Install in \("Alpha")")))
        XCTAssertTrue(dynamic.contains(String(localized: "Install in \("Beta")")))

        await zContainer.linkFolder(folder, sources: [])
        XCTAssertTrue(zContainer.offersContainerInstall)
        let after = try await menuTitles(in: host)
        XCTAssertEqual(after.filter { $0 == LocalIPAInstaller.zContainer.title }.count, 1)
        let details = UIHostingController(rootView: AppDetailsScreen(app: app, descriptionClient: nil,
            installerAvailability: availability, registeredInstallerStore: registry).environmentObject(catalog).defaultAppStorage(defaults))
        window.rootViewController = details
        let detailActions = try await menuTitles(in: details)
        XCTAssertTrue(detailActions.contains(String(localized: "Install in \("Alpha")")))
        XCTAssertTrue(detailActions.contains(String(localized: "Install in \("Beta")")))
        XCTAssertTrue(detailActions.contains(LocalIPAInstaller.liveContainer.title))
        XCTAssertEqual(detailActions.filter { $0 == LocalIPAInstaller.zContainer.title }.count, 1)
        window.rootViewController = host
        zContainer.disconnectFolder()
        registry.remove(try XCTUnwrap(registry.installers.first { $0.id == "com.example.alpha" }))
        let disconnected = try await menuTitles(in: host)
        XCTAssertFalse(disconnected.contains(String(localized: "Install in \("Alpha")")))
        XCTAssertTrue(disconnected.contains(String(localized: "Install in \("Beta")")))
        XCTAssertFalse(disconnected.contains(LocalIPAInstaller.zContainer.title))
    }

    func testKaguraClassPrefixIsCaseSensitiveAndAnchored() {
        XCTAssertTrue(KaguraRuntime.isGuestClassName("KGGuestRuntime"))
        XCTAssertTrue(KaguraRuntime.isGuestClassName("KGApplicationWorkspace"))
        for name in ["NSObject", "OtherApplicationWorkspace", "SomeKGClass", "kgGuestRuntime", ""] {
            XCTAssertFalse(KaguraRuntime.isGuestClassName(name))
        }
    }

    @MainActor func testKaguraRuntimeRevealsInstallerWithoutURLSchemeOrContainerEnvironment() {
        var runtimeAvailable = true
        let availability = InstallerAvailability(
            session: .init(homePath: nil), kaguraRuntimeAvailable: { runtimeAvailable },
            defaults: testDefaults, workspaceCanOpen: { _ in false },
            canOpen: { _ in false })
        XCTAssertEqual(availability.installers, [.kagura])
        XCTAssertTrue(availability.shows(.kagura, showAll: false))
        XCTAssertTrue(availability.shows(.liveContainer, showAll: false))

        runtimeAvailable = false
        availability.refresh()
        XCTAssertFalse(availability.shows(.kagura, showAll: false))
    }

    @MainActor func testNoDetectedInstallerLeavesOnlyTheDownloadFlow() {
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: { _ in false })
        XCTAssertTrue(availability.installers.isEmpty)
        for installer in LocalIPAInstaller.allCases { XCTAssertFalse(availability.contains(installer)) }
    }

    @MainActor func testKaguraGuestDoesNotTreatItsPermissiveURLBridgeAsInstallerDetection() {
        let unsupported = TrollStoreCompatibility(version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        let sessions: [LiveContainerSession] = [
            .init(homePath: "/private/host", hostScheme: "sbhost"),
            .init(homePath: "/private/host", hostScheme: "liveprocess", hostBundleIdentifier: "jp.amania.kagura.LiveProcess")
        ]
        for session in sessions {
            var queries = 0
            let availability = InstallerAvailability(session: session, kaguraRuntimeAvailable: { false },
                                                     defaults: testDefaults, workspaceCanOpen: { _ in false }, canOpen: { _ in
                queries += 1
                return true // Kagura accepts every non-file URL, even for absent installers.
            })
            for _ in 0..<2 {
                XCTAssertEqual(availability.installers, [.kagura])
                XCTAssertEqual(availability.visibleInstallers(showAll: false, compatibility: unsupported), [.kagura, .liveContainer])
                let supported = TrollStoreCompatibility(version: .init(majorVersion: 17, minorVersion: 0, patchVersion: 0))
                XCTAssertEqual(availability.visibleInstallers(showAll: false, compatibility: supported), [.kagura, .trollStore, .liveContainer])
                XCTAssertEqual(availability.visibleInstallers(showAll: true, compatibility: unsupported), LocalIPAInstaller.allCases)
                availability.refresh()
            }
            XCTAssertEqual(queries, 0, "The host's routing result cannot establish installer presence.")
        }
    }

    @MainActor func testKaguraRuntimeOverridesMissingOrGenericContainerIdentity() {
        let unsupported = TrollStoreCompatibility(version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        for session in [LiveContainerSession(homePath: nil), .init(homePath: "/private/host", hostScheme: "liveprocess")] {
            let availability = InstallerAvailability(session: session, kaguraRuntimeAvailable: { true },
                                                     defaults: testDefaults, workspaceCanOpen: { _ in false }, canOpen: { _ in true })
            XCTAssertEqual(availability.visibleInstallers(showAll: false, compatibility: unsupported), [.kagura, .liveContainer])
            XCTAssertFalse(availability.contains(.liveContainer))
            XCTAssertFalse(availability.contains(.altStore))
        }
    }

    @MainActor func testKaguraGuestDetectsZeusAndZContainerThroughLaunchServices() {
        var schemes = Set(["zeus", "zcontainer"])
        let availability = InstallerAvailability(
            session: .init(homePath: "/private/host", hostScheme: "sbhost"),
            defaults: testDefaults, workspaceCanOpen: { schemes.contains($0.scheme ?? "") },
            canOpen: { _ in XCTFail("Kagura's URL bridge is not a detection source"); return true })
        XCTAssertEqual(availability.installers, [.kagura, .zContainer, .zeus])

        schemes.remove("zeus")
        availability.refresh()
        XCTAssertEqual(availability.installers, [.kagura, .zContainer])
    }

    @MainActor func testZContainerGuestCanDetectKaguraWhenUIKitCannot() {
        let availability = InstallerAvailability(
            session: .init(homePath: "/private/host", hostScheme: "zcontainer"), kaguraRuntimeAvailable: { false },
            defaults: testDefaults, workspaceCanOpen: { $0.scheme == "kagura" }, canOpen: { _ in false })
        XCTAssertEqual(availability.installers, [.kagura, .zContainer])
    }

    @MainActor func testOnlyInstalledDestinationsAreShownInMenuOrder() {
        let schemes = Set(["livecontainer", "zcontainer", "kagura", "sidestore"])
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: { schemes.contains($0.scheme ?? "") })
        XCTAssertEqual(availability.installers, [.kagura, .liveContainer, .strata, .zContainer, .sideStore])
        XCTAssertFalse(availability.contains(.altStore))
        XCTAssertFalse(availability.contains(.zeus))
    }

    @MainActor func testRyC0IsNotOfferedAsAnInstaller() {
        for session in [LiveContainerSession(homePath: nil), .init(homePath: "/private/host", hostScheme: "ryc0")] {
            let availability = InstallerAvailability(session: session, kaguraRuntimeAvailable: { false }, defaults: testDefaults,
                                                     workspaceCanOpen: { $0.scheme == "ryc0" }, canOpen: { $0.scheme == "ryc0" })
            XCTAssertTrue(availability.installers.isEmpty)
            XCTAssertFalse(availability.visibleInstallers(showAll: true).contains(.ryC0))
        }
    }

    @MainActor func testOnlyZContainerGuestsRequireLiveContainerToBeDetected() {
        func availability(_ scheme: String, kagura: Bool = false, installed: Set<String> = []) -> InstallerAvailability {
            InstallerAvailability(session: .init(homePath: "/private/host", hostScheme: scheme),
                                  kaguraRuntimeAvailable: { kagura }, defaults: testDefaults,
                                  workspaceCanOpen: { installed.contains($0.scheme ?? "") }, canOpen: { _ in false })
        }
        let guest = availability("zcontainer")
        XCTAssertFalse(guest.shows(.liveContainer, showAll: false))
        XCTAssertTrue(guest.shows(.liveContainer, showAll: true))
        XCTAssertTrue(guest.shows(.zContainer, showAll: false))
        XCTAssertTrue(availability("zcontainer", installed: ["livecontainer"]).shows(.liveContainer, showAll: false))
        for scheme in ["livecontainer", "strata", "kagura", "ryc0", "unknown"] {
            XCTAssertTrue(availability(scheme).shows(.liveContainer, showAll: false), scheme)
        }
        XCTAssertTrue(availability("zcontainer", kagura: true).shows(.liveContainer, showAll: false))
    }

    @MainActor func testFeatherIsDetectedByItsScheme() {
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: { $0.scheme == "feather" })
        XCTAssertEqual(availability.installers, [.feather])
    }

    @MainActor func testBothAltStoreSchemesProduceOneDestination() {
        for schemes in [Set(["altstore-classic"]), Set(["altstore"]), Set(["altstore-classic", "altstore"])] {
            let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: { schemes.contains($0.scheme ?? "") })
            XCTAssertEqual(availability.installers, [.altStore])
        }
    }

    @MainActor func testCurrentHostRemainsDetectedWhenItsGuestCannotQueryIt() {
        for (scheme, installer) in [("livecontainer", LocalIPAInstaller.liveContainer), ("zcontainer", .zContainer)] {
            let availability = InstallerAvailability(
                session: .init(homePath: "/private/var/mobile/host", hostScheme: scheme), kaguraRuntimeAvailable: { false },
                defaults: testDefaults, workspaceCanOpen: { _ in false }, canOpen: { _ in false })
            XCTAssertEqual(availability.installers, [installer])
        }
        let standalone = InstallerAvailability(session: .init(homePath: nil, hostScheme: "zcontainer"), defaults: testDefaults, canOpen: { _ in false })
        XCTAssertTrue(standalone.installers.isEmpty)
    }

    @MainActor func testRefreshDetectsNewAndRemovedInstallers() {
        var schemes = Set(["zeus"])
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: { schemes.contains($0.scheme ?? "") })
        XCTAssertEqual(availability.installers, [.zeus])
        schemes = ["zcontainer", "sidestore"]
        availability.refresh()
        XCTAssertEqual(availability.installers, [.zContainer, .sideStore])
        schemes = []
        availability.refresh()
        XCTAssertTrue(availability.installers.isEmpty)
    }

    @MainActor func testShowAllOffersEveryInstallerWithoutClaimingTheyAreDetected() {
        let unsupported = TrollStoreCompatibility(version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        let supported = TrollStoreCompatibility(version: .init(majorVersion: 17, minorVersion: 0, patchVersion: 0))
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: { _ in false })
        let expected: [LocalIPAInstaller] = [.kagura, .trollStore, .liveContainer, .strata, .zContainer, .altStore, .sideStore, .zeus, .feather]

        XCTAssertTrue(availability.visibleInstallers(showAll: false, compatibility: unsupported).isEmpty)
        for compatibility in [unsupported, supported] {
            let visible = availability.visibleInstallers(showAll: true, compatibility: compatibility)
            XCTAssertEqual(visible, expected)
            XCTAssertEqual(Set(visible).count, visible.count, "Show All must include each destination only once.")
            XCTAssertTrue(availability.installers.isEmpty, "Showing an installer must not mark it as installed.")
            for installer in expected {
                XCTAssertTrue(availability.shows(installer, showAll: true, compatibility: compatibility))
                XCTAssertFalse(availability.contains(installer))
            }
        }
    }

    @MainActor func testAutomaticMenuCombinesDetectedInstallersWithExactTrollStoreCompatibility() {
        let schemes = Set(["livecontainer", "sidestore"])
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: { schemes.contains($0.scheme ?? "") })
        let supported = TrollStoreCompatibility(version: .init(majorVersion: 17, minorVersion: 0, patchVersion: 0))
        let unsupported = [
            TrollStoreCompatibility(version: .init(majorVersion: 17, minorVersion: 0, patchVersion: 1)),
            TrollStoreCompatibility(version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        ]

        XCTAssertEqual(availability.visibleInstallers(showAll: false, compatibility: supported),
                       [.trollStore, .liveContainer, .strata, .sideStore])
        XCTAssertTrue(availability.shows(.trollStore, showAll: false, compatibility: supported))
        XCTAssertFalse(availability.contains(.trollStore), "Compatibility cannot establish that TrollStore is installed.")
        for compatibility in unsupported {
            XCTAssertEqual(availability.visibleInstallers(showAll: false, compatibility: compatibility),
                           [.liveContainer, .strata, .sideStore])
            XCTAssertFalse(availability.shows(.trollStore, showAll: false, compatibility: compatibility))
            XCTAssertTrue(availability.shows(.sideStore, showAll: false, compatibility: compatibility))
            XCTAssertFalse(availability.shows(.altStore, showAll: false, compatibility: compatibility))
        }
    }

    @MainActor func testChangingShowAllDoesNotRescanOrReplaceGenuineDetection() {
        var schemes = Set(["zcontainer", "altstore-classic", "altstore"])
        var queries = 0
        let availability = InstallerAvailability(session: .init(homePath: nil), defaults: testDefaults, canOpen: {
            queries += 1
            return schemes.contains($0.scheme ?? "")
        })
        let compatibility = TrollStoreCompatibility(version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        let originalQueries = queries
        XCTAssertEqual(availability.installers, [.zContainer, .altStore])

        // Changing the preference controls visibility immediately; only the
        // separate foreground refresh should replace the detection snapshot.
        schemes = ["zeus"]
        for showAll in [true, false, true, false] {
            let visible = availability.visibleInstallers(showAll: showAll, compatibility: compatibility)
            XCTAssertEqual(visible, showAll ? LocalIPAInstaller.allCases : [.zContainer, .altStore])
            XCTAssertEqual(queries, originalQueries)
            XCTAssertEqual(availability.installers, [.zContainer, .altStore])
            XCTAssertTrue(availability.contains(.altStore))
            XCTAssertFalse(availability.contains(.zeus))
        }
        availability.refresh()
        XCTAssertGreaterThan(queries, originalQueries)
        XCTAssertEqual(availability.visibleInstallers(showAll: false, compatibility: compatibility), [.zeus])
        XCTAssertFalse(availability.contains(.altStore))
        XCTAssertTrue(availability.contains(.zeus))
    }

    func testEveryQueriedSchemeIsDeclaredInTheCurrentBuild() throws {
        let declared = Set(try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String]))
        XCTAssertTrue(Set(LocalIPAInstaller.allCases.flatMap(\.querySchemes)).isSubset(of: declared))
    }

    @MainActor func testLiveContainerShortcutIsVisibleOutsideZContainerWithoutInstallerDetection() {
        for scheme: String? in ["livecontainer", "livecontainer2", "livecontainer3", "liveprocess",
                                "strata", "kagura", "sbhost", "ryc0", "custom-clone", nil] {
            let availability = InstallerAvailability(
                session: .init(homePath: "/private/host", hostScheme: scheme),
                kaguraRuntimeAvailable: { false }, defaults: testDefaults,
                workspaceCanOpen: { _ in false }, canOpen: { _ in false })
            XCTAssertTrue(availability.shows(.liveContainer, showAll: false))
            XCTAssertEqual(availability.visibleInstallers(showAll: false).filter { $0 == .liveContainer }.count, 1)
        }
    }
}
