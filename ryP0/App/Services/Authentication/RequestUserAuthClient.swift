import Foundation

// MARK: - Request authentication API

actor RequestUserAuthClient {
    static let shared = RequestUserAuthClient()
    private let baseURL: URL?
    private let session: URLSession

    // MARK: - API configuration

    init(session: URLSession? = nil, baseURL: String? = Bundle.main.object(forInfoDictionaryKey: "ControlAPIURL") as? String) {
        let url = CatalogClient.secureURL(baseURL)
        self.baseURL = url?.query == nil && url?.fragment == nil ? url : nil
        self.session = session ?? URLSession(configuration: .ephemeral, delegate: RequestAuthRedirectPolicy(), delegateQueue: nil)
    }

    // MARK: - Login configuration and token exchange

    func configuration() async throws -> RequestLoginConfiguration {
        guard let baseURL else { throw AppRequestError.unavailable }
        return try JSONDecoder().decode(RequestLoginConfiguration.self, from: await send("config")).validated(for: baseURL)
    }
    func exchange(code: String, verifier: String) async throws -> RequestUserCredential {
        struct Result: Decodable {
            let session_token: String
            let expires_in: Int
            let user: RequestUserIdentity
        }
        let data = try await send("token", body: ["code": code, "code_verifier": verifier])
        let result = try JSONDecoder().decode(Result.self, from: data)
        guard RequestUserCredential.isRequestToken(result.session_token), (300...86_400).contains(result.expires_in),
              result.user.isValid else { throw AppRequestError.invalidResponse }
        return RequestUserCredential(sessionToken: result.session_token,
                                     expiresAt: Date().addingTimeInterval(TimeInterval(result.expires_in)), user: result.user)
    }

    // MARK: - Session identity and revocation

    func identity(_ token: String) async throws -> RequestUserIdentity {
        struct Result: Decodable { let user: RequestUserIdentity }
        let result = try JSONDecoder().decode(Result.self, from: await send("me", token: token))
        guard result.user.isValid else { throw AppRequestError.invalidResponse }
        return result.user
    }
    func logout(_ token: String) async throws { _ = try await send("logout", body: [:], token: token) }

// MARK: - Request-only authenticated HTTP transport

    private func send(_ action: String, body: [String: String]? = nil, token: String? = nil) async throws -> Data {
        guard ["config", "token", "me", "logout"].contains(action), let baseURL,
              let url = URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/request-auth/" + action) else {
            throw AppRequestError.unavailable
        }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token {
            guard RequestUserCredential.isRequestToken(token) else { throw AppRequestError.signInRequired }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, data.count <= 65_536 else { throw AppRequestError.invalidResponse }
        if http.statusCode == 401 { throw AppRequestError.signInRequired }
        guard (200..<300).contains(http.statusCode) else {
            struct Failure: Decodable { let error: String }
            throw AppRequestError.rejected((try? JSONDecoder().decode(Failure.self, from: data).error) ?? String(localized: "GitHub sign-in is temporarily unavailable."))
        }
        return data
    }
}

// MARK: - Redirect rejection

private final class RequestAuthRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
