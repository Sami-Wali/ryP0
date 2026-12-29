import XCTest
import Darwin
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - ZInstaller Tests

final class ZInstallerTests: XCTestCase {

    // MARK: - Test cases

    @MainActor func testStrataGuestUsesItsShortcutAndPreservesTheCompleteURL() async throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        let ipa = "https://example.com/My%20App.ipa?variant=release&token=a%2Bb%3Dc#download"
        let session = LiveContainerSession(homePath: "/private/host", hostScheme: "livecontainer",
                                           hostDisplayName: "Strata")
        var opened: [URL] = []
        try await InstallerClient.openStrata(ipa, session: session, sharedLinkMatches: { _ in
            XCTFail("The Strata guest must reach Shortcuts without checking the direct install link")
            return false
        }) { url in
            let clipboard = UIPasteboard.general.string ?? ""
            XCTAssertEqual(URLComponents(string: "livecontainer://install?url=\(clipboard)")?.queryItems,
                           [URLQueryItem(name: "url", value: ipa)])
            opened.append(url)
            return true
        }
        let link = try XCTUnwrap(opened.first)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(link.scheme, "shortcuts")
        XCTAssertEqual(link.host, "run-shortcut")
        XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems, [
            URLQueryItem(name: "name", value: "StrataInstaller"),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: ipa)
        ])
        do {
            try await InstallerClient.openStrata(ipa, session: session, open: { _ in false })
            XCTFail("A rejected handoff must report an error")
        } catch InstallerError.appUnavailable(let name) { XCTAssertEqual(name, "Shortcuts") }
        for invalid in ["http://example.com/app.ipa", "file:///tmp/app.ipa", "not a URL"] {
            do {
                try await InstallerClient.openStrata(invalid, session: session,
                    open: { _ in XCTFail("Invalid download must not open"); return true })
                XCTFail("Reject invalid downloads")
            } catch InstallerError.invalidDownload {} catch { XCTFail("Unexpected error: \(error)") }
        }
    }

    @MainActor func testStrataUsesItsInstallLinkFromStandaloneAndOtherSchemes() async throws {
        let ipa = "https://example.com/My%20App.ipa?variant=release&token=a%2Bb%3Dc#download"
        for session in [LiveContainerSession(homePath: nil),
                        LiveContainerSession(homePath: "/private/host", hostScheme: "zcontainer")] {
            var opened: [URL] = []
            try await InstallerClient.openStrata(ipa, session: session, sharedLinkMatches: { installer in
                XCTAssertEqual(installer, .strata)
                return true
            }) { link in
                opened.append(link)
                return true
            }
            let link = try XCTUnwrap(opened.first)
            XCTAssertEqual(opened.count, 1)
            XCTAssertEqual(link.scheme, "livecontainer")
            XCTAssertEqual(link.host, "install")
            XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "url", value: ipa)])
            do {
                try await InstallerClient.openStrata(ipa, session: session, sharedLinkMatches: { _ in false }) { _ in
                    XCTFail("An unverified direct link must not open")
                    return true
                }
                XCTFail("An unverified direct link must report an error")
            } catch InstallerError.sharedContainerScheme(let name) { XCTAssertEqual(name, "Strata") }
        }
    }

    @MainActor func testStrataDirectLinkDoesNotRouteBackToTheLiveContainerGuest() async {
        let ipa = "https://example.com/app.ipa"
        let open: (URL) async -> Bool = { _ in
            XCTFail("The shared scheme could open the wrong container")
            return true
        }
        let liveContainer = LiveContainerSession(homePath: "/private/host", hostScheme: "livecontainer")
        do {
            try await InstallerClient.openStrata(ipa, session: liveContainer, open: open)
            XCTFail("LC1 cannot distinguish Strata using this scheme")
        } catch InstallerError.sharedContainerScheme(let name) {
            XCTAssertEqual(name, "Strata")
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    @MainActor func testKaguraInstallLinkPreservesPackageURLWithNoExtraParameters() async throws {
        let ipa = "https://example.com/My%20App.ipa?variant=release&token=a%2Bb%3Dc#download"
        var opened: [URL] = []
        try await InstallerClient.openKagura(ipa) {
            opened.append($0)
            return true
        }
        XCTAssertEqual(opened.count, 1)
        let link = try XCTUnwrap(opened.first)
        XCTAssertEqual(link.scheme, "kagura")
        XCTAssertEqual(link.host, "install")
        let items = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items, [URLQueryItem(name: "url", value: ipa)])
    }

    @MainActor func testKaguraRejectsInvalidDownloadsBeforeOpeningInstaller() async {
        for url in ["http://example.com/app.ipa", "file:///tmp/app.ipa", "kagura://install", "not a URL"] {
            var opened = false
            do {
                try await InstallerClient.openKagura(url) { _ in opened = true; return true }
                XCTFail("An invalid package URL must be rejected")
            } catch InstallerError.invalidDownload {
                XCTAssertFalse(opened)
            } catch { XCTFail("Unexpected error: \(error)") }
        }
    }

    @MainActor func testKaguraReportsRejectedHandoff() async {
        do {
            try await InstallerClient.openKagura("https://example.com/app.ipa") { _ in false }
            XCTFail("A rejected handoff must be reported")
        } catch InstallerError.appUnavailable(let name) {
            XCTAssertEqual(name, "Kagura")
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    @MainActor func testInstallLinksPreserveTheEntireHTTPSDownloadURL() async throws {
        let previousClipboard = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previousClipboard }
        let ipa = "https://example.com/My%20App.ipa?variant=release&token=a%2Bb%3Dc#download"
        for isContainer in [true, false] {
            UIPasteboard.general.string = "previous clipboard"
            var opened: [URL] = []
            let capture: (URL) async -> Bool = {
                XCTAssertEqual(UIPasteboard.general.string, "previous clipboard")
                opened.append($0)
                return true
            }
            if isContainer {
                try await InstallerClient.openZContainer(ipa, session: .init(homePath: nil), open: capture)
            } else {
                try await InstallerClient.openZeus(ipa, open: capture)
            }
            XCTAssertEqual(opened.count, 1)
            let url = try XCTUnwrap(opened.first)
            XCTAssertEqual(url.scheme, isContainer ? "zcontainer" : "zeus")
            XCTAssertEqual(url.host, "install")
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "url", value: ipa)])
        }
    }

    @MainActor func testBothInstallersRejectInvalidDownloadsWithoutOpeningAnotherApp() async {
        for isContainer in [true, false] {
            for ipa in ["http://example.com/app.ipa", "file:///tmp/app.ipa", "not a URL", "https://user:password@example.com/app.ipa"] {
                var opened = false
                let capture: (URL) async -> Bool = { _ in opened = true; return true }
                do {
                    if isContainer {
                        try await InstallerClient.openZContainer(ipa, session: .init(homePath: nil), open: capture)
                    } else {
                        try await InstallerClient.openZeus(ipa, open: capture)
                    }
                    XCTFail("Only valid HTTPS IPA links can be handed off")
                } catch InstallerError.invalidDownload {} catch { XCTFail("Unexpected error: \(error)") }
                XCTAssertFalse(opened)
            }
        }
    }

    @MainActor func testRejectedInstallLinksReportTheCorrectDestination() async {
        for isContainer in [true, false] {
            do {
                if isContainer {
                    try await InstallerClient.openZContainer("https://example.com/app.ipa", session: .init(homePath: nil)) { _ in false }
                } else {
                    try await InstallerClient.openZeus("https://example.com/app.ipa") { _ in false }
                }
                XCTFail("A rejected handoff must be reported")
            } catch InstallerError.appUnavailable(let name) {
                XCTAssertEqual(name, isContainer ? "zContainer" : "Zeus")
            } catch { XCTFail("Unexpected error: \(error)") }
        }
    }

    @MainActor func testZContainerCopiesToClipboardAndOpensShortcut() async throws {
        let previousClipboard = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previousClipboard }
        for scheme in ["zcontainer", "ZContainer"] {
            var opened: [URL] = []
            try await InstallerClient.openZContainer("https://example.com/app.ipa",
                session: .init(homePath: "/private/var/mobile/host", hostScheme: scheme)) { url in
                opened.append(url)
                return true
            }
            let clipboard = try XCTUnwrap(UIPasteboard.general.string)
            XCTAssertEqual(URLComponents(string: "zcontainer://install?url=\(clipboard)")?.queryItems,
                           [URLQueryItem(name: "url", value: "https://example.com/app.ipa")])
            let link = try XCTUnwrap(opened.first)
            XCTAssertEqual(link.scheme, "shortcuts")
            XCTAssertEqual(link.host, "run-shortcut")
            let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first(where: { $0.name == "name" })?.value, "ZContainerInstaller")
        }
    }

    @MainActor func testLiveContainerGuestsCanHandOffToZContainer() async throws {
        for scheme in ["livecontainer", "livecontainer2", "livecontainer3", "liveprocess"] {
            var opened = false
            try await InstallerClient.openZContainer("https://example.com/app.ipa",
                session: .init(homePath: "/private/var/mobile/host", hostScheme: scheme)) { url in
                opened = url.scheme == "zcontainer"
                return true
            }
            XCTAssertTrue(opened)
        }
    }

    @MainActor func testRyC0GuestsHandOffToRyC0() async throws {
        let sessions: [LiveContainerSession] = [
            .init(homePath: "/private/host", hostScheme: "ryc0"),
            .init(homePath: "/private/host", hostScheme: "ryc0.liveprocess"),
            .init(homePath: "/private/host", hostBundleIdentifier: "com.ry0.ryC0.LiveProcess")
        ]
        for session in sessions {
            XCTAssertEqual(session.hostScheme, "ryc0")
            XCTAssertEqual(session.containerName, "ryC0")
            XCTAssertEqual(session.hostInstaller, .ryC0)
            XCTAssertEqual(session.returnURL?.absoluteString, "ryc0://livecontainer-launch?bundle-name=ui")
            var opened: [URL] = []
            let ipa = "https://example.com/app.ipa?variant=release&token=a%2Bb"
            try await InstallerClient.openRyC0(ipa) { link in
                opened.append(link)
                return true
            }
            XCTAssertEqual(opened.count, 1)
            let link = try XCTUnwrap(opened.first)
            XCTAssertEqual(link.scheme, "ryc0")
            XCTAssertEqual(link.host, "install")
            XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "url", value: ipa)])
        }
    }

    @MainActor func testRecognizedKaguraGuestCanHandOffWithoutAHostScheme() async throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        let session = LiveContainerSession(homePath: "/private/host", hostBundleIdentifier: "jp.amania.kagura.LiveProcess")
        XCTAssertNil(session.hostScheme)
        let ipa = "https://example.com/app.ipa"
        var schemes: [String] = []
        let open: (URL) async -> Bool = { link in
            schemes.append(link.scheme ?? "")
            return true
        }
        try await InstallerClient.openZContainer(ipa, session: session, open: open)
        try await InstallerClient.openLiveContainer(ipa, open: open)
        XCTAssertEqual(schemes, ["zcontainer", "shortcuts"])
    }

    @MainActor func testKaguraRuntimeMarkerRoutesZContainerToItsExternalInstaller() async throws {
        func kaguraSession() -> LiveContainerSession {
            let key = "KAGURA_SKIP_CERT_CHECK"
            let previous = getenv(key).map { String(cString: $0) }
            setenv(key, "1", 1)
            defer {
                if let previous { setenv(key, previous, 1) }
                else { unsetenv(key) }
            }
            return .current
        }

        let session = kaguraSession()
        XCTAssertTrue(session.isHosted)
        XCTAssertNil(session.hostScheme)
        XCTAssertEqual(session.hostInstaller, .kagura)

        let ipa = "https://example.com/My%20App.ipa?variant=release&token=a%2Bb%3Dc"
        var opened: [URL] = []
        try await InstallerClient.openZContainer(ipa, session: session) { link in
            opened.append(link)
            return true
        }
        XCTAssertEqual(opened.count, 1)
        let link = try XCTUnwrap(opened.first)
        XCTAssertEqual(link.scheme, "zcontainer")
        XCTAssertEqual(link.host, "install")
        XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
                       [URLQueryItem(name: "url", value: ipa)])
    }

    @MainActor func testUnknownGuestCanOpenZContainersDistinctInstallerScheme() async throws {
        for scheme: String? in [nil, "", "custom-clone"] {
            var links: [String] = []
            try await InstallerClient.openZContainer("https://example.com/app.ipa",
                session: .init(homePath: "/private/var/mobile/host", hostScheme: scheme)) { link in
                links.append(link.absoluteString)
                return true
            }
            XCTAssertEqual(links, ["zcontainer://install?url=https://example.com/app.ipa"])
        }
    }

    @MainActor func testSelectedInstallerDoesNotBecomeTheCurrentHost() {
        let key = InstallerAvailability.setupContainerPreferenceKey
        let previous = UserDefaults.standard.object(forKey: key)
        let previousHome = getenv("LC_HOME_PATH").map { String(cString: $0) }
        UserDefaults.standard.set("zContainer", forKey: key)
        setenv("LC_HOME_PATH", "/private/host", 1)
        defer {
            UserDefaults.standard.set(previous, forKey: key)
            if let previousHome { setenv("LC_HOME_PATH", previousHome, 1) }
            else { unsetenv("LC_HOME_PATH") }
        }
        let session = LiveContainerSession.current
        XCTAssertTrue(session.isHosted)
        XCTAssertNil(session.hostScheme)
        XCTAssertFalse(session.isZContainer)
    }

    @MainActor func testAllDirectInstallerRoutesPreserveTheSelectedPackageAndReportRejection() async throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        let ipa = "https://example.com/My%20App.ipa?token=a%2Bb%3Dc&variant=full+release#download"
        let destinations: [(LocalIPAInstaller, String)] = [
            (.ryC0, "ryc0"), (.strata, "livecontainer"),
            (.zContainer, "zcontainer"), (.kagura, "kagura"), (.altStore, "altstore-classic"),
            (.sideStore, "sidestore"), (.zeus, "zeus")
        ]
        for (installer, scheme) in destinations {
            UIPasteboard.general.string = "untouched"
            var links: [URL] = []
            try await InstallerClient.open(ipa, in: installer, session: .init(homePath: nil),
                                           sharedLinkMatches: { $0 == installer }) {
                links.append($0)
                return true
            }
            XCTAssertEqual(links.count, 1, installer.rawValue)
            let link = try XCTUnwrap(links.first)
            XCTAssertEqual(link.scheme, scheme)
            XCTAssertEqual(link.host, "install")
            XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "url", value: ipa)])
            XCTAssertEqual(UIPasteboard.general.string, "untouched")
            do {
                try await InstallerClient.open(ipa, in: installer, session: .init(homePath: nil),
                                               sharedLinkMatches: { _ in true }, open: { _ in false })
                XCTFail("Rejected \(installer.rawValue) links must report failure")
            } catch InstallerError.appUnavailable(let name) {
                XCTAssertEqual(name, installer.rawValue)
            }
        }
    }

    @MainActor func testFeatherReceivesTheUnmodifiedDownloadURLInItsInstallPath() async throws {
        for ipa in ["https://example.com/app.ipa",
                    "https://example.com/My%20App.ipa?token=a%2Bb%3Dc&variant=full+release#download"] {
            var links: [URL] = []
            try await InstallerClient.open(ipa, in: .feather) { links.append($0); return true }
            XCTAssertEqual(links.count, 1)
            let link = try XCTUnwrap(links.first)
            XCTAssertEqual(link.scheme, "feather")
            XCTAssertEqual(link.host, "install")
            // Mirrors Feather's own parser: the raw text after the first "/install/".
            let marker = try XCTUnwrap(link.absoluteString.range(of: "/install/"))
            XCTAssertEqual(String(link.absoluteString[marker.upperBound...]), ipa)
        }
    }

    @MainActor func testFeatherRejectsInvalidDownloadsAndReportsUnavailability() async {
        for ipa in ["http://example.com/app.ipa", "file:///tmp/app.ipa", "not a URL"] {
            do {
                try await InstallerClient.openFeather(ipa) { _ in XCTFail("Must not open"); return true }
                XCTFail("Only valid HTTPS links can be handed off")
            } catch InstallerError.invalidDownload {} catch { XCTFail("Unexpected error: \(error)") }
        }
        do {
            try await InstallerClient.openFeather("https://example.com/app.ipa") { _ in false }
            XCTFail("A rejected handoff must be reported")
        } catch InstallerError.appUnavailable(let name) {
            XCTAssertEqual(name, "Feather")
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    @MainActor func testAltStoreTriesTheLegacySchemeOnlyAfterTheClassicOpenIsRejected() async throws {
        var schemes: [String] = []
        try await InstallerClient.openAltStore("https://example.com/app.ipa") {
            schemes.append($0.scheme ?? "")
            return $0.scheme == "altstore"
        }
        XCTAssertEqual(schemes, ["altstore-classic", "altstore"])
    }

    @MainActor func testAllContainerShortcutsUsePublishedNamesAndPreserveClipboardURLs() async throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        let destinations: [(LocalIPAInstaller, String, String)] = [
            (.liveContainer, "livecontainer", "LiveContainerInstaller"),
            (.strata, "livecontainer", "StrataInstaller"),
            (.zContainer, "zcontainer", "ZContainerInstaller")
        ]
        for (installer, scheme, name) in destinations {
            for ipa in ["https://example.com/app.ipa", "https://example.com/My%20App.ipa?token=a%2Bb%3Dc&variant=full+release#download"] {
                let session = LiveContainerSession(homePath: "/private/host", hostScheme: scheme,
                                                   hostDisplayName: installer.rawValue)
                var links: [URL] = []
                try await InstallerClient.open(ipa, in: installer, session: session) {
                    let clipboard = UIPasteboard.general.string ?? ""
                    // Match the actual shared workflow: Get Clipboard → Open
                    // <scheme>://install?url=<clipboard>, without URL Encode.
                    let install = URLComponents(string: "\(scheme)://install?url=\(clipboard)")
                    XCTAssertEqual(install?.queryItems, [URLQueryItem(name: "url", value: ipa)])
                    XCTAssertNil(install?.fragment)
                    links.append($0)
                    return true
                }
                let link = try XCTUnwrap(links.first)
                XCTAssertEqual(links.count, 1)
                XCTAssertEqual(link.scheme, "shortcuts")
                XCTAssertEqual(link.host, "run-shortcut")
                XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems, [
                    URLQueryItem(name: "name", value: name), URLQueryItem(name: "input", value: "text"),
                    URLQueryItem(name: "text", value: ipa)
                ])
                XCTAssertEqual(OnboardingContainerOption(rawValue: installer.rawValue)?.shortcutName, name)
            }
        }
    }

    @MainActor func testEveryInstallerRejectsInvalidURLsBeforeOpeningOrChangingClipboard() async {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        UIPasteboard.general.string = "untouched"
        for installer in LocalIPAInstaller.allCases {
            for ipa in ["http://example.com/app.ipa", "file:///tmp/app.ipa", "https://user:password@example.com/app.ipa", "invalid"] {
                do {
                    try await InstallerClient.open(ipa, in: installer, session: .init(homePath: nil),
                                                   sharedLinkMatches: { _ in true }) { _ in
                        XCTFail("Invalid URLs must never open \(installer.rawValue)")
                        return true
                    }
                    XCTFail("Invalid URLs must fail")
                } catch InstallerError.invalidDownload {} catch { XCTFail("Unexpected error: \(error)") }
                XCTAssertEqual(UIPasteboard.general.string, "untouched")
            }
        }
    }

    @MainActor func testRejectedInstallerHandoffsReportErrorsWithoutAutomaticallyDownloading() async throws {
        let catalog = Data(#"{"name":"Test","identifier":"test","apps":[{"name":"Example","bundleIdentifier":"example.install","developerName":"Example","iconURL":"https://example.com/icon.png","versions":[{"version":"1.2","date":"2026-10-10","size":4,"downloadURL":"https://example.com/app.ipa?variant=release"}]}]}"#.utf8)
        let app = try XCTUnwrap(CatalogClient.decodeCatalog(catalog).apps.first)
        let version = try XCTUnwrap(app.versions.first)
        let downloadsBefore = DownloadStore.shared.records.map(\.id)
        for installer in LocalIPAInstaller.allCases {
            var acceptedCalls = 0
            try await InstallerClient.handoff(version, of: app, to: installer, openLink: { url, destination in
                XCTAssertEqual(url, version.downloadURL)
                XCTAssertEqual(destination, installer)
                acceptedCalls += 1
            })
            XCTAssertEqual(acceptedCalls, 1)
            for failure in [InstallerError.appUnavailable(installer.rawValue),
                            .liveContainerInstanceUnknown, .sharedContainerScheme(installer.rawValue)] {
                do {
                    try await InstallerClient.handoff(version, of: app, to: installer,
                                                      openLink: { _, _ in throw failure })
                    XCTFail("Installer failures must reach the existing alert")
                } catch let error as InstallerError {
                    XCTAssertEqual(error.localizedDescription, failure.localizedDescription)
                }
                XCTAssertEqual(DownloadStore.shared.records.map(\.id), downloadsBefore)
            }
        }
    }

    func testZContainerReturnUsesItsOwnSchemeAndRemainsGuestOnly() {
        let guest = LiveContainerSession(homePath: "/private/var/mobile/host", hostScheme: "zcontainer")
        XCTAssertEqual(guest.returnURL?.absoluteString, "zcontainer://livecontainer-launch?bundle-name=ui")
        XCTAssertNil(LiveContainerSession(homePath: nil, hostScheme: "zcontainer").returnURL)
    }

    func testBothBuildsDeclareTheNewInstallerSchemes() throws {
        let schemes = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String])
        XCTAssertTrue(schemes.contains("zcontainer"))
        XCTAssertTrue(schemes.contains("zeus"))
        XCTAssertTrue(schemes.contains("feather"))
    }
}
