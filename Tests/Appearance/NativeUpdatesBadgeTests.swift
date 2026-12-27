import XCTest
import SwiftUI
import UIKit
@testable import ryP0

final class NativeUpdatesBadgeTests: XCTestCase {
    @MainActor func testUpdatesCountUsesTheSystemItemAndHidesWhenReadOrEmpty() async throws {
        let data = Data(#"{"name":"Badge Preview","identifier":"badge-preview","apps":[]}"#.utf8)
        let loader = CatalogFixtureLoader(cached: data, fresh: data)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (count, selection, expected) in [(2, AppTab.settings, "2" as String?),
                                           (2, .updates, nil), (0, .settings, nil), (105, .settings, "99+")] {
            let suite = "ryp0-native-badge-\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(AppAppearance.dark.rawValue, forKey: "ryp0.native.appearance")
            defaults.set(AppAccent.blue.rawValue, forKey: "ryp0.native.accent")
            defaults.set(true, forKey: "ryp0.hasCompletedOnboarding")
            let catalog = CatalogStore(client: loader, defaults: defaults)
            await catalog.bootstrap()
            let entries = (0..<count).map { index in
                InstalledAppUpdate(installed: InstalledApplication(id: "badge-\(index)", name: "App \(index)",
                    bundleIdentifier: "example.badge-\(index)", version: "1.0", buildVersion: nil,
                    bundleURL: URL(fileURLWithPath: "/fixture/\(index).app"), iconURL: nil, locationName: "Preview"),
                    candidates: [], selectedCandidate: nil, status: .updateAvailable, note: nil)
            }
            let live = InstalledAppsStore(client: loader, defaults: defaults,
                hostedRoots: [LiveContainerScanRoot(url: URL(fileURLWithPath: "/fixture"), name: "Preview")],
                matchUpdates: { _, _, _ in entries },
                scan: { _ in LiveContainerScanResult(apps: [], warnings: [], scannedLocations: []) })
            await live.refresh(sources: [])
            let containers = InstalledAppContainersStore(liveContainer: live,
                zContainer: InstalledAppsStore(container: .zContainer, client: loader, defaults: defaults, hostedRoots: []),
                onDevice: InstalledAppsStore(container: .onDevice, client: loader, defaults: defaults, deviceAccess: { false }))
            let host = UIHostingController(rootView: RootTabScreen(initialTab: selection, installedApps: containers)
                .environmentObject(catalog).testAdminEnvironment()
                .defaultAppStorage(defaults)
                .environment(\.scenePhase, .inactive))
            let previous = scene.windows.first(where: \.isKeyWindow)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(450))
            host.view.layoutIfNeeded()
            let tabs = try XCTUnwrap(findTabs(in: host))
            let item = try XCTUnwrap(tabs.tabBar.items?[1])
            XCTAssertEqual(item.badgeValue, expected, "The count must belong to UITabBarItem rather than a floating overlay.")
            if count == 2 && selection == .settings {
                try await Task.sleep(for: .milliseconds(700))
                host.view.layoutIfNeeded()
                let labels = descendants(tabs.tabBar).compactMap { $0 as? UILabel }.filter { $0.text == "2" }
                XCTAssertFalse(labels.isEmpty, "The native tab bar must render its number-only badge.")
                if let label = labels.first {
                    let frame = label.convert(label.bounds, to: tabs.tabBar)
                    XCTAssertGreaterThan(frame.midX, tabs.tabBar.bounds.width * 0.3,
                                         "The badge belongs at the upper trailing side of Updates, not over its center.")
                }
                let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                    host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Updates count inside native glass tab bar"
                attachment.lifetime = .keepAlways
                add(attachment)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-native-updates-badge.png"))
                let top = max(0, tabs.tabBar.convert(tabs.tabBar.bounds, to: host.view).minY - 12)
                let barImage = UIGraphicsImageRenderer(size: CGSize(width: host.view.bounds.width,
                    height: host.view.bounds.height - top)).image { context in
                    context.cgContext.translateBy(x: 0, y: -top)
                    host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                }
                try XCTUnwrap(barImage.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-native-updates-badge-bar.png"))
            }
        }
    }

    @MainActor private func findTabs(in controller: UIViewController) -> UITabBarController? {
        if let tabs = controller as? UITabBarController { return tabs }
        return controller.children.lazy.compactMap { self.findTabs(in: $0) }.first
    }

    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }
}
