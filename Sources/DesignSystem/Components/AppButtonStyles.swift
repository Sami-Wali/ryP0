import Foundation
import SwiftUI
import UIKit

// MARK: - App Glass Prominent Button

/// Use the system Liquid Glass treatment for primary actions in both app variants.
struct AppGlassProminentButton: ViewModifier {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @ViewBuilder
    func body(content: Content) -> some View {
        if theme == .ios3 {
            content.buttonStyle(ClassicButtonStyle())
        } else if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent)
                .modifier(WinterSnowCollector(cornerRadius: 18, compact: true))
        } else {
            content
                .buttonStyle(.borderedProminent)
                .background(Color(uiColor: .systemBackground), in: Capsule())
                .modifier(WinterSnowCollector(cornerRadius: 18, compact: true))
        }
    }
}

// MARK: - App Glass Action Surface

/// Keep custom action sizes unchanged while using the native interactive glass surface.
struct AppGlassActionSurface<Surface: Shape>: ViewModifier {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    // Dense scrolling lists can use the same tinted fallback on every OS.
    var usesGlass = true
    var tint: Color? = nil
    var foreground: Color = .primary
    let fallbackFill: AnyShapeStyle
    var fallbackForeground: Color = .white
    let shape: Surface

    @ViewBuilder
    func body(content: Content) -> some View {
        let interactiveContent = content.contentShape(shape)
        if theme == .ios3 {
            interactiveContent
                .foregroundStyle(ClassicPalette.blue)
                .tint(ClassicPalette.blue)
                .background { ClassicButtonSurface(prominent: false) }
                .opacity(isEnabled ? 1 : 0.45)
        } else if #available(iOS 26.0, *), usesGlass {
            interactiveContent
                .foregroundStyle(foreground)
                .tint(foreground)
                .glassEffect(.regular.tint(tint).interactive(), in: shape)
                .contentShape(shape)
                .modifier(WinterSnowCollector(cornerRadius: 18, compact: true))
        } else {
            interactiveContent
                .foregroundStyle(fallbackForeground)
                .tint(fallbackForeground)
                .background(fallbackFill, in: shape)
                .modifier(WinterSnowCollector(cornerRadius: 18, compact: true))
        }
    }
}
