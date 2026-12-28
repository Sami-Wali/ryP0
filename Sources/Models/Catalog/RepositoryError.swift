import Foundation

// MARK: - Catalog loading errors

enum RepositoryError: LocalizedError {
    case invalidURL
    case badResponse(Int)
    case oversized
    case invalidCatalog
    case protectedSource

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return String(localized: "Enter a valid HTTPS repository URL.")

        case .badResponse(let status):
            return String(localized: "The source returned HTTP \(status).")

        case .oversized:
            return String(localized: "The repository is larger than 150 MB.")

        case .invalidCatalog:
            return String(localized: "The source does not contain a valid app repository.")

        case .protectedSource:
            return String(localized: "The built-in ryP0 source URL cannot be changed. Add another source instead.")
        }
    }
}
