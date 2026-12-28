import SwiftUI

// MARK: - Winter Snow Artwork

enum WinterSnowArtwork {
    static func drawFlake(in context: CGContext, particle: WinterFallingSnow) {
        context.saveGState()
        let settling = particle.restingOn == nil ? 1 : min(1, particle.restingTime / 0.18)
        context.setAlpha(0.62 * min(1, particle.age / 0.25) * settling)
        if particle.hasBranches {
            context.translateBy(x: particle.center.x, y: particle.center.y)
            context.rotate(by: particle.rotation)
            context.scaleBy(x: particle.radius, y: particle.radius)
            context.setStrokeColor(CGColor(red: 0.90, green: 0.96, blue: 1, alpha: 1))
            context.setLineWidth(0.18)
            context.setLineCap(.round)
            context.addPath(snowflake.cgPath)
            context.strokePath()
        } else if let gradient = flakeGradient {
            context.drawRadialGradient(gradient, startCenter: particle.center, startRadius: 0,
                                       endCenter: particle.center, endRadius: particle.radius, options: [])
        }
        context.restoreGState()
    }

    static let frostFade: CGFloat = 6

    static func frostPath(surface: WinterSnowSurface, pile: WinterSnowPile) -> CGPath {
        var heights = pile.heights
        if surface.isCategory {
            for sample in heights.indices {
                let x = surface.bounds.minX + CGFloat(sample) / CGFloat(heights.count - 1) * surface.bounds.width
                heights[sample] *= surface.snowCoverage(atTop: surface.top(at: x))
            }
        }
        let result = CGMutablePath()
        let threshold: CGFloat = 0.06
        var start: Int?
        for index in 0...heights.count {
            let hasSnow = index < heights.count && heights[index] > threshold
            if hasSnow, start == nil { start = max(0, index - 1) }
            if !hasSnow, let first = start {
                let last = min(index, heights.count - 1)
                var top: [CGPoint] = [], bottom: [CGPoint] = []
                for sample in first...last {
                    let x = surface.bounds.minX + CGFloat(sample) / CGFloat(heights.count - 1) * surface.bounds.width
                    let baseline = surface.top(at: x)
                    let depth = max(0, heights[sample] - threshold)
                    top.append(CGPoint(x: x, y: baseline - depth))
                    bottom.append(CGPoint(x: x, y: baseline + min(frostFade, sqrt(depth) * 4)))
                }
                if let first = top.first {
                    result.move(to: first)
                    addSoftContour(top, to: result)
                    addSoftContour(Array(bottom.reversed()), to: result)
                    result.closeSubpath()
                }
                start = nil
            }
        }
        return result
    }

    private static func addSoftContour(_ points: [CGPoint], to path: CGMutablePath) {
        guard let first = points.first, let last = points.last else { return }
        path.addLine(to: first)
        for (point, next) in zip(points, points.dropFirst()) {
            path.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
        }
        path.addLine(to: last)
    }

    private static let flakeGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [CGColor(red: 0.95, green: 0.98, blue: 1, alpha: 1),
                 CGColor(red: 0.90, green: 0.96, blue: 1, alpha: 0.75),
                 CGColor(red: 0.90, green: 0.96, blue: 1, alpha: 0)] as CFArray, locations: [0, 0.55, 1])

    static func draw(in context: GraphicsContext, size: CGSize, phase: Double, layer: WinterSnowLayer) {
        for particle in WinterSnowGeometry.frame(size: size, phase: phase, layer: layer) {
            var snow = context
            snow.opacity = particle.opacity
            if particle.hasBranches {
                snow.translateBy(x: particle.center.x, y: particle.center.y)
                snow.rotate(by: .radians(particle.rotation))
                snow.scaleBy(x: particle.radius, y: particle.radius)
                snow.stroke(snowflake, with: .color(WinterPalette.snow),
                            style: StrokeStyle(lineWidth: 0.15, lineCap: .round))
            } else {
                let radius = particle.radius
                let shape = Path(ellipseIn: CGRect(x: particle.center.x - radius,
                                                  y: particle.center.y - radius,
                                                  width: radius * 2, height: radius * 2))
                if layer == .foreground {
                    // Soft edges make larger flakes feel close without placing
                    // opaque white dots over the app's text and icons.
                    snow.fill(shape, with: .radialGradient(
                        Gradient(stops: [.init(color: WinterPalette.snow, location: 0),
                                         .init(color: WinterPalette.snow.opacity(0.75), location: 0.55),
                                         .init(color: .clear, location: 1)]),
                        center: particle.center, startRadius: 0, endRadius: radius
                    ))
                } else {
                    snow.fill(shape, with: .color(WinterPalette.snow))
                }
            }
        }
    }

    private static let snowflake: Path = {
        var path = Path()
        for arm in 0..<6 {
            let angle = Double(arm) * .pi / 3
            func point(_ radius: Double, _ offset: Double = 0) -> CGPoint {
                CGPoint(x: cos(angle + offset) * radius, y: sin(angle + offset) * radius)
            }
            path.move(to: .zero)
            path.addLine(to: point(1.35))
            path.move(to: point(1.08, -0.22))
            path.addLine(to: point(0.75))
            path.addLine(to: point(1.08, 0.22))
        }
        return path
    }()
}
