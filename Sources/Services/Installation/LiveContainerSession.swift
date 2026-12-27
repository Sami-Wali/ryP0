import Darwin
import Foundation
import ObjectiveC
import UIKit
import notify

// MARK: - Current container host

/// LiveContainer sets LC_HOME_PATH before launching a guest. Kagura also has
/// runtime markers that survive replacement of the bundle and URL scheme.
struct LiveContainerSession: Equatable {
    let isHosted: Bool
    let hostScheme: String?
    let hostInstaller: LocalIPAInstaller?
    private let isHostedInExtension: Bool
    /// Kagura's extension keeps LC_HOME_PATH in its local container. This
    /// explicit host-provided path still identifies the real installed library.
    let kaguraBindfsRoot: URL?

    // MARK: - Host identity

    init(homePath: String?, hostScheme: String? = nil, hostDisplayName: String? = nil,
         hostBundleIdentifier: String? = nil, runtimeBundleURL: URL? = nil,
         kaguraBindfsPath: String? = nil, isKaguraGuest: Bool = false) {
        isHosted = isKaguraGuest || homePath?.hasPrefix("/") == true
        isHostedInExtension = isHosted && runtimeBundleURL?.pathExtension == "appex"
        kaguraBindfsRoot = isHosted ? Self.validatedKaguraBindfsRoot(kaguraBindfsPath) : nil
        var scheme = hostScheme?.lowercased()
        if scheme == nil && isHosted {
            if homePath?.localizedCaseInsensitiveContains("zcontainer") == true {
                scheme = "zcontainer"
            }
        }
        let bundleID = hostBundleIdentifier?.lowercased()
        let isRyC0Host = scheme == "ryc0" || scheme == "ryc0.liveprocess"
            || hostDisplayName?.lowercased() == "ryc0"
            || bundleID == "com.ry0.ryc0" || bundleID?.hasPrefix("com.ry0.ryc0.") == true
        if isRyC0Host && !isKaguraGuest { scheme = "ryc0" }
        // Only recognize the host's own standard schemes, not an installed-app
        // query or a URL supplied by a catalog. Unknown hosts fail safely below.
        let knownSchemes = ["livecontainer", "livecontainer2", "livecontainer3", "liveprocess", "zcontainer", "strata", "kagura", "sbhost", "ryc0"]
        self.hostScheme = isHosted && scheme.map(knownSchemes.contains) == true ? scheme : nil
        let identity = [hostDisplayName, hostBundleIdentifier].compactMap { $0 }.joined(separator: " ").lowercased()
        if !isHosted { hostInstaller = nil }
        else if isKaguraGuest || identity.contains("kagura") || scheme == "kagura" || scheme == "sbhost" || kaguraBindfsRoot != nil {
            hostInstaller = .kagura
        } else if isRyC0Host {
            hostInstaller = .ryC0
        } else if identity.contains("strata") || scheme == "strata" { hostInstaller = .strata }
        else if identity.contains("zcontainer") || scheme == "zcontainer" { hostInstaller = .zContainer }
        else { hostInstaller = .liveContainer }
    }

