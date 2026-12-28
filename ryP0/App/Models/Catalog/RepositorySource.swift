import Foundation

// MARK: - Configured catalog source

struct RepositorySource: Codable, Identifiable, Sendable, Equatable {
    static let builtIn = RepositorySource(
        id: "ryp0-default",
        name: "ryP0",
        url: "https://raw.githubusercontent.com/Sami-Wali/ryP0-repository/main/repo.json",
        iconURL: nil,
        isBuiltIn: true
    )

    let id: String
    var name: String
    var url: String
    var iconURL: String?
    let isBuiltIn: Bool

    // Local sources refer only to files owned by CatalogClient. Never retain
    // a document-picker URL or accept an arbitrary file path from an import.
    var localCatalogID: String? {
        let prefix = "ryp0-local://"
        guard url.hasPrefix(prefix) else { return nil }
        let value = String(url.dropFirst(prefix.count))
        guard value.count == 64, value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        return value
    }

    var isLocal: Bool { localCatalogID != nil }

    var isManagedCatalog: Bool {
        isBuiltIn && id == Self.builtIn.id && url == Self.builtIn.url
    }
}
