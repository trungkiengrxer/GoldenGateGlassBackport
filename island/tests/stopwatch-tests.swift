// Maintained, window-free Stopwatch state/action/metrics/render/slot/lock regressions.
// No daemon stopwatches are created or mutated during tests.
import AppKit
import Foundation
import ObjectiveC
import SwiftUI

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK  " : "FAIL") stopwatch.\(name)")
    if !value { failures += 1 }
}

@objc final class StopwatchObjectFixture: NSObject, NSMutableCopying {
    @objc var identifier: NSString
    @objc var state: Int64
    @objc var startDate: NSDate?
    @objc var offset: Double
    @objc var currentInterval: Double
    @objc var previousLapsTotalInterval: Double
    @objc var laps: NSArray
    @objc var title: NSString?

    init(id: String, state: Int64, startDate: Date?, offset: Double, currentInterval: Double,
         previousLapsTotalInterval: Double, laps: [Double], title: String?) {
        self.identifier = id as NSString
        self.state = state
        self.startDate = startDate as NSDate?
        self.offset = offset
        self.currentInterval = currentInterval
        self.previousLapsTotalInterval = previousLapsTotalInterval
        self.laps = laps.map { NSNumber(value: $0) } as NSArray
        self.title = title as NSString?
    }

    func mutableCopy(with zone: NSZone? = nil) -> Any {
        StopwatchObjectFixture(
            id: identifier as String, state: state, startDate: startDate as Date?,
            offset: offset, currentInterval: currentInterval,
            previousLapsTotalInterval: previousLapsTotalInterval,
            laps: (laps as? [NSNumber])?.map(\.doubleValue) ?? [],
            title: title as String?
        )
    }
}

@objc final class StopwatchProxySpy: NSObject {
    var calls: [String] = []
    @objc func didPauseLapTimerForStopwatch(_ s: AnyObject, withCompletion c: @escaping (AnyObject?) -> Void) { calls.append("pause"); c(nil) }
    @objc func didResumeLapTimerForStopwatch(_ s: AnyObject, withCompletion c: @escaping (AnyObject?) -> Void) { calls.append("resume"); c(nil) }
    @objc func didLapLapTimerForStopwatch(_ s: AnyObject, withCompletion c: @escaping (AnyObject?) -> Void) { calls.append("lap"); c(nil) }
    @objc func didResetLapTimerForStopwatch(_ s: AnyObject, withCompletion c: @escaping (AnyObject?) -> Void) { calls.append("reset"); c(nil) }
}

@objc final class StopwatchConnectionProviderSpy: NSObject {
    let proxy = StopwatchProxySpy()
    @objc func performRemoteBlock(_ block: @escaping (AnyObject) -> Void, withErrorHandler eh: AnyObject?) { block(proxy) }
    @objc func invalidate() {}
}

@objc final class StopwatchManagerFixture: NSObject {
    var operation = ""
    var lastStopwatch: NSObject?
    var lastSender: AnyObject?
    var lastSourceIdentifier: String?

    private func record(_ op: String, _ sw: NSObject, _ sender: AnyObject?) -> NSObject {
        operation = op
        lastStopwatch = sw
        lastSender = sender
        let sel = NSSelectorFromString("sourceIdentifier")
        if let sender, sender.responds(to: sel),
           let id = sender.perform(sel)?.takeUnretainedValue() as? String {
            lastSourceIdentifier = id
        } else {
            lastSourceIdentifier = nil
        }
        return NSObject()
    }

    @objc(didPauseLapTimerForStopwatch:sender:)
    func didPause(_ sw: NSObject, sender: AnyObject?) -> NSObject { record("pause", sw, sender) }
    @objc(didResumeLapTimerForStopwatch:sender:)
    func didResume(_ sw: NSObject, sender: AnyObject?) -> NSObject { record("resume", sw, sender) }
    @objc(didLapLapTimerForStopwatch:sender:)
    func didLap(_ sw: NSObject, sender: AnyObject?) -> NSObject { record("lap", sw, sender) }
    @objc(didResetLapTimerForStopwatch:sender:)
    func didReset(_ sw: NSObject, sender: AnyObject?) -> NSObject { record("reset", sw, sender) }
}

