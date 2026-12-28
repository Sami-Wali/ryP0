import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Download Live Activity

struct DownloadLiveActivityWidget: Widget {
    // MARK: - Lock Screen and Dynamic Island

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            DownloadActivityCard(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color(uiColor: .secondarySystemBackground))
                .activitySystemActionForegroundColor(.primary)
                .widgetURL(context.attributes.downloadsURL)
        } dynamicIsland: { context in
            let accent = Color(red: context.attributes.red, green: context.attributes.green, blue: context.attributes.blue)

            return DynamicIsland {
                // Expanded Leading: visual anchor glyph
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.symbol)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    .padding(.leading, 4)
                }

                // Expanded Trailing: primary quantitative metric
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.phase.isActive, let fraction = context.state.fraction {
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(accent)
                            .padding(.trailing, 4)
                    } else {
                        Text(context.state.phase.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(context.state.phase == .failed ? Color.red : .secondary)
                            .padding(.trailing, 4)
                    }
                }

                // Expanded Bottom: App/IPA name, progress bar, and metrics
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.attributes.name)
                            .font(.headline)
                            .lineLimit(1)

                        if context.state.phase.isActive {
                            Group {
                                if context.state.phase == .paused {
                                    ProgressView(value: context.state.fraction ?? 0)
                                } else {
                                    ProgressView(value: context.state.fraction)
                                }
                            }
                            .progressViewStyle(.linear)
                            .tint(accent)

                            HStack {
                                if context.state.expected > 0 {
                                    Text("\(ByteCountFormatter.string(fromByteCount: context.state.received, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: context.state.expected, countStyle: .file))")
                                } else {
                                    Text(ByteCountFormatter.string(fromByteCount: context.state.received, countStyle: .file))
                                }
                                Spacer()
                                Text(context.state.status)
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        } else {
                            HStack {
                                Text(context.state.status)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !context.attributes.version.isEmpty {
                                    Text("v\(context.attributes.version)")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 6)
                }
            } compactLeading: {
                Image(systemName: context.state.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
            } compactTrailing: {
                compactProgress(context.state, accent: accent)
            } minimal: {
                minimalView(context.state, accent: accent)
            }
            .widgetURL(context.attributes.downloadsURL)
            .keylineTint(accent)
        }
    }

    // MARK: - Compact Progress

    @ViewBuilder
    private func compactProgress(_ state: DownloadActivityAttributes.ContentState, accent: Color) -> some View {
        if state.phase.isActive, let fraction = state.fraction {
            ProgressView(value: fraction)
                .progressViewStyle(.circular)
                .tint(accent)
        } else {
            Image(systemName: state.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
        }
    }

    // MARK: - Minimal Progress

    @ViewBuilder
    private func minimalView(_ state: DownloadActivityAttributes.ContentState, accent: Color) -> some View {
        if state.phase.isActive, let fraction = state.fraction {
            ProgressView(value: fraction)
                .progressViewStyle(.circular)
                .tint(accent)
        } else {
            Image(systemName: state.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
        }
    }
}
