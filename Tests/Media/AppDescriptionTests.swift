import Foundation
import XCTest
@testable import ryP0

// MARK: - Description HTTPStub

private final class DescriptionHTTPStub: URLProtocol {

    // MARK: - Test state

    private static let lock = NSLock()
    private static var handlers: [String: (URLRequest) throws -> (Int, Data)] = [:]

    // MARK: - Fixtures and helpers

    static func session(_ handler: @escaping (URLRequest) throws -> (Int, Data)) -> URLSession {
        let identifier = UUID().uuidString
        lock.lock(); handlers[identifier] = handler; lock.unlock()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DescriptionHTTPStub.self]
        configuration.httpAdditionalHeaders = ["X-Description-Test-ID": identifier]
        return URLSession(configuration: configuration)
    }

    static func release(_ session: URLSession) {
        if let identifier = session.configuration.httpAdditionalHeaders?["X-Description-Test-ID"] as? String {
            lock.lock(); handlers[identifier] = nil; lock.unlock()
        }
        session.invalidateAndCancel()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: "X-Description-Test-ID") != nil
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handlers[request.value(forHTTPHeaderField: "X-Description-Test-ID") ?? ""]
        Self.lock.unlock()
        do {
            guard let handler else { throw URLError(.resourceUnavailable) }
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

// MARK: - Description Request Probe

private final class DescriptionRequestProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private var value = "Orbit is an iOS music player for listening to your local audio collection."
    func count(_ path: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[path, default: 0] }
    func setIntroduction(_ text: String) { lock.lock(); value = text; lock.unlock() }
    func respond(_ request: URLRequest) throws -> (Int, Data) {
        lock.lock(); defer { lock.unlock() }
        let path = request.url?.path ?? ""
        counts[path, default: 0] += 1
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        if path.hasSuffix("/readme") {
            return (200, Data("<article class='markdown-body'><h1>Orbit</h1><p>\(value)</p><h2>Features</h2><li>Organize your music into custom playlists.</li><h2>Screenshots</h2><img src='screenshots/home.png' alt='Screenshot'></article>".utf8))
        }
        return (200, Data("{\"description\":\"Official Orbit Mobile Repository\"}".utf8))
    }
}

// MARK: - App Description Tests

