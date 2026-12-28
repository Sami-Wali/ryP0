import Darwin
import Foundation
import ObjectiveC

// MARK: - Read-only container bundle scanner

/// Reads LiveContainer's installed bundles without changing the host or its
/// preferences. These paths are internal to LC; unavailable layouts fail visibly.
enum LiveContainerAppScanner {
    private static let maximumPlistSize = 1_048_576

    // MARK: - Authorized scan roots

    static func hostedRoots(for container: InstalledAppContainer = .liveContainer,
                            session: LiveContainerSession = .current,
                            homePath: String? = nil, sharedPath: String? = nil) -> [LiveContainerScanRoot] {
        guard InstalledAppContainer.current(in: session) == container,
              let home = homePath ?? getenv("LC_HOME_PATH").flatMap({ String(validatingCString: $0) }),
              home.hasPrefix("/") else { return [] }
        if container == .kagura {
            // KAGURA LiveProcess/main.m exports the real host bindfs root after
            // replacing LC_HOME_PATH with its extension-local staging container.
            let documents = session.kaguraBindfsRoot?.deletingLastPathComponent()
                ?? URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Documents", isDirectory: true)
            return kaguraRoots(documents: documents)
        }
        var roots = [LiveContainerScanRoot(
            url: URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Documents/Applications", isDirectory: true),
            name: String(localized: "\(container.title) private apps")
        )]
        // LC provides this getter on an already-loaded class. Never dlopen a
        // host executable or request/modify its private UserDefaults suite.
        if let path = sharedPath ?? sharedGroupPath(), path.hasPrefix("/") {
            roots.append(LiveContainerScanRoot(
                url: URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("LiveContainer/Applications", isDirectory: true),
                name: String(localized: "\(container.title) shared apps")
            ))
        }
        return roots
    }

    /// Match KAGURA Sources/main.m's installed catalog: canonical packages
    /// precede the IPA staging folder, and one bundle ID represents one app.
    private static func kaguraRoots(documents: URL) -> [LiveContainerScanRoot] {
        [
            .init(url: documents.appendingPathComponent("bindfs/var/jb/Applications", isDirectory: true),
                  name: String(localized: "Kagura rootless apps"), container: .kagura, isOptional: true, kaguraLibraryID: documents.path),
            .init(url: documents.appendingPathComponent("bindfs/Applications", isDirectory: true),
                  name: String(localized: "Kagura environment apps"), container: .kagura, isOptional: true, kaguraLibraryID: documents.path),
            .init(url: documents.appendingPathComponent("Applications", isDirectory: true),
                  name: String(localized: "Kagura private apps"), container: .kagura, isOptional: true, kaguraLibraryID: documents.path)
        ]
    }

    static func roots(forSelectedFolder selectedFolder: URL,
                      container: InstalledAppContainer = .liveContainer) throws -> [LiveContainerScanRoot] {
        guard container != .onDevice else { throw LiveContainerScanError.unrecognizedFolder }
        let folder = try checkedDirectory(selectedFolder)
        if container == .kagura, folder.lastPathComponent != "Applications" {
            let candidates: [LiveContainerScanRoot]
            if folder.lastPathComponent == "bindfs" {
                candidates = kaguraRoots(documents: folder.deletingLastPathComponent()).prefix(2).map { $0 }
            } else {
                let documents = folder.lastPathComponent == "Documents" ? folder
                    : folder.appendingPathComponent("Documents", isDirectory: true)
                candidates = kaguraRoots(documents: documents)
            }
            var roots: [LiveContainerScanRoot] = []
            for candidate in candidates where !isMissing(candidate.url) {
                let root = try checkedDirectory(candidate.url)
                guard isContained(root, in: folder) else { throw LiveContainerScanError.unrecognizedFolder }
                _ = try directoryContents(root)
                roots.append(LiveContainerScanRoot(url: root, name: candidate.name, container: .kagura,
                                                   isOptional: true, kaguraLibraryID: candidate.kaguraLibraryID))
            }
            guard !roots.isEmpty else { throw LiveContainerScanError.unrecognizedFolder }
            return roots
        }
        let applications: URL
        switch folder.lastPathComponent {
        case "Applications":
            applications = folder
        case "Documents", "LiveContainer":
            applications = folder.appendingPathComponent("Applications", isDirectory: true)
        default:
            // Files may expose the LC data-container root rather than Documents.
            let candidate = folder.appendingPathComponent("Documents/Applications", isDirectory: true)
            guard FileManager.default.fileExists(atPath: candidate.path) else {
                throw LiveContainerScanError.unrecognizedFolder
            }
            applications = candidate
        }
        let root = try checkedDirectory(applications)
        guard isContained(root, in: folder) || root == folder else {
            throw LiveContainerScanError.unrecognizedFolder
        }
        // Listing now distinguishes denied access from a genuinely empty folder.
        _ = try directoryContents(root)
        return [LiveContainerScanRoot(url: root, name: String(localized: "Selected \(container.title) folder"), container: container)]
    }

