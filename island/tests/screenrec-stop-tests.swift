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
}