private func circleCenter(in image: CGImage, xRange: Range<Int>? = nil,
                          predicate: (UInt8, UInt8, UInt8) -> Bool) -> CGPoint? {
    let w = image.width, h = image.height
    guard w > 0, h > 0 else { return nil }
    let xs = xRange ?? 0..<w
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sx = 0.0, sy = 0.0, count = 0.0
    for y in 0..<h {
        for x in xs {
            let i = (y * w + x) * 4
            if pixels[i + 3] > 200 && predicate(pixels[i], pixels[i + 1], pixels[i + 2]) {
                sx += Double(x); sy += Double(y); count += 1
            }
        }
    }
    guard count > 100 else { return nil }
    return CGPoint(x: sx / count, y: sy / count)
}

@main enum StopwatchTests {
    static func main() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. State mapping (26.6 MTStopwatchState: 0=Stopped, 1=Paused, 2=Running, 3=Unknown)
        check(StopwatchStateMapper.map(id: "sw1", state: 0, startDate: nil, offset: 0,
            previousLapsTotalInterval: 0, laps: [], title: nil) == nil, "stoppedProducesNoActivity")
        check(StopwatchStateMapper.map(id: "sw1", state: 3, startDate: t0, offset: 0,
            previousLapsTotalInterval: 0, laps: [], title: nil) == nil, "unknownStateFailsClosed")
        check(StopwatchStateMapper.map(id: "", state: 2, startDate: t0, offset: 0,
            previousLapsTotalInterval: 0, laps: [], title: nil) == nil, "emptyIDFailsClosed")
        check(StopwatchStateMapper.map(id: "sw1", state: 2, startDate: nil, offset: 0,
            previousLapsTotalInterval: 0, laps: [], title: nil) == nil, "runningWithoutStartDateFailsClosed")
        check(StopwatchStateMapper.map(id: "sw1", state: 1, startDate: nil, offset: -1,
            previousLapsTotalInterval: 0, laps: [], title: nil) == nil, "negativeOffsetRejected")
        check(StopwatchStateMapper.map(id: "sw1", state: 1, startDate: nil, offset: 5,
            previousLapsTotalInterval: .nan, laps: [], title: nil) == nil, "nanPreviousLapsRejected")

        let running = StopwatchStateMapper.map(id: "sw1", state: 2, startDate: t0, offset: 4.25,
            previousLapsTotalInterval: 10.5, laps: [10.5], title: nil)!
        check(running.phase == .running && running.title == "Stopwatch", "runningFallbackTitle")
        check(running.lapNumber == 2 && running.showsLapRow, "oneCompletedLapShowsLap2")
        let t1 = t0.addingTimeInterval(5.25)
        check(abs(running.currentLapInterval(at: t1) - 9.5) < 0.001, "currentLapAddsOffsetAndElapsed")
        check(abs(running.totalInterval(at: t1) - 20.0) < 0.001, "totalAddsPreviousLapsAndCurrentLap")

        let lap1 = StopwatchStateMapper.map(id: "sw0", state: 2, startDate: t0, offset: 0,
            previousLapsTotalInterval: 0, laps: [], title: "Run")!
        check(lap1.lapNumber == 1 && !lap1.showsLapRow, "firstLapHidesRedundantLapRow")
        check(abs(lap1.armElapsedPortion(at: t0.addingTimeInterval(15)) - 0.25) < 0.001, "armRotatesOneTurnPer60s")
        check(abs(lap1.armElapsedPortion(at: t0.addingTimeInterval(75)) - 0.25) < 0.001, "armWrapsAfter60s")

