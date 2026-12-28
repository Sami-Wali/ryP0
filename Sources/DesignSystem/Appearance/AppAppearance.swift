import Foundation
import SwiftUI
import UIKit

// MARK: - App Appearance

enum AppAppearance: Int, CaseIterable, Identifiable {
    // Keep stored values stable. The retired Sakura theme used 7.
    case system = 0, light = 1, dark = 2, aurora = 3, ios3 = 4, orbit = 5, ps3 = 6, winter = 8

    init(storedValue: Int) {
        self = storedValue == 7 ? .light : (Self(rawValue: storedValue) ?? .system)
    }

    // MARK: - Properties

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        case .aurora: String(localized: "Aurora")
        case .ios3: String(localized: "iOS 3")
        case .orbit: String(localized: "Orbit")
        case .ps3: String(localized: "PS3")
        case .winter: String(localized: "Winter")
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light, .ios3: .light
        case .dark, .aurora, .orbit, .ps3, .winter: .dark
        }
    }
    var visualTheme: AppVisualTheme {
        switch self {
        case .aurora: .aurora
        case .ios3: .ios3
        case .orbit: .orbit
        case .ps3: .ps3
        case .winter: .winter
        default: .standard
        }
    }
}

// MARK: - App Visual Theme

enum AppVisualTheme: Equatable, Sendable {
    case standard, aurora, ios3, orbit, ps3, winter

    /// One stationary canvas belongs to each navigation stack.
    var usesCustomCanvas: Bool {
        switch self {
        case .aurora, .orbit, .ps3, .winter: true
        case .standard, .ios3: false
        }
    }

    /// The classic theme keeps its own blue without overwriting the saved accent.
    func accent(_ saved: AppAccent) -> AppAccent {
        return self == .ios3 ? .blue : saved
    }
}

// MARK: - App Visual Theme Key

private struct AppVisualThemeKey: EnvironmentKey {
    static let defaultValue = AppVisualTheme.standard
}

// MARK: - App Tab Is Active Key

private struct AppTabIsActiveKey: EnvironmentKey { static let defaultValue = true }

// MARK: - Environment Values

extension EnvironmentValues {

    // MARK: - Properties

    var appTabIsActive: Bool {
        get { self[AppTabIsActiveKey.self] }
        set { self[AppTabIsActiveKey.self] = newValue }
    }
    var appVisualTheme: AppVisualTheme {
        get { self[AppVisualThemeKey.self] }
        set { self[AppVisualThemeKey.self] = newValue }
    }
}
