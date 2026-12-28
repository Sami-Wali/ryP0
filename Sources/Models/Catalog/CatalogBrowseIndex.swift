import Foundation

// MARK: - Prepared catalog browsing index

/// Builds the category lookup once per catalog load instead of scanning every
/// app whenever the selected category (or any other view state) changes.
struct CatalogBrowseIndex: Sendable {
    let apps: [RepositoryApp]
    let appIDs: [String]
    let orderedCategories: [String]
    let appsByCategory: [String: [RepositoryApp]]
    let appsByID: [String: RepositoryApp]
    let indices: [String: Int]

    init(repository: Repository) {
        apps = repository.apps
        appIDs = repository.apps.map(\.id)
        orderedCategories = repository.orderedCategories
        var categories: [String: [RepositoryApp]] = [:]
        var byID: [String: RepositoryApp] = [:]
        var positions: [String: Int] = [:]
        byID.reserveCapacity(apps.count)
        positions.reserveCapacity(apps.count)

        for (index, app) in apps.enumerated() {
            if byID[app.id] == nil {
                byID[app.id] = app
                positions[app.id] = index
            }
            if let category = app.category?.trimmingCharacters(in: .whitespacesAndNewlines),
               !category.isEmpty {
                categories[category.localizedLowercase, default: []].append(app)
            }
        }

        appsByCategory = categories
        appsByID = byID
        indices = positions
    }

    func apps(in category: String?, matching query: String) -> [RepositoryApp] {
        let candidates = category.map { appsByCategory[$0.localizedLowercase] ?? [] } ?? apps
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return candidates }
        return candidates.filter { $0.matches(trimmedQuery) }
    }
}