    static var current: Self {
        let homePath = getenv("LC_HOME_PATH").flatMap { String(validatingCString: $0) }
        let isKaguraGuest = KaguraRuntime.hasGuestHostMarker
        guard isKaguraGuest || homePath?.hasPrefix("/") == true else { return Self(homePath: nil) }
        // The saved runtime bundle stays the extension even after it adopts the host's URL scheme.
        let runtimeBundle = readHostObject(selector: "lcMainBundle") as? Bundle
        var bundle = runtimeBundle
        if let extensionBundle = bundle, extensionBundle.bundleURL.pathExtension == "appex" {
            bundle = Bundle(url: extensionBundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? extensionBundle
        }
        return Self(homePath: homePath, hostScheme: readHostScheme(),
                    hostDisplayName: bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                        ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String,
                    hostBundleIdentifier: bundle?.bundleIdentifier,
                    runtimeBundleURL: runtimeBundle?.bundleURL,
                    kaguraBindfsPath: getenv("KAGURA_BINDFS_ROOT").flatMap { String(validatingCString: $0) },
                    isKaguraGuest: isKaguraGuest)
    }

    private static func validatedKaguraBindfsRoot(_ path: String?) -> URL? {
        guard let path, path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        guard url.lastPathComponent == "bindfs",
              url.deletingLastPathComponent().lastPathComponent == "Documents" else { return nil }
        return url
    }

    var isZContainer: Bool {
        hostInstaller == .zContainer
    }

    var ryC0NotificationTestURL: URL? {
        guard hostInstaller == .ryC0, isHostedInExtension, let hostScheme else { return nil }
        return URL(string: "\(hostScheme)://ryp0-notification-test")
    }

    var containerName: String {
        hostInstaller?.rawValue ?? "LiveContainer"
    }

    var returnButtonTitle: String {
        switch hostInstaller {
        case .strata: String(localized: "Return to Strata")
        case .kagura: String(localized: "Return to Kagura")
        case .zContainer: String(localized: "Return to zContainer")
        case .ryC0: String(localized: "Return to ryC0")
        default: String(localized: "Return to LiveContainer")
        }
    }

    var returnButtonHint: String {
        switch hostInstaller {
        case .strata: String(localized: "Opens Strata's app list")
        case .kagura: String(localized: "Opens Kagura's home screen")
        case .zContainer: String(localized: "Opens zContainer's app list")
        case .ryC0: String(localized: "Opens ryC0's home screen")
        default: String(localized: "Opens LiveContainer's app list")
        }
    }

    // MARK: - Read-only host runtime lookup

    /// LiveContainer exposes this read-only class getter before launching a
    /// guest. Do not load host code or read/modify its private preferences.
    static func readHostScheme(from hostClass: AnyClass = UserDefaults.self) -> String? {
        readHostObject(selector: "lcAppUrlScheme", from: hostClass) as? String
    }

    private static func readHostObject(selector name: String, from hostClass: AnyClass = UserDefaults.self) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        guard let method = class_getClassMethod(hostClass, selector),
              method_getNumberOfArguments(method) == 2 else { return nil }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard String(cString: returnType).hasPrefix("@") else { return nil }
        typealias Getter = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        return getter(hostClass, selector)?.takeUnretainedValue()
    }

    // MARK: - Destination validation

    func validateDirectInstall() throws {
        guard isHosted else { return }
        guard hostScheme != nil || hostInstaller == .kagura else { throw InstallerError.liveContainerInstanceUnknown }
    }

    // MARK: - Return to the container

    var returnURL: URL? {
        // The UI launch target is handled by LiveContainer's guest URL hooks.
        // Bare livecontainer:// may only foreground the currently running guest.
        guard isHosted, hostInstaller != .kagura else { return nil }
        let defaultScheme = isZContainer ? "zcontainer" : "livecontainer"
        let scheme = hostScheme ?? defaultScheme
        return URL(string: "\(scheme)://livecontainer-launch?bundle-name=ui")
    }

    @MainActor
    func returnToContainer(open: ((URL) async -> Bool)? = nil,
                           postKaguraHome: (String) -> UInt32 = { notify_post($0) }) async throws {
        guard isHosted else { throw LiveContainerReturnError.notHosted }
        if hostInstaller == .kagura {
            // Kagura registers this Darwin notification in both its guest UI
            // and extension host. It has no livecontainer-launch URL route.
            guard postKaguraHome("jp.amania.kagura.guest.returnHome") == NOTIFY_STATUS_OK else {
                throw LiveContainerReturnError.couldNotOpen
            }
            return
        }
        guard let url = returnURL else { throw LiveContainerReturnError.notHosted }
        let accepted: Bool
        if let open { accepted = await open(url) }
        else { accepted = await UIApplication.shared.open(url) }
        guard accepted else { throw LiveContainerReturnError.couldNotOpen }
    }
}

// MARK: - Container return errors

enum LiveContainerReturnError: LocalizedError {
    case notHosted, couldNotOpen

    var errorDescription: String? {
        let name = LiveContainerSession.current.containerName
        switch self {
        case .notHosted:
            if name == "Strata" || name == "Kagura" || name == "ryC0" {
                return String(localized: "This control is available only when ryP0 is running inside \(name).")
            }
            if name == "zContainer" {
                return String(localized: "This control is available only when ryP0 is running inside zContainer.")
            }
            return String(localized: "This control is available only when ryP0 is running inside LiveContainer.")
        case .couldNotOpen:
            if name == "Strata" || name == "Kagura" || name == "ryC0" {
                return String(localized: "Could not return to \(name). Try again or open it manually.")
            }
            if name == "zContainer" {
                return String(localized: "Could not return to zContainer. Try again or open zContainer manually.")
            }
            return String(localized: "Could not return to LiveContainer. Try again or open LiveContainer manually.")
        }
    }
}
