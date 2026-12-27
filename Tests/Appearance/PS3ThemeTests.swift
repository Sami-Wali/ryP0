import XCTest
import SwiftUI
import UIKit
@testable import ryP0

// MARK: - PS3 Theme Tests

final class PS3ThemeTests: XCTestCase {

    // MARK: - Test cases

    func testExistingAppearancePreferencesKeepTheirPersistedRawValues() {
        let persisted: [(AppAppearance, Int)] = [
            (.system, 0), (.light, 1), (.dark, 2), (.aurora, 3), (.ios3, 4), (.orbit, 5)
        ]
        for (appearance, rawValue) in persisted {
            XCTAssertEqual(appearance.rawValue, rawValue)
            XCTAssertEqual(AppAppearance(rawValue: rawValue), appearance)
        }
        XCTAssertEqual(AppAppearance.ps3.rawValue, 6)
        XCTAssertEqual(AppAppearance.ps3.title, "PS3")
        XCTAssertEqual(AppAppearance.ps3.colorScheme, .dark)
        XCTAssertEqual(AppAppearance.ps3.visualTheme, .ps3)
    }

    func testUnavailableAppearancePreferencesFallBackToSystem() {
        XCTAssertEqual(AppAppearance.allCases.map(\.rawValue), [0, 1, 2, 3, 4, 5, 6, 8])
        for rawValue in [-1, 9] {
            XCTAssertNil(AppAppearance(rawValue: rawValue))
            XCTAssertEqual(AppAppearance(storedValue: rawValue), .system)
        }
    }

    func testRetiredSakuraThemeUsesLightAppearanceWithSavedAccent() {
        let appearance = AppAppearance(storedValue: 7)
        XCTAssertEqual(appearance, .light)
        XCTAssertEqual(appearance.colorScheme, .light)
        XCTAssertFalse(appearance.visualTheme.usesCustomCanvas)
        XCTAssertTrue(AppAccent.allCases.contains(.sakura))
        XCTAssertEqual(appearance.visualTheme.accent(.sakura).rawValue, "FFB7C5")
    }

    func testSpaceGrayAndGoldPreserveExistingAccentPreferences() {
        let persisted: [(AppAccent, String, String)] = [
            (.blue, "007AFF", "Blue"), (.purple, "AF52DE", "Purple"),
            (.cyan, "32ADE6", "Cyan"), (.red, "FF3B30", "Red"),
            (.rose, "FF2D55", "Rose"), (.teal, "38B1A4", "Teal")
        ]
        for (accent, value, title) in persisted {
            XCTAssertEqual(accent.rawValue, value)
            XCTAssertEqual(AppAccent(rawValue: value), accent)
            XCTAssertEqual(accent.title, title)
        }
        XCTAssertEqual(AppAccent.spaceGray.rawValue, "8E8E93")
        XCTAssertEqual(AppAccent.spaceGray.title, "Space Gray")
        XCTAssertEqual(AppAccent.gold.rawValue, "D4AF37")
        XCTAssertEqual(AppAccent.gold.title, "Gold")
        XCTAssertEqual(AppAccent.allCases.count, 9)
        XCTAssertEqual(Set(AppAccent.allCases.map(\.rawValue)).count, 9)
    }

