import UIKit

// MARK: - Background session application events

/// UIKit must hold its wake-up completion until file/history and ActivityKit work finish.
@MainActor
final class DownloadAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        _ = DownloadStore.shared
        if let url = launchOptions?[.url] as? URL {
            _ = InstallerRegistrationRouter.shared.receive(url)
        }
        return true
    }
    func applicationDidEnterBackground(_ application: UIApplication) {
        DownloadStore.shared.applicationDidEnterBackground()
    }
    func application(_ app: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        InstallerRegistrationRouter.shared.receive(url)
    }
    func applicationDidBecomeActive(_ application: UIApplication) {
        InstallerRegistrationRouter.shared.becameActive()
        DownloadStore.shared.applicationDidBecomeActive()
    }
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloadSession.identifier else { completionHandler(); return }
        DownloadStore.shared.handleBackgroundEvents(completionHandler: completionHandler)
    }
}
