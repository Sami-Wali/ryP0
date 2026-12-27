import Foundation
import SwiftUI
import UIKit
import ObjectiveC

private var bundleAssociationKey: UInt8 = 0

// MARK: - Localized Language Bundle

private final class LocalizedLanguageBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let customBundle = objc_getAssociatedObject(self, &bundleAssociationKey) as? Bundle {
            return customBundle.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

// MARK: - App Language

/// In-app language override that takes effect immediately without requiring
/// the user to change the device's system language.  When set to anything
/// other than `.system`, the app writes the chosen code into
/// `UserDefaults.standard["AppleLanguages"]` **and** exposes a `Locale` for
/// the SwiftUI `.environment(\.locale, …)` modifier so that every
/// `String(localized:)` / `Text(…)` picks up the override.
enum AppLanguage: String, CaseIterable, Identifiable {
    /// Follow the device language (default).
    case system = "system"
    /// English
    case english = "en"
    /// Arabic
    case arabic = "ar"
    /// Japanese
    case japanese = "ja"

    // MARK: - Properties

    var id: String { rawValue }

    /// The key used for `@AppStorage` persistence.
    static let preferenceKey = "ryp0.native.language"

    /// Human-readable name shown in each language's own script so every user
    /// can recognise it regardless of the current locale.
    var nativeName: String {
        switch self {
        case .system:   String(localized: "System")
        case .english:  "English"
        case .arabic:   "العربية"
        case .japanese: "日本語"
        }
    }

    // MARK: - Locale override

    /// Returns `nil` when following the system, or a concrete `Locale` when
    /// the user picked a specific language.
    var locale: Locale? {
        switch self {
        case .system: nil
        default:      Locale(identifier: rawValue)
        }
    }

    /// The layout direction implied by the language choice, or `nil` to
    /// follow the system.
    var layoutDirection: LayoutDirection? {
        switch self {
        case .arabic: .rightToLeft
        case .system: nil
        default:      .leftToRight
        }
    }

    var effectiveLocale: Locale {
        locale ?? .autoupdatingCurrent
    }

    var effectiveLayoutDirection: LayoutDirection {
        if let layoutDirection {
            return layoutDirection
        }
        let code = Locale.autoupdatingCurrent.language.languageCode?.identifier ?? "en"
        return Locale.characterDirection(forLanguage: code) == .rightToLeft ? .rightToLeft : .leftToRight
    }

    private static var isRunningTests: Bool {
        NSClassFromString("XCTestCase") != nil ||
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// Call once at launch (and whenever the preference changes) to keep the
    /// low-level `AppleLanguages` list, bundle localization, and UIKit layout in sync.
    func apply() {
        if Self.isRunningTests {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            object_setClass(Bundle.main, Bundle.self)
            objc_setAssociatedObject(Bundle.main, &bundleAssociationKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return
        }

        if self == .system {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            object_setClass(Bundle.main, Bundle.self)
            objc_setAssociatedObject(Bundle.main, &bundleAssociationKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        } else {
            UserDefaults.standard.set([rawValue], forKey: "AppleLanguages")
            if let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"),
               let langBundle = Bundle(path: path) {
                object_setClass(Bundle.main, LocalizedLanguageBundle.self)
                objc_setAssociatedObject(Bundle.main, &bundleAssociationKey, langBundle, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }

        let executeUIUpdates = {
            let attribute: UISemanticContentAttribute
            switch self.effectiveLayoutDirection {
            case .rightToLeft:
                attribute = .forceRightToLeft
            case .leftToRight:
                attribute = .forceLeftToRight
            @unknown default:
                attribute = .unspecified
            }

            UIView.appearance().semanticContentAttribute = attribute
            UITabBar.appearance().semanticContentAttribute = attribute
            UINavigationBar.appearance().semanticContentAttribute = attribute

            for scene in UIApplication.shared.connectedScenes {
                if let windowScene = scene as? UIWindowScene {
                    for window in windowScene.windows {
                        window.semanticContentAttribute = attribute
                        window.rootViewController?.view.semanticContentAttribute = attribute
                        Self.propagateTabAndNavSemanticAttribute(attribute, in: window)
                    }
                }
            }
        }

        if Thread.isMainThread {
            executeUIUpdates()
        } else {
            DispatchQueue.main.async(execute: executeUIUpdates)
        }
    }

    private static func propagateTabAndNavSemanticAttribute(_ attribute: UISemanticContentAttribute, in view: UIView) {
        let typeName = String(describing: type(of: view))
        if view is UITabBar
            || view is UINavigationBar
            || view is UICollectionView
            || typeName.contains("TabBar")
            || typeName.contains("FloatingTabBar")
            || typeName.contains("TabContainer") {
            view.semanticContentAttribute = attribute
            view.setNeedsLayout()
        }
        for subview in view.subviews {
            propagateTabAndNavSemanticAttribute(attribute, in: subview)
        }
    }

    /// Resolve the stored raw value back into an `AppLanguage`.
    static func current(from rawValue: String) -> AppLanguage {
        AppLanguage(rawValue: rawValue) ?? .system
    }
}

// MARK: - App Language Override

/// A view modifier that applies the in-app language override to the view
/// hierarchy, setting both `.locale` and `.layoutDirection`.
struct AppLanguageOverride: ViewModifier {
    @AppStorage(AppLanguage.preferenceKey) private var languageRaw = AppLanguage.system.rawValue
    @Environment(\.locale) private var parentLocale
    @Environment(\.layoutDirection) private var parentLayoutDirection

    private var currentLanguage: AppLanguage {
        AppLanguage(rawValue: languageRaw) ?? .system
    }

    func body(content: Content) -> some View {
        let locale = currentLanguage.locale ?? parentLocale
        let direction = currentLanguage.layoutDirection ?? parentLayoutDirection

        content
            .environment(\.locale, locale)
            .environment(\.layoutDirection, direction)
    }
}

// MARK: - View Extension

extension View {
    /// Applies explicit language and layout direction overrides.
    func appLanguage(_ language: AppLanguage) -> some View {
        environment(\.locale, language.effectiveLocale)
            .environment(\.layoutDirection, language.effectiveLayoutDirection)
    }

    /// Applies the app-wide language and layout direction overrides.
    func withAppLanguage() -> some View {
        modifier(AppLanguageOverride())
    }
}
