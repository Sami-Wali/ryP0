import SwiftUI
import UIKit

// MARK: - Download tab notifications

/// Download progress and badge animations invalidate only this overlay, not the
/// TabView or its pages. Rebuilding the root can replace a menu while it is open.
struct DownloadTabNotifications: View {
    @ObservedObject var downloads: DownloadStore
    @ObservedObject var containers: InstalledAppContainersStore = .shared
    var updateCount: Int? = nil
    @Binding var selectedTab: AppTab
    let keyboardVisible: Bool
    let theme: AppVisualTheme
    let selectedAccent: AppAccent
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.locale) private var locale
    @State private var downloadPulse = false
    @State private var showingDownloadBanner = false
    @State private var downloadBannerTask: Task<Void, Never>?
    @State private var downloadPulseTask: Task<Void, Never>?
    @State private var tabAnchors: TabBarItemAnchors = .empty
    private var usesCustomTabBar: Bool { theme == .ios3 }
    private var isRTL: Bool { layoutDirection == .rightToLeft }
    private var resolvedUpdateCount: Int { updateCount ?? containers.updateCount }

    @ViewBuilder
    var body: some View {
        let currentUpdateCount = resolvedUpdateCount
        let isShowingUpdateBadge = !usesCustomTabBar && selectedTab != .updates && currentUpdateCount > 0 && !keyboardVisible
        let badgeCount = downloads.badgeCount
        let isShowingBadge = !usesCustomTabBar && selectedTab != .downloads && badgeCount > 0 && !keyboardVisible
        let isShowingBanner = showingDownloadBanner && selectedTab != .downloads && !keyboardVisible
        let isActive = downloads.activeDownloadCount > 0

        let updatesBadgeState = TabBarBadgeState(
            count: currentUpdateCount,
            isVisible: isShowingUpdateBadge,
            kind: .updates,
            gradientColors: downloadBadgeColors,
            foregroundColor: selectedAccent.foreground,
            shadowColor: selectedAccent.color,
            pulse: false
        )
        let downloadsBadgeState = TabBarBadgeState(
            count: badgeCount,
            isVisible: isShowingBadge,
            kind: .downloads(
                isActive: isActive,
                progress: isActive ? downloads.activeDownloadProgress : nil
            ),
            gradientColors: downloadBadgeColors,
            foregroundColor: selectedAccent.foreground,
            shadowColor: selectedAccent.color,
            pulse: downloadPulse
        )

        GeometryReader { geometry in
            let fallbackTabWidth = max(1, geometry.size.width / CGFloat(AppTab.allCases.count))
            let fallbackDownloadsCenterX = isRTL ? fallbackTabWidth * 1.5 : fallbackTabWidth * 3.5
            let bannerPoint = bannerPosition(
                for: tabAnchors.downloadsRect,
                isTopBar: tabAnchors.isTopBar,
                fallbackCenterX: fallbackDownloadsCenterX,
                in: geometry.size
            )
            ZStack(alignment: .bottom) {
                if showingDownloadBanner || isShowingBanner {
                    downloadsFloatingToast(isActive: isActive)
                        .environment(\.layoutDirection, layoutDirection)
                        .scaleEffect(isShowingBanner ? 1.0 : 0.9)
                        .opacity(isShowingBanner ? 1 : 0)
                        .allowsHitTesting(isShowingBanner)
                        .animation(.easeOut(duration: 0.18), value: isShowingBanner)
                        .position(x: bannerPoint.x, y: bannerPoint.y)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background {
                if !usesCustomTabBar && (currentUpdateCount > 0 || badgeCount > 0 || showingDownloadBanner) {
                    TabBarDirectBadgeAttacher(
                        updatesState: updatesBadgeState,
                        downloadsState: downloadsBadgeState,
                        isRTL: isRTL,
                        localeIdentifier: locale.identifier,
                        anchors: $tabAnchors
                    )
                    .allowsHitTesting(false)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .opacity(keyboardVisible ? 0 : 1)
        .allowsHitTesting(!keyboardVisible)
        .onChange(of: selectedTab, initial: true) { _, tab in
            if tab == .downloads {
                downloads.markDownloadsViewed()
                withAnimation(.easeOut(duration: 0.2)) { showingDownloadBanner = false }
            }
        }
        .onChange(of: downloads.recentNotificationRevision) { _, _ in
            if selectedTab == .downloads { downloads.markDownloadsViewed() }
            else { triggerDownloadNotificationFeedback() }
        }
        .onDisappear {
            downloadBannerTask?.cancel()
            downloadPulseTask?.cancel()
        }
    }

    private func bannerPosition(
        for itemRect: CGRect?,
        isTopBar: Bool,
        fallbackCenterX: CGFloat,
        in size: CGSize
    ) -> CGPoint {
        if !usesCustomTabBar, let rect = itemRect, !rect.isEmpty {
            let clampedX = min(max(110, rect.midX), max(110, size.width - 110))
            if isTopBar {
                return CGPoint(x: clampedX, y: rect.maxY + 32)
            } else {
                return CGPoint(x: clampedX, y: rect.minY - 30)
            }
        }
        if UIDevice.current.userInterfaceIdiom == .pad && !usesCustomTabBar {
            return CGPoint(x: size.width * 0.5 + (isRTL ? -140 : 90), y: 90)
        }
        let clampedX = min(max(110, fallbackCenterX), max(110, size.width - 110))
        let bottomOffset: CGFloat = usesCustomTabBar ? 82 : 80
        return CGPoint(x: clampedX, y: size.height - bottomOffset)
    }

    private func downloadsFloatingToast(isActive: Bool) -> some View {
        appButton {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                showingDownloadBanner = false
                selectedTab = .downloads
            }
        } label: {
            HStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: downloadBadgeColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 20, height: 20)
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(selectedAccent.foreground)
                }
                Text(downloads.recentNotificationTitle ?? String(localized: "Added to Downloads", locale: locale))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: isRTL ? "chevron.left" : "chevron.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 6)
            .padding(.trailing, 10)
            .padding(.vertical, 5.5)
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(selectedAccent.color.opacity(0.14))
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(selectedAccent.color.opacity(0.45), lineWidth: 0.9)
                    }
            }
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("root.downloads.notification")
        .accessibilityLabel(String(localized: "Open Downloads", locale: locale))
    }

    private var downloadBadgeColors: [Color] {
        switch theme {
        case .aurora:
            return [AuroraPalette.mint, selectedAccent.color]
        case .orbit:
            return [OrbitPalette.cyan, selectedAccent.color]
        default:
            return [selectedAccent.color.opacity(0.88), selectedAccent.color]
        }
    }

    private func triggerDownloadNotificationFeedback() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.52)) {
            downloadPulse = true
            showingDownloadBanner = true
        }
        downloadPulseTask?.cancel()
        downloadPulseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                downloadPulse = false
            }
        }
        downloadBannerTask?.cancel()
        downloadBannerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                showingDownloadBanner = false
            }
        }
    }
}

