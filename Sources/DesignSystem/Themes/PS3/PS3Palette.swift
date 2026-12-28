import Foundation
import SwiftUI
import UIKit

// MARK: - PS3 Palette

/// Colours belong to the theme, rather than to individual app cards. The dark
/// translucent surface keeps text legible without completely hiding the silk.
struct PS3Palette {

    // MARK: - Properties

    let void: Color
    let deep: Color
    let ribbon: Color
    let highlight: Color
    let shade: Color
    let surface: Color
    let edge: LinearGradient

    // MARK: - Initialization

    init(accent: AppAccent) {
        if accent == .spaceGray {
            // Neutral accents need their own brightness range: normalizing
            // gray to a peak of 0.94 would turn quiet graphite into white silk.
            let graphite = Color(red: 0.34, green: 0.34, blue: 0.34)
            let silver = Color(red: 0.70, green: 0.70, blue: 0.70)
            void = Color(red: 0.006, green: 0.006, blue: 0.006)
            deep = Color(red: 0.035, green: 0.035, blue: 0.035)
            ribbon = graphite
            highlight = silver
            shade = Color(red: 0.14, green: 0.14, blue: 0.14)
            surface = Color(red: 0.045, green: 0.045, blue: 0.045).opacity(0.88)
            edge = LinearGradient(
                colors: [silver.opacity(0.28), graphite.opacity(0.18), silver.opacity(0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            return
        }

        // AppAccent stores fixed sRGB components. Resolve these once when the
        // owning view's body changes, not for every Canvas frame; no dynamic
        // UIColor resolution or repeated RGB extraction is involved.
        let value = Int(accent.rawValue, radix: 16) ?? 0x007AFF
        let red = Double((value >> 16) & 0xff) / 255
        let green = Double((value >> 8) & 0xff) / 255
        let blue = Double(value & 0xff) / 255
        let peak = max(red, green, blue, 0.001)
        let components = (red / peak, green / peak, blue / peak)

        func colour(brightness: Double, white: Double = 0) -> Color {
            Color(red: white + components.0 * brightness,
                  green: white + components.1 * brightness,
                  blue: white + components.2 * brightness)
        }

        let body = colour(brightness: 0.94)
        let light = colour(brightness: 0.56, white: 0.44)
        void = colour(brightness: 0.012, white: 0.002)
        deep = colour(brightness: 0.10, white: 0.004)
        ribbon = body
        highlight = light
        shade = colour(brightness: 0.42, white: 0.008)
        surface = colour(brightness: 0.085, white: 0.015).opacity(0.83)
        edge = LinearGradient(
            colors: [light.opacity(0.33), body.opacity(0.12), body.opacity(0.35)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
