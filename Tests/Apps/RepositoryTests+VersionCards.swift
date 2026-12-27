import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Version Cards

extension RepositoryTests {

    // MARK: - Fixtures and helpers

    private func browserVersion(_ name: String, channel: String?, date: String) -> AppVersion {
        AppVersion(version: name, buildVersion: nil, date: date,
                   downloadURL: "https://example.invalid/\(name).ipa", size: 22_124_953,
                   sha256: nil, localizedDescription: "Bug fixes and performance improvements.",
                   minOSVersion: "17.0", releaseChannel: channel)
    }

    // MARK: - Test cases

    func testVersionTabsContainOnlyPresentChannelsAndCorrectCounts() {
        let versions = [browserVersion("1", channel: "release", date: "2026-10-06"),
                        browserVersion("2", channel: "beta", date: "2026-10-07"),
                        browserVersion("3", channel: "beta", date: "2026-10-08")]
        let grouping = VersionChannelGrouping(versions: versions)
        XCTAssertEqual(grouping.channels, [.release, .beta])
        XCTAssertEqual(grouping.count(for: .beta), 2)
        XCTAssertEqual(grouping.filtered(by: .beta).map(\.version), ["3", "2"])
        XCTAssertEqual(grouping.filtered(by: nil).count, 3)
    }

    func testVersionTabsKeepMissingUnknownAndAllRequestedTypes() {
        let channels: [String?] = ["release", "beta", "alpha", "nightly", "pre-release", "tag", "actions", nil, "custom"]
        let grouping = VersionChannelGrouping(versions: channels.enumerated().map {
            browserVersion("\($0.offset)", channel: $0.element, date: "2026-10-08")
        })
        XCTAssertEqual(grouping.channels, VersionChannel.allCases)
        XCTAssertEqual(grouping.count(for: .other), 2)
        XCTAssertEqual(grouping.filtered(by: nil).count, channels.count - 1)
        XCTAssertFalse(grouping.filtered(by: nil).contains { VersionChannel($0.releaseChannel) == .actions })
        XCTAssertEqual(grouping.filtered(by: .actions).map(\.version), ["6"])
        XCTAssertEqual(VersionChannel(" ACTIONS "), .actions)
        XCTAssertEqual(VersionChannel("nightly"), .nightly)
    }

    func testVersionTabRemovedAfterRefreshFallsBackToAll() {
        let grouping = VersionChannelGrouping(versions: [browserVersion("1", channel: "release", date: "2026-10-08")])
        XCTAssertEqual(grouping.filtered(by: .beta).map(\.version), ["1"])
        XCTAssertEqual(grouping.channels, [.release])
        XCTAssertTrue(VersionChannelGrouping(versions: []).channels.isEmpty)
    }

    func testVersionTabsSortActualDatesAndRetainDuplicateDateOrder() {
        let grouping = VersionChannelGrouping(versions: [
            browserVersion("older", channel: "beta", date: "2026-10-08T02:00:00+03:00"),
            browserVersion("newer", channel: "beta", date: "2026-10-08T00:00:00Z"),
            browserVersion("same", channel: "release", date: "2026-10-08T00:00:00.000Z"),
            browserVersion("invalid", channel: nil, date: "not a date")
        ])
        XCTAssertEqual(grouping.versions.map(\.version), ["newer", "same", "older", "invalid"])
    }

