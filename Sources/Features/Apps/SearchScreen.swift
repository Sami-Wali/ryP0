import SwiftUI

// MARK: - Search Screen

struct SearchScreen: View {

    // MARK: - Dependencies and State

    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var navigationPath: [CatalogAppID] = []
    var installer: LocalIPAInstaller? = nil

    private var results: [CatalogAppEntry] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let entries = catalog.appEntries(matching: query)
        guard installer != nil else { return entries }
        return entries.filter { entry in
            entry.app.versions.contains { version in
                CatalogClient.secureURL(version.downloadURL) != nil && entry.app.installationIdentity(for: version) != nil
            }
        }
    }

    // MARK: - View

    var body: some View {
        AppNavigationStack(path: $navigationPath) {
            let matches = results
            List {
                ForEach(matches) { entry in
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
                if query.isEmpty {
                    ContentUnavailableView("Search Apps", systemImage: "magnifyingglass",
                                           description: Text("Search the selected sources."))
                } else if matches.isEmpty {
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
    }
}
