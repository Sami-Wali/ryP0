import Combine
import Foundation

// MARK: - Installed app scan state

@MainActor
final class InstalledAppsStore: ObservableObject {
    static let shared = InstalledAppsStore()
    static let strata = InstalledAppsStore(container: .strata)
    static let kagura = InstalledAppsStore(container: .kagura)
    static let zContainer = InstalledAppsStore(container: .zContainer)
    static let onDevice = InstalledAppsStore(container: .onDevice)

    let container: InstalledAppContainer

    @Published private(set) var entries: [InstalledAppUpdate] = [] {
        didSet {
            entriesRevision &+= 1
            updateCount = entries.reduce(into: 0) { if $1.status == .updateAvailable { $0 += 1 } }
        }
    }
    private(set) var entriesRevision: UInt = 0
    @Published private(set) var isChecking = false
    @Published private(set) var lastCheckedAt: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var warnings: [String] = []
    @Published private(set) var linkedFolderName: String?
    @Published private(set) var deviceScanFailed = false

    var isDeviceTracking: Bool { container == .onDevice }
    var canAutomaticallyScanDevice: Bool { isDeviceTracking && deviceAccess() }
    var deviceTrackingStatus: String {
        if !canAutomaticallyScanDevice { return String(localized: "Unavailable") }
        return deviceScanFailed ? String(localized: "Could Not Scan") : String(localized: "Automatic scan")
    }
    var deviceTrackingExplanation: String {
        if !canAutomaticallyScanDevice { return DeviceAppScanError.permissionRequired.localizedDescription }
        if deviceScanFailed { return String(localized: "Device apps could not be read. Check device access and try again.") }
        return String(localized: "TrollStore apps and their installed versions are detected automatically and checked again when ryP0 returns to the foreground.")
    }
    var usingHostedFolders: Bool { !isDeviceTracking && bookmark == nil && !hostedRoots.isEmpty }
    var offersContainerInstall: Bool { linkedFolderName != nil || usingHostedFolders }
    var canScan: Bool { isDeviceTracking || bookmark != nil || !hostedRoots.isEmpty }
    private(set) var updateCount = 0

    private let client: any CatalogLoading
    private let defaults: UserDefaults
    private let hostedRoots: [LiveContainerScanRoot]
    private let matchUpdates: @Sendable ([InstalledApplication], [InstalledCatalogSnapshot], [String: String],
        AppPackageFormat, Bool) -> [InstalledAppUpdate]
    private let scan: @Sendable ([LiveContainerScanRoot]) throws -> LiveContainerScanResult
    private let deviceAccess: @Sendable () -> Bool
    private let deviceScan: @Sendable () throws -> LiveContainerScanResult
    private var bookmarkKey: String { container.bookmarkKey }
    private var choicesKey: String { container.choicesKey }
    private var bookmark: Data?
    private var scopedFolder: URL?
    private var scopedFolderIsOpen = false
    private var installed: [InstalledApplication] = []
    private var catalogs: [InstalledCatalogSnapshot] = []
    private var choices: [String: String]
    private var generation = 0
    private var lastSourceAttempt: Date?
    private var checkedSourceURLs: [String] = []
    private var pendingRefresh: (sources: [RepositorySource], force: Bool, rescanAfterCurrent: Bool)?
    private var activeRefresh: (sourceURLs: [String], generation: Int)?

    // MARK: - Initialization and restored access

    init(container: InstalledAppContainer = .liveContainer,
         client: any CatalogLoading = CatalogClient.shared, defaults: UserDefaults = .standard,
         hostedRoots: [LiveContainerScanRoot]? = nil,
         session: LiveContainerSession = .current,
         matchUpdates: (@Sendable ([InstalledApplication], [InstalledCatalogSnapshot], [String: String]) -> [InstalledAppUpdate])? = nil,
         scan: @escaping @Sendable ([LiveContainerScanRoot]) throws -> LiveContainerScanResult = { try LiveContainerAppScanner.scan(roots: $0) },
         deviceAccess: @escaping @Sendable () -> Bool = { DeviceAppScanner.hasUnsandboxedEntitlement },
         deviceScan: @escaping @Sendable () throws -> LiveContainerScanResult = { try DeviceAppScanner.scan() }) {
        self.container = container
        self.client = client
        self.defaults = defaults
        self.hostedRoots = container == .onDevice ? []
            : hostedRoots ?? LiveContainerAppScanner.hostedRoots(for: container, session: session)
        self.matchUpdates = { installed, catalogs, choices, format, trackAll in
            if let matchUpdates { return matchUpdates(installed, catalogs, choices) }
            return InstalledAppUpdateMatcher.updates(for: installed, catalogs: catalogs, choices: choices,
                                                    preferredFormat: format, trackAllReleases: trackAll)
        }
        self.scan = scan
        self.deviceAccess = deviceAccess
        self.deviceScan = deviceScan
        bookmark = container == .onDevice ? nil : defaults.data(forKey: container.bookmarkKey)
        choices = defaults.dictionary(forKey: container.choicesKey) as? [String: String] ?? [:]
        if container == .onDevice {
            // Retired manual records must never appear as detected installations.
            defaults.removeObject(forKey: "ryp0.native.device-manual-apps.v1")
        }
        if bookmark != nil {
            do { try restoreFolder() }
            catch { errorMessage = InstalledAppsAccessError.folderUnavailable(container).localizedDescription }
        }
    }

