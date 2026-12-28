import SwiftUI
import UIKit

// MARK: - Theme Canvas Viewport

/// Canvas coordinates are local, but the artwork is laid out against the
/// containing window. This keeps the artwork aligned across pages,
/// safe-area insets, navigation bars, and differently sized presented content.
struct ThemeCanvasViewport: Equatable {

    // MARK: - Properties

    let size: CGSize
    let origin: CGPoint

    var isValid: Bool {
        size.width.isFinite && size.height.isFinite && origin.x.isFinite && origin.y.isFinite
            && size.width > 0 && size.height > 0
            && size.width <= 32_768 && size.height <= 32_768
    }
}

// MARK: - Theme Viewport Probe

private struct ThemeViewportProbe: UIViewRepresentable {

    // MARK: - Properties

    let onChange: (ThemeCanvasViewport) -> Void

    func makeUIView(context: Context) -> ThemeViewportProbeView {
        let view = ThemeViewportProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ThemeViewportProbeView, context: Context) {
        view.onChange = onChange
        view.scheduleMeasurement()
    }
}

// MARK: - Theme Viewport Probe View

/// Layout/window changes schedule one deferred measurement, not a display-link
/// callback. Publishing after layout avoids SwiftUI state mutations during its
/// own update pass, and unchanged geometry never invalidates the Canvas.
private final class ThemeViewportProbeView: UIView {

    // MARK: - Properties

    var onChange: ((ThemeCanvasViewport) -> Void)?
    private var measurementScheduled = false
    private var previousViewport: ThemeCanvasViewport?

    override var frame: CGRect {
        didSet {
            if frame != oldValue { scheduleMeasurement() }
        }
    }

    override var bounds: CGRect {
        didSet {
            if bounds != oldValue { scheduleMeasurement() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scheduleMeasurement()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        scheduleMeasurement()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        scheduleMeasurement()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        scheduleMeasurement()
    }

    func scheduleMeasurement() {
        guard !measurementScheduled else { return }
        measurementScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            measurementScheduled = false
            guard let window, bounds.width > 0, bounds.height > 0 else { return }
            let rect = convert(bounds, to: window)
            let viewport = ThemeCanvasViewport(
                size: window.bounds.size,
                origin: CGPoint(x: rect.minX - window.bounds.minX,
                                y: rect.minY - window.bounds.minY)
            )
            guard viewport.isValid, viewport != previousViewport else { return }
            previousViewport = viewport
            onChange?(viewport)
        }
    }
}

// MARK: - Animated Theme Canvas

/// Shared window coordinates and a scene clock keep native artwork stationary
/// through navigation. Hidden pages and Reduce Motion never run a timeline.
struct AnimatedThemeCanvas: View {

    // MARK: - Dependencies and State

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTabIsActive) private var appTabIsActive
    @Environment(\.themeMotionClock) private var sharedClock
    @State private var isVisible = false
    @State private var accumulatedTime: TimeInterval = 0
    @State private var animationStartedAt: Date?
    @State private var viewport: ThemeCanvasViewport?

    private let fixedPhase: Double?
    private let background: Color
    private let opaque: Bool
    private let draw: (GraphicsContext, CGSize, Double) -> Void

    // MARK: - Initialization

    init(phase: Double? = nil, background: Color, opaque: Bool = true,
         draw: @escaping (GraphicsContext, CGSize, Double) -> Void) {
        fixedPhase = phase
        self.background = background
        self.opaque = opaque
        self.draw = draw
    }

    private var shouldAnimate: Bool {
        ThemeAnimationPolicy.shouldAnimate(reduceMotion: reduceMotion,
                                           sceneActive: scenePhase == .active,
                                           tabActive: appTabIsActive,
                                           isVisible: isVisible,
                                           fixedPhase: fixedPhase)
    }

    // MARK: - View

    var body: some View {
        Group {
            if shouldAnimate {
                // Construct a running schedule only after the view is visible.
                // Resuming a schedule created paused can leave its animation
                // invalidations dormant even though the elapsed time advances.
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { timeline in
                    canvas(phase: animationPhase(at: timeline.date))
                }
            } else {
                canvas(phase: fixedPhase ?? (reduceMotion ? 0 : animationPhase(at: .now)))
            }
        }
        .background {
            // A plain UIView has no intrinsic size. Give the probe the exact
            // Canvas proposal rather than letting background layout collapse
            // it to zero, which would leave the local-size fallback active.
            GeometryReader { geometry in
                ThemeViewportProbe { next in
                    if viewport != next { viewport = next }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .background(background)
        .onAppear { isVisible = true }
        .onDisappear {
            isVisible = false
            pauseClock()
        }
        .onChange(of: shouldAnimate, initial: true) { _, isAnimating in
            // The scene owner alone starts/stops a shared clock. A page that
            // is disappearing or becomes an inactive tab must not stop it.
            if isAnimating && sharedClock == nil {
                if animationStartedAt == nil { animationStartedAt = .now }
            } else {
                pauseClock()
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // MARK: - Supporting Views and Actions

    private func canvas(phase: Double) -> some View {
        // Read state while SwiftUI builds this view. Reading it only inside
        // the asynchronous renderer would not register the body dependency,
        // so a paused Canvas could retain its unresolved first-frame geometry.
        let resolvedViewport = viewport
        return Canvas(opaque: opaque, rendersAsynchronously: true) { context, size in
            if opaque {
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(background))
            }
            if let viewport = resolvedViewport, viewport.isValid {
                var windowContext = context
                windowContext.translateBy(x: -viewport.origin.x, y: -viewport.origin.y)
                draw(windowContext, viewport.size, phase)
            } else {
                draw(context, size, phase)
            }
        }
    }

    private func animationPhase(at date: Date) -> Double {
        if let sharedClock { return sharedClock.phase(at: date) }
        let current = animationStartedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0
        return (accumulatedTime + current) * 0.115
    }

    private func pauseClock() {
        guard let startedAt = animationStartedAt else { return }
        accumulatedTime += max(0, Date.now.timeIntervalSince(startedAt))
        animationStartedAt = nil
    }
}
