import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Request Toolbar Theme Tests

final class RequestToolbarThemeTests: XCTestCase {

    // MARK: - Test cases

    @MainActor func testMyRequestsToolbarRemainsVisibleAndAccessibleAcrossEveryAppearance() async throws {
        guard RequestUserSession.shared.credential == nil else {
            throw XCTSkip("Use a signed-out simulator; this preview must not refresh a real account.")
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        func requestButton(in view: UIView) -> NSObject? {
            if view.accessibilityIdentifier == "request.myRequests" { return view }
            if let bar = view as? UINavigationBar,
               let item = bar.topItem?.rightBarButtonItems?.first(where: { $0.accessibilityIdentifier == "request.myRequests" }) {
                return item
            }
            let count = view.accessibilityElementCount()
            if count > 0, count < 500 {
                for index in 0..<count {
                    if let element = view.accessibilityElement(at: index) as? UIAccessibilityElement,
                       element.accessibilityIdentifier == "request.myRequests" { return element }
                }
            }
            return view.subviews.lazy.compactMap { requestButton(in: $0) }.first
        }
        for appearance in AppAppearance.allCases {
            let suite = "ryp0-request-toolbar-\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
            let data = Data(#"{"name":"Preview","identifier":"preview","apps":[]}"#.utf8)
            let catalog = CatalogStore(client: CatalogFixtureLoader(cached: nil, fresh: data), defaults: defaults)
            await catalog.refreshAndWait()
            let host = UIHostingController(rootView: RequestAppScreen()
                .environmentObject(catalog).testAdminEnvironment()
                .environment(\.appVisualTheme, appearance.visualTheme)
                .preferredColorScheme(appearance.colorScheme)
                .defaultAppStorage(defaults).tint(appearance.visualTheme.accent(.blue).color))
            let window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(350))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let label = String(describing: appearance)
            let attachment = XCTAttachment(image: image)
            attachment.name = "My Requests toolbar - \(label)"; attachment.lifetime = .keepAlways
            add(attachment)
            let crop = CGRect(x: 0, y: 0, width: image.size.width * image.scale,
                              height: min(image.size.height, window.safeAreaInsets.top + 112) * image.scale)
            let topbar = UIImage(cgImage: try XCTUnwrap(image.cgImage?.cropping(to: crop)), scale: image.scale, orientation: .up)
            try XCTUnwrap(topbar.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-request-tray-\(label).png"))
            guard let button = requestButton(in: host.view) else {
                XCTFail("Missing My Requests accessibility control in \(appearance)")
                continue
            }
            XCTAssertEqual(button.accessibilityLabel, "My Requests")
            XCTAssertEqual(button.accessibilityHint, "View your submitted app requests and administrator replies")
            let frame: CGRect
            if let view = button as? UIView {
                frame = view.convert(view.bounds, to: window)
            } else {
                frame = window.convert(button.accessibilityFrame, from: scene.screen.coordinateSpace)
            }
            XCTAssertGreaterThanOrEqual(frame.width, 32)
            XCTAssertGreaterThanOrEqual(frame.height, 32)
            XCTAssertGreaterThan(frame.midX, window.bounds.midX)
            XCTAssertLessThan(frame.maxY, window.safeAreaInsets.top + 150)
            XCTAssertTrue(window.bounds.contains(frame), "The tray must remain fully visible in \(appearance)")
            XCTAssertNotNil(window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil))
        }
    }
}
