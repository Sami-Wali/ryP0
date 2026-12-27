import XCTest
import SwiftUI
@testable import ryP0

// MARK: - GitHub Project Card Tests

final class GitHubProjectCardTests: XCTestCase {

    func testBundleRenamesKeepOnePageAndVersionSpecificDownloads() throws {
        var app = try renamedBundleFixture()
        app.githubProjectCard = nil
        app.bundleIdentifiers = ["org.example.retired", "org.example.player.old"]
        let originalID = app.id
        let current = try XCTUnwrap(app.versions.first { $0.version == "2" })
        let old = try XCTUnwrap(app.versions.first { $0.version == "1" })
        XCTAssertEqual(app.currentBundleIdentifier, "org.example.player.old", "Newest dated version drives the card.")
        XCTAssertEqual(app.knownBundleIdentifiers, ["org.example.player.old", "org.example.player", "org.example.retired"])
        XCTAssertEqual(app.installationApp(for: current)?.bundleIdentifier, "org.example.player")
        XCTAssertEqual(app.installationApp(for: old)?.bundleIdentifier, "org.example.player.old")
        XCTAssertEqual(app.installationApp(for: current)?.id, originalID)
        XCTAssertTrue(app.matches("org.example.retired"))
        XCTAssertTrue(app.matches("org.example.player"))
        let singleCurrent = RepositoryApp(name: app.name, bundleIdentifier: app.bundleIdentifier,
            developerName: app.developerName, subtitle: nil, localizedDescription: nil,
            iconURL: "", tintColor: nil, category: nil, updatePolicy: nil, githubURL: nil,
            screenshots: nil, screenshotURLs: nil, automation: nil, importSource: nil,
            status: nil, versions: [current], appPermissions: nil, catalogID: originalID,
            bundleIdentifiers: app.knownBundleIdentifiers)
        XCTAssertEqual(singleCurrent.currentBundleIdentifier, "org.example.player")
        XCTAssertTrue(singleCurrent.knownBundleIdentifiers.contains("org.example.retired"))
        XCTAssertEqual(singleCurrent.id, originalID)
    }

    func testInvalidExplicitSingleAppIdentityCannotFallBackToTheCatalogBundle() throws {
        let app = try fixture(project: false)
        var version = app.versions[0]
        version.ipaBundleIdentifier = "org.example/invalid"
        XCTAssertNil(app.installationIdentity(for: version))
        XCTAssertNil(app.installationApp(for: version))
    }

    // MARK: - Test cases

    func testLegacyPortsSeparateSourceProjectsFromReadyPackagesWithoutNewMetadata() throws {
        for download in ["https://example.com/game.ipa", "https://example.com/game.TIPA?download=1",
                         "https://example.com/download/42"] {
            let ready = try portFixture(downloads: [download])
            XCTAssertNil(ready.portDistribution)
            XCTAssertEqual(ready.portSection, .readyIPA)
            XCTAssertFalse(ready.isSourceOnlyPort)
            XCTAssertNotNil(ready.preferredInstallVersion)
        }
        let source = try portFixture(downloads: [])
        XCTAssertEqual(source.portSection, .sourceCode)
        XCTAssertTrue(source.isSourceOnlyPort)
        XCTAssertNil(source.preferredInstallVersion)
    }

    func testSourceArchivesAndInvalidLinksDoNotBecomeReadyToInstallPorts() throws {
        let source = try portFixture(category: " ports ", downloads: [
            "https://example.com/source.zip", "https://example.com/game.apk",
            "https://example.com/README.md", "http://example.com/game.ipa",
            "https://username:password@example.com/game.ipa",
        ])
        XCTAssertEqual(source.portSection, .sourceCode)
        XCTAssertNil(source.preferredInstallVersion)
        for version in source.versions {
            XCTAssertNil(source.installationIdentity(for: version))
            XCTAssertNil(source.installationApp(for: version))
        }
        XCTAssertTrue(ReleaseFeedEntry.entries(apps: [source]).isEmpty,
                      "Build projects must not appear as downloadable app updates.")
    }

