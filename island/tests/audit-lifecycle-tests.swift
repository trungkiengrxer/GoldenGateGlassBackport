// Focused TDD regression tests for island-lifecycle audit findings:
// AUD-P0-03 (swipe-hidden auto-expand), AUD-P0-06b (multi-display rewire),
// AUD-P1-01 (screen recording tip anchor), AUD-P1-03 (Campo .dropPreview continuity),
// AUD-P1-07 (adjunct tap neutral-pill hold phase), AUD-P2-03 (dynamic display metrics).
import AppKit
import Foundation

private var failures = 0
private func ok(_ cond: Bool, _ name: String) {
    print("\(cond ? "OK  " : "FAIL") lifecycle.\(name)")
    if !cond { failures += 1 }
}

@main
enum AuditLifecycleTests {
    static func main() {
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            testSwipeHiddenAutoExpand()
            testMultiDisplayPanelRewire()
            testScreenRecordingTipAnchor()
            testCampoDropPreviewContinuity()
            testAdjunctTapPromotionPhases()
            testDynamicDisplayMetrics()
        }
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }

    // AUD-P0-03: Alarm, Shazam, FaceTime/client expand requests, and Timer must reveal from swipe.hidden when allowed.
    static func testSwipeHiddenAutoExpand() {
        var hidden = HiddenLiveActivityStack<PassiveElement>()
        var expanded: String? = nil

        // Firing alarm stays hidden when screen is dark (blackshield), but breaks through on lockedLogin (27.3 0x10000bd28) and unlocked.
        hidden.hide(.client("1/alarm"))
        ok(hidden.contains(.client("1/alarm")), "autoExpand.alarmInitiallyHidden")
        let alarmDark = applyClientAutoExpand(id: "1/alarm", trigger: .alarm, lockMode: .blackshield,
                                              hidden: &hidden, clientExpanded: &expanded)
        ok(!alarmDark && hidden.contains(.client("1/alarm")) && expanded == nil,
           "autoExpand.alarmBlockedWhenScreenDarkKeepsHidden")
        let alarmLocked = applyClientAutoExpand(id: "1/alarm", trigger: .alarm, lockMode: .lockedLogin,
                                                hidden: &hidden, clientExpanded: &expanded)
        ok(alarmLocked && !hidden.contains(.client("1/alarm")) && expanded == "1/alarm",
           "autoExpand.alarmBreaksThroughOnLockScreen")
        expanded = nil
        hidden.hide(.client("1/alarm"))
        let alarmUnlocked = applyClientAutoExpand(id: "1/alarm", trigger: .alarm, lockMode: .unlocked,
                                                  hidden: &hidden, clientExpanded: &expanded)
        ok(alarmUnlocked && !hidden.contains(.client("1/alarm")) && expanded == "1/alarm",
           "autoExpand.alarmRevealsAndExpands")

        // Shazam listening -> swipe-hidden -> match/noMatch while unlocked -> must reveal and expand.
        expanded = nil
        hidden.hide(.client("2/music-recognition"))
        let shazamLocked = applyClientAutoExpand(id: "2/music-recognition", trigger: .shazam, lockMode: .lockedLogin,
                                                 hidden: &hidden, clientExpanded: &expanded)
        ok(!shazamLocked && hidden.contains(.client("2/music-recognition")) && expanded == nil,
           "autoExpand.shazamBlockedWhenLockedKeepsHidden")
        let shazamUnlocked = applyClientAutoExpand(id: "2/music-recognition", trigger: .shazam, lockMode: .unlocked,
                                                   hidden: &hidden, clientExpanded: &expanded)
        ok(shazamUnlocked && !hidden.contains(.client("2/music-recognition")) && expanded == "2/music-recognition",
           "autoExpand.shazamRevealsAndExpands")

        // FaceTime incoming call (activities.onExpandRequest with preferredMode: .expanded) -> swipe-hidden -> reveals.
        expanded = nil
        let facetimeActivity = ClientActivity(
            token: 3, pid: 100, bundleID: "com.apple.InCallService", activityID: "facetime",
            kind: "call", priority: .high,
            surfaces: [.expanded: ActivitySurface(contextID: 0, width: 285, height: 144)],
            order: 1, showsOnLockScreen: true, allowsLockScreenExpansion: true
        )
        hidden.hide(.client(facetimeActivity.id))
        let ftUnlocked = applyClientAutoExpand(id: facetimeActivity.id, trigger: .expandRequest(facetimeActivity),
                                               lockMode: .unlocked, hidden: &hidden, clientExpanded: &expanded)
        ok(ftUnlocked && !hidden.contains(.client(facetimeActivity.id)) && expanded == facetimeActivity.id,
           "autoExpand.facetimeRevealsAndExpandsUnlocked")

        // Non-lock-screen-expandable client must NOT reveal when locked.
        expanded = nil
        let restrictedActivity = ClientActivity(
            token: 4, pid: 101, bundleID: "com.example.private", activityID: "private",
            kind: "live", priority: .standard,
            surfaces: [.expanded: ActivitySurface(contextID: 0, width: 280, height: 100)],
            order: 2, showsOnLockScreen: false, allowsLockScreenExpansion: false
        )
        hidden.hide(.client(restrictedActivity.id))
        let restrictedLocked = applyClientAutoExpand(id: restrictedActivity.id,
                                                     trigger: .expandRequest(restrictedActivity),
                                                     lockMode: .lockedLogin, hidden: &hidden, clientExpanded: &expanded)
        ok(!restrictedLocked && hidden.contains(.client(restrictedActivity.id)) && expanded == nil,
           "autoExpand.restrictedClientBlockedWhenLocked")
        let restrictedUnlocked = applyClientAutoExpand(id: restrictedActivity.id,
                                                       trigger: .expandRequest(restrictedActivity),
                                                       lockMode: .unlocked, hidden: &hidden, clientExpanded: &expanded)
        ok(restrictedUnlocked && !hidden.contains(.client(restrictedActivity.id)) && expanded == restrictedActivity.id,
           "autoExpand.restrictedClientRevealsWhenUnlocked")

        // Timer auto-expand still reveals.
        expanded = nil
        hidden.hide(.client("5/timer"))
        let timerFired = applyClientAutoExpand(id: "5/timer", trigger: .timer, lockMode: .lockedLogin,
                                               hidden: &hidden, clientExpanded: &expanded)
        ok(timerFired && !hidden.contains(.client("5/timer")) && expanded == "5/timer",
           "autoExpand.timerStillReveals")
    }

    // AUD-P0-06b: Switching main display A -> B while panel A remains connected must rewire panel A to secondary callbacks.
    @MainActor static func testMultiDisplayPanelRewire() {
        let d1 = DisplayDescriptor(displayID: 101, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                   scale: 1, millimeters: CGSize(width: 527, height: 296),
                                   isMain: true, hasHardwareAperture: true, hardwareEnabled: true)
        let d2 = DisplayDescriptor(displayID: 202, frame: CGRect(x: 1920, y: 0, width: 2560, height: 1440),
                                   scale: 2, millimeters: CGSize(width: 597, height: 336),
                                   isMain: false, hasHardwareAperture: true, hardwareEnabled: true)
        let m1 = DisplayComponent.displayMetrics(emulate: true, descriptor: d1)!
        let m2 = DisplayComponent.displayMetrics(emulate: true, descriptor: d2)!
        let panelA = IslandPanel(displayMetrics: m1)
        let panelB = IslandPanel(displayMetrics: m2)
        let panels: [CGDirectDisplayID: IslandPanel] = [101: panelA, 202: panelB]

        var primaryID: CGDirectDisplayID = 101
        var currentPanel = panelA
        var primaryDrags: [CGDirectDisplayID] = []
        var secondaryDrags: [CGDirectDisplayID] = []

        func wire(_ win: IslandPanel, _ id: CGDirectDisplayID) {
            wirePanelRoleCallbacks(
                win,
                displayID: id,
                primaryDisplayID: primaryID,
                onHover: { _ in },
                onPrimaryDirectDrag: { _, _, _, _ in primaryDrags.append(id) },
                onPrimaryPointerMove: { _ in },
                onPrimaryScrollGesture: { _, _, _, _, _, _, _, _ in },
                onSecondaryDirectDrag: { _, _, _, _ in secondaryDrags.append(id) }
            )
        }

        wire(panelA, 101)
        wire(panelB, 202)
        ok(panelA.onPointerMove != nil && panelA.onScrollGesture != nil
           && panelB.onPointerMove == nil && panelB.onScrollGesture == nil,
           "multiDisplay.initialPrimaryAAndSecondaryB")

        // Switch main display from 101 -> 202 (even when currentPanel was already updated by delta.updated before role switch).
        let previousPrimaryID = primaryID
        let previousPanel = currentPanel
        primaryID = 202
        currentPanel = panelB
        reconcilePrimaryPanelRoleSwitch(
            previousPrimaryID: previousPrimaryID,
            previousPanel: previousPanel,
            primaryDisplayID: primaryID,
            currentPanel: &currentPanel,
            panels: panels,
            wire: wire
        )

        ok(currentPanel === panelB
           && panelB.onPointerMove != nil && panelB.onScrollGesture != nil
           && panelA.onPointerMove == nil && panelA.onScrollGesture == nil,
           "multiDisplay.switchAToBDemotesPanelACallbacks")

        panelA.onDirectDrag?(.zero, .zero, .began, 0)
        panelB.onDirectDrag?(.zero, .zero, .began, 0)
        ok(secondaryDrags == [101] && primaryDrags == [202],
           "multiDisplay.dragsRouteToSecondaryAAndPrimaryB (primary=\(primaryDrags) secondary=\(secondaryDrags))")

        panelA.retireDisplay()
        panelB.retireDisplay()
    }

    // AUD-P1-01: Screen Recording tip must anchor to compact pill rect in screen coordinates (6 pt below pill), not 480 pt panel.frame.
    @MainActor static func testScreenRecordingTipAnchor() {
        let d = DisplayDescriptor(displayID: 303, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                  scale: 1, millimeters: CGSize(width: 527, height: 296),
                                  isMain: true, hasHardwareAperture: false)
        let m = DisplayComponent.displayMetrics(emulate: true, descriptor: d)!
        let panel = IslandPanel(displayMetrics: m)
        let dot = NSView(frame: CGRect(x: 0, y: 0, width: ScreenRecordingMetrics.frameSize, height: panel.geometry.sensor.height))
        panel.show(.compact(leading: dot, trailing: nil))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }

        let anchor = screenRecordingTipAnchorFrame(panel: panel)
        let tipSize = CGSize(width: 180, height: 30)
        let tipFrame = screenRecordingTipFrame(for: tipSize, anchorFrame: anchor)
        let pill = panel.displayedShape.frame
        ok(abs(anchor.minY - pill.minY) < 0.5 && abs(anchor.height - 34) < 0.5
           && anchor.minY > panel.frame.minY + 400,
           "tipAnchor.usesCompactPillNotPanelFrame (anchor=\(anchor) panel=\(panel.frame))")
        ok(abs(tipFrame.maxY - round(pill.minY - 6)) < 0.5 && abs(tipFrame.midX - round(pill.midX)) <= 1.0,
           "tipAnchor.positioned6ptBelowCompactPill (tip=\(tipFrame) pill=\(pill))")

        // When collapsing from expanded -> compact, anchor must immediately target the compact pill (not expanded height).
        let exp = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: 120))
        panel.show(.expanded(exp, size: CGSize(width: 240, height: 120), type: nil, shape: .liveActivity))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        panel.show(.compact(leading: dot, trailing: nil))
        let collapsingAnchor = screenRecordingTipAnchorFrame(panel: panel)
        ok(abs(collapsingAnchor.height - 34) < 0.5 && abs(collapsingAnchor.minY - pill.minY) < 0.5,
           "tipAnchor.usesCompactTargetWhileCollapsing (anchor=\(collapsingAnchor))")

        panel.retireDisplay()
    }

    // AUD-P1-03: Entering and exiting .dropPreview must smoothly animate fade and adjunct.fade instead of 1-frame snapping.
    @MainActor static func testCampoDropPreviewContinuity() {
        guard let screen = NSScreen.main else { ok(false, "dropPreview.noScreen"); return }
        let panel = IslandPanel(screen: screen)
        let primary = NSView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
        let adjunct = NSView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
        panel.show(.split(primary: primary, adjunct: adjunct))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        ok(primary.alphaValue > 0.98 && adjunct.alphaValue > 0.98, "dropPreview.initialSplitVisible")

        // Entering .dropPreview: after 2 frames (33 ms), both views must be smoothly fading out (not 1-frame snapped to 0).
        panel.setCampoState(.dropPreview)
        for _ in 0..<2 { panel.advance(dt: 1.0 / 60) }
        ok(primary.alphaValue > 0.05 && primary.alphaValue < 0.99
           && adjunct.alphaValue > 0.05 && adjunct.alphaValue < 0.99,
           "dropPreview.enterFadesSmoothly (p=\(primary.alphaValue) a=\(adjunct.alphaValue))")

        // After settling in .dropPreview, both must reach 0 and adjunct must finish recombining.
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        ok(primary.alphaValue < 0.01 && adjunct.alphaValue < 0.01,
           "dropPreview.settledHidesBoth (p=\(primary.alphaValue) a=\(adjunct.alphaValue))")

        // Exiting .dropPreview -> .idle: after 2 frames, both must smoothly fade back in (not 1-frame snapped to 1).
        panel.setCampoState(.idle)
        for _ in 0..<2 { panel.advance(dt: 1.0 / 60) }
        ok(primary.alphaValue > 0.01 && primary.alphaValue < 0.95
           && adjunct.alphaValue > 0.01 && adjunct.alphaValue < 0.95,
           "dropPreview.exitFadesBackSmoothly (p=\(primary.alphaValue) a=\(adjunct.alphaValue))")

        // After settling back to .idle, both must be fully restored.
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        ok(primary.alphaValue > 0.98 && adjunct.alphaValue > 0.98 && panel.displayedAdjunctShape != nil,
           "dropPreview.exitRestoresFullSplit (p=\(primary.alphaValue) a=\(adjunct.alphaValue))")

        // Transitioning .draggingOut -> .dropPreview must NOT flash hidden live content back on.
        panel.setCampoState(.active(frame: CGRect(x: 500, y: 880, width: 480, height: 90), cornerRadius: 45))
        for _ in 0..<20 { panel.advance(dt: 1.0 / 60) }
        panel.setCampoState(.draggingOut(frame: CGRect(x: 500, y: 840, width: 480, height: 90), cornerRadius: 45,
                                         dragDelta: CGSize(width: 0, height: -40)))
        panel.advance(dt: 1.0 / 60)
        panel.setCampoState(.dropPreview)
        panel.advance(dt: 1.0 / 60)
        ok(primary.alphaValue < 0.01 && adjunct.alphaValue < 0.01,
           "dropPreview.fromDraggingOutDoesNotFlash (p=\(primary.alphaValue) a=\(adjunct.alphaValue))")

        panel.retireDisplay()
    }

    // AUD-P1-07: Adjunct tap promotion per ProLED footage (5c.1 & 5c.4):
    // Phase 1: adjunct slides in & merges into neutral pill (~0..200 ms)
    // Phase 2: brief empty neutral pill hold (~70 ms)
    // Phase 3: expands & splits old primary into new adjunct
    @MainActor static func testAdjunctTapPromotionPhases() {
        guard let screen = NSScreen.main else { ok(false, "adjunctTap.noScreen"); return }
        let panel = IslandPanel(screen: screen)
        let oldPrimary = NSView(frame: CGRect(x: 0, y: 0, width: 24, height: 20))
        let tappedAdjunct = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        let expanded = NSView(frame: CGRect(x: 0, y: 0, width: 286, height: 152))

        panel.show(.split(primary: oldPrimary, adjunct: tappedAdjunct))
        for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }

        panel.show(.expanded(expanded, size: CGSize(width: 286, height: 152), type: nil, adjunct: oldPrimary),
                   throughInert: true)

        // Phase 1 (t = 100 ms, 6 frames): adjunct is sliding in / recombining, zone is inert, expanded not yet mounted.
        for _ in 0..<6 { panel.advance(dt: 1.0 / 60) }
        ok(panel.zone == .inert && expanded.superview == nil && tappedAdjunct.superview === panel.contentView,
           "adjunctTap.phase1Recombining (zone=\(panel.zone))")

        // Phase 2 (t = 233 ms, 14 frames — past 200 ms collisionProgress, inside ~70 ms neutral pill hold):
        // Must STILL hold neutral inert pill before expanding!
        for _ in 0..<8 { panel.advance(dt: 1.0 / 60) }
        let neutralW = panel.displayedShape.frame.width
        let inertW = panel.geometry.inert.frame.width
        ok(panel.zone == .inert && expanded.superview == nil && abs(neutralW - inertW) < 4.0,
           "adjunctTap.phase2NeutralHold (zone=\(panel.zone) w=\(neutralW) inertW=\(inertW))")

        // Phase 3 (t = 300 ms, 18 frames — after ~70 ms hold): expansion begins & oldPrimary buds as new adjunct.
        for _ in 0..<4 { panel.advance(dt: 1.0 / 60) }
        let expandedStarted: Bool = { if case .expanded = panel.zone { return true }; return false }()
        ok(expandedStarted && expanded.superview != nil,
           "adjunctTap.phase3ExpandsAfterNeutralHold (zone=\(panel.zone))")

        // Settled: expanded visible, oldPrimary is new adjunct, tappedAdjunct absorbed.
        for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }
        ok(expanded.alphaValue > 0.98
           && oldPrimary.superview === panel.contentView && oldPrimary.alphaValue > 0.98
           && tappedAdjunct.superview == nil
           && panel.displayedAdjunctShape != nil,
           "adjunctTap.phase3SettledWithNewAdjunct (expA=\(expanded.alphaValue) oldPrimaryA=\(oldPrimary.alphaValue))")

        panel.retireDisplay()
    }

    // AUD-P2-03: Dynamic display metrics update sensorHeight/obstruction on MusicRecognitionActivityClient and expanded IslandPanel.
    @MainActor static func testDynamicDisplayMetrics() {
        var currentSensorHeight: Double = 34
        let registry = ActivityRegistry {
            HostMetrics(compactMaxWidth: 112, compactHeight: currentSensorHeight,
                        minimalMaxWidth: 45, minimalHeight: currentSensorHeight, expandedMaxWidth: 408)
        }
        let client = MusicRecognitionActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        let snap = MusicRecognitionSnapshot(sessionID: 1, phase: .listening(startedAt: Date()))
        client.apply(snap)
        let initialLeadH = client.view(for: .compactLeading)?.frame.height ?? 0
        let initialTrailH = client.view(for: .compactTrailing)?.frame.height ?? 0
        ok(abs(initialLeadH - 34) < 0.01 && abs(initialTrailH - 34) < 0.01,
           "metrics.musicRecognitionInitialHeight34 (l=\(initialLeadH) t=\(initialTrailH))")

        let hwDesc = DisplayDescriptor(
            displayID: 55, frame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            scale: 2, millimeters: CGSize(width: 344, height: 222),
            isMain: true, hasHardwareAperture: true, hardwareEnabled: true,
            hardwareMaximumCornerRadius: 27,
            hardwareSensorFrame: CGRect(x: 834.5, y: 1078, width: 59, height: 32)
        )
        let hwMetrics = DisplayComponent.displayMetrics(emulate: true, descriptor: hwDesc)!
        currentSensorHeight = Double(hwMetrics.geometry.sensor.height)
        client.updateExpandedGeometry(hwMetrics.geometry, hasHardwareAperture: true)
        let updatedLeadH = client.view(for: .compactLeading)?.frame.height ?? 0
        let updatedTrailH = client.view(for: .compactTrailing)?.frame.height ?? 0
        let updatedSurfaceH = registry.activities.first?.surfaces[.compactLeading]?.height ?? 0
        ok(abs(updatedLeadH - 32) < 0.01 && abs(updatedTrailH - 32) < 0.01 && abs(updatedSurfaceH - 32) < 0.01,
           "metrics.musicRecognitionUpdatesSensorHeightTo32 (l=\(updatedLeadH) t=\(updatedTrailH) surface=\(updatedSurfaceH))")

        // IslandPanel.updateDisplayMetrics while .expanded must update geometry, expanded corner radius, center, view size, and adjunct.
        let d1 = DisplayDescriptor(displayID: 11, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                   scale: 1, millimeters: CGSize(width: 527, height: 296),
                                   isMain: true, hasHardwareAperture: false)
        let m1 = DisplayComponent.displayMetrics(emulate: true, descriptor: d1)!
        let panel = IslandPanel(displayMetrics: m1)
        let expView = NSView(frame: CGRect(x: 0, y: 0, width: 286, height: 152))
        let adjView = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        panel.show(.expanded(expView, size: CGSize(width: 286, height: 152), type: .standard, adjunct: adjView))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }

        var obstructionCallbacks = 0
        panel.onObstructionChange = { obstructionCallbacks += 1 }
        let d2 = DisplayDescriptor(
            displayID: 11, frame: CGRect(x: 1920, y: 0, width: 1728, height: 1117),
            scale: 2, millimeters: CGSize(width: 344, height: 222),
            isMain: true, hasHardwareAperture: true, hardwareEnabled: true,
            hardwareMaximumCornerRadius: 27,
            hardwareSensorFrame: CGRect(x: 1920 + 834.5, y: 1078, width: 59, height: 32)
        )
        let m2 = DisplayComponent.displayMetrics(emulate: true, descriptor: d2)!
        panel.updateDisplayMetrics(m2)
        ok(abs(panel.geometry.sensor.height - 32) < 0.01
           && abs(panel.displayedShape.cornerRadius - 27) < 0.01
           && abs(panel.displayedShape.frame.midX - (1920 + 864)) < 0.5
           && expView.frame.size == panel.displayedShape.frame.size
           && panel.displayedAdjunctShape.map { $0.frame.minX >= panel.displayedShape.frame.maxX + 7.5 } == true
           && obstructionCallbacks == 1,
           "metrics.expandedPanelUpdatesMetricsAndAdjunct (h=\(panel.geometry.sensor.height) r=\(panel.displayedShape.cornerRadius) midX=\(panel.displayedShape.frame.midX) adjMinX=\(panel.displayedAdjunctShape?.frame.minX ?? -1) expMaxX=\(panel.displayedShape.frame.maxX))")
        panel.retireDisplay()
    }
}
