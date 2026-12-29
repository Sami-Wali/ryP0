import SwiftUI

// MARK: - Settings Screen

struct SettingsScreen: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appTabIsActive) private var tabActive
    @Environment(\.appCompactTabHeader) private var compactTabHeader
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var catalog: CatalogStore
    @AppStorage("ryp0.native.appearance") private var appearance = 0
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.system.rawValue
    @AppStorage(AppPackageFormat.preferenceKey) private var preferTIPA = false
    @AppStorage(InstallerAvailability.showAllPreferenceKey) private var showAllInstallers = false
    @AppStorage(InstalledReleaseTracking.preferenceKey) private var trackAllReleases = false
    @State private var showingSources = false
    @State private var showingAppearance: Bool
    @State private var width: CGFloat = 0
    @State private var confirmingClearCache = false
    @State private var cacheMessage: String?
    @State private var showingOnboardingWizard = false
    @State private var showingWhatsNew = false
    @State private var confirmingLanguageChange = false
    @State private var pendingLanguage: String? = nil

    private let onAppearanceVisibility: (Bool) -> Void

    init(showingAppearance: Bool = false, onAppearanceVisibility: @escaping (Bool) -> Void = { _ in }) {
        self.onAppearanceVisibility = onAppearanceVisibility
        _showingAppearance = State(initialValue: showingAppearance)
    }

    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }
    private var controlColor: Color { .settingsControl(theme: visualTheme, accent: selectedAccent) }
    private var selectedAppearance: AppAppearance { AppAppearance(storedValue: appearance) }

    // MARK: - View

    var body: some View {
        AppNavigationStack(animateCanvas: showingAppearance) {
            settingsContent
                // Kept outside the layouts so switching theme does not remove the page's source.
                .navigationDestination(isPresented: $showingAppearance) { AppearanceSettingsScreen() }
                .sheet(isPresented: $showingSources) { SourcesScreen(asSheet: true) }
                .alert("Clear Cache?", isPresented: $confirmingClearCache) {
                    appButton("Clear Cache", role: .destructive) {
                        Task {
                            do {
                                try await catalog.clearCachedData()
                                cacheMessage = String(localized: "Cache cleared. Your sources, settings, sign-in and IPA files were kept.")
                            } catch { cacheMessage = error.localizedDescription }
                        }
                    }
                    appButton("Cancel", role: .cancel) {}
                } message: {
                    Text("Only cached data will be removed.")
                }
                .alert("Cache", isPresented: Binding(
                    get: { cacheMessage != nil }, set: { if !$0 { cacheMessage = nil } }
                )) {
                    appButton("OK") { cacheMessage = nil }
                } message: { Text(cacheMessage ?? "") }
                .alert("Restart Required", isPresented: $confirmingLanguageChange) {
                    appButton("Restart App", role: .destructive) {
                        restartApp()
                    }
                    .accessibilityIdentifier("settings.language.restart")
                    appButton("Revert", role: .cancel) {
                        revertLanguage()
                    }
                    .accessibilityIdentifier("settings.language.revert")
                } message: {
                    Text("Restart the app to apply the new language and layout direction cleanly, or revert to keep the previous language.")
                }
                .onChange(of: confirmingLanguageChange) { isPresented in
                    if !isPresented {
                        pendingLanguage = nil
                    }
                }
                .fullScreenCover(isPresented: $showingOnboardingWizard) {
                    OnboardingSetupScreen(
                        isCompleted: Binding(
                            get: { false },
                            set: { _ in showingOnboardingWizard = false }
                        ),
                        showsWelcome: false
                    )
                }
                .fullScreenCover(isPresented: $showingWhatsNew) {
                    WhatsNewScreen { showingWhatsNew = false }
                }
        }
        .onChange(of: showingAppearance && tabActive, initial: true) { _, visible in
            onAppearanceVisibility(visible)
        }
    }

    // MARK: - Supporting Views and Actions

    /// The classic theme keeps its grouped list; every other theme uses tiles.
    @ViewBuilder private var settingsContent: some View {
        if visualTheme == .ios3 { settingsForm } else { settingsTiles }
    }

    private var settingsTiles: some View {
        ScrollView {
            VStack(spacing: 12) {
                SettingsAccountRow(color: controlColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .modifier(SettingsTileSurface(color: controlColor, interactive: false))
                LazyVGrid(columns: tileColumns, spacing: 12) {
                    sourcesTile
                    installationTile
                    updatesTile
                    appearanceTile
                    languageTile
                    storageTile
                }
                aboutTile
                socialLinks
            }
            .modifier(AppGlassGroup())
            .frame(maxWidth: SettingsLayout.maximumWidth)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .modifier(SettingsPageBackground())
        .modifier(AppThemedScreen())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(compactTabHeader ? .inline : .automatic)
    }

    private var tileColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : (width >= 600 ? 3 : 2)
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private var versionText: Text? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
        return Bundle.main.object(forInfoDictionaryKey: "RyP0BuildChannel") as? String == "beta"
            ? Text("Beta \(version)") : Text(verbatim: version)
    }

    private var appearanceTile: some View {
        appButton { showingAppearance = true } label: {
            SettingsTileLabel(title: "Appearance", value: "\(selectedAppearance.title) · \(selectedAccent.title)",
                              symbol: "paintpalette.fill", color: controlColor) {
                SettingsDisclosureIndicator()
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.appearance")
        .modifier(SettingsTileSurface(color: controlColor))
    }

    private var sourcesTile: some View {
        appButton { showingSources = true } label: {
            SettingsTileLabel(title: "Sources",
                              value: catalog.visibleSources.map(\.name).formatted(.list(type: .and)),
                              symbol: "link", color: controlColor) {
                Text(verbatim: "\(catalog.sources.count)")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.sources")
        .modifier(SettingsTileSurface(color: controlColor))
    }

    private var installationTile: some View {
        NavigationLink {
            settingsPage("Installation") {
                installationSection
                InstallerCompatibilitySection(tint: controlColor)
            }
        } label: {
            SettingsTileLabel(title: "Installation",
                              value: preferTIPA ? String(localized: "TIPA first") : String(localized: "IPA first"),
                              symbol: "shippingbox.fill", color: controlColor) { SettingsDisclosureIndicator() }
        }
        .modifier(NativeControlSound())
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.installation")
        .modifier(SettingsTileSurface(color: controlColor))
    }

    private var updatesTile: some View {
        SettingsTileLabel(title: "Updates", value: String(localized: "Track All Releases"),
                          symbol: "arrow.triangle.2.circlepath", color: controlColor) {
            releaseTrackingToggle.labelsHidden()
        }
        .modifier(SettingsTileSurface(color: controlColor, interactive: false))
    }

    private var languageTile: some View {
        let title = (AppLanguage(rawValue: language) ?? .system).nativeName
        return Menu {
            Picker("Language", selection: languageSelection.withSelectionSound) {
                ForEach(AppLanguage.allCases) { option in
                    Text(option.nativeName).tag(option.rawValue)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            SettingsTileLabel(title: "Language", value: title, symbol: "globe", color: controlColor) {
                SettingsMenuIndicator()
            }
        }
        .modifier(NativeControlSound())
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Language"))
        .accessibilityValue(Text(verbatim: title))
        .accessibilityIdentifier("settings.language")
        .modifier(SettingsTileSurface(color: controlColor))
    }

    private var storageTile: some View {
        appButton { confirmingClearCache = true } label: {
            SettingsTileLabel(title: "Storage", value: String(localized: "Clear Cache"),
                              symbol: "trash.fill", color: controlColor) {
                if catalog.isClearingCache { ProgressView() }
            }
        }
        .buttonStyle(.plain)
        .disabled(catalog.isClearingCache)
        .accessibilityIdentifier("settings.clear-cache")
        .modifier(SettingsTileSurface(color: controlColor))
    }

    private var aboutTile: some View {
        NavigationLink {
            settingsPage("About") { aboutSection }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "info.circle.fill").font(.title3).foregroundStyle(controlColor)
                    .accessibilityHidden(true)
                Text("About").font(.headline)
                Spacer(minLength: 8)
                SettingsDisclosureIndicator()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .modifier(NativeControlSound())
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.about")
        .modifier(SettingsTileSurface(color: controlColor))
    }

    private var socialLinks: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                 count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 10) {
            socialLink("GitHub", icon: MenuIcons.github, url: "https://github.com/Sami-Wali/ryP0")
            socialLink("Discord", icon: MenuIcons.discord, url: "https://discord.gg/6r2Eax4c5j")
            socialLink("YouTube", icon: MenuIcons.youtube, url: "https://www.youtube.com/@ry0_Offical")
            socialLink("@ry0_x", icon: MenuIcons.x, url: "https://x.com/ry0_X")
        }
    }

    private func socialLink(_ title: String, icon: UIImage?, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            VStack(spacing: 5) {
                Group {
                    if let icon { Image(uiImage: icon) } else { Image(systemName: "link") }
                }
                .foregroundStyle(controlColor)
                .frame(height: 24)
                Text(verbatim: title).font(.caption).foregroundStyle(Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .modifier(NativeControlSound())
        .buttonStyle(.plain)
        .modifier(SettingsTileSurface(color: controlColor))
    }

    private func settingsPage<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        Form {
            Group { content() }.modifier(AppThemedRows())
        }
        .modifier(AppThemedScreen())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var languageSelection: Binding<String> {
        Binding(
            get: { pendingLanguage ?? language },
            set: { newRaw in
                guard newRaw != language else { return }
                pendingLanguage = newRaw
                confirmingLanguageChange = true
            }
        )
    }

    private var releaseTrackingToggle: some View {
        Toggle(isOn: $trackAllReleases.withSelectionSound) {
            Label("Track All Releases", systemImage: "arrow.triangle.branch")
        }
        .tint(controlColor)
        .accessibilityIdentifier("settings.track-all-releases")
        .onChange(of: trackAllReleases) { _, _ in
            for store in InstalledAppContainersStore.shared.allStores { store.reloadReleaseTrackingPreference() }
        }
    }

    private var settingsForm: some View {
        Form {
            Group {
                Section { SettingsAccountRow(color: controlColor) }
                appearanceSection
                repositorySection
                installationSection
                updatesSection
                InstallerCompatibilitySection(tint: controlColor)
                storageSection
                aboutSection
                communitySection
            }
            .modifier(AppThemedRows())
        }
        .modifier(AppClassicFormLayout())
        .modifier(AppThemedScreen())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(compactTabHeader || visualTheme == .ios3 ? .inline : .automatic)
    }

    private var appearanceSection: some View {
        Section {
            appButton { showingAppearance = true } label: {
                HStack {
                    Label("Appearance", systemImage: "paintpalette.fill")
                    Spacer()
                    Text(selectedAppearance.title).foregroundStyle(.secondary)
                    SettingsDisclosureIndicator()
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings.theme")
            Picker(selection: languageSelection.withSelectionSound) {
                ForEach(AppLanguage.allCases) { option in
                    Text(option.nativeName).tag(option.rawValue)
                }
            } label: {
                Label {
                    Text("Language")
                } icon: {
                    if #available(iOS 17.4, *) {
                        Image(systemName: "translate")
                    } else {
                        Image(systemName: "character.bubble.fill")
                    }
                }
            }
            .pickerStyle(.menu)
            .tint(controlColor)
            .accessibilityLabel(Text("Language"))
            .accessibilityIdentifier("settings.language")
        } header: {
            Text("Appearance")
        }
    }

    private var repositorySection: some View {
        Section("Repository") {
                    appButton {
                        showingSources = true
                    } label: {
                        LabeledContent {
                            Text(verbatim: "\(catalog.sources.count)")
                        } label: {
                            Label("Manage Sources", systemImage: "link")
                        }
                    }
                    LabeledContent {
                        Text(catalog.visibleSources.map(\.name).formatted(.list(type: .and)))
                    } label: {
                        Label("Viewing", systemImage: "eye.fill")
                    }
        }
    }

    private var installationSection: some View {
        Section {
            NavigationLink { InstallationLocationsScreen() } label: {
                Label("Installation Locations", systemImage: "square.stack.3d.up.fill")
            }
            .modifier(NativeControlSound())
            NavigationLink { OtherInstallersScreen() } label: {
                Label("Other Installers", systemImage: "shippingbox")
            }
            .modifier(NativeControlSound())
            .accessibilityIdentifier("settings.other-installers")
            appButton {
                showingOnboardingWizard = true
            } label: {
                Label("Setup Container Installer", systemImage: "shippingbox.fill")
            }
            .tint(controlColor)
            .accessibilityIdentifier("settings.setup-container-installer")
            Toggle(isOn: $preferTIPA.withSelectionSound) {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Prefer TIPA")
                        Text(preferTIPA ? LocalizedStringKey("TIPA first · TrollStore") : LocalizedStringKey("IPA first · Standard sideloading"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    if preferTIPA, let symbol = MenuIcons.trollStore {
                        Image(uiImage: symbol)
                    } else {
                        Image(systemName: "doc.zipper")
                    }
                }
            }
            .tint(controlColor)
            .accessibilityIdentifier("settings.prefer-tipa")
            .onChange(of: preferTIPA) { _, _ in
                for store in InstalledAppContainersStore.shared.allStores { store.reloadPackagePreference() }
            }
            Toggle(isOn: $showAllInstallers.withSelectionSound) {
                Label("Show All Installers", systemImage: "list.bullet.rectangle.fill")
            }
            .tint(controlColor)
            .accessibilityIdentifier("settings.show-all-installers")
        } header: {
            Text("Installation")
        }
    }

    private var storageSection: some View {
        Section {
                    appButton(role: .destructive) {
                        confirmingClearCache = true
                    } label: {
                        HStack {
                            Label("Clear Cache", systemImage: "trash.fill")
                            Spacer()
                            if catalog.isClearingCache { ProgressView() }
                        }
                    }
                    .disabled(catalog.isClearingCache)
                    .accessibilityIdentifier("settings.clear-cache")
                } header: {
                    Text("Storage")
        }
    }

    private var updatesSection: some View {
        Section {
            releaseTrackingToggle
        } header: {
            Text("Installed App Updates")
        }
    }

    private var aboutSection: some View {
        Section("About") {
                    LabeledContent {
                        Text(verbatim: "ryP0")
                    } label: {
                        Label {
                            Text("App")
                        } icon: {
                            if let symbol = MenuIcons.ryP0 {
                                Image(uiImage: symbol)
                            } else {
                                Image(systemName: "app.fill")
                            }
                        }
                    }
                    if let versionText {
                        LabeledContent {
                            versionText
                        } label: {
                            Label("Version", systemImage: "number")
                        }
                    }
                    if WhatsNewScreen.isCurrentRelease {
                        appButton { showingWhatsNew = true } label: {
                            Label("What's New in \(WhatsNewScreen.release)", systemImage: "sparkles")
                        }
                        .accessibilityIdentifier("settings.whats-new")
                    }
                    NavigationLink {
                        DisclaimerScreen()
                    } label: {
                        Label("Disclaimer & Content Policy", systemImage: "shield.fill")
                    }
                    .modifier(NativeControlSound())
                    brandLink("GitHub", icon: MenuIcons.github, url: "https://github.com/Sami-Wali/ryP0")
        }
    }

    private var communitySection: some View {
        Section("Social Media") {
                    brandLink("Discord", icon: MenuIcons.discord, url: "https://discord.gg/6r2Eax4c5j")
                    brandLink("YouTube", icon: MenuIcons.youtube, url: "https://www.youtube.com/@ry0_Offical")
                    brandLink("@ry0_x", icon: MenuIcons.x, url: "https://x.com/ry0_X")
        }
    }

    private func brandLink(_ title: String, icon: UIImage?, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            Label {
                Text(title)
            } icon: {
                if let icon {
                    Image(uiImage: icon)
                } else {
                    Image(systemName: "link.circle.fill")
                }
            }
            .foregroundStyle(controlColor)
        }
        .modifier(NativeControlSound())
    }


    private func restartApp() {
        if let target = pendingLanguage {
            language = target
            AppLanguage.current(from: target).apply()
        }
        confirmingLanguageChange = false
        pendingLanguage = nil
        UserDefaults.standard.synchronize()
        #if DEBUG
        if NSClassFromString("XCTestCase") != nil {
            return
        }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            exit(0)
        }
    }

    private func revertLanguage() {
        confirmingLanguageChange = false
        pendingLanguage = nil
    }
}

private struct SettingsAccountRow: View {
    @ObservedObject private var session = RequestUserSession.shared
    @Environment(\.appTabIsActive) private var tabActive
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let credential = session.credential, credential.isValid {
                HStack(spacing: 14) {
                    avatar(for: credential.user.login)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "@\(credential.user.login)")
                            .font(.title3.bold())
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        HStack(spacing: 5) {
                            if let logo = MenuIcons.github {
                                Image(uiImage: logo)
                                    .renderingMode(.template)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 15, height: 15)
                                    .accessibilityHidden(true)
                            }
                            Text(verbatim: "GitHub")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    Menu {
                        appButton("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            Task { await session.signOut() }
                        }
                        .accessibilityIdentifier("settings.signOut")
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .background(.quaternary, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("GitHub")
                }
                .padding(.vertical, 6)
            } else {
                appButton { Task { await session.signIn() } } label: {
                    HStack(spacing: 12) {
                        githubIcon
                        if session.isSigningIn {
                            Text("Signing in…")
                            Spacer()
                            ProgressView()
                        } else {
                            Text("Sign in with GitHub")
                            Spacer()
                            Image(systemName: "arrow.forward").foregroundStyle(color).accessibilityHidden(true)
                        }
                    }
                    .font(.headline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.isSigningIn)
                .accessibilityIdentifier("settings.signIn")
            }
            if let error = session.error {
                Text(verbatim: error).font(.footnote).foregroundStyle(.red)
            }
        }
        .task(id: tabActive) {
            if tabActive { await session.refresh() }
        }
    }

    private func avatar(for login: String) -> some View {
        AsyncImage(url: URL(string: "https://github.com/\(login).png?size=192")) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Circle().fill(color.opacity(0.18))
                    .overlay {
                        Text(verbatim: login.prefix(1).uppercased())
                            .font(.title.bold())
                    }
            }
        }
        .id(login)
        .frame(width: 58, height: 58)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 1))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var githubIcon: some View {
        if let image = MenuIcons.github {
            Image(uiImage: image).renderingMode(.template).foregroundStyle(Color.primary).accessibilityHidden(true)
        } else {
            Image(systemName: "person.crop.circle").foregroundStyle(color).accessibilityHidden(true)
        }
    }
}

// MARK: - Settings Tiles

private enum SettingsLayout { static let maximumWidth: CGFloat = 680 }

private extension Color {
    /// Space Gray looks disabled on themed glass, so it borrows the theme's highlight.
    static func settingsControl(theme: AppVisualTheme, accent: AppAccent) -> Color {
        if theme == .ios3 { return ClassicPalette.blue }
        guard accent == .spaceGray else { return accent.color }
        return switch theme {
        case .winter: WinterPalette.ice
        case .aurora: AuroraPalette.mint
        case .orbit: OrbitPalette.cyan
        case .ps3: PS3Palette(accent: accent).highlight
        case .standard, .ios3: accent.color
        }
    }
}

private struct SettingsPageBackground: ViewModifier {
    @Environment(\.appVisualTheme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .standard { content.background(Color(uiColor: .systemGroupedBackground)) }
        else { content }
    }
}

struct SettingsTileSurface: ViewModifier {
    let color: Color
    var interactive = true

    func body(content: Content) -> some View {
        content.modifier(AppSelectionSurface(color: color, selected: false, interactive: interactive,
                                             shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }
}

struct SettingsDisclosureIndicator: View {
    var body: some View {
        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

struct SettingsMenuIndicator: View {
    var body: some View {
        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

struct SettingsTileLabel<Accessory: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: LocalizedStringKey
    let value: String
    let symbol: String
    let color: Color
    @ViewBuilder let accessory: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: symbol).font(.title3).foregroundStyle(color).accessibilityHidden(true)
                Spacer(minLength: 8)
                accessory
            }
            .frame(minHeight: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Color.primary)
                Text(verbatim: value).font(.subheadline).foregroundStyle(Color.primary.opacity(0.7))
            }
            // One line keeps every tile in a row the same height.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Appearance Settings Screen

struct AppearanceSettingsScreen: View {
    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("ryp0.native.appearance") private var appearance = 0
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    @AppStorage(InstallerIconStyle.preferenceKey) private var installerIconStyle = InstallerIconStyle.colored.rawValue

    @Environment(\.layoutDirection) private var direction
    @GestureState private var dragOffset: CGFloat = 0
    private var transition: Animation? { reduceMotion ? nil : .smooth(duration: 0.36) }
    private var selectedAppearance: AppAppearance { AppAppearance(storedValue: appearance) }
    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }
    private var controlColor: Color { .settingsControl(theme: visualTheme, accent: selectedAccent) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("Theme", value: selectedAppearance.title) { themes }
                section("Accent", value: selectedAccent.title) { accents }
                section("Installer Icons") {
                    Picker("Installer Icons", selection: $installerIconStyle.withSelectionSound) {
                        ForEach(InstallerIconStyle.allCases) { option in
                            Text(option.title).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.installer-icons")
                    .padding(14)
                    .modifier(SettingsTileSurface(color: controlColor, interactive: false))
                }
                BackgroundMusicMenu(controlColor: controlColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .modifier(SettingsTileSurface(color: controlColor))
            }
            .frame(maxWidth: SettingsLayout.maximumWidth)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        // Keep a single scroll hierarchy across standard, animated and classic themes.
        .environment(\.appVisualTheme, visualTheme == .ios3 ? .standard : visualTheme)
        .background {
            AppCanvasBackground()
                .ignoresSafeArea()
                .id(selectedAppearance)
                .transition(.opacity)
                .animation(transition, value: selectedAppearance)
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .modifier(AppNavigationCanvasTransparency(alwaysClear: true))
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, value: String = "",
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(verbatim: value).font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.opacity).animation(transition, value: value)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            content()
        }
    }

    private func select(_ option: AppAppearance) {
        appearance = option.rawValue
    }

    // Derive positions from the current bounds, even during a navigation push or resize.
    private func carousel(width: CGFloat) -> some View {
        let options = AppAppearance.allCases
        let index = options.firstIndex(of: selectedAppearance) ?? 0
        let stride = width * 0.8 + 12
        let sign: CGFloat = direction == .rightToLeft ? -1 : 1
        return ZStack {
            ForEach(Array(options.enumerated()), id: \.element.id) { position, option in
                let distance = CGFloat(position - index) * sign + dragOffset / stride
                let amount = min(abs(distance), 1)
                appButton { select(option) } label: {
                    SettingsThemePreview(option: option, accent: AppAccent(rawValue: accent) ?? .blue,
                                         cornerRadius: 28, active: position == index)
                        .frame(width: width * 0.8, height: 246)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(position == index ? .isSelected : [])
                .accessibilityIdentifier("settings.theme.\(option.rawValue)")
                .accessibilityHidden(position != index)
                .environment(\.layoutDirection, direction)
                .scaleEffect(reduceMotion ? 1 : 1 - 0.09 * amount)
                .opacity(1 - 0.38 * amount)
                .offset(x: distance * stride)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(width: width, height: 246)
        .clipped()
        .contentShape(Rectangle())
        .animation(transition, value: index)
        .animation(dragOffset == 0 ? transition : nil, value: dragOffset)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .updating($dragOffset) { value, offset, _ in
                    let x = value.translation.width
                    guard abs(x) > abs(value.translation.height) else { return }
                    let beyondEdge = (index == 0 && x * sign > 0) || (index == options.count - 1 && x * sign < 0)
                    offset = beyondEdge ? x * 0.18 : min(stride, max(-stride, x))
                }
                .onEnded { value in
                    let x = value.translation.width
                    guard abs(x) > abs(value.translation.height),
                          abs(x) > stride * 0.22 || abs(value.predictedEndTranslation.width) > stride * 0.42 else { return }
                    let next = index + (x * sign < 0 ? 1 : -1)
                    if options.indices.contains(next) { select(options[next]) }
                }
        )
    }

    private var themes: some View {
        VStack(spacing: 10) {
            GeometryReader { proxy in
                carousel(width: proxy.size.width)
            }
            .frame(height: 246)
            HStack(spacing: 12) {
                arrow(-1)
                HStack(spacing: 0) {
                    ForEach(AppAppearance.allCases) { option in
                        let selected = option == selectedAppearance
                        appButton { select(option) } label: {
                            Capsule().fill(Color.primary.opacity(selected ? 1 : 0.35))
                                .frame(width: selected ? 16 : 7, height: 7)
                                .animation(transition, value: selected)
                                .frame(width: 19, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                arrow(1)
            }
        }
    }

    private func arrow(_ step: Int) -> some View {
        let options = AppAppearance.allCases
        let index = options.firstIndex(of: selectedAppearance) ?? 0
        let target = options[(index + step + options.count) % options.count]
        return appButton { select(target) } label: {
            Image(systemName: step < 0 ? "chevron.backward" : "chevron.forward")
                .font(.headline).frame(width: 44, height: 44)
                .modifier(AppSelectionSurface(color: controlColor, selected: false, shape: Circle()))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(target.title)
    }

    private var accents: some View {
        HStack(spacing: 0) {
            ForEach(AppAccent.allCases) { option in
                let selected = option == selectedAccent
                appButton { accent = option.rawValue } label: {
                    Circle().fill(option.color)
                        .frame(width: 24, height: 24)
                        .padding(4)
                        .overlay { Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 2) }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settings.accent.\(option.rawValue)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .modifier(SettingsTileSurface(color: controlColor, interactive: false))
        // The classic theme always uses its own blue.
        .disabled(visualTheme == .ios3)
        .opacity(visualTheme == .ios3 ? 0.4 : 1)
    }
}

private struct SettingsThemePreview: View {
    let option: AppAppearance
    let accent: AppAccent
    let cornerRadius: CGFloat

    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTabIsActive) private var tabActive
    @Environment(\.themeMotionClock) private var motionClock
    @AppStorage(InstallerIconStyle.preferenceKey) private var style = InstallerIconStyle.colored.rawValue

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        GeometryReader { geometry in
            if option == .system {
                ZStack {
                    page(.light, in: geometry.size)
                    page(.dark, in: geometry.size)
                        .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                }
            } else {
                page(option, in: geometry.size)
            }
        }
        .overlay { icons }
        .overlay(alignment: .bottomLeading) {
            Text(option.title).font(.title3.bold())
                .foregroundStyle(option.colorScheme == .dark ? Color.white : Color.black)
                .lineLimit(1).minimumScaleFactor(0.6).padding(18)
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.gray.opacity(0.35), lineWidth: 0.75) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func page(_ option: AppAppearance, in size: CGSize) -> some View {
        let scale = max(size.width / 393, 0.01)
        let animated = active && !reduceMotion && scenePhase == .active && tabActive
            && [.ps3, .orbit, .winter].contains(option)
        return Group {
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 24)) { time in
                    let seconds = time.date.timeIntervalSinceReferenceDate
                    let phase = option == .ps3 ? (motionClock?.phase(at: time.date) ?? seconds * 0.115) : seconds
                    backdrop(option, scale: scale, phase: phase)
                }
            } else {
                backdrop(option, scale: scale, phase: 0)
            }
        }
        .environment(\.appVisualTheme, option.visualTheme)
        .environment(\.winterSnowScene, nil)
        .environment(\.colorScheme, option.colorScheme ?? .light)
    }

    // MARK: - Backdrop

    @ViewBuilder private func backdrop(_ option: AppAppearance, scale: CGFloat, phase: Double) -> some View {
        switch option {
        case .system, .light, .dark, .aurora:
            AppCanvasBackground().environment(\.appHasNavigationCanvas, false)
        case .ios3, .orbit, .ps3, .winter:
            let palette = PS3Palette(accent: accent)
            Canvas { context, size in
                context.scaleBy(x: scale, y: scale)
                let page = CGSize(width: size.width / scale, height: size.height / scale)
                switch option {
                case .orbit: OrbitBackground.draw(in: context, size: page, phase: phase)
                case .ps3: PS3Background.draw(in: context, size: page, phase: phase, palette: palette)
                case .winter:
                    WinterBackground.drawLandscape(in: context, size: page)
                    WinterSnowArtwork.draw(in: context, size: page, phase: phase, layer: .background)
                default: ClassicPinstripes.draw(in: context, size: page)
                }
            }
        }
    }

    private var icons: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let row = HStack(spacing: 10) {
            ForEach([LocalIPAInstaller.altStore, .feather, .liveContainer], id: \.self) { installer in
                if style == InstallerIconStyle.original.rawValue,
                   let image = MenuIcons.originalArtwork(for: installer) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    InstallerIcon(installer: installer)
                        .foregroundStyle(option.visualTheme.accent(accent).color)
                        .frame(width: 48, height: 48)
                        .background(option.colorScheme == .dark ? Color.black.opacity(0.72) : Color.white,
                                    in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(11)
        return Group {
            if #available(iOS 26, *) {
                row.glassEffect(.regular, in: shape)
            } else {
                row.background(.thinMaterial, in: shape)
            }
        }
        .environment(\.colorScheme, option.colorScheme ?? .light)
    }
}

// MARK: - Disclaimer Screen

private struct DisclaimerScreen: View {

    // MARK: - View

    var body: some View {
        Form {
            Group {
                Section("Independent Project") {
                    Text("ryP0 is an independent app catalog and download client. It is not affiliated with, endorsed by, or sponsored by Apple, GitHub, or any listed app developer.")
                }

                Section("App Files") {
                    Label("ryP0 does not modify, decrypt, inject code into, or re-sign app packages.", systemImage: "checkmark.shield")
                    Label("Listings marked Original download from the upstream project or source URL.", systemImage: "link")
                    Label("Listings marked Stored by ryP0 use an unchanged mirrored copy when a durable direct link is unavailable.", systemImage: "externaldrive")
                }

                Section("Ownership") {
                    Text("App names, icons, trademarks, code, and packages belong to their respective owners and licensors. A listing in ryP0 does not transfer ownership or grant rights beyond the upstream project's license.")
                }

                Section("Safety & Responsibility") {
                    Text("A listing is not an endorsement or a guarantee that an app is safe, lawful, compatible, or available. Verify the developer, source, signature, and license before installing. You are responsible for complying with applicable laws, licenses, and platform or device rules.")
                    Text("ryP0 is provided as-is. To the extent permitted by law, use of the app and any downloaded software is at your own risk.")
                }

                Section("Reports & Removal") {
                    Text("Rights holders, developers, and users may report an incorrect listing, security concern, or removal request. Valid reports will be reviewed and affected links or listings may be corrected or removed.")
                    Link(destination: URL(string: "https://github.com/Sami-Wali/ryP0/issues/new")!) {
                        Label("Report Content or Request Removal", systemImage: "exclamationmark.bubble")
                    }
                    .modifier(NativeControlSound())
                    Link(destination: URL(string: "https://github.com/Sami-Wali/ryP0")!) {
                        Label("View Project on GitHub", systemImage: "link")
                    }
                    .modifier(NativeControlSound())
                }
            }
            .modifier(AppThemedRows())
        }
        .modifier(AppClassicFormLayout())
        .modifier(AppThemedScreen())
        .navigationTitle("Disclaimer")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct OtherInstallersScreen: View {
    var body: some View {
        Form {
            RegisteredInstallerSettings()
                .modifier(AppThemedRows())
        }
        .modifier(AppClassicFormLayout())
        .modifier(AppThemedScreen())
        .navigationTitle("Other Installers")
        .navigationBarTitleDisplayMode(.inline)
    }
}
