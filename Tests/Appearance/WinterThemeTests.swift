import XCTest
import SwiftUI
import UIKit
@testable import ryP0

// MARK: - Winter Theme Tests

final class WinterThemeTests: XCTestCase {
    @MainActor func testCatalogFlakesActuallyLandAndStayOnCards() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { throw XCTSkip("Live snow is paused by Reduce Motion.") }
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))
        let previous = windowScene.windows.first(where: \.isKeyWindow)
        let suite = "winter-collisions-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.winter.rawValue, forKey: "ryp0.native.appearance")
        defaults.set(AppAccent.cyan.rawValue, forKey: "ryp0.native.accent")
        let savedTab = UserDefaults.standard.string(forKey: "ryp0.selectedTab")
        UserDefaults.standard.set(AppTab.apps.rawValue, forKey: "ryp0.selectedTab")
        defer {
            if let savedTab { UserDefaults.standard.set(savedTab, forKey: "ryp0.selectedTab") }
            else { UserDefaults.standard.removeObject(forKey: "ryp0.selectedTab") }
        }
        let source = RepositorySource(id: "winter-preview", name: "ryP0",
            url: "ryp0-local://" + String(repeating: "e", count: 64), iconURL: nil, isBuiltIn: false)
        defaults.set(try JSONEncoder().encode(WinterFixtureSources(activeSourceID: source.id, sources: [source])),
                     forKey: "ryp0.native.repository-sources.v1")
        let apps: [[String: Any]] = ["Air", "Prisma", "Tsubomi", "EspressU", "NeoStation"].enumerated().map { index, name in
            ["name": name, "bundleIdentifier": "snow.preview.\(index)", "developerName": "Independent Developer",
             "iconURL": "", "category": "EMU", "localizedDescription": "Independent apps for iOS.",
             "versions": [["version": "2.\(index)", "date": "2026-10-20",
                            "downloadURL": "https://example.invalid/\(index).ipa", "size": 14_200_000]]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["name": "ryP0", "identifier": "winter", "apps": apps])
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data), defaults: defaults)
        await catalog.bootstrap()
        await catalog.refreshAndWait()
        let snow = WinterSnowScene()
        let content = RootTabScreen(initialTab: .apps, winterSnowScene: snow)
            .environmentObject(catalog).defaultAppStorage(defaults).environment(\.scenePhase, .active)
        let root = content
        let variant = "public"
        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: windowScene)
        window.frame = windowScene.coordinateSpace.bounds
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertFalse(snow.surfaces(in: window).isEmpty, "Real card geometry must reach the collision engine.")
        let initialCount = snow.simulation.landingCount
        // Sky flakes take real travel time to reach the first card.
        // Let it fall without PNG encoding blocking the simulator's main thread.
        try await Task.sleep(for: .seconds(12))
        func preloader(in controller: UIViewController) -> NativeTabPagePreloader.Controller? {
            if let preloader = controller as? NativeTabPagePreloader.Controller { return preloader }
            return controller.children.lazy.compactMap { preloader(in: $0) }.first
        }
        XCTAssertTrue(try XCTUnwrap(preloader(in: host)).finished,
                      "Native pages should prepare while the Apps page is idle.")
        let directory = URL(fileURLWithPath: "/tmp/ryp0-snow-landing-\(variant)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        XCTAssertGreaterThan(snow.frameCount, 20)
        XCTAssertLessThan(snow.totalFrameWork / Double(max(1, snow.frameCount)), 0.012,
                          "Snow work must leave the main thread free for native navigation.")
        func tabs(in controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            return controller.children.lazy.compactMap { tabs(in: $0) }.first
        }
        let bar = try XCTUnwrap(tabs(in: host))
        let appsPage = try XCTUnwrap(bar.selectedViewController)
        let visibleCards = snow.surfaces(in: window).filter { $0.isCatalogCard && $0.bounds.minY >= $0.clip.minY }
        XCTAssertGreaterThan(visibleCards.count, 1, "The fixture should show lower cards.")
        let cardLandings = visibleCards.map { snow.simulation.piles[$0.id]?.landings ?? 0 }
        let fewest = try XCTUnwrap(cardLandings.min())
        XCTAssertGreaterThan(fewest, 0, "Snow must reach every visible card: \(cardLandings)")
        XCTAssertLessThanOrEqual(try XCTUnwrap(cardLandings.max()) - fewest, 2,
                                 "The first card should collect snow at the same rate: \(cardLandings)")
        func visibleFrost(in view: UIView, paths: inout [String: CGPath]) {
            if let collector = view as? WinterSnowCollectorView,
               let frost = collector.layer.sublayers?.first(where: { $0.name == "winter.settled" && !$0.isHidden }),
               let path = (frost.mask as? CAShapeLayer)?.path {
                paths[collector.surfaceID] = path
            }
            for child in view.subviews { visibleFrost(in: child, paths: &paths) }
        }
        let snowDisplay = ObjectIdentifier(try XCTUnwrap(snow.display))
        func distantSnow(in layer: CALayer) -> CALayer? {
            if layer.name == "winter.distant" { return layer }
            return layer.sublayers?.lazy.compactMap(distantSnow(in:)).first
        }
        let distant = try XCTUnwrap(distantSnow(in: host.view.layer))
        let flake = try XCTUnwrap(distant.sublayers?.first)
        XCTAssertNotNil(flake.animation(forKey: "winter.drift"))
        var tabTimes: [Double] = []
        var warmedTabs: Set<Int> = [0]
        var frostBeforeDownloads: [String: [CGFloat]] = [:]
        func selectTab(at index: Int) {
            if #available(iOS 18.0, *), index < bar.tabs.count {
                let previous = bar.selectedTab
                bar.selectedTab = bar.tabs[index]
                bar.delegate?.tabBarController?(bar, didSelectTab: bar.tabs[index], previousTab: previous)
            } else {
                bar.selectedIndex = index
                if let controller = bar.viewControllers?[index] { bar.delegate?.tabBarController?(bar, didSelect: controller) }
            }
        }
        for index in [1, 4, 0, 3, 0, 1, 4, 0, 3, 0] {
            if index == 3 {
                var visible: [String: CGPath] = [:]
                visibleFrost(in: appsPage.view, paths: &visible)
                frostBeforeDownloads = Dictionary(uniqueKeysWithValues: visible.keys.compactMap { id in
                    snow.simulation.piles[id].map { (id, $0.heights) }
                })
                XCTAssertTrue(frostBeforeDownloads.keys.contains { $0.hasPrefix("catalog.") })
                XCTAssertTrue(frostBeforeDownloads.keys.contains { $0.hasPrefix("category.") })
            }
            if index == 0 {
                for (id, heights) in frostBeforeDownloads {
                    XCTAssertEqual(snow.simulation.piles[id]?.heights, heights,
                                   "The cached frost on \(id) must stay intact while Apps is hidden.")
                }
            }
            let warmed = warmedTabs.contains(index)
            let began = CACurrentMediaTime()
            let flakePosition = try XCTUnwrap(flake.presentation()).position
            selectTab(at: index)
            await Task.yield()
            host.view.layoutIfNeeded()
            let elapsed = CACurrentMediaTime() - began
            tabTimes.append(elapsed)
            // A first native form performs one-time UIKit/SwiftUI setup. Later
            // selections must reuse it and stay within a normal tab transition.
            XCTAssertLessThan(elapsed, warmed ? 0.35 : 0.8,
                              "Tab selection must not wait for snowfall rendering or scans.")
            warmedTabs.insert(index)
            if index == 0, !frostBeforeDownloads.isEmpty {
                var restored: [String: CGPath] = [:]
                visibleFrost(in: appsPage.view, paths: &restored)
                for id in frostBeforeDownloads.keys {
                    XCTAssertNotNil(restored[id], "The first Apps frame must show the cached frost on \(id).")
                }
                frostBeforeDownloads.removeAll()
            }
            let frameCount = snow.frameCount
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertEqual(snow.display.map(ObjectIdentifier.init), snowDisplay,
                           "The airborne renderer should be reused across tab selections.")
            XCTAssertTrue(distantSnow(in: host.view.layer) === distant)
            XCTAssertTrue(distant.sublayers?.first === flake)
            XCTAssertNotEqual(try XCTUnwrap(flake.presentation()).position, flakePosition,
                              "Distant snow must keep moving during a tab change.")
            XCTAssertGreaterThan(snow.frameCount, frameCount, "Nearby snow must keep falling on each tab.")
            XCTAssertEqual(bar.view.backgroundColor?.cgColor.alpha ?? 0, 0,
                           "The tab container must let the shared winter backdrop show through.")
            XCTAssertEqual(bar.selectedViewController?.view.backgroundColor?.cgColor.alpha ?? 0, 0)
            if index != 0 {
                XCTAssertEqual(snow.lastSurfaceCount, 0, "Only visible Apps cards receive snow.")
            }
            if #available(iOS 18.0, *), index < bar.tabs.count { XCTAssertTrue(bar.selectedTab === bar.tabs[index]) }
            else { XCTAssertEqual(bar.selectedIndex, index) }
        }
        for index in [1, 4, 0] {
            selectTab(at: index)
            try await Task.sleep(for: .milliseconds(40))
        }
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(bar.selectedViewController === appsPage)
        XCTAssertTrue(appsPage.view.window === window)
        XCTAssertTrue(snow.surfaces(in: window).contains { $0.isCatalogCard },
                      "Rapid selections must keep the selected page and its cards visible.")
        // Capture the snowfall after measuring tab selection so screenshot
        // rendering and PNG encoding cannot overlap the first transition.
        for frame in 0..<48 {
            let image = try capture(host.view)
            try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent(String(format: "frame-%03d.png", frame)))
            try await Task.sleep(for: .milliseconds(125))
        }
        XCTAssertGreaterThan(snow.simulation.landingCount, initialCount)
        XCTAssertTrue(snow.simulation.piles.contains { $0.key.hasPrefix("catalog.") && $0.value.landings > 0 },
                      "Falling particles must actually land on catalog cards, not merely pass in front of them.")
        let image = try capture(host.view)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent("settled.png"))
        let attachment = XCTAttachment(image: image)
        attachment.name = "Actual snow landing on app cards"
        attachment.lifetime = .keepAlways
        add(attachment)
        let metrics: [String: Any] = ["tabSeconds": tabTimes, "snowFrameSeconds": snow.totalFrameWork / Double(max(1, snow.frameCount)),
                                      "snowFrames": snow.frameCount, "cardLandings": cardLandings]
        try JSONSerialization.data(withJSONObject: metrics, options: .prettyPrinted)
            .write(to: directory.appendingPathComponent("performance.json"))
    }

    func testWinterPreferencePreservesExistingValuesAndSavedAccents() throws {
        XCTAssertEqual(AppAppearance.winter.rawValue, 8)
        XCTAssertEqual(AppAppearance.winter.colorScheme, .dark)
        XCTAssertEqual(AppAppearance.winter.visualTheme, .winter)
        XCTAssertTrue(AppVisualTheme.winter.usesCustomCanvas)
        let suite = "winter-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.winter.rawValue, forKey: "ryp0.native.appearance")
        XCTAssertEqual(AppAppearance(rawValue: defaults.integer(forKey: "ryp0.native.appearance")), .winter)
        for accent in AppAccent.allCases {
            XCTAssertEqual(AppVisualTheme.winter.accent(accent), accent)
        }
        for (language, title) in [("en", "Winter"), ("ar", "الشتاء"), ("ja", "冬")] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertEqual(bundle.localizedString(forKey: "Winter", value: nil, table: nil), title)
        }
    }

    func testSnowLoopsSeamlesslyAtEveryDepthAndWrapsOutsideTheWindow() {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 393, height: 852),
                     CGSize(width: 852, height: 393), CGSize(width: 834, height: 1194)] {
            for layer in WinterSnowLayer.allCases {
                for phase in [0.0, 0.7, 3.1, -2, 80] {
                    let frame = WinterSnowGeometry.frame(size: size, phase: phase, layer: layer)
                    XCTAssertEqual(frame.count, layer == .foreground ? 20 : 56)
                    XCTAssertEqual(frame, WinterSnowGeometry.frame(size: size, phase: phase, layer: layer))
                    let loop = WinterSnowGeometry.frame(size: size, phase: phase + .pi * 2, layer: layer)
                    let next = WinterSnowGeometry.frame(size: size, phase: phase + 0.0001, layer: layer)
                    for ((flake, repeated), moved) in zip(zip(frame, loop), next) {
                        XCTAssertTrue(flake.center.x.isFinite && flake.center.y.isFinite)
                        XCTAssertGreaterThan(flake.radius, 0)
                        XCTAssertTrue((0...1).contains(flake.opacity))
                        XCTAssertEqual(flake.center.x, repeated.center.x, accuracy: 0.000_001)
                        XCTAssertEqual(flake.center.y, repeated.center.y, accuracy: 0.000_001)
                        XCTAssertEqual(sin(flake.rotation), sin(repeated.rotation), accuracy: 0.000_001)
                        if abs(flake.center.y - moved.center.y) > 1 {
                            XCTAssertGreaterThan(flake.center.y - flake.radius * 1.4, size.height)
                            XCTAssertLessThan(moved.center.y + moved.radius * 1.4, 0)
                        } else if abs(flake.center.x - moved.center.x) > 1 {
                            XCTAssertGreaterThan(flake.center.x - flake.radius * 1.4, size.width)
                            XCTAssertLessThan(moved.center.x + moved.radius * 1.4, 0)
                        }
                    }
                }
                for phase in [Double.nan, .infinity, -.infinity] {
                    XCTAssertEqual(WinterSnowGeometry.frame(size: size, phase: phase, layer: layer),
                                   WinterSnowGeometry.frame(size: size, phase: 0, layer: layer))
                }
            }
            let distant = WinterSnowGeometry.frame(size: size, phase: 0)
            let nearby = WinterSnowGeometry.frame(size: size, phase: 0, layer: .foreground)
            XCTAssertGreaterThan(nearby.map(\.radius).min() ?? 0, distant.map(\.radius).max() ?? 0)
            XCTAssertTrue(nearby.allSatisfy { $0.opacity < 0.4 })
        }
        for size in [CGSize.zero, CGSize(width: -1, height: 50), CGSize(width: CGFloat.infinity, height: 50),
                     CGSize(width: 40_000, height: 50)] {
            XCTAssertTrue(WinterSnowGeometry.frame(size: size, phase: 0).isEmpty)
        }
    }

    @MainActor func testSnowLandsOnCardsWithoutCoveringTheirFacesOrBlockingTaps() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))
        let previous = scene.windows.first(where: \.isKeyWindow)
        var taps = 0
        let host = UIHostingController(rootView: WinterOverlayTestCard(showsSnow: false) { taps += 1 })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        let plainImage = try capture(host.view)
        let plain = try rgba(plainImage)
        host.rootView = WinterOverlayTestCard(showsSnow: true) { taps += 1 }
        try await Task.sleep(for: .milliseconds(350))
        let snowImage = try capture(host.view)
        let snow = try rgba(snowImage)
        XCTAssertEqual(plain.count, snow.count)
        let changed = stride(from: 0, to: plain.count, by: 4).filter { pixel in
            (0..<3).contains { abs(Int(plain[pixel + $0]) - Int(snow[pixel + $0])) > 2 }
        }.count
        XCTAssertGreaterThan(changed, 100, "Flakes must land and accumulate along the card's top edge.")
        XCTAssertLessThan(Double(changed) / Double(plain.count / 4), 0.04,
                          "The foreground must remain mostly transparent so the cards stay readable.")

        func findButton(in view: UIView) -> UIButton? {
            if let button = view as? UIButton { return button }
            return view.subviews.lazy.compactMap { findButton(in: $0) }.first
        }
        let button = try XCTUnwrap(findButton(in: host.view))
        let face = button.convert(button.bounds.insetBy(dx: 4, dy: 4), to: host.view)
        let plainFace = UIImage(cgImage: try XCTUnwrap(plainImage.cgImage?.cropping(to: face)))
        let snowyFace = UIImage(cgImage: try XCTUnwrap(snowImage.cgImage?.cropping(to: face)))
        XCTAssertLessThan(try difference(plainFace, snowyFace), 0.00001,
                          "Airborne snow must never draw in front of component faces or their labels.")
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
        let hit = try XCTUnwrap(window.hitTest(center, with: nil))
        XCTAssertTrue(hit === button || hit.isDescendant(of: button), "Snow must never intercept an app control's touch.")
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(taps, 1)
    }

    @MainActor func testRenderedSnowMovesOnPhoneLandscapeAndTablet() async throws {
        for (name, size) in [("phone", CGSize(width: 393, height: 852)),
                             ("landscape", CGSize(width: 852, height: 393)),
                             ("tablet", CGSize(width: 834, height: 1194))] {
            let first = try await render(WinterBackground(phase: 0), size: size, name: "\(name)-phase-0")
            let moved = try await render(WinterBackground(phase: 2), size: size, name: "\(name)-phase-2")
            let pixels = try rgba(first)
            let snow = stride(from: 0, to: pixels.count, by: 4).filter {
                pixels[$0] > 130 && pixels[$0 + 1] > 160 && pixels[$0 + 2] > 180
            }.count
            XCTAssertGreaterThan(snow, 200, "The moon and snow must be visible in the actual Canvas.")
            XCTAssertGreaterThan(try difference(first, moved), 0.0001)
        }
        _ = try await render(WinterCardPreview().environment(\.dynamicTypeSize, .accessibility3),
                             size: CGSize(width: 393, height: 852), name: "accessible-card")
    }

    @MainActor func testLiveSnowFreezesForHiddenTabsAndInactiveScenes() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else {
            throw XCTSkip("System Reduce Motion intentionally keeps the winter artwork still.")
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))
        let previous = scene.windows.first(where: \.isKeyWindow)
        let control = WinterMotionControl()
        let clock = ThemeMotionClock()
        clock.setRunning(true)
        let host = UIHostingController(rootView: WinterMotionPreview(control: control)
            .environment(\.themeMotionClock, clock))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible(); clock.setRunning(false) }
        try await Task.sleep(for: .milliseconds(450))
        let first = try capture(host.view)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertGreaterThan(try difference(first, capture(host.view)), 0.00003)
        for gate in ["hidden-tab", "inactive-scene"] {
            control.tabActive = gate != "hidden-tab"
            control.sceneActive = gate != "inactive-scene"
            try await Task.sleep(for: .milliseconds(200))
            let stopped = try capture(host.view)
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertLessThan(try difference(stopped, capture(host.view)), 0.00001, gate)
        }

        func distantLayer(in layer: CALayer) -> CALayer? {
            if layer.name == "winter.distant" { return layer }
            return layer.sublayers?.lazy.compactMap(distantLayer(in:)).first
        }
        let snow = try XCTUnwrap(distantLayer(in: host.view.layer))
        let sprites = try XCTUnwrap(snow.sublayers)
        let flake = try XCTUnwrap(sprites.first)
        XCTAssertNotNil(flake.animation(forKey: "winter.drift"))
        // Simulate Core Animation discarding the installed effects while the
        // process is suspended, without rebuilding the SwiftUI view.
        sprites.forEach { $0.removeAllAnimations() }

        control.sceneActive = true
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(distantLayer(in: host.view.layer) === snow)
        XCTAssertNotNil(flake.animation(forKey: "winter.drift"))
        let position = try XCTUnwrap(flake.presentation()).position
        let resumed = try capture(host.view)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertNotEqual(try XCTUnwrap(flake.presentation()).position, position)
        XCTAssertGreaterThan(try difference(resumed, capture(host.view)), 0.00003)
    }

    @MainActor func testSnowCapsVisiblyAccumulateOnCardsSearchAndButtons() async throws {
        let size = CGSize(width: 393, height: 600)
        let initialScene = WinterSnowScene(), settledScene = WinterSnowScene()
        let first = try await render(WinterSnowCapsPreview(snowScene: initialScene, phase: 0),
                                     size: size, name: "caps-start", attached: true)
        let settled = try await render(WinterSnowCapsPreview(snowScene: settledScene, phase: 2),
                                       size: size, name: "caps-settled", attached: true)
        func whitePixels(_ image: UIImage) throws -> Int {
            let pixels = try rgba(image)
            return stride(from: 0, to: pixels.count, by: 4).filter {
                pixels[$0] > 190 && pixels[$0 + 1] > 210 && pixels[$0 + 2] > 220
            }.count
        }
        XCTAssertGreaterThan(try whitePixels(settled), try whitePixels(first) + 100,
                              "Buildup must visibly deepen the white snow on the components.")
        XCTAssertGreaterThan(settledScene.lastSurfaceCount, 0, "The preview must register real component edges.")
        XCTAssertGreaterThan(settledScene.simulation.landingCount, 0)
    }

    @MainActor func testSettledSnowScrollsAndClipsWithCardsAndCategoryTabsBetweenSnowFrames() async throws {
        let snow = WinterSnowScene()
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = windowScene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: windowScene)
        window.frame = windowScene.coordinateSpace.bounds
        let root = UIViewController()
        root.view.backgroundColor = UIColor(WinterPalette.midnight)
        window.rootViewController = root
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        let list = UIScrollView(frame: CGRect(x: 0, y: 155, width: 360, height: 300))
        list.contentSize = CGSize(width: 360, height: 550)
        list.showsVerticalScrollIndicator = false
        list.contentInsetAdjustmentBehavior = .never
        root.view.addSubview(list)
        let categories = UIScrollView(frame: CGRect(x: 20, y: 65, width: 310, height: 55))
        categories.contentSize = CGSize(width: 500, height: 55)
        categories.showsHorizontalScrollIndicator = false
        categories.contentInsetAdjustmentBehavior = .never
        list.addSubview(categories)

        func mount<V: View>(_ content: V, frame: CGRect, in scroll: UIScrollView) {
            let host = UIHostingController(rootView: content.environment(\.appVisualTheme, .winter)
                .environment(\.winterSnowScene, snow))
            root.addChild(host)
            host.view.backgroundColor = .clear
            host.view.frame = frame
            scroll.addSubview(host.view)
            host.didMove(toParent: root)
        }
        mount(AppCardSurface(snowID: "card"), frame: CGRect(x: 32, y: 155, width: 288, height: 100), in: list)
        mount(Capsule().fill(Color.blue).modifier(WinterSnowCollector(compact: true, id: "category", isCategory: true)),
              frame: CGRect(x: 65, y: 8, width: 90, height: 36), in: categories)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let bare = try capture(root.view)
        let registered = snow.surfaces(in: window)
        let surfaces = try ["card", "category"].map { id in
            try XCTUnwrap(registered.first { $0.id == id }, "Missing \(id) snow receiver.")
        }
        for surface in surfaces {
            snow.simulation.insert(WinterFallingSnow(center: CGPoint(x: surface.bounds.midX, y: surface.bounds.minY - 7),
                radius: 3, velocity: CGPoint(x: 0, y: 80)))
        }
        for _ in 0..<5 { snow.simulation.step(delta: 0.025, size: window.bounds.size, surfaces: surfaces) }
        snow.renderSettledSnow(on: surfaces)
        let settled = try capture(root.view)

        // Scroll both views without giving the snowfall renderer another frame.
        list.contentOffset.y = 48
        categories.contentOffset.x = 30
        let scrolled = try capture(root.view)
        func crop(_ image: UIImage, to rect: CGRect) throws -> UIImage {
            UIImage(cgImage: try XCTUnwrap(image.cgImage?.cropping(to: rect)))
        }
        for surface in surfaces {
            let edge = CGRect(x: surface.bounds.midX - 20, y: surface.bounds.minY - 6, width: 40, height: 14)
            let moved = edge.offsetBy(dx: surface.id == "category" ? -30 : 0, dy: -48)
            let before = try crop(settled, to: edge)
            XCTAssertGreaterThan(try difference(before, crop(bare, to: edge)), 0.006, surface.id)
            XCTAssertLessThan(try difference(before, crop(scrolled, to: moved)), 0.002, surface.id)
        }

        list.contentOffset.y = 180
        let clipped = try capture(root.view)
        snow.hideSettledSnow()
        XCTAssertLessThan(try difference(clipped, capture(root.view)), 0.00001,
                          "Snow outside the scroll viewport must clip with the card and category tab.")

        list.contentOffset.y = 48
        let cardHeights = try XCTUnwrap(snow.simulation.piles["card"]?.heights)
        snow.dropCategorySnow(from: "category")
        XCTAssertEqual(snow.simulation.piles["category"]?.heights.max(), 0)
        XCTAssertEqual(snow.simulation.piles["card"]?.heights, cardHeights)
        let released = snow.simulation.particles.filter { $0.kind == .shed }
        XCTAssertFalse(released.isEmpty)
        let movedTab = surfaces[1].bounds.offsetBy(dx: -30, dy: -48)
        XCTAssertTrue(released.allSatisfy { flake in
            flake.ignoredSurfaceID == "category" && abs(flake.center.y - movedTab.minY) < 4
                && abs(flake.center.x - movedTab.midX) < 15
        }, "Snow must start at the current category position, even between renderer frames.")
        for _ in 0..<22 { snow.simulation.step(delta: 0.05, size: window.bounds.size, surfaces: []) }
        XCTAssertTrue(snow.simulation.particles.contains { $0.kind == .shed && $0.center.y > movedTab.maxY })
    }

    // MARK: - Rendering

    @MainActor private func render<V: View>(_ view: V, size: CGSize, name: String, attached: Bool = false) async throws -> UIImage {
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height)
            .preferredColorScheme(.dark).environment(\.scenePhase, .inactive))
        let window: UIWindow
        if attached {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        let image = try capture(host.view)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Winter - \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-winter-\(name).png"))
        return image
    }

    @MainActor private func capture(_ view: UIView) throws -> UIImage {
        view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in
            XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
        }
    }

    private func difference(_ first: UIImage, _ second: UIImage) throws -> Double {
        let a = try rgba(first), b = try rgba(second)
        XCTAssertEqual(a.count, b.count)
        return zip(a, b).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / Double(a.count) / 255
    }

    private func rgba(_ image: UIImage) throws -> [UInt8] {
        let source = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: source.width * source.height * 4)
        let rendered = bytes.withUnsafeMutableBytes { pointer -> Bool in
            guard let context = CGContext(data: pointer.baseAddress, width: source.width, height: source.height,
                bitsPerComponent: 8, bytesPerRow: source.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            return true
        }
        XCTAssertTrue(rendered)
        return bytes
    }
}

