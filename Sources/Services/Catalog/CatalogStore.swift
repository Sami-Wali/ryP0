import Combine
import Foundation

// MARK: - Catalog browsing state

@MainActor
final class CatalogStore: ObservableObject {
    @Published private(set) var sources: [RepositorySource] = [.builtIn]
    @Published private(set) var selectedSourceIDs = [RepositorySource.builtIn.id]
    @Published private(set) var repository: Repository?
    var browseIndex: CatalogBrowseIndex? { snapshot(for: activeSource)?.browseIndex }
    var releaseFeedIndex: ReleaseFeedIndex? { snapshot(for: activeSource)?.releaseFeedIndex }
    @Published private(set) var isLoading = false
    // The system refresh control owns its animation. Publishing this bookkeeping
    // flag would invalidate every catalog row at the start/end of each pull.
    private(set) var isRefreshing = false
    @Published private(set) var isClearingCache = false
    var errorMessage: String? {
        guard let error = sourceStates[activeSourceID]?.lastFetchError else { return nil }
        return repository == nil ? error : String(localized: "Showing saved catalog. \(error)")
    }

    var visibleErrorMessage: String? {
        guard isShowingMultipleSources else { return errorMessage }
        guard selectedSourceIDs.contains(where: { sourceStates[$0]?.lastFetchError != nil }) else { return nil }
        guard hasVisibleCatalog else { return String(localized: "None of the selected sources could load.") }
        return String(localized: "Some sources couldn’t refresh.")
    }

    private let client: any CatalogLoading
    private let defaults: UserDefaults
    private let storageKey = "ryp0.native.repository-sources.v1"
    private struct SourceState {
        let url: String
        var snapshot: CatalogSnapshot?
        var isShowingCachedCatalog = false
        var lastFetchError: String?
    }

    private struct SourceLoad {
        let generation: Int
        let task: Task<Void, Never>
    }

    private var sourceStates: [String: SourceState] = [:]
    private var loads: [String: SourceLoad] = [:]
    private var loadGeneration = 0
    private var lastRefreshAttemptAt: Date?
    // Each listing holds the same immutable snapshot. Discard the set together
    // on a source change so a category and the full search can coexist.
    private var listings: [String?: CatalogListing] = [:]

    // MARK: - Initialization and active source

    init(client: any CatalogLoading = CatalogClient.shared, defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
    }

    var activeSourceID: String { selectedSourceIDs[0] }

    var activeSource: RepositorySource {
        sources.first(where: { $0.id == activeSourceID }) ?? sources[0]
    }

    var visibleSources: [RepositorySource] {
        selectedSourceIDs.compactMap { id in sources.first { $0.id == id } }
    }

    var isShowingMultipleSources: Bool { selectedSourceIDs.count > 1 }

    var hasVisibleCatalog: Bool { selectedSourceIDs.contains { sourceStates[$0]?.snapshot != nil } }

    var visibleCategories: [String] {
        var seen = Set<String>()
        return visibleSources.flatMap { snapshot(for: $0)?.browseIndex.orderedCategories ?? [] }
            .filter { seen.insert($0.localizedLowercase).inserted }
    }

    func snapshot(for source: RepositorySource) -> CatalogSnapshot? {
        guard let state = sourceStates[source.id], state.url == source.url else { return nil }
        return state.snapshot
    }

    func app(for id: CatalogAppID) -> CatalogAppEntry? {
        guard let source = sources.first(where: { $0.id == id.sourceID && $0.url == id.sourceURL }),
              let index = snapshot(for: source)?.browseIndex,
              let app = index.appsByID[id.appID] else { return nil }
        return CatalogAppEntry(app: app, source: source, index: index.indices[id.appID] ?? 0)
    }

    var visibleCatalogs: [VisibleCatalogSource] {
        visibleSources.compactMap { source in
            snapshot(for: source).map { VisibleCatalogSource(source: source, snapshot: $0) }
        }
    }

    func listing(in category: String?) -> CatalogListing {
        let inputs = visibleCatalogs
        if let cached = listings[category], cached.sources == inputs {
            return cached
        }
        if let previous = listings.values.first, previous.sources != inputs { listings.removeAll() }
        let result = CatalogListing(sources: inputs, category: category)
        listings[category] = result
        return result
    }

    func appEntries(in category: String? = nil, matching query: String) -> [CatalogAppEntry] {
        let rows = listing(in: category).entries
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? rows : rows.filter { $0.app.matches(term) }
    }

    // MARK: - Catalog loading and refresh

