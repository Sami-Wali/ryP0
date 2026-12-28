import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - LiveContainer shortcut installation

final class LiveContainerInstallGuardTests: XCTestCase {
    @MainActor func testEveryContainerAndStandaloneRunTheLiveContainerShortcut() async throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        let ipa = "https://example.com/My%20App.ipa?variant=release&token=a%2Bb%3Dc#download"
        let sessions: [LiveContainerSession] = [
            .init(homePath: nil),
            .init(homePath: "/private/host", hostScheme: "livecontainer"),
            .init(homePath: "/private/host", hostScheme: "livecontainer2"),
            .init(homePath: "/private/host", hostScheme: "livecontainer3"),
            .init(homePath: "/private/host", hostScheme: "liveprocess"),
            .init(homePath: "/private/host", hostScheme: "zcontainer"),
            .init(homePath: "/private/host", hostScheme: "ryc0"),
            .init(homePath: "/private/host", hostScheme: "livecontainer", hostDisplayName: "Strata"),
            .init(homePath: "/private/host", isKaguraGuest: true),
            .init(homePath: "/private/host"),
            .init(homePath: "/private/host", hostScheme: "custom-clone")
        ]
        for session in sessions {
            UIPasteboard.general.string = "previous clipboard"
            var opened: [URL] = []
            try await InstallerClient.open(ipa, in: .liveContainer, session: session, sharedLinkMatches: { _ in
                XCTFail("LiveContainer's shortcut must not depend on direct-link handler detection")
                return false
            }) { url in
                // The shared shortcut appends Clipboard directly to install?url=.
                let clipboard = UIPasteboard.general.string ?? ""
                let install = URLComponents(string: "livecontainer://install?url=\(clipboard)")
                XCTAssertEqual(install?.queryItems, [URLQueryItem(name: "url", value: ipa)])
                XCTAssertNil(install?.fragment)
                opened.append(url)
                return true
            }
            XCTAssertEqual(opened.count, 1)
            let link = try XCTUnwrap(opened.first)
            XCTAssertEqual(link.scheme, "shortcuts")
            XCTAssertEqual(link.host, "run-shortcut")
            XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems, [
                URLQueryItem(name: "name", value: "LiveContainerInstaller"),
                URLQueryItem(name: "input", value: "text"),
                URLQueryItem(name: "text", value: ipa)
            ])
        }
    }

    @MainActor func testRejectedShortcutOpenReportsShortcutsUnavailable() async {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        do {
            try await InstallerClient.openLiveContainer("https://example.com/app.ipa") { _ in false }
            XCTFail("A rejected shortcut handoff must report failure")
        } catch InstallerError.appUnavailable(let name) { XCTAssertEqual(name, "Shortcuts") }
        catch { XCTFail("Unexpected error: \(error)") }
    }

    func testReadOnlyHostGetterIsOptionalAndChecksItsReturnSignature() {
        XCTAssertEqual(LiveContainerSession.readHostScheme(from: LiveContainerHostSchemeProbe.self), "livecontainer2")
        XCTAssertNil(LiveContainerSession.readHostScheme(from: NSObject.self))
        XCTAssertNil(LiveContainerSession.readHostScheme(from: InvalidLiveContainerHostSchemeProbe.self))
        XCTAssertNil(LiveContainerSession.readHostScheme(from: EmptyLiveContainerHostSchemeProbe.self))
    }

    func testReturnControlUsesTheActualHostAndRemainsGuestOnly() {
        for scheme in ["livecontainer", "livecontainer2", "livecontainer3", "liveprocess", "zcontainer"] {
            let guest = LiveContainerSession(homePath: "/private/var/mobile/host", hostScheme: scheme)
            XCTAssertEqual(guest.returnURL?.absoluteString, "\(scheme)://livecontainer-launch?bundle-name=ui")
            XCTAssertNil(LiveContainerSession(homePath: nil, hostScheme: scheme).returnURL)
        }
    }
}
