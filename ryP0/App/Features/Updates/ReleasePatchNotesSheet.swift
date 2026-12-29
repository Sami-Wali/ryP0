import SwiftUI

// MARK: - Release Patch Notes Sheet

struct ReleasePatchNotesSheet: View {

    // MARK: - Dependencies and State

    let entry: ReleaseFeedEntry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appVisualTheme) private var visualTheme

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.app.name).font(.title2.bold())
                        Text("\(entry.version.displayVersion) · \(VersionChannel(entry.version.releaseChannel).title)")
                            .font(.subheadline.weight(.semibold))
                        Text(entry.publishedAt, style: .date)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    AppMarkdownText(entry.patchNotes ?? String(localized: "No patch notes provided"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(visualTheme == .ios3 ? 16 : 0)
                .background { if visualTheme == .ios3 { AppCardSurface(cornerRadius: 10) } }
                .padding(visualTheme == .ios3 ? 16 : 20)
            }
            .modifier(AppThemedScreen())
            .navigationTitle("Patch Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if visualTheme == .ios3 {
                        appButton { dismiss() } label: { Text("Done").modifier(AppToolbarLabel()) }
                            .buttonStyle(.plain)
                    } else {
                        appButton("Done") { dismiss() }
                    }
                }
                .appToolbarBackground(visualTheme)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