        let paused = StopwatchStateMapper.map(id: "sw2", state: 1, startDate: nil, offset: 3.0,
            previousLapsTotalInterval: 20.0, laps: [10.5, 9.5], title: "  ")!
        check(paused.phase == .paused && paused.lapNumber == 3 && paused.showsLapRow, "pausedPreservesLap3")
        check(abs(paused.currentLapInterval(at: t0.addingTimeInterval(999)) - 3.0) < 0.001, "pausedLapDoesNotAdvance")
        check(abs(paused.totalInterval(at: t0.addingTimeInterval(999)) - 23.0) < 0.001, "pausedTotalDoesNotAdvance")

        // 2. Selection & duplicate rejection
        check(StopwatchSelection.active(from: [paused, running])?.id == "sw1", "runningPrecedesPaused")
        check(StopwatchSelection.active(from: [paused, paused]) == nil, "duplicateIDRejected")

        // 3. Formatting (27.3 ClockAngel compact threshold 3600s, showsMilliseconds=false; expanded MM:SS.cc)
        check(StopwatchMetrics.formatCompact(0) == "0:00", "compactZero")
        check(StopwatchMetrics.formatCompact(59.99) == "0:59", "compactFloorsSeconds")
        check(StopwatchMetrics.formatCompact(3599.9) == "59:59", "compactUnderHour")
        check(StopwatchMetrics.formatCompact(3600) == "1:00:00", "compactAtOneHour")
        check(StopwatchMetrics.formatExpanded(0) == "00:00.00", "expandedZero")
        check(StopwatchMetrics.formatExpanded(14.759) == "00:14.75", "expandedFloorsCentiseconds")
        check(StopwatchMetrics.formatExpanded(3661.2) == "1:01:01", "expandedHourDropsCentiseconds")

        // 4. 27.3 binary metrics & hit-testing (LTR, RTL, obstruction clearance)
        check(StopwatchMetrics.expandedSize == CGSize(width: 260, height: 63), "expandedSizeMatchesClockAngel")
        check(StopwatchMetrics.expandedHorizontalPadding == 11, "expandedPaddingMatches273")
        check(StopwatchMetrics.expandedCountupFontSize == 23, "countupFontMatches273")
        check(StopwatchMetrics.expandedLapFontSize == 11, "lapFontMatches273")
        check(StopwatchMetrics.expandedLapSpacing == 6, "lapSpacingMatches273")
        check(StopwatchMetrics.compactIconSize == 15 && StopwatchMetrics.compactObstructedIconSize == 13, "compactIconMatches273")
        check(StopwatchMetrics.compactBigFontSize == 13 && StopwatchMetrics.compactObstructedBigFontSize == 12, "compactFontMatches273")

        check(StopwatchMetrics.action(at: CGPoint(x: 30, y: 31), phase: .running) == .pause, "runningPrimaryHitIsPause")
        check(StopwatchMetrics.action(at: CGPoint(x: 76, y: 31), phase: .running) == .lap, "runningSecondaryHitIsLap")
        check(StopwatchMetrics.action(at: CGPoint(x: 30, y: 31), phase: .paused) == .resume, "pausedPrimaryHitIsResume")
        check(StopwatchMetrics.action(at: CGPoint(x: 76, y: 31), phase: .paused) == .reset, "pausedSecondaryHitIsReset")
        check(StopwatchMetrics.action(at: CGPoint(x: 200, y: 31), phase: .running) == nil, "textAreaCollapsesIsland")
        check(StopwatchMetrics.action(at: CGPoint(x: 230, y: 31), phase: .running, isRTL: true) == .pause, "rtlPrimaryMirrors")
        check(StopwatchMetrics.action(at: CGPoint(x: 184, y: 31), phase: .running, isRTL: true) == .lap, "rtlSecondaryMirrors")

        let wideObstruction = CGRect(x: -55, y: 0, width: 110, height: 34)
        let grown = StopwatchMetrics.expandedSize(obstruction: wideObstruction, isRTL: false)
        check(grown.width > StopwatchMetrics.expandedSize.width && grown.height == 63, "obstructionGrowsExpandedWidth")

