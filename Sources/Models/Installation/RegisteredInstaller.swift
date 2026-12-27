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
              identifier.range(of: #"^[a-z][a-z0-9-]*(\.[a-z][a-z0-9-]*){2,}$"#, options: .regularExpression) != nil,
              !identifier.hasPrefix("com.ry0.ryp0"),
              !displayName.isEmpty, displayName.count <= 60,
              displayName.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              !formats.isEmpty, Set(formats).isSubset(of: ["ipa", "tipa"]) else { return nil }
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
