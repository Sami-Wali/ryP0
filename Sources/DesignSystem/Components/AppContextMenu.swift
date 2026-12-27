import SwiftUI
import UIKit

// MARK: - Native Context Menu Presentation

/// Menu action views may remain mounted between presentations. Observe the
/// preview controller's appearance instead, without adding a press gesture.
struct AppContextMenu<MenuItems: View, Preview: View>: ViewModifier {
    let observesPresentation: Bool
    let onPresent: () -> Void
    private let menuItems: () -> MenuItems
    private let preview: () -> Preview

    init(observesPresentation: Bool, onPresent: @escaping () -> Void,
         @ViewBuilder menuItems: @escaping () -> MenuItems, @ViewBuilder preview: @escaping () -> Preview) {
        self.observesPresentation = observesPresentation
        self.onPresent = onPresent
        self.menuItems = menuItems
        self.preview = preview
    }

    @ViewBuilder func body(content: Content) -> some View {
        if observesPresentation {
            content.contextMenu { menuItems() } preview: {
                AppContextMenuPreview(onPresent: onPresent, content: preview)
            }
        } else {
            content.contextMenu { menuItems() }
        }
    }

}

/// Keep preview preparation deferred until UIKit actually needs to display it.
struct AppContextMenuPreview<Content: View>: View {
    let onPresent: () -> Void
    let content: () -> Content

    var body: some View {
        content().overlay {
            AppMenuPresentationObserver(onPresent: onPresent)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct AppMenuPresentationObserver: UIViewControllerRepresentable {
    let onPresent: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onPresent = onPresent
        return controller
    }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onPresent = onPresent
    }

    final class Controller: UIViewController {
        var onPresent: (() -> Void)?
        private var waitingForLayout = false

        override func loadView() {
            view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            presentIfReady()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            waitingForLayout = true
            presentIfReady()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            waitingForLayout = false
        }

        private func presentIfReady() {
            guard waitingForLayout, view.window != nil, !view.bounds.isEmpty else { return }
            waitingForLayout = false
            onPresent?()
        }
    }
}