// MARK: - Download-aware classic tab chrome

/// The classic bar observes progress independently of the mounted page stack.
struct ClassicDownloadTabBar: View {
    @Binding var selection: AppTab
    var updateCount: Int? = nil
    @ObservedObject var containers: InstalledAppContainersStore = .shared
    @ObservedObject var downloads: DownloadStore

    var body: some View {
        let currentUpdateCount = selection == .updates ? 0 : (updateCount ?? containers.updateCount)
        ClassicTabBar(selection: $selection, updateCount: currentUpdateCount,
            downloadBadgeCount: selection == .downloads ? 0 : downloads.badgeCount,
            downloadIsActive: downloads.activeDownloadCount > 0,
            downloadProgress: downloads.activeDownloadProgress)
    }
}

/// Isolate download progress updates from the navigation stacks, as in the classic dock.
// MARK: - Injected Tab Bar Badge View & State

private enum TabBarBadgeKind: Equatable {
    case updates
    case downloads(isActive: Bool, progress: Double?)
}

private struct TabBarBadgeState: Equatable {
    var count: Int
    var isVisible: Bool
    var kind: TabBarBadgeKind
    var gradientColors: [Color]
    var foregroundColor: Color
    var shadowColor: Color
    var pulse: Bool
}

private struct TabBarInjectedBadgePill: View {
    let state: TabBarBadgeState

