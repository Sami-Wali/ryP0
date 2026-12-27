import SwiftUI
import UIKit

// MARK: - Snow Collection on Components

/// Reports the component's edge to the snowfall simulation and renders any
/// buildup in the component's own scrolling and clipping hierarchy.
struct WinterSnowCollector: ViewModifier {
    @Environment(\.appVisualTheme) private var theme
    @Environment(\.winterSnowScene) private var scene
    @State private var identity = UUID().uuidString
    var cornerRadius: CGFloat = 22
    var compact = false
    var id: String?
    var isCategory = false

    func body(content: Content) -> some View {
        content.overlay {
            if theme == .winter, let scene {
                GeometryReader { geometry in
                    Probe(scene: scene, id: id ?? identity, cornerRadius: cornerRadius, compact: compact,
                          isCategory: isCategory)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private struct Probe: UIViewRepresentable {
        let scene: WinterSnowScene
        let id: String
        let cornerRadius: CGFloat
        let compact: Bool
        let isCategory: Bool

        func makeUIView(context: Context) -> WinterSnowCollectorView {
            let view = WinterSnowCollectorView()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            view.backgroundColor = .clear
            return view
        }

        func updateUIView(_ view: WinterSnowCollectorView, context: Context) {
            if view.scene !== scene || view.surfaceID != id { view.scene?.remove(view) }
            view.scene = scene
            view.surfaceID = id
            view.cornerRadius = cornerRadius
            view.compact = compact
            view.isCategory = isCategory
            if view.window != nil { scene.register(view) }
        }

        static func dismantleUIView(_ view: WinterSnowCollectorView, coordinator: ()) { view.scene?.remove(view) }
    }
}
