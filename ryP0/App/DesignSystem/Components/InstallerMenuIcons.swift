import Foundation
import SwiftUI
import UIKit

// MARK: - Menu Icons

/// Reuse bundled template symbols with consistent sizing in native menus.
enum MenuIcons {
    static let ryP0 = load("ryP0-symbol")
    static let github = load("github-symbol")
    static let discord = load("discord-symbol")
    static let youtube = load("youtube-symbol")
    static let x = load("x-symbol")
    static let trollStore = load("trollstore-symbol")
    static let liveContainer = load("livecontainer-symbol")
    static let strata = load("strata-symbol")
    static let zContainer = load("zcontianer-symbol")
    static let kagura = load("kagura-symbol")
    static let altStore = load("altstore-symbol")
    static let sideStore = load("sidestore-symbol")
    static let zeus = load("Zeus-symbol")
    static let feather = load("feather-symbol")

    static func icon(for installer: LocalIPAInstaller, style: InstallerIconStyle = .colored) -> UIImage? {
        if style == .original { return originalIcons[installer] }
        return symbol(for: installer)
    }

    /// Full-resolution artwork for app tiles, separate from 22-point menu images.
    static func originalArtwork(for installer: LocalIPAInstaller) -> UIImage? {
        let name: String = switch installer {
        case .ryC0: "ryc0-icon"
        case .liveContainer: "lc-icon"
        case .strata: "strata-icon"
        case .zContainer: "zc-icon"
        case .kagura: "kagura-icon"
        case .trollStore: "trollstore-icon"
        case .altStore: "altstore-icon"
        case .sideStore: "sidestore-icon"
        case .zeus: "zeus-icon"
        case .feather: "feather-icon"
        }
        return UIImage(named: name)?.withRenderingMode(.alwaysOriginal)
    }

    private static let originalIcons: [LocalIPAInstaller: UIImage] = Dictionary(uniqueKeysWithValues:
        LocalIPAInstaller.allCases.compactMap { installer in
            prepare(originalArtwork(for: installer), renderingMode: .alwaysOriginal).map { (installer, $0) }
        })

    private static func symbol(for installer: LocalIPAInstaller) -> UIImage? {
        switch installer {
        case .ryC0: prepare(UIImage(systemName: "square.stack.3d.up"))
        case .trollStore: trollStore
        case .liveContainer: liveContainer
        case .strata: strata
        case .zContainer: zContainer
        case .kagura: kagura
        case .altStore: altStore
        case .sideStore: sideStore
        case .zeus: zeus
        case .feather: feather
        }
    }

    private static func load(_ name: String) -> UIImage? {
        prepare(UIImage(named: name))
    }

    private static func prepare(_ image: UIImage?, renderingMode: UIImage.RenderingMode = .alwaysTemplate) -> UIImage? {
        guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
        let size = CGSize(width: 22, height: 22)
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let rect = CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2,
                          width: fitted.width, height: fitted.height)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: rect)
        }.withRenderingMode(renderingMode)
    }
}

// MARK: - Installer Icon Appearance

enum InstallerIconStyle: String, CaseIterable, Identifiable {
    case original, colored

    static let preferenceKey = "ryp0.native.installer-icon-style"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: String(localized: "Original")
        case .colored: String(localized: "Colored")
        }
    }
}

struct InstallerIcon: View {
    let installer: LocalIPAInstaller
    @AppStorage(InstallerIconStyle.preferenceKey) private var style = InstallerIconStyle.colored.rawValue

    var body: some View {
        if let image = MenuIcons.icon(for: installer, style: InstallerIconStyle(rawValue: style) ?? .colored) {
            Image(uiImage: image)
        }
    }
}

// MARK: - Installer Action Label

/// Installer actions share the same bundled logo in menus and update buttons.
struct InstallerActionLabel: View {

    // MARK: - Properties

    let installer: LocalIPAInstaller
    var title: String? = nil

    // MARK: - View

    var body: some View {
        Label {
            Text(title ?? installer.title)
        } icon: {
            InstallerIcon(installer: installer)
        }
    }
}
