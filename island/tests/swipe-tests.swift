// Window-free tests for IslandPanel interaction hooks and horizontal swipe (F2, macOS 27.3 CenterHUD pan/hide/reveal).
// Own executable (@main) compiled against island/Sources/*.swift.
import AppKit
import Foundation
import SwiftUI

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
            expandedWithCamera()
        }
        exit(failures == 0 ? 0 : 1)
    }

    // ProLED 5kcIzTAPl1s, 250.500 s: small camera capsule aligned with the top of expanded playback.
    @MainActor static func expandedWithCamera() {
        guard let screen = NSScreen.main else { ok(false, "camera.screen"); return }
        let panel = IslandPanel(screen: screen)
        defer { panel.retireDisplay() }
        let model = NowPlayingModel()
        model.update(.init(info: NowPlayingInfo(title: "Slide", artist: "The Temper Trap", duration: 201,
                                                elapsed: 65, rate: 1, timestamp: Date(), artwork: nil), isPlaying: true, bundleID: nil))
        let playback = NowPlayingExpanded(model: model)
        let camera = AVModuleMinimal(current: .camera)
        let icon = NSHostingView(rootView: camera)
        icon.frame.size = icon.fittingSize
        let size = CGSize(width: NowPlayingMetrics.expandedWidth, height: NowPlayingMetrics.expandedHeight)
        let player = NSHostingView(rootView: playback)
        panel.show(.expanded(player, size: size, type: NowPlayingMetrics.expandedType, adjunct: icon))
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        let body = panel.displayedShape
        guard let dot = panel.displayedAdjunctShape else { ok(false, "camera.missingAdjunct"); return }
        let gap = dot.frame.minX - body.frame.maxX
        ok(near(gap, 8) && near(dot.frame.maxY, body.frame.maxY) && near(dot.frame.height, panel.geometry.sensor.height),
           "camera.topAligned (body=\(body.frame.size) adjunct=\(dot.frame.size) gap=\(gap))")
        guard let dir = ProcessInfo.processInfo.environment["GG_ISLAND_RENDER_DIR"] else { return }
        // Off-screen content and paths only, not a screenshot of the compositor.
        let rect = body.frame.union(dot.frame).insetBy(dx: -12, dy: -12)
        guard let ctx = CGContext(data: nil, width: Int(ceil(rect.width)), height: Int(ceil(rect.height)), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let layer = player.layer, let glyph = ImageRenderer(content: camera).cgImage else {
            ok(false, "camera.render"); return
        }
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(islandPath(body)); ctx.addPath(islandPath(dot)); ctx.fillPath()
        player.layoutSubtreeIfNeeded()
        player.displayIfNeeded()
        CATransaction.flush()
        ctx.saveGState()
        ctx.translateBy(x: body.frame.minX, y: body.frame.maxY)
        ctx.scaleBy(x: 1, y: -1)
        layer.render(in: ctx)
        ctx.restoreGState()
        ctx.draw(glyph, in: CGRect(x: dot.frame.midX - icon.frame.width / 2, y: dot.frame.midY - icon.frame.height / 2,
                                   width: icon.frame.width, height: icon.frame.height))
        guard let image = ctx.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            ok(false, "camera.png"); return
        }
        do { try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("playback-camera.png")) }
        catch { ok(false, "camera.write: \(error)") }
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
           && near(PanMetrics.trackingSpring.damping, 0.694)
           && near(PanMetrics.trackingSpring.response, 0.85)
           && near(PanMetrics.trackingSpring.retargetImpulse, 0.02)
           && near(PanMetrics.settleSpring.damping, 0.6)
           && near(PanMetrics.settleSpring.response, 0.512),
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

        // X stays raw once outside startSideDeadZone (4 pt); Y subtracts hysteresis (10 pt) per 27.3 sub_100095920 / sub_1000966cc.
        var passRight = PanTracker(source: .direct)
        passRight.update(translation: CGPoint(x: 4.5, y: 8), velocityX: 10)
        var passLeft = PanTracker(source: .direct)
        passLeft.update(translation: CGPoint(x: -6.0, y: 14), velocityX: -10)
        var passNegY = PanTracker(source: .direct)
        passNegY.update(translation: CGPoint(x: 6.0, y: -16), velocityX: 10)
        var indY = PanTracker(source: .indirect)
        indY.update(translation: CGPoint(x: -10.0, y: 26), velocityX: -10)
        ok(near(Double(passRight.visualTranslation.x), 4.5) && near(Double(passRight.visualTranslation.y), 0)
           && near(Double(passLeft.visualTranslation.x), -6.0) && near(Double(passLeft.visualTranslation.y), 4.0)
           && near(Double(passNegY.visualTranslation.y), -6.0)
           && near(Double(indY.visualTranslation.x), -5.0) && near(Double(indY.visualTranslation.y), 3.0),
           "tracker.exactXYDeadZones27_3")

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
           && near(stretch.contentTransitionProgress, 0) && stretch.direction == .expand,
           "layout.primaryStretch")

        // Compact 34pt pill has zero excess height over sensor: dy=-40 must NOT collapse height below 34pt (sub_1001fb3e0 / 0x1001fb2a0).
        let compress = PanLayout.primary(resting: rest, sensor: sensor, containerWidth: 1920, translation: CGPoint(x: -300, y: -40), yFraction: 1.0)
        ok(compress.frame.width < rest.width && compress.frame.width >= sensor.width
           && compress.frame.minX <= sensor.minX + 0.01 && compress.frame.maxX >= sensor.maxX - 0.01
           && near(Double(compress.frame.height), Double(rest.height), 0.01)
           && compress.contentTransitionProgress > 0
           && compress.direction == .collapse,
           "layout.primaryCompressCoversSensor")

        // Tall pill (90pt) sharing top with 34pt sensor DOES compress height smoothly without clipping sensor (sub_1001fb3e0 + formUnion).
        let tallRest = CGRect(x: 860, y: 983, width: 200, height: 90)
        let tallCompress = PanLayout.primary(resting: tallRest, sensor: sensor, containerWidth: 1920, translation: CGPoint(x: -40, y: -40), yFraction: 1.0)
        ok(tallCompress.frame.height < tallRest.height && tallCompress.frame.height >= sensor.height
           && tallCompress.frame.insetBy(dx: -0.01, dy: -0.01).contains(sensor),
           "layout.primaryTallPillCompressesWithoutClippingSensor")

        // Asymmetric sensor shifted right (privacy dot): minCoverW = 2 * maxHalf keeps both sides of sensor covered.
        let shiftedSensor = CGRect(x: 930.5, y: 1039, width: 78, height: 34)
        let asymCompress = PanLayout.primary(resting: rest, sensor: shiftedSensor, containerWidth: 1920, translation: CGPoint(x: -300, y: 0))
        ok(asymCompress.frame.minX <= shiftedSensor.minX + 0.01 && asymCompress.frame.maxX >= shiftedSensor.maxX - 0.01,
           "layout.primaryAsymmetricSensorUsesMaxHalf")

        // Vertical upward pull (in AppKit Y-up, +dy) vs downward compression (-dy with upOffsetFactor shift).
        let adjRest = CGRect(x: 1090, y: 1039, width: 34, height: 34)
        let adjStretch = PanLayout.adjunct(resting: adjRest, deltaX: 20)
        let adjCompress = PanLayout.adjunct(resting: adjRest, deltaX: -20)
        ok(adjStretch.width > adjRest.width && adjStretch.width < adjRest.width * (1 + PanMetrics.recombineXRubberbandingStretch)
           && adjCompress.width < adjRest.width && adjCompress.width > adjRest.width * (1 - PanMetrics.recombineXRubberbandingCompress)
           && near(Double(adjStretch.minX), Double(adjRest.minX))
           && near(Double(adjCompress.minX), Double(adjRest.minX)),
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

        // On .inert with hidden = [.nowPlaying], swipe left clamps dx >= 0 and does nothing; swipe right reveals .nowPlaying!
        let inertCtx = SwipeContext<PassiveElement>(
            zone: .inert, primary: nil, isInteractiveControlHit: false,
            eligibleRaw: Set([.nowPlaying]), lockEligible: Set([.nowPlaying]), isRTL: false)
        _ = session.handleDirect(phase: .began, pointX: 40, pointY: 15, timestamp: 3.0, context: inertCtx)
        let inertLeftPan = session.handleDirect(phase: .changed, pointX: 15, pointY: 15, timestamp: 3.03, context: inertCtx)
        var inertLeftClamped = false
        if case .panning(let vt) = inertLeftPan, vt.x == 0 { inertLeftClamped = true }
        let leftOnInert = session.handleDirect(phase: .ended, pointX: 15, pointY: 15, timestamp: 3.05, context: inertCtx)
        _ = session.handleDirect(phase: .began, pointX: 20, pointY: 15, timestamp: 4.0, context: inertCtx)
        _ = session.handleDirect(phase: .changed, pointX: 50, pointY: 15, timestamp: 4.03, context: inertCtx)
        let rightOnInert = session.handleDirect(phase: .ended, pointX: 50, pointY: 15, timestamp: 4.05, context: inertCtx)
        ok(inertLeftClamped && leftOnInert == .cancelPan && rightOnInert == .reveal(.nowPlaying) && session.hidden.isEmpty,
           "flow.inertSwipeRightReveals")

        // Reveal-only unhideable AV pill with hidden item also clamps left pan to 0.
        var revealAVSession = SwipeInteractionState<PassiveElement>()
        revealAVSession.hidden.hide(.nowPlaying)
        let avRevealCtx = SwipeContext<PassiveElement>(
            zone: .compact, primary: .media(.av(.mic)), isInteractiveControlHit: false,
            eligibleRaw: Set([.media(.av(.mic)), .nowPlaying]), lockEligible: Set([.media(.av(.mic)), .nowPlaying]), isRTL: false)
        _ = revealAVSession.handleDirect(phase: .began, pointX: 60, pointY: 15, timestamp: 4.2, context: avRevealCtx)
        let avLeftPan = revealAVSession.handleDirect(phase: .changed, pointX: 30, pointY: 15, timestamp: 4.23, context: avRevealCtx)
        _ = revealAVSession.handleDirect(phase: .ended, pointX: 30, pointY: 15, timestamp: 4.25, context: avRevealCtx)
        var avLeftClamped = false
        if case .panning(let vt) = avLeftPan, vt.x == 0 { avLeftClamped = true }
        ok(avLeftClamped, "flow.revealOnlyClampsLeftPan")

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
        panel.advance(dt: 1.0 / 60)
        let omega = 2 * Double.pi / 0.85
        var pan = FluidSpring(value: 0, velocity: 30 * omega * omega * 0.02)
        pan.step(to: -30, response: 0.85, damping: 0.694, dt: 1.0 / 60)
        let expected = PanLayout.primary(resting: panel.currentShape.frame, sensor: panel.geometry.panMinimumSensor,
                                         containerWidth: panel.geometry.screen.width, translation: CGPoint(x: pan.value, y: 0), yFraction: 0.5)
        ok(near(panel.displayedShape.frame.width, expected.frame.width, 0.001), "panel.panUsesTrackingImpulse")
        for _ in 1..<12 { panel.advance(dt: 1.0 / 60) }
        let compressedWidth = panel.displayedShape.frame.width
        ok(compressedWidth < restWidth - 2 && compressedWidth >= panel.geometry.sensor.width - 0.1,
           "panel.panTrackingShrinks (\(compressedWidth) vs \(restWidth))")

        // Cancelling pan settles smoothly back to restWidth via settleSpring.
        panel.cancelPan()
        for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }
        ok(near(Double(panel.displayedShape.frame.width), Double(restWidth), 0.5),
           "panel.panCancelSettlesBack (\(panel.displayedShape.frame.width) vs \(restWidth))")

        // Active privacy indicator keeps pan compression from clipping the indicator outside the capsule (27.3 sub_100096558).
        panel.setPrivacyIndicators([.microphone])
        panel.advance(dt: 1.0 / 60)
        panel.setPan(translation: CGPoint(x: -300, y: 0))
        for _ in 0..<30 { panel.advance(dt: 1.0 / 60) }
        let panWithDot = panel.displayedShape.frame
        let dotCenter = panel.geometry.privacyIndicatorCenter!
        let dotRight = dotCenter.x + panel.geometry.privacyIndicatorDiameter / 2
        ok(panWithDot.minX <= panel.geometry.inert.frame.minX + 0.1
           && panWithDot.maxX >= panel.geometry.inert.frame.maxX - 0.1
           && dotRight <= panWithDot.maxX - 0.5,
           "panel.privacyIndicatorClampsPanCompression (\(panWithDot) dotRight=\(dotRight) inert=\(panel.geometry.inert.frame))")
        panel.cancelPan()
        for _ in 0..<60 { panel.advance(dt: 1.0 / 60) }
        panel.setPrivacyIndicators([])
        panel.advance(dt: 1.0 / 60)

        // 2-pill split pan: panning Primary keeps 8 pt gap to Adjunct (never huge gap on left, never overlaps on right).
        let splitLead = NSView(frame: CGRect(x: 0, y: 0, width: 40, height: 34))
        let splitAdj = NSView(frame: CGRect(x: 0, y: 0, width: 28, height: 34))
        panel.show(.split(primary: splitLead, adjunct: splitAdj))
        for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }
        let splitRestPrimary = panel.displayedShape.frame
        let splitRestAdj = panel.displayedAdjunctShape!.frame

        panel.setPan(translation: CGPoint(x: -30, y: 0), onAdjunct: false)
        for _ in 0..<20 { panel.advance(dt: 1.0 / 60) }
        let pLeft = panel.displayedShape.frame, aLeft = panel.displayedAdjunctShape!.frame
        let gapLeft = aLeft.minX - pLeft.maxX
        ok(near(Double(pLeft.width), Double(splitRestPrimary.width), 0.5)
           && pLeft.maxX >= panel.geometry.sensor.maxX - 0.1
           && near(Double(gapLeft), 8.0, 0.5),
           "panel.splitPrimaryLeftPanKeeps8PtGap (gap=\(gapLeft) pW=\(pLeft.width) restW=\(splitRestPrimary.width))")

        panel.setPan(translation: CGPoint(x: 60, y: 0), onAdjunct: false)
        for _ in 0..<20 { panel.advance(dt: 1.0 / 60) }
        let pRight = panel.displayedShape.frame, aRight = panel.displayedAdjunctShape!.frame
        let gapRight = aRight.minX - pRight.maxX
        ok(pRight.width > splitRestPrimary.width + 2 && near(Double(gapRight), 8.0, 0.5),
           "panel.splitPrimaryRightPanPushesAdjunctWithoutOverlap (gap=\(gapRight) pW=\(pRight.width) restW=\(splitRestPrimary.width))")

        panel.setPan(translation: CGPoint(x: 24, y: 0), onAdjunct: true)
        for _ in 0..<20 { panel.advance(dt: 1.0 / 60) }
        let pAdjPan = panel.displayedShape.frame, aAdjPan = panel.displayedAdjunctShape!.frame
        ok(near(Double(pAdjPan.width), Double(splitRestPrimary.width), 0.5)
           && aAdjPan.width > splitRestAdj.width + 1
           && near(Double(aAdjPan.minX - pAdjPan.maxX), 8.0, 0.5),
           "panel.splitAdjunctPanLeavesPrimaryAndGapIntact (aW=\(aAdjPan.width) restAW=\(splitRestAdj.width) gap=\(aAdjPan.minX - pAdjPan.maxX))")
        panel.cancelPan()
        for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }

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

        _ = session.handleDirect(phase: .began, pointX: 100, pointY: 12, timestamp: 3.2, context: splitPrimaryCtx)
        let switched = session.handleDirect(phase: .ended, pointX: 101, pointY: 12, timestamp: 3.3, context: splitAdjunctCtx)
        ok(switched == .none, "click.replacementTargetDoesNotReceivePreviousTap")
        let firstDelta = session.handleScroll(isBegan: true, isChanged: false, isEnded: false, dx: -35, dy: 0,
                                               timestamp: 3.4, context: splitPrimaryCtx)
        if case .panning = firstDelta { ok(true, "scroll.firstDelta") } else { ok(false, "scroll.firstDelta") }
        session.cancelScroll()
        let afterCancel = session.handleScroll(isBegan: false, isChanged: false, isEnded: true, dx: 0, dy: 0,
                                               timestamp: 3.5, context: splitPrimaryCtx)
        ok(afterCancel == .none && session.hidden.isEmpty, "scroll.cancelDoesNotCommitHide")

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

        // centerHUD.transitionPolicy (MenuBarAgent sub_10018b568 / sub_100184924): same-element expanded view swaps
        // (e.g. LayerHostView contextID/size update) stay at 1.0x; explicit expandedReplacementResponseScale (0.6x)
        // accelerates different-element expanded replacement.
        for replace in [true, false] {
            let actual = IslandPanel(screen: screen), reference = IslandPanel(screen: screen)
            let initial = NSView(), baseline = NSView()
            actual.show(.expanded(initial, size: expSize, type: .standard))
            reference.show(.expanded(baseline, size: expSize, type: .standard))
            for _ in 0..<90 { actual.advance(dt: 1.0 / 60); reference.advance(dt: 1.0 / 60) }
            let next = CGSize(width: 348, height: 200)
            actual.show(.expanded(replace ? NSView() : initial, size: next, type: .standard),
                        responseScale: replace ? Springs.expandedReplacementResponseScale : nil)
            reference.show(.expanded(replace ? NSView() : baseline, size: next, type: .standard),
                           responseScale: replace ? 0.6 : 1)
            var error = 0.0
            for _ in 0..<30 {
                actual.advance(dt: 1.0 / 60); reference.advance(dt: 1.0 / 60)
                error = max(error, abs(actual.currentShape.frame.width - reference.currentShape.frame.width))
            }
            ok(error < 0.001, "panel.expandedReplace=\(replace).responseError=\(error)")
        }

        // 9. Genuine 27.3 throughInert takeover (Music compact -> ToInert -> Campo) & 2-pill split return:
        // Opening Spotlight over an active compact Music pill must shrink smoothly on Springs.transition (~200 ms)
        // instead of snapping to inert in 1 frame, must survive follow-up .active (.frameChanged) calls mid-shrink,
        // and must reverse smoothly if aborted mid-collapse.
        var stop = RecordingStopPress()
        let began = Date(timeIntervalSinceReferenceDate: 1)
        ok(!stop.handle(.began, start: began, inside: true) && stop.active
           && !stop.handle(.ended, start: began, inside: false) && !stop.active, "recording.releaseOutsideCancelsStop")
        _ = stop.handle(.began, start: began, inside: true)
        ok(!stop.handle(.ended, start: began.addingTimeInterval(1), inside: true) && !stop.active,
           "recording.cannotStopReplacementRecording")
        _ = stop.handle(.began, start: began, inside: true)
        ok(stop.handle(.ended, start: began, inside: true) && !stop.active
           && !stop.handle(.ended, start: began, inside: true), "recording.stopReleasesImmediatelyAndCommitsOnce")
        let crossing = IslandPanel(screen: screen)
        let start = NSView(frame: CGRect(x: 0, y: 0, width: 60, height: 22))
        let destination = NSView(frame: start.frame)
        crossing.show(.compact(leading: start, trailing: nil))
        for _ in 0..<60 { crossing.advance(dt: 1.0 / 60) }
        crossing.show(.compact(leading: destination, trailing: nil), throughInert: true)
        for _ in 0..<5 { crossing.advance(dt: 1.0 / 60) }
        ok(crossing.hasCampoActivity, "panel.pendingTransitionRequestsTakeoverSignal")
        let before = crossing.displayedShape.frame.width
        var signals = 0, reveals = 0
        crossing.onCampoReady = { signals += 1 }
        crossing.onContentRevealed = { reveals += 1 }
        crossing.setCampoState(.active(frame: .zero, cornerRadius: 45))
        ok(!crossing.isCampoReady && near(crossing.displayedShape.frame.width, before), "panel.takeoverPreservesInertLeg")
        for _ in 0..<8 { crossing.advance(dt: 1.0 / 60) }
        ok(crossing.isCampoReady && signals == 1 && reveals == 0, "panel.takeoverUsesRemainingCollisionTime")
        crossing.setCampoState(.idle)
        for _ in 0..<60 { crossing.advance(dt: 1.0 / 60) }
        ok(crossing.zone == .compact && destination.alphaValue > 0.99 && destination.superview != nil,
           "panel.takeoverRestoresPendingDestination")
        crossing.setCampoState(.active(frame: .zero, cornerRadius: 45))
        crossing.show(.inert)
        ok(!crossing.hasCampoActivity, "panel.endedDeferredActivityDoesNotDelayClose")
        crossing.setCampoState(.idle)
        ok(crossing.zone == .inert, "panel.endedDeferredActivityDoesNotReturn")
        crossing.retireDisplay()
        let interruptedPanel = IslandPanel(screen: screen)
        let previous = NSView(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
        let current = NSView(frame: previous.frame)
        interruptedPanel.show(.compact(leading: previous, trailing: nil))
        for _ in 0..<60 { interruptedPanel.advance(dt: 1.0 / 60) }
        interruptedPanel.show(.compact(leading: current, trailing: nil))
        for _ in 0..<9 { interruptedPanel.advance(dt: 1.0 / 60) }
        let beforeTakeover = previous.alphaValue
        interruptedPanel.setCampoState(.active(frame: CGRect(x: 500, y: 880, width: 480, height: 90), cornerRadius: 45))
        var peak = previous.alphaValue
        for _ in 0..<10 {
            interruptedPanel.advance(dt: 1.0 / 60)
            peak = max(peak, previous.alphaValue)
        }
        ok(peak <= beforeTakeover + 0.001, "panel.takeoverNeverRevivesOutgoingContent (start=\(beforeTakeover) peak=\(peak))")
        interruptedPanel.retireDisplay()
        let hud = IslandPanel(screen: screen)
        var arrivalCount = 0
        hud.onContentRevealed = { arrivalCount += 1 }
        let level = NSView(frame: previous.frame)
        hud.show(.compact(leading: level, trailing: nil), momentary: true)
        hud.advance(dt: 1.0 / 60)
        ok(hud.awaitingArrival && arrivalCount == 0, "panel.hudDoesNotStartClockOnFirstFrame")
        for _ in 0..<60 { hud.advance(dt: 1.0 / 60) }
        ok(!hud.awaitingArrival && arrivalCount == 1 && level.alphaValue > 0.99, "panel.hudArrivalNotifiedOnce")
        hud.retireDisplay()
        let reduced = IslandPanel(screen: screen)
        reduced.reduceMotion = true
        let one = NSView(frame: previous.frame), two = NSView(frame: previous.frame)
        reduced.show(.compact(leading: one, trailing: nil))
        reduced.advance(dt: 1.0 / 120)
        reduced.show(.split(primary: one, adjunct: two), throughInert: true)
        reduced.advance(dt: 1.0 / 120)
        ok(!reduced.isContentCovered && one.alphaValue == 1 && two.alphaValue == 1 && reduced.displayedAdjunctShape != nil,
           "panel.reduceMotionShowsBothWithoutNeutralDetour")
        var ready = 0
        reduced.onCampoReady = { ready += 1 }
        reduced.setCampoState(.active(frame: .zero, cornerRadius: 45))
        reduced.advance(dt: 1.0 / 120)
        ok(ready == 1 && reduced.isCampoReady && reduced.displayedShape == reduced.geometry.inert && one.alphaValue == 0,
           "panel.reduceMotionTakeoverStillSignalsReady")
        reduced.setCampoState(.idle)
        reduced.advance(dt: 1.0 / 120)
        ok(one.alphaValue == 1 && two.alphaValue == 1 && ready == 1, "panel.reduceMotionRestoresBothOnRelease")
        let body = NSView(frame: CGRect(x: 0, y: 0, width: 260, height: 84))
        let tinyIcon = NSView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        reduced.show(.expanded(body, size: body.frame.size, type: nil, shape: .liveActivity, adjunct: tinyIcon))
        reduced.advance(dt: 1.0 / 60)
        if let pill = reduced.displayedAdjunctShape?.frame {
            let screenPoint = CGPoint(x: pill.midX, y: pill.minY + 3)
            let local = body.convert(reduced.convertPoint(fromScreen: screenPoint), from: nil)
            let p = CGPoint(x: local.x, y: body.bounds.height - local.y)
            ok(reduced.containsAdjunct(contentPoint: p) && !reduced.containsAdjunct(contentPoint: .zero),
               "panel.expandedAdjunctHitIncludesCapsulePadding")
            reduced.setCampoState(.dropPreview)
            ok(!reduced.containsAdjunct(contentPoint: p), "panel.coveredAdjunctCannotBeClicked")
        } else { ok(false, "panel.expandedAdjunctPresent") }
        reduced.retireDisplay()
        let musicPanel = IslandPanel(screen: screen)
        let albumArt = NSView(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
        let waveform = NSView(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
        musicPanel.show(.compact(leading: albumArt, trailing: waveform))
        for _ in 0..<60 { musicPanel.advance(dt: 1.0 / 60) }
        let musicRestW = musicPanel.displayedShape.frame.width
        let inertW = musicPanel.geometry.inert.frame.width
        musicPanel.setCampoState(.active(frame: CGRect(x: 500, y: 880, width: 480, height: 90), cornerRadius: 45))
        for _ in 0..<3 { musicPanel.advance(dt: 1.0 / 60) }   // 50 ms
        // Follow-up .frameChanged must NOT abort/snap the smooth ToInert shrink.
        musicPanel.setCampoState(.active(frame: CGRect(x: 500, y: 880, width: 480, height: 90), cornerRadius: 45))
        let midShrinkW = musicPanel.displayedShape.frame.width
        ok(midShrinkW < musicRestW - 5 && midShrinkW > inertW + 20 && albumArt.alphaValue > 0.2,
           "panel.campoTakeoverSmoothToInertShrink (restW=\(musicRestW) midW=\(midShrinkW) inertW=\(inertW) alpha=\(albumArt.alphaValue))")
        for _ in 0..<11 { musicPanel.advance(dt: 1.0 / 60) }   // +183 ms -> past collisionProgress (200 ms)
        ok(abs(musicPanel.displayedShape.frame.width - inertW) < 0.5 && albumArt.alphaValue < 0.01,
           "panel.campoTakeoverReachesInertAtCollision (w=\(musicPanel.displayedShape.frame.width) inertW=\(inertW) alpha=\(albumArt.alphaValue))")

        // 10. Returning from Campo Spotlight (.active -> .idle) into a 2-pill .split state must re-run 27.3 FromInert +
        // fresh mitosis (primary content & 2nd pill start at alpha 0, adjunct tucked at 0.5x behind primary, never popping in 1 frame).
        let splitPanel = IslandPanel(screen: screen)
        let primaryDot = NSView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        let adjunctArt = NSView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
        splitPanel.show(.split(primary: primaryDot, adjunct: adjunctArt))
        for _ in 0..<60 { splitPanel.advance(dt: 1.0 / 60) }
        let settledAdjunctW = splitPanel.displayedAdjunctShape?.frame.width ?? 0
        splitPanel.setCampoState(.active(frame: CGRect(x: 500, y: 880, width: 480, height: 90), cornerRadius: 45))
        for _ in 0..<15 { splitPanel.advance(dt: 1.0 / 60) }   // complete 200 ms ToInert collapse before dismiss
        splitPanel.setCampoState(.idle)
        let frame0AdjunctW = splitPanel.displayedAdjunctShape?.frame.width ?? 0
        ok(primaryDot.alphaValue < 0.01 && adjunctArt.alphaValue < 0.01
           && settledAdjunctW > 20 && frame0AdjunctW > 0 && frame0AdjunctW < settledAdjunctW * 0.75,
           "panel.campoReturnSplitStartsMitosisFromZero (pAlpha=\(primaryDot.alphaValue) aAlpha=\(adjunctArt.alphaValue) w0=\(frame0AdjunctW) wFull=\(settledAdjunctW))")
        for _ in 0..<60 { splitPanel.advance(dt: 1.0 / 60) }
        let restoredAdjunctW = splitPanel.displayedAdjunctShape?.frame.width ?? 0
        ok(primaryDot.alphaValue > 0.98 && adjunctArt.alphaValue > 0.98
           && abs(restoredAdjunctW - settledAdjunctW) < 0.5,
           "panel.campoReturnSplitSettlesFullMitosis (pAlpha=\(primaryDot.alphaValue) aAlpha=\(adjunctArt.alphaValue) w=\(restoredAdjunctW))")

        splitPanel.setCampoState(.dropPreview)
        splitPanel.advance(dt: 1.0 / 60)
        ok(primaryDot.alphaValue > 0.05 && primaryDot.alphaValue < 0.99
           && adjunctArt.alphaValue > 0.05 && adjunctArt.alphaValue < 0.99,
           "panel.dropPreviewFadesSmoothlyInsteadOfSnapping (p=\(primaryDot.alphaValue) a=\(adjunctArt.alphaValue))")
        for _ in 0..<60 { splitPanel.advance(dt: 1.0 / 60) }
        ok(primaryDot.alphaValue < 0.01 && adjunctArt.alphaValue < 0.01, "panel.dropPreviewHidesBothClients")
        splitPanel.setCampoState(.idle)
        splitPanel.advance(dt: 1.0 / 60)
        ok(primaryDot.alphaValue < 0.95 && adjunctArt.alphaValue < 0.95,
           "panel.dropPreviewExitFadesBackSmoothly (p=\(primaryDot.alphaValue) a=\(adjunctArt.alphaValue))")
        for _ in 0..<60 { splitPanel.advance(dt: 1.0 / 60) }
        let replacement = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        splitPanel.setCampoState(.active(frame: CGRect(x: 500, y: 880, width: 480, height: 90), cornerRadius: 45))
        for _ in 0..<4 { splitPanel.advance(dt: 1.0 / 60) }
        splitPanel.show(.compact(leading: replacement, trailing: nil))
        var flashed = false
        for _ in 0..<4 {
            splitPanel.advance(dt: 1.0 / 60)
            if replacement.superview != nil && replacement.alphaValue > 0 { flashed = true }
        }
        ok(!flashed, "panel.replacementNeverFlashesDuringTakeover")
        for _ in 0..<20 { splitPanel.advance(dt: 1.0 / 60) }
        splitPanel.setCampoState(.idle)
        for _ in 0..<60 { splitPanel.advance(dt: 1.0 / 60) }
        ok(replacement.alphaValue > 0.98 && adjunctArt.superview == nil, "panel.takeoverReturnsLatestClientWithoutOldAdjunct")

        // 11. Redocking from .dropPreview -> .active must stay cleanly pinned to inert without flashing live content,
        // and dismissing afterward (.idle) must restore Music and allow smooth privacy-indicator animation.
        let redockPanel = IslandPanel(screen: screen)
        let redockArt = NSView(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
        redockPanel.show(.compact(leading: redockArt, trailing: nil))
        for _ in 0..<60 { redockPanel.advance(dt: 1.0 / 60) }
        redockPanel.setCampoState(.dropPreview)
        redockPanel.advance(dt: 1.0 / 60)
        redockPanel.setCampoState(.active(frame: CGRect(x: 500, y: 880, width: 480, height: 90), cornerRadius: 45))
        redockPanel.advance(dt: 1.0 / 60)
        ok(abs(redockPanel.displayedShape.frame.width - redockPanel.geometry.inert.frame.width) < 0.5
           && redockArt.alphaValue < 0.01,
           "panel.campoRedockFromDropPreviewStaysInertNoFlash (w=\(redockPanel.displayedShape.frame.width) alpha=\(redockArt.alphaValue))")
        redockPanel.setCampoState(.idle)
        for _ in 0..<60 { redockPanel.advance(dt: 1.0 / 60) }
        ok(redockArt.alphaValue > 0.98 && redockPanel.displayedShape.frame.width > redockPanel.geometry.inert.frame.width + 20,
           "panel.campoRedockThenIdleRestoresMusic (w=\(redockPanel.displayedShape.frame.width) alpha=\(redockArt.alphaValue))")
    }
}
