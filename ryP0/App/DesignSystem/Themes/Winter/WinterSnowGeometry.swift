import Foundation
import CoreGraphics

// MARK: - Winter Snow Particle

struct WinterSnowParticle: Equatable, Sendable {
    let center: CGPoint
    let radius: CGFloat
    let opacity: Double
    let rotation: Double
    let hasBranches: Bool
}

// MARK: - Winter Snow Geometry

enum WinterSnowLayer: CaseIterable {
    case background, foreground
}

/// Three depths fall at different speeds. All resets happen outside the window;
/// integer frequencies make the entire snowfall loop every 2π without a seam.
enum WinterSnowGeometry {
    static func frame(size: CGSize, phase: Double, layer: WinterSnowLayer = .background) -> [WinterSnowParticle] {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              size.width <= 32_768, size.height <= 32_768 else { return [] }
        let period = Double.pi * 2
        let time = phase.isFinite ? phase.truncatingRemainder(dividingBy: period) : 0
        let scale = min(1.5, max(0.8, size.width / 393))
        let margin: CGFloat = 32
        let width = size.width + margin * 2

        let count = layer == .foreground ? 20 : 56
        return (0..<count).map { particleIndex in
            let index = layer == .foreground ? particleIndex + 56 : particleIndex
            let depth = layer == .foreground ? 2 : index / 28
            let seed = Double((index * 73 + 19) % 173) / 173
            let variation = Double((index * 47 + 11) % 101) / 101
            let start = Double((index * 31 + 7) % 137) / 137
            let progress = start + time / period * Double(depth + 1)
            let fall = progress - floor(progress)
            let wind = sin(time * 2 + seed * period) * (8 + variation * 16) * scale
            let driftingX = size.width * seed + wind + fall * (18 + variation * 24) * scale
            let wrappedX = (driftingX + margin).truncatingRemainder(dividingBy: width)
            // Nearby flakes are larger and grow slightly as they approach the
            // lower edge. Keep them sparse and translucent over text/buttons.
            let radius = layer == .foreground
                ? (3.4 + variation * 3.0) * (0.85 + fall * 0.30) * scale
                : (0.65 + CGFloat(depth) * 0.65 + variation * 0.8) * scale
            return WinterSnowParticle(
                center: CGPoint(x: (wrappedX < 0 ? wrappedX + width : wrappedX) - margin,
                                y: -margin + fall * (size.height + margin * 2)),
                radius: radius,
                opacity: layer == .foreground ? 0.22 + variation * 0.16 : 0.20 + Double(depth) * 0.17 + variation * 0.13,
                rotation: time + seed * period,
                hasBranches: layer == .foreground && index.isMultiple(of: 4)
            )
        }
    }
}
