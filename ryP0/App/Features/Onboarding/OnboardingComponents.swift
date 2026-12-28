import SwiftUI
import UIKit

// MARK: - Onboarding Container Option

enum OnboardingContainerOption: String, CaseIterable, Identifiable {
    case liveContainer = "LiveContainer"
    case zContainer = "zContainer"
    case strata = "Strata"

    // MARK: - Properties

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liveContainer: String(localized: "LiveContainer")
        case .zContainer: String(localized: "zContainer")
        case .strata: String(localized: "Strata")
        }
    }

    var shortName: String {
        switch self {
        case .liveContainer: "LiveContainer"
        case .zContainer: "zContainer"
        case .strata: "Strata"
        }
    }

    var subtitle: String {
        switch self {
        case .liveContainer: String(localized: "Run apps with JIT support without jailbreak")
        case .zContainer: String(localized: "Fast, isolated sandboxed container runtime")
        case .strata: String(localized: "Run sideloaded apps in Strata")
        }
    }

    var setupHeadline: String {
        switch self {
        case .liveContainer: String(localized: "LiveContainer Setup")
        case .zContainer: String(localized: "zContainer Setup")
        case .strata: String(localized: "Strata Setup")
        }
    }

    var shortcutName: String {
        LocalIPAInstaller(rawValue: rawValue)?.shortcutName ?? rawValue
    }

    var shortcutDownloadURL: URL? {
        switch self {
        case .liveContainer:
            URL(string: "https://www.icloud.com/shortcuts/dbb45e5ffaa1449ca1b1252f59806662")
        case .zContainer:
            URL(string: "https://www.icloud.com/shortcuts/7f734e7880a444b5a5ebe7fb9442281f")
        case .strata:
            URL(string: "https://www.icloud.com/shortcuts/aa568e7a07c8411e815df6e414446a82")
        }
    }

    var imageName: String {
        switch self {
        case .liveContainer: "lc-icon"
        case .zContainer: "zc-icon"
        case .strata: "strata-icon"
        }
    }

    var themeColor: Color {
        switch self {
        case .liveContainer:
            // Electric Blue matching the LiveContainer icon
            return Color(red: 0.05, green: 0.48, blue: 0.98)
        case .zContainer:
            // Vibrant Pink / Magenta matching the zContainer icon
            return Color(red: 0.88, green: 0.22, blue: 0.62)
        case .strata:
            return Color(red: 0.12, green: 0.62, blue: 0.88)
        }
    }

    func gradientColors(accent: Color) -> [Color] {
        switch self {
        case .liveContainer:
            return [accent, accent.opacity(0.7)]
        case .zContainer:
            return [accent, Color(red: 0.15, green: 0.38, blue: 0.85)]
        case .strata:
            return [accent, Color(red: 0.20, green: 0.78, blue: 0.61)]
        }
    }
}

struct OnboardingBackdrop: View {
    let tint: Color

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)

            RadialGradient(colors: [tint.opacity(0.18), tint.opacity(0.04), .clear],
                           center: .top, startRadius: 40, endRadius: 440)

            RadialGradient(colors: [tint.opacity(0.08), .clear],
                           center: .bottom, startRadius: 20, endRadius: 320)
        }
    }
}

// MARK: - Onboarding Rings View

/// Concentric rings hero view matching the AltStore-style aesthetic, dynamic to the active accent color.
struct OnboardingRingsView: View {

    // MARK: - Properties

    var tintColor: Color

    // MARK: - View

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [tintColor.opacity(0.20), tintColor.opacity(0.05), .clear],
                center: .center,
                startRadius: 20,
                endRadius: 150
            )
            .frame(width: 300, height: 300)

            Circle()
                .stroke(tintColor.opacity(0.08), lineWidth: 1.5)
                .frame(width: 290, height: 290)

            Circle()
                .stroke(tintColor.opacity(0.14), lineWidth: 1.5)
                .frame(width: 220, height: 220)

            Circle()
                .stroke(tintColor.opacity(0.24), lineWidth: 1.5)
                .frame(width: 155, height: 155)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Onboarding Container Badge

/// Container logo badge that smoothly scales between compact card and large hero.
struct OnboardingContainerBadge: View {

    // MARK: - Properties

    let container: OnboardingContainerOption
    let accentColor: Color
    var size: CGFloat = 92

    // MARK: - View

    var body: some View {
        Image(container.imageName)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.223, style: .continuous))
            .shadow(color: container.themeColor.opacity(0.28), radius: size * 0.14, y: size * 0.07)
    }
}