        // 5. Action policy & MTStopwatch mutation parity with MTStopwatchViewModel
        check(StopwatchActionPolicy.allows(.pause, expected: running, current: running), "pauseAllowedWhileRunning")
        check(StopwatchActionPolicy.allows(.lap, expected: running, current: running), "lapAllowedWhileRunning")
        check(!StopwatchActionPolicy.allows(.reset, expected: running, current: running), "resetRejectedWhileRunning")
        check(StopwatchActionPolicy.allows(.resume, expected: paused, current: paused), "resumeAllowedWhilePaused")
        check(StopwatchActionPolicy.allows(.reset, expected: paused, current: paused), "resetAllowedWhilePaused")
        check(!StopwatchActionPolicy.allows(.lap, expected: paused, current: paused), "lapRejectedWhilePaused")
        check(!StopwatchActionPolicy.allows(.pause, expected: running, current: paused), "staleActionRejected")

        let mgr = StopwatchManagerFixture()
        let rawRun = StopwatchObjectFixture(id: "sw1", state: 2, startDate: t0, offset: 4.25,
            currentInterval: 0, previousLapsTotalInterval: 10.5, laps: [10.5], title: nil)
        let lapFuture = MobileStopwatchBridge.submit(.lap, stopwatch: rawRun, snapshot: running, manager: mgr, now: t1)
        let lapSw = mgr.lastStopwatch as? StopwatchObjectFixture
        check(lapFuture != nil && mgr.operation == "lap" && lapSw?.state == 2 &&
              abs((lapSw?.previousLapsTotalInterval ?? 0) - 20.0) < 0.001 &&
              (lapSw?.laps.count ?? 0) == 2 &&
              abs((lapSw?.offset ?? -1)) < 0.001, "lapMutationMatchesMTStopwatchViewModel")
        check(mgr.lastSourceIdentifier == StopwatchActivityClient.bundleID, "senderProvidesMTSourceIdentifier")

        _ = MobileStopwatchBridge.submit(.pause, stopwatch: rawRun, snapshot: running, manager: mgr, now: t1)
        let pauseSw = mgr.lastStopwatch as? StopwatchObjectFixture
        check(mgr.operation == "pause" && pauseSw?.state == 1 &&
              pauseSw?.startDate == nil &&
              abs((pauseSw?.offset ?? 0) - 9.5) < 0.001, "pauseMutationMatchesMTStopwatchViewModel")

        let rawPaused = StopwatchObjectFixture(id: "sw2", state: 1, startDate: nil, offset: 3.0,
            currentInterval: 0, previousLapsTotalInterval: 20.0, laps: [10.5, 9.5], title: nil)
        _ = MobileStopwatchBridge.submit(.resume, stopwatch: rawPaused, snapshot: paused, manager: mgr, now: t1)
        let resumeSw = mgr.lastStopwatch as? StopwatchObjectFixture
        check(mgr.operation == "resume" && resumeSw?.state == 2 &&
              (resumeSw?.startDate as Date?) == t1 &&
              abs((resumeSw?.offset ?? 0) - 3.0) < 0.001, "resumeMutationMatchesMTStopwatchViewModel")

        _ = MobileStopwatchBridge.submit(.reset, stopwatch: rawPaused, snapshot: paused, manager: mgr, now: t1)
        let resetSw = mgr.lastStopwatch as? StopwatchObjectFixture
        check(mgr.operation == "reset" && resetSw?.state == 0 &&
              resetSw?.startDate == nil &&
              (resetSw?.offset ?? -1) == 0 &&
              (resetSw?.previousLapsTotalInterval ?? -1) == 0 &&
              (resetSw?.laps.count ?? -1) == 0, "resetMutationMatchesMTStopwatchViewModel")

        check(MobileStopwatchBridge.submit(.pause, stopwatch: rawRun, snapshot: running, manager: NSObject(), now: t1) == nil,
              "incompatibleManagerFailsClosed")

        // 6. Real MobileTimer ABI compatibility check & fault isolation
        check(MobileStopwatchBridge.compatibilityFailure() == nil, "hostMobileTimerStopwatchABIPasses")
        check(MobileStopwatchBridge.compatibilityFailure(classes: { _ in nil }) != nil, "missingStopwatchClassFailsClosed")

