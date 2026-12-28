import Combine
import Foundation

// MARK: - Independent installation locations

/// Keeps each container's folder grant and scan state independent while sharing
/// the Updates tab's foreground checks and total badge.
@MainActor
final class InstalledAppContainersStore: ObservableObject {
    static let shared = InstalledAppContainersStore()

    let liveContainer: InstalledAppsStore
    let strata: InstalledAppsStore
    let kagura: InstalledAppsStore
    let zContainer: InstalledAppsStore
    let onDevice: InstalledAppsStore
    private var subscriptions = Set<AnyCancellable>()

    var allStores: [InstalledAppsStore] { InstalledAppContainer.allCases.map { store(for: $0) } }
    var updateCount: Int { allStores.reduce(0) { $0 + $1.updateCount } }

    // MARK: - Independent store subscriptions

    init(liveContainer: InstalledAppsStore? = nil, zContainer: InstalledAppsStore? = nil, onDevice: InstalledAppsStore? = nil,
         strata: InstalledAppsStore? = nil, kagura: InstalledAppsStore? = nil) {
        self.liveContainer = liveContainer ?? .shared
        self.strata = strata ?? .strata
        self.kagura = kagura ?? .kagura
        self.zContainer = zContainer ?? .zContainer
        self.onDevice = onDevice ?? .onDevice
        for store in allStores {
            store.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }.store(in: &subscriptions)
        }
    }

    // MARK: - Location lookup and refresh

    func store(for container: InstalledAppContainer) -> InstalledAppsStore {
        switch container {
        case .onDevice: onDevice
        case .liveContainer: liveContainer
        case .strata: strata
        case .kagura: kagura
        case .zContainer: zContainer
        }
    }

    func refresh(sources: [RepositorySource], force: Bool = true, rescanAfterCurrent: Bool = false) async {
        async let live: Void = liveContainer.refresh(sources: sources, force: force, rescanAfterCurrent: rescanAfterCurrent)
        async let strata: Void = strata.refresh(sources: sources, force: force, rescanAfterCurrent: rescanAfterCurrent)
        async let kagura: Void = kagura.refresh(sources: sources, force: force, rescanAfterCurrent: rescanAfterCurrent)
        async let z: Void = zContainer.refresh(sources: sources, force: force, rescanAfterCurrent: rescanAfterCurrent)
        async let device: Void = onDevice.refresh(sources: sources, force: force, rescanAfterCurrent: rescanAfterCurrent)
        _ = await (live, strata, kagura, z, device)
    }
}
