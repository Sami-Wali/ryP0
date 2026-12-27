import Foundation

/// A guest-readable snapshot published by Kagura. It contains uninstall markers
/// only; readers never open the host's private preferences or change its state.
struct KaguraUninstallState: Decodable {
    static let filename = ".kagura-uninstalled.json"
    private static let maximumBytes = 1_048_576
    let revision: Int64
    let uninstalledBundleIdentifiers: Set<String>

    private enum CodingKeys: String, CodingKey {
        case format, version, revision, uninstalledBundleIdentifiers
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(String.self, forKey: .format) == "kagura-uninstall-state",
              try values.decode(Int.self, forKey: .version) == 1 else { throw ReadError.unreadable }
        revision = try values.decode(Int64.self, forKey: .revision)
        uninstalledBundleIdentifiers = try values.decode(Set<String>.self, forKey: .uninstalledBundleIdentifiers)
        guard revision > 0, uninstalledBundleIdentifiers.count <= 10_000,
              uninstalledBundleIdentifiers.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 255 }) else {
            throw ReadError.unreadable
        }
    }

    /// Read only the snapshot inside this already-authorized Applications root.
    static func read(from root: URL) throws -> Self? {
        let file = root.appendingPathComponent(filename)
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: file.path) }
        catch {
            if let error = error as? CocoaError,
               error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile { return nil }
            throw ReadError.unreadable
        }
        do {
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber, size.intValue <= maximumBytes,
                  file.resolvingSymlinksInPath().deletingLastPathComponent() == root.resolvingSymlinksInPath() else {
                throw ReadError.unreadable
            }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
            guard data.count <= maximumBytes else { throw ReadError.unreadable }
            return try JSONDecoder().decode(Self.self, from: data)
        } catch { throw ReadError.unreadable }
    }

    enum ReadError: LocalizedError {
        case unreadable
        var errorDescription: String? {
            String(localized: "Kagura's uninstall state could not be read. Open Kagura and try again.")
        }
    }
}
