import Foundation

// MARK: - Installation errors

enum InstallerError: LocalizedError {
    case invalidDownload
    case savedFileUnavailable
    case trollStoreUnsupported
    case trollStoreUnavailable
    case appUnavailable(String)
    case liveContainerBusy
    case liveContainerInstanceUnknown
    case zContainerBusy
    case sharedContainerScheme(String)
    case nyxianRuntimeUnavailable
    case nyxianRejected
    case nyxianConnectionDenied
    case nyxianBusy
    case nyxianTimedOut

    var errorDescription: String? {
        switch self {
        case .invalidDownload:
            return String(localized: "This version does not have a valid HTTPS IPA or TIPA download link.")
        case .savedFileUnavailable:
            return String(localized: "The saved IPA or TIPA is missing or unavailable. Retry the download before sharing it.")
        case .trollStoreUnsupported:
            return TrollStoreCompatibility.requirement
        case .trollStoreUnavailable:
            return String(localized: "Could not open the TrollStore install link. Install TrollStore 1.3 or later on a compatible device, or share the downloaded package with TrollStore manually.")
        case .appUnavailable(let name):
            return String(localized: "\(name) is not installed or cannot receive this install link.")
        case .liveContainerBusy:
            return String(localized: "LiveContainer 1 is busy running ryP0. To install directly into LiveContainer 1, run ryP0 in LiveContainer 2. Or choose Download IPA, then import the downloaded file into LiveContainer manually.")
        case .liveContainerInstanceUnknown:
            return String(localized: "Could not identify which LiveContainer is running ryP0. To avoid sending an install request to the same busy container, choose Download IPA and import the file manually, or retry with ryP0 running in LiveContainer 2.")
        case .zContainerBusy:
            return String(localized: "zContainer is busy running ryP0. Choose Download IPA, then return to zContainer and import the downloaded file manually. You can also run ryP0 outside zContainer to use its install link.")
        case .sharedContainerScheme(let name):
            return String(localized: "LiveContainer and Strata share the same install link. Choose Download IPA, then open \(name) and import the file there.")
        case .nyxianRuntimeUnavailable:
            return String(localized: "Open ryP0 inside Nyxian to use its installer.")
        case .nyxianRejected:
            return String(localized: "Nyxian did not accept this IPA. Save the downloaded file and import it from Nyxian's Applications screen, where Nyxian can sign it.")
        case .nyxianConnectionDenied:
            return String(localized: "Nyxian did not allow ryP0 to connect to its install service. You can save the downloaded IPA and import it in Nyxian without downloading it again.")
        case .nyxianBusy:
            return String(localized: "Another Nyxian installation is still running.")
        case .nyxianTimedOut:
            return String(localized: "Nyxian has not replied yet. The installation may still be running. Check its Applications screen before trying again.")
        }
    }
}