    func testExplicitSourceProjectCannotInstallAfterCategoryChangesOrVersionsAppear() throws {
        var source = try portFixture(category: "Games", distribution: "source-code",
                                     downloads: ["https://example.com/game.ipa"])
        source.githubProjectCard = true
        XCTAssertEqual(source.portSection, .sourceCode)
        XCTAssertTrue(source.isSourceOnlyPort)
        XCTAssertNil(source.preferredInstallVersion)
        XCTAssertTrue(source.projectMembers.isEmpty)
        XCTAssertFalse(source.hasMultipleProjectMembers)
        let version = try XCTUnwrap(source.versions.first)
        XCTAssertNil(source.installationIdentity(for: version))
        XCTAssertNil(source.installationApp(for: version))
    }

    func testExplicitReadyAndUnknownFuturePortMetadataKeepCatalogReadable() throws {
        let ready = try portFixture(distribution: "ready-ipa", downloads: [])
        XCTAssertEqual(ready.portSection, .readyIPA, "An explicit administrator choice remains authoritative.")
        XCTAssertFalse(ready.isSourceOnlyPort)
        let future = try portFixture(distribution: "future-distribution", downloads: [])
        XCTAssertEqual(future.portDistribution, "future-distribution")
        XCTAssertEqual(future.portSection, .sourceCode, "Unknown metadata must use the legacy fallback, not reject the catalog.")
        let futureReady = try portFixture(distribution: "future-distribution",
                                          downloads: ["https://example.com/game.ipa"])
        XCTAssertEqual(futureReady.portSection, .readyIPA)
    }

    func testSourcePortCannotAcquireAnInstallActionFromFetchedReleaseHistory() throws {
        let source = try portFixture(distribution: "source-code", downloads: [])
        let package = AppVersion(version: "1", buildVersion: nil, date: "2026-10-01",
            downloadURL: "https://example.com/unrelated.ipa", size: 1, sha256: nil,
            localizedDescription: nil, minOSVersion: nil, releaseChannel: "release")
        let history = GitHubReleaseHistory(projectURL: URL(string: source.githubURL!)!,
            versions: [package], preferredVersion: package, fetchedAt: Date())
        for managed in [true, false] {
            XCTAssertTrue(ReleaseVersionSelection.versions(for: source, liveHistory: history,
                managedCatalog: managed).isEmpty)
            XCTAssertNil(ReleaseVersionSelection.latest(for: source, liveHistory: history,
                managedCatalog: managed))
        }
    }

    func testLegacyNonPortAndNonGitHubEntriesAreNotReclassifiedAsBuildProjects() throws {
        for app in [try portFixture(category: "Tools", downloads: []),
                    try portFixture(projectURL: "https://example.com/game", downloads: []),
                    try portFixture(projectURL: "https://github.com/owner", downloads: [])] {
            XCTAssertEqual(app.portSection, .readyIPA)
            XCTAssertFalse(app.isSourceOnlyPort)
        }
    }

    func testLegacySourceRetainsIdentityAndVersionSelectionWithoutProjectFields() throws {
        let app = try fixture(project: false)
        XCTAssertNil(app.githubProjectCard)
        XCTAssertTrue(app.projectMembers.isEmpty)
        XCTAssertFalse(app.hasMultipleProjectMembers)
        XCTAssertEqual(app.preferredInstallVersion?.version, "2.0-beta")
        let other = try XCTUnwrap(app.versions.first { $0.ipaBundleIdentifier == "org.example.tunnel" })
        XCTAssertEqual(app.installationIdentity(for: other)?.bundleIdentifier, "org.example.tunnel")
        XCTAssertEqual(app.installationApp(for: other)?.name, "Example Project")
        XCTAssertEqual(app.installationApp(for: other)?.versions.count, 1)

        let legacyData = Data("""
        {"name":"Old App","bundleIdentifier":"org.example.old","developerName":"Developer",
         "iconURL":"https://example.com/icon.png","versions":[{"version":"1.0","date":"2026-10-01",
         "downloadURL":"https://example.com/old.ipa","size":1}]}
        """.utf8)
        let legacy = try JSONDecoder().decode(RepositoryApp.self, from: legacyData)
        XCTAssertNil(legacy.githubProjectCard)
        XCTAssertNil(legacy.versions.first?.ipaBundleIdentifier)
        XCTAssertNil(legacy.versions.first?.sourceAppName)
        XCTAssertEqual(legacy.versions.first?.id, "1.0|https://example.com/old.ipa")
        XCTAssertEqual(legacy.installationIdentity(for: legacy.versions[0])?.bundleIdentifier, legacy.bundleIdentifier)
    }

