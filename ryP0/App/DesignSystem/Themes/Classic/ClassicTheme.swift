import Foundation
import SwiftUI
import UIKit

// MARK: - Classic Palette

enum ClassicPalette {
    static let blue = Color(red: 0.18, green: 0.36, blue: 0.60)
    static let border = Color(red: 0.61, green: 0.66, blue: 0.72)
    static let sectionTitle = Color(red: 0.28, green: 0.34, blue: 0.43)
    static let navigation = LinearGradient(stops: [
        .init(color: Color(red: 0.71, green: 0.77, blue: 0.85), location: 0),
        .init(color: Color(red: 0.57, green: 0.66, blue: 0.77), location: 0.47),
        .init(color: Color(red: 0.48, green: 0.59, blue: 0.73), location: 0.50),
        .init(color: Color(red: 0.28, green: 0.44, blue: 0.62), location: 1)
    ], startPoint: .top, endPoint: .bottom)
    static let button = LinearGradient(stops: [
        .init(color: Color(red: 0.55, green: 0.69, blue: 0.86), location: 0),
        .init(color: Color(red: 0.33, green: 0.51, blue: 0.74), location: 0.49),
        .init(color: Color(red: 0.21, green: 0.40, blue: 0.65), location: 0.50),
        .init(color: Color(red: 0.30, green: 0.49, blue: 0.73), location: 1)
    ], startPoint: .top, endPoint: .bottom)
    static let silver = LinearGradient(stops: [
        .init(color: .white, location: 0),
        .init(color: Color(white: 0.94), location: 0.49),
        .init(color: Color(white: 0.84), location: 0.50),
        .init(color: Color(white: 0.97), location: 1)
    ], startPoint: .top, endPoint: .bottom)

}

// MARK: - Classic Section Title

struct ClassicSectionTitle: View {

    // MARK: - Properties

    let title: String

    // MARK: - Initialization

    init(_ title: String) { self.title = title }

    // MARK: - View

    var body: some View {
        Text(LocalizedStringKey(title))
            .font(.subheadline.weight(.bold))
            .foregroundStyle(ClassicPalette.sectionTitle)
            .shadow(color: .white.opacity(0.8), radius: 0, y: 1)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Classic Pinstripes

/// A static, non-interactive drawing: no animation or per-row stripe layout work.
struct ClassicPinstripes: View {

    // MARK: - View

    var body: some View {
        Canvas { context, size in Self.draw(in: context, size: size) }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    static func draw(in context: GraphicsContext, size: CGSize) {
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .color(Color(red: 0.80, green: 0.83, blue: 0.88)))
        var stripes = Path()
        for x in stride(from: CGFloat.zero, to: size.width, by: 6) {
            stripes.addRect(CGRect(x: x, y: 0, width: 2, height: size.height))
        }
        context.fill(stripes, with: .color(Color(red: 0.76, green: 0.80, blue: 0.86)))
    }
}

// MARK: - Classic Button Surface

struct ClassicButtonSurface: View {

    // MARK: - Properties

    var prominent = true

    // MARK: - View

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        shape.fill(prominent ? ClassicPalette.button : ClassicPalette.silver)
            .overlay { shape.strokeBorder(prominent ? ClassicPalette.blue : ClassicPalette.border, lineWidth: 1) }
            .overlay(alignment: .top) {
                shape.strokeBorder(.white.opacity(0.35), lineWidth: 1).padding(1)
            }
            .shadow(color: .black.opacity(0.15), radius: 0, y: 1)
    }
}

// MARK: - Classic Button Style

struct ClassicButtonStyle: ButtonStyle {

    // MARK: - Dependencies and State

    @Environment(\.isEnabled) private var isEnabled
    var prominent = true
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((compact ? Font.footnote : .body).weight(.bold))
            .padding(.horizontal, compact ? 6 : 16)
            .frame(minHeight: 44)
            .foregroundStyle(prominent ? .white : ClassicPalette.blue)
            .shadow(color: prominent ? .black.opacity(0.35) : .white, radius: 0, y: prominent ? -1 : 1)
            .background { ClassicButtonSurface(prominent: prominent) }
            .brightness(configuration.isPressed ? -0.12 : 0)
            .opacity(isEnabled ? 1 : 0.45)
    }
}
