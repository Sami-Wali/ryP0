import SwiftUI

// MARK: - Release Update Card

struct ReleaseUpdateCard: View {

    // MARK: - Properties

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entry: ReleaseFeedEntry
    var source: RepositorySource? = nil
    var showsSource = false
    let onShowNotes: () -> Void

    private let cornerRadius: CGFloat = 26
    private var inset: CGFloat { visualTheme == .ios3 ? 12 : 14 }
    private var channel: VersionChannel { VersionChannel(entry.version.releaseChannel) }

    // MARK: - View

    var body: some View {
        VStack(spacing: 0) {
            releaseLink
            if entry.patchNotes != nil {
                Divider().padding(.horizontal, inset)
                notesButton
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(.rect(cornerRadius: visualTheme == .ios3 ? 10 : cornerRadius))
        .background {
            AppCardSurface(cornerRadius: cornerRadius)
                .overlay {
                    if visualTheme == .standard {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 0.75)
                    }
                }
        }
    }

    // MARK: - Release Summary

    private var releaseLink: some View {
        NavigationLink {
            AppDetailsScreen(app: entry.app, source: source)
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            appIcon
                            Spacer()
                            openIndicator
                        }
                        releaseSummary
                    }
                } else {
                    HStack(spacing: 12) {
                        appIcon
                        releaseSummary
                        openIndicator
                    }
                }
            }
            .foregroundStyle(.primary)
            .padding(inset)
            .contentShape(Rectangle())
        }
        .modifier(NativeControlSound())
        .buttonStyle(ReleaseCardPressStyle())
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityHint("Opens the app page")
    }

    private var appIcon: some View {
        AppIconView(url: entry.app.iconURL, size: visualTheme == .ios3 ? 46 : 54)
    }

    private var openIndicator: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .frame(width: 30, height: 30)
            .background(.primary.opacity(0.07), in: Circle())
            .accessibilityHidden(true)
    }

    private var releaseSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.app.name)
                .font(.headline.weight(.bold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            if showsSource, let source {
                Label(source.name, systemImage: "server.rack")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    versionLabel
                    channelBadge
                }
                VStack(alignment: .leading, spacing: 5) {
                    versionLabel
                    channelBadge
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "calendar")
                    .accessibilityHidden(true)
                Text(entry.publishedAt, style: .date)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var versionLabel: some View {
        Text(entry.version.displayVersion)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var channelStyle: (symbol: String, tint: Color) {
        switch channel {
        case .release: ("checkmark.seal.fill", .teal)
        case .nightly: ("moon.stars.fill", .purple)
        case .beta, .alpha, .prerelease: ("sparkles", .orange)
        case .tag: ("tag.fill", .blue)
        case .actions: ("hammer.fill", .indigo)
        case .other: ("circle.dotted", .secondary)
        }
    }

    private var channelBadge: some View {
        let style = channelStyle
        return HStack(spacing: 4) {
            Image(systemName: style.symbol)
                .foregroundStyle(style.tint)
                .accessibilityHidden(true)
            Text(channel.title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            Capsule()
                .fill(style.tint.opacity(0.13))
                .strokeBorder(style.tint.opacity(0.25), lineWidth: 0.75)
        }
    }

    private var notesButton: some View {
        appButton(action: onShowNotes) {
            HStack(spacing: 8) {
                Label("Patch Notes", systemImage: "doc.text")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, inset)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ReleaseCardPressStyle())
        .accessibilityLabel("Patch notes for \(entry.app.name), version \(entry.version.displayVersion)")
    }
}

private struct ReleaseCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .background {
                Rectangle()
                    .fill(.primary.opacity(configuration.isPressed ? 0.14 : 0))
                    .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
