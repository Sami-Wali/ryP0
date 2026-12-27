import SwiftUI
import UIKit

@MainActor
final class RegisteredInstallerStore: ObservableObject {
    static let shared = RegisteredInstallerStore()
    private static let key = "ryp0.installer-protocol.v1"
    @Published private(set) var installers: [RegisteredInstaller]
    @Published private(set) var pending: RegisteredInstaller?
    private let defaults: UserDefaults
    private var checkedHost = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([RegisteredInstaller].self, from: $0) } ?? []
        var seen = Set<String>()
        installers = saved.compactMap { RegisteredInstaller(id: $0.id, name: $0.name, formats: $0.formats) }
            .filter { seen.insert($0.id).inserted }
            .prefix(32).map { $0 }
    }

    @discardableResult
    func receive(_ url: URL, scheme: String) -> Bool {
        guard url.scheme == scheme, url.host == "installer-register" else { return false }
        guard let installer = RegisteredInstaller.registration(from: url, scheme: scheme),
              pending == nil, !installers.contains(installer),
              installers.count < 32 || installers.contains(where: { $0.id == installer.id }) else { return true }
        pending = installer
        return true
    }

    /// A cooperating container supplies this value to its guest process before
    /// launching ryP0. Never inspect unrelated processes or folders.
    func discoverHost(scheme: String) {
        guard !checkedHost else { return }
        checkedHost = true
        guard let raw = ProcessInfo.processInfo.environment["RYP0_INSTALLER_REGISTRATION_URL"],
              let url = URL(string: raw) else { return }
        _ = receive(url, scheme: scheme)
    }

    func approve(_ installer: RegisteredInstaller) {
        guard installers.count < 32 || installers.contains(where: { $0.id == installer.id }) else { return }
        installers.removeAll { $0.id == installer.id }
        installers.append(installer)
        pending = nil
        persist()
    }

    func dismiss() { pending = nil }

    func remove(_ installer: RegisteredInstaller) {
        installers.removeAll { $0.id == installer.id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(installers) {
            defaults.set(data, forKey: Self.key)
        }
    }

    func handoff(_ version: AppVersion, of app: RepositoryApp, to installer: RegisteredInstaller) async throws {
        guard installers.contains(installer),
              app.installationApp(for: version) != nil,
              let link = installer.installURL(package: version.downloadURL, format: version.packageFormat.rawValue) else {
            throw InstallerError.invalidDownload
        }
        // open is not limited to predeclared query schemes. A registered
        // provider may be uninstalled; only a successful handoff is reported.
        guard await UIApplication.shared.open(link) else {
            throw InstallerError.appUnavailable(installer.name)
        }
    }
}

/// Dynamic destinations appear alongside the existing built-in integrations.
struct RegisteredInstallerMenu: View {
    @ObservedObject private var registry = RegisteredInstallerStore.shared
    let format: AppPackageFormat?
    let action: (RegisteredInstaller) -> Void

    init(format: AppPackageFormat? = nil, action: @escaping (RegisteredInstaller) -> Void) {
        self.format = format
        self.action = action
    }

    var body: some View {
        ForEach(registry.installers.filter { installer in format.map { installer.formats.contains($0.rawValue) } ?? true }) { installer in
            Button { action(installer) } label: {
                Label("Install in \(installer.name)", systemImage: "shippingbox")
            }
        }
    }
}

struct RegisteredInstallerSettings: View {
    @ObservedObject private var registry = RegisteredInstallerStore.shared

    init() {}

    var body: some View {
        Section("Connected Installers") {
            if registry.installers.isEmpty {
                Text("Connect from a compatible installer app.").foregroundStyle(.secondary)
            }
            ForEach(registry.installers) { installer in
                HStack {
                    VStack(alignment: .leading) {
                        Text(installer.name)
                        Text(installer.id).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) { registry.remove(installer) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Disconnect \(installer.name)")
                }
            }
        }
    }
}
