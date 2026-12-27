import SwiftUI

// MARK: - App Screenshot Artwork

struct AppScreenshotArtwork: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    let screenshot: AppScreenshot
    var client: AppScreenshotClient = .shared
    @State private var artwork: CachedAppScreenshot?
    @State private var loadedID: String?
    @State private var finished = false
    @State private var revision = 0

    private var image: UIImage? { loadedID == screenshot.id ? artwork?.image : nil }
    private var ratio: CGFloat {
        if let image { return image.size.width / max(1, image.size.height) }
        if let width = screenshot.width, let height = screenshot.height { return width / height }
        return 393.0 / 852.0
    }

    // MARK: - View

    var body: some View {
        content
        .frame(width: min(340, max(125, 270 * ratio)), height: 270)
        .background { AppCardSurface(cornerRadius: 16) }
        .clipShape(RoundedRectangle(cornerRadius: visualTheme == .ios3 ? 10 : 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: visualTheme == .ios3 ? 10 : 16)
                .strokeBorder(visualTheme == .ios3 ? ClassicPalette.border : .primary.opacity(0.08), lineWidth: 0.5)
        }
        .onReceive(NotificationCenter.default.publisher(for: .ryp0CacheCleared)) { _ in
            artwork = nil; loadedID = nil; finished = false; revision += 1
        }
        .task(id: "\(screenshot.id)|\(revision)") {
            finished = false
            artwork = nil
            loadedID = screenshot.id
            let loaded = await client.image(for: screenshot)
            guard !Task.isCancelled else { return }
            artwork = loaded
            finished = true
        }
    }

    // MARK: - Supporting Views and Actions

    @ViewBuilder private var content: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFit()
                .accessibilityLabel("App screenshot")
        } else if finished && loadedID == screenshot.id {
            VStack(spacing: 8) {
                Image(systemName: "photo")
                Text("Image unavailable").font(.caption)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Loading screenshot")
        }
    }
}