final class AppDescriptionTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func app(_ fields: [String: Any] = [:]) throws -> RepositoryApp {
        var object: [String: Any] = ["name": "Orbit", "bundleIdentifier": "example.orbit", "developerName": "Developer",
                                     "iconURL": "https://example.com/icon.png", "githubURL": "https://github.com/example/orbit", "versions": []]
        object.merge(fields) { _, new in new }
        return try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func workspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("description-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - Test cases

    func testShortSourceDescriptionWinsFromFirstFrameAndNeverSwaps() throws {
        let source = try app(["name": "Cyanide-terminus", "localizedDescription": "  Source-specific terminal build. ",
                              "subtitle": "Terminal for iOS"])
        let copy = AppDetailCopy(app: source, source: .builtIn, revision: 0, discoveryEnabled: true)
        XCTAssertFalse(copy.needsLookup)
        XCTAssertEqual(copy.subtitle, "Terminal for iOS")
        XCTAssertEqual(copy.about(nil), .text("Source-specific terminal build."))
        let unrelated = GitHubAppDescription(description: "Different project text", subtitle: "Old title")
        XCTAssertEqual(copy.about(.init(request: copy, summary: unrelated)), copy.about(nil))
    }

    func testRequestPlaceholderWaitsForTheMatchingProjectWithoutShowingAnotherSource() throws {
        let source = try app(["name": "FilzaJailed27", "localizedDescription": "GitHub project request: owner/app",
                              "subtitle": "GitHub project request: owner/app"])
        let copy = AppDetailCopy(app: source, source: .builtIn, revision: 0, discoveryEnabled: true)
        XCTAssertTrue(copy.needsLookup)
        XCTAssertNil(copy.subtitle)
        XCTAssertEqual(copy.about(nil), .loading)
        let summary = GitHubAppDescription(description: "Project introduction", subtitle: "Project")
        let response = AppDetailCopy.Response(request: copy, summary: summary)
        XCTAssertEqual(copy.about(response), .text("Project introduction"))
        var second = RepositorySource.builtIn
        second.url = "https://example.com/second.json"
        let other = AppDetailCopy(app: source, source: second, revision: 0, discoveryEnabled: true)
        XCTAssertEqual(other.about(response), .loading)
        let cleared = AppDetailCopy(app: source, source: .builtIn, revision: 1, discoveryEnabled: true)
        XCTAssertEqual(cleared.about(response), .loading)
        XCTAssertEqual(copy.about(.init(request: copy, summary: nil)), .unavailable)
    }

    func testMissingDescriptionKeepsSubtitleAsAnOfflineFallback() throws {
        let source = try app(["subtitle": "Purpose from the catalog"])
        let copy = AppDetailCopy(app: source, source: .builtIn, revision: 0, discoveryEnabled: true)
        XCTAssertEqual(copy.about(nil), .loading)
        XCTAssertEqual(copy.about(.init(request: copy, summary: nil)), .text("Purpose from the catalog"))
        let localOnly = AppDetailCopy(app: source, source: .builtIn, revision: 0, discoveryEnabled: false)
        XCTAssertEqual(localOnly.about(nil), .text("Purpose from the catalog"))
    }

    func testExtractsPurposeAndFeaturesWithoutBadgesOrSetupNoise() throws {
        let html = """
        <article class='markdown-body'>
        <h1>Orbit <img src='https://shields.io/badge.svg' alt='Build passing'></h1>
        <p>Orbit is an <strong>iOS music player</strong> for your local audio collection.</p>
        <p>Browse albums, create playlists, and listen offline.</p>
        <h2>Features</h2><ul><li>Organize your music into custom playlists.</li><li>Search your collection by artist and album.</li></ul>
        <h2>Installation</h2><p>Download the latest release and install it using AltStore.</p>
        <pre>git clone secret.example</pre><h3>Features for developers</h3><p>Run npm install to build the project.</p>
        <h2>Contributing</h2><p>Pull requests are welcome from everyone.</p>
        <h2>Sponsors</h2><p>Buy me a coffee to support this project.</p>
        </article><p>This page is not the README and must not be imported.</p>
        """
        let result = try XCTUnwrap(GitHubDescriptionParser.summary(about: "Official Orbit Mobile Repository", readmeHTML: html, name: "Orbit"))
        XCTAssertTrue(result.description.hasPrefix("Orbit is an iOS music player"))
        XCTAssertTrue(result.description.contains("listen offline"))
        for junk in ["shields.io", "passing", "Installation", "AltStore", "clone", "npm", "coffee", "not the README", "Official Orbit"] {
            XCTAssertFalse(result.description.contains(junk), junk)
        }
        XCTAssertLessThanOrEqual(result.description.count, 850)
        XCTAssertLessThanOrEqual(result.subtitle.count, 140)
    }

    func testReadmePurposeWinsOverMisleadingAboutAndRequestPlaceholder() throws {
        let result = try XCTUnwrap(GitHubDescriptionParser.summary(about: "Official FactorioPad Mobile Repository", readmeHTML:
            "<h1>FactorioPad</h1><p>FactorioPad turns your iPhone into a touch controller for Factorio running on your computer.</p>",
            name: "FactorioPad", existingDescription: "GitHub project request: example/FactorioPad."))
        XCTAssertTrue(result.description.contains("touch controller"))
        XCTAssertFalse(result.description.contains("request"))
        XCTAssertFalse(result.description.contains("Official"))
        XCTAssertFalse(result.description.contains("iOS port"))
    }

    func testPreservesForkContextWithoutTreatingVariantsAsOneApp() throws {
        let result = try XCTUnwrap(GitHubDescriptionParser.summary(about: "Official Orbit Mobile Repository",
            readmeHTML: "<p>Orbit is an iOS music player for your local audio collection.</p>", name: "Orbit Plus",
            existingDescription: "An Orbit fork with an alternative browsing interface for larger libraries."))
        XCTAssertTrue(result.description.hasPrefix("An Orbit fork"))
        XCTAssertTrue(result.description.contains("alternative browsing interface"))
    }

    func testKeepsProductRequirementsWhileDiscardingBuildInstructions() throws {
        let result = try XCTUnwrap(GitHubDescriptionParser.summary(about: nil, readmeHTML: """
        <p>Orbit is a console emulator for playing compatible games on iOS.</p>
        <h2>Requirements</h2><p>You must provide your own game files; no games are included.</p>
        <p>JIT is required for supported games to run.</p><p>Xcode 27 is required to compile the source.</p>
        <h2>Warning</h2><p>This app is experimental and only works on supported iOS devices.</p>
        """, name: "Orbit"))
        XCTAssertTrue(result.description.contains("own game files"))
        XCTAssertTrue(result.description.contains("JIT is required"))
        XCTAssertFalse(result.description.contains("Xcode"))
    }

    func testCuratedDescriptionsWinAndReleaseNotesArePoorCopy() {
        let curated = "OldOS recreates the appearance and behavior of an early iPhone operating system. Explore its classic interface and built-in applications, reconstructed for modern iOS devices with a familiar touch-driven experience."
        XCTAssertFalse(GitHubDescriptionParser.shouldImprove(description: curated, subtitle: nil, name: "OldOS"))
        for junk in ["GitHub project request: shplash/IPAID.", "https://github.com/example/app", "Official Nuvio Mobile Repository",
                     "Fixed a crash when opening settings. " + String(repeating: "Updated dependencies and fixed minor bugs. ", count: 8)] {
            XCTAssertTrue(GitHubDescriptionParser.shouldImprove(description: junk, subtitle: nil, name: "Example"))
        }
        let meaningful = "Orbit is a music player for local audio files and is not affiliated with another music service."
        XCTAssertNotNil(GitHubDescriptionParser.summary(about: meaningful, readmeHTML: "", name: "Orbit"))
    }

    func testDoesNotInventADescriptionForAnEmptyOrBoilerplateReadme() {
        XCTAssertNil(GitHubDescriptionParser.summary(about: "Official Nuvio Mobile Repository", readmeHTML:
            "<h1>Nuvio</h1><p><img src='badge.svg' alt='Build passing'></p><h2>Install</h2><p>Download the latest release.</p>", name: "Nuvio"))
        XCTAssertNil(GitHubDescriptionParser.summary(about: nil, readmeHTML: "", name: "Orbit"))
        XCTAssertNil(GitHubDescriptionParser.summary(about: nil, readmeHTML:
            "<h2>Features</h2><li>Organize your files using custom categories.</li>", name: "Orbit"))
    }

    func testCuratedSubtitleFallbackAndShortForkSubtitleArePreserved() async throws {
        let curated = "Orbit is a music player for your local audio collection. Browse artists and albums, build playlists, and enjoy your music without a streaming account. This version preserves the original interface and includes a redesigned library view."
        XCTAssertFalse(GitHubDescriptionParser.shouldImprove(description: "  ", subtitle: curated, name: "Orbit"))
        let root = try workspace(), probe = DescriptionRequestProbe()
        let session = DescriptionHTTPStub.session(probe.respond)
        defer { DescriptionHTTPStub.release(session) }
        let artwork = AppScreenshotClient(session: session, directory: root.appendingPathComponent("artwork"))
        let copy = AppDescriptionClient(session: session, screenshotClient: artwork, directory: root.appendingPathComponent("copy"))
        let source = try app(["localizedDescription": "  ", "subtitle": "An Orbit fork with a redesigned playlist editor for local music collections."])
        let summary = await copy.description(for: source)
        XCTAssertTrue(try XCTUnwrap(summary).description.hasPrefix("An Orbit fork with a redesigned playlist editor"))
    }

    func testEntitiesDuplicatesAndLongTextAreCleanAndBounded() throws {
        let paragraph = "Orbit lets you browse, search, and manage your local music &amp; audio collection."
        let result = try XCTUnwrap(GitHubDescriptionParser.summary(about: nil, readmeHTML:
            "<p>\(paragraph)</p><h2>Features</h2><li>\(paragraph)</li><li>Supports &#x1F3B5; playback with \(String(repeating: "careful playlist organization ", count: 80)).</li>", name: "Orbit"))
        XCTAssertTrue(result.description.contains("music & audio"))
        XCTAssertEqual(result.description.components(separatedBy: "Orbit lets").count, 2)
        XCTAssertLessThanOrEqual(result.description.count, 850)
        XCTAssertLessThanOrEqual(result.subtitle.count, 140)
        XCTAssertFalse(result.description.contains("<li>"))
        XCTAssertFalse(result.description.contains("&#"))
    }

    func testDescriptionAndScreenshotsShareOnePublicReadmeRead() async throws {
        let root = try workspace(), probe = DescriptionRequestProbe()
        let session = DescriptionHTTPStub.session(probe.respond)
        defer { DescriptionHTTPStub.release(session) }
        let artwork = AppScreenshotClient(session: session, directory: root.appendingPathComponent("artwork"))
        let copy = AppDescriptionClient(session: session, screenshotClient: artwork, directory: root.appendingPathComponent("copy"))
        let source = try app()
        async let description = copy.description(for: source)
        async let screenshots = artwork.screenshots(for: source, isPad: false)
        let (summary, images) = await (description, screenshots)
        XCTAssertTrue(try XCTUnwrap(summary).description.contains("music player"))
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(probe.count("/repos/example/orbit/readme"), 1)
        XCTAssertEqual(probe.count("/repos/example/orbit"), 1)
    }

    func testCachedDescriptionSurvivesOfflineRestartAndForceRefreshFindsNewCopy() async throws {
        let root = try workspace(), probe = DescriptionRequestProbe()
        let session = DescriptionHTTPStub.session(probe.respond)
        defer { DescriptionHTTPStub.release(session) }
        let artwork = AppScreenshotClient(session: session, directory: root.appendingPathComponent("artwork"))
        let directory = root.appendingPathComponent("copy")
        let copy = AppDescriptionClient(session: session, screenshotClient: artwork, directory: directory)
        let source = try app()
        let first = await copy.description(for: source)
        let second = await copy.description(for: source)
        XCTAssertEqual(first, second)
        XCTAssertEqual(probe.count("/repos/example/orbit"), 1)
        let offline = DescriptionHTTPStub.session { _ in throw URLError(.notConnectedToInternet) }
        defer { DescriptionHTTPStub.release(offline) }
        let offlineArtwork = AppScreenshotClient(session: offline, directory: root.appendingPathComponent("offline-artwork"))
        let restarted = AppDescriptionClient(session: offline, screenshotClient: offlineArtwork, directory: directory)
        let saved = await restarted.description(for: source)
        XCTAssertEqual(saved, first)
        let failedRefresh = await restarted.description(for: source, force: true)
        XCTAssertEqual(failedRefresh, first)
        probe.setIntroduction("Orbit is an iOS audio library browser with support for local playlists and album artwork.")
        let fresh = await copy.description(for: source, force: true)
        XCTAssertTrue(try XCTUnwrap(fresh).description.contains("audio library browser"))
        XCTAssertEqual(probe.count("/repos/example/orbit/readme"), 2)
        try await copy.clearCache()
        try await artwork.clearCache()
        let cleared = AppDescriptionClient(session: offline, screenshotClient: offlineArtwork, directory: directory)
        let empty = await cleared.description(for: source)
        XCTAssertNil(empty)
    }

    func testMetadataAndCatalogIDsKeepIndependentVariantCopy() async throws {
        let root = try workspace(), probe = DescriptionRequestProbe()
        let session = DescriptionHTTPStub.session(probe.respond)
        defer { DescriptionHTTPStub.release(session) }
        let artwork = AppScreenshotClient(session: session, directory: root.appendingPathComponent("artwork"))
        let copy = AppDescriptionClient(session: session, screenshotClient: artwork, directory: root.appendingPathComponent("copy"))
        let one = try app(["catalogID": "orbit-one", "localizedDescription": "An Orbit fork with an alternative browsing interface for larger libraries."])
        let two = try app(["catalogID": "orbit-two", "localizedDescription": "An Orbit fork with a redesigned playlist editor for local music collections."])
        let first = await copy.description(for: one)
        let second = await copy.description(for: two)
        XCTAssertTrue(try XCTUnwrap(first).description.contains("alternative browsing"))
        XCTAssertTrue(try XCTUnwrap(second).description.contains("redesigned playlist"))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(probe.count("/repos/example/orbit"), 2)
        XCTAssertEqual(probe.count("/repos/example/orbit/readme"), 1)
    }

    func testPublicReadmeFallbackStillImprovesCopyWhenGitHubAPILimited() async throws {
        let root = try workspace()
        let session = DescriptionHTTPStub.session { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            if request.url?.host == "api.github.com" { return (403, Data()) }
            return (200, Data("<html><p>Ignore unrelated page text.</p><article class='markdown-body'><p>Orbit is a music player for your local audio collection.</p></article></html>".utf8))
        }
        defer { DescriptionHTTPStub.release(session) }
        let artwork = AppScreenshotClient(session: session, directory: root.appendingPathComponent("artwork"))
        let copy = AppDescriptionClient(session: session, screenshotClient: artwork, directory: root.appendingPathComponent("copy"))
        let summary = await copy.description(for: try app())
        XCTAssertEqual(summary?.description, "Orbit is a music player for your local audio collection.")
    }

    func testCuratedAndInvalidProjectsDoNotFetchAndCancelledCallerDoesNotUpdate() async throws {
        let root = try workspace(), probe = DescriptionRequestProbe()
        let session = DescriptionHTTPStub.session(probe.respond)
        defer { DescriptionHTTPStub.release(session) }
        let artwork = AppScreenshotClient(session: session, directory: root.appendingPathComponent("artwork"))
        let copy = AppDescriptionClient(session: session, screenshotClient: artwork, directory: root.appendingPathComponent("copy"))
        let curated = "Orbit is a music player for your local audio collection. Browse artists and albums, build playlists, and enjoy your music without a streaming account. This version preserves the original interface and includes a redesigned library view."
        let kept = await copy.description(for: try app(["localizedDescription": curated]))
        XCTAssertNil(kept)
        for url in ["http://github.com/example/orbit", "https://github.com.evil.test/example/orbit", "https://user:pass@github.com/example/orbit", "https://github.com/example"] {
            let invalid = await copy.description(for: try app(["githubURL": url]))
            XCTAssertNil(invalid)
        }
        XCTAssertEqual(probe.count("/repos/example/orbit"), 0)
        for url in ["https://github.com/example/orbit?token=private", "https://github.com/example/orbit/extra", "https://example.com/example/orbit"] {
            do {
                _ = try await artwork.readmeHTML(project: URL(string: url)!)
                XCTFail("Invalid public README project was accepted: \(url)")
            } catch {}
        }
        let source = try app()
        let cancelled = Task { await copy.description(for: source) }
        cancelled.cancel()
        let result = await cancelled.value
        XCTAssertNil(result)
    }
}
