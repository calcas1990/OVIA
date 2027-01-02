import AppKit
import SwiftUI
import XCTest
@testable import OVIA

final class LocalizationTests: XCTestCase {
    private let supportedCodes = AppLanguage.supportedCodes

    private func loadBundleDict(for code: String) throws -> [String: String] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: "\(code).lproj"),
                                "Missing \(code).lproj/Localizable.strings in app bundle")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try XCTUnwrap(plist as? [String: String], "Invalid strings dictionary in \(code).lproj")
    }

    /// Checks for duplicate keys directly on the bundled `.lproj/Localizable.strings`
    /// without reading `~/Documents` via `#filePath` (preventing macOS TCC prompts in isolated builds).
    private func checkNoDuplicateKeysInBundle(for code: String) throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: "\(code).lproj"),
                                "Missing \(code).lproj/Localizable.strings in app bundle")
        let data = try Data(contentsOf: url)
        // Binary plists already enforce unique keys during compilation; parse text-format strings files directly.
        if data.starts(with: Data("bplist00".utf8)) { return }
        guard let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { return }
        let pattern = #"^"((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)";\s*$"#
        let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        let range = NSRange(content.startIndex..<content.endIndex, in: content)
        var seen = Set<String>()
        var duplicates: [String] = []
        regex.enumerateMatches(in: content, range: range) { match, _, _ in
            guard let match, let kr = Range(match.range(at: 1), in: content) else { return }
            let key = String(content[kr]).replacingOccurrences(of: #"\""#, with: "\"")
            if !seen.insert(key).inserted { duplicates.append(key) }
        }
        XCTAssertTrue(duplicates.isEmpty, "Duplicate keys in bundle \(code).lproj: \(duplicates)")
    }

    private func formatSpecifiers(in value: String) -> [String] {
        let pattern = #"%(\d+\$)?[@dDuUxXoOfeEgGcCsSp]|%\.?\d*f"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.matches(in: value, range: range).compactMap {
            Range($0.range, in: value).map { String(value[$0]) }
        }
    }

    func testAllEightLanguagesHaveExactKeyAndPlaceholderParity() throws {
        let en = try loadBundleDict(for: "en")
        let enKeySet = Set(en.keys)
        XCTAssertTrue(enKeySet.contains("Pinch with thumb and three fingers"))
        XCTAssertTrue(enKeySet.contains("Apps"))
        XCTAssertTrue(enKeySet.contains("Keep Organizing"))
        XCTAssertTrue(enKeySet.contains("Discard Changes"))
        XCTAssertTrue(enKeySet.contains("Clear History"))
        XCTAssertTrue(enKeySet.contains("Put All Back"))
        XCTAssertTrue(enKeySet.contains("Put all unorganized apps back"))
        XCTAssertTrue(enKeySet.contains("Add Applications"))
        XCTAssertTrue(enKeySet.contains("Choose applications from your Mac to add"))
        XCTAssertTrue(enKeySet.contains("Refresh Apps"))
        XCTAssertTrue(enKeySet.contains("Rescan installed applications"))
        XCTAssertTrue(enKeySet.contains("App list refreshed"))
        XCTAssertEqual(enKeySet.count, 264)
        XCTAssertTrue(enKeySet.contains("Custom Apps"))
        XCTAssertTrue(enKeySet.contains("Remove from Custom Apps"))
        for shortcutKey in [
            "Space", "Return", "Tab", "Double-Tap %@", "Double-tap modifier",
            "Quick presets", "Press shortcut keys", "Recording — press keys or Esc to stop",
            "Click to record a new shortcut", "Not set", "Include ⌘, ⌃, or ⌥, or press F1–F19.",
            "Already assigned to \"%@\".", "In use by macOS or another app"
        ] {
            XCTAssertTrue(enKeySet.contains(shortcutKey), "Missing shortcut key '\(shortcutKey)' in en.lproj")
        }
        XCTAssertFalse(enKeySet.contains("Five-finger pinch to open / spread to dismiss"))

        for code in supportedCodes {
            try checkNoDuplicateKeysInBundle(for: code)
            let parsed = try loadBundleDict(for: code)
            let keySet = Set(parsed.keys)
            let missing = enKeySet.subtracting(keySet)
            let extra = keySet.subtracting(enKeySet)
            XCTAssertTrue(missing.isEmpty, "\(code).lproj missing keys: \(missing.sorted())")
            XCTAssertTrue(extra.isEmpty, "\(code).lproj extra keys: \(extra.sorted())")
            for (key, enValue) in en {
                let targetValue = try XCTUnwrap(parsed[key], "Missing \(key) in \(code)")
                XCTAssertFalse(targetValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               "Empty translation for \(key) in \(code)")
                XCTAssertFalse(key.hasSuffix("…") || key.hasSuffix("..."),
                               "Trailing ellipsis in key '\(key)' (\(code))")
                XCTAssertFalse(targetValue.hasSuffix("…") || targetValue.hasSuffix("..."),
                               "Trailing ellipsis in value '\(targetValue)' for key '\(key)' (\(code))")
                XCTAssertEqual(formatSpecifiers(in: enValue), formatSpecifiers(in: targetValue),
                               "Placeholder mismatch for \(key) in \(code)")
            }
        }
    }

    func testSystemLanguageResolutionAndEnglishFallback() {
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["en-US"]), "en")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["zh-Hans-CN"]), "zh-Hans")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["zh-CN"]), "zh-Hans")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["zh-Hant-TW"]), "zh-Hant")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["zh-HK"]), "zh-Hant")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["zh-MO"]), "zh-Hant")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["ja-JP"]), "ja")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["ko-KR"]), "ko")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["de-AT"]), "de")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["fr-CA"]), "fr")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["es-MX"]), "es")
        // Unsupported languages fall back strictly to English
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["ru-RU"]), "en")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["pt-BR", "ar-SA"]), "en")
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: []), "en")
        // Fallback skips unsupported primary when a supported secondary is present
        XCTAssertEqual(AppLanguage.resolveSystemLanguageCode(preferredLanguages: ["nl-NL", "de-DE"]), "de")
    }

    func testWorkspaceLanguageValidation() {
        var ws = Workspace()
        for lang in 0...8 {
            ws.preferences.language = lang
            XCTAssertTrue(ws.valid(), "Language tag \(lang) should be valid")
        }
        ws.preferences.language = -1
        XCTAssertFalse(ws.valid())
        ws.preferences.language = 9
        XCTAssertFalse(ws.valid())
    }

    @MainActor func testSettingsActionGridFitsMinimumWidthInAllEightLanguages() {
        defer { setLanguage(0) }
        for lang in AppLanguage.allCases where lang != .system {
            setLanguage(lang.rawValue)
            let items: [SettingsActionItem] = [
                .init(tr("Organize Current Layout"), icon: .organize) {},
                .init(tr("Start from Scratch"), icon: .add) {},
                .init(tr("Edit Expanded Apps"), icon: .panel) {}
            ]
            let resetItems: [SettingsActionItem] = [
                .init(tr("Restore default preferences")) {},
                .init(tr("Restore factory settings")) {}
            ]
            let code = lang.code ?? ""
            let sidebarW: CGFloat = (code.hasPrefix("zh") || lang == .ko) ? 172 : (lang == .ja ? 204 : 216)
            let availW: CGFloat = 720 - sidebarW - 56
            let host = NSHostingController(rootView: SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: items))
            let measured = host.sizeThatFits(in: CGSize(width: availW, height: 180))
            XCTAssertLessThanOrEqual(measured.width, availW + 1, "Width overflow in \(code)")
            XCTAssertLessThanOrEqual(measured.height, 140, "Height overflow in \(code)")

            let resetHost = NSHostingController(rootView: SettingsActionGrid(preferredColumns: 2, fallbackColumns: 2, items: resetItems))
            let resetMeasured = resetHost.sizeThatFits(in: CGSize(width: availW, height: 120))
            XCTAssertLessThanOrEqual(resetMeasured.width, availW + 1, "Reset grid overflow in \(code)")

            let customAppItems: [SettingsActionItem] = [
                .init(tr("Add Applications"), icon: .add) {},
                .init(tr("Refresh Apps"), icon: .refresh) {}
            ]
            let customHost = NSHostingController(rootView: SettingsActionGrid(preferredColumns: 2, fallbackColumns: 2, items: customAppItems))
            let customMeasured = customHost.sizeThatFits(in: CGSize(width: availW, height: 120))
            XCTAssertLessThanOrEqual(customMeasured.width, availW + 1, "Custom Apps grid overflow in \(code)")
            XCTAssertLessThanOrEqual(customMeasured.height, 90, "Custom Apps grid height overflow in \(code)")

            let optSpaceLabel = Shortcut.optionSpace.label
            let doubleOptLabel = Shortcut.doubleTap(.option).label
            XCTAssertTrue(optSpaceLabel.contains("⌥"), "Missing ⌥ in \(optSpaceLabel) (\(code))")
            XCTAssertTrue(doubleOptLabel.contains("⌥"), "Missing ⌥ in \(doubleOptLabel) (\(code))")
            XCTAssertEqual(Shortcut.bareF4.label, "F4")
        }
    }

    func testPageFormattersAndDynamicDefaultPresetNameAcrossAllLanguages() {
        defer { setLanguage(0) }
        setLanguage(AppLanguage.zhHans.rawValue)
        var ws = Workspace()
        XCTAssertEqual(ws.presets[0].name, "默认")
        XCTAssertEqual(String(format: tr("Page %d"), 1), "第 1 页")
        XCTAssertEqual(String(format: tr("Page %d of %d"), 1, 3), "第 1 页，共 3 页")

        setLanguage(AppLanguage.zhHant.rawValue)
        XCTAssertEqual(ws.displayName(for: ws.presets[0]), "預設")
        XCTAssertEqual(String(format: tr("Page %d"), 2), "第 2 頁")
        XCTAssertEqual(String(format: tr("Page %d of %d"), 2, 4), "第 2 頁，共 4 頁")

        for lang in AppLanguage.allCases where lang != .system {
            setLanguage(lang.rawValue)
            XCTAssertEqual(ws.displayName(for: ws.presets[0]), tr("Default"))
            let pageLabel = String(format: tr("Page %d"), 1)
            XCTAssertTrue(pageLabel.contains("1"))
            XCTAssertNotEqual(pageLabel, "第 1")
        }

        // User-renamed primary preset keeps its custom name across language switches
        ws.presets[0].name = "Studio"
        setLanguage(AppLanguage.en.rawValue)
        XCTAssertEqual(ws.displayName(for: ws.presets[0]), "Studio")
        setLanguage(AppLanguage.ja.rawValue)
        XCTAssertEqual(ws.displayName(for: ws.presets[0]), "Studio")
    }

    func testLiveLanguageSwitchingCoversAllEightLanguages() {
        defer { setLanguage(0) }
        let expectations: [(AppLanguage, String, String, String, String, String)] = [
            (.zhHans, "设置", "通用", "全屏模式", "窗口模式", "展开模式"),
            (.en, "Settings", "General", "Full Screen", "Window", "Expanded"),
            (.zhHant, "設定", "一般", "全螢幕模式", "視窗模式", "展開模式"),
            (.ja, "設定", "一般", "フルスクリーン", "ウインドウ", "展開モード"),
            (.ko, "설정", "일반", "전체 화면", "윈도우", "확장 모드"),
            (.de, "Einstellungen", "Allgemein", "Vollbild", "Fenster", "Erweitert"),
            (.fr, "Réglages", "Général", "Plein écran", "Fenêtre", "Déplié"),
            (.es, "Ajustes", "General", "Pantalla completa", "Ventana", "Expandido"),
        ]
        for (lang, settings, general, full, window, quick) in expectations {
            setLanguage(lang.rawValue)
            XCTAssertEqual(tr("Settings"), settings)
            XCTAssertEqual(tr("General"), general)
            XCTAssertEqual(Mode.full.title, full)
            XCTAssertEqual(Mode.window.title, window)
            XCTAssertEqual(Mode.quick.title, quick)
            for key in ["Open at login", "Apps", "Pinch with thumb and three fingers", "Open Trackpad Settings"] {
                let value = tr(key)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(key) empty in \(lang.code ?? "?")")
                if lang != .en {
                    XCTAssertNotEqual(value, key == "Apps" ? "__never__" : (key == "Pinch with thumb and three fingers" ? key : "__never__"))
                }
            }
        }
    }
}
