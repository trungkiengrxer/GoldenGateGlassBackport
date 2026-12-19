// Window-free tests for macOS 27.3 OSD HUD parity: dynamic sensorHeight, tickProgress/showsKnob,
// disabled/locked OSD parsing & IslandController.levelEnabled, classic keyboard brightness chiclets,
// and CoreAudio mute-clear logic on volume drag.
import CoreGraphics
import Foundation

private var failures = 0
private var checks = 0

private func expect(_ condition: Bool, _ name: String) {
    checks += 1
    print("\(condition ? "OK  " : "FAIL") osd-hud.\(name)")
    if !condition { failures += 1 }
}

@main enum OSDHUDTests {
    static func main() {
        sensorHeightMetrics()
        ticksAndKnob()
        disabledAndLockedOSD()
        keyboardBrightnessChiclets()
        muteClearLogic()
        print("OSD HUD tests: \(checks - failures)/\(checks) passed")
        exit(failures == 0 ? 0 : 1)
    }

    static func sensorHeightMetrics() {
        // Default sensorHeight = 34 -> 79 / 93 pt (backward compatible).
        expect(SliderMetrics.rowHeight(inflated: false) == 11 && SliderMetrics.rowHeight(inflated: true) == 25,
               "rowHeight.default34")
        expect(SliderMetrics.size(inflated: false) == CGSize(width: 309, height: 79)
               && SliderMetrics.size(inflated: true) == CGSize(width: 321, height: 93),
               "size.default34")
        expect(SliderMetrics.size(inflated: false, sensorHeight: 34) == CGSize(width: 309, height: 79)
               && SliderMetrics.size(inflated: true, sensorHeight: 34) == CGSize(width: 321, height: 93),
               "size.explicit34")

        // Hardware 32 pt sensor -> 2*32 + (4|18) + max(0, 41 - 32) = 77 / 91 pt.
        expect(SliderMetrics.rowHeight(inflated: false, sensorHeight: 32) == 13
               && SliderMetrics.rowHeight(inflated: true, sensorHeight: 32) == 27,
               "rowHeight.hardware32")
        expect(SliderMetrics.size(inflated: false, sensorHeight: 32) == CGSize(width: 309, height: 77)
               && SliderMetrics.size(inflated: true, sensorHeight: 32) == CGSize(width: 321, height: 91),
               "size.hardware32")

        let t32 = SliderMetrics.trackFrame(inflated: false, sensorHeight: 32)
        let ti32 = SliderMetrics.trackFrame(inflated: true, sensorHeight: 32)
        expect(t32 == CGRect(x: 64, y: 36.5, width: 214, height: 4)
               && ti32 == CGRect(x: 64, y: 43.5, width: 226, height: 4),
               "trackFrame.hardware32")

        let i32 = SliderMetrics.iconBox(inflated: false, sensorHeight: 32)
        let ii32 = SliderMetrics.iconBox(inflated: true, sensorHeight: 32)
        expect(i32 == CGRect(x: 16, y: 0, width: 39, height: 77)
               && ii32 == CGRect(x: 16, y: 0, width: 39, height: 91),
               "iconBox.hardware32")

        expect(abs(SliderMetrics.value(atX: 64 + 107, inflated: false, sensorHeight: 32) - 0.5) < 1e-9
               && abs(SliderMetrics.value(atX: 64 + 113, inflated: true, sensorHeight: 32) - 0.5) < 1e-9,
               "valueAtX.hardware32")
    }

    static func ticksAndKnob() {
        // tickProgress = (!inflated && enabled) ? 1 : 0.
        expect(SliderMetrics.tickProgress(inflated: false, enabled: true) == 1, "tickProgress.thinEnabled")
        expect(SliderMetrics.tickProgress(inflated: true, enabled: true) == 0, "tickProgress.inflatedEnabled")
        expect(SliderMetrics.tickProgress(inflated: false, enabled: false) == 0, "tickProgress.thinDisabled")
        expect(SliderMetrics.tickProgress(inflated: true, enabled: false) == 0, "tickProgress.inflatedDisabled")
        // 1-arg backward-compatible overload.
        expect(SliderMetrics.tickProgress(inflated: false) == 1 && SliderMetrics.tickProgress(inflated: true) == 0,
               "tickProgress.oneArgCompat")

        // showsKnob = inflated && enabled (27.3 ExpandedSlider 0x2b1ae5970..0x2b1ae59c0).
        expect(!SliderMetrics.showsKnob(inflated: false, enabled: true), "showsKnob.thinEnabled")
        expect(SliderMetrics.showsKnob(inflated: true, enabled: true), "showsKnob.inflatedEnabled")
        expect(!SliderMetrics.showsKnob(inflated: false, enabled: false), "showsKnob.thinDisabled")
        expect(!SliderMetrics.showsKnob(inflated: true, enabled: false), "showsKnob.inflatedDisabled")

        let defaultModel = SliderModel(kind: .volume, value: 0.5)
        let disabledModel = SliderModel(kind: .displayBrightness, value: 0.25, enabled: false)
        expect(defaultModel.enabled && !disabledModel.enabled, "sliderModel.enabledInit")
    }

