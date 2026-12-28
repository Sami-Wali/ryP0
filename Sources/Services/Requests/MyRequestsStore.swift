import Combine
import Foundation
import Security

// MARK: - Private request history

/// Receipts are read-only capabilities. Keep them in the device Keychain,
/// never in URLs, logs or the catalog. No GitHub sign-in is required.
@MainActor
final class MyRequestsStore: ObservableObject {
    static let shared = MyRequestsStore()
    @Published private(set) var requests: [SavedAppRequest] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var error: String?
    private var lastAttempt: Date?
    private var didLoadHistory = false
    private var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "ryp0") + ".request-receipts",
         kSecAttrAccount as String: "history"]
    }

    init() { _ = loadHistoryIfNeeded() }

    // MARK: - Keychain history restoration

    /// Never overwrite unknown existing receipts after a locked-device or
    /// decoding failure. Retry loading before recording any new receipt.
    private func loadHistoryIfNeeded() -> Bool {
        if didLoadHistory { return true }
        var query = keychainQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            do {
                requests = try JSONDecoder().decode([SavedAppRequest].self, from: data)
                didLoadHistory = true
                return true
            } catch { self.error = String(localized: "Could not read saved request receipts. Existing history has not been replaced.") }
        } else if status == errSecItemNotFound {
            didLoadHistory = true
            return true
        } else { error = String(localized: "Request history is unavailable while this device is locked. Existing history has not been replaced.") }
        return false
    }

    // MARK: - Receipt recording and status refresh

    @discardableResult
    func record(submission: AppRequestSubmission, receipt: AppRequestReceipt) -> Bool {
        guard loadHistoryIfNeeded() else { return false }
        if let index = requests.firstIndex(where: { $0.id == receipt.id }) {
            if let token = receipt.trackingToken { requests[index].trackingToken = token }
        } else {
            requests.insert(SavedAppRequest(id: receipt.id, name: submission.name, category: submission.category,
                                            submittedAt: Date(), trackingToken: receipt.trackingToken,
                                            status: "pending"), at: 0)
        }
        return save()
    }

    func refresh() async {
        guard loadHistoryIfNeeded() else { return }
        guard !isRefreshing, lastAttempt.map({ Date().timeIntervalSince($0) >= 60 }) ?? true else { return }
        lastAttempt = Date()
        isRefreshing = true
        error = nil
        defer { isRefreshing = false; _ = save() }
        for request in requests {
            guard !Task.isCancelled else { return }
            guard let token = request.trackingToken else { continue }
            do {
                let result = try await AppRequestClient.shared.status(trackingToken: token)
                guard result.id == request.id else { throw AppRequestError.invalidResponse }
                if let index = requests.firstIndex(where: { $0.id == result.id }) {
                    requests[index].status = result.status
                    requests[index].reason = result.reason
                    requests[index].checkedAt = Date()
                }
            } catch { self.error = String(localized: "Some statuses could not refresh. Showing the last saved status. \(error.localizedDescription)") }
        }
    }

    // MARK: - Keychain persistence

    private func save() -> Bool {
        guard didLoadHistory else { return false }
        do {
            let data = try JSONEncoder().encode(requests)
            let update = [kSecValueData as String: data]
            var result = SecItemUpdate(keychainQuery as CFDictionary, update as CFDictionary)
            if result == errSecItemNotFound {
                var query = keychainQuery
                query[kSecValueData as String] = data
                query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                result = SecItemAdd(query as CFDictionary, nil)
            }
            guard result == errSecSuccess else {
                error = String(localized: "Request received, but its receipt could not be saved on this device. Retry the same request to recover it.")
                return false
            }
            return true
        } catch {
            self.error = String(localized: "Request received, but its receipt could not be saved on this device. Retry the same request to recover it.")
            return false
        }
    }
}
