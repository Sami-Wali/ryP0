import Foundation

// MARK: - Catalog application and metadata

enum PortDistribution: String, CaseIterable, Identifiable, Sendable {
    case readyIPA = "ready-ipa"
    case sourceCode = "source-code"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .readyIPA: String(localized: "Ready to Install")
        case .sourceCode: String(localized: "Build It Yourself")
        }
    }
}

// MARK: - Catalog identity and metadata

struct RepositoryApp: Decodable, Identifiable, Sendable {
    var id: String { catalogID ?? bundleIdentifier }
    let name: String
    let bundleIdentifier: String
    let developerName: String
    let subtitle: String?
    let localizedDescription: String?
    let iconURL: String
    let tintColor: String?
    let category: String?
    let updatePolicy: String?
    let githubURL: String?
    let screenshots: AppScreenshots?
    let screenshotURLs: AppScreenshots?
    let automation: AppAutomation?
    let importSource: AppImportSource?
    let status: AppStatus?
    let versions: [AppVersion]
    let appPermissions: AppPermissions?
    var catalogID: String? = nil
    /// A single project card may contain multiple independently identified IPAs.
    /// Missing on legacy sources, whose existing app identity remains unchanged.
    var githubProjectCard: Bool? = nil
    /// Keep future source values decodable instead of making one unknown tab
    /// classification prevent the whole catalog from loading.
    var portDistribution: String? = nil
    /// Verified identities retained by automation, including releases pruned
    /// by its history limit. The catalog row's `id` remains stable.
    var bundleIdentifiers: [String]? = nil
    /// Downloads that require an interactive browser use this page instead of the IPA queue.
    var downloadPageURL: String? = nil

    var browserDownloadURL: URL? { CatalogClient.secureURL(downloadPageURL) }

    var currentBundleIdentifier: String {
        latestVersion.flatMap { installationIdentity(for: $0)?.bundleIdentifier } ?? bundleIdentifier
    }

    var knownBundleIdentifiers: [String] {
        var seen = Set<String>()
        let identities = [currentBundleIdentifier] + VersionChannelGrouping(versions: versions).versions
            .compactMap { installationIdentity(for: $0)?.bundleIdentifier }
            + (bundleIdentifiers ?? [])
        return identities.filter { Self.validBundleIdentifier($0) && seen.insert($0).inserted }
    }

    // MARK: - Port distribution and installable versions

    var portSection: PortDistribution {
        if let portDistribution, let explicit = PortDistribution(rawValue: portDistribution) { return explicit }
        let isPorts = category?.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Ports") == .orderedSame
        guard isPorts, let project = CatalogClient.secureURL(githubURL),
              ["github.com", "www.github.com"].contains(project.host?.lowercased() ?? ""),
              project.pathComponents.filter({ $0 != "/" }).count >= 2 else { return .readyIPA }
        let hasPackage = versions.contains { version in
            guard let url = CatalogClient.secureURL(version.downloadURL) else { return false }
            // Installer endpoints may redirect to a package without an extension.
            return url.pathExtension.isEmpty || ["ipa", "tipa"].contains(url.pathExtension.lowercased())
        }
        return hasPackage ? .readyIPA : .sourceCode
    }

    var isSourceOnlyPort: Bool { portSection == .sourceCode }

    // Rows need only the newest version, not a newly allocated/sorted history
    // every time an icon, favorite or installation state changes.
    var latestVersion: AppVersion? {
        versions.reduce(nil) { latest, candidate in
            guard let latest else { return candidate }
            return candidate.date > latest.date ? candidate : latest
        }
    }

    /// Prefer IPA by default within published versions. Actions becomes the
    /// fallback only when the app has no other downloadable channel.
    var preferredInstallVersion: AppVersion? {
        preferredInstallVersion(format: .ipa)
    }

    func preferredInstallVersion(format: AppPackageFormat) -> AppVersion? {
        guard !isSourceOnlyPort else { return nil }
        if githubProjectCard == true {
            let available = VersionChannelGrouping(versions: versions.filter {
                installationIdentity(for: $0) != nil
            }).versions
            return Self.preferredVersion(in: available, format: format, orderedByDate: true)
        }
        return Self.preferredVersion(in: versions, format: format)
    }

