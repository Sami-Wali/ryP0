import SwiftUI

// MARK: - Version Card

struct VersionCard<InstallOptions: View>: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    let version: AppVersion
    let dateText: String
    let isInstalling: Bool
    var installationAvailable: Bool = true
    var browserDownloadURL: URL? = nil
    @Environment(\.openURL) private var openURL
    let onDownload: () -> Void
    @ViewBuilder var installOptions: () -> InstallOptions
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var showingNotes = false
    @State private var showingFullVersion = false

    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }

    private var channel: VersionChannel { VersionChannel(version.releaseChannel) }
    private var channelColor: Color {
        if visualTheme == .ios3 { return ClassicPalette.blue }
        return switch channel {
        case .release: Color(red: 0.02, green: 0.83, blue: 0.93)
        case .beta, .alpha, .prerelease: .orange
        case .nightly: .purple
        case .tag: .blue
        case .actions: .indigo
        case .other: .secondary
        }
    }
    private var notes: String? {
        let text = version.localizedDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
    private var assetName: String? {
        let name = version.sourceAssetName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name?.isEmpty == false ? name : nil
    }
    private var bundleIdentifier: String? {
        let bundle = version.ipaBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        return bundle?.isEmpty == false ? bundle : nil
    }
    private var hasPackageIdentity: Bool { assetName != nil || bundleIdentifier != nil }
    private var hasDownload: Bool {
        installationAvailable && CatalogClient.secureURL(version.downloadURL) != nil
    }
    private var fileSizeText: String? {
        guard version.size > 0, version.size.isFinite, version.size < Double(Int64.max) else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(version.size), countStyle: .file)
    }

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                accessibleContent
            } else {
                compactContent
            }
            if showingNotes, let notes {
                Divider()
                AppMarkdownText(notes, font: .subheadline).foregroundStyle(.primary)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("version.patchNotes.content")
            }
        }
        .buttonStyle(.plain)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { AppCardSurface(cornerRadius: 26) }
        .overlay {
            RoundedRectangle(cornerRadius: visualTheme == .ios3 ? 10 : 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(visualTheme == .ios3 ? 0.045 : 0.12), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
    }

    // MARK: - Supporting Views and Actions

    private var compactContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                versionHeading.frame(maxWidth: .infinity, alignment: .leading)
                releaseMetadata
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
            }
            if hasPackageIdentity && hasDownload && notes == nil {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 14) {
                        sourceAssetLabel.frame(minWidth: 140, idealWidth: 140, maxWidth: .infinity, alignment: .leading)
                        actions.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        sourceAssetLabel
                        actions
                    }
                }
            } else {
                sourceAssetLabel
                actions
            }
        }
    }

    private var accessibleContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            versionTitle.textSelection(.enabled)
            channelBadge
            sourceAssetLabel
            releaseMetadata
            downloadButtons
            if notes != nil {
                notesButton.frame(maxWidth: .infinity, alignment: layoutDirection == .leftToRight ? .leading : .trailing)
            }
        }
    }

    private var versionTitle: some View {
        Text(version.displayVersion)
            .font(.title3.weight(.bold))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var versionHeading: some View {
        let layout = showingFullVersion
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            appButton {
                toggleFullVersion()
            } label: {
                versionTitle
                    .lineLimit(showingFullVersion ? nil : 1)
                    .minimumScaleFactor(showingFullVersion ? 1 : 0.7)
                    .truncationMode(.middle)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(version.displayVersion)
            .accessibilityHint(showingFullVersion ? "Collapse version name" : "Show full version name")
            .accessibilityValue(showingFullVersion ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("version.name.button")
            .accessibilityAction { toggleFullVersion() }
            channelBadge
        }
    }

    private func toggleFullVersion() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { showingFullVersion.toggle() }
    }

    @ViewBuilder private var sourceAssetLabel: some View {
        if hasPackageIdentity {
            VStack(alignment: .leading, spacing: 6) {
                if let assetName {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if !dynamicTypeSize.isAccessibilitySize {
                            Image(systemName: "shippingbox")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        Text(assetName)
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .truncationMode(.middle)
                            .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.85)
                            .textSelection(.enabled)
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("version.package.name")
                }
                if let bundleIdentifier {
                    Text(bundleIdentifier)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("version.package.bundleIdentifier")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var actions: some View {
        if hasDownload || notes != nil {
            HStack(spacing: 10) {
                if notes != nil {
                    notesButton
                        .environment(\.layoutDirection, layoutDirection)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if hasDownload {
                    downloadButtons.fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .environment(\.layoutDirection, notes != nil ? .leftToRight : layoutDirection)
        }
    }

    @ViewBuilder private var notesButton: some View {
        if notes != nil {
            appButton {
                toggleNotes()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                    Text("Patch Note")
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: showingNotes ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.tint)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(showingNotes ? "Hide patch notes" : "Show patch notes")
            .accessibilityValue(showingNotes ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("version.patchNotes.button")
            .accessibilityAction { toggleNotes() }
        }
    }

    private func toggleNotes() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { showingNotes.toggle() }
    }

    @ViewBuilder private var downloadButtons: some View {
        if let url = CatalogClient.secureURL(version.downloadURL), installationAvailable {
            // Keep Share physically to the left of Install in both UI directions.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ShareLink(item: browserDownloadURL ?? url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.title3.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .modifier(VersionCardActionSurface(accent: selectedAccent, isPrimary: false, shape: Circle()))
                }
                .modifier(NativeControlSound())
                .accessibilityLabel("Share version \(version.displayVersion)")
                .accessibilityIdentifier("version.share.button")
                if let browserDownloadURL {
                    appButton("Open in Safari", systemImage: "safari") { openURL(browserDownloadURL) }
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .modifier(VersionCardActionSurface(accent: selectedAccent, isPrimary: true, shape: Capsule()))
                        .accessibilityHint("Downloads open in Safari and are not saved in ryP0.")
                        .accessibilityAction { openURL(browserDownloadURL) }
                        .accessibilityIdentifier("version.browserDownload.button")
                } else {
                Menu {
                    if let minimum = version.minOSVersion, !minimum.isEmpty {
                        Text("Requires iOS \(minimum)+")
                    }
                    appButton(verbatim: version.packageDownloadTitle, systemImage: "arrow.down.circle") { onDownload() }
                    installOptions()
                } label: {
                    HStack(spacing: 9) {
                        if isInstalling {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.title3.weight(.semibold))
                        }
                        Text("Install")
                    }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .modifier(VersionCardActionSurface(accent: selectedAccent, isPrimary: true, shape: Capsule()))
                }
                .modifier(NativeControlSound())
                .environment(\.layoutDirection, layoutDirection)
                .disabled(isInstalling)
                .accessibilityLabel("Install version \(version.displayVersion)")
                .accessibilityIdentifier("version.install.button")
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var channelBadge: some View {
        Text(channel.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(channelColor)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(channelColor.opacity(0.14), in: Capsule())
            .overlay { Capsule().strokeBorder(channelColor.opacity(0.22), lineWidth: 0.75) }
            .fixedSize()
    }

    private var releaseMetadata: some View {
        Text([dateText, fileSizeText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct VersionCardActionSurface<Surface: InsettableShape>: ViewModifier {
    @Environment(\.appVisualTheme) private var visualTheme
    let accent: AppAccent
    let isPrimary: Bool
    let shape: Surface

    func body(content: Content) -> some View {
        content
            .background {
                if visualTheme != .ios3 {
                    shape.fill(accent.color.opacity(isPrimary ? 0.65 : 0.10))
                }
            }
            .modifier(AppGlassActionSurface(
                tint: accent.color.opacity(isPrimary ? 0.55 : 0.08),
                foreground: isPrimary ? .white : accent.color,
                fallbackFill: AnyShapeStyle(accent.color.opacity(isPrimary ? 0.85 : 0.10)),
                fallbackForeground: isPrimary ? .white : accent.color,
                shape: shape
            ))
            .overlay {
                if visualTheme != .ios3 {
                    shape.strokeBorder(accent.color.opacity(isPrimary ? 0.80 : 0.18), lineWidth: 1)
                }
            }
    }
}
