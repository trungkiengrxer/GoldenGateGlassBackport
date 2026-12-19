// Window-free tests for multi-display support (F3: DisplayComponent sub_100202c90, CenterHUDDisplayMetrics,
// targetDisplayID banner routing, hotplug reconciliation, LockScreenSpace multi-window, and per-display geometries).
// Physical external display visual check cannot be run here (single 1920x1080 @1x display connected -> [?]).
import AppKit
import Foundation

private var failures = 0
private func ok(_ c: Bool, _ name: String) { print(c ? "OK   display.\(name)" : "FAIL display.\(name)"); if !c { failures += 1 } }
private func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) <= eps }

@main enum DisplayTests {
    static func main() {
        _ = NSApplication.shared
        MainActor.assumeIsolated {
            styleSelectorSub100202c90()
            perDisplayMetricsAndGeometries()
            obstructionEnvelope()
            emulateOnlyMainDisplayWithMultiMonitor()
            targetDisplayBannerRoutingAndForwarding()
            multiDisplayReconcilerAndIndependentControllers()
            panelInitFromDisplayMetricsAndLockSpace()
        }
        exit(failures == 0 ? 0 : 1)
    }

    static func styleSelectorSub100202c90() {
        let mainNoHW = DisplayDescriptor(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                         scale: 1, millimeters: CGSize(width: 527, height: 296),
                                         isMain: true, hasHardwareAperture: false)
        let extNoHW = DisplayDescriptor(displayID: 2, frame: CGRect(x: 1920, y: 0, width: 2560, height: 1440),
                                        scale: 2, millimeters: CGSize(width: 597, height: 336),
                                        isMain: false, hasHardwareAperture: false)
        let extHW = DisplayDescriptor(displayID: 3, frame: CGRect(x: -1728, y: 0, width: 1728, height: 1117),
                                      scale: 2, millimeters: CGSize(width: 344, height: 222),
                                      isMain: false, hasHardwareAperture: true, hardwareEnabled: true,
                                      hardwareMaximumCornerRadius: 27)
        let disabledHW = DisplayDescriptor(displayID: 4, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                           scale: 2, millimeters: CGSize(width: 302, height: 196),
                                           isMain: true, hasHardwareAperture: true, hardwareEnabled: false)

        // centerHUD.disabled -> 2 (.none) regardless of aperture/emulate/main
        ok(DisplayComponent.style(disabled: true, emulate: true, descriptor: mainNoHW) == .none
           && DisplayComponent.style(disabled: true, emulate: true, descriptor: extHW) == .none,
           "styleSelector.disabledAlwaysNone")

        // emulate == true only creates emulated (1) on main display; secondary without aperture gets .none (2)
        ok(DisplayComponent.style(disabled: false, emulate: true, descriptor: mainNoHW) == .emulated
           && DisplayComponent.style(disabled: false, emulate: true, descriptor: extNoHW) == .none,
           "styleSelector.emulateMainOnly")

        // emulate == false -> .none (2) on non-hardware display
        ok(DisplayComponent.style(disabled: false, emulate: false, descriptor: mainNoHW) == .none,
           "styleSelector.emulateFalseNone")

        // Hardware aperture (0x40) -> .hardware (0) when enabled even on non-main, or .none (2) when flag disabled
        ok(DisplayComponent.style(disabled: false, emulate: false, descriptor: extHW) == .hardware
           && DisplayComponent.style(disabled: false, emulate: true, descriptor: disabledHW) == .none,
           "styleSelector.hardwareAperture")
    }

