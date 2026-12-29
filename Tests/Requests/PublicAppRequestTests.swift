import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Public App Request Tests

final class PublicAppRequestTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func requestCredential() -> RequestUserCredential {
        RequestUserCredential(sessionToken: "ryp0rq_" + String(repeating: "a", count: 64),
                              expiresAt: Date().addingTimeInterval(3_600),
                              user: RequestUserIdentity(id: "12345", login: "example"))
    }

    private func submission(_ method: AppRequestMethod = .github, source: String = "example/project") -> AppRequestSubmission {
        AppRequestSubmission(name: "Example", description: "Please add this app.", category: "Tools", sourceUrl: source, method: method)
    }

    // MARK: - Test cases

    func testGitHubProjectLinksAndOwnerRepositoryNormalizeWithoutReleaseChecks() throws {
        for source in ["example/project", " https://github.com/example/project.git/ ",
                       "https://www.github.com/example/project/releases/tag/v1",
                       "https://github.com/example/project/tree/ios",
                       "https://github.com/example/project/blob/main/README.md?plain=1#readme"] {
            XCTAssertEqual(try AppRequestSubmission.normalizedSource(source, method: .github), "https://github.com/example/project")
        }
        for source in ["https://example.com/project", "https://github.com/example", "http://github.com/example/project", "https://token@github.com/example/project"] {
            XCTAssertThrowsError(try AppRequestSubmission.normalizedSource(source, method: .github))
        }
    }

    func testGitHubBranchLinkResolvesToRepository() throws {
        XCTAssertEqual(try AppRequestSubmission.normalizedSource("https://github.com/Nodman/OpenJK-iOS/tree/ios", method: .github),
                       "https://github.com/Nodman/OpenJK-iOS")
    }

    func testRepositorySourceNormalizesGitHubFileLink() throws {
        XCTAssertEqual(try AppRequestSubmission.normalizedSource("https://github.com/example/source/blob/main/repo.json", method: .repository),
                       "https://raw.githubusercontent.com/example/source/main/repo.json")
    }

    func testPublicSourceValidationRejectsLocalAndCredentialedAddresses() {
        for source in ["http://example.com/app.ipa", "https://token@example.com/app.ipa", "https://localhost/app.ipa",
                       "https://10.0.0.1/app.ipa", "https://127.1/app.ipa", "https://192.168.1.1/app.ipa",
                       "https://172.16.0.1/app.ipa", "https://169.254.0.1/app.ipa", "https://[::1]/app.ipa"] {
            XCTAssertThrowsError(try AppRequestSubmission.normalizedSource(source, method: .directURL), source)
        }
    }

    func testDirectIPASignedQueryIsNotLost() throws {
        let source = "https://example.com/download?file=app.ipa&token=signed&expires=123"
        XCTAssertEqual(try AppRequestSubmission.normalizedSource(source, method: .directURL), source)
    }

    func testTelegramPublicLinksNormalizeAndPrivateLinksAreRejected() throws {
        XCTAssertEqual(try AppRequestSubmission.normalizedSource("https://telegram.me/s/channelName/123?single", method: .telegram), "https://t.me/channelName/123")
        for source in ["https://t.me/+invite", "https://t.me/c/123/456", "https://t.me/joinchat/abcdef", "https://t.me/channelName/0", "https://example.com/channelName/1"] {
            XCTAssertThrowsError(try AppRequestSubmission.normalizedSource(source, method: .telegram))
        }
    }

    func testSubmissionUsesBackendCompatibleWhitespaceAndLimits() throws {
        var value = submission()
        value.name = "  Example\n app  "
        value.description = "  Please\t add\n this app.  "
        let clean = try value.validated()
        XCTAssertEqual(clean.name, "Example app")
        XCTAssertEqual(clean.description, "Please add this app.")
        value.name = String(repeating: "a", count: 121)
        XCTAssertThrowsError(try value.validated())
        value.name = "Example"
        value.description = String(repeating: "a", count: 2_001)
        XCTAssertThrowsError(try value.validated())
        value.description = "\n\t "
        XCTAssertEqual(try value.validated().description, "GitHub project request: example/project.")
        value = submission()
        value.category = ""
        XCTAssertThrowsError(try value.validated())
    }

    func testGitHubNameAndNotesAreIndependentlyOptionalWithoutExtraNetworkRequests() throws {
        var value = submission(source: "https://github.com/example/ActualProject.git/releases/tag/v2")
        value.name = " \n "
        value.description = " \t "
        let result = try value.validated(requireSelectedApp: true)
        XCTAssertEqual(result.name, "ActualProject")
        XCTAssertEqual(result.description, "GitHub project request: example/ActualProject.")
        XCTAssertEqual(result.sourceUrl, "https://github.com/example/ActualProject")
        value.name = "Custom name"
        XCTAssertEqual(try value.validated().name, "Custom name")
        value.name = ""
        value.description = "Prefer nightly builds"
        XCTAssertEqual(try value.validated().description, "Prefer nightly builds")
        value.sourceUrl = "https://example.com/not-github"
        XCTAssertThrowsError(try value.validated())
        for method in [AppRequestMethod.directURL, .repository, .telegram] {
            var required = submission(method, source: "https://example.com/app.ipa")
            required.name = ""
            required.description = ""
            XCTAssertThrowsError(try required.validated())
        }
    }

    // MARK: - Fixtures and helpers

    private func sourceCandidates() -> [RepoImportCandidate] {
        [RepoImportCandidate(name: "First App", bundleID: "com.example.first", developer: "Alice",
                             description: "First description", iconURL: nil, category: "games"),
         RepoImportCandidate(name: "Second App", bundleID: "com.example.second", developer: "Bob",
                             description: nil, iconURL: nil, category: "Unconfigured category"),
         RepoImportCandidate(name: "Unsupported", bundleID: "bad_identifier", developer: "Bob",
                             description: nil, iconURL: nil, category: nil)]
    }

    // MARK: - Test cases

    func testInlineSourceSelectionKeepsSearchSelectionAndPerAppCategories() throws {
        let apps = sourceCandidates()
        var selection = SourceAppRequestSelection()
        selection.load(apps + [apps[0]], sourceURL: "https://example.com/source.json",
                       allowedCategories: ["Tools", "Games", "Social"], defaultCategory: "Tools")
        XCTAssertEqual(selection.candidates.count, 3)
        XCTAssertEqual(selection.categories[apps[0].id], "Games")
        XCTAssertEqual(selection.categories[apps[1].id], "Tools")
        selection.query = "Alice"
        selection.selectShown()
        selection.query = "Bob"
        selection.selectShown()
        XCTAssertEqual(selection.selectedIDs, Set([apps[0].id, apps[1].id]))
        selection.setCategory("Social", for: apps[1])
        let requests = try selection.submissions(allowedCategories: ["Tools", "Games", "Social"])
        XCTAssertEqual(requests.map(\.selector), [apps[0].id, apps[1].id])
        XCTAssertEqual(requests.map(\.category), ["Games", "Social"])
        XCTAssertEqual(requests.map(\.name), ["First App", "Second App"])
        XCTAssertEqual(requests[0].description, "First description")
        XCTAssertFalse(requests[1].description.isEmpty)
        selection.deselectShown()
        XCTAssertEqual(selection.selectedIDs, [apps[0].id])
        selection.query = "no matching app"
        XCTAssertTrue(selection.shown.isEmpty)
        XCTAssertEqual(selection.selectedIDs.count, 1)
        selection.setCategory("Unknown", for: apps[0])
        XCTAssertThrowsError(try selection.submissions(allowedCategories: ["Tools", "Games"]))
    }

    func testPartialSourceSubmissionKeepsUnsentAppsAndNeverResendsAcknowledgedApps() throws {
        let apps = sourceCandidates()
        var selection = SourceAppRequestSelection()
        selection.load(apps, sourceURL: "https://example.com/source.json",
                       allowedCategories: ["Tools", "Games"], defaultCategory: "Tools")
        selection.selectShown()
        selection.record(AppRequestReceipt(id: 42, duplicate: true), for: apps[0].id)
        XCTAssertEqual(selection.selectedIDs, [apps[1].id])
        selection.selectShown()
        selection.toggle(apps[0])
        XCTAssertEqual(selection.selectedIDs, [apps[1].id])
        XCTAssertEqual(try selection.submissions(allowedCategories: ["Tools", "Games"]).map(\.selector), [apps[1].id])
        selection.setCategory("Games", for: apps[1])
        selection.load(apps, sourceURL: "https://example.com/source.json",
                       allowedCategories: ["Tools", "Games"], defaultCategory: "Tools")
        XCTAssertEqual(selection.receipts[apps[0].id]?.id, 42)
        XCTAssertEqual(selection.categories[apps[1].id], "Games")
        XCTAssertEqual(selection.selectedIDs, [apps[1].id])
        selection.load([apps[0]], sourceURL: "https://example.com/source.json",
                       allowedCategories: ["Tools", "Games"], defaultCategory: "Tools")
        XCTAssertTrue(selection.selectedIDs.isEmpty)
        XCTAssertNil(selection.categories[apps[1].id])
        selection.load(apps, sourceURL: "https://example.com/different.json",
                       allowedCategories: ["Tools"], defaultCategory: "Missing")
        XCTAssertTrue(selection.receipts.isEmpty)
        XCTAssertTrue(selection.selectedIDs.isEmpty)
        XCTAssertEqual(selection.categories[apps[0].id], "Tools")
        XCTAssertThrowsError(try selection.submissions(allowedCategories: ["Tools"]))
    }

    func testMultipleSourceRequestsUseExistingPublicEndpointWithSeparateSelectorsAndCategories() async throws {
        let apps = sourceCandidates()
        var selection = SourceAppRequestSelection()
        selection.load(apps, sourceURL: "https://example.com/source.json",
                       allowedCategories: ["Tools", "Games"], defaultCategory: "Tools")
        selection.selectShown()
        var received: [[String: Any]] = []
        let session = HTTPStubURLProtocol.session { request in
            XCTAssertEqual(request.url?.path, "/v1/app-requests")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ryp0rq_" + String(repeating: "a", count: 64))
            received.append(try HTTPStubURLProtocol.body(request))
            return (201, Data("{\"request\":{\"id\":\(received.count)}}".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppRequestClient(session: session, baseURL: "https://example.com", retryStore: MemoryAppRequestRetryStore())
        for submission in try selection.submissions(allowedCategories: ["Tools", "Games"]) {
            let receipt = try await client.submit(submission, requester: requestCredential())
            selection.record(receipt, for: try XCTUnwrap(submission.selector))
        }
        XCTAssertEqual(received.compactMap { $0["selector"] as? String }, [apps[0].id, apps[1].id])
        XCTAssertEqual(received.compactMap { $0["category"] as? String }, ["Games", "Tools"])
        XCTAssertTrue(selection.selectedIDs.isEmpty)
        XCTAssertEqual(selection.receipts.count, 2)
    }

    func testSourceBatchRateLimitRetainsOnlyUnsentAppsForRetry() async throws {
        let apps = sourceCandidates()
        var selection = SourceAppRequestSelection()
        selection.load(apps, sourceURL: "https://example.com/source.json",
                       allowedCategories: ["Tools", "Games"], defaultCategory: "Tools")
        selection.selectShown()
        var attempts = 0
        let session = HTTPStubURLProtocol.session { _ in
            attempts += 1
            return attempts == 1 ? (201, Data("{\"request\":{\"id\":42}}".utf8)) : (429, Data("{}".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppRequestClient(session: session, baseURL: "https://example.com", retryStore: MemoryAppRequestRetryStore())
        do {
            for submission in try selection.submissions(allowedCategories: ["Tools", "Games"]) {
                let receipt = try await client.submit(submission, requester: requestCredential())
                selection.record(receipt, for: try XCTUnwrap(submission.selector))
            }
            XCTFail("Expected service rate limit")
        } catch AppRequestError.rateLimited(let seconds) { XCTAssertEqual(seconds, 60) }
        XCTAssertEqual(selection.receipts[apps[0].id]?.id, 42)
        XCTAssertEqual(selection.selectedIDs, [apps[1].id])
        XCTAssertEqual(try selection.submissions(allowedCategories: ["Tools", "Games"]).map(\.selector), [apps[1].id])
    }

    func testBlankGitHubDetailsSendBackendCompatibleDefaults() async throws {
        let session = HTTPStubURLProtocol.session { request in
            let payload = try HTTPStubURLProtocol.body(request)
            XCTAssertEqual(payload["name"] as? String, "project")
            XCTAssertEqual(payload["description"] as? String, "GitHub project request: example/project.")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ryp0rq_" + String(repeating: "a", count: 64))
            return (201, Data("{\"request\":{\"id\":42}}".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let value = AppRequestSubmission(name: "", description: "", category: "Tools",
                                         sourceUrl: "example/project", method: .github)
        let receipt = try await AppRequestClient(session: session, baseURL: "https://example.com", retryStore: MemoryAppRequestRetryStore()).submit(value, requester: requestCredential())
        XCTAssertEqual(receipt.id, 42)
    }

    @MainActor
    func testInlineSourceRequestFormPreview() async throws {
        let apps = sourceCandidates()
        var selection = SourceAppRequestSelection()
        selection.load(apps, sourceURL: "https://example.com/source.json",
                       allowedCategories: ["Tools", "Games"], defaultCategory: "Tools")
        selection.selectShown()
        let screen = RequestAppScreen(draft: AppRequestDraft(method: .repository,
            category: "Tools", sourceURL: selection.sourceURL), sourceSelection: selection)
            .environmentObject(CatalogStore()).tint(.teal)
        let host = UIHostingController(rootView: screen)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 1100)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let window = UIWindow(frame: host.view.frame)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(nanoseconds: 300_000_000)
        host.view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Inline source selection with search and per-app categories"
        attachment.lifetime = .keepAlways
        add(attachment)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-inline-source-requests.png"))
    }

    @MainActor
    func testRequestFormPreviewBeforeAndAfterALink() async throws {
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let suite = "ryp0-request-form-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let themes: [(String, AppVisualTheme, UIUserInterfaceStyle)] = [
            ("light", .standard, .light), ("dark", .standard, .dark), ("aurora", .aurora, .dark), ("classic", .ios3, .light),
            ("winter", .winter, .dark), ("ipad", .winter, .dark)
        ]
        for language in ["en", "ar"] {
            for (name, theme, style) in themes {
                for link in ["", "https://github.com/owner/project"] {
                    defaults.set((theme == .winter ? AppAccent.spaceGray : .blue).rawValue, forKey: "ryp0.native.accent")
                    let host = UIHostingController(rootView: RequestAppScreen(draft: AppRequestDraft(category: "Tools", sourceURL: link))
                        .environmentObject(CatalogStore())
                        .environment(\.appVisualTheme, theme)
                        .preferredColorScheme(style == .dark ? .dark : .light)
                        .defaultAppStorage(defaults)
                        .tint(theme.accent(.blue).color)
                        .environment(\.locale, Locale(identifier: language))
                        .environment(\.layoutDirection, language == "ar" ? .rightToLeft : .leftToRight))
                    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: name == "ipad" ? 744 : 393, height: name == "ipad" ? 1133 : 852))
                    window.overrideUserInterfaceStyle = style
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    defer { window.isHidden = true; previous?.makeKeyAndVisible() }
                    try await Task.sleep(for: .milliseconds(400))
                    let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                        host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                    }
                    let label = "\(language)-\(name)-\(link.isEmpty ? "empty" : "link")"
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "Request form - \(label)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-request-form-\(label).png"))
                }
            }
        }
    }

    func testPastedLinksSelectTheirRequestType() {
        let expected: [(String, AppRequestMethod?)] = [
            ("https://github.com/owner/project", .github), (" owner/project.name ", .github),
            ("https://github.com/owner/project/releases/download/1.0/App.ipa", .github),
            ("https://example.com/repo.json?v=2", .repository),
            ("https://raw.githubusercontent.com/owner/project/main/apps.json", .repository),
            ("https://example.com/App.ipa", .directURL), ("https://example.com/App.TIPA?token=a", .directURL),
            ("https://t.me/channel/123", .telegram),
            // Incomplete or ambiguous input must keep the person's own choice.
            ("", nil), ("owner", nil), ("example.com/app", nil), ("https://github.com/owner", nil),
            ("https://example.com/apps", nil), ("http://example.com/App.ipa", nil)
        ]
        for (link, method) in expected { XCTAssertEqual(AppRequestMethod.detected(from: link), method, link) }
    }

    func testSourceRequestsRequireSelectionAndNeverLeakItToAnotherMethod() throws {
        var value = submission(.repository, source: "https://example.com/repo.json")
        XCTAssertThrowsError(try value.validated(requireSelectedApp: true))
        value.selector = "com.example.app"
        XCTAssertEqual(try value.validated(requireSelectedApp: true).selector, "com.example.app")
        value.method = .directURL
        XCTAssertThrowsError(try value.validated())
        value.method = .repository
        value.selector = "invalid_id"
        XCTAssertThrowsError(try value.validated())
    }

    func testDraftSelectionFillsDetailsAndChangingSourceInvalidatesSelection() throws {
        var draft = AppRequestDraft(method: .repository, category: "Tools", sourceURL: "https://example.com/source.json")
        let app = RepoImportCandidate(name: "Example", bundleID: "com.example.app", developer: "Example", description: "  ", iconURL: nil, category: nil)
        draft.select(app)
        XCTAssertEqual(draft.submission.selector, app.bundleID)
        XCTAssertFalse(draft.description.isEmpty)
        draft.changeSource("https://example.com/other.json")
        XCTAssertNil(draft.selectedApp)
        XCTAssertNil(draft.submission.selector)
        XCTAssertThrowsError(try draft.submission.validated(requireSelectedApp: true))
    }

    func testAutomaticallyFilledUnicodeTextFitsServerLengths() {
        var draft = AppRequestDraft()
        draft.select(RepoImportCandidate(name: String(repeating: "😀", count: 200), bundleID: "com.example.app", developer: "",
                                         description: String(repeating: "😀", count: 2_000), iconURL: nil, category: nil))
        XCTAssertLessThanOrEqual(draft.name.utf16.count, 120)
        XCTAssertLessThanOrEqual(draft.description.utf16.count, 2_000)
        XCTAssertFalse(draft.name.contains("�"))
    }

    @MainActor
    func testPublicSourcePickerShowsAllAppsAndSearchesBeyondFirst250() {
        let apps = (0..<1_000).map { RepoImportCandidate(name: "App \($0)", bundleID: "com.example.app\($0)", developer: "Developer \($0)", description: nil, iconURL: nil, category: nil) }
        XCTAssertEqual(SourceAppRequestSelection.filtered(apps, query: "  ").count, 1_000)
        XCTAssertEqual(SourceAppRequestSelection.filtered(apps, query: " Developer 999 ").map(\.id), ["com.example.app999"])
    }

    func testSubmissionOnlyCallsPublicEndpointWithoutAdminCredential() async throws {
        let session = HTTPStubURLProtocol.session { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/v1/app-requests")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ryp0rq_" + String(repeating: "a", count: 64))
            let body = try HTTPStubURLProtocol.body(request)
            XCTAssertEqual(body["method"] as? String, "github")
            XCTAssertEqual(body["sourceUrl"] as? String, "https://github.com/example/project")
            XCTAssertNil(body["delivery"])
            XCTAssertNil(body["historyLimit"])
            return (201, Data("{\"request\":{\"id\":42}}".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let receipt = try await AppRequestClient(session: session, baseURL: "https://example.com", retryStore: MemoryAppRequestRetryStore()).submit(submission(), requester: requestCredential())
        XCTAssertEqual(receipt.id, 42)
        XCTAssertFalse(receipt.duplicate)
    }

    func testRetriesUseStableIdempotencyKeyAndRecognizeDuplicateReceipt() async throws {
        var keys: [String] = []
        let session = HTTPStubURLProtocol.session { request in
            keys.append(try XCTUnwrap(request.value(forHTTPHeaderField: "Idempotency-Key")))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Request-Tracking"), "v2")
            if keys.count == 1 { throw URLError(.networkConnectionLost) }
            return (200, try JSONSerialization.data(withJSONObject: ["request": ["id": 42], "duplicate": true,
                "trackingToken": String(repeating: "a", count: 64)]))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let retryStore = MemoryAppRequestRetryStore()
        let client = AppRequestClient(session: session, baseURL: "https://example.com", retryStore: retryStore)
        var first = submission()
        first.name = " Example\n"
        do { _ = try await client.submit(first, requester: requestCredential()); XCTFail("Expected lost response") } catch is URLError {}
        let restartedClient = AppRequestClient(session: session, baseURL: "https://example.com", retryStore: retryStore)
        let receipt = try await restartedClient.submit(submission(), requester: requestCredential())
        XCTAssertTrue(receipt.duplicate)
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])
        XCTAssertEqual(keys[0].count, 64)
        _ = try await restartedClient.submit(submission(), requester: requestCredential())
        XCTAssertNotEqual(keys[1], keys[2], "An acknowledged request must not reuse its retry capability")
    }

    func testMissingTrackingOrFailedReceiptPersistenceKeepsRetryCapability() async throws {
        for persistSucceeds in [false, true] {
            var keys: [String] = []
            let session = HTTPStubURLProtocol.session { request in
                keys.append(try XCTUnwrap(request.value(forHTTPHeaderField: "Idempotency-Key")))
                var response: [String: Any] = ["request": ["id": 42]]
                // Exercise both failure modes: valid token that cannot be saved,
                // and server receipt registration unavailable after issue creation.
                if !persistSucceeds { response["trackingToken"] = String(repeating: "a", count: 64) }
                return (201, try JSONSerialization.data(withJSONObject: response))
            }
            defer { HTTPStubURLProtocol.release(session) }
            let store = MemoryAppRequestRetryStore()
            let client = AppRequestClient(session: session, baseURL: "https://example.com", retryStore: store,
                                          receiptRecorder: { _, _ in persistSucceeds })
            _ = try await client.submit(submission(), requester: requestCredential())
            _ = try await AppRequestClient(session: session, baseURL: "https://example.com", retryStore: store,
                                            receiptRecorder: { _, _ in persistSucceeds }).submit(submission(), requester: requestCredential())
            XCTAssertEqual(keys[0], keys[1], "Receipt recovery must not create a second issue")
        }
    }

    func testInvalidSubmissionNeverSendsNetworkRequest() async throws {
        let session = HTTPStubURLProtocol.session { _ in XCTFail("Invalid input must be rejected locally"); return (200, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        var value = submission()
        value.category = ""
        do { _ = try await AppRequestClient(session: session, baseURL: "https://example.com", retryStore: MemoryAppRequestRetryStore()).submit(value, requester: requestCredential()); XCTFail("Expected rejection") }
        catch AppRequestError.rejected { }
    }

    func testRateLimitedSubmissionReportsWaitWithoutChangingInput() async throws {
        let session = HTTPStubURLProtocol.session { _ in (429, Data("{}".utf8)) }
        defer { HTTPStubURLProtocol.release(session) }
        let value = submission()
        do { _ = try await AppRequestClient(session: session, baseURL: "https://example.com", retryStore: MemoryAppRequestRetryStore()).submit(value, requester: requestCredential()); XCTFail("Expected rate limit") }
        catch AppRequestError.rateLimited(let seconds) { XCTAssertEqual(seconds, 60) }
        XCTAssertEqual(value.name, "Example")
        XCTAssertEqual(value.sourceUrl, "example/project")
    }

    func testInvalidReceiptIsNotPresentedAsSuccess() async throws {
        let session = HTTPStubURLProtocol.session { _ in (201, Data("{\"request\":{\"id\":0}}".utf8)) }
        defer { HTTPStubURLProtocol.release(session) }
        do { _ = try await AppRequestClient(session: session, baseURL: "https://example.com", retryStore: MemoryAppRequestRetryStore()).submit(submission(), requester: requestCredential()); XCTFail("Expected invalid acknowledgement") }
        catch AppRequestError.invalidResponse { }
    }

    func testUnconfiguredServiceIsUnavailableAndDoesNotSend() async throws {
        let session = HTTPStubURLProtocol.session { _ in XCTFail("Missing API must not send requests"); return (200, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppRequestClient(session: session, baseURL: nil)
        XCTAssertFalse(client.isConfigured)
        do { _ = try await client.submit(submission(), requester: requestCredential()); XCTFail("Expected unavailable service") }
        catch AppRequestError.unavailable { }
    }

    func testPublicBuildIdentityCannotEnableAdministration() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "RyP0BuildVariant") as? String, "public")
        XCTAssertNil(Bundle.main.url(forResource: "AdminSecrets", withExtension: "plist"))
    }
}
