import SwiftUI
import UIKit

// MARK: - Scene Snow State

private struct WinterSnowSceneKey: EnvironmentKey {
    static let defaultValue: WinterSnowScene? = nil
}

@MainActor protocol WinterSnowDisplay: AnyObject {
    func invalidateSnowGeometry()
}

extension EnvironmentValues {
    var winterSnowScene: WinterSnowScene? {
        get { self[WinterSnowSceneKey.self] }
        set { self[WinterSnowSceneKey.self] = newValue }
    }
}

@MainActor final class WinterSnowScene: ObservableObject {
    var simulation = WinterSnowSimulation()
    weak var display: (any WinterSnowDisplay)?
    private(set) var frameCount = 0
    private(set) var maximumFrameWork: Double = 0
    private(set) var totalFrameWork: Double = 0
    private(set) var lastSurfaceCount = 0
    private(set) var lastClip = CGRect.zero
    private var isNavigating = false
    private weak var visiblePageRoot: UIView?
    private var recentSurfaces: [WinterSnowSurface] = []
    private var knownSurfaces: [String: WinterSnowSurface] = [:]
    private var motionSamples: [String: (x: CGFloat, time: Double, shed: Double)] = [:]
    private var collectors: [String: WeakCollector] = [:]
    private var paintedPiles: Set<String> = []

    func register(_ view: WinterSnowCollectorView) {
        if collectors[view.surfaceID]?.view === view { return }
        collectors[view.surfaceID]?.view?.setSettledPile(nil)
        collectors[view.surfaceID] = WeakCollector(view)
        if simulation.piles[view.surfaceID] != nil {
            paintSettledSnow(for: view.surfaceID)
        }
        display?.invalidateSnowGeometry()
    }
    func remove(_ view: WinterSnowCollectorView) {
        view.setSettledPile(nil)
        if collectors[view.surfaceID]?.view === view {
            collectors.removeValue(forKey: view.surfaceID)
            paintedPiles.remove(view.surfaceID)
            display?.invalidateSnowGeometry()
        }
    }
    func reset() {
        simulation = WinterSnowSimulation()
        hideSettledSnow()
    }

    func renderSettledSnow(on surfaces: [WinterSnowSurface]) {
        for id in paintedPiles where simulation.piles[id] == nil { paintSettledSnow(for: id) }
        for surface in surfaces where simulation.piles[surface.id] != nil { paintSettledSnow(for: surface.id) }
    }

    func hideSettledSnow() {
        for id in paintedPiles { collectors[id]?.view?.setSettledPile(nil) }
        paintedPiles.removeAll()
    }

    private func paintSettledSnow(for id: String) {
        let pile = simulation.piles[id]
        collectors[id]?.view?.setSettledPile(pile)
        if pile != nil { paintedPiles.insert(id) } else { paintedPiles.remove(id) }
    }

    func surfaces(in window: UIWindow, collectsSnow: Bool = true) -> [WinterSnowSurface] {
        let clip = contentClip(in: window)
        lastClip = clip
        // Snow keeps falling while the Apps tab is hidden or its pages move.
        guard collectsSnow, !isNavigating else {
            recentSurfaces = []
            lastSurfaceCount = 0
            return []
        }
        collectors = collectors.filter { $0.value.view != nil }
        recentSurfaces = collectors.values.compactMap { entry -> WinterSnowSurface? in
            guard let view = entry.view else { return nil }
            if let page = visiblePageRoot, !view.isDescendant(of: page) { return nil }
            return view.surface(in: window, contentClip: clip)
        }.sorted { $0.id < $1.id }
        for surface in recentSurfaces { knownSurfaces[surface.id] = surface }
        lastSurfaceCount = recentSurfaces.count
        return recentSurfaces
    }

    func recordFrameWork(_ duration: Double) {
        frameCount += 1
        maximumFrameWork = max(maximumFrameWork, duration)
        totalFrameWork += duration
    }

    func dropCardSnow(from id: String) {
        // UIKit can lift the card out of the list while showing its menu.
        // Start the drop at the card's last position in the scrolling page.
        guard let surface = knownSurfaces[id] else { return }
        simulation.dropCardSnow(from: surface)
        paintSettledSnow(for: id)
    }

    func dropCategorySnow(from id: String) {
        guard let view = collectors[id]?.view, view.isCategory, let window = view.window,
              let surface = view.surface(in: window, contentClip: lastClip) else { return }
        simulation.shed(surface)
        paintSettledSnow(for: id)
    }

    func refreshSnow() {
        simulation.shedAll(surfaces: recentSurfaces)
        hideSettledSnow()
        display?.invalidateSnowGeometry()
    }

    func respondToCategoryMotion(surfaces: [WinterSnowSurface], timestamp: Double) {
        for surface in surfaces where surface.isCategory {
            guard let view = collectors[surface.id]?.view else { continue }
            let previous = motionSamples[surface.id]
            let elapsed = timestamp - (previous?.time ?? timestamp)
            var lastShed = previous?.shed ?? 0
            if view.isHorizontallyScrolling, let previous, elapsed > 0, elapsed < 0.2 {
                let speed = (surface.bounds.minX - previous.x) / elapsed
                if abs(speed) > 100, timestamp - lastShed > 0.08 {
                    simulation.shed(surface, velocity: speed, fraction: min(0.35, abs(speed) / 3500))
                    lastShed = timestamp
                }
            }
            motionSamples[surface.id] = (surface.bounds.minX, timestamp, lastShed)
        }
    }

