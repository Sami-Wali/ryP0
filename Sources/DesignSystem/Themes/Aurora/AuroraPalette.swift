import Foundation
import SwiftUI
import UIKit

// MARK: - Aurora Palette

/// Static gradients keep the experimental theme inexpensive while scrolling.
enum AuroraPalette {
    static let midnight = Color(red: 0.025, green: 0.055, blue: 0.115)
    static let ocean = Color(red: 0.045, green: 0.095, blue: 0.18)
    static let surfaceStart = Color(red: 0.060, green: 0.135, blue: 0.195)
    static let surfaceEnd = Color(red: 0.085, green: 0.095, blue: 0.185)
    static let mint = Color(red: 0.38, green: 0.91, blue: 0.82)
    static let violet = Color(red: 0.60, green: 0.51, blue: 0.97)
    static let surface = LinearGradient(colors: [surfaceStart, surfaceEnd],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let edge = LinearGradient(colors: [mint.opacity(0.30), violet.opacity(0.19), .white.opacity(0.07)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
}