    func testPiliPlusReleaseLabelPreservesPackageIdentityAndNewestPublishedSelection() throws {
        let json = #"""
        {
          "name":"PiliPlus", "bundleIdentifier":"com.example.piliplus", "developerName":"PiliPlus",
          "iconURL":"", "githubProjectCard":true,
          "versions":[
            {"version":"2.1.6", "buildVersion":"5453", "date":"2026-10-05T00:00:00Z",
             "downloadURL":"https://github.com/bggRGjQaUbCoE/PiliPlus/releases/download/2.1.6/PiliPlus_ios_2.1.6%2B5453.ipa",
             "size":24400000, "releaseChannel":"release", "ipaBundleIdentifier":"com.example.piliplus", "sourceAppName":"PiliPlus"},
            {"version":"2.1.6", "buildVersion":"5472", "date":"2026-10-10T13:12:25Z",
             "downloadURL":"https://github.com/bggRGjQaUbCoE/PiliPlus/releases/download/2.1.6.2/PiliPlus_ios_2.1.6%2B5472.ipa",
             "size":24400000, "releaseChannel":"release", "ipaBundleIdentifier":"com.example.piliplus", "sourceAppName":"PiliPlus"},
            {"version":"2.1.6.1", "buildVersion":"5471", "date":"2026-10-10T07:11:03Z",
             "downloadURL":"https://github.com/bggRGjQaUbCoE/PiliPlus/releases/download/2.1.6.1/PiliPlus_ios_2.1.6%2B5471.ipa",
             "size":24400000, "releaseChannel":"release", "ipaBundleIdentifier":"com.example.piliplus", "sourceAppName":"PiliPlus"}
          ]
        }
        """#
        let app = try JSONDecoder().decode(RepositoryApp.self, from: Data(json.utf8))
        let grouped = VersionChannelGrouping(versions: app.versions).versions
        XCTAssertEqual(grouped.map(\.displayVersion), ["2.1.6.2", "2.1.6.1", "2.1.6"])
        let newest = try XCTUnwrap(grouped.first)
        XCTAssertEqual(newest.version, "2.1.6", "The release label must not replace the IPA's marketing version.")
        XCTAssertEqual(newest.buildVersion, "5472")
        XCTAssertEqual(newest.id, "2.1.6|\(newest.downloadURL)|com.example.piliplus")
        XCTAssertEqual(app.preferredInstallVersion?.id, newest.id)
        XCTAssertEqual(app.projectMembers.first?.preferredInstallVersion?.id, newest.id)
        XCTAssertEqual(app.versions.map(\.buildVersion), ["5453", "5472", "5471"],
                       "Presenting release tags must leave the source history unchanged.")

        let download = DownloadRecord(id: UUID(), name: app.name, appID: app.id, source: "test",
            iconURL: nil, version: newest.version, channel: newest.releaseChannel,
            remoteURL: newest.downloadURL, createdAt: Date(), phase: .completed, buildVersion: newest.buildVersion)
        XCTAssertEqual(download.displayVersion, "2.1.6.2 (5472)")
        XCTAssertEqual(download.version, "2.1.6")
        XCTAssertEqual(download.buildVersion, "5472")
    }

    func testMirroredReleaseLabelUsesOptionalValidatedUpstreamAssetMetadata() throws {
        let json = #"""
        {"version":"2.1.6", "buildVersion":"5472", "date":"2026-10-10T13:12:25Z",
         "downloadURL":"https://mirror.example.com/piliplus.ipa", "size":24400000, "releaseChannel":"release",
         "upstreamAssetURL":"https://www.github.com/bggRGjQaUbCoE/PiliPlus/releases/download/v2.1.6.2/PiliPlus_ios_2.1.6%2B5472.ipa"}
        """#
        let version = try JSONDecoder().decode(AppVersion.self, from: Data(json.utf8))
        XCTAssertEqual(version.displayVersion, "2.1.6.2")
        XCTAssertEqual(version.id, "2.1.6|https://mirror.example.com/piliplus.ipa")
        let restored = try JSONDecoder().decode(AppVersion.self, from: JSONEncoder().encode(version))
        XCTAssertEqual(restored.upstreamAssetURL, version.upstreamAssetURL)
        XCTAssertEqual(restored.displayVersion, version.displayVersion)

        var withoutOrigin = version
        withoutOrigin.upstreamAssetURL = nil
        XCTAssertEqual(withoutOrigin.displayVersion, "2.1.6")
        withoutOrigin.upstreamAssetURL = "https://github.com.evil.example/owner/repo/releases/download/2.1.6.2/app.ipa"
        XCTAssertEqual(withoutOrigin.displayVersion, "2.1.6")
    }

    func testReleaseLabelRejectsUntrustedURLsAndUnrelatedProjectTags() {
        let urls = [
            "http://github.com/owner/repo/releases/download/2.1.6.2/app.ipa",
            "https://github.com.evil.example/owner/repo/releases/download/2.1.6.2/app.ipa",
            "https://github.com@evil.example/owner/repo/releases/download/2.1.6.2/app.ipa",
            "https://user:password@github.com/owner/repo/releases/download/2.1.6.2/app.ipa",
            "https://github.com:8443/owner/repo/releases/download/2.1.6.2/app.ipa",
            "https://github.com/owner/repo/releases/tag/2.1.6.2",
            "https://github.com/owner/repo/blob/main/releases/download/2.1.6.2/app.ipa",
            "https://github.com/owner/repo/releases/download/latest/app.ipa",
            "https://github.com/owner/repo/releases/download/2026.10.10/app.ipa",
            "https://github.com/owner/repo/releases/download/3.0/app.ipa",
            "https://github.com/owner/repo/releases/download/2.1.60.2/app.ipa",
            "https://github.com/owner/repo/releases/download/2.1.6.2-beta/app.ipa",
            "https://github.com/owner/repo/releases/download/2.1.6.2%2Fextra/app.ipa"
        ]
        for url in urls {
            XCTAssertEqual(AppVersion.displayVersion("2.1.6", releaseChannel: "release", downloadURL: url),
                           "2.1.6", url)
        }
        XCTAssertEqual(AppVersion.displayVersion("2.1.6", releaseChannel: "release"), "2.1.6")
    }

    func testReleaseURLPresentationDoesNotReinterpretActionsBuilds() {
        let url = "https://github.com/owner/repo/releases/download/2.1.6.2/app.ipa"
        let sha = "4dbe0f9a626de801184a42c0be8d2cb105058e3d"
        XCTAssertEqual(AppVersion.displayVersion(sha, releaseChannel: "actions", downloadURL: url), "4dbe0f9")
        XCTAssertEqual(AppVersion.displayVersion("2.1.6", releaseChannel: "actions", downloadURL: url), "2.1.6")
        XCTAssertEqual(AppVersion.displayVersion("nightly", releaseChannel: "actions", downloadURL: url), "nightly")
        XCTAssertEqual(AppVersion.displayVersion(sha, releaseChannel: "release", downloadURL: url), sha)
    }

    @MainActor
    func testVersionCardAccommodatesLongTagsAndAccessibilityText() {
        var version = browserVersion("nightly-experimental-20261008-build-123456789", channel: "nightly", date: "2026-10-08")
        version.ipaBundleIdentifier = "com.example.experimental.nightly"
        version.sourceAssetName = "ExperimentalApp-nightly-20261008-build-123456789.ipa"
        for fontSize in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            for width: CGFloat in [280, 320, 353, 393, 720] {
                let host = UIHostingController(rootView: VersionCard(
                    version: version, dateText: "8 Oct 2026", isInstalling: false, onDownload: {}
                ) { EmptyView() }.environment(\.dynamicTypeSize, fontSize))
                let size = host.sizeThatFits(in: CGSize(width: width, height: 2000))
                XCTAssertLessThanOrEqual(size.width, width + 0.5, "Width \(width), text \(fontSize)")
                XCTAssertGreaterThan(size.height, 90)
                XCTAssertLessThan(size.height, 1800)
            }
        }
    }

    @MainActor
    func testCompactVersionCardLayoutAndPreview() async throws {
        var release = browserVersion("1.0.0", channel: "release", date: "2026-10-30")
        release.sourceAssetName = "MHGURecomp.ipa"
        release.ipaBundleIdentifier = "com.wisemanchris.mhgurecomp"
        let versions = [release,
                        browserVersion("1.3-beta.2", channel: "beta", date: "2026-10-07"),
                        browserVersion("nightly-20261008", channel: "nightly", date: "2026-10-08")]
        let card = UIHostingController(rootView: VersionCard(
            version: versions[0], dateText: "6 Oct 2026", isInstalling: false, onDownload: {}
        ) { EmptyView() }.environment(\.dynamicTypeSize, .large))
        let size = card.sizeThatFits(in: CGSize(width: 353, height: 1000))
        XCTAssertLessThanOrEqual(size.height, 180, "Package identity, actions and patch notes should remain compact on a phone")
        for scheme in [ColorScheme.light, .dark] {
            let preview = UIHostingController(rootView: VersionCardsTestPreview(versions: versions)
                .environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, .large).tint(.teal))
            preview.view.frame = CGRect(x: 0, y: 0, width: 393, height: 640)
            preview.view.backgroundColor = scheme == .dark ? .black : .systemGroupedBackground
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: preview.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = preview
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(nanoseconds: 200_000_000)
            preview.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: preview.view.bounds.size).image { _ in
                preview.view.drawHierarchy(in: preview.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Compact version cards and channel tabs - \(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-version-cards-\(scheme).png"))
        }

        let suite = "version-card-reference-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(AppAccent.rose.rawValue, forKey: "ryp0.native.accent")
        defer { defaults.removePersistentDomain(forName: suite) }
        let reference = AppVersion(version: "0.1", buildVersion: nil, date: "2026-11-06",
            downloadURL: "https://example.invalid/FNV-iOS-signed.ipa", size: 44_700_000,
            sha256: nil, localizedDescription: nil, minOSVersion: nil, releaseChannel: "pre-release",
            sourceAssetName: "FNV-iOS-signed.ipa", ipaBundleIdentifier: "dev.fnvshim.game")
        let build = AppVersion(version: "ios-build-19", buildVersion: nil, date: "2026-11-06",
            downloadURL: "https://example.invalid/FNV-iOS-build-signed.ipa", size: 45_800_000,
            sha256: nil, localizedDescription: nil, minOSVersion: nil, releaseChannel: "pre-release",
            sourceAssetName: "FNV-iOS-build-signed.ipa", ipaBundleIdentifier: "dev.fnvshim.game")
        for width: CGFloat in [320, 353, 393] {
            let heights = [reference, build].map { version in
                UIHostingController(rootView: VersionCard(version: version, dateText: "6 Nov 2026",
                    isInstalling: false, onDownload: {}) { EmptyView() }
                    .environment(\.dynamicTypeSize, .large))
                    .sizeThatFits(in: CGSize(width: width, height: 1000)).height
            }
            XCTAssertEqual(heights[0], heights[1], accuracy: 1,
                "A long build name must not push the date and size into another row at \(width)pt")
        }
        for width: CGFloat in [393, 720] {
            let preview = UIHostingController(rootView: ZStack {
                PS3Background(phase: 0)
                VStack(spacing: 10) {
                    ForEach([reference, build]) { version in
                        VersionCard(version: version, dateText: "6 Nov 2026", isInstalling: false, onDownload: {}) { EmptyView() }
                    }
                }
                .padding(20)
            }.environment(\.appVisualTheme, .ps3).environment(\.colorScheme, .dark)
                .environment(\.dynamicTypeSize, .large).defaultAppStorage(defaults))
            preview.view.frame = CGRect(x: 0, y: 0, width: width, height: 340)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: preview.view.frame)
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = preview
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(200))
            preview.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: preview.view.bounds.size).image { _ in
                preview.view.drawHierarchy(in: preview.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Reference version card - \(Int(width))pt"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-version-card-reference-\(Int(width)).png"))
        }
    }

    @MainActor
    func testVersionCardWithoutNotesOrDownloadAndRightToLeftLayout() {
        let version = AppVersion(version: "2.7.1", buildVersion: nil, date: "2026-10-06",
                                 downloadURL: "file:///private/package.ipa", size: .nan,
                                 sha256: nil, localizedDescription: "  ", minOSVersion: nil,
                                 releaseChannel: "pre-release")
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let host = UIHostingController(rootView: VersionCard(
                version: version, dateText: "٦ أكتوبر ٢٠٢٦", isInstalling: true, onDownload: {}
            ) { EmptyView() }.environment(\.layoutDirection, direction))
            let size = host.sizeThatFits(in: CGSize(width: 320, height: 1000))
            XCTAssertLessThanOrEqual(size.width, 320.5)
            XCTAssertGreaterThan(size.height, 50)
            XCTAssertLessThan(size.height, 180)
        }
    }
}

// MARK: - Version Cards Test Preview

private struct VersionCardsTestPreview: View {
    let versions: [AppVersion]
    @State private var selected: VersionChannel?
    var body: some View {
        let grouping = VersionChannelGrouping(versions: versions)
        VStack(alignment: .leading, spacing: 10) {
            VersionChannelTabs(grouping: grouping, selected: $selected)
            HStack {
                Text("Versions").font(.title3.bold())
                Text("\(grouping.filtered(by: selected).count)").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.up").foregroundStyle(.secondary)
            }
            ForEach(grouping.filtered(by: selected)) { version in
                VersionCard(version: version, dateText: "8 Oct 2026", isInstalling: false, onDownload: {}) { EmptyView() }
            }
            Spacer()
        }
        .padding(20).background(Color(uiColor: .systemGroupedBackground))
    }
}
