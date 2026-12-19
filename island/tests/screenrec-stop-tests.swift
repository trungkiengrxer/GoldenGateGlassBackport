// Window-free unit tests for Control Center screen recording stop:
// Darwin <libproc.h> exact path + parent + UID filter, Cmd+Ctrl+Esc fallback,
// and stopping-latch deduplication + immediate clear on recording end.
import AppKit
import Darwin
import Foundation

private var passed = 0
private var failures = 0

private func check(_ cond: Bool, _ name: String) {
    if cond {
        passed += 1
        print("OK   screenrecStop.\(name)")
    } else {
        failures += 1
        print("FAIL screenrecStop.\(name)")
    }
}

private struct FakeProcess {
    let pid: pid_t
    let uid: uid_t
    let ppid: pid_t
    let path: String?
}

private final class StopRecorder {
    var signals: [(pid_t, Int32)] = []
    var fallbackCount = 0
}

private final class FakeReloaderHarness {
    final class ScheduledWork {
        let id: Int
        let delay: TimeInterval
        let work: () -> Void
        var cancelled = false
        var executed = false

        init(id: Int, delay: TimeInterval, work: @escaping () -> Void) {
            self.id = id
            self.delay = delay
            self.work = work
        }
    }

    var exitedPIDs: Set<pid_t> = []
    var flipExitedOnWatchAttach: Set<pid_t> = []
    var exitCallbacks: [pid_t: () -> Void] = [:]
    var cancelledExitPIDs: [pid_t] = []
    var watchedPIDs: [pid_t] = []
    var scheduled: [ScheduledWork] = []
    var reloadCount = 0

    func makeReloader(
        reloadDelay: TimeInterval = ScreenRecordingControlReloader.defaultReloadDelay,
        exitWatchTimeout: TimeInterval = ScreenRecordingControlReloader.defaultExitWatchTimeout
    ) -> ScreenRecordingControlReloader {
        ScreenRecordingControlReloader(
            reloadDelay: reloadDelay,
            exitWatchTimeout: exitWatchTimeout,
            reloadAction: { [weak self] in
                self?.reloadCount += 1
                return true
            },
            isProcessExited: { [weak self] pid in
                self?.exitedPIDs.contains(pid) ?? true
            },
            watchProcessExit: { [weak self] pid, onExit in
                guard let self else { return nil }
                self.watchedPIDs.append(pid)
                self.exitCallbacks[pid] = onExit
                if self.flipExitedOnWatchAttach.remove(pid) != nil {
                    self.exitedPIDs.insert(pid)
                }
                return { [weak self] in
                    self?.cancelledExitPIDs.append(pid)
                    self?.exitCallbacks.removeValue(forKey: pid)
                }
            },
            scheduleAfter: { [weak self] delay, work in
                guard let self else { return {} }
                let item = ScheduledWork(id: self.scheduled.count + 1, delay: delay, work: work)
                self.scheduled.append(item)
                return { item.cancelled = true }
            }
        )
    }

    func simulateExit(_ pid: pid_t) {
        exitedPIDs.insert(pid)
        let cb = exitCallbacks.removeValue(forKey: pid)
        cb?()
    }

    var pendingTimers: [ScheduledWork] {
        scheduled.filter { !$0.cancelled && !$0.executed }
    }

    func fireNextPendingTimer(matchingDelay expectedDelay: TimeInterval? = nil) -> Bool {
        guard let item = pendingTimers.first(where: { item in
            guard let expectedDelay else { return true }
            return abs(item.delay - expectedDelay) < 0.001
        }) else { return false }
        item.executed = true
        item.work()
        return true
    }
}

private final class MockCHSNoReloadService: NSObject {
    @objc class func sharedInstance() -> AnyObject? {
        MockCHSNoReloadService()
    }
}

private final class MockCHSNilSharedInstance: NSObject {
    @objc class func sharedInstance() -> AnyObject? {
        nil
    }
}

private final class MockCHSValidService: NSObject {
    struct Call {
        let extensionBundleID: String
        let kind: String?
        let reason: String
    }