    static func preferredVersion(in versions: [AppVersion], format: AppPackageFormat,
                                 orderedByDate: Bool = false) -> AppVersion? {
        let published = versions.filter { VersionChannel($0.releaseChannel) != .actions }
        let candidates = format.preferredVersions(in: published.isEmpty ? versions : published)
        if orderedByDate { return candidates.first }
        // Catalog rows need a single winner. Avoid sorting and allocating date
        // formatters on every ordinary row render.
        return candidates.reduce(nil) { latest, candidate in
            guard let latest else { return candidate }
            return candidate.date > latest.date ? candidate : latest
        }
    }

    // MARK: - Multi-package project identity

    /// The catalog menu only needs to know whether it should offer a choice.
    /// Avoid sorting and parsing release history while laying out a card.
    var hasMultipleProjectMembers: Bool {
        guard githubProjectCard == true, !isSourceOnlyPort else { return false }
        var firstBundleID: String?
        for version in versions {
            guard let bundleID = Self.nonempty(version.ipaBundleIdentifier),
                  bundleID != firstBundleID, Self.validBundleIdentifier(bundleID) else { continue }
            if firstBundleID != nil { return true }
            firstBundleID = bundleID
        }
        return false
    }

    var projectMembers: [GitHubProjectMember] {
        projectMembers(in: versions)
    }

    /// Quick Install offers one current choice per displayed app name. A bundle
    /// rename must not add a second identically named menu for historical IPAs.
    /// Full histories and installation identities remain grouped by bundle ID.
    var projectInstallMembers: [GitHubProjectMember] {
        projectInstallMembers(in: versions)
    }

    func projectInstallMembers(in availableVersions: [AppVersion], preferredFormat: AppPackageFormat = .ipa) -> [GitHubProjectMember] {
        let members = projectMembers(in: availableVersions.filter { CatalogClient.secureURL($0.downloadURL) != nil })
        let defaults = members.compactMap { member in
            member.preferredInstallVersion(format: preferredFormat).map { (version: $0, member: member) }
        }
        let memberForVersion = Dictionary(uniqueKeysWithValues: defaults.map { ($0.version.id, $0.member) })
        let ordered = VersionChannelGrouping(versions: defaults.map(\.version)).versions
        let published = ordered.filter { VersionChannel($0.releaseChannel) != .actions }
        let actions = ordered.filter { VersionChannel($0.releaseChannel) == .actions }
        var names = Set<String>()
        // IPA/TIPA variants can have different bundle IDs but the same app
        // name. Resolve their format priority before deduplicating that name.
        let choices = [published, actions].flatMap { versions in
            versions.filter { $0.packageFormat == preferredFormat }
                + versions.filter { $0.packageFormat != preferredFormat }
        }
        return choices.compactMap { version -> GitHubProjectMember? in
            guard let member = memberForVersion[version.id] else { return nil }
            let name = member.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .precomposedStringWithCanonicalMapping
            return names.insert(name).inserted ? member : nil
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.bundleIdentifier < $1.bundleIdentifier : order == .orderedAscending
        }
    }

    func projectMembers(in availableVersions: [AppVersion]) -> [GitHubProjectMember] {
        guard githubProjectCard == true, !isSourceOnlyPort else { return [] }
        let identified = availableVersions.compactMap { version in
            installationIdentity(for: version).map { (version: version, identity: $0) }
        }
        let groups = Dictionary(grouping: identified) { $0.identity.bundleIdentifier }
        return groups.map { bundleID, versions in
            let ordered = VersionChannelGrouping(versions: versions.map(\.version)).versions
            // Use the newest supplied IPA display name, not the project's primary app.
            let name = ordered.compactMap { Self.nonempty($0.sourceAppName) }.first
                ?? (bundleID == bundleIdentifier ? self.name : bundleID)
            return GitHubProjectMember(bundleIdentifier: bundleID, name: name, versions: ordered)
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.bundleIdentifier < $1.bundleIdentifier : order == .orderedAscending
        }
    }

    func installationIdentity(for version: AppVersion) -> AppInstallationIdentity? {
        guard !isSourceOnlyPort else { return nil }
        if let bundleID = Self.nonempty(version.ipaBundleIdentifier) {
            guard Self.validBundleIdentifier(bundleID) else { return nil }
            return AppInstallationIdentity(bundleIdentifier: bundleID,
                name: githubProjectCard == true
                    ? (Self.nonempty(version.sourceAppName) ?? (bundleID == bundleIdentifier ? name : bundleID)) : name)
        }
        // Missing identity on a project member must never borrow another
        // member's bundle. Legacy single-app versions retain their old fallback.
        guard githubProjectCard != true else {
            return nil
        }
        return AppInstallationIdentity(bundleIdentifier: bundleIdentifier, name: name)
    }