    // MARK: - Bundle enumeration

    static func scan(roots: [LiveContainerScanRoot]) throws -> LiveContainerScanResult {
        guard !roots.isEmpty else { throw LiveContainerScanError.noLocations }
        var apps: [InstalledApplication] = []
        var warnings: [String] = []
        var locations: [String] = []
        var visited = Set<String>()
        var readable: [(source: LiveContainerScanRoot, root: URL, children: [URL])] = []
        for source in roots {
            if source.isOptional && isMissing(source.url) { continue }
            do {
                let root = try checkedDirectory(source.url)
                guard root.lastPathComponent == "Applications" else { throw LiveContainerScanError.unrecognizedFolder }
                guard visited.insert(root.path).inserted else { continue }
                let children = try directoryContents(root)
                locations.append(source.name)
                readable.append((source, root, children))
            } catch { warnings.append("\(source.name): \(error.localizedDescription)") }
        }
        guard !locations.isEmpty else { throw LiveContainerScanError.noReadableLocations(warnings) }

        // A publication updates the root copies atomically one at a time. Read
        // the newest revision across this library before enumerating any copy,
        // so a stale staging snapshot cannot resurrect an uninstalled app.
        var states: [String: KaguraUninstallState] = [:]
        var libraries = Set<String>()
        for entry in readable where entry.source.container == .kagura {
            let library = entry.source.kaguraLibraryID ?? entry.root.path
            libraries.insert(library)
            if let state = try KaguraUninstallState.read(from: entry.root) {
                if let previous = states[library], previous.revision == state.revision,
                   previous.uninstalledBundleIdentifiers != state.uninstalledBundleIdentifiers {
                    throw KaguraUninstallState.ReadError.unreadable
                }
                if state.revision > (states[library]?.revision ?? 0) { states[library] = state }
            }
        }
        if libraries.contains(where: { states[$0] == nil }) {
            warnings.append(String(localized: "Kagura has not published uninstall state. Update Kagura to verify removed apps."))
        }

        var kaguraBundleIDs = Set<String>()
        var candidateCount = 0
        for (source, root, children) in readable {
            let removed = states[source.kaguraLibraryID ?? root.path]?.uninstalledBundleIdentifiers ?? []
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where child.pathExtension.lowercased() == "app" {
                if source.container == .kagura && child.lastPathComponent == "TweakSettingsGuest.app" { continue }
                candidateCount += 1
                do {
                    let bundle = try checkedDirectory(child)
                    guard bundle.deletingLastPathComponent() == root, isContained(bundle, in: root) else {
                        throw LiveContainerScanError.invalidMetadata(String(localized: "The app folder points outside the selected Applications folder."))
                    }
                    let app = try application(in: bundle, locationName: source.name,
                                              requireExecutable: source.container == .kagura)
                    if source.container == .kagura {
                        if removed.contains(app.bundleIdentifier) {
                            candidateCount -= 1
                            continue
                        }
                        guard kaguraBundleIDs.insert(app.bundleIdentifier).inserted else { continue }
                    }
                    apps.append(app)
                } catch { warnings.append("Skipped \(child.lastPathComponent): \(error.localizedDescription)") }
            }
        }
        guard candidateCount == 0 || !apps.isEmpty else {
            throw LiveContainerScanError.noReadableApplications(warnings)
        }
        return LiveContainerScanResult(apps: apps, warnings: warnings, scannedLocations: locations)
    }

    // MARK: - Bundle identity and artwork

