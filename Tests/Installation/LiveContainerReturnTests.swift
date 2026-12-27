import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Live Container Return Tests

final class LiveContainerReturnTests: XCTestCase {

    // MARK: - Test cases

    func testHostMetadataDistinguishesStrataFromTheSharedLiveContainerScheme() {
        let strata = LiveContainerSession(homePath: "/private/host", hostScheme: "livecontainer",
                                          hostDisplayName: "Strata")
        XCTAssertEqual(strata.hostInstaller, .strata)
        XCTAssertEqual(strata.containerName, "Strata")
        XCTAssertEqual(strata.returnButtonTitle, String(localized: "Return to Strata"))
        XCTAssertEqual(strata.returnURL?.absoluteString, "livecontainer://livecontainer-launch?bundle-name=ui")
        let live = LiveContainerSession(homePath: "/private/host", hostScheme: "livecontainer2",
                                       hostDisplayName: "LiveContainer")
        XCTAssertEqual(live.hostInstaller, .liveContainer)
        XCTAssertEqual(live.returnURL?.scheme, "livecontainer2")
        let standalone = LiveContainerSession(homePath: nil, hostScheme: "livecontainer", hostDisplayName: "Strata")
        XCTAssertNil(standalone.hostInstaller)
        XCTAssertNil(standalone.returnURL)
    }

    func testRyC0NotificationTestUsesTheRuntimeBundleAfterTheHostSchemeChanges() {
        let host = URL(fileURLWithPath: "/private/host/LiveContainer.app", isDirectory: true)
        let extensionBundle = host.appendingPathComponent("PlugIns/LiveProcess.appex", isDirectory: true)

        let hosted = LiveContainerSession(homePath: "/private/host", hostScheme: "ryc0", runtimeBundleURL: extensionBundle)
        XCTAssertEqual(hosted.ryC0NotificationTestURL?.absoluteString, "ryc0://ryp0-notification-test")

        let classic = LiveContainerSession(homePath: "/private/host", hostScheme: "ryc0", runtimeBundleURL: host)
        XCTAssertNil(classic.ryC0NotificationTestURL)
        let standalone = LiveContainerSession(homePath: nil, hostScheme: "ryc0", runtimeBundleURL: extensionBundle)
        XCTAssertNil(standalone.ryC0NotificationTestURL)
        let otherHost = LiveContainerSession(homePath: "/private/host", hostScheme: "livecontainer", runtimeBundleURL: extensionBundle)
        XCTAssertNil(otherHost.ryC0NotificationTestURL)
    }

    @MainActor func testKaguraReturnUsesItsHomeSignalAndNeverALiveContainerURL() async throws {
        for scheme in ["sbhost", "liveprocess", "kagura"] {
            let kagura = LiveContainerSession(homePath: "/private/host", hostScheme: scheme,
                                             hostBundleIdentifier: "jp.amania.kagura.LiveProcess")
            XCTAssertEqual(kagura.hostInstaller, .kagura)
            XCTAssertEqual(kagura.returnButtonTitle, String(localized: "Return to Kagura"))
            XCTAssertNil(kagura.returnURL)
            var notifications: [String] = []
            try await kagura.returnToContainer(open: { _ in XCTFail("Kagura has its own home signal"); return false },
                postKaguraHome: { notifications.append($0); return 0 })
            XCTAssertEqual(notifications, ["jp.amania.kagura.guest.returnHome"])
        }
        let kagura = LiveContainerSession(homePath: "/private/host", hostScheme: "sbhost")
        do {
            try await kagura.returnToContainer(postKaguraHome: { _ in 1 })
            XCTFail("Report a rejected home signal")
        } catch LiveContainerReturnError.couldNotOpen {} catch { XCTFail("Unexpected error: \(error)") }
    }

    func testKaguraRuntimeIdentityWinsOverGenericExtensionMetadata() {
        for scheme in [nil, "liveprocess", "unrecognized-guest-scheme"] {
            let session = LiveContainerSession(homePath: "/private/host", hostScheme: scheme,
                hostBundleIdentifier: "com.apple.extension", isKaguraGuest: true)
            XCTAssertEqual(session.hostInstaller, .kagura)
            XCTAssertEqual(InstalledAppContainer.current(in: session), .kagura)
            XCTAssertNil(session.returnURL)
        }
    }

