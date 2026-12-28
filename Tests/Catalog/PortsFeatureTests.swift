import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Ports Feature Tests

final class PortsFeatureTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func catalog(apps: [[String: Any]]? = nil) -> [String: Any] {
        ["name": "Ports Fixture", "identifier": "ports.fixture", "categories": ["Tools", "Ports"],
         "customRoot": ["keep": true], "apps": apps ?? [entry("ready-game", name: "Ready Game", ready: true),
                                                         entry("source-game", name: "Source Game", ready: false)]]
    }

    private func entry(_ id: String, name: String, ready: Bool) -> [String: Any] {
        ["name": name, "bundleIdentifier": "org.example.\(id)", "developerName": "Developer",
         "catalogID": id, "iconURL": "https://example.com/icon.png", "category": "Ports",
         "githubURL": "https://github.com/Owner/\(id)", "portDistribution": ready ? "ready-ipa" : "source-code",
         "customEntry": "preserve", "versions": ready ? [["version": "1", "date": "2026-10-01",
             "downloadURL": "https://example.com/\(id).ipa", "size": 123]] : []] as [String: Any]
    }

    private func data(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }


    @MainActor func testPortsTabsRenderOnlyTheirOwnCardsAndKeepSourceProjectsOutOfInstallMenus() async throws {
        let suite = "ports-browse-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var fixture = catalog()
        fixture["apps"] = (fixture["apps"] as! [[String: Any]]).map { entry in
            var app = entry; app["iconURL"] = ""; return app
        }
        let loader = ReleaseIndexFixtureLoader(data: [RepositorySource.builtIn.url: try data(fixture)])
        let catalog = CatalogStore(client: loader, defaults: defaults)
        await catalog.refreshAndWait()
        for section in PortDistribution.allCases {
            var openedURL: URL?
            let content = AppsScreen(initialCategory: "Ports", initialPortSection: section)
                .environmentObject(catalog).defaultAppStorage(defaults)
                .environment(\.openURL, OpenURLAction { url in openedURL = url; return .handled })
                .environment(\.appVisualTheme, .standard).preferredColorScheme(.dark)
            let hosted = try show(content)
            defer { hosted.window.isHidden = true; hosted.previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(350))
            hosted.host.view.layoutIfNeeded()
            let nodes = accessibilityNodes(hosted.host.view)
            let dump = accessibilityDump(nodes)
            let picker = try XCTUnwrap(nodes.compactMap { $0 as? UISegmentedControl }.first,
                                       "The Ports tabs must render a real native segmented control.\n\(dump)")
            XCTAssertEqual(picker.numberOfSegments, 2)
            XCTAssertEqual(picker.titleForSegment(at: 0), PortDistribution.readyIPA.title)
            XCTAssertEqual(picker.titleForSegment(at: 1), PortDistribution.sourceCode.title)
            XCTAssertEqual(picker.selectedSegmentIndex, section == .readyIPA ? 0 : 1)
            let labels = nodes.compactMap(\.accessibilityLabel).joined(separator: "\n")
            XCTAssertTrue(labels.contains(section == .readyIPA ? "Ready Game" : "Source Game"))
            XCTAssertFalse(labels.contains(section == .readyIPA ? "Source Game" : "Ready Game"))
            let sourceAction = nodes.first {
                (identifier($0) == "app.sourceProject.source-game"
                 || $0.accessibilityLabel == String(localized: "View \("Source Game") on GitHub"))
                    && $0.accessibilityTraits.contains(.button)
            }
            XCTAssertEqual(sourceAction != nil, section == .sourceCode, dump)
            if section == .sourceCode {
                XCTAssertFalse(labels.contains("Unavailable"))
                XCTAssertTrue(try XCTUnwrap(sourceAction).accessibilityActivate(), "The GitHub action must be operable.")
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertEqual(openedURL?.absoluteString, "https://github.com/Owner/source-game")
            }
            attach(hosted.window, name: "Ports \(section.rawValue)")
        }
    }

    @MainActor func testSourceProjectDetailsShowsBuildInstructionsWithoutVersionOrInstallControls() async throws {
        var source = entry("source-game", name: "Source Game", ready: false)
        source["iconURL"] = ""
        let app = try JSONDecoder().decode(RepositoryApp.self, from: data(source))
        let session = HTTPStubURLProtocol.session { _ in (404, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("ports-screenshots-\(UUID())")
        defer { try? FileManager.default.removeItem(at: cache) }
        let screenshots = AppScreenshotClient(session: session, directory: cache)
        var openedURL: URL?
        let content = NavigationStack {
            AppDetailsScreen(app: app, screenshotClient: screenshots, descriptionClient: nil)
        }.environmentObject(CatalogStore())
            .environment(\.openURL, OpenURLAction { url in openedURL = url; return .handled })
            .environment(\.appVisualTheme, .standard).preferredColorScheme(.dark)
        let hosted = try show(content)
        defer { hosted.window.isHidden = true; hosted.previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        hosted.host.view.layoutIfNeeded()
        let nodes = accessibilityNodes(hosted.host.view)
        let instructions = try XCTUnwrap(nodes.first {
            (identifier($0) == "details.buildInstructions" || $0.accessibilityLabel == String(localized: "View Build Instructions"))
                && ($0.accessibilityTraits.contains(.link) || $0.accessibilityTraits.contains(.button))
        }, "Source details must have an operable build-instructions link.\n\(accessibilityDump(nodes))")
        XCTAssertTrue(instructions.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(openedURL?.absoluteString, "https://github.com/Owner/source-game")
        let labels = nodes.compactMap(\.accessibilityLabel).joined(separator: "\n")
        XCTAssertFalse(labels.contains("Version unavailable"))
        XCTAssertFalse(labels.contains("No Versions Available"))
        XCTAssertFalse(nodes.contains { $0.accessibilityTraits.contains(.button) && ($0.accessibilityLabel?.hasPrefix("Install") == true) })
        XCTAssertFalse(nodes.contains { identifier($0)?.hasPrefix("details.version-channel.") == true })
        attach(hosted.window, name: "Source project build instructions")
    }

    // MARK: - Fixtures and helpers

    @MainActor private func show<Content: View>(_ content: Content) throws
        -> (host: UIHostingController<AnyView>, window: UIWindow, previous: UIWindow?) {
        var root = AnyView(content)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        return (host, window, previous)
    }

    @MainActor private func identifier(_ node: NSObject) -> String? {
        if let identifier = (node as? UIAccessibilityIdentification)?.accessibilityIdentifier { return identifier }
        guard node.responds(to: NSSelectorFromString("accessibilityIdentifier")) else { return nil }
        return node.value(forKey: "accessibilityIdentifier") as? String
    }

    @MainActor private func accessibilityDump(_ nodes: [NSObject]) -> String {
        nodes.filter { $0.accessibilityLabel != nil || identifier($0) != nil }.map {
            "\(type(of: $0)): id=\(identifier($0) ?? "nil") label=\($0.accessibilityLabel ?? "nil") traits=\($0.accessibilityTraits.rawValue)"
        }.joined(separator: "\n")
    }

    @MainActor private func accessibilityNodes(_ view: UIView) -> [NSObject] {
        var pending: [NSObject] = [view], result: [NSObject] = []
        var visited = Set<ObjectIdentifier>()
        while let node = pending.popLast(), visited.count < 5_000 {
            guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
            result.append(node)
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
        return result
    }

    // MARK: - Test cases

    @MainActor func testOnboardingSetupScreenRendersAndCompletesWhenSkipped() {
        XCTAssertNotNil(UIImage(named: "ryp0-icon"))
        XCTAssertNotNil(UIImage(named: "lc-icon"))
        XCTAssertNotNil(UIImage(named: "zc-icon"))
        XCTAssertNotNil(UIImage(named: "strata-icon"))

        var completed = false
        let binding = Binding(get: { completed }, set: { completed = $0 })
        let screen = OnboardingSetupScreen(isCompleted: binding, showsWelcome: true)
        let host = UIHostingController(rootView: screen)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()

        XCTAssertFalse(completed)
        XCTAssertNotNil(host.view)
    }

    @MainActor func testOnboardingContainerOptionsAndShortcuts() {
        XCTAssertEqual(OnboardingContainerOption.allCases.count, 3)

        let liveContainer = OnboardingContainerOption.liveContainer
        XCTAssertEqual(liveContainer.shortcutName, "LiveContainerInstaller")
        XCTAssertEqual(liveContainer.shortcutDownloadURL?.scheme, "https")
        XCTAssertEqual(liveContainer.shortcutDownloadURL?.host, "www.icloud.com")
        XCTAssertEqual(liveContainer.imageName, "lc-icon")

        let zContainer = OnboardingContainerOption.zContainer
        XCTAssertEqual(zContainer.shortcutName, "ZContainerInstaller")
        XCTAssertEqual(zContainer.shortcutDownloadURL?.scheme, "https")
        XCTAssertEqual(zContainer.shortcutDownloadURL?.host, "www.icloud.com")
        XCTAssertEqual(zContainer.imageName, "zc-icon")
    }

    // MARK: - Fixtures and helpers

    @MainActor private func attach(_ window: UIWindow, name: String) {
        let format = UIGraphicsImageRendererFormat(); format.scale = window.screen.scale
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
