import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Components

extension LibraryFeatureTests {

    // MARK: - Test cases

    func testAccentLabelUsesContrastingForeground() {
        XCTAssertTrue(AppAccent.blue.usesDarkForeground)
        XCTAssertTrue(AppAccent.cyan.usesDarkForeground)
        XCTAssertTrue(AppAccent.teal.usesDarkForeground)
    }

    @MainActor func testSharedInstallerMenuIconsRetainTheCustomTemplateSymbols() throws {
        for icon in [MenuIcons.trollStore, MenuIcons.liveContainer, MenuIcons.zContainer, MenuIcons.altStore, MenuIcons.sideStore, MenuIcons.zeus, MenuIcons.feather] {
            let image = try XCTUnwrap(icon, "The user's installer asset must be included in the app")
            XCTAssertEqual(image.size, CGSize(width: 22, height: 22))
            XCTAssertEqual(image.renderingMode, .alwaysTemplate)
        }
    }

    @MainActor func testGitHubProjectIconUsesBundledAccentTemplate() throws {
        let image = try XCTUnwrap(MenuIcons.github, "The GitHub logo must be bundled in the app")
        XCTAssertEqual(image.size, CGSize(width: 22, height: 22))
        XCTAssertEqual(image.renderingMode, .alwaysTemplate)
        XCTAssertNotNil(image.cgImage)
    }

    @MainActor func testCommunityIconsUseBundledAccentTemplatesWithoutStretching() throws {
        for icon in [MenuIcons.discord, MenuIcons.youtube] {
            let image = try XCTUnwrap(icon, "Community logos must be bundled in both app variants")
            XCTAssertEqual(image.size, CGSize(width: 22, height: 22))
            XCTAssertEqual(image.renderingMode, .alwaysTemplate)
            let cgImage = try XCTUnwrap(image.cgImage)
            var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
            try pixels.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: cgImage.width, height: cgImage.height,
                    bitsPerComponent: 8, bytesPerRow: cgImage.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            }
            let alpha = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
            XCTAssertTrue(alpha.contains { $0 > 0 }, "The logo must not be empty")
            XCTAssertTrue(alpha.prefix(cgImage.width).allSatisfy { $0 == 0 },
                          "Wide logos must keep transparent vertical padding instead of being stretched square")
        }
    }

    @MainActor func testGlassActionSurfacesKeepExistingControlDimensions() {
        let labels = [
            AnyView(Text("Install").font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 15).padding(.vertical, 9).frame(minWidth: 74)),
            AnyView(Label("Install", systemImage: "arrow.down.circle.fill")
                .font(.subheadline.weight(.bold)).padding(.horizontal, 15).frame(minHeight: 44)),
            AnyView(Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold))
                .frame(width: 44, height: 44))
        ]
        for scheme: ColorScheme in [.light, .dark] {
            for label in labels {
                let baseline = UIHostingController(rootView: label.environment(\.colorScheme, scheme))
                    .sizeThatFits(in: CGSize(width: 180, height: 200))
                let glass = UIHostingController(rootView: label.modifier(AppGlassActionSurface(
                    tint: .teal.opacity(0.35), fallbackFill: AnyShapeStyle(Color.teal), shape: Capsule()
                )).environment(\.colorScheme, scheme))
                    .sizeThatFits(in: CGSize(width: 180, height: 200))
                XCTAssertEqual(glass.width, baseline.width, accuracy: 0.5)
                XCTAssertEqual(glass.height, baseline.height, accuracy: 0.5)
            }
        }
    }

    @MainActor func testPrimaryImportGlassButtonsKeepAccessibleSizesWhenDisabled() {
        for scheme: ColorScheme in [.light, .dark] {
            for title in ["Send Request", "Queue Private Import", "Extract & Review Apps"] {
                var sizes: [CGSize] = []
                for disabled in [false, true] {
                    let button = Button(title) {}
                        .modifier(AppGlassProminentButton())
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .disabled(disabled)
                        .environment(\.colorScheme, scheme)
                        .tint(.teal)
                    let size = UIHostingController(rootView: button)
                        .sizeThatFits(in: CGSize(width: 353, height: 200))
                    XCTAssertGreaterThanOrEqual(size.height, 44, title)
                    XCTAssertGreaterThanOrEqual(size.width, 44, title)
                    XCTAssertLessThanOrEqual(size.width, 353, title)
                    sizes.append(size)
                }
                XCTAssertEqual(sizes[0].width, sizes[1].width, accuracy: 0.5, title)
                XCTAssertEqual(sizes[0].height, sizes[1].height, accuracy: 0.5, title)
            }
        }
    }
}