    func testOneProjectCardGroupsAllChannelsAndSameNamedVersionsByActualIPAIdentity() throws {
        let app = try fixture()
        let repository = Repository(name: "Catalog", identifier: "example", sourceURL: nil,
            iconURL: nil, categories: nil, news: nil, apps: [app])
        XCTAssertEqual(CatalogBrowseIndex(repository: repository).apps.count, 1)
        XCTAssertEqual(app.id, "github-example-project")
        XCTAssertEqual(app.projectMembers.count, 2)
        XCTAssertTrue(app.hasMultipleProjectMembers)
        XCTAssertEqual(Set(app.projectMembers.map(\.bundleIdentifier)), ["org.example.standard", "org.example.tunnel"])
        let standard = try XCTUnwrap(app.projectMembers.first { $0.bundleIdentifier == "org.example.standard" })
        let tunnel = try XCTUnwrap(app.projectMembers.first { $0.bundleIdentifier == "org.example.tunnel" })
        XCTAssertEqual(standard.name, "Standard")
        XCTAssertEqual(standard.versions.count, 3)
        XCTAssertEqual(tunnel.name, "Tunnel")
        XCTAssertEqual(tunnel.versions.count, 2)
        XCTAssertEqual(standard.versions.filter { $0.version == "1.0" }.count, 2)
        XCTAssertEqual(Set(app.versions.map(\.id)).count, app.versions.count)
        XCTAssertTrue(app.matches("Tunnel"))
        XCTAssertTrue(app.matches("org.example.tunnel"))
    }

    func testEachMemberPrefersItsNewestNonActionsVersionAndActionsOnlyFallsBack() throws {
        let app = try fixture()
        let standard = try XCTUnwrap(app.projectMembers.first { $0.bundleIdentifier == "org.example.standard" })
        let tunnel = try XCTUnwrap(app.projectMembers.first { $0.bundleIdentifier == "org.example.tunnel" })
        XCTAssertEqual(standard.preferredInstallVersion?.version, "2.0-beta")
        XCTAssertEqual(standard.preferredInstallVersion?.releaseChannel, "beta")
        XCTAssertEqual(tunnel.preferredInstallVersion?.version, "new-commit")
        XCTAssertEqual(tunnel.preferredInstallVersion?.releaseChannel, "actions")

        let grouping = VersionChannelGrouping(versions: app.versions)
        XCTAssertEqual(grouping.allVersions.count, 2, "All still excludes Actions builds")
        XCTAssertEqual(grouping.filtered(by: .actions).count, 3)
        XCTAssertEqual(app.projectMembers(in: grouping.allVersions).count, 1)
    }

    func testQuickInstallCombinesRenamedBundleHistoryForAnyAppNameWithoutChangingIdentity() throws {
        for name in ["Example Player", "مشغل الفيديو"] {
            let app = try renamedBundleFixture(name: name)
            let choices = app.projectInstallMembers
            XCTAssertEqual(choices.count, 1)
            let current = try XCTUnwrap(choices.first)
            XCTAssertEqual(current.name, name)
            XCTAssertEqual(current.bundleIdentifier, "org.example.player")
            let version = try XCTUnwrap(current.preferredInstallVersion)
            XCTAssertEqual(version.version, "2")
            XCTAssertEqual(app.installationApp(for: version)?.bundleIdentifier, "org.example.player")
            XCTAssertEqual(app.projectMembers.count, 2, "Older identities must remain in View All Versions.")
            XCTAssertEqual(app.projectMembers.flatMap(\.versions).count, 3)
            let old = try XCTUnwrap(app.versions.first)
            XCTAssertEqual(app.installationApp(for: old)?.bundleIdentifier, "org.example.player.old")
            XCTAssertEqual(app.projectInstallMembers(in: app.versions.reversed()).map(\.bundleIdentifier),
                           choices.map(\.bundleIdentifier), "Input ordering must not select the older identity.")
        }
    }

