import Foundation

// MARK: - Repository catalog payload

struct Repository: Decodable, Sendable {
    let name: String
    let identifier: String
    let sourceURL: String?
    let iconURL: String?
    let categories: [String]?
    let news: [RepositoryNews]?
    let apps: [RepositoryApp]

    var orderedCategories: [String] {
        var seen = Set<String>()
        return ((categories ?? []) + apps.compactMap(\.category)).compactMap { raw in
            let category = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !category.isEmpty,
                  seen.insert(category.localizedLowercase).inserted else { return nil }
            return category
        }
    }
}

struct RepositoryNews: Decodable, Sendable {
    let title: String
    let identifier: String
    let caption: String
    let date: String
    let tintColor: String?
    let imageURL: String?
    let appID: String?
    let url: String?
}