    func contentClip(in window: UIWindow) -> CGRect {
        visiblePageRoot = nil
        isNavigating = false
        var clip = window.bounds.inset(by: window.safeAreaInsets)
        func inspect(_ controller: UIViewController) {
            guard controller.isViewLoaded, controller.view.window === window else { return }
            if let tabs = controller as? UITabBarController {
                if !tabs.tabBar.isHidden {
                    let top = tabs.tabBar.convert(tabs.tabBar.bounds, to: window).minY
                    clip = clip.intersection(CGRect(x: 0, y: 0, width: window.bounds.width, height: max(0, top)))
                }
                if #available(iOS 18.0, *), let selected = tabs.selectedTab?.viewController { inspect(selected) }
                else if let selected = tabs.selectedViewController { inspect(selected) }
            } else if let navigation = controller as? UINavigationController {
                if navigation.transitionCoordinator != nil { isNavigating = true }
                if !navigation.navigationBar.isHidden {
                    let bottom = navigation.navigationBar.convert(navigation.navigationBar.bounds, to: window).maxY
                    clip = clip.intersection(CGRect(x: 0, y: bottom, width: window.bounds.width,
                                                    height: max(0, window.bounds.height - bottom)))
                }
                if let top = navigation.topViewController {
                    visiblePageRoot = top.viewIfLoaded
                    inspect(top)
                }
            } else {
                for child in controller.children { inspect(child) }
            }
        }
        if let root = window.rootViewController { inspect(root) }
        return clip
    }

    private final class WeakCollector {
        weak var view: WinterSnowCollectorView?
        init(_ view: WinterSnowCollectorView) { self.view = view }
    }
}

// MARK: - Component Geometry

final class WinterSnowCollectorView: UIView {
    var surfaceID = ""
    weak var scene: WinterSnowScene?
    var cornerRadius: CGFloat = 22
    var compact = false
    var isCategory = false
    private var settledPile: WinterSnowPile?
    private var frostLayer: CAGradientLayer?
    private var drawnEdge = CGRect.null
    private var drawnRadius: CGFloat = 0

    private var maximumDepth: CGFloat { isCategory ? 3 : (!compact && bounds.height >= 72 ? 4 : 0) }
    private var resolvedCornerRadius: CGFloat { isCategory ? bounds.height / 2 : cornerRadius }

    func setSettledPile(_ pile: WinterSnowPile?) {
        let changed = settledPile?.heights != pile?.heights
        settledPile = pile
        drawSettledSnow(profileChanged: changed)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        drawSettledSnow()
    }

    private func drawSettledSnow(profileChanged: Bool = false) {
        guard settledPile != nil || frostLayer != nil else { return }
        let depth = maximumDepth
        let edge = CGRect(x: 0, y: -depth, width: bounds.width, height: depth + WinterSnowArtwork.frostFade)
        guard profileChanged || edge != drawnEdge || resolvedCornerRadius != drawnRadius else { return }
        drawnEdge = edge
        drawnRadius = resolvedCornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let settledPile, depth > 0, bounds.width > 4, bounds.height > 4 else {
            frostLayer?.isHidden = true
            return
        }
        // The gradient is positioned at the receiver's own top edge. Scrolling
        // only moves the host view; it never changes this path or its position.
        let surface = WinterSnowSurface(id: surfaceID, bounds: CGRect(x: 0, y: depth, width: bounds.width,
            height: bounds.height), clip: .null, cornerRadius: resolvedCornerRadius, maximumDepth: depth,
            isCategory: isCategory)
        let path = WinterSnowArtwork.frostPath(surface: surface, pile: settledPile)
        guard !path.isEmpty else { frostLayer?.isHidden = true; return }
        let frost = frostLayer ?? makeFrostLayer()
        frost.frame = edge
        frost.locations = [0, NSNumber(value: depth / edge.height), 1]
        frost.mask?.frame = frost.bounds
        (frost.mask as? CAShapeLayer)?.path = path
        frost.isHidden = false
    }

    private func makeFrostLayer() -> CAGradientLayer {
        let frost = CAGradientLayer()
        frost.name = "winter.settled"
        frost.colors = [CGColor(red: 0.97, green: 0.99, blue: 1, alpha: 0.96),
                        CGColor(red: 0.88, green: 0.95, blue: 1, alpha: 0.84),
                        CGColor(red: 0.61, green: 0.83, blue: 0.95, alpha: 0)]
        frost.mask = CAShapeLayer()
        layer.addSublayer(frost)
        frostLayer = frost
        return frost
    }

    var isHorizontallyScrolling: Bool {
        var ancestor = superview
        while let view = ancestor {
            if let scroll = view as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 2 {
                return scroll.isDragging || scroll.isDecelerating
            }
            ancestor = view.superview
        }
        return false
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Tab switches can detach a live card. Keep its frost until SwiftUI
        // dismantles or reuses the collector.
        if window != nil { scene?.register(self) }
    }

    func surface(in window: UIWindow, contentClip: CGRect) -> WinterSnowSurface? {
        guard self.window === window, bounds.width > 4, bounds.height > 4 else { return nil }
        let rect = convert(bounds, to: window)
        var clip = contentClip
        var ancestor = superview
        while let view = ancestor {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            if view is UIScrollView, view.clipsToBounds {
                clip = clip.intersection(view.convert(view.bounds, to: window))
            }
            ancestor = view.superview
        }
        guard rect.intersects(clip), !clip.isNull else { return nil }
        return WinterSnowSurface(id: surfaceID, bounds: rect, clip: clip,
                                 cornerRadius: resolvedCornerRadius, maximumDepth: maximumDepth,
                                 isCategory: isCategory)
    }
}
