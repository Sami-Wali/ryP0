import Foundation

// MARK: - Source import and backup format

enum SourceFileError: LocalizedError {
    case invalidFile, noSources, tooManySources, unsupportedVersion

    var errorDescription: String? {
        switch self {
        case .invalidFile: String(localized: "Choose a JSON source, a sources backup, or a text file containing HTTPS source links.")
        case .noSources: String(localized: "No source links or app catalog were found in this file.")
        case .tooManySources: String(localized: "Import up to 500 sources at a time.")
        case .unsupportedVersion: String(localized: "This sources backup uses an unsupported format or version.")
        }
    }
}

// MARK: - Decoded source entries

enum SourceFileEntry: Sendable {
    case remote(url: String, name: String?)
    case catalog(data: Data, name: String?)
    case invalid
}

// MARK: - Source file decoding and encoding

/// The backup deliberately excludes internal IDs, managed-source flags,
/// credentials and device paths. Catalogs are embedded as ordinary JSON.
enum SourceFileCodec {
    static func read(_ url: URL) throws -> [SourceFileEntry] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, values.isRegularFile == true else { throw SourceFileError.invalidFile }
        guard (values.fileSize ?? Int.max) <= CatalogClient.maximumBytes else { throw RepositoryError.oversized }
        return try decode(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func decode(_ data: Data) throws -> [SourceFileEntry] {
        guard data.count <= CatalogClient.maximumBytes else { throw RepositoryError.oversized }
        guard !data.isEmpty else { throw SourceFileError.noSources }
        let entries: [SourceFileEntry]
        if let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            if let object = json as? [String: Any], object["apps"] != nil {
                // Do not recursively scan an app catalog: IPA and artwork URLs
                // are not repository links, even when the catalog is malformed.
                entries = [.catalog(data: data, name: nil)]
            } else if let object = json as? [String: Any], let sources = object["sources"] as? [Any] {
                if object["format"] != nil {
                    guard object["format"] as? String == "ryp0-sources", object["version"] as? Int == 1 else {
                        throw SourceFileError.unsupportedVersion
                    }
                }
                entries = try sources.map(entry)
            } else if let list = json as? [Any] {
                entries = try list.map(entry)
            } else {
                entries = [try entry(json)]
            }
        } else {
            guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                throw SourceFileError.invalidFile
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            guard !["{", "[", "\""].contains(text.first.map(String.init) ?? "") else {
                throw SourceFileError.invalidFile
            }
            let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            entries = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                guard let url = match.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
                return .remote(url: url.absoluteString, name: nil)
            }
        }
        guard !entries.isEmpty else { throw SourceFileError.noSources }
        guard entries.count <= 500 else { throw SourceFileError.tooManySources }
        guard entries.contains(where: { if case .invalid = $0 { return false }; return true }) else {
            throw SourceFileError.invalidFile
        }
        return entries
    }

    private static func entry(_ value: Any) throws -> SourceFileEntry {
        if let url = value as? String { return .remote(url: url, name: nil) }
        guard let object = value as? [String: Any] else { return .invalid }
        let name = object["name"] as? String
        if let catalog = object["catalog"] as? [String: Any] {
            return .catalog(data: try JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys]), name: name)
        }
        if let url = (object["url"] ?? object["sourceURL"]) as? String { return .remote(url: url, name: name) }
        return .invalid
    }

    // MARK: - Portable backup encoding

    static func encode(_ entries: [SourceFileEntry]) throws -> Data {
        let sources: [[String: Any]] = try entries.map { entry in
            var value: [String: Any]
            let name: String?
            switch entry {
            case .remote(let url, let title):
                value = ["url": try CatalogClient.normalizeSourceURL(url).absoluteString]
                name = title
            case .catalog(let data, let title):
                _ = try CatalogClient.decodeCatalog(data)
                value = ["catalog": try JSONSerialization.jsonObject(with: data)]
                name = title
            case .invalid: throw SourceFileError.invalidFile
            }
            if let name, !name.isEmpty { value["name"] = name }
            return value
        }
        guard !sources.isEmpty else { throw SourceFileError.noSources }
        guard sources.count <= 500 else { throw SourceFileError.tooManySources }
        let data = try JSONSerialization.data(withJSONObject: ["format": "ryp0-sources", "version": 1, "sources": sources],
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard data.count <= CatalogClient.maximumBytes else { throw RepositoryError.oversized }
        return data
    }
}
