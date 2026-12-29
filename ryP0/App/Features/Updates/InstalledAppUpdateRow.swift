import SwiftUI
import UniformTypeIdentifiers

// MARK: - Installed App Update Row

struct InstalledAppUpdateRow: View {

    // MARK: - Dependencies and State

    let entry: InstalledAppUpdate
    // The parent supplies the current entry. This row only uses the store's
    // immutable location and action methods, so it needs no second subscription.
    let store: InstalledAppsStore
    var onOpenApp: ((InstalledUpdateCandidate) -> Void)? = nil
    @ObservedObject private var registeredInstallers = RegisteredInstallerStore.shared
    @ObservedObject private var installerAvailability = InstallerAvailability.shared
    @AppStorage(InstallerAvailability.showAllPreferenceKey) private var showAllInstallers = false
    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @State private var showingNotes = false
    @State private var showingTrollStoreHandoff = false
    @State private var iconTheme: AppCardTheme?
    @State private var iconThemeURL: String?
    @State private var isInstalling = false
    @State private var installError: String?

    private var candidate: InstalledUpdateCandidate? { entry.selectedCandidate ?? entry.candidates.first }
    private var cardTheme: AppCardTheme? {
        guard let app = candidate?.app else { return nil }
        return (iconThemeURL == app.iconURL ? iconTheme : nil)
            ?? IconImageCache.shared.memoryIcon(for: app.iconURL)?.theme
            ?? AppCardTheme.forApp(app, index: 0)
    }
    private var primaryColor: Color { visualTheme == .ios3 ? .black : .white }
    private var secondaryColor: Color { visualTheme == .ios3 ? .secondary : .white.opacity(0.82) }
    private var hasNotes: Bool {
        entry.selectedCandidate?.version.localizedDescription?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
    private var categoryLabel: String? {
        let category = candidate?.app.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return category.isEmpty ? nil : category
    }
    private var headerVersion: String {
        entry.selectedCandidate.map { availableVersion($0) } ?? installedVersion
    }
    private var subtitle: String {
        guard let app = candidate?.app else { return String(localized: "\(entry.installed.name) for iOS") }
        return [app.subtitle, app.localizedDescription, String(localized: "\(entry.installed.name) for iOS")]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? entry.installed.name
    }

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader
            Rectangle()
                .fill(visualTheme == .ios3 ? ClassicPalette.border.opacity(0.6) : .white.opacity(0.12))
                .frame(height: 0.5)
                .padding(.horizontal, visualTheme == .ios3 ? 12 : 16)
                .accessibilityHidden(true)
            cardFooter
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if let candidate, let onOpenApp {
                appButton {
                    onOpenApp(candidate)
                } label: {
                    cardBackground
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "View \(candidate.app.name)"))
            } else {
                cardBackground
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingNotes) {
            if let candidate = entry.selectedCandidate {
                InstalledAppNotesSheet(candidate: candidate)
            }
        }
        .alert("Could Not Install", isPresented: Binding(
            get: { installError != nil }, set: { if !$0 { installError = nil } }
        )) {
            appButton("OK") { installError = nil }
        } message: { Text(installError ?? "") }
        .alert("TrollStore Handoff", isPresented: $showingTrollStoreHandoff) {
            appButton("OK", role: .cancel) {}
        } message: {
            Text(TrollStoreCompatibility.handoffNotice + " " + String(localized: "Return to ryP0 to rescan and check the installed version."))
        }
    }

    // MARK: - Installed App Summary

    private var cardHeader: some View {
        Group {
            if let candidate, let onOpenApp {
                appButton {
                    onOpenApp(candidate)
                } label: {
                    Group {
                        if visualTheme == .ios3 { classicCardHeader } else { standardCardHeader }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "Opens the app page"))
            } else {
                if visualTheme == .ios3 { classicCardHeader } else { standardCardHeader }
            }
        }
        .overlay(alignment: visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize ? .bottomTrailing : .trailing) {
            updateButton
                .padding(.trailing, 16)
                .padding(.bottom, visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize ? 12 : 0)
        }
    }

    private var standardCardHeader: some View {
        HStack(spacing: 12) {
            appIcon
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.installed.name)
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(primaryColor)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let categoryLabel {
                        Text(categoryLabel)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(secondaryColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 6).padding(.vertical, 2.5)
                            .background(.white.opacity(0.12), in: Capsule())
                            .frame(maxWidth: 88, alignment: .leading)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    statusBadge
                    locationBadge
                }
                .padding(.top, 4)
            }
            .padding(.trailing, 88)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
    }

    private var locationBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: store.isDeviceTracking ? "iphone" : "shippingbox.fill")
                .font(.system(size: 9.5, weight: .semibold))
            Text(store.container.title)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(secondaryColor)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(visualTheme == .ios3 ? ClassicPalette.blue.opacity(0.08) : .white.opacity(0.11), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Location: \(store.container.title)"))
    }

    private var classicCardHeader: some View {
        HStack(alignment: .top, spacing: 10) {
            appIcon
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.installed.name)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.black)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                if let categoryLabel {
                    Text(categoryLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ClassicPalette.blue)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, dynamicTypeSize.isAccessibilitySize ? 0 : 80)
        }
        .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 52 : 0)
        .padding(10)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
    }

    private var statusBadge: some View {
        Image(systemName: statusSymbol)
            .font(visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize ? .caption.weight(.bold) : .system(size: 11.5, weight: .bold))
            .foregroundStyle(statusColor)
            .padding(.horizontal, 7).padding(.vertical, 3.5)
            .background(visualTheme == .ios3 ? ClassicPalette.blue.opacity(0.1) : .white.opacity(0.19), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(statusTitle)
    }

    // MARK: - Versions and Update Actions

    private var availableSummary: String {
        entry.selectedCandidate.map { availableVersion($0) }
            ?? (entry.candidates.isEmpty ? String(localized: "Unavailable") : String(localized: "Choose source"))
    }

    private var versionAccessibilityLabel: String {
        "Installed: \(installedVersion) · Available: \(availableSummary) · \(String(localized: "Location: \(store.container.title)"))"
    }

    private var cardFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    versionTransitionRow
                    if visualTheme == .ios3 {
                        HStack(spacing: 6) {
                            statusBadge
                            locationBadge
                        }
                    }
                    if !entry.candidates.isEmpty || entry.selectedCandidate != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            sourceControl
                            patchNotesButton
                        }
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    versionTransitionRow
                    Spacer(minLength: 4)
                    if !entry.candidates.isEmpty {
                        sourceControl
                    }
                    patchNotesButton
                }
                if visualTheme == .ios3 {
                    HStack(spacing: 6) {
                        statusBadge
                        locationBadge
                    }
                }
            }
            if store.isDeviceTracking, entry.status == .updateAvailable, let selected = entry.selectedCandidate,
               selected.app.browserDownloadURL == nil {
                appButton {
                    Task { await install(selected, in: .trollStore) }
                } label: {
                    InstallerActionLabel(installer: .trollStore, title: String(localized: "Update with TrollStore"))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(visualTheme == .ios3 ? ClassicPalette.blue.opacity(0.08) : .white.opacity(0.1), in: Capsule())
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(primaryColor)
                .disabled(isInstalling)
                .accessibilityLabel("Update with TrollStore")
                .accessibilityIdentifier("installed.update.trollstore.\(entry.id)")
            }
            if entry.tracksAllReleases, let selected = entry.selectedCandidate {
                Text("All Channels · \(selected.channel.title)")
                    .font(.caption2).foregroundStyle(secondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("installed.update.all-channels.\(entry.id)")
            }
            if let note = entry.note, !note.isEmpty, entry.status != .needsSelection, entry.status != .noSource {
                Text(note).font(.caption2).foregroundStyle(secondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, visualTheme == .ios3 ? 12 : 16)
        .padding(.vertical, 8)
    }

    private var versionTransitionRow: some View {
        HStack(spacing: 5) {
            if entry.selectedCandidate != nil && installedVersion != availableSummary {
                Text(installedVersion)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryColor.opacity(0.82))
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(statusColor)
                Text(availableSummary)
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(primaryColor)
            } else {
                Text("\(installedVersion) · \(availableSummary)")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryColor)
            }
        }
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(versionAccessibilityLabel)
    }

    @ViewBuilder private var sourceControl: some View {
        if !entry.candidates.isEmpty {
            candidatePicker
        }
    }

    @ViewBuilder private var patchNotesButton: some View {
        if !entry.candidates.isEmpty {
            appButton { showingNotes = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Notes")
                        .font(dynamicTypeSize.isAccessibilitySize ? .subheadline.weight(.semibold) : .system(size: 11.5, weight: .semibold))
                }
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(visualTheme == .ios3 ? ClassicPalette.blue.opacity(0.08) : .white.opacity(0.11), in: Capsule())
            }
            .foregroundStyle(secondaryColor)
            .disabled(!hasNotes)
            .opacity(hasNotes ? 1 : 0.45)
            .accessibilityLabel("Patch Notes")
            .accessibilityIdentifier("installed.update.notes.\(entry.id)")
        }
    }

    @ViewBuilder private var updateButton: some View {
        if let selected = entry.selectedCandidate, let url = selected.app.browserDownloadURL {
            appButton("Open in Safari", systemImage: "safari") { openURL(url) }
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(.tint.opacity(0.15), in: Capsule())
                .accessibilityHint("Downloads open in Safari and are not saved in ryP0.")
                .accessibilityIdentifier("installed.update.browserDownload.\(entry.id)")
        } else {
        let installers = installerAvailability.visibleInstallers(showAll: showAllInstallers,
            preferred: store.offersContainerInstall ? store.container.installer : nil)
        Menu {
            if let selected = entry.selectedCandidate {
                InstalledUpdateMenuContent {
                    updateOptions(selected, installers: installers)
                }
            }
        } label: {
            Group {
                if isInstalling { ProgressView() }
                else { Text("Update") }
            }
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 15).padding(.vertical, 9)
                .frame(minWidth: 74, minHeight: visualTheme == .ios3 ? 44 : nil)
                .modifier(AppGlassActionSurface(
                    tint: (cardTheme?.button ?? .white).opacity(0.35), foreground: .primary,
                    fallbackFill: AnyShapeStyle(cardTheme?.button ?? .white),
                    fallbackForeground: Color(red: 0.11, green: 0.11, blue: 0.12), shape: Capsule()
                ))
        }
        .modifier(NativeControlSound())
        .disabled(entry.status != .updateAvailable || isInstalling)
        .opacity(entry.status == .updateAvailable ? 1 : 0.55)
        .accessibilityLabel("Update \(entry.installed.name)")
        .accessibilityHint("Choose a download or installer for the selected update")
        .accessibilityIdentifier("installed.update.menu.\(entry.id)")
        }
    }

    @ViewBuilder private func updateOptions(_ selected: InstalledUpdateCandidate, installers: [LocalIPAInstaller]) -> some View {
        appButton("Download Package", systemImage: "arrowshape.down.fill") { download(selected) }
        ForEach(installers) { installer in
            appButton {
                Task { await install(selected, in: installer) }
            } label: {
                InstallerActionLabel(installer: installer)
            }
        }
        registeredInstallerOptions(selected, version: selected.version)
        let history = VersionChannelGrouping(versions: selected.app.versions.filter {
            $0.id != selected.version.id && CatalogClient.secureURL($0.downloadURL) != nil
                && selected.app.installationIdentity(for: $0)?.bundleIdentifier == entry.installed.bundleIdentifier
        }).versions
        if !history.isEmpty {
            Menu("Other Versions", systemImage: "clock.arrow.circlepath") {
                ForEach(history) { version in
                    Menu("\(version.displayVersion) · \(VersionChannel(version.releaseChannel).title)") {
                        appButton(verbatim: version.packageDownloadTitle) { download(selected, version: version) }
                        registeredInstallerOptions(selected, version: version)
                    }
                }
            }
        }
    }

    @ViewBuilder private func registeredInstallerOptions(_ selected: InstalledUpdateCandidate, version: AppVersion) -> some View {
        ForEach(registeredInstallers.compatible(format: version.packageFormat)) { installer in
            appButton {
                Task {
                    guard !isInstalling else { return }
                    isInstalling = true
                    defer { isInstalling = false }
                    do {
                        guard selected.app.installationIdentity(for: version)?.bundleIdentifier == entry.installed.bundleIdentifier
                        else { throw InstallerError.invalidDownload }
                        try await registeredInstallers.handoff(version, of: selected.app, to: installer)
                    } catch { installError = error.localizedDescription }
                }
            } label: {
                Label("Install in \(installer.name)", systemImage: "shippingbox")
            }
            .accessibilityIdentifier("installer.dynamic.\(installer.id)")
        }
    }

    @ViewBuilder private var cardBackground: some View {
        if visualTheme == .ios3 {
            AppCardSurface(cornerRadius: 10)
        } else if visualTheme.usesCustomCanvas {
            // Keep the stroke inside the inset-grouped row's corner mask.
            AppCardSurface(cornerRadius: 26)
        } else {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [cardTheme?.start ?? Color(white: 0.22), cardTheme?.end ?? Color(white: 0.12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
        }
    }

    @ViewBuilder private var appIcon: some View {
        if let candidate {
            AppIconView(url: candidate.app.iconURL, size: visualTheme == .ios3 ? 46 : 52, onIconLoaded: { icon in
                let url = candidate.app.iconURL
                if iconThemeURL != url || iconTheme != icon?.theme {
                    iconThemeURL = url
                    iconTheme = icon?.theme
                }
            })
        } else {
            AppIconView(url: nil, size: visualTheme == .ios3 ? 46 : 52)
        }
    }

    private var candidatePicker: some View {
        Menu {
            ForEach(sourceOptions) { candidate in
                appButton {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        store.chooseCandidate(candidate.id, for: entry.installed.id)
                    }
                } label: {
                    if candidate.id == entry.selectedCandidate?.id
                        || (entry.tracksAllReleases && candidate.entryID == entry.selectedCandidate?.entryID) {
                        Label(sourceOptionTitle(candidate), systemImage: "checkmark")
                    } else {
                        Text(sourceOptionTitle(candidate))
                    }
                }
            }
            Divider()
            appButton("Choose Automatically") {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    store.clearChoice(for: entry.installed.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(entry.selectedCandidate?.source.name ?? String(localized: "Choose Source"))
                    .font(dynamicTypeSize.isAccessibilitySize ? .caption.weight(.semibold) : .system(size: 11.5, weight: .semibold))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 130, alignment: .leading)
            .background(visualTheme == .ios3 ? ClassicPalette.blue.opacity(0.08) : .white.opacity(0.11), in: Capsule())
            .foregroundStyle(secondaryColor)
        }
        .modifier(NativeControlSound())
        .transaction { $0.animation = nil }
        .accessibilityLabel("Source and channel for \(entry.installed.name)")
        .accessibilityValue(entry.selectedCandidate.map(candidateTitle) ?? String(localized: "Selection required"))
        .accessibilityIdentifier("installed.update.source.\(entry.id)")
    }

    private func candidateTitle(_ candidate: InstalledUpdateCandidate) -> String {
        "\(candidate.source.name) · \(candidate.version.sourceAppName ?? candidate.app.name) · \(candidate.channel.title) · \(availableVersion(candidate))"
    }

    private var sourceOptions: [InstalledUpdateCandidate] {
        guard entry.tracksAllReleases else { return entry.candidates }
        var seen = Set<String>()
        return entry.candidates.filter { seen.insert($0.entryID).inserted }
    }

    private func sourceOptionTitle(_ candidate: InstalledUpdateCandidate) -> String {
        guard entry.tracksAllReleases else { return candidateTitle(candidate) }
        return String(localized: "\(candidate.source.name) · \(candidate.version.sourceAppName ?? candidate.app.name) · All Channels")
    }

    private var installedVersion: String {
        guard let version = entry.installed.version, !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return entry.installed.buildVersion.map { String(localized: "Build \($0)") } ?? String(localized: "Unknown version")
        }
        return version
    }

    private func availableVersion(_ candidate: InstalledUpdateCandidate) -> String {
        guard InstalledVersionComparison.nonempty(candidate.version.version) != nil else {
            return candidate.displayVersion
        }
        return candidate.version.displayVersion
    }

    private var statusTitle: String {
        switch entry.status {
        case .updateAvailable: String(localized: "Update available")
        case .upToDate: String(localized: "Up to date")
        case .newerInstalled: String(localized: "Newer version installed")
        case .noSource: String(localized: "Not found in your sources")
        case .needsSelection: String(localized: "Choose a source or channel")
        case .unknownVersion: String(localized: "Version comparison unavailable")
        }
    }

    private var statusSymbol: String {
        switch entry.status {
        case .updateAvailable: "arrow.down.circle.fill"
        case .upToDate: "checkmark.circle.fill"
        case .newerInstalled: "arrow.up.circle"
        case .noSource: "questionmark.folder"
        case .needsSelection: "list.bullet"
        case .unknownVersion: "questionmark.circle"
        }
    }

    private var statusColor: Color {
        switch entry.status {
        case .updateAvailable: .accentColor
        case .upToDate: .green
        default: secondaryColor
        }
    }

    // MARK: - Download and Installation

    private func download(_ candidate: InstalledUpdateCandidate, version: AppVersion? = nil) {
        if let url = candidate.app.browserDownloadURL { openURL(url); return }
        let selected = version ?? candidate.version
        guard let app = candidate.app.installationApp(for: selected),
              app.bundleIdentifier == entry.installed.bundleIdentifier,
              CatalogClient.secureURL(selected.downloadURL) != nil else {
            installError = InstallerError.invalidDownload.localizedDescription
            return
        }
        DownloadStore.shared.start(app: app, version: selected, source: candidate.source.url)
    }

    @MainActor private func install(_ candidate: InstalledUpdateCandidate, in installer: LocalIPAInstaller) async {
        guard !isInstalling else { return }
        isInstalling = true
        defer { isInstalling = false }
        do {
            guard candidate.app.installationIdentity(for: candidate.version)?.bundleIdentifier == entry.installed.bundleIdentifier,
                  CatalogClient.secureURL(candidate.version.downloadURL) != nil else { throw InstallerError.invalidDownload }
            // Keep the same destination and busy-host checks as Apps' Install
            // menu. Returning from a handoff is never proof of installation.
            try await InstallerClient.handoff(candidate.version, of: candidate.app, to: installer)
            if installer == .trollStore { showingTrollStoreHandoff = true }
        } catch { installError = error.localizedDescription }
    }
}

// MARK: - Deferred installer menu preparation

/// Menu resolves this view when opening. Merely scrolling a card into view
/// must not parse and sort its complete version history on the main thread.
struct InstalledUpdateMenuContent<Content: View>: View {
    private let content: () -> Content
    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }
    var body: some View { content() }
}
