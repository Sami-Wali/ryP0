import CryptoKit
import Foundation

// MARK: - Public request API

actor AppRequestClient {
    static let shared = AppRequestClient()
    private let session: URLSession
    private let baseURL: URL?
    private let recordsHistory: Bool
    private let retryStore: any AppRequestRetryStoring
    private let receiptRecorder: (@Sendable (AppRequestSubmission, AppRequestReceipt) async -> Bool)?
    nonisolated let isConfigured: Bool

    // MARK: - API configuration

    init(session: URLSession? = nil,
         baseURL: String? = Bundle.main.object(forInfoDictionaryKey: "ControlAPIURL") as? String,
         retryStore: any AppRequestRetryStoring = DeviceAppRequestRetryStore(),
         receiptRecorder: (@Sendable (AppRequestSubmission, AppRequestReceipt) async -> Bool)? = nil) {
        let url = CatalogClient.secureURL(baseURL)
        self.baseURL = url?.query == nil && url?.fragment == nil ? url : nil
        self.isConfigured = self.baseURL != nil
        self.recordsHistory = session == nil && baseURL == Bundle.main.object(forInfoDictionaryKey: "ControlAPIURL") as? String
        self.session = session ?? URLSession(configuration: .ephemeral, delegate: RequestRedirectPolicy(), delegateQueue: nil)
        self.retryStore = retryStore
        self.receiptRecorder = receiptRecorder
    }

    // MARK: - Authenticated request submission

    @discardableResult
    func submit(_ submission: AppRequestSubmission, requester: RequestUserCredential) async throws -> AppRequestReceipt {
        guard isConfigured else { throw AppRequestError.unavailable }
        let normalized = try submission.validated(requireSelectedApp: true)
        guard requester.isValid else { throw AppRequestError.signInRequired }
        guard !requester.user.banned else { throw AppRequestError.requestsBlocked(String(localized: "This GitHub account is blocked from sending app requests.")) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let body = try encoder.encode(normalized)
        // Bind local retry storage to both the normalized body and service origin.
        // Only the random key, never this predictable fingerprint, is sent.
        let scope = Data((baseURL!.absoluteString + "\n" + requester.user.id + "\n").utf8) + body
        let fingerprint = SHA256.hash(data: scope).map { String(format: "%02x", $0) }.joined()
        let idempotencyKey = try retryStore.key(for: fingerprint)
        let responseData = try await send(path: "/v1/app-requests", method: "POST", body: body,
                                          idempotencyKey: idempotencyKey, requestTracking: true, requestToken: requester.sessionToken)
        guard let result = try? JSONDecoder().decode(RequestCreated.self, from: responseData),
              result.request.id > 0 else { throw AppRequestError.invalidResponse }
        let receipt = AppRequestReceipt(id: result.request.id, duplicate: result.duplicate == true,
                                        trackingToken: result.trackingToken.flatMap {
                                            $0.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil ? $0 : nil
                                        })
        var receiptPersisted = true
        if let receiptRecorder { receiptPersisted = await receiptRecorder(normalized, receipt) }
        else if recordsHistory { receiptPersisted = await MyRequestsStore.shared.record(submission: normalized, receipt: receipt) }
        // Failure to clean up must not turn an already accepted request into an error.
        // Retaining the same capability is safe and prevents accidental duplicates.
        if receiptPersisted, receipt.trackingToken != nil {
            try? retryStore.acknowledge(idempotencyKey, for: fingerprint)
        }
        return receipt
    }

    // MARK: - Private receipt status

    func status(trackingToken: String) async throws -> RequestTrackingStatus {
        guard trackingToken.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
            throw AppRequestError.invalidResponse
        }
        let data = try await send(path: "/v1/app-requests/status", method: "POST",
                                  body: JSONEncoder().encode(["trackingToken": trackingToken]))
        return try JSONDecoder().decode(RequestTrackingStatus.self, from: data)
    }

    // MARK: - Bounded authenticated HTTP transport

    private func send(path: String, method: String, body: Data?,
                      idempotencyKey: String? = nil, requestTracking: Bool = false, requestToken: String? = nil) async throws -> Data {
        // Closed list: request-only capabilities cannot enable any admin route.
        guard ["/v1/app-requests", "/v1/app-requests/status"].contains(path), method == "POST" else {
            throw AppRequestError.invalidResponse
        }
        guard let baseURL,
              let endpoint = URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw AppRequestError.unavailable
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let idempotencyKey { request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
        if requestTracking { request.setValue("v2", forHTTPHeaderField: "X-Request-Tracking") }
        if path == "/v1/app-requests" {
            guard let requestToken, RequestUserCredential.isRequestToken(requestToken) else { throw AppRequestError.signInRequired }
            request.setValue("Bearer " + requestToken, forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https",
              http.url == endpoint, data.count <= 1_000_000 else { throw AppRequestError.invalidResponse }
        if http.statusCode == 429 {
            let delay = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            throw AppRequestError.rateLimited(min(86_400, max(1, delay)))
        }
        if http.statusCode == 401 { throw AppRequestError.signInRequired }
        if path == "/v1/app-requests", http.statusCode == 403 {
            let failure = try? JSONDecoder().decode(RequestFailure.self, from: data)
            throw AppRequestError.requestsBlocked(failure?.error ?? String(localized: "This GitHub account cannot send app requests."))
        }
        guard (200..<300).contains(http.statusCode) else {
            let failure = try? JSONDecoder().decode(RequestFailure.self, from: data)
            throw AppRequestError.rejected(failure?.error ?? String(localized: "Request failed (HTTP \(http.statusCode))."))
        }
        return data
    }
}

// MARK: - API response payloads

struct RequestCreated: Decodable {
    struct Created: Decodable { let id: Int }
    let request: Created
    let duplicate: Bool?
    let trackingToken: String?
}

// MARK: - Redirect policy

final class RequestRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Request/receipt capabilities must never follow even same-host redirects.
        completionHandler(nil)
    }
}

struct RequestFailure: Decodable {
    let error: String?
}
