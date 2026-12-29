import SwiftUI

// MARK: - Updates Filter

private enum UpdatesFilter: String, CaseIterable, Identifiable {
    case installed = "Installed Apps", latest = "Latest Updates", favorites = "Favorites"

    // MARK: - Properties

    var id: Self { self }
    var title: String {
        switch self {
        case .installed: String(localized: "Installed Apps")
        case .latest: String(localized: "Latest Updates")
        case .favorites: String(localized: "Favorites")
        }
    }
}

// MARK: - Updates Filter Transition

enum UpdatesFilterTransition {
    static func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.22)
    }
}

// MARK: - Updates Screen

struct UpdatesScreen: View {

    // MARK: - Dependencies and State

    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.appTabIsActive) private var tabActive
    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appCompactTabHeader) private var compactTabHeader
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 40
    @ObservedObject private var favorites: FavoritesStore
    @ObservedObject private var installedApps = InstalledAppsStore.shared
    @ObservedObject private var containers: InstalledAppContainersStore
    @AppStorage("ryp0.native.updates-container") private var containerSelection = "all"
    @State private var filter: UpdatesFilter = .installed
    @State private var query = ""
    @State private var notesEntry: ReleaseFeedEntry?
    private let usesInjectedStore: Bool
    private var favoritesOnly: Bool { filter == .favorites }

    // MARK: - Initialization

    init(installedApps: InstalledAppsStore? = nil, favorites: FavoritesStore? = nil,
         containers: InstalledAppContainersStore? = nil) {
        _installedApps = ObservedObject(wrappedValue: installedApps ?? .shared)
        _favorites = ObservedObject(wrappedValue: favorites ?? .shared)
        _containers = ObservedObject(wrappedValue: containers ?? .shared)
        usesInjectedStore = installedApps != nil
    }

    private var selectedContainer: InstalledAppContainer? {
        usesInjectedStore ? installedApps.container : InstalledAppContainer(rawValue: containerSelection)
    }

    private var activeStore: InstalledAppsStore {
        usesInjectedStore ? installedApps : selectedContainer.map { containers.store(for: $0) } ?? containers.liveContainer
    }

    private var locationStores: [InstalledAppsStore] {
        if usesInjectedStore || selectedContainer != nil { return [activeStore] }
        return containers.allStores
    }

    private var locationTitle: String { selectedContainer?.title ?? String(localized: "All Locations") }
    private var locationUpdateCount: Int {
        selectedContainer == nil ? containers.updateCount : activeStore.updateCount
    }

    // MARK: - Installation Location

    private var containerPicker: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Installation Location").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    containerMenu
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack {
                    Text("Installation Location").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    containerMenu
                }
            }
        }
    }

    private var containerMenu: some View {
        Menu {
            Picker("Installation Location", selection: Binding(
                get: { selectedContainer?.rawValue ?? "all" },
                set: { containerSelection = $0 }
            ).withSelectionSound) {
                Label("All Locations", systemImage: "square.stack.3d.up")
                    .tag("all")
                ForEach(InstalledAppContainer.allCases) { container in
                    let count = usesInjectedStore && container == installedApps.container
                        ? installedApps.updateCount : containers.store(for: container).updateCount
                    Label {
                        Text(count > 0 ? "\(container.title) · \(count)" : container.title)
                    } icon: {
                        InstallerIcon(installer: container.installer)
                    }
                    .tag(container.rawValue)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Text(locationTitle).lineLimit(1).minimumScaleFactor(0.8)
                if locationUpdateCount > 0 {
                    Text("\(locationUpdateCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.tint.opacity(0.12), in: Capsule())
                }
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.vertical, 6)
            .frame(minHeight: 44)
        }
        .modifier(NativeControlSound())
        .buttonStyle(.borderless)
        .accessibilityLabel("Installation Location")
        .accessibilityValue(String(localized: "\(locationTitle), \(locationUpdateCount) updates available"))
        .accessibilityIdentifier("updates.container")
    }

    // MARK: - Release Feed

    @State private var loadedFeed: (request: ReleaseFeedRequest, rows: [SourcedRelease])?

    private var feedRequest: ReleaseFeedRequest? {
        guard filter != .installed else { return nil }
        return ReleaseFeedRequest(catalogs: catalog.visibleCatalogs,
                                  favorites: favoritesOnly ? favorites.keys : nil,
                                  query: query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - View

    var body: some View {
        let request = feedRequest
        AppNavigationStack {
            // Keep the native scroll view, selector and animated backdrop alive.
            // Only the sections change when selecting another Updates filter.
            UpdatesListContent(store: activeStore, locationStores: locationStores, containers: containers, showsInstalled: filter == .installed, query: $query) {
                scrollingHeader
            } feedRows: { availableHeight in
                if let request, let loadedFeed, request.canReuseRows(from: loadedFeed.request) {
                    releaseSections(loadedFeed.rows, availableHeight: availableHeight)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .animation(UpdatesFilterTransition.animation(reduceMotion: reduceMotion), value: filter)
            .sheet(item: $notesEntry) { entry in
                ReleasePatchNotesSheet(entry: entry)
            }
            .navigationTitle("Updates")
            .navigationBarTitleDisplayMode(compactTabHeader || visualTheme == .ios3 ? .inline : .large)
        }
        .task(id: request) {
            guard let request, loadedFeed?.request != request else { return }
            do {
                if !request.query.isEmpty { try await Task.sleep(for: .milliseconds(90)) }
                let rows = try await request.load()
                try Task.checkCancellation()
                loadedFeed = (request, rows)
            } catch { /* Superseded feed request. */ }
        }
        .task(id: UpdatesRefreshRequest(active: tabActive, container: selectedContainer)) {
            if !usesInjectedStore, tabActive {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard !Task.isCancelled else { return }
                let sources = catalog.sources
                await withTaskGroup(of: Void.self) { group in
                    for store in locationStores {
                        group.addTask { await store.refreshOnTabVisit(sources: sources) }
                    }
                }
            }
        }
    }

    // MARK: - Filter Header

    /// The same ordinary scrolling row is used in every section. Keeping the
    /// native picker in an identical List environment preserves its shape.
    private var scrollingHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            filterPicker
                .accessibilityIdentifier("updates.filter")
            // Keep both layouts mounted in one full-width slot. Replacing the
            // Menu with Text inside an animated List row can interpolate its
            // clipping bounds over the subtitle's first glyphs.
            ZStack(alignment: .leading) {
                containerPicker
                    .opacity(filter == .installed ? 1 : 0)
                    .allowsHitTesting(filter == .installed)
                    .accessibilityHidden(filter != .installed)
                Text("Latest release per app · \(catalog.visibleSources.map(\.name).formatted(.list(type: .and)))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(filter == .installed ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(filter == .installed)
                    .accessibilityIdentifier("updates.releaseContext")
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            // The grouped row still clips its clear background to rounded
            // corners. Keep caption glyphs inside that edge, not on its mask.
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func releaseSections(_ entries: [SourcedRelease], availableHeight: CGFloat) -> some View {
        if entries.isEmpty {
            Section {
                LibraryEmptyStateCard(minimumHeight: availableHeight) {
                    VStack(spacing: 24) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: emptyStateIconSize))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(spacing: 4) {
                            Text("No Releases")
                                .font(.title3.bold())
                            Text(favoritesOnly ? "Save apps using the heart in their details or the long-press menu." : "No dated releases match this search in the selected sources.")
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                }
            }
        }
        ForEach(entries) { release in
            Section {
                ReleaseUpdateCard(entry: release.entry, source: release.source,
                                  showsSource: catalog.isShowingMultipleSources) { notesEntry = release.entry }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
    }

    // MARK: - Filter Controls

    @ViewBuilder
    private var filterPicker: some View {
        if visualTheme == .ios3 {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                ForEach(UpdatesFilter.allCases) { option in
                    appButton { filter = option } label: {
                        Text(option.title)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(ClassicButtonStyle(prominent: filter == option,
                                                   compact: !dynamicTypeSize.isAccessibilitySize))
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        } else if dynamicTypeSize.isAccessibilitySize {
            Picker("Show", selection: $filter.withSelectionSound) {
                ForEach(UpdatesFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Picker("Updates", selection: $filter.withSelectionSound) {
                ForEach(UpdatesFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.regular)
            .labelsHidden()
            .frame(maxWidth: .infinity, minHeight: 32)
            // UIKit aligns this control to physical pixels, which can place
            // its bottom fractionally outside SwiftUI's proposed frame.
            // Leave a point inside the capsule so that edge stays intact.
            .padding(1)
            .clipShape(Capsule())
            // A clear insetGrouped row still masks its top corners. Keep the
            // native capsule inside that mask so neither end is shaved off.
            .padding(.horizontal, 11)
            .padding(.top, 2)
        }
    }
}

// MARK: - Updates Filter Section Margins

struct UpdatesFilterSectionMargins: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.listSectionMargins(.top, 0)
        } else {
            content
        }
    }
}

private struct UpdatesRefreshRequest: Equatable {
    let active: Bool
    let container: InstalledAppContainer?
}