    var body: some View {
        let displayedCount = max(1, state.count)
        HStack(spacing: 3) {
            switch state.kind {
            case .updates:
                Image(systemName: "arrow.up")
                    .font(.system(size: 7.5, weight: .black))
            case .downloads(let isActive, let progress):
                if let progress, isActive {
                    ZStack {
                        Circle()
                            .stroke(state.foregroundColor.opacity(0.32), lineWidth: 1.5)
                        Circle()
                            .trim(from: 0, to: max(0.12, progress))
                            .stroke(
                                state.foregroundColor,
                                style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 8, height: 8)
                } else {
                    Image(systemName: isActive ? "arrow.down" : "checkmark")
                        .font(.system(size: 7.5, weight: .black))
                }
            }
            Text(displayedCount > 99 ? "99+" : "\(displayedCount)")
                .font(.system(size: 10, weight: .heavy, design: .rounded).monospacedDigit())
        }
        .environment(\.layoutDirection, .leftToRight)
        .foregroundStyle(state.foregroundColor)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2.5)
        .background {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: state.gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(.white.opacity(0.55), lineWidth: 0.9)
        }
        .shadow(color: state.shadowColor.opacity(0.45), radius: 5, y: 2)
        .scaleEffect(state.isVisible ? (state.pulse ? 1.18 : 1.0) : 0.82)
        .opacity(state.isVisible && state.count > 0 ? 1 : 0)
        .animation(.easeOut(duration: 0.16), value: state.isVisible)
        .animation(.spring(response: 0.28, dampingFraction: 0.56), value: state.pulse)
        .fixedSize()
        .accessibilityHidden(true)
    }
}

// MARK: - Direct UIView Subview Badge Attacher (Solution 2)

private struct TabBarItemAnchors: Equatable {
    var updatesRect: CGRect?
    var downloadsRect: CGRect?
    var isTopBar: Bool

    static let empty = TabBarItemAnchors(updatesRect: nil, downloadsRect: nil, isTopBar: false)
}

private struct TabBarDirectBadgeAttacher: UIViewRepresentable {
    let updatesState: TabBarBadgeState
    let downloadsState: TabBarBadgeState
    let isRTL: Bool
    let localeIdentifier: String
    @Binding var anchors: TabBarItemAnchors

    func makeUIView(context: Context) -> TabBarDirectBadgeProbeView {
        let view = TabBarDirectBadgeProbeView()
        view.onResolveAnchors = { resolved in
            DispatchQueue.main.async {
                if anchors != resolved {
                    anchors = resolved
                }
            }
        }
        view.updateStates(
            updates: updatesState,
            downloads: downloadsState,
            isRTL: isRTL,
            localeIdentifier: localeIdentifier
        )
        return view
    }

    func updateUIView(_ uiView: TabBarDirectBadgeProbeView, context: Context) {
        uiView.onResolveAnchors = { resolved in
            DispatchQueue.main.async {
                if anchors != resolved {
                    anchors = resolved
                }
            }
        }
        uiView.updateStates(
            updates: updatesState,
            downloads: downloadsState,
            isRTL: isRTL,
            localeIdentifier: localeIdentifier
        )
    }
}

final class PassThroughHostingView<Content: View>: UIView {
    let hostingController: UIHostingController<Content>

    init(rootView: Content) {
        self.hostingController = UIHostingController(rootView: rootView)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false
        layer.zPosition = 999

        let hosted = hostingController.view!
        hosted.backgroundColor = .clear
        hosted.isUserInteractionEnabled = false
        hosted.clipsToBounds = false
        addSubview(hosted)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(rootView: Content) {
        hostingController.rootView = rootView
        layoutBadgeToIntrinsicSize()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if hostingController.view.frame != bounds {
            hostingController.view.frame = bounds
        }
    }

    func layoutBadgeToIntrinsicSize() {
        let size = hostingController.sizeThatFits(in: CGSize(width: 140, height: 48))
        if bounds.size != size {
            bounds.size = size
            hostingController.view.frame = bounds
        }
    }
}

private final class TabBarDirectBadgeProbeView: UIView {
    var onResolveAnchors: ((TabBarItemAnchors) -> Void)?

