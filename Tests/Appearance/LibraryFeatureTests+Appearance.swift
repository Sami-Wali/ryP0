import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Appearance

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor
    func testSwitchingThemeKeepsTheAppearancePageOpen() async throws {
        let suite = "ryp0-settings-switch-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.winter.rawValue, forKey: "ryp0.native.appearance")
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: Data()), defaults: defaults)
        let host = UIHostingController(rootView: ThemedSettingsHost()
            .environmentObject(catalog).defaultAppStorage(defaults))
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: try XCTUnwrap(previous?.windowScene))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        func navigation(_ controller: UIViewController) -> UINavigationController? {
            (controller as? UINavigationController) ?? controller.children.lazy.compactMap { navigation($0) }.first
        }
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(navigation(host)?.viewControllers.count, 2, "The Appearance page must open.")
        for appearance in [AppAppearance.aurora, .light, .ios3, .orbit] {
            defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
            try await Task.sleep(for: .milliseconds(700))
            XCTAssertEqual(navigation(host)?.viewControllers.count, 2, "\(appearance) must not close the page.")
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-settings-switch-\(appearance.rawValue).png"))
        }
    }

    @MainActor
    func testSettingsTilesAndAppearancePagePreview() async throws {
        let suite = "ryp0-settings-tiles-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAccent.cyan.rawValue, forKey: "ryp0.native.accent")
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: Data()), defaults: defaults)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        for appearance in [AppAppearance.light, .dark, .aurora, .orbit, .ps3, .winter] {
            defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
            let pages: [(String, CGFloat, AnyView)] = [
                ("home", 393, AnyView(SettingsScreen())),
                ("wide", 744, AnyView(SettingsScreen())),
                ("page", 393, AnyView(AppNavigationStack { AppearanceSettingsScreen() })),
                ("landscape", 1158, AnyView(AppNavigationStack { AppearanceSettingsScreen() }))]
            for (name, width, page) in pages {
                let host = UIHostingController(rootView: page.environmentObject(catalog)
                    .environment(\.appVisualTheme, appearance.visualTheme)
                    .preferredColorScheme(appearance.colorScheme).defaultAppStorage(defaults))
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: width, height: name == "landscape" ? 756 : 852)
                window.rootViewController = host
                window.makeKeyAndVisible()
                defer { window.isHidden = true; previous?.makeKeyAndVisible() }
                try await Task.sleep(for: .milliseconds(500))
                let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Settings \(name) - \(appearance.title)"
                attachment.lifetime = .keepAlways
                add(attachment)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-settings-\(name)-\(appearance.rawValue).png"))
            }
        }
    }

    @MainActor func testAppsCategoryUsesEverySavedAccentOnFirstPresentation() async throws {
        let data = Data(#"{"name":"Accent Preview","identifier":"accent-preview","apps":[{"name":"Example","bundleIdentifier":"example.accent","developerName":"Example","iconURL":"","category":"Tools","versions":[{"version":"1.0","date":"2026-10-10","size":100,"downloadURL":"https://example.com/app.ipa"}]}]}"#.utf8)
        let suite = "ryp0-accent-startup-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data), defaults: defaults)
        await catalog.refreshAndWait()
        _ = try XCTUnwrap(catalog.repository)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        defer { previous?.makeKeyAndVisible() }

        for appearance in [AppAppearance.light, .dark] {
            for accent in AppAccent.allCases {
                defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
                defaults.set(accent.rawValue, forKey: "ryp0.native.accent")
                let restoredDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
                // First mount has no Settings visit, navigation round trip or
                // caller-supplied accent. Also exercise a stale system-blue tint.
                for useRootTabs in [true, false] {
                    let screen = useRootTabs ? AnyView(RootTabScreen()) : AnyView(AppsScreen().tint(.blue))
                    let host = UIHostingController(rootView: screen
                        .environmentObject(catalog)
                        .defaultAppStorage(restoredDefaults).preferredColorScheme(appearance.colorScheme))
                    host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
                    let window = UIWindow(frame: host.view.frame)
                    window.overrideUserInterfaceStyle = appearance == .dark ? .dark : .light
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    defer { window.isHidden = true }
                    try await Task.sleep(for: .milliseconds(250))
                    host.view.layoutIfNeeded()
                    let format = UIGraphicsImageRendererFormat(); format.scale = 1
                    let image = UIGraphicsImageRenderer(size: host.view.bounds.size, format: format).image { _ in
                        host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                    }
                    let crop = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: 20, y: 220, width: 100, height: 75)))
                    var pixels = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
                    try pixels.withUnsafeMutableBytes { bytes in
                        let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: crop.width, height: crop.height,
                            bitsPerComponent: 8, bytesPerRow: crop.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
                    }
                    var expectedHue: CGFloat = 0
                    let expectedColor = UIColor(accent.color)
                    expectedColor.getHue(&expectedHue, saturation: nil, brightness: nil, alpha: nil)
                    var expectedRed: CGFloat = 0, expectedGreen: CGFloat = 0, expectedBlue: CGFloat = 0
                    XCTAssertTrue(expectedColor.getRed(&expectedRed, green: &expectedGreen,
                                                       blue: &expectedBlue, alpha: nil))
                    let matchingPixels = stride(from: 0, to: pixels.count, by: 4).filter { offset in
                        let color = UIColor(red: CGFloat(pixels[offset]) / 255, green: CGFloat(pixels[offset + 1]) / 255,
                                            blue: CGFloat(pixels[offset + 2]) / 255, alpha: 1)
                        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
                        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
                        if accent == .spaceGray {
                            // Achromatic accents have no useful hue. Require
                            // visible neutral-gray pixels near the saved RGB,
                            // not white labels, black background, or system blue.
                            let red = CGFloat(pixels[offset]) / 255
                            let green = CGFloat(pixels[offset + 1]) / 255
                            let blue = CGFloat(pixels[offset + 2]) / 255
                            let rgbDistance = (abs(red - expectedRed) + abs(green - expectedGreen)
                                               + abs(blue - expectedBlue)) / 3
                            return saturation < 0.12 && brightness > 0.30 && brightness < 0.90
                                && rgbDistance < 0.22
                        }
                        let distance = abs(hue - expectedHue)
                        return saturation > 0.45 && brightness > 0.35 && min(distance, 1 - distance) < 0.035
                    }.count
                    if matchingPixels <= 100 || accent == .teal {
                        let attachment = XCTAttachment(image: image)
                        attachment.name = "Saved accent on first mount - \(appearance.title) - \(accent.title) - root \(useRootTabs)"
                        attachment.lifetime = .keepAlways
                        add(attachment)
                    }
                    XCTAssertGreaterThan(matchingPixels, 100,
                        "All Apps must immediately use saved \(accent.title), not inherited system blue (\(appearance.title), root \(useRootTabs))")
                    XCTAssertEqual(restoredDefaults.string(forKey: "ryp0.native.accent"), accent.rawValue)
                }
            }
        }
    }

    func testClassicThemeKeepsStoredAppearanceAndAccentIdentities() {
        XCTAssertEqual(AppAppearance.allCases.map(\.rawValue), [0, 1, 2, 3, 4, 5, 6, 8])
        XCTAssertEqual(AppAppearance.ios3.title, "iOS 3")
        XCTAssertEqual(AppAppearance.ios3.colorScheme, .light)
        XCTAssertEqual(AppAppearance.ios3.visualTheme, .ios3)
        for accent in AppAccent.allCases {
            XCTAssertEqual(AppVisualTheme.ios3.accent(accent), .blue)
            XCTAssertEqual(AppVisualTheme.standard.accent(accent), accent)
            XCTAssertEqual(AppVisualTheme.aurora.accent(accent), accent)
        }
        XCTAssertEqual(AppTab.allCases.map(\.title), ["Apps", "Updates", "Add App", "Downloads", "Settings"])
        XCTAssertEqual(Set(AppTab.allCases.map(\.id)).count, 5)
    }

    @MainActor func testClassicThemeNativeScreensAndAccessibleCardsPreview() async throws {
        struct ThemePreferenceWriter: View {
            @AppStorage("ryp0.native.appearance") private var appearance = 0
            let changes: PassthroughSubject<Int, Never>
            var body: some View { Color.clear.frame(width: 0, height: 0).onReceive(changes) { appearance = $0 } }
        }
        let appearanceChanges = PassthroughSubject<Int, Never>()
        let apps: [[String: Any]] = ["Orbit", "Prism", "Wave", "Echo"].enumerated().map { index, name in
            ["name": name, "bundleIdentifier": "com.example.classic.\(index)",
             "developerName": "Classic Studio", "iconURL": "", "category": index == 0 ? "Tools" : "Games",
             "localizedDescription": "Your favorite apps, with a familiar classic look.",
             "versions": [["version": "1.\(index)", "date": "2026-10-10",
                            "releaseChannel": "release", "downloadURL": "https://example.com/app-\(index).ipa",
                            "size": 14_200_000, "localizedDescription": "Refined details and smoother interactions."]]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["name": "ryP0", "identifier": "classic-preview", "apps": apps])
        let suite = "ryp0-classic-preview-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.ios3.rawValue, forKey: "ryp0.native.appearance")
        defaults.set(AppAccent.rose.rawValue, forKey: "ryp0.native.accent")
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data), defaults: defaults)
        await catalog.refreshAndWait()
        let app = try XCTUnwrap(catalog.repository?.apps.first)

        for width: CGFloat in [280, 361] {
            var heights: [CGFloat] = []
            for textSize: DynamicTypeSize in [.large, .accessibility3] {
                let host = UIHostingController(rootView: CatalogAppCard(app: app, index: 0, onOpen: {})
                    .environmentObject(catalog)
                    .environment(\.appVisualTheme, .ios3).environment(\.dynamicTypeSize, textSize))
                let size = host.sizeThatFits(in: CGSize(width: width, height: 2_000))
                XCTAssertLessThanOrEqual(size.width, width + 0.5)
                XCTAssertGreaterThanOrEqual(size.height, 82)
                heights.append(size.height)
            }
            XCTAssertGreaterThan(heights[1], heights[0], "Classic rows must grow for accessible text rather than clip it.")
        }

        var screens = AppTab.allCases.map { ($0.rawValue, AnyView(RootTabScreen(initialTab: $0))) }
        screens.append(("details", AnyView(NavigationStack { AppDetailsScreen(app: app, descriptionClient: nil) }
            .safeAreaInset(edge: .bottom, spacing: 0) { ClassicTabBar(selection: .constant(.apps)) })))
        for (name, screen) in screens {
            let themedScreen = name == "details"
                ? AnyView(screen.preferredColorScheme(.light)) : screen
            let host = UIHostingController(rootView: themedScreen
                .environmentObject(catalog)
                .environment(\.appVisualTheme, .ios3)
                .background { ThemePreferenceWriter(changes: appearanceChanges) }
                .defaultAppStorage(defaults).tint(AppAccent.blue.color))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = .unspecified
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(300))
            host.view.layoutIfNeeded()
            if name == "apps" {
                func hasNativeTabBar(_ controller: UIViewController) -> Bool {
                    controller is UITabBarController || controller.children.contains(where: hasNativeTabBar)
                }
                XCTAssertFalse(hasNativeTabBar(host), "Classic tabs must not reserve space for a second, hidden system bar.")
            }
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "iOS 3 theme - \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-ios3-\(name).png"))
            if name == "settings" {
                func lists(in view: UIView) -> [UICollectionView] {
                    (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap { lists(in: $0) }
                }
                let list = try XCTUnwrap(lists(in: host.view).max(by: { $0.contentSize.height < $1.contentSize.height }))
                let bottom = max(-list.adjustedContentInset.top,
                                 list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
                list.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                try await Task.sleep(for: .milliseconds(200))
                host.view.layoutIfNeeded()
                let lastSection = list.numberOfSections - 1
                let lastRow = IndexPath(item: list.numberOfItems(inSection: lastSection) - 1, section: lastSection)
                let cell = try XCTUnwrap(list.cellForItem(at: lastRow), "The YouTube row must be reachable.")
                let frame = cell.convert(cell.bounds, to: host.view)
                XCTAssertLessThanOrEqual(frame.maxY, host.view.bounds.maxY - 52 + 1,
                                         "The bottom row must not be covered by the classic tab bar.")
                let bottomImage = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                    host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                }
                try XCTUnwrap(bottomImage.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-ios3-settings-bottom.png"))

                func nativeTabs(in controller: UIViewController) -> UITabBarController? {
                    if let tabs = controller as? UITabBarController { return tabs }
                    return controller.children.lazy.compactMap { nativeTabs(in: $0) }.first
                }
                // Theme switching must replace the chrome, not leave a classic
                // background or an extra bar attached to the standard screens.
                for appearance in [AppAppearance.dark, .light, .aurora, .ios3] {
                    appearanceChanges.send(appearance.rawValue)
                    try await Task.sleep(for: .milliseconds(500))
                    host.view.layoutIfNeeded()
                    let switchedImage = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                        host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                    }
                    try XCTUnwrap(switchedImage.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-ios3-switch-\(appearance.title).png"))
                    if appearance == .ios3 {
                        XCTAssertNil(nativeTabs(in: host))
                    } else {
                        let tabs = try XCTUnwrap(nativeTabs(in: host), "Leaving iOS 3 must restore the system tab bar.")
                        XCTAssertEqual(tabs.traitCollection.userInterfaceStyle, appearance.colorScheme == .dark ? .dark : .light)
                    }
                    XCTAssertEqual(defaults.integer(forKey: "ryp0.native.appearance"), appearance.rawValue)
                    XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), AppAccent.rose.rawValue)
                }
            }
        }
        XCTAssertEqual(defaults.integer(forKey: "ryp0.native.appearance"), AppAppearance.ios3.rawValue)
        XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), AppAccent.rose.rawValue)
    }

    @MainActor func testClassicPolishIsolationAndCompactLayouts() async throws {
        let data = Data(#"{"name":"ryP0","identifier":"theme-layout-preview","apps":[{"name":"Orbit","bundleIdentifier":"example.orbit","developerName":"Independent Developer","iconURL":"","category":"Tools","localizedDescription":"Discover independent apps with a familiar classic look.","versions":[{"version":"2.0","date":"2026-10-10","releaseChannel":"release","size":14200000,"downloadURL":"https://example.com/orbit.ipa","localizedDescription":"Refined details and smoother interactions."}]}]}"#.utf8)
        let suite = "ryp0-theme-layout-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAccent.teal.rawValue, forKey: "ryp0.native.accent")
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data), defaults: defaults)
        await catalog.refreshAndWait()
        let app = try XCTUnwrap(catalog.repository?.apps.first)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        defer { previous?.makeKeyAndVisible() }

        func nativeTabs(in controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            return controller.children.lazy.compactMap { nativeTabs(in: $0) }.first
        }

        for appearance in [AppAppearance.light, .dark, .aurora, .ios3] {
            defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
            let layouts: [(CGFloat, DynamicTypeSize)] = appearance == .ios3
                ? [(393, .large), (320, .large), (320, .accessibility3)] : [(393, .large)]
            for (width, textSize) in layouts {
                var screens = AppTab.allCases.map { ($0.rawValue, AnyView(RootTabScreen(initialTab: $0))) }
                screens.append(("details", AnyView(NavigationStack { AppDetailsScreen(app: app, descriptionClient: nil) }
                    .environment(\.appVisualTheme, appearance.visualTheme)
                    .preferredColorScheme(appearance.colorScheme)
                    .tint(appearance.visualTheme.accent(.teal).color))))
                if appearance == .ios3 {
                    screens.append(("hosted-apps", AnyView(AppsScreen(liveContainer: LiveContainerSession(homePath: "/private/var/mobile/host"))
                        .safeAreaInset(edge: .bottom, spacing: 0) { ClassicTabBar(selection: .constant(.apps)) }
                        .environment(\.appVisualTheme, .ios3)
                        .preferredColorScheme(.light).tint(AppAccent.blue.color))))
                }
                for (name, screen) in screens {
                    let host = UIHostingController(rootView: screen
                        .environmentObject(catalog)
                        .environment(\.dynamicTypeSize, textSize)
                        .defaultAppStorage(defaults))
                    host.view.frame = CGRect(x: 0, y: 0, width: width, height: 852)
                    let window = UIWindow(frame: host.view.frame)
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    try await Task.sleep(for: .milliseconds(350))
                    host.view.layoutIfNeeded()
                    if AppTab.allCases.contains(where: { $0.rawValue == name }) {
                        if appearance == .ios3 {
                            XCTAssertNil(nativeTabs(in: host), "Classic chrome must remain isolated.")
                        } else {
                            XCTAssertNotNil(nativeTabs(in: host), "Native themes must retain their system tab bar.")
                        }
                    }
                    let format = UIGraphicsImageRendererFormat(); format.scale = 1
                    let image = UIGraphicsImageRenderer(size: host.view.bounds.size, format: format).image { _ in
                        host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                    }
                    let label = "\(appearance.title)-\(name)-\(Int(width))-\(textSize.isAccessibilitySize ? "accessible" : "normal")"
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "Theme isolation - \(label)"; attachment.lifetime = .keepAlways
                    add(attachment)
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-theme-audit-\(label).png"))
                    XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), AppAccent.teal.rawValue)
                    window.isHidden = true
                }
            }
        }
    }

    func testAuroraAppearancePreservesExistingPreferences() {
        XCTAssertEqual(AppAppearance.system.rawValue, 0)
        XCTAssertEqual(AppAppearance.light.rawValue, 1)
        XCTAssertEqual(AppAppearance.dark.rawValue, 2)
        XCTAssertEqual(AppAppearance.aurora.rawValue, 3)
        XCTAssertNil(AppAppearance.system.colorScheme)
        XCTAssertEqual(AppAppearance.light.colorScheme, .light)
        XCTAssertEqual(AppAppearance.dark.colorScheme, .dark)
        XCTAssertEqual(AppAppearance.aurora.colorScheme, .dark)
        XCTAssertEqual(AppAppearance.aurora.visualTheme, .aurora)
        for appearance in [AppAppearance.system, .light, .dark] {
            XCTAssertEqual(appearance.visualTheme, .standard)
        }
        XCTAssertEqual(EnvironmentValues().appVisualTheme, .standard)
        XCTAssertEqual((AppAppearance(rawValue: -1) ?? .system).visualTheme, .standard)
    }

    @MainActor func testAuroraScreensPreviewAndCardLayout() async throws {
        // No real catalogs, preferences, downloads or network assets are changed.
        let apps: [[String: Any]] = ["Orbit", "Prism", "Wave", "Echo"].enumerated().map { index, name in
            ["name": name, "bundleIdentifier": "com.example.aurora.\(index)",
             "developerName": "Aurora Studio", "iconURL": "", "category": "Tools",
             "localizedDescription": "A fresh perspective for your everyday apps.",
             "versions": [["version": "1.\(index)", "date": "2026-10-10",
                            "releaseChannel": "release", "downloadURL": "https://example.com/app-\(index).ipa",
                            "size": 14_200_000, "localizedDescription": "Refined details and smoother interactions."]]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["name": "ryP0", "identifier": "aurora-preview", "apps": apps])
        let suite = "ryp0-aurora-preview-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.aurora.rawValue, forKey: "ryp0.native.appearance")
        defaults.set(AppAccent.teal.rawValue, forKey: "ryp0.native.accent")
        let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data), defaults: defaults)
        await catalog.refreshAndWait()
        let app = try XCTUnwrap(catalog.repository?.apps.first)

        for width: CGFloat in [280, 361] {
            for textSize: DynamicTypeSize in [.large, .accessibility3] {
                var measurements: [CGSize] = []
                for theme: AppVisualTheme in [.standard, .aurora] {
                    let host = UIHostingController(rootView:
                        CatalogAppCard(app: app, index: 0, onOpen: {})
                            .environmentObject(catalog)
                            .environment(\.appVisualTheme, theme)
                            .environment(\.dynamicTypeSize, textSize)
                            .defaultAppStorage(defaults))
                    measurements.append(host.sizeThatFits(in: CGSize(width: width, height: 2_000)))
                }
                XCTAssertEqual(measurements[0].width, measurements[1].width, accuracy: 0.5)
                XCTAssertEqual(measurements[0].height, measurements[1].height, accuracy: 0.5)
                XCTAssertLessThanOrEqual(measurements[1].width, width + 0.5)
            }
        }

        let screens: [(String, AnyView)] = [
            ("apps", AnyView(RootTabScreen())),
            ("updates", AnyView(UpdatesScreen())),
            ("add-app", AnyView(RequestAppScreen())),
            ("settings", AnyView(SettingsScreen())),
            ("details", AnyView(NavigationStack { AppDetailsScreen(app: app, descriptionClient: nil) }))
        ]
        for (name, screen) in screens {
            let host = UIHostingController(rootView: screen
                .environmentObject(catalog)
                .environment(\.appVisualTheme, .aurora)
                .environment(\.colorScheme, .dark).preferredColorScheme(.dark)
                .defaultAppStorage(defaults).tint(AppAccent.teal.color))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Aurora theme - \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-aurora-\(name).png"))
        }
        XCTAssertEqual(defaults.integer(forKey: "ryp0.native.appearance"), AppAppearance.aurora.rawValue)
        XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), AppAccent.teal.rawValue)
    }
}

/// Applies the saved theme the way the app root does.
private struct ThemedSettingsHost: View {
    @AppStorage("ryp0.native.appearance") private var appearance = 0

    var body: some View {
        let selected = AppAppearance(storedValue: appearance)
        SettingsScreen(showingAppearance: true)
            .environment(\.appVisualTheme, selected.visualTheme)
            .preferredColorScheme(selected.colorScheme)
    }
}
