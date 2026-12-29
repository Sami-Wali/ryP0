import XCTest
import SwiftUI
import UIKit
@testable import ryP0

final class DownloadMenuStabilityTests: XCTestCase {
    @MainActor func testOpenMenusStayUsableThroughDownloadProgressAndNotificationAnimations() async throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("Native menu activation requires iOS 17.4.") }
        let data = Data(#"{"name":"Menu Fixture","identifier":"menu-fixture","apps":[]}"#.utf8)
        let loader = CatalogFixtureLoader(cached: data, fresh: data)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for appearance in [AppAppearance.dark, .ios3, .orbit, .ps3] {
            let suite = "ryp0-menu-stability-\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
            defaults.set(AppAccent.blue.rawValue, forKey: "ryp0.native.accent")
            defaults.set(true, forKey: "ryp0.hasCompletedOnboarding")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let driver = MenuTestBackgroundDownloads()
            let downloads = DownloadStore(directory: directory, background: driver)
            let containers = InstalledAppContainersStore(
                liveContainer: InstalledAppsStore(client: loader, defaults: defaults, hostedRoots: []),
                zContainer: InstalledAppsStore(container: .zContainer, client: loader, defaults: defaults, hostedRoots: []),
                onDevice: InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults, deviceAccess: { false }))
            let catalog = CatalogStore(client: loader, defaults: defaults)
            await catalog.bootstrap()
            let host = UIHostingController(rootView: RootTabScreen(initialTab: .settings,
                    installedApps: containers, downloads: downloads)
                .environmentObject(catalog)
                .defaultAppStorage(defaults).environment(\.scenePhase, .active))
            let previous = scene.windows.first(where: \.isKeyWindow)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { host.dismiss(animated: false); window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(400))
            host.view.layoutIfNeeded()
            let triggers = descendants(host.view).compactMap { $0 as? UIButton }.filter { $0.menu != nil }
            // SwiftUI can defer populating the menu until its first presentation.
            let trigger = try XCTUnwrap(triggers.first { $0.accessibilityIdentifier == "settings.language" } ?? triggers.first)
            let interaction = try XCTUnwrap(trigger.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
            defer { interaction.dismissMenu() }
            trigger.performPrimaryAction()
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(trigger.isHeld, "Open the actual Settings menu with one activation.")
            let presentedMenu = try XCTUnwrap(trigger.menu)
            let id = downloads.enqueue(name: "Menu Test", url: "https://example.com/menu-test.ipa")
            let identity = try XCTUnwrap(driver.started.first)
            for step in 1...6 {
                driver.onProgress?(identity, Int64(step * 100), 1_000)
                // Re-enqueuing the active package emits the badge/toast pulse
                // without creating another transfer, just as a repeated tap can.
                if step == 2 || step == 4 {
                    XCTAssertEqual(downloads.enqueue(name: "Menu Test", url: "https://example.com/menu-test.ipa"), id)
                }
                try await Task.sleep(for: .milliseconds(300))
                host.view.layoutIfNeeded()
                XCTAssertTrue(trigger.window === window, "Progress must not replace the menu's presenting control.")
                XCTAssertTrue(trigger.isHeld, "The menu must stay open through progress and badge animation updates.")
                XCTAssertTrue(trigger.menu === presentedMenu, "Unrelated download updates must not rebuild the menu's actions.")
            }
            XCTAssertGreaterThan(downloads.records.first?.received ?? 0, 0)
            XCTAssertEqual(downloads.badgeCount, 1)
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Open menu during download progress: \(appearance.title)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath:
                "/tmp/ryp0-download-menu-\(appearance.rawValue).png"))
            let menu = try XCTUnwrap(trigger.menu)
            let title = AppLanguage.japanese.nativeName
            let action = try XCTUnwrap(actions(in: menu).first { $0.title == title })
            // Invoke the real menu's UIAction once through UIKit, rather than
            // substituting a test closure for the app's selection handler.
            let selection = UIButton(type: .system)
            selection.addAction(action, for: .touchUpInside)
            selection.sendActions(for: .touchUpInside)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertNotNil(host.presentedViewController, "Selecting a new language must present the restart prompt.")
            downloads.cancel(id)
        }
    }

    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor private func actions(in menu: UIMenu) -> [UIAction] {
        menu.children.flatMap { element -> [UIAction] in
            if let action = element as? UIAction { return [action] }
            if let child = element as? UIMenu { return self.actions(in: child) }
            return []
        }
    }
}

@MainActor private final class MenuTestBackgroundDownloads: BackgroundDownloading {
    var onProgress: ((BackgroundDownloadIdentity, Int64, Int64) -> Void)?
    var onFinished: ((BackgroundDownloadIdentity, URL, URLResponse?) -> Void)?
    var onFailure: ((BackgroundDownloadIdentity, Error) -> Void)?
    var onEventsFinished: (() async -> Void)?
    var started: [BackgroundDownloadIdentity] = []
    func transfers() async -> [BackgroundTransfer] { [] }
    func start(_ url: URL, identity: BackgroundDownloadIdentity) { started.append(identity) }
    func pause(_ identity: BackgroundDownloadIdentity) {}
    func resume(_ identity: BackgroundDownloadIdentity) {}
    func cancel(_ identity: BackgroundDownloadIdentity) {}
    func cancel(taskID: Int) {}
}
