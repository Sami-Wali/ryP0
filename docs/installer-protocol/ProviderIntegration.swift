import Foundation
import UIKit

/// Example provider-side adapter for the ryP0 Installer Protocol v1.
/// Replace the identifier and display name with your app's values and register
/// that exact reverse-DNS identifier as a URL scheme in your Info.plist.
enum RyP0ProviderIntegration {
    static let identifier = "com.example.installer"
    static let displayName = "Example Installer"
    static let supportedFormats: Set<String> = ["ipa"]

    static func registrationURL(admin: Bool = false) -> URL? {
        var c = URLComponents()
        c.scheme = admin ? "ryp0-admin" : "ryp0"
        c.host = "installer-register"
        c.queryItems = [
            .init(name: "v", value: "1"),
            .init(name: "id", value: identifier),
            .init(name: "name", value: displayName),
            .init(name: "formats", value: supportedFormats.sorted().joined(separator: ","))
        ]
        return c.url
    }

    /// Call from a user-visible "Connect to ryP0" button.
    @MainActor static func connect(admin: Bool = false) async -> Bool {
        guard let url = registrationURL(admin: admin) else { return false }
        return await UIApplication.shared.open(url)
    }

    /// Containers can supply this dictionary through their own supported guest
    /// launch mechanism. It is not an API for setting another app's environment.
    static func guestEnvironment(admin: Bool = false) -> [String: String] {
        guard let url = registrationURL(admin: admin) else { return [:] }
        return ["RYP0_INSTALLER_REGISTRATION_URL": url.absoluteString]
    }

    struct InstallRequest {
        let packageURL: URL
        let format: String
    }

    /// In .onOpenURL, call this parser and present your existing confirmation UI.
    /// Only after approval should your app download, sign or import the package.
    static func parseInstall(_ url: URL) -> InstallRequest? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == identifier, c.host == "install", c.path.isEmpty,
              c.user == nil, c.password == nil, c.port == nil, c.fragment == nil,
              let q = c.queryItems, q.count == 3,
              Set(q.map(\.name)) == ["v", "url", "format"],
              q.first(where: { $0.name == "v" })?.value == "1",
              let format = q.first(where: { $0.name == "format" })?.value,
              supportedFormats.contains(format),
              let raw = q.first(where: { $0.name == "url" })?.value,
              let package = URL(string: raw), package.scheme?.lowercased() == "https",
              let host = package.host, !host.isEmpty, package.user == nil, package.password == nil else { return nil }
        return InstallRequest(packageURL: package, format: format)
    }
}
