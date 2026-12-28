import SwiftUI

// MARK: - Application Entry

@main
struct RyP0App: App {
    // MARK: - Application State

    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var downloadDelegate
    @StateObject private var catalog = CatalogStore()
    @StateObject private var music = BackgroundMusicStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppLanguage.preferenceKey) private var languageRaw = AppLanguage.system.rawValue

    private var language: AppLanguage { AppLanguage.current(from: languageRaw) }

    // MARK: - Language Setup

    init() {
        let raw = UserDefaults.standard.string(forKey: AppLanguage.preferenceKey) ?? AppLanguage.system.rawValue
        AppLanguage.current(from: raw).apply()
    }

    // MARK: - Application Scene

    var body: some Scene {
        WindowGroup {
            RootTabScreen()
                .environmentObject(catalog)
                .appLanguage(language)
                .id(languageRaw)
                .onOpenURL { url in
                    _ = InstallerRegistrationRouter.shared.receive(url)
                }
                .task {
                    language.apply()
                    await catalog.bootstrap()
                }
                .onChange(of: languageRaw) { _, newValue in
                    AppLanguage.current(from: newValue).apply()
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        InstallerRegistrationRouter.shared.becameActive()
                    }
                    if NSClassFromString("XCTestCase") == nil {
                        music.setAppActive(phase == .active)
                    }
                }
        }
    }
}