    static let shared = MockCHSValidService()
    var calls: [Call] = []

    @objc class func sharedInstance() -> AnyObject? {
        shared
    }

    @objc(reloadControlsForExtension:kind:reason:)
    func reloadControls(forExtension extensionBundleID: NSString, kind: NSString?, reason: NSString) {
        calls.append(Call(
            extensionBundleID: extensionBundleID as String,
            kind: kind as String?,
            reason: reason as String
        ))
    }
}

private func makeStopper(
    uid: uid_t = 501,
    processes: [FakeProcess],
    pidOrder: [pid_t]? = nil,
    recorder: StopRecorder
) -> ScreenRecordingStopper {
    let byPID = Dictionary(uniqueKeysWithValues: processes.map { ($0.pid, $0) })
    let pids = pidOrder ?? processes.map(\.pid)
    return ScreenRecordingStopper(
        currentUID: { uid },
        listAllPIDs: { pids },
        processInfo: { pid in
            guard let proc = byPID[pid] else { return nil }
            return ScreenRecordingProcessInfo(uid: proc.uid, ppid: proc.ppid)
        },
        processPath: { pid in byPID[pid]?.path },
        sendSignal: { pid, sig in
            recorder.signals.append((pid, sig))
            return 0
        },
        fallback: {
            recorder.fallbackCount += 1
        }
    )
}

@main
enum ScreenRecordingStopTests {
    static let scPath = ScreenRecordingStopper.screencapturePath
    static let suiPath = ScreenRecordingStopper.systemUIServerPath

    static func main() {
        testExactPathParentAndUIDMatch()
        testMultipleAndDuplicateMatchingPIDs()
        testRejectsWrongChildPath()
        testRejectsWrongParentPath()
        testRejectsWrongUID()
        testMixedProcessTableSignalsOnlyExactMatch()
        testFallbackWhenEmpty()
        testLiveDarwinLibprocHelpers()
        testStoppingLatchDeduplicationAndExpiry()
        testStoppingLatchClearsOnRecordingEnd()
        testReloaderWaitsUntilAllSignaledPIDsExit()
        testReloaderImmediateESRCHAndAttachRace()
        testReloaderCoalescesPIDExitAndMediaChanged()
        testReloaderFiresOnMediaChangedActiveToInactive()
        testReloaderCancellationAndSafetyTimeout()
        testDynamicCHSControlServiceLookup()
        print("ScreenRecordingStop tests: \(passed)/\(passed + failures) passed")
        exit(failures == 0 ? 0 : 1)
    }

    static func testExactPathParentAndUIDMatch() {
        let rec = StopRecorder()
        let stopper = makeStopper(
            uid: 501,
            processes: [
                FakeProcess(pid: 100, uid: 501, ppid: 1, path: suiPath),
                FakeProcess(pid: 200, uid: 501, ppid: 100, path: scPath),
            ],
            recorder: rec
        )
        check(stopper.matchingPIDs() == [200], "exactMatch.matchingPIDs")
        let outcome = stopper.stop()
        check(outcome == .signaled([200]), "exactMatch.outcomeSignaled")
        check(outcome.signaledPIDs == [200], "exactMatch.signaledPIDsExposed")
        check(rec.signals.count == 1 && rec.signals[0].0 == 200 && rec.signals[0].1 == SIGINT,
              "exactMatch.sendsSIGINT")
        check(rec.fallbackCount == 0, "exactMatch.noFallback")
    }

    static func testMultipleAndDuplicateMatchingPIDs() {
        let rec = StopRecorder()
        let stopper = makeStopper(
            uid: 501,
            processes: [
                FakeProcess(pid: 100, uid: 501, ppid: 1, path: suiPath),
                FakeProcess(pid: 201, uid: 501, ppid: 100, path: scPath),
                FakeProcess(pid: 202, uid: 501, ppid: 100, path: scPath),
            ],
            pidOrder: [100, 201, 201, 202, 0, -5],
            recorder: rec
        )
        let outcome = stopper.stop()
        check(outcome == .signaled([201, 202]), "multiple.deduplicatesAndSignalsAll")
        check(rec.signals.count == 2 && rec.signals[0] == (201, SIGINT) && rec.signals[1] == (202, SIGINT),
              "multiple.eachReceivesOneSIGINT")
        check(rec.fallbackCount == 0, "multiple.noFallback")
    }

