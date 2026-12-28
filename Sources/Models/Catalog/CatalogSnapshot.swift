import CryptoKit
import Foundation

// MARK: - Prepared catalog snapshot

/// Decoding, hashing and browse-index preparation stay on the loader's actor,
/// not on the scrolling UI's main thread.
struct CatalogSnapshot: Sendable {
    let repository: Repository
    let browseIndex: CatalogBrowseIndex
    let releaseFeedIndex: ReleaseFeedIndex
    let contentDigest: Data

    init(repository: Repository, data: Data) {
        self.repository = repository
        browseIndex = CatalogBrowseIndex(repository: repository)
        releaseFeedIndex = ReleaseFeedIndex(apps: repository.apps)
        contentDigest = Data(SHA256.hash(data: data))
    }
}

struct LocalCatalogImport: Sendable {
    let source: RepositorySource
    let didChange: Bool
}

/// Bundle IDs can repeat in different repositories. Include the URL so an
/// edited source cannot redirect an existing app destination to a new catalog.
struct CatalogAppID: Hashable {
    let sourceID: String
    let sourceURL: String
    let appID: String
}

struct CatalogAppEntry: Identifiable, Sendable {
    let app: RepositoryApp
    let source: RepositorySource
    let index: Int

    var id: CatalogAppID { CatalogAppID(sourceID: source.id, sourceURL: source.url, appID: app.id) }
}

/// Comparing source metadata and digest avoids walking app histories during UI updates.
struct VisibleCatalogSource: Equatable, Sendable {
    let source: RepositorySource
    let snapshot: CatalogSnapshot

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.snapshot.contentDigest == rhs.snapshot.contentDigest
    }
}

/// One immutable row list per visible source selection and category.
final class CatalogListing: Sendable {
    let sources: [VisibleCatalogSource]
    let entries: [CatalogAppEntry]

    init(sources: [VisibleCatalogSource], category: String?) {
        self.sources = sources
        entries = sources.flatMap { input in
            let index = input.snapshot.browseIndex
            return index.apps(in: category, matching: "").map {
                CatalogAppEntry(app: $0, source: input.source, index: index.indices[$0.id] ?? 0)
            }
        }
    }

    // Keep localized and project-member matching off the UI actor. Cancelled
    // queries stop as soon as the current app has been checked.
    nonisolated func search(_ query: String, installableOnly: Bool = false) async throws -> [CatalogAppEntry] {
        try Task.checkCancellation()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty || installableOnly else { return entries }
        return try entries.filter { row in
            try Task.checkCancellation()
            guard term.isEmpty || row.app.matches(term) else { return false }
            guard installableOnly else { return true }
            return row.app.versions.contains { version in
                CatalogClient.secureURL(version.downloadURL) != nil && row.app.installationIdentity(for: version) != nil
            }
        }
    }
}
