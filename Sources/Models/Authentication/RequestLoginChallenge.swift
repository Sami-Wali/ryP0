import CryptoKit
import Foundation
import Security

// MARK: - Request login challenge

struct RequestLoginConfiguration: Decodable {
    let clientID: String
    let redirectURI: String

    func validated(for baseURL: URL) throws -> Self {
        guard clientID.range(of: "^[A-Za-z0-9_.-]{10,100}$", options: .regularExpression) != nil,
              let redirect = CatalogClient.secureURL(redirectURI), redirect.host == baseURL.host,
              redirect.port == baseURL.port, redirect.path == "/v1/request-auth/callback",
              redirect.query == nil, redirect.fragment == nil else { throw AppRequestError.invalidResponse }
        return self
    }
}

// MARK: - PKCE challenge and callback validation

struct RequestLoginChallenge {
    let state: String
    let verifier: String
    init() throws {
        func random() throws -> String {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                throw AppRequestError.invalidResponse
            }
            return Self.base64url(Data(bytes))
        }
        state = try random(); verifier = try random()
    }
    init(state: String, verifier: String) { self.state = state; self.verifier = verifier }
    func authorizationURL(_ config: RequestLoginConfiguration) -> URL {
        var url = URLComponents(string: "https://github.com/login/oauth/authorize")!
        url.queryItems = [URLQueryItem(name: "client_id", value: config.clientID),
                         URLQueryItem(name: "redirect_uri", value: config.redirectURI),
                         URLQueryItem(name: "state", value: state),
                         URLQueryItem(name: "code_challenge", value: Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))),
                         URLQueryItem(name: "code_challenge_method", value: "S256"),
                         URLQueryItem(name: "prompt", value: "select_account")]
        return url.url!
    }
    func code(from url: URL, configuration: RequestLoginConfiguration? = nil) throws -> String {
        // Foundation may represent a callback relative to a base URL. Validate
        // the resolved destination, not the incomplete relative representation.
        guard let parts = URLComponents(url: url.absoluteURL, resolvingAgainstBaseURL: true) else {
            throw callbackFailure("URL")
        }
        guard parts.user == nil, parts.password == nil else { throw callbackFailure("CREDENTIALS") }
        switch parts.scheme?.lowercased() {
        case "ryp0-request":
            guard parts.host?.lowercased() == "oauth" else { throw callbackFailure("HOST") }
            guard parts.path == "/callback" else { throw callbackFailure("PATH") }
            guard parts.port == nil else { throw callbackFailure("PORT") }
        case "https":
            // Also support the exact service callback configured for this
            // sign-in attempt. A different origin or route is never eligible.
            guard let configuration,
                  let expected = URLComponents(string: configuration.redirectURI),
                  expected.scheme?.lowercased() == "https",
                  expected.user == nil, expected.password == nil,
                  expected.query == nil, expected.fragment == nil,
                  expected.path == "/v1/request-auth/callback",
                  let expectedHost = expected.host, !expectedHost.isEmpty,
                  parts.host?.lowercased() == expectedHost.lowercased(),
                  parts.port == expected.port, parts.path == expected.path else {
                throw callbackFailure("HTTPS")
            }
        default:
            throw callbackFailure("SCHEME")
        }
        guard OAuthCallbackFragment.isAllowed(parts.fragment) else { throw callbackFailure("FRAGMENT") }
        let items = parts.queryItems ?? []
        guard items.filter({ $0.name == "state" }).count == 1,
              items.first(where: { $0.name == "state" })?.value == state else { throw callbackFailure("STATE") }
        if items.contains(where: { $0.name == "error" }) { throw AppRequestError.rejected(String(localized: "GitHub sign-in was declined.")) }
        guard items.filter({ $0.name == "code" }).count == 1, let code = items.first(where: { $0.name == "code" })?.value,
              code.range(of: "^[A-Za-z0-9_-]{1,512}$", options: .regularExpression) != nil else { throw callbackFailure("CODE") }
        return code
    }
    private func callbackFailure(_ reason: String) -> AppRequestError {
        // Never include a callback URL, authorization code, state, or verifier.
        AppRequestError.rejected(String(localized: "The sign-in callback could not be verified. Try again. (RQ-CB-\(reason))"))
    }
    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
