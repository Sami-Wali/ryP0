import SwiftUI
import UIKit

// MARK: - Apps Refresh Settlement

/// Handles explicit return-to-top requests and residual pulls after refreshing.
/// UIKit continues to own the refresh control, title, insets, and pan gesture.
@MainActor
final class AppsRefreshSettlement: ObservableObject {
    private weak var scrollView: UIScrollView?

    // MARK: - Properties

    private var refreshID: UUID?
    private var settlementTask: Task<Void, Never>?
    private var scrollToTopTask: Task<Void, Never>?
    private var expandedTopInset: CGFloat = 0
    private var pendingScrollAnimation: Bool?

    func attach(_ scroll: UIScrollView) {
        if scrollView !== scroll {
            let pending = pendingScrollAnimation
            cancel()
            scrollView = scroll
            expandedTopInset = 0
            pendingScrollAnimation = pending
        }
        if refreshID == nil, scroll.refreshControl?.isRefreshing != true,
           abs(scroll.contentOffset.y + scroll.adjustedContentInset.top) <= 2 {
            expandedTopInset = max(expandedTopInset, scroll.adjustedContentInset.top)
        }
        resumeScrollToTop()
    }

    func begin() -> UUID {
        cancel()
        let id = UUID()
        refreshID = id
        return id
    }

    func cancel() {
        refreshID = nil
        settlementTask?.cancel()
        settlementTask = nil
        scrollToTopTask?.cancel()
        scrollToTopTask = nil
        pendingScrollAnimation = nil
    }

    func scrollToTop(animated: Bool) {
        cancel()
        pendingScrollAnimation = animated
        resumeScrollToTop()
    }

    func resumeScrollToTop() {
        guard pendingScrollAnimation != nil, scrollToTopTask == nil else { return }
        scrollToTopTask = Task { @MainActor [weak self] in
            // Allow a tab switch or a pop back from Details to mount the list.
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            defer {
                if !Task.isCancelled { self.scrollToTopTask = nil }
            }
            guard let animated = self.pendingScrollAnimation,
                  let scroll = self.scrollView, scroll.window != nil else { return }
            self.pendingScrollAnimation = nil
            let currentTop = -max(self.expandedTopInset, scroll.adjustedContentInset.top)
            if !scroll.isDecelerating, abs(scroll.contentOffset.y - currentTop) <= 1 { return }
            scroll.layoutIfNeeded()
            let top = -max(self.expandedTopInset, scroll.adjustedContentInset.top)
            let destination = CGPoint(x: scroll.contentOffset.x, y: top)
            let animate = animated && !UIAccessibility.isReduceMotionEnabled
            let distance = max(1, scroll.bounds.height)
            // Keep animated work bounded even near the end of a large catalog.
            if animate && scroll.contentOffset.y - top > distance * 2 {
                scroll.setContentOffset(CGPoint(x: destination.x, y: top + distance), animated: false)
                scroll.layoutIfNeeded()
            }
            if abs(scroll.contentOffset.y - top) > 1 {
                scroll.setContentOffset(destination, animated: animate)
            }
            // A native tab/title transition can finish changing the safe-area
            // inset after scrolling starts. Finish flush with that final inset,
            // only if the list stayed at our destination and the user is idle.
            guard animate else { return }
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            guard !Task.isCancelled, self.scrollView === scroll, scroll.window != nil,
                  !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating,
                  abs(scroll.contentOffset.y - destination.y) <= 2 else { return }
            let settledTop = -scroll.adjustedContentInset.top
            if abs(scroll.contentOffset.y - settledTop) > 1 {
                scroll.setContentOffset(CGPoint(x: destination.x, y: settledTop), animated: false)
            }
        }
    }

    @discardableResult
    func schedule(for id: UUID) -> Task<Void, Never>? {
        guard refreshID == id, settlementTask == nil,
              let scroll = scrollView, let control = scroll.refreshControl else { return nil }
        let task = Task { @MainActor [weak self, weak scroll, weak control] in
            defer {
                if self?.refreshID == id {
                    self?.settlementTask = nil
                    self?.refreshID = nil
                }
            }
            var previous: (offset: CGPoint, inset: CGFloat)?
            var stableSamples = 0
            var corrections = 0
            // Bounded settling window; normal UIKit rebound gets first chance.
            for _ in 0..<40 {
                do { try await Task.sleep(for: .milliseconds(60)) }
                catch { return }
                guard !Task.isCancelled, let self, self.refreshID == id,
                      let scroll, self.scrollView === scroll, scroll.window != nil,
                      let control, scroll.refreshControl === control else { return }
                if control.isRefreshing || scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
                    previous = nil; stableSamples = 0
                    continue
                }
                let offset = scroll.contentOffset
                let inset = scroll.adjustedContentInset.top
                guard offset.y + inset < -2 else { return }
                if let previous, abs(previous.offset.y - offset.y) < 0.5,
                   abs(previous.offset.x - offset.x) < 0.5, abs(previous.inset - inset) < 0.5 {
                    stableSamples += 1
                } else { stableSamples = 0 }
                previous = (offset, inset)
                guard stableSamples >= 3 else { continue }
                guard corrections < 2 else { return }
                scroll.setContentOffset(CGPoint(x: offset.x, y: -inset),
                                        animated: !UIAccessibility.isReduceMotionEnabled)
                corrections += 1
                previous = nil; stableSamples = 0
            }
        }
        settlementTask = task
        return task
    }
}

// MARK: - Apps Refresh Scroll Anchor

struct AppsRefreshScrollAnchor: UIViewRepresentable {

    // MARK: - Properties

    let settlement: AppsRefreshSettlement
    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.settlement = settlement
        return view
    }
    func updateUIView(_ view: AnchorView, context: Context) {
        view.settlement = settlement
        view.bindCatalogScrollView()
    }

    final class AnchorView: UIView {
        weak var settlement: AppsRefreshSettlement?
        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            bindCatalogScrollView()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            bindCatalogScrollView()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            bindCatalogScrollView()
        }
        func bindCatalogScrollView() {
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let scroll = ancestor as? UIScrollView else { return }
            // This anchor is in the List row background, not the horizontal
            // category scroller or a window-wide search that could find Details.
            settlement?.attach(scroll)
        }
    }
}