    @MainActor func testAccentMenuSwatchesKeepOriginalColorsCircularTransparencyAndCachedImages() throws {
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppAccent.allCases.count, 9)
        for accent in AppAccent.allCases {
            defaults.set(accent.rawValue, forKey: "ryp0.native.accent")
            let image = accent.menuSwatch
            XCTAssertTrue(image === accent.menuSwatch, "Menu artwork should reuse its cached UIImage.")
            XCTAssertEqual(image.renderingMode, .alwaysOriginal,
                           "The native menu must not retint every swatch to the selected accent.")
            XCTAssertEqual(image.size, CGSize(width: 16, height: 16))
            let source = try XCTUnwrap(image.cgImage)
            let pixels = try rgba(image)
            func pixel(at point: CGPoint) -> [UInt8] {
                let x = min(source.width - 1, max(0, Int(point.x * CGFloat(source.width) / 16)))
                let y = min(source.height - 1, max(0, Int(point.y * CGFloat(source.height) / 16)))
                let index = (y * source.width + x) * 4
                return Array(pixels[index..<(index + 4)])
            }
            let value = try XCTUnwrap(Int(accent.rawValue, radix: 16))
            let expected = [(value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff]
            let center = pixel(at: CGPoint(x: 8, y: 8))
            for channel in 0..<3 {
                XCTAssertEqual(Double(center[channel]), Double(expected[channel]), accuracy: 2,
                               "\(accent.title)'s center pixel should match its persisted sRGB hex color.")
            }
            XCTAssertEqual(center[3], 255)
            for point in [CGPoint(x: 0, y: 0), CGPoint(x: 15.5, y: 0.5),
                          CGPoint(x: 0.5, y: 15.5), CGPoint(x: 15.5, y: 15.5),
                          CGPoint(x: 0.5, y: 8), CGPoint(x: 15.5, y: 8),
                          CGPoint(x: 2, y: 2), CGPoint(x: 14, y: 2)] {
                XCTAssertEqual(pixel(at: point)[3], 0,
                               "The 14-point circle needs transparent corners and its one-point inset, not square artwork.")
            }
            for point in [CGPoint(x: 8, y: 2), CGPoint(x: 8, y: 13)] {
                XCTAssertEqual(pixel(at: point)[3], 255)
            }
            for point in [CGPoint(x: 8, y: 1.5), CGPoint(x: 8, y: 14.5)] {
                XCTAssertGreaterThan(pixel(at: point)[3], 128,
                                     "The circle must occupy its intended 14-point diameter at every renderer scale.")
            }
            XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), accent.rawValue)
            XCTAssertEqual(AppAccent(rawValue: try XCTUnwrap(defaults.string(forKey: "ryp0.native.accent"))), accent)
            XCTAssertEqual(defaults.integer(forKey: "ryp0.native.appearance"), AppAppearance.ps3.rawValue)
        }
    }


    func testPS3PreferenceRoundTripsWithoutChangingSavedAccent() throws {
        let suite = "ryp0-ps3-preference-test-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for accent in AppAccent.allCases {
            defaults.set(accent.rawValue, forKey: "ryp0.native.accent")
            defaults.set(AppAppearance.ps3.rawValue, forKey: "ryp0.native.appearance")
            let restored = try XCTUnwrap(AppAppearance(rawValue: defaults.integer(forKey: "ryp0.native.appearance")))
            XCTAssertEqual(restored, .ps3)
            XCTAssertEqual(restored.visualTheme.accent(accent), accent)
            XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), accent.rawValue)
        }
    }

    func testRibbonFrameIsDeterministicButChangesAsItTurns() {
        let size = CGSize(width: 393, height: 852)
        let first = PS3RibbonGeometry.frame(size: size, phase: 0)
        XCTAssertEqual(first, PS3RibbonGeometry.frame(size: size, phase: 0))
        XCTAssertNotEqual(first, PS3RibbonGeometry.frame(size: size, phase: 4))
        XCTAssertEqual(first.ribbons.count, 3)
        for ribbon in first.ribbons {
            for line in [ribbon.upper, ribbon.lower, ribbon.crease, ribbon.highlight] {
                XCTAssertEqual(line.count, 81, "The sample budget must not grow with the screen size.")
            }
            XCTAssertNotEqual(ribbon.upper, ribbon.lower, "The artwork must remain a broad sheet, not a single line.")
        }
    }

    func testRibbonLoopIsSeamless() {
        let size = CGSize(width: 852, height: 393)
        for phase in [0.0, 0.7, 2.5, -1.2] {
            let first = PS3RibbonGeometry.frame(size: size, phase: phase)
            let nextLoop = PS3RibbonGeometry.frame(size: size, phase: phase + .pi * 2)
            for (ribbon, repeated) in zip(first.ribbons, nextLoop.ribbons) {
                let pairs = [(ribbon.upper, repeated.upper), (ribbon.lower, repeated.lower),
                             (ribbon.crease, repeated.crease), (ribbon.highlight, repeated.highlight)]
                for (line, repeatedLine) in pairs {
                    for (point, repeatedPoint) in zip(line, repeatedLine) {
                        XCTAssertEqual(point.x, repeatedPoint.x, accuracy: 0.000_001)
                        XCTAssertEqual(point.y, repeatedPoint.y, accuracy: 0.000_001)
                    }
                }
            }
        }
    }

    func testRibbonGeometryStaysFiniteAcrossSupportedScreenSizes() {
        let sizes: [CGSize] = [
            .init(width: 1, height: 1), .init(width: 320, height: 568),
            .init(width: 393, height: 852), .init(width: 852, height: 393),
            .init(width: 1024, height: 1366), .init(width: 1366, height: 1024),
            .init(width: 32_768, height: 32_768)
        ]
        for size in sizes {
            for phase in [0.0, 0.5, 4, -4, 10_000] {
                let frame = PS3RibbonGeometry.frame(size: size, phase: phase)
                XCTAssertEqual(frame.ribbons.count, 3)
                for ribbon in frame.ribbons {
                    XCTAssertTrue(ribbon.opacity.isFinite)
                    XCTAssertTrue((0...1).contains(ribbon.opacity))
                    for line in [ribbon.upper, ribbon.lower, ribbon.crease, ribbon.highlight] {
                        XCTAssertEqual(line.count, 81)
                        XCTAssertTrue(line.allSatisfy { $0.x.isFinite && $0.y.isFinite })
                    }
                }
            }
        }
    }

    func testInvalidSizesCannotGenerateUnboundedOrNonFiniteGeometry() {
        let invalid: [CGSize] = [
            .zero, .init(width: -1, height: 852), .init(width: 393, height: 0),
            .init(width: CGFloat.nan, height: 852), .init(width: 393, height: CGFloat.infinity),
            .init(width: 32_769, height: 852), .init(width: 393, height: 32_769)
        ]
        for size in invalid {
            XCTAssertTrue(PS3RibbonGeometry.frame(size: size, phase: 0).ribbons.isEmpty)
        }
        let size = CGSize(width: 393, height: 852)
        let still = PS3RibbonGeometry.frame(size: size, phase: 0)
        XCTAssertEqual(PS3RibbonGeometry.frame(size: size, phase: .nan), still)
        XCTAssertEqual(PS3RibbonGeometry.frame(size: size, phase: .infinity), still)
        XCTAssertEqual(PS3RibbonGeometry.frame(size: size, phase: -.infinity), still)
    }

    func testAnimationRunsOnlyWhileVisibleAndAllowedByAccessibility() {
        for reduceMotion in [false, true] {
            for sceneActive in [false, true] {
                for tabActive in [false, true] {
                    for visible in [false, true] {
                        let expected = !reduceMotion && sceneActive && tabActive && visible
                        XCTAssertEqual(ThemeAnimationPolicy.shouldAnimate(reduceMotion: reduceMotion,
                            sceneActive: sceneActive, tabActive: tabActive, isVisible: visible), expected)
                        for fixedPhase in [0.0, 4.0] {
                            XCTAssertFalse(ThemeAnimationPolicy.shouldAnimate(reduceMotion: reduceMotion,
                                sceneActive: sceneActive, tabActive: tabActive, isVisible: visible,
                                fixedPhase: fixedPhase), "A fixed preview must never start an animation clock.")
                        }
                    }
                }
            }
        }
    }

    @MainActor func testSharedSceneClockPausesAndResumesWithoutLosingPhase() {
        let clock = ThemeMotionClock()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        XCTAssertEqual(clock.phase(at: start), 0, accuracy: 0.000_001)
        clock.setRunning(true, at: start)
        XCTAssertEqual(clock.phase(at: start.addingTimeInterval(10)), 1.15, accuracy: 0.000_001)
        clock.setRunning(false, at: start.addingTimeInterval(10))
        XCTAssertEqual(clock.phase(at: start.addingTimeInterval(90)), 1.15, accuracy: 0.000_001)
        clock.setRunning(true, at: start.addingTimeInterval(100))
        XCTAssertEqual(clock.phase(at: start.addingTimeInterval(110)), 2.30, accuracy: 0.000_001)
    }

    @MainActor func testSharedSceneClockCannotResetWhenAnotherForegroundPageUsesIt() {
        let clock = ThemeMotionClock()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        clock.setRunning(true, at: start)
        let firstPage = clock.phase(at: start.addingTimeInterval(4))
        // Root remains active during a tab/page transition. Repeating its
        // running state or reading the new page must not create a new epoch.
        clock.setRunning(true, at: start.addingTimeInterval(4))
        let secondPage = clock.phase(at: start.addingTimeInterval(4))
        XCTAssertEqual(firstPage, secondPage, accuracy: 0.000_001)
        XCTAssertEqual(clock.phase(at: start.addingTimeInterval(8)), 0.92, accuracy: 0.000_001)
        clock.setRunning(true, at: start.addingTimeInterval(8))
        XCTAssertEqual(clock.phase(at: start.addingTimeInterval(12)), 1.38, accuracy: 0.000_001)
    }

    @MainActor func testCardSurfaceMaintainsStrongWhiteTextContrastOverBrightRibbon() throws {
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        for accent in AppAccent.allCases {
            let palette = PS3Palette(accent: accent)
            let card = try components(palette.surface)
            let ribbon = try components(palette.highlight)
            let composited = (0..<3).map { card[$0] * card[3] + ribbon[$0] * (1 - card[3]) }
            let luminance = 0.2126 * linear(composited[0]) + 0.7152 * linear(composited[1])
                + 0.0722 * linear(composited[2])
            XCTAssertGreaterThanOrEqual(1.05 / (luminance + 0.05), 7,
                "\(accent.title) cards need an opaque-enough surface behind their white labels.")
        }
    }

    @MainActor func testSpaceGrayUsesNeutralGraphiteInsteadOfBrightWhiteSilk() throws {
        let palette = PS3Palette(accent: .spaceGray)
        for color in [palette.void, palette.deep, palette.ribbon, palette.highlight,
                      palette.shade, palette.surface] {
            let values = try components(color)
            XCTAssertEqual(values[0], values[1], accuracy: 0.000_01)
            XCTAssertEqual(values[1], values[2], accuracy: 0.000_01,
                           "Space Gray artwork must remain neutral, not purple-tinted.")
        }
        let backdrop = try components(palette.void)
        let graphite = try components(palette.ribbon)
        let silver = try components(palette.highlight)
        let card = try components(palette.surface)
        XCTAssertLessThan(backdrop[0], 0.015)
        XCTAssertGreaterThanOrEqual(graphite[0], 0.30)
        XCTAssertLessThanOrEqual(graphite[0], 0.38)
        XCTAssertGreaterThanOrEqual(silver[0], 0.65)
        XCTAssertLessThanOrEqual(silver[0], 0.75)
        XCTAssertLessThan(card[0], 0.09)
        XCTAssertGreaterThanOrEqual(card[3], 0.83)

        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let graphiteLuminance = linear(graphite[0])
        XCTAssertLessThan(graphiteLuminance, 0.10)
        XCTAssertGreaterThanOrEqual(1.05 / (graphiteLuminance + 0.05), 7,
                                   "Graphite should remain dark enough for white labels.")
        let compositedCard = card[0] * card[3] + silver[0] * (1 - card[3])
        XCTAssertGreaterThanOrEqual(1.05 / (linear(compositedCard) + 0.05), 7,
                                   "The dark card must preserve label contrast above silver highlights.")
        let control = try components(AppAccent.spaceGray.color)
        XCTAssertGreaterThan(control[0], 0.4, "Controls must remain visible, not become pure black.")
        XCTAssertLessThan(control[0], 0.65)
        let maximumControlComponent = try XCTUnwrap(control.prefix(3).max())
        let minimumControlComponent = try XCTUnwrap(control.prefix(3).min())
        XCTAssertLessThan(maximumControlComponent - minimumControlComponent, 0.03)
        XCTAssertTrue(AppAccent.spaceGray.usesDarkForeground)
        XCTAssertTrue(AppAccent.gold.usesDarkForeground)
    }

    @MainActor func testFixedPhasePNGsShowPurpleSheetsOnBlackAndActuallyChange() async throws {
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        let size = CGSize(width: 393, height: 852)
        let first = try await render(PS3Background(phase: 0).defaultAppStorage(defaults), size: size, name: "phase-0")
        let second = try await render(PS3Background(phase: 4).defaultAppStorage(defaults), size: size, name: "phase-4")
        let repeated = try await render(PS3Background(phase: 0).defaultAppStorage(defaults), size: size, name: "phase-0-repeat")
        let firstPixels = try rgba(first)
        let secondPixels = try rgba(second)
        let repeatedPixels = try rgba(repeated)
        let pixelCount = firstPixels.count / 4
        var purple = 0
        var nearBlack = 0
        for index in stride(from: 0, to: firstPixels.count, by: 4) {
            let red = Int(firstPixels[index]), green = Int(firstPixels[index + 1]), blue = Int(firstPixels[index + 2])
            if red > 20 && blue > 35 && red > green * 3 / 2 && blue > green * 2 { purple += 1 }
            if red < 16 && green < 16 && blue < 24 { nearBlack += 1 }
        }
        XCTAssertGreaterThan(Double(purple) / Double(pixelCount), 0.01, "The ribbon cannot disappear into a blank black Canvas.")
        XCTAssertGreaterThan(Double(nearBlack) / Double(pixelCount), 0.15, "The backdrop must retain calm black negative space.")
        XCTAssertGreaterThan(meanDifference(firstPixels, secondPixels), 0.002,
                             "Different phases must move the broad ribbon, not just an invisible timer.")
        XCTAssertLessThan(meanDifference(firstPixels, repeatedPixels), 0.001,
                          "A fixed phase should be independent of wall-clock time.")
    }

    @MainActor func testThemedCardPreviewAtNormalAndAccessibleTextSizes() async throws {
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        for (width, textSize) in [(CGFloat(393), DynamicTypeSize.large), (CGFloat(320), .accessibility2)] {
            let preview = PS3CardFixture()
                .modifier(AppThemedScreen())
                .environment(\.appVisualTheme, .ps3)
                .environment(\.appTabIsActive, false)
                .environment(\.dynamicTypeSize, textSize)
                .preferredColorScheme(.dark)
                .defaultAppStorage(defaults)
            let image = try await render(preview, size: CGSize(width: width, height: 852),
                                         name: "cards-\(Int(width))\(textSize.isAccessibilitySize ? "-accessible" : "")")
            let pixels = try rgba(image)
            var readableTextPixels = 0
            for index in stride(from: 0, to: pixels.count, by: 4) {
                if pixels[index] > 220 && pixels[index + 1] > 220 && pixels[index + 2] > 220 {
                    readableTextPixels += 1
                }
            }
            XCTAssertGreaterThan(readableTextPixels, 500, "Text must remain visible above the background and card surfaces.")
        }
    }

    @MainActor func testEverySavedAccentRecolorsVisibleRibbonPixels() async throws {
        var rendered: [(AppAccent, [UInt8], [Double])] = []
        for accent in AppAccent.allCases {
            let (defaults, suite) = try preferences(accent: accent)
            defer { defaults.removePersistentDomain(forName: suite) }
            let image = try await render(PS3Background(phase: 0).defaultAppStorage(defaults),
                size: CGSize(width: 320, height: 568), name: "accent-\(accent.rawValue)")
            let pixels = try rgba(image)
            let visible = coloredPixelMean(pixels, includingNeutral: accent == .spaceGray)
            XCTAssertGreaterThan(visible.count, 320 * 568 / 100,
                                 "\(accent.title) must render visible sheets, not a blank backdrop.")
            rendered.append((accent, pixels, visible.rgb))
        }
        XCTAssertEqual(rendered.count, AppAccent.allCases.count)
        for index in rendered.indices {
            for other in rendered.indices where other > index {
                XCTAssertGreaterThan(meanDifference(rendered[index].1, rendered[other].1), 0.002,
                    "\(rendered[index].0.title) and \(rendered[other].0.title) should produce distinct ribbon colors.")
                // Graphite is intentionally achromatic; compare its brightness
                // and neutrality separately instead of inventing a gray hue.
                guard rendered[index].0 != .spaceGray, rendered[other].0 != .spaceGray else { continue }
                let hueDistance = zip(rendered[index].2, rendered[other].2)
                    .reduce(0.0) { $0 + abs($1.0 - $1.1) }
                XCTAssertGreaterThan(hueDistance, 0.04, "Accent changes must alter the rendered hue.")
            }
        }
        let teal = try XCTUnwrap(rendered.first(where: { $0.0 == .teal })).2
        XCTAssertGreaterThan(teal[1], teal[0] + 0.03, "Teal should retain its green-blue color.")
        XCTAssertGreaterThan(teal[2], teal[0] + 0.01)
        let gray = try XCTUnwrap(rendered.first(where: { $0.0 == .spaceGray }))
        XCTAssertEqual(gray.2[0], gray.2[1], accuracy: 0.005)
        XCTAssertEqual(gray.2[1], gray.2[2], accuracy: 0.005)
        XCTAssertGreaterThan(gray.2[0], 0.12, "Graphite folds must remain visible on black.")
        XCTAssertLessThan(gray.2[0], 0.45, "Space Gray should not normalize into bright white silk.")
        XCTAssertLessThan(coloredPixelMean(gray.1).count, 20,
                          "Neutral artwork must not retain purple or other colored pixels.")
        let gold = try XCTUnwrap(rendered.first(where: { $0.0 == .gold })).2
        XCTAssertGreaterThan(gold[0], gold[1] + 0.02)
        XCTAssertGreaterThan(gold[1], gold[2] + 0.05, "Gold must render warm metal, not green or purple.")
    }

    @MainActor func testPausedBackgroundRecolorsImmediatelyWhenSavedAccentChanges() async throws {
        let (defaults, suite) = try preferences(accent: .blue)
        defer { defaults.removePersistentDomain(forName: suite) }
        let size = CGSize(width: 320, height: 568)
        let phase = 2.7
        let geometry = PS3RibbonGeometry.frame(size: size, phase: phase)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: PS3Background(phase: phase)
            .environment(\.appTabIsActive, false)
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height))
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .black
        let window = UIWindow(frame: host.view.frame)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(250))
        host.view.layoutIfNeeded()
        let first = try capture(host.view, size: size, name: "paused-accent-blue")
        defaults.set(AppAccent.rose.rawValue, forKey: "ryp0.native.accent")
        try await Task.sleep(for: .milliseconds(250))
        host.view.layoutIfNeeded()
        let changed = try capture(host.view, size: size, name: "paused-accent-rose")
        XCTAssertGreaterThan(meanDifference(try rgba(first), try rgba(changed)), 0.002,
                             "A saved accent change must redraw even when the animation clock is paused.")
        XCTAssertEqual(PS3RibbonGeometry.frame(size: size, phase: phase), geometry,
                       "Recoloring must not change the ribbon's deterministic phase or geometry.")
        XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), AppAccent.rose.rawValue)
    }

    @MainActor func testSharedWindowViewportKeepsRibbonPositionAcrossDifferentPageHeights() async throws {
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = ThemeMotionClock()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        clock.setRunning(true, at: start)
        clock.setRunning(false, at: start.addingTimeInterval(15))
        let frozenPhase = clock.phase(at: .now)
        let size = CGSize(width: 393, height: 852)
        let full = ThemeCanvasViewport(size: size, origin: .zero)
        let inset = ThemeCanvasViewport(size: size, origin: CGPoint(x: 0, y: 130))
        XCTAssertNotEqual(full, inset)
        XCTAssertEqual(full, ThemeCanvasViewport(size: size, origin: .zero))
        let first = try await render(PS3ViewportFixture(height: 852, top: 0)
            .environment(\.themeMotionClock, clock).defaultAppStorage(defaults),
            size: size, name: "viewport-full", settlingFor: .milliseconds(400)) { controller in
                self.verifyViewportProbe(in: controller, expectedWindow: size, label: "full")
            }
        let second = try await render(PS3ViewportFixture(height: 520, top: 130)
            .environment(\.themeMotionClock, clock).defaultAppStorage(defaults),
            size: size, name: "viewport-inset", settlingFor: .milliseconds(400)) { controller in
                self.verifyViewportProbe(in: controller, expectedWindow: size, label: "inset")
            }
        let overlap = CGRect(x: 24, y: 180, width: 345, height: 420)
        let firstOverlap = UIImage(cgImage: try XCTUnwrap(first.cgImage?.cropping(to: overlap)))
        let secondOverlap = UIImage(cgImage: try XCTUnwrap(second.cgImage?.cropping(to: overlap)))
        let firstPixels = try rgba(firstOverlap)
        let secondPixels = try rgba(secondOverlap)
        XCTAssertGreaterThan(coloredPixelMean(firstPixels).count, 500,
                             "The overlap must contain the ribbon, not only coincidentally equal black pixels.")
        XCTAssertLessThan(meanDifference(firstPixels, secondPixels), 0.001,
                          "The same window point must show the same ribbon even when page content heights/origins differ.")
        XCTAssertEqual(clock.phase(at: .now), frozenPhase, accuracy: 0.000_001,
                       "Mounting or removing a page must not restart or advance a paused shared clock.")
    }

    @MainActor func testNavigationPushAndPopKeepOneStationaryBackground() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else {
            throw XCTSkip("Reduce Motion intentionally uses the theme’s static representative frame.")
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        let control = PS3NavigationControl()
        let clock = ThemeMotionClock()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        clock.setRunning(true, at: start)
        clock.setRunning(false, at: start.addingTimeInterval(15))
        let previous = scene.windows.first(where: \.isKeyWindow)
        let size = CGSize(width: 393, height: 852)
        let host = UIHostingController(rootView: PS3NavigationFixture(control: control)
            .environment(\.appVisualTheme, .ps3).environment(\.themeMotionClock, clock)
            .environment(\.scenePhase, .inactive)
            .defaultAppStorage(defaults))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(400))
        host.view.layoutIfNeeded()
        let original = try XCTUnwrap(navigationCanvasProbes(in: host.view).first)
        XCTAssertEqual(navigationCanvasProbes(in: host.view).count, 1)
        let originalFrame = original.convert(original.bounds, to: window)
        XCTAssertEqual(originalFrame.width, window.bounds.width, accuracy: 0.5)
        XCTAssertEqual(originalFrame.height, window.bounds.height, accuracy: 0.5)
        let before = try capture(host.view, size: size, name: "navigation-stationary-before")
        // These pages leave the lower window uncovered, so this crop measures
        // the actual artwork rather than coincidentally identical page text.
        let crop = CGRect(x: 24, y: 430, width: 345, height: 340)
        let baseline = try rgba(UIImage(cgImage: XCTUnwrap(before.cgImage?.cropping(to: crop))))
        XCTAssertGreaterThan(coloredPixelMean(baseline).count, 500)
        for (name, path, count) in [("push", ["detail"], 2), ("pop", [], 1)] {
            withAnimation { control.path = path }
            for (stage, delay) in [("during", 70), ("settled", 450)] {
                try await Task.sleep(for: .milliseconds(delay))
                host.view.layoutIfNeeded()
                let probes = navigationCanvasProbes(in: host.view)
                XCTAssertEqual(probes.count, 1, "Navigation must not create a second page-owned background.")
                let probe = try XCTUnwrap(probes.first)
                XCTAssertTrue(probe === original, "Push/pop must keep the original background mounted.")
                let layer = probe.layer.presentation() ?? probe.layer
                let target = window.layer.presentation() ?? window.layer
                let frame = layer.convert(probe.bounds, to: target)
                XCTAssertEqual(frame.minX, originalFrame.minX, accuracy: 0.5)
                XCTAssertEqual(frame.minY, originalFrame.minY, accuracy: 0.5)
                XCTAssertEqual(frame.width, originalFrame.width, accuracy: 0.5)
                XCTAssertEqual(frame.height, originalFrame.height, accuracy: 0.5)
                let image = try capture(host.view, size: size, name: "navigation-\(name)-\(stage)")
                let pixels = try rgba(UIImage(cgImage: XCTUnwrap(image.cgImage?.cropping(to: crop))))
                // Native navigation may briefly shade its outgoing content.
                // It must not translate or replace the artwork beneath it.
                XCTAssertLessThan(meanDifference(baseline, pixels), stage == "settled" ? 0.001 : 0.025)
            }
            let navigation = try XCTUnwrap(findNavigationController(in: host))
            XCTAssertEqual(navigation.viewControllers.count, count, "The test must exercise a real native push/pop.")
        }
    }

    @MainActor func testPresentedNavigationOwnsOneBackgroundWithoutDuplicatingItsPages() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        let control = PS3NavigationControl()
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: PS3NavigationFixture(control: control)
            .environment(\.appVisualTheme, .ps3).environment(\.scenePhase, .inactive)
            .defaultAppStorage(defaults))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        let sceneProbe = try XCTUnwrap(navigationCanvasProbes(in: host.view).first)
        control.showingSheet = true
        try await Task.sleep(for: .milliseconds(550))
        host.view.layoutIfNeeded()
        let presented = try XCTUnwrap(host.presentedViewController)
        let modalProbe = try XCTUnwrap(navigationCanvasProbes(in: presented.view).first)
        XCTAssertFalse(modalProbe === sceneProbe, "A sheet needs its own stationary canvas rather than an inherited blank surface.")
        XCTAssertEqual(navigationCanvasProbes(in: presented.view).count, 1)
        for path in [["detail"], []] {
            withAnimation { control.sheetPath = path }
            try await Task.sleep(for: .milliseconds(450))
            presented.view.layoutIfNeeded()
            let probes = navigationCanvasProbes(in: presented.view)
            XCTAssertEqual(probes.count, 1)
            XCTAssertTrue(probes.first === modalProbe)
        }
    }

    // MARK: - Fixtures and helpers

    @MainActor private func navigationCanvasProbes(in view: UIView) -> [UIView] {
        let own = String(describing: type(of: view)).contains("ThemeViewportProbeView") ? [view] : []
        return own + view.subviews.flatMap { self.navigationCanvasProbes(in: $0) }
    }

    @MainActor private func findNavigationController(in controller: UIViewController) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        return controller.children.lazy.compactMap { self.findNavigationController(in: $0) }.first
    }

    // MARK: - Test cases

    @MainActor func testVisibleActiveSceneAdvancesTheLiveAnimationClock() async throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            throw XCTSkip("A foreground simulator scene is required to exercise the real animation clock.")
        }
        guard !UIAccessibility.isReduceMotionEnabled else {
            throw XCTSkip("The real clock correctly pauses while system Reduce Motion is enabled.")
        }
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        let size = CGSize(width: 393, height: 852)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let clock = PS3ClockControl()
        let host = UIHostingController(rootView: PS3ClockFixture(clock: clock)
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height))
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .black
        let window = UIWindow(windowScene: scene)
        window.frame = host.view.frame
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        let first = try capture(host.view, size: size, name: "live-before")
        try await Task.sleep(for: .milliseconds(1_500))
        host.view.layoutIfNeeded()
        let second = try capture(host.view, size: size, name: "live-after")
        XCTAssertGreaterThan(meanDifference(try rgba(first), try rgba(second)), 0.000_1,
                             "A visible active screen must advance its actual animation clock.")
        clock.tabActive = false
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        let paused = try capture(host.view, size: size, name: "live-paused")
        try await Task.sleep(for: .milliseconds(750))
        host.view.layoutIfNeeded()
        let stillPaused = try capture(host.view, size: size, name: "live-still-paused")
        XCTAssertLessThan(meanDifference(try rgba(paused), try rgba(stillPaused)), 0.000_01,
                          "Switching away from the tab must stop advancing the rendered ribbon.")
        clock.tabActive = true
        try await Task.sleep(for: .milliseconds(300))
        host.view.layoutIfNeeded()
        let resumed = try capture(host.view, size: size, name: "live-resumed-before")
        try await Task.sleep(for: .milliseconds(900))
        host.view.layoutIfNeeded()
        let stillAnimating = try capture(host.view, size: size, name: "live-resumed-after")
        XCTAssertGreaterThan(meanDifference(try rgba(resumed), try rgba(stillAnimating)), 0.000_1,
                             "Returning to the active tab must resume the actual rendered animation.")
    }

    @MainActor func testLiveSharedClockKeepsMovingAcrossPageReplacementAndFreezesWithScene() async throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            throw XCTSkip("A foreground simulator scene is required to exercise shared live rendering.")
        }
        guard !UIAccessibility.isReduceMotionEnabled else {
            throw XCTSkip("The scene clock correctly pauses while system Reduce Motion is enabled.")
        }
        let (defaults, suite) = try preferences(accent: .purple)
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = ThemeMotionClock()
        let page = PS3SharedPageControl()
        let size = CGSize(width: 393, height: 852)
        let previous = scene.windows.first(where: \.isKeyWindow)
        clock.setRunning(true)
        let host = UIHostingController(rootView: PS3LiveSharedFixture(clock: clock, page: page)
            .defaultAppStorage(defaults).frame(width: size.width, height: size.height))
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .black
        let window = UIWindow(windowScene: scene)
        window.frame = host.view.frame
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { clock.setRunning(false); window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        let first = try capture(host.view, size: size, name: "shared-live-first-before")
        try await Task.sleep(for: .milliseconds(750))
        host.view.layoutIfNeeded()
        let moving = try capture(host.view, size: size, name: "shared-live-first-after")
        XCTAssertGreaterThan(meanDifference(try rgba(first), try rgba(moving)), 0.000_1)
        let phaseBeforeReplacement = clock.phase(at: .now)
        page.inset = true
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        let phaseAfterReplacement = clock.phase(at: .now)
        XCTAssertGreaterThan(phaseAfterReplacement, phaseBeforeReplacement,
                             "A newly mounted page must continue sampling the scene epoch rather than restart it.")
        let nextPage = try capture(host.view, size: size, name: "shared-live-next-before")
        try await Task.sleep(for: .milliseconds(750))
        host.view.layoutIfNeeded()
        let nextPageMoving = try capture(host.view, size: size, name: "shared-live-next-after")
        XCTAssertGreaterThan(meanDifference(try rgba(nextPage), try rgba(nextPageMoving)), 0.000_1,
                             "The shared-clock path must keep visibly moving after a page's height and origin change.")
        clock.setRunning(false)
        page.sceneActive = false
        let pausedPhase = clock.phase(at: .now)
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        let paused = try capture(host.view, size: size, name: "shared-live-scene-paused")
        try await Task.sleep(for: .milliseconds(500))
        host.view.layoutIfNeeded()
        let stillPaused = try capture(host.view, size: size, name: "shared-live-scene-still-paused")
        XCTAssertLessThan(meanDifference(try rgba(paused), try rgba(stillPaused)), 0.000_01)
        XCTAssertEqual(clock.phase(at: .now), pausedPhase, accuracy: 0.000_001)
    }

    @MainActor func testRealAppsAndSettingsScreensUseAnimatedThemesWithAnIsolatedLocalCatalog() async throws {
        let suite = "ryp0-ps3-native-screens-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAppearance.ps3.rawValue, forKey: "ryp0.native.appearance")
        defaults.set(AppAccent.purple.rawValue, forKey: "ryp0.native.accent")
        // Even a background installed-app scan sees only a local source. It
        // cannot fall through to the built-in public repository over HTTP.
        let source = RepositorySource(id: "ps3-theme-fixture", name: "ryP0",
            url: "ryp0-local://" + String(repeating: "f", count: 64), iconURL: nil, isBuiltIn: false)
        let sources = PS3FixtureSources(activeSourceID: source.id, sources: [source])
        defaults.set(try JSONEncoder().encode(sources), forKey: "ryp0.native.repository-sources.v1")
        let apps: [[String: Any]] = ["Air", "Prisma", "Tsubomi", "EspressU", "NeoStation"]
            .enumerated().map { index, name in
                ["name": name, "bundleIdentifier": "org.example.ps3-preview-\(index)",
                 "developerName": "Independent Developer", "iconURL": "", "category": "EMU",
                 "localizedDescription": "Independent apps with a calm, animated console backdrop.",
                 "versions": [["version": "2.\(index)", "date": "2026-10-20", "releaseChannel": "release",
                                "downloadURL": "https://example.com/preview-\(index).ipa", "size": 14_200_000]]]
            }
        let data = try JSONSerialization.data(withJSONObject: ["name": "ryP0", "identifier": "ps3-preview", "apps": apps])
        let catalog = CatalogStore(client: PS3FixtureCatalogLoader(data: data), defaults: defaults)
        await catalog.bootstrap()
        await catalog.refreshAndWait()
        XCTAssertEqual(catalog.sources.map(\.url), [source.url])
        XCTAssertEqual(catalog.repository?.apps.count, apps.count)
        for appearance in [AppAppearance.ps3, .winter] {
            defaults.set(appearance.rawValue, forKey: "ryp0.native.appearance")
            for (tab, name) in [(AppTab.apps, "apps"), (.settings, "settings")] {
                let content = RootTabScreen(initialTab: tab)
                    .environmentObject(catalog)
                    .defaultAppStorage(defaults)
                let view = content
                _ = try await render(view, size: CGSize(width: 393, height: 852), name: "\(appearance)-\(name)",
                                     settlingFor: .milliseconds(700)) { controller in
                    @MainActor func containsNativeTabs(_ controller: UIViewController) -> Bool {
                        controller is UITabBarController || controller.children.contains(where: containsNativeTabs)
                    }
                    XCTAssertTrue(containsNativeTabs(controller), "Animated themes must keep the app's real native tab/navigation hierarchy.")
                }
            }
            XCTAssertEqual(defaults.integer(forKey: "ryp0.native.appearance"), appearance.rawValue)
        }
        XCTAssertEqual(defaults.string(forKey: "ryp0.native.accent"), AppAccent.purple.rawValue)
    }

    func testOrbitAnimationPolicyRequiresEveryVisibilityAndAccessibilityGate() {
        for reduceMotion in [false, true] {
            for sceneActive in [false, true] {
                for tabActive in [false, true] {
                    for isVisible in [false, true] {
                        XCTAssertEqual(OrbitAnimationPolicy.shouldAnimate(reduceMotion: reduceMotion,
                            sceneActive: sceneActive, tabActive: tabActive, isVisible: isVisible),
                            !reduceMotion && sceneActive && tabActive && isVisible)
                    }
                }
            }
        }
    }

    @MainActor func testOrbitVisibleTabAnimatesAndInactiveTabOrSceneStops() async throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            throw XCTSkip("A foreground simulator scene is required to exercise Orbit's real animation clock.")
        }
        guard !UIAccessibility.isReduceMotionEnabled else {
            throw XCTSkip("Orbit correctly pauses while system Reduce Motion is enabled.")
        }
        let size = CGSize(width: 393, height: 852)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let control = OrbitClockControl()
        let host = UIHostingController(rootView: OrbitClockFixture(control: control)
            .frame(width: size.width, height: size.height))
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .black
        let window = UIWindow(windowScene: scene)
        window.frame = host.view.frame
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutIfNeeded()
        let first = try capture(host.view, size: size, name: "orbit-active-before")
        try await Task.sleep(for: .milliseconds(1_000))
        let moving = try capture(host.view, size: size, name: "orbit-active-after")
        XCTAssertGreaterThan(meanDifference(try rgba(first), try rgba(moving)), 0.000_02,
                             "A visible Orbit screen must render moving waves and particles, not an invisible timer.")

        for gate in ["inactive-tab", "background-scene"] {
            control.tabActive = gate != "inactive-tab"
            control.sceneActive = gate != "background-scene"
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
            let paused = try capture(host.view, size: size, name: "orbit-\(gate)-before")
            try await Task.sleep(for: .milliseconds(400))
            let stillPaused = try capture(host.view, size: size, name: "orbit-\(gate)-after")
            XCTAssertLessThan(meanDifference(try rgba(paused), try rgba(stillPaused)), 0.000_001,
                              "Orbit must stop rendering animation frames for \(gate).")
        }

        control.sceneActive = true
        try await Task.sleep(for: .milliseconds(250))
        let resumed = try capture(host.view, size: size, name: "orbit-resumed-before")
        try await Task.sleep(for: .milliseconds(600))
        let movingAgain = try capture(host.view, size: size, name: "orbit-resumed-after")
        XCTAssertGreaterThan(meanDifference(try rgba(resumed), try rgba(movingAgain)), 0.000_02,
                             "Restoring an active visible tab must resume its real rendered animation.")
    }

    // MARK: - Fixtures and helpers

    @MainActor private func components(_ color: Color) throws -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        return [red, green, blue, alpha]
    }

    @MainActor private func verifyViewportProbe(in controller: UIViewController,
        expectedWindow: CGSize, label: String) {
        @MainActor func probes(in view: UIView) -> [UIView] {
            let own = String(describing: type(of: view)).contains("ThemeViewportProbeView") ? [view] : []
            return own + view.subviews.flatMap { probes(in: $0) }
        }
        let views = probes(in: controller.view)
        XCTAssertFalse(views.isEmpty, "A full-window artwork viewport requires a mounted UIKit layout probe.")
        var diagnostics: [String] = ["PS3 viewport \(label), host=\(controller.view.bounds)"]
        for (index, view) in views.enumerated() {
            XCTAssertGreaterThan(view.bounds.width, 0, "The background probe must measure a real layout width.")
            XCTAssertGreaterThan(view.bounds.height, 0, "The background probe must measure a real layout height.")
            guard let window = view.window else {
                XCTFail("The viewport probe must be mounted in the test window.")
                diagnostics.append("probe\(index): frame=\(view.frame), bounds=\(view.bounds), no window")
                continue
            }
            XCTAssertEqual(window.bounds.width, expectedWindow.width, accuracy: 0.5)
            XCTAssertEqual(window.bounds.height, expectedWindow.height, accuracy: 0.5)
            let windowRect = view.convert(view.bounds, to: window)
            diagnostics.append("probe\(index): frame=\(view.frame), bounds=\(view.bounds), window=\(window.bounds), converted=\(windowRect), scene=\(String(describing: window.windowScene?.activationState))")
        }
        let attachment = XCTAttachment(string: diagnostics.joined(separator: "\n"))
        attachment.name = "PS3 viewport layout - \(label)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func preferences(accent: AppAccent) throws -> (UserDefaults, String) {
        let suite = "ryp0-ps3-render-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(AppAppearance.ps3.rawValue, forKey: "ryp0.native.appearance")
        defaults.set(accent.rawValue, forKey: "ryp0.native.accent")
        return (defaults, suite)
    }

    @MainActor private func render<V: View>(_ view: V, size: CGSize, name: String,
        settlingFor duration: Duration = .milliseconds(250),
        inspect: ((UIViewController) -> Void)? = nil) async throws -> UIImage {
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = .black
        let window = UIWindow(frame: host.view.frame)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        host.view.layoutIfNeeded()
        // Canvas is asynchronously composited; let the window render a real frame.
        try await Task.sleep(for: duration)
        host.view.layoutIfNeeded()
        // UIKit's viewport probe publishes after layout rather than during
        // SwiftUI's update. Give that measured viewport one main-loop turn to
        // replace the intentionally temporary local-canvas fallback.
        try await Task.sleep(for: .milliseconds(30))
        host.view.layoutIfNeeded()
        inspect?(host)
        return try capture(host.view, size: size, name: name)
    }

    @MainActor private func capture(_ view: UIView, size: CGSize, name: String) throws -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            XCTAssertTrue(view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "PS3 native theme - \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-ps3-\(name).png"))
        return image
    }

    private func rgba(_ image: UIImage) throws -> [UInt8] {
        let source = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: source.width * source.height * 4)
        let rendered = bytes.withUnsafeMutableBytes { pointer -> Bool in
            guard let context = CGContext(data: pointer.baseAddress, width: source.width, height: source.height,
                bitsPerComponent: 8, bytesPerRow: source.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            return true
        }
        XCTAssertTrue(rendered)
        return bytes
    }

    private func meanDifference(_ first: [UInt8], _ second: [UInt8]) -> Double {
        guard !first.isEmpty, first.count == second.count else { return 1 }
        let difference = zip(first, second).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) }
        return difference / Double(first.count) / 255
    }

    private func coloredPixelMean(_ pixels: [UInt8], includingNeutral: Bool = false) -> (rgb: [Double], count: Int) {
        var total = [Double](repeating: 0, count: 3)
        var count = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let red = Int(pixels[index]), green = Int(pixels[index + 1]), blue = Int(pixels[index + 2])
            let maximum = max(red, green, blue), minimum = min(red, green, blue)
            guard maximum > 40, includingNeutral || maximum - minimum > 15 else { continue }
            for channel in 0..<3 { total[channel] += Double(pixels[index + channel]) / 255 }
            count += 1
        }
        return (total.map { $0 / Double(max(count, 1)) }, count)
    }
}

