import SwiftUI

// MARK: - App Icon View

struct AppIconView: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    let url: String?
    var size: CGFloat = 58
    var onIconLoaded: ((CachedAppIcon?) -> Void)? = nil
    var cache: IconImageCache = .shared

    @State private var loadedIcon: CachedAppIcon?
    @State private var loadedURL: String?
    @State private var cacheRevision = 0

    init(url: String?, size: CGFloat = 58, onIconLoaded: ((CachedAppIcon?) -> Void)? = nil,
         cache: IconImageCache = .shared) {
        self.url = url
        self.size = size
        self.onIconLoaded = onIconLoaded
        self.cache = cache
        // Seed recycled rows before layout. A warm image needs no state write
        // or placeholder-to-image transition in the first frame.
        _loadedIcon = State(initialValue: url.flatMap { cache.memoryIcon(for: $0) })
        _loadedURL = State(initialValue: url)
    }

    private var currentIcon: CachedAppIcon? {
        if loadedURL == url { return loadedIcon }
        return url.flatMap { cache.memoryIcon(for: $0) }
    }

    // MARK: - View

    var body: some View {
        Group {
            if let icon = currentIcon {
                Image(uiImage: icon.image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
                    .padding(size * 0.22)
                    .background(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(
            RoundedRectangle(
                cornerRadius: size * (visualTheme == .ios3 ? 0.20 : 0.25),
                style: .continuous
            )
        )
        .overlay {
            if visualTheme == .ios3 {
                let shape = RoundedRectangle(cornerRadius: size * 0.20, style: .continuous)
                shape.strokeBorder(.black.opacity(0.22), lineWidth: 0.75)
                Ellipse()
                    .fill(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 1.35, height: size * 0.80)
                    .offset(y: -size * 0.30)
                    .frame(width: size, height: size)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: .ryp0CacheCleared)) { _ in
            loadedIcon = nil
            loadedURL = nil
            onIconLoaded?(nil)
            cacheRevision += 1
        }
        .task(id: "\(url ?? "")|\(cacheRevision)") {
            guard let url, !url.isEmpty else {
                if loadedIcon != nil { loadedIcon = nil }
                if loadedURL != nil { loadedURL = nil }
                onIconLoaded?(nil)
                return
            }
            if loadedURL != url {
                loadedIcon = cache.memoryIcon(for: url)
                loadedURL = url
            }
            onIconLoaded?(loadedIcon)
            if let loadedIcon, loadedIcon.isFresh { return }
            if loadedIcon == nil {
                let saved = await cache.cachedIcon(for: url)
                guard !Task.isCancelled else { return }
                if let saved {
                    accept(saved, for: url)
                    if saved.isFresh { return }
                }
            }
            // Allow a fast fling to cancel offscreen requests. Memory and disk
            // hits above are still shown immediately, including stale artwork.
            do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
            let fresh = await cache.refreshedIcon(for: url)
            guard !Task.isCancelled else { return }
            if let fresh { accept(fresh, for: url) }
        }
    }

    // MARK: - Supporting Views and Actions

    private func accept(_ icon: CachedAppIcon, for url: String) {
        guard loadedURL != url || loadedIcon !== icon else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            loadedIcon = icon
            loadedURL = url
            onIconLoaded?(icon)
        }
    }
}