    @MainActor func testAppsToolbarUsesAvailableNativeServerAndFavoriteSymbols() throws {
        for name in ["server.rack", "heart", "heart.fill"] {
            let image = try XCTUnwrap(UIImage(systemName: name))
            XCTAssertGreaterThan(image.size.width, 0)
            XCTAssertGreaterThan(image.size.height, 0)
        }
    }

    func testOnlyAValidGuestEnvironmentShowsTheReturnControl() {
        for marker: String? in [nil, "", "relative/path", "livecontainer://", " "] {
            let session = LiveContainerSession(homePath: marker)
            XCTAssertFalse(session.isHosted)
            XCTAssertNil(session.returnURL)
        }
        let hosted = LiveContainerSession(homePath: "/private/var/mobile/Containers/Data/Application/host")
        XCTAssertTrue(hosted.isHosted)
        let url = hosted.returnURL
        XCTAssertEqual(url?.scheme, "livecontainer")
        XCTAssertEqual(url?.host, "livecontainer-launch")
        XCTAssertEqual(URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems,
                       [URLQueryItem(name: "bundle-name", value: "ui")])
    }

    @MainActor func testReturnOpensTheLiveContainerUIWithoutAnInstallOrDownloadLink() async throws {
        let hosted = LiveContainerSession(homePath: "/private/var/mobile/host")
        var opened: [URL] = []
        try await hosted.returnToContainer { url in opened.append(url); return true }
        XCTAssertEqual(opened.map(\.absoluteString), ["livecontainer://livecontainer-launch?bundle-name=ui"])
    }

    @MainActor func testStandaloneReturnNeverOpensAnotherAppAndRejectedOpenReportsAnError() async {
        var opened = false
        do {
            try await LiveContainerSession(homePath: nil).returnToContainer { _ in opened = true; return true }
            XCTFail("A standalone app must not offer or invoke the guest-only action")
        } catch LiveContainerReturnError.notHosted {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertFalse(opened)
        do {
            try await LiveContainerSession(homePath: "/private/var/mobile/host").returnToContainer { _ in false }
            XCTFail("Do not silently claim a rejected URL opened")
        } catch LiveContainerReturnError.couldNotOpen {} catch { XCTFail("Unexpected error: \(error)") }
    }

    @MainActor func testAppsToolbarGuestAndStandalonePreviews() async throws {
        for hosted in [false, true] {
            let session = LiveContainerSession(homePath: hosted ? "/private/var/mobile/host" : nil)
            let host = UIHostingController(rootView: AppsScreen(liveContainer: session)
                .environmentObject(CatalogStore()).testAdminEnvironment()
                .environment(\.colorScheme, .dark).tint(AppAccent.teal.color))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(300))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = hosted ? "Apps toolbar inside LiveContainer" : "Apps toolbar standalone"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-livecontainer-return-\(hosted).png"))
        }
    }

    @MainActor func testCompatibilityLayoutAndHostToolbarPreviews() async throws {
        for installer in LocalIPAInstaller.allCases {
            XCTAssertNotNil(MenuIcons.icon(for: installer), "Every compatibility entry needs its bundled icon")
        }
        for (name, width, size, rtl) in [
            ("compact", 320.0, DynamicTypeSize.large, false),
            ("arabic-large", 393.0, DynamicTypeSize.accessibility2, true)
        ] {
            let content = NavigationStack {
                Form { InstallerCompatibilitySection(tint: .blue) }
                    .navigationTitle("Settings")
            }
            .environment(\.dynamicTypeSize, size)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: rtl ? "ar" : "en"))
            let host = UIHostingController(rootView: content)
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 852)
            let window = UIWindow(frame: host.view.frame)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(300))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Compatibility \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-compatibility-\(name).png"))
        }
    }
}

// MARK: - Live Container Host Scheme Probe

final class LiveContainerHostSchemeProbe: NSObject {

    // MARK: - Fixtures and helpers

    @objc class func lcAppUrlScheme() -> NSString { "livecontainer2" }
}

// MARK: - Invalid Live Container Host Scheme Probe

final class InvalidLiveContainerHostSchemeProbe: NSObject {
    @objc class func lcAppUrlScheme() -> Int { 2 }
}

// MARK: - Empty Live Container Host Scheme Probe

final class EmptyLiveContainerHostSchemeProbe: NSObject {
    @objc class func lcAppUrlScheme() -> NSString? { nil }
}