    static func perDisplayMetricsAndGeometries() {
        let d1 = DisplayDescriptor(displayID: 10, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                   scale: 1, millimeters: CGSize(width: 527, height: 296),
                                   isMain: true, hasHardwareAperture: false)
        let d2 = DisplayDescriptor(displayID: 20, frame: CGRect(x: -2560, y: 120, width: 2560, height: 1440),
                                   scale: 2, millimeters: CGSize(width: 597, height: 336),
                                   isMain: false, hasHardwareAperture: true, hardwareEnabled: true,
                                   hardwareMaximumCornerRadius: 27,
                                   hardwareSensorFrame: CGRect(x: -1309.5, y: 1521, width: 59, height: 32))

        let m1 = DisplayComponent.displayMetrics(emulate: true, descriptor: d1)
        let m2 = DisplayComponent.displayMetrics(emulate: true, descriptor: d2)
        ok(m1 != nil && m2 != nil, "metrics.resolvedBothHardwareAndEmulated")
        guard let m1, let m2 else { return }

        // Emulated display uses 59x34 @ 7 inset, physical 57.8x33, defaultMaximumCornerRadius = 32 (0x100202a54)
        ok(m1.style == .emulated && m1.defaultMaximumCornerRadius == 32
           && near(Double(m1.dynamicSensorFrame.width), 59) && near(Double(m1.dynamicSensorFrame.height), 34)
           && near(Double(m1.dynamicSensorFrame.midX), 960) && near(Double(m1.dynamicSensorFrame.maxY), 1073)
           && near(Double(m1.physicalSensorFrame.width), 57.8) && near(Double(m1.physicalSensorFrame.height), 33),
           "metrics.emulatedDefaults")

        // Secondary hardware display keeps its own negative frame origin, @2x pixel rounding, sensor, and radius (27)
        ok(m2.style == .hardware && m2.defaultMaximumCornerRadius == 27
           && near(Double(m2.geometry.sensor.midX), -1280)
           && near(Double(m2.geometry.sensor.height), 32)
           && m2.geometry.scale == 2 && m1.geometry.scale == 1,
           "metrics.perDisplayIndependentOriginAndScale")

        let exp1 = m1.geometry.expanded(content: CGSize(width: 240, height: 100), type: .standard, preference: .systemBanner)
        let exp2 = m2.geometry.expanded(content: CGSize(width: 240, height: 100), type: .standard, preference: .systemBanner)
        ok(near(Double(exp1.shape.cornerRadius), 32) && near(Double(exp2.shape.cornerRadius), 27)
           && near(Double(exp1.shape.frame.midX), 960) && near(Double(exp2.shape.frame.midX), -1280),
           "metrics.perDisplayExpandedCornerRadiusAndCenter")
    }

    static func emulateOnlyMainDisplayWithMultiMonitor() {
        let main = DisplayDescriptor(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                     scale: 1, millimeters: .zero, isMain: true, hasHardwareAperture: false)
        let ext = DisplayDescriptor(displayID: 2, frame: CGRect(x: 1920, y: 0, width: 3840, height: 2160),
                                    scale: 2, millimeters: .zero, isMain: false, hasHardwareAperture: false)
        let active = DisplayComponent.resolveAll([main, ext], disabled: false, emulate: true)
        ok(active.count == 1 && active.first?.displayID == 1 && active.first?.style == .emulated,
           "emulate.skipsNonMainExternalDisplay")
    }

    static func obstructionEnvelope() {
        let descriptor = DisplayDescriptor(displayID: 7, frame: CGRect(x: -1920, y: 120, width: 1920, height: 1080),
                                           scale: 2, isMain: true)
        let metrics = DisplayComponent.displayMetrics(emulate: true, descriptor: descriptor)!
        // Physical bottom is 41 pt below the display top, independent of screen origin/scale/expanded content.
        guard let obstruction = metrics.legacyObstructionRect else {
            ok(false, "obstruction.validPhysicalEnvelope")
            return
        }
        ok(near(obstruction.minX, 931.1) && obstruction.minY == 0 && near(obstruction.width, 57.8) && obstruction.height == 41,
           "obstruction.physicalEnvelopeIncludesTopGapInDisplayLocalPoints")
        ok(metrics.geometry.expanded(content: CGSize(width: 300, height: 160), type: .standard, preference: .automatic).shape.frame.height > obstruction.height,
           "obstruction.expandedContentDoesNotDefineClearance")
        let invalid = CenterHUDDisplayMetrics(style: .emulated, displayID: 7, displayFrame: descriptor.frame,
            availableFrame: descriptor.frame, dynamicSensorFrame: .zero,
            physicalSensorFrame: CGRect(x: -2000, y: 1200, width: 58, height: 33),
            defaultMaximumCornerRadius: 32, scale: 2, millimeters: .zero)
        ok(invalid.legacyObstructionRect == nil, "obstruction.rejectsSensorOutsideDisplay")
    }

