import SwiftUI
import UniformTypeIdentifiers

// MARK: - Installed App Notes Sheet

struct InstalledAppNotesSheet: View {

    // MARK: - Dependencies and State

    let candidate: InstalledUpdateCandidate
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appVisualTheme) private var visualTheme

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(candidate.app.name).font(.title2.bold())
                    Text("\(candidate.displayVersion) · \(candidate.channel.title)")
                        .font(.subheadline.weight(.semibold))
                    AppMarkdownText(candidate.version.localizedDescription ?? String(localized: "No patch notes provided"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .modifier(AppThemedScreen())
            .navigationTitle("Patch Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    appButton { dismiss() } label: { Text("Done").modifier(AppToolbarLabel()) }
                }
                .appToolbarBackground(visualTheme)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
