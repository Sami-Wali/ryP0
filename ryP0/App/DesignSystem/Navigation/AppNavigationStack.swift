import Foundation
import SwiftUI
import UIKit

// MARK: - App Has Navigation Canvas Key

private struct AppHasNavigationCanvasKey: EnvironmentKey {
    static let defaultValue = false
}

private struct AppSharesWinterBackgroundKey: EnvironmentKey {
    static let defaultValue = false
}

// Legacy iPad tabs use an inline toolbar. Modern iPad tabs coordinate
// the native toolbar and large navigation title with the top tab bar.
private struct AppCompactTabHeaderKey: EnvironmentKey {
    static let defaultValue = false
}

enum AppTabHeaderLayout {
    static func prefersCompactTitle(isPad: Bool, sizeClass: UserInterfaceSizeClass?,
                                    hasTopTabs: Bool, usesModernTabs: Bool = false) -> Bool {
        isPad && sizeClass == .regular && hasTopTabs && !usesModernTabs
    }
}

// MARK: - Environment Values

extension EnvironmentValues {

    // MARK: - Properties

    var appCompactTabHeader: Bool {
        get { self[AppCompactTabHeaderKey.self] }
        set { self[AppCompactTabHeaderKey.self] = newValue }
    }

    var appHasNavigationCanvas: Bool {
        get { self[AppHasNavigationCanvasKey.self] }
        set { self[AppHasNavigationCanvasKey.self] = newValue }
    }

    var appSharesWinterBackground: Bool {
        get { self[AppSharesWinterBackgroundKey.self] }
        set { self[AppSharesWinterBackgroundKey.self] = newValue }
    }
}

// MARK: - App Navigation Stack

/// Keep one canvas outside the pages UIKit translates during push and pop.
/// Each presented navigation stack owns its own canvas as well.
struct AppNavigationStack<Data>: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @Environment(\.appSharesWinterBackground) private var sharesWinterBackground
    // Keep one concrete navigation-container type across screens. Passing each
    // complete form/list type through NavigationStack made first tab activation
    // spend substantial time resolving deeply nested SwiftUI generic metadata.
    private let stack: NavigationStack<Data, AnyView>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var animateCanvas = false

    // MARK: - Initialization

    init<Root: View>(animateCanvas: Bool = false, @ViewBuilder root: () -> Root) where Data == NavigationPath {
        self.animateCanvas = animateCanvas
        stack = NavigationStack { AnyView(root()) }
    }

    init<Root: View>(path: Binding<Data>, @ViewBuilder root: () -> Root)
        where Data: MutableCollection & RandomAccessCollection & RangeReplaceableCollection,
              Data.Element: Hashable {
        stack = NavigationStack(path: path) { AnyView(root()) }
    }

    // MARK: - View

    var body: some View {
        stack
            .environment(\.appHasNavigationCanvas, theme.usesCustomCanvas)
            // Presented stacks draw their own backdrop.
            .environment(\.appSharesWinterBackground, false)
            .background {
                ZStack {
                    if theme == .winter && sharesWinterBackground {
                        NavigationCanvasTransparencyProbe(clearsTabBackground: true).frame(width: 0, height: 0)
                    } else if theme.usesCustomCanvas {
                        AppCanvasBackground()
                            .environment(\.appHasNavigationCanvas, false)
                            .ignoresSafeArea()
                    }
                }
                .animation(animateCanvas && !reduceMotion ? .easeInOut(duration: 0.32) : nil, value: theme)
            }
    }
}

// MARK: - App Navigation Canvas Transparency

struct AppNavigationCanvasTransparency: ViewModifier {

    // MARK: - Dependencies and State

    var alwaysClear = false
    @Environment(\.appHasNavigationCanvas) private var hasCanvas

    @ViewBuilder func body(content: Content) -> some View {
        if alwaysClear || hasCanvas {
            if #available(iOS 18.0, *) {
                content.containerBackground(.clear, for: .navigation)
            } else {
                content.background {
                    NavigationCanvasTransparencyProbe().frame(width: 0, height: 0)
                }
            }
        } else {
            content
        }
    }
}

// MARK: - Navigation Canvas Transparency Probe

/// Clear the UIKit containers in front of a shared canvas. Overlapping pages
/// share ownership of the clear fills so the backdrop stays visible during
/// transitions. Restore the original fills when the last probe is removed.
private struct NavigationCanvasTransparencyProbe: UIViewRepresentable {
    var clearsTabBackground = false

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor(clearsTabBackground: clearsTabBackground)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }
    func updateUIView(_ view: Anchor, context: Context) { view.refresh() }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.releaseViews() }

    final class Fill {
        weak var view: UIView?
        let color: UIColor?
        let opaque: Bool
        var owners = Set<ObjectIdentifier>()
        init(_ view: UIView) {
            self.view = view; color = view.backgroundColor; opaque = view.isOpaque
        }
    }

    final class Anchor: UIView {
        private static var fills: [ObjectIdentifier: Fill] = [:]
        private var owned = Set<ObjectIdentifier>()
        private let clearsTabBackground: Bool

        init(clearsTabBackground: Bool) {
            self.clearsTabBackground = clearsTabBackground
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() { super.didMoveToWindow(); refresh() }
        override func layoutSubviews() { super.layoutSubviews(); refresh() }

        func refresh() {
            guard window != nil else { return }
            var responder: UIResponder? = self
            var container: UIView?
            while let current = responder {
                if let controller = current as? UIViewController {
                    container = clearsTabBackground ? controller.tabBarController?.viewIfLoaded
                        : controller.navigationController?.viewIfLoaded
                    if container != nil { break }
                }
                responder = current.next
            }
            guard let container else { return }
            var views: [UIView] = []
            var ancestor = superview
            while let view = ancestor {
                views.append(view)
                if view === container { break }
                ancestor = view.superview
            }
            guard views.last === container else { return }
            let next = Set(views.map(ObjectIdentifier.init))
            releaseViews(except: next)
            for view in views {
                let key = ObjectIdentifier(view)
                let fill = Self.fills[key] ?? Fill(view)
                fill.owners.insert(ObjectIdentifier(self))
                Self.fills[key] = fill
                if view.backgroundColor != .clear { view.backgroundColor = .clear }
                if view.isOpaque { view.isOpaque = false }
            }
            owned = next
        }

        func releaseViews(except retained: Set<ObjectIdentifier> = []) {
            for key in owned.subtracting(retained) {
                guard let fill = Self.fills[key] else { continue }
                fill.owners.remove(ObjectIdentifier(self))
                if fill.owners.isEmpty {
                    fill.view?.backgroundColor = fill.color
                    fill.view?.isOpaque = fill.opaque
                    Self.fills.removeValue(forKey: key)
                }
            }
            owned.formIntersection(retained)
        }
    }
}
