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
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { cancel() } else { schedule() }
        }
        func cancel() { task?.cancel(); task = nil }

        func schedule() {
            guard task == nil, !finished, let tabs = tabBarController else { return }
            task = Task { @MainActor [weak self, weak tabs] in
                for index in [1, 4, 3, 2] {
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    guard let self, let tabs, !Task.isCancelled else { return }
                    while let window = tabs.view.window, Self.isInteracting(window) {
                        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    }
                    let page: UIViewController
                    if #available(iOS 18.0, *), index < tabs.tabs.count {
                        guard tabs.selectedTab !== tabs.tabs[index], let candidate = tabs.tabs[index].viewController else { continue }
                        page = candidate
                    } else {
                        guard index != tabs.selectedIndex, let pages = tabs.viewControllers, index < pages.count else { continue }
                        page = pages[index]
                    }
                    Self.prepare(page, size: tabs.view.bounds.size)
                }
                self?.finished = true
                self?.task = nil
            }
        }

        private static func isInteracting(_ view: UIView) -> Bool {
            if let scroll = view as? UIScrollView, scroll.isDragging || scroll.isDecelerating { return true }
            return view.subviews.contains(where: isInteracting)
        }

        private static func prepare(_ controller: UIViewController, size: CGSize, depth: Int = 0) {
            guard depth < 8 else { return }
            controller.loadViewIfNeeded()
            if controller.view.bounds.size != size { controller.view.bounds.size = size }
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            // Hosting views can defer their first layout until they enter a
            // window. Ask for a real fitting pass while the tab is still idle.
            _ = controller.view.systemLayoutSizeFitting(size,
                withHorizontalFittingPriority: .required, verticalFittingPriority: .required)
            if let navigation = controller as? UINavigationController, let visible = navigation.visibleViewController {
                prepare(visible, size: size, depth: depth + 1)
            } else {
                for child in controller.children { prepare(child, size: size, depth: depth + 1) }
            }
        }
    }
}
