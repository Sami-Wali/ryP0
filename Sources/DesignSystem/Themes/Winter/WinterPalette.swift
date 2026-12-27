import SwiftUI

// MARK: - Winter Palette

/// Midnight blue, soft moonlight, and frosted surfaces keep white text legible.
enum WinterPalette {
    static let midnight = Color(red: 0.025, green: 0.065, blue: 0.12)
    static let horizon = Color(red: 0.12, green: 0.25, blue: 0.33)
    static let ice = Color(red: 0.65, green: 0.86, blue: 0.94)
    static let snow = Color(red: 0.90, green: 0.96, blue: 1.0)
    static let surface = Color(red: 0.075, green: 0.14, blue: 0.205).opacity(0.96)
    static let card = LinearGradient(
        colors: [Color(red: 0.12, green: 0.205, blue: 0.28).opacity(0.97), surface],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let edge = LinearGradient(
        colors: [ice.opacity(0.36), ice.opacity(0.09), ice.opacity(0.20)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}
