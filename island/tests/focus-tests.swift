// Maintained, window-free Focus regressions. Never starts FCActivityManager or changes real Focus.
import AppKit
import SwiftUI

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK" : "FAIL") focus.\(name)")
    if !value { failures += 1 }
}

@main enum FocusTests {
    @MainActor static func main() {
        let selector = "activeActivityDidChangeForManager:"
        let work = FocusActivity(identifier: "test.work", name: "Work", symbol: "moon.fill", colorName: "systemIndigoColor")
        let fields: [Any] = [work.identifier, work.name, work.symbol, work.colorName]
        check(parseOSD(selector, fields) == .focus(work), "validActivity")
        check(parseOSD(selector, [NSNull()]) == .focus(nil), "explicitOff")
        let malformed: [[Any]] = [[], [NSNull(), NSNull()], ["test.work"],
            ["test.work", NSNull(), "moon.fill", "systemIndigoColor"],
            ["test.work", "Work", 42, "systemIndigoColor"], fields + ["extra"],
            ["", "Work", "moon.fill", "systemIndigoColor"],
            ["test.work", "Work", "", "systemIndigoColor"]]
        for (index, payload) in malformed.enumerated() {
            var controller = IslandController()
            _ = controller.handle(.focus(work), now: 0)
            let event = parseOSD(selector, payload)
            check(event == nil, "malformedRejected.\(index)")
            if let event { _ = controller.handle(event, now: 1) }
            check(controller.presentation == .focus(work, isOn: true) && controller.deadline == 4,
                  "malformedPreservesStateAndDeadline.\(index)")
        }
        check(FocusMetrics.stateText(isOn: true, language: "de-DE") == "Ein", "systemGermanOn")
        check(FocusMetrics.stateText(isOn: false, language: "de-DE") == "Aus", "systemGermanOff")
        check(FocusMetrics.stateText(isOn: true, language: "ar") == "تشغيل", "systemArabicOn")
        check(FocusMetrics.stateText(isOn: false, language: "ar") == "متوقف", "systemArabicOff")
        check(FocusMetrics.stateText(isOn: true, language: "vi-VN") == "Bật", "systemVietnameseOn")
        check(FocusMetrics.stateText(isOn: false, language: "vi-VN") == "Tắt", "systemVietnameseOff")
        check(FocusMetrics.stateText(isOn: true, language: "en-US") == "On", "systemEnglishOn")
        check(FocusMetrics.stateText(isOn: false, language: "zz-ZZ") == "Off", "unknownLocaleEnglishFallback")
        check(FocusMetrics.stateText(isOn: true, language: "de-DE", resources: []) == "On"
              && FocusMetrics.stateText(isOn: false, language: "ar", resources: []) == "Off", "missingResourcesEnglishFallback")
        check(FocusMetrics.stateText(isOn: true, language: "zz-ZZ", resources: [["de": ["On": "Ein"]]]) == "On",
              "unrelatedTableLanguageNotChosenAsFallback")
        check(FocusMetrics.stateText(isOn: true, language: "de-DE", resources: [["de": ["FOCUS_MODE_ON": "Ein"]]]) == "Ein",
              "nativeSystemBannerKeySupported")
        check(FocusMetrics.iconSize == 18 && FocusMetrics.leadingWidth == 26, "compactPROLEDScaleOne")
        print("RESULT failures=\(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
