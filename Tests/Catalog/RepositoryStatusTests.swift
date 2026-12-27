import SwiftUI
import UIKit
import XCTest
@testable import ryP0

final class RepositoryStatusTests: XCTestCase {


    @MainActor
    func testNavigationTitleShowsRepositoryStatusOnlyInAdmin() async throws {
        let json = try JSONSerialization.data(withJSONObject: [
            "name": "ryP0", "identifier": "test-source", "categories": ["Tools"],
            "apps": (0..<20).map { index in [
                "name": "App \(index)", "bundleIdentifier": "com.example.app\(index)",
                "developerName": "Example", "category": "Tools",
                "iconURL": "https://example.com/icon\(index).png",
                "versions": [["version": "1.0", "date": "2026-10-10",
                    "downloadURL": "https://example.com/app\(index).ipa", "size": 100]]
            ] }
        ], options: [.sortedKeys])

        let loader = CatalogFixtureLoader(cached: nil, fresh: json)
        let started = expectation(description: "Fetch started")
        await loader.pauseNextFetch { started.fulfill() }

        let defaults = UserDefaults(suiteName: "ryp0-dot-tests-\(UUID())")!
        let catalog = CatalogStore(client: loader, defaults: defaults)
        let host = UIHostingController(
            rootView: AppsScreen(liveContainer: LiveContainerSession(homePath: nil))
                .environmentObject(catalog)
                .testAdminEnvironment()
                .environment(\.appVisualTheme, .aurora)
                .preferredColorScheme(.dark)
        )
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        await catalog.bootstrap()
        await fulfillment(of: [started], timeout: 2)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        window.layoutIfNeeded()

        func findView(id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            for sub in view.subviews {
                if let found = findView(id: id, in: sub) { return found }
            }
            return nil
        }

        let dotID = "apps.repositoryStatusDot"
        XCTAssertNil(findView(id: dotID, in: window))
        XCTAssertNil(findView(id: "\(dotID).inline", in: window))

        await loader.resume()
        try await Task.sleep(for: .milliseconds(500))
        window.layoutIfNeeded()
        XCTAssertTrue(catalog.hasVisibleCatalog)

        XCTAssertNil(findView(id: dotID, in: window))
        XCTAssertNil(findView(id: "\(dotID).inline", in: window))
    }

}
