import CryptoKit
import Foundation

// MARK: - GitHub release history

struct GitHubReleaseHistory: Codable, Sendable {
    let projectURL: URL
    let versions: [AppVersion]
    let preferredVersion: AppVersion?
    let fetchedAt: Date
}

// MARK: - Managed-source and live-history version choice

enum ReleaseVersionSelection {
    static func versions(for app: RepositoryApp, liveHistory: GitHubReleaseHistory?,
                         managedCatalog: Bool) -> [AppVersion] {
        guard !app.isSourceOnlyPort else { return [] }
        if app.githubProjectCard == true { return VersionChannelGrouping(versions: app.versions).versions }
        if managedCatalog { return app.versions.sorted { $0.date > $1.date } }
        guard let liveHistory, !liveHistory.versions.isEmpty else { return app.versions }
        return liveHistory.versions
    }

    static func latest(for app: RepositoryApp, liveHistory: GitHubReleaseHistory?,
                       managedCatalog: Bool, preferredFormat: AppPackageFormat = .ipa) -> AppVersion? {
        guard !app.isSourceOnlyPort else { return nil }
        if managedCatalog || app.githubProjectCard == true {
            return app.preferredInstallVersion(format: preferredFormat)
        }
        return RepositoryApp.preferredVersion(
            in: versions(for: app, liveHistory: liveHistory, managedCatalog: false), format: preferredFormat)
    }
}

enum GitHubReleaseError: LocalizedError {
    case invalidResponse
    case limited
    case unavailable(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: String(localized: "GitHub returned an invalid release list. Showing the saved catalog version.")
        case .limited: String(localized: "GitHub has temporarily limited release checks. Showing the saved catalog version.")
        case .unavailable(let code): String(localized: "GitHub release check failed (HTTP \(code)). Showing the saved catalog version.")
        }
    }
}

// MARK: - Cached GitHub release client

