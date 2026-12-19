// Window-free tests for macOS 27.3 OSD HUD parity: dynamic sensorHeight, tickProgress/showsKnob,
// capsule thumb rendering, one-way isInflated latch, didMoveMouse guard, disabled/locked OSD parsing
// & IslandController.levelEnabled, classic keyboard brightness chiclets, and CoreAudio mute-clear logic.
import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import SwiftUI

private var failures = 0
private var checks = 0

private func expect(_ condition: Bool, _ name: String) {
    checks += 1
    print("\(condition ? "OK  " : "FAIL") osd-hud.\(name)")
    if !condition { failures += 1 }
}

@main enum OSDHUDTests {
    @MainActor static func main() {
        sensorHeightMetrics()
        ticksAndKnob()
        capsuleThumbRendering()
        sliderOneWayInflateLatch()
        sliderDidMoveMouseGuard()
        disabledAndLockedOSD()
        keyboardBrightnessChiclets()
        muteClearLogic()
        inflateTrackStability60fps()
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

        // Capsule thumb proportions & frame (18 x 14 pt inside 18 pt inflated row, horizontal pill w > h).
        expect(SliderMetrics.knobSize == CGSize(width: 18, height: 14)
               && SliderMetrics.knobSize.width > SliderMetrics.knobSize.height
               && SliderMetrics.knobSize.height < SliderMetrics.inflatedRowHeight,
               "knobSize.horizontalCapsuleFitsRow")
        let trackW = SliderMetrics.trackFrame(inflated: true).width
        let k0 = SliderMetrics.knobFrame(value: 0, trackWidth: trackW)
        let kMid = SliderMetrics.knobFrame(value: 0.5, trackWidth: trackW)
        let k1 = SliderMetrics.knobFrame(value: 1, trackWidth: trackW)
        expect(k0.minX == 0 && abs(kMid.midX - trackW / 2) < 1e-9 && abs(k1.maxX - trackW) < 1e-9
               && abs(kMid.midY - SliderMetrics.trackHeight / 2) < 1e-9,
               "knobFrame.boundsAndCentering")
    }

