import Foundation

// MARK: - Installer destinations and compatibility

enum LocalIPAInstaller: String, CaseIterable, Identifiable {
    case ryC0 = "ryC0"
    case kagura = "Kagura"
    case trollStore = "TrollStore"
    case liveContainer = "LiveContainer"
    case strata = "Strata"
    case zContainer = "zContainer"
    case altStore = "AltStore"
    case sideStore = "SideStore"
    case zeus = "Zeus"
    case feather = "Feather"

    /// Destinations offered in menus, in order. ryC0 is withheld for now; its case
    /// stays so ryP0 still recognizes ryC0 when running inside it.
    static let allCases: [LocalIPAInstaller] = [
        .kagura, .trollStore, .liveContainer, .strata, .zContainer,
        .altStore, .sideStore, .zeus, .feather
    ]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .trollStore: String(localized: "Install with TrollStore")
        default: String(localized: "Install in \(rawValue)")
        }
    }

    /// Exact names of the shortcuts shared by container setup on iCloud.
    var shortcutName: String? {
        switch self {
        case .liveContainer: "LiveContainerInstaller"
        case .strata: "StrataInstaller"
        case .zContainer: "ZContainerInstaller"
        default: nil
        }
    }

    var querySchemes: [String] {
        switch self {
        // The system Magnifier also handles apple-magnifier. It is not a
        // reliable TrollStore presence check, so never query it as one.
        case .trollStore: []
        case .ryC0: ["ryc0"]
        case .liveContainer: ["livecontainer"]
        case .strata: ["livecontainer"]
        case .zContainer: ["zcontainer"]
        case .kagura: ["kagura"]
        case .altStore: ["altstore-classic", "altstore"]
        case .sideStore: ["sidestore"]
        case .zeus: ["zeus"]
        case .feather: ["feather"]
        }
    }
}

/// This app requires iOS 17+. Standard TrollStore's only overlapping release
/// is exactly iOS 17.0. Earlier supported releases need a separate ryP0 backport.
/// https://github.com/opa334/TrollStore#url-scheme
struct TrollStoreCompatibility: Equatable {
    let version: OperatingSystemVersion

    static var current: Self { Self(version: ProcessInfo.processInfo.operatingSystemVersion) }
    static let requirement = String(localized: "Standard TrollStore supports iOS 17.0 only within ryP0's iOS 17+ requirement. iOS 17.0.1 and later are unsupported. iOS 15/16 require a separate ryP0 backport.")
    static let handoffNotice = String(localized: "TrollStore 1.3 or later must be installed. If Magnifier opens, TrollStore is unavailable. Opening the link does not confirm installation.")

    var isSupported: Bool {
        version.majorVersion == 17 && version.minorVersion == 0 && version.patchVersion == 0
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.version.majorVersion == rhs.version.majorVersion
            && lhs.version.minorVersion == rhs.version.minorVersion
            && lhs.version.patchVersion == rhs.version.patchVersion
    }
}