    // MARK: - Package-specific installation view

    /// Downloads keep their project catalog link while carrying the selected
    /// IPA's real name and bundle identity into installer/download integrations.
    func installationApp(for version: AppVersion) -> RepositoryApp? {
        guard !isSourceOnlyPort else { return nil }
        guard let identity = installationIdentity(for: version) else { return nil }
        if githubProjectCard != true && identity.bundleIdentifier == bundleIdentifier { return self }
        return RepositoryApp(name: identity.name, bundleIdentifier: identity.bundleIdentifier,
            developerName: developerName, subtitle: subtitle, localizedDescription: localizedDescription,
            iconURL: iconURL, tintColor: tintColor, category: category, updatePolicy: updatePolicy,
            githubURL: githubURL, screenshots: screenshots, screenshotURLs: screenshotURLs,
            automation: automation, importSource: importSource, status: status, versions: [version],
            appPermissions: appPermissions, catalogID: id, githubProjectCard: githubProjectCard,
            portDistribution: portDistribution, downloadPageURL: downloadPageURL)
    }

    private static func nonempty(_ value: String?) -> String? {
        let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned?.isEmpty == false ? cleaned : nil
    }

    private static func validBundleIdentifier(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$", options: .regularExpression) != nil
    }

    // MARK: - Catalog search matching

    func matches(_ query: String) -> Bool {
        name.localizedCaseInsensitiveContains(query)
            || bundleIdentifier.localizedCaseInsensitiveContains(query)
            || developerName.localizedCaseInsensitiveContains(query)
            || (bundleIdentifiers?.contains { $0.localizedCaseInsensitiveContains(query) } ?? false)
            || versions.contains {
                ($0.sourceAppName?.localizedCaseInsensitiveContains(query) ?? false)
                    || ($0.ipaBundleIdentifier?.localizedCaseInsensitiveContains(query) ?? false)
            }
    }
}

// MARK: - Installation identity

struct AppInstallationIdentity: Equatable, Sendable {
    let bundleIdentifier: String
    let name: String
}

// MARK: - Project member versions

struct GitHubProjectMember: Identifiable, Sendable {
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    let name: String
    let versions: [AppVersion]

    /// CI builds never displace a published release for the same member. An
    /// Actions-only member still has an installable default.
    var preferredInstallVersion: AppVersion? {
        preferredInstallVersion(format: .ipa)
    }

    func preferredInstallVersion(format: AppPackageFormat) -> AppVersion? {
        RepositoryApp.preferredVersion(in: versions, format: format, orderedByDate: true)
    }
}

// MARK: - Optional source metadata

struct AppAutomation: Decodable, Sendable {
    let workflowPath: String?
    let sourceURL: String?
    let repository: String?
    let configId: String?
}

struct AppImportSource: Decodable, Sendable {
    let method: String?
    let sourceURL: String?
}

struct AppStatus: Decodable, Sendable {
    let state: String
    let checkedDownloadURL: String?
    let checkedAt: String?
    let message: String?
}

struct AppPermissions: Decodable, Sendable {
    let entitlements: [String]?
    let privacy: [String: String]?

    private enum CodingKeys: String, CodingKey { case entitlements, privacy }
    private struct NamedPermission: Decodable { let name: String }
    private struct PrivacyPermission: Decodable {
        let name: String
        let usageDescription: String
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Current AltStore feeds use named objects; older ryP0 sources use
        // strings and a dictionary. Keep the same display model for both.
        if let legacy = try? values.decode([String].self, forKey: .entitlements) {
            entitlements = legacy
        } else {
            entitlements = try values.decodeIfPresent([NamedPermission].self, forKey: .entitlements)?.map(\.name)
        }
        if let legacy = try? values.decode([String: String].self, forKey: .privacy) {
            privacy = legacy
        } else {
            privacy = try values.decodeIfPresent([PrivacyPermission].self, forKey: .privacy)?.reduce(into: [:]) {
                $0[$1.name] = $1.usageDescription
            }
        }
    }
}