    private var updatesState: TabBarBadgeState?
    private var downloadsState: TabBarBadgeState?
    private var lastRenderedUpdatesState: TabBarBadgeState?
    private var lastRenderedDownloadsState: TabBarBadgeState?
    private var isRTL = false
    private var localeIdentifier = ""
    private var lastBoundsSize: CGSize = .zero

    private var updatesBadgeHost: PassThroughHostingView<TabBarInjectedBadgePill>?
    private var downloadsBadgeHost: PassThroughHostingView<TabBarInjectedBadgePill>?

    private weak var attachedUpdatesTarget: UIView?
    private weak var attachedDownloadsTarget: UIView?
    private var updatesObservations: [NSKeyValueObservation] = []
    private var downloadsObservations: [NSKeyValueObservation] = []
    private var updatesIsTopBar = false
    private var downloadsIsTopBar = false

    private var displayLink: CADisplayLink?
    private var remainingFrames = 0
    private var lastAnchors: TabBarItemAnchors?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        accessibilityIdentifier = "tabBar.badge.probe"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var hasValidAttachments: Bool {
        attachedUpdatesTarget?.window != nil
            && attachedDownloadsTarget?.window != nil
            && updatesBadgeHost?.superview?.window != nil
            && downloadsBadgeHost?.superview?.window != nil
    }

    func updateStates(
        updates: TabBarBadgeState,
        downloads: TabBarBadgeState,
        isRTL: Bool,
        localeIdentifier: String
    ) {
        let updatesChanged = updatesState != updates
        let downloadsChanged = downloadsState != downloads
        let localeOrDirectionChanged = self.isRTL != isRTL || self.localeIdentifier != localeIdentifier
        updatesState = updates
        downloadsState = downloads
        self.isRTL = isRTL
        self.localeIdentifier = localeIdentifier

        if let host = updatesBadgeHost, updatesChanged || lastRenderedUpdatesState != updates {
            host.update(rootView: TabBarInjectedBadgePill(state: updates))
            lastRenderedUpdatesState = updates
            host.isHidden = updates.count <= 0 || !updates.isVisible
            if let target = attachedUpdatesTarget, !localeOrDirectionChanged {
                positionBadge(host, relativeTo: target, isTopBar: updatesIsTopBar)
            }
        }
        if let host = downloadsBadgeHost, downloadsChanged || lastRenderedDownloadsState != downloads {
            host.update(rootView: TabBarInjectedBadgePill(state: downloads))
            lastRenderedDownloadsState = downloads
            host.isHidden = downloads.count <= 0 || !downloads.isVisible
            if let target = attachedDownloadsTarget, !localeOrDirectionChanged {
                positionBadge(host, relativeTo: target, isTopBar: downloadsIsTopBar)
            }
        }

        if localeOrDirectionChanged || !hasValidAttachments {
            scheduleResolve()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            scheduleResolve()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastBoundsSize || !hasValidAttachments else { return }
        lastBoundsSize = bounds.size
        scheduleResolve()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            stopResolving()
            lastAnchors = nil
            updatesObservations.removeAll()
            downloadsObservations.removeAll()
            updatesBadgeHost?.removeFromSuperview()
            downloadsBadgeHost?.removeFromSuperview()
            attachedUpdatesTarget = nil
            attachedDownloadsTarget = nil
        }
    }

