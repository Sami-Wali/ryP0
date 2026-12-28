import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Card Presentation Tests

final class CardPresentationTests: XCTestCase {

    // MARK: - Fixtures and helpers

    private func app(status: [String: Any]? = nil) throws -> RepositoryApp {
        var value: [String: Any] = [
            "name": "AltStore", "bundleIdentifier": "com.example.app", "developerName": "Example",
            "iconURL": "https://example.invalid/icon.png", "githubURL": "https://github.com/example/project",
            "versions": [["version": "1", "date": "2026-10-09T00:00:00Z",
                          "downloadURL": "https://example.invalid/app.ipa", "size": 100]],
        ]
        if let status { value["status"] = status }
        return try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject: value))
    }

    // MARK: - Test cases

    func testHealthyRequiresRecentCheckMatchingCurrentDownload() throws {
        let now = ISO8601DateFormatter().date(from: "2026-10-09T12:00:00Z")!
        var state: [String: Any] = ["state": "healthy", "checkedAt": "2026-10-09T11:00:00.000Z",
                                    "checkedDownloadURL": "https://example.invalid/app.ipa"]
        XCTAssertEqual(AppCardStatus.forApp(try app(status: state), now: now).label, "Healthy")
        state["checkedDownloadURL"] = "https://example.invalid/old.ipa"
        XCTAssertEqual(AppCardStatus.forApp(try app(status: state), now: now).label, "Unknown")
        state["checkedDownloadURL"] = "https://example.invalid/app.ipa"
        state["checkedAt"] = "2026-10-08T11:59:00Z"
        XCTAssertEqual(AppCardStatus.forApp(try app(status: state), now: now).label, "Unknown")
        state["checkedAt"] = "2026-10-09T12:02:00Z"
        XCTAssertEqual(AppCardStatus.forApp(try app(status: state), now: now).label, "Unknown")
        state["checkedAt"] = "invalid"
        XCTAssertEqual(AppCardStatus.forApp(try app(status: state), now: now).label, "Unknown")
        XCTAssertEqual(AppCardStatus.forApp(try app(), now: now).label, "Unknown")
        state["checkedAt"] = "2026-10-09T11:00:00Z"
        state["state"] = "broken"
        XCTAssertEqual(AppCardStatus.forApp(try app(status: state), now: now).label, "Broken")
        state["state"] = "update-error"
        state.removeValue(forKey: "checkedDownloadURL")
        XCTAssertEqual(AppCardStatus.forApp(try app(status: state), now: now).label, "Update Error")
    }

    func testReusedCardChecksAgeAtDisplayTime() throws {
        let app = try app(status: ["state": "healthy", "checkedAt": "2026-10-09T11:00:00.500Z",
                                   "checkedDownloadURL": "https://example.invalid/app.ipa"])
        let card = CatalogCardData(app: app, index: 0)
        let checkedAt = try XCTUnwrap(card.checkedAt)
        XCTAssertEqual(AppCardStatus.forCard(card, now: checkedAt.addingTimeInterval(-61)).label, "Unknown")
        XCTAssertEqual(AppCardStatus.forCard(card, now: checkedAt.addingTimeInterval(-60)).label, "Healthy")
        XCTAssertEqual(AppCardStatus.forCard(card, now: checkedAt.addingTimeInterval(86_400)).label, "Healthy")
        XCTAssertEqual(AppCardStatus.forCard(card, now: checkedAt.addingTimeInterval(86_401)).label, "Unknown")
    }

    func testBrowserDownloadIsOptInAndPreservedForInstallationIdentity() throws {
        var app = try self.app(status: ["state": "broken"])
        XCTAssertNil(app.browserDownloadURL)
        app.downloadPageURL = "https://starforgejo.dev/projects/MeloNX/releases"
        XCTAssertEqual(app.browserDownloadURL?.absoluteString, app.downloadPageURL)
        XCTAssertEqual(AppCardStatus.forApp(app).label, "Browser Required")
        let version = try XCTUnwrap(app.latestVersion)
        app.githubProjectCard = true
        var identified = version
        identified.ipaBundleIdentifier = "com.example.member"
        identified.sourceAppName = "Member"
        let member = try XCTUnwrap(app.installationApp(for: identified))
        XCTAssertEqual(member.downloadPageURL, app.downloadPageURL)
        XCTAssertEqual(member.browserDownloadURL, app.browserDownloadURL)
        for invalid in ["http://example.com/page", "javascript:alert(1)", "file:///app.ipa", "https://user:pass@example.com/page", "not a URL"] {
            app.downloadPageURL = invalid
            XCTAssertNil(app.browserDownloadURL)
            XCTAssertNotEqual(AppCardStatus.forApp(app).label, "Browser Required")
        }
    }

    func testDownloadPageDecodesWithoutChangingThePublishedPackage() throws {
        let data = Data(#"{"name":"MeloNX","bundleIdentifier":"com.stossy11.MeloNX","developerName":"MeloNX","iconURL":"https://example.com/icon.png","downloadPageURL":"https://starforgejo.dev/projects/MeloNX/releases","versions":[{"version":"2.7","date":"2026-10-11","downloadURL":"https://starforgejo.dev/projects/MeloNX/releases/download/2.7/MeloNX.ipa","size":49196463}]}"#.utf8)
        let app = try JSONDecoder().decode(RepositoryApp.self, from: data)
        XCTAssertEqual(app.browserDownloadURL?.path, "/projects/MeloNX/releases")
        XCTAssertEqual(app.latestVersion?.version, "2.7")
        XCTAssertEqual(app.latestVersion?.size, 49196463)
        XCTAssertTrue(try XCTUnwrap(app.latestVersion?.downloadURL).hasSuffix("/2.7/MeloNX.ipa"))
    }

    // MARK: - Fixtures and helpers

    @MainActor
    private func icon(_ color: UIColor, background: UIColor = .white) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            background.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            color.setFill()
            context.fill(CGRect(x: 20, y: 20, width: 24, height: 24))
        }
    }

    // MARK: - Test cases

    @MainActor
    func testIconPaletteFindsArtworkInsteadOfWhiteOrBlackBackground() throws {
        for background in [UIColor.white, .black, .clear] {
            for hue: CGFloat in [0, 0.10, 0.33, 0.50, 0.66, 0.80] {
                let image = icon(UIColor(hue: hue, saturation: 0.9, brightness: 0.8, alpha: 1), background: background)
                let theme = try XCTUnwrap(AppCardTheme.fromIcon(image))
                var actualHue: CGFloat = 0
                theme.startColor.getHue(&actualHue, saturation: nil, brightness: nil, alpha: nil)
                let distance = abs(actualHue - hue)
                XCTAssertLessThan(min(distance, 1 - distance), 0.04)
                XCTAssertLessThanOrEqual(AppCardTheme.luminance(theme.startColor), 0.085)
                XCTAssertLessThanOrEqual(AppCardTheme.luminance(theme.endColor), 0.035)
                XCTAssertGreaterThan(AppCardTheme.luminance(theme.buttonColor), 0.45)
            }
        }
    }

    @MainActor
    func testMonochromeIconsHaveStableFallbackIndependentOfListOrder() throws {
        XCTAssertNil(AppCardTheme.fromIcon(icon(.black)))
        let first = AppCardTheme.forApp(try app(), index: 0)
        let second = AppCardTheme.forApp(try app(), index: 999)
        XCTAssertEqual(first.startColor, second.startColor)
        XCTAssertEqual(first.buttonColor, second.buttonColor)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        first.startColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        XCTAssertEqual(saturation, 0, accuracy: 0.001)
    }
}
