import CryptoKit
import Foundation

// MARK: - Catalog source client

actor CatalogClient: CatalogLoading {

    static let shared = CatalogClient()

    static let maximumBytes = 150 * 1024 * 1024

    private static let fallbackURL = URL(
        string: "https://cdn.jsdelivr.net/gh/Sami-Wali/ryP0-repository@main/repo.json"
    )!

    private let session: URLSession
    private let cacheDirectory: URL
    private let localDirectory: URL
    private var cacheRevision = 0

    init(cacheDirectory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CatalogCache", isDirectory: true),
         localDirectory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ImportedSources", isDirectory: true)) {
        self.cacheDirectory = cacheDirectory
        self.localDirectory = localDirectory
        let configuration = URLSessionConfiguration.default

        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 120
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData

        session = URLSession(configuration: configuration)
    }

    func clearCache() throws {
        cacheRevision += 1
        session.configuration.urlCache?.removeAllCachedResponses()
        try CacheFiles.removeIfPresent(at: cacheDirectory)
    }

    // MARK: - Normalize Source URL

    static func normalizeSourceURL(_ input: String) throws -> URL {

        let trimmed = input.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard
            !trimmed.isEmpty,
            let original = URL(string: trimmed),
            original.scheme?.lowercased() == "https",
            original.host != nil,
            original.user == nil,
            original.password == nil
        else {
            throw RepositoryError.invalidURL
        }

        /*
         GitHub links:

         https://github.com/user/repo/blob/main/repo.json

         أو حتى بدون امتداد:

         https://github.com/user/repo/blob/main/repository

         تتحول تلقائيًا إلى raw.githubusercontent.com.
         */

        if original.host?.lowercased() == "github.com" {

            let parts = original.pathComponents.filter {
                $0 != "/"
            }

            if parts.count >= 5,
               parts[2] == "blob" || parts[2] == "raw" {

                let owner = parts[0]
                let repository = parts[1]
                let branch = parts[3]

                let filePath = parts[4...]
                    .joined(separator: "/")

                var components = URLComponents()

                components.scheme = "https"
                components.host = "raw.githubusercontent.com"

                components.path =
                    "/\(owner)/\(repository)/\(branch)/\(filePath)"

                guard let normalizedURL = components.url else {
                    throw RepositoryError.invalidURL
                }

                return normalizedURL
            }
        }

        /*
         أي HTTPS URL آخر مقبول مباشرة.

         لا يوجد:
         - .json requirement
         - pathExtension check
         - hasSuffix(".json")
         - منع للـ query parameters

         أمثلة صحيحة:

         https://example.com/repo
         https://example.com/apps
         https://example.com/api/catalog
         https://example.com/catalog?id=123
         */

        return original
    }

    // MARK: - Cached Catalog

    func cachedCatalog(
        for source: RepositorySource
    ) -> Repository? {
        cachedSnapshot(for: source)?.repository
    }

    func cachedSnapshot(for source: RepositorySource) -> CatalogSnapshot? {

        if source.isLocal {
            guard let data = try? readLocalCatalog(for: source), let repository = try? Self.decodeCatalog(data) else { return nil }
            return CatalogSnapshot(repository: repository, data: data)
        }

        guard
            let data = try? Data(
                contentsOf: cacheURL(for: source.url)
            )
        else {
            return nil
        }

        guard let repository = try? Self.decodeCatalog(data) else { return nil }
        return CatalogSnapshot(repository: repository, data: data)
    }

    // MARK: - Store Catalog

    func storeCommittedCatalog(
        _ data: Data,
        for source: RepositorySource
    ) throws {

        // Verify the contents before saving.
        _ = try Self.decodeCatalog(data)

        try save(
            data,
            for: source.url
        )
    }

    // MARK: - Fetch Catalog

    func fetchCatalog(
        for source: RepositorySource
    ) async throws -> Repository {
        try await fetchSnapshot(for: source).repository
    }

    func fetchSnapshot(for source: RepositorySource) async throws -> CatalogSnapshot {

        if source.isLocal {
            let data = try readLocalCatalog(for: source)
            return CatalogSnapshot(repository: try Self.decodeCatalog(data), data: data)
        }

        let revision = cacheRevision

        let primary = try Self.normalizeSourceURL(
            source.url
        )

        let urls: [URL]

        if source.isManagedCatalog {
            urls = [
                primary,
                Self.fallbackURL
            ]
        } else {
            urls = [
                primary
            ]
        }

        var lastError: Error =
            RepositoryError.invalidCatalog

        for url in urls {

            do {
                var request = URLRequest(url: url)

                /*
                 يسمح للسيرفر بإرجاع JSON حتى لو endpoint
                 لا ينتهي بـ .json أو كان Content-Type مختلفًا.
                 */
                request.setValue(
                    "application/json, text/json, text/plain, */*",
                    forHTTPHeaderField: "Accept"
                )

                let (file, response) =
                    try await session.download(for: request)
                defer { try? FileManager.default.removeItem(at: file) }

                guard
                    let http = response as? HTTPURLResponse
                else {
                    throw RepositoryError.invalidURL
                }

                // Final URL after redirects must remain HTTPS.
                guard
                    http.url?.scheme?.lowercased() == "https"
                else {
                    throw RepositoryError.invalidURL
                }

                guard
                    (200..<300).contains(http.statusCode)
                else {
                    throw RepositoryError.badResponse(
                        http.statusCode
                    )
                }

                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                guard let size = attributes[.size] as? NSNumber,
                      size.intValue <= Self.maximumBytes else {
                    throw RepositoryError.oversized
                }
                let data = try Data(contentsOf: file, options: .mappedIfSafe)

                /*
                 هنا التحقق الحقيقي.

                 لا نهتم باسم الرابط أو امتداده.
                 نحاول قراءة المحتوى نفسه كـ Repository.
                 */
                let catalog = try Self.decodeCatalog(data)
                guard !Task.isCancelled, revision == cacheRevision else { throw CancellationError() }

                try? save(
                    data,
                    for: source.url
                )

                return CatalogSnapshot(repository: catalog, data: data)

            } catch {
                if Task.isCancelled || revision != cacheRevision { throw CancellationError() }
                lastError = error
            }
        }

        throw lastError
    }

    // MARK: - Decode

    static func decodeCatalog(
        _ data: Data
    ) throws -> Repository {

        guard data.count <= maximumBytes else { throw RepositoryError.oversized }

        var repository: Repository

        do {
            repository = try JSONDecoder().decode(
                Repository.self,
                from: data
            )
        } catch {
            throw RepositoryError.invalidCatalog
        }

        // Old third-party sources may contain forks with a shared Bundle ID.
        // Give those rows separate stable identities without changing the IPA id.
        let counts = Dictionary(grouping: repository.apps, by: \.id).mapValues(\.count)
        var used = Set<String>()
        var apps = repository.apps
        for index in apps.indices {
            if counts[apps[index].id, default: 0] > 1, apps[index].catalogID == nil {
                let app = apps[index]
                let base = SourceEntryIdentity.selector(bundleID: app.bundleIdentifier, name: app.name,
                    developer: app.developerName, githubURL: app.githubURL,
                    downloadURL: app.versions.first?.downloadURL)
                var identity = base
                var suffix = 2
                while used.contains(identity) { identity = base + "-\(suffix)"; suffix += 1 }
                apps[index].catalogID = identity
            }
            guard !apps[index].id.isEmpty, used.insert(apps[index].id).inserted else {
                throw RepositoryError.invalidCatalog
            }
        }
        repository = Repository(name: repository.name, identifier: repository.identifier,
            sourceURL: repository.sourceURL, iconURL: repository.iconURL, categories: repository.categories,
            news: repository.news, apps: apps)

        // Repository name
        guard
            !repository.name
                .trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                .isEmpty
        else {
            throw RepositoryError.invalidCatalog
        }

        // Repository identifier
        guard
            !repository.identifier
                .trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                .isEmpty
        else {
            throw RepositoryError.invalidCatalog
        }

        // Validate apps
        let validApps = repository.apps.allSatisfy { app in

            let validName =
                !app.name
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    .isEmpty

            let validBundleIdentifier =
                !app.bundleIdentifier
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    .isEmpty

            let validIcon =
                Self.secureURL(
                    app.iconURL
                ) != nil

            let validVersions =
                app.versions.allSatisfy { version in

                    guard
                        Self.secureURL(
                            version.downloadURL
                        ) != nil
                    else {
                        return false
                    }

                    return version.size >= 0
                }

            return
                validName &&
                validBundleIdentifier &&
                validIcon &&
                validVersions
        }

        guard validApps else {
            throw RepositoryError.invalidCatalog
        }

        return repository
    }

    // Imported catalogs are durable user data, not a disposable network cache.
    func importLocalCatalog(_ data: Data) async throws -> LocalCatalogImport {
        let repository = try Self.decodeCatalog(data)
        let identifier = repository.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(identifier.utf8)).map { String(format: "%02x", $0) }.joined()
        let source = RepositorySource(id: "local-" + digest, name: repository.name,
                                      url: "ryp0-local://" + digest, iconURL: repository.iconURL, isBuiltIn: false)
        let file = try localCatalogURL(for: source)
        let changed = (try? Data(contentsOf: file, options: .mappedIfSafe)) != data
        if changed {
            try FileManager.default.createDirectory(at: localDirectory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        }
        return LocalCatalogImport(source: source, didChange: changed)
    }

    func localCatalogData(for source: RepositorySource) async throws -> Data {
        try readLocalCatalog(for: source)
    }

    private func readLocalCatalog(for source: RepositorySource) throws -> Data {
        let file = try localCatalogURL(for: source)
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw RepositoryError.invalidCatalog }
        guard (values.fileSize ?? Int.max) <= Self.maximumBytes else { throw RepositoryError.oversized }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        _ = try Self.decodeCatalog(data)
        return data
    }

    func removeLocalCatalog(for source: RepositorySource) async throws {
        try CacheFiles.removeIfPresent(at: localCatalogURL(for: source))
    }

    private func localCatalogURL(for source: RepositorySource) throws -> URL {
        guard !source.isBuiltIn, let identifier = source.localCatalogID else { throw RepositoryError.invalidURL }
        return localDirectory.appendingPathComponent(identifier + ".json")
    }

    // MARK: - Secure URL

    static func secureURL(
        _ text: String?
    ) -> URL? {

        guard
            let text,
            let url = URL(string: text),
            url.scheme?.lowercased() == "https",
            url.host != nil,
            url.user == nil,
            url.password == nil
        else {
            return nil
        }

        return url
    }

    // MARK: - Cache URL

    private func cacheURL(
        for sourceURL: String
    ) -> URL {

        let digest = SHA256
            .hash(
                data: Data(
                    sourceURL.utf8
                )
            )
            .map {
                String(
                    format: "%02x",
                    $0
                )
            }
            .joined()

        return cacheDirectory
            .appendingPathComponent(
                "\(digest).json"
            )
    }

    // MARK: - Save Cache

    private func save(
        _ data: Data,
        for sourceURL: String
    ) throws {

        let destination =
            cacheURL(
                for: sourceURL
            )

        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        try data.write(
            to: destination,
            options: .atomic
        )
    }
}
