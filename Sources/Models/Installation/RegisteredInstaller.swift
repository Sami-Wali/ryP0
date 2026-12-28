import Foundation

/// Versioned, vendor-neutral installation handoff. Registration never proves
/// the caller's identity, installation status, or authority to install.
struct RegisteredInstaller: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let formats: [String]

    init?(id: String, name: String, formats: [String]) {
        let identifier = id.lowercased()
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard identifier == id, identifier.count <= 120,
              identifier.range(of: #"^[a-z][a-z0-9-]*(\.[a-z][a-z0-9-]*){2,}$"#, options: .regularExpression) == (identifier.startIndex..<identifier.endIndex),
              !identifier.hasPrefix("com.ry0.ryp0"),
              !displayName.isEmpty, displayName.count <= 60,
              displayName.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              !formats.isEmpty, Set(formats).count == formats.count, Set(formats).isSubset(of: ["ipa", "tipa"]) else { return nil }
        self.id = identifier
        self.name = displayName
        self.formats = Array(Set(formats)).sorted()
    }

    static func registration(from url: URL, scheme: String) -> Self? {
        guard url.absoluteString.utf8.count <= 2048,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == scheme, c.host == "installer-register",
              c.path.isEmpty, c.user == nil, c.password == nil, c.port == nil, c.fragment == nil,
              let items = c.queryItems, items.count == 4,
              Set(items.map(\.name)) == ["v", "id", "name", "formats"],
              let version = items.first(where: { $0.name == "v" })?.value, version == "1",
              let id = items.first(where: { $0.name == "id" })?.value,
              let name = items.first(where: { $0.name == "name" })?.value,
              let formats = items.first(where: { $0.name == "formats" })?.value else { return nil }
        return Self(id: id, name: name, formats: formats.components(separatedBy: ","))
    }

    /// A provider owns its reverse-DNS URL scheme and receives only a selected
    /// HTTPS package URL. No file path, credential, or administrative action.
    func installURL(package: String, format: String) -> URL? {
        guard formats.contains(format),
              let source = URLComponents(string: package),
              source.scheme?.lowercased() == "https", let host = source.host, !host.isEmpty,
              source.user == nil, source.password == nil else { return nil }
        var target = URLComponents()
        target.scheme = id
        target.host = "install"
        target.queryItems = [URLQueryItem(name: "v", value: "1"),
                             URLQueryItem(name: "url", value: package),
                             URLQueryItem(name: "format", value: format)]
        return target.url
    }
}

/// Pure registration state, persisted as one record. The queue is FIFO and an
/// approved identity can only change through approval of the current request.
struct InstallerRegistrationState: Codable, Equatable {
    var installers: [RegisteredInstaller] = []
    var requests: [RegisteredInstaller] = []
    var disconnected: [RegisteredInstaller] = []

    var pending: RegisteredInstaller? { requests.first }

    mutating func enqueue(_ installer: RegisteredInstaller) {
        guard !installers.contains(installer), !requests.contains(installer) else { return }
        requests.append(installer)
    }

    @discardableResult
    mutating func approve(_ installer: RegisteredInstaller) -> Bool {
        guard pending == installer else { return false }
        requests.removeFirst()
        installers.removeAll { $0.id == installer.id }
        installers.append(installer)
        disconnected.removeAll { $0.id == installer.id }
        requests.removeAll { $0 == installer }
        return true
    }

    @discardableResult
    mutating func cancel(_ installer: RegisteredInstaller) -> Bool {
        guard pending == installer else { return false }
        requests.removeFirst()
        return true
    }

    mutating func disconnect(_ installer: RegisteredInstaller) {
        guard installers.contains(installer) else { return }
        installers.removeAll { $0.id == installer.id }
        disconnected.removeAll { $0.id == installer.id }
        disconnected.append(installer)
        requests.removeAll { $0.id == installer.id }
    }

    mutating func forget(_ installer: RegisteredInstaller) {
        disconnected.removeAll { $0.id == installer.id }
    }

    /// Revalidate persisted data (including legacy or corrupted preferences).
    mutating func sanitize() {
        func valid(_ values: [RegisteredInstaller], uniqueID: Bool) -> [RegisteredInstaller] {
            var ids = Set<String>()
            var result: [RegisteredInstaller] = []
            for value in values {
                guard let validated = RegisteredInstaller(id: value.id, name: value.name, formats: value.formats),
                      !result.contains(validated) else { continue }
                if uniqueID && !ids.insert(validated.id).inserted { continue }
                result.append(validated)
            }
            return result
        }
        installers = valid(installers, uniqueID: true)
        requests = valid(requests, uniqueID: false).filter { !installers.contains($0) }
        disconnected = valid(disconnected, uniqueID: true).filter { value in !installers.contains { $0.id == value.id } }
    }
}
