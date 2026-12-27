import Foundation

// MARK: - Installation locations

enum InstalledAppContainer: String, CaseIterable, Identifiable, Sendable {
    case liveContainer, strata, kagura, zContainer, onDevice

    var id: String { rawValue }
    var title: String {
        switch self {
        case .onDevice: "TrollStore"
        case .liveContainer: "LiveContainer"
        case .strata: "Strata"
        case .kagura: "Kagura"
        case .zContainer: "zContainer"
        }
    }
    var installer: LocalIPAInstaller {
        switch self {
        case .onDevice: .trollStore
        case .liveContainer: .liveContainer
        case .strata: .strata
        case .kagura: .kagura
        case .zContainer: .zContainer
        }
    }
    var bookmarkKey: String {
        switch self {
        case .onDevice: "ryp0.native.device-folder.v1"
        case .liveContainer: "ryp0.native.livecontainer-folder.v1"
        case .strata: "ryp0.native.strata-folder.v1"
        case .kagura: "ryp0.native.kagura-folder.v1"
        case .zContainer: "ryp0.native.zcontainer-folder.v1"
        }
    }
    var choicesKey: String {
        switch self {
        case .onDevice: "ryp0.native.device-update-choices.v1"
        case .liveContainer: "ryp0.native.installed-update-choices.v1"
        case .strata: "ryp0.native.strata-update-choices.v1"
        case .kagura: "ryp0.native.kagura-update-choices.v1"
        case .zContainer: "ryp0.native.zcontainer-update-choices.v1"
        }
    }

    static func current(in session: LiveContainerSession) -> Self? {
        guard session.isHosted else { return nil }
        // Forks can expose LiveContainer's original URL scheme. Prefer the
        // actual host identity before assigning its private and shared apps.
        switch session.hostInstaller {
        case .strata: return .strata
        case .kagura: return .kagura
        case .zContainer: return .zContainer
        default: break
        }
        switch session.hostScheme {
        case "livecontainer", "livecontainer2", "livecontainer3", "liveprocess": return .liveContainer
        case "zcontainer": return .zContainer
        default: return nil
        }
    }
}