private struct WinterCardPreview: View {
    var body: some View {
        ZStack {
            WinterBackground(phase: 0)
            VStack(alignment: .leading, spacing: 12) {
                Label("Winter", systemImage: "snowflake").font(.title.bold())
                Text("Independent apps beneath softly falling snow.").font(.body)
                Label("Ready to install", systemImage: "arrow.down.circle").font(.headline)
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppCardSurface().environment(\.appVisualTheme, .winter))
            .padding(20)
        }
        .overlay { WinterSnowOverlay(phase: 0) }
    }
}

@MainActor private final class WinterMotionControl: ObservableObject {
    @Published var tabActive = true
    @Published var sceneActive = true
}

private struct WinterMotionPreview: View {
    @ObservedObject var control: WinterMotionControl
    var body: some View {
        WinterBackground()
            .overlay { WinterSnowOverlay() }
            .environment(\.appTabIsActive, control.tabActive)
            .environment(\.scenePhase, control.sceneActive ? .active : .inactive)
    }
}

private struct WinterOverlayTestCard: View {
    @StateObject private var snowScene = WinterSnowScene()
    let showsSnow: Bool
    let onTap: () -> Void

    var body: some View {
        ZStack {
            WinterPalette.midnight
            RoundedRectangle(cornerRadius: 24).fill(Color(red: 0.10, green: 0.18, blue: 0.26))
                .modifier(WinterSnowCollector(cornerRadius: 24))
                .padding(16)
            WinterOverlayTestButton(onTap: onTap).frame(width: 240, height: 120)
                .modifier(WinterSnowCollector(cornerRadius: 16, compact: true))
        }
        .overlay {
            if showsSnow { WinterSnowOverlay(phase: 2).ignoresSafeArea() }
        }
        .environment(\.appVisualTheme, showsSnow ? .winter : .standard)
        .environment(\.winterSnowScene, snowScene)
    }
}

