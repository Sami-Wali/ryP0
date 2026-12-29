import SwiftUI
import UniformTypeIdentifiers

// MARK: - Updates List Content

/// Embedded in UpdatesScreen's navigation stack so settings remain reachable
/// from both the initial empty state and the regular Settings tab.
struct UpdatesListContent<Feed: View>: View {
    @Environment(\.winterSnowScene) private var winterSnowScene

    // MARK: - Navigation Destination

    private struct InstalledAppDestination: Hashable {
        let id = UUID()
        let app: RepositoryApp
        let source: RepositorySource
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    // MARK: - Dependencies and State

    @ObservedObject var store: InstalledAppsStore
    @ObservedObject private var containers: InstalledAppContainersStore
    private let showsInstalled: Bool
    private let locationStores: [InstalledAppsStore]
    private let scrollingHeader: AnyView
    private let feedRows: (CGFloat) -> Feed
    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.appVisualTheme) private var visualTheme
    @Binding private var query: String
    @State private var scrollingHeaderHeight: CGFloat = 0
    @State private var selectedAppDestination: InstalledAppDestination?
    @State private var showingInstallationLocations = false
    @State private var installedIndex = InstalledUpdatesListIndex()

    // MARK: - Initialization

    init<Header: View>(store: InstalledAppsStore, locationStores: [InstalledAppsStore]? = nil, containers: InstalledAppContainersStore? = nil,
         showsInstalled: Bool, query: Binding<String>,
         @ViewBuilder scrollingHeader: () -> Header, @ViewBuilder feedRows: @escaping (CGFloat) -> Feed) {
        _store = ObservedObject(wrappedValue: store)
        _containers = ObservedObject(wrappedValue: containers ?? .shared)
        self.showsInstalled = showsInstalled
        self.locationStores = locationStores ?? [store]
        _query = query
        self.scrollingHeader = AnyView(scrollingHeader())
        self.feedRows = feedRows
    }

    // MARK: - View

    var body: some View {
        GeometryReader { geometry in
            list(availableHeight: geometry.size.height)
        }
    }

    // MARK: - Supporting Views and Actions

    private func list(availableHeight: CGFloat) -> some View {
        let installedEntries = showsInstalled ? installedIndex.snapshot(stores: locationStores, query: query).items : []
        let emptyStateHeight = availableHeight - scrollingHeaderHeight - 24 - (visualTheme == .ios3 ? 8 : 14)
        return List {
            Section {
                scrollingHeader
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        scrollingHeaderHeight = $0
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .modifier(UpdatesFilterSectionMargins())

            if showsInstalled {
                if !installedEntries.isEmpty {
                    ForEach(installedEntries) { item in
                        Section {
                            InstalledAppUpdateRow(entry: item.entry, store: item.store) { candidate in
                                guard selectedAppDestination == nil else { return }
                                selectedAppDestination = InstalledAppDestination(app: candidate.app, source: candidate.source)
                            }
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }
                } else {
                    installedEmptyState(availableHeight: emptyStateHeight)
                }
            } else {
                feedRows(emptyStateHeight)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 12, for: .scrollContent)
        .contentMargins(.bottom, 12, for: .scrollContent)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .listSectionSpacing(visualTheme == .ios3 ? 8 : 10)
        .modifier(AppThemedScreen())
        .navigationDestination(item: $selectedAppDestination) { destination in
            AppDetailsScreen(app: destination.app, source: destination.source)
        }
        .navigationDestination(isPresented: $showingInstallationLocations) {
            InstallationLocationsScreen(containers: containers)
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic),
                    prompt: showsInstalled ? "Search installed apps" : "Search apps")
        .refreshable {
            await MainActor.run { winterSnowScene?.refreshSnow() }
            await AppRefreshFeedback.perform {
                if showsInstalled {
                    for location in locationStores { await location.refresh(sources: catalog.sources) }
                } else {
                    await catalog.refreshAndWait()
                }
            }
        }
        .toolbar {
            if showsInstalled {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        InstallationLocationsScreen(containers: containers)
                    } label: {
                        Image(systemName: "folder.badge.gearshape")
                            .modifier(AppToolbarLabel())
                    }
                    .modifier(NativeControlSound())
                    .accessibilityLabel("Installation Location Settings")
                }
                .appToolbarBackground(visualTheme)
            }
        }
    }

    private var needsLocationSetup: Bool {
        locationStores.contains {
            !$0.canScan || $0.errorMessage != nil
                || ($0.isDeviceTracking && (!$0.canAutomaticallyScanDevice || $0.deviceScanFailed))
        }
    }

    @ViewBuilder private func installedEmptyState(availableHeight: CGFloat) -> some View {
        Section {
            LibraryEmptyStateCard(minimumHeight: availableHeight) {
                installedEmptyStateContent
            }
        }
    }

    @ViewBuilder private var installedEmptyStateContent: some View {
        if !query.isEmpty && locationStores.contains(where: { !$0.entries.isEmpty }) {
            ContentUnavailableView("No Matching Apps", systemImage: "magnifyingglass",
                                   description: Text("Try another name or bundle identifier."))
        } else if locationStores.contains(where: \.isChecking) {
            VStack(spacing: 12) {
                ProgressView()
                Text("Reading installed apps and checking your sources…")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 24)
        } else {
            ContentUnavailableView {
                Label(needsLocationSetup ? "Connect Your Apps" : "No Installed Apps Found",
                      systemImage: "square.stack.3d.up")
            } description: {
                Text(needsLocationSetup
                    ? "Manage your installation locations to detect installed apps and check for updates."
                    : "Check your installation locations to find apps installed on your device or in a container.")
            } actions: {
                appButton("Installation Locations") {
                    showingInstallationLocations = true
                }
                .modifier(AppGlassProminentButton())
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("updates.connectLocations")
            }
        }
    }
}
