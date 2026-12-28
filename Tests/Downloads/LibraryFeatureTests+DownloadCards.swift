import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Download Cards

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor func testCompletedDownloadCardUsesBalancedInsetsAndAdaptsToLargerText() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = try await store.download(url: "https://example.com/test.ipa", name: "AltStore", version: "2.3.1", channel: "release", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        for scheme: ColorScheme in [.light, .dark] {
            for width: CGFloat in [280, 320, 353, 393] {
                let regular = UIHostingController(rootView: DownloadsScreen(downloads: store).downloadRow(record)
                    .environment(\.dynamicTypeSize, .large).environment(\.colorScheme, scheme))
                    .sizeThatFits(in: CGSize(width: width, height: 1000))
                XCTAssertGreaterThanOrEqual(regular.height, 100, "Keep the 44-point controls and 12-point header gap")
                XCTAssertEqual(regular.width, width, accuracy: 0.5, "Stay within the available card width")

                let accessible = UIHostingController(rootView: DownloadsScreen(downloads: store).downloadRow(record)
                    .environment(\.dynamicTypeSize, .accessibility3).environment(\.colorScheme, scheme))
                    .sizeThatFits(in: CGSize(width: width, height: 1000))
                XCTAssertGreaterThan(accessible.height, regular.height, "Grow and stack actions instead of compressing larger text")
                XCTAssertEqual(accessible.width, width, accuracy: 0.5, "Larger text must not widen the card")
            }
        }
    }

    @MainActor func testDownloadsRestoreGlassAndSeparateRoundedCardsPreview() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "ryp0-tests-download-glass-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAccent.teal.rawValue, forKey: "ryp0.native.accent")
        let store = DownloadStore(directory: directory) { url, _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = try await store.download(url: "https://example.com/altstore.ipa", name: "AltStore",
                                     version: "2.3.1", channel: "release", progress: { _, _ in })
        _ = try await store.download(url: "https://example.com/itorrent.ipa", name: "iTorrent",
                                     version: "2.2.0", channel: "release", progress: { _, _ in })
        for scheme: ColorScheme in [.light, .dark] {
            let host = UIHostingController(rootView: DownloadsScreen(downloads: store)
                .defaultAppStorage(defaults).tint(AppAccent.teal.color)
                .environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, .large))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Downloads glass and balanced card insets - \(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-download-glass-\(scheme).png"))

            func backgroundPixel(at point: CGPoint) throws -> [UInt8] {
                let crop = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(
                    x: point.x * image.scale, y: point.y * image.scale, width: 1, height: 1)))
                var rgba = [UInt8](repeating: 0, count: 4)
                try rgba.withUnsafeMutableBytes { bytes in
                    let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                        bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                return Array(rgba.prefix(3))
            }
            let titleBackground = try backgroundPixel(at: CGPoint(x: 8, y: 140))
            let pageBackground = try backgroundPixel(at: CGPoint(x: 8, y: 700))
            for (header, page) in zip(titleBackground, pageBackground) {
                XCTAssertEqual(Int(header), Int(page), accuracy: 3,
                               "Downloads must have one continuous canvas, not a white title strip")
            }
            func findNavigation(_ controller: UIViewController) -> UINavigationController? {
                if let navigation = controller as? UINavigationController { return navigation }
                return controller.children.lazy.compactMap { findNavigation($0) }.first
            }
            let navigation = try XCTUnwrap(findNavigation(host))
            XCTAssertEqual(navigation.topViewController?.navigationItem.title, "Downloads")
            XCTAssertNotEqual(navigation.topViewController?.navigationItem.largeTitleDisplayMode, .never,
                              "Removing the title's background must not move or shrink the title")
        }
    }

    @MainActor func testDownloadRetryAndCancelGlassActionsPreview() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory)
        let suite = "ryp0-download-transfer-glass-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppAccent.teal.rawValue, forKey: "ryp0.native.accent")
        let records = [DownloadPhase.failed, .paused, .downloading, .queued, .cancelled].map { phase in
            var record = DownloadRecord(id: UUID(), name: "Example App", appID: "example", source: "test",
                                        iconURL: nil, version: "2.0.1", channel: "release",
                                        remoteURL: "https://example.com/app.ipa", createdAt: Date(), phase: phase)
            record.received = 25_000_000
            record.expected = 100_000_000
            record.error = phase == .failed ? "The download could not be completed." : nil
            return record
        }
        let screen = DownloadsScreen(downloads: store)
        for (scheme, visualTheme) in [(ColorScheme.light, AppVisualTheme.standard), (.dark, .standard), (.light, .ios3)] {
            for record in records {
                for width: CGFloat in [280, 353] {
                    for textSize: DynamicTypeSize in [.large, .accessibility3] {
                        let size = UIHostingController(rootView: screen.downloadRow(record)
                            .defaultAppStorage(defaults).environment(\.colorScheme, scheme)
                            .environment(\.appVisualTheme, visualTheme)
                            .environment(\.dynamicTypeSize, textSize))
                            .sizeThatFits(in: CGSize(width: width, height: 1000))
                        XCTAssertEqual(size.width, width, accuracy: 0.5)
                        XCTAssertGreaterThanOrEqual(size.height, 100, "Keep the action's 44-point touch target")
                    }
                }
            }
            let host = UIHostingController(rootView: VStack(spacing: 16) {
                ForEach(Array(records.prefix(2))) { record in
                    screen.downloadRow(record).padding(16)
                        .background { AppCardSurface(cornerRadius: 20) }
                }
                Spacer()
            }.padding(20).background { AppCanvasBackground() }
                .defaultAppStorage(defaults).tint(AppAccent.teal.color)
                .environment(\.appVisualTheme, visualTheme)
                .environment(\.colorScheme, scheme))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 650)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            let label = visualTheme == .ios3 ? "classic" : "\(scheme)"
            attachment.name = "Download Retry and Cancel - \(label)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-download-transfer-glass-\(label).png"))
        }
    }

    @MainActor func testDownloadsScreenEmptyStateCardRenders() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(directory: directory)
        let screen = DownloadsScreen(downloads: store)
            .environment(\.appVisualTheme, .ps3)
            .preferredColorScheme(.dark)
        let host = UIHostingController(rootView: screen)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        host.view.layoutIfNeeded()
        XCTAssertTrue(store.records.isEmpty)
    }
}
