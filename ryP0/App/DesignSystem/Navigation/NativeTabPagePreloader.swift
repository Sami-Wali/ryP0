import SwiftUI
import UIKit

/// Prepare offscreen native pages during idle time so the first tab tap does
/// not pay the full SwiftUI/form layout cost. Existing page state is retained.
struct NativeTabPagePreloader: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.schedule() }
    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) { controller.cancel() }

    final class Controller: UIViewController {
        private var task: Task<Void, Never>?
        private(set) var finished = false

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); schedule() }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            cancel()
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { cancel() } else { schedule() }
        }
        func cancel() { task?.cancel(); task = nil }

        func schedule() {
            guard task == nil, !finished, viewIfLoaded?.window != nil,
                  let tabs = tabBarController else { return }
            task = Task { @MainActor [weak self, weak tabs] in
                defer { if !Task.isCancelled { self?.task = nil } }
                for index in [1, 4, 3, 2] {
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    guard let self, let tabs, self.viewIfLoaded?.window != nil, !Task.isCancelled else { return }
                    while tabs.transitionCoordinator != nil || tabs.presentedViewController != nil
                        || tabs.selectedViewController?.transitionCoordinator != nil
                        || Self.isInteracting(tabs.selectedViewController?.viewIfLoaded) {
                        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                        guard self.viewIfLoaded?.window != nil else { return }
                    }
                    let page: UIViewController
                    if #available(iOS 18.0, *), index < tabs.tabs.count {
                        guard tabs.selectedTab !== tabs.tabs[index], let candidate = tabs.tabs[index].viewController else { continue }
                        page = candidate
                    } else {
                        guard index != tabs.selectedIndex, let pages = tabs.viewControllers, index < pages.count else { continue }
                        page = pages[index]
                    }
                    // Let UIKit size each page when it becomes visible. Forcing
                    // recursive layouts here can pin a hidden page to landscape.
                    if !page.isViewLoaded { page.loadViewIfNeeded() }
                }
                self?.finished = true
            }
        }

        private static func isInteracting(_ view: UIView?) -> Bool {
            guard let view, !view.isHidden, view.alpha > 0 else { return false }
            if (view is UITextField || view is UITextView) && view.isFirstResponder { return true }
            if let scroll = view as? UIScrollView, scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
                return true
            }
            return view.subviews.contains { isInteracting($0) }
        }
    }
}