    @MainActor static func capsuleThumbRendering() {
        let scale: CGFloat = 4
        func renderRGBA(_ model: SliderModel) -> (rgba: [UInt8], w: Int, h: Int)? {
            let size = SliderMetrics.size(inflated: model.inflated)
            let renderer = ImageRenderer(
                content: SliderView(model: model)
                    .frame(width: size.width, height: size.height)
                    .background(Color.black)
                    .environment(\.layoutDirection, .leftToRight)
            )
            renderer.scale = scale
            guard let cgImage = renderer.cgImage else { return nil }
            let w = cgImage.width, h = cgImage.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return (rgba, w, h)
        }

        // Measure bright pixels in the track horizontal band strictly outside the 4 pt track height
        // (|y - midY| > 3 pt -> > 12 px at 4x), plus full knob bounding box around track center.
        func knobBoundsOutsideTrack(_ img: (rgba: [UInt8], w: Int, h: Int), inflated: Bool) -> CGRect? {
            let track = SliderMetrics.trackFrame(inflated: inflated)
            let x0 = Int(floor(track.minX * scale))
            let x1 = Int(ceil(track.maxX * scale))
            let midY = CGFloat(img.h) / 2
            var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
            for y in 0..<img.h {
                // Exclude the 4 pt track (+1 pt AA margin) so only thumb pixels above/below track count.
                if abs(CGFloat(y) + 0.5 - midY) <= 3.0 * scale { continue }
                let row = y * img.w * 4
                for x in max(0, x0)..<min(img.w, x1) {
                    let i = row + x * 4
                    if img.rgba[i] > 180 && img.rgba[i + 1] > 180 && img.rgba[i + 2] > 180 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
            guard minX <= maxX, minY <= maxY else { return nil }
            // Also measure full horizontal extent of the knob at the vertical midline (for accurate capsule width),
            // scanning along a row inside the knob's straight/curved side just outside the 4 pt track (midY - 3.5 pt).
            let probeY = Int(round(midY - 3.5 * scale))
            if probeY >= 0 && probeY < img.h {
                let row = probeY * img.w * 4
                for x in max(0, x0)..<min(img.w, x1) {
                    let i = row + x * 4
                    if img.rgba[i] > 180 && img.rgba[i + 1] > 180 && img.rgba[i + 2] > 180 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                    }
                }
            }
            // Measure full width at track midline around the knob center (where right side is dim tertiary track).
            let midRow = Int(round(midY))
            let knobCenterX = (minX + maxX) / 2
            var rightEdge = maxX
            if midRow >= 0 && midRow < img.h {
                let row = midRow * img.w * 4
                for x in knobCenterX..<min(img.w, x1) {
                    let i = row + x * 4
                    if img.rgba[i] > 180 && img.rgba[i + 1] > 180 && img.rgba[i + 2] > 180 {
                        rightEdge = x
                    } else {
                        break
                    }
                }
            }
            let halfWidth = CGFloat(rightEdge - knobCenterX)
            let fullWidth = (halfWidth * 2 + 1) / scale
            let fullHeight = CGFloat(maxY - minY + 1) / scale
            return CGRect(x: CGFloat(knobCenterX) / scale - fullWidth / 2,
                          y: CGFloat(minY) / scale,
                          width: fullWidth,
                          height: fullHeight)
        }

        // Inflated + enabled -> horizontal capsule thumb rendered (~18 x 14 pt, width > height, NOT 16x16 circle).
        let inflatedModel = SliderModel(kind: .volume, value: 0.5, enabled: true)
        inflatedModel.inflated = true
        if let img = renderRGBA(inflatedModel), let rect = knobBoundsOutsideTrack(img, inflated: true) {
            expect(rect.width >= 16.5 && rect.width <= 19.5
                   && rect.height >= 12.5 && rect.height <= 15.0
                   && (rect.width - rect.height) >= 3.0,
                   "capsuleThumb.renderedHorizontalCapsule actual=\(String(format: "%.2fx%.2f", rect.width, rect.height))")
        } else {
            expect(false, "capsuleThumb.renderedHorizontalCapsule")
        }

        // Uninflated + enabled -> thumb hidden.
        let thinModel = SliderModel(kind: .volume, value: 0.5, enabled: true)
        if let img = renderRGBA(thinModel) {
            expect(knobBoundsOutsideTrack(img, inflated: false) == nil, "capsuleThumb.hiddenWhenUninflated")
        } else {
            expect(false, "capsuleThumb.hiddenWhenUninflated")
        }

        // Inflated + disabled -> thumb hidden.
        let disabledInflatedModel = SliderModel(kind: .volume, value: 0.5, enabled: false)
        disabledInflatedModel.inflated = true
        if let img = renderRGBA(disabledInflatedModel) {
            expect(knobBoundsOutsideTrack(img, inflated: true) == nil, "capsuleThumb.hiddenWhenDisabled")
        } else {
            expect(false, "capsuleThumb.hiddenWhenDisabled")
        }
    }

    static func sliderOneWayInflateLatch() {
        var controller = IslandController()
        expect(controller.handle(.level(.volume, value: 0.5, fadeMs: 1000), now: 10.0), "latch.startSession")
        let model = SliderModel(kind: .volume, value: 0.5)
        var hover = SliderHoverState(initialMouseLocation: CGPoint(x: 500, y: 900))
        expect(!model.inflated && !hover.inflated && controller.nextDeadline == 11.0, "latch.initialUninflated")

        // Hover enter with moved cursor -> latches inflated = true and pauses auto-dismiss.
        let enter = hover.apply(inside: true, mouseLocation: CGPoint(x: 520, y: 900), model: model, controller: &controller, now: 10.2)
        expect(enter == SliderHoverUpdate(isCursorOverContent: true, inflated: true, didInflate: true)
               && model.inflated && controller.nextDeadline == nil,
               "latch.hoverEnterInflatesAndHolds")

        // Subsequent pointer movement while inside -> stays inflated, does NOT re-trigger reshape.
        let move = hover.apply(inside: true, mouseLocation: CGPoint(x: 530, y: 900), model: model, controller: &controller, now: 10.3)
        expect(move == SliderHoverUpdate(isCursorOverContent: true, inflated: true, didInflate: false)
               && model.inflated && controller.nextDeadline == nil,
               "latch.moveInsideDoesNotReshapeAgain")

        // Hover exit -> stays inflated (one-way latch!) while releasing hover hold to 0.5 s dismiss deadline.
        let exit = hover.apply(inside: false, mouseLocation: CGPoint(x: 700, y: 700), model: model, controller: &controller, now: 10.4)
        expect(exit == SliderHoverUpdate(isCursorOverContent: false, inflated: true, didInflate: false)
               && model.inflated
               && controller.nextDeadline == 10.4 + IslandController.idleAfterInteraction,
               "latch.hoverExitStaysInflatedAndReleasesHoldTimer")

        // Re-entering before dismiss holds again without re-inflating.
        let reenter = hover.apply(inside: true, mouseLocation: CGPoint(x: 525, y: 900), model: model, controller: &controller, now: 10.6)
        expect(reenter == SliderHoverUpdate(isCursorOverContent: true, inflated: true, didInflate: false)
               && model.inflated && controller.nextDeadline == nil,
               "latch.reenterHoldsWithoutReshape")

        // Exit again and let 0.5 s timer dismiss; fresh session starts with inflated == false.
        _ = hover.apply(inside: false, mouseLocation: CGPoint(x: 700, y: 700), model: model, controller: &controller, now: 10.7)
        controller.tick(now: 11.21)
        expect(controller.presentation == nil, "latch.dismissesAfterHoldRelease")

        let freshModel = SliderModel(kind: .volume, value: 0.5)
        let freshHover = SliderHoverState(initialMouseLocation: CGPoint(x: 525, y: 900))
        expect(!freshModel.inflated && !freshHover.inflated, "latch.freshSessionStartsUninflated")
    }

    static func sliderDidMoveMouseGuard() {
        let parked = CGPoint(x: 600, y: 950)
        var controller = IslandController()
        _ = controller.handle(.level(.displayBrightness, value: 0.5, fadeMs: 1000), now: 30.0)
        let model = SliderModel(kind: .displayBrightness, value: 0.5)
        var hover = SliderHoverState(initialMouseLocation: parked)

        // Cursor parked inside pill at banner appear -> must NOT inflate or pause auto-dismiss.
        let onEnterParked = hover.apply(inside: true, mouseLocation: parked, model: model, controller: &controller, now: 30.05)
        expect(onEnterParked == SliderHoverUpdate(isCursorOverContent: false, inflated: false, didInflate: false)
               && !model.inflated && controller.nextDeadline == 31.0,
               "didMoveMouse.parkedCursorDoesNotInflate")

        // Repeated callback with same parked location still ignored.
        let stillParked = hover.apply(inside: true, mouseLocation: parked, model: model, controller: &controller, now: 30.1)
        expect(stillParked == SliderHoverUpdate(isCursorOverContent: false, inflated: false, didInflate: false)
               && !model.inflated && controller.nextDeadline == 31.0,
               "didMoveMouse.stillParkedIgnored")

        // Moving by even 1 pt horizontally while inside inflates immediately and holds banner open.
        let moved1ptX = hover.apply(inside: true, mouseLocation: CGPoint(x: parked.x + 1, y: parked.y),
                                    model: model, controller: &controller, now: 30.2)
        expect(moved1ptX == SliderHoverUpdate(isCursorOverContent: true, inflated: true, didInflate: true)
               && model.inflated && controller.nextDeadline == nil,
               "didMoveMouse.move1ptXInflatesImmediately")

        // Moving by 1 pt vertically on a fresh session also inflates immediately.
        var c2 = IslandController()
        _ = c2.handle(.level(.volume, value: 0.4, fadeMs: 1000), now: 40.0)
        let m2 = SliderModel(kind: .volume, value: 0.4)
        var h2 = SliderHoverState(initialMouseLocation: parked)
        let moved1ptY = h2.apply(inside: true, mouseLocation: CGPoint(x: parked.x, y: parked.y + 1),
                                 model: m2, controller: &c2, now: 40.1)
        expect(moved1ptY == SliderHoverUpdate(isCursorOverContent: true, inflated: true, didInflate: true)
               && m2.inflated && c2.nextDeadline == nil,
               "didMoveMouse.move1ptYInflatesImmediately")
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

    @MainActor static func inflateTrackStability60fps() {
        // 1x display metrics (1920x1080 @ 1x, sensorHeight = 34 -> 79 -> 93 pt expanded slider).
        let desc = DisplayDescriptor(
            displayID: 777,
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            scale: 1,
            millimeters: CGSize(width: 527, height: 296),
            isMain: true,
            hasHardwareAperture: false
        )
        let metrics = DisplayComponent.displayMetrics(emulate: true, descriptor: desc)!
        let geometry = metrics.geometry
        let dt = 1.0 / 60.0
        let c = Springs.contentInteraction

        // Part A: Production IslandPanel.place pixel-rounding & top-anchor contract during reshape(79 -> 93).
        let panel = IslandPanel(displayMetrics: metrics)
        let panelModel = SliderModel(kind: .displayBrightness, value: 0.5)
        let panelHost = hosted(SliderView(model: panelModel), size: SliderMetrics.size(inflated: false))
        panel.show(.expanded(panelHost, size: SliderMetrics.size(inflated: false), type: nil, shape: .systemBanner))
        for _ in 0..<180 where !panel.isIdle { panel.advance(dt: dt) }
        let settledTopY = panelHost.frame.maxY

        panelModel.inflated = true
        panel.reshape(expanded: SliderMetrics.size(inflated: true))
        var panelH: [Double] = []
        var panelHostFrames: [CGRect] = []
        var panelTopDriftMax: CGFloat = 0
        var panelAllIntegerSizes = true
        for f in 1...55 {
            panel.advance(dt: dt)
            let h = Double(panel.currentShape.frame.height)
            let hf = panelHost.frame
            panelH.append(h)
            panelHostFrames.append(hf)
            panelTopDriftMax = max(panelTopDriftMax, abs(hf.maxY - settledTopY))
            if hf.width != hf.width.rounded() || hf.height != hf.height.rounded() {
                panelAllIntegerSizes = false
            }
            if f >= 50 && panel.isIdle { break }
        }
        panel.retireDisplay()

        // IslandAnimator.step checks settled() after stepping all 5 springs, so the frame before settlement
        // holds ~92.999 (< 93.0) and the settlement frame (t = 49/60 = 0.817 s) snaps to exact 93.0.
        let settleIndex = panelH.firstIndex(where: { abs($0 - 93.0) < 1e-9 }) ?? -1
        let hasSettle = settleIndex >= 48 && settleIndex < panelH.count
        expect(hasSettle
               && abs(panelH[0] - 78.5122) < 0.02
               && abs(panelH[1] - 79.0017) < 0.02
               && panelH[settleIndex - 1] > 92.99 && panelH[settleIndex - 1] < 93.0
               && abs(panelH[settleIndex] - 93.0) < 1e-9,
               "inflate60fps.panelSpringMilestones fr1=\(panelH.first ?? -1) fr2=\(panelH.dropFirst().first ?? -1) settleFrame=\(settleIndex + 1) preSettle=\(hasSettle ? panelH[settleIndex - 1] : -1)")
        let preSettleFrame = hasSettle ? panelHostFrames[settleIndex - 1] : .zero
        let settleFrame = hasSettle ? panelHostFrames[settleIndex] : .zero
        let settleDX = abs(settleFrame.origin.x - preSettleFrame.origin.x)
        let settleDY = abs(settleFrame.origin.y - preSettleFrame.origin.y)
        expect(hasSettle
               && panelAllIntegerSizes
               && panelTopDriftMax < 1e-9
               && panelHostFrames[0].size == CGSize(width: 309, height: 79)
               && panelHostFrames[1].size == CGSize(width: 309, height: 79)
               && preSettleFrame.size == settleFrame.size
               && settleDX < 1e-9 && settleDY < 1e-9,
               "inflate60fps.panelPlacePixelRoundedTopAnchoredNoSettlementSnap dx=\(settleDX) dy=\(settleDY) size=\(settleFrame.size)")

        // Part B: 1x-scale 60 fps NSHostingView + SliderView + FluidSpring rendered track centroid test.
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let canvasW = 520, canvasH = 480
        let midX: CGFloat = 260, topY: CGFloat = 473
        let container = NSView(frame: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        container.wantsLayer = true
        let front = NSView(frame: container.bounds)
        front.wantsLayer = true
        front.layer?.contentsScale = 1
        container.addSubview(front)

        let model = SliderModel(kind: .displayBrightness, value: 0.5)
        let host = NSHostingView(rootView: SliderView(model: model).environment(\.displayScale, 1))
        host.wantsLayer = true
        host.layer?.contentsScale = 1
        host.frame = CGRect(x: midX - 309.0 / 2, y: topY - 79, width: 309, height: 79)
        front.addSubview(host)

        let win = NSWindow(contentRect: container.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = container
        host.layoutSubtreeIfNeeded()
        CATransaction.flush()

        func measureTrackCentroid() -> Double {
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let cs = CGColorSpaceCreateDeviceRGB()
            var buf = [UInt8](repeating: 0, count: canvasW * canvasH * 4)
            buf.withUnsafeMutableBytes { ptr in
                guard let ctx = CGContext(data: ptr.baseAddress, width: canvasW, height: canvasH,
                                          bitsPerComponent: 8, bytesPerRow: canvasW * 4, space: cs,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let layer = front.layer else { return }
                layer.render(in: ctx)
            }
            var wsum = 0.0, ysum = 0.0
            for yScreen in 40...60 {
                let off = (yScreen * canvasW + 186) * 4
                let l = Int(buf[off])
                if l > 0 { wsum += Double(l); ysum += Double(yScreen * l) }
            }
            return wsum > 0 ? ysum / wsum : -1
        }

        let preCent = measureTrackCentroid()
        model.inflated = true
        var sh = FluidSpring(value: 79.0, velocity: 0)
        var sw = FluidSpring(value: 309.0, velocity: 0)
        var heights: [Double] = []
        var centroids: [Double] = []
        var minStepDelta = Double.greatestFiniteMagnitude
        var prevCent = preCent

        for f in 1...55 {
            if f > 1 { RunLoop.current.run(until: Date(timeIntervalSinceNow: dt)) }
            if sh.settled(target: 93.0) && sw.settled(target: 321.0) {
                sh = FluidSpring(value: 93.0, velocity: 0)
                sw = FluidSpring(value: 321.0, velocity: 0)
            } else {
                sh.step(to: 93.0, response: c.response, damping: c.damping, dt: dt, impulse: c.retargetImpulse)
                sw.step(to: 321.0, response: c.response, damping: c.damping, dt: dt, impulse: c.retargetImpulse)
            }
            let rw = geometry.roundPx(CGFloat(sw.value))
            let rh = geometry.roundPx(CGFloat(sh.value))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.setFrameSize(CGSize(width: rw, height: rh))
            host.setFrameOrigin(CGPoint(x: midX - rw / 2, y: topY - rh))
            CATransaction.commit()

            let cent = measureTrackCentroid()
            heights.append(sh.value)
            centroids.append(cent)
            minStepDelta = min(minStepDelta, cent - prevCent)
            prevCent = cent
            if sh.value == 93.0 { break }
        }
        win.orderOut(nil)

        let has50Frames = heights.count >= 50 && centroids.count >= 50
        let fr1DipOK = has50Frames && abs(heights[0] - 78.5122) < 0.02
        let fr2RecoverOK = has50Frames && abs(heights[1] - 79.0017) < 0.02
        let fr49To50SettleOK = has50Frames && heights[48] > 92.99 && heights[48] < 93.0 && abs(heights[49] - 93.0) < 1e-9
        expect(fr1DipOK && fr2RecoverOK && fr49To50SettleOK,
               "inflate60fps.springTrajectory fr1=\(heights.first ?? -1) fr2=\(heights.dropFirst().first ?? -1) count=\(heights.count)")

        // 1. Zero hover-start downward jump before growth (fr1 & fr2 stay at pre centroid).
        let noHoverStartJump = has50Frames
            && preCent > 0
            && abs(centroids[0] - preCent) < 1e-6
            && abs(centroids[1] - preCent) < 1e-6
        expect(noHoverStartJump,
               "inflate60fps.zeroHoverStartDownwardJump pre=\(preCent) fr1=\(centroids.first ?? -1) fr2=\(centroids.dropFirst().first ?? -1)")

        // 2. Monotonic non-decreasing track centroid (zero mid-growth upward reversal) and full +7 px travel.
        let monotonicOK = has50Frames
            && minStepDelta >= -1e-6
            && abs((centroids.last! - preCent) - 7.0) < 0.05
        expect(monotonicOK,
               "inflate60fps.monotonicTrackCentroid minDelta=\(minStepDelta) travel=\((centroids.last ?? 0) - preCent)")

        // 3. Zero late settlement snap (delta == 0 at fr49 -> fr50, t = 0.817 s).
        let settleDelta = has50Frames ? abs(centroids[49] - centroids[48]) : -1
        expect(has50Frames && settleDelta == 0,
               "inflate60fps.zeroLateSettlementSnap fr49=\(has50Frames ? centroids[48] : -1) fr50=\(has50Frames ? centroids[49] : -1) delta=\(settleDelta)")
    }
}
