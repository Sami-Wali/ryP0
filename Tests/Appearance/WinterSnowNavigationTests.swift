import XCTest
import SwiftUI
import UIKit
@testable import ryP0

final class WinterSnowNavigationTests: XCTestCase {
    @MainActor func testCachedMenuPreviewReleasesNewSnowOnEveryPresentation() async throws {
        let scene = WinterSnowScene()
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = windowScene.windows.first(where: \.isKeyWindow)
        let root = UIViewController()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let pressedID = "catalog.menu-card", lowerID = "catalog.lower-card"
        for (id, y) in [(pressedID, 200.0), (lowerID, 350.0)] {
            let probe = WinterSnowCollectorView(frame: CGRect(x: 40, y: y, width: 300, height: 100))
            probe.surfaceID = id
            probe.scene = scene
            root.view.addSubview(probe)
            scene.register(probe)
        }
        try await Task.sleep(for: .milliseconds(100))
        let surfaces = scene.surfaces(in: window)
        let card = try XCTUnwrap(surfaces.first { $0.id == pressedID })
        let lower = try XCTUnwrap(surfaces.first { $0.id == lowerID })
        var opened = 0
        // Keep the same hosting controller and observer alive between opens,
        // just as UIKit keeps a menu's preview and action content cached.
        let preview = UIHostingController(rootView: AppContextMenuPreview(onPresent: {
                opened += 1
                scene.dropCardSnow(from: pressedID)
            }, content: { Text("App").frame(width: 300, height: 100) }))
        preview.modalPresentationStyle = .overFullScreen
        XCTAssertEqual(opened, 0, "Constructing a cached preview must not release snow.")
        for presentation in 1...3 {
            for surface in [card, lower] {
                scene.simulation.insert(WinterFallingSnow(center: CGPoint(x: surface.bounds.midX, y: surface.bounds.minY - 6),
                    radius: 3, velocity: CGPoint(x: 0, y: 80), kind: .catalog))
            }
            for _ in 0..<4 { scene.simulation.step(delta: 0.025, size: window.bounds.size, surfaces: surfaces) }
            let lowerMass = scene.simulation.piles[lowerID]?.heights.reduce(0, +) ?? 0
            XCTAssertGreaterThan(scene.simulation.piles[pressedID]?.heights.reduce(0, +) ?? 0, 0)
            await withCheckedContinuation { continuation in
                root.present(preview, animated: false) { continuation.resume() }
            }
            XCTAssertEqual(opened, presentation, "Each presentation must release snow exactly once, including repeat opens.")
            XCTAssertNil(scene.simulation.piles[pressedID])
            XCTAssertEqual(scene.simulation.piles[lowerID]?.heights.reduce(0, +), lowerMass,
                           "Snow should be added to the next card only after the flakes fall.")
            var fellBetweenCards = false, landedOnLowerCard = false
            for _ in 0..<64 {
                scene.simulation.step(delta: 0.025, size: window.bounds.size, surfaces: surfaces)
                for flake in scene.simulation.particles where flake.kind == .cardDrop {
                    fellBetweenCards = fellBetweenCards || (flake.center.y > card.bounds.maxY && flake.restingOn == nil)
                    landedOnLowerCard = landedOnLowerCard || flake.restingOn == lowerID
                }
            }
            XCTAssertTrue(fellBetweenCards)
            XCTAssertTrue(landedOnLowerCard)
            XCTAssertGreaterThan(scene.simulation.piles[lowerID]?.heights.reduce(0, +) ?? 0, lowerMass)
            await withCheckedContinuation { continuation in
                root.dismiss(animated: false) { continuation.resume() }
            }
            XCTAssertEqual(opened, presentation, "Dismissal must not trigger another release.")
        }
    }

    @MainActor func testNavigationKeepsSnowMovingAndRestoresReceiversOnReturn() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { throw XCTSkip("Live snow is paused by Reduce Motion.") }
        let scene = WinterSnowScene()
        let root = UIViewController(), detail = UIViewController()
        let navigation = UINavigationController(rootViewController: root)
        let backdrop = UIHostingController(rootView: WinterSnowOverlay()
            .environment(\.winterSnowScene, scene)
            .environment(\.scenePhase, .active))
        let container = UIViewController()
        for child in [backdrop as UIViewController, navigation] {
            container.addChild(child)
            child.view.frame = container.view.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.view.addSubview(child.view)
            child.didMove(toParent: container)
        }
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = windowScene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let probe = WinterSnowCollectorView(frame: CGRect(x: 40, y: 200, width: 300, height: 100))
        probe.surfaceID = "old-page"
        probe.scene = scene
        root.view.addSubview(probe)
        scene.register(probe)
        func waitUntil(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !condition(), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(16))
            }
        }
        try await waitUntil { scene.frameCount > 0 }
        XCTAssertGreaterThan(scene.frameCount, 0)
        XCTAssertTrue(scene.surfaces(in: window).contains { $0.id == "old-page" })
        func airborneSnow(in layer: CALayer) -> CALayer? {
            if layer.name == "winter.air" { return layer }
            return layer.sublayers?.lazy.compactMap(airborneSnow(in:)).first
        }
        let snow = try XCTUnwrap(airborneSnow(in: backdrop.view.layer))
        XCTAssertFalse(snow.isHidden)
        for isPushing in [true, false] {
            let framesBeforeTransition = scene.frameCount
            if isPushing { navigation.pushViewController(detail, animated: true) }
            else { navigation.popViewController(animated: true) }
            XCTAssertNotNil(navigation.transitionCoordinator)
            XCTAssertTrue(scene.surfaces(in: window).isEmpty,
                          "Moving pages must not supply collision surfaces.")
            try await waitUntil { scene.frameCount > framesBeforeTransition || navigation.transitionCoordinator == nil }
            XCTAssertNotNil(navigation.transitionCoordinator)
            XCTAssertFalse(snow.isHidden, "Airborne snow must stay visible as the pages move.")
            XCTAssertGreaterThan(scene.frameCount, framesBeforeTransition)
            try await waitUntil { navigation.transitionCoordinator == nil }
            XCTAssertNil(navigation.transitionCoordinator)
            XCTAssertEqual(scene.surfaces(in: window).contains { $0.id == "old-page" }, !isPushing)
        }
    }
}
