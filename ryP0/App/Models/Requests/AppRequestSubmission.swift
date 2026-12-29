import CryptoKit
import Foundation

// MARK: - Request submission and source selection

enum AppRequestMethod: String, CaseIterable, Identifiable, Codable {
    case github
    case repository
    case directURL = "direct-url"
    case telegram = "telegram-r2"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .github: String(localized: "GitHub Project")
        case .repository: String(localized: "App Source (JSON)")
        case .directURL: String(localized: "IPA Link")
        case .telegram: "Telegram"
        }
    }

    /// Recognizes the request type from a pasted link. Returns nil when the link
    /// is incomplete or ambiguous, so the person's own choice is kept.
    static func detected(from input: String) -> AppRequestMethod? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = CatalogClient.secureURL(text), let host = url.host?.lowercased() else {
            // GitHub owners cannot contain dots, unlike a host without a scheme.
            let isProject = text.range(of: "^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9][A-Za-z0-9._-]*$",
                                       options: .regularExpression) != nil
            return isProject ? .github : nil
        }
        if ["t.me", "www.t.me", "telegram.me", "www.telegram.me"].contains(host) { return .telegram }
        let fileType = url.pathExtension.lowercased()
        if fileType == "json" { return .repository }
        // A project link is preferred over its release files: it can be updated.
        if ["github.com", "www.github.com"].contains(host) {
            return url.pathComponents.filter { $0 != "/" }.count >= 2 ? .github : nil
        }
        return ["ipa", "tipa"].contains(fileType) ? .directURL : nil
    }
}

// MARK: - Validated request payload

struct AppRequestSubmission: Codable {
    var name: String
    var description: String
    var category: String
    var sourceUrl: String
    var method: AppRequestMethod
    var selector: String? = nil

    // MARK: - Submission validation

    func validated(requireSelectedApp: Bool = false) throws -> AppRequestSubmission {
        var result = self
        result.name = Self.cleanText(name)
        result.description = Self.cleanText(description)
        result.category = Self.cleanText(category)
        result.sourceUrl = try Self.normalizedSource(sourceUrl, method: method)
        if method == .github, let project = URL(string: result.sourceUrl) {
            // Optional user hints; these defaults identify the request, not
            // fetched release notes or an invented application description.
            if result.name.isEmpty { result.name = project.lastPathComponent }
            if result.description.isEmpty {
                result.description = "GitHub project request: \(project.path.dropFirst())."
            }
        }
        guard !result.name.isEmpty, result.name.utf16.count <= 120 else {
            throw AppRequestError.rejected(String(localized: "Enter an app name of up to 120 characters."))
        }
        guard !result.description.isEmpty, result.description.utf16.count <= 2_000 else {
            throw AppRequestError.rejected(String(localized: "Describe the app or your request using up to 2,000 characters."))
        }
        guard !result.category.isEmpty, result.category.utf16.count <= 60 else {
            throw AppRequestError.rejected(String(localized: "Choose a suggested category."))
        }
        let selected = selector?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !selected.isEmpty {
            guard method == .repository, Self.isValidSelector(selected) else {
                throw AppRequestError.rejected(String(localized: "Choose a compatible app from this source again."))
            }
        } else if method == .repository && requireSelectedApp {
            throw AppRequestError.rejected(String(localized: "Browse the source and choose the app you want to request."))
        }
        result.selector = selected.isEmpty ? nil : selected
        return result
    }

    static func cleanText(_ text: String) -> String {
        text.replacingOccurrences(of: "[\\u0000-\\u001F\\u007F\\s]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isValidSelector(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$", options: .regularExpression) != nil
    }

    static func boundedText(_ text: String, maximum: Int) -> String {
        var result = "", length = 0
        for character in text {
            let size = String(character).utf16.count
            guard length + size <= maximum else { break }
            result.append(character)
            length += size
        }
        return result
    }

    // MARK: - Source normalization