    func bootstrap() async {
        if let saved = defaults.data(forKey: storageKey),
           let preferences = try? JSONDecoder().decode(SavedSources.self, from: saved),
           !preferences.sources.isEmpty {
            sources = preferences.sources
            // Older installations stored only a single source ID.
            setSelectedSources(preferences.selectedSourceIDs ?? [preferences.activeSourceID], persist: false)
        }
        refresh()
    }

    func refresh() {
        for source in visibleSources { startLoading(source) }
    }

    func refreshIfNeeded() {
        guard loads.isEmpty, let lastRefreshAttemptAt,
              Date().timeIntervalSince(lastRefreshAttemptAt) >= 5 * 60 else { return }
        refresh()
    }

    func refreshAndWait() async {
        refresh()
        let tasks = selectedSourceIDs.compactMap { loads[$0]?.task }
        for task in tasks { await task.value }
    }

    // MARK: - Cache management

    func clearCachedData() async throws {
        guard !isClearingCache else { return }
        isClearingCache = true
        defer { isClearingCache = false }
        for id in Array(loads.keys) { cancelLoad(for: id) }
        updateLoadingFlags()
        var failures: [String] = []
        do { try await client.clearCache() }
        catch { failures.append(String(localized: "Catalog: \(error.localizedDescription)")) }
        do { try await IconImageCache.shared.clearCache() }
        catch { failures.append(String(localized: "Images: \(error.localizedDescription)")) }
        do { try await GitHubReleaseClient.shared.clearCache() }
        catch { failures.append(String(localized: "Release history: \(error.localizedDescription)")) }
        do { try await AppScreenshotClient.shared.clearCache() }
        catch { failures.append(String(localized: "Screenshots: \(error.localizedDescription)")) }
        do { try await AppDescriptionClient.shared.clearCache() }
        catch { failures.append(String(localized: "App descriptions: \(error.localizedDescription)")) }
        URLCache.shared.removeAllCachedResponses()
        isClearingCache = false
        NotificationCenter.default.post(name: .ryp0CacheCleared, object: nil)
        // Keep the currently displayed catalog usable offline while fetching a fresh copy.
        refresh()
        if !failures.isEmpty { throw CacheClearingError(failures: failures) }
    }


    // MARK: - Configured source management

    func selectSource(_ source: RepositorySource) {
        guard sources.contains(where: { $0.id == source.id }) else { return }
        setSelectedSources([source.id])
    }

    func showAllSources() {
        setVisibleSources(Set(sources.map(\.id)))
    }

    func setVisibleSources(_ ids: Set<String>) {
        guard sources.contains(where: { ids.contains($0.id) }) else { return }
        setSelectedSources((selectedSourceIDs + sources.map(\.id)).filter { ids.contains($0) })
    }

    private func setSelectedSources(_ ids: [String], persist: Bool = true) {
        let available = Set(sources.map(\.id))
        var seen = Set<String>()
        let valid = ids.filter { available.contains($0) && seen.insert($0).inserted }
        let selected = valid.isEmpty ? [sources[0].id] : valid
        guard selected != selectedSourceIDs else { return }
        listings.removeAll()
        let previous = selectedSourceIDs
        for id in previous where !selected.contains(id) {
            cancelLoad(for: id)
            sourceStates.removeValue(forKey: id)
        }
        selectedSourceIDs = selected
        if previous.first != selected.first, repository != nil || snapshot(for: activeSource) != nil {
            repository = snapshot(for: activeSource)?.repository
        }
        if persist { savePreferences() }
        for source in visibleSources where !previous.contains(source.id) { startLoading(source) }
        updateLoadingFlags()
    }

    func addSources(from text: String, progress: (Int, Int) -> Void = { _, _ in }) async -> [String] {
        let entries = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !entries.isEmpty else { return [String(localized: "Enter at least one source URL.")] }
        var failures: [String] = []
        var existing = Set(sources.map(\.url))
        for (index, entry) in entries.enumerated() {
            if Task.isCancelled { break }
            do {
                let normalized = try CatalogClient.normalizeSourceURL(entry).absoluteString
                guard !existing.contains(normalized) else {
                    progress(index + 1, entries.count)
                    continue
                }
                let candidate = RepositorySource(id: UUID().uuidString, name: "New source", url: normalized,
                                                 iconURL: nil, isBuiltIn: false)
                let catalog = try await client.fetchCatalog(for: candidate)
                sources.append(RepositorySource(id: candidate.id, name: catalog.name, url: normalized,
                                                iconURL: catalog.iconURL, isBuiltIn: false))
                existing.insert(normalized)
            } catch {
                failures.append(String(localized: "Line \(index + 1): \(error.localizedDescription)"))
            }
            progress(index + 1, entries.count)
        }
        savePreferences()
        return failures
    }

