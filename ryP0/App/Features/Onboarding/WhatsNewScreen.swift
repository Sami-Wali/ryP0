import SwiftUI
import UIKit

struct WhatsNewScreen: View {
    static let release = "2.4"
    static let seenPreferenceKey = "ryp0.hasSeenWhatsNew\(release.replacingOccurrences(of: ".", with: ""))"

    static var isCurrentRelease: Bool {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return version?.split(separator: ".").prefix(2).joined(separator: ".") == release
    }

    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .appearance

    private enum Page: Int, CaseIterable {
        case appearance, containers

        var accent: AppAccent { self == .appearance ? .sakura : .cyan }
    }

    var body: some View {
        VStack(spacing: 12) {
            navigationBar
            GeometryReader { geometry in
                ScrollView {
                    pageContent
                        .frame(minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(page)
                .transition(.opacity)
            }
            footer
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { OnboardingBackdrop(tint: page.accent.color).ignoresSafeArea() }
        .environment(\.appVisualTheme, .standard)
        .interactiveDismissDisabled()
    }

    private var navigationBar: some View {
        HStack {
            if page == .containers {
                Button { show(.appearance) } label: {
                    Image(systemName: "chevron.backward")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .modifier(AppGlassActionSurface(fallbackFill: AnyShapeStyle(.ultraThinMaterial),
                                                        fallbackForeground: .primary, shape: Circle()))
                }
                .accessibilityLabel("Back")
                .accessibilityIdentifier("whats-new.back")
            }

            Spacer()

            Button(action: onFinish) {
                Text("Skip")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .modifier(AppGlassActionSurface(fallbackFill: AnyShapeStyle(.ultraThinMaterial),
                                                    fallbackForeground: .primary, shape: Capsule()))
            }
            .accessibilityIdentifier("whats-new.skip")
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
    }

    private var pageContent: some View {
        VStack(spacing: 18) {
            if page == .appearance { appearanceArtwork } else { containersArtwork }

            VStack(spacing: 6) {
                Text("What's New in \(Self.release)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(0.7))

                Text(page == .appearance ? LocalizedStringKey("A New Look") : "Apps and Updates")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            .multilineTextAlignment(.center)

            VStack(spacing: 10) {
                if page == .appearance {
                    featureRow("Winter",
                               subtitle: "Snow settles on cards and category tabs. Swipe the category bar or press and hold a card to shake it off.",
                               icon: "snowflake", tint: .cyan)
                    featureRow("Background Music",
                               subtitle: "Import an MP3 from Sound settings to play while you browse.",
                               icon: "music.note", tint: .purple)
                    featureRow("Sakura", subtitle: "A soft pink accent for your theme.",
                               icon: "paintpalette.fill", tint: .sakura)
                    if let issues = URL(string: "https://github.com/Sami-Wali/ryP0/issues/new") {
                        Link("Report a problem with snow or music", destination: issues)
                            .font(.footnote.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .frame(minHeight: 44)
                    }
                } else {
                    featureRow("Strata and Kagura", subtitle: "Install apps and track updates in either container.",
                               icon: "shippingbox.fill", tint: .cyan)
                    featureRow("Unified Catalog", subtitle: "Choose which sources to browse together in one list.",
                               icon: "square.stack.3d.up.fill", tint: .purple)
                    featureRow("Prefer TIPA", subtitle: "Choose TIPA by default when both IPA and TIPA are available.",
                               icon: "doc.zipper", tint: .teal)
                    featureRow("Smoother Browsing", subtitle: "Cards reuse app details and icons as you scroll, search, and switch tabs.",
                               icon: "bolt.fill", tint: .blue)
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private var appearanceArtwork: some View {
        ZStack {
            OnboardingRingsView(tintColor: AppAccent.sakura.color)
                .scaleEffect(0.8)

            let card = RoundedRectangle(cornerRadius: 26)
            WinterBackground(phase: 0)
                .overlay {
                    Image(systemName: "snowflake")
                        .font(.system(size: 51, weight: .medium))
                        .foregroundStyle(.white)
                        .shadow(color: .cyan.opacity(0.45), radius: 14)
                }
                .frame(width: 212, height: 140)
                .clipShape(card)
                .overlay(card.strokeBorder(.white.opacity(0.16)))
                .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(AppAccent.sakura.color.gradient)
                        .overlay(Circle().strokeBorder(.white.opacity(0.65), lineWidth: 2))
                        .frame(width: 56, height: 56)
                        .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
                        .alignmentGuide(.trailing) { $0[HorizontalAlignment.center] }
                        .alignmentGuide(.bottom) { $0[VerticalAlignment.center] + 6 }
                }
        }
        .frame(height: 184)
        .accessibilityHidden(true)
    }

    private var containersArtwork: some View {
        HStack(alignment: .top, spacing: 24) {
            containerTile(.strata)
            containerTile(.kagura)
        }
        .frame(minHeight: 164)
        .padding(.vertical, 10)
        .background {
            OnboardingRingsView(tintColor: AppAccent.cyan.color)
                .scaleEffect(0.8)
                .accessibilityHidden(true)
        }
    }

    private func containerTile(_ installer: LocalIPAInstaller) -> some View {
        VStack(spacing: 9) {
            if let image = MenuIcons.originalArtwork(for: installer) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 19))
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 5)
                    .accessibilityHidden(true)
            }
            Text(verbatim: installer.rawValue)
                .font(.headline)
                .multilineTextAlignment(.center)
        }
        .frame(minWidth: 94)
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
        VStack(spacing: 16) {
            HStack(spacing: 6) {
                ForEach(Page.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item == page ? page.accent.color : Color.secondary.opacity(0.25))
                        .frame(width: item == page ? 20 : 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Page \(page.rawValue + 1) of \(Page.allCases.count)"))

            Button {
                if page == .appearance { show(.containers) } else { onFinish() }
            } label: {
                Text(page == .appearance ? LocalizedStringKey("Continue") : "Done")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .modifier(AppGlassActionSurface(tint: page.accent.color.opacity(0.85),
                                                    foreground: page.accent.foreground,
                                                    fallbackFill: AnyShapeStyle(page.accent.color),
                                                    fallbackForeground: page.accent.foreground, shape: Capsule()))
                    .shadow(color: page.accent.color.opacity(0.35), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("whats-new.next")
        }
    }

    private func show(_ next: Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            page = next
        }
    }
}