// MARK: - PS3 Fixture Sources

private struct PS3FixtureSources: Encodable {
    let activeSourceID: String
    let sources: [RepositorySource]
}

// MARK: - PS3 Fixture Catalog Loader

private actor PS3FixtureCatalogLoader: CatalogLoading {
    let data: Data

    init(data: Data) { self.data = data }

    private func snapshot() throws -> CatalogSnapshot {
        CatalogSnapshot(repository: try JSONDecoder().decode(Repository.self, from: data), data: data)
    }

    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? { try? snapshot() }
    func fetchSnapshot(for source: RepositorySource) throws -> CatalogSnapshot { try snapshot() }
    func fetchCatalog(for source: RepositorySource) throws -> Repository { try snapshot().repository }
    func storeCommittedCatalog(_ data: Data, for source: RepositorySource) {}
    func clearCache() {}
    func importLocalCatalog(_ data: Data) throws -> LocalCatalogImport { throw RepositoryError.invalidCatalog }
    func localCatalogData(for source: RepositorySource) -> Data { data }
    func removeLocalCatalog(for source: RepositorySource) {}
}

// MARK: - PS3 Clock Control

@MainActor private final class PS3ClockControl: ObservableObject {
    @Published var tabActive = true
}

// MARK: - Orbit Clock Control

