import Foundation

enum AppLanguage: Int, CaseIterable, Identifiable {
    case system = 0
    case zhHans = 1
    case en = 2
    case zhHant = 3
    case ja = 4
    case ko = 5
    case de = 6
    case fr = 7
    case es = 8

    var id: Int { rawValue }

    /// Bundle `.lproj` code for explicit languages; `nil` follows the system language.
    var code: String? {
        switch self {
        case .system: return nil
        case .zhHans: return "zh-Hans"
        case .en: return "en"
        case .zhHant: return "zh-Hant"
        case .ja: return "ja"
        case .ko: return "ko"
        case .de: return "de"
        case .fr: return "fr"
        case .es: return "es"
        }
    }

    /// Native display name shown in the language selector.
    var nativeName: String {
        switch self {
        case .system: return tr("System")
        case .zhHans: return "简体中文"
        case .en: return "English"
        case .zhHant: return "繁體中文"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    static let supportedCodes: [String] = [
        "en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es"
    ]

    static func resolveSystemLanguageCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        for raw in preferredLanguages {
            let tag = raw.lowercased().replacingOccurrences(of: "_", with: "-")
            if tag.hasPrefix("zh-hant") || tag.hasPrefix("zh-tw") || tag.hasPrefix("zh-hk") || tag.hasPrefix("zh-mo") {
                return "zh-Hant"
            }
            if tag.hasPrefix("zh") {
                return "zh-Hans"
            }
            if tag.hasPrefix("en") { return "en" }
            if tag.hasPrefix("ja") { return "ja" }
            if tag.hasPrefix("ko") { return "ko" }
            if tag.hasPrefix("de") { return "de" }
            if tag.hasPrefix("fr") { return "fr" }
            if tag.hasPrefix("es") { return "es" }
        }
        return "en"
    }
}

private var strings: Bundle = {
    let code = AppLanguage.resolveSystemLanguageCode()
    if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
       let bundle = Bundle(path: path) {
        return bundle
    }
    if let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
       let bundle = Bundle(path: path) {
        return bundle
    }
    return .main
}()

private var activeLanguageCode: String = AppLanguage.resolveSystemLanguageCode()

func currentLanguageCode() -> String {
    activeLanguageCode
}

private let builtInDefaultPresetNames: Set<String> = [
    "Default", "默认", "預設", "デフォルト", "기본값", "Standard", "Défaut", "Predeterm."
]

func isBuiltInDefaultPresetName(_ name: String) -> Bool {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty || builtInDefaultPresetNames.contains(trimmed)
}

func setLanguage(_ choice: Int) {
    let selected = AppLanguage(rawValue: choice) ?? .system
    let code = selected.code ?? AppLanguage.resolveSystemLanguageCode()
    activeLanguageCode = code
    if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
       let bundle = Bundle(path: path) {
        strings = bundle
    } else if let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
              let bundle = Bundle(path: path) {
        strings = bundle
    } else {
        strings = .main
    }
}

func tr(_ key: String) -> String {
    strings.localizedString(forKey: key, value: key, table: nil)
}