    // Coalesce layout, locale and badge changes. Avoid walking UIKit's
    // hierarchy synchronously while the tab controller is transitioning.
    func scheduleResolve() {
        guard window != nil, displayLink == nil else { return }
        remainingFrames = 6
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopResolving() {
        displayLink?.invalidate()
        displayLink = nil
        remainingFrames = 0
    }

    @objc private func step() {
        remainingFrames -= 1
        if resolveAndAttach() || remainingFrames <= 0 { stopResolving() }
    }

    private func resolveAndAttach() -> Bool {
        guard let window, bounds.width > 0, bounds.height > 0 else { return false }
        guard let targets = Self.findTabTargets(in: window, referenceView: self, fallbackRTL: isRTL) else { return false }

        let updatesRect = targets.updatesView.convert(targets.updatesView.bounds, to: self)
        let downloadsRect = targets.downloadsView.convert(targets.downloadsView.bounds, to: self)
        let isTopBar = downloadsRect.midY < bounds.height * 0.5
        updatesIsTopBar = isTopBar
        downloadsIsTopBar = isTopBar

        guard !updatesRect.isEmpty, !downloadsRect.isEmpty else { return false }
        let anchors = TabBarItemAnchors(updatesRect: updatesRect, downloadsRect: downloadsRect, isTopBar: isTopBar)
        if lastAnchors != anchors {
            lastAnchors = anchors
            onResolveAnchors?(anchors)
        }

        if let updatesState {
            if updatesBadgeHost == nil {
                let host = PassThroughHostingView(rootView: TabBarInjectedBadgePill(state: updatesState))
                host.accessibilityIdentifier = "tabBar.badge.updates"
                host.layoutBadgeToIntrinsicSize()
                updatesBadgeHost = host
                lastRenderedUpdatesState = updatesState
            }
            if let host = updatesBadgeHost {
                if lastRenderedUpdatesState != updatesState {
                    host.update(rootView: TabBarInjectedBadgePill(state: updatesState))
                    lastRenderedUpdatesState = updatesState
                }
                host.isHidden = updatesState.count <= 0 || !updatesState.isVisible
                attachBadge(
                    host,
                    to: targets.updatesView,
                    isTopBar: isTopBar,
                    currentTarget: &attachedUpdatesTarget,
                    observations: &updatesObservations
                )
            }
        }

        if let downloadsState {
            if downloadsBadgeHost == nil {
                let host = PassThroughHostingView(rootView: TabBarInjectedBadgePill(state: downloadsState))
                host.accessibilityIdentifier = "tabBar.badge.downloads"
                host.layoutBadgeToIntrinsicSize()
                downloadsBadgeHost = host
                lastRenderedDownloadsState = downloadsState
            }
            if let host = downloadsBadgeHost {
                if lastRenderedDownloadsState != downloadsState {
                    host.update(rootView: TabBarInjectedBadgePill(state: downloadsState))
                    lastRenderedDownloadsState = downloadsState
                }
                host.isHidden = downloadsState.count <= 0 || !downloadsState.isVisible
                attachBadge(
                    host,
                    to: targets.downloadsView,
                    isTopBar: isTopBar,
                    currentTarget: &attachedDownloadsTarget,
                    observations: &downloadsObservations
                )
            }
        }
        return hasValidAttachments
    }

    /// Attaches the badge using frame-based positioning + KVO on the button's bounds/center,
    /// NEVER adding Auto Layout constraints to `UITabBar` or `UITabBarController`-managed views.
    private func attachBadge(
        _ badgeView: PassThroughHostingView<TabBarInjectedBadgePill>,
        to targetView: UIView,
        isTopBar: Bool,
        currentTarget: inout UIView?,
        observations: inout [NSKeyValueObservation]
    ) {
        let hostContainer = Self.unclippedHostContainer(for: targetView)
        if currentTarget !== targetView || badgeView.superview !== hostContainer {
            observations.removeAll()
            badgeView.removeFromSuperview()

            var cursor: UIView? = targetView
            while let view = cursor, view !== hostContainer {
                if !(view is UIVisualEffectView) {
                    view.clipsToBounds = false
                    view.layer.masksToBounds = false
                }
                cursor = view.superview
            }
            hostContainer.clipsToBounds = false
            hostContainer.layer.masksToBounds = false

            hostContainer.addSubview(badgeView)
            currentTarget = targetView

            observations = [
                targetView.observe(\.bounds, options: [.new, .old]) { [weak self, weak badgeView, weak targetView] _, change in
                    guard change.newValue != change.oldValue, let self, let badgeView, let targetView else { return }
                    self.positionBadge(badgeView, relativeTo: targetView, isTopBar: isTopBar)
                },
                targetView.observe(\.center, options: [.new, .old]) { [weak self, weak badgeView, weak targetView] _, change in
                    guard change.newValue != change.oldValue, let self, let badgeView, let targetView else { return }
                    self.positionBadge(badgeView, relativeTo: targetView, isTopBar: isTopBar)
                },
                hostContainer.observe(\.bounds, options: [.new, .old]) { [weak self, weak badgeView, weak targetView] _, change in
                    guard change.newValue != change.oldValue, let self, let badgeView, let targetView else { return }
                    self.positionBadge(badgeView, relativeTo: targetView, isTopBar: isTopBar)
                }
            ]
        }

        if hostContainer.subviews.last !== badgeView {
            hostContainer.bringSubviewToFront(badgeView)
        }
        positionBadge(badgeView, relativeTo: targetView, isTopBar: isTopBar)
    }

    private func positionBadge(
        _ badgeView: PassThroughHostingView<TabBarInjectedBadgePill>,
        relativeTo targetView: UIView,
        isTopBar: Bool
    ) {
        guard let hostContainer = badgeView.superview, targetView.window != nil, hostContainer.window != nil else {
            return
        }
        if badgeView.bounds.size == .zero {
            badgeView.layoutBadgeToIntrinsicSize()
        }
        let rect = targetView.convert(targetView.bounds, to: hostContainer)
        guard !rect.isEmpty else { return }
        let targetCenter: CGPoint
        if isTopBar {
            let effectiveRTL = hostContainer.effectiveUserInterfaceLayoutDirection == .rightToLeft || isRTL
            targetCenter = CGPoint(
                x: effectiveRTL ? rect.minX + 12 : rect.maxX - 12,
                y: rect.minY + 4
            )
        } else {
            targetCenter = CGPoint(
                x: rect.midX + 14,
                y: rect.minY + 2 + badgeView.bounds.height * 0.5
            )
        }
        if badgeView.center != targetCenter {
            badgeView.center = targetCenter
        }
    }

    /// Finds the outermost tab bar container view that still moves 1:1 with the tab bar
    /// (outside the rounded/masked Liquid Glass `UIVisualEffectView`), so badges never get clipped.
    private static func unclippedHostContainer(for targetView: UIView) -> UIView {
        var bestContainer: UIView = targetView
        var current: UIView? = targetView.superview
        while let view = current {
            let typeName = String(describing: type(of: view))
            if view is UITabBar
                || typeName.contains("FloatingTabBar")
                || typeName.contains("TabContainer")
                || typeName.contains("TabBarContainer")
                || typeName.contains("TabBarPalette")
                || typeName.contains("Platter") {
                bestContainer = view
            }
            if view.bounds.height > 180 {
                break
            }
            current = view.superview
        }
        // Step one level above any clipped glass/platter view if its parent still tightly wraps the bar
        if let parent = bestContainer.superview, parent.bounds.height <= 160 {
            return parent
        }
        return bestContainer
    }

    private struct ResolvedTabTargets {
        let updatesView: UIView
        let downloadsView: UIView
    }

    private static func findTabTargets(
        in root: UIView,
        referenceView: UIView,
        fallbackRTL: Bool
    ) -> ResolvedTabTargets? {
        // The tab bar is normally reachable through a few view controllers.
        // Avoid walking the catalog's cells and hosted SwiftUI views.
        if let controller = root.window?.rootViewController,
           let bar = visibleTabBar(in: controller),
           let resolved = resolveFromTabBar(bar, referenceView: referenceView, fallbackRTL: fallbackRTL) {
            return resolved
        }

        // Fall back to custom containers that do not expose the native controller.
        if let tabBar = lastView(in: root, matching: {
            guard let bar = $0 as? UITabBar else { return false }
            return !bar.isHidden && bar.alpha > 0.01 && bar.bounds.width > 0 && bar.window != nil
        }) {
            if let resolved = resolveFromTabBar(tabBar, referenceView: referenceView, fallbackRTL: fallbackRTL) {
                return resolved
            }
        }

        // 2. iPadOS floating top tab bar or custom platter tab items outside UITabBar
        var matchedViews: [AppTab: UIView] = [:]
        collectTabItemViewsByTitle(in: root, referenceView: referenceView, into: &matchedViews)
        if let updatesView = matchedViews[.updates], let downloadsView = matchedViews[.downloads] {
            return ResolvedTabTargets(updatesView: updatesView, downloadsView: downloadsView)
        }

        return nil
    }

    private static func visibleTabBar(in controller: UIViewController) -> UITabBar? {
        guard controller.viewIfLoaded?.window != nil else { return nil }
        if let tabs = controller as? UITabBarController {
            let bar = tabs.tabBar
            if !bar.isHidden, bar.alpha > 0.01, bar.bounds.width > 0, bar.window != nil { return bar }
        }
        for child in controller.children.reversed() {
            if let bar = visibleTabBar(in: child) { return bar }
        }
        return nil
    }

    private static func resolveFromTabBar(
        _ tabBar: UIView,
        referenceView: UIView,
        fallbackRTL: Bool
    ) -> ResolvedTabTargets? {
        // First, try to locate the 5 sibling tab item controls inside the tab bar (either direct subviews
        // or inside an iOS 26 Liquid Glass platter/content container).
        if let controls = findTabControlGroup(in: tabBar), controls.count == AppTab.allCases.count {
            var matchedByTitle: [AppTab: UIView] = [:]
            for control in controls {
                if let tab = firstMatchedTab(in: control) {
                    matchedByTitle[tab] = control
                }
            }
            if let updatesView = matchedByTitle[.updates], let downloadsView = matchedByTitle[.downloads] {
                return ResolvedTabTargets(updatesView: updatesView, downloadsView: downloadsView)
            }

            let sortedLeftToRight = controls.sorted {
                $0.convert($0.bounds, to: referenceView).midX < $1.convert($1.bounds, to: referenceView).midX
            }
            let effectiveRTL = isControlGroupRTL(
                sortedLeftToRight: sortedLeftToRight,
                tabBar: tabBar,
                fallbackRTL: fallbackRTL
            )
            let readingOrder = effectiveRTL ? Array(sortedLeftToRight.reversed()) : sortedLeftToRight
            let updatesView = matchedByTitle[.updates] ?? readingOrder[1]
            let downloadsView = matchedByTitle[.downloads] ?? readingOrder[3]
            return ResolvedTabTargets(updatesView: updatesView, downloadsView: downloadsView)
        }

        // Otherwise, search inside the tabBar subtree by localized tab titles (en, ar, ja).
        var matchedViews: [AppTab: UIView] = [:]
        collectTabItemViewsByTitle(in: tabBar, referenceView: referenceView, into: &matchedViews)
        if let updatesView = matchedViews[.updates], let downloadsView = matchedViews[.downloads] {
            return ResolvedTabTargets(updatesView: updatesView, downloadsView: downloadsView)
        }

        return nil
    }

    private static func findTabControlGroup(in container: UIView) -> [UIView]? {
        let candidates = container.subviews.filter { subview in
            guard !subview.isHidden, subview.alpha > 0.01, subview.bounds.width > 20, subview.bounds.height >= 20 else {
                return false
            }
            let typeName = String(describing: type(of: subview))
            return subview is UIControl
                || typeName.contains("TabBarButton")
                || typeName.contains("TabItem")
                || typeName.contains("TabButton")
                || typeName.contains("PillButton")
        }
        if candidates.count == AppTab.allCases.count {
            return candidates
        }
        for subview in container.subviews.reversed() where !subview.isHidden && subview.alpha > 0.01 {
            if let found = findTabControlGroup(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func isControlGroupRTL(
        sortedLeftToRight: [UIView],
        tabBar: UIView,
        fallbackRTL: Bool
    ) -> Bool {
        if let firstTab = firstMatchedTab(in: sortedLeftToRight.first!),
           let lastTab = firstMatchedTab(in: sortedLeftToRight.last!),
           let firstIndex = AppTab.allCases.firstIndex(of: firstTab),
           let lastIndex = AppTab.allCases.firstIndex(of: lastTab),
           firstIndex != lastIndex {
            return firstIndex > lastIndex
        }
        if tabBar.semanticContentAttribute == .forceRightToLeft {
            return true
        }
        if tabBar.semanticContentAttribute == .forceLeftToRight {
            return false
        }
        if tabBar.effectiveUserInterfaceLayoutDirection == .rightToLeft {
            return true
        }
        return fallbackRTL
    }

    private static func firstMatchedTab(in view: UIView) -> AppTab? {
        guard !view.isHidden, view.alpha > 0.01 else { return nil }
        if let label = view as? UILabel, let text = label.text,
           let tab = AppTab.matching(tabTitle: text) {
            return tab
        }
        if let accLabel = view.accessibilityLabel,
           let tab = AppTab.matching(tabTitle: accLabel) {
            return tab
        }
        for subview in view.subviews {
            if let found = firstMatchedTab(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func lastView(in view: UIView, matching predicate: (UIView) -> Bool) -> UIView? {
        guard !view.isHidden, view.alpha > 0.01 else { return nil }
        if predicate(view) { return view }
        for subview in view.subviews.reversed() {
            if let found = lastView(in: subview, matching: predicate) {
                return found
            }
        }
        return nil
    }

    private static func collectTabItemViewsByTitle(
        in view: UIView,
        referenceView: UIView,
        into matched: inout [AppTab: UIView]
    ) {
        guard !view.isHidden, view.alpha > 0.01 else { return }
        // Never match navigation bar titles or toolbar buttons as tab bar items.
        if view is UINavigationBar || view is UIToolbar { return }

        if let label = view as? UILabel, let text = label.text,
           let tab = AppTab.matching(tabTitle: text) {
            let buttonCandidate = enclosingTabButton(for: label, in: referenceView)
            let rect = buttonCandidate.convert(buttonCandidate.bounds, to: referenceView)
            if !rect.isEmpty, rect.minY < 130 || rect.maxY > referenceView.bounds.height - 130 {
                matched[tab] = preferBetterTabTarget(
                    existing: matched[tab],
                    candidate: buttonCandidate,
                    referenceView: referenceView
                )
            }
        } else if let accLabel = view.accessibilityLabel,
                  let tab = AppTab.matching(tabTitle: accLabel),
                  view.bounds.width > 24, view.bounds.width < 220,
                  view.bounds.height >= 20, view.bounds.height <= 75 {
            let rect = view.convert(view.bounds, to: referenceView)
            if !rect.isEmpty, rect.minY < 130 || rect.maxY > referenceView.bounds.height - 130 {
                matched[tab] = preferBetterTabTarget(
                    existing: matched[tab],
                    candidate: view,
                    referenceView: referenceView
                )
            }
        }

        for subview in view.subviews {
            collectTabItemViewsByTitle(in: subview, referenceView: referenceView, into: &matched)
        }
    }

    private static func preferBetterTabTarget(
        existing: UIView?,
        candidate: UIView,
        referenceView: UIView
    ) -> UIView {
        guard let existing else { return candidate }
        let existingScore = tabTargetScore(existing, referenceView: referenceView)
        let candidateScore = tabTargetScore(candidate, referenceView: referenceView)
        return candidateScore >= existingScore ? candidate : existing
    }

    private static func tabTargetScore(_ view: UIView, referenceView: UIView) -> Int {
        var score = 0
        let typeName = String(describing: type(of: view))
        if view is UIControl
            || typeName.contains("TabBarButton")
            || typeName.contains("TabItem")
            || typeName.contains("TabButton")
            || typeName.contains("PillButton") {
            score += 10
        }
        if hasAncestor(view, matching: { $0 is UITabBar }) {
            score += 8
        }
        if view.bounds.height >= 34 && view.bounds.height <= 68 {
            score += 4
        }
        return score
    }

    private static func hasAncestor(_ view: UIView, matching predicate: (UIView) -> Bool) -> Bool {
        var current = view.superview
        while let parent = current {
            if predicate(parent) { return true }
            current = parent.superview
        }
        return false
    }

    private static func enclosingTabButton(for label: UIView, in referenceView: UIView) -> UIView {
        var current: UIView = label
        while let parent = current.superview {
            let typeName = String(describing: type(of: parent))
            if parent is UIControl
                || parent is UICollectionViewCell
                || typeName.contains("TabBarItem")
                || typeName.contains("ItemCell")
                || typeName.contains("ItemView")
                || typeName.contains("TabBarButton")
                || typeName.contains("TabButton")
                || typeName.contains("PillButton")
                || typeName.contains("TabItem") {
                return parent
            }
            if parent is UITabBar
                || typeName.contains("Platter")
                || typeName.contains("TabBarContainer")
                || typeName.contains("FloatingTabBar")
                || parent.bounds.width > 220
                || parent === referenceView {
                break
            }
            current = parent
        }
        return current !== label ? current : (label.superview ?? label)
    }
}
