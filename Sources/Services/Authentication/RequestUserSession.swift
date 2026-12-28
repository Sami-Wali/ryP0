import AuthenticationServices
import Combine
import Foundation
import Security
import UIKit

// MARK: - Request authentication session

@MainActor
protocol RequestUserCredentialStoring {
    func read() -> RequestUserCredential?
    func save(_ credential: RequestUserCredential) throws
    func delete()
}

// MARK: - Device Keychain credential store

@MainActor
private struct DeviceRequestUserCredentialStore: RequestUserCredentialStoring {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "ryp0") + ".request-sign-in",
         kSecAttrAccount as String: "requester"]
    }
    func read() -> RequestUserCredential? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(RequestUserCredential.self, from: data)
    }
    func delete() { SecItemDelete(query as CFDictionary) }
    func save(_ credential: RequestUserCredential) throws {
        let data = try JSONEncoder().encode(credential)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query; item.merge(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AppRequestError.rejected(String(localized: "Could not save sign-in securely on this device.")) }
    }
}

// MARK: - Published sign-in state

@MainActor
final class RequestUserSession: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = RequestUserSession()
    @Published private(set) var credential: RequestUserCredential?
    @Published private(set) var isSigningIn = false
    @Published private(set) var error: String?
    private var browser: ASWebAuthenticationSession?
    private var loginID: UUID?
    private var completion: ((Result<URL, Error>) -> Void)?
    private var refreshing = false
    private let store: any RequestUserCredentialStoring
    private let readIdentity: @MainActor (String) async throws -> RequestUserIdentity

    var canSubmit: Bool { credential?.isValid == true && credential?.user.banned == false }

    // MARK: - Initialization

    override convenience init() {
        self.init(store: DeviceRequestUserCredentialStore())
    }
    init(store: any RequestUserCredentialStoring,
         readIdentity: @escaping @MainActor (String) async throws -> RequestUserIdentity = {
             try await RequestUserAuthClient.shared.identity($0)
         }) {
        self.store = store
        self.readIdentity = readIdentity
        super.init()
        if let saved = store.read(), saved.isValid {
            credential = saved
        }
    }

    // MARK: - Sign-in and session refresh

    func signIn() async {
        guard !isSigningIn else { return }
        isSigningIn = true; error = nil
        defer { isSigningIn = false }
        do {
            let challenge = try RequestLoginChallenge()
            let config = try await RequestUserAuthClient.shared.configuration()
            let callback = try await authenticate(challenge.authorizationURL(config))
            let saved = try await RequestUserAuthClient.shared.exchange(
                code: challenge.code(from: callback, configuration: config), verifier: challenge.verifier)
            try Task.checkCancellation()
            try store.save(saved)
            credential = saved; error = nil
        } catch {
            let ns = error as NSError
            if !Task.isCancelled, !Self.isCancellation(error),
               ns.domain != ASWebAuthenticationSessionErrorDomain || ns.code != ASWebAuthenticationSessionError.Code.canceledLogin.rawValue {
                self.error = error.localizedDescription
            }
        }
    }
    func refresh() async {
        guard !Task.isCancelled, !refreshing, let saved = credential else { return }
        guard saved.isValid else { clear(); return }
        refreshing = true
        defer { refreshing = false }
        do {
            let identity = try await readIdentity(saved.sessionToken)
            try Task.checkCancellation()
            guard credential?.sessionToken == saved.sessionToken, identity.id == saved.user.id else { return }
            var updated = saved; updated.user = identity
            try store.save(updated); credential = updated; error = nil
        } catch {
            // Disappearing SwiftUI tasks cancel their network requests normally.
            // They must neither show an error nor invalidate a valid sign-in.
            guard !Task.isCancelled, !Self.isCancellation(error),
                  credential?.sessionToken == saved.sessionToken else { return }
            if case AppRequestError.signInRequired = error { clear() }
            else { self.error = error.localizedDescription }
        }
    }

    // MARK: - Sign-out and invalidation

    func signOut() async {
        let token = credential?.sessionToken
        clear()
        if let token { try? await RequestUserAuthClient.shared.logout(token) }
    }
    func invalidate() { clear() }
    private func clear() { credential = nil; error = nil; store.delete() }
    private static func isCancellation(_ error: Error) -> Bool {
        let ns = error as NSError
        return error is CancellationError || (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled)
    }

    // MARK: - Web authentication presentation

    private func authenticate(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let id = UUID(); loginID = id
            completion = { continuation.resume(with: $0) }
            let handler: (URL?, Error?) -> Void = { [weak self] url, error in
                Task { @MainActor in
                    guard let self, self.loginID == id else { return }
                    if let error { self.finish(.failure(error)) }
                    else if let url { self.finish(.success(url)) }
                    else { self.finish(.failure(AppRequestError.invalidResponse)) }
                }
            }
            let session: ASWebAuthenticationSession
            if #available(iOS 17.4, *) {
                session = ASWebAuthenticationSession(url: url, callback: .customScheme("ryp0-request"), completionHandler: handler)
            } else {
                session = ASWebAuthenticationSession(url: url, callbackURLScheme: "ryp0-request", completionHandler: handler)
            }
            session.presentationContextProvider = self
            // Reuse the browser's saved sign-ins inside the system sheet.
            // The authorization URL still asks GitHub to show its account picker.
            session.prefersEphemeralWebBrowserSession = false
            browser = session
            if !session.start() { finish(.failure(AppRequestError.invalidResponse)) }
        }
    }
    func cancelSignIn() {
        let active = browser
        finish(.failure(NSError(domain: ASWebAuthenticationSessionErrorDomain,
                               code: ASWebAuthenticationSessionError.Code.canceledLogin.rawValue)))
        active?.cancel()
    }
    private func finish(_ result: Result<URL, Error>) {
        let pending = completion; completion = nil; browser = nil; loginID = nil
        pending?(result)
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