    static func testRejectsWrongChildPath() {
        let badPaths: [String?] = [
            "/usr/local/bin/screencapture",
            "/usr/sbin/screencapture2",
            "/usr/sbin/screencapture ",
            "/tmp/usr/sbin/screencapture",
            "screencapture",
            "",
            nil,
        ]
        var procs: [FakeProcess] = [FakeProcess(pid: 100, uid: 501, ppid: 1, path: suiPath)]
        for (idx, path) in badPaths.enumerated() {
            procs.append(FakeProcess(pid: pid_t(300 + idx), uid: 501, ppid: 100, path: path))
        }
        let rec = StopRecorder()
        let stopper = makeStopper(uid: 501, processes: procs, recorder: rec)
        check(stopper.matchingPIDs().isEmpty, "rejectWrongChildPath.empty")
        let outcome = stopper.stop()
        check(outcome == .fallback, "rejectWrongChildPath.fallsBack")
        check(rec.signals.isEmpty && rec.fallbackCount == 1, "rejectWrongChildPath.noSignalOneFallback")
    }

    static func testRejectsWrongParentPath() {
        let rec = StopRecorder()
        let stopper = makeStopper(
            uid: 501,
            processes: [
                FakeProcess(pid: 10, uid: 501, ppid: 1, path: "/bin/zsh"),
                FakeProcess(pid: 11, uid: 501, ppid: 1, path: "/System/Library/CoreServices/screencaptureui.app/Contents/MacOS/screencaptureui"),
                FakeProcess(pid: 12, uid: 501, ppid: 1, path: suiPath + ".bak"),
                FakeProcess(pid: 13, uid: 501, ppid: 1, path: "/tmp/SystemUIServer"),
                FakeProcess(pid: 14, uid: 501, ppid: 1, path: nil),
                FakeProcess(pid: 400, uid: 501, ppid: 10, path: scPath),
                FakeProcess(pid: 401, uid: 501, ppid: 11, path: scPath),
                FakeProcess(pid: 402, uid: 501, ppid: 12, path: scPath),
                FakeProcess(pid: 403, uid: 501, ppid: 13, path: scPath),
                FakeProcess(pid: 404, uid: 501, ppid: 14, path: scPath),
                FakeProcess(pid: 405, uid: 501, ppid: 0, path: scPath),
                FakeProcess(pid: 406, uid: 501, ppid: 999, path: scPath),   // missing parent process info
            ],
            recorder: rec
        )
        check(stopper.matchingPIDs().isEmpty, "rejectWrongParentPath.empty")
        let outcome = stopper.stop()
        check(outcome == .fallback && rec.signals.isEmpty && rec.fallbackCount == 1,
              "rejectWrongParentPath.fallsBackWithoutSignal")
    }

    static func testRejectsWrongUID() {
        let rec = StopRecorder()
        let stopper = makeStopper(
            uid: 501,
            processes: [
                // Same-UID parent, other-UID child
                FakeProcess(pid: 100, uid: 501, ppid: 1, path: suiPath),
                FakeProcess(pid: 500, uid: 502, ppid: 100, path: scPath),
                FakeProcess(pid: 501, uid: 0, ppid: 100, path: scPath),
                // Other-UID parent, same-UID child
                FakeProcess(pid: 101, uid: 0, ppid: 1, path: suiPath),
                FakeProcess(pid: 502, uid: 501, ppid: 101, path: scPath),
                FakeProcess(pid: 102, uid: 502, ppid: 1, path: suiPath),
                FakeProcess(pid: 503, uid: 501, ppid: 102, path: scPath),
                // Both other-UID
                FakeProcess(pid: 504, uid: 502, ppid: 102, path: scPath),
            ],
            recorder: rec
        )
        check(stopper.matchingPIDs().isEmpty, "rejectWrongUID.empty")
        let outcome = stopper.stop()
        check(outcome == .fallback && rec.signals.isEmpty && rec.fallbackCount == 1,
              "rejectWrongUID.fallsBackWithoutSignal")
    }

