import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - App Details

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor func testAboutAndReleaseControlsBalancedSpacingPreview() async throws {
        let json = Data(#"{"name":"Minecraft Java Launcher","bundleIdentifier":"example.launcher","developerName":"Chinese Team","localizedDescription":"Minecraft Java Launcher by Chinese Team","iconURL":"","versions":[{"version":"1.2.0","date":"2026-10-10","downloadURL":"https://example.com/release.ipa","size":100,"releaseChannel":"release"},{"version":"1.3.0-preview","date":"2026-10-09","downloadURL":"https://example.com/preview.ipa","size":100,"releaseChannel":"pre-release"}]}"#.utf8)
        let app = try JSONDecoder().decode(RepositoryApp.self, from: json)
        for scheme: ColorScheme in [.light, .dark] {
            let host = UIHostingController(rootView: NavigationStack { AppDetailsScreen(app: app, descriptionClient: nil) }
                .environmentObject(CatalogStore()).testAdminEnvironment()
                .environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, .large).tint(AppAccent.teal.color))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 1000)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "About, channel filters and versions spacing - \(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-details-spacing-\(scheme).png"))
        }
    }
}
