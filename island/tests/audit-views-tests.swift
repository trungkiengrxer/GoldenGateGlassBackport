// Focused regression tests for island-views audit findings:
// AUD-P1-04 (FlipModel mid-flip nil gap), AUD-P2-01 (Timer tier width & Alarm snooze width),
// AUD-P2-02 (RTL hit-testing for AirDrop, Screen Recording, Battery), AUD-P2-04 (PackageGlyphView Reduce Motion),
// and AUD-P1-07 (compact Now Playing binary metrics verification).
import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import SwiftUI

private var passed = 0
private var failed = 0

private func check(_ condition: Bool, _ name: String, file: StaticString = #file, line: UInt = #line) {
    if condition {
        passed += 1
        print("OK   auditViews.\(name)")
    } else {
        failed += 1
        fputs("FAIL auditViews.\(name) (\(file):\(line))\n", stderr)
    }
}

private func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) <= eps }

@main enum AuditViewsTests {
    static func main() {
        testFlipModelMidFlipNilGap()
        testCompactNowPlayingMetrics()
        MainActor.assumeIsolated {
            testTimerExpandedTierUsesModelWidth()
            testAlarmSnoozeTrailingWidthUpdates()
            testRTLHitTestingAndRendering()
            testPackageGlyphReduceMotion()
        }
        print("audit-views-tests: \(passed) OK, \(failed) FAIL")
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: AUD-P1-04 - Now Playing FlipModel mid-flip nil gap

    static func testFlipModelMidFlipNilGap() {
        let a = NSImage(size: NSSize(width: 4, height: 4))
        let b = NSImage(size: NSSize(width: 4, height: 4))
        let c = NSImage(size: NSSize(width: 4, height: 4))

        // Track A settled -> Track B starts flip -> Track C sends nil mid-flip -> Track C artwork arrives before edge.
        // Must keep seed intact, keep isFlipping == true, and coalesce C via .buffered (never pop via .firstDraw).
        var f = FlipModel()
        check(f.react(to: a, backward: false) == .firstDraw, "flip.initialFirstDraw")
        check(f.react(to: b, backward: false) == .flip && f.isFlipping && f.targetFace == -1, "flip.startsToB")
        check(f.react(to: nil, backward: false) == .placeholder, "flip.midFlipNilReturnsPlaceholder")
        check(f.isFlipping && f.seed === a && f.pending == nil && f.targetFace == -1,
              "flip.midFlipNilKeepsSeedAndRotationAlive")
        check(f.react(to: c, backward: false) == .buffered && f.isFlipping && f.targetFace == -1,
              "flip.lateArtworkAfterMidFlipNilCoalescesInsteadOfFirstDraw")
        check(f.edge(-1) === c && !f.isFlipping && f.seed === c, "flip.edgeRevealsLateArtworkC")

        // Same scenario when replacement artwork after mid-flip nil is B itself (the previously pending cover).
        var fSame = FlipModel()
        _ = fSame.react(to: a, backward: false)
        _ = fSame.react(to: b, backward: false)
        _ = fSame.react(to: nil, backward: false)
        check(fSame.react(to: b, backward: false) == .buffered && fSame.isFlipping,
              "flip.rearrivingBTargetAfterMidFlipNilBuffers")
        check(fSame.edge(-1) === b && !fSame.isFlipping && fSame.seed === b, "flip.edgeRevealsB")

        // Mid-flip nil gap that reaches the edge without replacement artwork lands cleanly on placeholder,
        // settles shownFace == targetFace, keeps the previously shown seed, and lets subsequent artwork flip cleanly.
        var fNoArt = FlipModel()
        _ = fNoArt.react(to: a, backward: false)
        _ = fNoArt.react(to: b, backward: false)
        _ = fNoArt.react(to: nil, backward: false)
        check(fNoArt.edge(-1) == nil && !fNoArt.isFlipping && fNoArt.shownFace == -1 && fNoArt.seed === a,
              "flip.midFlipNilReachingEdgeSettlesCleanly")
        check(fNoArt.edge(-1) == nil, "flip.duplicateEdgeAfterPlaceholderIgnored")
        check(fNoArt.react(to: b, backward: false) == .flip && fNoArt.targetFace == -2 && fNoArt.isFlipping,
              "flip.unshownBAfterPlaceholderFlipsCleanly")
        check(fNoArt.edge(-2) === b && !fNoArt.isFlipping && fNoArt.seed === b,
              "flip.subsequentBRevealsAtNewEdge")

        // Settled nil gap (not flipping) still flips for a different cover and stays unchanged for the same cover.
        var settled = FlipModel()
        _ = settled.react(to: a, backward: false)
        check(settled.react(to: nil, backward: false) == .placeholder && !settled.isFlipping && settled.seed === a,
              "flip.settledNilKeepsSeed")
        check(settled.react(to: a, backward: false) == .unchanged && !settled.isFlipping,
              "flip.settledNilSameCoverUnchanged")
        _ = settled.react(to: nil, backward: false)
        check(settled.react(to: c, backward: true) == .flip && settled.targetFace == 1 && settled.edge(1) === c,
              "flip.settledNilDifferentCoverFlips")
    }

    // MARK: AUD-P1-07 - Compact Now Playing binary metrics verification

    static func testCompactNowPlayingMetrics() {
        // 27.3 NowPlayingUI binary: leading 20 + 2*4 = 28, trailing 16 + 2*4 = 24 (docs/RE-27-NOWPLAYING.md 2.1/2.2/5g).
        check(NowPlayingMetrics.compactLeadingSize(sensorHeight: 34) == CGSize(width: 28, height: 34),
              "nowPlaying.compactLeadingMatches273Binary")
        check(NowPlayingMetrics.compactTrailingSize(sensorHeight: 34) == CGSize(width: 24, height: 34),
              "nowPlaying.compactTrailingMatches273Binary")
    }

    // MARK: AUD-P2-01 - Timer expanded tier uses model.expandedSize.width

    @MainActor static func testTimerExpandedTierUsesModelWidth() {
        let timeStr = "12:34"
        let label = "Pasta"
        let narrowTier = TimerMetrics.selectExpandedTier(timeString: timeStr, label: label, in: 260)
        let wideTier = TimerMetrics.selectExpandedTier(timeString: timeStr, label: label, in: 340)
        check(wideTier.digits > narrowTier.digits,
              "timer.tierStepsUpForWiderContainer (\(narrowTier.digits) -> \(wideTier.digits))")

        func digitInkHeight(containerWidth: CGFloat) -> Int {
            let now = Date(timeIntervalSinceReferenceDate: 1000)
            let snap = TimerSnapshot(id: "t", title: label, duration: 900, remaining: 754, fireDate: nil, phase: .paused)
            let model = TimerViewModel(snapshot: snap, now: now)
            model.expandedSize = CGSize(width: containerWidth, height: TimerMetrics.expandedSize.height)
            let renderer = ImageRenderer(content: TimerExpandedView(model: model).background(Color.black))
            renderer.scale = 1
            guard let cg = renderer.cgImage else { return 0 }
            let rep = NSBitmapImageRep(cgImage: cg)
            // Sample the rightmost 90 pt where the countdown digits are drawn.
            let xStart = max(0, cg.width - 90)
            var minY = cg.height, maxY = -1
            for y in 0..<cg.height {
                for x in xStart..<cg.width {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.25 {
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
            return maxY >= minY ? (maxY - minY + 1) : 0
        }

        let hNarrow = digitInkHeight(containerWidth: 260)
        let hWide = digitInkHeight(containerWidth: 340)
        check(hNarrow > 0 && hWide > hNarrow + 3,
              "timer.expandedViewUsesModelExpandedWidth (\(hNarrow)pt @260 vs \(hWide)pt @340)")
    }

    // MARK: AUD-P2-01 - Alarm snooze trailing frame width updates dynamically

    @MainActor static func testAlarmSnoozeTrailingWidthUpdates() {
        let registry = ActivityRegistry {
            HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45,
                        minimalHeight: 34, expandedMaxWidth: 408, sensorWidth: 59)
        }
        let client = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        let t0 = Date()
        // Start with 1 hour + 1 second snooze ("1:00:01"), then tick down across the 1-hour boundary to "59:59",
        // and then across the 10-minute boundary to "9:59".
        let snoozed = AlarmSnapshot(id: "a1", hour: 7, minute: 30, title: "Wake", phase: .snoozed,
                                    allowsSnooze: true, firedDate: t0.addingTimeInterval(-60),
                                    snoozeDate: t0.addingTimeInterval(3601))
        client.apply(snoozed)
        client.setMode(.compact)

        let wHour = client.view(for: .compactTrailing)?.frame.width ?? 0
        let pubHour = registry.activities.first?.surfaces[.compactTrailing]?.width ?? 0
        check(wHour > 0 && near(wHour, pubHour), "alarm.initialHourTrailingWidth (\(wHour) vs \(pubHour))")

        client.tick(now: t0.addingTimeInterval(2)) // remaining = 3599s -> "59:59"
        let wTwoDigitMin = client.view(for: .compactTrailing)?.frame.width ?? 0
        let pubTwoDigitMin = registry.activities.first?.surfaces[.compactTrailing]?.width ?? 0
        check(wTwoDigitMin > 0 && wTwoDigitMin < wHour - 4 && near(wTwoDigitMin, pubTwoDigitMin),
              "alarm.trailingShrinksHourToMinutes (\(wHour) -> \(wTwoDigitMin), pub=\(pubTwoDigitMin))")

        client.tick(now: t0.addingTimeInterval(3002)) // remaining = 599s -> "9:59"
        let wOneDigitMin = client.view(for: .compactTrailing)?.frame.width ?? 0
        let pubOneDigitMin = registry.activities.first?.surfaces[.compactTrailing]?.width ?? 0
        check(wOneDigitMin > 0 && wOneDigitMin < wTwoDigitMin - 4 && near(wOneDigitMin, pubOneDigitMin),
              "alarm.trailingShrinksTenToNineMinutes (\(wTwoDigitMin) -> \(wOneDigitMin), pub=\(pubOneDigitMin))")
    }

    // MARK: AUD-P2-02 - RTL hit-testing (AirDrop, Screen Recording, Battery)

    @MainActor static func testRTLHitTestingAndRendering() {
        func render(_ view: some View, scale: CGFloat = 2) -> NSBitmapImageRep? {
            let r = ImageRenderer(content: view)
            r.scale = scale
            return r.cgImage.map(NSBitmapImageRep.init(cgImage:))
        }
        func srgb(_ rep: NSBitmapImageRep?, at p: CGPoint, scale: CGFloat = 2) -> (r: Double, g: Double, b: Double)? {
            guard let rep,
                  let c = rep.colorAt(x: Int((p.x * scale).rounded()), y: Int((p.y * scale).rounded()))?
                    .usingColorSpace(.sRGB) else { return nil }
            return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        }

        // 1. AirDrop expanded progress ring
        let progress = AirDropProgress(fraction: 0.4, itemCount: 1, isFinished: false)
        let ps = AirDropMetrics.expandedProgressSize(progress: progress, subtitle: "12 MB of 40 MB", obstruction: .zero)
        let ringLTR = AirDropMetrics.expandedRingFrame(in: ps, isRTL: false)
        let ringRTL = AirDropMetrics.expandedRingFrame(in: ps, isRTL: true)
        check(near(ringLTR.minX, ps.width - AirDropMetrics.progressInsets.trailing - AirDropMetrics.expandedRingSize),
              "rtl.airDropRingLTR (\(ringLTR))")
        check(near(ringRTL.minX, ps.width - ringLTR.maxX) && near(ringRTL.minY, ringLTR.minY) && ringRTL.size == ringLTR.size,
              "rtl.airDropRingMirrors (\(ringRTL))")
        let adProgRTL = render(AirDropExpandedProgress(progress: progress, subtitle: "12 MB of 40 MB", obstruction: .zero)
            .environment(\.layoutDirection, .rightToLeft).background(Color.black))
        let adStopPx = srgb(adProgRTL, at: CGPoint(x: ringRTL.midX, y: ringRTL.midY))
        let adOldLTRPx = srgb(adProgRTL, at: CGPoint(x: ringLTR.midX, y: ringLTR.midY))
        check(adStopPx.map { $0.b > 0.7 && $0.r < 0.3 } ?? false,
              "rtl.airDropRingHitsRenderedStopSquare (\(String(describing: adStopPx)))")
        check(adOldLTRPx.map { $0.b < 0.3 } ?? true,
              "rtl.airDropOldLTRPositionIsNotStopSquare (\(String(describing: adOldLTRPx)))")

        // 2. AirDrop ReadyForOpen dual buttons (Show in Finder + Open)
        let dualSize = AirDropMetrics.expandedReadyForOpenSize(title: "Received photo.jpg", subtitle: "From Kien", hasShowInFinder: true)
        let dualLTR = AirDropMetrics.readyButtonFrames(in: dualSize, hasShowInFinder: true, language: "en", isRTL: false)
        let dualRTL = AirDropMetrics.readyButtonFrames(in: dualSize, hasShowInFinder: true, language: "en", isRTL: true)
        check(dualLTR.showInFinder != nil && dualRTL.showInFinder != nil, "rtl.airDropDualPresent")
        if let sfL = dualLTR.showInFinder, let sfR = dualRTL.showInFinder {
            check(near(sfR.minX, dualSize.width - sfL.maxX) && near(dualRTL.open.minX, dualSize.width - dualLTR.open.maxX),
                  "rtl.airDropDualMirrors (sf: \(sfL.minX)->\(sfR.minX), open: \(dualLTR.open.minX)->\(dualRTL.open.minX))")
            check(sfR.minX > dualRTL.open.minX, "rtl.airDropShowInFinderIsOnRightInRTL")
            let adDualRTL = render(AirDropExpandedReadyForOpen(title: "Received photo.jpg", subtitle: "From Kien",
                                                               onShowInFinder: {}, onOpen: {})
                .environment(\.layoutDirection, .rightToLeft).background(Color.black), scale: 1)
            // Sample near top edge of each capsule to avoid text glyphs.
            let pxOpen = srgb(adDualRTL, at: CGPoint(x: dualRTL.open.midX, y: dualRTL.open.minY + 3), scale: 1)
            let pxSF = srgb(adDualRTL, at: CGPoint(x: sfR.midX, y: sfR.minY + 3), scale: 1)
            check(pxOpen.map { $0.r > 0.2 && $0.b > 0.2 } ?? false && pxSF.map { $0.r > 0.2 && $0.b > 0.2 } ?? false,
                  "rtl.airDropDualHitsCapsules (\(String(describing: pxOpen)), \(String(describing: pxSF)))")
        }
        let singleLTR = AirDropMetrics.readyButtonFrames(in: dualSize, hasShowInFinder: false, language: "en", isRTL: false)
        let singleRTL = AirDropMetrics.readyButtonFrames(in: dualSize, hasShowInFinder: false, language: "en", isRTL: true)
        check(singleLTR.open == singleRTL.open && singleRTL.showInFinder == nil, "rtl.airDropSingleButtonSymmetric")

        // 3. Screen Recording stop button
        let srSize = ScreenRecordingMetrics.expandedSize(obstruction: 34)
        let stopLTR = ScreenRecordingMetrics.stopButtonFrame(in: srSize, isRTL: false)
        let stopRTL = ScreenRecordingMetrics.stopButtonFrame(in: srSize, isRTL: true)
        check(stopLTR == CGRect(x: 210, y: 10, width: 40, height: 40), "rtl.screenRecordingStopLTR (\(stopLTR))")
        check(stopRTL == CGRect(x: 10, y: 10, width: 40, height: 40), "rtl.screenRecordingStopRTL (\(stopRTL))")
        let srRTL = render(ScreenRecordingExpanded(startDate: Date(), obstructionHeight: 34)
            .environment(\.layoutDirection, .rightToLeft).background(Color.black))
        let stopCenterPx = srgb(srRTL, at: CGPoint(x: stopRTL.midX, y: stopRTL.midY))
        let stopOldLTRPx = srgb(srRTL, at: CGPoint(x: stopLTR.midX, y: stopLTR.midY))
        check(stopCenterPx.map { $0.r > 0.8 && $0.g < 0.4 && $0.b < 0.4 } ?? false,
              "rtl.screenRecordingStopHitsRedSquare (\(String(describing: stopCenterPx)))")
        check(stopOldLTRPx.map { $0.r < 0.4 } ?? true,
              "rtl.screenRecordingOldLTRPositionIsNotStopSquare (\(String(describing: stopOldLTRPx)))")

        // 4. Low Battery warning Low Power Mode button
        let batSize = BannerMetrics.batteryExpandedSize(hasBottomLine: true)
        let lpmLTR = BannerMetrics.lowPowerButtonFrame(in: batSize, isRTL: false)
        let lpmRTL = BannerMetrics.lowPowerButtonFrame(in: batSize, isRTL: true)
        check(lpmLTR == CGRect(x: 233.5, y: 12.5, width: 54, height: 35), "rtl.lowPowerButtonLTR (\(lpmLTR))")
        check(lpmRTL == CGRect(x: 12.5, y: 12.5, width: 54, height: 35), "rtl.lowPowerButtonRTL (\(lpmRTL))")
        let warningLPM = BatteryState(level: 0.1, isCharging: false, isLowPowerMode: true, isWarning: true)
        for rtl in [false, true] {
            let dir: LayoutDirection = rtl ? .rightToLeft : .leftToRight
            let rect = BannerMetrics.lowPowerButtonFrame(in: batSize, isRTL: rtl)
            let batShot = render(BatteryWarningExpanded(state: warningLPM, onLowPowerMode: {})
                .environment(\.layoutDirection, dir).background(Color.black))
            // Sample near top-center of the yellow LPM button pill (y = minY + 4, above the 15pt centered battery glyph).
            let px = srgb(batShot, at: CGPoint(x: rect.midX, y: rect.minY + 4))
            let oppRect = BannerMetrics.lowPowerButtonFrame(in: batSize, isRTL: !rtl)
            let oppPx = srgb(batShot, at: CGPoint(x: oppRect.midX, y: oppRect.minY + 4))
            check(px.map { $0.r > 0.7 && $0.g > 0.5 && $0.b < 0.2 } ?? false,
                  "rtl.lowPowerButtonHitsRenderedPill(rtl=\(rtl), px=\(String(describing: px)))")
            check(oppPx.map { $0.r < 0.3 && $0.g < 0.3 } ?? true,
                  "rtl.lowPowerButtonOppositeSideClear(rtl=\(rtl), oppPx=\(String(describing: oppPx)))")
        }
    }

    // MARK: AUD-P2-04 - Reduce Motion on PackageGlyphView / PackageHostView

    @MainActor static func testPackageGlyphReduceMotion() {
        func hasAnyAnimations(_ layer: CALayer) -> Bool {
            if let keys = layer.animationKeys(), !keys.isEmpty { return true }
            return (layer.sublayers ?? []).contains(where: hasAnyAnimations)
        }

        check(!PackageHostView.shouldAnimateTransition(from: nil, reduceMotion: false), "reduceMotion.initialNeverAnimates")
        check(PackageHostView.shouldAnimateTransition(from: "pause", reduceMotion: false), "reduceMotion.animatesWhenOff")
        check(!PackageHostView.shouldAnimateTransition(from: "pause", reduceMotion: true), "reduceMotion.skipsAnimationWhenOn")

        let box = NowPlayingMetrics.centerControlBox
        let reducedView = PackageHostView(.playPause)
        reducedView.apply(state: "pause", box: box, flipped: false, reduceMotion: true)
        reducedView.apply(state: "play", box: box, flipped: false, reduceMotion: true)
        let reducedAnimated = reducedView.layer.map(hasAnyAnimations) ?? false
        check(!reducedAnimated, "reduceMotion.packageHostAddsNoCAAnimationsWhenReduced")

        let normalView = PackageHostView(.playPause)
        normalView.apply(state: "pause", box: box, flipped: false, reduceMotion: false)
        normalView.apply(state: "play", box: box, flipped: false, reduceMotion: false)
        let normalAnimated = normalView.layer.map(hasAnyAnimations) ?? false
        check(normalAnimated, "reduceMotion.packageHostAnimatesWhenNotReduced")
    }
}
