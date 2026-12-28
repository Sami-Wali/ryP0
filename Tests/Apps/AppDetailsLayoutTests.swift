import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - App Details Layout Tests

final class AppDetailsLayoutTests: XCTestCase {

    // MARK: - Test cases

    @MainActor func testBrowserDownloadOpensThePageWithoutEnqueuingAnIPA() async throws {
        let page = URL(string: "https://starforgejo.dev/projects/MeloNX/releases")!
        let data = try JSONSerialization.data(withJSONObject: ["name": "Browser Fixture", "identifier": "browser-fixture", "apps": [[
            "name": "MeloNX", "bundleIdentifier": "com.stossy11.MeloNX", "developerName": "MeloNX",
            "iconURL": "", "downloadPageURL": page.absoluteString, "versions": [[
                "version": "2.7", "date": "2026-10-11", "size": 49196463,
                "downloadURL": "https://starforgejo.dev/projects/MeloNX/releases/download/2.7/MeloNX.ipa"]]]]])
        let suite = "browser-details-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(client: AppDetailsLayoutLoader(data: data), defaults: defaults)
        await catalog.refreshAndWait()
        let app = try XCTUnwrap(catalog.repository?.apps.first)
        XCTAssertEqual(app.browserDownloadURL, page)
        let session = HTTPStubURLProtocol.session { _ in (404, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        var opened: [URL] = []
        let opener = OpenURLAction { url in opened.append(url); return .handled }
        let count = DownloadStore.shared.records.count
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: NavigationStack {
            AppDetailsScreen(app: app, screenshotClient: AppScreenshotClient(session: session), descriptionClient: nil)
        }.environmentObject(catalog)
            .environment(\.openURL, opener).environment(\.appTabIsActive, false)
            .environment(\.scenePhase, .inactive).defaultAppStorage(defaults))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(300))
        host.view.layoutIfNeeded()
        attachDetail(host.view, name: "browser-download-before-tap")
        let button = try detailElement("details.browserDownload", labelPrefix: "Open in Safari", in: host.view)
        XCTAssertTrue(button.accessibilityActivate())
        XCTAssertEqual(opened, [page])
        XCTAssertEqual(DownloadStore.shared.records.count, count)
        XCTAssertNil(findDetailElement("details.installMenu", in: host.view))
        attachDetail(host.view, name: "browser-download")

        let version = try XCTUnwrap(app.latestVersion)
        var downloads = 0
        let versionHost = UIHostingController(rootView: VersionCard(version: version, dateText: "11 Oct 2026",
            isInstalling: false, browserDownloadURL: page, onDownload: { downloads += 1 }) {
                Button("Install with TrollStore") { XCTFail("Browser downloads must not offer installer handoffs") }
            }.environment(\.openURL, opener))
        window.rootViewController = versionHost
        try await Task.sleep(for: .milliseconds(200))
        versionHost.view.layoutIfNeeded()
        let versionButton = try detailElement("version.browserDownload.button", labelPrefix: "Open in Safari", in: versionHost.view)
        XCTAssertTrue(versionButton.accessibilityActivate())
        XCTAssertEqual(opened, [page, page])
        XCTAssertEqual(downloads, 0)
        XCTAssertNil(findDetailElement("version.install.button", in: versionHost.view))
        XCTAssertEqual(DownloadStore.shared.records.count, count)
    }

