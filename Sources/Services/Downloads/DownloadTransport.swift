import Darwin
import Foundation

// MARK: - Download transports and failure policy

enum DownloadTransport: String, Codable {
    case background, foreground
}

// MARK: - Compatibility retry policy

/// Only transport/temporary-file failures get one compatibility attempt. A
/// missing IPA, HTTP rejection, full disk, or user cancellation is not retried.
enum DownloadFailure {
    static func errorChain(_ error: Error) -> [NSError] {
        var result: [NSError] = [], current: NSError? = error as NSError
        while let item = current, result.count < 8 {
            result.append(item)
            current = item.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return result
    }

    static func allowsCompatibilityTransfer(_ error: Error) -> Bool {
        guard !(error is CancellationError) else { return false }
        let errors = errorChain(error)
        guard !errors.contains(where: {
            ($0.domain == NSURLErrorDomain && $0.code == URLError.cancelled.rawValue)
                || ($0.domain == NSCocoaErrorDomain && $0.code == CocoaError.fileWriteOutOfSpace.rawValue)
                || ($0.domain == NSPOSIXErrorDomain && $0.code == Int(ENOSPC))
        }) else { return false }
        return errors.contains { error in
            if error.domain == NSURLErrorDomain {
                return [URLError.unknown, .backgroundSessionRequiresSharedContainer,
                        .backgroundSessionInUseByAnotherProcess, .backgroundSessionWasDisconnected,
                        .cannotCreateFile, .cannotOpenFile, .cannotCloseFile, .cannotWriteToFile,
                        .cannotRemoveFile, .cannotMoveFile, .noPermissionsToReadFile].map(\.rawValue).contains(error.code)
            }
            if error.domain == NSCocoaErrorDomain {
                return [CocoaError.xpcConnectionInterrupted, .xpcConnectionInvalid,
                        .fileReadNoPermission, .fileWriteNoPermission].map(\.rawValue).contains(error.code)
            }
            return error.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(error.code)
        }
    }

    // MARK: - Actionable transfer errors

    static func message(_ error: Error) -> String {
        let errors = errorChain(error)
        if errors.contains(where: {
            ($0.domain == NSCocoaErrorDomain && $0.code == CocoaError.fileWriteOutOfSpace.rawValue)
                || ($0.domain == NSPOSIXErrorDomain && $0.code == Int(ENOSPC))
        }) { return String(localized: "Not enough storage. Free some space, then tap Retry.") }
        if errors.contains(where: {
            ($0.domain == NSCocoaErrorDomain && [CocoaError.fileReadNoPermission.rawValue, CocoaError.fileWriteNoPermission.rawValue].contains($0.code))
                || ($0.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains($0.code))
        }) { return String(localized: "ryP0 couldn't save this download. Keep the app open and tap Retry.") }
        if let urlError = errors.first(where: { $0.domain == NSURLErrorDomain }) {
            switch URLError.Code(rawValue: urlError.code) {
            case .notConnectedToInternet: return String(localized: "No internet connection. Reconnect, then tap Retry.")
            case .timedOut: return String(localized: "The download timed out. Tap Retry to try again.")
            case .networkConnectionLost: return String(localized: "The connection was interrupted. Tap Retry to try again.")
            case .unknown, .backgroundSessionRequiresSharedContainer, .backgroundSessionInUseByAnotherProcess,
                 .backgroundSessionWasDisconnected:
                return String(localized: "The download service is unavailable. Keep ryP0 open and tap Retry.")
            default: break
            }
        }
        return error.localizedDescription
    }
}

// MARK: - HTTP response errors

enum DownloadResponseError: LocalizedError {
    case invalidResponse, httpStatus(Int)
    var errorDescription: String? {
        switch self {
        case .invalidResponse: return String(localized: "The source didn't return a valid HTTPS download.")
        case .httpStatus(401), .httpStatus(403): return String(localized: "The source denied access to this download.")
        case .httpStatus(404), .httpStatus(410): return String(localized: "This download is no longer available. Refresh the source and try again.")
        case .httpStatus(429): return String(localized: "The source is receiving too many requests. Try again later.")
        case .httpStatus(let status): return String(localized: "The source couldn't provide the download (HTTP \(status)). Try again later.")
        }
    }
}