    func testQuickInstallNormalizesNamesButKeepsDifferentlyNamedAppsSeparate() throws {
        for currentName in ["  example   PLAYER  ", "Ｅｘａｍｐｌｅ　Ｐｌａｙｅｒ"] {
            let app = try renamedBundleFixture(currentName: currentName)
            XCTAssertEqual(app.projectInstallMembers.map(\.bundleIdentifier), ["org.example.player"])
        }
        let app = try renamedBundleFixture(currentName: "Another Player")
        XCTAssertEqual(app.projectInstallMembers.count, 2)
        XCTAssertEqual(Set(app.projectInstallMembers.map(\.name)), ["Example Player", "Another Player"])
        let existing = try fixture()
        XCTAssertEqual(existing.projectInstallMembers.map(\.name), ["Standard", "Tunnel"])
        XCTAssertTrue(try fixture(project: false).projectInstallMembers.isEmpty)
    }

    func testQuickInstallPrefersPublishedVersionsAndRetainsActionsOnlyFallback() throws {
        let app = try renamedBundleFixture()
        XCTAssertEqual(app.projectInstallMembers.first?.preferredInstallVersion?.version, "2",
                       "A newer CI build for an old identity must not displace a published package.")
        let actionsOnly = try renamedBundleFixture(onlyActions: true)
        XCTAssertEqual(actionsOnly.projectInstallMembers.count, 1)
        XCTAssertEqual(actionsOnly.projectInstallMembers.first?.preferredInstallVersion?.version, "3")
        let old = try XCTUnwrap(app.versions.first)
        XCTAssertEqual(app.projectInstallMembers(in: [old]).first?.bundleIdentifier, "org.example.player.old",
                       "An explicit historical version selection must stay available.")
        var invalid = old
        invalid = AppVersion(version: invalid.version, buildVersion: invalid.buildVersion, date: "2099-01-01",
            downloadURL: "file:///invalid.ipa", size: 1, sha256: nil, localizedDescription: nil,
            minOSVersion: nil, releaseChannel: "release", ipaBundleIdentifier: "org.example.invalid", sourceAppName: app.name)
        XCTAssertEqual(app.projectInstallMembers(in: app.versions + [invalid]).map(\.bundleIdentifier), ["org.example.player"])
    }

    func testSelectedIPAUsesItsOwnIdentityButDownloadsKeepTheProjectCatalogLink() throws {
        let app = try fixture()
        let tunnel = try XCTUnwrap(app.projectMembers.first { $0.bundleIdentifier == "org.example.tunnel" })
        let selected = try XCTUnwrap(tunnel.preferredInstallVersion)
        let identity = try XCTUnwrap(app.installationIdentity(for: selected))
        XCTAssertEqual(identity, AppInstallationIdentity(bundleIdentifier: "org.example.tunnel", name: "Tunnel"))
        let downloadApp = try XCTUnwrap(app.installationApp(for: selected))
        XCTAssertEqual(downloadApp.bundleIdentifier, "org.example.tunnel")
        XCTAssertEqual(downloadApp.name, "Tunnel")
        XCTAssertEqual(downloadApp.id, app.id)
        XCTAssertEqual(downloadApp.versions.map(\.id), [selected.id])
    }

    func testUnidentifiedProjectVersionsCannotInstallUsingThePrimaryBundleAsAGuess() throws {
        let app = try fixture()
        for bundle in [nil, "", "   ", "org.example/other", "org.example.other\nheader: bad"] as [String?] {
            var invalid = app.versions[0]
            invalid.ipaBundleIdentifier = bundle
            XCTAssertNil(app.installationIdentity(for: invalid))
            XCTAssertNil(app.installationApp(for: invalid))
            XCTAssertTrue(app.projectMembers(in: [invalid]).isEmpty)
        }
        var missingName = app.versions[3]
        missingName.sourceAppName = nil
        XCTAssertEqual(app.installationIdentity(for: missingName)?.name, "org.example.tunnel",
                       "Never label another member with the primary project's app name")
    }

    func testProjectHistoryCannotBeReplacedByUnvalidatedSingleAssetLiveHistory() throws {
        let app = try fixture()
        let live = GitHubReleaseHistory(projectURL: URL(string: "https://github.com/example/project")!,
            versions: [AppVersion(version: "Wrong live asset", buildVersion: nil,
                date: "2099-01-01", downloadURL: "https://example.com/wrong.ipa", size: 1,
                sha256: nil, localizedDescription: nil, minOSVersion: nil, releaseChannel: "release")],
            preferredVersion: nil, fetchedAt: Date())
        XCTAssertEqual(ReleaseVersionSelection.versions(for: app, liveHistory: live,
            managedCatalog: false).count, app.versions.count)
        XCTAssertEqual(ReleaseVersionSelection.latest(for: app, liveHistory: live,
            managedCatalog: false)?.version, "2.0-beta")
    }

