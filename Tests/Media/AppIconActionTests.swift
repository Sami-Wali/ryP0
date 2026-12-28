import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - App Icon Action Tests

final class AppIconActionTests: XCTestCase {

    // MARK: - Fixtures and helpers

    @MainActor private func originalIcon() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 1024), format: format).pngData { _ in
            UIColor.systemTeal.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        }
    }

    // MARK: - Test cases

    @MainActor func testPublicBuildSavesOriginalAppArtworkWithoutGalleryOrAdminCredentials() async throws {
        let original = originalIcon()
        let url = "https://external-source.example/artwork/app.png"
        let session = HTTPStubURLProtocol.session { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString, url)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, original)
        }
        defer { HTTPStubURLProtocol.release(session) }
        let capture = SavedIconCapture()
        let client = AppIconExporter(session: session, saveImage: { await capture.save($0) })
        try await client.saveToPhotos(from: url)
        let images = await capture.images
        XCTAssertEqual(images, [original])
        let savedImage = try XCTUnwrap(UIImage(data: XCTUnwrap(images.first)))
        XCTAssertEqual(savedImage.cgImage?.width, 1024)
        XCTAssertEqual(savedImage.cgImage?.height, 1024)
    }

    func testInvalidIconURLsNeverDownloadOrAskToSavePhotos() async throws {
        let session = HTTPStubURLProtocol.session { _ in
            XCTFail("Invalid icon URLs must not be fetched")
            return (200, Data())
        }
        defer { HTTPStubURLProtocol.release(session) }
        let client = AppIconExporter(session: session, saveImage: { _ in
            XCTFail("Invalid icon URLs must not reach Photos")
        })
        for url in ["", "file:///tmp/icon.png", "http://example.com/icon.png", "https://user:secret@example.com/icon.png"] {
            do {
                try await client.saveToPhotos(from: url)
                XCTFail("Expected an invalid icon URL error")
            } catch ImportError.invalidInput {} catch { XCTFail("Unexpected error: \(error)") }
        }
    }

    @MainActor func testFailedNonImageAndOversizedResponsesNeverReachPhotos() async throws {
        let original = originalIcon()
        for (status, data) in [(404, original), (200, Data()), (200, Data("<html>Not an image</html>".utf8)),
                               (200, Data(repeating: 0, count: 20_000_001))] {
            let session = HTTPStubURLProtocol.session { _ in (status, data) }
            defer { HTTPStubURLProtocol.release(session) }
            let client = AppIconExporter(session: session, saveImage: { _ in
                XCTFail("Only validated artwork may reach Photos")
            })
            do {
                try await client.saveToPhotos(from: "https://example.com/icon.png")
                XCTFail("Invalid artwork must not report success")
            } catch ImportError.invalidInput {} catch { XCTFail("Unexpected error: \(error)") }
        }
    }

}

// MARK: - Saved Icon Capture

private actor SavedIconCapture {
    private(set) var images: [Data] = []

    // MARK: - Fixtures and helpers

    func save(_ data: Data) { images.append(data) }
}
