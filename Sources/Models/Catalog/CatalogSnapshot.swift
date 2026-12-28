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

struct CatalogAppEntry: Identifiable {
    let app: RepositoryApp
    let source: RepositorySource
    let index: Int

    var id: CatalogAppID { CatalogAppID(sourceID: source.id, sourceURL: source.url, appID: app.id) }
}
