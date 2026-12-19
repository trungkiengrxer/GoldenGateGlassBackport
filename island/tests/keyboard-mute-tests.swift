// Maintained window-free keyboard-brightness/output-mute regressions retained after accessory scope cancellation.
// Mac 27.3 evidence: ISLAND-AIRPODS-HUD-2026-12-04.md sections 1.2 and 3.3.
import AppKit
import Foundation

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK" : "FAIL") keyboard-mute.\(name)")
    if !value { failures += 1 }
}

@main enum KeyboardMuteTests {
    static func main() {
        check(parseOSD("showKeyboardBrightness:max:isEnabled:", [0.5, 1, 1]) != nil, "keyboardBrightness")
        check(parseOSD("showMute:max:isEnabled:", [0.5, 1, 1]) != nil, "muteUsesVolume")
        check(parseOSD("showKeyboardBrightness:max:isEnabled:", [0.5, 0, 1]) == nil, "invalidKeyboardRangeFallsBack")
        check(parseOSD("showKeyboardBrightness:max:isEnabled:", [0.5, 1, 0])
              == .disabledLevel(.keyboardBrightness, value: 0.5, fadeMs: 1000),
              "disabledKeyboardRendersInIsland")
        check(SystemControls.keyboardBrightnessFailure(classes: { _ in nil }) != nil, "missingKeyboardFeatureIsolated")
        check(NSImage(systemSymbolName: SliderMetrics.symbol(.keyboardBrightness, 0.2), accessibilityDescription: nil) != nil,
              "keyboardGlyphAvailable")
        check(SliderMetrics.symbol(.keyboardBrightness, 0.5) == "light.max", "keyboardGlyphThreshold")
        check(parseOSD("showKeyboardBrightness:max:isEnabled:", [1, 2, 1]) == .level(.keyboardBrightness, value: 0.5, fadeMs: 1000),
              "keyboardNormalizesRange")
        check(parseOSD("showMute:max:isEnabled:", [0, 1, 1]) == .level(.volume, value: 0, fadeMs: 1000),
              "muteIsOutputVolumeNotMicrophone")
        check(parseOSD("showMute:max:isEnabled:", [0, 1, 0]) == .disabledLevel(.volume, value: 0, fadeMs: 1000),
              "disabledMuteRendersInIsland")
        for event in ["showKeyboardBrightness:max:isEnabled:", "showMute:max:isEnabled:"] {
            check(parseOSD(event, [Double.nan, 1, 1]) == nil, "nonfiniteValueFallsBack.\(event)")
            check(parseOSD(event, [0.5, Double.infinity, 1]) == nil, "nonfiniteRangeFallsBack.\(event)")
            check(parseOSD(event, [0.5, -1, 1]) == nil, "negativeRangeFallsBack.\(event)")
            check(parseOSD(event, [0.5]) == nil, "incompletePayloadFallsBack.\(event)")
            check(!DisplayRouter.shouldForwardToClassicOSD(event, [0.5, 1, 1], activeDisplayIDs: [1], mainDisplayID: 1),
                  "supportedHUDNoDuplicate.\(event)")
            check(DisplayRouter.shouldForwardToClassicOSD(event, [0.5, 1, 1], activeDisplayIDs: [], mainDisplayID: nil),
                  "noDisplayKeepsNative.\(event)")
        }
        check(!SystemControls.setKeyboardBrightness(.nan), "invalidDragNeverWritesHardware")
        var controller = IslandController()
        if let event = parseOSD("showKeyboardBrightness:max:isEnabled:", [0.5, 1, 1]) {
            check(controller.handle(event, now: 10) && controller.presentation == .level(.keyboardBrightness, 0.5)
                  && controller.deadline == 11, "keyboardUsesNativeOneSecondDuration")
        } else { check(false, "keyboardControllerEventParsed") }
        exit(failures == 0 ? 0 : 1)
    }
}