    func editSource(_ source: RepositorySource, name: String, urlText: String) async throws {
        guard let index = sources.firstIndex(where: { $0.id == source.id && $0.url == source.url }) else { return }
        if source.isLocal {
            guard urlText == source.url else { throw RepositoryError.protectedSource }
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { sources[index].name = title }
            savePreferences()
            return
        }
        let url = try CatalogClient.normalizeSourceURL(urlText).absoluteString
        guard !source.isBuiltIn || url == RepositorySource.builtIn.url else {
            throw RepositoryError.protectedSource
        }
        guard !sources.contains(where: { $0.id != source.id && $0.url == url }) else {
            throw RepositoryError.invalidURL
        }
        let candidate = RepositorySource(id: source.id, name: source.name, url: url,
                                         iconURL: source.iconURL, isBuiltIn: source.isBuiltIn)
        let catalog = try await client.fetchCatalog(for: candidate)
        guard let index = sources.firstIndex(where: { $0.id == source.id && $0.url == source.url }) else { return }
        guard !sources.contains(where: { $0.id != source.id && $0.url == url }) else {
            throw RepositoryError.invalidURL
        }
        sources[index] = RepositorySource(id: source.id,
                                          name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                              ? catalog.name : name.trimmingCharacters(in: .whitespacesAndNewlines),
                                          url: url, iconURL: catalog.iconURL, isBuiltIn: source.isBuiltIn)
        savePreferences()
        if selectedSourceIDs.contains(source.id) {
            if source.url != url {
                cancelLoad(for: source.id)
                sourceStates.removeValue(forKey: source.id)
                if source.id == activeSourceID { repository = nil }
            }
            startLoading(sources[index])
        }
    }

    func deleteSource(_ source: RepositorySource) async throws {
        guard sources.count > 1 else { return }
        guard sources.contains(where: { $0.id == source.id }) else { return }
        if source.isLocal { try await client.removeLocalCatalog(for: source) }
        sources.removeAll { $0.id == source.id }
        setSelectedSources(selectedSourceIDs)
        savePreferences()
    }

    // MARK: - Source-file import and export

    func importSources(from file: URL, progress: (Int, Int) -> Void = { _, _ in }) async throws -> SourceImportReport {
        let entries = try await Task.detached(priority: .userInitiated) { try SourceFileCodec.read(file) }.value
        return await importSources(entries, progress: progress)
    }

    func importSources(data: Data, progress: (Int, Int) -> Void = { _, _ in }) async throws -> SourceImportReport {
        let entries = try await Task.detached(priority: .userInitiated) { try SourceFileCodec.decode(data) }.value
        return await importSources(entries, progress: progress)
    }

    private func importSources(_ entries: [SourceFileEntry], progress: (Int, Int) -> Void) async -> SourceImportReport {
        var report = SourceImportReport()
        for (index, entry) in entries.enumerated() {
            if Task.isCancelled { report.failures.append(String(localized: "Import cancelled. Sources already added are kept.")); break }
            do {
                switch entry {
                case .remote(let text, let name):
                    let url = try CatalogClient.normalizeSourceURL(text).absoluteString
                    if sources.contains(where: { $0.url == url }) {
                        report.skipped += 1
                    } else {
                        let candidate = RepositorySource(id: UUID().uuidString, name: "New source", url: url,
                                                         iconURL: nil, isBuiltIn: false)
                        let repository = try await client.fetchCatalog(for: candidate)
                        // Check again after awaiting the network, without trusting
                        // IDs or built-in permissions supplied by an imported file.
                        if sources.contains(where: { $0.url == url }) {
                            report.skipped += 1
                        } else {
                            let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            sources.append(RepositorySource(id: candidate.id, name: title.isEmpty ? repository.name : title,
                                                            url: url, iconURL: repository.iconURL, isBuiltIn: false))
                            report.added += 1
                        }
                    }
                case .catalog(let data, let name):
                    let imported = try await client.importLocalCatalog(data)
                    var source = imported.source
                    if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { source.name = name }
                    if let existing = sources.firstIndex(where: { $0.url == source.url }) {
                        if imported.didChange {
                            sources[existing].iconURL = source.iconURL
                            report.updated += 1
                            if selectedSourceIDs.contains(sources[existing].id) {
                                cancelLoad(for: sources[existing].id)
                                startLoading(sources[existing])
                            }
                        } else { report.skipped += 1 }
                    } else {
                        sources.append(source)
                        report.added += 1
                    }
                case .invalid: throw SourceFileError.invalidFile
                }
                savePreferences()
            } catch {
                report.failures.append(String(localized: "Source \(index + 1): \(error.localizedDescription)"))
            }
            progress(index + 1, entries.count)
        }
        return report
    }

