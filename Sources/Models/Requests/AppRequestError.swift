import Foundation

// MARK: - Request validation errors

enum AppRequestError: LocalizedError {
    case unavailable
    case invalidResponse
    case rejected(String)
    case rateLimited(Int)
    case signInRequired
    case requestsBlocked(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "The request service is not configured.")
        case .invalidResponse: String(localized: "The request service returned an invalid response.")
        case .rejected(let message): message
        case .rateLimited(let seconds): String(localized: "Too many requests. Try again in \(seconds) seconds. Your form has been kept.")
        case .signInRequired: String(localized: "Sign in with GitHub to send app requests. Your form has been kept.")
        case .requestsBlocked(let message): message
        }
    }
}
