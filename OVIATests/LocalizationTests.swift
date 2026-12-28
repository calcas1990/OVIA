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

    private func checkNoDuplicateKeysInSource(for code: String) throws {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let srcURL = repoRoot.appendingPathComponent("OVIA/Resources/\(code).lproj/Localizable.strings")
        guard FileManager.default.fileExists(atPath: srcURL.path) else { return }
        let content = try String(contentsOf: srcURL, encoding: .utf8)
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
        XCTAssertTrue(duplicates.isEmpty, "Duplicate keys in source \(code).lproj: \(duplicates)")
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
        XCTAssertTrue(enKeySet.contains("Pinch with thumb and three fingers to open / spread to close"))
        XCTAssertTrue(enKeySet.contains("Put All Back"))
        XCTAssertTrue(enKeySet.contains("Put all unorganized apps back"))
        XCTAssertFalse(enKeySet.contains("Five-finger pinch to open / spread to dismiss"))

        for code in supportedCodes {
            try checkNoDuplicateKeysInSource(for: code)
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
                .init(tr("Edit Expanded Apps…"), icon: .panel) {}
            ]
            let isCJK = (lang.code ?? "").hasPrefix("zh") || lang == .ja || lang == .ko
            let sidebarW: CGFloat = isCJK ? 172 : 216
            let availW: CGFloat = 720 - sidebarW - 56
            let host = NSHostingController(rootView: SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: items))
            let measured = host.sizeThatFits(in: CGSize(width: availW, height: 180))
            XCTAssertLessThanOrEqual(measured.width, availW + 1, "Width overflow in \(lang.code ?? "?")")
            XCTAssertLessThanOrEqual(measured.height, 140, "Height overflow in \(lang.code ?? "?")")
        }
    }
}
