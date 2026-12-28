import XCTest
import SwiftUI
@testable import ryP0

final class InstallerAppearanceTests: XCTestCase {
    @MainActor func testOriginalArtworkAndColoredSymbolsAreBundledForEveryInstaller() throws {
        for installer in LocalIPAInstaller.allCases {
            let original = try XCTUnwrap(MenuIcons.icon(for: installer, style: .original), installer.rawValue)
            let colored = try XCTUnwrap(MenuIcons.icon(for: installer, style: .colored), installer.rawValue)
            XCTAssertEqual(original.renderingMode, .alwaysOriginal)
            XCTAssertEqual(colored.renderingMode, .alwaysTemplate)
            XCTAssertEqual(original.size, CGSize(width: 22, height: 22))
            XCTAssertEqual(colored.size, original.size)
            XCTAssertFalse(original === colored)
        }
        XCTAssertTrue(AppAccent.sakura.usesDarkForeground)
        XCTAssertEqual(AppAccent(rawValue: "FFB7C5"), .sakura)
    }

    @MainActor func testInstallerIconChoicesRenderDistinctArtwork() throws {
        let suite = "installer-icons-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var images: [Data] = []
        for style in InstallerIconStyle.allCases {
            defaults.set(style.rawValue, forKey: InstallerIconStyle.preferenceKey)
            let content = VStack(alignment: .leading, spacing: 12) {
                ForEach(LocalIPAInstaller.allCases) { installer in
                    InstallerActionLabel(installer: installer)
                }
            }
            .defaultAppStorage(defaults)
            .tint(AppAccent.sakura.color)
            .foregroundStyle(AppAccent.sakura.color)
            .padding(20).frame(width: 320).background(.black)
            let image = try XCTUnwrap(ImageRenderer(content: content).uiImage)
            images.append(try XCTUnwrap(image.pngData()))
            let attachment = XCTAttachment(image: image)
            attachment.name = "Installer icons — \(style.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertNotEqual(images[0], images[1])
    }

    @MainActor func testCompatibilityTilesRespectOriginalAndColoredPreference() throws {
        let suite = "compatibility-icons-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for style in InstallerIconStyle.allCases {
            defaults.set(style.rawValue, forKey: InstallerIconStyle.preferenceKey)
            let content = VStack {
                InstallerCompatibilitySection(tint: AppAccent.sakura.color)
            }
            .defaultAppStorage(defaults)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .padding(20).frame(width: 360).background(.black)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 3
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(try containsBlueOrGreenArtwork(XCTUnwrap(image.cgImage)), style == .original,
                           "Original preserves app colors; Colored must use the selected pink accent.")
            let attachment = XCTAttachment(image: image)
            attachment.name = "Compatibility tiles — \(style.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func containsBlueOrGreenArtwork(_ image: CGImage) throws -> Bool {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return stride(from: 0, to: pixels.count, by: 4).contains { index in
            let red = Int(pixels[index]), green = Int(pixels[index + 1]), blue = Int(pixels[index + 2])
            return pixels[index + 3] > 64 && (blue > red + 30 || green > red + 30)
        }
    }
}