    static func disabledAndLockedOSD() {
        let chiclets = "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"

        expect(parseOSD("showDisplayBrightness:value:max:isEnabled:", [1, 0.5, 1.0, false])
               == .disabledLevel(.displayBrightness, value: 0.5, fadeMs: 1000),
               "parseOSD.disabledDisplayBrightness")
        expect(parseOSD("showVolume:max:isEnabled:", [0.4, 1.0, false])
               == .disabledLevel(.volume, value: 0.4, fadeMs: 1000),
               "parseOSD.disabledVolume")
        expect(parseOSD("showMute:max:isEnabled:", [0.0, 1.0, 0])
               == .disabledLevel(.volume, value: 0.0, fadeMs: 1000),
               "parseOSD.disabledMute")
        expect(parseOSD(chiclets, [5, 1, 500, 1000, 5000, 10000, 1])
               == .disabledLevel(.volume, value: 0.5, fadeMs: 1000),
               "parseOSD.lockedVolumeChiclets")
        expect(parseOSD(chiclets, [1, 1, 500, 1000, 2500, 10000, 1])
               == .disabledLevel(.displayBrightness, value: 0.25, fadeMs: 1000),
               "parseOSD.lockedBrightnessChiclets")

        if SystemControls.keyboardBrightnessFailure() == nil {
            expect(parseOSD("showKeyboardBrightness:max:isEnabled:", [0.5, 1.0, 0])
                   == .disabledLevel(.keyboardBrightness, value: 0.5, fadeMs: 1000),
                   "parseOSD.disabledKeyboardBrightness")
        }

        // Disabled/locked OSD stays in-island when display is active; forwards only when no active target display.
        expect(!DisplayRouter.shouldForwardToClassicOSD("showVolume:max:isEnabled:", [0.4, 1.0, false],
                                                        activeDisplayIDs: [1], mainDisplayID: 1),
               "router.disabledVolumeInIsland")
        expect(DisplayRouter.shouldForwardToClassicOSD("showVolume:max:isEnabled:", [0.4, 1.0, false],
                                                       activeDisplayIDs: [], mainDisplayID: nil),
               "router.disabledVolumeForwardsWithoutDisplay")

        // IslandController.levelEnabled tracks enabled state and blocks dragging when disabled.
        var c = IslandController()
        expect(c.levelEnabled, "controller.levelEnabledDefaultTrue")
        expect(c.handle(.disabledLevel(.volume, value: 0.5, fadeMs: 1000), now: 10), "controller.disabledConsumed")
        expect(!c.levelEnabled && c.presentation == .level(.volume, 0.5) && c.deadline == 11,
               "controller.disabledSetsState")
        c.setDragging(true, now: 10.1)
        expect(!c.dragged(to: 0.9) && c.presentation == .level(.volume, 0.5),
               "controller.disabledBlocksDrag")

        expect(c.handle(.level(.volume, value: 0.6, fadeMs: 1000), now: 12), "controller.enabledRestores")
        expect(c.levelEnabled && c.presentation == .level(.volume, 0.6) && c.deadline == 13,
               "controller.enabledSetsState")
        c.setDragging(true, now: 12.1)
        expect(c.dragged(to: 0.8) && c.presentation == .level(.volume, 0.8),
               "controller.enabledAllowsDrag")
    }

