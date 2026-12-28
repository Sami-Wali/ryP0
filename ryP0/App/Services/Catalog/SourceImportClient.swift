import Foundation

// MARK: - Repository app import candidates

struct RepoImportCandidate: Identifiable, Hashable {
    var id: String { selector ?? bundleID }
    let name: String
    let bundleID: String
    let developer: String
    let description: String?
    let iconURL: String?
    let category: String?
    var selector: String? = nil
}

// MARK: - Source extraction payloads

private struct RepositoryImportApp: Decodable {
    let name: String?
    let bundleIdentifier: String?
    let developerName: String?
    let localizedDescription: String?
    let subtitle: String?
    let iconURL: String?
    let category: String?
    let catalogID: String?
    let githubURL: String?
    let downloadURL: String?
    let versions: [RepositoryImportVersion]?
}

private struct RepositoryImportVersion: Decodable { let downloadURL: String? }

enum ImportError: LocalizedError {
    case invalidInput(String)
    case invalidRepository
    case github(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message): message
        case .invalidRepository: String(localized: "The source must contain an apps array with valid app identifiers.")
        case .github(let code, let message): String(localized: "GitHub returned \(code): \(message)")
        }
    }
}

// MARK: - Source app extraction client

/// Shared read-only JSON source discovery. No credentials or publishing routes.
actor SourceImportClient {
    static let shared = SourceImportClient()
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func extractRepository(_ text: String) async throws -> [RepoImportCandidate] {
        let url = try CatalogClient.normalizeSourceURL(text)
        var request = URLRequest(url: url)
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url?.scheme == "https",
              let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber,
              size.intValue <= 150_000_000,
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            throw ImportError.invalidRepository
        }
        return try Self.candidates(from: data)
    }

    static func candidates(from data: Data) throws -> [RepoImportCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = root["apps"] as? [Any] else {
            throw ImportError.invalidRepository
        }
        var seen = Set<String>()
        return apps.compactMap { value -> RepoImportCandidate? in
            guard let object = value as? [String: Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: object),
                  let app = try? JSONDecoder().decode(RepositoryImportApp.self, from: bytes),
                  let id = app.bundleIdentifier,
                  id.range(of: "^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$", options: .regularExpression) != nil,
                  let name = app.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let selector = SourceEntryIdentity.selector(
                bundleID: id, name: name, developer: app.developerName ?? "",
                githubURL: app.githubURL, catalogID: app.catalogID,
                downloadURL: app.versions?.first(where: { $0.downloadURL?.isEmpty == false })?.downloadURL ?? app.downloadURL)
            guard seen.insert(selector).inserted else { return nil }
            return RepoImportCandidate(name: name, bundleID: id,
                                       developer: app.developerName ?? "",
                                       description: app.localizedDescription ?? app.subtitle,
                                       iconURL: app.iconURL,
                                       category: app.category,
                                       selector: selector)
        }
    }

}
