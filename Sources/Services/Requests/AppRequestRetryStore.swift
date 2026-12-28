import Foundation
import Security

// MARK: - Idempotent request retry capabilities

/// A retry key is a private capability, not a hash of guessable request text.
/// Persist it before sending so a lost response can safely be retried after restart.
protocol AppRequestRetryStoring: Sendable {
    func key(for fingerprint: String) throws -> String
    func acknowledge(_ key: String, for fingerprint: String) throws
}

enum AppRequestRetryError: LocalizedError {
    case unavailable
    var errorDescription: String? { String(localized: "Could not securely save this request for retry. Unlock the device and try again.") }
}

struct DeviceAppRequestRetryStore: AppRequestRetryStoring {
    private static let lock = NSLock()
    private static let service = (Bundle.main.bundleIdentifier ?? "ryp0") + ".request-retries-v2"

    private func query(_ fingerprint: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: fingerprint]
    }

    func key(for fingerprint: String) throws -> String {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if let existing = try read(fingerprint) { return existing }
        let key = try Self.randomKey()
        var item = query(fingerprint)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw AppRequestRetryError.unavailable }
        return key
    }

    func acknowledge(_ key: String, for fingerprint: String) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard try read(fingerprint) == key else { return }
        let status = SecItemDelete(query(fingerprint) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AppRequestRetryError.unavailable }
    }

    private func read(_ fingerprint: String) throws -> String? {
        var item = query(fingerprint)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8),
              key.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
            throw AppRequestRetryError.unavailable
        }
        return key
    }

    static func randomKey() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw AppRequestRetryError.unavailable
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Injectable in-memory storage for isolated offline tests, never used by shared.
final class MemoryAppRequestRetryStore: AppRequestRetryStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: String] = [:]

    func key(for fingerprint: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        if let key = keys[fingerprint] { return key }
        let key = try DeviceAppRequestRetryStore.randomKey()
        keys[fingerprint] = key
        return key
    }

    func acknowledge(_ key: String, for fingerprint: String) {
        lock.lock()
        defer { lock.unlock() }
        if keys[fingerprint] == key { keys.removeValue(forKey: fingerprint) }
    }
}
