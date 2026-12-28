import Foundation
import Security
import Darwin

// MARK: - Read-only device application scan

enum DeviceAppScanError: LocalizedError {
    case permissionRequired
    case unreadableApplications

    var errorDescription: String? {
        switch self {
        case .permissionRequired:
            String(localized: "Install the TrollStore edition of ryP0 through TrollStore to detect installed apps automatically.")
        case .unreadableApplications:
            String(localized: "TrollStore app folders could not be read. Check device access and try again.")
        }
    }
}

// MARK: - Device entitlement and bundle scan

/// Reads only bundles whose parent contains standard TrollStore's `_TrollStore`
/// marker. The layout and marker follow TrollStore's Shared/TSUtil.m and TSUtil.h.
/// TrollStore Lite and jailbreak package discovery are intentionally separate.
enum DeviceAppScanner {
    static let applicationsRoot = URL(fileURLWithPath: "/var/containers/Bundle/Application", isDirectory: true)

    /// Check the running task's effective entitlement, never a bundled plist or
    /// whether the TrollStore URL scheme happens to be registered. SecTask is
    /// resolved dynamically because its declarations are not in the iOS SDK.
    static var hasUnsandboxedEntitlement: Bool {
#if targetEnvironment(simulator)
        return false
#else
        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY) else { return false }
        defer { dlclose(security) }
        typealias CreateTask = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
        typealias CopyEntitlement = @convention(c) (CFTypeRef, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFTypeRef>?
        guard let createSymbol = dlsym(security, "SecTaskCreateFromSelf"),
              let entitlementSymbol = dlsym(security, "SecTaskCopyValueForEntitlement") else { return false }
        let createTask = unsafeBitCast(createSymbol, to: CreateTask.self)
        let copyEntitlement = unsafeBitCast(entitlementSymbol, to: CopyEntitlement.self)
        guard let task = createTask(nil)?.takeRetainedValue() else { return false }
        func boolean(_ key: String) -> Bool? {
            guard let value = copyEntitlement(task, key as CFString, nil)?.takeRetainedValue(),
                  CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
            return CFBooleanGetValue(unsafeBitCast(value, to: CFBoolean.self))
        }
        // These are the three alternatives documented in TrollStore's README.
        return boolean("com.apple.private.security.no-sandbox") == true
            || boolean("com.apple.private.security.no-container") == true
            || boolean("com.apple.private.security.container-required") == false
#endif
    }

    // MARK: - Read-only application discovery

    static func scan() throws -> LiveContainerScanResult {
        try scan(root: applicationsRoot, hasUnsandboxedEntitlement: hasUnsandboxedEntitlement)
    }

    /// Injection of a fixture root and entitlement result keeps filesystem tests
    /// independent of a simulator's or developer Mac's installed applications.
    static func scan(root: URL, hasUnsandboxedEntitlement: Bool) throws -> LiveContainerScanResult {
        guard hasUnsandboxedEntitlement else { throw DeviceAppScanError.permissionRequired }
        let root = try checkedDirectory(root)
        let containers: [URL]
        do {
            containers = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                    options: [.skipsHiddenFiles])
        } catch { throw DeviceAppScanError.unreadableApplications }
        var apps: [InstalledApplication] = [], warnings: [String] = []
        var candidateCount = 0
        for candidate in containers.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            // A missing marker is an ordinary app. A denied marker lookup is an
            // incomplete scan and must not masquerade as an empty installation.
            // Non-directory entries and symlinks are outside the supported layout.
            guard let attributes = try attributesIfPresent(candidate),
                  attributes[.type] as? FileAttributeType == .typeDirectory else { continue }
            let container = candidate.standardizedFileURL.resolvingSymlinksInPath()
            guard container.deletingLastPathComponent() == root,
                  try regularFile(container.appendingPathComponent("_TrollStore"), within: container),
                  try attributesIfPresent(container.appendingPathComponent("TrollStore.app")) == nil,
                  try attributesIfPresent(container.appendingPathComponent("TrollStoreLite.app")) == nil else { continue }
            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(at: container, includingPropertiesForKeys: nil,
                                                                      options: [.skipsHiddenFiles])
            } catch { throw DeviceAppScanError.unreadableApplications }
            for child in children where child.pathExtension.lowercased() == "app" {
                candidateCount += 1
                do {
                    let bundle = try checkedDirectory(child)
                    guard bundle.deletingLastPathComponent() == container else {
                        throw DeviceAppScanError.unreadableApplications
                    }
                    apps.append(try LiveContainerAppScanner.application(in: bundle,
                        locationName: InstalledAppContainer.onDevice.title, trackingOrigin: .trollStoreScan))
                } catch {
                    warnings.append(String(localized: "Skipped \(child.lastPathComponent): \(error.localizedDescription)"))
                }
            }
        }
        guard candidateCount == 0 || !apps.isEmpty else { throw DeviceAppScanError.unreadableApplications }
        return LiveContainerScanResult(apps: apps, warnings: warnings,
                                       scannedLocations: [InstalledAppContainer.onDevice.title])
    }

    // MARK: - Filesystem containment checks

    private static func checkedDirectory(_ url: URL) throws -> URL {
        guard url.isFileURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              FileManager.default.isReadableFile(atPath: url.path) else { throw DeviceAppScanError.unreadableApplications }
        return url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func regularFile(_ url: URL, within container: URL) throws -> Bool {
        guard let attributes = try attributesIfPresent(url),
              attributes[.type] as? FileAttributeType == .typeRegular else { return false }
        return url.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent() == container
    }

    private static func attributesIfPresent(_ url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try FileManager.default.attributesOfItem(atPath: url.path) }
        catch {
            let error = error as NSError
            if error.domain == NSCocoaErrorDomain,
               error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError { return nil }
            throw DeviceAppScanError.unreadableApplications
        }
    }
}
