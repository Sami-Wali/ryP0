import SwiftUI

// MARK: - App Screenshot Section

struct AppScreenshotSection: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    let images: [AppScreenshot]
    var client: AppScreenshotClient = .shared
    @State private var preview: AppScreenshot?

    // MARK: - View

    var body: some View {
        Group {
            if !images.isEmpty {
                VStack(alignment: .leading, spacing: visualTheme == .ios3 ? 10 : 12) {
                    if visualTheme == .ios3 {
                        ClassicSectionTitle("Screenshots")
                    } else {
                        Text("Screenshots")
                            .font(.system(size: 20, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(Array(images.enumerated()), id: \.element.id) { index, screenshot in
                                appButton { preview = screenshot } label: {
                                    AppScreenshotArtwork(screenshot: screenshot, client: client)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Screenshot \(index + 1) of \(images.count)")
                                .accessibilityHint("Open full-screen preview")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
        .fullScreenCover(item: $preview) { selected in
            AppScreenshotViewer(images: images, selected: selected.id, client: client)
        }
    }
}
