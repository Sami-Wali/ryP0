import SwiftUI

/// Keeps catalog query, category, port distribution and favorites filtering together.
@MainActor
final class CatalogFilters: ObservableObject {
    @Published var category: String?
    @Published var portSection: PortDistribution
    @Published var query = ""
    @Published var favoritesOnly = false

    init(category: String? = nil, portSection: PortDistribution = .readyIPA) {
        self.category = category
        self.portSection = portSection
    }

    func resetCategory() {
        category = nil
        portSection = .readyIPA
    }
}

// MARK: - Apps Screen

struct AppsScreen: View {

    // MARK: - Dependencies and State

    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appCompactTabHeader) private var compactTabHeader
    @Environment(\.appTabIsActive) private var appTabIsActive
    @Environment(\.locale) private var locale
    @Environment(\.winterSnowScene) private var winterSnowScene
    @ObservedObject private var favorites = FavoritesStore.shared
    @StateObject private var refreshSettlement = AppsRefreshSettlement()
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue

    @StateObject private var filters: CatalogFilters
    private var search = CatalogSearch()
    @State private var showingSources = false
    @State private var showingSourceSelection = false
    @State private var navigationPath: [CatalogAppID] = []
    @State private var liveContainerError: String?
    @State private var isReturningToContainer = false
    private let liveContainer: LiveContainerSession
    private let scrollToTopRequest: Binding<Int>

    // MARK: - Initialization

    init(liveContainer: LiveContainerSession = .current, initialCategory: String? = nil,
         initialPortSection: PortDistribution = .readyIPA, scrollToTopRequest: Binding<Int> = .constant(0)) {
        self.liveContainer = liveContainer
        self.scrollToTopRequest = scrollToTopRequest
        _filters = StateObject(wrappedValue: CatalogFilters(category: initialCategory, portSection: initialPortSection))
    }

    // Custom glass fills must not depend on UIKit's initial system-blue tint.
    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }
    private var sourceTitle: String {
        catalog.isShowingMultipleSources ? String(localized: "Sources")
            : catalog.repository?.name ?? catalog.activeSource.name
    }
    private var isPortsCategory: Bool {
        filters.category?.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Ports") == .orderedSame
    }

    private func displayedApps(for request: CatalogSearch.Request) -> [CatalogAppEntry] {
        let entries = search.rows(for: request) ?? request.listing.entries
        let isPorts = isPortsCategory
        guard isPorts || filters.favoritesOnly else { return entries }
        return entries.filter {
            (!isPorts || $0.card.portSection == filters.portSection) &&
            (!filters.favoritesOnly || favorites.contains($0.id.appID, source: $0.source.url))
        }
    }

    // MARK: - View

    var body: some View {
        AppNavigationStack(path: $navigationPath) {
            GeometryReader { geometry in
                catalogContent(availableHeight: geometry.size.height)
                    .modifier(AppThemedScreen())
                    .navigationDestination(for: CatalogAppID.self, destination: appDestination)
                    .searchable(text: $filters.query, placement: .navigationBarDrawer(displayMode: .automatic),
                                prompt: "Search apps")
                    .refreshable { await refreshCatalog() }
                    .toolbar { nativeCatalogToolbar }
            }
            // Keep UIKit observers inside the stack so iPad can merge the
            // navigation toolbar with the tab bar at the root of this tab.
            .background {
                if visualTheme != .ios3 {
                    NativeAppsTabSelectionObserver {
                        scrollToTopRequest.wrappedValue += 1
                    }
                    .frame(width: 0, height: 0)
                    NativeTabPagePreloader().frame(width: 0, height: 0)
                }
            }
            .navigationTitle(sourceTitle)
            .navigationBarTitleDisplayMode(compactTabHeader || visualTheme == .ios3 ? .inline : .large)
        }
        .sheet(
            isPresented: $showingSources
        ) {
            SourcesScreen(
                asSheet: true
            )
        }
        .sheet(isPresented: $showingSourceSelection) {
            SourceSelectionScreen(selectedIDs: Set(catalog.selectedSourceIDs))
        }
        .alert(Text(verbatim: liveContainer.containerName), isPresented: Binding(
            get: { liveContainerError != nil },
            set: { if !$0 { liveContainerError = nil } }
        )) {
            appButton("OK") { liveContainerError = nil }
        } message: {
            Text(liveContainerError ?? "")
        }
        .onAppear { catalog.refreshIfNeeded() }
        .onDisappear { refreshSettlement.cancel() }
        .onChange(of: navigationPath.isEmpty, initial: true) { _, isRoot in
            if !isRoot {
                refreshSettlement.cancel()
            }
        }
        .onChange(of: catalog.selectedSourceIDs) { _, _ in
            refreshSettlement.cancel()
            filters.resetCategory()
            navigationPath.removeAll()
        }
        .modifier(AppsTabEvents(request: scrollToTopRequest, navigationPath: $navigationPath,
                                settlement: refreshSettlement))
    }

    @ViewBuilder private func appDestination(_ id: CatalogAppID) -> some View {
        if let entry = catalog.app(for: id) {
            AppDetailsScreen(app: entry.app, source: entry.source)
        } else {
            ContentUnavailableView("App Unavailable", systemImage: "app.badge")
        }
    }

    @ToolbarContentBuilder private var nativeCatalogToolbar: some ToolbarContent {
        if visualTheme == .ios3 {
            compactToolbar
        } else {
            if liveContainer.isHosted {
                ToolbarItem(placement: .topBarLeading) {
                    appButton {
                        returnToLiveContainer()
                    } label: {
                        Label {
                            Text(returnButtonTitle)
                        } icon: {
                            InstallerIcon(installer: liveContainer.hostInstaller ?? .liveContainer)
                        }
                        .labelStyle(.iconOnly)
                        .padding(.trailing, 6)
                        .modifier(AppToolbarLabel())
                    }
                    .disabled(isReturningToContainer)
                    .accessibilityLabel(Text(returnButtonTitle))
                    .accessibilityHint(Text(returnButtonHint))
                    .accessibilityIdentifier("apps.returnToLiveContainer")
                }
                .appToolbarBackground(visualTheme)
            }

            ToolbarItem(placement: .topBarTrailing) {
                appButton {
                    toggleFavorites()
                } label: {
                    Image(systemName: filters.favoritesOnly ? "heart.fill" : "heart")
                        .modifier(AppToolbarLabel())
                }
                .accessibilityLabel(filters.favoritesOnly ? "Show all apps" : "Show favorites only")
                .accessibilityValue(filters.favoritesOnly ? "Favorites only" : "All apps")
                .accessibilityAddTraits(filters.favoritesOnly ? .isSelected : [])
                .accessibilityIdentifier("apps.favoritesFilter")
            }
            .appToolbarBackground(visualTheme)

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    sourceMenuItems
                } label: {
                    Image(systemName: "server.rack")
                        .modifier(AppToolbarLabel())
                }
                .modifier(NativeControlSound())
                .accessibilityLabel("Choose Sources")
                .accessibilityIdentifier("apps.chooseSources")
            }
            .appToolbarBackground(visualTheme)
        }
    }

    // MARK: - Classic Toolbar

    @ToolbarContentBuilder
    private var compactToolbar: some ToolbarContent {

        if liveContainer.isHosted {
            ToolbarItem(placement: .topBarLeading) {
                appButton { returnToLiveContainer() } label: {
                    ZStack {
                        InstallerIcon(installer: liveContainer.hostInstaller ?? .liveContainer)
                    }
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background {
                        ClassicButtonSurface()
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .opacity(isReturningToContainer ? 0.45 : 1)
                }
                .disabled(isReturningToContainer)
                .accessibilityLabel(Text(returnButtonTitle))
                .accessibilityHint(Text(returnButtonHint))
                .accessibilityIdentifier("apps.returnToLiveContainer")
                .buttonStyle(.plain)
            }
            .appToolbarBackground(visualTheme)
        }
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 6) {
                appButton { toggleFavorites() } label: {
                    compactToolbarIcon(filters.favoritesOnly ? "heart.fill" : "heart")
                }

                .accessibilityLabel(filters.favoritesOnly ? "Show all apps" : "Show favorites only")
                .accessibilityValue(filters.favoritesOnly ? "Favorites only" : "All apps")
                .accessibilityAddTraits(filters.favoritesOnly ? .isSelected : [])
                .accessibilityIdentifier("apps.favoritesFilter")
                Menu {
                    sourceMenuItems
                } label: {
                    compactToolbarIcon("server.rack")
                }
                .modifier(NativeControlSound())
                .accessibilityLabel("Choose Sources")
                .accessibilityIdentifier("apps.chooseSources")
            }
            .buttonStyle(.plain)
        }
        .appToolbarBackground(visualTheme)
    }

    @ViewBuilder private func compactToolbarIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background { ClassicButtonSurface() }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var returnButtonTitle: String {
        liveContainer.returnButtonTitle
    }

    private var returnButtonHint: String {
        liveContainer.returnButtonHint
    }

    private func returnToLiveContainer() {
        guard !isReturningToContainer else { return }
        isReturningToContainer = true
        Task { @MainActor in
            defer { isReturningToContainer = false }
            do { try await liveContainer.returnToContainer() }
            catch { liveContainerError = error.localizedDescription }
        }
    }

    private func toggleFavorites() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            filters.favoritesOnly.toggle()
        }
    }

    @ViewBuilder
    private var sourceMenuItems: some View {
        CatalogSourceMenuItems(chooseMultiple: { showingSourceSelection = true },
                               manageSources: { showingSources = true })
    }

    // MARK: - Catalog List

    @ViewBuilder
    private func catalogContent(availableHeight: CGFloat) -> some View {
        let request = CatalogSearch.Request(listing: catalog.listing(in: filters.category), query: filters.query)
        let visibleApps = displayedApps(for: request)
        // One native list owns both large-title scrolling and pull to refresh.
        List {
            if catalog.hasVisibleCatalog {
                Section {
                    catalogFilters(count: visibleApps.count)
                        .background { AppsRefreshScrollAnchor(settlement: refreshSettlement) }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section {
                    if visibleApps.isEmpty {
                        emptyAppsView
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    appRows(visibleApps)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else {
                Group {
                    if catalog.isLoading {
                        ProgressView("Loading apps…")
                    } else {
                        ContentUnavailableView("Could Not Load Apps", systemImage: "wifi.exclamationmark",
                            description: Text(catalog.visibleErrorMessage ?? String(localized: "Try again shortly.")))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: max(0, availableHeight - 24))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.vertical, 12, for: .scrollContent)
        .contentMargins(.horizontal, 0, for: .scrollContent)
        .listSectionSpacing(visualTheme == .ios3 ? 8 : 10)
        .scrollContentBackground(.hidden)
        .background {
            if !visualTheme.usesCustomCanvas { AppCanvasBackground().ignoresSafeArea() }
        }
        .overlay(alignment: .top) {
            if let error = catalog.visibleErrorMessage, catalog.hasVisibleCatalog {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .task(id: request) { await search.update(request) }
        .onAppear { refreshSettlement.resumeScrollToTop() }
    }

    private func refreshCatalog() async {
        winterSnowScene?.refreshSnow()
        let refreshID = refreshSettlement.begin()
        await AppRefreshFeedback.perform {
            await catalog.refreshAndWait()
        }
        if !Task.isCancelled { refreshSettlement.schedule(for: refreshID) }
    }

    private func catalogFilters(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            categoryPicker
            if isPortsCategory {
                Picker("Ports", selection: $filters.portSection.withSelectionSound) {
                    ForEach(PortDistribution.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("apps.portDistribution")
            }
            Text(filters.favoritesOnly ? String(localized: "\(count) favorites")
                 : isPortsCategory && filters.portSection == .sourceCode
                 ? String(localized: "\(count) projects") : String(localized: "\(count) apps"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
        }
        .padding(.bottom, visualTheme == .ios3 ? 4 : 0)
    }

    // MARK: - App Cards

    private func appRows(_ apps: [CatalogAppEntry]) -> some DynamicViewContent {
        let showsSource = catalog.isShowingMultipleSources
        let verticalInset: CGFloat = visualTheme == .ios3 ? 4 : visualTheme == .winter ? 10 : 7
        return ForEach(apps) { entry in
            CatalogCardRow(entry: entry, showsSource: showsSource, navigationPath: $navigationPath)
                .equatable()
                .padding(.horizontal, 16)
                .padding(.vertical, verticalInset)
        }
    }

    @ViewBuilder
    private var emptyAppsView: some View {
        if filters.favoritesOnly {
            let isFiltered = filters.category != nil || !filters.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ContentUnavailableView(
                isFiltered ? "No Matching Favorites" : "No Favorites Yet",
                systemImage: "heart",
                description: Text(isFiltered
                    ? "Try another category or search."
                    : "Add apps using the heart in their details or the long-press menu. Favorites are saved for each source.")
            )
        } else if isPortsCategory && filters.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView {
                Label(filters.portSection == .readyIPA ? String(localized: "No Ready-to-Install Ports") : String(localized: "No Source Projects"),
                      systemImage: filters.portSection == .readyIPA ? "arrow.down.app" : "hammer")
            } description: {
                Text(filters.portSection == .readyIPA
                     ? String(localized: "Ports with ready IPA builds appear here.")
                     : String(localized: "GitHub projects that require building from source appear here."))
            }
        } else {
            ContentUnavailableView.search(
                text: filters.query.isEmpty ? (filters.category ?? String(localized: "Apps")) : filters.query
            )
        }
    }

    // MARK: - Category Picker

    private func categorySnowID(_ category: String?) -> String {
        category.map { "category.named.\($0)" } ?? "category.all"
    }

    private func selectCategory(_ category: String?) {
        if visualTheme == .winter, !reduceMotion {
            winterSnowScene?.dropCategorySnow(from: categorySnowID(category))
        }
        guard filters.category != category else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            filters.category = category
        }
    }

    // MARK: - Categories

    @ViewBuilder
    private var categoryPicker: some View {
        ScrollView(
            .horizontal,
            showsIndicators: false
        ) {
            if visualTheme == .ios3 {
                HStack(spacing: 4) {
                    classicCategoryButton(String(localized: "All Apps"), category: nil)
                    ForEach(catalog.visibleCategories, id: \.self) { category in
                        classicCategoryButton(category, category: category)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            } else if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 8) {
                    modernCategoryPicker
                }
            } else {
                legacyCategoryButtons
            }
        }
        .background(visualTheme == .standard ? Color(uiColor: .systemGroupedBackground) : Color.clear)
    }

    private func classicCategoryButton(_ title: String, category: String?) -> some View {
        appButton { selectCategory(category) } label: {
            Text(title).font(.subheadline.weight(.bold))
        }
        .buttonStyle(ClassicButtonStyle(prominent: filters.category == category))
        .accessibilityAddTraits(filters.category == category ? .isSelected : [])
    }

    // MARK: iOS 26 Liquid Glass

    @available(iOS 26.0, *)
    private var modernCategoryPicker: some View {
        HStack(spacing: 8) {
            modernCategoryButton(
                String(localized: "All Apps"),
                category: nil
            )

            ForEach(
                catalog.visibleCategories,
                id: \.self
            ) { category in

                modernCategoryButton(
                    category,
                    category: category
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @available(iOS 26.0, *)
    private func modernCategoryButton(
        _ title: String,
        category: String?
    ) -> some View {

        let isSelected =
            filters.category == category

        return appButton {
            selectCategory(category)

        } label: {
            Text(title)
                .font(
                    .subheadline
                        .weight(.semibold)
                )
                .padding(
                    .horizontal,
                    14
                )
                .padding(
                    .vertical,
                    8
                )
        }
        .buttonStyle(.plain)
        .foregroundStyle(
            isSelected
                ? Color.white
                : Color.primary
        )
        .glassEffect(
            .regular
                .tint(
                    isSelected
                        ? selectedAccent.color
                        : nil
                )
                .interactive(),
            in: Capsule()
        )
        .modifier(WinterSnowCollector(compact: true, id: categorySnowID(category), isCategory: true))
    }

    // MARK: iOS 18 and Earlier

    private var legacyCategoryButtons: some View {
        HStack(spacing: 8) {
            legacyCategoryButton(
                String(localized: "All Apps"),
                category: nil
            )

            ForEach(
                catalog.visibleCategories,
                id: \.self
            ) { category in

                legacyCategoryButton(
                    category,
                    category: category
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func legacyCategoryButton(
        _ title: String,
        category: String?
    ) -> some View {

        let isSelected =
            filters.category == category

        return appButton {
            selectCategory(category)

        } label: {
            Text(title)
                .font(
                    .subheadline
                        .weight(.semibold)
                )
                .padding(
                    .horizontal,
                    10
                )
                .padding(
                    .vertical,
                    5
                )
        }
        .buttonStyle(
            .borderedProminent
        )
        .tint(
            isSelected
                ? selectedAccent.color
                : Color(
                    uiColor:
                        .tertiarySystemFill
                )
        )
        .foregroundStyle(
            isSelected
                ? Color.white
                : Color.primary
        )
        .clipShape(
            Capsule()
        )
        .modifier(WinterSnowCollector(compact: true, id: categorySnowID(category), isCategory: true))
    }
}


/// Observe tab activity outside the catalog body. A tab tap only needs to
/// drive the scroll view unless there is a details screen to pop.
private struct AppsTabEvents: ViewModifier {
    @Environment(\.appTabIsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var request: Int
    @Binding var navigationPath: [CatalogAppID]
    let settlement: AppsRefreshSettlement

    func body(content: Content) -> some View {
        content
            .onChange(of: active) { _, active in
                if !active { settlement.cancel() }
            }
            .onChange(of: request) { _, _ in
                if !navigationPath.isEmpty { navigationPath.removeAll() }
                settlement.scrollToTop(animated: !reduceMotion)
            }
    }
}

private struct CatalogSourceMenuItems: View {
    @EnvironmentObject private var catalog: CatalogStore
    let chooseMultiple: () -> Void
    let manageSources: () -> Void

    var body: some View {
        if catalog.sources.count > 1 {
            appButton {
                catalog.showAllSources()
            } label: {
                Label("All Sources", systemImage: catalog.selectedSourceIDs.count == catalog.sources.count
                      ? "checkmark" : "square.stack")
            }
            appButton("Choose Multiple Sources", systemImage: "checklist") { chooseMultiple() }
            Divider()
        }
        ForEach(catalog.sources) { source in
            appButton {
                catalog.selectSource(source)
            } label: {
                if !catalog.isShowingMultipleSources && source.id == catalog.activeSourceID {
                    Label(source.name, systemImage: "checkmark")
                } else {
                    Text(source.name)
                }
            }
        }
        Divider()
        appButton("Manage Sources", systemImage: "link") { manageSources() }
    }
}
