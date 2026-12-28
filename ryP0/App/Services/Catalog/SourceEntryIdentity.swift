import CryptoKit
import Foundation

// MARK: - Stable source-entry identity

/// Shared with the importer: distinguish source entries, not just IPA bundles.
enum SourceEntryIdentity {
    static func selector(bundleID: String, name: String, developer: String,
                         githubURL: String? = nil, catalogID: String? = nil,
                         downloadURL: String? = nil) -> String {
        func clean(_ value: String?) -> String { (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var origin = ""
        if let url = URL(string: downloadURL ?? ""), let host = url.host?.lowercased() {
            let parts = url.pathComponents.filter { $0 != "/" }
            if ["github.com", "www.github.com"].contains(host), parts.count >= 2 {
                origin = "github.com/" + parts.prefix(2).joined(separator: "/").lowercased()
            } else { origin = host }
        }
        let fields = clean(catalogID).isEmpty
            ? [clean(bundleID), clean(name), clean(developer), clean(githubURL), origin]
            : ["id", clean(catalogID)]
        let digest = SHA256.hash(data: Data(fields.joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "entry-" + digest
    }

    static func catalogID(in object: [String: Any]) -> String? {
        object["catalogID"] as? String ?? object["bundleIdentifier"] as? String
    }
}
