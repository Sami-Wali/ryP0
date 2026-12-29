import SwiftUI
import UIKit

// MARK: - Root Tab Screen

struct RootTabScreen: View {

    // MARK: - Dependencies and State

    @StateObject private var themeMotionClock = ThemeMotionClock()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private let installedApps: InstalledAppContainersStore
    private let downloads: DownloadStore
    @State private var selectedTab: AppTab
    @State private var visitedTabs: Set<AppTab>
    @State private var appsScrollToTopRequest = 0
    private let hostSession = LiveContainerSession.current
    @State private var keyboardVisible = false
    @StateObject private var winterSnowScene: WinterSnowScene
    @AppStorage("ryp0.hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @AppStorage(WhatsNewScreen.seenPreferenceKey) private var hasSeenWhatsNew = false
    @AppStorage(InstallerAvailability.setupContainerPreferenceKey) private var configuredContainer: String?
    @State private var showingLaunchIntro = false
    @State private var launchIntroShowsSetup = false
    @AppStorage("ryp0.native.appearance") private var appearance = 0
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    @Environment(\.scenePhase) private var scenePhase
    private var selectedAppearance: AppAppearance { AppAppearance(storedValue: appearance) }
    private var selectedAccent: AppAccent {
        selectedAppearance.visualTheme.accent(AppAccent(rawValue: accent) ?? .blue)
    }
    // Replacing TabView with the classic shell destroys its navigation stack.
    // Keep the current shell until the user leaves Appearance.
    @State private var appearanceUsesClassicTabs: Bool?
    private var isClassic: Bool {
        if selectedTab == .settings, let appearanceUsesClassicTabs { return appearanceUsesClassicTabs }
        return selectedAppearance == .ios3
    }
    private var themeShouldAnimate: Bool {
        selectedAppearance == .ps3 && scenePhase == .active && !reduceMotion
    }
    private var shouldShowWhatsNew: Bool { WhatsNewScreen.isCurrentRelease && !hasSeenWhatsNew }

    // MARK: - Initialization

    init(initialTab: AppTab = .apps, installedApps: InstalledAppContainersStore? = nil,
         downloads: DownloadStore? = nil, winterSnowScene: WinterSnowScene? = nil) {
        _winterSnowScene = StateObject(wrappedValue: winterSnowScene ?? WinterSnowScene())
        self.downloads = downloads ?? .shared
        self.installedApps = installedApps ?? .shared
        let defaultTab: AppTab
        if initialTab != .apps {
            defaultTab = initialTab
        } else if let saved = UserDefaults.standard.string(forKey: "ryp0.selectedTab"),
                  let restored = AppTab(rawValue: saved) {
            defaultTab = restored
        } else {
            defaultTab = initialTab
        }
        _selectedTab = State(initialValue: defaultTab)
        _visitedTabs = State(initialValue: [defaultTab])
    }

    // MARK: - Native Tabs

    // Match the native iPad prototype on Liquid Glass systems. Keep the existing
    // phone and older iPad tab containers unchanged.
    private var usesModernIPadTabs: Bool {
        if #available(iOS 26.0, *) {
            return UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
        }
        return false
    }

