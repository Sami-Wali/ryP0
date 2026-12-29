import SwiftUI

/// These are supported integrations, independent of what is installed here.
struct InstallerCompatibilitySection: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(InstallerIconStyle.preferenceKey) private var iconStyle = InstallerIconStyle.colored.rawValue
    let tint: Color

    private let destinations: [LocalIPAInstaller] = [
        .altStore, .sideStore, .strata, .liveContainer,
        .zeus, .zContainer, .kagura, .trollStore,
        .feather
    ]

    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 240 : 140),
                                         alignment: .leading)], alignment: .leading, spacing: 18) {
                ForEach(destinations) { installer in
                    HStack(spacing: 10) {
                        ZStack {
                            if InstallerIconStyle(rawValue: iconStyle) == .original,
                               let artwork = MenuIcons.originalArtwork(for: installer) {
                                Image(uiImage: artwork)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(tint.opacity(0.12))
                                InstallerIcon(installer: installer).foregroundStyle(tint)
                            }
                        }
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityHidden(true)
                        Text(verbatim: installer.rawValue)
                            .font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings.compatibility.\(installer.rawValue)")
                }
            }
            .padding(.vertical, 8)
            Label("Other IPA installers via Download IPA and Share", systemImage: "square.and.arrow.up.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Compatible With")
        }
    }
}
