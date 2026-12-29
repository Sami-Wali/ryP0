import SwiftUI
import UIKit

// MARK: - Onboarding Setup Screen

/// First-time onboarding / setup screen.
/// - Full-screen layout (no slide window / sheet styling).
/// - Non-scrollable, perfectly fitted viewport.
/// - Dynamic accent color integration.
/// - Liquid glass back button.
/// - Accurate App Store for Sideloaders branding.
/// - Liquid glass back button and skip button.
struct OnboardingSetupScreen: View {

    // MARK: - Dependencies and State

    @Binding var isCompleted: Bool
    var showsWelcome: Bool = true
    var initialContainer: OnboardingContainerOption? = nil

    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    @AppStorage(InstallerAvailability.setupContainerPreferenceKey) private var savedContainer = "liveContainer"
    @Environment(\.openURL) private var openURL

    @State private var step: Int
    @State private var selectedContainer: OnboardingContainerOption?
    @State private var openedShortcutFor: OnboardingContainerOption?
    @State private var confirmedShortcutFor: OnboardingContainerOption?
    @State private var shortcutLinkFailed = false

    // MARK: - Initialization

    init(
        isCompleted: Binding<Bool>,
        showsWelcome: Bool = true,
        initialContainer: OnboardingContainerOption? = nil
    ) {
        self._isCompleted = isCompleted
        self.showsWelcome = showsWelcome
        self.initialContainer = initialContainer
        self._step = State(initialValue: showsWelcome ? 0 : 1)
        self._selectedContainer = State(initialValue: initialContainer)
    }

    private var accentColor: Color {
        if let selectedContainer {
            return selectedContainer.themeColor
        }
        return (AppAccent(rawValue: accent) ?? .teal).color
    }

    // MARK: - View

    var body: some View {
        ZStack {
            // Full-screen ambient gradient backdrop
            OnboardingBackdrop(tint: accentColor)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top navigation bar with liquid glass back button (NO 'X' button anywhere)
                topNavigationBar
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                Spacer(minLength: 4)

                // Main step content (non-scrollable)
                mainContent
                    .padding(.horizontal, 24)

                Spacer(minLength: 8)

                // Bottom action button
                bottomButtonSection
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: selectedContainer)
        .interactiveDismissDisabled(showsWelcome)
        .onChange(of: selectedContainer) { _, _ in
            openedShortcutFor = nil
            confirmedShortcutFor = nil
        }
        .alert("Could not open the shortcut link.", isPresented: $shortcutLinkFailed) {
            appButton("OK", role: .cancel) {}
        }
        .onAppear {
            detectCurrentContainerEnvironment()
        }
    }

    // MARK: - Liquid Glass Top Bar

