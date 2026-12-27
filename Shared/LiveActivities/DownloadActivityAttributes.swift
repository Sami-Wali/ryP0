import ActivityKit
import Foundation

/// Only short display metadata and byte counts cross the ActivityKit boundary.
/// Download URLs, credentials and local file paths never appear on the Lock Screen.
// MARK: - Activity Identity

struct DownloadActivityAttributes: ActivityAttributes {
    // MARK: - Live Progress State

    struct ContentState: Codable, Hashable {
        let phase: DownloadPhase
        let received: Int64
        let expected: Int64
        var fraction: Double? {
            guard expected > 0 else { return nil }
            return min(1, max(0, Double(received) / Double(expected)))
        }
        var status: String {
            switch phase {
            case .queued: return String(localized: "Waiting to download")
            case .downloading: return String(localized: "Downloading")
            case .paused: return String(localized: "Paused · Open ryP0 to resume")
            case .completed: return String(localized: "Ready to install")
            case .failed: return String(localized: "Download failed · Open to retry")
            case .cancelled: return String(localized: "Download cancelled")
            }
        }
        var symbol: String {
            switch phase {
            case .queued, .downloading: return "arrow.down.circle.fill"
            case .paused: return "pause.circle.fill"
            case .completed: return "checkmark.circle.fill"
            case .failed: return "exclamationmark.circle.fill"
            case .cancelled: return "xmark.circle.fill"
            }
        }
    }
    // MARK: - Display Metadata and Navigation

    let recordID: UUID
    let attemptID: UUID
    let name: String
    let version: String
    let urlScheme: String
    let red: Double
    let green: Double
    let blue: Double
    var downloadsURL: URL? { URL(string: urlScheme + "://downloads") }
}
