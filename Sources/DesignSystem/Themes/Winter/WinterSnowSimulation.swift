import CoreGraphics
import Foundation

// MARK: - Snow Receivers

struct WinterSnowSurface: Equatable {
    let id: String
    let bounds: CGRect
    let clip: CGRect
    let cornerRadius: CGFloat
    let maximumDepth: CGFloat
    var isCategory = false

    var isCatalogCard: Bool { id.hasPrefix("catalog.") }

    func top(at x: CGFloat) -> CGFloat {
        let radius = min(max(0, cornerRadius), bounds.width / 2, bounds.height / 2)
        let edge = min(max(0, x - bounds.minX), max(0, bounds.maxX - x))
        guard edge < radius else { return bounds.minY }
        return bounds.minY + radius - sqrt(max(0, radius * radius - pow(radius - edge, 2)))
    }

    func snowCoverage(atTop top: CGFloat) -> CGFloat {
        guard isCategory else { return 1 }
        // Feather the cap as the capsule curves down into its sides.
        let t = min(1, max(0, (top - bounds.minY) / 3))
        return 1 - t * t * (3 - 2 * t)
    }
}

struct WinterSnowPile {
    private(set) var heights = [CGFloat](repeating: 0, count: 64)
    private(set) var landings = 0

    func height(at fraction: CGFloat) -> CGFloat {
        let position = min(1, max(0, fraction)) * CGFloat(heights.count - 1)
        let left = Int(position), right = min(left + 1, heights.count - 1)
        return heights[left] + (heights[right] - heights[left]) * (position - CGFloat(left))
    }

    mutating func deposit(at fraction: CGFloat, radius: CGFloat, width: CGFloat, limit: CGFloat) {
        guard width > 0 else { return }
        landings += 1
        let center = min(1, max(0, fraction)) * width
        let spread = max(3, radius * 1.4)
        for index in heights.indices {
            let distance = CGFloat(index) / CGFloat(heights.count - 1) * width - center
            let added = max(0.7, radius * 0.55) * exp(-distance * distance / (2 * spread * spread))
            heights[index] = min(limit, heights[index] + added)
        }
    }

    mutating func release(fraction: CGFloat) -> [CGFloat] {
        let old = heights
        let retained = 1 - min(1, max(0, fraction))
        heights = heights.map { $0 * retained }
        return old.enumerated().map { $0.element - heights[$0.offset] }
    }
}

struct WinterFallingSnow {
    enum Kind {
        case ambient, catalog, shed, cardDrop

        func canLand(on surface: WinterSnowSurface) -> Bool {
            switch self {
            case .ambient: !surface.isCatalogCard
            case .catalog, .cardDrop: surface.isCatalogCard
            case .shed: true
            }
        }
    }

    var center: CGPoint
    var radius: CGFloat
    var velocity: CGPoint
    var age: Double = 0
    var restingOn: String?
    var restingFraction: CGFloat = 0
    var restingTime: Double = 0
    var rotation: Double = 0
    var hasBranches = false
    var gravity: CGFloat = 0
    var kind: Kind = .ambient
    var ignoredSurfaceID: String?
    var ignoresAllSurfaces = false
}

// MARK: - Falling and Settling Snow

/// Deposits are made only when a falling particle crosses an exposed top edge.
/// Piles use component-local coordinates, so scrolling carries the snow with it.
struct WinterSnowSimulation {
    private(set) var particles: [WinterFallingSnow] = []
    private(set) var piles: [String: WinterSnowPile] = [:]
    private(set) var landingCount = 0
    private var randomState: UInt64 = 0x7143_2481
    private var previousSurfaces: [String: CGRect] = [:]
    private var spawnIndex = 0
    private var catalogSpawnIndex = 0
    private var timeToNextCatalogFlake = 0.0
    private let particleLimit = 96

    mutating func reset(size: CGSize, surfaces: [WinterSnowSurface]) {
        self = WinterSnowSimulation()
        guard valid(size) else { return }
        particles = (0..<36).map { _ in spawn(size: size, initial: true) }
        previousSurfaces = Dictionary(surfaces.map { ($0.id, $0.bounds) }, uniquingKeysWith: { _, next in next })
    }

