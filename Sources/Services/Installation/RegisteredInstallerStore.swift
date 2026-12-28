import SwiftUI
import UIKit

@MainActor
final class RegisteredInstallerStore: ObservableObject {
    static let shared = RegisteredInstallerStore()
    private static let key = "ryp0.installer-protocol.v1"
    private static let stateKey = "ryp0.installer-protocol.v1.state"
    @Published private(set) var state: InstallerRegistrationState
    var installers: [RegisteredInstaller] { state.installers }
    var pending: RegisteredInstaller? { state.pending }
    var disconnected: [RegisteredInstaller] { state.disconnected }
    private let defaults: UserDefaults
    private var lastHostRegistration: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var loaded = defaults.data(forKey: Self.stateKey)
            .flatMap { try? JSONDecoder().decode(InstallerRegistrationState.self, from: $0) }
            ?? InstallerRegistrationState(installers: defaults.data(forKey: Self.key)
                .flatMap { try? JSONDecoder().decode([RegisteredInstaller].self, from: $0) } ?? [])
        loaded.sanitize()
        state = loaded
    }

    func compatible(format: AppPackageFormat?) -> [RegisteredInstaller] {
        installers.filter { installer in format.map { installer.formats.contains($0.rawValue) } ?? true }
    }

    @discardableResult
    func receive(_ url: URL, scheme: String) -> Bool {
        guard url.scheme == scheme, url.host == "installer-register" else { return false }
        guard let installer = RegisteredInstaller.registration(from: url, scheme: scheme) else { return true }
        update { $0.enqueue(installer) }
        return true
    }

    func discoverHost(scheme: String) {
        guard let raw = ProcessInfo.processInfo.environment["RYP0_INSTALLER_REGISTRATION_URL"],
              raw != lastHostRegistration, let url = URL(string: raw) else { return }
        lastHostRegistration = raw
        _ = receive(url, scheme: scheme)
    }

    func approve(_ installer: RegisteredInstaller) { update { _ = $0.approve(installer) } }
    func dismiss(_ installer: RegisteredInstaller) { update { _ = $0.cancel(installer) } }
    func dismiss() { if let pending { dismiss(pending) } }
    func remove(_ installer: RegisteredInstaller) { update { $0.disconnect(installer) } }
    func forget(_ installer: RegisteredInstaller) { update { $0.forget(installer) } }

    private func update(_ mutation: (inout InstallerRegistrationState) -> Void) {
        var next = state
        mutation(&next)
        guard next != state, let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: Self.stateKey)
        state = next
    }

    func handoff(_ version: AppVersion, of app: RepositoryApp, to installer: RegisteredInstaller,
                 open: ((URL) async -> Bool)? = nil) async throws {
        guard installers.contains(installer), app.installationApp(for: version) != nil,
              let link = installer.installURL(package: version.downloadURL, format: version.packageFormat.rawValue) else {
            throw InstallerError.invalidDownload
        }
        let accepted: Bool
        if let open { accepted = await open(link) }
        else { accepted = await UIApplication.shared.open(link) }
        guard accepted else { throw InstallerError.appUnavailable(installer.name) }
    }

    /// v1 has no reconnect callback; opening the scheme is best effort.
    /// A new registration from the provider still requires consent.
    func openForReconnect(_ installer: RegisteredInstaller) async -> Bool {
        guard let url = URL(string: "\(installer.id)://") else { return false }
        return await UIApplication.shared.open(url)
    }
}

/// Single application-lifetime route and presenter, independent of SwiftUI tab,
/// navigation, sheet, alert, language changes, and catalog loading.
@MainActor
final class InstallerRegistrationRouter {
    static let shared = InstallerRegistrationRouter()
    private let store: RegisteredInstallerStore
    private let schemeOverride: String?
    init(store: RegisteredInstallerStore? = nil, schemeOverride: String? = nil) {
        self.store = store ?? .shared
        self.schemeOverride = schemeOverride
    }
    private var worker: Task<Void, Never>?
    private weak var dialog: UIAlertController?

    private var scheme: String {
        if let schemeOverride { return schemeOverride }
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        return schemes.first { $0 == "ryp0" || $0 == "ryp0-admin" } ?? "ryp0"
    }

    @discardableResult
    func receive(_ url: URL) -> Bool {
        let handled = store.receive(url, scheme: scheme)
        if handled { resume() }
        return handled
    }

