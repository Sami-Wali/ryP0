import Foundation

// MARK: - Installed version ordering

/// Compare only versions that describe an order. Commit hashes and arbitrary
/// release names cannot establish that an installed IPA is older or current.
enum InstalledVersionComparison {
    static func compare(_ remote: String, to installed: String) -> ComparisonResult? {
        guard let left = NumericVersion(remote), let right = NumericVersion(installed) else { return nil }
        return left.compare(to: right)
    }

    static func compare(_ version: AppVersion, to installed: InstalledApplication) -> ComparisonResult? {
        guard VersionChannel(version.releaseChannel) != .actions else { return nil }
        if let local = nonempty(installed.version), !version.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let order = compare(version.version, to: local) else { return nil }
            guard order == .orderedSame else { return order }
            if let remoteBuild = nonempty(version.buildVersion) {
                guard let localBuild = nonempty(installed.buildVersion) else { return nil }
                if remoteBuild == localBuild { return .orderedSame }
                return compare(remoteBuild, to: localBuild)
            }
            return .orderedSame
        }
        guard let remote = nonempty(version.buildVersion), let local = nonempty(installed.buildVersion) else { return nil }
        return compare(remote, to: local)
    }

    static func nonempty(_ value: String?) -> String? {
        let result = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return result?.isEmpty == false ? result : nil
    }

    private struct NumericVersion {
        let components: [String]
        let prerelease: [String]?

        init?(_ raw: String) {
            var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.first == "v" || value.first == "V" { value.removeFirst() }
            guard value.count <= 200,
                  value.range(of: "^[0-9]+(?:\\.[0-9]+)*(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?(?:\\+[0-9A-Za-z.-]+)?$",
                              options: .regularExpression) != nil else { return nil }
            let withoutMetadata = String(value.split(separator: "+", maxSplits: 1)[0])
            let parts = withoutMetadata.split(separator: "-", maxSplits: 1)
            components = parts[0].split(separator: ".").map { Self.normalizedNumber(String($0)) }
            prerelease = parts.count == 2 ? parts[1].split(separator: ".").map(String.init) : nil
        }

        func compare(to other: Self) -> ComparisonResult {
            for index in 0..<max(components.count, other.components.count) {
                let left = index < components.count ? components[index] : "0"
                let right = index < other.components.count ? other.components[index] : "0"
                let result = Self.compareNumbers(left, right)
                if result != .orderedSame { return result }
            }
            switch (prerelease, other.prerelease) {
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedDescending
            case (_, nil): return .orderedAscending
            case (let left?, let right?):
                for index in 0..<min(left.count, right.count) {
                    let a = left[index], b = right[index]
                    if a == b { continue }
                    let aNumeric = a.allSatisfy(\.isNumber), bNumeric = b.allSatisfy(\.isNumber)
                    if aNumeric && bNumeric {
                        let result = Self.compareNumbers(Self.normalizedNumber(a), Self.normalizedNumber(b))
                        if result != .orderedSame { return result }
                    } else if aNumeric != bNumeric {
                        return aNumeric ? .orderedAscending : .orderedDescending
                    } else {
                        return a.compare(b, options: .literal)
                    }
                }
                return left.count == right.count ? .orderedSame
                    : (left.count < right.count ? .orderedAscending : .orderedDescending)
            }
        }

        static func normalizedNumber(_ value: String) -> String {
            let stripped = value.drop(while: { $0 == "0" })
            return stripped.isEmpty ? "0" : String(stripped)
        }

        static func compareNumbers(_ left: String, _ right: String) -> ComparisonResult {
            if left.count != right.count { return left.count < right.count ? .orderedAscending : .orderedDescending }
            return left.compare(right, options: .literal)
        }
    }
}
