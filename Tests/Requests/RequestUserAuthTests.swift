import XCTest
@testable import ryP0

// MARK: - Request User Auth Tests

final class RequestUserAuthTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func credential(id: String = "12345", banned: Bool = false, expiresAt: Date = Date().addingTimeInterval(3_600),
                            token: String = "ryp0rq_" + String(repeating: "a", count: 64)) -> RequestUserCredential {
        RequestUserCredential(sessionToken: token, expiresAt: expiresAt, user: RequestUserIdentity(id: id, login: "example", banned: banned))
    }
    private var submission: AppRequestSubmission {
        AppRequestSubmission(name: "Example", description: "Useful app", category: "Tools", sourceUrl: "example/app", method: .github)
    }

    // MARK: - Test cases

    func testPKCEAndFixedCallbackDoNotRequestRepositoryScopes() throws {
        let proof = RequestLoginChallenge(state: String(repeating: "s", count: 43), verifier: String(repeating: "v", count: 43))
        let config = RequestLoginConfiguration(clientID: "Iv1.identity-only", redirectURI: "https://control.example/v1/request-auth/callback")
        _ = try config.validated(for: URL(string: "https://control.example")!)
        let parts = try XCTUnwrap(URLComponents(url: proof.authorizationURL(config), resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.host, "github.com")
        XCTAssertNil(parts.queryItems?.first { $0.name == "scope" })
        XCTAssertEqual(parts.queryItems?.first { $0.name == "code_challenge_method" }?.value, "S256")
        XCTAssertEqual(parts.queryItems?.first { $0.name == "prompt" }?.value, "select_account")
        let callback = "ryp0-request://oauth/callback?state=" + proof.state + "&code=short"
        XCTAssertEqual(try proof.code(from: URL(string: callback)!), "short")
        for bad in [callback.replacingOccurrences(of: "ryp0-request:", with: "ryp0-invalid:"), callback + "&state=" + proof.state,
                    callback + "&code=other", callback.replacingOccurrences(of: proof.state, with: "wrong")] {
            XCTAssertThrowsError(try proof.code(from: URL(string: bad)!))
        }
        XCTAssertThrowsError(try RequestLoginConfiguration(clientID: config.clientID,
            redirectURI: "https://control.example/v1/invalid/auth/callback").validated(for: URL(string: "https://control.example")!))
    }
    func testCallbackResolvesFoundationBaseURLsAndCaseInsensitiveSchemeAndHost() throws {
        let proof = RequestLoginChallenge(state: String(repeating: "s", count: 43), verifier: String(repeating: "v", count: 43))
        let base = URL(string: "ryp0-request://oauth/callback")!
        let query = "?state=" + proof.state + "&code=short"
        let relative = try XCTUnwrap(URL(string: query, relativeTo: base))
        XCTAssertNil(URLComponents(url: relative, resolvingAgainstBaseURL: false)?.scheme,
                     "Reproduce the valid callback representation previously rejected by the parser")
        XCTAssertEqual(try proof.code(from: relative), "short")
        XCTAssertEqual(try proof.code(from: URL(string: "RYP0-REQUEST://OAUTH/callback" + query)!), "short")
    }

    func testCallbackAcceptsEmptyAndInertLoginFragmentsWithVerifiedQueryProof() throws {
        let proof = RequestLoginChallenge(state: String(repeating: "s", count: 43), verifier: String(repeating: "v", count: 43))
        let config = RequestLoginConfiguration(clientID: "Iv1.identity-only",
            redirectURI: "https://control.example/v1/request-auth/callback")
        let query = "?state=" + proof.state + "&code=short"
        for endpoint in ["ryp0-request://oauth/callback", config.redirectURI] {
            for suffix in ["#", "#_", "#_=_", "#%5F%3D%5F"] {
                let callback = try XCTUnwrap(URL(string: endpoint + query + suffix))
                XCTAssertEqual(try proof.code(from: callback, configuration: config), "short")
                let relative = try XCTUnwrap(URL(string: query + suffix, relativeTo: URL(string: endpoint)!))
                XCTAssertEqual(try proof.code(from: relative, configuration: config), "short")
            }
        }
    }

    func testLoginFragmentCannotSupplyOrOverrideCallbackAuthentication() throws {
        let proof = RequestLoginChallenge(state: String(repeating: "s", count: 43), verifier: String(repeating: "v", count: 43))
        let config = RequestLoginConfiguration(clientID: "Iv1.identity-only",
            redirectURI: "https://control.example/v1/request-auth/callback")
        for endpoint in ["ryp0-request://oauth/callback", config.redirectURI] {
            for suffix in ["#", "#_", "#_=_"] {
                for query in ["?state=wrong&code=short", "?state=" + proof.state, "?code=short",
                    "?state=" + proof.state + "&code=first&code=second",
                    "?state=" + proof.state + "&state=" + proof.state + "&code=short"] {
                    XCTAssertThrowsError(try proof.code(from: URL(string: endpoint + query + suffix)!, configuration: config))
                }
            }
            for suffix in ["#state=" + proof.state + "&code=short", "#code=other", "#access_token=synthetic",
                "#id_token=synthetic", "#error=access_denied", "#_=_&code=other", "#%25255F%253D%255F"] {
                XCTAssertThrowsError(try proof.code(from: URL(string: endpoint + suffix)!, configuration: config))
                XCTAssertThrowsError(try proof.code(from: URL(string: endpoint + "?state=" + proof.state + "&code=short" + suffix)!, configuration: config))
            }
        }
        for endpoint in ["ryp0-request://wrong/callback", "ryp0-request://oauth:443/callback", "ryp0-request://user@oauth/callback",
            "https://attacker.example/v1/request-auth/callback", "https://control.example/v1/invalid/auth/callback"] {
            XCTAssertThrowsError(try proof.code(from: URL(string: endpoint + "?state=" + proof.state + "&code=short#_=_")!, configuration: config))
        }
    }

    func testHTTPSCallbackMustMatchTheConfiguredRequesterEndpointAndProof() throws {
        let proof = RequestLoginChallenge(state: String(repeating: "s", count: 43), verifier: String(repeating: "v", count: 43))
        let config = try RequestLoginConfiguration(clientID: "Iv1.identity-only",
            redirectURI: "https://control.example/v1/request-auth/callback")
            .validated(for: URL(string: "https://control.example")!)
        let query = "?state=" + proof.state + "&code=short"
        let callback = URL(string: config.redirectURI + query)!
        XCTAssertEqual(try proof.code(from: callback, configuration: config), "short")
        XCTAssertThrowsError(try proof.code(from: callback), "HTTPS needs the configuration of this attempt")
        let relative = URL(string: query, relativeTo: URL(string: config.redirectURI)!)!
        XCTAssertEqual(try proof.code(from: relative, configuration: config), "short")
        for value in [
            "https://attacker.example/v1/request-auth/callback" + query,
            "https://control.example.evil.test/v1/request-auth/callback" + query,
            "https://control.example:443/v1/request-auth/callback" + query,
            "https://control.example/v1/invalid/auth/callback" + query,
            "https://control.example/v1/request-auth/callback/" + query,
            "https://user@control.example/v1/request-auth/callback" + query,
            config.redirectURI + query + "#fragment",
            config.redirectURI + query + "&state=" + proof.state,
            config.redirectURI + query + "&code=other",
            config.redirectURI + "?state=wrong&code=short",
            "http://control.example/v1/request-auth/callback" + query,
        ] {
            XCTAssertThrowsError(try proof.code(from: URL(string: value)!, configuration: config))
        }
    }

    func testNativeCallbackStillRejectsChangedRoutesCredentialsPortsFragmentsAndProof() throws {
        let proof = RequestLoginChallenge(state: String(repeating: "s", count: 43), verifier: String(repeating: "v", count: 43))
        let query = "?state=" + proof.state + "&code=short"
        for value in [
            "ryp0-request://wrong/callback" + query,
            "ryp0-request://oauth/wrong" + query,
            "ryp0-request://oauth:443/callback" + query,
            "ryp0-request://user:password@oauth/callback" + query,
            "ryp0-request://oauth/callback" + query + "#fragment",
            "ryp0-request:/oauth/callback" + query,
            "ryp0-invalid://oauth/callback" + query,
            "ryp0-request://oauth/callback?state=wrong&code=short",
            "ryp0-request://oauth/callback?state=" + proof.state,
            "ryp0-request://oauth/callback?code=short",
            "ryp0-request://oauth/callback" + query + "&state=" + proof.state,
            "ryp0-request://oauth/callback" + query + "&code=other",
        ] {
            XCTAssertThrowsError(try proof.code(from: URL(string: value)!))
        }
        let relativeToForeignBase = URL(string: query, relativeTo: URL(string: "ryp0-request://wrong/callback")!)!
        XCTAssertThrowsError(try proof.code(from: relativeToForeignBase))
    }

    func testCallbackDiagnosticsNeverRevealCodesStateOrVerifier() throws {
        let proof = RequestLoginChallenge(state: "synthetic-private-state", verifier: "synthetic-private-verifier")
        let url = URL(string: "ryp0-request://wrong/callback?state=synthetic-private-state&code=synthetic-private-code")!
        do {
            _ = try proof.code(from: url)
            XCTFail("Unexpected route must be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("RQ-CB-HOST"))
            for secret in [proof.state, proof.verifier, "synthetic-private-code", url.absoluteString] {
                XCTAssertFalse(error.localizedDescription.contains(secret))
            }
        }
    }

    func testInvalidExpiredAndBannedCredentialsCannotSend() async throws {
        let session = HTTPStubURLProtocol.session { _ in XCTFail("Rejected before network access"); return (200, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppRequestClient(session: session, baseURL: "https://control.example")
        for token in ["ghu_synthetic", "ghp_synthetic", "ryp0cs_" + String(repeating: "a", count: 64)] {
            do { _ = try await client.submit(submission, requester: credential(token: token)); XCTFail("Wrong capability") }
            catch AppRequestError.signInRequired {}
        }
        do { _ = try await client.submit(submission, requester: credential(expiresAt: .distantPast)); XCTFail("Expired") }
        catch AppRequestError.signInRequired {}
        do { _ = try await client.submit(submission, requester: credential(banned: true)); XCTFail("Banned") }
        catch AppRequestError.requestsBlocked {}
    }
    func testRetryKeysAreIsolatedPerGitHubAccount() async throws {
        var keys: [String] = []
        let session = HTTPStubURLProtocol.session { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ryp0rq_" + String(repeating: "a", count: 64))
            keys.append(try XCTUnwrap(request.value(forHTTPHeaderField: "Idempotency-Key")))
            throw URLError(.networkConnectionLost)
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppRequestClient(session: session, baseURL: "https://control.example", retryStore: MemoryAppRequestRetryStore())
        for id in ["12345", "99999", "12345"] {
            do { _ = try await client.submit(submission, requester: credential(id: id)); XCTFail("Lost response") } catch is URLError {}
        }
        XCTAssertNotEqual(keys[0], keys[1]); XCTAssertEqual(keys[0], keys[2])
    }
    func testAuthExchangeAcceptsOnlyRequestCapabilityAndNoAdminOrGitHubToken() async throws {
        for token in ["ryp0rq_" + String(repeating: "b", count: 64), "ghu_synthetic", "ryp0cs_" + String(repeating: "b", count: 64)] {
            let session = HTTPStubURLProtocol.session { request in
                XCTAssertEqual(request.url?.path, "/v1/request-auth/token")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                return (200, try JSONSerialization.data(withJSONObject: ["session_token": token, "expires_in": 86_400,
                    "user": ["id": "12345", "login": "example", "banned": false]]))
            }
            defer { HTTPStubURLProtocol.release(session) }
            do {
                let saved = try await RequestUserAuthClient(session: session, baseURL: "https://control.example").exchange(code: "short", verifier: String(repeating: "v", count: 43))
                XCTAssertTrue(token.hasPrefix("ryp0rq_")); XCTAssertEqual(saved.user.id, "12345")
            } catch AppRequestError.invalidResponse { XCTAssertFalse(token.hasPrefix("ryp0rq_")) }
        }
    }

    @MainActor func testRefreshIgnoresCancellationAndCanRetry() async {
        let cancellations: [Error] = [CancellationError(), URLError(.cancelled),
                                     NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)]
        for cancellation in cancellations {
            let saved = credential()
            let store = MemoryRequestUserCredentialStore(saved)
            var calls = 0
            let session = RequestUserSession(store: store) { token in
                XCTAssertEqual(token, saved.sessionToken)
                calls += 1
                if calls == 1 { throw cancellation }
                return saved.user
            }
            await session.refresh()
            XCTAssertNil(session.error)
            XCTAssertEqual(session.credential?.sessionToken, saved.sessionToken)
            XCTAssertTrue(session.canSubmit)
            XCTAssertEqual(store.writes, 0)
            XCTAssertEqual(store.deletions, 0)

            await session.refresh()
            XCTAssertEqual(calls, 2, "Cancellation must release the refresh lock for the next visit")
            XCTAssertEqual(store.writes, 1)
            XCTAssertNil(session.error)
        }
    }

    @MainActor func testCancelledRefreshCannotPersistALateSuccess() async {
        let saved = credential()
        let store = MemoryRequestUserCredentialStore(saved)
        let pending = PendingRequestUserIdentity()
        let session = RequestUserSession(store: store) { _ in try await pending.read() }
        let refresh = Task { await session.refresh() }
        await pending.waitUntilStarted()
        refresh.cancel()
        // Model a transport that completes despite its caller being cancelled.
        pending.complete(.success(RequestUserIdentity(id: saved.user.id, login: "changed", banned: true)))
        await refresh.value
        XCTAssertEqual(session.credential?.user, saved.user)
        XCTAssertTrue(session.canSubmit)
        XCTAssertEqual(store.writes, 0)
        XCTAssertEqual(store.deletions, 0)
        XCTAssertNil(session.error)
    }

    @MainActor func testCancelledRefreshCannotShowLateFailuresOrSignOut() async {
        let failures: [Error] = [AppRequestError.signInRequired, URLError(.notConnectedToInternet)]
        for failure in failures {
            let store = MemoryRequestUserCredentialStore(credential())
            let pending = PendingRequestUserIdentity()
            let session = RequestUserSession(store: store) { _ in try await pending.read() }
            let refresh = Task { await session.refresh() }
            await pending.waitUntilStarted()
            refresh.cancel()
            pending.complete(.failure(failure))
            await refresh.value
            XCTAssertTrue(session.canSubmit)
            XCTAssertEqual(store.deletions, 0)
            XCTAssertNil(session.error)
        }
    }

    @MainActor func testRealRefreshErrorIsVisibleAndSuccessClearsIt() async {
        let saved = credential()
        let store = MemoryRequestUserCredentialStore(saved)
        var calls = 0
        let session = RequestUserSession(store: store) { _ in
            calls += 1
            if calls == 1 { throw URLError(.notConnectedToInternet) }
            return saved.user
        }
        await session.refresh()
        XCTAssertNotNil(session.error, "Real network failures must not be hidden")
        XCTAssertTrue(session.canSubmit)
        XCTAssertEqual(store.deletions, 0)
        await session.refresh()
        XCTAssertNil(session.error, "A successful current-session check must clear a stale error")
        XCTAssertEqual(store.writes, 1)
    }

    @MainActor func testCurrentSessionUnauthorizedRefreshClearsCredential() async {
        let store = MemoryRequestUserCredentialStore(credential())
        let session = RequestUserSession(store: store) { _ in throw AppRequestError.signInRequired }
        await session.refresh()
        XCTAssertNil(session.credential)
        XCTAssertFalse(session.canSubmit)
        XCTAssertEqual(store.deletions, 1)
        XCTAssertNil(session.error)
    }

    @MainActor func testObsoleteRefreshFailureAfterSessionClearsIsIgnored() async {
        let failures: [Error] = [AppRequestError.signInRequired, URLError(.notConnectedToInternet)]
        for failure in failures {
            let store = MemoryRequestUserCredentialStore(credential())
            let pending = PendingRequestUserIdentity()
            let session = RequestUserSession(store: store) { _ in try await pending.read() }
            let refresh = Task { await session.refresh() }
            await pending.waitUntilStarted()
            session.invalidate()
            pending.complete(.failure(failure))
            await refresh.value
            XCTAssertNil(session.credential)
            XCTAssertNil(session.error, "An old request must not poison the current account state")
            XCTAssertEqual(store.deletions, 1, "An obsolete 401 must not clear a session again")
        }
    }

    @MainActor func testAlreadyCancelledRefreshDoesNotReadIdentity() async {
        let store = MemoryRequestUserCredentialStore(credential())
        var calls = 0
        let session = RequestUserSession(store: store) { _ in
            calls += 1
            return RequestUserIdentity(id: "12345", login: "example")
        }
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await session.refresh()
        }.value
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(session.canSubmit)
        XCTAssertNil(session.error)
    }
}

@MainActor

// MARK: - Memory Request User Credential Store

private final class MemoryRequestUserCredentialStore: RequestUserCredentialStoring {
    private var saved: RequestUserCredential?
    private(set) var writes = 0
    private(set) var deletions = 0
    init(_ credential: RequestUserCredential) { saved = credential }

    // MARK: - Fixtures and helpers

    func read() -> RequestUserCredential? { saved }
    func save(_ credential: RequestUserCredential) { saved = credential; writes += 1 }
    func delete() { saved = nil; deletions += 1 }
}

@MainActor

// MARK: - Pending Request User Identity

private final class PendingRequestUserIdentity {
    private var response: CheckedContinuation<RequestUserIdentity, Error>?
    private var started: CheckedContinuation<Void, Never>?
    func read() async throws -> RequestUserIdentity {
        try await withCheckedThrowingContinuation { continuation in
            response = continuation
            started?.resume(); started = nil
        }
    }
    func waitUntilStarted() async {
        if response != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func complete(_ result: Result<RequestUserIdentity, Error>) {
        let continuation = response; response = nil
        continuation?.resume(with: result)
    }
}
