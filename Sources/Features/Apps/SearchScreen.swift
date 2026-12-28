import SwiftUI

/// Both entry points keep their own search state. A different source, category,
/// or installation filter must never display a previous set of rows.
struct CatalogSearch: DynamicProperty {
    struct Request: Equatable {
        let listing: CatalogListing
        let query: String
        let installableOnly: Bool

        init(listing: CatalogListing, query: String, installableOnly: Bool = false) {
            self.listing = listing
            self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            self.installableOnly = installableOnly
        }

        func sharesResults(with other: Self) -> Bool {
            listing === other.listing && installableOnly == other.installableOnly
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.sharesResults(with: rhs) && lhs.query == rhs.query
        }
    }

    @State private var result: (request: Request, rows: [CatalogAppEntry])?

    func rows(for request: Request) -> [CatalogAppEntry]? {
        guard !request.query.isEmpty, let result, request.sharesResults(with: result.request) else { return nil }
        return result.rows
    }

    @MainActor func update(_ request: Request) async {
        guard !Task.isCancelled else { return }
        guard !request.query.isEmpty else {
            if result != nil { result = nil }
            return
        }
        guard result?.request != request else { return }
        do {
            try await Task.sleep(for: .milliseconds(90))
            let rows = try await request.listing.search(request.query, installableOnly: request.installableOnly)
            try Task.checkCancellation()
            result = (request, rows)
        } catch is CancellationError {
            return
        } catch {
            assertionFailure("Unexpected catalog search error: \(error)")
        }
    }
}

// MARK: - Search Screen

struct SearchScreen: View {

    // MARK: - Dependencies and State

    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private var search = CatalogSearch()
    @State private var navigationPath: [CatalogAppID] = []
    var installer: LocalIPAInstaller? = nil

    // MARK: - View

    var body: some View {
        let request = CatalogSearch.Request(listing: catalog.listing(in: nil), query: query, installableOnly: installer != nil)
        let matches = search.rows(for: request)
        AppNavigationStack(path: $navigationPath) {
            List {
                ForEach(matches ?? []) { entry in
                    CatalogAppCard(app: entry.app, index: entry.index, source: entry.source,
                                   showsSource: catalog.isShowingMultipleSources, preferredInstaller: installer, onOpen: {
                        guard navigationPath.isEmpty else { return }
                        navigationPath.append(entry.id)
                    })
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16))
                }
            }
            .listStyle(.plain)
            .modifier(AppThemedScreen())
            .searchable(text: $query, prompt: "Apps, bundle IDs, developers")
            .overlay {
                if request.query.isEmpty {
                    ContentUnavailableView("Search Apps", systemImage: "magnifyingglass",
                                           description: Text("Search the selected sources."))
                } else if matches == nil {
                    ProgressView()
                } else if matches?.isEmpty == true {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle(installer?.title ?? String(localized: "Search"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if installer != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .navigationDestination(for: CatalogAppID.self) { id in
                if let entry = catalog.app(for: id) {
                    AppDetailsScreen(app: entry.app, source: entry.source, preferredInstaller: installer)
                } else {
                    ContentUnavailableView("App Unavailable", systemImage: "app.badge")
                }
            }
            .onChange(of: catalog.selectedSourceIDs) { _, _ in navigationPath.removeAll() }
        }
        .task(id: request) { await search.update(request) }
    }
}
