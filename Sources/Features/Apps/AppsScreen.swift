import SwiftUI

// MARK: - Apps Screen

struct AppsScreen: View {

    // MARK: - Dependencies and State

    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appTabIsActive) private var isTabActive
    @Environment(\.winterSnowScene) private var winterSnowScene
    @ObservedObject private var favorites = FavoritesStore.shared
    @StateObject private var refreshSettlement = AppsRefreshSettlement()
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue

    @State private var selectedCategory: String?
    @State private var selectedPortSection: PortDistribution = .readyIPA
    @State private var searchText = ""
    @State private var favoritesOnly = false
    @State private var editMode = EditMode.inactive
    @State private var showingSources = false
    @State private var showingSourceSelection = false
    @State private var navigationPath: [CatalogAppID] = []
    @State private var orderedIDs: [String] = []
    @State private var isReordering = false
    @State private var reorderError: String?
    @State private var liveContainerError: String?
    @State private var isReturningToContainer = false
    private let liveContainer: LiveContainerSession
    private let scrollToTopRequest: Int

    // MARK: - Initialization

    init(liveContainer: LiveContainerSession = .current, initialCategory: String? = nil,
         initialPortSection: PortDistribution = .readyIPA, scrollToTopRequest: Int = 0) {
        self.liveContainer = liveContainer
        self.scrollToTopRequest = scrollToTopRequest
        _selectedCategory = State(initialValue: initialCategory)
        _selectedPortSection = State(initialValue: initialPortSection)
    }

    // Custom glass fills must not depend on UIKit's initial system-blue tint.
    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }
    private var sourceTitle: String {
        catalog.isShowingMultipleSources ? String(localized: "Sources")
            : catalog.repository?.name ?? catalog.activeSource.name
    }
    private var isPortsCategory: Bool {
        selectedCategory?.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Ports") == .orderedSame
    }

    private var displayedApps: [CatalogAppEntry] {
        if selectedCategory == nil && isReordering && catalog.isEditingManagedCatalog, let index = catalog.browseIndex {
            let source = catalog.activeSource
            return orderedIDs.compactMap { id in
                guard let app = index.appsByID[id] else { return nil }
                return CatalogAppEntry(app: app, source: source, index: index.indices[id] ?? 0)
            }
        }
        let entries = catalog.appEntries(in: selectedCategory, matching: searchText)
        let isPorts = isPortsCategory
        guard isPorts || favoritesOnly else { return entries }
        return entries.filter {
            (!isPorts || $0.app.portSection == selectedPortSection) &&
            (!favoritesOnly || favorites.contains($0.app.id, source: $0.source.url))
        }
    }

    private var canReorder: Bool {
        false
    }

    // MARK: - View

    var body: some View {
        AppNavigationStack(path: $navigationPath) {
            Group {
                if !catalog.hasVisibleCatalog && catalog.isLoading {

                    ProgressView("Loading apps…")

                } else if !catalog.hasVisibleCatalog {

                    ContentUnavailableView(
                        "Could Not Load Apps",
                        systemImage: "wifi.exclamationmark",
                        description: Text(
                            catalog.visibleErrorMessage ?? String(localized: "Try again shortly.")
                        )
                    )

                } else {

                    catalogContent
                    .background {
                        // Animated themes use the stationary navigation canvas.
                        if !visualTheme.usesCustomCanvas {
                            AppCanvasBackground().ignoresSafeArea()
                        }
                    }
                }
            }
            .navigationDestination(for: CatalogAppID.self) { id in
                if let entry = catalog.app(for: id) {
                    AppDetailsScreen(app: entry.app, source: entry.source)
                } else {
                    ContentUnavailableView("App Unavailable", systemImage: "app.badge")
                }
            }
            .modifier(AppThemedScreen())
            .navigationTitle(sourceTitle)
            .navigationBarTitleDisplayMode(visualTheme == .ios3 ? .inline : .large)

            .toolbar {
                if visualTheme == .ios3 {
                    compactToolbar
                } else {
                ToolbarItemGroup(
                    placement: .topBarLeading
                ) {
                    Button {
                        winterSnowScene?.refreshSnow()
                        catalog.refresh()
                    } label: {
                        Image(
                            systemName: "arrow.clockwise"
                        )
                        .modifier(AppToolbarLabel())
                    }
                    .accessibilityLabel(
                        "Refresh catalog"
                    )

                    if liveContainer.isHosted {
                        Button {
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
                }
                .appToolbarBackground(visualTheme)

                ToolbarItemGroup(
                    placement: .topBarTrailing
                ) {

                    Button {
                        toggleFavorites()
                    } label: {
                        Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                            .modifier(AppToolbarLabel())
                    }
                    .disabled(isReordering)
                    .accessibilityLabel(favoritesOnly ? "Show all apps" : "Show favorites only")
                    .accessibilityValue(favoritesOnly ? "Favorites only" : "All apps")
                    .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
                    .accessibilityIdentifier("apps.favoritesFilter")

                    Menu {
                        sourceMenuItems
                    } label: {
                        Image(
                            systemName:
                                "server.rack"
                        )
                        .modifier(AppToolbarLabel())
                    }
                    .accessibilityLabel(
                        "Choose Sources"
                    )
                }
                .appToolbarBackground(visualTheme)
                }
            }

            .overlay(
                alignment: .top
            ) {
                if let error = catalog.visibleErrorMessage,
                   catalog.hasVisibleCatalog {

                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .background(
                            .regularMaterial,
                            in: Capsule()
                        )
                        .padding(.top, 8)
                }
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

            .onChange(
                of: catalog.browseIndex?.appIDs
            ) { _, ids in
                orderedIDs = ids ?? []
            }

            .alert(Text(verbatim: liveContainer.containerName), isPresented: Binding(
                get: { liveContainerError != nil },
                set: { if !$0 { liveContainerError = nil } }
            )) {
                Button("OK") { liveContainerError = nil }
            } message: {
                Text(liveContainerError ?? "")
            }

            .alert(
                "Could Not Reorder Apps",
                isPresented: Binding(
                    get: {
                        reorderError != nil
                    },
                    set: {
                        if !$0 {
                            reorderError = nil
                        }
                    }
                )
            ) {
                Button("OK") {
                    reorderError = nil
                }

            } message: {
                Text(
                    reorderError ?? ""
                )
            }
        }
        .environment(\.editMode, $editMode)
        .onAppear { catalog.refreshIfNeeded() }
        .onDisappear { refreshSettlement.cancel() }
        .onChange(of: navigationPath.isEmpty) { _, isRoot in
            if !isRoot { refreshSettlement.cancel() }
        }
        .onChange(of: catalog.selectedSourceIDs) { _, _ in
            refreshSettlement.cancel()
            editMode = .inactive
            selectedCategory = nil
            selectedPortSection = .readyIPA
            navigationPath.removeAll()
        }
        .onChange(of: isTabActive) { _, active in
            if !active { refreshSettlement.cancel() }
        }
        .onChange(of: scrollToTopRequest) { _, _ in
            navigationPath.removeAll()
            refreshSettlement.scrollToTop(animated: !reduceMotion)
        }
    }

    // MARK: - Classic Toolbar

    @ToolbarContentBuilder
    private var compactToolbar: some ToolbarContent {

        ToolbarItem(placement: .topBarLeading) {
            // Native item-group gaps can hide the title on narrow hosted screens.
            HStack(spacing: 6) {
                Button { catalog.refresh() } label: {
                    compactToolbarIcon("arrow.clockwise")
                }
                .accessibilityLabel("Refresh catalog")
                if liveContainer.isHosted {
                    Button { returnToLiveContainer() } label: {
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
                }
            }
            .buttonStyle(.plain)
        }
        .appToolbarBackground(visualTheme)
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 6) {
                Button { toggleFavorites() } label: {
                    compactToolbarIcon(favoritesOnly ? "heart.fill" : "heart")
                }
                .disabled(isReordering)
                .accessibilityLabel(favoritesOnly ? "Show all apps" : "Show favorites only")
                .accessibilityValue(favoritesOnly ? "Favorites only" : "All apps")
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
                .accessibilityIdentifier("apps.favoritesFilter")
                Menu {
                    sourceMenuItems
                } label: {
                    compactToolbarIcon("server.rack")
                }
                .accessibilityLabel("Choose Sources")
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
        editMode = .inactive
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            favoritesOnly.toggle()
        }
    }

    @ViewBuilder
    private var sourceMenuItems: some View {
        if catalog.sources.count > 1 {
            Button {
                catalog.showAllSources()
            } label: {
                Label("All Sources", systemImage: catalog.selectedSourceIDs.count == catalog.sources.count
                      ? "checkmark" : "square.stack")
            }
            Button("Choose Multiple Sources", systemImage: "checklist") { showingSourceSelection = true }
            Divider()
        }
        ForEach(catalog.sources) { source in
            Button {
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
        Button("Manage Sources", systemImage: "link") { showingSources = true }
    }

    // MARK: - Catalog List

    @ViewBuilder
    private var catalogContent: some View {
        let visibleApps = displayedApps
        // One native list owns both large-title scrolling and pull to refresh.
        // Admin's move handles use the same container instead of replacing it.
        List {
            catalogHeader(count: visibleApps.count)
                .background { AppsRefreshScrollAnchor(settlement: refreshSettlement) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            if visibleApps.isEmpty {
                emptyAppsView
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            appRows(visibleApps)
                .onMove(perform: canReorder ? moveApps : nil)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await refreshCatalog() }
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

    private func catalogHeader(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            searchField
            categoryPicker
            if isPortsCategory {
                Picker("Ports", selection: $selectedPortSection) {
                    ForEach(PortDistribution.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("apps.portDistribution")
            }
            Text(favoritesOnly ? String(localized: "\(count) favorites")
                 : isPortsCategory && selectedPortSection == .sourceCode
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
        ForEach(apps) { entry in
            CatalogAppCard(app: entry.app, index: entry.index, source: entry.source,
                           showsSource: catalog.isShowingMultipleSources, onOpen: {
                guard navigationPath.isEmpty else { return }
                navigationPath.append(entry.id)
            })
            .padding(.horizontal, 16)
            .padding(.vertical, visualTheme == .ios3 ? 4 : visualTheme == .winter ? 10 : 7)
        }
    }

    @ViewBuilder
    private var emptyAppsView: some View {
        if favoritesOnly {
            let isFiltered = selectedCategory != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ContentUnavailableView(
                isFiltered ? "No Matching Favorites" : "No Favorites Yet",
                systemImage: "heart",
                description: Text(isFiltered
                    ? "Try another category or search."
                    : "Add apps using the heart in their details or the long-press menu. Favorites are saved for each source.")
            )
        } else if isPortsCategory && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView {
                Label(selectedPortSection == .readyIPA ? String(localized: "No Ready-to-Install Ports") : String(localized: "No Source Projects"),
                      systemImage: selectedPortSection == .readyIPA ? "arrow.down.app" : "hammer")
            } description: {
                Text(selectedPortSection == .readyIPA
                     ? String(localized: "Ports with ready IPA builds appear here.")
                     : String(localized: "GitHub projects that require building from source appear here."))
            }
        } else {
            ContentUnavailableView.search(
                text: searchText.isEmpty ? (selectedCategory ?? String(localized: "Apps")) : searchText
            )
        }
    }

    // MARK: - Reorder

    private func moveApps(
        from source: IndexSet,
        to destination: Int
    ) {
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search apps", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityLabel("Search apps")
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .font(visualTheme == .ios3 ? .body : .system(size: 16))
        .padding(.horizontal, 16)
        .frame(minHeight: visualTheme == .ios3 ? 44 : 48,
               maxHeight: visualTheme == .ios3 ? nil : 48)
        .background {
            if visualTheme == .ios3 {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.white.shadow(.inner(color: .black.opacity(0.18), radius: 2, y: 1)))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(ClassicPalette.border, lineWidth: 1) }
            } else {
                AppCardSurface(cornerRadius: 24)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, visualTheme == .winter ? 12 : 8)
    }

    // MARK: - Category Picker

    private func categorySnowID(_ category: String?) -> String {
        category.map { "category.named.\($0)" } ?? "category.all"
    }

    private func selectCategory(_ category: String?) {
        if visualTheme == .winter, !reduceMotion {
            winterSnowScene?.dropCategorySnow(from: categorySnowID(category))
        }
        guard selectedCategory != category else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            selectedCategory = category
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
        Button { selectCategory(category) } label: {
            Text(title).font(.subheadline.weight(.bold))
        }
        .buttonStyle(ClassicButtonStyle(prominent: selectedCategory == category))
        .accessibilityAddTraits(selectedCategory == category ? .isSelected : [])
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
            selectedCategory == category

        return Button {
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
            selectedCategory == category

        return Button {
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

