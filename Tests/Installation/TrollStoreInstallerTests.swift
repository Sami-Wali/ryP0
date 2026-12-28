import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Troll Store Installer Tests

final class TrollStoreInstallerTests: XCTestCase {

    // MARK: - Test state

    private let supported = TrollStoreCompatibility(version: .init(majorVersion: 17, minorVersion: 0, patchVersion: 0))

    // MARK: - Test cases

    @MainActor func testIPAAndTIPAHandoffUsesTheDocumentedSchemeAndPreservesTheNestedURL() async throws {
        for filename in ["App.ipa", "App.TIPA"] {
            let remote = "https://example.com/\(filename)?token=a%2Bb&variant=full#package"
            var links: [URL] = []
            try await InstallerClient.openTrollStore(remote, compatibility: supported) { links.append($0); return true }
            let link = try XCTUnwrap(links.first)
            XCTAssertEqual(links.count, 1)
            XCTAssertEqual(link.scheme, "apple-magnifier")
            XCTAssertEqual(link.host, "install")
            XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "url", value: remote)])
        }
    }

    @MainActor func testUnsupportedSystemsAndInvalidURLsNeverOpenTheScheme() async {
        for version in [OperatingSystemVersion(majorVersion: 16, minorVersion: 6, patchVersion: 1),
                        .init(majorVersion: 17, minorVersion: 0, patchVersion: 1),
                        .init(majorVersion: 17, minorVersion: 1, patchVersion: 0),
                        .init(majorVersion: 18, minorVersion: 0, patchVersion: 0)] {
            var opened = false
            do {
                try await InstallerClient.openTrollStore("https://example.com/app.tipa", compatibility: .init(version: version)) {
                    _ in opened = true; return true
                }
                XCTFail("Standard TrollStore is unavailable on this ryP0 OS version")
            } catch InstallerError.trollStoreUnsupported {} catch { XCTFail("Unexpected error: \(error)") }
            XCTAssertFalse(opened)
        }
        for remote in ["http://example.com/app.tipa", "file:///tmp/app.ipa", "https://user:password@example.com/app.ipa", "not a URL"] {
            var opened = false
            do {
                try await InstallerClient.openTrollStore(remote, compatibility: supported) { _ in opened = true; return true }
                XCTFail("Invalid downloads must never be handed to TrollStore")
            } catch InstallerError.invalidDownload {} catch { XCTFail("Unexpected error: \(error)") }
            XCTAssertFalse(opened)
        }
    }

    func testTIPATypeMatchesTrollStoreAndKnownExtensionsChooseTheirDownloadLabels() throws {
        let declarations = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UTImportedTypeDeclarations") as? [[String: Any]])
        let tipa = try XCTUnwrap(declarations.first { $0["UTTypeIdentifier"] as? String == DownloadedPackageShare.tipaTypeIdentifier })
        XCTAssertEqual(tipa["UTTypeConformsTo"] as? [String], ["public.data"])
        let tags = try XCTUnwrap(tipa["UTTypeTagSpecification"] as? [String: Any])
        XCTAssertEqual(tags["public.filename-extension"] as? String, "tipa")
        XCTAssertEqual(tags["public.mime-type"] as? String, "application/trollstore-ipa")
        XCTAssertEqual(UTType(filenameExtension: "tipa")?.identifier, DownloadedPackageShare.tipaTypeIdentifier)
        for (url, expected) in [("https://example.com/App.tipa?download=1", AppPackageFormat.tipa),
                                ("https://example.com/App.IPA", .ipa), ("https://example.com/download", .ipa)] {
            XCTAssertEqual(AppPackageFormat.forDownload(url), expected)
        }
        let response = HTTPURLResponse(url: URL(string: "https://example.com/download")!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "application/trollstore-ipa"])!
        XCTAssertEqual(AppPackageFormat.forDownload("https://example.com/download", response: response), .tipa)
    }

    @MainActor func testRejectedOpenReportsFailureAndMagnifierIsNotTrollStoreDetection() async {
        do {
            try await InstallerClient.openTrollStore("https://example.com/app.tipa", compatibility: supported) { _ in false }
            XCTFail("A rejected open is not a completed handoff")
        } catch InstallerError.trollStoreUnavailable {} catch { XCTFail("Unexpected error: \(error)") }
        let availability = InstallerAvailability(session: .init(homePath: nil), canOpen: { $0.scheme == "apple-magnifier" })
        XCTAssertFalse(availability.contains(.trollStore))
        XCTAssertTrue(TrollStoreCompatibility.handoffNotice.contains("Magnifier"))
        XCTAssertTrue(TrollStoreCompatibility.handoffNotice.contains("does not confirm installation"))
    }
}