    deinit {
        if scopedFolderIsOpen { scopedFolder?.stopAccessingSecurityScopedResource() }
    }

    func dismissError() {
        if errorMessage != nil { errorMessage = nil }
    }

    // MARK: - Folder connections

    func linkFolder(_ url: URL, sources: [RepositorySource]) async {
        guard !isDeviceTracking else { return }
        let opened = url.startAccessingSecurityScopedResource()
        do {
            _ = try LiveContainerAppScanner.roots(forSelectedFolder: url, container: container)
            let saved = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            generation += 1
            closeFolder()
            scopedFolder = url
            scopedFolderIsOpen = opened
            bookmark = saved
            linkedFolderName = url.lastPathComponent
            defaults.set(saved, forKey: bookmarkKey)
            resetResults()
            await refresh(sources: sources)
        } catch {
            if opened { url.stopAccessingSecurityScopedResource() }
            errorMessage = accessMessage(for: error)
        }
    }

    func disconnectFolder() {
        guard !isDeviceTracking else { return }
        generation += 1
        closeFolder()
        bookmark = nil
        linkedFolderName = nil
        defaults.removeObject(forKey: bookmarkKey)
        pendingRefresh = nil
        resetResults()
    }

    // MARK: - Source and version selection

    func chooseCandidate(_ candidateID: String, for appID: String) {
        guard let index = entries.firstIndex(where: { $0.id == appID }),
              entries[index].candidates.contains(where: { $0.id == candidateID }) else { return }
        choices[appID] = candidateID
        defaults.set(choices, forKey: choicesKey)
        updateEntrySelection(at: index)
    }

    func clearChoice(for appID: String) {
        guard let index = entries.firstIndex(where: { $0.id == appID }) else {
            choices.removeValue(forKey: appID)
            defaults.set(choices, forKey: choicesKey)
            return
        }
        choices.removeValue(forKey: appID)
        defaults.set(choices, forKey: choicesKey)
        updateEntrySelection(at: index)
    }