    func exportSources() async throws -> Data {
        let saved = sources
        var entries: [SourceFileEntry] = []
        for source in saved {
            if source.isLocal {
                entries.append(.catalog(data: try await client.localCatalogData(for: source), name: source.name))
            } else {
                entries.append(.remote(url: source.url, name: source.name))
            }
        }
        let snapshot = entries
        return try await Task.detached(priority: .userInitiated) { try SourceFileCodec.encode(snapshot) }.value
    }

    // MARK: - Loading task and generation coordination

    private func startLoading(_ source: RepositorySource) {
        guard !isClearingCache, loads[source.id] == nil else { return }
        lastRefreshAttemptAt = Date()
        loadGeneration += 1
        let generation = loadGeneration
        let previous = sourceStates[source.id]
        let needsCachedCatalog = previous?.snapshot == nil
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if loads[source.id]?.generation == generation {
                    loads.removeValue(forKey: source.id)
                    updateLoadingFlags()
                }
            }
            // Keep a displayed snapshot in place during refresh; disk cache is
            // only a fallback for sources that don't have a visible copy yet.
            if needsCachedCatalog, let cached = await client.cachedSnapshot(for: source),
               loads[source.id]?.generation == generation {
                setState(SourceState(url: source.url, snapshot: cached, isShowingCachedCatalog: !source.isLocal),
                         for: source.id)
                updateLoadingFlags()
            }
            guard loads[source.id]?.generation == generation else { return }
            do {
                let fresh = try await client.fetchSnapshot(for: source)
                guard loads[source.id]?.generation == generation else { return }
                setState(SourceState(url: source.url, snapshot: fresh), for: source.id)
                if let index = sources.firstIndex(where: { $0.id == source.id }) {
                    let name = source.isManagedCatalog ? fresh.repository.name : sources[index].name
                    if sources[index].iconURL != fresh.repository.iconURL || sources[index].name != name {
                        var updated = sources
                        updated[index].iconURL = fresh.repository.iconURL
                        updated[index].name = name
                        sources = updated
                        savePreferences()
                    }
                }
            } catch {
                guard loads[source.id]?.generation == generation else { return }
                let snapshot = snapshot(for: source)
                setState(SourceState(url: source.url, snapshot: snapshot,
                                     isShowingCachedCatalog: snapshot != nil && !source.isLocal,
                                     lastFetchError: error.localizedDescription), for: source.id)
            }
        }
        loads[source.id] = SourceLoad(generation: generation, task: task)
        updateLoadingFlags()
    }

    private func cancelLoad(for id: String) {
        loads.removeValue(forKey: id)?.task.cancel()
    }

    private func updateLoadingFlags() {
        let loading = !loads.isEmpty && !hasVisibleCatalog
        if isLoading != loading { isLoading = loading }
        isRefreshing = !loads.isEmpty && !loading
    }

    // MARK: - Preferences and prepared snapshot state


    private func savePreferences() {
        let value = SavedSources(activeSourceID: activeSourceID, sources: sources, selectedSourceIDs: selectedSourceIDs)
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: storageKey)
    }

    private func setState(_ state: SourceState, for id: String) {
        let previous = sourceStates[id]
        let snapshotChanged = previous?.snapshot?.contentDigest != state.snapshot?.contentDigest
        if snapshotChanged { listings.removeAll() }
        let presentationChanged = snapshotChanged || previous?.lastFetchError != state.lastFetchError ||
            (previous?.isShowingCachedCatalog ?? false) != state.isShowingCachedCatalog
        if presentationChanged && !(snapshotChanged && id == activeSourceID) {
            objectWillChange.send()
        }
        var updated = state
        if !snapshotChanged { updated.snapshot = previous?.snapshot }
        sourceStates[id] = updated
        if snapshotChanged && id == activeSourceID {
            // The lookup must match the repository when Combine publishes it.
            repository = state.snapshot?.repository
        }
    }

}

// MARK: - Persisted source preferences

private struct SavedSources: Codable {
    let activeSourceID: String
    let sources: [RepositorySource]
    let selectedSourceIDs: [String]?
}


// MARK: - Source import summary

struct SourceImportReport {
    var added = 0
    var updated = 0
    var skipped = 0
    var failures: [String] = []

    var summary: String { String(localized: "\(added) added · \(updated) updated · \(skipped) already saved") }
}
