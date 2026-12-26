// Focused regression tests for Wave 1 (panel-cursor-fixer):
// A1: ActivityRegistry.onBatch single-render coalescing (.start create/update/replace and .update).
// A2: IslandPanel.isCampoCovered vs isThroughInertPending (backward-compatible isContentCovered).
// A3: Mid-throughInert retargeting preserving collision boundary, and show(.inert) without snapping.
// A4: Same-element expanded swap stays 1.0x; explicit 0.6x responseScale applies to Leg 1, boundary, and Leg 2.
// 4B: IslandCursorHider state machine (zones, guards, idempotence, watchdog, notifications, deinit, fail-closed).
import AppKit
import Foundation

private var failures = 0
private func ok(_ cond: Bool, _ name: String) {
    print("\(cond ? "OK  " : "FAIL") transitionCursor.\(name)")
    if !cond { failures += 1 }
}

@main
enum TransitionCursorTests {
    static func main() {
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            testA1RegistryOnBatchCoalescing()
            testA2CampoCoveredVsThroughInertPending()
            testA3MidThroughInertRetargetAndInertCancel()
            testA4ExpandedResponseScaleAndThroughInertLegs()
            test4BCursorHiderStateMachine()
            let panel = makePanel()
            defer { panel.retireDisplay() }
            panel.show(.compact(leading: NSView(frame: NSRect(x: 0, y: 0, width: 64, height: 24)), trailing: nil))
            for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }
            let sensor = panel.geometry.sensor
            let wing = CGPoint(x: sensor.minX - 32, y: sensor.midY)
            ok(panel.containsHit(screenPoint: wing), "wingIsInteractive")
            panel.pointerMoved(true, at: panel.convertPoint(fromScreen: wing))
            ok(!panel.cursorContext.pointerInside, "wingDoesNotHidePointer")
            testSensorCursor()
        }
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }

    private static func makePanel(displayID: CGDirectDisplayID = 701) -> IslandPanel {
        let d = DisplayDescriptor(
            displayID: displayID,
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            scale: 1,
            millimeters: CGSize(width: 527, height: 296),
            isMain: true,
            hasHardwareAperture: false
        )
        let m = DisplayComponent.displayMetrics(emulate: true, descriptor: d)!
        return IslandPanel(displayMetrics: m)
    }

    private static func makeRegistry() -> ActivityRegistry {
        ActivityRegistry {
            HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45, minimalHeight: 34, expandedMaxWidth: 408)
        }
    }

    private static func hello(_ reg: ActivityRegistry, pid: Int32, bundleID: String) -> UInt64 {
        let req = HelloRequest(version: activityProtocolVersion, pid: pid, bundleID: bundleID)
        let data = encodeActivity(req)
        guard let replyData = reg.handle(ActivityMessage.hello.rawValue, data),
              let reply = decodeActivity(HelloReply.self, replyData) else { return 0 }
        return reply.token
    }

    private static func sampleSurfaces(ctx: UInt32) -> [String: ActivitySurface] {
        [
            ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: ctx, width: 20, height: 34),
            ActivityVariant.minimal.rawValue: ActivitySurface(contextID: ctx + 1, width: 20, height: 34),
            ActivityVariant.expanded.rawValue: ActivitySurface(contextID: ctx + 2, width: 320, height: 140)
        ]
    }

    // MARK: - A1: ActivityRegistry.onBatch single-render coalescing

    static func testA1RegistryOnBatchCoalescing() {
        // 1. With onBatch set: .start (create-new) with preferredMode: .expanded coalesces into 1 render.
        let reg = makeRegistry()
        var batchCalls = 0
        var renderCount = 0
        var dirty = false
        var expandedID: String?
        var renderedSnapshots: [(count: Int, expanded: String?)] = []

        func renderIfDirty() {
            guard dirty else { return }
            dirty = false
            renderCount += 1
            renderedSnapshots.append((reg.activities.count, expandedID))
        }

        reg.onBatch = { body in
            batchCalls += 1
            body()
            renderIfDirty()
        }
        reg.onChange = {
            dirty = true
            if reg.onBatch == nil { renderIfDirty() }
        }
        reg.onExpandRequest = { id, expand in
            expandedID = expand ? id : nil
            dirty = true
            if reg.onBatch == nil { renderIfDirty() }
        }

        let token = hello(reg, pid: 1001, bundleID: "com.test.glance")
        let startA = StartRequest(
            token: token, activityID: "auth-1", kind: "auth", priority: .standard,
            surfaces: sampleSurfaces(ctx: 10), preferredMode: .expanded
        )
        _ = reg.handle(ActivityMessage.start.rawValue, encodeActivity(startA))
        ok(batchCalls == 1 && renderCount == 1
           && renderedSnapshots.count == 1
           && renderedSnapshots[0].count == 1
           && renderedSnapshots[0].expanded == "\(token)/auth-1",
           "a1.startCreateCoalescedSingleRender (batches=\(batchCalls) renders=\(renderCount) snaps=\(renderedSnapshots))")

        // 2. .start (update-existing) with preferredMode: .expanded coalesces into 1 render.
        let startAUpdate = StartRequest(
            token: token, activityID: "auth-1", kind: "auth", priority: .standard,
            surfaces: sampleSurfaces(ctx: 20), preferredMode: .expanded
        )
        _ = reg.handle(ActivityMessage.start.rawValue, encodeActivity(startAUpdate))
        ok(batchCalls == 2 && renderCount == 2 && renderedSnapshots.last?.expanded == "\(token)/auth-1",
           "a1.startUpdateExistingCoalesced (batches=\(batchCalls) renders=\(renderCount))")

        // 3. .start (same-bundle replacement auth-1 -> auth-2) with preferredMode: .expanded coalesces into 1 render.
        // Simulate Bootstrap clearing expandedID during onChange when old ID is gone, then setting new ID in onExpandRequest.
        reg.onChange = {
            if let exp = expandedID, !reg.activities.contains(where: { $0.id == exp }) {
                expandedID = nil
            }
            dirty = true
        }
        let startB = StartRequest(
            token: token, activityID: "auth-2", kind: "auth", priority: .standard,
            surfaces: sampleSurfaces(ctx: 30), preferredMode: .expanded
        )
        _ = reg.handle(ActivityMessage.start.rawValue, encodeActivity(startB))
        ok(batchCalls == 3 && renderCount == 3 && renderedSnapshots.last?.expanded == "\(token)/auth-2",
           "a1.startReplaceSameBundleNeverRendersIntermediateCollapsed (batches=\(batchCalls) renders=\(renderCount) exp=\(String(describing: renderedSnapshots.last?.expanded)))")

        // 4. .update (surface change + preferredMode: .compact) coalesces into 1 render.
        let upd = UpdateRequest(
            token: token, activityID: "auth-2",
            surfaces: sampleSurfaces(ctx: 40), preferredMode: .compact
        )
        _ = reg.handle(ActivityMessage.update.rawValue, encodeActivity(upd))
        ok(batchCalls == 4 && renderCount == 4 && renderedSnapshots.last?.expanded == nil,
           "a1.updateCoalescedSingleRender (batches=\(batchCalls) renders=\(renderCount))")

        // 5. .update with no surface change and preferredMode == nil does not invoke onBatch or render.
        let noopUpd = UpdateRequest(
            token: token, activityID: "auth-2",
            surfaces: sampleSurfaces(ctx: 40), preferredMode: nil
        )
        _ = reg.handle(ActivityMessage.update.rawValue, encodeActivity(noopUpd))
        ok(batchCalls == 4 && renderCount == 4,
           "a1.noopUpdateSkipsBatch (batches=\(batchCalls) renders=\(renderCount))")

        // 6. When onBatch == nil, identical legacy callback order is preserved (onChange then onExpandRequest).
        let legacy = makeRegistry()
        var order: [String] = []
        legacy.onChange = { order.append("change") }
        legacy.onExpandRequest = { id, expand in order.append("expand:\(id):\(expand)") }
        let t2 = hello(legacy, pid: 1002, bundleID: "com.test.legacy")
        let legacyStart = StartRequest(
            token: t2, activityID: "a", kind: "live", priority: .standard,
            surfaces: sampleSurfaces(ctx: 50), preferredMode: .expanded
        )
        _ = legacy.handle(ActivityMessage.start.rawValue, encodeActivity(legacyStart))
        ok(order == ["change", "expand:\(t2)/a:true"],
           "a1.nilBatchPreservesLegacyOrder (order=\(order))")
    }

    // MARK: - A2: isCampoCovered vs isThroughInertPending (backward-compatible isContentCovered)

    @MainActor static func testA2CampoCoveredVsThroughInertPending() {
        let panel = makePanel(displayID: 702)
        defer { panel.retireDisplay() }

        let v1 = NSView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        let v2 = NSView(frame: CGRect(x: 0, y: 0, width: 286, height: 140))

        ok(!panel.isCampoCovered && !panel.isThroughInertPending && !panel.isContentCovered,
           "a2.idleAllFalse")

        panel.show(.compact(leading: v1, trailing: nil))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }

        // Start throughInert: pending != nil, campoState == .idle.
        panel.show(.expanded(v2, size: CGSize(width: 286, height: 140), type: .standard), throughInert: true)
        ok(!panel.isCampoCovered && panel.isThroughInertPending && panel.isContentCovered,
           "a2.throughInertNotCampoCoveredButPendingAndContentCovered")

        // Campo takeover mid-throughInert keeps isContentCovered == true while flipping isCampoCovered false -> true.
        let rect = CGRect(x: 720, y: 980, width: 480, height: 90)
        let wasCovered = panel.isContentCovered
        let wasCampo = panel.isCampoCovered
        panel.setCampoState(.active(frame: rect, cornerRadius: 45))
        ok(wasCovered && panel.isContentCovered && !wasCampo && panel.isCampoCovered && !panel.isThroughInertPending,
           "a2.campoTakeoverMidThroughInertFlipsCampoCovered")
        panel.setCampoState(.idle)
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }

        // Start & finish throughInert cleanly.
        panel.show(.compact(leading: v1, trailing: nil))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        panel.show(.expanded(v2, size: CGSize(width: 286, height: 140), type: .standard), throughInert: true)
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        ok(!panel.isCampoCovered && !panel.isThroughInertPending && !panel.isContentCovered,
           "a2.afterThroughInertAllFalse")

        // Campo active / draggingOut / dropPreview -> isCampoCovered == true.
        panel.setCampoState(.active(frame: rect, cornerRadius: 45))
        ok(panel.isCampoCovered && panel.isContentCovered && !panel.isThroughInertPending,
           "a2.campoActiveCovered")

        panel.setCampoState(.draggingOut(frame: rect, cornerRadius: 45, dragDelta: CGSize(width: 0, height: -20)))
        ok(panel.isCampoCovered && panel.isContentCovered, "a2.campoDraggingOutCovered")

        panel.setCampoState(.dropPreview)
        ok(panel.isCampoCovered && panel.isContentCovered, "a2.campoDropPreviewCovered")

        // Campo preCollapse & idle -> isCampoCovered == false.
        panel.setCampoState(.preCollapse)
        ok(!panel.isCampoCovered && !panel.isContentCovered, "a2.campoPreCollapseNotCovered")

        panel.setCampoState(.idle)
        ok(!panel.isCampoCovered && !panel.isContentCovered, "a2.campoIdleNotCovered")
    }

    // MARK: - A3: Mid-throughInert retargeting & show(.inert) without snapping

    @MainActor static func testA3MidThroughInertRetargetAndInertCancel() {
        // 1. Mid-throughInert retarget updates pending in place while preserving the running collision boundary.
        let panel = makePanel(displayID: 703)
        defer { panel.retireDisplay() }

        let v1 = NSView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        let v2 = NSView(frame: CGRect(x: 0, y: 0, width: 286, height: 140))
        let v3 = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 160))

        panel.show(.compact(leading: v1, trailing: nil))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }

        panel.show(.expanded(v2, size: CGSize(width: 286, height: 140), type: .standard), throughInert: true)
        // Advance 6 frames (~100 ms): halfway through ~200 ms Leg 1 collapse.
        for _ in 0..<6 { panel.advance(dt: 1.0 / 60) }
        ok(panel.isThroughInertPending && panel.zone == .inert && v2.superview == nil,
           "a3.retarget.midLeg1StillCollapsing")

        // Retarget to v3 while pending != nil (zone == .inert): must NOT abort Leg 1 or mount v3 immediately.
        panel.show(.expanded(v3, size: CGSize(width: 320, height: 160), type: .standard),
                   throughInert: true, responseScale: Springs.expandedReplacementResponseScale)
        ok(panel.isThroughInertPending && panel.zone == .inert && v3.superview == nil && v2.superview == nil,
           "a3.retarget.preservesInertCollapseWithoutAborting")

        // Advance 8 more frames (~133 ms, total ~233 ms > ~200 ms collisionProgress).
        // If boundary had been reset to 0, 133 ms would NOT cross ~200 ms collisionProgress!
        for _ in 0..<8 { panel.advance(dt: 1.0 / 60) }
        let isExpanded: Bool = { if case .expanded = panel.zone { return true }; return false }()
        ok(!panel.isThroughInertPending && isExpanded && v3.superview != nil && v2.superview == nil,
           "a3.retarget.boundaryPreservedAndRevealsV3 (zone=\(panel.zone) v3Mounted=\(v3.superview != nil) v2Mounted=\(v2.superview != nil))")

        // 2. show(.inert) mid-throughInert clears pending and lets active collapse finish without snapping outgoing view.
        let panel2 = makePanel(displayID: 704)
        defer { panel2.retireDisplay() }

        let c1 = NSView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        let e1 = NSView(frame: CGRect(x: 0, y: 0, width: 286, height: 140))
        panel2.show(.compact(leading: c1, trailing: nil))
        for _ in 0..<60 { panel2.advance(dt: 1.0 / 60) }

        panel2.show(.expanded(e1, size: CGSize(width: 286, height: 140), type: .standard), throughInert: true)
        for _ in 0..<3 { panel2.advance(dt: 1.0 / 60) }
        let alphaBeforeCancel = c1.alphaValue
        ok(panel2.isThroughInertPending && c1.superview != nil && alphaBeforeCancel > 0.05 && alphaBeforeCancel < 0.99,
           "a3.inertCancel.midFadeBeforeCancel (alpha=\(alphaBeforeCancel))")

        panel2.show(.inert)
        ok(!panel2.isThroughInertPending && c1.superview != nil && abs(c1.alphaValue - alphaBeforeCancel) < 0.001,
           "a3.inertCancel.clearsPendingWithoutSnappingOutgoing (superview=\(c1.superview != nil) alpha=\(c1.alphaValue))")

        for _ in 0..<120 { panel2.advance(dt: 1.0 / 60) }
        ok(panel2.zone == .inert && c1.superview == nil && e1.superview == nil && panel2.isIdle,
           "a3.inertCancel.settlesCleanlyToInert (zone=\(panel2.zone) c1=\(c1.superview != nil) e1=\(e1.superview != nil) idle=\(panel2.isIdle))")
    }

    // MARK: - A4: Same-element expanded swap stays 1.0x vs explicit 0.6x on both throughInert legs

    @MainActor static func testA4ExpandedResponseScaleAndThroughInertLegs() {
        let initialSize = CGSize(width: 286, height: 140)
        let nextSize = CGSize(width: 356, height: 200)

        // 1. Same-element expanded swap (old !== new, responseScale: nil) must stay 1.0x, NOT 0.6x.
        let actual = makePanel(displayID: 705)
        let ref1x = makePanel(displayID: 706)
        let ref06x = makePanel(displayID: 707)
        defer { actual.retireDisplay(); ref1x.retireDisplay(); ref06x.retireDisplay() }

        actual.show(.expanded(NSView(), size: initialSize, type: .standard))
        ref1x.show(.expanded(NSView(), size: initialSize, type: .standard))
        ref06x.show(.expanded(NSView(), size: initialSize, type: .standard))
        for _ in 0..<90 {
            actual.advance(dt: 1.0 / 60)
            ref1x.advance(dt: 1.0 / 60)
            ref06x.advance(dt: 1.0 / 60)
        }

        actual.show(.expanded(NSView(), size: nextSize, type: .standard))
        ref1x.show(.expanded(NSView(), size: nextSize, type: .standard), responseScale: 1.0)
        ref06x.show(.expanded(NSView(), size: nextSize, type: .standard),
                    responseScale: Springs.expandedReplacementResponseScale)

        var errVs1x = 0.0
        var widthActualAt8 = 0.0
        var width06xAt8 = 0.0
        for step in 1...30 {
            actual.advance(dt: 1.0 / 60)
            ref1x.advance(dt: 1.0 / 60)
            ref06x.advance(dt: 1.0 / 60)
            errVs1x = max(errVs1x, abs(actual.currentShape.frame.width - ref1x.currentShape.frame.width))
            if step == 8 {
                widthActualAt8 = actual.currentShape.frame.width
                width06xAt8 = ref06x.currentShape.frame.width
            }
        }
        ok(errVs1x < 0.001 && width06xAt8 > widthActualAt8 + 2.0,
           "a4.sameElementExpandedSwapUses1xNot06x (errVs1x=\(errVs1x) wActual=\(widthActualAt8) w06x=\(width06xAt8))")

        // 2. Explicit 0.6x responseScale on throughInert accelerates Leg 1, boundary tween, AND Leg 2.
        let fast = makePanel(displayID: 708)
        let normal = makePanel(displayID: 709)
        defer { fast.retireDisplay(); normal.retireDisplay() }

        fast.show(.expanded(NSView(), size: initialSize, type: .standard))
        normal.show(.expanded(NSView(), size: initialSize, type: .standard))
        for _ in 0..<90 { fast.advance(dt: 1.0 / 60); normal.advance(dt: 1.0 / 60) }

        let fastNext = NSView()
        let normalNext = NSView()
        fast.show(.expanded(fastNext, size: nextSize, type: .standard),
                  throughInert: true, responseScale: Springs.expandedReplacementResponseScale)
        normal.show(.expanded(normalNext, size: nextSize, type: .standard),
                    throughInert: true, responseScale: nil)

        // Leg 1 check at t = 50 ms (3 frames): 0.6x shrinks faster toward inert width.
        for _ in 0..<3 { fast.advance(dt: 1.0 / 60); normal.advance(dt: 1.0 / 60) }
        ok(fast.zone == .inert && normal.zone == .inert
           && fast.currentShape.frame.width < normal.currentShape.frame.width - 5.0,
           "a4.throughInertLeg1UsesExplicit06x (fastW=\(fast.currentShape.frame.width) normalW=\(normal.currentShape.frame.width))")

        // Boundary check at t = 150 ms (6 more frames = 9 total): 0.6x (~120 ms boundary) already entered Leg 2,
        // while 1.0x (~200 ms boundary) is still in Leg 1.
        for _ in 0..<6 { fast.advance(dt: 1.0 / 60); normal.advance(dt: 1.0 / 60) }
        let fastInLeg2: Bool = { if case .expanded = fast.zone { return true }; return false }()
        ok(fastInLeg2 && fastNext.superview != nil && !fast.isThroughInertPending
           && normal.zone == .inert && normalNext.superview == nil && normal.isThroughInertPending,
           "a4.throughInertBoundaryUsesExplicit06x (fastZone=\(fast.zone) normalZone=\(normal.zone))")

        // Leg 2 speed check: compare width growth 4 frames after Leg 2 begins on each panel.
        let fastLeg2StartW = fast.currentShape.frame.width
        for _ in 0..<4 { fast.advance(dt: 1.0 / 60) }
        let fastLeg2Gain = fast.currentShape.frame.width - fastLeg2StartW

        var guardTicks = 0
        while normal.isThroughInertPending && guardTicks < 30 {
            normal.advance(dt: 1.0 / 60)
            guardTicks += 1
        }
        let normalLeg2StartW = normal.currentShape.frame.width
        for _ in 0..<4 { normal.advance(dt: 1.0 / 60) }
        let normalLeg2Gain = normal.currentShape.frame.width - normalLeg2StartW

        ok(fastLeg2Gain > normalLeg2Gain + 10.0,
           "a4.throughInertLeg2UsesExplicit06x (fastGain=\(fastLeg2Gain) normalGain=\(normalLeg2Gain))")

        // 3. Updating pending target mid-throughInert with responseScale: nil preserves existing 0.6x for Leg 2.
        let retargetFast = makePanel(displayID: 710)
        defer { retargetFast.retireDisplay() }
        retargetFast.show(.expanded(NSView(), size: initialSize, type: .standard))
        for _ in 0..<90 { retargetFast.advance(dt: 1.0 / 60) }
        retargetFast.show(.expanded(NSView(), size: nextSize, type: .standard),
                          throughInert: true, responseScale: Springs.expandedReplacementResponseScale)
        for _ in 0..<3 { retargetFast.advance(dt: 1.0 / 60) }
        let updatedTarget = NSView()
        retargetFast.show(.expanded(updatedTarget, size: nextSize, type: .standard),
                          throughInert: true, responseScale: nil)
        ok(retargetFast.isThroughInertPending && retargetFast.zone == .inert && updatedTarget.superview == nil,
           "a4.midThroughInertNilScaleUpdateDoesNotAbortLeg1")
        var retargetTicks = 0
        while retargetFast.isThroughInertPending && retargetTicks < 30 {
            retargetFast.advance(dt: 1.0 / 60)
            retargetTicks += 1
        }
        let retargetLeg2StartW = retargetFast.currentShape.frame.width
        for _ in 0..<4 { retargetFast.advance(dt: 1.0 / 60) }
        let retargetLeg2Gain = retargetFast.currentShape.frame.width - retargetLeg2StartW
        ok(updatedTarget.superview != nil && retargetLeg2Gain > normalLeg2Gain + 10.0,
           "a4.midThroughInertNilScalePreserves06xLeg2 (retargetGain=\(retargetLeg2Gain) normalGain=\(normalLeg2Gain))")
    }

    @MainActor static func testSensorCursor() {
        guard let glyph = IslandCursorGlyph(.arrow) else { ok(false, "arrowAvailable"); return }
        ok(IslandCursorGlyph(.iBeam) == nil && IslandCursorGlyph(.pointingHand) == nil, "ignoreTextAndHand")
        let sensor = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1).inert
        let center = CGPoint(x: sensor.frame.midX, y: sensor.frame.midY)
        ok(glyph.contact(at: center, in: sensor) != nil, "arrowOverSensor")
        ok(glyph.contact(at: CGPoint(x: sensor.frame.minX - 2, y: center.y), in: sensor) != nil,
           "arrowBodyIntersectsBeforeHotspot")
        ok(glyph.contact(at: CGPoint(x: sensor.frame.maxX + 8, y: center.y), in: sensor) == nil, "adjunctClear")
        var motion = IslandCursorMotion()
        motion.update(contact: center, pointer: center, snap: false)
        motion.step(0.1, pointer: center)
        ok(motion.scale > 0.001 && motion.scale < 1, "shrinkInFlight")
        motion.step(0.2, pointer: center)
        ok(motion.scale == 0.001, "shrinkComplete")
        motion.update(contact: nil, pointer: center, snap: false)
        motion.step(0.01, pointer: CGPoint(x: center.x + 32, y: center.y))
        ok(abs(motion.scale - 0.5) < 0.002, "halfDistanceClamp")
        motion.step(0.01, pointer: CGPoint(x: center.x + 64, y: center.y))
        ok(motion.scale == 1, "fastExitRestoresImmediately")
        motion.update(contact: center, pointer: center, snap: true)
        ok(motion.scale == 0.001, "topEdgeSnap")
        motion.update(contact: nil, pointer: center, snap: false)
        motion.step(0.3, pointer: center)
        ok(motion.scale == 1, "stationaryExitRestores")
    }

    // MARK: - 4B: IslandCursorHider state machine, watchdog, idempotence, notifications, deinit, fail-closed

    @MainActor static func test4BCursorHiderStateMachine() {
        var hideCalls = 0
        var showCalls = 0
        var enableCalls = 0
        var pointerStillInside = true
        var watchdogForcedCount = 0
        let testNC = NotificationCenter()

        let driver = IslandCursorDriver(
            enableBackgroundCursor: { enableCalls += 1; return true },
            hideCursor: { hideCalls += 1; return true },
            showCursor: { showCalls += 1 }
        )

        let hider = IslandCursorHider(
            driver: driver,
            watchdogInterval: 0.1,
            notificationCenter: testNC,
            isPointerStillInside: { pointerStillInside },
            onWatchdogForceUnhide: { watchdogForcedCount += 1 }
        )

        // 1. Non-expanded zones hide cursor; double-hide is idempotent (strict 1:1).
        for z in [Zone.inert, Zone.compact, Zone.minimal] {
            let ctx = IslandCursorContext(
                pointerInside: true, zone: z,
                campoCoveredOrCollapsing: false, isDraggingOrPanning: false, isPanelHiddenOrIdleHidden: false
            )
            hider.update(context: ctx)
            hider.update(context: ctx) // idempotent double hide
            ok(hider.isHidden && hider.isWatchdogActive && hideCalls == 1 && showCalls == 0,
               "4b.zone\(z)HidesIdempotently (hide=\(hideCalls) show=\(showCalls))")
        }

        // 2. The expanded sensor remains active; moving onto expanded content restores the cursor.
        var expandedCtx = IslandCursorContext(
            pointerInside: true, zone: .expanded(.standard),
            campoCoveredOrCollapsing: false, isDraggingOrPanning: false, isPanelHiddenOrIdleHidden: false
        )
        hider.update(context: expandedCtx)
        ok(hider.isHidden && showCalls == 0, "4b.expandedSensorRemainsActive")
        expandedCtx.pointerInside = false
        hider.update(context: expandedCtx)
        hider.forceUnhide() // idempotent double unhide
        ok(!hider.isHidden && !hider.isWatchdogActive && hideCalls == 1 && showCalls == 1,
           "4b.expandedUnhidesAndDisarmsWatchdog (hide=\(hideCalls) show=\(showCalls))")

        // 3. Guard flags (campo, drag/pan, panel hidden, pointer exit) all block hiding & force unhide.
        let compactHover = IslandCursorContext(
            pointerInside: true, zone: .compact,
            campoCoveredOrCollapsing: false, isDraggingOrPanning: false, isPanelHiddenOrIdleHidden: false
        )
        let blockedContexts: [(String, IslandCursorContext)] = [
            ("pointerExit", IslandCursorContext(pointerInside: false, zone: .compact, campoCoveredOrCollapsing: false, isDraggingOrPanning: false, isPanelHiddenOrIdleHidden: false)),
            ("campo", IslandCursorContext(pointerInside: true, zone: .compact, campoCoveredOrCollapsing: true, isDraggingOrPanning: false, isPanelHiddenOrIdleHidden: false)),
            ("dragPan", IslandCursorContext(pointerInside: true, zone: .compact, campoCoveredOrCollapsing: false, isDraggingOrPanning: true, isPanelHiddenOrIdleHidden: false)),
            ("panelHidden", IslandCursorContext(pointerInside: true, zone: .compact, campoCoveredOrCollapsing: false, isDraggingOrPanning: false, isPanelHiddenOrIdleHidden: true))
        ]
        for (label, blocked) in blockedContexts {
            hider.update(context: compactHover)
            let wasHidden = hider.isHidden
            hider.update(context: blocked)
            ok(wasHidden && !hider.isHidden && !hider.isWatchdogActive && hideCalls == showCalls,
               "4b.guard.\(label)ForcesBalancedUnhide (hide=\(hideCalls) show=\(showCalls))")
        }

        // 4. Watchdog tick unhides immediately if pointer left the pill despite dropped mouseExited.
        pointerStillInside = true
        hider.update(context: compactHover)
        hider.checkWatchdog()
        ok(hider.isHidden && watchdogForcedCount == 0, "4b.watchdogKeepsHiddenWhileInside")
        pointerStillInside = false
        hider.checkWatchdog()
        ok(!hider.isHidden && !hider.isWatchdogActive && watchdogForcedCount == 1 && hideCalls == showCalls,
           "4b.watchdogForcesUnhideWhenPointerLeft (hide=\(hideCalls) show=\(showCalls) forced=\(watchdogForcedCount))")

        // 5. Workspace sleep & session resign notifications force immediate unhide.
        pointerStillInside = true
        for (label, name) in [
            ("willSleep", NSWorkspace.willSleepNotification),
            ("sessionResign", NSWorkspace.sessionDidResignActiveNotification)
        ] {
            hider.update(context: compactHover)
            ok(hider.isHidden, "4b.notif.\(label)HiddenBeforePost")
            testNC.post(name: name, object: nil)
            ok(!hider.isHidden && !hider.isWatchdogActive && hideCalls == showCalls,
               "4b.notif.\(label)ForcesBalancedUnhide (hide=\(hideCalls) show=\(showCalls))")
        }
        hider.invalidate()

        // 6. deinit guarantees balanced unhide even if caller forgot to unhide.
        var deinitHides = 0
        var deinitShows = 0
        do {
            let scoped = IslandCursorHider(
                driver: IslandCursorDriver(
                    enableBackgroundCursor: { true },
                    hideCursor: { deinitHides += 1; return true },
                    showCursor: { deinitShows += 1 }
                ),
                watchdogInterval: 0.1,
                notificationCenter: nil,
                isPointerStillInside: { true }
            )
            scoped.update(context: compactHover)
            ok(scoped.isHidden && deinitHides == 1 && deinitShows == 0, "4b.deinitHiddenBeforeScopeExit")
        }
        ok(deinitHides == 1 && deinitShows == 1,
           "4b.deinitForcesBalancedUnhide (hide=\(deinitHides) show=\(deinitShows))")

        // 7. Fail-closed when runtime SkyLight/CGS symbols are unavailable (no crash, stays visible).
        let failClosedDriver = IslandCursorDriver.system(displayID: 1, symbolLookup: { _, _ in nil })
        let failClosedHider = IslandCursorHider(
            driver: failClosedDriver,
            watchdogInterval: 0.1,
            notificationCenter: nil,
            isPointerStillInside: { true }
        )
        failClosedHider.update(context: compactHover)
        ok(!failClosedHider.isHidden && !failClosedHider.isWatchdogActive,
           "4b.failClosedWhenSymbolsMissingLeavesCursorVisible")

        // 8. Panel dragged(.ended): releasing outside clears stale pointer (no false hide) and click-to-expand runs
        // syncCursorHiding() after onDirectDrag (no redundant hide/show cycle).
        var panelHides = 0
        var panelShows = 0
        let offscreen = DisplayDescriptor(
            displayID: 711,
            frame: CGRect(x: -20000, y: -20000, width: 1920, height: 1080),
            scale: 1,
            millimeters: CGSize(width: 527, height: 296),
            isMain: true,
            hasHardwareAperture: false
        )
        let offscreenMetrics = DisplayComponent.displayMetrics(emulate: true, descriptor: offscreen)!
        let panelDriver = IslandCursorDriver(
            enableBackgroundCursor: { true },
            hideCursor: { panelHides += 1; return true },
            showCursor: { panelShows += 1 }
        )
        let livePanel = IslandPanel(displayMetrics: offscreenMetrics, cursorDriver: panelDriver)
        defer { livePanel.retireDisplay() }
        livePanel.orderFrontRegardless()
        let compactLead = NSView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        livePanel.show(.compact(leading: compactLead, trailing: nil))
        for _ in 0..<60 { livePanel.advance(dt: 1.0 / 60) }

        let pillCenterScreen = CGPoint(x: livePanel.displayedShape.frame.midX, y: livePanel.displayedShape.frame.midY)
        let insidePt = livePanel.convertPoint(fromScreen: pillCenterScreen)
        let outsidePt = NSPoint(x: 4, y: 4)

        var hoverEvents: [Bool] = []
        livePanel.onHover = { hoverEvents.append($0) }
        livePanel.pointerMoved(true, at: insidePt)
        ok(livePanel.pointer != nil && panelHides == 1 && panelShows == 0,
           "4b.panelHoverCompactHidesCursor (hides=\(panelHides) shows=\(panelShows))")

        livePanel.dragged(insidePt, .began, timestamp: 1.0)
        ok(panelHides == 1 && panelShows == 1,
           "4b.panelDragBeganUnhidesCursor (hides=\(panelHides) shows=\(panelShows))")
        livePanel.dragged(outsidePt, .changed, timestamp: 1.05)
        hoverEvents.removeAll()
        livePanel.dragged(outsidePt, .ended, timestamp: 1.1)
        ok(livePanel.pointer == nil && !livePanel.cursorContext.pointerInside && hoverEvents == [false]
           && panelHides == 1 && panelShows == 1,
           "4b.panelDragOutReleaseClearsPointerNoFalseHide (ptr=\(String(describing: livePanel.pointer)) hover=\(hoverEvents) hides=\(panelHides) shows=\(panelShows))")

        // Click-to-expand via onDirectDrag must not trigger a redundant hide/show cycle on .ended.
        livePanel.pointerMoved(true, at: insidePt)
        ok(panelHides == 2 && panelShows == 1,
           "4b.panelRehoverHidesCursor (hides=\(panelHides) shows=\(panelShows))")
        livePanel.onDirectDrag = { [weak livePanel] _, _, phase, _ in
            guard phase == .ended, let livePanel else { return }
            livePanel.show(.expanded(NSView(), size: CGSize(width: 286, height: 140), type: .standard))
        }
        livePanel.dragged(insidePt, .began, timestamp: 2.0)
        livePanel.dragged(insidePt, .ended, timestamp: 2.05)
        let expandedAfterClick: Bool = { if case .expanded = livePanel.zone { return true }; return false }()
        ok(expandedAfterClick && panelHides == 2 && panelShows == 2,
           "4b.panelClickToExpandNoRedundantHideShow (zone=\(livePanel.zone) hides=\(panelHides) shows=\(panelShows))")
        for _ in 0..<90 { livePanel.advance(dt: 1.0 / 60) }
        livePanel.reduceMotion = true
        let sensor = livePanel.geometry.sensor
        let center = livePanel.convertPoint(fromScreen: CGPoint(x: sensor.midX, y: sensor.midY))
        livePanel.pointerMoved(true, at: center)
        ok(livePanel.cursorHider.isHidden && livePanel.cursorHider.motion.scale == 0.001, "expandedSensorReducedMotion")
        livePanel.pointerMoved(true, at: CGPoint(x: center.x, y: center.y - 70))
        ok(!livePanel.cursorHider.isHidden && livePanel.pointer != nil, "expandedContentKeepsHover")
        livePanel.pointerMoved(true, at: center)
        livePanel.isCursorCaptureActive = { true }
        livePanel.cursorHider.checkWatchdog()
        ok(!livePanel.cursorHider.isHidden && panelShows == panelHides && livePanel.pointer != nil, "captureRestoresWithoutHoverExit")
        livePanel.isCursorCaptureActive = { false }
        livePanel.show(.compact(leading: NSView(frame: CGRect(x: 0, y: 0, width: 64, height: 24)), trailing: nil))
        livePanel.advance(dt: 1.0 / 60)
        livePanel.pointerMoved(true, at: CGPoint(x: center.x - 60, y: center.y))
        ok(!livePanel.cursorHider.isHidden && livePanel.pointer != nil && panelShows == panelHides, "compactWingKeepsHover")
    }
}
