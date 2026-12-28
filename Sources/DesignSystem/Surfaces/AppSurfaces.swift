import Foundation
import SwiftUI
import UIKit

// MARK: - App Canvas Background

struct AppCanvasBackground: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @Environment(\.appHasNavigationCanvas) private var hasNavigationCanvas

    // MARK: - View

    var body: some View {
        Group {
            if !hasNavigationCanvas { canvas }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Supporting Views and Actions

    private var canvas: some View {
        Group {
            if theme == .aurora {
                GeometryReader { geometry in
                    ZStack {
                        LinearGradient(colors: [AuroraPalette.midnight, AuroraPalette.ocean, AuroraPalette.midnight],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(colors: [AuroraPalette.mint.opacity(0.12), .clear],
                                       center: .topLeading, startRadius: 0,
                                       endRadius: max(geometry.size.width, geometry.size.height) * 0.65)
                        RadialGradient(colors: [AuroraPalette.violet.opacity(0.16), .clear],
                                       center: .bottomTrailing, startRadius: 0,
                                       endRadius: max(geometry.size.width, geometry.size.height) * 0.65)
                    }
                }
            } else if theme == .orbit {
                OrbitBackground()
            } else if theme == .ps3 {
                PS3Background()
            } else if theme == .winter {
                WinterBackground()
            } else if theme == .ios3 {
                ClassicPinstripes()
            } else {
                Color(uiColor: .systemGroupedBackground)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - App Card Surface

struct AppCardSurface: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    var cornerRadius: CGFloat = 20
    var snowID: String? = nil

    // MARK: - View

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme == .ios3 ? 10 : cornerRadius, style: .continuous)
        if theme == .aurora {
            shape.fill(AuroraPalette.surface)
                .overlay { shape.strokeBorder(AuroraPalette.edge, lineWidth: 0.75) }
        } else if theme == .orbit {
            shape.fill(OrbitPalette.surface)
                .overlay { shape.strokeBorder(OrbitPalette.edge, lineWidth: 0.8) }
                .shadow(color: OrbitPalette.cyan.opacity(0.06), radius: 16, y: 6)
        } else if theme == .ps3 {
            let palette = PS3Palette(accent: AppAccent(rawValue: accent) ?? .blue)
            shape.fill(palette.surface)
                .overlay { shape.strokeBorder(palette.edge, lineWidth: 0.75) }
                .shadow(color: palette.ribbon.opacity(0.06), radius: 14, y: 5)
        } else if theme == .winter {
            shape.fill(WinterPalette.card)
                .overlay { shape.strokeBorder(WinterPalette.edge, lineWidth: 0.8) }
                .shadow(color: WinterPalette.ice.opacity(0.05), radius: 14, y: 5)
                .modifier(WinterSnowCollector(cornerRadius: cornerRadius, id: snowID))
        } else if theme == .ios3 {
            shape.fill(.white)
                .overlay { shape.strokeBorder(ClassicPalette.border, lineWidth: 0.75) }
                .shadow(color: .white.opacity(0.5), radius: 0, y: 1)
        } else {
            shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
        }
    }
}

// MARK: - App Themed Rows

/// Apply to a list/form's content or section, not to the list itself.
struct AppThemedRows: ViewModifier {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .aurora {
            content
                .listRowBackground(Rectangle().fill(AuroraPalette.surface))
                .listRowSeparatorTint(AuroraPalette.mint.opacity(0.12))
        } else if theme == .orbit {
            content
                .listRowBackground(Rectangle().fill(OrbitPalette.surface))
                .listRowSeparatorTint(OrbitPalette.cyan.opacity(0.12))
        } else if theme == .ps3 {
            let palette = PS3Palette(accent: AppAccent(rawValue: accent) ?? .blue)
            content
                .listRowBackground(Rectangle().fill(palette.surface))
                .listRowSeparatorTint(palette.highlight.opacity(0.14))
        } else if theme == .winter {
            content
                .listRowBackground(Rectangle().fill(WinterPalette.surface))
                .listRowSeparatorTint(WinterPalette.ice.opacity(0.14))
        } else if theme == .ios3 {
            content
                .listRowBackground(Color.white)
                .listRowSeparatorTint(ClassicPalette.border.opacity(0.65))
        } else {
            content
        }
    }
}

// MARK: - App Classic Form Layout

/// The classic theme uses its own grouped form spacing.
struct AppClassicFormLayout: ViewModifier {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .ios3 {
            content
                .contentMargins(.horizontal, 12, for: .scrollContent)
                .contentMargins(.top, 16, for: .scrollContent)
                .listSectionSpacing(20)
        } else {
            content
        }
    }
}

// MARK: - App Themed Screen

struct AppThemedScreen: ViewModifier {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    var includesBackground = true

    @ViewBuilder func body(content: Content) -> some View {
        if theme.usesCustomCanvas {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollContentBackground(.hidden)
                .background {
                    if includesBackground { AppCanvasBackground().ignoresSafeArea() }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
                .modifier(AppNavigationCanvasTransparency())
        } else if theme == .ios3 {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollContentBackground(.hidden)
                .background { AppCanvasBackground().ignoresSafeArea() }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(ClassicPalette.blue, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .tint(ClassicPalette.blue)
        } else {
            content
        }
    }
}

// MARK: - App Bottom Action Surface

/// An opaque classic action dock keeps form text from showing through disabled buttons.
struct AppBottomActionSurface: ViewModifier {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    func body(content: Content) -> some View {
        content.background {
            if theme == .ios3 {
                LinearGradient(colors: [Color(red: 0.86, green: 0.89, blue: 0.93),
                                        Color(red: 0.72, green: 0.78, blue: 0.86)],
                               startPoint: .top, endPoint: .bottom)
                    .overlay(alignment: .top) { ClassicPalette.border.frame(height: 1) }
            }
        }
    }
}

