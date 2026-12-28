import Foundation
import XCTest
@testable import ryP0

// MARK: - Installed App Update Tests

final class InstalledAppUpdateTests: XCTestCase {

    func testBundleRenameMatchesEachInstalledCopyToItsOwnHistory() throws {
        let card = app([
            version("1.2", date: "2026-10-22", bundle: "org.example.old"),
            version("1.3", date: "2026-10-26", bundle: "org.example.new")
        ], catalogID: "same-details-page")
        let catalog = snapshot([card])
        let old = try update(installed(bundle: "org.example.old", version: "1.2"), catalogs: [catalog])
        let new = try update(installed(bundle: "org.example.new", version: "1.2"), catalogs: [catalog])
        XCTAssertEqual(old.status, .upToDate)
        XCTAssertEqual(old.selectedCandidate?.version.version, "1.2")
        XCTAssertEqual(new.status, .updateAvailable)
        let candidate = try XCTUnwrap(new.selectedCandidate)
        XCTAssertEqual(candidate.app.installationApp(for: candidate.version)?.bundleIdentifier, "org.example.new")
        XCTAssertEqual(candidate.app.id, card.id)
    }

    // MARK: - Test cases

    func testLatestVersionUsesNumericOrderInsteadOfPublicationDate() throws {
        let catalog = snapshot([app([
            version("1.9", date: "2026-10-18"),
            version("1.10", date: "2026-10-01")
        ])])
        let result = try update(installed(version: "1.9"), catalogs: [catalog])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.version.version, "1.10")
    }

    func testVersionPrefixAndTrailingZeroComponentsCompareEqually() throws {
        let result = try update(installed(version: "v1.2.0"),
            catalogs: [snapshot([app([version("1.2")])])])
        XCTAssertEqual(result.status, .upToDate)
    }

    func testSemverPrereleaseIdentifiersUseNumericOrder() throws {
        let result = try update(installed(version: "1.0-beta.2"), catalogs: [snapshot([app([
            version("1.0-beta.10", channel: "beta", date: "2026-10-01"),
            version("1.0-beta.2", channel: "beta", date: "2026-10-18")
        ])])])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.version.version, "1.0-beta.10")
    }

    func testStableSemverIsNewerThanItsPrerelease() throws {
        let result = try update(installed(version: "2.0-rc.1"),
            catalogs: [snapshot([app([version("2.0", channel: "release")])])])
        XCTAssertEqual(result.status, .updateAvailable)
    }

    func testHigherBuildUpdatesTheSameMarketingVersion() throws {
        let result = try update(installed(version: "1.0", build: "9"), catalogs: [snapshot([app([
            version("1.0", build: "9", date: "2026-10-18"),
            version("1.0", build: "10", date: "2026-10-01")
        ])])])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.version.buildVersion, "10")
    }

    func testBuildOnlyInstalledMetadataCanBeComparedToAvailableBuild() throws {
        let result = try update(installed(version: nil, build: "9"),
            catalogs: [snapshot([app([version("", build: "10")])])])
        XCTAssertEqual(result.status, .updateAvailable)
    }

    func testBuildOnlySourcesChooseHighestBuildRegardlessOfPublicationDate() throws {
        let result = try update(installed(version: nil, build: "9"), catalogs: [snapshot([app([
            version("", build: "9", date: "2026-10-18"),
            version("", build: "10", date: "2026-10-01")
        ])])])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.version.buildVersion, "10")
    }

    func testSemverBuildMetadataDoesNotChangeVersionPrecedence() throws {
        let result = try update(installed(version: "1.2.3+local.4"),
            catalogs: [snapshot([app([version("1.2.3+source.8")])])])
        XCTAssertEqual(result.status, .upToDate)
    }

    func testInstalledVersionAheadOfSourceIsNotAnUpdate() throws {
        let result = try update(installed(version: "3.0"),
            catalogs: [snapshot([app([version("2.9")])])])
        XCTAssertEqual(result.status, .newerInstalled)
    }

    func testMissingInstalledVersionCannotReportUpToDate() throws {
        let result = try update(installed(version: nil),
            catalogs: [snapshot([app([version("2.0")])])])
        XCTAssertEqual(result.status, .unknownVersion)
    }

    func testCustomLabelsAndActionsCommitsCannotBeOrderedAsVersions() throws {
        for (installedVersion, availableVersion, channel) in [
            ("custom-old", "custom-new", "release"),
            (String(repeating: "a", count: 40), String(repeating: "b", count: 40), "actions"),
            ("1234567", "2345678", "actions")
        ] {
            let result = try update(installed(version: installedVersion),
                catalogs: [snapshot([app([version(availableVersion, channel: channel)])])])
            XCTAssertEqual(result.status, .unknownVersion, "Unsupported version: \(availableVersion)")
        }
    }

    func testCustomVersionCandidateFallsBackToPublicationDateWithoutClaimingAnUpdate() throws {
        let result = try update(installed(version: "custom-old"), catalogs: [snapshot([app([
            version("custom-newest", date: "2026-10-18"),
            version("custom-older", date: "2026-10-01")
        ])])])
        XCTAssertEqual(result.selectedCandidate?.version.version, "custom-newest")
        XCTAssertEqual(result.status, .unknownVersion)
    }

    func testNewerCustomReleaseDoesNotOfferAnOlderNumericReleaseAsTheLatestUpdate() throws {
        let result = try update(installed(version: "1.0"), catalogs: [snapshot([app([
            version("custom-current", date: "2026-10-18"),
            version("2.0", date: "2026-10-01")
        ])])])
        XCTAssertEqual(result.selectedCandidate?.version.version, "custom-current")
        XCTAssertEqual(result.status, .unknownVersion)
    }

    func testCachedEqualVersionCannotClaimTheAppIsUpToDate() throws {
        let result = try update(installed(version: "2.0"),
            catalogs: [snapshot([app([version("2.0")])], cached: true)])
        XCTAssertEqual(result.status, .unknownVersion)
        XCTAssertEqual(result.selectedCandidate?.isCached, true)
    }

    func testKnownNewerCachedVersionCanStillOfferAnUpdate() throws {
        let result = try update(installed(version: "1.0"),
            catalogs: [snapshot([app([version("2.0")])], cached: true)])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.isCached, true)
    }

    func testMultipleSourcesNeedExplicitSelectionEvenWhenOneHasInstalledHistory() throws {
        let deviceApp = installed(version: "1.0")
        let catalogs = [
            snapshot([app([version("1.0"), version("2.0")])], sourceID: "first"),
            snapshot([app([version("3.0")])], sourceID: "second")
        ]
        let unresolved = try update(deviceApp, catalogs: catalogs)
        XCTAssertEqual(unresolved.status, .needsSelection)
        XCTAssertNil(unresolved.selectedCandidate)
        XCTAssertEqual(unresolved.candidates.count, 2)
        let choice = try XCTUnwrap(unresolved.candidates.first { $0.source.id == "second" })
        let resolved = try update(deviceApp, catalogs: catalogs, choices: [deviceApp.id: choice.id])
        XCTAssertEqual(resolved.status, .updateAvailable)
        XCTAssertEqual(resolved.selectedCandidate?.source.id, "second")
    }

    func testDistinctCatalogEntriesForOneBundleAlsoNeedSelection() throws {
        let result = try update(installed(version: "1.0"), catalogs: [snapshot([
            app([version("2.0")], catalogID: "original"),
            app([version("3.0")], catalogID: "modified")
        ])])
        XCTAssertEqual(result.status, .needsSelection)
        XCTAssertEqual(result.candidates.count, 2)
        XCTAssertNil(result.selectedCandidate)
    }

    func testStableAndBetaNeedSelectionWhenInstalledHistoryDoesNotIdentifyAChannel() throws {
        let result = try update(installed(version: "1.0"), catalogs: [snapshot([app([
            version("2.0", channel: "release"),
            version("3.0-beta.1", channel: "beta")
        ])])])
        XCTAssertEqual(result.status, .needsSelection)
        XCTAssertEqual(result.candidates.count, 2)
        XCTAssertNil(result.selectedCandidate)
    }

    func testExactHistoricalVersionSelectsOnlyItsExistingChannel() throws {
        let result = try update(installed(version: "1.0-beta.1"), catalogs: [snapshot([app([
            version("5.0", channel: "release"),
            version("1.0-beta.1", channel: "beta"),
            version("2.0-beta.1", channel: "beta")
        ])])])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.channel, .beta)
        XCTAssertEqual(result.selectedCandidate?.version.version, "2.0-beta.1")
    }

    func testInstalledBuildCanDisambiguateChannelsWithTheSameMarketingVersion() throws {
        let result = try update(installed(version: "1.0", build: "20"), catalogs: [snapshot([app([
            version("1.0", build: "10", channel: "release"),
            version("2.0", build: "30", channel: "release"),
            version("1.0", build: "20", channel: "beta"),
            version("1.5-beta.1", build: "25", channel: "beta")
        ])])])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.channel, .beta)
        XCTAssertEqual(result.selectedCandidate?.version.version, "1.5-beta.1")
    }

    func testSharedHistoricalVersionDoesNotGuessBetweenChannels() throws {
        let result = try update(installed(version: "1.0"), catalogs: [snapshot([app([
            version("1.0", channel: "release"), version("2.0", channel: "release"),
            version("1.0", channel: "beta"), version("3.0-beta.1", channel: "beta")
        ])])])
        XCTAssertEqual(result.status, .needsSelection)
    }

    func testExplicitChoiceOverridesHistoricalChannelAndRemainsWithinThatChannel() throws {
        let deviceApp = installed(version: "1.0-beta.1")
        let catalogs = [snapshot([app([
            version("1.0-beta.1", channel: "beta"), version("9.0-beta.1", channel: "beta"),
            version("2.0", channel: "release")
        ])])]
        let automatic = try update(deviceApp, catalogs: catalogs)
        XCTAssertEqual(automatic.selectedCandidate?.channel, .beta)
        let stable = try XCTUnwrap(automatic.candidates.first { $0.channel == .release })
        let result = try update(deviceApp, catalogs: catalogs, choices: [deviceApp.id: stable.id])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.channel, .release)
        XCTAssertEqual(result.selectedCandidate?.version.version, "2.0")
    }

    func testSavedChoiceStillSelectsTheSameSourceAndChannelWhenAnUpdateIsPublished() throws {
        let deviceApp = installed(version: "1.0")
        let original = [snapshot([app([
            version("2.0", channel: "release"), version("3.0-beta.1", channel: "beta")
        ], catalogID: "example")])]
        let unresolved = try update(deviceApp, catalogs: original)
        let choice = try XCTUnwrap(unresolved.candidates.first { $0.channel == .beta })
        let changed = [snapshot([app([
            version("2.1", channel: "release"), version("4.0-beta.1", channel: "beta")
        ], catalogID: "example")])]
        let result = try update(deviceApp, catalogs: changed, choices: [deviceApp.id: choice.id])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.id, choice.id)
        XCTAssertEqual(result.selectedCandidate?.channel, .beta)
        XCTAssertEqual(result.selectedCandidate?.version.version, "4.0-beta.1")
    }

    func testDuplicateInstalledFoldersRemainIndependentAndKeepIndependentChoices() throws {
        let first = installed(id: "Applications/First.app", version: "1.0")
        let second = installed(id: "Applications/Second.app", version: "1.0")
        let catalogs = [snapshot([app([
            version("2.0", channel: "release"), version("3.0-beta.1", channel: "beta")
        ])])]
        let initial = InstalledAppUpdateMatcher.updates(for: [first, second], catalogs: catalogs)
        XCTAssertEqual(initial.count, 2)
        XCTAssertEqual(Set(initial.map(\.id)).count, 2)
        let firstRow = try XCTUnwrap(initial.first { $0.installed.id == first.id })
        let beta = try XCTUnwrap(firstRow.candidates.first { $0.channel == .beta })
        let results = InstalledAppUpdateMatcher.updates(for: [first, second], catalogs: catalogs,
            choices: [first.id: beta.id])
        XCTAssertEqual(results.first { $0.installed.id == first.id }?.selectedCandidate?.channel, .beta)
        XCTAssertEqual(results.first { $0.installed.id == first.id }?.status, .updateAvailable)
        XCTAssertEqual(results.first { $0.installed.id == second.id }?.status, .needsSelection)
    }

    func testProjectCardsMatchTheActualIPAMemberWithoutBorrowingThePrimaryIdentity() throws {
        let card = app([
            version("99.0", bundle: "org.example.app"),
            version("2.0", bundle: "org.example.extension"),
            version("100.0")
        ], project: true)
        let result = try update(installed(bundle: "org.example.extension", version: "1.0"),
            catalogs: [snapshot([card])])
        XCTAssertEqual(result.status, .updateAvailable)
        XCTAssertEqual(result.selectedCandidate?.version.version, "2.0")
        XCTAssertEqual(result.selectedCandidate?.version.ipaBundleIdentifier, "org.example.extension")
        XCTAssertEqual(result.candidates.count, 1)
        let unidentified = app([version("100.0")], project: true)
        let missing = try update(installed(version: "1.0"), catalogs: [snapshot([unidentified])])
        XCTAssertEqual(missing.status, .noSource)
        XCTAssertTrue(missing.candidates.isEmpty)
    }

    func testUnsafeDownloadURLsAreExcludedBeforeSelectingAnUpdate() throws {
        for url in ["", "not a URL", "http://example.com/app.ipa", "file:///tmp/app.ipa",
                    "https://user:secret@example.com/app.ipa"] {
            let result = try update(installed(version: "1.0"),
                catalogs: [snapshot([app([version("2.0", url: url)])])])
            XCTAssertEqual(result.status, .noSource, "Unsafe download URL: \(url)")
            XCTAssertTrue(result.candidates.isEmpty)
        }
        let result = try update(installed(version: "1.0"), catalogs: [snapshot([app([
            version("9.0", url: "http://example.com/app.ipa"), version("2.0")
        ])])])
        XCTAssertEqual(result.selectedCandidate?.version.version, "2.0")
        XCTAssertEqual(result.status, .updateAvailable)
    }

    func testUnmatchedAppRemainsVisibleWithoutASource() throws {
        let deviceApp = installed(bundle: "org.example.unlisted", version: "1.0")
        let result = try update(deviceApp, catalogs: [snapshot([app([version("2.0")])])])
        XCTAssertEqual(result.installed.id, deviceApp.id)
        XCTAssertEqual(result.status, .noSource)
        XCTAssertTrue(result.candidates.isEmpty)
    }

    func testUpdatesSortAvailableUpdatesFirstThenUpToDateThenNoSourceAtBottom() throws {
        let missing = installed(id: "Applications/Missing.app", bundle: "org.example.missing", version: "1.0")
        let current = installed(id: "Applications/Current.app", bundle: "org.example.current", version: "2.0")
        let outdated = installed(id: "Applications/Outdated.app", bundle: "org.example.outdated", version: "1.0")
        let catalog = snapshot([
            RepositoryApp(name: "Current", bundleIdentifier: "org.example.current", developerName: "Dev",
                          subtitle: nil, localizedDescription: nil, iconURL: "https://example.com/icon.png",
                          tintColor: nil, category: nil, updatePolicy: nil, githubURL: nil,
                          screenshots: nil, screenshotURLs: nil, automation: nil, importSource: nil,
                          status: nil, versions: [version("2.0")], appPermissions: nil,
                          catalogID: nil, githubProjectCard: nil),
            RepositoryApp(name: "Outdated", bundleIdentifier: "org.example.outdated", developerName: "Dev",
                          subtitle: nil, localizedDescription: nil, iconURL: "https://example.com/icon.png",
                          tintColor: nil, category: nil, updatePolicy: nil, githubURL: nil,
                          screenshots: nil, screenshotURLs: nil, automation: nil, importSource: nil,
                          status: nil, versions: [version("2.0")], appPermissions: nil,
                          catalogID: nil, githubProjectCard: nil)
        ])
        let results = InstalledAppUpdateMatcher.updates(for: [missing, current, outdated], catalogs: [catalog])
        XCTAssertEqual(results.map(\.status), [.updateAvailable, .upToDate, .noSource])
    }

    // MARK: - Fixtures and helpers

    func testAllReleaseTrackingFollowsActionsAfterAnIdentifiedInstalledRelease() throws {
        let local = installed(version: "1.0")
        let catalogs = [snapshot([app([
            version("1.0", date: "2026-10-01"),
            version("2.0", date: "2026-10-10"),
            version("3.0-beta.1", channel: "beta", date: "2026-10-11"),
            version(String(repeating: "a", count: 40), channel: "actions", date: "2026-10-12")
        ])])]
        let original = try update(local, catalogs: catalogs)
        XCTAssertEqual(original.selectedCandidate?.channel, .release)
        let tracked = try update(local, catalogs: catalogs, trackAll: true)
        XCTAssertEqual(tracked.selectedCandidate?.channel, .actions)
        XCTAssertEqual(tracked.status, .updateAvailable)
        XCTAssertTrue(tracked.tracksAllReleases)
        XCTAssertNil(tracked.note)
    }

    func testAllReleaseTrackingUsesNewestPublicationAndRetainsTheSavedSourceAndChannel() throws {
        let local = installed(version: "1.0")
        let catalogs = [snapshot([app([
            version("1.0", date: "2026-10-01"),
            version("9.0", date: "2026-10-10"),
            version("2.0-beta.1", channel: "beta", date: "2026-10-12")
        ])]), snapshot([app([version("99.0", date: "2026-10-20")])], sourceID: "fork")]
        let unresolved = try update(local, catalogs: catalogs, trackAll: true)
        XCTAssertEqual(unresolved.status, .needsSelection)
        let chosen = try XCTUnwrap(unresolved.candidates.first { $0.source.id == "example" && $0.channel == .release })
        let choices = [local.id: chosen.id]
        let tracked = try update(local, catalogs: catalogs, choices: choices, trackAll: true)
        XCTAssertEqual(tracked.selectedCandidate?.source.id, "example")
        XCTAssertEqual(tracked.selectedCandidate?.channel, .beta)
        XCTAssertEqual(tracked.status, .updateAvailable)
        let restored = try update(local, catalogs: catalogs, choices: choices)
        XCTAssertEqual(restored.selectedCandidate?.channel, .release)
    }

    func testAllReleaseTrackingKeepsChosenEntryWhenItsOldChannelDisappears() throws {
        let local = installed(version: "1.0")
        let first = try update(local, catalogs: [snapshot([app([version("2.0")], catalogID: "kept")])])
        let chosen = try XCTUnwrap(first.selectedCandidate)
        let changed = [snapshot([app([version("3.0-beta.1", channel: "beta")], catalogID: "kept"),
                                 app([version("99.0")], catalogID: "fork")])]
        let result = try update(local, catalogs: changed, choices: [local.id: chosen.id], trackAll: true)
        XCTAssertEqual(result.selectedCandidate?.entryID, chosen.entryID)
        XCTAssertEqual(result.selectedCandidate?.channel, .beta)
    }

    func testActionsAndCustomVersionsAreOfferedImmediatelyWithoutAStoredCheckpoint() throws {
        let local = installed(version: "unidentified-build")
        let first = [snapshot([app([version("1234567", channel: "actions", date: "2026-10-10")])])]
        let initial = try update(local, catalogs: first, trackAll: true)
        XCTAssertEqual(initial.status, .updateAvailable)
        XCTAssertNil(initial.note)
        // The smaller numeric-looking commit is a later publication, not a downgrade.
        let changed = [snapshot([app([version("0000001", channel: "actions", date: "2026-10-11")])])]
        XCTAssertEqual(try update(installed(version: "1234567"), catalogs: changed, trackAll: true).status, .updateAvailable)
        XCTAssertEqual(try update(installed(version: "0000001"), catalogs: changed, trackAll: true).status, .upToDate)
        let custom = [snapshot([app([version("audit-1727", channel: "prerelease")])])]
        XCTAssertEqual(try update(installed(version: "1.0"), catalogs: custom, trackAll: true).status, .updateAvailable)
    }

    func testAllReleaseTrackingUsesTheNewestReleaseBeforeApplyingPackagePreference() throws {
        let catalog = snapshot([app([
            version("new-commit", channel: "actions", date: "2026-10-11", url: "https://example.com/new.tipa"),
            version("old-commit", channel: "actions", date: "2026-10-10", url: "https://example.com/old.ipa")
        ])])
        let result = try update(installed(version: "1.0"), catalogs: [catalog], trackAll: true)
        XCTAssertEqual(result.selectedCandidate?.version.version, "new-commit")
        XCTAssertEqual(result.status, .updateAvailable)
    }

    func testUndatedOrCachedActionsDoNotClaimVerifiedInstallationState() throws {
        let local = installed(version: "1.0")
        let badDate = [snapshot([app([version("1.0", date: "2026-10-01"),
            version("abcdef", channel: "actions", date: "invalid")])])]
        XCTAssertEqual(try update(local, catalogs: badDate, trackAll: true).selectedCandidate?.channel, .release)
        let cached = [snapshot([app([version("abcdef", channel: "actions")])], cached: true)]
        XCTAssertEqual(try update(installed(version: "abcdef"), catalogs: cached, trackAll: true).status, .unknownVersion)
    }

    private func update(_ installed: InstalledApplication, catalogs: [InstalledCatalogSnapshot],
                        choices: [String: String] = [:], trackAll: Bool = false) throws -> InstalledAppUpdate {
        try XCTUnwrap(InstalledAppUpdateMatcher.updates(for: [installed], catalogs: catalogs, choices: choices,
            trackAllReleases: trackAll).first)
    }

    private func installed(id: String = "Applications/Example.app", bundle: String = "org.example.app",
                           version: String?, build: String? = nil) -> InstalledApplication {
        InstalledApplication(id: id, name: "Example", bundleIdentifier: bundle, version: version,
            buildVersion: build, bundleURL: URL(fileURLWithPath: "/LiveContainer/\(id)"),
            iconURL: nil, locationName: "LiveContainer")
    }

    private func snapshot(_ apps: [RepositoryApp], sourceID: String = "example", cached: Bool = false) -> InstalledCatalogSnapshot {
        let source = RepositorySource(id: sourceID, name: sourceID,
            url: "https://example.com/\(sourceID).json", iconURL: nil, isBuiltIn: false)
        let repository = Repository(name: sourceID, identifier: sourceID, sourceURL: source.url,
            iconURL: nil, categories: nil, news: nil, apps: apps)
        return InstalledCatalogSnapshot(source: source, repository: repository, isCached: cached)
    }

    private func app(_ versions: [AppVersion], catalogID: String? = nil, project: Bool = false) -> RepositoryApp {
        RepositoryApp(name: "Example", bundleIdentifier: "org.example.app", developerName: "Developer",
            subtitle: nil, localizedDescription: nil, iconURL: "https://example.com/icon.png",
            tintColor: nil, category: nil, updatePolicy: nil, githubURL: nil,
            screenshots: nil, screenshotURLs: nil, automation: nil, importSource: nil,
            status: nil, versions: versions, appPermissions: nil,
            catalogID: catalogID, githubProjectCard: project ? true : nil)
    }

    private func version(_ value: String, build: String? = nil, channel: String = "release",
                         date: String = "2026-10-18", bundle: String? = nil,
                         url: String? = nil) -> AppVersion {
        AppVersion(version: value, buildVersion: build, date: date,
            downloadURL: url ?? "https://example.com/\(channel)/\(value)/\(build ?? "0").ipa",
            size: 100, sha256: nil, localizedDescription: nil, minOSVersion: nil,
            releaseChannel: channel, ipaBundleIdentifier: bundle)
    }
}
