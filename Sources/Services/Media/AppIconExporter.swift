import Foundation
import Photos
import UIKit

// MARK: - Public icon export

/// Saves original public artwork only. No gallery mutation or authentication.
actor AppIconExporter {
    static let shared = AppIconExporter()
    private let session: URLSession
    private let saveImage: @Sendable (Data) async throws -> Void

    init(session: URLSession = .shared,
         saveImage: @escaping @Sendable (Data) async throws -> Void = { try await AppIconExporter.writeToPhotos($0) }) {
        self.session = session
        self.saveImage = saveImage
    }

    func saveToPhotos(from urlText: String) async throws {
        guard let url = CatalogClient.secureURL(urlText) else { throw ImportError.invalidInput(String(localized: "Icon URL is invalid.")) }
        // Fetch the original artwork, not the downsampled scrolling cache.
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              CatalogClient.secureURL(http.url?.absoluteString) != nil,
              data.count <= 20_000_000, UIImage(data: data) != nil else {
            throw ImportError.invalidInput(String(localized: "Could not download this icon."))
        }
        try await saveImage(data)
    }

    private static func writeToPhotos(_ data: Data) async throws {
        guard let image = UIImage(data: data) else {
            throw ImportError.invalidInput(String(localized: "Could not read this icon."))
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ImportError.invalidInput(String(localized: "Allow photo access to save the icon."))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, error in
                if success { continuation.resume() }
                else { continuation.resume(throwing: error ?? ImportError.invalidInput(String(localized: "Could not save the icon."))) }
            }
        }
    }

}
