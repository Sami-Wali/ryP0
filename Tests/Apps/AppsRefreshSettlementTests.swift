import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Apps Refresh Settlement Tests

final class AppsRefreshSettlementTests: XCTestCase {
    @MainActor private final class Scroll: UIScrollView {
        var nativeInset = UIEdgeInsets(top: 160, left: 0, bottom: 0, right: 0)
        var simulatedTracking = false
        var simulatedDragging = false
        var simulatedDeceleration = false
        var corrections: [CGPoint] = []
        var animatedCorrections: [Bool] = []
        override var adjustedContentInset: UIEdgeInsets { nativeInset }
        override var isTracking: Bool { simulatedTracking }
        override var isDragging: Bool { simulatedDragging }
        override var isDecelerating: Bool { simulatedDeceleration }
        override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
            corrections.append(contentOffset)
            animatedCorrections.append(animated)
            super.setContentOffset(contentOffset, animated: false)
        }
    }

    // MARK: - Fixtures and helpers

    @MainActor private func fixture() -> (UIWindow, Scroll, AppsRefreshSettlement) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let host = UIViewController()
        window.rootViewController = host
        let scroll = Scroll(frame: window.bounds)
        scroll.contentSize = CGSize(width: 600, height: 8000)
        scroll.refreshControl = UIRefreshControl()
        host.view.addSubview(scroll)
        window.isHidden = false
        scroll.contentOffset = CGPoint(x: 24, y: -340)
        let settlement = AppsRefreshSettlement()
        settlement.attach(scroll)
        return (window, scroll, settlement)
    }

    // MARK: - Test cases

    @MainActor func testTabObserverForwardsSelectionAndRestoresTheOriginalDelegate() async throws {
        final class Delegate: NSObject, UITabBarControllerDelegate {
            var selections = 0
            func tabBarController(_ tabBarController: UITabBarController,
                                  shouldSelect viewController: UIViewController) -> Bool { false }
            func tabBarController(_ tabBarController: UITabBarController,
                                  didSelect viewController: UIViewController) { selections += 1 }
        }
        let tabs = UITabBarController()
        let apps = UIViewController()
        let other = UIViewController()
        tabs.viewControllers = [apps, other]
        let original = Delegate()
        tabs.delegate = original
        let observer = NativeAppsTabSelectionObserver.ObserverController()
        var taps = 0
        observer.onSelectApps = { taps += 1 }
        apps.addChild(observer)
        apps.view.addSubview(observer.view)
        observer.didMove(toParent: apps)
        observer.attach()
        XCTAssertTrue(tabs.delegate === observer)
        XCTAssertEqual(tabs.delegate?.tabBarController?(tabs, shouldSelect: other), false)
        tabs.delegate?.tabBarController?(tabs, didSelect: other)
        tabs.delegate?.tabBarController?(tabs, didSelect: apps)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(taps, 1)
        XCTAssertEqual(original.selections, 2)
        observer.detach()
        XCTAssertTrue(tabs.delegate === original)
    }

    @MainActor func testTabTapCancelsRefreshSettlementAndBoundsLongScrollAnimation() async throws {
        let (window, scroll, settlement) = fixture()
        defer { window.isHidden = true }
        let id = settlement.begin()
        let task = settlement.schedule(for: id)
        scroll.contentOffset.y = 6000
        settlement.scrollToTop(animated: true)
        try await Task.sleep(for: .milliseconds(60))
        await task?.value
        XCTAssertNil(settlement.schedule(for: id))
        XCTAssertEqual(scroll.corrections.count, UIAccessibility.isReduceMotionEnabled ? 1 : 2)
        XCTAssertEqual(scroll.corrections.last, CGPoint(x: 24, y: -160))
        if !UIAccessibility.isReduceMotionEnabled {
            XCTAssertEqual(scroll.animatedCorrections, [false, true])
            XCTAssertLessThanOrEqual(scroll.corrections[0].y - scroll.corrections[1].y, scroll.bounds.height)
        }
    }

    @MainActor func testReducedMotionReturnsDirectlyToTopWithoutReplacingTheScrollView() async throws {
        let (window, scroll, settlement) = fixture()
        defer { window.isHidden = true }
        let control = scroll.refreshControl
        scroll.contentOffset.y = 6000
        settlement.scrollToTop(animated: false)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(scroll.corrections, [CGPoint(x: 24, y: -160)])
        XCTAssertEqual(scroll.animatedCorrections, [false])
        XCTAssertTrue(scroll.refreshControl === control)
        settlement.scrollToTop(animated: false)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(scroll.corrections.count, 1, "Repeated taps at the top should do no extra scrolling")
    }

    @MainActor func testAppsTabTapsReturnToFullHeaderAndKeepTheSameNativeList() async throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "name": "Scroll Test", "identifier": "scroll-test", "categories": ["Tools"],
            "apps": (0..<150).map { index in [
                "name": "App \(index)", "bundleIdentifier": "example.scroll.\(index)",
                "developerName": "Example", "category": "Tools", "iconURL": "",
                "versions": [["version": "1", "date": "2026-10-10",
                    "downloadURL": "https://example.com/app.ipa", "size": 1]]
            ] }
        ])
        let suite = "ryp0-apps-tab-scroll-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.dark.rawValue, forKey: "ryp0.native.appearance")
        defaults.set(true, forKey: "ryp0.hasCompletedOnboarding")
        let loader = CatalogFixtureLoader(cached: data, fresh: data)
        let catalog = CatalogStore(client: loader, defaults: defaults)
        await catalog.refreshAndWait()
        XCTAssertEqual(catalog.repository?.apps.count, 150)
        let savedTab = UserDefaults.standard.object(forKey: "ryp0.selectedTab")
        UserDefaults.standard.set(AppTab.apps.rawValue, forKey: "ryp0.selectedTab")
        defer { UserDefaults.standard.set(savedTab, forKey: "ryp0.selectedTab") }
        let host = UIHostingController(rootView: RootTabScreen()
            .environmentObject(catalog).testAdminEnvironment()
            .defaultAppStorage(defaults).environment(\.scenePhase, .inactive))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        func findTabs(_ controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            return controller.children.lazy.compactMap { findTabs($0) }.first
        }
        func findList(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.refreshControl != nil { return scroll }
            return view.subviews.lazy.compactMap { findList($0) }.first
        }
        for _ in 0..<30 {
            host.view.layoutIfNeeded()
            if findList(host.view) != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let tabs = try XCTUnwrap(findTabs(host))
        let apps: UIViewController
        if #available(iOS 18.0, *), let first = tabs.tabs.first?.viewController { apps = first }
        else { apps = try XCTUnwrap(tabs.viewControllers?.first) }
        func select(_ index: Int) {
            if #available(iOS 18.0, *), index < tabs.tabs.count {
                let previous = tabs.selectedTab
                tabs.selectedTab = tabs.tabs[index]
                tabs.delegate?.tabBarController?(tabs, didSelectTab: tabs.tabs[index], previousTab: previous)
            } else if let controller = tabs.viewControllers?[index] {
                tabs.selectedViewController = controller
                tabs.delegate?.tabBarController?(tabs, didSelect: controller)
            }
        }
        let scroll = try XCTUnwrap(findList(host.view))
        let expandedInset = scroll.adjustedContentInset.top
        let control = scroll.refreshControl
        for distance: CGFloat in [400, 12_000, 800] {
            scroll.setContentOffset(CGPoint(x: 0, y: distance), animated: false)
            try await Task.sleep(for: .milliseconds(120))
            select(0)
            try await Task.sleep(for: .milliseconds(500))
            host.view.layoutIfNeeded()
            XCTAssertEqual(scroll.contentOffset.y, -scroll.adjustedContentInset.top, accuracy: 2)
            XCTAssertEqual(scroll.adjustedContentInset.top, expandedInset, accuracy: 2,
                           "Apps must reveal the full large title and search field")
            XCTAssertTrue(findList(host.view) === scroll)
            XCTAssertTrue(scroll.refreshControl === control)
        }
        scroll.setContentOffset(CGPoint(x: 0, y: 2000), animated: false)
        select(4)
        try await Task.sleep(for: .milliseconds(150))
        select(0)
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(50))
            host.view.layoutIfNeeded()
            if abs(scroll.contentOffset.y + scroll.adjustedContentInset.top) <= 2 { break }
        }
        XCTAssertEqual(scroll.contentOffset.y, -scroll.adjustedContentInset.top, accuracy: 2,
                       "Selecting Apps from another tab must also return to the top")
        XCTAssertTrue(findList(host.view) === scroll)
        let fetches = await loader.fetches
        XCTAssertEqual(fetches, 1, "Tab taps must not reload or rebuild the catalog")
        let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Apps after repeated return-to-top taps"
        attachment.lifetime = .keepAlways
        add(attachment)
        try image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/ryp0-apps-tab-top.png"))
    }

    @MainActor func testRepairsResidualPullUsingCurrentInsetWithoutChangingNativeOwnership() async throws {
        let (window, scroll, settlement) = fixture()
        defer { window.isHidden = true }
        let control = scroll.refreshControl
        let delegate = scroll.panGestureRecognizer.delegate
        let insets = scroll.contentInset
        let id = settlement.begin()
        scroll.nativeInset.top = 116
        await settlement.schedule(for: id)?.value
        XCTAssertEqual(scroll.corrections, [CGPoint(x: 24, y: -116)])
        XCTAssertEqual(scroll.contentInset, insets)
        XCTAssertTrue(scroll.refreshControl === control)
        XCTAssertTrue(scroll.panGestureRecognizer.delegate === delegate)
        XCTAssertNil(settlement.schedule(for: id), "The same refresh must not settle twice")
    }

    @MainActor func testNormalBrowsingAndDetachedListsAreNeverMoved() async throws {
        let (window, scroll, settlement) = fixture()
        defer { window.isHidden = true }
        for y: CGFloat in [-160, 0, 200] {
            scroll.contentOffset = CGPoint(x: 24, y: y)
            await settlement.schedule(for: settlement.begin())?.value
        }
        window.isHidden = true
        scroll.removeFromSuperview()
        scroll.contentOffset.y = -340
        await settlement.schedule(for: settlement.begin())?.value
        XCTAssertTrue(scroll.corrections.isEmpty)
    }

    @MainActor func testWaitsForNativeRefreshAndUserInteractionToFinish() async throws {
        for state in 0..<4 {
            let (window, scroll, settlement) = fixture()
            defer { window.isHidden = true }
            if state == 0 { scroll.refreshControl?.beginRefreshing() }
            scroll.simulatedTracking = state == 1
            scroll.simulatedDragging = state == 2
            scroll.simulatedDeceleration = state == 3
            let task = settlement.schedule(for: settlement.begin())
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertTrue(scroll.corrections.isEmpty, "Do not fight the refresh control or the user's finger")
            scroll.refreshControl?.endRefreshing()
            scroll.simulatedTracking = false; scroll.simulatedDragging = false; scroll.simulatedDeceleration = false
            await task?.value
            // UIKit may settle the native control first; recovery must then
            // leave that already-valid position alone rather than force a jump.
            XCTAssertLessThanOrEqual(scroll.corrections.count, 1)
            XCTAssertGreaterThanOrEqual(scroll.contentOffset.y + scroll.adjustedContentInset.top, -2)
        }
    }

    @MainActor func testNavigationCancellationAndNewRefreshInvalidatePendingSettlement() async throws {
        let (window, scroll, settlement) = fixture()
        defer { window.isHidden = true }
        let oldID = settlement.begin()
        let oldTask = settlement.schedule(for: oldID)
        settlement.cancel()
        await oldTask?.value
        _ = settlement.begin()
        XCTAssertNil(settlement.schedule(for: oldID))
        settlement.cancel()
        XCTAssertTrue(scroll.corrections.isEmpty)
    }

    @MainActor func testScrollingIntoContentWhileWaitingCancelsTheCorrection() async throws {
        let (window, scroll, settlement) = fixture()
        defer { window.isHidden = true }
        let task = settlement.schedule(for: settlement.begin())
        try await Task.sleep(for: .milliseconds(120))
        scroll.contentOffset.y = 200
        await task?.value
        XCTAssertEqual(scroll.contentOffset.y, 200)
        XCTAssertTrue(scroll.corrections.isEmpty)
    }
}
