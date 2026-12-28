import Foundation

// MARK: - Download Lifecycle

enum DownloadPhase: String, Codable {
    case queued, downloading, paused, completed, failed, cancelled
    var isActive: Bool { self == .queued || self == .downloading || self == .paused }

    var title: String {
        switch self {
        case .queued: String(localized: "Queued")
        case .downloading: String(localized: "Downloading")
        case .paused: String(localized: "Paused")
        case .completed: String(localized: "Completed")
        case .failed: String(localized: "Failed")
        case .cancelled: String(localized: "Cancelled")
        }
    }
}
