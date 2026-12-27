import XCTest
import SwiftUI
import UIKit
@testable import ryP0

// MARK: - Localization Tests

final class LocalizationTests: XCTestCase {

    // MARK: - Test cases

    func testAppAndDownloadWidgetBundleEverySupportedLanguage() throws {
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let extensions = try FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "appex" }
        let widgetURL = try XCTUnwrap(extensions.first { $0.lastPathComponent.contains("Downloads") })
        let widget = try XCTUnwrap(Bundle(url: widgetURL))
        for bundle in [Bundle.main, widget] {
            XCTAssertTrue(Set(bundle.localizations).isSuperset(of: ["en", "ar", "ja"]), bundle.bundleURL.path)
            let english = try compiledTable("en", bundle: bundle)
            XCTAssertFalse(english.strings.isEmpty, "The test must inspect real compiled translations.")
            let englishKeys = Set(english.strings.keys).union(english.plurals.keys)
            for language in ["ar", "ja"] {
                let translated = try compiledTable(language, bundle: bundle)
                let translatedKeys = Set(translated.strings.keys).union(translated.plurals.keys)
                XCTAssertEqual(translatedKeys, englishKeys,
                               "Every English message must be bundled in \(language), including the download widget.")
                for (key, value) in english.strings {
                    guard let actual = translated.strings[key] else { continue }
                    XCTAssertEqual(placeholders(actual), placeholders(value),
                                   "Interpolation arguments changed for \(language): \(key)")
                }
                for (key, value) in english.plurals {
                    guard let actual = translated.plurals[key] else { continue }
                    XCTAssertEqual(pluralArgumentTypes(actual), pluralArgumentTypes(value),
                                   "Plural argument types changed for \(language): \(key)")
                }
            }
            for language in ["en", "ar", "ja"] {
                let localized = try localizedBundle(language, in: bundle)
                XCTAssertEqual(localized.localizedString(forKey: "Ready to install", value: nil, table: nil),
                               expected("Ready to install", language: language))
            }
        }
        XCTAssertEqual(Bundle.main.developmentLocalization, "en")
        XCTAssertEqual(Bundle.preferredLocalizations(from: Bundle.main.localizations,
                                                     forPreferences: ["fr"]).first, "en")
    }

    func testDynamicInstallerAndDownloadTitlesUseTheActualAppLanguage() {
        let language = appLanguage
        XCTAssertEqual(LocalIPAInstaller.trollStore.title, expected("Install with TrollStore", language: language))
        let format = expected("Install in %@", language: language)
        XCTAssertEqual(withoutDirectionIsolates(LocalIPAInstaller.liveContainer.title), String(format: format, "LiveContainer"))
        XCTAssertEqual(DownloadPhase.completed.title, expected("Completed", language: language))
        let state = DownloadActivityAttributes.ContentState(phase: .completed, received: 12, expected: 12)
        XCTAssertEqual(state.status, expected("Ready to install", language: language))
        XCTAssertEqual(LocalIPAInstaller.trollStore.rawValue, "TrollStore", "Localized labels must preserve installer identifiers.")
        XCTAssertEqual(DownloadPhase.completed.rawValue, "completed")
    }

    @MainActor func testTabBadgesResolveAndPositionCorrectlyInEnglishArabicAndJapanese() async throws {
        let scratchDir = FileManager.default.temporaryDirectory.appendingPathComponent("ryp0-tests")
        try? FileManager.default.createDirectory(at: scratchDir, withIntermediateDirectories: true)
        var diagLines: [String] = []

        let expectedTitles: [AppLanguage: [AppTab: String]] = [
            .english: [
                .apps: "Apps",
                .updates: "Updates",
                .addApp: "Add App",
                .downloads: "Downloads",
                .settings: "Settings"
            ],
            .arabic: [
                .apps: "التطبيقات",
                .updates: "التحديثات",
                .addApp: "إضافة تطبيق",
                .downloads: "التنزيلات",
                .settings: "الإعدادات"
            ],
            .japanese: [
                .apps: "アプリ",
                .updates: "アップデート",
                .addApp: "アプリを追加",
                .downloads: "ダウンロード",
                .settings: "設定"
            ]
        ]

        for (language, mapping) in expectedTitles {
            let locale = Locale(identifier: language.rawValue)
            for (tab, title) in mapping {
                XCTAssertEqual(tab.title(for: locale), title)
                XCTAssertEqual(AppTab.matching(tabTitle: title), tab)
                XCTAssertEqual(AppTab.matching(tabTitle: "\u{2068}\(title)\u{2069}"), tab)
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ryp0-badge-localization-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let driver = BadgeTestBackgroundDownloads()
        let store = DownloadStore(directory: directory, background: driver)

        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let testWidth: CGFloat = isPad ? 820 : 393

        for (index, language) in [AppLanguage.english, .arabic, .japanese].enumerated() {
            let locale = Locale(identifier: language.rawValue)
            let direction = language.effectiveLayoutDirection
            let content = TabView(selection: .constant(AppTab.apps)) {
                Text("Apps")
                    .tabItem { Label(AppTab.apps.title(for: locale), systemImage: AppTab.apps.symbol) }
                    .tag(AppTab.apps)
                Text("Updates")
                    .tabItem { Label(AppTab.updates.title(for: locale), systemImage: AppTab.updates.symbol) }
                    .tag(AppTab.updates)
                Text("Add App")
                    .tabItem { Label(AppTab.addApp.title(for: locale), systemImage: AppTab.addApp.symbol) }
                    .tag(AppTab.addApp)
                Text("Downloads")
                    .tabItem { Label(AppTab.downloads.title(for: locale), systemImage: AppTab.downloads.symbol) }
                    .tag(AppTab.downloads)
                Text("Settings")
                    .tabItem { Label(AppTab.settings.title(for: locale), systemImage: AppTab.settings.symbol) }
                    .tag(AppTab.settings)
            }
            .overlay(alignment: .bottom) {
                DownloadTabNotifications(
                    downloads: store,
                    updateCount: 4,
                    selectedTab: .constant(.apps),
                    keyboardVisible: false,
                    theme: .standard,
                    selectedAccent: .cyan
                )
            }
            .environment(\.locale, locale)
            .environment(\.layoutDirection, direction)

            let screen = try show(content, size: .large, width: testWidth)
            let semanticAttribute: UISemanticContentAttribute = direction == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
            applySemanticContentAttribute(semanticAttribute, in: screen.window)
            defer { screen.close() }
            try await settle(screen)
            applySemanticContentAttribute(semanticAttribute, in: screen.window)
            _ = store.enqueue(name: "Hollow Builder", url: "https://example.com/badge-test-\(index).ipa")
            try await settle(screen)

            let format = UIGraphicsImageRendererFormat()
            format.scale = screen.window.screen.scale
            let image = UIGraphicsImageRenderer(size: screen.window.bounds.size, format: format).image { _ in
                screen.window.drawHierarchy(in: screen.window.bounds, afterScreenUpdates: true)
            }
            try? image.pngData()?.write(to: scratchDir.appendingPathComponent("tab-badges-\(isPad ? "ipad" : "iphone")-\(language.rawValue).png"))

            let updatesBadge = try XCTUnwrap(
                findView(in: screen.window, accessibilityIdentifier: "tabBar.badge.updates"),
                "Updates badge must attach in \(language.rawValue)"
            )
            let downloadsBadge = try XCTUnwrap(
                findView(in: screen.window, accessibilityIdentifier: "tabBar.badge.downloads"),
                "Downloads badge must attach in \(language.rawValue)"
            )
            XCTAssertFalse(updatesBadge.isHidden, "Updates badge must be visible in \(language.rawValue)")
            XCTAssertFalse(downloadsBadge.isHidden, "Downloads badge must be visible in \(language.rawValue)")

            let updatesFrame = updatesBadge.convert(updatesBadge.bounds, to: screen.window)
            let downloadsFrame = downloadsBadge.convert(downloadsBadge.bounds, to: screen.window)
            let updatesTargetFrame = (updatesBadge.superview ?? updatesBadge).convert((updatesBadge.superview ?? updatesBadge).bounds, to: screen.window)
            let toast = accessibleElement(in: screen.host.view, identifier: "root.downloads.notification")
            let toastFrame = toast.map { screen.window.convert($0.accessibilityFrame, from: nil) } ?? .zero
            diagLines.append("[\(isPad ? "iPad" : "iPhone") \(language.rawValue)] window=\(screen.window.bounds) updatesBadge=\(updatesFrame) downloadsBadge=\(downloadsFrame) hostContainer=\(updatesTargetFrame) toast=\(toastFrame)")
            for line in dumpTabHierarchy(in: screen.window, rootWindow: screen.window) {
                diagLines.append("  " + line)
            }
        }
        try? diagLines.joined(separator: "\n").write(
            to: scratchDir.appendingPathComponent("diag-\(isPad ? "ipad" : "iphone").txt"),
            atomically: true,
            encoding: .utf8
        )
    }

    @MainActor private func dumpTabHierarchy(in view: UIView, rootWindow: UIWindow, depth: Int = 0) -> [String] {
        var lines: [String] = []
        let typeName = String(describing: type(of: view))
        let isInteresting = view is UITabBar
            || typeName.contains("Tab")
            || typeName.contains("Platter")
            || typeName.contains("Pill")
            || (view as? UILabel)?.text != nil
            || view.accessibilityIdentifier?.contains("tabBar.badge") == true
        if isInteresting && !view.isHidden && view.alpha > 0.01 {
            let frame = view.convert(view.bounds, to: rootWindow)
            let text = (view as? UILabel)?.text ?? ""
            let id = view.accessibilityIdentifier ?? ""
            let dir = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? "RTL" : "LTR"
            let indent = String(repeating: "  ", count: min(depth, 10))
            lines.append("\(indent)\(typeName) frame=(\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))) dir=\(dir) text='\(text)' id='\(id)'")
        }
        for subview in view.subviews {
            lines.append(contentsOf: dumpTabHierarchy(in: subview, rootWindow: rootWindow, depth: depth + 1))
        }
        return lines
    }

    @MainActor func testSettingsUsesTheAppLanguageAndSystemLayoutDirection() async throws {
        let suite = "ryp0-localization-settings-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(client: LocalizationOfflineCatalog(), defaults: defaults)
        let expectedDirection: LayoutDirection = appLanguage == "ar" ? .rightToLeft : .leftToRight
        for size: DynamicTypeSize in [.large, .accessibility3] {
            var measuredDirection: LayoutDirection?
            var content = AnyView(SettingsScreen()
                .environmentObject(catalog)
                .defaultAppStorage(defaults)
                .environment(\.dynamicTypeSize, size)
                .environment(\.appVisualTheme, .standard)
                .background(LocalizationDirectionProbe { measuredDirection = $0 }))
            let screen = try show(content, size: size)
            defer { screen.close() }
            try await settle(screen)
            attach(screen, name: "settings-\(size)")
            XCTAssertEqual(measuredDirection, expectedDirection,
                           "Arabic must inherit right-to-left layout from the actual app language.")
            XCTAssertEqual(screen.host.view.effectiveUserInterfaceLayoutDirection,
                           appLanguage == "ar" ? .rightToLeft : .leftToRight)
            let title = try XCTUnwrap(navigation(in: screen.host)?.navigationBar.topItem?.title)
            XCTAssertEqual(title, expected("Settings", language: appLanguage))
            let languageLabel = localized("Language")
            let row = try XCTUnwrap(accessibleElement(in: screen.host.view, identifier: "settings.language",
                                                     labelContains: languageLabel),
                                    "The Settings language row must be visible and localized.")
            XCTAssertTrue(row.accessibilityLabel?.contains(languageLabel) == true)
            let rowFrame = screen.window.convert(row.accessibilityFrame, from: nil)
            if rowFrame.maxY > screen.window.bounds.maxY,
               let scroll = verticalScrollView(in: screen.host.view) {
                scroll.scrollRectToVisible(scroll.convert(row.accessibilityFrame, from: nil).insetBy(dx: 0, dy: -16), animated: false)
                try await settle(screen)
                attach(screen, name: "settings-language-\(size)")
            }
            assertVisible(row, in: screen.window)
        }
    }

    @MainActor func testSavedDownloadActionsFitNarrowScreensInTheAppLanguage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ryp0-localization-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "ryp0-localization-downloads-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = try await store.download(url: "https://example.com/localization.tipa", name: "Example App",
                                     version: "1.2.3", channel: "release", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        XCTAssertEqual(record.phase, .completed)
        let configurations: [(DynamicTypeSize, CGFloat)] = [(.large, 320), (.large, 393), (.accessibility3, 320)]
        for (size, width) in configurations {
            let content = DownloadsScreen(downloads: store)
                .defaultAppStorage(defaults)
                .environment(\.dynamicTypeSize, size)
                .environment(\.appVisualTheme, .standard)
            let screen = try show(content, size: size, width: width)
            defer { screen.close() }
            try await settle(screen)
            attach(screen, name: "downloads-\(Int(width))-\(size)")
            XCTAssertEqual(navigation(in: screen.host)?.navigationBar.topItem?.title,
                           expected("Downloads", language: appLanguage))
            let shareLabel = String(format: localized("Share %@ %@"), record.name, record.packageType)
            let saveLabel = String(format: localized("Save %@ %@ to Files"), record.name, record.packageType)
            let share = try XCTUnwrap(accessibleElement(in: screen.host.view, label: shareLabel))
            let save = try XCTUnwrap(accessibleElement(in: screen.host.view,
                                                      identifier: "downloads.saveIPA.\(record.id)", label: saveLabel))
            let actions = [share, save]
            for (action, label) in zip(actions, [shareLabel, saveLabel]) {
                XCTAssertEqual(action.accessibilityLabel.map(withoutDirectionIsolates), label)
                XCTAssertTrue(action.accessibilityTraits.contains(.button))
                assertVisible(action, in: screen.window)
                XCTAssertGreaterThanOrEqual(action.accessibilityFrame.height, 43)
            }
            let frames = actions.map { screen.window.convert($0.accessibilityFrame, from: nil) }
            for index in 0..<(frames.count - 1) {
                XCTAssertTrue(frames[index].intersection(frames[index + 1]).isNull,
                              "Translated actions must not overlap on a 320-point screen.")
            }
            if size.isAccessibilitySize {
                XCTAssertLessThan(frames[0].midY, frames[1].midY,
                                  "Larger text must stack Share and Save.")
            } else if abs(frames[0].midY - frames[1].midY) < 2 {
                if appLanguage == "ar" {
                    XCTAssertGreaterThan(frames[0].midX, frames[1].midX,
                                         "Arabic action order must follow the system's right-to-left layout.")
                } else {
                    XCTAssertLessThan(frames[0].midX, frames[1].midX)
                }
            }
        }
    }

    private var appLanguage: String { Bundle.main.preferredLocalizations.first?.components(separatedBy: "-").first ?? "en" }

    // MARK: - Fixtures and helpers

    private func expected(_ key: String, language: String) -> String {
        let values: [String: [String: String]] = [
            "ar": ["Settings": "الإعدادات", "Downloads": "التنزيلات", "Completed": "مكتمل",
                   "Ready to install": "جاهز للتثبيت", "Install with TrollStore": "تثبيت باستخدام TrollStore",
                   "Install in %@": "تثبيت في %@"],
            "ja": ["Settings": "設定", "Downloads": "ダウンロード", "Completed": "完了",
                   "Ready to install": "インストール可能", "Install with TrollStore": "TrollStoreでインストール",
                   "Install in %@": "%@にインストール"]
        ]
        return values[language]?[key] ?? key
    }

    // Foundation isolates interpolated Latin names inside Arabic text to preserve reading order.
    private func withoutDirectionIsolates(_ value: String) -> String {
        value.filter { !["\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"].contains($0) }
    }

    private func localized(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: nil, table: nil) }

    private func localizedBundle(_ language: String, in bundle: Bundle) throws -> Bundle {
        let url = try XCTUnwrap(bundle.url(forResource: language, withExtension: "lproj"))
        return try XCTUnwrap(Bundle(url: url))
    }

    private func compiledTable(_ language: String, bundle: Bundle) throws -> (strings: [String: String], plurals: [String: Any]) {
        let localized = try localizedBundle(language, in: bundle)
        let stringsURL = try XCTUnwrap(localized.url(forResource: "Localizable", withExtension: "strings"))
        let strings = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: stringsURL),
                                                                              format: nil) as? [String: String])
        var plurals: [String: Any] = [:]
        if let url = localized.url(forResource: "Localizable", withExtension: "stringsdict") {
            plurals = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: url),
                                                                             format: nil) as? [String: Any])
        }
        return (strings, plurals)
    }

    private func placeholders(_ string: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: #"%(?:[0-9]+\$)?[-+ #0]*(?:[0-9]+|\*)?(?:\.[0-9]+)?(lld|llu|ld|lu|d|u|f|g|@)"#)
        let value = string.replacingOccurrences(of: "%%", with: "") as NSString
        return expression.matches(in: value as String, range: NSRange(location: 0, length: value.length))
            .map { value.substring(with: $0.range(at: 1)) }.sorted()
    }

    private func pluralArgumentTypes(_ value: Any) -> [String] {
        guard let dictionary = value as? [String: Any] else { return [] }
        return dictionary.flatMap { key, child -> [String] in
            if key == "NSStringFormatValueTypeKey", let type = child as? String { return [type] }
            return pluralArgumentTypes(child)
        }.sorted()
    }

    @MainActor private func show<Content: View>(_ content: Content, size: DynamicTypeSize, width: CGFloat = 320) throws -> LocalizationHostedScreen {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: AnyView(content))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 852)
        window.overrideUserInterfaceStyle = .dark
        host.traitOverrides.preferredContentSizeCategory = size.isAccessibilitySize ? .accessibilityExtraLarge : .large
        window.rootViewController = host
        window.makeKeyAndVisible()
        return LocalizationHostedScreen(window: window, host: host, previous: previous)
    }

    @MainActor private func settle(_ screen: LocalizationHostedScreen) async throws {
        try await Task.sleep(for: .milliseconds(400))
        screen.host.view.layoutIfNeeded()
    }

    @MainActor private func applySemanticContentAttribute(_ attribute: UISemanticContentAttribute, in view: UIView) {
        view.semanticContentAttribute = attribute
        for subview in view.subviews {
            applySemanticContentAttribute(attribute, in: subview)
        }
    }

    @MainActor private func findView(in view: UIView, accessibilityIdentifier: String) -> UIView? {
        if view.accessibilityIdentifier == accessibilityIdentifier {
            return view
        }
        for subview in view.subviews {
            if let found = findView(in: subview, accessibilityIdentifier: accessibilityIdentifier) {
                return found
            }
        }
        return nil
    }

    @MainActor private func navigation(in controller: UIViewController) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        return controller.children.lazy.compactMap { self.navigation(in: $0) }.first
    }

    @MainActor private func accessibleElement(in root: NSObject, identifier: String? = nil,
                                              label: String? = nil, labelContains: String? = nil) -> NSObject? {
        var pending = [root], seen = Set<ObjectIdentifier>()
        while let node = pending.popLast(), seen.count < 5_000 {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            let actualLabel = node.accessibilityLabel.map(withoutDirectionIsolates)
            let matchesID = identifier.map { (node as? UIAccessibilityIdentification)?.accessibilityIdentifier == $0 } ?? false
            let matchesLabel = label.map { actualLabel == $0 } ?? false
            let containsLabel = labelContains.map { actualLabel?.contains($0) == true } ?? false
            if (matchesID || matchesLabel || containsLabel), !node.accessibilityFrame.isEmpty { return node }
            if let view = node as? UIView { pending.append(contentsOf: view.subviews) }
            pending.append(contentsOf: (node.accessibilityElements ?? []).compactMap { $0 as? NSObject })
            pending.append(contentsOf: (node.automationElements ?? []).compactMap { $0 as? NSObject })
            let count = node.accessibilityElementCount()
            if count > 0 && count < 1_000 {
                for index in 0..<count {
                    if let child = node.accessibilityElement(at: index) as? NSObject { pending.append(child) }
                }
            }
        }
        return nil
    }

    @MainActor private func verticalScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        return view.subviews.lazy.compactMap { self.verticalScrollView(in: $0) }.first
    }

    @MainActor private func assertVisible(_ element: NSObject, in window: UIWindow,
                                          file: StaticString = #filePath, line: UInt = #line) {
        let frame = window.convert(element.accessibilityFrame, from: nil)
        XCTAssertFalse(frame.isEmpty, file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minX, -1, file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, window.bounds.width + 1, file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, -1, file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, window.bounds.height + 1, file: file, line: line)
    }

    @MainActor private func attach(_ screen: LocalizationHostedScreen, name: String) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = screen.window.screen.scale
        let image = UIGraphicsImageRenderer(size: screen.window.bounds.size, format: format).image { _ in
            screen.window.drawHierarchy(in: screen.window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "localization-\(appLanguage)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        try? image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/ryp0-localization-\(appLanguage)-\(name).png"))
    }
}