    mutating func step(delta: Double, size: CGSize, surfaces: [WinterSnowSurface]) {
        guard valid(size), delta.isFinite, delta > 0 else { return }
        if particles.isEmpty { reset(size: size, surfaces: surfaces) }
        let dt = min(delta, 0.05)
        var expired: [Int] = []
        let receivers = exposed(surfaces)
        let byID = Dictionary(receivers.map { ($0.id, $0) }, uniquingKeysWith: { _, next in next })
        let moved = Set(receivers.compactMap { surface -> String? in
            guard let previous = previousSurfaces[surface.id] else { return nil }
            return abs(previous.minY - surface.bounds.minY) > 1 || abs(previous.minX - surface.bounds.minX) > 1
                ? surface.id : nil
        })
        previousSurfaces = Dictionary(surfaces.map { ($0.id, $0.bounds) }, uniquingKeysWith: { _, next in next })
        timeToNextCatalogFlake -= dt
        if timeToNextCatalogFlake <= 0 {
            spawnCatalogFlake(receivers: receivers, moved: moved)
        }

        for index in particles.indices {
            var particle = particles[index]
            particle.age += dt
            if let id = particle.restingOn {
                particle.restingTime -= dt
                if let surface = byID[id], particle.restingTime > 0 {
                    let x = surface.bounds.minX + particle.restingFraction * surface.bounds.width
                    let top = surface.top(at: x)
                    let depth = piles[id]?.height(at: particle.restingFraction) ?? 0
                    particle.center = CGPoint(x: x, y: top - depth * surface.snowCoverage(atTop: top))
                    particles[index] = particle
                } else {
                    if particle.kind != .ambient { expired.append(index) }
                    else { particles[index] = spawn(size: size) }
                }
                continue
            }

            let old = particle.center
            particle.velocity.y += particle.gravity * dt
            let next = CGPoint(x: old.x + particle.velocity.x * dt,
                               y: old.y + particle.velocity.y * dt)
            var hit: (WinterSnowSurface, CGFloat, CGFloat)?
            for surface in receivers where !moved.contains(surface.id) {
                guard !particle.ignoresAllSurfaces, surface.id != particle.ignoredSurfaceID else { continue }
                guard particle.kind.canLand(on: surface) else { continue }
                guard next.x >= max(surface.bounds.minX + 2, surface.clip.minX),
                      next.x <= min(surface.bounds.maxX - 2, surface.clip.maxX) else { continue }
                let fraction = (next.x - surface.bounds.minX) / surface.bounds.width
                let depth = piles[surface.id]?.height(at: fraction) ?? 0
                let top = surface.top(at: next.x)
                let coverage = surface.snowCoverage(atTop: top)
                let contact = top - depth * coverage - particle.radius * 0.65
                guard coverage > 0, old.y <= top, next.y >= contact,
                      contact >= surface.clip.minY, contact <= surface.clip.maxY else { continue }
                if hit == nil || contact < hit!.2 { hit = (surface, fraction, contact) }
            }
            if let (surface, fraction, contact) = hit {
                var pile = piles[surface.id] ?? WinterSnowPile()
                pile.deposit(at: fraction, radius: particle.radius, width: surface.bounds.width,
                             limit: surface.maximumDepth)
                piles[surface.id] = pile
                landingCount += 1
                particle.center = CGPoint(x: next.x, y: contact)
                particle.restingOn = surface.id
                particle.restingFraction = fraction
                particle.restingTime = 0.18
            } else if next.y > size.height + 24 || next.x < -32 || next.x > size.width + 32 {
                if particle.kind != .ambient { expired.append(index) }
                else { particle = spawn(size: size) }
            } else if particle.kind == .ambient && receivers.contains(where: { $0.bounds.insetBy(dx: 0, dy: 2).contains(next) }) {
                particle = spawn(size: size)
            } else {
                particle.center = next
                particle.rotation += dt * 0.35
            }
            particles[index] = particle
        }
        for index in expired.reversed() { particles.remove(at: index) }
        // Keep snow for recently scrolled-away cards without retaining an entire catalog.
        if piles.count > 256 {
            let visible = Set(surfaces.map(\.id))
            for key in piles.keys.sorted() where piles.count > 256 && !visible.contains(key) {
                piles.removeValue(forKey: key)
            }
        }
    }

    /// A deterministic entry point also makes actual collisions testable without a display link.
    mutating func insert(_ particle: WinterFallingSnow) { particles.append(particle) }

    mutating func dropCardSnow(from surface: WinterSnowSurface) {
        guard let pile = piles.removeValue(forKey: surface.id) else { return }
        let bins = pile.heights.indices.filter { pile.heights[$0] > 0.06 }
        let count = min(24, bins.count, particleLimit - particles.count)
        guard count > 0 else { return }
        for index in 0..<count {
            let bin = bins[index * bins.count / count]
            let fraction = CGFloat(bin) / CGFloat(pile.heights.count - 1)
            let x = surface.bounds.minX + fraction * surface.bounds.width
            // Start at the pile. The mask hides flakes behind the card face
            // until they come out below it, where the next card can catch them.
            let depth = pile.heights[bin]
            particles.append(WinterFallingSnow(
                center: CGPoint(x: x, y: surface.top(at: x) - depth),
                radius: min(3.2, 1.3 + depth * 0.45),
                velocity: CGPoint(x: (0.5 - fraction) * 14, y: 35 + random() * 65),
                age: 1, gravity: 135, kind: .cardDrop, ignoredSurfaceID: surface.id))
        }
    }

