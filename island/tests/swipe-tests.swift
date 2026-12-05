// Window-free tests for IslandPanel interaction hooks and horizontal swipe (F2, macOS 27.3 CenterHUD pan/hide/reveal).
// Own executable (@main) compiled against island/Sources/*.swift.
import AppKit
import Foundation

private var failures = 0
private func ok(_ c: Bool, _ name: String) { print(c ? "OK   swipe.\(name)" : "FAIL swipe.\(name)"); if !c { failures += 1 } }
private func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) <= eps }

@main enum SwipeTests {
    static func main() {
        _ = NSApplication.shared
        MainActor.assumeIsolated {
            hooksPointerAndScroll()
            panMetricsConstantsAndRubberBand()
            panTrackerThresholdsAndDirections()
            panLayoutPrimaryAndAdjunct()
            hiddenStackAndPanCapabilities()
            swipeStateTransitionsCompactSplitLockAndDisambiguation()
            panelPanTrackingSettleAndHiddenIdleHitTest()
            longPressClickReleaseSplitAndOutsideDismissal()
        }
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor static func hooksPointerAndScroll() {
        guard let screen = NSScreen.main else {
            ok(false, "hooks.noMainScreen")
            return
        }
        let panel = IslandPanel(screen: screen)
        // Install a compact view (width 160, height 34, unflipped NSView).
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 160, height: 34))
        panel.show(.compact(leading: view, trailing: nil))
        // Settle the panel so render() computes hitPath and positions `view` inside the compact pill.
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }

        var moved: [CGPoint?] = []
        var scrolled: [(CGPoint, CGFloat, CGFloat)] = []
        panel.onPointerMove = { moved.append($0) }
        panel.onScroll = { p, dx, dy in scrolled.append((p, dx, dy)) }

        guard let content = panel.contentView else {
            ok(false, "hooks.contentView")
            return
        }
        // Compute a point inside `view` top-left (e.g., (20, 10)) converted to window coords.
        let expected = CGPoint(x: 20, y: 10)
        let inView = CGPoint(x: expected.x, y: view.bounds.height - expected.y)
        let winPt = view.convert(inView, to: nil)
        let outsidePt = CGPoint(x: 2, y: 2)

        if let moveIn = NSEvent.mouseEvent(with: .mouseMoved, location: winPt, modifierFlags: [],
                                           timestamp: 1, windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 1, clickCount: 0, pressure: 0) {
            content.mouseMoved(with: moveIn)
        }
        if let moveOut = NSEvent.mouseEvent(with: .mouseMoved, location: outsidePt, modifierFlags: [],
                                            timestamp: 2, windowNumber: panel.windowNumber, context: nil,
                                            eventNumber: 2, clickCount: 0, pressure: 0) {
            content.mouseMoved(with: moveOut)
        }
        if let moveReenter = NSEvent.enterExitEvent(with: .mouseEntered, location: winPt, modifierFlags: [],
                                                    timestamp: 3, windowNumber: panel.windowNumber, context: nil,
                                                    eventNumber: 3, trackingNumber: 0, userData: nil),
           let moveExit = NSEvent.enterExitEvent(with: .mouseExited, location: outsidePt, modifierFlags: [],
                                                 timestamp: 4, windowNumber: panel.windowNumber, context: nil,
                                                 eventNumber: 4, trackingNumber: 0, userData: nil) {
            content.mouseEntered(with: moveReenter)
            content.mouseExited(with: moveExit)
        }

        let gotInside = moved.first?.flatMap { $0 }
        let gotFirstNil = moved.count >= 2 && moved[1] == nil
        let gotExitNil = moved.count >= 4 && moved.last! == nil
        ok(gotInside.map { near($0.x, expected.x) && near($0.y, expected.y) } ?? false,
           "hooks.pointerMoveInside (\(String(describing: moved)))")
        ok(gotFirstNil && gotExitNil, "hooks.pointerMoveLeaveNil (\(String(describing: moved)))")

        // Construct a CG scroll event whose NSEvent(cgEvent:).locationInWindow matches winPt (unowned windowNumber 0 uses screen top-left).
        if let primary = NSScreen.screens.first,
           let cgScroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -15, wheel2: 30, wheel3: 0) {
            cgScroll.location = CGPoint(x: winPt.x, y: primary.frame.maxY - winPt.y)
            if let nsScroll = NSEvent(cgEvent: cgScroll) {
                content.scrollWheel(with: nsScroll)
            }
        }
        let gotScroll = scrolled.first
        ok(gotScroll.map { near($0.0.x, expected.x) && near($0.0.y, expected.y) && near($0.1, 30) && near($0.2, -15) } ?? false,
           "hooks.onScroll (\(String(describing: scrolled)))")
    }

    static func panMetricsConstantsAndRubberBand() {
        ok(near(PanMetrics.xRubberbanding, 0.45)
           && near(PanMetrics.yRubberbandingStretch, 0.08)
           && near(PanMetrics.yRubberbandingCompress, 0.25)
           && near(PanMetrics.yRangeBeginTracking, 0.8)
           && near(PanMetrics.yRangeEndTracking, 1.0)
           && near(PanMetrics.upOffsetFactor, 16.0)
           && near(PanMetrics.minEdgePadding, 1.0 / 3.0, 1e-6)
           && near(PanMetrics.sensorXSafetyMargin, 1.1)
           && near(PanMetrics.outwardResizeGain, 1.0)
           && near(PanMetrics.startSideDeadZone, 4.0)
           && near(PanMetrics.recombineXScaleStretch, 0.5)
           && near(PanMetrics.recombineXScaleCompress, 0.5)
           && near(PanMetrics.recombineXRubberbandingStretch, 0.1)
           && near(PanMetrics.recombineXRubberbandingCompress, 0.25)
           && near(PanMetrics.hysteresis, 10.0)
           && near(PanMetrics.indirectHysteresis, 10.0)
           && near(PanMetrics.flickVelocityThreshold, 150.0)
           && near(PanMetrics.indirectFlickVelocityThreshold, 2000.0)
           && near(PanMetrics.maxContentBlur, 10.0)
           && near(PanMetrics.indirectSwipeSensitivity, 0.5)
           && near(PanMetrics.trackingSpring.damping, 0.85)
           && near(PanMetrics.trackingSpring.response, 0.694)
           && near(PanMetrics.trackingSpring.retargetImpulse, 0.02)
           && near(PanMetrics.settleSpring.damping, 0.512)
           && near(PanMetrics.settleSpring.response, 0.6),
           "metrics.constants27_3")

        // 0x1002e335c rubberband(lo, hi, limit, val)
        let inRange = PanMetrics.rubberBand(lo: -0.2, hi: 0.2, limit: 0.45, value: 0.1)
        let overPos = PanMetrics.rubberBand(lo: 0, hi: 0, limit: 0.45, value: 0.5)
        let expectedPos = 0.45 * (1 - 1 / (0.5 * 0.55 / 0.45 + 1))
        let overNeg = PanMetrics.rubberBand(lo: 0, hi: 0, limit: 0.45, value: -1.0)
        let expectedNeg = -0.45 * (1 - 1 / (1.0 * 0.55 / 0.45 + 1))
        let asymPos = PanMetrics.rubberBand(lo: 0, hi: 0, limit: 0.45, value: 100.0)
        ok(near(inRange, 0.1) && near(overPos, expectedPos, 1e-6) && near(overNeg, expectedNeg, 1e-6)
           && asymPos > 0.4 && asymPos < 0.45,
           "metrics.rubberBandCurve")
    }

    static func panTrackerThresholdsAndDirections() {
        // Direct slow drag crossing 10 pt hysteresis -> collapse/expand; <= 10 pt -> none.
        var slowLeft = PanTracker(source: .direct)
        slowLeft.update(translation: CGPoint(x: -11, y: 0), velocityX: -30)
        ok(slowLeft.didCrossHysteresis && slowLeft.releaseDirection(canCollapse: true) == .collapse, "tracker.directHysteresisLeft")
        ok(slowLeft.releaseDirection(canCollapse: false) == .none, "tracker.canCollapseGuard")

        var slowRight = PanTracker(source: .direct)
        slowRight.update(translation: CGPoint(x: 11, y: 0), velocityX: 30)
        ok(slowRight.didCrossHysteresis && slowRight.releaseDirection(canCollapse: true) == .expand, "tracker.directHysteresisRight")

        var shortSlow = PanTracker(source: .direct)
        shortSlow.update(translation: CGPoint(x: -8, y: 0), velocityX: -60)
        ok(!shortSlow.didCrossHysteresis && shortSlow.releaseDirection(canCollapse: true) == .none, "tracker.belowHysteresisSlow")

        // Dead zone < 4 pt blocks even high velocity flick, and suppresses visual jitter.
        var deadZone = PanTracker(source: .direct)
        deadZone.update(translation: CGPoint(x: -3.5, y: 0), velocityX: -600)
        ok(near(Double(deadZone.visualTranslation.x), 0) && deadZone.releaseDirection(canCollapse: true) == .none,
           "tracker.deadZoneBlocksFlick")

        // Between 4 pt and 10 pt: velocity or peak velocity > 150 commits.
        var peakFlick = PanTracker(source: .direct)
        peakFlick.update(translation: CGPoint(x: -5, y: 0), velocityX: -220)
        peakFlick.update(translation: CGPoint(x: -7, y: 0), velocityX: -20)   // slowed before mouseUp
        ok(peakFlick.releaseDirection(canCollapse: true) == .collapse, "tracker.directPeakVelocityFlick")

        var subFlick = PanTracker(source: .direct)
        subFlick.update(translation: CGPoint(x: -7, y: 0), velocityX: -140)
        ok(subFlick.releaseDirection(canCollapse: true) == .none, "tracker.directSubThresholdVelocity")

        // Indirect trackpad scroll: 0.5x sensitivity on translation -> hysteresis needs raw > 20 pt, flick > 2000 pt/s.
        var indSlow = PanTracker(source: .indirect)
        indSlow.update(translation: CGPoint(x: -18, y: 0), velocityX: -400)
        ok(!indSlow.didCrossHysteresis && indSlow.releaseDirection(canCollapse: true) == .none, "tracker.indirectScaledBelowHysteresis")

        var indCross = PanTracker(source: .indirect)
        indCross.update(translation: CGPoint(x: -24, y: 0), velocityX: -100)
        ok(indCross.didCrossHysteresis && indCross.releaseDirection(canCollapse: true) == .collapse, "tracker.indirectHysteresisCommit")

        var indFlick = PanTracker(source: .indirect)
        indFlick.update(translation: CGPoint(x: -12, y: 0), velocityX: -2400)   // scaled dx = -6 (4..10), vel > 2000
        ok(indFlick.releaseDirection(canCollapse: true) == .collapse, "tracker.indirectFlickCommit")

        var indSlowVel = PanTracker(source: .indirect)
        indSlowVel.update(translation: CGPoint(x: -12, y: 0), velocityX: -1800)
        ok(indSlowVel.releaseDirection(canCollapse: true) == .none, "tracker.indirectSubThresholdFlick")

        // RTL mirrors swipe polarity.
        var rtl = PanTracker(source: .direct, isRTL: true)
        rtl.update(translation: CGPoint(x: 14, y: 0), velocityX: 40)
        ok(rtl.releaseDirection(canCollapse: true) == .collapse, "tracker.rtlMirrorsDirection")
    }

    static func panLayoutPrimaryAndAdjunct() {
        let rest = CGRect(x: 860, y: 1039, width: 200, height: 34)
        let sensor = CGRect(x: 930.5, y: 1039, width: 59, height: 34)

        let stretch = PanLayout.primary(resting: rest, sensor: sensor, containerWidth: 1920, translation: CGPoint(x: 80, y: 0))
        ok(stretch.frame.width > rest.width && stretch.frame.width < rest.width * (1 + PanMetrics.xRubberbanding)
           && near(Double(stretch.frame.midX), Double(rest.midX), 0.1)
           && stretch.contentTransitionProgress > 0 && stretch.direction == .expand,
           "layout.primaryStretch")

        let compress = PanLayout.primary(resting: rest, sensor: sensor, containerWidth: 1920, translation: CGPoint(x: -300, y: -40))
        ok(compress.frame.width < rest.width && compress.frame.width >= sensor.width
           && compress.frame.minX <= sensor.minX + 0.01 && compress.frame.maxX >= sensor.maxX - 0.01
           && compress.frame.height < rest.height
           && compress.direction == .collapse,
           "layout.primaryCompressCoversSensor")

        // Vertical upward pull (in AppKit Y-up, +dy) vs downward compression (-dy with upOffsetFactor shift).
        let adjRest = CGRect(x: 1090, y: 1039, width: 34, height: 34)
        let adjStretch = PanLayout.adjunct(resting: adjRest, deltaX: 20)
        let adjCompress = PanLayout.adjunct(resting: adjRest, deltaX: -20)
        ok(adjStretch.width > adjRest.width && adjStretch.width < adjRest.width * (1 + PanMetrics.recombineXRubberbandingStretch)
           && adjCompress.width < adjRest.width && adjCompress.width > adjRest.width * (1 - PanMetrics.recombineXRubberbandingCompress),
           "layout.adjunctRecombineScale")
    }

    static func hiddenStackAndPanCapabilities() {
        var stack = HiddenLiveActivityStack<PassiveElement>()
        stack.hide(.client("timer"))
        stack.hide(.nowPlaying)
        ok(stack.contains(.client("timer")) && stack.contains(.nowPlaying), "stack.containsHidden")
        ok(stack.revealLast() == .nowPlaying && stack.revealLast() == .client("timer") && stack.isEmpty, "stack.lifoOrder")

        // Lock-screen selective reveal keeps disallowed hidden activity intact until unlocked.
        stack.hide(.client("secret"))   // disallowed on lock screen
        stack.hide(.nowPlaying)         // allowed on lock screen
        let onLock = stack.revealLast { $0 == .nowPlaying }
        let secretStillThere = stack.contains(.client("secret")) && !stack.contains(.nowPlaying)
        let onUnlock = stack.revealLast()
        ok(onLock == .nowPlaying && secretStillThere && onUnlock == .client("secret") && stack.isEmpty,
           "stack.lockScreenSelectiveReveal")

        // Prune ended items while keeping live items.
        stack.hide(.client("dead"))
        stack.hide(.client("alive"))
        stack.prune(keeping: Set([.client("alive")]))
        ok(!stack.contains(.client("dead")) && stack.contains(.client("alive")), "stack.pruneEnded")

        // 27.3 CenterHUDZonePanCapability mapping
        ok(SwipePolicy.capability(for: .inert, primary: nil, hasHidden: false) == .none
           && SwipePolicy.capability(for: .inert, primary: nil, hasHidden: true) == .revealOnly
           && SwipePolicy.capability(for: .compact, primary: .nowPlaying, hasHidden: false) == .hideOrReveal
           && SwipePolicy.capability(for: .compact, primary: .media(.av(.mic)), hasHidden: false) == .none
           && SwipePolicy.capability(for: .compact, primary: .media(.av(.camera)), hasHidden: true) == .revealOnly
           && SwipePolicy.capability(for: .split, primary: .client("timer"), hasHidden: false) == .hideOrReveal
           && SwipePolicy.capability(for: .expanded, primary: .nowPlaying, hasHidden: true) == .none
           && SwipePolicy.capability(for: .momentary, primary: nil, hasHidden: true) == .none,
           "policy.capabilities")
    }

    static func swipeStateTransitionsCompactSplitLockAndDisambiguation() {
        var session = SwipeInteractionState<PassiveElement>()
        let compactCtx = SwipeContext<PassiveElement>(
            zone: .compact, primary: .nowPlaying, isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying]), lockEligible: Set([.nowPlaying]), isRTL: false)

        // Tap (< 4 pt move) does not swipe; reports tap to expand on release.
        let tapOut = session.handleDirect(phase: .began, pointX: 50, pointY: 15, timestamp: 1.0, context: compactCtx)
        let tapMove = session.handleDirect(phase: .changed, pointX: 52, pointY: 15, timestamp: 1.02, context: compactCtx)
        let tapEnd = session.handleDirect(phase: .ended, pointX: 52, pointY: 15, timestamp: 1.05, context: compactCtx)
        ok(tapOut == .none && tapMove == .none && tapEnd == .tap, "flow.compactTapDoesNotSwipe")

        // Swipe left (-30 pt) on 1-pill compact hides .nowPlaying -> hidden stack holds .nowPlaying.
        _ = session.handleDirect(phase: .began, pointX: 80, pointY: 15, timestamp: 2.0, context: compactCtx)
        let track = session.handleDirect(phase: .changed, pointX: 50, pointY: 15, timestamp: 2.04, context: compactCtx)
        let commitHide = session.handleDirect(phase: .ended, pointX: 50, pointY: 15, timestamp: 2.06, context: compactCtx)
        var panVisual = false
        if case .panning(let t) = track, t.x < 0 { panVisual = true }
        ok(panVisual && commitHide == .hide(.nowPlaying) && session.hidden.contains(.nowPlaying), "flow.compactSwipeLeftHides")

        // On .inert with hidden = [.nowPlaying], swipe left does nothing, swipe right reveals .nowPlaying!
        let inertCtx = SwipeContext<PassiveElement>(
            zone: .inert, primary: nil, isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying]), lockEligible: Set([.nowPlaying]), isRTL: false)
        _ = session.handleDirect(phase: .began, pointX: 40, pointY: 15, timestamp: 3.0, context: inertCtx)
        _ = session.handleDirect(phase: .changed, pointX: 15, pointY: 15, timestamp: 3.03, context: inertCtx)
        let leftOnInert = session.handleDirect(phase: .ended, pointX: 15, pointY: 15, timestamp: 3.05, context: inertCtx)
        _ = session.handleDirect(phase: .began, pointX: 20, pointY: 15, timestamp: 4.0, context: inertCtx)
        _ = session.handleDirect(phase: .changed, pointX: 50, pointY: 15, timestamp: 4.03, context: inertCtx)
        let rightOnInert = session.handleDirect(phase: .ended, pointX: 50, pointY: 15, timestamp: 4.05, context: inertCtx)
        ok(leftOnInert == .cancelPan && rightOnInert == .reveal(.nowPlaying) && session.hidden.isEmpty,
           "flow.inertSwipeRightReveals")

        // 2-pill split: swipe left hides primary ("timer") while adjunct (.nowPlaying) stays visible; swipe right reveals "timer".
        let splitCtx = SwipeContext<PassiveElement>(
            zone: .split, primary: .client("timer"), isInteractiveControlHit: false,
            eligibleRaw: Set([.client("timer"), .nowPlaying]), lockEligible: Set([.client("timer"), .nowPlaying]), isRTL: false)
        _ = session.handleDirect(phase: .began, pointX: 80, pointY: 15, timestamp: 5.0, context: splitCtx)
        _ = session.handleDirect(phase: .changed, pointX: 55, pointY: 15, timestamp: 5.03, context: splitCtx)
        let splitHide = session.handleDirect(phase: .ended, pointX: 55, pointY: 15, timestamp: 5.05, context: splitCtx)
        let afterSplitHideCtx = SwipeContext<PassiveElement>(
            zone: .compact, primary: .nowPlaying, isInteractiveControlHit: false,
            eligibleRaw: Set([.client("timer"), .nowPlaying]), lockEligible: Set([.client("timer"), .nowPlaying]), isRTL: false)
        _ = session.handleDirect(phase: .began, pointX: 20, pointY: 15, timestamp: 6.0, context: afterSplitHideCtx)
        _ = session.handleDirect(phase: .changed, pointX: 48, pointY: 15, timestamp: 6.03, context: afterSplitHideCtx)
        let splitReveal = session.handleDirect(phase: .ended, pointX: 48, pointY: 15, timestamp: 6.05, context: afterSplitHideCtx)
        ok(splitHide == .hide(.client("timer")) && splitReveal == .reveal(.client("timer")), "flow.splitHideAndReveal")

        // Interactive control in expanded slider / NowPlaying timeline / client button NEVER becomes a pan.
        let sliderCtx = SwipeContext<PassiveElement>(
            zone: .momentary, primary: nil, isInteractiveControlHit: true,
            eligibleRaw: Set([.nowPlaying]), lockEligible: Set([.nowPlaying]), isRTL: false)
        let sb = session.handleDirect(phase: .began, pointX: 100, pointY: 30, timestamp: 7.0, context: sliderCtx)
        let sc = session.handleDirect(phase: .changed, pointX: 20, pointY: 30, timestamp: 7.02, context: sliderCtx)
        let se = session.handleDirect(phase: .ended, pointX: 20, pointY: 30, timestamp: 7.04, context: sliderCtx)
        ok(sb == .interactive && sc == .interactive && se == .interactive, "flow.interactiveSliderNotPan")

        // Now Playing expanded scrubber / client expanded interactive button also stay .interactive.
        let npScrubberCtx = SwipeContext<PassiveElement>(
            zone: .expanded, primary: .nowPlaying, isInteractiveControlHit: true,
            eligibleRaw: Set([.nowPlaying]), lockEligible: Set([.nowPlaying]), isRTL: false)
        let npb = session.handleDirect(phase: .began, pointX: 160, pointY: 110, timestamp: 8.0, context: npScrubberCtx)
        let npc = session.handleDirect(phase: .changed, pointX: 90, pointY: 110, timestamp: 8.02, context: npScrubberCtx)
        let npe = session.handleDirect(phase: .ended, pointX: 90, pointY: 110, timestamp: 8.04, context: npScrubberCtx)
        ok(npb == .interactive && npc == .interactive && npe == .interactive, "flow.expandedScrubberAndButtonNotPan")

        // Indirect trackpad scroll (2-finger horizontal swipe): hide compact then reveal from inert.
        _ = session.handleScroll(isBegan: true, isChanged: false, isEnded: false, dx: 0, dy: 0, timestamp: 9.0, context: compactCtx)
        let indTrack = session.handleScroll(isBegan: false, isChanged: true, isEnded: false, dx: -24, dy: 0, timestamp: 9.02, context: compactCtx)
        let indHide = session.handleScroll(isBegan: false, isChanged: false, isEnded: true, dx: 0, dy: 0, timestamp: 9.04, context: compactCtx)
        var indPan = false
        if case .panning(let pt) = indTrack, pt.x < 0 { indPan = true }
        _ = session.handleScroll(isBegan: true, isChanged: false, isEnded: false, dx: 0, dy: 0, timestamp: 10.0, context: inertCtx)
        _ = session.handleScroll(isBegan: false, isChanged: true, isEnded: false, dx: 24, dy: 0, timestamp: 10.02, context: inertCtx)
        let indReveal = session.handleScroll(isBegan: false, isChanged: false, isEnded: true, dx: 0, dy: 0, timestamp: 10.04, context: inertCtx)
        ok(indPan && indHide == .hide(.nowPlaying) && indReveal == .reveal(.nowPlaying), "flow.indirectTrackpadHideAndReveal")
    }

    @MainActor static func panelPanTrackingSettleAndHiddenIdleHitTest() {
        guard let screen = NSScreen.main else {
            ok(false, "panel.noMainScreen")
            return
        }
        let panel = IslandPanel(screen: screen)
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 160, height: 34))
        panel.show(.compact(leading: view, trailing: nil))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        let restWidth = panel.displayedShape.frame.width

        // Active pan stretches/compresses displayedShape via trackingSpring.
        panel.setPan(translation: CGPoint(x: -30, y: 0))
        for _ in 0..<12 { panel.advance(dt: 1.0 / 60) }
        let compressedWidth = panel.displayedShape.frame.width
        ok(compressedWidth < restWidth - 2 && compressedWidth >= panel.geometry.sensor.width - 0.1,
           "panel.panTrackingShrinks (\(compressedWidth) vs \(restWidth))")

        // Cancelling pan settles smoothly back to restWidth via settleSpring.
        panel.cancelPan()
        for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }
        ok(near(Double(panel.displayedShape.frame.width), Double(restWidth), 0.5),
           "panel.panCancelSettlesBack (\(panel.displayedShape.frame.width) vs \(restWidth))")

        // User-hidden activity keeps inert pill visible & hit-testable even when GGIsland.showWhenIdle is false.
        let prevShowIdle = UserDefaults.standard.object(forKey: "GGIsland.showWhenIdle")
        UserDefaults.standard.set(false, forKey: "GGIsland.showWhenIdle")
        defer {
            if let prevShowIdle { UserDefaults.standard.set(prevShowIdle, forKey: "GGIsland.showWhenIdle") }
            else { UserDefaults.standard.removeObject(forKey: "GGIsland.showWhenIdle") }
        }
        panel.hasHiddenActivity = true
        panel.show(.inert)
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        let centerInPanel = CGPoint(x: panel.geometry.inert.frame.midX - panel.frame.minX,
                                    y: panel.geometry.inert.frame.midY - panel.frame.minY)
        let hitWhileHidden = panel.contentView?.hitTest(centerInPanel) != nil
        panel.hasHiddenActivity = false
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        ok(hitWhileHidden, "panel.inertRemainsReachableWhenHiddenActivityExists")
    }

    @MainActor static func longPressClickReleaseSplitAndOutsideDismissal() {
        // 1. 27.3 long-press timing & response scale (centerhud-defaults).
        ok(near(Springs.longPressDuration, 0.2) && near(Springs.longPressExpansionResponseScale, 0.78),
           "longPress.defaults")

        // 2. PressHoldState: 0.2s hold expands & suppresses click on release; pan/exit cancels hold.
        var hold = PressHoldState<PassiveElement>()
        let gen1 = hold.begin(target: .nowPlaying, at: CGPoint(x: 50, y: 15))
        let firedTarget = gen1.flatMap { hold.fire(generation: $0) }
        let suppressedRelease = hold.end()
        ok(firedTarget == .nowPlaying && suppressedRelease, "longPress.firesAndSuppressesClick")

        let gen2 = hold.begin(target: .airDrop, at: CGPoint(x: 50, y: 15))
        hold.updateMove(to: CGPoint(x: 50 + PanMetrics.startSideDeadZone, y: 15), inside: true)
        let afterPanFire = gen2.flatMap { hold.fire(generation: $0) }
        ok(afterPanFire == nil && !hold.end(), "longPress.cancelledByPanDeadZone")

        let gen3 = hold.begin(target: .airDrop, at: CGPoint(x: 50, y: 15))
        hold.updateMove(to: CGPoint(x: 50, y: 15), inside: false)
        let afterExitFire = gen3.flatMap { hold.fire(generation: $0) }
        ok(afterExitFire == nil && !hold.end(), "longPress.cancelledWhenPointerLeaves")

        let gen4 = hold.begin(target: .client("timer"), at: CGPoint(x: 50, y: 15))
        let gen5 = hold.begin(target: .nowPlaying, at: CGPoint(x: 50, y: 15))
        let staleFire = gen4.flatMap { hold.fire(generation: $0) }
        let freshFire = gen5.flatMap { hold.fire(generation: $0) }
        ok(staleFire == nil && freshFire == .nowPlaying && hold.end(), "longPress.staleTimerIgnored")

        // 3. SwipeInteractionState: cancelDirect clears pending tap/pan after longPress fires.
        var session = SwipeInteractionState<PassiveElement>()
        let compactCtx = SwipeContext<PassiveElement>(
            zone: .compact, primary: .nowPlaying, isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying]), lockEligible: Set([.nowPlaying]), isRTL: false)
        _ = session.handleDirect(phase: .began, pointX: 50, pointY: 15, timestamp: 1.0, context: compactCtx)
        session.cancelDirect()
        let postLongPressMove = session.handleDirect(phase: .changed, pointX: 10, pointY: 15, timestamp: 1.25, context: compactCtx)
        let postLongPressEnd = session.handleDirect(phase: .ended, pointX: 10, pointY: 15, timestamp: 1.30, context: compactCtx)
        ok(postLongPressMove == .none && postLongPressEnd == .none && session.hidden.isEmpty,
           "longPress.cancelDirectPreventsPostHoldPanOrTap")

        // 4. Swipe in .split latches began target (primary vs adjunct) across drag even if pointer leaves adjunct bounds.
        let splitAdjunctCtx = SwipeContext<PassiveElement>(
            zone: .split, primary: .airDrop, isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying, .airDrop]), lockEligible: Set([.nowPlaying, .airDrop]), isRTL: false)
        let splitPrimaryCtx = SwipeContext<PassiveElement>(
            zone: .split, primary: .nowPlaying, isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying, .airDrop]), lockEligible: Set([.nowPlaying, .airDrop]), isRTL: false)
        _ = session.handleDirect(phase: .began, pointX: 200, pointY: 15, timestamp: 2.0, context: splitAdjunctCtx)
        _ = session.handleDirect(phase: .changed, pointX: 160, pointY: 15, timestamp: 2.03, context: splitPrimaryCtx)
        let hidAdjunct = session.handleDirect(phase: .ended, pointX: 160, pointY: 15, timestamp: 2.05, context: splitPrimaryCtx)
        ok(hidAdjunct == .hide(.airDrop) && session.hidden.contains(.airDrop) && !session.hidden.contains(.nowPlaying),
           "split.swipeLeftOnAdjunctHidesAdjunctOnly")

        // Unhideable AV adjunct in .split never hides primary nor self via indirect trackpad swipe.
        session.hidden = HiddenLiveActivityStack<PassiveElement>()
        let splitAVCtx = SwipeContext<PassiveElement>(
            zone: .split, primary: .media(.av(.mic)), isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying, .media(.av(.mic)), .airDrop]),
            lockEligible: Set([.nowPlaying, .media(.av(.mic)), .airDrop]), isRTL: false)
        _ = session.handleScroll(isBegan: true, isChanged: false, isEnded: false, dx: 0, dy: 0, timestamp: 3.0, context: splitAVCtx)
        _ = session.handleScroll(isBegan: false, isChanged: true, isEnded: false, dx: -25, dy: 0, timestamp: 3.02, context: splitPrimaryCtx)
        let avScrollNoHidden = session.handleScroll(isBegan: false, isChanged: false, isEnded: true, dx: 0, dy: 0, timestamp: 3.04, context: splitPrimaryCtx)
        session.hidden.hide(.airDrop)
        _ = session.handleScroll(isBegan: true, isChanged: false, isEnded: false, dx: 0, dy: 0, timestamp: 3.1, context: splitAVCtx)
        _ = session.handleScroll(isBegan: false, isChanged: true, isEnded: false, dx: -25, dy: 0, timestamp: 3.12, context: splitPrimaryCtx)
        let avScrollWithHidden = session.handleScroll(isBegan: false, isChanged: false, isEnded: true, dx: 0, dy: 0, timestamp: 3.14, context: splitPrimaryCtx)
        ok(avScrollNoHidden == .none && avScrollWithHidden == .cancelPan
           && session.hidden.contains(.airDrop) && !session.hidden.contains(.nowPlaying),
           "split.scrollOnAVAdjunctCannotHide")
        session.hidden = HiddenLiveActivityStack<PassiveElement>()

        // 5. Releasing outside target after vertical move inside deadzone does not emit .tap.
        let outsideTapCtx = SwipeContext<PassiveElement>(
            zone: .compact, primary: .nowPlaying, isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying]), lockEligible: Set([.nowPlaying]), isRTL: false,
            isPointInsideTarget: false)
        _ = session.handleDirect(phase: .began, pointX: 50, pointY: 15, timestamp: 4.0, context: compactCtx)
        let releaseOutside = session.handleDirect(phase: .ended, pointX: 50, pointY: 45, timestamp: 4.05, context: outsideTapCtx)
        ok(releaseOutside == .none, "click.releaseOutsideDoesNotTap")

        // 6. Outside-click dismissal arms only when expanded content or expanded Focus is visible.
        ok(OutsideClickDismissal.shouldArm(isPassiveOrLiveExpanded: true, isFocusExpanded: false)
           && OutsideClickDismissal.shouldArm(isPassiveOrLiveExpanded: false, isFocusExpanded: true)
           && !OutsideClickDismissal.shouldArm(isPassiveOrLiveExpanded: false, isFocusExpanded: false),
           "outsideClick.armPolicy")

        // 7. IslandPanel mouseDown never fires onClick; mouseUp inside hitPath fires onClick; pan/exit skips it.
        guard let screen = NSScreen.main, let content = IslandPanel(screen: screen).contentView as NSView? else {
            ok(false, "panel.noScreenForClickTest")
            return
        }
        _ = content
        let panel = IslandPanel(screen: screen)
        let compactView = NSView(frame: CGRect(x: 0, y: 0, width: 160, height: 34))
        panel.show(.compact(leading: compactView, trailing: nil))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        var clickCount = 0
        panel.onClick = { clickCount += 1 }
        if let cv = panel.contentView {
            let insideWinPt = compactView.convert(CGPoint(x: 20, y: 15), to: nil)
            let movedPanWinPt = CGPoint(x: insideWinPt.x + PanMetrics.startSideDeadZone + 4, y: insideWinPt.y)
            let outsideWinPt = CGPoint(x: 2, y: 2)
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: insideWinPt, modifierFlags: [],
                                             timestamp: 10, windowNumber: panel.windowNumber, context: nil,
                                             eventNumber: 10, clickCount: 1, pressure: 1),
               let upInside = NSEvent.mouseEvent(with: .leftMouseUp, location: insideWinPt, modifierFlags: [],
                                                 timestamp: 10.05, windowNumber: panel.windowNumber, context: nil,
                                                 eventNumber: 11, clickCount: 1, pressure: 0) {
                cv.mouseDown(with: down)
                let downCount = clickCount
                cv.mouseUp(with: upInside)
                ok(downCount == 0 && clickCount == 1, "panel.onClickFiresOnMouseUpOnly (down=\(downCount), up=\(clickCount))")
            }
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: insideWinPt, modifierFlags: [],
                                             timestamp: 11, windowNumber: panel.windowNumber, context: nil,
                                             eventNumber: 12, clickCount: 1, pressure: 1),
               let upPan = NSEvent.mouseEvent(with: .leftMouseUp, location: movedPanWinPt, modifierFlags: [],
                                              timestamp: 11.05, windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: 13, clickCount: 1, pressure: 0) {
                let before = clickCount
                cv.mouseDown(with: down)
                cv.mouseUp(with: upPan)
                ok(clickCount == before, "panel.onClickSkippedAfterDrag")
            }
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: insideWinPt, modifierFlags: [],
                                             timestamp: 12, windowNumber: panel.windowNumber, context: nil,
                                             eventNumber: 14, clickCount: 1, pressure: 1),
               let upOut = NSEvent.mouseEvent(with: .leftMouseUp, location: outsideWinPt, modifierFlags: [],
                                              timestamp: 12.05, windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: 15, clickCount: 1, pressure: 0) {
                let before = clickCount
                cv.mouseDown(with: down)
                cv.mouseUp(with: upOut)
                ok(clickCount == before, "panel.onClickSkippedWhenReleasedOutside")
            }
        }

        // 8. Long-press responseScale (0.78) expands faster than default click scale (1.0).
        let fastPanel = IslandPanel(screen: screen)
        let slowPanel = IslandPanel(screen: screen)
        let expSize = CGSize(width: 286, height: 151)
        let expView1 = NSView(frame: CGRect(origin: .zero, size: expSize))
        let expView2 = NSView(frame: CGRect(origin: .zero, size: expSize))
        fastPanel.show(.expanded(expView1, size: expSize, type: .standard), responseScale: Springs.longPressExpansionResponseScale)
        slowPanel.show(.expanded(expView2, size: expSize, type: .standard))
        for _ in 0..<8 {
            fastPanel.advance(dt: 1.0 / 60)
            slowPanel.advance(dt: 1.0 / 60)
        }
        ok(fastPanel.currentShape.frame.width > slowPanel.currentShape.frame.width + 1,
           "panel.longPressResponseScaleFaster (\(fastPanel.currentShape.frame.width) vs \(slowPanel.currentShape.frame.width))")
    }
}
