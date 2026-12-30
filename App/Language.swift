import Foundation

enum Language: String, CaseIterable {
    case chinese = "zh-Hans"
    case english = "en"

    static let setting = "language"

    /// The golfer's choice, or whatever suits the phone until they make one.
    static var current: Language {
        if let chosen = UserDefaults.standard.string(forKey: setting).flatMap(Language.init) { return chosen }
        return Bundle.main.preferredLocalizations.first == english.rawValue ? .english : .chinese
    }

    var name: String { self == .chinese ? "中文" : "English" }
    var locale: Locale { Locale(identifier: self == .chinese ? "zh_CN" : "en_US") }

    fileprivate var bundle: Bundle { Self.bundles[self] ?? .main }
    private static let bundles = Dictionary(uniqueKeysWithValues: allCases.compactMap { language in
        Bundle.main.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init).map { (language, $0) }
    })
}

/// The Chinese text is the key, so words saved in older practices can be translated too.
func tr(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Language.current.bundle, locale: Language.current.locale)
}

func tr(saved text: String) -> String { tr(String.LocalizationValue(text)) }