@MainActor private final class OrbitClockControl: ObservableObject {
    @Published var tabActive = true
    @Published var sceneActive = true
}

// MARK: - Orbit Clock Fixture

private struct OrbitClockFixture: View {
    @ObservedObject var control: OrbitClockControl

    var body: some View {
        OrbitBackground()
            .environment(\.scenePhase, control.sceneActive ? .active : .background)
            .environment(\.appTabIsActive, control.tabActive)
    }
}

// MARK: - PS3 Clock Fixture

private struct PS3ClockFixture: View {
    @ObservedObject var clock: PS3ClockControl

    var body: some View {
        PS3Background()
            // A standalone UIKit test host does not inherit the app's SwiftUI
            // WindowGroup scene environment. The real foreground UIKit scene
            // is checked before this test-only environment is supplied.
            .environment(\.scenePhase, .active)
            .environment(\.appTabIsActive, clock.tabActive)
    }
}

// MARK: - PS3 Viewport Fixture

private struct PS3ViewportFixture: View {
    let height: CGFloat
    let top: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            PS3Background()
                .frame(width: 393, height: height)
                .clipped()
                .offset(y: top)
        }
        .frame(width: 393, height: 852, alignment: .topLeading)
        .ignoresSafeArea()
    }
}

// MARK: - PS3 Shared Page Control

