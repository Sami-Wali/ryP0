import SwiftUI
import UIKit

// MARK: - Airborne Snow

struct WinterSnowOverlay: View {
    @Environment(\.winterSnowScene) private var sharedScene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTabIsActive) private var tabActive
    @StateObject private var localScene = WinterSnowScene()
    @State private var isVisible = false
    private let phase: Double?
    private let collectsSnow: Bool

    init(phase: Double? = nil, collectsSnow: Bool = true) {
        self.phase = phase
        self.collectsSnow = collectsSnow
    }

    var body: some View {
        Renderer(scene: sharedScene ?? localScene, phase: phase,
                 active: isVisible && !reduceMotion && scenePhase == .active && tabActive,
                 collectsSnow: collectsSnow)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
    }

    private struct Renderer: UIViewRepresentable {
        let scene: WinterSnowScene
        let phase: Double?
        let active: Bool
        let collectsSnow: Bool

        func makeUIView(context: Context) -> WinterSnowfallView { WinterSnowfallView() }
        func updateUIView(_ view: WinterSnowfallView, context: Context) {
            view.configure(scene: scene, phase: phase, active: active, collectsSnow: collectsSnow)
        }
        static func dismantleUIView(_ view: WinterSnowfallView, coordinator: ()) { view.stop() }
    }
}

// MARK: - Composited Snow Renderer