        // Real host MTStopwatch + MTStopwatchManager (isolated via spy connectionProvider, zero daemon IPC):
        // proves mutableCopyWithZone: works without NSMutableCopying conformance AND sender satisfies MTSource.
        if let realCls = NSClassFromString("MTStopwatch") as? NSObject.Type,
           let realMgrCls = NSClassFromString("MTStopwatchManager") as? NSObject.Type {
            let realSw = realCls.init()
            check(!(realSw is NSMutableCopying), "realMTStopwatchDoesNotConformToNSMutableCopying")
            let realFut = MobileStopwatchBridge.submit(.pause, stopwatch: realSw, snapshot: running, manager: mgr, now: t1)
            check(realFut != nil && (mgr.lastStopwatch?.value(forKey: "state") as? NSNumber)?.int64Value == 1 &&
                  mgr.lastSourceIdentifier == StopwatchActivityClient.bundleID,
                  "realMTStopwatchSubmitsWithoutNSMutableCopyingConformance")

            let realMgr = realMgrCls.init()
            let connSpy = StopwatchConnectionProviderSpy()
            realMgr.setValue(connSpy, forKey: "connectionProvider")
            let f1 = MobileStopwatchBridge.submit(.pause, stopwatch: realSw, snapshot: running, manager: realMgr, now: t1)
            let f2 = MobileStopwatchBridge.submit(.lap, stopwatch: realSw, snapshot: running, manager: realMgr, now: t1)
            let f3 = MobileStopwatchBridge.submit(.resume, stopwatch: realSw, snapshot: paused, manager: realMgr, now: t1)
            let f4 = MobileStopwatchBridge.submit(.reset, stopwatch: realSw, snapshot: paused, manager: realMgr, now: t1)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            check(f1 != nil && f2 != nil && f3 != nil && f4 != nil &&
                  connSpy.proxy.calls == ["pause", "lap", "resume", "reset"],
                  "realMTStopwatchManagerDispatchesAllFourActionsCleanly")
        } else {
            check(false, "realMTStopwatchDoesNotConformToNSMutableCopying")
            check(false, "realMTStopwatchSubmitsWithoutNSMutableCopyingConformance")
            check(false, "realMTStopwatchManagerDispatchesAllFourActionsCleanly")
        }

        // 7. Rendered control placement matches hit-test geometry (LTR & RTL, scale 2)
        // Dark-orange 30% accent button fill (~76,45,0) is distinct from bright-orange digits (~255,149,0);
        // gray 0.22 secondary circle (~56,56,56) is unique to the second button.
        let primaryFill: (UInt8, UInt8, UInt8) -> Bool = { r, g, b in r >= 50 && r <= 125 && g >= 25 && g <= 80 && b <= 20 }
        let secondaryFill: (UInt8, UInt8, UInt8) -> Bool = { r, g, b in
            r >= 40 && r <= 85 && abs(Int(r) - Int(g)) <= 8 && abs(Int(g) - Int(b)) <= 8
        }
        let vm = StopwatchViewModel(running, now: t1)
        let ltrRenderer = ImageRenderer(content: StopwatchExpandedView(model: vm).background(Color.black))
        ltrRenderer.scale = 2
        if let img = ltrRenderer.cgImage,
           let pCenter = circleCenter(in: img, xRange: 0..<(img.width / 2), predicate: primaryFill),
           let sCenter = circleCenter(in: img, predicate: secondaryFill) {
            let pPt = CGPoint(x: pCenter.x / 2, y: pCenter.y / 2)
            let sPt = CGPoint(x: sCenter.x / 2, y: sCenter.y / 2)
            let expP = StopwatchMetrics.primaryButtonFrame(in: StopwatchMetrics.expandedSize, isRTL: false)
            let expS = StopwatchMetrics.secondaryButtonFrame(in: StopwatchMetrics.expandedSize, isRTL: false)
            check(abs(pPt.x - expP.midX) < 1.5 && abs(pPt.y - expP.midY) < 1.5,
                  "renderedPrimaryButtonMatchesLTRHitFrame")
            check(abs(sPt.x - expS.midX) < 1.5 && abs(sPt.y - expS.midY) < 1.5,
                  "renderedSecondaryButtonMatchesLTRHitFrame")
        } else {
            check(false, "renderedPrimaryButtonMatchesLTRHitFrame")
            check(false, "renderedSecondaryButtonMatchesLTRHitFrame")
        }

