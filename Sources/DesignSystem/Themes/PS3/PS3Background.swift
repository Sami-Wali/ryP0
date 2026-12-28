import SwiftUI

// MARK: - PS3 Background

/// Original native vector artwork inspired by the console's soft silk folds.
struct PS3Background: View {
    @AppStorage("ryp0.native.accent") private var rawAccent = AppAccent.blue.rawValue
    private let phase: Double?

    init(phase: Double? = nil) { self.phase = phase }

    var body: some View {
        let palette = PS3Palette(accent: AppAccent(rawValue: rawAccent) ?? .blue)
        AnimatedThemeCanvas(phase: phase, background: palette.void) { context, size, phase in
            Self.draw(in: context, size: size, phase: phase, palette: palette)
        }
    }

    // MARK: - Artwork

    private static func draw(in context: GraphicsContext, size: CGSize,
                             phase: Double, palette: PS3Palette) {
        let bounds = CGRect(origin: .zero, size: size)
        context.fill(Path(bounds), with: .color(palette.void))
        guard size.width > 0, size.height > 0 else { return }

        // One faint pool of light behind the sheets, not a starfield or a
        // full-screen blur effect. The black corners preserve the XMB mood.
        context.fill(Path(bounds), with: .radialGradient(
            Gradient(colors: [palette.deep.opacity(0.70), .clear]),
            center: CGPoint(x: size.width * 0.67, y: size.height * 0.52),
            startRadius: 0,
            endRadius: max(size.width, size.height) * 0.60
        ))

        let frame = PS3RibbonGeometry.frame(size: size, phase: phase)
        let glowRadius = min(size.width, size.height) * 0.038
        context.drawLayer { glow in
            // Only one blur pass for all three broad silhouettes. Individual
            // points and thin edge strokes never create their own blur pass.
            glow.addFilter(.blur(radius: glowRadius))
            for ribbon in frame.ribbons {
                glow.fill(sheet(between: ribbon.upper, and: ribbon.lower),
                          with: .color(palette.ribbon.opacity(0.18)))
            }
        }

        for (index, ribbon) in frame.ribbons.enumerated() {
            var sheetContext = context
            sheetContext.opacity = ribbon.opacity
            let center = ribbon.upper.count / 2
            let lightStart = ribbon.upper[center]
            let lightEnd = ribbon.lower[center]
            let body = sheet(between: ribbon.upper, and: ribbon.lower)

            sheetContext.fill(body, with: .linearGradient(
                Gradient(stops: [
                    .init(color: palette.shade, location: 0),
                    .init(color: palette.ribbon.opacity(0.88), location: 0.23),
                    .init(color: palette.highlight.opacity(0.86), location: 0.43),
                    .init(color: palette.shade, location: 0.57),
                    .init(color: palette.deep.opacity(0.50), location: 0.86),
                    .init(color: palette.ribbon.opacity(0.12), location: 1)
                ]),
                startPoint: lightStart, endPoint: lightEnd
            ))

            // Two translucent faces give each broad sheet a turning seam and
            // a dark reverse side instead of a flat uniformly coloured band.
            sheetContext.fill(sheet(between: ribbon.upper, and: ribbon.crease),
                              with: .linearGradient(
                                Gradient(colors: [palette.deep.opacity(0.65),
                                                  palette.highlight.opacity(0.12),
                                                  palette.ribbon.opacity(0.32)]),
                                startPoint: ribbon.upper[0],
                                endPoint: ribbon.upper[ribbon.upper.count - 1]
                              ))
            sheetContext.fill(sheet(between: ribbon.crease, and: ribbon.lower),
                              with: .linearGradient(
                                Gradient(colors: [.black.opacity(0.38), .clear,
                                                  palette.ribbon.opacity(0.14)]),
                                startPoint: lightStart, endPoint: lightEnd
                              ))

            sheetContext.stroke(line(ribbon.upper),
                                with: .color(palette.highlight.opacity(index == 1 ? 0.62 : 0.36)),
                                lineWidth: 0.75)
            sheetContext.stroke(line(ribbon.crease),
                                with: .color(palette.highlight.opacity(0.42)), lineWidth: 0.65)
            sheetContext.stroke(line(ribbon.highlight),
                                with: .color(palette.highlight.opacity(0.14)), lineWidth: 2.4)
            sheetContext.stroke(line(ribbon.lower),
                                with: .color(palette.ribbon.opacity(0.26)), lineWidth: 0.6)
        }
    }

    private static func sheet(between first: [CGPoint], and second: [CGPoint]) -> Path {
        guard let start = first.first else { return Path() }
        var path = Path()
        path.move(to: start)
        appendSmooth(first, to: &path)
        if let end = second.last { path.addLine(to: end) }
        appendSmooth(Array(second.reversed()), to: &path)
        path.closeSubpath()
        return path
    }

    private static func line(_ points: [CGPoint]) -> Path {
        guard let start = points.first else { return Path() }
        var path = Path()
        path.move(to: start)
        appendSmooth(points, to: &path)
        return path
    }

    /// Interpolating cubic segments keep the large folds smooth on iPads too,
    /// without increasing the sample budget with the display's pixel count.
    private static func appendSmooth(_ points: [CGPoint], to path: inout Path) {
        guard points.count > 1 else { return }
        for index in 0..<(points.count - 1) {
            let p0 = points[max(0, index - 1)]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = points[min(points.count - 1, index + 2)]
            path.addCurve(
                to: p2,
                control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6,
                                  y: p1.y + (p2.y - p0.y) / 6),
                control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6,
                                  y: p2.y - (p3.y - p1.y) / 6)
            )
        }
    }
}
