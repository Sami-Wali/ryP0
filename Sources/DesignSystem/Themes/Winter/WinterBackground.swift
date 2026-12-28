import SwiftUI
import UIKit

// MARK: - Winter Background

/// A still moonlit landscape with small, distant layers of wind-blown snow.
struct WinterBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTabIsActive) private var tabActive
    private let phase: Double?

    init(phase: Double? = nil) { self.phase = phase }

    var body: some View {
        let stillPhase = phase ?? (reduceMotion ? 0 : nil)
        AnimatedThemeCanvas(phase: 0, background: WinterPalette.midnight) { context, size, _ in
            Self.drawLandscape(in: context, size: size)
            if let stillPhase {
                WinterSnowArtwork.draw(in: context, size: size, phase: stillPhase, layer: .background)
            }
        }
        .overlay {
            if stillPhase == nil {
                WinterDistantSnow(active: scenePhase == .active && tabActive)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private static func drawLandscape(in context: GraphicsContext, size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        let bounds = Path(CGRect(origin: .zero, size: size))
        context.fill(bounds, with: .linearGradient(
            Gradient(colors: [WinterPalette.midnight, WinterPalette.horizon]),
            startPoint: .zero, endPoint: CGPoint(x: size.width * 0.3, y: size.height)
        ))
        let moon = CGPoint(x: size.width * 0.81, y: size.height * 0.16)
        let moonRadius = min(size.width, size.height) * 0.045
        context.fill(bounds, with: .radialGradient(
            Gradient(colors: [WinterPalette.ice.opacity(0.17), .clear]),
            center: moon, startRadius: moonRadius * 0.5, endRadius: moonRadius * 7
        ))
        context.fill(Path(ellipseIn: CGRect(x: moon.x - moonRadius, y: moon.y - moonRadius,
                                           width: moonRadius * 2, height: moonRadius * 2)),
                     with: .linearGradient(Gradient(colors: [WinterPalette.snow.opacity(0.92), WinterPalette.ice.opacity(0.65)]),
                                           startPoint: CGPoint(x: moon.x, y: moon.y - moonRadius),
                                           endPoint: CGPoint(x: moon.x, y: moon.y + moonRadius)))

        drawSnowdrifts(in: context, size: size)
    }

    // MARK: - Snowdrifts and Pines

    private static func drawSnowdrifts(in context: GraphicsContext, size: CGSize) {
        for layer in 0..<3 {
            let baseline = size.height * (0.77 + CGFloat(layer) * 0.085)
            var drift = Path()
            drift.move(to: CGPoint(x: 0, y: baseline))
            drift.addCurve(to: CGPoint(x: size.width, y: baseline + size.height * 0.035),
                           control1: CGPoint(x: size.width * 0.34, y: baseline - size.height * 0.08),
                           control2: CGPoint(x: size.width * 0.66, y: baseline + size.height * 0.07))
            drift.addLine(to: CGPoint(x: size.width, y: size.height))
            drift.addLine(to: CGPoint(x: 0, y: size.height))
            drift.closeSubpath()
            context.fill(drift, with: .color(WinterPalette.ice.opacity(0.035 + Double(layer) * 0.018)))
        }
        let unit = min(size.width, size.height)
        let trees: [(CGFloat, CGFloat, CGFloat)] = [
            (0.02, 0.87, 0.25), (0.10, 0.88, 0.18), (0.19, 0.89, 0.12),
            (0.79, 0.92, 0.13), (0.89, 0.94, 0.21), (1.01, 0.96, 0.32)
        ]
        for (x, y, height) in trees {
            drawPine(in: context, base: CGPoint(x: size.width * x, y: size.height * y),
                     height: unit * height)
        }
    }

    private static func drawPine(in context: GraphicsContext, base: CGPoint, height: CGFloat) {
        for tier in 0..<5 {
            let top = CGPoint(x: base.x, y: base.y - height + CGFloat(tier) * height * 0.145)
            let halfWidth = height * (0.12 + CGFloat(tier) * 0.045)
            let bottom = top.y + height * 0.36
            var branch = Path()
            branch.move(to: top)
            branch.addLine(to: CGPoint(x: base.x + halfWidth, y: bottom))
            branch.addQuadCurve(to: CGPoint(x: base.x - halfWidth, y: bottom),
                                control: CGPoint(x: base.x, y: bottom - height * 0.06))
            branch.closeSubpath()
            context.fill(branch, with: .color(WinterPalette.midnight.opacity(0.75)))
            var cap = Path()
            cap.move(to: top)
            cap.addLine(to: CGPoint(x: base.x + halfWidth * 0.64, y: top.y + height * 0.25))
            cap.addQuadCurve(to: CGPoint(x: base.x - halfWidth * 0.64, y: top.y + height * 0.25),
                             control: CGPoint(x: base.x, y: top.y + height * 0.19))
            cap.closeSubpath()
            context.fill(cap, with: .color(WinterPalette.ice.opacity(0.18)))
        }
    }
}

// MARK: - Composited Distant Snow

private struct WinterDistantSnow: UIViewRepresentable {
    let active: Bool

    func makeUIView(context: Context) -> WinterDistantSnowView { WinterDistantSnowView() }
    func updateUIView(_ view: WinterDistantSnowView, context: Context) { view.setActive(active) }
}

/// The render server interpolates the same flake trajectories while UIKit
/// lays out the next page. The landscape itself only redraws on resize.
private final class WinterDistantSnowView: UIView {
    private let snow = CALayer()
    private var active = false
    private var snowSize = CGSize.zero
    private var drifts: [CAAnimationGroup] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        snow.name = "winter.distant"
        snow.anchorPoint = .zero
        snow.speed = 0
        layer.addSublayer(snow)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setActive(_ active: Bool) {
        self.active = active
        updateClock()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateClock()
        setNeedsLayout()
    }

    private func updateClock() {
        let running = active && window != nil
        guard running != (snow.speed != 0) else { return }
        let now = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if running {
            snow.beginTime = layer.convertTime(now, from: nil) - snow.timeOffset
            snow.timeOffset = 0
            snow.speed = 1
            // UIKit can discard the render server's animations when the scene
            // backgrounds. Reattach them at the resumed clock's phase.
            for (sprite, drift) in zip(snow.sublayers ?? [], drifts) {
                sprite.add(drift, forKey: "winter.drift")
            }
        } else {
            let pausedAt = snow.convertTime(now, from: nil)
            snow.speed = 0
            snow.timeOffset = pausedAt
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let window else { return }
        let size = window.bounds.size
        let origin = convert(bounds, to: window).origin
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        snow.position = CGPoint(x: window.bounds.minX - origin.x, y: window.bounds.minY - origin.y)
        guard snowSize != size else { return }
        snowSize = size
        snow.bounds = CGRect(origin: .zero, size: size)
        installFlakes(size: size)
    }

    private func installFlakes(size: CGSize) {
        let samples = 128
        let period = Double.pi * 2
        let duration = period / 0.115
        let frames = (0...samples).map { WinterSnowGeometry.frame(size: size, phase: period * Double($0) / Double(samples)) }
        let color = UIColor(WinterPalette.snow).cgColor
        drifts.removeAll(keepingCapacity: true)
        snow.sublayers = frames[0].enumerated().map { index, flake in
            let centers = frames.map { $0[index].center }
            var opacity = Array(repeating: flake.opacity, count: centers.count)
            for (step, (previous, next)) in zip(centers, centers.dropFirst()).enumerated() {
                // Hide the interpolation across the offscreen wrap.
                if abs(previous.x - next.x) > size.width / 2 || abs(previous.y - next.y) > size.height / 2 {
                    opacity[step] = 0
                    opacity[step + 1] = 0
                }
            }
            let position = CAKeyframeAnimation(keyPath: "position")
            position.values = centers.map { NSValue(cgPoint: $0) }
            position.duration = duration
            let visibility = CAKeyframeAnimation(keyPath: "opacity")
            visibility.values = opacity
            visibility.duration = duration
            let drift = CAAnimationGroup()
            drift.animations = [position, visibility]
            drift.duration = duration
            drift.beginTime = -duration
            drift.repeatCount = .infinity
            drifts.append(drift)

            let sprite = CALayer()
            sprite.bounds.size = CGSize(width: flake.radius * 2, height: flake.radius * 2)
            sprite.cornerRadius = flake.radius
            sprite.position = flake.center
            sprite.opacity = Float(flake.opacity)
            sprite.backgroundColor = color
            sprite.add(drift, forKey: "winter.drift")
            return sprite
        }
    }
}