    static func targetDisplayBannerRoutingAndForwarding() {
        let chiclets = "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"
        let extVol = parseTargetedOSD(chiclets, [5, 222, 500, 1000, 5000, 10000, 0])
        let zeroDisplay = parseTargetedOSD(chiclets, [5, 0, 500, 1000, 5000, 10000, 0])
        let brightnessExt = parseTargetedOSD("showDisplayBrightness:value:max:isEnabled:", [222, 0.75, 1.0, 1])

        ok(extVol?.targetDisplayID == 222 && extVol?.event == .level(.volume, value: 0.5, fadeMs: 1000),
           "routing.parseChicletsTargetDisplayID")
        ok(zeroDisplay?.targetDisplayID == nil, "routing.zeroDisplayTreatsAsUnspecified")
        ok(brightnessExt?.targetDisplayID == 222 && brightnessExt?.event == .level(.displayBrightness, value: 0.75, fadeMs: 1000),
           "routing.parseShowDisplayBrightness")

        let direct = "showDisplayBrightness:value:max:isEnabled:"
        // 27.3 SliderSystemBannerContent renders disabled/locked levels in-island on active displays (ticks & knob hidden).
        ok(!DisplayRouter.shouldForwardToClassicOSD(direct, [1, 0.75, 1.0, false], activeDisplayIDs: [1], mainDisplayID: 1),
           "routing.disabledBrightnessStaysInIslandOnActiveDisplay")
        ok(parseTargetedOSD(direct, [1, Double.nan, 1.0, true]) == nil
           && parseTargetedOSD(direct, [1, 1.0, Double.infinity, true]) == nil,
           "routing.nonFiniteBrightnessStaysNative")
        ok(parseTargetedOSD(chiclets, [5, 1, 500, 1000, 5000, 10000, 1])?.event
           == .disabledLevel(.volume, value: 0.5, fadeMs: 1000),
           "routing.lockedLevelParsesAsDisabledLevel")
        ok(parseTargetedOSD(chiclets, [5.5, 1, 500, 1000, 5000, 10000, 0]) == nil
           && parseTargetedOSD(chiclets, [5, 1, 500, 1000, Double.nan, 10000, 0]) == nil,
           "routing.invalidLevelCannotBeTruncated")
        ok(parseOSD("showLowBattery:", [Double.nan]) == nil && parseOSD("showLowBattery:", [Double.infinity]) == nil,
           "routing.nonFiniteBatteryNeverReachesPercentageConversion")

        // When only main display (1) has an island (emulate mode):
        // - event targeting 222 returns nil (must NOT show on display 1's island) and forwards to classic 26.6 OSD.
        // - event targeting 0 (nil) or 1 routes to display 1 and is suppressed from classic 26.6 OSD.
        ok(DisplayRouter.targetDisplay(requested: 222, activeDisplayIDs: [1], mainDisplayID: 1) == nil
           && DisplayRouter.targetDisplay(requested: 1, activeDisplayIDs: [1], mainDisplayID: 1) == 1
           && DisplayRouter.targetDisplay(requested: nil, activeDisplayIDs: [1], mainDisplayID: 1) == 1,
           "routing.targetDisplayMatchOrFallback")

        ok(DisplayRouter.shouldForwardToClassicOSD(chiclets, [1, 222, 500, 1000, 5000, 10000, 0],
                                                   activeDisplayIDs: [1], mainDisplayID: 1) == true
           && DisplayRouter.shouldForwardToClassicOSD(chiclets, [1, 1, 500, 1000, 5000, 10000, 0],
                                                      activeDisplayIDs: [1], mainDisplayID: 1) == false
           && DisplayRouter.shouldForwardToClassicOSD(chiclets, [5, 0, 500, 1000, 5000, 10000, 0],
                                                      activeDisplayIDs: [1], mainDisplayID: 1) == false,
           "routing.classicOSDForwardingPerTarget")

        // With 2 active hardware displays [1, 222], event for 222 goes strictly to 222!
        ok(DisplayRouter.targetDisplay(requested: 222, activeDisplayIDs: [1, 222], mainDisplayID: 1) == 222
           && DisplayRouter.shouldForwardToClassicOSD(chiclets, [1, 222, 500, 1000, 5000, 10000, 0],
                                                      activeDisplayIDs: [1, 222], mainDisplayID: 1) == false,
           "routing.multiHardwareTargetsSpecificDisplay")
    }

