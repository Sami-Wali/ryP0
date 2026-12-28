import Foundation

// MARK: - Saved request receipts

struct RequestTrackingStatus: Codable {
    let id: Int
    let status: String
    let reason: String?
}

struct SavedAppRequest: Codable, Identifiable {
    let id: Int
    let name: String
    let category: String
    let submittedAt: Date
    var trackingToken: String?
    var status: String
    var reason: String?
    var checkedAt: Date?

    var statusLabel: String {
        switch status {
        case "pending": String(localized: "Pending review")
        case "approval-pending": String(localized: "Being reviewed")
        case "queued": String(localized: "Approved · Publishing")
        case "imported": String(localized: "Published")
        case "rejected": String(localized: "Rejected")
        case "failed", "stalled", "needs-review": String(localized: "Needs administrator attention")
        case "closed", "deleted": String(localized: "Closed")
        default: String(localized: "Status unavailable")
        }
    }
}
