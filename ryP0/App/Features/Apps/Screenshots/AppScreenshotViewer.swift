import SwiftUI

// MARK: - App Screenshot Viewer

struct AppScreenshotViewer: View {

    // MARK: - Dependencies and State

    let images: [AppScreenshot]
    let client: AppScreenshotClient
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String
    @State private var artwork: [String: CachedAppScreenshot] = [:]
    @State private var failed = Set<String>()
    @State private var revision = 0

    // MARK: - Initialization

    init(images: [AppScreenshot], selected: String, client: AppScreenshotClient = .shared) {
        self.images = images; self.client = client
        _selection = State(initialValue: selected)
    }

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            TabView(selection: $selection) {
                ForEach(images) { image in
                    page(image)
                        .tag(image.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(.black)
            .navigationTitle("\((images.firstIndex { $0.id == selection } ?? 0) + 1) of \(images.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    appButton("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: .ryp0CacheCleared)) { _ in
            artwork.removeAll(); failed.removeAll(); revision += 1
        }
        .task(id: "\(selection)|\(revision)") {
            // Page-style TabView may prepare off-screen pages before their view
            // tasks run. Load the selected page from the stable viewer instead.
            guard artwork[selection] == nil, let image = images.first(where: { $0.id == selection }) else { return }
            let loaded = await client.image(for: image)
            guard !Task.isCancelled else { return }
            if let loaded { artwork[image.id] = loaded }
            else { failed.insert(image.id) }
        }
    }

    // MARK: - Supporting Views and Actions

    private func page(_ image: AppScreenshot) -> some View {
        Group {
            if let cached = artwork[image.id] {
                Image(uiImage: cached.image).resizable().scaledToFit().padding(12)
                    .accessibilityLabel("App screenshot")
            } else if failed.contains(image.id) {
                Label("Image unavailable", systemImage: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView().accessibilityLabel("Loading screenshot")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
