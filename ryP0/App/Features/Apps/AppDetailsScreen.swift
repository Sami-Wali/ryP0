import SwiftUI

// MARK: - App Details Screen

struct AppDetailsScreen: View {
    @Environment(\.winterSnowScene) private var winterSnowScene

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var classicHeroTitleSize: CGFloat = 21
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    private let initialApp: RepositoryApp
    private let entrySource: RepositorySource?
    private let preferredInstaller: LocalIPAInstaller?
    private var source: RepositorySource { entrySource ?? catalog.activeSource }
    private let screenshotClient: AppScreenshotClient
    private let descriptionClient: AppDescriptionClient?
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var catalog: CatalogStore
    @ObservedObject private var favorites = FavoritesStore.shared
    @ObservedObject private var registeredInstallers: RegisteredInstallerStore
    @ObservedObject private var installerAvailability: InstallerAvailability
    @AppStorage(AppPackageFormat.preferenceKey) private var preferTIPA = false
    private var preferredFormat: AppPackageFormat { preferTIPA ? .tipa : .ipa }
    @AppStorage(InstallerAvailability.showAllPreferenceKey) private var showAllInstallers = false
    @State private var installError: String?
    @State private var isInstalling = false
    @State private var liveHistory: GitHubReleaseHistory?
    @State private var liveCacheRevision = 0
    @State private var liveError: String?
    @State private var isLoadingLive = false
    @State private var isDescriptionExpanded = false
    @State private var areVersionsExpanded = true
    @State private var showingAllVersions = false
    @State private var selectedVersionChannel: VersionChannel?
    @State private var hasChosenVersionChannel = false
    @State private var discoveredScreenshots: [AppScreenshot] = []
    @State private var resolvedScreenshotID: String?
    @State private var descriptionResponse: AppDetailCopy.Response?

    // MARK: - Initialization