private struct WinterOverlayTestButton: UIViewRepresentable {
    let onTap: () -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.setTitle("Install", for: .normal)
        button.backgroundColor = UIColor(red: 0.15, green: 0.30, blue: 0.43, alpha: 1)
        button.layer.cornerRadius = 16
        button.addAction(UIAction { _ in onTap() }, for: .touchUpInside)
        return button
    }

    func updateUIView(_ view: UIButton, context: Context) {}
}

private struct WinterSnowCapsPreview: View {
    let snowScene: WinterSnowScene
    let phase: Double
    var body: some View {
        ZStack {
            WinterBackground(phase: 0)
            VStack(alignment: .leading, spacing: 34) {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("Search apps").foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(16).background(AppCardSurface(cornerRadius: 24, snowID: "snow-test-search"))

                VStack(alignment: .leading, spacing: 10) {
                    Text("Winter").font(.title2.bold())
                    Text("Snow gathers on the top of each component.")
                    Label("Ready to install", systemImage: "arrow.down.circle")
                }
                .padding(24).frame(maxWidth: .infinity, alignment: .leading)
                .background(AppCardSurface(cornerRadius: 22))

                HStack {
                    Button("All Apps") {}
                        .modifier(AppGlassProminentButton())
                    Spacer()
                    Button("Install") {}
                        .modifier(AppGlassProminentButton())
                }
                .controlSize(.large)
            }
            .padding(24)
        }
        .overlay { WinterSnowOverlay(phase: phase).ignoresSafeArea() }
        .environment(\.appVisualTheme, .winter)
        .environment(\.winterSnowScene, snowScene)
    }
}

private struct WinterFixtureSources: Codable {
    let activeSourceID: String
    let sources: [RepositorySource]
}