/// Draws airborne flakes with reusable sprites and steps the shared simulation.
/// Settled snow is drawn by each receiver so it moves with native scrolling.
private final class WinterSnowfallView: UIView, WinterSnowDisplay {
    private var snowScene: WinterSnowScene?
    private var phase: Double?
    private var active = false
    private var collectsSnow = true
    private var displayLink: CADisplayLink?
    private var target: DisplayTarget?
    private var previousTimestamp: CFTimeInterval?
    private var renderedPhase: Double?
    private var renderedSurfaces: [WinterSnowSurface] = []
    private var frameSurfaces: [WinterSnowSurface] = []
    private var frameClip = CGRect.zero
    private let airLayer = CALayer()
    private let airMask = CAShapeLayer()
    private var sprites: [CALayer] = []
    private var drawnSurfaces: [WinterSnowSurface] = []
    private var drawnOrigin = CGPoint.zero
    private var drawnClip = CGRect.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        airLayer.name = "winter.air"
        airMask.fillRule = .evenOdd
        airLayer.mask = airMask
        layer.addSublayer(airLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { displayLink?.invalidate() }

    func configure(scene: WinterSnowScene, phase: Double?, active: Bool, collectsSnow: Bool) {
        if snowScene !== scene {
            if snowScene?.display === self {
                snowScene?.hideSettledSnow()
                snowScene?.display = nil
            }
            renderedPhase = nil
            airMask.path = nil
            previousTimestamp = nil
        }
        snowScene = scene
        scene.display = self
        self.phase = phase
        self.active = active
        self.collectsSnow = collectsSnow
        invalidateSnowGeometry()
        updateDisplayLink()
    }

    func invalidateSnowGeometry() {
        // Live snow reads geometry on its own tick. Only fixed previews draw
        // during layout, including when new collectors appear.
        if phase != nil { setNeedsLayout() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplayLink()
        invalidateSnowGeometry()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let phase, let window, let scene = snowScene else { return }
        refreshGeometry(window: window, scene: scene)
        let resolved = phase.isFinite ? max(0, min(phase, 6.9)) : 0
        if renderedPhase != resolved || renderedSurfaces != frameSurfaces {
            scene.simulation.reset(size: window.bounds.size, surfaces: frameSurfaces)
            for _ in 0..<Int(resolved / 0.115 * 30) {
                scene.simulation.step(delta: 1.0 / 30, size: window.bounds.size, surfaces: frameSurfaces)
            }
            renderedPhase = resolved
            renderedSurfaces = frameSurfaces
        }
        renderLayers(window: window, scene: scene)
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        target = nil
        previousTimestamp = nil
        suspendSnow()
    }

    private func suspendSnow() {
        guard !airLayer.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        airLayer.isHidden = true
        CATransaction.commit()
    }

    private func updateDisplayLink() {
        guard active, phase == nil, window != nil else { stop(); return }
        guard displayLink == nil else { return }
        let target = DisplayTarget(view: self)
        let link = CADisplayLink(target: target, selector: #selector(DisplayTarget.frame(_:)))
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        self.target = target
        displayLink = link
    }

    private func refreshGeometry(window: UIWindow, scene: WinterSnowScene) {
        frameSurfaces = scene.surfaces(in: window, collectsSnow: collectsSnow)
        frameClip = scene.lastClip
    }

    fileprivate func advance(_ link: CADisplayLink) {
        guard let window, let scene = snowScene else { return }
        let started = CACurrentMediaTime()
        refreshGeometry(window: window, scene: scene)
        if let previousTimestamp {
            scene.respondToCategoryMotion(surfaces: frameSurfaces, timestamp: link.timestamp)
            scene.simulation.step(delta: link.timestamp - previousTimestamp, size: window.bounds.size, surfaces: frameSurfaces)
        } else if scene.simulation.particles.isEmpty {
            scene.simulation.reset(size: window.bounds.size, surfaces: frameSurfaces)
        }
        previousTimestamp = link.timestamp
        renderLayers(window: window, scene: scene)
        scene.recordFrameWork(CACurrentMediaTime() - started)
    }

    private func renderLayers(window: UIWindow, scene: WinterSnowScene) {
        guard !frameClip.isNull, !frameClip.isEmpty else { suspendSnow(); return }
        scene.renderSettledSnow(on: frameSurfaces)
        let origin = convert(CGPoint.zero, to: window)
        let transform = CGAffineTransform(translationX: -origin.x, y: -origin.y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        airLayer.isHidden = false
        airLayer.frame = bounds
        airMask.frame = bounds

        let geometryChanged = drawnSurfaces != frameSurfaces || drawnOrigin != origin
            || drawnClip != frameClip || airMask.path == nil
        if geometryChanged {
            let clip = frameClip.applying(transform)
            let open = CGMutablePath()
            open.addRect(clip)
            var unique: [WinterSnowSurface] = []
            for surface in frameSurfaces {
                guard !unique.contains(where: { $0.bounds == surface.bounds }),
                      !frameSurfaces.contains(where: { $0.id != surface.id && $0.bounds != surface.bounds &&
                          $0.bounds.contains(surface.bounds) }) else { continue }
                unique.append(surface)
                let radius = min(surface.cornerRadius, surface.bounds.width / 2, surface.bounds.height / 2)
                open.addRoundedRect(in: surface.bounds.applying(transform), cornerWidth: radius, cornerHeight: radius)
            }
            airMask.path = open
        }
        drawnSurfaces = frameSurfaces
        drawnOrigin = origin
        drawnClip = frameClip

        while sprites.count < scene.simulation.particles.count {
            let sprite = CALayer()
            sprite.contentsGravity = .resizeAspect
            airLayer.addSublayer(sprite)
            sprites.append(sprite)
        }
        for index in sprites.indices {
            let sprite = sprites[index]
            guard index < scene.simulation.particles.count else { sprite.isHidden = true; continue }
            let particle = scene.simulation.particles[index]
            sprite.isHidden = particle.restingOn != nil
            sprite.contents = particle.hasBranches ? Self.branchSprite : Self.roundSprite
            let diameter = particle.radius * 2.7
            sprite.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            sprite.position = CGPoint(x: particle.center.x - origin.x, y: particle.center.y - origin.y)
            sprite.opacity = Float(min(1, particle.age / 0.25))
            sprite.setAffineTransform(CGAffineTransform(rotationAngle: particle.rotation))
        }
    }

    private static func makeSprite(branches: Bool) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32), format: format).image { context in
            WinterSnowArtwork.drawFlake(in: context.cgContext,
                particle: WinterFallingSnow(center: CGPoint(x: 16, y: 16), radius: 10,
                    velocity: .zero, age: 1, hasBranches: branches))
        }.cgImage
    }
    private static let roundSprite = makeSprite(branches: false)
    private static let branchSprite = makeSprite(branches: true)

    private final class DisplayTarget: NSObject {
        weak var view: WinterSnowfallView?
        init(view: WinterSnowfallView) { self.view = view }
        @objc func frame(_ link: CADisplayLink) { view?.advance(link) }
    }
}