actor GitHubReleaseClient {
    static let shared = GitHubReleaseClient()
    private var cache: [String: GitHubReleaseHistory] = [:]
    private var inFlight: [String: Task<GitHubReleaseHistory, Error>] = [:]
    private var rateLimitedUntil: Date?
    private let directCacheLifetime: TimeInterval = 60 * 60
    private let cacheDirectory: URL
    private let session: URLSession
    private var cacheRevision = 0

    // MARK: - Client configuration

    init(session: URLSession = .shared,
         cacheDirectory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("github-releases", isDirectory: true)) {
        self.session = session
        self.cacheDirectory = cacheDirectory
    }

    func clearCache() throws {
        cacheRevision += 1
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
        cache.removeAll()
        // Clearing local data does not reset GitHub's actual rate limit.
        try CacheFiles.removeIfPresent(at: cacheDirectory)
    }

    static func projectURL(for app: RepositoryApp) -> URL? {
        let candidates = [app.githubURL, app.automation?.sourceURL,
                          app.importSource?.sourceURL, app.versions.first?.downloadURL]
        for candidate in candidates {
            guard let url = CatalogClient.secureURL(candidate),
                  ["github.com", "www.github.com"].contains(url.host?.lowercased() ?? "") else { continue }
            let parts = url.pathComponents.filter { $0 != "/" }
            let repository = parts.count >= 2 && parts[1].lowercased().hasSuffix(".git")
                ? String(parts[1].dropLast(4)) : (parts.count >= 2 ? parts[1] : "")
            guard parts.count >= 2,
                  parts[0].range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$", options: .regularExpression) != nil,
                  repository.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$", options: .regularExpression) != nil else { continue }
            let key = "\(parts[0].lowercased())/\(repository.lowercased())"
            // The public ryP0 repository is an app project, not catalog infrastructure.
            if ["sami-wali/ryp0-repository", "sami-wali/ryp0-source"].contains(key) { continue }
            return URL(string: "https://github.com/\(parts[0])/\(repository)")
        }
        return nil
    }

    // MARK: - Cached release history

    func history(for app: RepositoryApp, force: Bool = false, managedCatalog: Bool) async throws -> GitHubReleaseHistory? {
        let revision = cacheRevision
        // The managed catalog is the published release snapshot. A device must
        // not re-check its GitHub releases through the shared API.
        guard !managedCatalog, app.githubProjectCard != true, !app.isSourceOnlyPort else { return nil }
        guard let project = Self.projectURL(for: app) else { return nil }
        // Two catalog entries can share a GitHub project but follow different
        // release channels. Keep their preferred versions separate.
        let identity = app.catalogID.map { "|" + $0 } ?? ""
        let key = project.absoluteString.lowercased() + "|" + (app.latestVersion?.downloadURL ?? "")
            + identity + "|direct-packages-v2"
        let cached = cachedHistory(for: key)
        if !force, let cached, Date().timeIntervalSince(cached.fetchedAt) < directCacheLifetime {
            return cached
        }
        if let rateLimitedUntil, rateLimitedUntil > Date() {
            if let cached { return cached }
            do { return try await fetchBackupHistory(for: app, project: project) }
            catch { throw GitHubReleaseError.limited }
        }
        if let running = inFlight[key] {
            do {
                let result = try await running.value
                guard revision == cacheRevision else { throw CancellationError() }
                return result
            }
            catch {
                guard revision == cacheRevision else { throw CancellationError() }
                if let cached { return cached }
                throw error
            }
        }
        let task = Task {
            do { return try await fetchHistory(for: app, project: project) }
            catch {
                try Task.checkCancellation()
                let upstreamError = error
                do { return try await fetchBackupHistory(for: app, project: project) }
                catch { throw upstreamError }
            }
        }
        inFlight[key] = task
        defer { if revision == cacheRevision { inFlight[key] = nil } }
        do {
            let result = try await task.value
            guard revision == cacheRevision else { throw CancellationError() }
            cache[key] = result
            saveHistory(result, for: key)
            return result
        } catch {
            guard revision == cacheRevision else { throw CancellationError() }
            if let cached { return cached }
            throw error
        }
    }

    private func cachedHistory(for key: String) -> GitHubReleaseHistory? {
        if let cached = cache[key] { return cached }
        guard let data = try? Data(contentsOf: cacheURL(for: key)),
              let saved = try? JSONDecoder().decode(GitHubReleaseHistory.self, from: data) else { return nil }
        cache[key] = saved
        return saved
    }

    private func saveHistory(_ history: GitHubReleaseHistory, for key: String) {
        let url = cacheURL(for: key)
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func cacheURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(digest).json")
    }

    // MARK: - GitHub release discovery

    private func fetchHistory(for app: RepositoryApp, project: URL) async throws -> GitHubReleaseHistory {
        try Task.checkCancellation()
        let parts = project.pathComponents.filter { $0 != "/" }
        let endpoint = URL(string: "https://api.github.com/repos/\(parts[0])/\(parts[1])/releases?per_page=100")
        guard let endpoint, endpoint.scheme == "https" else {
            throw GitHubReleaseError.invalidResponse
        }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubReleaseError.invalidResponse }
        if http.statusCode == 403 || http.statusCode == 429 {
            let retryAfter = TimeInterval(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            let reset = TimeInterval(http.value(forHTTPHeaderField: "X-RateLimit-Reset") ?? "")
                .map { Date(timeIntervalSince1970: $0) }
            rateLimitedUntil = max(Date().addingTimeInterval(max(60, retryAfter)), reset ?? Date())
            throw GitHubReleaseError.limited
        }
        guard (200..<300).contains(http.statusCode) else { throw GitHubReleaseError.unavailable(http.statusCode) }
        if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0",
           let reset = TimeInterval(http.value(forHTTPHeaderField: "X-RateLimit-Reset") ?? "") {
            rateLimitedUntil = Date(timeIntervalSince1970: reset)
        }
        guard data.count <= 10_000_000,
              let releases = try? JSONDecoder().decode([Release].self, from: data) else {
            throw GitHubReleaseError.invalidResponse
        }
        var seen = Set<String>()
        var versions: [AppVersion] = []
        var channels: [String] = []
        for release in releases where release.draft != true {
            // Retain both formats in the cache so changing priority takes
            // effect without another GitHub request.
            let assets = (release.assets ?? []).filter {
                AppPackageFormat.filenameExtension($0.name) != nil
                    && CatalogClient.secureURL($0.browserDownloadURL) != nil
            }.sorted { assetScore($0.name ?? "") > assetScore($1.name ?? "") }
            for format in AppPackageFormat.allCases {
                guard let asset = assets.first(where: { AppPackageFormat.filenameExtension($0.name) == format }),
                      let downloadURL = asset.browserDownloadURL,
                      seen.insert(downloadURL).inserted else { continue }
                let tag = release.tagName ?? ""
                let label = tag.isEmpty ? (release.name ?? "") : tag
                let version = label.replacingOccurrences(of: "^v(?=[0-9])", with: "", options: [.regularExpression, .caseInsensitive])
                versions.append(AppVersion(version: version.isEmpty ? "GitHub Release" : version,
                                           buildVersion: nil,
                                           date: release.publishedAt ?? release.createdAt ?? "",
                                           downloadURL: downloadURL,
                                           size: Double(max(0, asset.size ?? 0)), sha256: nil,
                                           localizedDescription: release.body.flatMap { $0.isEmpty ? nil : String($0.prefix(2_000)) },
                                           minOSVersion: nil,
                                           releaseChannel: Self.channel(for: release)))
                channels.append(Self.channel(for: release))
            }
            if versions.count >= 50 { break }
        }
        let catalogURL = app.versions.first?.downloadURL
        let catalogChannel = versions.indices.first(where: { versions[$0].downloadURL == catalogURL })
            .map { channels[$0] }
        let preferredIndex = versions.indices.first(where: { catalogChannel != nil && channels[$0] == catalogChannel })
            ?? versions.indices.first(where: { channels[$0] == "release" })
            ?? versions.indices.first
        if versions.isEmpty, let backup = try? await fetchBackupHistory(for: app, project: project) {
            return backup
        }
        let history = GitHubReleaseHistory(projectURL: project, versions: versions,
                                           preferredVersion: preferredIndex.map { versions[$0] },
                                           fetchedAt: Date())
        return history
    }

    private func fetchBackupHistory(for app: RepositoryApp, project: URL) async throws -> GitHubReleaseHistory {
        try Task.checkCancellation()
        let releaseURL = URL(string: "https://api.github.com/repos/Sami-Wali/ryP0-repository/releases/tags/live-github-backups")!
        let (releaseData, releaseResponse) = try await session.data(from: releaseURL)
        guard let http = releaseResponse as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let release = try? JSONDecoder().decode(BackupRelease.self, from: releaseData) else {
            throw GitHubReleaseError.invalidResponse
        }
        // Independent entries must never borrow an original app's bundle-only backup.
        let safeBundle = app.id.replacingOccurrences(of: "[^A-Za-z0-9._-]+", with: "-",
                                                                   options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
        let prefix = "live-\(String(safeBundle.prefix(55)).trimmingCharacters(in: CharacterSet(charactersIn: ".-_")))-"
        var matches: [BackupAsset] = []
        for page in 1...20 {
            let url = URL(string: "https://api.github.com/repos/Sami-Wali/ryP0-repository/releases/\(release.id)/assets?per_page=100&page=\(page)")!
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let assets = try? JSONDecoder().decode([BackupAsset].self, from: data) else {
                throw GitHubReleaseError.invalidResponse
            }
            matches.append(contentsOf: assets.filter {
                $0.name.lowercased().hasPrefix(prefix.lowercased()) &&
                $0.name.lowercased().hasSuffix(".ipa") &&
                $0.state == "uploaded" &&
                CatalogClient.secureURL($0.browserDownloadURL) != nil
            })
            if assets.count < 100 { break }
        }
        let versions = matches.sorted { $0.createdAt > $1.createdAt }.prefix(50).compactMap { asset -> AppVersion? in
            guard let url = asset.browserDownloadURL else { return nil }
            let filename = String(asset.name.dropFirst(prefix.count).dropLast(4))
            let version = filename.split(separator: "-").dropLast().joined(separator: "-")
            return AppVersion(version: version.isEmpty ? "Backup" : version, buildVersion: nil,
                              date: asset.createdAt, downloadURL: url, size: Double(max(0, asset.size)),
                              sha256: nil, localizedDescription: "Verified backup of the latest available GitHub IPA.",
                              minOSVersion: nil, releaseChannel: nil)
        }
        guard !versions.isEmpty else { throw GitHubReleaseError.invalidResponse }
        return GitHubReleaseHistory(projectURL: project, versions: versions,
                                    preferredVersion: versions.first, fetchedAt: Date())
    }

    // MARK: - Package ranking and channel classification

    private func assetScore(_ name: String) -> Int {
        let lower = name.lowercased()
        return (lower.contains("ios") || lower.contains("iphone") || lower.contains("ipad") ? 20 : 0)
            + (lower.contains("universal") ? 10 : 0)
            - (["macos", "watchos", "tvos", "simulator", "debug-symbol"].contains(where: lower.contains) ? 30 : 0)
    }

    private static func channel(for release: Release) -> String {
        let label = "\(release.name ?? "") \(release.tagName ?? "")".lowercased()
        if label.contains("nightly") || label.contains("night build") { return "nightly" }
        if label.contains("beta") || label.range(of: "(?:^|[-_.])b[0-9]+(?:[-_.]|$)", options: .regularExpression) != nil {
            return "beta"
        }
        if label.contains("alpha") || label.range(of: "(?:^|[-_.])a[0-9]+(?:[-_.]|$)", options: .regularExpression) != nil {
            return "alpha"
        }
        return release.prerelease == true ? "prerelease" : "release"
    }
}

// MARK: - GitHub release response payloads

private struct Release: Decodable {
    let name: String?
    let tagName: String?
    let publishedAt: String?
    let createdAt: String?
    let body: String?
    let draft: Bool?
    let prerelease: Bool?
    let assets: [ReleaseAsset]?

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name"
        case publishedAt = "published_at"
        case createdAt = "created_at"
    }
}

private struct ReleaseAsset: Decodable {
    let name: String?
    let browserDownloadURL: String?
    let size: Int64?

    enum CodingKeys: String, CodingKey {
        case name, size
        case browserDownloadURL = "browser_download_url"
    }
}

private struct BackupRelease: Decodable { let id: Int }

private struct BackupAsset: Decodable {
    let name: String
    let browserDownloadURL: String?
    let size: Int64
    let createdAt: String
    let state: String

    enum CodingKeys: String, CodingKey {
        case name, size, state
        case browserDownloadURL = "browser_download_url"
        case createdAt = "created_at"
    }
}