    init(app: RepositoryApp, source: RepositorySource? = nil, screenshotClient: AppScreenshotClient = .shared,
         descriptionClient: AppDescriptionClient? = .shared, preferredInstaller: LocalIPAInstaller? = nil,
         installerAvailability: InstallerAvailability? = nil, registeredInstallerStore: RegisteredInstallerStore? = nil) {
        _installerAvailability = ObservedObject(wrappedValue: installerAvailability ?? .shared)
        _registeredInstallers = ObservedObject(wrappedValue: registeredInstallerStore ?? .shared)
        self.preferredInstaller = preferredInstaller
        initialApp = app
        entrySource = source
        self.screenshotClient = screenshotClient
        self.descriptionClient = descriptionClient
    }

    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }

    // Keep the detail screen in sync with a successful catalog edit.
    private var app: RepositoryApp {
        catalog.snapshot(for: source)?.browseIndex.appsByID[initialApp.id] ?? initialApp
    }

    private var detailCopy: AppDetailCopy {
        AppDetailCopy(app: app, source: source, revision: liveCacheRevision,
                      discoveryEnabled: descriptionClient != nil)
    }

    // MARK: - App Summary

    private func hero(subtitle: String?) -> some View {
        let installers = installerAvailability.visibleInstallers(showAll: showAllInstallers, preferred: preferredInstaller)
        return VStack(alignment: .leading, spacing: 14) {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
        layout {
            AppIconView(url: app.iconURL, size: visualTheme == .ios3 ? 72 : 116)
            VStack(alignment: .leading, spacing: 8) {
                Text(app.name)
                    .font(.system(size: visualTheme == .ios3 ? classicHeroTitleSize : 25, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(app.developerName)
                    .font(visualTheme == .ios3 ? .subheadline : .system(size: 15))
                    .foregroundStyle(.secondary)
                    .lineLimit(visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize ? nil : 1)
                if catalog.isShowingMultipleSources {
                    Label(source.name, systemImage: "server.rack")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(visualTheme == .ios3 ? .footnote : .system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
                if app.isSourceOnlyPort {
                    Label("Build It Yourself", systemImage: "hammer.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selectedAccent.color)
                        .padding(.top, 4)
                } else if let url = app.browserDownloadURL {
                    appButton("Open in Safari", systemImage: "safari") { openURL(url) }
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .modifier(AppGlassActionSurface(
                            tint: selectedAccent.color.opacity(0.35),
                            fallbackFill: AnyShapeStyle(.tint), shape: Capsule()))
                        .accessibilityHint("Downloads open in Safari and are not saved in ryP0.")
                        .accessibilityAction { openURL(url) }
                        .accessibilityIdentifier("details.browserDownload")
                        .padding(.top, 4)
                    Text("Downloads open in Safari and are not saved in ryP0.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let latest = latestVersion,
                   CatalogClient.secureURL(latest.downloadURL) != nil {
                    Menu {
                        if projectInstallMembers.count > 1 {
                            ForEach(projectInstallMembers) { member in
                                if let preferred = member.preferredInstallVersion(format: preferredFormat),
                                   CatalogClient.secureURL(preferred.downloadURL) != nil {
                                    Menu(member.name) {
                                        Text(member.bundleIdentifier)
                                        appButton(verbatim: preferred.packageDownloadTitle, systemImage: "arrowshape.down.fill") { download(preferred) }
                                        installOptions(for: preferred, installers: installers)
                                    }
                                }
                            }
                        } else {
                            let preferred = projectInstallMembers.first?.preferredInstallVersion(format: preferredFormat) ?? latest
                            appButton(verbatim: preferred.packageDownloadTitle, systemImage: "arrowshape.down.fill") { download(preferred) }
                            installOptions(for: preferred, installers: installers)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isInstalling {
                                ProgressView()
                            } else {
                                Text("Install")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                            }
                        }
                        .font(.system(size: 16, weight: .bold))
                        .frame(minWidth: 108, minHeight: visualTheme == .ios3 ? 44 : 34)
                        .modifier(AppGlassActionSurface(
                            tint: selectedAccent.color.opacity(0.35),
                            fallbackFill: AnyShapeStyle(.tint),
                            shape: Capsule()
                        ))
                    }
                    .modifier(NativeControlSound())
                    .buttonStyle(.plain)
                    .disabled(isInstalling)
                    .accessibilityLabel("Install \(app.name) and choose installation method")
                    .accessibilityIdentifier("details.installMenu")
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !app.isSourceOnlyPort && githubProjectURL != nil && !source.isManagedCatalog && app.githubProjectCard != true {
            Divider()
            liveReleaseStatus
        }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(visualTheme == .ios3 ? 16 : 18)
        .background { AppCardSurface(cornerRadius: 22) }
    }

    private var liveReleaseStatus: some View {
        HStack(spacing: 8) {
            if isLoadingLive {
                ProgressView().controlSize(.small)
                Text("Checking live releases…")
            } else if liveHistory?.versions.isEmpty == false {
                Image(systemName: isBackupHistory ? "externaldrive.fill" : "bolt.fill")
                    .foregroundStyle(isBackupHistory ? .orange : .green)
                Text(isBackupHistory ? "Verified backup · upstream release unavailable"
                     : (liveHistory?.fetchedAt ?? .distantPast) < Date().addingTimeInterval(-60 * 60)
                       ? "Saved GitHub releases · Refresh temporarily unavailable"
                       : "Live GitHub releases")
            } else {
                Image(systemName: "info.circle")
                Text(liveError ?? String(localized: "Showing saved catalog versions")).lineLimit(2)
                Spacer(minLength: 0)
                if visualTheme == .ios3 {
                    appButton("Retry") { Task { await loadLive(force: true) } }
                        .buttonStyle(ClassicButtonStyle(prominent: false))
                } else {
                    appButton("Retry") { Task { await loadLive(force: true) } }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sourceProjectSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(String(localized: "Build from Source"))
            VStack(alignment: .leading, spacing: 14) {
                Text("Build this project yourself. Some ports also require game files from your own copy. Follow the project's build instructions.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let project = githubProjectURL {
                    Link(destination: project) {
                        Label("View Build Instructions", systemImage: "hammer")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .modifier(NativeControlSound())
                    .accessibilityIdentifier("details.buildInstructions")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background { AppCardSurface(cornerRadius: 18) }
        }
        .accessibilityIdentifier("details.sourceProject")
    }

    private func aboutSection(_ content: AppDetailCopy.About, reservesSpace: Bool) -> some View {
        let text: String
        switch content {
        case .text(let value): text = value
        case .loading: text = ""
        case .unavailable: text = String(localized: "No description available.")
        }
        let canExpand = text.count > 230 || text.components(separatedBy: .newlines).count > 5
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "About"))
            VStack(alignment: .leading, spacing: 8) {
                // Reserve the same five lines and action height for a lookup,
                // its result and offline fallback. Never show provisional copy.
                Text(text)
                    .font(visualTheme == .ios3 ? .subheadline : .system(size: 15))
                    .lineSpacing(3)
                    .lineLimit(isDescriptionExpanded ? Int.max : 5, reservesSpace: reservesSpace && !isDescriptionExpanded)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .overlay {
                        if content == .loading {
                            ProgressView("Loading description…")
                        }
                    }
                    .accessibilityIdentifier("details.about")
                if canExpand || reservesSpace {
                    appButton(isDescriptionExpanded ? "Show less" : "Read more") {
                        withAnimation(.smooth) { isDescriptionExpanded.toggle() }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .opacity(canExpand ? 1 : 0)
                    .disabled(!canExpand)
                    .accessibilityHidden(!canExpand)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background { AppCardSurface(cornerRadius: 18) }
        }
    }

    // MARK: - Versions and Releases

    // Emit releases directly into the page's lazy stack. A nested stack treats
    // an entire project's history as one tall row and cannot track its cards
    // independently when View All changes the scrollable content height.
    @ViewBuilder private var versionsSection: some View {
        let grouping = VersionChannelGrouping(versions: displayedVersions)
        let selected = selectedVersionChannel.flatMap { grouping.channels.contains($0) ? $0 : nil }
            ?? (app.githubProjectCard == true && !hasChosenVersionChannel
                && grouping.allVersions.isEmpty && grouping.channels.contains(.actions)
                ? .actions : nil)
        let versions = grouping.filtered(by: selected)
        let previewLimit = 4
        let visibleVersions = showingAllVersions ? versions : Array(versions.prefix(previewLimit))
        if grouping.channels.count > 1 || (app.githubProjectCard == true && grouping.channels.contains(.actions)) {
            VersionChannelTabs(grouping: grouping, selected: Binding(
                get: { selected }, set: {
                    selectedVersionChannel = $0
                    hasChosenVersionChannel = true
                    showingAllVersions = false
                }
            ))
            .padding(.bottom, 8)
        }
        appButton {
            withAnimation(reduceMotion || showingAllVersions ? nil : .smooth(duration: 0.25)) {
                areVersionsExpanded.toggle()
            }
        } label: {
            HStack {
                sectionTitle(isBackupHistory ? String(localized: "Backup Releases") :
                             !source.isManagedCatalog && liveHistory?.versions.isEmpty == false
                             ? String(localized: "Live Releases") : String(localized: "Versions"))
                Text("\(versions.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: areVersionsExpanded ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(areVersionsExpanded ? "Collapse releases" : "Expand releases")
        .padding(.bottom, areVersionsExpanded ? 2 : 0)
        if areVersionsExpanded && displayedVersions.isEmpty {
            Text("No downloadable versions are listed.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background { AppCardSurface(cornerRadius: 18) }
        } else if areVersionsExpanded {
            if app.githubProjectCard == true {
                ForEach(app.projectMembers(in: visibleVersions)) { member in
                    Section {
                        ForEach(member.versions) { version in versionCard(version) }
                    } header: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(member.name)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            Text(member.bundleIdentifier)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                    }
                }
                ForEach(visibleVersions.filter { app.installationIdentity(for: $0) == nil }) { version in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("IPA identity unavailable")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        versionCard(version)
                    }
                }
            } else {
                ForEach(visibleVersions) { version in versionCard(version) }
            }
            if versions.count > previewLimit {
                appButton {
                    // Cards now belong to the page's lazy stack, so it can
                    // animate their insertion while updating its scroll bounds.
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
                        showingAllVersions.toggle()
                    }
                } label: {
                    Text(showingAllVersions ? "Show less" : "View All")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selectedAccent.color)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityIdentifier(showingAllVersions ? "details.versions.showLess" : "details.versions.viewAll")
            }
        }
    }

    private func versionCard(_ version: AppVersion) -> some View {
        let installers = installerAvailability.visibleInstallers(showAll: showAllInstallers, preferred: preferredInstaller)
        return VStack(alignment: .trailing, spacing: 0) {
            VersionCard(version: version,
                               dateText: formattedDate(version.date), isInstalling: isInstalling,
                               installationAvailable: app.installationIdentity(for: version) != nil,
                               browserDownloadURL: app.browserDownloadURL,
                               onDownload: { download(version) }) {
                installOptions(for: version, installers: installers)
            }
        }
    }

    // MARK: - App Information

    private var informationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "Information"))
            VStack(spacing: 0) {
                if visualTheme == .ios3 {
                    ForEach(Array(classicInformationFields.enumerated()), id: \.offset) { index, field in
                        if index > 0 { classicInformationDivider }
                        informationRow(field.title, value: field.value)
                    }
                } else {
                if !app.isSourceOnlyPort {
                    informationRow(String(localized: "Bundle ID"), value: app.currentBundleIdentifier)
                    if app.knownBundleIdentifiers.count > 1 {
                        informationRow(String(localized: "All Bundle IDs"), value: app.knownBundleIdentifiers.joined(separator: "\n"))
                    }
                }
                informationRow(String(localized: "Developer"), value: app.developerName)
                if let category = app.category { informationRow(String(localized: "Category"), value: category) }
                if app.isSourceOnlyPort {
                    informationRow(String(localized: "Distribution"), value: PortDistribution.sourceCode.title)
                }
                if let minimum = latestVersion?.minOSVersion { informationRow(String(localized: "Requires iOS"), value: minimum) }
                if !app.isSourceOnlyPort, let status = app.status?.state {
                    informationRow(String(localized: "Source status"), value: sourceStatusTitle(status))
                }
                }
                if let url = githubProjectURL ?? CatalogClient.secureURL(app.githubURL) {
                    if visualTheme == .ios3 { classicInformationDivider }
                    Link(destination: url) {
                        Label {
                            Text("View project on GitHub")
                        } icon: {
                            if let icon = MenuIcons.github {
                                Image(uiImage: icon)
                            } else {
                                Image(systemName: "link")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    }
                    .modifier(NativeControlSound())
                }
            }
            .background { AppCardSurface(cornerRadius: 18) }
        }
    }

    private func sourceStatusTitle(_ state: String) -> String {
        switch state {
        case "healthy": String(localized: "Healthy")
        case "broken": String(localized: "Broken")
        case "update-error": String(localized: "Update Error")
        case "unknown": String(localized: "Unknown")
        default: state.capitalized
        }
    }

    private var classicInformationFields: [(title: String, value: String)] {
        var fields: [(title: String, value: String)] = []
        if !app.isSourceOnlyPort {
            fields.append((String(localized: "Bundle ID"), app.currentBundleIdentifier))
            if app.knownBundleIdentifiers.count > 1 {
                fields.append((String(localized: "All Bundle IDs"), app.knownBundleIdentifiers.joined(separator: "\n")))
            }
        }
        fields.append((String(localized: "Developer"), app.developerName))
        if let category = app.category { fields.append((String(localized: "Category"), category)) }
        if app.isSourceOnlyPort { fields.append((String(localized: "Distribution"), PortDistribution.sourceCode.title)) }
        if let minimum = latestVersion?.minOSVersion { fields.append((String(localized: "Requires iOS"), minimum)) }
        if !app.isSourceOnlyPort, let status = app.status?.state { fields.append((String(localized: "Source status"), sourceStatusTitle(status))) }
        return fields
    }

    private var classicInformationDivider: some View {
        ClassicPalette.border.opacity(0.65).frame(height: 0.5).padding(.horizontal, 16)
    }

    private func informationRow(_ title: String, value: String, horizontalPadding: CGFloat = 16) -> some View {
        let stacksLabels = visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize
        let layout = stacksLabels
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return layout {
            Text(title).foregroundStyle(.secondary)
            if !stacksLabels { Spacer(minLength: 8) }
            Text(value).multilineTextAlignment(stacksLabels ? .leading : .trailing).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.subheadline)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 13)
    }

    // MARK: - Permissions

    private func permissionsSection(_ permissions: AppPermissions) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "Permissions"))
            VStack(alignment: .leading, spacing: 8) {
                ForEach(permissions.entitlements ?? [], id: \.self) { item in
                    Text(item).font(.footnote).textSelection(.enabled)
                }
                ForEach((permissions.privacy ?? [:]).keys.sorted(), id: \.self) { key in
                    informationRow(key, value: permissions.privacy?[key] ?? "",
                                   horizontalPadding: visualTheme == .ios3 ? 0 : 16)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background { AppCardSurface(cornerRadius: 18) }
        }
    }

    @ViewBuilder private func sectionTitle(_ title: String) -> some View {
        if visualTheme == .ios3 {
            ClassicSectionTitle(title)
        } else {
            Text(title).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
        }
    }

    private var displayedVersions: [AppVersion] {
        app.isSourceOnlyPort ? [] : ReleaseVersionSelection.versions(for: app, liveHistory: liveHistory,
                                         managedCatalog: source.isManagedCatalog)
    }

    private var latestVersion: AppVersion? {
        app.isSourceOnlyPort ? nil : ReleaseVersionSelection.latest(for: app, liveHistory: liveHistory,
                                       managedCatalog: source.isManagedCatalog,
                                       preferredFormat: preferredFormat)
    }
    private var projectInstallMembers: [GitHubProjectMember] { app.projectInstallMembers(in: displayedVersions, preferredFormat: preferredFormat) }
    private var githubProjectURL: URL? { GitHubReleaseClient.projectURL(for: app) }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var declaredScreenshots: [AppScreenshot] { app.sourceScreenshots(isPad: isPad) }
    private var screenshotLookupID: String {
        "\(source.url)|\(app.id)|\(githubProjectURL?.absoluteString ?? "")|\(declaredScreenshots.map(\.id).joined(separator: "|"))|\(liveCacheRevision)"
    }
    private var screenshots: [AppScreenshot] {
        if !declaredScreenshots.isEmpty { return declaredScreenshots }
        return resolvedScreenshotID == screenshotLookupID ? discoveredScreenshots : []
    }
    private var isBackupHistory: Bool {
        !source.isManagedCatalog &&
            liveHistory?.preferredVersion?.downloadURL.contains("/releases/download/live-github-backups/") == true
    }

    // MARK: - View

    private var detailSectionSpacing: CGFloat { visualTheme == .ios3 ? 20 : 28 }

    var body: some View {
        let copy = detailCopy
        // Measure outside the scroll view so the previous content width cannot
        // feed back into the next layout when the window rotates or resizes.
        GeometryReader { viewport in
            let margin: CGFloat = visualTheme == .ios3 ? 16 : 20
            let columnWidth = min(720, max(0, viewport.size.width - 2 * margin))
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    hero(subtitle: copy.subtitle)
                        .padding(.bottom, detailSectionSpacing - 8)
                    if !declaredScreenshots.isEmpty {
                        AppScreenshotSection(images: declaredScreenshots, client: screenshotClient)
                            .padding(.bottom, detailSectionSpacing - 8)
                    }
                    // About and release controls form one group. Keep their gap
                    // balanced with the filters-to-heading gap, not a section break.
                    if let about = copy.about(descriptionResponse) {
                        aboutSection(about, reservesSpace: copy.needsLookup).padding(.bottom, 8)
                    }
                    if app.isSourceOnlyPort { sourceProjectSection }
                    else { versionsSection }
                    informationSection
                        .padding(.top, detailSectionSpacing - 8)
                    if !app.isSourceOnlyPort, let permissions = app.appPermissions {
                        permissionsSection(permissions).padding(.top, detailSectionSpacing - 8)
                    }
                    // Late README artwork must never push the text or release
                    // controls out from under the user's finger.
                    if declaredScreenshots.isEmpty, !screenshots.isEmpty {
                        AppScreenshotSection(images: screenshots, client: screenshotClient)
                            .padding(.top, detailSectionSpacing - 8)
                    }
                }
                .frame(width: columnWidth)
                .frame(width: viewport.size.width)
                .padding(.top, visualTheme == .ios3 ? 16 : 24)
                .padding(.bottom, 40)
            }
            .accessibilityIdentifier("details.scroll")
        }
        .background {
            if !visualTheme.usesCustomCanvas {
                AppCanvasBackground().ignoresSafeArea()
            }
        }
        .modifier(AppThemedScreen())
        .refreshable {
            await MainActor.run { winterSnowScene?.refreshSnow() }
            await AppRefreshFeedback.perform {
                if source.isManagedCatalog {
                    await catalog.refreshAndWait()
                } else {
                    await loadLive(force: true)
                }
                async let artwork: Void = loadScreenshots(force: true)
                async let explanation: Void = loadDescription(copy, force: true)
                _ = await (artwork, explanation)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ryp0CacheCleared)) { _ in
            liveHistory = nil
            liveError = nil
            isLoadingLive = false
            liveCacheRevision += 1
        }
        .task(id: "\(source.url)|\(app.id)|\(liveCacheRevision)") {
            if !source.isManagedCatalog { await loadLive() }
        }
        .task(id: screenshotLookupID) {
            // This task must live on the screen, not the initially empty gallery:
            // SwiftUI omits that empty child from the scroll view's layout tree.
            await loadScreenshots()
        }
        .onChange(of: copy) { _, _ in isDescriptionExpanded = false }
        .task(id: copy) { await loadDescription(copy) }
        .navigationTitle(visualTheme == .ios3 ? app.name : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                appButton(sound: favorites.contains(app.id, source: source.url) ? .unfavorite : .favorite) {
                    favorites.toggle(app.id, source: source.url)
                } label: {
                    Image(systemName: favorites.contains(app.id, source: source.url) ? "heart.fill" : "heart")
                        .modifier(AppToolbarLabel())
                }
                .accessibilityLabel(favorites.contains(app.id, source: source.url) ? "Remove Favorite" : "Add to Favorites")
            }
            .appToolbarBackground(visualTheme)
            ToolbarItem(placement: .topBarLeading) {
                appButton { dismiss() } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 18, weight: .bold))
                        .modifier(AppToolbarLabel())
                }
                .accessibilityLabel("Back")
            }
            .appToolbarBackground(visualTheme)
            ToolbarItem(placement: .topBarTrailing) {
                if let url = app.browserDownloadURL ?? CatalogClient.secureURL(latestVersion?.downloadURL) ?? githubProjectURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18, weight: .semibold))
                            .modifier(AppToolbarLabel())
                    }
                    .modifier(NativeControlSound())
                    .accessibilityLabel("Share app")
                }
            }
            .appToolbarBackground(visualTheme)
        }
        .alert("Installation", isPresented: Binding(
            get: { installError != nil }, set: { if !$0 { installError = nil } }
        )) {
            appButton("OK") { installError = nil }
        } message: { Text(installError ?? "") }

    }

    // MARK: - Remote Metadata

    private func loadScreenshots(force: Bool = false) async {
        let key = screenshotLookupID
        let images = await screenshotClient.screenshots(for: app, isPad: isPad, force: force)
        guard !Task.isCancelled, key == screenshotLookupID else { return }
        discoveredScreenshots = images
        resolvedScreenshotID = key
    }

    private func loadDescription(_ copy: AppDetailCopy, force: Bool = false) async {
        guard copy.needsLookup, let descriptionClient, copy == detailCopy else { return }
        let summary = await descriptionClient.description(for: app, force: force)
        guard !Task.isCancelled, copy == detailCopy else { return }
        descriptionResponse = AppDetailCopy.Response(request: copy, summary: summary)
    }

    // MARK: - Installation Options

    @ViewBuilder
    private func installOptions(for version: AppVersion, installers: [LocalIPAInstaller]) -> some View {
        if app.installationIdentity(for: version) != nil {
            ForEach(installers) { installer in
                appButton {
                    Task {
                        await install {
                            try await InstallerClient.handoff(version, of: app, to: installer)
                            if installer == .trollStore { installError = TrollStoreCompatibility.handoffNotice }
                        }
                    }
                } label: {
                    InstallerActionLabel(installer: installer)
                }
                .accessibilityHint(installer == .trollStore ? TrollStoreCompatibility.handoffNotice : "")
            }
            ForEach(registeredInstallers.compatible(format: version.packageFormat)) { installer in
                appButton {
                    Task {
                        await install {
                            try await registeredInstallers.handoff(version, of: app, to: installer)
                        }
                    }
                } label: {
                    Label("Install in \(installer.name)", systemImage: "shippingbox")
                }
                .accessibilityIdentifier("installer.dynamic.\(installer.id)")
            }

        }
    }

    // MARK: - Download and Installation Actions

    private func download(_ version: AppVersion) {
        if let url = app.browserDownloadURL { openURL(url); return }
        guard let installationApp = app.installationApp(for: version) else { return }
        DownloadStore.shared.start(app: installationApp, version: version, source: source.url)
    }

    private func install(_ action: () async throws -> Void) async {
        guard !isInstalling else { return }
        isInstalling = true
        defer { isInstalling = false }
        do { try await action() }
        catch { installError = error.localizedDescription }
    }

    // MARK: - Live Release History

    private func loadLive(force: Bool = false) async {
        guard !app.isSourceOnlyPort, !source.isManagedCatalog, app.githubProjectCard != true, githubProjectURL != nil,
              !isLoadingLive else { return }
        isLoadingLive = true
        let revision = liveCacheRevision
        defer { if revision == liveCacheRevision { isLoadingLive = false } }
        do {
            let history = try await GitHubReleaseClient.shared.history(
                for: app, force: force, managedCatalog: source.isManagedCatalog
            )
            guard !Task.isCancelled, revision == liveCacheRevision else { return }
            liveHistory = history
            liveError = nil
        } catch {
            guard !Task.isCancelled, revision == liveCacheRevision else { return }
            liveError = error.localizedDescription
        }
    }

    private func formattedDate(_ raw: String) -> String {
        let formatter = ISO8601DateFormatter()
        let date = formatter.date(from: raw) ?? formatter.date(from: "\(raw.prefix(10))T00:00:00Z")
        guard let date else { return raw.prefix(10).description }
        let output = DateFormatter()
        output.calendar = Calendar(identifier: .gregorian)
        output.locale = Locale.current
        output.dateStyle = .medium
        return output.string(from: date)
    }

}
