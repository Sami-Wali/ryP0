import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Catalog Fixture Loader

actor CatalogFixtureLoader: CatalogLoading {

    // MARK: - Test state

    private var cachedData: Data?
    private var freshData: Data
    private var failure: Error?
    private var pauseNext = false
    private var started: (@Sendable () -> Void)?
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var cachedReads = 0
    private(set) var fetches = 0
    private(set) var preparedOnMainThread = false

    init(cached: Data?, fresh: Data) {
        cachedData = cached
        freshData = fresh
    }

    // MARK: - Fixtures and helpers

    private func snapshot(_ data: Data) throws -> CatalogSnapshot {
        preparedOnMainThread = preparedOnMainThread || Thread.isMainThread
        return CatalogSnapshot(repository: try JSONDecoder().decode(Repository.self, from: data), data: data)
    }

    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? {
        cachedReads += 1
        return cachedData.flatMap { try? snapshot($0) }
    }

    func fetchSnapshot(for source: RepositorySource) async throws -> CatalogSnapshot {
        fetches += 1
        let data = freshData
        if pauseNext {
            pauseNext = false
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                started?()
                started = nil
            }
        }
        if let failure { throw failure }
        return try snapshot(data)
    }

    func fetchCatalog(for source: RepositorySource) async throws -> Repository {
        try await fetchSnapshot(for: source).repository
    }

    func storeCommittedCatalog(_ data: Data, for source: RepositorySource) { cachedData = data }
    func clearCache() { cachedData = nil }
    func importLocalCatalog(_ data: Data) async throws -> LocalCatalogImport { throw RepositoryError.invalidCatalog }
    func localCatalogData(for source: RepositorySource) async throws -> Data { throw RepositoryError.invalidCatalog }
    func removeLocalCatalog(for source: RepositorySource) async throws { throw RepositoryError.invalidCatalog }
    func setFresh(_ data: Data) { freshData = data }
    func failNextFetch() { failure = URLError(.notConnectedToInternet) }
    func pauseNextFetch(started: @escaping @Sendable () -> Void) {
        pauseNext = true
        self.started = started
    }
    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
