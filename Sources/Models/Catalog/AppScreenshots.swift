import Foundation

// MARK: - Catalog screenshot artwork

/// AltStore sources support URL strings, image objects, and device-specific lists.
/// Bad optional artwork must not make an otherwise usable catalog fail to load.
struct AppScreenshots: Decodable, Sendable {
    private let universal: [AppScreenshot]
    private let iphone: [AppScreenshot]
    private let ipad: [AppScreenshot]

    init(from decoder: Decoder) throws {
        if var array = try? decoder.unkeyedContainer() {
            universal = Self.read(&array)
            iphone = []; ipad = []
        } else if let object = try? decoder.container(keyedBy: Device.self) {
            universal = []
            iphone = Self.read(object, key: .iphone)
            ipad = Self.read(object, key: .ipad)
        } else {
            universal = []; iphone = []; ipad = []
        }
    }

    func images(isPad: Bool) -> [AppScreenshot] {
        let preferred = isPad ? ipad : iphone
        return AppScreenshot.unique(!preferred.isEmpty ? preferred : !universal.isEmpty ? universal : isPad ? iphone : ipad)
    }

    private enum Device: String, CodingKey { case iphone, ipad }

    private static func read(_ object: KeyedDecodingContainer<Device>, key: Device) -> [AppScreenshot] {
        guard var array = try? object.nestedUnkeyedContainer(forKey: key) else { return [] }
        return read(&array)
    }

    private static func read(_ array: inout UnkeyedDecodingContainer) -> [AppScreenshot] {
        var images: [AppScreenshot] = []
        while !array.isAtEnd, images.count < 20 {
            guard let entry = try? array.superDecoder() else { break }
            if let image = try? AppScreenshot(from: entry) { images.append(image) }
        }
        return AppScreenshot.unique(images)
    }
}

// MARK: - Validated screenshot artwork

struct AppScreenshot: Codable, Identifiable, Hashable, Sendable {
    var id: String { imageURL }
    let imageURL: String
    let width: Double?
    let height: Double?

    init?(imageURL: String, width: Double? = nil, height: Double? = nil) {
        guard let url = Self.secureImageURL(imageURL) else { return nil }
        self.imageURL = url.absoluteString
        self.width = width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.height = height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    init(from decoder: Decoder) throws {
        let raw: String
        var width: Double?, height: Double?
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            raw = text
        } else {
            let object = try decoder.container(keyedBy: CodingKeys.self)
            raw = try object.decode(String.self, forKey: .imageURL)
            width = try? object.decode(Double.self, forKey: .width)
            height = try? object.decode(Double.self, forKey: .height)
        }
        guard let image = Self(imageURL: raw, width: width, height: height) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid screenshot URL"))
        }
        self = image
    }

    static func unique(_ images: [AppScreenshot]) -> [AppScreenshot] {
        var seen = Set<String>()
        return Array(images.filter { seen.insert($0.id).inserted }.prefix(20))
    }

    static func secureImageURL(_ text: String) -> URL? {
        guard let url = CatalogClient.secureURL(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        // Source authors sometimes paste the GitHub file page instead of its raw image.
        if ["github.com", "www.github.com"].contains(url.host?.lowercased() ?? ""),
           parts.count > 4, ["blob", "raw"].contains(parts[2]) {
            var raw = URLComponents()
            raw.scheme = "https"; raw.host = "raw.githubusercontent.com"
            raw.path = "/" + ([parts[0], parts[1]] + parts.dropFirst(3)).joined(separator: "/")
            return raw.url
        }
        return url
    }
}

// MARK: - Preferred screenshot source

extension RepositoryApp {
    func sourceScreenshots(isPad: Bool) -> [AppScreenshot] {
        let modern = screenshots?.images(isPad: isPad) ?? []
        return modern.isEmpty ? screenshotURLs?.images(isPad: isPad) ?? [] : modern
    }
}