    @MainActor func testVersionCardPatchNotesButtonDisplaysRenderedMarkdown() async throws {
        let notes = "## Version changes\n\n- **Fixed downloads**\n- Added [release details](https://example.com/release)\n\nUse `Settings` to choose an installer."
        let data = try JSONSerialization.data(withJSONObject: ["name": "Markdown", "identifier": "markdown",
            "apps": [["name": "Markdown App", "bundleIdentifier": "com.example.markdown", "developerName": "Example",
                      "iconURL": "", "versions": [["version": "2.0", "date": "2026-11-01", "size": 1024,
                        "downloadURL": "https://example.com/markdown.ipa", "releaseChannel": "release", "localizedDescription": notes]]]]])
        let suite = "markdown-details-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(client: AppDetailsLayoutLoader(data: data), defaults: defaults)
        await catalog.refreshAndWait()
        let app = try XCTUnwrap(catalog.repository?.apps.first)
        let session = HTTPStubURLProtocol.session { _ in (404, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: NavigationStack {
            AppDetailsScreen(app: app, screenshotClient: AppScreenshotClient(session: session), descriptionClient: nil)
        }.environmentObject(catalog)
            .environment(\.appTabIsActive, false).environment(\.scenePhase, .inactive)
            .defaultAppStorage(defaults))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(250))
        host.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(detailViews(in: host.view).compactMap { $0 as? UIScrollView }.first { $0.refreshControl != nil })
        for _ in 0..<12 {
            if findDetailElement("version.patchNotes.button", labelPrefix: "Show patch notes", in: host.view) != nil { break }
            let bottom = max(-scroll.adjustedContentInset.top,
                scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(CGPoint(x: 0, y: min(bottom, scroll.contentOffset.y + 150)), animated: false)
            try await Task.sleep(for: .milliseconds(100))
            host.view.layoutIfNeeded()
        }
        attachDetail(host.view, name: "version-card-before-opening-notes")
        let button = try detailElement("version.patchNotes.button", labelPrefix: "Show patch notes", in: host.view)
        XCTAssertEqual(button.accessibilityValue, "Collapsed")
        XCTAssertTrue(button.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(200))
        host.view.layoutIfNeeded()
        XCTAssertEqual(try detailElement("version.patchNotes.button", labelPrefix: "Hide patch notes", in: host.view).accessibilityValue, "Expanded")
        let heading = try XCTUnwrap(findDetailElement("version.patchNotes.heading", labelPrefix: "Version changes",
                                                    requireButton: false, in: host.view))
        XCTAssertTrue(heading.accessibilityTraits.contains(.header), "Markdown headings must be exposed as headings, without raw ## markers.")
        scroll.setContentOffset(CGPoint(x: 0, y: max(-scroll.adjustedContentInset.top,
            scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)), animated: false)
        try await Task.sleep(for: .milliseconds(100))
        attachDetail(host.view, name: "version-card-rendered-markdown")
    }

    @MainActor func testExpandingVersionHistoryKeepsTheWholePageScrollable() async throws {
        // ico-pc uses one project member with 25 releases. Its old nested
        // layout kept the four-release scroll bounds after expanding.
        try await assertExpandableProjectHistory(versionCount: 25)
    }

    @MainActor func testLongProjectHistoryCanExpandAndCollapseWithoutTrappingTheViewport() async throws {
        try await assertExpandableProjectHistory(versionCount: 80)
    }

    @MainActor private func assertExpandableProjectHistory(versionCount: Int) async throws {
        let suite = "ryp0-details-history-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let versions: [[String: Any]] = (0..<versionCount).map { index in
            ["version": "history-\(index)", "date": "2026-10-20", "size": 1_024,
             "releaseChannel": "release", "downloadURL": "https://example.com/history-\(index).ipa",
             "ipaBundleIdentifier": "org.example.details-history", "sourceAppName": "History Application",
             "sourceAssetName": String(repeating: "Universal-", count: index % 4 + 1) + "\(index).ipa"]
        }
        let data = try JSONSerialization.data(withJSONObject: ["name": "History Preview", "identifier": "details-history",
            "apps": [["name": "History Application", "bundleIdentifier": "org.example.details-history",
                      "developerName": "Independent Developer", "githubProjectCard": true,
                      "iconURL": "", "versions": versions]]])
        let catalog = CatalogStore(client: AppDetailsLayoutLoader(data: data), defaults: defaults)
        await catalog.refreshAndWait()
        let app = try XCTUnwrap(catalog.repository?.apps.first)
        let session = HTTPStubURLProtocol.session { _ in
            XCTFail("The history fixture must not request external artwork.")
            return (404, Data())
        }
        defer { HTTPStubURLProtocol.release(session) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: NavigationStack {
            AppDetailsScreen(app: app, screenshotClient: AppScreenshotClient(session: session), descriptionClient: nil)
        }
            .environmentObject(catalog)
            .environment(\.appTabIsActive, false)
            .environment(\.scenePhase, .inactive)
            .defaultAppStorage(defaults))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(detailViews(in: host.view).compactMap { $0 as? UIScrollView }
            .first { $0.refreshControl != nil })
        let refresh = try XCTUnwrap(scroll.refreshControl)
        scroll.setContentOffset(CGPoint(x: 0, y: max(-scroll.adjustedContentInset.top,
            scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)), animated: false)
        try await Task.sleep(for: .milliseconds(100))
        let viewAll = try detailElement("details.versions.viewAll", labelPrefix: "View All", in: host.view)
        let initialOffset = scroll.contentOffset.y
        let previewHeight = scroll.contentSize.height
        XCTAssertTrue(viewAll.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(500))
        host.view.layoutIfNeeded()
        XCTAssertEqual(scroll.contentOffset.y, initialOffset, accuracy: 2,
                       "View All must keep the current release in place while extending the page below it.")
        XCTAssertGreaterThan(scroll.contentSize.height, previewHeight * 2,
                             "View All must extend the native scroll bounds before the next scroll gesture.")
        attachDetail(host.view, name: "history-\(versionCount)-expanded")
        for _ in 0..<35 {
            let bottom = max(-scroll.adjustedContentInset.top,
                scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(CGPoint(x: 0, y: min(bottom, scroll.contentOffset.y + 600)), animated: false)
            try await Task.sleep(for: .milliseconds(20))
            host.view.layoutIfNeeded()
        }
        let showLess = try detailElement("details.versions.showLess", labelPrefix: "Show less", in: host.view)
        XCTAssertTrue(scroll.bounds.intersects(scroll.convert(window.convert(showLess.accessibilityFrame, from: nil), from: window)),
                      "The end of the expanded history must remain reachable.")
        attachDetail(host.view, name: "history-\(versionCount)-bottom")
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
        try await Task.sleep(for: .milliseconds(100))
        host.view.layoutIfNeeded()
        XCTAssertEqual(scroll.contentOffset.y, -scroll.adjustedContentInset.top, accuracy: 1,
                       "The expanded history must allow returning to the app summary.")
        XCTAssertTrue(scroll.isScrollEnabled)
        XCTAssertTrue(scroll.panGestureRecognizer.isEnabled)
        assertDetailWidth(scroll, refresh: refresh, host: host.view, name: "expanded-history")

        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height
            + scroll.adjustedContentInset.bottom), animated: false)
        try await Task.sleep(for: .milliseconds(100))
        let collapse = try detailElement("details.versions.showLess", labelPrefix: "Show less", in: host.view)
        XCTAssertTrue(collapse.accessibilityActivate())
        // Check the final bounds after the spring has settled, rather than
        // sampling the history while its removal is still being animated.
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(25))
            host.view.layoutIfNeeded()
            if scroll.contentSize.height <= previewHeight + 2 { break }
        }
        XCTAssertLessThanOrEqual(scroll.contentSize.height, previewHeight + 2,
                                 "Show less must restore the preview's scroll range.")
        XCTAssertLessThanOrEqual(scroll.contentOffset.y, max(-scroll.adjustedContentInset.top,
            scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom) + 1,
            "Collapsing at the end must not strand the viewport beyond the shortened page.")
        _ = try detailElement("details.versions.viewAll", labelPrefix: "View All", in: host.view)
        assertDetailWidth(scroll, refresh: refresh, host: host.view, name: "collapsed-history")
    }

    @MainActor func testVersionChannelsKeepTheDetailPageWithinItsVerticalViewport() async throws {
        let configurations: [(String, CGFloat, DynamicTypeSize, AppAppearance)] = [
            ("dark-normal", 393, .large, .dark),
            ("dark-accessible", 320, .accessibility3, .dark),
            ("classic-normal", 375, .large, .ios3),
            ("PS3-normal", 393, .large, .ps3)
        ]
        for (name, width, textSize, appearance) in configurations {
            let suite = "ryp0-details-width-\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
            defaults.set(AppAccent.purple.rawValue, forKey: "ryp0.native.accent")
            let channels = VersionChannel.allCases
            let versions: [[String: Any]] = channels.enumerated().map { index, channel in
                ["version": "2.1-\(channel.rawValue)-" + String(repeating: "long-build-identifier-", count: index + 1),
                 "date": "2026-10-\(String(format: "%02d", 20 - index))", "size": 1_024,
                 "releaseChannel": channel.rawValue,
                 "sourceAssetName": "PreviewApplication-\(channel.rawValue)-" + String(repeating: "unsigned-universal-", count: 8) + ".ipa",
                 "downloadURL": "https://example.com/details-layout-\(index).ipa"]
            }
            let data = try JSONSerialization.data(withJSONObject: ["name": "Layout Preview", "identifier": "details-layout",
                "apps": [["name": "Preview Application", "bundleIdentifier": "org.example.details-layout",
                          "developerName": "Independent Developer", "iconURL": "", "category": "Tools",
                          "localizedDescription": "A synthetic description used to verify that changing release filters never moves the entire page sideways.",
                          "versions": versions]]])
            let loader = AppDetailsLayoutLoader(data: data)
            let catalog = CatalogStore(client: loader, defaults: defaults)
            await catalog.refreshAndWait()
            XCTAssertTrue(catalog.activeSource.isManagedCatalog)
            let app = try XCTUnwrap(catalog.repository?.apps.first)
            let session = HTTPStubURLProtocol.session { request in
                XCTFail("The isolated detail layout fixture must not request external artwork: \(request.url?.host ?? "nil")")
                return (404, Data())
            }
            defer { HTTPStubURLProtocol.release(session) }
            let screenshots = AppScreenshotClient(session: session)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let previous = scene.windows.first(where: \.isKeyWindow)
            let host = UIHostingController(rootView: NavigationStack {
                AppDetailsScreen(app: app, screenshotClient: screenshots, descriptionClient: nil)
            }
                .environmentObject(catalog)
                .environment(\.appVisualTheme, appearance.visualTheme)
                .environment(\.dynamicTypeSize, textSize)
                .environment(\.appTabIsActive, false)
                .environment(\.scenePhase, .inactive)
                .preferredColorScheme(.dark)
                .defaultAppStorage(defaults))
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 852)
            window.overrideUserInterfaceStyle = .dark
            host.traitOverrides.preferredContentSizeCategory = textSize.isAccessibilitySize ? .accessibilityExtraLarge : .large
            host.view.frame = window.bounds
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(350))
            host.view.layoutIfNeeded()
            let owners = detailViews(in: host.view).compactMap { $0 as? UIScrollView }.filter { $0.refreshControl != nil }
            XCTAssertEqual(owners.count, 1, "Details must retain exactly one vertical native refresh owner.")
            let outer = try XCTUnwrap(owners.first)
            XCTAssertEqual(outer.bounds.width, width, accuracy: 1, "The narrow fixture must exercise its requested viewport.")
            let refresh = try XCTUnwrap(outer.refreshControl)
            // Resize the same live hierarchy. Recreating the screen would hide
            // a stale landscape measurement after returning to portrait.
            for size in [CGSize(width: 852, height: width), CGSize(width: width, height: 852)] {
                window.frame = CGRect(origin: .zero, size: size)
                host.view.frame = window.bounds
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(180))
                host.view.layoutIfNeeded()
                XCTAssertEqual(outer.bounds.width, size.width, accuracy: 1)
                assertDetailWidth(outer, refresh: refresh, host: host.view, name: "\(name)-resized-\(size.width)")
            }
            let install = try detailElement("details.installMenu", labelPrefix: "Install Preview Application", in: host.view)
            let frame = window.convert(install.accessibilityFrame, from: nil)
            XCTAssertFalse(frame.isEmpty)
            XCTAssertGreaterThanOrEqual(frame.minX, window.bounds.minX)
            XCTAssertLessThanOrEqual(frame.maxX, window.bounds.maxX,
                                     "Returning to portrait must keep the complete Install control on screen.")
            let horizontal = detailViews(in: outer).compactMap { $0 as? UIScrollView }.filter {
                $0 !== outer && $0.contentSize.width > $0.bounds.width + 1
                    && $0.contentSize.height <= $0.bounds.height + 1
            }
            XCTAssertEqual(horizontal.count, 1, "Only the channel chips may have overflowing horizontal content.")
            let chips = try XCTUnwrap(horizontal.first)
            XCTAssertGreaterThan(chips.contentSize.width, chips.bounds.width + 1)
            let chipsFrame = chips.convert(chips.bounds, to: outer)
            let top = min(max(-outer.adjustedContentInset.top, chipsFrame.minY - outer.adjustedContentInset.top - 16),
                          max(-outer.adjustedContentInset.top, outer.contentSize.height - outer.bounds.height + outer.adjustedContentInset.bottom))
            outer.setContentOffset(CGPoint(x: 0, y: top), animated: false)
            try await Task.sleep(for: .milliseconds(100))
            host.view.layoutIfNeeded()
            assertDetailWidth(outer, refresh: refresh, host: host.view, name: "\(name)-before")
            attachDetail(host.view, name: "\(name)-before")
            for channel: VersionChannel? in [.release, .other, .beta, .actions, nil] {
                let button = try detailChannel(channel, in: host.view)
                let frame = chips.convert(window.convert(button.accessibilityFrame, from: nil), from: window)
                let x = min(max(0, frame.midX - chips.bounds.width / 2), max(0, chips.contentSize.width - chips.bounds.width))
                chips.setContentOffset(CGPoint(x: x, y: chips.contentOffset.y), animated: false)
                XCTAssertEqual(outer.contentOffset.x, 0, accuracy: 1,
                               "Scrolling the chips must not pan their enclosing vertical page.")
                XCTAssertTrue(button.accessibilityActivate(), "The native channel button must support its public accessibility action.")
                try await Task.sleep(for: .milliseconds(150))
                host.view.layoutIfNeeded()
                let selected = try detailChannel(channel, in: host.view)
                XCTAssertTrue(selected.accessibilityTraits.contains(.selected),
                              "The test must activate the actual \(channel?.title ?? "All") filter before checking its layout.")
                assertDetailWidth(outer, refresh: refresh, host: host.view, name: "\(name)-\(channel?.rawValue ?? "all")")
            }
            XCTAssertGreaterThan(chips.contentSize.width, chips.bounds.width + 1,
                                 "Pinning the page must not disable its independent horizontal chip scroller.")
            XCTAssertTrue(refresh.isEnabled)
            XCTAssertFalse(refresh.isRefreshing)
            XCTAssertEqual(refresh.transform, .identity)
            attachDetail(host.view, name: "\(name)-after")
        }
    }

    // MARK: - Fixtures and helpers

    @MainActor private func assertDetailWidth(_ outer: UIScrollView, refresh: UIRefreshControl,
        host: UIView, name: String, file: StaticString = #filePath, line: UInt = #line) {
        let owners = detailViews(in: host).compactMap { $0 as? UIScrollView }.filter { $0.refreshControl != nil }
        XCTAssertEqual(owners.count, 1, file: file, line: line)
        XCTAssertTrue(owners.first === outer, file: file, line: line)
        XCTAssertTrue(outer.refreshControl === refresh, file: file, line: line)
        XCTAssertLessThanOrEqual(outer.contentSize.width, outer.bounds.width + 1,
                                 "Changing a release channel must not widen the entire page.", file: file, line: line)
        XCTAssertEqual(outer.contentOffset.x, 0, accuracy: 1,
                       "The vertical page must never be left panned horizontally.", file: file, line: line)
        let attachment = XCTAttachment(string: "\(name): bounds=\(outer.bounds), content=\(outer.contentSize), offset=\(outer.contentOffset), inset=\(outer.adjustedContentInset)")
        attachment.name = "Detail channel viewport - \(name)"; attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func detailViews(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { detailViews(in: $0) }
    }

    @MainActor private func detailChannel(_ channel: VersionChannel?, in view: UIView) throws -> NSObject {
        let identifier = "details.version-channel.\(channel?.rawValue ?? "all")"
        let label = "\(channel?.title ?? "All"),"
        return try detailElement(identifier, labelPrefix: label, in: view)
    }

    @MainActor private func detailElement(_ identifier: String, labelPrefix: String? = nil, in view: UIView) throws -> NSObject {
        try XCTUnwrap(findDetailElement(identifier, labelPrefix: labelPrefix, in: view),
                      "The actual details screen must expose \(identifier).")
    }

    @MainActor private func findDetailElement(_ identifier: String, labelPrefix: String? = nil,
                                            requireButton: Bool = true, in view: UIView) -> NSObject? {
        var pending: [NSObject] = [view]
        var visited = Set<ObjectIdentifier>()
        while let node = pending.popLast(), visited.count < 5_000 {
            guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
            if (node as? UIAccessibilityIdentification)?.accessibilityIdentifier == identifier
                || (labelPrefix.map { (!requireButton || node.accessibilityTraits.contains(.button)) && node.accessibilityLabel?.hasPrefix($0) == true } == true) {
                return node
            }
            if let childView = node as? UIView { pending.append(contentsOf: childView.subviews) }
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

    @MainActor private func attachDetail(_ view: UIView, name: String) {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in
            XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Detail channel layout - \(name)"; attachment.lifetime = .keepAlways
        add(attachment)
        if let png = image.pngData() {
            try? png.write(to: URL(fileURLWithPath: "/tmp/ryp0-details-channel-\(name).png"))
        }
    }
}

// MARK: - App Details Layout Loader

private actor AppDetailsLayoutLoader: CatalogLoading {
    let data: Data
    init(data: Data) { self.data = data }
    private func snapshot() throws -> CatalogSnapshot {
        CatalogSnapshot(repository: try JSONDecoder().decode(Repository.self, from: data), data: data)
    }
    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? { try? snapshot() }
    func fetchSnapshot(for source: RepositorySource) throws -> CatalogSnapshot { try snapshot() }
    func fetchCatalog(for source: RepositorySource) throws -> Repository { try snapshot().repository }
    func storeCommittedCatalog(_ data: Data, for source: RepositorySource) {}
    func clearCache() {}
    func importLocalCatalog(_ data: Data) throws -> LocalCatalogImport { throw RepositoryError.invalidCatalog }
    func localCatalogData(for source: RepositorySource) throws -> Data { throw RepositoryError.invalidCatalog }
    func removeLocalCatalog(for source: RepositorySource) {}
}