    static func application(in bundle: URL, locationName: String,
                            trackingOrigin: InstalledApplicationOrigin = .containerScan,
                            requireExecutable: Bool = false) throws -> InstalledApplication {
        let info = try plist(at: bundle.appendingPathComponent("Info.plist"), in: bundle)
        if requireExecutable {
            guard let executable = text(info["CFBundleExecutable"]),
                  !executable.contains("/"), !executable.contains("\\"), executable != ".", executable != "..",
                  let attributes = try? FileManager.default.attributesOfItem(atPath: bundle.appendingPathComponent(executable).path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  isContained(bundle.appendingPathComponent(executable).resolvingSymlinksInPath(), in: bundle) else {
                throw LiveContainerScanError.invalidMetadata(String(localized: "The app executable is missing or unavailable."))
            }
        }
        let lcURL = bundle.appendingPathComponent("LCAppInfo.plist")
        let lcInfo = trackingOrigin == .containerScan && FileManager.default.fileExists(atPath: lcURL.path)
            ? try plist(at: lcURL, in: bundle) : [:]
        // Older LC releases stored these settings directly in Info.plist.
        let usesHostID = trackingOrigin == .containerScan && ((lcInfo["doUseLCBundleId"] as? NSNumber)?.boolValue
            ?? (info["doUseLCBundleId"] as? NSNumber)?.boolValue ?? false)
        let originalID = text(lcInfo["LCOrignalBundleIdentifier"]) ?? text(info["LCOrignalBundleIdentifier"])
        guard let bundleID = usesHostID ? originalID : text(info["CFBundleIdentifier"]) else {
            throw LiveContainerScanError.invalidMetadata(usesHostID
                ? String(localized: "The original app identifier is missing.")
                : String(localized: "Info.plist has no app identifier."))
        }
        let name = text(info["CFBundleDisplayName"]) ?? text(info["CFBundleName"])
            ?? bundle.deletingPathExtension().lastPathComponent
        return InstalledApplication(
            id: bundle.path, name: name, bundleIdentifier: bundleID,
            version: text(info["CFBundleShortVersionString"]), buildVersion: text(info["CFBundleVersion"]),
            bundleURL: bundle, iconURL: icon(in: bundle, info: info), locationName: locationName,
            trackingOrigin: trackingOrigin
        )
    }

    // MARK: - Filesystem validation

    private static func isMissing(_ url: URL) -> Bool {
        do { _ = try FileManager.default.attributesOfItem(atPath: url.path); return false }
        catch {
            guard let error = error as? CocoaError else { return false }
            return error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
        }
    }

    private static func checkedDirectory(_ url: URL) throws -> URL {
        guard url.isFileURL else { throw LiveContainerScanError.unrecognizedFolder }
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch { throw LiveContainerScanError.unavailableFolder(url.lastPathComponent) }
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              FileManager.default.isReadableFile(atPath: url.path) else {
            throw LiveContainerScanError.unavailableFolder(url.lastPathComponent)
        }
        return url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func directoryContents(_ url: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        } catch {
            throw LiveContainerScanError.unavailableFolder(url.lastPathComponent)
        }
    }

    private static func plist(at url: URL, in bundle: URL) throws -> [String: Any] {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              isContained(url.standardizedFileURL.resolvingSymlinksInPath(), in: bundle),
              let size = attributes[.size] as? NSNumber, size.intValue <= maximumPlistSize else {
            throw LiveContainerScanError.invalidMetadata(String(localized: "\(url.lastPathComponent) is invalid or too large."))
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumPlistSize + 1) ?? Data()
        guard data.count <= maximumPlistSize,
              let result = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw LiveContainerScanError.invalidMetadata(String(localized: "\(url.lastPathComponent) is not a valid app property list."))
        }
        return result
    }

    private static func icon(in bundle: URL, info: [String: Any]) -> URL? {
        var names: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = info[key] as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String] { names += files.reversed() }
        }
        names += (info["CFBundleIconFiles"] as? [String] ?? []).reversed()
        if let legacy = text(info["CFBundleIconFile"]) { names.append(legacy) }
        for name in names where !name.contains("/") && !name.contains("\\") && name != "." && name != ".." {
            let candidates = (name as NSString).pathExtension.isEmpty ? ["\(name)@3x.png", "\(name)@2x.png", "\(name).png", name] : [name]
            for file in candidates {
                let url = bundle.appendingPathComponent(file)
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                      attributes[.type] as? FileAttributeType == .typeRegular,
                      isContained(url.standardizedFileURL.resolvingSymlinksInPath(), in: bundle) else { continue }
                return url
            }
        }
        return nil
    }

    private static func isContained(_ url: URL, in root: URL) -> Bool {
        url.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/")
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - Read-only shared-container lookup

    private static func sharedGroupPath() -> String? {
        let hostClass: AnyClass = UserDefaults.self
        let selector = NSSelectorFromString("lcAppGroupPath")
        guard let method = class_getClassMethod(hostClass, selector), method_getNumberOfArguments(method) == 2 else { return nil }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard String(cString: returnType).hasPrefix("@") else { return nil }
        typealias Getter = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        return getter(hostClass, selector)?.takeUnretainedValue() as? String
    }
}