    static func testMixedProcessTableSignalsOnlyExactMatch() {
        let rec = StopRecorder()
        let stopper = makeStopper(
            uid: 501,
            processes: [
                FakeProcess(pid: 1, uid: 0, ppid: 0, path: "/sbin/launchd"),
                FakeProcess(pid: 50, uid: 501, ppid: 1, path: "/bin/zsh"),
                FakeProcess(pid: 51, uid: 501, ppid: 50, path: scPath),             // wrong parent
                FakeProcess(pid: 60, uid: 502, ppid: 1, path: suiPath),
                FakeProcess(pid: 61, uid: 502, ppid: 60, path: scPath),             // wrong UID
                FakeProcess(pid: 70, uid: 501, ppid: 1, path: suiPath),
                FakeProcess(pid: 71, uid: 501, ppid: 70, path: "/usr/bin/true"),    // wrong child path
                FakeProcess(pid: 72, uid: 501, ppid: 70, path: scPath),             // exact match
            ],
            recorder: rec
        )
        let outcome = stopper.stop()
        check(outcome == .signaled([72]), "mixed.signalsOnlyExactMatch")
        check(rec.signals.count == 1 && rec.signals[0] == (72, SIGINT), "mixed.onlyPID72ReceivesSIGINT")
        check(rec.fallbackCount == 0, "mixed.noFallback")
    }

    static func testFallbackWhenEmpty() {
        let rec = StopRecorder()
        let stopper = makeStopper(uid: 501, processes: [], recorder: rec)
        check(stopper.matchingPIDs().isEmpty, "empty.matchingPIDsEmpty")
        let outcome = stopper.stop()
        check(outcome == .fallback, "empty.outcomeFallback")
        check(outcome.signaledPIDs.isEmpty, "empty.signaledPIDsEmpty")
        check(rec.signals.isEmpty && rec.fallbackCount == 1, "empty.invokesFallbackOnce")
    }

    static func testLiveDarwinLibprocHelpers() {
        let me = getpid()
        let pids = ScreenRecordingStopper.darwinListAllPIDs()
        check(pids.contains(me), "darwin.listAllPIDsContainsSelf")
        let info = ScreenRecordingStopper.darwinProcessInfo(me)
        check(info?.uid == getuid() && info?.ppid == getppid(), "darwin.processInfoMatchesSelf")
        let path = ScreenRecordingStopper.darwinProcessPath(me)
        check(path?.hasSuffix("screenrec-stop-tests") == true, "darwin.processPathMatchesSelf")
        check(ScreenRecordingStopper.darwinProcessInfo(0) == nil, "darwin.processInfoRejectsZero")
        check(ScreenRecordingStopper.darwinProcessPath(0) == nil, "darwin.processPathRejectsZero")
    }

    static func testStoppingLatchDeduplicationAndExpiry() {
        let start = Date(timeIntervalSince1970: 1000)
        var press = RecordingStopPress()
        var latch = ScreenRecordingStoppingLatch()

        check(!latch.isActive(now: 100.0), "latch.initiallyInactive")

        // Press inside, drag outside, release outside -> no commit, no latch.
        let downCancel = latch.handlePress(.began, start: start, inside: true, now: 100.0, press: &press)
        check(downCancel == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false),
              "latch.pressDownShowsPressed")
        let dragOut = latch.handlePress(.changed, start: start, inside: false, now: 100.05, press: &press)
        check(dragOut == ScreenRecordingStopStepResult(stopPressed: false, shouldStop: false),
              "latch.dragOutsideClearsPressed")
        let upOut = latch.handlePress(.ended, start: start, inside: false, now: 100.1, press: &press)
        check(upOut == ScreenRecordingStopStepResult(stopPressed: false, shouldStop: false),
              "latch.releaseOutsideDoesNotCommit")
        check(!latch.isActive(now: 100.1), "latch.stillInactiveAfterCancel")