    mutating func shed(_ surface: WinterSnowSurface, velocity: CGFloat = 0, fraction: CGFloat = 1,
                       fallPastEverything: Bool = false) {
        guard var pile = piles[surface.id] else { return }
        let released = pile.release(fraction: fraction)
        piles[surface.id] = pile
        let fragments = released.indices.compactMap { bin -> (center: CGPoint, depth: CGFloat)? in
            guard released[bin] > 0.025 else { return nil }
            let along = CGFloat(bin) / CGFloat(released.count - 1)
            let x = surface.bounds.minX + along * surface.bounds.width
            let top = surface.top(at: x)
            let coverage = surface.snowCoverage(atTop: top)
            let depth = released[bin] * coverage
            guard depth > 0.025 else { return nil }
            let y = top - pile.height(at: along) * coverage - depth
            return (CGPoint(x: x, y: y), depth)
        }
        let count = min(18, fragments.count, particleLimit - particles.count)
        guard count > 0 else { return }
        for index in 0..<count {
            let (center, depth) = fragments[index * fragments.count / count]
            let outward: CGFloat = center.x < surface.bounds.midX ? -1 : 1
            var flake = WinterFallingSnow(
                center: center,
                radius: min(3.2, max(1.2, depth * 0.8)),
                velocity: CGPoint(x: min(300, max(-300, velocity * 0.35)) + outward * (25 + random() * 40),
                                  y: -16 - random() * 30), age: 1,
                rotation: Double(random()) * .pi * 2)
            flake.gravity = 180
            flake.kind = .shed
            flake.ignoredSurfaceID = surface.id
            flake.ignoresAllSurfaces = fallPastEverything
            particles.append(flake)
        }
    }

    mutating func shedAll(surfaces: [WinterSnowSurface]) {
        for surface in surfaces { shed(surface, fallPastEverything: true) }
        piles.removeAll()
    }

    private func valid(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
            && size.width <= 32_768 && size.height <= 32_768
    }

    private func exposed(_ surfaces: [WinterSnowSurface]) -> [WinterSnowSurface] {
        let valid = surfaces.filter {
            $0.maximumDepth > 0 && $0.bounds.width > 4 && $0.bounds.height > 4 && !$0.clip.isNull
                && $0.bounds.minY >= $0.clip.minY - 1 && $0.bounds.minY <= $0.clip.maxY
        }
        return valid.filter { surface in
            !valid.contains { other in
                other.id != surface.id && other.bounds != surface.bounds
                    && other.bounds.insetBy(dx: -0.5, dy: -0.5).contains(surface.bounds)
            }
        }
    }

    /// Give each visible card the same turn, even when the category strip
    /// catches most of the sky flakes above the first card.
    private mutating func spawnCatalogFlake(receivers: [WinterSnowSurface], moved: Set<String>) {
        timeToNextCatalogFlake = 0.25
        guard particles.count < particleLimit else { return }
        let cards = receivers.filter {
            $0.isCatalogCard && !moved.contains($0.id) && $0.bounds.minY >= $0.clip.minY + 8
        }.sorted { $0.bounds.minY < $1.bounds.minY }
        guard !cards.isEmpty else { return }
        let card = cards[catalogSpawnIndex % cards.count]
        catalogSpawnIndex += 1
        timeToNextCatalogFlake = max(0.16, 1 / Double(cards.count))

        let left = max(card.bounds.minX, card.clip.minX) + 14
        let right = min(card.bounds.maxX, card.clip.maxX) - 14
        guard right > left else { return }
        let x = left + random() * (right - left)
        particles.append(WinterFallingSnow(
            center: CGPoint(x: x, y: max(card.clip.minY, card.bounds.minY - 36)),
            radius: 1.8 + random() * 1.2,
            velocity: CGPoint(x: -4 + random() * 8, y: 34 + random() * 11),
            kind: .catalog))
    }

    private mutating func random() -> CGFloat {
        randomState = randomState &* 6_364_136_223_846_793_005 &+ 1
        return CGFloat(randomState >> 32) / CGFloat(UInt32.max)
    }

    private mutating func spawn(size: CGSize, initial: Bool = false) -> WinterFallingSnow {
        spawnIndex += 1
        let radius = 1.8 + random() * 1.5
        let center = CGPoint(x: random() * size.width, y: -12 - random() * (initial ? 160 : 40))
        return WinterFallingSnow(center: center, radius: radius,
                                 velocity: CGPoint(x: -7 + random() * 14, y: 30 + random() * 15),
                                 age: initial ? 1 : 0, rotation: Double(random()) * .pi * 2,
                                 hasBranches: spawnIndex.isMultiple(of: 5))
    }
}
