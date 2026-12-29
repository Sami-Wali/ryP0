import Foundation
import UIKit

// MARK: - Installer URL handoffs

@MainActor
enum InstallerClient {

    static func handoff(_ version: AppVersion, of app: RepositoryApp, to installer: LocalIPAInstaller,
                        openLink: ((String, LocalIPAInstaller) async throws -> Void)? = nil) async throws {
        guard app.installationApp(for: version) != nil else { throw InstallerError.invalidDownload }
        _ = try downloadURL(version.downloadURL)
        if let openLink { try await openLink(version.downloadURL, installer) }
        else { try await open(version.downloadURL, in: installer) }
    }

    static func open(_ ipaURL: String, in installer: LocalIPAInstaller,
                     session: LiveContainerSession? = nil,
                     sharedLinkMatches: ((LocalIPAInstaller) -> Bool)? = nil,
                     open: ((URL) async -> Bool)? = nil) async throws {
        switch installer {
        case .ryC0: try await openRyC0(ipaURL, open: open)
        case .trollStore: try await openTrollStore(ipaURL, open: open)
        case .liveContainer:
            try await openLiveContainer(ipaURL, open: open)
        case .strata:
            try await openStrata(ipaURL, session: session ?? .current, sharedLinkMatches: sharedLinkMatches, open: open)
        case .zContainer: try await openZContainer(ipaURL, session: session ?? .current, open: open)
        case .kagura: try await openKagura(ipaURL, open: open)
        case .altStore: try await openAltStore(ipaURL, open: open)
        case .sideStore: try await openSideStore(ipaURL, open: open)
        case .zeus: try await openZeus(ipaURL, open: open)
        case .feather: try await openFeather(ipaURL, open: open)
        }
    }

    private static func canRouteSharedLink(to installer: LocalIPAInstaller) -> Bool {
        guard let url = URL(string: "livecontainer://"),
              let handlers = InstallerAvailability.registeredHandlers(url), handlers.count == 1,
              let receiver = handlers.firstObject as? NSObject else { return false }
        let name = NSSelectorFromString("localizedName")
        guard receiver.responds(to: name),
              let displayName = receiver.perform(name)?.takeUnretainedValue() as? String else { return false }
        return displayName.localizedCaseInsensitiveContains(installer.rawValue)
    }

    // MARK: - TrollStore

    /// A successful open means only that iOS accepted this URL. Magnifier can
    /// receive the same scheme, and TrollStore does not return an install result.
    static func openTrollStore(
        _ packageURL: String,
        compatibility: TrollStoreCompatibility = .current,
        open: ((URL) async -> Bool)? = nil
    ) async throws {
        let url = try downloadURL(packageURL)
        guard compatibility.isSupported else { throw InstallerError.trollStoreUnsupported }
        guard let link = installURL(scheme: "apple-magnifier", path: "install", ipaURL: url) else {
            throw InstallerError.trollStoreUnavailable
        }
        let accepted: Bool
        if let open { accepted = await open(link) }
        else { accepted = await UIApplication.shared.open(link) }
        guard accepted else { throw InstallerError.trollStoreUnavailable }
    }

    // MARK: - LiveContainer

    static func openLiveContainer(
        _ ipaURL: String,
        open: ((URL) async -> Bool)? = nil
    ) async throws {
        let url = try downloadURL(ipaURL)
        // This action always runs the user's installer shortcut, from any
        // container or standalone. Host detection must not replace it with a
        // direct install link or a download/share sheet.
        try await openInstallerShortcut(for: .liveContainer, ipaURL: url, open: open)
    }

    // MARK: - Strata

    static func openStrata(
        _ ipaURL: String,
        session: LiveContainerSession = .current,
        sharedLinkMatches: ((LocalIPAInstaller) -> Bool)? = nil,
        open: ((URL) async -> Bool)? = nil
    ) async throws {
        let url = try downloadURL(ipaURL)

        if session.hostInstaller == .strata {
            try await openInstallerShortcut(for: .strata, ipaURL: url, open: open)
        } else {
            try session.validateDirectInstall()
            if session.hostScheme == "livecontainer", session.hostInstaller == .liveContainer {
                throw InstallerError.sharedContainerScheme("Strata")
            }
            try await openSharedInstallLink(url, in: .strata, sharedLinkMatches: sharedLinkMatches, open: open)
        }
    }

    private static func openSharedInstallLink(
        _ url: URL, in installer: LocalIPAInstaller, sharedLinkMatches: ((LocalIPAInstaller) -> Bool)?,
        open: ((URL) async -> Bool)?
    ) async throws {
        guard sharedLinkMatches?(installer) ?? canRouteSharedLink(to: installer) else {
            throw InstallerError.sharedContainerScheme(installer.rawValue)
        }
        try await self.open(scheme: "livecontainer", path: "install", ipaURL: url, name: installer.rawValue, open: open)
    }

