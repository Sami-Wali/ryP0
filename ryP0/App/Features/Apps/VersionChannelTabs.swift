import SwiftUI

// MARK: - Version Channel Tabs

struct VersionChannelTabs: View {

    // MARK: - Dependencies and State

    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    @Environment(\.appVisualTheme) private var visualTheme
    let grouping: VersionChannelGrouping
    @Binding var selected: VersionChannel?

    // MARK: - View

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                tab(String(localized: "All"), count: grouping.allVersions.count, channel: nil)
                ForEach(grouping.channels) { channel in
                    tab(channel.title, count: grouping.count(for: channel), channel: channel)
                }
            }
        }
        .contentMargins(.vertical, 2, for: .scrollContent)
    }

    // MARK: - Supporting Views and Actions

    private func tab(_ title: String, count: Int, channel: VersionChannel?) -> some View {
        let isSelected = selected == channel
        return appButton {
            selected = channel
        } label: {
            if visualTheme == .ios3 {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 13)
                    .frame(minHeight: 44)
                    .foregroundStyle(isSelected ? .white : ClassicPalette.blue)
                    .background { ClassicButtonSurface(prominent: isSelected) }
            } else {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13).padding(.vertical, 5)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(isSelected ? AnyShapeStyle(.tint)
                            : visualTheme == .aurora ? AnyShapeStyle(AuroraPalette.surface)
                            : visualTheme == .orbit ? AnyShapeStyle(OrbitPalette.surface)
                            : visualTheme == .ps3 ? AnyShapeStyle(PS3Palette(accent: AppAccent(rawValue: accent) ?? .blue).surface)
                            : visualTheme == .winter ? AnyShapeStyle(WinterPalette.surface)
                            : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)), in: Capsule())
                .overlay { Capsule().strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.10)), lineWidth: 1.5) }
                .modifier(WinterSnowCollector(cornerRadius: 16, compact: true))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("details.version-channel.\(channel?.rawValue ?? "all")")
        .accessibilityLabel("\(title), \(count) versions")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
