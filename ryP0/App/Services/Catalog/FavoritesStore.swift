import Combine
import Foundation

// MARK: - Favorite app persistence

@MainActor
final class FavoritesStore: ObservableObject {
    static let shared = FavoritesStore()
    @Published private(set) var keys: Set<String>
    private let defaults: UserDefaults
    private let storageKey = "ryp0.native.favorites.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        keys = Set(defaults.stringArray(forKey: storageKey) ?? [])
    }

    nonisolated static func key(source: String, appID: String) -> String { source + "|" + appID }
    func contains(_ appID: String, source: String) -> Bool {
        keys.contains(Self.key(source: source, appID: appID))
    }
    /// Filter the current search/category results without changing their order.
    func favorites(in apps: [RepositoryApp], source: String) -> [RepositoryApp] {
        apps.filter { contains($0.id, source: source) }
    }
    func toggle(_ appID: String, source: String) {
        let key = Self.key(source: source, appID: appID)
        if !keys.insert(key).inserted { keys.remove(key) }
        defaults.set(keys.sorted(), forKey: storageKey)
    }
}