    private var compactNativeTabHeader: Bool {
        if #available(iOS 18.0, *) {
            return AppTabHeaderLayout.prefersCompactTitle(
                isPad: UIDevice.current.userInterfaceIdiom == .pad,
                sizeClass: horizontalSizeClass,
                hasTopTabs: true,
                usesModernTabs: usesModernIPadTabs
            )
        }
        return false
    }

    private var nativeSelection: Binding<AppTab> {
        Binding(get: { selectedTab }, set: { tab in
            if selectedTab != tab { ButtonSound.play(.navigate) }
            selectedTab = tab
        })
    }

    @ViewBuilder private var nativeTabs: some View {
        if #available(iOS 26.0, *), usesModernIPadTabs {
            TabView(selection: nativeSelection) {
                ForEach(AppTab.allCases) { tab in
                    Tab(value: tab) {
                        nativeContent(tab)
                            .environment(\.appTabIsActive, selectedTab == tab)
                    } label: {
                        Image(systemName: tab.symbol)
                            .accessibilityLabel(tab.title(for: locale))
                    }
                }
            }
            .tabViewStyle(.tabBarOnly)
        } else {
            legacyNativeTabs
        }
    }

    private var legacyNativeTabs: some View {
        TabView(selection: nativeSelection) {
            nativeContent(.apps)
                .environment(\.appTabIsActive, selectedTab == .apps)
                .tabItem { Image(systemName: "square.stack.3d.up").accessibilityLabel(AppTab.apps.title(for: locale)) }
                .tag(AppTab.apps)

            nativeContent(.updates)
                .environment(\.appTabIsActive, selectedTab == .updates)
                .tabItem { Image(systemName: "clock.arrow.circlepath").accessibilityLabel(AppTab.updates.title(for: locale)) }
                .tag(AppTab.updates)
            nativeContent(.addApp)
                    .environment(\.appTabIsActive, selectedTab == .addApp)
                    .tabItem { Image(systemName: "plus.circle").accessibilityLabel(AppTab.addApp.title(for: locale)) }
                    .tag(AppTab.addApp)
            nativeContent(.downloads)
                .environment(\.appTabIsActive, selectedTab == .downloads)
                .tabItem { Image(systemName: "arrow.down.circle").accessibilityLabel(AppTab.downloads.title(for: locale)) }
                .tag(AppTab.downloads)

            nativeContent(.settings)
                .environment(\.appTabIsActive, selectedTab == .settings)
                .tabItem { Image(systemName: "gearshape").accessibilityLabel(AppTab.settings.title(for: locale)) }
                .tag(AppTab.settings)

        }
    }

    @ViewBuilder private func nativeContent(_ tab: AppTab) -> some View {
        customScreen(tab)
            .environment(\.appSharesWinterBackground, true)
            .environment(\.appCompactTabHeader, compactNativeTabHeader)
            .environment(\.winterSnowScene, tab == .apps ? winterSnowScene : nil)
    }

    @ViewBuilder private func customScreen(_ tab: AppTab) -> some View {
        switch tab {
        case .apps: AppsScreen(liveContainer: hostSession, scrollToTopRequest: $appsScrollToTopRequest)
        case .updates: UpdatesScreen(containers: installedApps)
        case .addApp:
            RequestAppScreen()
        case .downloads: DownloadsScreen(downloads: downloads, openApps: { selectedTab = .apps })
        case .settings:
            SettingsScreen(onAppearanceVisibility: { visible in
                appearanceUsesClassicTabs = visible ? isClassic : nil
            })
        }
    }

    // MARK: - Custom Tabs

    private var customTabs: some View {
        VStack(spacing: 0) {
            // Mount a tab only when first visited, then keep its navigation/form state.
            // No hidden system tab bar remains to consume or override the bottom inset.
            ZStack {
                ForEach(AppTab.allCases.filter { visitedTabs.contains($0) || $0 == selectedTab }) { tab in
                    customScreen(tab)
                        .environment(\.appTabIsActive, tab == selectedTab)
                        .opacity(tab == selectedTab ? 1 : 0)
                        .allowsHitTesting(tab == selectedTab)
                        .accessibilityHidden(tab != selectedTab)
                        .zIndex(tab == selectedTab ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !keyboardVisible {
                ClassicDownloadTabBar(selection: Binding(
                    get: { selectedTab },
                    set: { tab in
                        selectedTab = tab
                        if tab == .apps { appsScrollToTopRequest += 1 }
                    }
                ),
                    containers: installedApps,
                    downloads: downloads)
            }
        }
        .background(alignment: .bottom) {
            Color.black.ignoresSafeArea(edges: .bottom)
        }
    }

    // MARK: - View

    var body: some View {
        Group {
            if isClassic { customTabs } else { nativeTabs }
        }
        .background {
            if selectedAppearance == .winter {
                // Keep the landscape and falling snow behind the native pages
                // so both stay in window coordinates as the pages slide.
                ZStack {
                    WinterBackground()
                    WinterSnowOverlay(collectsSnow: selectedTab == .apps)
                        .environment(\.winterSnowScene, winterSnowScene)
                }
                .ignoresSafeArea()
            }
        }
        .overlay(alignment: .bottom) {
            DownloadTabNotifications(
                downloads: downloads,
                containers: installedApps,
                selectedTab: $selectedTab,
                keyboardVisible: keyboardVisible,
                theme: selectedAppearance.visualTheme,
                selectedAccent: selectedAccent
            )
        }
        .environment(\.appVisualTheme, selectedAppearance.visualTheme)
        .environment(\.themeMotionClock, themeMotionClock)
        .preferredColorScheme(selectedAppearance.colorScheme)
        .tint(selectedAccent.color)
        .onChange(of: themeShouldAnimate, initial: true) { _, active in
            themeMotionClock.setRunning(active)
        }
        .onChange(of: selectedAppearance) { _, next in
            if next != .winter { winterSnowScene.reset() }
            if next.visualTheme == .ios3 { visitedTabs = [selectedTab] }
        }
        .onAppear {
            themeMotionClock.setRunning(themeShouldAnimate)
            guard NSClassFromString("XCTestCase") == nil, !showingLaunchIntro else { return }
            launchIntroShowsSetup = !hasCompletedOnboarding && hostSession.hostInstaller != .kagura
            showingLaunchIntro = launchIntroShowsSetup || shouldShowWhatsNew
        }
        .fullScreenCover(isPresented: $showingLaunchIntro) {
            if launchIntroShowsSetup {
                OnboardingSetupScreen(isCompleted: Binding(
                    get: { hasCompletedOnboarding },
                    set: { completed in
                        hasCompletedOnboarding = completed
                        guard completed else { return }
                        if shouldShowWhatsNew {
                            launchIntroShowsSetup = false
                        } else {
                            showingLaunchIntro = false
                        }
                    }
                ))
            } else {
                WhatsNewScreen {
                    hasSeenWhatsNew = true
                    showingLaunchIntro = false
                }
            }
        }
        .onDisappear { themeMotionClock.setRunning(false) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .onOpenURL { url in
            let scheme = "ryp0"
            if InstallerRegistrationRouter.shared.receive(url) { return }
            if url.scheme == scheme && url.host == "downloads" { selectedTab = .downloads }
        }
        .background { CatalogRefreshDriver(installedApps: installedApps) }
        .onChange(of: selectedTab) { _, tab in
            UserDefaults.standard.set(tab.rawValue, forKey: "ryp0.selectedTab")
            if tab != .settings { appearanceUsesClassicTabs = nil }
            if isClassic && !visitedTabs.contains(tab) { visitedTabs.insert(tab) }
        }
        .onChange(of: configuredContainer) { _, _ in InstallerAvailability.shared.refresh() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                InstallerRegistrationRouter.shared.becameActive()
                downloads.applicationDidBecomeActive()
                InstallerAvailability.shared.refresh()
                Task { await downloads.refreshBackgroundTransfers() }
            } else if phase == .background {
                downloads.applicationDidEnterBackground()
            }
        }
    }
}

/// Keep catalog changes local to this observer and the pages that use the data.
private struct CatalogRefreshDriver: View {
    let installedApps: InstalledAppContainersStore
    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.scenePhase) private var phase
    @State private var hasBeenActive = false

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .task(id: catalog.sources.map(\.url)) {
                await installedApps.refresh(sources: catalog.sources, force: false)
            }
            .onChange(of: phase, initial: true) { _, current in
                guard current == .active else { return }
                catalog.refreshIfNeeded()
                // The sources task owns the initial scan, even if the scene starts inactive.
                guard hasBeenActive else { hasBeenActive = true; return }
                Task {
                    await installedApps.refresh(sources: catalog.sources, force: false, rescanAfterCurrent: true)
                }
            }
    }
}