    static func normalizedSource(_ input: String, method: AppRequestMethod) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 2_000 else {
            throw AppRequestError.rejected(String(localized: "Enter a source link of up to 2,000 characters."))
        }
        var normalized = text
        if method == .github {
            let parts: [String]
            if let url = CatalogClient.secureURL(text) {
                guard ["github.com", "www.github.com"].contains(url.host?.lowercased() ?? "") else {
                    throw AppRequestError.rejected(String(localized: "Use a GitHub project link or owner/repository."))
                }
                parts = url.pathComponents.filter { $0 != "/" }
            } else {
                parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 2 else { throw AppRequestError.rejected(String(localized: "Use a GitHub project link or owner/repository.")) }
            }
            guard parts.count >= 2 else { throw AppRequestError.rejected(String(localized: "Include both the GitHub owner and project name.")) }
            let repository = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
            guard [parts[0], repository].allSatisfy({ $0.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$", options: .regularExpression) != nil }) else {
                throw AppRequestError.rejected(String(localized: "Enter a valid GitHub owner and project name."))
            }
            normalized = "https://github.com/\(parts[0])/\(repository)"
        } else if method == .repository {
            normalized = try CatalogClient.normalizeSourceURL(text).absoluteString
        }
        guard let url = CatalogClient.secureURL(normalized), let host = url.host?.lowercased(),
              !host.contains(":"), !host.contains("["), host != "localhost", !host.hasSuffix(".localhost"),
              !host.hasSuffix("."), !isPrivateIPv4(host) else {
            throw AppRequestError.rejected(String(localized: "Use a public HTTPS link without a username or password."))
        }
        if method == .telegram {
            guard ["t.me", "www.t.me", "telegram.me", "www.telegram.me"].contains(host) else {
                throw AppRequestError.rejected(String(localized: "Use a public Telegram channel or message link."))
            }
            var parts = url.pathComponents.filter { $0 != "/" }
            if parts.first == "s" { parts.removeFirst() }
            guard let channel = parts.first, channel.range(of: "^[A-Za-z0-9_]{5,32}$", options: .regularExpression) != nil,
                  !["joinchat", "share", "proxy"].contains(channel.lowercased()), parts.count <= 2,
                  parts.count == 1 || (Int(parts[1]) ?? 0) > 0 else {
                throw AppRequestError.rejected(String(localized: "Use a public channel or message, not a private link or invitation."))
            }
            normalized = "https://t.me/" + parts.joined(separator: "/")
        } else {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.fragment = nil
            normalized = components?.url?.absoluteString ?? url.absoluteString
        }
        guard normalized.utf16.count <= 2_000 else { throw AppRequestError.rejected(String(localized: "The source link is too long.")) }
        return normalized
    }

    private static func isPrivateIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".")
        if host.allSatisfy({ $0.isNumber || $0 == "." }), parts.count != 4 { return true }
        guard parts.count == 4, parts.allSatisfy({ Int($0) != nil }) else { return false }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.allSatisfy({ (0...255).contains($0) }) else { return true }
        let first = numbers[0], second = numbers[1]
        return first == 0 || first == 10 || first == 127 || first >= 224
            || (first == 169 && second == 254) || (first == 172 && (16...31).contains(second))
            || (first == 192 && second == 168)
    }
}

// MARK: - Single-app request editing

struct AppRequestDraft {
    var method: AppRequestMethod = .github
    var name = ""
    var description = ""
    var category = ""
    var sourceURL = ""
    var selectedApp: RepoImportCandidate?

    var submission: AppRequestSubmission {
        AppRequestSubmission(name: name, description: description, category: category,
                             sourceUrl: sourceURL, method: method, selector: selectedApp?.id)
    }

    mutating func changeSource(_ text: String) {
        if sourceURL != text { selectedApp = nil }
        sourceURL = text
    }

    mutating func select(_ candidate: RepoImportCandidate) {
        selectedApp = candidate
        name = AppRequestSubmission.boundedText(candidate.name, maximum: 120)
        let info = candidate.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        description = AppRequestSubmission.boundedText(info.isEmpty ? "Please add \(candidate.name) from this source." : info, maximum: 2_000)
    }
}

