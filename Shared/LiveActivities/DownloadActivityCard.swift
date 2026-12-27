import SwiftUI

// MARK: - Live Activity Card

struct DownloadActivityCard: View {
    // MARK: - Configuration

    let attributes: DownloadActivityAttributes
    let state: DownloadActivityAttributes.ContentState
    var isStale = false

    // MARK: - Appearance

    private var accent: Color {
        Color(red: attributes.red, green: attributes.green, blue: attributes.blue)
    }

    // MARK: - Accessibility

    private var accessibilityDescription: String {
        var parts: [String] = [attributes.name]
        if state.phase == .downloading && isStale {
            parts.append(String(localized: "Downloading in background"))
        } else {
            parts.append(state.status)
        }
        if state.expected > 0 {
            let receivedStr = ByteCountFormatter.string(fromByteCount: state.received, countStyle: .file)
            let expectedStr = ByteCountFormatter.string(fromByteCount: state.expected, countStyle: .file)
            parts.append("\(receivedStr) / \(expectedStr)")
        }
        if let fraction = state.fraction {
            let percentStr = NumberFormatter.localizedString(from: NSNumber(value: fraction), number: .percent)
            parts.append(percentStr)
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Card Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header: leading glyph container, title + status, and prominent trailing metric
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.15))
                        .frame(width: 40, height: 40)
                    Image(systemName: state.symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(attributes.name)
                        .font(.headline)
                        .lineLimit(1)

                    Text(state.phase == .downloading && isStale ? String(localized: "Downloading in background") : state.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(state.phase == .paused ? 2 : 1)
                }

                Spacer(minLength: 8)

                trailingHeaderView
            }

            // Body: progress bar and transferred bytes
            if state.phase.isActive {
                VStack(spacing: 6) {
                    Group {
                        if state.phase == .paused {
                            ProgressView(value: state.fraction ?? 0)
                        } else {
                            ProgressView(value: state.fraction)
                        }
                    }
                    .progressViewStyle(.linear)
                    .tint(accent)

                    HStack {
                        if state.expected > 0 {
                            Text("\(ByteCountFormatter.string(fromByteCount: state.received, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: state.expected, countStyle: .file))")
                        } else {
                            Text(ByteCountFormatter.string(fromByteCount: state.received, countStyle: .file))
                        }
                        Spacer()
                        if !attributes.version.isEmpty {
                            Text("v\(attributes.version)")
                        } else if let fraction = state.fraction {
                            Text(fraction, format: .percent.precision(.fractionLength(0)))
                        } else {
                            Text("Waiting for file size")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            } else if !attributes.version.isEmpty {
                HStack {
                    Text("Version \(attributes.version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if state.received > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: state.received, countStyle: .file))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }

    // MARK: - Status Accessory

    @ViewBuilder
    private var trailingHeaderView: some View {
        switch state.phase {
        case .downloading:
            if let fraction = state.fraction {
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(accent)
            }
        case .paused:
            Text(DownloadPhase.paused.title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.18), in: Capsule())
                .foregroundStyle(.secondary)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.red)
        case .queued, .cancelled:
            EmptyView()
        }
    }
}
