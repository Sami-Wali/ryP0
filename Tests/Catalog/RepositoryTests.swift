import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Repository Tests

final class RepositoryTests: XCTestCase {


    func testOfficialFeedPermissionsSupportCurrentAltStoreAndLegacyFormats() throws {
        let decoder = JSONDecoder()
        let modern = try decoder.decode(AppPermissions.self, from: Data(#"{"entitlements":[{"name":"com.apple.security.application-groups"}],"privacy":[{"name":"LocalNetwork","usageDescription":"Netplay"}]}"#.utf8))
        XCTAssertEqual(modern.entitlements, ["com.apple.security.application-groups"])
        XCTAssertEqual(modern.privacy, ["LocalNetwork": "Netplay"])
        let legacy = try decoder.decode(AppPermissions.self, from: Data(#"{"entitlements":["example"],"privacy":{"Camera":"Scan"}}"#.utf8))
        XCTAssertEqual(legacy.entitlements, ["example"])
        XCTAssertEqual(legacy.privacy, ["Camera": "Scan"])
    }

    func testGitHubFileLinkNormalizesToRawJSON() throws {
        let url = try CatalogClient.normalizeSourceURL(
            "https://github.com/claration/feather/blob/main/app-repo.json"
        )
        XCTAssertEqual(url.absoluteString,
                       "https://raw.githubusercontent.com/claration/feather/main/app-repo.json")
    }

    func testRepositoryHomePageIsNotSilentlyRewritten() throws {
        let url = try CatalogClient.normalizeSourceURL("https://github.com/claration/feather")
        XCTAssertEqual(url.absoluteString, "https://github.com/claration/feather")
    }

    func testInsecureSourceIsRejected() {
        XCTAssertThrowsError(try CatalogClient.normalizeSourceURL(
            "http://example.com/repo.json"
        ))
    }

    func testCategoriesPreserveConfiguredOrderAndAddMissingOnes() throws {
        let json = """
        {
          "name": "Sample", "identifier": "sample", "categories": ["Games", "Tools", "games"],
          "apps": [{
            "name": "Example", "bundleIdentifier": "com.example.app",
            "developerName": "Example", "iconURL": "https://example.com/icon.png",
            "category": "Social", "versions": []
          }]
        }
        """
        let repository = try JSONDecoder().decode(Repository.self, from: Data(json.utf8))
        XCTAssertEqual(repository.orderedCategories, ["Games", "Tools", "Social"])
        XCTAssertTrue(repository.apps[0].matches("example"))
        XCTAssertTrue(repository.apps[0].matches("com.example.app"))
    }

    func testBlankCategoriesDoNotRenderAsEmptyButtons() throws {
        let json = """
        {
          "name":"Sample", "identifier":"sample",
          "categories":["Games", "", "   ", " games "],
          "apps":[
            {"name":"A", "bundleIdentifier":"a", "developerName":"D",
             "iconURL":"https://example.com/a.png", "category":"  ", "versions":[]},
            {"name":"B", "bundleIdentifier":"b", "developerName":"D",
             "iconURL":"https://example.com/b.png", "category":" Tools ", "versions":[]}
          ]
        }
        """
        let repository = try JSONDecoder().decode(Repository.self, from: Data(json.utf8))
        XCTAssertEqual(repository.orderedCategories, ["Games", "Tools"])
    }

    func testBrowseIndexFiltersCategoriesWithoutChangingCatalogOrder() throws {
        let json = """
        {
          "name":"Sample", "identifier":"sample", "categories":["Games", "Tools"],
          "apps":[
            {"name":"First", "bundleIdentifier":"first", "developerName":"A",
             "iconURL":"https://example.com/first.png", "category":" games ", "versions":[]},
            {"name":"Second", "bundleIdentifier":"second", "developerName":"B",
             "iconURL":"https://example.com/second.png", "category":"Tools", "versions":[]},
            {"name":"Third", "bundleIdentifier":"third", "developerName":"A",
             "iconURL":"https://example.com/third.png", "category":"GAMES", "versions":[]}
          ]
        }
        """
        let repository = try JSONDecoder().decode(Repository.self, from: Data(json.utf8))
        let index = CatalogBrowseIndex(repository: repository)

        XCTAssertEqual(index.apps(in: "Games", matching: "").map(\.id), ["first", "third"])
        XCTAssertEqual(index.apps(in: "gAmEs", matching: "third").map(\.id), ["third"])
        XCTAssertEqual(index.apps(in: nil, matching: "").map(\.id), ["first", "second", "third"])
        XCTAssertEqual(index.indices["third"], 2)
    }

    func testRepositoryExtractionHandlesFourteenThousandApps() throws {
        let apps = (0..<14_000).map { index in
            ["name": "App \(index)", "bundleIdentifier": "com.example.app\(index)",
             "developerName": "Example"]
        }
        let data = try JSONSerialization.data(withJSONObject: ["apps": apps])
        let candidates = try SourceImportClient.candidates(from: data)
        XCTAssertEqual(candidates.count, 14_000)
        XCTAssertEqual(candidates.last?.bundleID, "com.example.app13999")
    }

    func testBrowseIndexHandlesFourteenThousandApps() throws {
        let apps: [[String: Any]] = (0..<14_000).map { number in
            ["name": "App \(number)", "bundleIdentifier": "com.example.app\(number)",
             "developerName": "Example", "iconURL": "https://example.com/icon.png",
             "category": number.isMultiple(of: 2) ? "Games" : "Tools", "versions": []]
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "name": "Large source", "identifier": "large", "apps": apps
        ])
        let repository = try JSONDecoder().decode(Repository.self, from: data)
        let index = CatalogBrowseIndex(repository: repository)

        XCTAssertEqual(index.apps(in: "Games", matching: "").count, 7_000)
        XCTAssertEqual(index.apps(in: "Tools", matching: "").count, 7_000)
        XCTAssertEqual(index.apps(in: "Games", matching: "App 42").first?.id,
                       "com.example.app42")
    }

    func testRequestAcknowledgementNeedsOnlyCreatedID() throws {
        let reply = try JSONDecoder().decode(RequestCreated.self,
                                             from: Data(#"{"request":{"id":42,"name":"Example"}}"#.utf8))
        XCTAssertEqual(reply.request.id, 42)
    }

    func testCredentialedDownloadURLIsRejected() {
        XCTAssertNil(CatalogClient.secureURL("https://user:secret@example.com/app.ipa"))
    }

    func testOnlyCanonicalSourceCanEnableCatalogManagement() {
        XCTAssertTrue(RepositorySource.builtIn.isManagedCatalog)
        let changed = RepositorySource(id: RepositorySource.builtIn.id, name: "Other",
                                       url: "https://example.com/repo.json", iconURL: nil,
                                       isBuiltIn: true)
        XCTAssertFalse(changed.isManagedCatalog)
    }

    func testGitHubLiveProjectIgnoresCatalogMirror() throws {
        let json = """
        {
          "name": "Example", "bundleIdentifier": "com.example.app", "developerName": "Example",
          "iconURL": "https://example.com/icon.png",
          "githubURL": "https://github.com/example/project",
          "versions": [{"version":"1", "date":"2026-01-01", "downloadURL":"https://github.com/Sami-Wali/ryP0-repository/releases/download/v1/app.ipa", "size":0}]
        }
        """
        let app = try JSONDecoder().decode(RepositoryApp.self, from: Data(json.utf8))
        XCTAssertEqual(GitHubReleaseClient.projectURL(for: app)?.absoluteString,
                       "https://github.com/example/project")
    }

    func testLiveReleaseHistoryCanBeCachedBetweenLaunches() throws {
        let version = AppVersion(version: "1.2", buildVersion: nil, date: "2026-10-06T00:00:00Z",
                                 downloadURL: "https://github.com/example/project/releases/download/v1.2/App.ipa",
                                 size: 4096, sha256: nil, localizedDescription: nil, minOSVersion: nil,
                                 releaseChannel: "beta")
        let history = GitHubReleaseHistory(projectURL: URL(string: "https://github.com/example/project")!,
                                           versions: [version], preferredVersion: version, fetchedAt: Date())
        let restored = try JSONDecoder().decode(GitHubReleaseHistory.self,
                                                from: JSONEncoder().encode(history))
        XCTAssertEqual(restored.preferredVersion?.downloadURL, version.downloadURL)
        XCTAssertEqual(restored.versions.count, 1)
    }

    func testManagedCatalogKeepsPublishedVersionOverLiveHistory() throws {
        let json = """
        {
          "name": "Example", "bundleIdentifier": "com.example.app", "developerName": "Example",
          "iconURL": "https://example.com/icon.png",
          "githubURL": "https://github.com/example/project",
          "versions": [{"version":"1.0", "date":"2026-10-01",
                        "downloadURL":"https://example.com/1.0.ipa", "size":100}]
        }
        """
        let app = try JSONDecoder().decode(RepositoryApp.self, from: Data(json.utf8))
        let liveVersion = AppVersion(version: "2.0", buildVersion: nil, date: "2026-10-08",
                                     downloadURL: "https://example.com/2.0.ipa", size: 200,
                                     sha256: nil, localizedDescription: nil, minOSVersion: nil,
                                     releaseChannel: nil)
        let history = GitHubReleaseHistory(projectURL: URL(string: "https://github.com/example/project")!,
                                           versions: [liveVersion], preferredVersion: liveVersion,
                                           fetchedAt: Date())

        XCTAssertEqual(ReleaseVersionSelection.versions(for: app, liveHistory: history,
                                                         managedCatalog: true).first?.version, "1.0")
        XCTAssertEqual(ReleaseVersionSelection.latest(for: app, liveHistory: history,
                                                       managedCatalog: true)?.version, "1.0")
        XCTAssertEqual(ReleaseVersionSelection.latest(for: app, liveHistory: history,
                                                       managedCatalog: false)?.version, "2.0")
    }

    func testManagedVersionsSortByReleaseDateAndDecodeChannel() throws {
        let json = """
        {
          "name": "Example", "bundleIdentifier": "com.example.app", "developerName": "Example",
          "iconURL": "https://example.com/icon.png",
          "versions": [
            {"version":"beta", "date":"2026-10-07T00:00:00Z", "downloadURL":"https://example.com/beta.ipa", "size":100, "releaseChannel":"beta"},
            {"version":"stable", "date":"2026-10-08T00:00:00Z", "downloadURL":"https://example.com/stable.ipa", "size":100, "releaseChannel":"release"}
          ]
        }
        """
        let app = try JSONDecoder().decode(RepositoryApp.self, from: Data(json.utf8))
        XCTAssertEqual(app.latestVersion?.version, "stable")
        XCTAssertEqual(ReleaseVersionSelection.versions(for: app, liveHistory: nil,
                                                        managedCatalog: true).map(\.version), ["stable", "beta"])
        XCTAssertEqual(app.versions[0].releaseChannel, "beta")
    }

    func testDefaultInstallChoosesNewestNonActionsVersion() throws {
        let json = """
        {
          "name": "Example", "bundleIdentifier": "com.example.app", "developerName": "Example",
          "iconURL": "https://example.com/icon.png",
          "versions": [
            {"version":"actions", "date":"2026-10-10T00:00:00Z", "downloadURL":"https://example.com/actions.ipa", "size":100, "releaseChannel":"actions"},
            {"version":"release", "date":"2026-10-08T00:00:00Z", "downloadURL":"https://example.com/release.ipa", "size":100, "releaseChannel":"release"},
            {"version":"beta", "date":"2026-10-09T00:00:00Z", "downloadURL":"https://example.com/beta.ipa", "size":100, "releaseChannel":"beta"}
          ]
        }
        """
        let app = try JSONDecoder().decode(RepositoryApp.self, from: Data(json.utf8))

        XCTAssertEqual(app.latestVersion?.version, "actions")
        XCTAssertEqual(app.preferredInstallVersion?.version, "beta")
        XCTAssertEqual(ReleaseVersionSelection.latest(for: app, liveHistory: nil,
                                                       managedCatalog: true)?.version, "beta")
    }

    func testActionsOnlyAppUsesNewestActionsAsDefaultFallback() throws {
        let json = """
        {
          "name": "Example", "bundleIdentifier": "com.example.app", "developerName": "Example",
          "iconURL": "https://example.com/icon.png",
          "versions": [
            {"version":"actions", "date":"2026-10-10T00:00:00Z", "downloadURL":"https://example.com/actions.ipa", "size":100, "releaseChannel":"actions"}
          ]
        }
        """
        let app = try JSONDecoder().decode(RepositoryApp.self, from: Data(json.utf8))
        XCTAssertEqual(app.preferredInstallVersion?.version, "actions")
        XCTAssertEqual(ReleaseVersionSelection.latest(for: app, liveHistory: nil,
                                                       managedCatalog: true)?.version, "actions")
    }

    func testManagedCatalogDoesNotRequestLiveHistory() async throws {
        let json = """
        {
          "name": "Example", "bundleIdentifier": "com.example.app", "developerName": "Example",
          "iconURL": "https://example.com/icon.png",
          "githubURL": "https://github.com/example/project", "versions": []
        }
        """
        let app = try JSONDecoder().decode(RepositoryApp.self, from: Data(json.utf8))
        let history = try await GitHubReleaseClient.shared.history(for: app, managedCatalog: true)
        XCTAssertNil(history)
    }
}