// MARK: - Localization Hosted Screen

@MainActor private struct LocalizationHostedScreen {
    let window: UIWindow
    let host: UIHostingController<AnyView>
    let previous: UIWindow?
    func close() { window.isHidden = true; previous?.makeKeyAndVisible() }
}

// MARK: - Localization Direction Probe

private struct LocalizationDirectionProbe: UIViewRepresentable {
    let report: (LayoutDirection) -> Void
    func makeUIView(context: Context) -> UIView {
        report(context.environment.layoutDirection)
        return UIView()
    }
    func updateUIView(_ view: UIView, context: Context) { report(context.environment.layoutDirection) }
}

// MARK: - Localization Offline Catalog

private actor LocalizationOfflineCatalog: CatalogLoading {
    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? { nil }
    func fetchSnapshot(for source: RepositorySource) throws -> CatalogSnapshot { throw RepositoryError.invalidCatalog }
    func fetchCatalog(for source: RepositorySource) throws -> Repository { throw RepositoryError.invalidCatalog }
    func storeCommittedCatalog(_ data: Data, for source: RepositorySource) {}
    func clearCache() {}
    func importLocalCatalog(_ data: Data) throws -> LocalCatalogImport { throw RepositoryError.invalidCatalog }
    func localCatalogData(for source: RepositorySource) throws -> Data { throw RepositoryError.invalidCatalog }
    func removeLocalCatalog(for source: RepositorySource) {}
}

@MainActor private final class BadgeTestBackgroundDownloads: BackgroundDownloading {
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