    static func multiDisplayReconcilerAndIndependentControllers() {
        let chiclets = "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"
        var router = MultiDisplayController(disabled: false, emulate: true)
        let d1 = DisplayDescriptor(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                   scale: 2, millimeters: CGSize(width: 302, height: 196),
                                   isMain: true, hasHardwareAperture: true, hardwareEnabled: true)
        let d2 = DisplayDescriptor(displayID: 2, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
                                   scale: 1, millimeters: CGSize(width: 527, height: 296),
                                   isMain: false, hasHardwareAperture: true, hardwareEnabled: true)

        let delta1 = router.updateDisplays([d1, d2])
        ok(Set(router.activeDisplayIDs) == Set([1, 2]) && Set(delta1.added.map(\.displayID)) == Set([1, 2]) && delta1.removed.isEmpty,
           "reconcile.initialTwoHardwareDisplays")

        // Brightness banner for display 2 only sets controller[2]; controller[1] remains clean!
        let handled = router.handleOSD(chiclets, [1, 2, 500, 1000, 8000, 10000, 0], now: 10.0)
        ok(handled == 2
           && router.controller(for: 2)?.presentation == .level(.displayBrightness, 0.8)
           && router.controller(for: 1)?.presentation == nil,
           "reconcile.bannerIsolatedToTargetController")

        // Unplug display 2 -> removes 2, keeps 1; subsequent banner for 2 is ignored cleanly.
        let delta2 = router.updateDisplays([d1])
        let afterUnplug = router.handleOSD(chiclets, [1, 2, 500, 1000, 4000, 10000, 0], now: 11.0)
        ok(router.activeDisplayIDs == [1] && delta2.removed == [2] && router.controller(for: 2) == nil && afterUnplug == nil,
           "reconcile.disconnectCleansUpDisplay")
    }

    @MainActor static func panelInitFromDisplayMetricsAndLockSpace() {
        let desc = DisplayDescriptor(displayID: 99, frame: CGRect(x: 100, y: 50, width: 1600, height: 900),
                                     scale: 2, millimeters: CGSize(width: 344, height: 194),
                                     isMain: true, hasHardwareAperture: true, hardwareEnabled: true,
                                     hardwareMaximumCornerRadius: 27,
                                     hardwareSensorFrame: CGRect(x: 870.5, y: 911, width: 59, height: 32))
        guard let metrics = DisplayComponent.displayMetrics(emulate: true, descriptor: desc) else {
            ok(false, "panel.metricsPresent")
            return
        }
        let panel = IslandPanel(displayMetrics: metrics)
        ok(near(Double(panel.geometry.sensor.midX), 900)
           && near(Double(panel.geometry.sensor.height), 32)
           && near(Double(panel.frame.midX), 900)
           && panel.geometry.scale == 2,
           "panel.usesDisplayMetricsGeometryAndOrigin")

        // LockScreenSpace supports tracking/undelegating multiple window numbers cleanly.
        let lockSpace = LockScreenSpace()
        lockSpace.undelegate(windowNumber: 1001)
        lockSpace.undelegate(windowNumber: 1002)
        ok(lockSpace.delegatedWindowCount == 0, "lockSpace.multiWindowTracking")

        // Regression: cycling Spotlight Campo states on IslandPanel must NEVER clear WindowServer's per-pixel
        // alpha click-through (toggling ignoresMouseEvents = false previously turned the entire 520x480 panel solid).
        if let screen = NSScreen.main {
            let livePanel = IslandPanel(screen: screen)
            livePanel.orderFrontRegardless()
            let spotFrame = CGRect(x: livePanel.frame.midX - 240, y: livePanel.frame.maxY - 120, width: 480, height: 86)
            livePanel.setCampoState(.active(frame: spotFrame, cornerRadius: 43))
            livePanel.setCampoState(.draggingOut(frame: spotFrame, cornerRadius: 43, dragDelta: CGSize(width: 0, height: -20)))
            livePanel.setCampoState(.dropPreview)
            livePanel.setCampoState(.idle)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            let transparentPt = NSPoint(x: livePanel.frame.midX, y: livePanel.frame.minY + 120)
            let hitWin = NSWindow.windowNumber(at: transparentPt, belowWindowWithWindowNumber: 0)
            ok(hitWin != livePanel.windowNumber,
               "panel.campoTransitionsPreserveTransparentClickThrough (win=\(livePanel.windowNumber) hit=\(hitWin))")
            livePanel.orderOut(nil)
        }
    }
}
