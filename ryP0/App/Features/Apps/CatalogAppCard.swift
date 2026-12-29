import SwiftUI

// MARK: - Catalog App Card

/// Each list owns a stable navigation binding. A new snapshot replaces the
/// card reference even if its app ID and visible version haven't changed.
struct CatalogCardRow: View, Equatable {
    let entry: CatalogAppEntry
    let showsSource: Bool
    var preferredInstaller: LocalIPAInstaller? = nil
    @Binding var navigationPath: [CatalogAppID]

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry.card === rhs.entry.card && lhs.entry.source == rhs.entry.source &&
            lhs.showsSource == rhs.showsSource && lhs.preferredInstaller == rhs.preferredInstaller
    }

    var body: some View {
        CatalogAppCard(card: entry.card, source: entry.source, showsSource: showsSource,
                       preferredInstaller: preferredInstaller, onOpen: {
            guard navigationPath.isEmpty else { return }
            navigationPath.append(entry.id)
        })
    }
}

struct CatalogAppCard: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.winterSnowScene) private var winterSnowScene

    let card: CatalogCardData
    private var app: RepositoryApp { card.app }
    let onOpen: () -> Void
    var iconCache: IconImageCache = .shared
    private let source: RepositorySource
    private let showsSource: Bool
    private let preferredInstaller: LocalIPAInstaller?
    private var sourceLabel: String? { showsSource ? source.name : nil }
    private var snowID: String {
        showsSource ? "catalog.\(source.id).\(app.id)" : "catalog.\(app.id)"
    }

    @Environment(\.openURL) private var openURL
    @ObservedObject private var favorites = FavoritesStore.shared
    @ObservedObject private var registeredInstallers: RegisteredInstallerStore
    @ObservedObject private var installerAvailability: InstallerAvailability
    @AppStorage(AppPackageFormat.preferenceKey) private var preferTIPA = false
    private var preferredFormat: AppPackageFormat { preferTIPA ? .tipa : .ipa }
    @AppStorage(InstallerAvailability.showAllPreferenceKey) private var showAllInstallers = false

    @State private var installError: String?
    @State private var isResolving = false
    @State private var isSavingIcon = false
    @State private var iconMessage: String?
    @State private var iconTheme: AppCardTheme?
    @State private var iconThemeURL: String?

    // MARK: - Initialization

    init(app: RepositoryApp, index: Int, source: RepositorySource = .builtIn,
         showsSource: Bool = false, preferredInstaller: LocalIPAInstaller? = nil,
         onOpen: @escaping () -> Void, iconCache: IconImageCache = .shared,
         installerAvailability: InstallerAvailability? = nil, registeredInstallerStore: RegisteredInstallerStore? = nil) {
        self.init(card: CatalogCardData(app: app, index: index), source: source, showsSource: showsSource,
                  preferredInstaller: preferredInstaller, onOpen: onOpen, iconCache: iconCache,
                  installerAvailability: installerAvailability, registeredInstallerStore: registeredInstallerStore)
    }

    init(card: CatalogCardData, source: RepositorySource, showsSource: Bool,
         preferredInstaller: LocalIPAInstaller?, onOpen: @escaping () -> Void, iconCache: IconImageCache = .shared,
         installerAvailability: InstallerAvailability? = nil, registeredInstallerStore: RegisteredInstallerStore? = nil) {
        _installerAvailability = ObservedObject(wrappedValue: installerAvailability ?? .shared)
        _registeredInstallers = ObservedObject(wrappedValue: registeredInstallerStore ?? .shared)
        self.preferredInstaller = preferredInstaller
        self.card = card
        self.onOpen = onOpen
        self.source = source
        self.showsSource = showsSource
        self.iconCache = iconCache
        let iconURL = card.app.iconURL
        _iconTheme = State(initialValue: iconCache.memoryIcon(for: iconURL)?.theme)
        _iconThemeURL = State(initialValue: iconURL)
    }

    private var theme: AppCardTheme {
        let palette = iconThemeURL == app.iconURL ? iconTheme : iconCache.memoryIcon(for: app.iconURL)?.theme
        return palette ?? AppCardTheme.forApp(app, index: card.index)
    }

    private func updateIconTheme(_ icon: CachedAppIcon?) {
        if iconThemeURL != app.iconURL || iconTheme != icon?.theme {
            iconTheme = icon?.theme
            iconThemeURL = app.iconURL
        }
    }

    private var subtitle: String {
        card.subtitle ?? String(localized: "\(app.name) for iOS")
    }

    private var versionSummary: String {
        if card.isSourceOnlyPort {
            return GitHubReleaseClient.projectURL(for: app)?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                ?? String(localized: "Source code")
        }
        let version = card.displayVersion ?? String(localized: "Unavailable")
        return "\(version) · \(card.bundleID)"
    }

    private var categoryLabel: String? { card.category }

    private var visibleCategoryLabel: String? {
        let label = categoryLabel
        if card.isSourceOnlyPort && label?.caseInsensitiveCompare("Ports") == .orderedSame {
            return nil
        }
        return label
    }

    // MARK: - Card Content

    private static let cardHeight: CGFloat = 100

    private func cardFace(status: AppCardStatus) -> some View {
        HStack(spacing: 14) {

            AppIconView(
                url: app.iconURL,
                size: 64,
                onIconLoaded: updateIconTheme,
                cache: iconCache
            )

            VStack(
                alignment: .leading,
                spacing: 1
            ) {

                VStack(
                    alignment: .leading,
                    spacing: 1
                ) {

                    Text(app.name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(versionSummary)
                    .font(
                        .system(
                            size: 12.5
                        )
                    )
                    .foregroundStyle(
                        Color.white.opacity(0.68)
                    )
                    .lineLimit(1)

                    Text(sourceLabel ?? subtitle)
                        .font(
                            .system(
                                size: 12.5
                            )
                        )
                        .foregroundStyle(
                            Color.white.opacity(0.68)
                        )
                        .lineLimit(1)
                }
                .padding(
                    .trailing,
                    card.browserDownloadURL != nil ? 132 : 92
                )

                cardMetadata(status: status)
                    .padding(.top, 7)
            }
            .frame(
                maxWidth: .infinity,
                alignment: .leading
            )
        }
        .padding(
            .horizontal,
            16
        )
        .frame(
            maxWidth: .infinity,
            minHeight: Self.cardHeight,
            maxHeight: Self.cardHeight,
            alignment: .leading
        )
        .background {
            if visualTheme.usesCustomCanvas {
                AppCardSurface(cornerRadius: 22, snowID: snowID)
            } else {
                let cardTheme = theme
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [cardTheme.start, cardTheme.end],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
            }
        }
    }

    private func cardMetadata(status: AppCardStatus) -> some View {
        HStack(spacing: 7) {
            if card.isSourceOnlyPort {
                metadataBadge(Text("Build It Yourself"), systemImage: "hammer.fill")
            } else if differentiateWithoutColor {
                Image(systemName: status.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Circle()
                    .fill(status.color)
                    .strokeBorder(.white.opacity(0.2), lineWidth: 1)
                    .frame(width: 10, height: 10)
            }

            if let categoryLabel = visibleCategoryLabel {
                Rectangle()
                    .fill(.white.opacity(0.35))
                    .frame(width: 1, height: 11)

                metadataBadge(Text(categoryLabel), systemImage: categorySymbol(for: categoryLabel))
            }
            if card.hasTIPA, let symbol = MenuIcons.trollStore {
                Image(uiImage: symbol)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 1)
            }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .accessibilityHidden(true)
    }

    private func metadataBadge(_ title: Text, systemImage: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .imageScale(.medium)
            title
        }
        .font(.system(size: 10.5, weight: .semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background {
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.15), .white.opacity(0.06)],
                                     startPoint: .top, endPoint: .bottom))
                .strokeBorder(.white.opacity(0.26), lineWidth: 0.75)
        }
    }

    private func categorySymbol(for category: String) -> String {
        switch category.lowercased() {
        case "game", "games", "emu": "gamecontroller"
        case "ports": "arrow.left.arrow.right"
        case "tools", "utilities": "wrench.and.screwdriver"
        case "sideloading": "arrow.down.app"
        case "movies": "film"
        case "social": "person.2"
        case "32bit": "cpu"
        default: "tag"
        }
    }

    // MARK: - Classic Card

    private var classicCardFace: some View {
        HStack(alignment: .top, spacing: 12) {
            AppIconView(url: app.iconURL, size: 52, cache: iconCache)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.black)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(app.developerName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                if let sourceLabel {
                    Text(sourceLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text([card.isSourceOnlyPort ? String(localized: "Build It Yourself") : card.displayVersion,
                      visibleCategoryLabel].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ClassicPalette.blue)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // At accessible sizes the action gets its own line, rather than
            // reserving most of a narrow row for a floating Install button.
            .padding(.trailing, dynamicTypeSize.isAccessibilitySize ? 0 : (card.browserDownloadURL != nil ? 132 : 80))
        }
        .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 56 : 0)
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
        .background { AppCardSurface(cornerRadius: 10) }
    }

    // MARK: - View

    var body: some View {
        let cardStatus = AppCardStatus.forCard(card)

        appButton(
            action: onOpen
        ) {

            if visualTheme == .ios3 { classicCardFace }
            else { cardFace(status: cardStatus) }
        }

        .buttonStyle(.plain)

        .contentShape(
            .interaction,
            RoundedRectangle(
                cornerRadius: visualTheme == .ios3 ? 10 : 22,
                style: .continuous
            )
        )

        .contentShape(
            .contextMenuPreview,
            RoundedRectangle(
                cornerRadius: visualTheme == .ios3 ? 10 : 22,
                style: .continuous
            )
        )

        .accessibilityLabel(
            [String(localized: "View \(app.name)"), categoryLabel, card.hasTIPA ? "TIPA" : nil, sourceLabel].compactMap { $0 }.joined(separator: ", ")
        )
        .accessibilityValue(visualTheme == .ios3 ? "" : card.isSourceOnlyPort
            ? String(localized: "Build It Yourself") : cardStatus.localizedLabel)
        .accessibilityHint(visualTheme == .ios3 ? "" : card.isSourceOnlyPort
            ? String(localized: "View source code and build instructions") : cardStatus.explanation)

        .modifier(AppContextMenu(observesPresentation: visualTheme == .winter, onPresent: {
            if !reduceMotion { winterSnowScene?.dropCardSnow(from: snowID) }
        }, menuItems: { InstalledUpdateMenuContent { cardContextMenu } }, preview: { cardMenuPreview(status: cardStatus) }))

        .alert("App Icon", isPresented: Binding(
            get: { iconMessage != nil }, set: { if !$0 { iconMessage = nil } }
        )) {
            appButton("OK") { iconMessage = nil }
        } message: { Text(iconMessage ?? "") }
        .overlay(
            alignment: (visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize) ? .bottomTrailing : .trailing
        ) {

            if card.isSourceOnlyPort {
                sourceProjectAction
            } else if let url = card.browserDownloadURL {
                appButton { openURL(url) } label: { installActionLabel }
                    .buttonStyle(.plain)
                    .accessibilityHint("Downloads open in Safari and are not saved in ryP0.")
                    .accessibilityIdentifier("app.browserDownload.\(app.id)")
                    .padding(.trailing, 16)
                    .padding(.bottom, (visualTheme == .ios3) && dynamicTypeSize.isAccessibilitySize ? 12 : 0)
            } else {
            Menu {
                InstalledUpdateMenuContent {
                    let installers = installerAvailability.visibleInstallers(
                        showAll: showAllInstallers, preferred: preferredInstaller)
                    if app.githubProjectCard == true {
                        projectInstallMenu(installers: installers)
                    } else {

                    appButton {
                        Task {
                            await installLatest()
                        }
                    } label: {
                        Label(
                            app.preferredInstallVersion(format: preferredFormat)?.packageDownloadTitle ?? String(localized: "Download IPA"),
                            systemImage: "arrowshape.down.fill"
                        )
                    }

                    if app.versions.count > 1 {

                        Menu(
                            "Other Versions",
                            systemImage:
                                "clock.arrow.circlepath"
                        ) {

                            ForEach(
                                app.versions.dropFirst()
                            ) { version in

                                if CatalogClient.secureURL(
                                        version.downloadURL
                                    ) != nil {

                                    Menu(version.displayVersion) {
                                        appButton(verbatim: version.packageDownloadTitle) { startDownload(version) }
                                        registeredInstallerOptions(version: version)
                                    }
                                }
                            }
                        }
                    }

                    if app.preferredInstallVersion(format: preferredFormat) != nil {
                        installerMenuOptions(installers)
                    }
                    }
                }
            } label: {
                installActionLabel
            }
            .modifier(NativeControlSound())
            .accessibilityIdentifier("app.installMenu.\(app.id)")
            .buttonBorderShape(visualTheme == .ios3 ? .roundedRectangle(radius: 6) : .capsule)
            .contentShape([.interaction, .hoverEffect, .contextMenuPreview], installActionShape)

            .disabled(
                isResolving
            )

            .padding(
                .trailing,
                16
            )
            .padding(.bottom, (visualTheme == .ios3) && dynamicTypeSize.isAccessibilitySize ? 12 : 0)
            }

        }

        .alert(
            "Installation",
            isPresented: Binding(
                get: {
                    installError != nil
                },
                set: {
                    if !$0 {
                        installError = nil
                    }
                }
            )
        ) {

            appButton("OK") {
                installError = nil
            }

        } message: {

            Text(
                installError ?? ""
            )
        }
    }

    // MARK: - Context Menu

    @ViewBuilder private var cardContextMenu: some View {

        let isFavorite = favorites.contains(app.id, source: source.url)
        let multipleMembers = app.hasMultipleProjectMembers
        appButton(isFavorite ? "Remove Favorite" : "Add to Favorites",
               systemImage: isFavorite ? "heart.slash" : "heart",
               sound: isFavorite ? .unfavorite : .favorite) {
            favorites.toggle(app.id, source: source.url)
        }
        if multipleMembers {
            appButton("Choose App and Version", systemImage: "list.bullet") { onOpen() }
        } else if !card.isSourceOnlyPort {
            appButton(verbatim: card.browserDownloadURL != nil ? String(localized: "Copy Download Page Link") : String(localized: "Copy Latest IPA Link"), systemImage: "doc.on.doc") {
                Task { await copyLatestLink() }
            }
        }
        if !card.isSourceOnlyPort, card.browserDownloadURL == nil, !multipleMembers,
           let version = app.preferredInstallVersion(format: preferredFormat),
           CatalogClient.secureURL(version.downloadURL) != nil {
            registeredInstallerOptions(version: version)
        }
        if let project = GitHubReleaseClient.projectURL(for: app) {
            Link(destination: project) {
                Label {
                    Text("View GitHub Project")
                } icon: {
                    if let icon = MenuIcons.github {
                        Image(uiImage: icon)
                    } else {
                        Image(systemName: "link")
                    }
                }
            }
        }
        if !card.isSourceOnlyPort {
            appButton("Copy Bundle ID", systemImage: "number") {
                UIPasteboard.general.string = card.bundleID
            }
        }
        if let iconURL = CatalogClient.secureURL(app.iconURL) {
            Divider()
            appButton("Save Icon to Photos", systemImage: "square.and.arrow.down") {
                Task { await saveIconToPhotos() }
            }
            .disabled(isSavingIcon)
            appButton("Copy Icon URL", systemImage: "link") {
                UIPasteboard.general.url = iconURL
            }
        }
    }

    private func cardMenuPreview(status: AppCardStatus) -> some View {
        let width: CGFloat = 350
        let height = Self.cardHeight
        // The menu can give its preview less room than the scrolling card,
        // especially beside the actions in landscape.
        return GeometryReader { geometry in
            let size = geometry.size
            let scale = min(size.width / width, size.height / height, 1)
            cardFace(status: status)
                .overlay(alignment: .trailing) {
                    if card.isSourceOnlyPort { sourceProjectAction }
                    else { installActionLabel.padding(.trailing, 16) }
                }
                .frame(width: width, height: height)
                .scaleEffect(scale)
                .position(x: size.width / 2, y: size.height / 2)
        }
        .frame(idealWidth: width, maxWidth: width, idealHeight: height, maxHeight: height)
        // A menu preview must not replace the real card's snow receiver.
        .environment(\.winterSnowScene, nil)
        .allowsHitTesting(false)
    }

    private var installActionShape: AnyShape {
        if visualTheme == .ios3 {
            return AnyShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        return AnyShape(Capsule())
    }

    private var installActionLabel: some View {
        Group {

            if isResolving {

                ProgressView()

            } else {

                Text(card.browserDownloadURL != nil ? String(localized: "Open in Safari") : String(localized: "Install"))

            }
        }
        .font(
            .system(
                size: 14,
                weight: .bold
            )
        )
        .padding(
            .horizontal,
            15
        )
        .padding(
            .vertical,
            9
        )
        .frame(
            minWidth: 74,
            minHeight: visualTheme == .ios3 ? 44 : nil
        )
        .modifier(AppGlassActionSurface(
            tint: theme.button.opacity(0.35),
            foreground: .primary,
            fallbackFill: AnyShapeStyle(theme.button),
            fallbackForeground: Color(red: 0.11, green: 0.11, blue: 0.12),
            shape: installActionShape
        ))
        .contentShape([.hoverEffect, .contextMenuPreview], installActionShape)
    }

    // MARK: - Supporting Views and Actions

    private var sourceProjectAction: some View {
        appButton {
            if let project = GitHubReleaseClient.projectURL(for: app) { openURL(project) }
            else { onOpen() }
        } label: {
            Text("GitHub")
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 15)
                .padding(.vertical, 9)
                .frame(minWidth: 74, minHeight: visualTheme == .ios3 ? 44 : nil)
                .modifier(AppGlassActionSurface(
                    tint: theme.button.opacity(0.35),
                    foreground: .primary,
                    fallbackFill: AnyShapeStyle(theme.button),
                    fallbackForeground: Color(red: 0.11, green: 0.11, blue: 0.12),
                    shape: Capsule()
                ))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View \(app.name) on GitHub")
        .accessibilityHint("View source code and build instructions")
        .accessibilityIdentifier("app.sourceProject.\(app.id)")
        .padding(.trailing, 16)
        .padding(.bottom, (visualTheme == .ios3) && dynamicTypeSize.isAccessibilitySize ? 12 : 0)
    }

    @ViewBuilder private func projectInstallMenu(installers: [LocalIPAInstaller]) -> some View {
        let members = app.projectInstallMembers(in: app.versions, preferredFormat: preferredFormat)
        if members.count == 1, let member = members.first {
            projectInstallOptions(member, installers: installers)
        } else {
            ForEach(members) { member in
                Menu(member.name) { projectInstallOptions(member, installers: installers) }
            }
        }
        appButton("View All Versions", systemImage: "clock.arrow.circlepath") { onOpen() }
    }

    @ViewBuilder private func projectInstallOptions(_ member: GitHubProjectMember, installers: [LocalIPAInstaller]) -> some View {
        if let version = member.preferredInstallVersion(format: preferredFormat),
           CatalogClient.secureURL(version.downloadURL) != nil {
            appButton(verbatim: version.packageDownloadTitle, systemImage: "arrowshape.down.fill") {
                startDownload(version)
            }
            installerMenuOptions(installers, version: version)
        }
    }

    @ViewBuilder private func installerMenuOptions(_ installers: [LocalIPAInstaller], version: AppVersion? = nil) -> some View {
        ForEach(installers) { installer in
            appButton {
                Task { await installWith(installer, version: version) }
            } label: {
                InstallerActionLabel(installer: installer)
            }
            .accessibilityHint(installer == .trollStore ? TrollStoreCompatibility.handoffNotice : "")
        }
        registeredInstallerOptions(version: version)
    }

    @ViewBuilder private func registeredInstallerOptions(version: AppVersion?) -> some View {
        let format = version?.packageFormat ?? app.preferredInstallVersion(format: preferredFormat)?.packageFormat
        ForEach(registeredInstallers.compatible(format: format)) { installer in
            appButton {
                Task { await installRegistered(installer, version: version) }
            } label: {
                Label("Install in \(installer.name)", systemImage: "shippingbox")
            }
            .accessibilityIdentifier("installer.dynamic.\(installer.id)")
        }
    }

    private func startDownload(_ version: AppVersion) {
        if let url = card.browserDownloadURL { openURL(url); return }
        guard let installationApp = app.installationApp(for: version) else { return }
        DownloadStore.shared.start(app: installationApp, version: version, source: source.url)
    }

    private func resolvedVersion() async throws -> AppVersion {

        if source.isManagedCatalog || app.githubProjectCard == true {
            guard let version = app.preferredInstallVersion(format: preferredFormat) else {
                throw InstallerError.invalidDownload
            }
            return version
        }

        if GitHubReleaseClient.projectURL(
            for: app
        ) != nil,

            let live = try? await GitHubReleaseClient
            .shared
            .history(
                for: app,
                managedCatalog: source.isManagedCatalog
            ),

            let version = ReleaseVersionSelection.latest(
                for: app,
                liveHistory: live,
                managedCatalog: false,
                preferredFormat: preferredFormat
            ) {

            return version
        }

        guard let version =
            app.preferredInstallVersion(format: preferredFormat)
        else {

            throw InstallerError.invalidDownload
        }

        return version
    }

    private func installLatest() async {

        guard !isResolving else {
            return
        }

        isResolving = true

        defer {
            isResolving = false
        }

        do {

            let version =
                try await resolvedVersion()

            guard CatalogClient.secureURL(
                    version.downloadURL
                ) != nil
            else {

                throw InstallerError
                    .invalidDownload
            }

            startDownload(version)

        } catch {

            installError =
                error.localizedDescription
        }
    }

    private func saveIconToPhotos() async {
        guard !isSavingIcon else { return }
        isSavingIcon = true
        defer { isSavingIcon = false }
        do {
            try await AppIconExporter.shared.saveToPhotos(from: app.iconURL)
            iconMessage = String(localized: "Icon saved to Photos.")
        } catch { iconMessage = error.localizedDescription }
    }

    private func copyLatestLink() async {
        guard !isResolving else { return }
        isResolving = true
        defer { isResolving = false }
        do {
            let version = try await resolvedVersion()
            guard let url = card.browserDownloadURL ?? CatalogClient.secureURL(version.downloadURL) else {
                throw InstallerError.invalidDownload
            }
            UIPasteboard.general.url = url
        } catch { installError = error.localizedDescription }
    }

    private func installRegistered(_ installer: RegisteredInstaller, version selectedVersion: AppVersion?) async {
        guard !isResolving else { return }
        isResolving = true
        defer { isResolving = false }
        do {
            let version: AppVersion
            if let selectedVersion { version = selectedVersion }
            else { version = try await resolvedVersion() }
            try await registeredInstallers.handoff(version, of: app, to: installer)
        } catch { installError = error.localizedDescription }
    }

    private func installWith(
        _ installer: LocalIPAInstaller,
        version selectedVersion: AppVersion? = nil
    ) async {

        guard !isResolving else {
            return
        }

        isResolving = true

        defer {
            isResolving = false
        }

        do {

            let version: AppVersion
            if let selectedVersion { version = selectedVersion }
            else { version = try await resolvedVersion() }
            guard app.installationIdentity(for: version) != nil,
                  CatalogClient.secureURL(version.downloadURL) != nil else {
                throw InstallerError.invalidDownload
            }

            try await InstallerClient.handoff(version, of: app, to: installer)
            if installer == .trollStore { installError = TrollStoreCompatibility.handoffNotice }

        } catch {

            installError =
                error.localizedDescription
        }
    }
}