    private func updateEntrySelection(at index: Int) {
        let current = entries[index]
        guard let updated = InstalledAppUpdateMatcher.updates(
            for: [current.installed], catalogs: catalogs, choices: choices, preferredFormat: AppPackageFormat.preferred(in: defaults),
            trackAllReleases: InstalledReleaseTracking.isEnabled(in: defaults)
        ).first else {
            rebuildEntries()
            return
        }
        var copy = entries
        copy[index] = updated
        copy.sort {
            let ranks: [InstalledUpdateStatus: Int] = [.updateAvailable: 0, .needsSelection: 1, .unknownVersion: 2,
                                                       .upToDate: 3, .newerInstalled: 4, .noSource: 5]
            let a = ranks[$0.status] ?? 9, b = ranks[$1.status] ?? 9
            if a != b { return a < b }
            let order = $0.installed.name.localizedStandardCompare($1.installed.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        entries = copy
    }

    // MARK: - Scan and source refresh coordination

    /// A foreground check always re-reads local bundles, including after an
    /// installer handoff. Source requests are limited to once per five minutes
    /// unless explicitly refreshed or the configured source list changes.
    /// Rapid tab switches can reuse a successful scan. Foreground returns,
    /// installer handoffs and explicit pulls always call refresh directly.
    func refreshOnTabVisit(sources: [RepositorySource], now: Date = Date()) async {
        guard canScan, !Task.isCancelled else { return }
        if isDeviceTracking && !canAutomaticallyScanDevice {
            if deviceScanFailed && lastCheckedAt == nil { return }
        } else if let lastCheckedAt, (0..<15).contains(now.timeIntervalSince(lastCheckedAt)),
                  checkedSourceURLs == Array(Set(sources.map(\.url))).sorted() {
            return
        }
        await refresh(sources: sources, force: false)
    }

    func refresh(sources: [RepositorySource], force: Bool = true, rescanAfterCurrent: Bool = false) async {
        let sourceURLs = Array(Set(sources.map(\.url))).sorted()
        if isChecking {
            // Root tab activation and the Updates view can ask for the same
            // foreground scan together. Join that work instead of running a
            // second identical scan when it finishes. A new folder generation,
            // changed source set or explicit refresh still needs its follow-up.
            if !force, !rescanAfterCurrent, let activeRefresh,
               activeRefresh.generation == generation, activeRefresh.sourceURLs == sourceURLs {
                return
            }
            pendingRefresh = (sources, force || (pendingRefresh?.force ?? false),
                              rescanAfterCurrent || (pendingRefresh?.rescanAfterCurrent ?? false))
            return
        }
        guard canScan else { return }
        isChecking = true
        let currentGeneration = generation
        activeRefresh = (sourceURLs, currentGeneration)
        defer {
            isChecking = false
            activeRefresh = nil
            if let pending = pendingRefresh {
                pendingRefresh = nil
                Task {
                    await self.refresh(sources: pending.sources, force: pending.force,
                                       rescanAfterCurrent: pending.rescanAfterCurrent)
                }
            }
        }
        do {
            if isDeviceTracking {
                guard canAutomaticallyScanDevice else { throw DeviceAppScanError.permissionRequired }
                let scanner = deviceScan
                let result = try await Task.detached(priority: .userInitiated) { try scanner() }.value
                guard currentGeneration == generation, !Task.isCancelled else { return }
                installed = result.apps
                if warnings != result.warnings { warnings = result.warnings }
                if deviceScanFailed { deviceScanFailed = false }
                if errorMessage != nil { errorMessage = nil }
            } else {
                let roots: [LiveContainerScanRoot]
                if bookmark != nil {
                    if scopedFolder == nil { try restoreFolder() }
                    guard let scopedFolder else { throw InstalledAppsAccessError.folderUnavailable(container) }
                    roots = try LiveContainerAppScanner.roots(forSelectedFolder: scopedFolder, container: container)
                } else { roots = hostedRoots }
                let scanner = scan
                let result = try await Task.detached(priority: .userInitiated) { try scanner(roots) }.value
                guard currentGeneration == generation, !Task.isCancelled else { return }
                installed = result.apps
                if warnings != result.warnings { warnings = result.warnings }
                if errorMessage != nil { errorMessage = nil }
            }
            // Removed sources must stop supplying updates immediately, even if
            // another source is slow or unavailable during this check.
            let previousCatalogCount = catalogs.count
            catalogs.removeAll { !sourceURLs.contains($0.source.url) }
            if catalogs.count != previousCatalogCount { entries = [] }
            guard await rebuildEntriesForRefresh(generation: currentGeneration) else { return }
            let shouldFetch = force || checkedSourceURLs != sourceURLs
                || (lastSourceAttempt.map { Date().timeIntervalSince($0) >= 300 } ?? true)
            if shouldFetch {
                let loaded = await Self.loadCatalogs(sources: sources, client: client, previous: catalogs)
                guard currentGeneration == generation, !Task.isCancelled else { return }
                catalogs = loaded.catalogs
                warnings.append(contentsOf: loaded.warnings)
                checkedSourceURLs = sourceURLs
                lastSourceAttempt = Date()
                guard await rebuildEntriesForRefresh(generation: currentGeneration) else { return }
            } else {
                for catalog in catalogs where catalog.isCached {
                    warnings.append(String(localized: "\(catalog.source.name): using saved source data. Refresh online to verify."))
                }
            }
            lastCheckedAt = Date()
        } catch {
            guard currentGeneration == generation else { return }
            // Old results are not evidence of what remains installed after a
            // revoked permission or failed directory scan.
            if isDeviceTracking { deviceScanFailed = true }
            entries = []
            installed = []
            lastCheckedAt = nil
            warnings = []
            errorMessage = accessMessage(for: error)
        }
    }

    // MARK: - Result rebuilding

    func reloadPackagePreference() {
        rebuildEntries()
    }

    func reloadReleaseTrackingPreference() {
        rebuildEntries()
    }

    private func rebuildEntries() {
        entries = InstalledAppUpdateMatcher.updates(for: installed, catalogs: catalogs, choices: choices,
            preferredFormat: AppPackageFormat.preferred(in: defaults),
            trackAllReleases: InstalledReleaseTracking.isEnabled(in: defaults))
    }

    private func rebuildEntriesForRefresh(generation currentGeneration: Int) async -> Bool {
        let installedSnapshot = installed
        let catalogSnapshot = catalogs
        let choicesSnapshot = choices
        let matcher = matchUpdates
        let formatSnapshot = AppPackageFormat.preferred(in: defaults)
        let trackingSnapshot = InstalledReleaseTracking.isEnabled(in: defaults)
        let matched = await Task.detached(priority: .userInitiated) {
            matcher(installedSnapshot, catalogSnapshot, choicesSnapshot, formatSnapshot, trackingSnapshot)
        }.value
        guard currentGeneration == generation, !Task.isCancelled else { return false }
        // Choosing/clearing a source synchronously rebuilds with current state.
        // Never replace that newer selection with an older background result.
        if formatSnapshot != AppPackageFormat.preferred(in: defaults)
            || trackingSnapshot != InstalledReleaseTracking.isEnabled(in: defaults) {
            rebuildEntries()
        } else if choices == choicesSnapshot && installed == installedSnapshot {
            entries = matched
        }
        return true
    }

    private func accessMessage(for error: Error) -> String {
        (error as? LiveContainerScanError)?.message(for: container) ?? error.localizedDescription
    }

    private func resetResults() {
        installed = []
        entries = []
        catalogs = []
        lastCheckedAt = nil
        lastSourceAttempt = nil
        checkedSourceURLs = []
        errorMessage = nil
        warnings = []
    }

    // MARK: - Security-scoped folder lifetime

    private func restoreFolder() throws {
        guard let bookmark else { return }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        let opened = url.startAccessingSecurityScopedResource()
        do {
            _ = try LiveContainerAppScanner.roots(forSelectedFolder: url, container: container)
            if stale {
                let renewed = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                self.bookmark = renewed
                defaults.set(renewed, forKey: bookmarkKey)
            }
            scopedFolder = url
            scopedFolderIsOpen = opened
            linkedFolderName = url.lastPathComponent
        } catch {
            if opened { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    private func closeFolder() {
        if scopedFolderIsOpen { scopedFolder?.stopAccessingSecurityScopedResource() }
        scopedFolder = nil
        scopedFolderIsOpen = false
    }

    private struct CatalogLoadResult: Sendable {
        let catalog: InstalledCatalogSnapshot?
        let warning: String?
    }

    // MARK: - Concurrent source snapshot loading

    private nonisolated static func loadCatalogs(sources: [RepositorySource], client: any CatalogLoading,
                                                previous: [InstalledCatalogSnapshot]) async
        -> (catalogs: [InstalledCatalogSnapshot], warnings: [String]) {
        var seen = Set<String>()
        let uniqueSources = sources.filter { seen.insert($0.url).inserted }
        return await withTaskGroup(of: CatalogLoadResult.self) { group in
            var iterator = uniqueSources.makeIterator()
            func enqueue(_ source: RepositorySource) {
                group.addTask {
                    do {
                        let snapshot = try await client.fetchSnapshot(for: source)
                        return CatalogLoadResult(catalog: InstalledCatalogSnapshot(source: source,
                            repository: snapshot.repository, isCached: false), warning: nil)
                    } catch {
                        let cached = await client.cachedSnapshot(for: source)?.repository
                            ?? previous.first(where: { $0.source.url == source.url })?.repository
                        let warning = cached == nil
                            ? String(localized: "\(source.name): could not check this source.")
                            : String(localized: "\(source.name): using saved source data. Refresh online to verify.")
                        return CatalogLoadResult(catalog: cached.map {
                            InstalledCatalogSnapshot(source: source, repository: $0, isCached: true)
                        }, warning: warning)
                    }
                }
            }
            for _ in 0..<3 { if let source = iterator.next() { enqueue(source) } }
            var results: [InstalledCatalogSnapshot] = [], warnings: [String] = []
            while let result = await group.next() {
                if let catalog = result.catalog { results.append(catalog) }
                if let warning = result.warning { warnings.append(warning) }
                if let source = iterator.next() { enqueue(source) }
            }
            return (results, warnings.sorted())
        }
    }
}

// MARK: - Folder-access errors

private enum InstalledAppsAccessError: LocalizedError {
    case folderUnavailable(InstalledAppContainer)
    var errorDescription: String? {
        switch self {
        case .folderUnavailable(let container): String(localized: "Folder access is unavailable. Choose your \(container.title) folder again.")
        }
    }
}
