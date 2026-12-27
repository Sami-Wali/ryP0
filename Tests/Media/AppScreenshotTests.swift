import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - App Screenshot Tests

final class AppScreenshotTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func app(_ fields: [String: Any] = [:]) throws -> RepositoryApp {
        var object: [String: Any] = ["name": "Example", "bundleIdentifier": "example.app", "developerName": "Developer",
                                     "iconURL": "https://example.com/icon.png", "versions": []]
        object.merge(fields) { _, new in new }
        return try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func workspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - Test cases

    func testRyP0ProjectIsDiscoverableWithoutTreatingInfrastructureAsApps() throws {
        let source = try app(["name": "ryP0", "bundleIdentifier": "com.ry0.ryP0",
                              "githubURL": "https://github.com/Sami-Wali/ryP0"])
        XCTAssertEqual(GitHubReleaseClient.projectURL(for: source)?.absoluteString,
                       "https://github.com/Sami-Wali/ryP0")
        for repository in ["ryP0-repository", "ryP0-source"] {
            let infrastructure = try app(["githubURL": "https://github.com/Sami-Wali/\(repository)"])
            XCTAssertNil(GitHubReleaseClient.projectURL(for: infrastructure))
        }
    }

    func testRyP0ScreenshotsAreDiscoveredFromItsReadmeTable() async throws {
        let source = try app(["name": "ryP0", "bundleIdentifier": "com.ry0.ryP0",
                              "githubURL": "https://github.com/Sami-Wali/ryP0"])
        let screenshots = (1...6).map { index in
            "<td><a href='assets/screenshots/\(index).PNG'><img src='assets/screenshots/\(index).PNG' alt='ryP0 Screenshot \(index)'></a></td>"
        }.joined()
        let html = """
        <div id="readme" data-path="README.md">
        <img src="assets/icons/ryP0-iOS.png" alt="ryP0">
        <div class="markdown-heading"><h2>Screenshots</h2></div>
        <table><tr>\(screenshots)</tr></table>
        <div class="markdown-heading"><h2>Themes</h2></div>
        <table><tr><td><img src="assets/themes/Light.PNG" alt="ryP0 Light Theme"></td></tr></table>
        </div>
        """
        var requests = 0
        let session = HTTPStubURLProtocol.session { request in
            requests += 1
            XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/Sami-Wali/ryP0/readme")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, Data(html.utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let images = await client.screenshots(for: source, isPad: false)
        XCTAssertEqual(requests, 1, "The public ryP0 app must not be excluded from README screenshot discovery")
        XCTAssertEqual(images.map(\.imageURL), (1...6).map {
            "https://raw.githubusercontent.com/Sami-Wali/ryP0/HEAD/assets/screenshots/\($0).PNG"
        })
    }

    func testSourceScreenshotsSupportMixedObjectsDeviceListsAndLegacyURLs() throws {
        let mixed = try app(["screenshots": ["https://example.com/1.png", ["imageURL": "https://example.com/2.png", "width": 1200, "height": 700],
                                            "https://example.com/1.png", NSNull(), 42, ["imageURL": "http://example.com/bad.png"]]])
        XCTAssertEqual(mixed.sourceScreenshots(isPad: false).map(\.imageURL), ["https://example.com/1.png", "https://example.com/2.png"])
        XCTAssertEqual(mixed.sourceScreenshots(isPad: false).last?.width, 1200)
        let devices = try app(["screenshots": ["iphone": ["https://example.com/phone.png"],
                                               "ipad": [["imageURL": "https://example.com/pad.png", "width": 1000, "height": 1400]]]])
        XCTAssertEqual(devices.sourceScreenshots(isPad: false).first?.imageURL, "https://example.com/phone.png")
        XCTAssertEqual(devices.sourceScreenshots(isPad: true).first?.imageURL, "https://example.com/pad.png")
        let legacy = try app(["screenshots": 100, "screenshotURLs": ["https://example.com/legacy.png"]])
        XCTAssertEqual(legacy.sourceScreenshots(isPad: false).first?.imageURL, "https://example.com/legacy.png")
        XCTAssertTrue(try app().sourceScreenshots(isPad: false).isEmpty)
    }

    func testOptionalBadScreenshotsDoNotBreakCatalogAndMissingDeviceFallsBack() throws {
        for value: Any in [false, "broken", ["unknown": []], [NSNull(), false, ["imageURL": 20]]] {
            XCTAssertTrue(try app(["screenshots": value]).sourceScreenshots(isPad: false).isEmpty)
        }
        let ipadOnly = try app(["screenshots": ["ipad": ["https://example.com/pad.png"]]])
        XCTAssertEqual(ipadOnly.sourceScreenshots(isPad: false), ipadOnly.sourceScreenshots(isPad: true))
        let capped = try app(["screenshots": (0..<50).map { "https://example.com/\($0).png" }])
        XCTAssertEqual(capped.sourceScreenshots(isPad: false).count, 20)
    }

    func testArtworkURLValidationAndGitHubRawConversion() throws {
        for text in ["file:///etc/passwd", "http://example.com/a.png", "https://token@example.com/a.png", "javascript:alert(1)"] {
            XCTAssertNil(AppScreenshot(imageURL: text))
        }
        let image = try XCTUnwrap(AppScreenshot(imageURL: "https://github.com/owner/app/blob/main/docs/screen%201.png?raw=true",
                                               width: -2, height: 0))
        XCTAssertEqual(image.imageURL, "https://raw.githubusercontent.com/owner/app/main/docs/screen%201.png")
        XCTAssertNil(image.width); XCTAssertNil(image.height)
    }

    func testGitHubRenderedReadmeFindsScreenshotsButNotBadgesIconsOrOtherAssets() {
        let html = """
        <div id="readme" data-path="docs/README.md">
        <img src="../logo.png" alt="Logo">
        <img src="../screenshots/home.png" alt="App screenshot">
        <h2>Screenshots</h2><h3>iPhone</h3>
        <img src="images/settings.png"><img src="../logo.png"><img src="https://img.shields.io/badge/test">
        <img src="https://github.com/owner/app/blob/main/screen.png">
        <img src="https://example.com/shot.png?a=1&amp;b=2">
        <img src="javascript:alert(1)"><img src="https://example.com/preview.svg">
        <!-- <img src="https://example.com/fake-screenshot.png"> -->
        <h2>Development</h2><img src="diagram.png">
        <img src="../screenshots/home.png" alt="Screenshot">
        </div>
        """
        let images = GitHubScreenshotParser.images(in: html, project: URL(string: "https://github.com/owner/app")!)
        XCTAssertEqual(images.map(\.imageURL), ["https://raw.githubusercontent.com/owner/app/HEAD/screenshots/home.png",
                                               "https://raw.githubusercontent.com/owner/app/HEAD/docs/images/settings.png",
                                               "https://raw.githubusercontent.com/owner/app/main/screen.png",
                                               "https://example.com/shot.png?a=1&b=2"])
    }

    func testSourceImagesTakePriorityWithoutAnyGitHubRequest() async throws {
        let session = HTTPStubURLProtocol.session { _ in XCTFail("Declared screenshots should not query GitHub"); return (500, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let source = try app(["githubURL": "https://github.com/owner/app", "screenshots": ["https://example.com/source.png"]])
        let images = await client.screenshots(for: source, isPad: false)
        XCTAssertEqual(images.map(\.imageURL), ["https://example.com/source.png"])
    }

    func testGitHubScreenshotDiscoveryFallsBackToPublicReadmeWhenAPIIsUnavailable() async throws {
        for status in [403, 429, 503] {
            let root = try workspace()
            var urls: [String] = []
            let session = HTTPStubURLProtocol.session { request in
                let url = try XCTUnwrap(request.url)
                urls.append(url.absoluteString)
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                if url.host == "api.github.com" { return (status, Data()) }
                XCTAssertEqual(url.absoluteString, "https://github.com/Sami-Wali/ryP0")
                let images = (1...6).map {
                    "<img src='/Sami-Wali/ryP0/raw/main/assets/screenshots/\($0).PNG' alt='ryP0 Screenshot \($0)'>"
                }.joined()
                return (200, Data("""
                <html><img src='https://example.com/not-readme.png' alt='Screenshot'>
                <article class='markdown-body entry-content container-lg'>
                <img src='/Sami-Wali/ryP0/raw/main/assets/icons/ryP0-iOS.png' alt='ryP0'>
                <h2>Screenshots</h2><table><tr><td>\(images)</td></tr></table>
                <h2>Themes</h2><img src='/Sami-Wali/ryP0/raw/main/assets/themes/Light.PNG' alt='Light Theme'>
                </article></html>
                """.utf8))
            }
            defer { HTTPStubURLProtocol.release(session) }
            let source = try app(["githubURL": "https://github.com/Sami-Wali/ryP0"])
            let client = AppScreenshotClient(session: session, directory: root)
            let images = await client.screenshots(for: source, isPad: false)
            XCTAssertEqual(images.map(\.imageURL), (1...6).map {
                "https://raw.githubusercontent.com/Sami-Wali/ryP0/main/assets/screenshots/\($0).PNG"
            })
            let again = await client.screenshots(for: source, isPad: false)
            XCTAssertEqual(again, images)
            XCTAssertEqual(urls.count, 2, "Use one public-page fallback, then reuse its saved screenshots")
            let offline = HTTPStubURLProtocol.session { _ in throw URLError(.notConnectedToInternet) }
            defer { HTTPStubURLProtocol.release(offline) }
            let saved = await AppScreenshotClient(session: offline, directory: root).screenshots(for: source, isPad: false)
            XCTAssertEqual(saved, images)
        }
    }

    func testGitHubRawScreenshotLinksUseTheImageHostWithoutAWebPageRedirect() throws {
        let image = try XCTUnwrap(AppScreenshot(imageURL: "https://github.com/Sami-Wali/ryP0/raw/main/assets/screenshots/1.PNG"))
        XCTAssertEqual(image.imageURL, "https://raw.githubusercontent.com/Sami-Wali/ryP0/main/assets/screenshots/1.PNG")
    }

    func testScreenshotAPILimitDoesNotBlockPublicDiscoveryForAnotherProject() async throws {
        var apiReads = 0
        var publicReads = 0
        let session = HTTPStubURLProtocol.session { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            if request.url?.host == "api.github.com" { apiReads += 1; return (403, Data()) }
            publicReads += 1
            return (200, Data("<article class='markdown-body'><h2>Screenshots</h2><img src='screenshots/home.png'></article>".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        for name in ["first", "second"] {
            let source = try app(["githubURL": "https://github.com/owner/\(name)"])
            let images = await client.screenshots(for: source, isPad: false)
            XCTAssertEqual(images.first?.imageURL, "https://raw.githubusercontent.com/owner/\(name)/HEAD/screenshots/home.png")
        }
        XCTAssertEqual(apiReads, 1, "Do not repeatedly call an API that has already returned a rate limit")
        XCTAssertEqual(publicReads, 2, "An API limit must not hide another project's public screenshots")
    }

    func testScreenshotRefreshRetriesAFailedPublicFallbackWithoutWaitingForItsCooldown() async throws {
        var apiReads = 0
        var publicReads = 0
        var available = false
        let session = HTTPStubURLProtocol.session { request in
            if request.url?.host == "api.github.com" { apiReads += 1; return (403, Data()) }
            publicReads += 1
            return available
                ? (200, Data("<article class='markdown-body'><img src='screenshots/recovered.png' alt='Screenshot'></article>".utf8))
                : (503, Data())
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let source = try app(["githubURL": "https://github.com/owner/app"])
        let failed = await client.screenshots(for: source, isPad: false)
        let again = await client.screenshots(for: source, isPad: false)
        XCTAssertTrue(failed.isEmpty); XCTAssertTrue(again.isEmpty)
        XCTAssertEqual(publicReads, 1, "Repeated appearances should not hammer an unavailable host")
        available = true
        let recovered = await client.screenshots(for: source, isPad: false, force: true)
        XCTAssertEqual(recovered.first?.imageURL, "https://raw.githubusercontent.com/owner/app/HEAD/screenshots/recovered.png")
        XCTAssertEqual(apiReads, 1); XCTAssertEqual(publicReads, 2)
    }

    func testEmptyScreenshotResultsExpireSoonerThanSuccessfulArtworkAndCanBeRefreshed() async throws {
        let root = try workspace()
        var available = false
        var reads = 0
        let session = HTTPStubURLProtocol.session { _ in
            reads += 1
            return (200, Data((available ? "<img src='screenshots/new.png' alt='Screenshot'>" : "<h2>About</h2>").utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let source = try app(["githubURL": "https://github.com/owner/app"])
        let client = AppScreenshotClient(session: session, directory: root)
        let empty = await client.screenshots(for: source, isPad: false)
        XCTAssertTrue(empty.isEmpty)
        available = true
        for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            var listing = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            listing["checkedAt"] = Date().addingTimeInterval(-6 * 60).timeIntervalSinceReferenceDate
            try JSONSerialization.data(withJSONObject: listing).write(to: file, options: .atomic)
        }
        let renewed = await AppScreenshotClient(session: session, directory: root).screenshots(for: source, isPad: false)
        XCTAssertEqual(renewed.count, 1); XCTAssertEqual(reads, 2)
        let forced = await client.screenshots(for: source, isPad: false, force: true)
        XCTAssertEqual(forced, renewed); XCTAssertEqual(reads, 3)
    }

    func testGitHubDiscoveryCachesListingsAcrossLaunchesAndFallsBackOffline() async throws {
        let root = try workspace()
        let source = try app(["githubURL": "https://github.com/owner/app"])
        var reads = 0
        let session = HTTPStubURLProtocol.session { request in
            reads += 1
            XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/owner/app/readme")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github.html+json")
            return (200, Data("<img src='screenshots/1.png' alt='Screenshot'>".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let first = AppScreenshotClient(session: session, directory: root)
        let images = await first.screenshots(for: source, isPad: false)
        XCTAssertEqual(images.count, 1)
        let again = await first.screenshots(for: source, isPad: false)
        XCTAssertEqual(again, images); XCTAssertEqual(reads, 1)
        let offline = HTTPStubURLProtocol.session { _ in throw URLError(.notConnectedToInternet) }
        defer { HTTPStubURLProtocol.release(offline) }
        let second = AppScreenshotClient(session: offline, directory: root)
        let cached = await second.screenshots(for: source, isPad: false)
        XCTAssertEqual(cached, images)
        for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            json["checkedAt"] = 0
            try JSONSerialization.data(withJSONObject: json).write(to: file, options: .atomic)
        }
        let stale = await AppScreenshotClient(session: offline, directory: root).screenshots(for: source, isPad: false)
        XCTAssertEqual(stale, images)
    }

    func testMissingReadmeAndGitHubRateLimitsDoNotSpamRequests() async throws {
        for status in [404, 403, 429] {
            var reads = 0
            let session = HTTPStubURLProtocol.session { _ in reads += 1; return (status, Data()) }
            defer { HTTPStubURLProtocol.release(session) }
            let client = AppScreenshotClient(session: session, directory: try workspace())
            let source = try app(["githubURL": "https://github.com/owner/app"])
            let images = await client.screenshots(for: source, isPad: false)
            let again = await client.screenshots(for: source, isPad: false)
            XCTAssertTrue(images.isEmpty); XCTAssertTrue(again.isEmpty)
            XCTAssertEqual(reads, status == 404 ? 1 : 2, "Try the public README once after an API limit, then back off")
        }
    }

    @MainActor func testImageLoadingDownsamplesCachesOfflineAndClearsOnlyArtwork() async throws {
        let root = try workspace()
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 1800, height: 3000), format: format).pngData { _ in
            UIColor.systemBlue.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 1800, height: 3000))
        }
        var reads = 0
        let session = HTTPStubURLProtocol.session { request in
            reads += 1; XCTAssertNil(request.value(forHTTPHeaderField: "Authorization")); return (200, data)
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: root.appendingPathComponent("artwork"))
        let screenshot = try XCTUnwrap(AppScreenshot(imageURL: "https://example.com/screenshot.png"))
        let loaded = await client.image(for: screenshot)
        let image = try XCTUnwrap(loaded)
        XCTAssertEqual(image.image.size.height, 1600, accuracy: 1)
        let again = await client.image(for: screenshot)
        XCTAssertTrue(image === again); XCTAssertEqual(reads, 1)
        let offline = HTTPStubURLProtocol.session { _ in throw URLError(.notConnectedToInternet) }
        defer { HTTPStubURLProtocol.release(offline) }
        let saved = await AppScreenshotClient(session: offline, directory: root.appendingPathComponent("artwork")).image(for: screenshot)
        XCTAssertNotNil(saved)
        let ipa = root.appendingPathComponent("keep.ipa")
        try Data("ipa".utf8).write(to: ipa)
        try await client.clearCache()
        XCTAssertTrue(FileManager.default.fileExists(atPath: ipa.path))
        let cleared = await AppScreenshotClient(session: offline, directory: root.appendingPathComponent("artwork")).image(for: screenshot)
        XCTAssertNil(cleared)
    }

    @MainActor func testGitHubOnlyGalleryStartsDiscoveryBeforeAnyImagesExist() async throws {
        var readmeRequests = 0
        var imageRequests = 0
        let image = UIGraphicsImageRenderer(size: CGSize(width: 393, height: 852)).pngData { _ in
            UIColor.systemTeal.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 393, height: 852))
        }
        let session = HTTPStubURLProtocol.session { request in
            if request.url?.host == "api.github.com" {
                readmeRequests += 1
                return (200, Data("<img src='screenshots/first.png' alt='App screenshot'>".utf8))
            }
            imageRequests += 1
            return (200, image)
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let source = try app(["githubURL": "https://github.com/owner/app", "iconURL": ""])
        let host = UIHostingController(rootView: NavigationStack { AppDetailsScreen(app: source, screenshotClient: client, descriptionClient: nil) }
            .environmentObject(CatalogStore()).testAdminEnvironment())
        try await captureScreenshot(host, name: "github-only", scheme: .dark)
        XCTAssertEqual(readmeRequests, 1, "Discovery must run even though the gallery initially has no content")
        XCTAssertEqual(imageRequests, 1, "GitHub screenshots must be displayed inside details without a JSON screenshot list")
    }

    @MainActor func testDetailsDisplaysPublicScreenshotFallbackAfterGitHubAPI403() async throws {
        var apiRequests = 0
        var publicRequests = 0
        var imageRequests = 0
        let image = UIGraphicsImageRenderer(size: CGSize(width: 393, height: 852)).pngData { _ in
            UIColor.systemTeal.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 393, height: 852))
        }
        let session = HTTPStubURLProtocol.session { request in
            switch request.url?.host {
            case "api.github.com":
                apiRequests += 1
                return (403, Data())
            case "github.com":
                publicRequests += 1
                return (200, Data("<article class='markdown-body'><h2>Screenshots</h2><img src='/Sami-Wali/ryP0/raw/main/assets/screenshots/1.PNG'></article>".utf8))
            default:
                imageRequests += 1
                XCTAssertEqual(request.url?.absoluteString, "https://raw.githubusercontent.com/Sami-Wali/ryP0/main/assets/screenshots/1.PNG")
                return (200, image)
            }
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let source = try app(["name": "ryP0", "githubURL": "https://github.com/Sami-Wali/ryP0", "iconURL": ""])
        let host = UIHostingController(rootView: NavigationStack { AppDetailsScreen(app: source, screenshotClient: client, descriptionClient: nil) }
            .environmentObject(CatalogStore()).testAdminEnvironment())
        try await captureScreenshot(host, name: "github-403-fallback", scheme: .dark)
        XCTAssertEqual(apiRequests, 1); XCTAssertEqual(publicRequests, 1)
        XCTAssertEqual(imageRequests, 1, "A blocked API must not prevent the gallery from displaying the public screenshot")
    }

    @MainActor func testDetailsRefreshSettlesBackToTheTopWithoutAnEmptyLargeTitle() async throws {
        let data = Data(#"{"name":"Test Catalog","identifier":"example.catalog","apps":[{"name":"Example","bundleIdentifier":"example.app","developerName":"Developer","iconURL":"","versions":[{"version":"1.0","date":"2026-10-10","downloadURL":"https://example.com/app.ipa","size":100}]}]}"#.utf8)
        let loader = CatalogFixtureLoader(cached: nil, fresh: data)
        let catalog = CatalogStore(client: loader)
        await catalog.refreshAndWait()
        let source = try XCTUnwrap(catalog.repository?.apps.first)
        let host = UIHostingController(rootView: NavigationStack(path: .constant(["details"])) {
            Color.clear.navigationTitle("Apps").navigationBarTitleDisplayMode(.large)
                .navigationDestination(for: String.self) { _ in AppDetailsScreen(app: source, descriptionClient: nil) }
        }
            .environmentObject(catalog).testAdminEnvironment())
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let window = UIWindow(frame: host.view.frame)
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(300))
        host.view.layoutIfNeeded()
        func findScroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.refreshControl != nil { return scroll }
            return view.subviews.lazy.compactMap { findScroll($0) }.first
        }
        func findNavigation(_ controller: UIViewController) -> UINavigationController? {
            if let navigation = controller as? UINavigationController { return navigation }
            return controller.children.lazy.compactMap { findNavigation($0) }.first
        }
        let navigation = try XCTUnwrap(findNavigation(host))
        XCTAssertEqual(navigation.topViewController?.navigationItem.largeTitleDisplayMode, .never,
                       "Details must not inherit the Apps screen's expanding large-title region")
        let scroll = try XCTUnwrap(findScroll(host.view))
        let control = try XCTUnwrap(scroll.refreshControl)
        let top = -scroll.adjustedContentInset.top
        scroll.setContentOffset(CGPoint(x: 0, y: top - 600), animated: false)
        XCTAssertEqual(scroll.contentOffset.y, top - 600, accuracy: 0.5)
        XCTAssertLessThanOrEqual(scroll.adjustedContentInset.top, 120, "Details should use a compact toolbar, not an empty large title")
        scroll.setContentOffset(CGPoint(x: 0, y: top - 180), animated: false)
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        for _ in 0..<30 {
            if await loader.fetches > 1, !control.isRefreshing { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(500))
        let fetches = await loader.fetches
        XCTAssertEqual(fetches, 2)
        XCTAssertFalse(control.isRefreshing, "Refresh must finish once the catalog request completes")
        XCTAssertEqual(scroll.contentOffset.y, -scroll.adjustedContentInset.top, accuracy: 2,
                       "A finished refresh must not leave a large blank gap above the hero")
        XCTAssertEqual(control.transform, .identity)
    }

    @MainActor func testGalleryAndFullScreenPreviewInAllThemes() async throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let artwork = UIGraphicsImageRenderer(size: CGSize(width: 393, height: 852), format: format).pngData { _ in
            UIColor(red: 0.04, green: 0.12, blue: 0.2, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 393, height: 852))
            ("Example App" as NSString).draw(at: CGPoint(x: 24, y: 76), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 30), .foregroundColor: UIColor.white])
            for index in 0..<6 {
                UIColor.systemTeal.withAlphaComponent(0.4).setFill()
                UIBezierPath(roundedRect: CGRect(x: 24, y: 155 + index * 95, width: 345, height: 76), cornerRadius: 16).fill()
                ("Feature \(index + 1)" as NSString).draw(at: CGPoint(x: 44, y: 180 + index * 95), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: UIColor.white])
            }
        }
        let session = HTTPStubURLProtocol.session { _ in (200, artwork) }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let source = try app(["name": "Example App", "iconURL": "", "localizedDescription": "Discover the app before downloading.",
                              "screenshots": ["https://example.com/first.png", "https://example.com/second.png", "https://example.com/third.png"]])
        for (label, theme, scheme) in [("dark", AppVisualTheme.standard, ColorScheme.dark),
                                       ("light", .standard, .light), ("classic", .ios3, .light)] {
            let host = UIHostingController(rootView: NavigationStack { AppDetailsScreen(app: source, screenshotClient: client, descriptionClient: nil) }
                .environmentObject(CatalogStore()).testAdminEnvironment()
                .environment(\.appVisualTheme, theme).environment(\.colorScheme, scheme).tint(.teal))
            try await captureScreenshot(host, name: label, scheme: scheme)
        }
        let viewer = UIHostingController(rootView: AppScreenshotViewer(images: source.sourceScreenshots(isPad: false),
                                                                       selected: "https://example.com/second.png", client: client))
        let preview = try await captureScreenshot(viewer, name: "full-screen", scheme: .dark)
        let cgImage = try XCTUnwrap(preview.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: -CGFloat(cgImage.width) / 2, y: -CGFloat(cgImage.height) / 2)
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        }
        XCTAssertGreaterThan(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]), 20,
                             "The selected full-screen page must display its artwork, not remain on the black loading screen")
    }

    // MARK: - Fixtures and helpers

    @discardableResult @MainActor private func captureScreenshot<Content: View>(_ host: UIHostingController<Content>, name: String,
                                                                              scheme: ColorScheme) async throws -> UIImage {
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let window = UIWindow(frame: host.view.frame)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(name == "full-screen" ? 1200 : 400))
        host.view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Screenshot gallery \(name)"; attachment.lifetime = .keepAlways
        add(attachment)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-screenshot-gallery-\(name).png"))
        return image
    }

    // MARK: - Test cases

    func testConcurrentArtworkRequestsShareOneDownload() async throws {
        var reads = 0
        let session = HTTPStubURLProtocol.session { _ in reads += 1; return (200, Data("not an image".utf8)) }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let screenshot = try XCTUnwrap(AppScreenshot(imageURL: "https://example.com/screenshot.png"))
        async let first = client.image(for: screenshot)
        async let second = client.image(for: screenshot)
        let pair = await (first, second)
        XCTAssertNil(pair.0); XCTAssertNil(pair.1); XCTAssertEqual(reads, 1)
    }

    func testBadImagesAndOversizedReadmesFailWithoutAffectingTheApp() async throws {
        let session = HTTPStubURLProtocol.session { request in
            if request.url?.host == "api.github.com" { return (200, Data(repeating: 65, count: 1024 * 1024 + 1)) }
            return (200, Data("<html>not an image</html>".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppScreenshotClient(session: session, directory: try workspace())
        let invalid = await client.image(for: try XCTUnwrap(AppScreenshot(imageURL: "https://example.com/fake.png")))
        XCTAssertNil(invalid)
        let images = await client.screenshots(for: try app(["githubURL": "https://github.com/owner/app"]), isPad: false)
        XCTAssertTrue(images.isEmpty)
    }
}
