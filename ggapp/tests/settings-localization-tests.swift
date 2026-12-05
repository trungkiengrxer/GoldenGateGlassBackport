// SettingsPreview localization test (Sources/SettingsPreview.swift): verifies Localizable.loctable parsing,
// subtag matching via Locale.preferredLanguages / Bundle.preferredLocalizations, inflection resolution,
// and missing-resource fallback without relying on Bundle(url:) or main-bundle .lproj matching.
// Compile: swiftc -target x86_64-apple-macos26.0 -parse-as-library -o <bin> ggapp/Sources/SettingsPreview.swift ggapp/tests/settings-localization-tests.swift
import AppKit
import SwiftUI

func ggFeatureLog(_ name: UnsafePointer<CChar>, _ on: Bool, _ reason: UnsafePointer<CChar>) {}
func ggCheckMethod(_ feature: UnsafePointer<CChar>, _ cls: UnsafePointer<CChar>, _ selector: UnsafePointer<CChar>, _ encoding: UnsafePointer<CChar>, _ classMethod: Bool) -> Bool { true }

@main
struct SettingsLocalizationTests {
    static var bad = 0
    static func expect(_ c: Bool, _ m: String) {
        print(c ? "OK  \(m)" : "FAIL \(m)")
        if !c { bad += 1 }
    }

    static func main() {
        let loctablePath = CommandLine.arguments.dropFirst().first ?? URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/SettingsPreview/Localizable.loctable").path
        let loctableURL = URL(fileURLWithPath: loctablePath)

        let table = GGPreviewRes.loadStrings(from: loctableURL)
        expect(table.count == 43, "loaded all 43 languages from Localizable.loctable (got \(table.count))")
        expect(table["LocProvenance"] == nil, "LocProvenance metadata excluded from language table")

        let uiKeys = [
            "Liquid Glass",
            "Liquid Glass Tint Amount",
            "When Reduce Transparency is on, adjusting Liquid Glass may turn this setting off.",
            "Apple Park",
            "Welcome to Apple Park",
            "Cupertino, California",
            "Learn about the design and history of Apple Park, and discover its unique nature and beauty.",
            "The Architecture",
            "Apple Park was made for walking and exploring. The innovative design elements emphasize openness and connection to nature.",
            "The Pond",
            "With gently lapping waves and a surrounding of trees, it’s one of the most serene spots on campus.",
            "The Rainbow",
            "One of the most iconic features of Apple Park, the Rainbow brings much joy to all who experience it.",
            "Search",
        ]

        var allResolved = true
        for lang in table.keys.sorted() {
            for key in uiKeys {
                guard let s = GGPreviewRes.localizedString(key, from: table, preferredLanguages: [lang]),
                      !s.isEmpty, !s.contains("inflectionAlternative"), !s.contains("^[") else {
                    print("FAIL unresolved \(lang) / \(key)")
                    allResolved = false
                    bad += 1
                    break
                }
            }
        }
        expect(allResolved, "all 14 UI keys resolve cleanly across all 43 languages")

        let checks: [([String], String, String)] = [
            (["vi-VN", "en-US"], "Welcome to Apple Park", "Chào mừng đến Apple\u{00a0}Park"),
            (["vi"], "Search", "Tìm kiếm"),
            (["vi-VN"], "The Pond", "Hồ nước"),
            (["vi-VN"], "Liquid Glass Tint Amount", "Mức phủ màu Liquid Glass"),
            (["vi-VN"], "When Reduce Transparency is on, adjusting Liquid Glass may turn this setting off.",
             "Việc điều chỉnh Liquid\u{00a0}Glass có thể tắt Giảm độ trong suốt khi tính năng này được bật."),
            (["ja-JP"], "Welcome to Apple Park", "ようこそApple Parkへ"),
            (["ja"], "Search", "検索"),
            (["fr-FR"], "Welcome to Apple Park", "Bienvenue à Apple\u{00a0}Park"),
            (["fr"], "Search", "Rechercher"),
            (["zh-Hans-US"], "Welcome to Apple Park", "欢迎来到Apple Park"),
            (["zh-Hans"], "Liquid Glass Tint Amount", "Liquid Glass色调值"),
            (["zh-Hant"], "Welcome to Apple Park", "歡迎來到Apple Park"),
            (["pt-BR"], "Welcome to Apple Park", "Conheça o Apple\u{00a0}Park"),
            (["es-419"], "Welcome to Apple Park", "Te damos la bienvenida a Apple\u{00a0}Park"),
            (["it-IT"], "Welcome to Apple Park", "Apple\u{00a0}Park ti dà il benvenuto"),
            (["en-US"], "Welcome to Apple Park", "Welcome to Apple Park"),
            (["en"], "Search", "Search"),
            (["zz-ZZ"], "Welcome to Apple Park", "Welcome to Apple Park"),
        ]

        for (prefs, key, expected) in checks {
            let got = GGPreviewRes.localizedString(key, from: table, preferredLanguages: prefs)
            expect(got == expected, "\(prefs) '\(key)' -> '\(got ?? "nil")'")
        }

        // Verify runtime Locale.preferredLanguages path works even when Bundle.main has zero .lproj folders.
        UserDefaults.standard.set(["vi-VN", "en-US"], forKey: "AppleLanguages")
        expect(GGPreviewRes.localizedString("Welcome to Apple Park", from: table) == "Chào mừng đến Apple\u{00a0}Park",
               "default preferredLanguages respects AppleLanguages vi-VN without main-bundle .lproj")

        // Verify missing-resource fallback.
        let empty = GGPreviewRes.loadStrings(from: URL(fileURLWithPath: "/nonexistent/SettingsPreview/Localizable.loctable"))
        expect(empty.isEmpty, "missing Localizable.loctable loads empty table")
        expect(GGPreviewRes.localizedString("Welcome to Apple Park", from: empty, preferredLanguages: ["vi-VN"]) == nil,
               "missing table returns nil so ggL falls back to English key")
        let fallbackState = String(cString: ggSettingsPreviewState())
        expect(fallbackState.contains("\"locs\":0") && fallbackState.contains("\"resources\":\"\""),
               "missing preview resources reports locs=0 and empty resources path (got \(fallbackState))")
        _ = ggL("Welcome to Apple Park")

        print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
        exit(bad == 0 ? 0 : 1)
    }
}