        let rtlRenderer = ImageRenderer(content: StopwatchExpandedView(model: vm)
            .environment(\.layoutDirection, .rightToLeft).background(Color.black))
        rtlRenderer.scale = 2
        if let img = rtlRenderer.cgImage,
           let pCenter = circleCenter(in: img, xRange: (img.width / 2)..<img.width, predicate: primaryFill),
           let sCenter = circleCenter(in: img, predicate: secondaryFill) {
            let pPt = CGPoint(x: pCenter.x / 2, y: pCenter.y / 2)
            let sPt = CGPoint(x: sCenter.x / 2, y: sCenter.y / 2)
            let expP = StopwatchMetrics.primaryButtonFrame(in: StopwatchMetrics.expandedSize, isRTL: true)
            let expS = StopwatchMetrics.secondaryButtonFrame(in: StopwatchMetrics.expandedSize, isRTL: true)
            check(abs(pPt.x - expP.midX) < 1.5 && abs(pPt.y - expP.midY) < 1.5,
                  "renderedPrimaryButtonMatchesRTLHitFrame")
            check(abs(sPt.x - expS.midX) < 1.5 && abs(sPt.y - expS.midY) < 1.5,
                  "renderedSecondaryButtonMatchesRTLHitFrame")
        } else {
            check(false, "renderedPrimaryButtonMatchesRTLHitFrame")
            check(false, "renderedSecondaryButtonMatchesRTLHitFrame")
        }

        // Compact glyph renders in both running & paused states
        let runGlyph = ImageRenderer(content: StopwatchGlyphView(elapsedPortion: 0.25, phase: .running, size: 15))
        let pauseGlyph = ImageRenderer(content: StopwatchGlyphView(elapsedPortion: 0.25, phase: .paused, size: 15))
        check(runGlyph.cgImage != nil && pauseGlyph.cgImage != nil, "stopwatchGlyphRendersRunningAndPaused")

        // 8. Lock screen policy fails closed (does not inherit Timer exception)
        check(!LockScreenPolicy.allowsDisplay(.client("1/clock-stopwatch"), bundleID: StopwatchActivityClient.bundleID,
            isAirDropFinished: false, mode: .lockedLogin, activityKind: "stopwatch",
            showLiveActivities: true, showsOnLockScreen: false), "stopwatchHiddenOnLockScreen")
        check(!LockScreenPolicy.allowsUserExpansion(.client("1/clock-stopwatch"), bundleID: StopwatchActivityClient.bundleID,
            mode: .lockedLogin, activityKind: "stopwatch",
            showLiveActivities: true, showsOnLockScreen: false, allowsLockScreenExpansion: false),
            "stopwatchCannotExpandOnLockScreen")