// MARK: - Submission receipt

struct AppRequestReceipt {
    let id: Int
    let duplicate: Bool
    var trackingToken: String? = nil
}

// MARK: - Source-app selection and batch submissions

/// Inline source selection. Filtering never discards hidden selections, and
/// successful requests stay acknowledged if a later request fails or is limited.
struct SourceAppRequestSelection {
    private(set) var sourceURL = ""
    private(set) var candidates: [RepoImportCandidate] = []
    private(set) var selectedIDs = Set<String>()
    private(set) var categories: [String: String] = [:]
    private(set) var receipts: [String: AppRequestReceipt] = [:]
    var query = ""

    var shown: [RepoImportCandidate] { Self.filtered(candidates, query: query) }

    static func filtered(_ candidates: [RepoImportCandidate], query: String) -> [RepoImportCandidate] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return candidates }
        return candidates.filter { $0.name.localizedCaseInsensitiveContains(clean)
            || $0.bundleID.localizedCaseInsensitiveContains(clean)
            || $0.developer.localizedCaseInsensitiveContains(clean) }
    }

    mutating func load(_ apps: [RepoImportCandidate], sourceURL: String,
                       allowedCategories: [String], defaultCategory: String) {
        if self.sourceURL != sourceURL { self = Self() }
        self.sourceURL = sourceURL
        var seen = Set<String>()
        candidates = apps.filter { seen.insert($0.id).inserted }
        selectedIDs.formIntersection(seen)
        categories = categories.filter { seen.contains($0.key) }
        receipts = receipts.filter { seen.contains($0.key) }
        for app in candidates where !allowedCategories.contains(categories[app.id] ?? "") {
            categories[app.id] = allowedCategories.first(where: {
                $0.caseInsensitiveCompare(app.category ?? "") == .orderedSame
            }) ?? (allowedCategories.contains(defaultCategory) ? defaultCategory : allowedCategories.first ?? "")
        }
    }

    func canSelect(_ app: RepoImportCandidate) -> Bool {
        AppRequestSubmission.isValidSelector(app.id) && receipts[app.id] == nil
    }

    mutating func toggle(_ app: RepoImportCandidate) {
        guard candidates.contains(where: { $0.id == app.id }), canSelect(app) else { return }
        if !selectedIDs.insert(app.id).inserted { selectedIDs.remove(app.id) }
    }

    mutating func selectShown() {
        let identifiers = shown.filter(canSelect).map(\.id)
        selectedIDs.formUnion(identifiers)
    }

    mutating func deselectShown() {
        let identifiers = shown.map(\.id)
        selectedIDs.subtract(identifiers)
    }

    mutating func setCategory(_ category: String, for app: RepoImportCandidate) {
        guard receipts[app.id] == nil else { return }
        categories[app.id] = category
    }

    mutating func record(_ receipt: AppRequestReceipt, for identifier: String) {
        receipts[identifier] = receipt
        selectedIDs.remove(identifier)
    }

    func canSubmit(allowedCategories: [String]) -> Bool {
        !selectedIDs.isEmpty && selectedIDs.allSatisfy {
            AppRequestSubmission.isValidSelector($0) && receipts[$0] == nil
                && allowedCategories.contains(categories[$0] ?? "")
        }
    }

    func submissions(allowedCategories: [String]) throws -> [AppRequestSubmission] {
        let selected = candidates.filter { selectedIDs.contains($0.id) }
        guard !selected.isEmpty else { throw AppRequestError.rejected(String(localized: "Choose at least one app from the source.")) }
        return try selected.map { app in
            let category = categories[app.id] ?? ""
            guard canSelect(app), allowedCategories.contains(category) else {
                throw AppRequestError.rejected(String(localized: "Choose a suggested category for \(app.name)."))
            }
            var draft = AppRequestDraft(method: .repository, category: category, sourceURL: sourceURL)
            draft.select(app)
            return try draft.submission.validated(requireSelectedApp: true)
        }
    }
}
