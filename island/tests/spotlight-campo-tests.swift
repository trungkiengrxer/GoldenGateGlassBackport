// Unit tests for Island-side SpotlightCampoRouter IPC, mitosis neck geometry, morph targets, and PID-exit cleanup.
import CoreGraphics
import Foundation

private var failures = 0

private func check(_ cond: Bool, _ name: String, _ detail: String = "") {
    if cond {
        print("OK  \(name)")
    } else {
        print("FAIL \(name)\(detail.isEmpty ? "" : " (\(detail))")")
        failures += 1
    }
}

private func runSpotlightCampoHostTests() {
    let displayFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let sensorRect = CGRect(x: 726.5, y: 941, width: 59, height: 34)
    let expectedDrop = GGSpotlightWire.dropRegion(sensorRect: sensorRect)
    let expectedDropCompat = spotlightDropRegion(sensorRect: sensorRect, displayFrame: displayFrame)
    check(expectedDrop == CGRect(x: 706.5, y: 821, width: 99, height: 154),
          "drop region matches 27.3 MenuBarAgent outset (top=0, side=-20, bottom=-120)", "\(expectedDrop)")
    check(expectedDrop == expectedDropCompat, "spotlightDropRegion forwards exact 27.3 GGSpotlightWire.dropRegion")
    check(abs(expectedDrop.midX - sensorRect.midX) < 0.01, "drop region is centered on sensor midX")
    check(expectedDrop.maxY == sensorRect.maxY && expectedDrop.maxY <= displayFrame.maxY,
          "drop region top aligns with sensor maxY inside display top bound")

    let expectedPreCollapse = GGSpotlightWire.preCollapseRegion(for: expectedDrop)
    check(expectedPreCollapse == expectedDrop.insetBy(dx: -160.0, dy: -160.0),
          "preCollapseRegion matches 27.3 MenuBarClient insetBy(-160, -160)", "\(expectedPreCollapse)")
    check(expectedPreCollapse.width == expectedDrop.width + 320.0 && expectedPreCollapse.height == expectedDrop.height + 320.0,
          "preCollapseRegion expands dropRegion by 160 pt on all four sides", "\(expectedPreCollapse)")

    var observed: [(UInt32, SpotlightCampoHostState)] = []
    var watchedPIDs: [Int32] = []
    let router = SpotlightCampoRouter(
        geometryProvider: { requested in
            let id = requested == 0 ? UInt32(1) : requested
            guard id == 1 else { return nil }
            return SpotlightCampoHostGeometry(
                displayID: 1,
                sensorRect: sensorRect,
                displayFrame: displayFrame,
                showWhenIdle: false,
                inertRect: CGRect(x: 698, y: 941, width: 116, height: 34),
                hasActiveLiveActivity: true
            )
        },
        onStateChange: { displayID, state in
            observed.append((displayID, state))
        }
    )
    router.watchPID = { watchedPIDs.append($0) }

    // 1. Query geometry for valid display
    let queryReq = SpotlightQueryRequest(displayID: 1)
    if let raw = router.handle(SpotlightCampoMessage.queryGeometry.rawValue, encodeSpotlightWire(queryReq)),
       let reply = decodeSpotlightWire(SpotlightGeometryReply.self, from: raw) {
        check(reply.ok && reply.islandAvailable && reply.displayID == 1, "queryGeometry returns available island metrics")
        check(reply.sensorRect.cgRect == sensorRect && reply.dropRegion.cgRect == expectedDrop, "queryGeometry returns exact sensor and drop rects")
        check(reply.inertRect?.cgRect == CGRect(x: 698, y: 941, width: 116, height: 34)
              && reply.hasActiveLiveActivity == true,
              "queryGeometry includes live privacy-widened inertRect and hasActiveLiveActivity alongside bare sensorRect")
    } else {
        check(false, "queryGeometry decodes cleanly")
    }

    // 2. Query geometry for unknown display fails closed cleanly
    let unknownReq = SpotlightQueryRequest(displayID: 999)
    if let raw = router.handle(SpotlightCampoMessage.queryGeometry.rawValue, encodeSpotlightWire(unknownReq)),
       let reply = decodeSpotlightWire(SpotlightGeometryReply.self, from: raw) {
        check(reply.ok && !reply.islandAvailable, "unknown display reports islandAvailable=false")
    } else {
        check(false, "unknown display query decodes cleanly")
    }

    // 3. Reject wrong protocol version cleanly
    let badReq = SpotlightQueryRequest(version: 99, displayID: 1)
    if let raw = router.handle(SpotlightCampoMessage.queryGeometry.rawValue, encodeSpotlightWire(badReq)),
       let reply = decodeSpotlightWire(SpotlightGeometryReply.self, from: raw) {
        check(!reply.ok && !reply.islandAvailable, "wrong protocol version fails closed")
    } else {
        check(false, "wrong protocol version decodes cleanly")
    }

    // 4. Full docked lifecycle: willShow -> draggingOut -> detached -> draggingIn -> redocked -> PID death -> dismissed
    let dockedFrame = SpotlightWireRect(x: 516, y: 885, width: 480, height: 90)
    let send: (SpotlightCampoPhase, SpotlightWireRect, Double, Double) -> SpotlightAckReply? = { phase, frame, dx, dy in
        let ev = SpotlightStateEvent(pid: 7777, displayID: 1, phase: phase, panelFrame: frame, cornerRadius: 45, dragDeltaX: dx, dragDeltaY: dy)
        guard let raw = router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(ev)) else { return nil }
        return decodeSpotlightWire(SpotlightAckReply.self, from: raw)
    }

    let r1 = send(.willShow, dockedFrame, 0, 0)
    check(r1?.ok == true, "willShow acknowledged")
    check(router.state(for: 1) == .active(frame: dockedFrame.cgRect, cornerRadius: 45), "willShow marks display active with cornerRadius")
    check(watchedPIDs.contains(7777), "willShow registers client PID for exit watchdog")

    let draggedFrame = SpotlightWireRect(x: 520, y: 865, width: 480, height: 90)
    let r2 = send(.draggingOut, draggedFrame, 12, -20)
    check(r2?.ok == true, "draggingOut acknowledged")
    check(router.state(for: 1) == .draggingOut(frame: draggedFrame.cgRect, cornerRadius: 45, dragDelta: CGSize(width: 12, height: -20)),
          "draggingOut transitions to distinct draggingOut mitosis state")

    let r3 = send(.detached, SpotlightWireRect(x: 516, y: 600, width: 520, height: 86), 0, 0)
    check(r3?.ok == true && router.state(for: 1) == .idle, "detached returns Island to idle immediately")

    let farFrame = SpotlightWireRect(x: 496, y: 400, width: 520, height: 86)
    let r4 = send(.draggingIn, farFrame, 0, 0)
    check(r4?.ok == true && r4?.inDropZone == false && router.state(for: 1) == .idle, "draggingIn far from Island stays idle")

    // Horizontally far off-center (midX = 1006, +250 pt from sensor midX 756) must NOT capture even though 520 pt frame overlaps sensor X.
    let offCenterFarFrame = SpotlightWireRect(x: 746, y: 880, width: 520, height: 86)
    let r4Off = send(.draggingIn, offCenterFarFrame, 0, 0)
    check(r4Off?.ok == true && r4Off?.inDropZone == false && router.state(for: 1) == .idle,
          "draggingIn far horizontally off-center stays idle (no oversized wide-panel capture)")

    // Stage 1: inside preCollapseRegion (-160 pt from dropRegion) from below -> .preCollapse, NOT inDropZone.
    let preCollapseBelow = SpotlightWireRect(x: 496, y: 650, width: 520, height: 86) // midX=756, maxY=736 in [661, 821)
    let r4PreBelow = send(.draggingIn, preCollapseBelow, 0, 0)
    check(r4PreBelow?.ok == true && r4PreBelow?.inDropZone == false && router.state(for: 1) == .preCollapse,
          "draggingIn inside preCollapseRegion below dropRegion enters preCollapse stage")

    // Stage 1: horizontally offset +100 pt (midX=856, outside 99 pt dropRegion [706.5, 805.5], inside preCollapseRegion [546.5, 965.5]).
    let preCollapseSide = SpotlightWireRect(x: 596, y: 860, width: 520, height: 86)
    let r4PreSide = send(.draggingIn, preCollapseSide, 0, 0)
    check(r4PreSide?.ok == true && r4PreSide?.inDropZone == false && router.state(for: 1) == .preCollapse,
          "draggingIn outside tight 99 pt dropRegion but inside preCollapseRegion stays preCollapse (no 320 pt drop capture)")

    // Stage 2: inside exact 27.3 dropRegion (midX=756, maxY=886 in [821, 975]).
    let inDropBelow = SpotlightWireRect(x: 496, y: 800, width: 520, height: 86)
    let r5Below = send(.draggingIn, inDropBelow, 0, 0)
    check(r5Below?.ok == true && r5Below?.inDropZone == true && router.state(for: 1) == .dropPreview,
          "draggingIn inside exact 27.3 dropRegion activates dropPreview")

    // Stage 2: pushed to screen top (midX=776 in [706.5, 805.5], maxY=986, topPillCenterY=943 in [821, 975]).
    let nearFrame = SpotlightWireRect(x: 516, y: 900, width: 520, height: 86)
    let r5 = send(.draggingIn, nearFrame, 0, 0)
    check(r5?.ok == true && r5?.inDropZone == true && router.state(for: 1) == .dropPreview,
          "draggingIn pushed to top edge centered on sensor activates dropPreview")

    let r6 = send(.redocked, dockedFrame, 0, 0)
    check(r6?.ok == true && router.state(for: 1) == .active(frame: dockedFrame.cgRect, cornerRadius: 45), "redocked re-engages active state")

    router.clientDied(pid: 7777)
    check(router.state(for: 1) == .idle, "clientDied immediately restores Island to idle")

    _ = send(.willShow, dockedFrame, 0, 0)
    let r7 = send(.dismissed, dockedFrame, 0, 0)
    check(r7?.ok == true && router.state(for: 1) == .idle, "dismissed restores Island to idle")

    check(observed.count >= 6, "onStateChange emitted transitions", "count=\(observed.count)")
    _ = send(.frameChanged, dockedFrame, 0, 0)
    check(router.state(for: 1) == .idle, "late frame cannot resurrect a dismissed panel")
    func update(_ pid: Int32, _ display: UInt32, _ phase: SpotlightCampoPhase) -> Bool {
        let event = SpotlightStateEvent(pid: pid, displayID: display, phase: phase, panelFrame: dockedFrame,
                                        cornerRadius: 45, dragDeltaX: 0, dragDeltaY: 0)
        guard let data = router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(event)) else { return false }
        return decodeSpotlightWire(SpotlightAckReply.self, from: data)?.ok == true
    }
    check(!update(7777, 99, .willShow) && router.state(for: 99) == .idle, "reject missing display")
    _ = update(8888, 1, .willShow)
    router.clientDied(pid: 7777)
    check(router.state(for: 1) != .idle, "old PID exit cannot clear new owner")
    _ = update(7777, 1, .dismissed)
    check(router.state(for: 1) != .idle, "late dismissal cannot clear new owner")
    router.clientDied(pid: 8888)
    router.watchPID = { pid in router.clientDied(pid: pid) }
    check(!update(9999, 1, .willShow) && router.state(for: 1) == .idle, "exit during watch cannot leave a dead owner")
    router.watchPID = nil
    func versioned(_ session: UInt64, _ sequence: UInt64, _ phase: SpotlightCampoPhase) -> Bool {
        let event = SpotlightStateEvent(pid: 4321, displayID: 1, phase: phase, panelFrame: dockedFrame,
                                        cornerRadius: 45, session: session, sequence: sequence)
        guard let reply = router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(event)) else { return false }
        return decodeSpotlightWire(SpotlightAckReply.self, from: reply)?.ok == true
    }
    let beforeReplacement = observed.count
    check(versioned(1, 1, .willShow) && versioned(2, 3, .willShow), "new invocation replaces old session")
    check(observed.count == beforeReplacement + 2, "same-frame new owner still receives readiness callback")
    check(!versioned(1, 4, .dismissed) && !versioned(1, 2, .willShow) && router.state(for: 1) != .idle,
          "same PID stale dismissal and delayed open cannot take over")
    check(versioned(2, 5, .dismissed) && versioned(2, 5, .dismissed) && router.state(for: 1) == .idle,
          "terminal ACK replay is idempotent")
    let lifted = SpotlightStateEvent(pid: 4321, displayID: 1, phase: .draggingIn,
                                     panelFrame: SpotlightWireRect(x: 496, y: 834, width: 520, height: 86),
                                     cornerRadius: 43, session: 3, sequence: 6)
    _ = router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(lifted))
    check(router.state(for: 1) == .preCollapse, "takeover 21 pt gap is outside docking despite legacy anchor hit")
    _ = versioned(3, 7, .willShow)
    router.removeDisplay(1)
    check(!versioned(3, 8, .frameChanged) && router.state(for: 1) == .idle, "removed display cannot be reclaimed by a frame")
    check(versioned(4, 11, .dismissed) && !versioned(4, 10, .willShow) && router.state(for: 1) == .idle,
          "terminal arriving first prevents delayed acquisition")
    check(versioned(5, 12, .willShow), "session claims before stale traffic")
    check(!versioned(5, 12, .dismissed), "same sequence as open is not a terminal replay")
    check(!versioned(4, 13, .willShow) && router.hideRequest(displayID: 1)?.hideSession == 5,
          "older invocation cannot reclaim with a newer sequence")
    check(versioned(5, 14, .dismissed), "current invocation can still close")
    check(!versioned(6, 14, .dismissed), "terminal replay must match the session")
    check(!versioned(5, 15, .draggingIn) && router.state(for: 1) == .idle, "dismissed session cannot revive a preview")
    check(versioned(6, 16, .willShow) && versioned(6, 17, .detached) && versioned(6, 18, .redocked),
          "detaching does not retire a live invocation")
    router.clientDied(pid: 4321)
    let firstClaim = UUID(), secondClaim = UUID()
    func claim(_ id: UUID, _ seq: UInt64, _ phase: SpotlightCampoPhase, frame: SpotlightWireRect = dockedFrame,
               delta: Double = 0, radius: Double = 45) -> Bool {
        let event = SpotlightStateEvent(pid: 4321, displayID: 1, phase: phase, panelFrame: frame,
                                        cornerRadius: radius, dragDeltaX: delta, session: 1, sequence: seq, releaseID: id)
        guard let reply = router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(event)) else { return false }
        return decodeSpotlightWire(SpotlightAckReply.self, from: reply)?.ok == true
    }
    check(!claim(firstClaim, 1, .willShow, frame: SpotlightWireRect(x: .nan, y: 0, width: 10, height: 10)), "invalid geometry cannot own island")
    check(!claim(firstClaim, 2, .willShow, radius: -1), "negative radius cannot own island")
    check(claim(firstClaim, 3, .willShow) && !claim(firstClaim, 4, .draggingOut, delta: .infinity), "nonfinite drag is refused")
    check(claim(firstClaim, 5, .detached) && claim(secondClaim, 6, .redocked), "same invocation can claim again after detach")
    check(!claim(firstClaim, 7, .dismissed) && router.state(for: 1) != .idle, "old release ID cannot dismiss a new claim in the same session")
    check(claim(secondClaim, 8, .dismissed, frame: SpotlightWireRect(.zero)) && router.state(for: 1) == .idle,
          "closing an empty panel releases current claim")
    router.clientDied(pid: 4321)
    let target = CGRect(x: 0, y: 0, width: 60, height: 32)
    check(GGSpotlightWire.proximity(content: target, target: target) == 1, "touching or overlapping is fully connected")
    check(GGSpotlightWire.proximity(content: target.offsetBy(dx: 72, dy: 48), target: target) == 0.5,
          "12 by 16 pt diagonal gap is exactly at the 20 pt dock boundary")
    check(GGSpotlightWire.proximity(content: target.offsetBy(dx: 0, dy: 62), target: target) == 0, "bridge ends at 30 pt")

    // 5. Option 2 Mitosis Neck Geometry (MacIslandCutoutNeckShape)
    let localSensor = CGRect(x: 230.5, y: 439, width: 59, height: 34)
    let atRest = SpotlightMitosisGeometry.neck(
        sensorRect: localSensor,
        spotlightTopPill: CGRect(x: 20, y: 383, width: 480, height: 90),
        dragDelta: .zero
    )
    check(atRest == nil, "mitosis neck is nil when dragDelta is zero")

    let smallPull = SpotlightMitosisGeometry.neck(
        sensorRect: localSensor,
        spotlightTopPill: CGRect(x: 22, y: 371, width: 480, height: 90),
        dragDelta: CGSize(width: 4, height: -12)
    )
    let deepPull = SpotlightMitosisGeometry.neck(
        sensorRect: localSensor,
        spotlightTopPill: CGRect(x: 26, y: 347, width: 480, height: 90),
        dragDelta: CGSize(width: 8, height: -36)
    )
    if let s = smallPull, let d = deepPull {
        check(s.progress > 0 && s.progress < d.progress && d.progress < 1.0,
              "mitosis neck progress increases smoothly with drag distance")
        check(d.waistWidth < s.waistWidth && d.waistWidth >= 6.0,
              "mitosis neck pinches waist smoothly as user pulls downward", "small=\(s.waistWidth) deep=\(d.waistWidth)")
        let sBox = s.path.boundingBoxOfPath
        check(sBox.maxY >= localSensor.midY && sBox.minY <= 371 + 90,
              "mitosis neck path bridges sensor pill to dragged Spotlight top pill", "\(sBox)")
    } else {
        check(false, "mitosis neck produces valid paths during pre-detach pull")
    }

    let pastThreshold = SpotlightMitosisGeometry.neck(
        sensorRect: localSensor,
        spotlightTopPill: CGRect(x: 20, y: 320, width: 480, height: 90),
        dragDelta: CGSize(width: 0, height: -52)
    )
    check(pastThreshold == nil, "mitosis neck snaps away cleanly once detach threshold (48 pt) is reached")

    // 6. Pull-down (.show) and pull-up (.hide) CampoSystemGesture tracker (27.3 >= 28 pt vertical dominance)
    var pull = SpotlightPullGestureTracker()

    // Click / stationary hold on idle Island must stay no-op.
    pull.begin(at: CGPoint(x: 260, y: 450), mode: .show)
    check(pull.update(to: CGPoint(x: 261, y: 448)) == .none && !pull.end(),
          "pullDown click/small move stays no-op")

    pull.begin(at: CGPoint(x: 260, y: 450), mode: .show, timestamp: 1)
    _ = pull.update(to: CGPoint(x: 260, y: 430), timestamp: 1.25)
    let fired = pull.update(to: CGPoint(x: 260, y: 410), timestamp: 1.3125)
    check(fired == .show && pull.pullSpeed == 320, "pull uses the last vertical sample in points per second")
    pull.reset()
    check(pull.pullSpeed == 0, "cancelled pulls cannot seed another invocation")

    // Horizontal swipe on Live Activity must not trigger Spotlight pull-down.
    pull.begin(at: CGPoint(x: 260, y: 450), mode: .show)
    check(pull.update(to: CGPoint(x: 220, y: 440)) == .none, "pullDown ignores horizontal Live Activity swipe")
    check(pull.update(to: CGPoint(x: 230, y: 422)) == .none && !pull.end(),
          "pullDown rejects diagonal drag without vertical dominance (dx=30, dy=28)")

    // Downward pull >= 28 pt triggers .show once and reports triggered on end().
    pull.begin(at: CGPoint(x: 260, y: 450), mode: .show)
    check(pull.update(to: CGPoint(x: 264, y: 423)) == .none, "pullDown below 28 pt threshold does not trigger yet")
    check(pull.update(to: CGPoint(x: 266, y: 422)) == .show, "pullDown >= 28 pt triggers .show")
    check(pull.update(to: CGPoint(x: 266, y: 390)) == .none, "pullDown triggers only once per gesture")
    check(pull.end(), "pullDown end() reports triggered=true so underlying Live Activity tap/swipe is suppressed")

    pull.begin(at: CGPoint(x: 756, y: 900), mode: .hide, timestamp: 1)
    let up = pull.update(to: CGPoint(x: 756, y: 940), timestamp: 1.125)
    check(up == .hide && pull.pullSpeed == 320, "pullUp preserves upward speed for closing")
    pull.reset()

    // Pull-up >= 28 pt when docked triggers .hide; downward detach drag does not trigger .hide.
    pull.begin(at: CGPoint(x: 756, y: 900), mode: .hide)
    check(pull.update(to: CGPoint(x: 756, y: 850)) == .none, "pullUp ignores downward drag-to-detach")
    check(pull.update(to: CGPoint(x: 800, y: 910)) == .none, "pullUp ignores horizontal drag")
    check(pull.update(to: CGPoint(x: 760, y: 928)) == .hide, "pullUp >= 28 pt triggers .hide")
    check(pull.end(), "pullUp end() reports triggered=true and resets cleanly")

    // 7. Single-shell morph backing contract: IslandPanel stays alpha == 1.0 and pinned to inertPill during .active -> .idle
    let inertRect = CGRect(x: 230.5, y: 441, width: 59, height: 32)
    let compactRestRect = CGRect(x: 160, y: 440, width: 200, height: 34)
    let activeDir = SpotlightCampoPanelPolicy.directive(
        for: .active(frame: CGRect(x: 516, y: 885, width: 480, height: 90), cornerRadius: 45),
        inertFrame: inertRect,
        inertCornerRadius: 16,
        sensorFrame: inertRect,
        restFrame: inertRect,
        restCornerRadius: 16,
        isInertZone: true,
        restKeyLineOpacity: 0
    )
    check(activeDir.alphaValue == 1.0, "active keeps IslandPanel alphaValue == 1.0 (no fade-to-zero)")
    check(activeDir.targetFrame == inertRect && activeDir.targetCornerRadius == 16 && activeDir.snapsToInert,
          "active pins IslandPanel to exact inertPill (no 480x90 ghost expansion)", "\(activeDir.targetFrame)")
    check(activeDir.forcesSensorBackingVisible && activeDir.suppressesRimAndShadow && activeDir.suppressesLiveContent && activeDir.keyLineOpacity == 0,
          "active enforces solid black sensor backing with zero rim/shadow/content leak")

    let draggingOutDir = SpotlightCampoPanelPolicy.directive(
        for: .draggingOut(frame: CGRect(x: 520, y: 865, width: 480, height: 90), cornerRadius: 45, dragDelta: CGSize(width: 4, height: -20)),
        inertFrame: inertRect,
        inertCornerRadius: 16,
        sensorFrame: inertRect,
        restFrame: compactRestRect,
        restCornerRadius: 17,
        isInertZone: false,
        restKeyLineOpacity: 1
    )
    check(draggingOutDir.alphaValue == 1.0 && draggingOutDir.targetFrame == inertRect && draggingOutDir.snapsToInert && draggingOutDir.keyLineOpacity == 0,
          "draggingOut keeps alphaValue == 1.0 at exact inertPill for mitosis neck")

    let idleInertDir = SpotlightCampoPanelPolicy.directive(
        for: .idle,
        inertFrame: inertRect,
        inertCornerRadius: 16,
        sensorFrame: inertRect,
        restFrame: inertRect,
        restCornerRadius: 16,
        isInertZone: true,
        restKeyLineOpacity: 0
    )
    check(idleInertDir.alphaValue == 1.0 && idleInertDir.targetFrame == inertRect && !idleInertDir.suppressesLiveContent,
          "idle handoff from active stays alphaValue == 1.0 at exact inertPill (0-pixel handoff)")

    let idleLiveDir = SpotlightCampoPanelPolicy.directive(
        for: .idle,
        inertFrame: inertRect,
        inertCornerRadius: 16,
        sensorFrame: inertRect,
        restFrame: compactRestRect,
        restCornerRadius: 17,
        isInertZone: false,
        restKeyLineOpacity: 1
    )
    check(idleLiveDir.alphaValue == 1.0 && idleLiveDir.targetFrame == compactRestRect && idleLiveDir.keyLineOpacity == 1 && !idleLiveDir.suppressesLiveContent,
          "idle handoff restores active Live Activity shape, content, and keyLine cleanly")

    let preCollapseDir = SpotlightCampoPanelPolicy.directive(
        for: .preCollapse,
        inertFrame: inertRect,
        inertCornerRadius: 16,
        sensorFrame: inertRect,
        restFrame: inertRect,
        restCornerRadius: 16,
        isInertZone: true,
        restKeyLineOpacity: 0
    )
    check(preCollapseDir.alphaValue == 1.0 && preCollapseDir.targetFrame == inertRect && preCollapseDir.keyLineOpacity == 0.35,
          "preCollapse preserves subtle Stage-1 response")

    let dropPreviewDir = SpotlightCampoPanelPolicy.directive(
        for: .dropPreview,
        inertFrame: inertRect,
        inertCornerRadius: 16,
        sensorFrame: inertRect,
        restFrame: inertRect,
        restCornerRadius: 16,
        isInertZone: true,
        restKeyLineOpacity: 0
    )
    check(dropPreviewDir.alphaValue == 1.0 && dropPreviewDir.targetFrame.width == inertRect.width + 14 && dropPreviewDir.targetFrame.height == inertRect.height + 2 && dropPreviewDir.keyLineOpacity == 0.75,
          "dropPreview preserves subtle Stage-2 magnetic response")

    // 8. Regression: IslandPanel screen vs window-local coordinates when campoOwnsPrimary == true (Round 9 #38/#39)
    let screenPanelFrame = CGRect(x: 700, y: 600, width: 520, height: 480)
    let screenInertRect = CGRect(x: 930.5, y: 1041, width: 59, height: 32)
    let localInertRect = SpotlightCampoPanelPolicy.windowLocalRect(fromScreen: screenInertRect, panelFrame: screenPanelFrame)
    check(localInertRect == CGRect(x: 230.5, y: 441, width: 59, height: 32),
          "render converts screen geometry.inert into window-local coordinates", "\(localInertRect)")
    check(localInertRect.minX >= 0 && localInertRect.maxX <= screenPanelFrame.width
          && localInertRect.minY >= 0 && localInertRect.maxY <= screenPanelFrame.height,
          "window-local inertPill lies strictly inside 520x480 panel bounds (never 930 pt offscreen)", "\(localInertRect)")

    let displayedWhenCampo = SpotlightCampoPanelPolicy.displayedScreenRect(
        campoOwnsPrimary: true,
        inertScreenRect: screenInertRect,
        localShownRect: localInertRect,
        panelFrame: screenPanelFrame
    )
    check(displayedWhenCampo == screenInertRect,
          "displayedShape returns exact screen geometry.inert when campoOwnsPrimary (no double +panelFrame.origin offset)", "\(displayedWhenCampo)")

    let localCompactRect = CGRect(x: 160, y: 440, width: 200, height: 34)
    let displayedWhenIdle = SpotlightCampoPanelPolicy.displayedScreenRect(
        campoOwnsPrimary: false,
        inertScreenRect: screenInertRect,
        localShownRect: localCompactRect,
        panelFrame: screenPanelFrame
    )
    check(displayedWhenIdle == CGRect(x: 860, y: 1040, width: 200, height: 34),
          "displayedShape offsets window-local shown rect back to screen coordinates when idle", "\(displayedWhenIdle)")
}

runSpotlightCampoHostTests()
if failures == 0 {
    print("TOTAL: all passed")
    exit(0)
} else {
    print("TOTAL: \(failures) failed")
    exit(1)
}