        // 9. ClockAngel single-slot arbitration: Alarm > Timer > Stopwatch
        let registry = ActivityRegistry { HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45,
            minimalHeight: 34, expandedMaxWidth: 408, sensorWidth: 59) }
        let stopwatch = StopwatchActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        stopwatch.isLocked = { false }
        stopwatch.apply(running)
        check(registry.activities.first?.kind == "stopwatch", "stopwatchPublishesWhenSlotFree")
        check(registry.activities.first?.showsOnLockScreen == false, "stopwatchPublishesShowsOnLockScreenFalse")
        check(registry.activities.first?.interactiveRects[.expanded]?.count == 2, "stopwatchPublishesTwoInteractiveRects")

        let timer = TimerActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        timer.onPresenceChange = { active in stopwatch.setSuppressed(active) }
        timer.setDebugTimer(duration: 60, remaining: 45, phase: .running)
        check(registry.activities.first?.kind == "timer", "timerPreemptsStopwatch")
        timer.clearDebugTimer()
        check(registry.activities.first?.kind == "stopwatch", "stopwatchRestoresAfterTimerEnds")

        // Debug mode pointer actions (pause -> resume -> reset)
        stopwatch.setDebugStopwatch(elapsed: 12.5, laps: [5.0], phase: .running)
        let pausePt = CGPoint(x: 30, y: 31)
        check(stopwatch.handlePointer(at: pausePt, phase: .began), "debugPointerCapturesPauseDown")
        check(stopwatch.handlePointer(at: pausePt, phase: .ended), "debugPointerExecutesPauseUp")
        check(stopwatch.currentSnapshot?.phase == .paused, "debugPauseTransitionsToPaused")

        let resetPt = CGPoint(x: 76, y: 31)
        check(stopwatch.handlePointer(at: resetPt, phase: .began), "debugPointerCapturesResetDown")
        check(stopwatch.handlePointer(at: resetPt, phase: .ended), "debugPointerExecutesResetUp")
        check(registry.activities.isEmpty, "debugResetEndsActivity")

        // 10. Privacy indicator obstruction clearance (LAP 2 + countup text must never sit under the privacy dot)
        var privacyGeo = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 520, height: 160), scale: 2)
        privacyGeo.privacyIndicatorDiameter = 7
        for (label, snap) in [("lap2", running), ("lap1", lap1)] {
            for rtl in [false, true] {
                let pvm = StopwatchViewModel(snap, now: t1)
                pvm.obstruction = privacyGeo.clientObstruction
                let pSize = StopwatchMetrics.expandedSize(obstruction: pvm.obstruction, isRTL: rtl)
                let shape = privacyGeo.expanded(content: pSize, type: nil, preference: .liveActivity).shape
                let dot = privacyGeo.privacyIndicatorCenter.map {
                    CGPoint(x: $0.x - shape.frame.minX, y: shape.frame.maxY - $0.y)
                }!
                let content = StopwatchExpandedView(model: pvm)
                    .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                    .background(Color.black)
                let r = ImageRenderer(content: content)
                r.scale = 2
                guard let img = r.cgImage else { check(false, "privacyRender.\(label).rtl\(rtl)"); continue }
                let rep = NSBitmapImageRep(cgImage: img)
                var covered = 0
                let radius = privacyGeo.privacyIndicatorDiameter / 2
                for y in Int((dot.y - radius) * 2)...Int((dot.y + radius) * 2) {
                    for x in Int((dot.x - radius) * 2)...Int((dot.x + radius) * 2) {
                        let pt = CGPoint(x: (Double(x) + 0.5) / 2, y: (Double(y) + 0.5) / 2)
                        guard hypot(pt.x - dot.x, pt.y - dot.y) < radius,
                              let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        if max(c.redComponent, c.greenComponent, c.blueComponent) > 0.12 { covered += 1 }
                    }
                }
                check(covered == 0, "privacyDiskClear.\(label).rtl\(rtl).covered=\(covered)")
            }
        }
        // Client publishes resized expanded surface + updated interactive rects when privacy dot appears/clears
        stopwatch.apply(running)
        stopwatch.updateExpandedGeometry(privacyGeo)
        let grownSurface = stopwatch.view(for: .expanded)!.frame.size
        check(grownSurface.width > StopwatchMetrics.expandedSize.width &&
              registry.activities.first?.surfaces[.expanded]?.width == grownSurface.width,
              "privacyGeometryResizesPublishedExpandedSurface")
        privacyGeo.privacyIndicatorDiameter = 0
        stopwatch.updateExpandedGeometry(privacyGeo)
        let restoredSurface = stopwatch.view(for: .expanded)!.frame.size
        check(restoredSurface.width < grownSurface.width, "privacyRemovalShrinksExpandedSurface")
        stopwatch.apply(nil)

        print(failures == 0 ? "ALL STOPWATCH TESTS PASSED" : "STOPWATCH TESTS FAILED: \(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
