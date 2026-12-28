import Foundation

// MARK: - Catalog loading contract

protocol CatalogLoading: Sendable {
    func cachedSnapshot(for source: RepositorySource) async -> CatalogSnapshot?
    func fetchSnapshot(for source: RepositorySource) async throws -> CatalogSnapshot
    func fetchCatalog(for source: RepositorySource) async throws -> Repository
    func storeCommittedCatalog(_ data: Data, for source: RepositorySource) async throws
    func clearCache() async throws
    func importLocalCatalog(_ data: Data) async throws -> LocalCatalogImport
    func localCatalogData(for source: RepositorySource) async throws -> Data
    func removeLocalCatalog(for source: RepositorySource) async throws
}