    static func keyboardBrightnessChiclets() {
        let chiclets = "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"
        let kbdAvailable = SystemControls.keyboardBrightnessFailure() == nil
        // Verified macOS 26.6 OSDUIHelper jump table (0x10000a660 / 0x10000a8a4):
        // kBright = 11, 13, 25, 27; kBrightOff = 12, 14, 26, 28.
        for id in [11, 12, 13, 14, 25, 26, 27, 28] {
            let unlocked = parseOSD(chiclets, [id, 1, 500, 1000, 5000, 10000, 0])
            let locked = parseOSD(chiclets, [id, 1, 500, 1000, 5000, 10000, 1])
            if kbdAvailable {
                expect(unlocked == .level(.keyboardBrightness, value: 0.5, fadeMs: 1000),
                       "chiclets.kbdUnlocked.\(id)")
                expect(locked == .disabledLevel(.keyboardBrightness, value: 0.5, fadeMs: 1000),
                       "chiclets.kbdLocked.\(id)")
            } else {
                expect(unlocked == nil && locked == nil, "chiclets.kbdFailClosed.\(id)")
            }
        }
        // Unmapped ID 9 (AirportRange) stays nil.
        expect(parseOSD(chiclets, [9, 1, 500, 1000, 0, 10000, 0]) == nil, "chiclets.unknownStaysNil")
    }

    static func muteClearLogic() {
        expect(!SystemControls.shouldClearMute(forVolume: 0), "muteClear.zeroFalse")
        expect(!SystemControls.shouldClearMute(forVolume: 0.001), "muteClear.atThresholdFalse")
        expect(!SystemControls.shouldClearMute(forVolume: -0.5), "muteClear.negativeFalse")
        expect(!SystemControls.shouldClearMute(forVolume: .nan), "muteClear.nanFalse")
        expect(!SystemControls.shouldClearMute(forVolume: .infinity), "muteClear.infFalse")
        expect(SystemControls.shouldClearMute(forVolume: 0.002), "muteClear.aboveThresholdTrue")
        expect(SystemControls.shouldClearMute(forVolume: 0.5), "muteClear.midTrue")

        var wroteCount = 0
        let ok = SystemControls.clearMuteIfNeeded(
            forVolume: 0.25,
            hasProperty: { true },
            isSettable: { true },
            writeUnmute: { wroteCount += 1; return 0 }
        )
        expect(ok && wroteCount == 1, "muteClear.writesWhenAboveThresholdAndSettable")

        wroteCount = 0
        let skippedLow = SystemControls.clearMuteIfNeeded(
            forVolume: 0.0,
            hasProperty: { true },
            isSettable: { true },
            writeUnmute: { wroteCount += 1; return 0 }
        )
        expect(!skippedLow && wroteCount == 0, "muteClear.skipsAtZero")

        wroteCount = 0
        let skippedMissing = SystemControls.clearMuteIfNeeded(
            forVolume: 0.5,
            hasProperty: { false },
            isSettable: { true },
            writeUnmute: { wroteCount += 1; return 0 }
        )
        expect(!skippedMissing && wroteCount == 0, "muteClear.skipsWithoutProperty")

        wroteCount = 0
        let skippedReadOnly = SystemControls.clearMuteIfNeeded(
            forVolume: 0.5,
            hasProperty: { true },
            isSettable: { false },
            writeUnmute: { wroteCount += 1; return 0 }
        )
        expect(!skippedReadOnly && wroteCount == 0, "muteClear.skipsWhenNotSettable")

        wroteCount = 0
        let writeError = SystemControls.clearMuteIfNeeded(
            forVolume: 0.5,
            hasProperty: { true },
            isSettable: { true },
            isMuted: { true },
            writeUnmute: { wroteCount += 1; return -50 }
        )
        expect(!writeError && wroteCount == 1, "muteClear.reportsCoreAudioError")

        // Already unmuted: must NOT write kAudioDevicePropertyMute = 0 on drag ticks.
        wroteCount = 0
        var settableChecks = 0
        let skippedUnmuted = SystemControls.clearMuteIfNeeded(
            forVolume: 0.5,
            hasProperty: { true },
            isSettable: { settableChecks += 1; return true },
            isMuted: { false },
            writeUnmute: { wroteCount += 1; return 0 }
        )
        expect(!skippedUnmuted && wroteCount == 0 && settableChecks == 0, "muteClear.skipsWhenAlreadyUnmuted")

        // Simulated 60 Hz drag: writes once while muted, then 0 writes on subsequent unmuted frames.
        var deviceMuted = true
        wroteCount = 0
        for step in 1...10 {
            _ = SystemControls.clearMuteIfNeeded(
                forVolume: Double(step) * 0.1,
                hasProperty: { true },
                isSettable: { true },
                isMuted: { deviceMuted },
                writeUnmute: { wroteCount += 1; deviceMuted = false; return 0 }
            )
        }
        expect(!deviceMuted && wroteCount == 1, "muteClear.dragWritesOnlyOnceWhileMuted")
    }
}
