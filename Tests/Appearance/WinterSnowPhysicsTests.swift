import XCTest
import CoreGraphics
@testable import ryP0

final class WinterSnowPhysicsTests: XCTestCase {
    private let size = CGSize(width: 393, height: 852)

    private func card(_ id: String = "card", y: CGFloat = 200) -> WinterSnowSurface {
        WinterSnowSurface(id: id, bounds: CGRect(x: 40, y: y, width: 300, height: 100),
                          clip: CGRect(x: 0, y: 0, width: 393, height: 852),
                          cornerRadius: 22, maximumDepth: 10)
    }

    func testFallingFlakeStopsAtTheFirstCardAndDepositsAtItsLandingPoint() throws {
        var simulation = WinterSnowSimulation()
        simulation.insert(WinterFallingSnow(center: CGPoint(x: 180, y: 180), radius: 3,
                                            velocity: CGPoint(x: 0, y: 80)))
        XCTAssertTrue(simulation.piles.isEmpty, "Cards must start bare.")
        for _ in 0..<6 { simulation.step(delta: 0.05, size: size, surfaces: [card(), card("lower", y: 400)]) }
        XCTAssertEqual(simulation.landingCount, 1)
        XCTAssertEqual(simulation.particles.first?.restingOn, "card")
        XCTAssertLessThanOrEqual(try XCTUnwrap(simulation.particles.first?.center.y), 200)
        let pile = try XCTUnwrap(simulation.piles["card"])
        XCTAssertEqual(pile.landings, 1)
        XCTAssertGreaterThan(pile.height(at: 140.0 / 300), 0)
        XCTAssertLessThan(pile.height(at: 0.95), 0.001, "A landing must add snow locally, not across the whole card.")
        XCTAssertNil(simulation.piles["lower"])
    }

    func testSnowCannotAccumulateWhenFlakesMissOrTimeIsPaused() {
        var simulation = WinterSnowSimulation()
        simulation.insert(WinterFallingSnow(center: CGPoint(x: 12, y: 180), radius: 3,
                                            velocity: CGPoint(x: 0, y: 80)))
        for _ in 0..<12 { simulation.step(delta: 0.05, size: size, surfaces: [card()]) }
        XCTAssertEqual(simulation.landingCount, 0)
        XCTAssertTrue(simulation.piles.isEmpty)
        let point = simulation.particles[0].center
        for _ in 0..<100 { simulation.step(delta: 0, size: size, surfaces: [card()]) }
        XCTAssertEqual(simulation.particles[0].center, point)
        XCTAssertTrue(simulation.piles.isEmpty)
    }

    func testSettledSnowFollowsItsCardWhenItScrolls() throws {
        var simulation = WinterSnowSimulation()
        simulation.insert(WinterFallingSnow(center: CGPoint(x: 180, y: 195), radius: 3,
                                            velocity: CGPoint(x: 0, y: 80)))
        for _ in 0..<3 { simulation.step(delta: 0.025, size: size, surfaces: [card()]) }
        let before = try XCTUnwrap(simulation.particles.first?.center.y)
        let profile = try XCTUnwrap(simulation.piles["card"]?.heights)
        simulation.step(delta: 0.025, size: size, surfaces: [card(y: 140)])
        XCTAssertEqual(try XCTUnwrap(simulation.particles.first?.center.y), before - 60, accuracy: 0.001)
        XCTAssertEqual(simulation.piles["card"]?.heights, profile)
        XCTAssertEqual(simulation.landingCount, 1)
    }

    func testMovingACardAcrossAFlakeDoesNotCreateSnow() {
        var simulation = WinterSnowSimulation()
        simulation.insert(WinterFallingSnow(center: CGPoint(x: 180, y: 190), radius: 3, velocity: .zero))
        simulation.step(delta: 0.025, size: size, surfaces: [card()])
        simulation.step(delta: 0.025, size: size, surfaces: [card(y: 180)])
        XCTAssertEqual(simulation.landingCount, 0)
        XCTAssertTrue(simulation.piles.isEmpty)
    }

    func testSnowDepthStaysBoundedAfterManyActualLandings() throws {
        var simulation = WinterSnowSimulation()
        for _ in 0..<120 {
            simulation.insert(WinterFallingSnow(center: CGPoint(x: 180, y: 170), radius: 4,
                                                velocity: CGPoint(x: 0, y: 80)))
            for _ in 0..<10 { simulation.step(delta: 0.05, size: size, surfaces: [card()]) }
        }
        XCTAssertGreaterThan(simulation.landingCount, 50)
        let pile = try XCTUnwrap(simulation.piles["card"])
        XCTAssertTrue(pile.heights.allSatisfy { $0 <= 10 && $0.isFinite })
    }

    func testFreshSnowAlwaysStartsAboveTheScreen() {
        var simulation = WinterSnowSimulation()
        simulation.reset(size: size, surfaces: [card()])
        XCTAssertEqual(simulation.particles.count, 36)
        XCTAssertTrue(simulation.particles.allSatisfy { $0.center.y < 0 && $0.velocity.y <= 45 })
        XCTAssertTrue(simulation.piles.isEmpty)
    }

    func testVisibleCardsGetSnowAtTheSameRateWithAndWithoutCategoriesAboveThem() {
        let cards = (0..<4).map { card("catalog.\($0)", y: CGFloat(322 + 120 * $0)) }
        let categories = (0..<4).map { index in
            WinterSnowSurface(id: "category.\(index)", bounds: CGRect(x: 40 + 76 * index, y: 238, width: 70, height: 36),
                              clip: CGRect(origin: .zero, size: size), cornerRadius: 18, maximumDepth: 3)
        }
        for surfaces in [cards, categories + cards] {
            var simulation = WinterSnowSimulation()
            simulation.reset(size: size, surfaces: surfaces)
            for _ in 0..<360 { simulation.step(delta: 1.0 / 30, size: size, surfaces: surfaces) }
            let landings = cards.map { simulation.piles[$0.id]?.landings ?? 0 }
            let fewest = landings.min() ?? 0
            XCTAssertGreaterThan(fewest, 6, "Every card should collect snow: \(landings)")
            XCTAssertLessThanOrEqual((landings.max() ?? 0) - fewest, 1, "The first card should match the others: \(landings)")
        }
    }

