import Combine
import Darwin
import Foundation
import ObjectiveC
import UIKit

// MARK: - Kagura guest runtime hint

/// Kagura's developer reports that KG-prefixed classes are injected into guests.
/// This is a provisional hint, not a unique host identity; replace it when a
/// dedicated detection API is available. Only inspect already-loaded classes.
enum KaguraRuntime {
    /// Both the app-hosted guest runtime and LiveProcess carry these markers.
    /// The exact class also works when the guest cannot see Kagura's environment.
    static var hasGuestHostMarker: Bool {
        getenv("KAGURA_SKIP_CERT_CHECK").flatMap { String(validatingCString: $0) } == "1"
            || NSClassFromString("KGEnvironmentStore") != nil
    }

    private static let cachedIsAvailable: Bool = {
        var count: UInt32 = 0
        guard let classes = objc_copyClassList(&count) else { return false }
        let allocation = UnsafeMutableRawPointer(OpaquePointer(classes))
        defer { free(allocation) }
        // Keep opaque class pointers out of Swift's AnyClass ownership handling:
        // some internal Objective-C classes cannot receive retain/release.
        let pointers = UnsafeRawPointer(allocation).assumingMemoryBound(to: OpaquePointer.self)
        typealias ClassName = @convention(c) (OpaquePointer) -> UnsafePointer<CChar>
        let className = unsafeBitCast(
            class_getName as @convention(c) (AnyClass?) -> UnsafePointer<CChar>, to: ClassName.self)
        return (0..<Int(count)).contains { index in
            isGuestClassName(String(cString: className(pointers[index])))
        }
    }()

    static var isAvailable: Bool {
        cachedIsAvailable
    }

    static func isGuestClassName(_ name: String) -> Bool {
        name.hasPrefix("KG")
    }
}

// MARK: - Installed destination availability

/// URL scheme checks reveal supported destinations, not another app's files.
/// Refresh on foreground so returning after an install/removal updates menus.
@MainActor
final class InstallerAvailability: ObservableObject {
    static let shared = InstallerAvailability(containers: .shared)
    static let showAllPreferenceKey = "ryp0.native.show-all-installers"
    static let setupContainerPreferenceKey = "ryp0.selectedContainer"

    @Published private(set) var installers: [LocalIPAInstaller] = []
    @Published private var linkedInstallers: Set<LocalIPAInstaller> = []
    @Published private var configuredInstaller: LocalIPAInstaller?
    private let session: LiveContainerSession
    private let defaults: UserDefaults
    private let canOpen: (URL) -> Bool
    private let workspaceCanOpen: (URL) -> Bool
    private let kaguraRuntimeAvailable: () -> Bool
    private var folderSubscriptions = Set<AnyCancellable>()

    init(session: LiveContainerSession = .current,
         kaguraRuntimeAvailable: @escaping () -> Bool = { KaguraRuntime.isAvailable },
         containers: InstalledAppContainersStore? = nil,
         defaults: UserDefaults = .standard,
         workspaceCanOpen: ((URL) -> Bool)? = nil,
         canOpen: ((URL) -> Bool)? = nil) {
        self.session = session
        self.defaults = defaults
        self.kaguraRuntimeAvailable = kaguraRuntimeAvailable
        self.workspaceCanOpen = workspaceCanOpen ?? { (Self.registeredHandlers($0)?.count ?? 0) > 0 }
        self.canOpen = canOpen ?? { UIApplication.shared.canOpenURL($0) }
        for store in containers?.allStores ?? [] {
            let installer = store.container.installer
            store.$linkedFolderName.map { $0 != nil }.removeDuplicates().sink { [weak self] isLinked in
                if isLinked { self?.linkedInstallers.insert(installer) }
                else { self?.linkedInstallers.remove(installer) }
            }.store(in: &folderSubscriptions)
        }
        refresh()
    }

    func contains(_ installer: LocalIPAInstaller) -> Bool { installers.contains(installer) }

    /// Revealing an option changes presentation only; detection and install guards stay independent.
    func shows(_ installer: LocalIPAInstaller, showAll: Bool,
               compatibility: TrollStoreCompatibility = .current) -> Bool {
        if showAll { return true }
        // Keep the shortcut action available in other guests, even when their
        // container cannot query LiveContainer's registered URL handlers.
        // Inside zContainer it follows the normal detection rules below.
        if installer == .liveContainer,
           kaguraRuntimeAvailable() || (session.isHosted && !session.isZContainer) { return true }
        // Magnifier shares TrollStore's scheme, so compatibility is the only reliable visibility hint.
        if installer == .trollStore { return compatibility.isSupported }
        return contains(installer) || linkedInstallers.contains(installer) || installer == configuredInstaller
    }

    func visibleInstallers(showAll: Bool, compatibility: TrollStoreCompatibility = .current,
                           preferred: LocalIPAInstaller? = nil) -> [LocalIPAInstaller] {
        let visible = LocalIPAInstaller.allCases.filter { shows($0, showAll: showAll, compatibility: compatibility) }
        if let preferred { return [preferred] + visible.filter { $0 != preferred } }
        let connected = visible.filter { linkedInstallers.contains($0) || $0 == configuredInstaller }
        return connected + visible.filter { !connected.contains($0) }
    }

    func refresh() {
        let configured = defaults.string(forKey: Self.setupContainerPreferenceKey)
            .flatMap(OnboardingContainerOption.init(rawValue:))
            .flatMap { LocalIPAInstaller(rawValue: $0.rawValue) }
        if configuredInstaller != configured { configuredInstaller = configured }
        let isKaguraGuest = session.hostInstaller == .kagura || kaguraRuntimeAvailable()
        let host = isKaguraGuest ? LocalIPAInstaller.kagura : session.hostInstaller
        let detected = LocalIPAInstaller.allCases.filter { installer in
            if installer == host { return true }
            return installer.querySchemes.contains { scheme in
                guard let url = URL(string: "\(scheme)://") else { return false }
                // Kagura's URL bridge answers true even when an installer is absent.
                if isKaguraGuest { return workspaceCanOpen(url) }
                return canOpen(url) || (session.isHosted && workspaceCanOpen(url))
            }
        }
        if installers != detected { installers = detected }
    }

    /// Look up registered handlers without relying on the host's UIKit hook or
    /// its URL query declarations. Only installer schemes are passed here.
    static let registeredHandlers: (URL) -> NSArray? = {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace"),
              let getWorkspace = class_getClassMethod(workspaceClass, NSSelectorFromString("defaultWorkspace")) else {
            return { _ in nil }
        }
        let selector = NSSelectorFromString("applicationsAvailableForOpeningURL:")
        guard let query = class_getInstanceMethod(workspaceClass, selector) else { return { _ in nil } }

        typealias WorkspaceGetter = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        typealias URLQuery = @convention(c) (AnyObject, Selector, NSURL) -> Unmanaged<AnyObject>?
        let workspaceGetter = unsafeBitCast(method_getImplementation(getWorkspace), to: WorkspaceGetter.self)
        guard let workspace = workspaceGetter(workspaceClass, method_getName(getWorkspace))?.takeUnretainedValue() else {
            return { _ in nil }
        }
        let handlers = unsafeBitCast(method_getImplementation(query), to: URLQuery.self)
        return { handlers(workspace, selector, $0 as NSURL)?.takeUnretainedValue() as? NSArray }
    }()
}
