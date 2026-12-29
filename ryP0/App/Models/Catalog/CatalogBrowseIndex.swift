import Foundation

// MARK: - Prepared catalog browsing index

/// Builds the category lookup once per catalog load instead of scanning every
/// app whenever the selected category (or any other view state) changes.
struct CatalogBrowseIndex: Sendable {
    let apps: [RepositoryApp]
    let appIDs: [String]
    let orderedCategories: [String]
    private let cards: [CatalogCardData]
    private let cardsByCategory: [String: [CatalogCardData]]
    let appsByID: [String: RepositoryApp]
    let indices: [String: Int]

    init(repository: Repository) {
        apps = repository.apps
        appIDs = repository.apps.map(\.id)
        orderedCategories = repository.orderedCategories
        let dates = CatalogCardData.CheckDates()
        var prepared: [CatalogCardData] = []
        prepared.reserveCapacity(apps.count)
        var categories: [String: [CatalogCardData]] = [:]
        var byID: [String: RepositoryApp] = [:]
        var positions: [String: Int] = [:]
        byID.reserveCapacity(apps.count)
        positions.reserveCapacity(apps.count)

        for (index, app) in apps.enumerated() {
            if byID[app.id] == nil {
                byID[app.id] = app
                positions[app.id] = index
            }
            let card = CatalogCardData(app: app, index: index, dates: dates)
            prepared.append(card)
            if let category = card.category {
                categories[category.localizedLowercase, default: []].append(card)
            }
        }

        cards = prepared
        cardsByCategory = categories
        appsByID = byID
        indices = positions
    }

    func cards(in category: String?) -> [CatalogCardData] {
        category.map { cardsByCategory[$0.localizedLowercase] ?? [] } ?? cards
    }

    func card(for id: String) -> CatalogCardData? {
        indices[id].map { cards[$0] }
    }

    func apps(in category: String?, matching query: String) -> [RepositoryApp] {
        let candidates = category == nil ? apps : cards(in: category).map(\.app)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return candidates }
        return candidates.filter { $0.matches(trimmedQuery) }
    }
}

/// The catalog loader prepares display data once. Category changes, source
/// selection and searches reuse the same card until its snapshot is replaced.
/// Only time-dependent status and localized fallback strings belong in the UI.
final class CatalogCardData: Sendable {
    let app: RepositoryApp
    let index: Int
    let category: String?
    let subtitle: String?
    let portSection: PortDistribution
    let browserDownloadURL: URL?
    let displayVersion: String?
    let bundleID: String
    let checkedAt: Date?
    let matchesLatestDownload: Bool
    let hasTIPA: Bool

    var isSourceOnlyPort: Bool { portSection == .sourceCode }

    // Kept local to one index build. Rows never retain or share formatters.
    final class CheckDates {
        private lazy var standard = ISO8601DateFormatter()
        private lazy var fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions.insert(.withFractionalSeconds)
            return formatter
        }()

        func parse(_ text: String) -> Date? {
            standard.date(from: text) ?? fractional.date(from: text)
        }
    }

    init(app: RepositoryApp, index: Int, dates: CheckDates = CheckDates()) {
        self.app = app
        self.index = index
        func trimmed(_ value: String?) -> String? {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return text
        }
        category = trimmed(app.category)
        subtitle = trimmed(app.subtitle) ?? trimmed(app.localizedDescription)
        portSection = app.portSection
        hasTIPA = portSection != .sourceCode && app.versions.contains {
            $0.packageFormat == .tipa && CatalogClient.secureURL($0.downloadURL) != nil
        }
        browserDownloadURL = app.browserDownloadURL
        let latest = app.latestVersion
        displayVersion = latest?.displayVersion
        bundleID = latest.flatMap { app.installationIdentity(for: $0)?.bundleIdentifier } ?? app.bundleIdentifier
        checkedAt = app.status?.checkedAt.flatMap(dates.parse)
        if let latest, app.status?.checkedDownloadURL == latest.downloadURL {
            matchesLatestDownload = CatalogClient.secureURL(latest.downloadURL) != nil
        } else {
            matchesLatestDownload = false
        }
    }
}