    static func openRyC0(_ ipaURL: String, open: ((URL) async -> Bool)? = nil) async throws {
        let url = try downloadURL(ipaURL)
        try await self.open(scheme: "ryc0", path: "install", ipaURL: url, name: "ryC0", open: open)
    }

    // MARK: - zContainer

    static func openZContainer(
        _ ipaURL: String,
        session: LiveContainerSession = .current,
        open: ((URL) async -> Bool)? = nil
    ) async throws {
        let url = try downloadURL(ipaURL)

        if session.isZContainer {
            try await openInstallerShortcut(for: .zContainer, ipaURL: url, open: open)
        } else {
            try await self.open(scheme: "zcontainer", path: "install", ipaURL: url, name: "zContainer", open: open)
        }
    }

    /// The setup shortcuts return to the host UI before submitting the install.
    private static func openInstallerShortcut(
        for installer: LocalIPAInstaller, ipaURL: URL, open: ((URL) async -> Bool)?
    ) async throws {
        // The published shortcuts read Clipboard (not Shortcut Input), then
        // concatenate it after `install?url=` without a URL Encode action.
        // Encode exactly one query value so &, # and existing % escapes survive
        // the container's URLComponents decoding. Keep Shortcut Input as the
        // original URL for shortcuts that have been updated to use that input.
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let name = installer.shortcutName,
              let clipboard = ipaURL.absoluteString.addingPercentEncoding(withAllowedCharacters: unreserved) else {
            throw InstallerError.invalidDownload
        }
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: ipaURL.absoluteString)
        ]
        guard let link = components.url else { throw InstallerError.appUnavailable("Shortcuts") }
        UIPasteboard.general.string = clipboard
        let accepted: Bool
        if let open { accepted = await open(link) }
        else { accepted = await UIApplication.shared.open(link) }
        guard accepted else { throw InstallerError.appUnavailable("Shortcuts") }
    }

    // MARK: - Kagura

    static func openKagura(_ ipaURL: String, open: ((URL) async -> Bool)? = nil) async throws {
        let url = try downloadURL(ipaURL)
        try await self.open(scheme: "kagura", path: "install", ipaURL: url, name: "Kagura", open: open)
    }

    // MARK: - AltStore

    static func openAltStore(_ ipaURL: String, open: ((URL) async -> Bool)? = nil) async throws {
        let url = try downloadURL(ipaURL)

        for scheme in ["altstore-classic", "altstore"] {
            if let deepLink = installURL(scheme: scheme, path: "install", ipaURL: url) {
                let accepted: Bool
                if let open { accepted = await open(deepLink) }
                else { accepted = await UIApplication.shared.open(deepLink) }
                if accepted { return }
            }
        }

        throw InstallerError.appUnavailable("AltStore")
    }

    // MARK: - SideStore

    static func openSideStore(_ ipaURL: String, open: ((URL) async -> Bool)? = nil) async throws {
        let url = try downloadURL(ipaURL)
        try await self.open(
            scheme: "sidestore",
            path: "install",
            ipaURL: url,
            name: "SideStore",
            open: open
        )
    }

    // MARK: - Zeus

    static func openZeus(_ ipaURL: String, open: ((URL) async -> Bool)? = nil) async throws {
        let url = try downloadURL(ipaURL)
        try await self.open(scheme: "zeus", path: "install", ipaURL: url, name: "Zeus", open: open)
    }

    // MARK: - Feather

    /// Feather reads everything after `/install/` verbatim and requires it to
    /// start with `https://`, so the link must not be a query or encoded again.
    /// It asks before downloading, then the user signs and installs from its library.
    static func openFeather(_ ipaURL: String, open: ((URL) async -> Bool)? = nil) async throws {
        let url = try downloadURL(ipaURL)
        guard let link = URL(string: "feather://install/\(url.absoluteString)") else {
            throw InstallerError.invalidDownload
        }
        let accepted: Bool
        if let open { accepted = await open(link) }
        else { accepted = await UIApplication.shared.open(link) }
        guard accepted else { throw InstallerError.appUnavailable("Feather") }
    }

    // MARK: - Download URL

    private static func downloadURL(_ text: String) throws -> URL {
        guard let url = CatalogClient.secureURL(text) else {
            throw InstallerError.invalidDownload
        }
        return url
    }

    // MARK: - Install Deep Link

    private static func installURL(
        scheme: String,
        path: String,
        ipaURL: URL
    ) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = path
        components.queryItems = [
            URLQueryItem(name: "url", value: ipaURL.absoluteString)
        ]
        return components.url
    }

    // MARK: - Open Installer

    private static func open(
        scheme: String,
        path: String,
        ipaURL: URL,
        name: String,
        open: ((URL) async -> Bool)? = nil
    ) async throws {
        guard let url = installURL(scheme: scheme, path: path, ipaURL: ipaURL) else {
            throw InstallerError.appUnavailable(name)
        }

        let accepted: Bool
        if let open { accepted = await open(url) }
        else { accepted = await UIApplication.shared.open(url) }
        guard accepted else { throw InstallerError.appUnavailable(name) }
    }

}
