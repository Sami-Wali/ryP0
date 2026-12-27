import Foundation
import SwiftUI
import UIKit

// MARK: - PS3 Ribbon

/// One projected sheet, sampled along its length. All four lines have the same
/// bounded number of points, so the renderer does not build a particle system
/// or allocate a separate view for each part of the ribbon.
struct PS3Ribbon: Equatable, Sendable {

    // MARK: - Properties

    let upper: [CGPoint]
    let lower: [CGPoint]
    let crease: [CGPoint]
    let highlight: [CGPoint]
    let opacity: Double
}

// MARK: - PS3 Ribbon Frame

struct PS3RibbonFrame: Equatable, Sendable {

    // MARK: - Properties

    let ribbons: [PS3Ribbon]
}

// MARK: - PS3 Ribbon Geometry

/// Pure geometry for a slowly turning, diagonally suspended piece of silk.
/// `phase` is in radians and loops seamlessly every 2π. There are no random
/// values, screen-size assumptions, assets, timers, or drawing side effects.
enum PS3RibbonGeometry {
    static let ribbonCount = 3
    static let sampleCount = 81

    static func frame(size: CGSize, phase: Double) -> PS3RibbonFrame {
        let width = Double(size.width)
        let height = Double(size.height)
        guard width.isFinite, height.isFinite, width > 0, height > 0,
              width <= 32_768, height <= 32_768 else {
            return PS3RibbonFrame(ribbons: [])
        }

        let angle = phase.isFinite ? phase.remainder(dividingBy: .pi * 2) : 0
        let shortestSide = min(width, height)
        let longestSide = max(width, height)
        let widths = [0.30, 0.23, 0.18]
        let offsets = [0.035, -0.065, 0.095]
        let opacities = [0.73, 0.78, 0.62]

        let ribbons = (0..<ribbonCount).map { index in
            let layer = Double(index)
            let turn = angle + layer * 1.41
            var upper: [CGPoint] = []
            var lower: [CGPoint] = []
            var crease: [CGPoint] = []
            var highlight: [CGPoint] = []
            upper.reserveCapacity(sampleCount)
            lower.reserveCapacity(sampleCount)
            crease.reserveCapacity(sampleCount)
            highlight.reserveCapacity(sampleCount)

            for sample in 0..<sampleCount {
                let t = Double(sample) / Double(sampleCount - 1)
                let first = t * .pi * 2 + turn
                let second = t * .pi * 4 - turn
                let x = width * (-0.24 + t * 1.48 + sin(first) * 0.022)
                let y = height * (0.12 + t * 0.76 + offsets[index]
                    + sin(first) * 0.080 + sin(second + layer * 0.4) * 0.034)

                // Project the sheet's width along the normal of its flowing
                // spine. The varying projection pinches, then opens into a
                // broad fold; it is deliberately not a pair of sine strokes.
                let tangentX = (width / longestSide) * (1.48 + cos(first) * .pi * 2 * 0.022)
                let tangentY = (height / longestSide) * (0.76 + cos(first) * .pi * 2 * 0.080
                    + cos(second + layer * 0.4) * .pi * 4 * 0.034)
                let tangentLength = hypot(tangentX, tangentY)
                let normalX = -tangentY / tangentLength
                let normalY = tangentX / tangentLength
                let twist = t * .pi * 2 - turn
                let projection = 0.16 + pow(abs(sin(twist)), 1.35) * 0.84
                let halfWidth = shortestSide * widths[index] * projection
                let upperDistance = halfWidth * (0.78 + 0.22 * cos(first))
                let lowerDistance = -halfWidth * (0.82 + 0.18 * sin(second))
                let fold = 0.39 + 0.26 * sin(twist + 0.6)
                let creaseDistance = upperDistance
                    + (lowerDistance - upperDistance) * fold
                let highlightDistance = upperDistance
                    + (creaseDistance - upperDistance) * 0.16

                func point(_ distance: Double) -> CGPoint {
                    CGPoint(x: x + normalX * distance, y: y + normalY * distance)
                }

                upper.append(point(upperDistance))
                lower.append(point(lowerDistance))
                crease.append(point(creaseDistance))
                highlight.append(point(highlightDistance))
            }
            return PS3Ribbon(upper: upper, lower: lower, crease: crease,
                             highlight: highlight, opacity: opacities[index])
        }
        return PS3RibbonFrame(ribbons: ribbons)
    }
}
