import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Scrolling Performance Tests

final class ScrollingPerformanceTests: XCTestCase {

    // MARK: - Test state

    private let iconURL = "https://example.com/scroll-icon.png"

    // MARK: - Fixtures and helpers

    private func workspace() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ryp0-scroll-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @MainActor private func iconData(_ color: UIColor = .systemTeal) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 1024)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        }
    }

    private func seed(_ data: Data, directory: URL, url: String) throws {
        let key = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        try data.write(to: directory.appendingPathComponent("\(key).png"))
    }

    // MARK: - Test cases

    @MainActor func testUpdatesMenuDoesNotPrepareVersionHistoryUntilItsMenuOpens() async throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("Native menu activation requires iOS 17.4.") }
        var preparations = 0
        let content = InstalledUpdateMenuContent {
            let _ = { preparations += 1 }()
            Button("Other Versions") {}
        }
        XCTAssertEqual(preparations, 0)
        let host = UIHostingController(rootView: AnyView(Menu { content } label: { Text("Update") }))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(preparations, 0, "An unopened Updates menu must not parse and sort its app's version history.")
        func descendants(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        let trigger = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIButton }.first { $0.menu != nil })
        let interaction = try XCTUnwrap(trigger.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
        defer { interaction.dismissMenu() }
        trigger.performPrimaryAction()
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(preparations, 0, "The original menu items must still build when requested.")
        XCTAssertTrue(trigger.isHeld)
        func actions(_ menu: UIMenu) -> [UIAction] {
            menu.children.flatMap { element -> [UIAction] in
                if let action = element as? UIAction { return [action] }
                if let child = element as? UIMenu { return actions(child) }
                return []
            }
        }
        XCTAssertTrue(actions(try XCTUnwrap(trigger.menu)).contains { $0.title == "Other Versions" })
    }

    func testConcurrentIconLoadsPrepareOneBackgroundImageAndPalette() async throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = await iconData()
        let request = expectation(description: "One network request for recycled rows")
        request.assertForOverFulfill = true
        let session = HTTPStubURLProtocol.session { _ in request.fulfill(); return (200, data) }
        defer { HTTPStubURLProtocol.release(session) }
        let spy = IconPreparationSpy()
        let cache = IconImageCache(directory: directory, session: session, prepareTheme: spy.prepare)
        let url = iconURL
        let results = await withTaskGroup(of: CachedAppIcon?.self, returning: [CachedAppIcon].self) { group in
            for _ in 0..<16 { group.addTask { await cache.refreshedIcon(for: url) } }
            var icons: [CachedAppIcon] = []
            for await icon in group { if let icon { icons.append(icon) } }
            return icons
        }
        await fulfillment(of: [request], timeout: 2)
        let first = try XCTUnwrap(results.first)
        XCTAssertEqual(results.count, 16)
        XCTAssertTrue(results.allSatisfy { $0 === first })
        XCTAssertNotNil(first.theme)
        XCTAssertLessThanOrEqual(first.image.cgImage!.width, 256)
        XCTAssertEqual(spy.count, 1)
        XCTAssertFalse(spy.preparedOnMainThread)
        XCTAssertTrue(cache.memoryIcon(for: iconURL) === first)
        let refreshed = await cache.refreshedIcon(for: iconURL)
        XCTAssertTrue(refreshed === first)
        XCTAssertEqual(spy.count, 1, "A fresh daily check must not decode or analyze the icon again")
    }

    func testDiskIconsAreDecodedBeforeDisplayAndMonochromePaletteIsCached() async throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        try seed(await iconData(.black), directory: directory, url: iconURL)
        let spy = IconPreparationSpy()
        let cache = IconImageCache(directory: directory, prepareTheme: spy.prepare)
        let loaded = await cache.cachedIcon(for: iconURL)
        let first = try XCTUnwrap(loaded)
        XCTAssertLessThanOrEqual(first.image.cgImage!.width, 256)
        XCTAssertNil(first.theme)
        for _ in 0..<100 { XCTAssertTrue(cache.memoryIcon(for: iconURL) === first) }
        let second = await cache.cachedIcon(for: iconURL)
        XCTAssertTrue(second === first)
        XCTAssertEqual(spy.count, 1, "A missing palette is still a cached result")
        XCTAssertFalse(spy.preparedOnMainThread)
    }

    func testCacheClearRemovesPreparedArtworkPaletteAndFreshness() async throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = await iconData()
        let requests = expectation(description: "Download again after clearing cache")
        requests.expectedFulfillmentCount = 2
        requests.assertForOverFulfill = true
        let session = HTTPStubURLProtocol.session { _ in requests.fulfill(); return (200, data) }
        defer { HTTPStubURLProtocol.release(session) }
        let spy = IconPreparationSpy()
        let cache = IconImageCache(directory: directory, session: session, prepareTheme: spy.prepare)
        let loaded = await cache.refreshedIcon(for: iconURL)
        let first = try XCTUnwrap(loaded)
        try await cache.clearCache()
        XCTAssertNil(cache.memoryIcon(for: iconURL))
        let saved = await cache.cachedIcon(for: iconURL)
        XCTAssertNil(saved)
        let refreshed = await cache.refreshedIcon(for: iconURL)
        XCTAssertNotNil(refreshed)
        XCTAssertFalse(refreshed === first)
        XCTAssertEqual(spy.count, 2)
        await fulfillment(of: [requests], timeout: 2)
    }

    func testDifferentIconURLsNeverReuseThePreviousPalette() async throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let otherURL = "https://example.com/changed-icon.png"
        try seed(await iconData(.red), directory: directory, url: iconURL)
        try seed(await iconData(.blue), directory: directory, url: otherURL)
        let cache = IconImageCache(directory: directory)
        let red = await cache.cachedIcon(for: iconURL)
        let blue = await cache.cachedIcon(for: otherURL)
        XCTAssertNotNil(red?.theme)
        XCTAssertNotNil(blue?.theme)
        XCTAssertNotEqual(red?.theme, blue?.theme)
        XCTAssertTrue(cache.memoryIcon(for: iconURL) === red)
        XCTAssertTrue(cache.memoryIcon(for: otherURL) === blue)
        for invalid in ["", "file:///private/icon.png", "https://user:secret@example.com/icon.png"] {
            XCTAssertNil(cache.memoryIcon(for: invalid))
        }
    }

    @MainActor func testRecycledIconViewDoesNotResetOrPublishTheSameArtworkTwice() async throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = iconData()
        let session = HTTPStubURLProtocol.session { _ in (200, data) }
        defer { HTTPStubURLProtocol.release(session) }
        let cache = IconImageCache(directory: directory, session: session)
        _ = await cache.refreshedIcon(for: iconURL)
        let appeared = expectation(description: "Warm icon displayed")
        var images = 0
        var placeholders = 0
        let host = UIHostingController(rootView: AppIconView(url: iconURL, onIconLoaded: { icon in
            if icon != nil { images += 1; if images == 1 { appeared.fulfill() } }
            else { placeholders += 1 }
        }, cache: cache))
        host.view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let window = UIWindow(frame: host.view.frame)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        await fulfillment(of: [appeared], timeout: 2)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(images, 1)
        XCTAssertEqual(placeholders, 0, "Scrolling back to a warm row must not flash a placeholder")
    }

    @MainActor func testWarmScrollingPaletteWorkIsReusedInsteadOfRecomputed() async throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        try seed(iconData(), directory: directory, url: iconURL)
        let spy = IconPreparationSpy()
        let cache = IconImageCache(directory: directory, prepareTheme: spy.prepare)
        let saved = await cache.cachedIcon(for: iconURL)
        let icon = try XCTUnwrap(saved)
        let repetitions = 300
        var recomputed = 0
        let before = CACurrentMediaTime()
        for _ in 0..<repetitions {
            if AppCardTheme.fromIcon(icon.image) != nil { recomputed += 1 }
        }
        let repeatedTime = CACurrentMediaTime() - before
        var reused = 0
        let after = CACurrentMediaTime()
        for _ in 0..<repetitions {
            if cache.memoryIcon(for: iconURL)?.theme != nil { reused += 1 }
        }
        let cachedTime = CACurrentMediaTime() - after
        XCTAssertEqual(recomputed, repetitions)
        XCTAssertEqual(reused, repetitions)
        XCTAssertEqual(spy.count, 1)
        XCTAssertLessThan(cachedTime, repeatedTime)
        let result = "300 warm icon/palette reads: \(cachedTime * 1000) ms; repeated palette extraction: \(repeatedTime * 1000) ms. Component CPU benchmark, not device scroll FPS."
        let attachment = XCTAttachment(string: result)
        attachment.name = "Warm scrolling preparation cost"
        attachment.lifetime = .keepAlways
        add(attachment)
        print(result)
    }

    @MainActor func testPreparedAppCardsKeepTheirExistingSizeAndPaletteWhileRecycling() async throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        try seed(iconData(), directory: directory, url: iconURL)
        let spy = IconPreparationSpy()
        let cache = IconImageCache(directory: directory, prepareTheme: spy.prepare)
        let loaded = await cache.cachedIcon(for: iconURL)
        let prepared = try XCTUnwrap(loaded)
        let json = try JSONSerialization.data(withJSONObject: [
            "name": "AltStore", "bundleIdentifier": "com.example.app", "developerName": "Example",
            "iconURL": iconURL, "category": "Sideloading", "versions": [
                ["version": "2.3.1", "date": "2026-10-09", "size": 100,
                 "downloadURL": "https://example.com/app.ipa"]
            ]
        ])
        let app = try JSONDecoder().decode(RepositoryApp.self, from: json)
        for scheme: ColorScheme in [.light, .dark] {
            for width: CGFloat in [320, 353, 393] {
                let host = UIHostingController(rootView: CatalogAppCard(app: app, index: 0, onOpen: {}, iconCache: cache)
                    .environmentObject(CatalogStore()).testAdminEnvironment()
                    .environment(\.colorScheme, scheme))
                let size = host.sizeThatFits(in: CGSize(width: width, height: 1000))
                XCTAssertEqual(size.width, width, accuracy: 0.5)
                XCTAssertEqual(size.height, 100, accuracy: 0.5)
                XCTAssertTrue(cache.memoryIcon(for: iconURL) === prepared)
            }
        }
        XCTAssertEqual(spy.count, 1)
    }

    func testLatestVersionKeepsFirstTieWithoutSortingOrChangingHistoryOrder() throws {
        let json = Data(#"{"name":"Test","bundleIdentifier":"test","developerName":"Test","iconURL":"","versions":[{"version":"old","date":"2026-10-01","downloadURL":"https://example.com/old.ipa","size":1},{"version":"first","date":"2026-10-09","downloadURL":"https://example.com/first.ipa","size":1},{"version":"tie","date":"2026-10-09","downloadURL":"https://example.com/tie.ipa","size":1}]}"#.utf8)
        let app = try JSONDecoder().decode(RepositoryApp.self, from: json)
        XCTAssertEqual(app.latestVersion?.version, "first")
        XCTAssertEqual(app.versions.map(\.version), ["old", "first", "tie"])
    }

    func testBuiltAppAllowsHigherProMotionFrameRates() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CADisableMinimumFrameDurationOnPhone") as? Bool, true)
    }
}

// MARK: - Icon Preparation Spy

private final class IconPreparationSpy: @unchecked Sendable {
    private let lock = NSLock()
    private var preparations = 0
    private var usedMainThread = false
    var count: Int { lock.lock(); defer { lock.unlock() }; return preparations }
    var preparedOnMainThread: Bool { lock.lock(); defer { lock.unlock() }; return usedMainThread }

    // MARK: - Fixtures and helpers

    @Sendable func prepare(_ image: UIImage) -> AppCardTheme? {
        lock.lock()
        preparations += 1
        usedMainThread = usedMainThread || Thread.isMainThread
        lock.unlock()
        return AppCardTheme.fromIcon(image)
    }
}