    private var topNavigationBar: some View {
        HStack {
            if canGoBack {
                appButton {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                        handleBackNavigation()
                    }
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .modifier(AppGlassActionSurface(
                            tint: nil,
                            foreground: .primary,
                            fallbackFill: AnyShapeStyle(.ultraThinMaterial),
                            fallbackForeground: .primary,
                            shape: Circle()
                        ))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }

            Spacer()

            if showsWelcome {
                if step < 2 && !LiveContainerSession.current.isHosted {
                    appButton {
                        skipSetup()
                    } label: {
                        Text("Skip")
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .modifier(AppGlassActionSurface(
                                tint: nil,
                                foreground: .secondary,
                                fallbackFill: AnyShapeStyle(.ultraThinMaterial),
                                fallbackForeground: .secondary,
                                shape: Capsule()
                            ))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip")
                    .accessibilityIdentifier("onboarding.skip")
                }
            } else {
                appButton {
                    isCompleted = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 36, height: 36)
                        .modifier(AppGlassActionSurface(
                            tint: nil,
                            foreground: .primary,
                            fallbackFill: AnyShapeStyle(.ultraThinMaterial),
                            fallbackForeground: .primary,
                            shape: Circle()
                        ))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("onboarding.close")
            }
        }
        .frame(height: 44)
    }

    private var canGoBack: Bool {
        if showsWelcome {
            return step > 0
        } else {
            if step == 1 {
                return selectedContainer != nil
            }
            return step > 1
        }
    }

    private func skipSetup() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            isCompleted = true
        }
    }

    private func handleBackNavigation() {
        if showsWelcome {
            if step == 1 && selectedContainer != nil {
                selectedContainer = nil
            } else {
                step -= 1
            }
        } else {
            if step == 1 && selectedContainer != nil {
                selectedContainer = nil
            } else if step > 1 {
                step -= 1
            }
        }
    }

    // MARK: - Auto Detection

    private func detectCurrentContainerEnvironment() {
        guard showsWelcome else { return }
        if selectedContainer != nil { return }
        let session = LiveContainerSession.current
        if session.isHosted {
            if session.hostInstaller == .strata {
                selectedContainer = .strata
            } else if session.isZContainer {
                selectedContainer = .zContainer
            } else {
                selectedContainer = .liveContainer
            }
        }
    }

    // MARK: - Main Step Content (Non-Scrollable)

    @ViewBuilder
    private var mainContent: some View {
        switch step {
        case 0:
            welcomeStepView
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.96)),
                    removal: .opacity.combined(with: .scale(scale: 1.04))
                ))
        case 1:
            containerStepView
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.96)),
                    removal: .opacity.combined(with: .scale(scale: 1.04))
                ))
        default:
            finishStepView
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.96)),
                    removal: .opacity.combined(with: .scale(scale: 1.04))
                ))
        }
    }

    // MARK: - Step 0: Welcome (App Store for Sideloaders)

    private var welcomeStepView: some View {
        VStack(spacing: 16) {
            ZStack {
                OnboardingRingsView(tintColor: accentColor)

                // ryP0 app icon
                Image("ryp0-icon")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: accentColor.opacity(0.35), radius: 16, y: 8)
            }
            .frame(height: 200)

            VStack(spacing: 8) {
                Text("Welcome to ryP0")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("The App Store built for sideloaders. Browse sources, discover community apps, and install them into your container with one tap.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 16)
            }

            // Pill tag
            Text("Takes about 1 minute.")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(accentColor.opacity(0.12), in: Capsule())
                .padding(.top, 4)
        }
    }

    // MARK: - Step 1: Container Selection & Expand Logo

    private var containerStepView: some View {
        VStack(spacing: 16) {
            if let container = selectedContainer {
                expandedContainerHero(for: container)
            } else {
                unselectedContainerHero
                containerSelectionList
            }
        }
    }

    private var unselectedContainerHero: some View {
        VStack(spacing: 10) {
            ZStack {
                OnboardingRingsView(tintColor: accentColor)

                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 76, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .shadow(color: accentColor.opacity(0.35), radius: 14, y: 6)
            }
            .frame(height: 160)

            VStack(spacing: 4) {
                Text("Select Your Container")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("Choose which container you use to run sideloaded apps.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
        }
    }

    private var containerSelectionList: some View {
        VStack(spacing: 12) {
            ForEach(OnboardingContainerOption.allCases) { option in
                appButton {
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.74)) {
                        selectedContainer = option
                    }
                } label: {
                    HStack(spacing: 16) {
                        OnboardingContainerBadge(container: option, accentColor: accentColor, size: 50)

                        Text(option.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color(UIColor.tertiaryLabel))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .modifier(AppGlassActionSurface(
                        tint: option.themeColor.opacity(0.12),
                        foreground: .primary,
                        fallbackFill: AnyShapeStyle(Color(UIColor.secondarySystemBackground)),
                        fallbackForeground: .primary,
                        shape: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    ))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func expandedContainerHero(for container: OnboardingContainerOption) -> some View {
        VStack(spacing: 14) {
            ZStack {
                OnboardingRingsView(tintColor: accentColor)

                // Expanded Logo taking center stage in the hero
                OnboardingContainerBadge(container: container, accentColor: accentColor, size: 98)
                    .transition(.scale(scale: 0.65).combined(with: .opacity))
            }
            .frame(height: 180)

            VStack(spacing: 4) {
                Text(container.setupHeadline)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("The installer shortcut is only needed when ryP0 is running in the container you want to install into.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 16)
            }

            // Download Shortcut Button
            downloadShortcutButton(container: container, shortcutName: container.shortcutName)
                .padding(.top, 4)

            if confirmedShortcutFor == container {
                Label("Shortcut added", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(accentColor)
            } else {
                VStack(spacing: 8) {
                    if openedShortcutFor != container {
                        Text("Tap GET, then Add Shortcut in Shortcuts.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    appButton {
                        confirmedShortcutFor = container
                    } label: {
                        if openedShortcutFor == container {
                            Text("I added the shortcut")
                        } else {
                            Text("I already have this shortcut")
                        }
                    }
                    .font(.footnote.weight(.semibold))
                }
            }

            // Liquid glass button to choose different container
            appButton {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                    selectedContainer = nil
                }
            } label: {
                Text("Choose a different container")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .modifier(AppGlassActionSurface(
                        tint: nil,
                        foreground: .secondary,
                        fallbackFill: AnyShapeStyle(Color.primary.opacity(0.06)),
                        fallbackForeground: .secondary,
                        shape: Capsule()
                    ))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }

    private func downloadShortcutButton(container: OnboardingContainerOption, shortcutName: String) -> some View {
        appButton {
            triggerShortcutDownload(container: container)
        } label: {
            HStack(spacing: 12) {
                // Left badge: Apple Shortcuts symbol in squircle
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(accentColor.opacity(0.16))
                        .frame(width: 44, height: 44)

                    Image(systemName: "square.2.layers.3d")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                // Center text: clean non-wrapping title & subtitle
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installer Shortcut")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text(shortcutName)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .bold))
                    Text("GET")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(accentColor.opacity(0.16))
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .modifier(AppGlassActionSurface(
                tint: container.themeColor.opacity(0.18),
                foreground: .primary,
                fallbackFill: AnyShapeStyle(Color(UIColor.secondarySystemBackground)),
                fallbackForeground: .primary,
                shape: RoundedRectangle(cornerRadius: 18, style: .continuous)
            ))
        }
        .buttonStyle(.plain)
    }

    private func triggerShortcutDownload(container: OnboardingContainerOption) {
        guard let url = container.shortcutDownloadURL else {
            shortcutLinkFailed = true
            return
        }
        openedShortcutFor = nil
        confirmedShortcutFor = nil
        openURL(url) { accepted in
            guard selectedContainer == container else { return }
            if accepted { openedShortcutFor = container }
            else { shortcutLinkFailed = true }
        }

        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }

    // MARK: - Step 2: Setup Complete

    private var finishStepView: some View {
        let container = selectedContainer ?? .liveContainer

        return VStack(spacing: 20) {
            ZStack {
                OnboardingRingsView(tintColor: accentColor)

                // Overlapping badges
                ZStack {
                    // ryP0 app icon badge
                    Image("ryp0-icon")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Color.black.opacity(0.18), radius: 10, y: 5)
                        .offset(x: -22, y: -8)

                    // Container real app icon badge (no white border)
                    Image(container.imageName)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .shadow(color: Color.black.opacity(0.24), radius: 12, y: 6)
                        .offset(x: 22, y: 8)
                }
            }
            .frame(height: 200)

            VStack(spacing: 6) {
                Text("Setup Complete")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("ryP0 is ready to sideload directly into \(container.shortName).")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Bottom Primary Button

    @ViewBuilder
    private var bottomButtonSection: some View {
        if step != 1 || selectedContainer != nil {
            appButton {
                handleBottomButtonTap()
            } label: {
                HStack {
                    Spacer()
                    Text(bottomButtonTitle)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Spacer()
                }
                .frame(height: 52)
                .contentShape(Capsule())
                .modifier(AppGlassActionSurface(
                    tint: accentColor.opacity(0.85),
                    foreground: .white,
                    fallbackFill: AnyShapeStyle(accentColor),
                    fallbackForeground: .white,
                    shape: Capsule()
                ))
                .shadow(color: accentColor.opacity(0.35), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(!canAdvance)
            .opacity(canAdvance ? 1 : 0.45)
        }
    }

    private var canAdvance: Bool {
        guard step == 1 else { return true }
        guard let selectedContainer else { return false }
        return confirmedShortcutFor == selectedContainer
    }

    private var bottomButtonTitle: String {
        switch step {
        case 0:
            return String(localized: "Begin Setup")
        case 1:
            return String(localized: "Continue")
        default:
            return showsWelcome ? String(localized: "Start Exploring") : String(localized: "Done")
        }
    }

    private func handleBottomButtonTap() {
        guard canAdvance else { return }

        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()

        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            if step == 0 {
                step = 1
            } else if step == 1 {
                step = 2
            } else {
                savedContainer = (selectedContainer ?? .liveContainer).rawValue
                isCompleted = true
            }
        }
    }
}
