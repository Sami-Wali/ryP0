import SwiftUI

// MARK: - Settings Screen

struct SettingsScreen: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appCompactTabHeader) private var compactTabHeader
    @EnvironmentObject private var catalog: CatalogStore
    @AppStorage("ryp0.native.appearance") private var appearance = 0
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    @AppStorage(InstallerIconStyle.preferenceKey) private var installerIconStyle = InstallerIconStyle.colored.rawValue
    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.system.rawValue
    @AppStorage(AppPackageFormat.preferenceKey) private var preferTIPA = false
    @AppStorage(InstallerAvailability.showAllPreferenceKey) private var showAllInstallers = false
    @AppStorage(InstalledReleaseTracking.preferenceKey) private var trackAllReleases = false
    @State private var showingSources = false
    @State private var confirmingClearCache = false
    @State private var cacheMessage: String?
    @State private var showingOnboardingWizard = false
    @State private var showingWhatsNew = false
    @State private var confirmingLanguageChange = false
    @State private var pendingLanguage: String? = nil

    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }
    private var controlColor: Color {
        visualTheme == .ios3 ? ClassicPalette.blue : selectedAccent.color
    }
    private var selectedAppearance: AppAppearance { AppAppearance(storedValue: appearance) }

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            settingsForm
                .sheet(isPresented: $showingSources) { SourcesScreen(asSheet: true) }
                .alert("Clear Cache?", isPresented: $confirmingClearCache) {
                    Button("Clear Cache", role: .destructive) {
                        Task {
                            do {
                                try await catalog.clearCachedData()
                                cacheMessage = String(localized: "Cache cleared. Your sources, settings, sign-in and IPA files were kept.")
                            } catch { cacheMessage = error.localizedDescription }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Only cached data will be removed.")
                }
                .alert("Cache", isPresented: Binding(
                    get: { cacheMessage != nil }, set: { if !$0 { cacheMessage = nil } }
                )) {
                    Button("OK") { cacheMessage = nil }
                } message: { Text(cacheMessage ?? "") }
                .alert("Restart Required", isPresented: $confirmingLanguageChange) {
                    Button("Restart App", role: .destructive) {
                        restartApp()
                    }
                    .accessibilityIdentifier("settings.language.restart")
                    Button("Revert", role: .cancel) {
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
    }

    // MARK: - Supporting Views and Actions

    private var settingsForm: some View {
        Form {
            Group {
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
                    LabeledContent {
                        Menu {
                            ForEach(AppAppearance.allCases) { option in
                                Button {
                                    appearance = option.rawValue
                                } label: {
                                    if selectedAppearance == option {
                                        Label(option.title, systemImage: "checkmark")
                                    } else if option == .aurora {
                                        Label(option.title, systemImage: "sparkles")
                                    } else if option == .ios3 {
                                        Label(option.title, systemImage: "apple.logo")
                                    } else if option == .orbit {
                                        Label(option.title, systemImage: "circle.dotted.circle")
                                    } else if option == .ps3 {
                                        Label(option.title, systemImage: "waveform.path")
                                    } else if option == .winter {
                                        Label(option.title, systemImage: "snowflake")
                                    } else {
                                        Text(option.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(selectedAppearance.title)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(controlColor)
                        }
                        .accessibilityIdentifier("settings.theme")
                    } label: {
                        Label("Theme", systemImage: "moon.stars.fill")
                    }
                    LabeledContent {
                        Menu {
                            Picker("Accent", selection: $accent) {
                                ForEach(AppAccent.allCases) { option in
                                    Label {
                                        Text(option.title)
                                    } icon: {
                                        Image(uiImage: option.menuSwatch)
                                            .renderingMode(.original)
                                    }
                                    .tag(option.rawValue)
                                    .accessibilityIdentifier("settings.accent.\(option.rawValue)")
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "circle.fill")
                                Text(selectedAccent.title)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(controlColor)
                        }
                        .disabled(visualTheme == .ios3)
                        .accessibilityIdentifier("settings.accent")
                    } label: {
                        Label("Accent", systemImage: "paintpalette.fill")
                    }
            Picker(selection: $installerIconStyle) {
                ForEach(InstallerIconStyle.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            } label: {
                Label("Installer Icons", systemImage: "square.grid.2x2.fill")
            }
            .pickerStyle(.menu)
            .tint(controlColor)
            .accessibilityIdentifier("settings.installer-icons")
            BackgroundMusicMenu(controlColor: controlColor)
            Picker(selection: Binding(
                get: { pendingLanguage ?? language },
                set: { newRaw in
                    guard newRaw != language else { return }
                    pendingLanguage = newRaw
                    confirmingLanguageChange = true
                }
            )) {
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
                    Button {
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
            NavigationLink { OtherInstallersScreen() } label: {
                Label("Other Installers", systemImage: "shippingbox")
            }
            .accessibilityIdentifier("settings.other-installers")
            Button {
                showingOnboardingWizard = true
            } label: {
                Label("Setup Container Installer", systemImage: "shippingbox.fill")
            }
            .tint(controlColor)
            .accessibilityIdentifier("settings.setup-container-installer")
            Toggle(isOn: $preferTIPA) {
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
            Toggle(isOn: $showAllInstallers) {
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
                    Button(role: .destructive) {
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
            Toggle(isOn: $trackAllReleases) {
                Label("Track All Releases", systemImage: "arrow.triangle.branch")
            }
            .tint(controlColor)
            .accessibilityIdentifier("settings.track-all-releases")
            .onChange(of: trackAllReleases) { _, _ in
                for store in InstalledAppContainersStore.shared.allStores { store.reloadReleaseTrackingPreference() }
            }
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
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        LabeledContent {
                            if Bundle.main.object(forInfoDictionaryKey: "RyP0BuildChannel") as? String == "beta" {
                                Text("Beta \(version)")
                            } else {
                                Text(verbatim: version)
                            }
                        } label: {
                            Label("Version", systemImage: "number")
                        }
                    }
                    if WhatsNewScreen.isCurrentRelease {
                        Button { showingWhatsNew = true } label: {
                            Label("What's New in \(WhatsNewScreen.release)", systemImage: "sparkles")
                        }
                        .accessibilityIdentifier("settings.whats-new")
                    }
                    NavigationLink {
                        DisclaimerScreen()
                    } label: {
                        Label("Disclaimer & Content Policy", systemImage: "shield.fill")
                    }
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
                    Link(destination: URL(string: "https://github.com/Sami-Wali/ryP0")!) {
                        Label("View Project on GitHub", systemImage: "link")
                    }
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
