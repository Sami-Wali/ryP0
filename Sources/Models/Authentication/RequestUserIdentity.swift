import Foundation

// MARK: - Request-only identity and capability

struct RequestUserIdentity: Codable, Equatable, Sendable {
    let id: String
    let login: String
    var banned: Bool

    init(id: String, login: String, banned: Bool = false) { self.id = id; self.login = login; self.banned = banned }
    private enum CodingKeys: String, CodingKey { case id, login, banned }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        login = try values.decode(String.self, forKey: .login)
        banned = try values.decodeIfPresent(Bool.self, forKey: .banned) ?? false
    }

    var isValid: Bool {
        id.range(of: "^[1-9][0-9]{0,15}$", options: .regularExpression) != nil
            && login.range(of: "^[A-Za-z0-9][A-Za-z0-9-]{0,38}$", options: .regularExpression) != nil
    }
}

/// This is a request-only ryP0 capability, never a GitHub or Admin token.
struct RequestUserCredential: Codable, Sendable {
    let sessionToken: String
    let expiresAt: Date
    var user: RequestUserIdentity

    static func isRequestToken(_ token: String) -> Bool {
        token.range(of: "^ryp0rq_[a-f0-9]{64}$", options: .regularExpression) != nil
    }
    var isValid: Bool { Self.isRequestToken(sessionToken) && expiresAt > Date() && user.isValid }
}
