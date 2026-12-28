import SwiftUI
import UIKit

/// SwiftUI's selection binding does not report a tap on the current tab.
/// Forward UIKit's delegate calls so its selection and navigation keep working.
struct NativeAppsTabSelectionObserver: UIViewControllerRepresentable {
    var onSelectApps: () -> Void

    func makeUIViewController(context: Context) -> ObserverController {
        let controller = ObserverController()
        controller.onSelectApps = onSelectApps
        return controller
    }

    func updateUIViewController(_ controller: ObserverController, context: Context) {
        controller.onSelectApps = onSelectApps
        controller.attach()
    }

    static func dismantleUIViewController(_ controller: ObserverController, coordinator: ()) {
        controller.detach()
    }

    final class ObserverController: UIViewController, UITabBarControllerDelegate {
        var onSelectApps: (() -> Void)?
        private weak var observedTabs: UITabBarController?
        private weak var originalDelegate: UITabBarControllerDelegate?
        private var selectionDeliveryPending = false

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { detach() } else { attach() }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attach()
        }

        func attach() {
            guard let tabs = tabBarController else { return }
            if observedTabs !== tabs {
                detach()
                observedTabs = tabs
            }
            guard tabs.delegate !== self else { return }
            originalDelegate = tabs.delegate
            tabs.delegate = self
        }

        func detach() {
            if let tabs = observedTabs, tabs.delegate === self {
                tabs.delegate = originalDelegate
            }
            observedTabs = nil
            originalDelegate = nil
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || originalDelegate?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if originalDelegate?.responds(to: selector) == true { return originalDelegate }
            return super.forwardingTarget(for: selector)
        }

        func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
            originalDelegate?.tabBarController?(tabBarController, didSelect: viewController)
            guard tabBarController.viewControllers?.first === viewController else { return }
            deliverAppsSelection()
        }

        @available(iOS 18.0, *)
        func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab,
                              previousTab: UITab?) {
            originalDelegate?.tabBarController?(tabBarController, didSelectTab: selectedTab, previousTab: previousTab)
            guard tabBarController.tabs.first === selectedTab else { return }
            deliverAppsSelection()
        }

        private func deliverAppsSelection() {
            // Some OS versions send both selection callbacks for the same tap.
            guard !selectionDeliveryPending else { return }
            selectionDeliveryPending = true
            // Finish UIKit's selection before updating SwiftUI state.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.selectionDeliveryPending = false
                self.onSelectApps?()
            }
        }
    }
}
