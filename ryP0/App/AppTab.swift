import SwiftUI
import UIKit

// MARK: - App Tab

enum AppTab: String, CaseIterable, Identifiable {
    case apps, updates, addApp, downloads, settings

    // MARK: - Properties

    var id: Self { self }
    var localizationKey: String {
        switch self {
        case .apps: "Apps"
        case .updates: "Updates"
        case .addApp: "Add App"
        case .downloads: "Downloads"
        case .settings: "Settings"
        }
    }
    var title: String {
        switch self {
        case .apps: String(localized: "Apps")
        case .updates: String(localized: "Updates")
        case .addApp: String(localized: "Add App")
        case .downloads: String(localized: "Downloads")
        case .settings: String(localized: "Settings")
        }
    }
    func title(for locale: Locale) -> String {
        let code = (locale.language.languageCode?.identifier ?? locale.identifier)
            .components(separatedBy: "-")
            .first?
            .components(separatedBy: "_")
            .first ?? "en"
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            let value = bundle.localizedString(forKey: localizationKey, value: nil, table: nil)
            if !value.isEmpty {
                return value
            }
        }
        switch self {
        case .apps: return String(localized: "Apps", locale: locale)
        case .updates: return String(localized: "Updates", locale: locale)
        case .addApp: return String(localized: "Add App", locale: locale)
        case .downloads: return String(localized: "Downloads", locale: locale)
        case .settings: return String(localized: "Settings", locale: locale)
        }
    }
    var knownLocalizedTitles: Set<String> {
        var result: Set<String> = [localizationKey, title]
        switch self {
        case .apps:
            result.formUnion(["Apps", "التطبيقات", "アプリ"])
        case .updates:
            result.formUnion(["Updates", "التحديثات", "アップデート"])
        case .addApp:
            result.formUnion(["Add App", "إضافة تطبيق", "アプリを追加"])
        case .downloads:
            result.formUnion(["Downloads", "التنزيلات", "ダウンロード"])
        case .settings:
            result.formUnion(["Settings", "الإعدادات", "設定"])
        }
        for code in ["en", "ar", "ja"] {
            result.insert(title(for: Locale(identifier: code)))
        }
        return result
    }
    // Badge target resolution may inspect many labels during a layout pass.
    // Localize each supported tab once, including for right-to-left layouts.
    private static let tabByTitle: [String: AppTab] = {
        var lookup: [String: AppTab] = [:]
        for tab in allCases {
            for title in tab.knownLocalizedTitles where lookup[title] == nil { lookup[title] = tab }
        }
        return lookup
    }()

    static func matching(tabTitle rawText: String) -> AppTab? {
        if let tab = tabByTitle[rawText] { return tab }
        let directionScalars: Set<Unicode.Scalar> = [
            "\u{200E}", "\u{200F}",
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"
        ]
        let cleaned = String(rawText.unicodeScalars.filter { !directionScalars.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return tabByTitle[cleaned]
    }
    var symbol: String {
        switch self {
        case .apps: "square.stack.3d.up.fill"
        case .updates: "clock.arrow.circlepath"
        case .addApp: "plus.circle.fill"
        case .downloads: "arrow.down.circle.fill"
        case .settings: "gearshape.fill"
        }
    }
}
