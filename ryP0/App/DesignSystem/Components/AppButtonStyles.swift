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
        } else if #available(iOS 26.0, *) {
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

// MARK: - Glass Surfaces

/// Interactive glass, tinted when selected. Older systems and the classic theme
/// keep a soft wash with the same outline.
struct AppSelectionSurface<Surface: InsettableShape>: ViewModifier {
    @Environment(\.appVisualTheme) private var theme
    let color: Color
    let selected: Bool
    var interactive = true
    let shape: Surface

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), theme != .ios3 {
            content
                .glassEffect(.regular.tint(selected ? color.opacity(0.35) : nil).interactive(interactive), in: shape)
                .overlay { outline }
        } else {
            content
                .background(selected ? AnyShapeStyle(color.opacity(0.18)) : AnyShapeStyle(Color(uiColor: .quaternarySystemFill)), in: shape)
                .overlay { outline }
        }
    }

    private var outline: some View {
        shape.strokeBorder(color.opacity(selected ? 0.55 : 0), lineWidth: 1).allowsHitTesting(false)
    }
}

/// Renders neighboring glass together, which is cheaper and keeps edges consistent.
struct AppGlassGroup: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: 0) { content } }
        else { content }
    }
}

struct AppReadableWidth: ViewModifier {
    @Environment(\.appVisualTheme) private var theme
    let width: CGFloat
    let maximum: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        // The classic theme already sets its own margins.
        if theme == .ios3 { content }
        else { content.contentMargins(.horizontal, width > maximum + 40 ? (width - maximum) / 2 : nil, for: .scrollContent) }
    }
}