        // Full click inside -> commits once and latches for ~2 s.
        let down1 = latch.handlePress(.began, start: start, inside: true, now: 101.0, press: &press)
        check(down1 == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false), "latch.firstClickDown")
        let up1 = latch.handlePress(.ended, start: start, inside: true, now: 101.1, press: &press)
        check(up1 == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: true),
              "latch.firstClickCommitsAndKeepsPressed")
        check(latch.isActive(now: 101.1) && latch.isActive(now: 103.09), "latch.activeDuringTwoSecondWindow")
        check(!latch.begin(now: 101.5), "latch.directBeginDeduplicated")

        // Rapid double-click and triple-click while latched -> stays pressed/spinning, never re-fires stop.
        let dblDown = latch.handlePress(.began, start: start, inside: true, now: 101.3, press: &press)
        let dblUp = latch.handlePress(.ended, start: start, inside: true, now: 101.35, press: &press)
        let triDown = latch.handlePress(.began, start: start, inside: true, now: 102.5, press: &press)
        let triUp = latch.handlePress(.ended, start: start, inside: true, now: 102.55, press: &press)
        check(dblDown == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false)
              && dblUp == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false)
              && triDown == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false)
              && triUp == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false),
              "latch.doubleAndTripleClickDeduplicated")
        check(!press.active, "latch.pressDoesNotStayStuckActiveWhileLatched")

        // After 2.0 s elapses, latch expires and next click can commit again.
        check(!latch.isActive(now: 103.1), "latch.inactiveAtTwoSeconds")
        let downAfter = latch.handlePress(.began, start: start, inside: true, now: 103.15, press: &press)
        let upAfter = latch.handlePress(.ended, start: start, inside: true, now: 103.2, press: &press)
        check(downAfter == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false)
              && upAfter == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: true),
              "latch.allowsRetryAfterExpiry")

        // Generation-based expiry clears matching generation and ignores stale ones.
        let gen = latch.generation
        check(latch.expire(generation: gen), "latch.expireMatchingGeneration")
        check(!latch.isActive(now: 103.25), "latch.inactiveAfterGenerationExpire")
        check(!latch.expire(generation: gen), "latch.duplicateGenerationExpireNoOp")
    }

    static func testStoppingLatchClearsOnRecordingEnd() {
        let firstRecording = Date(timeIntervalSince1970: 2000)
        let secondRecording = Date(timeIntervalSince1970: 2001)
        var press = RecordingStopPress()
        var latch = ScreenRecordingStoppingLatch()

        _ = latch.handlePress(.began, start: firstRecording, inside: true, now: 300.0, press: &press)
        let commit1 = latch.handlePress(.ended, start: firstRecording, inside: true, now: 300.05, press: &press)
        let gen1 = latch.generation
        check(commit1 == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: true),
              "clearOnEnd.firstCommitLatches")
        check(latch.isActive(now: 300.1), "clearOnEnd.activeBeforeRecordingEnds")

        // `.screenRecording` ends -> latch clears immediately.
        latch.reset()
        check(!latch.isActive(now: 300.2), "clearOnEnd.clearedImmediatelyOnReset")
        check(!latch.expire(generation: gen1), "clearOnEnd.staleGenerationIgnoredAfterReset")

        // New recording starts immediately within the old 2 s window and can be stopped right away.
        _ = latch.handlePress(.began, start: secondRecording, inside: true, now: 300.3, press: &press)
        let commit2 = latch.handlePress(.ended, start: secondRecording, inside: true, now: 300.35, press: &press)
        check(commit2 == ScreenRecordingStopStepResult(stopPressed: true, shouldStop: true),
              "clearOnEnd.secondRecordingCommitsImmediately")
        check(!latch.expire(generation: gen1), "clearOnEnd.staleGenerationDoesNotClearNewLatch")
        check(latch.isActive(now: 300.4), "clearOnEnd.newLatchStillActive")
    }

    static func testReloaderWaitsUntilAllSignaledPIDsExit() {
        let h = FakeReloaderHarness()
        let reloader = h.makeReloader()

        reloader.watchSignaledPIDs([201, 202, 201])
        check(h.watchedPIDs == [201, 202], "reloader.watchesUniqueSignaledPIDs")
        check(h.reloadCount == 0, "reloader.doesNotFireImmediatelyAfterSignal")
        check(h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 5.0) < 0.001,
              "reloader.onlySafetyTimeoutPendingBeforeExit")

        // First PID exits, second still alive -> reload must NOT be scheduled or fired.
        h.simulateExit(201)
        check(h.reloadCount == 0, "reloader.doesNotFireWhenOnlyOnePIDExited")
        check(h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 5.0) < 0.001,
              "reloader.noReloadTimerWhileSecondPIDAlive")

        // Second PID exits -> safety timeout cancelled, 0.18 s reload scheduled, still not fired until delay elapses.
        h.simulateExit(202)
        check(h.reloadCount == 0, "reloader.waitsForCoalesceDelayAfterAllPIDsExit")
        check(h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 0.18) < 0.001,
              "reloader.schedulesReloadAfterAllPIDsExit")

        // After 0.18 s elapses -> reload fires exactly once.
        check(h.fireNextPendingTimer(matchingDelay: 0.18), "reloader.firesScheduledReload")
        check(h.reloadCount == 1, "reloader.firedOnceAfterAllPIDsExit")
        check(h.pendingTimers.isEmpty, "reloader.noRemainingTimersAfterReload")
    }

    static func testReloaderImmediateESRCHAndAttachRace() {
        let h = FakeReloaderHarness()
        let reloader = h.makeReloader()

        // Already exited (ESRCH) before attach -> schedules reload without allocating exit watcher.
        h.exitedPIDs.insert(250)
        reloader.watchSignaledPIDs([250])
        check(h.watchedPIDs.isEmpty, "reloader.esrchSkipsWatcherAttach")
        check(h.reloadCount == 0 && h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 0.18) < 0.001,
              "reloader.esrchSchedulesCoalescedReload")
        check(h.fireNextPendingTimer(matchingDelay: 0.18) && h.reloadCount == 1,
              "reloader.esrchFiresReloadOnce")

        // Exits right between watch attach and post-attach ESRCH re-check -> cancels watcher and schedules reload.
        h.flipExitedOnWatchAttach.insert(251)
        reloader.watchSignaledPIDs([251])
        check(h.watchedPIDs == [251] && h.cancelledExitPIDs.contains(251),
              "reloader.postAttachESRCHCancelsWatcher")
        check(h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 0.18) < 0.001,
              "reloader.postAttachESRCHSchedulesReload")
        check(h.fireNextPendingTimer(matchingDelay: 0.18) && h.reloadCount == 2,
              "reloader.postAttachESRCHFiresReloadOnce")
    }

    static func testReloaderCoalescesPIDExitAndMediaChanged() {
        // Case A: PID exits first, mediaChanged ends within the 0.18 s coalescing window -> single reload.
        do {
            let h = FakeReloaderHarness()
            let reloader = h.makeReloader()
            reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
            reloader.watchSignaledPIDs([300])
            h.simulateExit(300)
            reloader.handleMediaChanged(wasRecording: true, activities: [])
            check(h.reloadCount == 0, "coalesce.notFiredBeforeDelay")
            check(h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 0.18) < 0.001,
                  "coalesce.singlePendingTimerWhenBothOccur")
            check(h.fireNextPendingTimer(matchingDelay: 0.18), "coalesce.firesSingleTimer")
            check(h.reloadCount == 1, "coalesce.onlyFiredOnceWithinWindow")
        }

        // Case B: PID exits and 0.18 s reload fires before late mediaChanged end -> still only one reload.
        do {
            let h = FakeReloaderHarness()
            let reloader = h.makeReloader()
            reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
            reloader.watchSignaledPIDs([301])
            h.simulateExit(301)
            check(h.fireNextPendingTimer(matchingDelay: 0.18) && h.reloadCount == 1,
                  "coalesce.lateMediaChangedFirstReloadFires")
            reloader.handleMediaChanged(wasRecording: true, activities: [])
            check(h.pendingTimers.isEmpty && h.reloadCount == 1,
                  "coalesce.lateMediaChangedDoesNotDuplicateReload")
        }

        // Case C: mediaChanged ends BEFORE signaled PID exits -> waits for PID exit, then fires once.
        do {
            let h = FakeReloaderHarness()
            let reloader = h.makeReloader()
            reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
            reloader.watchSignaledPIDs([302])
            reloader.handleMediaChanged(wasRecording: true, activities: [])
            check(h.reloadCount == 0, "coalesce.mediaBeforeExitDoesNotFireEarly")
            check(h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 5.0) < 0.001,
                  "coalesce.mediaBeforeExitStillWaitsForPIDExit")
            h.simulateExit(302)
            check(h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 0.18) < 0.001,
                  "coalesce.mediaBeforeExitSchedulesAfterPIDExit")
            check(h.fireNextPendingTimer(matchingDelay: 0.18) && h.reloadCount == 1,
                  "coalesce.mediaBeforeExitFiresOnceTotal")
        }
    }

    static func testReloaderFiresOnMediaChangedActiveToInactive() {
        let h = FakeReloaderHarness()
        let reloader = h.makeReloader()

        // Inactive -> inactive (unrelated media updates) does not schedule reload.
        reloader.handleMediaChanged(wasRecording: false, activities: [])
        reloader.handleMediaChanged(wasRecording: false, activities: [.av(.mic)])
        check(h.pendingTimers.isEmpty && h.reloadCount == 0, "mediaChanged.inactiveToInactiveNoOp")

        // Inactive -> active starts recording without reloading.
        reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
        check(h.pendingTimers.isEmpty && h.reloadCount == 0, "mediaChanged.inactiveToActiveNoOp")

        // Active -> active (mic toggled while recording) does not reload.
        reloader.handleMediaChanged(wasRecording: true, activities: [.screenRecording, .av(.mic)])
        check(h.pendingTimers.isEmpty && h.reloadCount == 0, "mediaChanged.activeToActiveNoOp")

        // Active -> inactive (e.g. Cmd+Ctrl+Esc or menu bar stop) schedules coalesced reload and fires once.
        reloader.handleMediaChanged(wasRecording: true, activities: [.av(.mic)])
        check(h.reloadCount == 0 && h.pendingTimers.count == 1 && abs(h.pendingTimers[0].delay - 0.18) < 0.001,
              "mediaChanged.activeToInactiveSchedulesReload")
        check(h.fireNextPendingTimer(matchingDelay: 0.18) && h.reloadCount == 1,
              "mediaChanged.activeToInactiveFiresOnce")

        // Second recording session reloads again on its own active -> inactive transition.
        reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
        reloader.handleMediaChanged(wasRecording: true, activities: [])
        check(h.fireNextPendingTimer(matchingDelay: 0.18) && h.reloadCount == 2,
              "mediaChanged.secondSessionReloadsAgain")
    }

    static func testReloaderCancellationAndSafetyTimeout() {
        // New recording starting cancels both active exit sources and pending reload work.
        do {
            let h = FakeReloaderHarness()
            let reloader = h.makeReloader()
            reloader.watchSignaledPIDs([400])
            check(h.exitCallbacks[400] != nil, "cancel.exitWatcherActive")
            reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
            check(h.cancelledExitPIDs.contains(400) && h.pendingTimers.isEmpty,
                  "cancel.newRecordingCancelsActiveExitWatcher")

            reloader.handleMediaChanged(wasRecording: true, activities: [])
            check(h.pendingTimers.count == 1, "cancel.pendingReloadBeforeNewRecording")
            reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
            check(h.pendingTimers.isEmpty && h.reloadCount == 0,
                  "cancel.newRecordingCancelsPendingReload")
        }

        // deinit cancels active exit sources and pending timers.
        do {
            let h = FakeReloaderHarness()
            var reloader: ScreenRecordingControlReloader? = h.makeReloader()
            reloader?.watchSignaledPIDs([401])
            check(h.exitCallbacks[401] != nil && h.pendingTimers.count == 1, "deinit.watcherArmed")
            reloader = nil
            check(h.cancelledExitPIDs.contains(401) && h.pendingTimers.isEmpty && h.reloadCount == 0,
                  "deinit.cancelsExitWatchAndTimers")
        }

        // Safety timeout cancels stuck watcher without firing reload when recording hasn't ended.
        do {
            let h = FakeReloaderHarness()
            let reloader = h.makeReloader()
            reloader.watchSignaledPIDs([402])
            check(h.fireNextPendingTimer(matchingDelay: 5.0), "timeout.firesSafetyTimeout")
            check(h.cancelledExitPIDs.contains(402) && h.pendingTimers.isEmpty && h.reloadCount == 0,
                  "timeout.cancelsStuckWatcherWithoutSpuriousReload")
        }

        // Safety timeout schedules reload if mediaChanged already observed recording end while watching.
        do {
            let h = FakeReloaderHarness()
            let reloader = h.makeReloader()
            reloader.handleMediaChanged(wasRecording: false, activities: [.screenRecording])
            reloader.watchSignaledPIDs([403])
            reloader.handleMediaChanged(wasRecording: true, activities: [])
            check(h.fireNextPendingTimer(matchingDelay: 5.0), "timeout.firesSafetyTimeoutWithMediaEnd")
            check(h.cancelledExitPIDs.contains(403), "timeout.cancelsWatcherOnMediaEndTimeout")
            check(h.fireNextPendingTimer(matchingDelay: 0.18) && h.reloadCount == 1,
                  "timeout.schedulesReloadWhenMediaEndedDuringWatch")
        }
    }

    static func testDynamicCHSControlServiceLookup() {
        // Missing class safely no-ops.
        check(!ScreenRecordingControlReloader.reloadScreenshotControls(classLookup: { _ in nil }),
              "chsLookup.missingClassNoOps")

        // Class missing sharedInstance safely no-ops.
        check(!ScreenRecordingControlReloader.reloadScreenshotControls(classLookup: { _ in NSObject.self }),
              "chsLookup.missingSharedInstanceNoOps")

        // sharedInstance returning nil safely no-ops.
        check(!ScreenRecordingControlReloader.reloadScreenshotControls(classLookup: { _ in MockCHSNilSharedInstance.self }),
              "chsLookup.nilSharedInstanceNoOps")

        // Service missing reloadControlsForExtension:kind:reason: safely no-ops.
        check(!ScreenRecordingControlReloader.reloadScreenshotControls(classLookup: { _ in MockCHSNoReloadService.self }),
              "chsLookup.missingReloadSelectorNoOps")

        // Default NSClassFromString lookup in test binary (ChronoServices not linked) safely no-ops.
        check(!ScreenRecordingControlReloader.reloadScreenshotControls(),
              "chsLookup.defaultLookupWithoutChronoServicesNoOps")

        // Valid mock CHSControlService receives exact extension, nil kind, and reason arguments.
        MockCHSValidService.shared.calls.removeAll()
        var lookedUpName: String?
        let ok = ScreenRecordingControlReloader.reloadScreenshotControls(classLookup: { name in
            lookedUpName = name
            return MockCHSValidService.self
        })
        check(ok, "chsLookup.validMockReturnsTrue")
        check(lookedUpName == "CHSControlService", "chsLookup.queriesCHSControlService")
        check(MockCHSValidService.shared.calls.count == 1, "chsLookup.invokesReloadOnce")
        if let call = MockCHSValidService.shared.calls.first {
            check(call.extensionBundleID == "com.apple.controls.screenshot", "chsLookup.exactExtensionBundleID")
            check(call.kind == nil, "chsLookup.kindIsNil")
            check(call.reason == "GGIslandScreenRecordingStopped", "chsLookup.exactReason")
        }
    }
}
