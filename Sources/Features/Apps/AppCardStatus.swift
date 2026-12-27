import SwiftUI

// MARK: - App Card Status

struct AppCardStatus {

    // MARK: - Properties

    let label: String
    let symbol: String
    let color: Color

    var localizedLabel: String {
        switch label {
        case "Browser Required": String(localized: "Browser Required")
        case "Healthy": String(localized: "Healthy")
        case "Broken": String(localized: "Broken")
        case "Update Error": String(localized: "Update Error")
        default: String(localized: "Unknown")
        }
    }

    var explanation: String {
        switch label {
        case "Browser Required": String(localized: "Download this app from its website in Safari. A browser verification may be required.")
        case "Healthy": String(localized: "The latest download link passed an availability check within the last 24 hours. This is not an installation or app compatibility test.")
        case "Broken": String(localized: "The latest download link failed its availability check.")
        case "Update Error": String(localized: "The updater reported an error. The currently published download may still work.")
        default: String(localized: "There is no recent availability check matching this version's download link.")
        }
    }

    static func forApp(
        _ app: RepositoryApp,
        now: Date = Date()
    ) -> AppCardStatus {

        if app.browserDownloadURL != nil {
            return AppCardStatus(label: "Browser Required", symbol: "safari", color: .blue)
        }

        guard
            let status = app.status,

            let checkedAtText =
                status.checkedAt,

            let checkedAt =
                ISO8601DateFormatter.standard
                    .date(
                        from:
                            checkedAtText
                    )
                ??
                ISO8601DateFormatter
                    .fractional
                    .date(
                        from:
                            checkedAtText
                    ),

            now.timeIntervalSince(
                checkedAt
            ) <=
                24 * 60 * 60,

            checkedAt.timeIntervalSince(
                now
            ) <= 60

        else {

            return AppCardStatus(
                label: "Unknown",
                symbol:
                    "questionmark.circle",
                color: Color(
                    red:
                        142.0 / 255,
                    green:
                        142.0 / 255,
                    blue:
                        147.0 / 255
                )
            )
        }

        if status.state == "update-error" {
            return AppCardStatus(label: "Update Error", symbol: "exclamationmark.triangle.fill", color: .orange)
        }
        guard let latest = app.latestVersion,
              CatalogClient.secureURL(latest.downloadURL) != nil,
              status.checkedDownloadURL == latest.downloadURL else {
            return AppCardStatus(label: "Unknown", symbol: "questionmark.circle", color: .gray)
        }

        switch status.state {

        case "healthy":

            return AppCardStatus(
                label: "Healthy",
                symbol:
                    "checkmark.circle.fill",
                color: Color(
                    red:
                        36.0 / 255,
                    green:
                        138.0 / 255,
                    blue:
                        61.0 / 255
                )
            )

        case "broken":

            return AppCardStatus(
                label: "Broken",
                symbol:
                    "xmark.circle.fill",
                color: Color(
                    red: 1,
                    green:
                        59.0 / 255,
                    blue:
                        48.0 / 255
                )
            )

        case "update-error":

            return AppCardStatus(
                label:
                    "Update Error",
                symbol:
                    "exclamationmark.triangle.fill",
                color: Color(
                    red: 1,
                    green:
                        149.0 / 255,
                    blue: 0
                )
            )

        default:

            return AppCardStatus(
                label: "Unknown",
                symbol:
                    "questionmark.circle",
                color: Color(
                    red:
                        142.0 / 255,
                    green:
                        142.0 / 255,
                    blue:
                        147.0 / 255
                )
            )
        }
    }
}

// MARK: - ISO8601 Date Formatter

private extension ISO8601DateFormatter {

    static let standard = ISO8601DateFormatter()

    static let fractional: ISO8601DateFormatter = {

        let formatter =
            ISO8601DateFormatter()

        formatter.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds
        ]

        return formatter
    }()
}
