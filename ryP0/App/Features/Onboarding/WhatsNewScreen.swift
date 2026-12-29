import SwiftUI

struct WhatsNewScreen: View {
    static let release = "2.4"
    static let seenPreferenceKey = "ryp0.hasSeenWhatsNew\(release.replacingOccurrences(of: ".", with: ""))"

    static var isCurrentRelease: Bool {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return version?.split(separator: ".").prefix(2).joined(separator: ".") == release
    }

    let onFinish: () -> Void

    private let accent = AppAccent.purple

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geometry in
                ScrollView {
                    pageContent
                        .frame(minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            footer
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { OnboardingBackdrop(tint: accent.color).ignoresSafeArea() }
        .environment(\.appVisualTheme, .standard)
        .interactiveDismissDisabled()
    }

    private var pageContent: some View {
        VStack(spacing: 18) {
            Image("ryp0-icon")
                .resizable()
                .scaledToFit()
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: accent.color.opacity(0.28), radius: 12, y: 5)
                .background {
                    OnboardingRingsView(tintColor: accent.color).scaleEffect(0.48)
                }
                .frame(height: 128)
                .accessibilityHidden(true)

            Text("What's New in \(Self.release)")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 10) {
                featureRow("Theme Previews", subtitle: "Swipe through themes in Appearance to preview backgrounds and icons.",
                           icon: "paintpalette.fill", tint: .purple)
                featureRow("Button and Download Sounds", subtitle: "Choose Default or PS3 button sounds. Hear when a download starts and finishes.",
                           icon: "waveform", tint: .rose)
                featureRow("GitHub in Settings", subtitle: "Sign in and see your GitHub photo and username at the top of Settings.",
                           icon: "person.crop.circle.fill", tint: .blue)
                featureRow("TIPA Badge", subtitle: "Look for the TrollStore icon next to the category when a TIPA file is available.",
                           icon: "tag.fill", tint: .teal)
                featureRow("Install with Feather", subtitle: "Send apps straight to Feather, then sign and install them there.",
                           icon: "square.and.arrow.down.fill", tint: .cyan)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private func featureRow(_ title: LocalizedStringKey, subtitle: LocalizedStringKey,
                            icon: String, tint: AppAccent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(tint.color.gradient, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(Color.primary.opacity(0.7))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        appButton(action: onFinish) {
            Text("Done")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .modifier(AppGlassActionSurface(tint: accent.color.opacity(0.85),
                                                foreground: accent.foreground,
                                                fallbackFill: AnyShapeStyle(accent.color),
                                                fallbackForeground: accent.foreground, shape: Capsule()))
                .shadow(color: accent.color.opacity(0.35), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("whats-new.done")
    }
}