    func becameActive() {
        store.discoverHost(scheme: scheme)
        resume()
    }

    func resume() {
        guard worker == nil, store.pending != nil else { return }
        worker = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled, self.store.pending != nil {
                self.presentIfReady()
                try? await Task.sleep(for: .milliseconds(250))
            }
            self.worker = nil
        }
    }

    private func presentIfReady() {
        guard UIApplication.shared.applicationState == .active, let request = store.pending else { return }
        // Keep the queue item until an explicit action. If the window or
        // presentation is destroyed, a later iteration can show it again.
        if let dialog, dialog.presentingViewController != nil || dialog.isBeingPresented { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        guard let window = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow && !$0.isHidden }),
              let root = window.rootViewController, let presenter = topPresenter(root),
              presenter.viewIfLoaded?.window != nil, presenter.transitionCoordinator == nil,
              !(presenter is UIAlertController), !presenter.isBeingPresented, !presenter.isBeingDismissed else { return }
        let formats = request.formats.map { $0.uppercased() }.joined(separator: ", ")
        let replacement = store.installers.contains { $0.id == request.id }
        let message = String(localized: "Provider: \(request.name)\nIdentifier: \(request.id)\nFormats: \(formats)\n\nOnly connect providers you trust. Identity and installation status are not verified.")
        let text = replacement ? message + "\n\n" + String(localized: "Connect will replace the saved registration for this identifier.") : message
        let alert = UIAlertController(title: String(localized: "Connect installer?"), message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { [weak self] _ in
            self?.store.dismiss(request)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Connect"), style: .default) { [weak self] _ in
            self?.store.approve(request)
        })
        dialog = alert
        presenter.present(alert, animated: true)
    }

    private func topPresenter(_ controller: UIViewController) -> UIViewController? {
        guard !controller.isBeingDismissed, !controller.isBeingPresented,
              controller.transitionCoordinator == nil else { return nil }
        if let presented = controller.presentedViewController { return topPresenter(presented) }
        if let navigation = controller as? UINavigationController, let visible = navigation.visibleViewController {
            return topPresenter(visible)
        }
        if let tabs = controller as? UITabBarController, let selected = tabs.selectedViewController {
            return topPresenter(selected)
        }
        return controller
    }
}

@MainActor
private final class InstallerReconnectFeedback: ObservableObject {
    @Published var message: String?
}

struct RegisteredInstallerSettings: View {
    @ObservedObject private var registry = RegisteredInstallerStore.shared
    @StateObject private var feedback = InstallerReconnectFeedback()
    init() {}

    var body: some View {
        Section("Connected Installers") {
            if registry.installers.isEmpty {
                Text("Connect from a compatible installer app.").foregroundStyle(.secondary)
            }
            ForEach(registry.installers) { installer in
                HStack {
                    providerDetails(installer)
                    Spacer()
                    Menu {
                        Button("Reconnect", systemImage: "arrow.clockwise") { reconnect(installer) }
                        Button("Disconnect", systemImage: "trash", role: .destructive) { registry.remove(installer) }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Manage \(installer.name)")
                }
            }
            ForEach(registry.disconnected) { installer in
                HStack {
                    VStack(alignment: .leading) {
                        providerDetails(installer)
                        Text("Disconnected").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reconnect") { reconnect(installer) }.buttonStyle(.borderless)
                    Button(role: .destructive) { registry.forget(installer) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Forget \(installer.name)")
                }
            }
        }
        .alert("Reconnect installer", isPresented: Binding(
            get: { feedback.message != nil }, set: { if !$0 { feedback.message = nil } }
        )) { Button("OK") { feedback.message = nil } } message: { Text(feedback.message ?? "") }
    }

    private func providerDetails(_ installer: RegisteredInstaller) -> some View {
        VStack(alignment: .leading) {
            Text(installer.name)
            Text(installer.id).font(.caption).foregroundStyle(.secondary)
            Text(installer.formats.map { $0.uppercased() }.joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func reconnect(_ installer: RegisteredInstaller) {
        Task {
            let opened = await registry.openForReconnect(installer)
            feedback.message = opened
                ? String(localized: "Use Connect to ryP0 in the provider to register again.")
                : String(localized: "Could not open the provider. Open or reinstall it, then choose Connect to ryP0.")
        }
    }
}