@MainActor private final class PS3SharedPageControl: ObservableObject {
    @Published var inset = false
    @Published var sceneActive = true
}

// MARK: - PS3 Live Shared Fixture

private struct PS3LiveSharedFixture: View {
    let clock: ThemeMotionClock
    @ObservedObject var page: PS3SharedPageControl

    var body: some View {
        Group {
            if page.inset {
                PS3ViewportFixture(height: 520, top: 130)
            } else {
                PS3ViewportFixture(height: 852, top: 0)
            }
        }
        .environment(\.themeMotionClock, clock)
        .environment(\.scenePhase, page.sceneActive ? .active : .inactive)
        .environment(\.appTabIsActive, true)
    }
}

// MARK: - PS3 Card Fixture

private struct PS3CardFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("ryP0").font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 12) {
                Text("Independent apps").font(.title2.bold())
                Text("Browse releases and discover your next favorite app.")
                    .font(.body).foregroundStyle(.secondary)
                Label("Install", systemImage: "arrow.down.circle.fill")
                    .font(.headline).padding(.vertical, 10).padding(.horizontal, 16)
                    .background(.purple.opacity(0.4), in: Capsule())
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { AppCardSurface() }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
    }
}



// MARK: - PS3 Navigation Control

@MainActor private final class PS3NavigationControl: ObservableObject {
    @Published var path: [String] = []
    @Published var sheetPath: [String] = []
    @Published var showingSheet = false
}

// MARK: - PS3 Navigation Fixture

private struct PS3NavigationFixture: View {
    @ObservedObject var control: PS3NavigationControl

    var body: some View {
        AppNavigationStack(path: $control.path) {
            page("Library")
                .navigationDestination(for: String.self) { _ in page("Details") }
                .sheet(isPresented: $control.showingSheet) {
                    AppNavigationStack(path: $control.sheetPath) {
                        page("Sheet")
                            .navigationDestination(for: String.self) { _ in page("Sheet Details") }
                    }
                }
        }
    }

    private func page(_ title: String) -> some View {
        VStack {
            Text(title + " content").padding(.top, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(AppThemedScreen())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