    func testReleasedSnowCanFallFromOneCatalogCardToTheNext() {
        let cards = (0..<3).map { card("catalog.\($0)", y: CGFloat(200 + 120 * $0)) }
        var simulation = WinterSnowSimulation()
        simulation.insert(WinterFallingSnow(center: CGPoint(x: 180, y: 195), radius: 3,
                                            velocity: CGPoint(x: 0, y: 80), kind: .catalog))
        for _ in 0..<4 { simulation.step(delta: 0.025, size: size, surfaces: cards) }
        for (source, next) in zip(cards, cards.dropFirst()) {
            simulation.dropCardSnow(from: source)
            XCTAssertNil(simulation.piles[source.id])
            var receivingIDs: Set<String> = []
            for _ in 0..<60 {
                simulation.step(delta: 0.025, size: size, surfaces: cards)
                receivingIDs.formUnion(simulation.particles.filter { $0.kind == .cardDrop }.compactMap(\.restingOn))
            }
            XCTAssertEqual(receivingIDs, [next.id])
            XCTAssertGreaterThan(simulation.piles[next.id]?.heights.max() ?? 0, 0)
        }
    }

    private func twoSnowyCards() -> (WinterSnowSimulation, WinterSnowSurface, WinterSnowSurface) {
        let a = WinterSnowSurface(id: "a", bounds: CGRect(x: 20, y: 200, width: 140, height: 100),
            clip: CGRect(origin: .zero, size: size), cornerRadius: 20, maximumDepth: 8)
        let b = WinterSnowSurface(id: "b", bounds: CGRect(x: 200, y: 200, width: 140, height: 100),
            clip: CGRect(origin: .zero, size: size), cornerRadius: 20, maximumDepth: 8)
        var simulation = WinterSnowSimulation()
        for x: CGFloat in [70, 90, 110, 250, 270, 290] {
            simulation.insert(WinterFallingSnow(center: CGPoint(x: x, y: 180), radius: 3,
                velocity: CGPoint(x: 0, y: 80)))
        }
        for _ in 0..<7 { simulation.step(delta: 0.05, size: size, surfaces: [a, b]) }
        return (simulation, a, b)
    }

    func testLongPressReleasesOnlyThePressedCardsSnow() throws {
        var (simulation, a, _) = twoSnowyCards()
        let other = try XCTUnwrap(simulation.piles["b"]?.heights)
        simulation.shed(a)
        XCTAssertTrue(try XCTUnwrap(simulation.piles["a"]?.heights).allSatisfy { $0 == 0 })
        XCTAssertEqual(simulation.piles["b"]?.heights, other)
        XCTAssertTrue(simulation.particles.contains { $0.kind == .shed && $0.ignoredSurfaceID == "a" })
    }

    func testCategoryFlickDirectionAndStrengthAffectTheReleasedSnow() throws {
        let (original, a, _) = twoSnowyCards()
        var left = original, right = original, gentle = original
        left.shed(a, velocity: -1200, fraction: 0.5)
        right.shed(a, velocity: 1200, fraction: 0.5)
        gentle.shed(a, velocity: 180, fraction: 0.08)
        XCTAssertTrue(left.particles.filter { $0.kind == .shed }.allSatisfy { $0.velocity.x < 0 })
        XCTAssertTrue(right.particles.filter { $0.kind == .shed }.allSatisfy { $0.velocity.x > 0 })
        let strongSnow = try XCTUnwrap(left.piles["a"]?.heights.reduce(0, +))
        let gentleSnow = try XCTUnwrap(gentle.piles["a"]?.heights.reduce(0, +))
        XCTAssertLessThan(strongSnow, gentleSnow)
    }

    func testCategoryFrostTapersBeforeBothSidesOfTheCapsule() {
        var pile = WinterSnowPile()
        for sample in 0...24 {
            pile.deposit(at: CGFloat(sample) / 24, radius: 5, width: 120, limit: 3)
        }
        for height: CGFloat in [32, 56] {
            let bounds = CGRect(x: 16, y: 200, width: 120, height: height)
            let surface = WinterSnowSurface(id: "category.test", bounds: bounds, clip: CGRect(origin: .zero, size: size),
                                            cornerRadius: height / 2, maximumDepth: 3, isCategory: true)
            let path = WinterSnowArtwork.frostPath(surface: surface, pile: pile)
            XCTAssertTrue(path.contains(CGPoint(x: bounds.midX, y: bounds.minY - 2)))
            XCTAssertGreaterThan(path.boundingBoxOfPath.minX, bounds.minX + 4)
            XCTAssertLessThan(path.boundingBoxOfPath.maxX, bounds.maxX - 4)
        }
    }

    func testRefreshDropsEveryPileIncludingOffscreenCards() {
        var (simulation, a, _) = twoSnowyCards()
        XCTAssertEqual(simulation.piles.count, 2)
        simulation.shedAll(surfaces: [a])
        XCTAssertTrue(simulation.piles.isEmpty)
        XCTAssertTrue(simulation.particles.contains { $0.kind == .shed && $0.ignoresAllSurfaces })
        XCTAssertLessThanOrEqual(simulation.particles.count, 96)
    }
}
