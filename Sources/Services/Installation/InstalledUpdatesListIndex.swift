import Foundation

// MARK: - Prepared installed updates list

struct InstalledUpdatesListItem: Identifiable {
    let entry: InstalledAppUpdate
    let store: InstalledAppsStore
    let id: String

    @MainActor
    init(entry: InstalledAppUpdate, store: InstalledAppsStore) {
        self.entry = entry
        self.store = store
        id = "\(store.container.rawValue):\(entry.id)"
    }
}

final class InstalledUpdatesListSnapshot {
    let items: [InstalledUpdatesListItem]
    init(items: [InstalledUpdatesListItem]) { self.items = items }
}

/// Geometry, icon loads and store progress can update the List without changing
/// its entries. Reuse its ordering and search result throughout those updates.
@MainActor
final class InstalledUpdatesListIndex {
    private struct SourceRevision: Equatable {
        let store: ObjectIdentifier
        let entries: UInt
    }

    private var revisions: [SourceRevision]?
    private var sortedItems: [InstalledUpdatesListItem] = []
    private var previousQuery: String?
    private var previousSnapshot: InstalledUpdatesListSnapshot?

    func snapshot(stores: [InstalledAppsStore], query: String) -> InstalledUpdatesListSnapshot {
        let current = stores.map { SourceRevision(store: ObjectIdentifier($0), entries: $0.entriesRevision) }
        if revisions != current {
            sortedItems = stores.flatMap { store in
                store.entries.map { InstalledUpdatesListItem(entry: $0, store: store) }
            }
            if stores.count > 1 {
                let ranks: [InstalledUpdateStatus: Int] = [.updateAvailable: 0, .needsSelection: 1,
                    .unknownVersion: 2, .upToDate: 3, .newerInstalled: 4, .noSource: 5]
                sortedItems.sort {
                    let a = ranks[$0.entry.status] ?? 9, b = ranks[$1.entry.status] ?? 9
                    if a != b { return a < b }
                    let order = $0.entry.installed.name.localizedStandardCompare($1.entry.installed.name)
                    return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
                }
            }
            revisions = current
            previousSnapshot = nil
        }
        if previousQuery == query, let previousSnapshot { return previousSnapshot }
        let result = query.isEmpty ? sortedItems : sortedItems.filter {
            $0.entry.installed.name.localizedCaseInsensitiveContains(query)
                || $0.entry.installed.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
        let snapshot = InstalledUpdatesListSnapshot(items: result)
        previousQuery = query
        previousSnapshot = snapshot
        return snapshot
    }
}
