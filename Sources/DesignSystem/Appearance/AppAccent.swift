import Foundation
import SwiftUI
import UIKit

// MARK: - App Accent

enum AppAccent: String, CaseIterable, Identifiable {
    case blue = "007AFF"
    case purple = "AF52DE"
    case cyan = "32ADE6"
    case red = "FF3B30"
    case rose = "FF2D55"
    case sakura = "FFB7C5"
    case teal = "38B1A4"
    case spaceGray = "8E8E93"
    case gold = "D4AF37"

    // MARK: - Properties

    var id: String { rawValue }
    var title: String {
        switch self {
        case .spaceGray: String(localized: "Space Gray")
        case .gold: String(localized: "Gold")
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        case .cyan: String(localized: "Cyan")
        case .red: String(localized: "Red")
        case .rose: String(localized: "Rose")
        case .sakura: String(localized: "Sakura")
        case .teal: String(localized: "Teal")
        }
    }
    var color: Color {
        guard let value = Int(rawValue, radix: 16) else { return .blue }
        return Color(red: Double((value >> 16) & 0xff) / 255,
                     green: Double((value >> 8) & 0xff) / 255,
                     blue: Double(value & 0xff) / 255)
    }

    /// Keep each choice's swatch in its own color instead of tinting every dot with the selected accent.
    var menuSwatch: UIImage { Self.menuSwatches[self]! }

    private static let menuSwatches: [AppAccent: UIImage] = Dictionary(uniqueKeysWithValues: allCases.map { accent in
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
            UIColor(accent.color).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 14, height: 14))
        }.withRenderingMode(.alwaysOriginal)
        return (accent, image)
    })

    /// Select the higher-contrast label for the chosen solid accent color.
    var foreground: Color { usesDarkForeground ? Color.black : Color.white }
    var usesDarkForeground: Bool {
        guard let value = Int(rawValue, radix: 16) else { return false }
        func linear(_ component: Int) -> Double {
            let value = Double(component) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear((value >> 16) & 0xff)
            + 0.7152 * linear((value >> 8) & 0xff) + 0.0722 * linear(value & 0xff)
        return luminance > 0.179
    }
}