    @MainActor func testNativeInstallMenusKeepInstallerIconsAndOrderingForAppsAndProjectMembers() async throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("Programmatic primary actions require iOS 17.4.") }
        let suite = "ryp0-project-install-menu-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: InstallerAvailability.showAllPreferenceKey)
        let regular = try fixture(project: false)
        let multiple = try fixture()
        let standard = try XCTUnwrap(multiple.projectMembers.first { $0.name == "Standard" })
        let single = RepositoryApp(name: multiple.name, bundleIdentifier: multiple.bundleIdentifier,
            developerName: multiple.developerName, subtitle: nil, localizedDescription: nil,
            iconURL: "", tintColor: nil, category: "Tools", updatePolicy: "daily",
            githubURL: multiple.githubURL, screenshots: nil, screenshotURLs: nil,
            automation: nil, importSource: nil, status: nil, versions: standard.versions,
            appPermissions: nil, catalogID: multiple.catalogID, githubProjectCard: true)
        let session = HTTPStubURLProtocol.session { _ in (404, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("project-menu-icons-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let icons = IconImageCache(directory: directory, session: session)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))

        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap { descendants($0) } }
        func actions(_ menu: UIMenu) -> [UIAction] {
            menu.children.flatMap { element in
                if let action = element as? UIAction { return [action] }
                return (element as? UIMenu).map(actions) ?? []
            }
        }
        func menus(_ menu: UIMenu) -> [UIMenu] {
            [menu] + menu.children.compactMap { $0 as? UIMenu }.flatMap(menus)
        }
        func assertOptions(_ menu: UIMenu, version: AppVersion, context: String) {
            let items = actions(menu)
            let titles = items.map(\.title)
            XCTAssertEqual(titles.first, context == "updates" ? String(localized: "Download Package") : version.packageDownloadTitle,
                           "\(context) must offer Download before its installer actions: \(titles)")
            let expected = LocalIPAInstaller.allCases.map(\.title)
            let installers = items.filter { expected.contains($0.title) }
            XCTAssertEqual(installers.map(\.title), expected, "\(context) must use the same installer choices and order.")
            for action in installers {
                XCTAssertNotNil(action.image, "\(context): \(action.title) needs its native menu icon.")
            }
        }

        let renamed = try renamedBundleFixture()
        let current = try XCTUnwrap(renamed.projectMembers.first { $0.bundleIdentifier == "org.example.player" })
        let updateVersion = try XCTUnwrap(regular.preferredInstallVersion)
        let installed = InstalledApplication(id: "menu-fixture", name: regular.name,
            bundleIdentifier: regular.bundleIdentifier, version: "0.1", buildVersion: nil,
            bundleURL: directory.appendingPathComponent("Fixture.app"), iconURL: nil, locationName: "Preview")
        let updateCandidate = InstalledUpdateCandidate(id: "menu-update", source: .builtIn, app: regular,
            version: updateVersion, channel: VersionChannel(updateVersion.releaseChannel), isCached: false,
            entryID: regular.id, history: regular.versions)
        let update = InstalledAppUpdate(installed: installed, candidates: [updateCandidate],
            selectedCandidate: updateCandidate, status: .updateAvailable, note: nil)
        let updateStore = InstalledAppsStore(defaults: defaults, hostedRoots: [])
        for (name, app, expectedMembers) in [
            ("regular", regular, []), ("single-member", single, single.projectMembers),
            ("multiple-members", multiple, multiple.projectMembers), ("renamed-bundle", renamed, [current]),
            ("renamed-details", renamed, [current]), ("updates", regular, [])
        ] {
            let content = Group {
                if name == "renamed-details" {
                    NavigationStack { AppDetailsScreen(app: app, descriptionClient: nil) }
                } else if name == "updates" {
                    VStack {
                        InstalledAppUpdateRow(entry: update, store: updateStore)
                        Spacer()
                    }
                } else {
                    VStack {
                        CatalogAppCard(app: app, index: 0, onOpen: {}, iconCache: icons)
                        Spacer()
                    }
                }
            }
            .padding(20)
            .environmentObject(CatalogStore())
            .defaultAppStorage(defaults)
            .environment(\.appVisualTheme, .standard)
            .preferredColorScheme(.dark)
            let host = UIHostingController(rootView: content)
            let previous = scene.windows.first(where: \.isKeyWindow)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { host.dismiss(animated: false); window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(350))
            host.view.layoutIfNeeded()
            let trigger = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIButton }.first { $0.menu != nil },
                                       "\(name) must expose the actual native Install menu.")
            let interaction = try XCTUnwrap(trigger.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
            defer { interaction.dismissMenu() }
            trigger.performPrimaryAction()
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertTrue(trigger.isHeld, "Inspect an opened native menu rather than a hand-built copy of its items.")
            let menu = try XCTUnwrap(trigger.menu)
            if expectedMembers.count > 1 {
                let expectedNames = expectedMembers.map(\.name)
                let memberMenus = menus(menu).filter { expectedNames.contains($0.title) }
                XCTAssertEqual(memberMenus.map(\.title).sorted(), expectedNames.sorted(),
                               "Multiple project members must keep their named submenus.")
                for member in expectedMembers {
                    let submenu = try XCTUnwrap(memberMenus.first { $0.title == member.name })
                    assertOptions(submenu, version: try XCTUnwrap(member.preferredInstallVersion), context: member.name)
                }
            } else {
                assertOptions(menu, version: try XCTUnwrap(expectedMembers.first?.preferredInstallVersion
                    ?? app.preferredInstallVersion), context: name)
                let memberNames = Set(app.projectMembers.map(\.name))
                XCTAssertFalse(menus(menu).contains { memberNames.contains($0.title) },
                               "One app must not produce repeated named submenus when its bundle identifier changes.")
                let rawBundles = Set([app.bundleIdentifier] + app.projectMembers.map(\.bundleIdentifier))
                XCTAssertFalse(actions(menu).contains { rawBundles.contains($0.title) },
                               "A one-app menu must not add a raw bundle-ID heading.")
            }
            if name == "single-member" || name.hasPrefix("renamed-") || name == "updates" {
                let format = UIGraphicsImageRendererFormat(); format.scale = window.screen.scale
                let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                    XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Native project Install menu with installer icons"
                attachment.lifetime = .keepAlways; add(attachment)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-project-installer-menu-\(name).png"))
            }
            interaction.dismissMenu()
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    @MainActor func testProjectDetailsRenderSeparateMemberHistoriesWithOneNativeRefreshControl() async throws {
        let original = try fixture()
        let tunnelRelease = AppVersion(version: "2.0-beta", buildVersion: nil,
            date: "2026-10-10T00:00:00Z", downloadURL: "https://example.com/beta/Tunnel.ipa", size: 123,
            sha256: nil, localizedDescription: nil, minOSVersion: nil, releaseChannel: "beta",
            sourceAssetName: "Tunnel.ipa", ipaBundleIdentifier: "org.example.tunnel", sourceAppName: "Tunnel")
        let app = RepositoryApp(name: original.name, bundleIdentifier: original.bundleIdentifier,
            developerName: original.developerName, subtitle: nil, localizedDescription: nil,
            iconURL: "", tintColor: nil, category: "Tools", updatePolicy: "daily",
            githubURL: original.githubURL, screenshots: nil, screenshotURLs: nil,
            automation: nil, importSource: nil, status: nil,
            versions: original.versions + [tunnelRelease], appPermissions: nil,
            catalogID: original.catalogID, githubProjectCard: true)
        let published = VersionChannelGrouping(versions: app.versions).allVersions
        XCTAssertEqual(app.projectMembers(in: published).map(\.name), ["Standard", "Tunnel"])
        XCTAssertEqual(app.projectMembers(in: published).map { $0.versions.count }, [2, 1])

        let session = HTTPStubURLProtocol.session { _ in (404, Data()) }
        defer { HTTPStubURLProtocol.release(session) }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("ryp0-project-card-\(UUID())")
        defer { try? FileManager.default.removeItem(at: cache) }
        let screenshotClient = AppScreenshotClient(session: session, directory: cache)
        let content = NavigationStack {
            AppDetailsScreen(app: app, screenshotClient: screenshotClient, descriptionClient: nil)
        }
        .environmentObject(CatalogStore())
        .environment(\.appVisualTheme, .orbit)
        .preferredColorScheme(.dark)
        let host = UIHostingController(rootView: content)
        let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previous?.windowScene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(600))
        host.view.layoutIfNeeded()
        func refreshScrolls(_ view: UIView) -> [UIScrollView] {
            let own = (view as? UIScrollView).flatMap { $0.refreshControl == nil ? nil : $0 }.map { [$0] } ?? []
            return own + view.subviews.flatMap { refreshScrolls($0) }
        }
        let scrolls = refreshScrolls(host.view)
        XCTAssertEqual(scrolls.count, 1, "Project histories must keep the existing single native details refresh owner")
        let scroll = try XCTUnwrap(scrolls.first)
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
        for (name, offset) in [("top", -scroll.adjustedContentInset.top), ("members", CGFloat(380))] {
            scroll.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            try await Task.sleep(for: .milliseconds(150))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "GitHub project card \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-project-details-\(name).png"))
        }
        XCTAssertTrue(scroll.refreshControl === scrolls.first?.refreshControl)
    }

    // MARK: - Fixtures and helpers

    private func renamedBundleFixture(name: String = "Example Player", currentName: String? = nil,
                                      onlyActions: Bool = false) throws -> RepositoryApp {
        let object: [String: Any] = [
            "catalogID": "github-renamed-bundle", "name": name,
            "bundleIdentifier": "org.example.player.old", "developerName": "Developer", "iconURL": "",
            "githubProjectCard": true,
            "versions": [
                version("1", date: "2025-01-01T00:00:00Z", channel: onlyActions ? "actions" : "release",
                        name: name, bundle: "org.example.player.old", path: "old.ipa"),
                version("2", date: "2026-10-10T12:00:00+03:00", channel: onlyActions ? "actions" : "release",
                        name: currentName ?? name, bundle: "org.example.player", path: "current.tipa"),
                version("3", date: "2026-10-11T08:00:00Z", channel: "actions",
                        name: name, bundle: "org.example.player.old", path: "ci.ipa")
            ]
        ]
        return try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func portFixture(category: String = "Ports", distribution: String? = nil,
                             projectURL: String = "https://github.com/example/game",
                             downloads: [String]) throws -> RepositoryApp {
        var object: [String: Any] = [
            "name": "Example Game", "bundleIdentifier": "org.example.game",
            "developerName": "Developer", "iconURL": "", "category": category,
            "githubURL": projectURL,
            "versions": downloads.enumerated().map { index, url in
                ["version": "\(index + 1)", "date": "2026-10-01", "downloadURL": url, "size": 123,
                 "ipaBundleIdentifier": "org.example.game"] as [String: Any]
            },
        ]
        if let distribution { object["portDistribution"] = distribution }
        return try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func fixture(project: Bool = true) throws -> RepositoryApp {
        var object: [String: Any] = [
            "catalogID": "github-example-project", "name": "Example Project",
            "bundleIdentifier": "org.example.standard", "developerName": "Developer",
            "iconURL": "https://example.com/icon.png", "githubURL": "https://github.com/example/project",
            "versions": [
                version("1.0", date: "2026-10-01T00:00:00Z", channel: "release", name: "Standard", bundle: "org.example.standard", path: "stable/App.ipa"),
                version("2.0-beta", date: "2026-10-10T00:00:00Z", channel: "beta", name: "Standard", bundle: "org.example.standard", path: "beta/Renamed.ipa"),
                version("1.0", date: "2026-10-16T00:00:00Z", channel: "actions", name: "Standard", bundle: "org.example.standard", path: "actions/standard/App.ipa"),
                version("old-commit", date: "2026-10-09T00:00:00Z", channel: "actions", name: "Tunnel", bundle: "org.example.tunnel", path: "actions/tunnel-old/App.ipa"),
                version("new-commit", date: "2026-10-17T00:00:00Z", channel: "actions", name: "Tunnel", bundle: "org.example.tunnel", path: "actions/tunnel-new/App.ipa")
            ]
        ]
        if project { object["githubProjectCard"] = true }
        return try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func version(_ version: String, date: String, channel: String, name: String,
                         bundle: String, path: String) -> [String: Any] {
        ["version": version, "date": date, "downloadURL": "https://example.com/" + path,
         "size": 123, "releaseChannel": channel, "sourceAppName": name,
         "ipaBundleIdentifier": bundle, "sourceAssetName": "App.ipa"]
    }
}
