// Maintained window-free regressions for macOS 27.3 Clock Alarm Lock Screen policy (sub_10000aebc, 0x10000bd28)
// and Multi-Alarm / ClockAngel sibling ranking (MobileTimerSupport relevanceScore 0x2444448a8/0x24444ded4/0x24444db90
// + MenuBarAgent LimitLiveActivitiesPerAppStep sub_10000e13c/0x1000ad428 + adjunct 0x1000d9de4).
import AppKit
import Foundation

private var passed = 0
private var failed = 0

private func check(_ condition: Bool, _ name: String, file: StaticString = #file, line: UInt = #line) {
    if condition {
        passed += 1
        print("OK   alarmMultilock.\(name)")
    } else {
        failed += 1
        fputs("FAIL alarmMultilock.\(name) (\(file):\(line))\n", stderr)
    }
}

private func makeRegistry() -> ActivityRegistry {
    ActivityRegistry {
        HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45,
                    minimalHeight: 34, expandedMaxWidth: 408, sensorWidth: 59)
    }
}

@main
enum AlarmMultiLockTests {
    static func main() {
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            testLockScreenAlarmPolicy()
            testLockScreenAlarmControlsAndAutoExpand()
            testRelevanceScoreFormulas()
            testTwoFiringAlarmsPrimaryAndAdjunct()
            testFiringAlarmAndFiringTimerCoexist()
            testSingleFiringAlarmDisplacesNonAlertingSiblings()
            testTwoSnoozedAlarmsSoonerWinsAndPromotesOnDismiss()
            testZeroAlertingClockAngelTieBreakAndNonClockAngelIsolation()
            testOccurrenceRevalidationAcrossMultipleAlarms()
        }
        print("alarm-multilock-tests: \(passed) OK, \(failed) FAIL")
        exit(failed == 0 ? 0 : 1)
    }

    // 1. Firing Alarm breaks through with showLiveActivities == false; snoozed Alarm shows iff showLiveActivities == true.
    @MainActor static func testLockScreenAlarmPolicy() {
        let alarmEl = PassiveElement.client("1/clock-alarm.wake")
        let timerEl = PassiveElement.client("2/clock-timer")
        let stopwatchEl = PassiveElement.client("3/clock-stopwatch")
        let faceTimeEl = PassiveElement.client("4/facetime")
        let thirdPartyEl = PassiveElement.client("5/custom")

        check(LockScreenPolicy.allowsAction(.alarmControl, mode: .lockedLogin), "alarmControlAllowedWhileLocked")
        check(LockScreenPolicy.allowsAction(.alarmControl, mode: .unlocked), "alarmControlAllowedWhileUnlocked")
        check(!LockScreenPolicy.allowsAction(.openApp, mode: .lockedLogin), "openAppStillBlockedWhileLocked")
        check(!LockScreenPolicy.allowsAction(.openFile, mode: .lockedLogin), "openFileStillBlockedWhileLocked")
        check(!LockScreenPolicy.allowsAction(.stopScreenRecording, mode: .lockedLogin), "stopScreenRecordingStillBlockedWhileLocked")

        // Firing Alarm breakthrough when showLiveActivities == false (0x10000bd28)
        check(LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                             mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false,
                                             showsOnLockScreen: true, isAlerting: true),
              "firingAlarmBreaksThroughWhenShowLiveActivitiesFalse")
        check(LockScreenPolicy.allowsUserExpansion(alarmEl, bundleID: AlarmActivityClient.bundleID, mode: .lockedLogin,
                                                   activityKind: "alarm", showLiveActivities: false,
                                                   showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: true),
              "firingAlarmExpandsWhenShowLiveActivitiesFalse")
        check(!LockScreenPolicy.shouldCollapseOnLock(expanded: alarmEl, bundleID: AlarmActivityClient.bundleID,
                                                     mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false,
                                                     showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: true),
              "firingAlarmNeverCollapsesOnLock")

        // Firing Alarm still obeys screenOff / blackshield / headless hide
        check(!LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                              mode: .blackshield, activityKind: "alarm", showLiveActivities: true,
                                              showsOnLockScreen: true, isAlerting: true),
              "firingAlarmHiddenOnBlackshield")
        check(!LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                              mode: .screenOff, activityKind: "alarm", showLiveActivities: true,
                                              showsOnLockScreen: true, isAlerting: true),
              "firingAlarmHiddenOnScreenOff")

        // Snoozed Alarm shows iff showLiveActivities == true (sub_10000aebc)
        check(LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                             mode: .lockedLogin, activityKind: "alarm", showLiveActivities: true,
                                             showsOnLockScreen: true, isAlerting: false),
              "snoozedAlarmShownWhenShowLiveActivitiesTrue")
        check(LockScreenPolicy.allowsUserExpansion(alarmEl, bundleID: AlarmActivityClient.bundleID, mode: .lockedLogin,
                                                   activityKind: "alarm", showLiveActivities: true,
                                                   showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: false),
              "snoozedAlarmExpandableWhenShowLiveActivitiesTrue")
        check(!LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                              mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false,
                                              showsOnLockScreen: true, isAlerting: false),
              "snoozedAlarmHiddenWhenShowLiveActivitiesFalse")
        check(!LockScreenPolicy.allowsUserExpansion(alarmEl, bundleID: AlarmActivityClient.bundleID, mode: .lockedLogin,
                                                    activityKind: "alarm", showLiveActivities: false,
                                                    showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: false),
              "snoozedAlarmCannotExpandWhenShowLiveActivitiesFalse")
        check(LockScreenPolicy.shouldCollapseOnLock(expanded: alarmEl, bundleID: AlarmActivityClient.bundleID,
                                                    mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false,
                                                    showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: false),
              "snoozedAlarmCollapsesWhenShowLiveActivitiesFalse")

        // Preserved sibling/other policies
        check(LockScreenPolicy.allowsDisplay(timerEl, bundleID: TimerActivityClient.bundleID, isAirDropFinished: false,
                                             mode: .lockedLogin, activityKind: "timer"),
              "timerLockPolicyIntact")
        check(!LockScreenPolicy.allowsDisplay(stopwatchEl, bundleID: StopwatchActivityClient.bundleID, isAirDropFinished: false,
                                              mode: .lockedLogin, activityKind: "stopwatch", showLiveActivities: true,
                                              showsOnLockScreen: false),
              "stopwatchLockPolicyIntact")
        check(!LockScreenPolicy.allowsDisplay(faceTimeEl, bundleID: "com.apple.InCallService", isAirDropFinished: false,
                                              mode: .lockedLogin, activityKind: "call", showLiveActivities: true,
                                              showsOnLockScreen: false),
              "faceTimeLockPolicyIntact")
        check(!LockScreenPolicy.allowsDisplay(thirdPartyEl, bundleID: "com.example.app", isAirDropFinished: false,
                                              mode: .lockedLogin, activityKind: "live", showLiveActivities: false,
                                              showsOnLockScreen: true, isAlerting: true),
              "thirdPartyClientCannotBypassShowLiveActivities")
    }

    // 2. Firing Alarm auto-expands and allows direct Snooze & Dismiss pointer actions while locked without unlocking.
    @MainActor static func testLockScreenAlarmControlsAndAutoExpand() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firing = AlarmStateMapper.map(id: "wake", hour: 7, minute: 0, title: "Wake", firing: true,
                                          snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil)!
        let snoozed = AlarmStateMapper.map(id: "snooze", hour: 7, minute: 15, title: "Later", firing: false,
                                           snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: now.addingTimeInterval(300))!
        let registry = makeRegistry()
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        var currentMode: LockScreenMode = .lockedLogin
        var showLive = false
        alarm.lockMode = { currentMode }
        alarm.showLiveActivitiesOnLockScreen = { showLive }

        var autoExpanded: [String] = []
        alarm.onAutoExpand = { autoExpanded.append($0) }
        var actions: [(AlarmAction, String)] = []
        alarm.onAction = { act, snap in actions.append((act, snap.id)) }

        alarm.apply([firing])
        check(autoExpanded.count == 1 && autoExpanded.first == alarm.activityID, "firingAlarmAutoExpandsOnLockScreen")

        let snoozePt = CGPoint(x: AlarmMetrics.snoozeFrame().midX, y: AlarmMetrics.snoozeFrame().midY)
        let dismissPt = CGPoint(x: AlarmMetrics.dismissFrame().midX, y: AlarmMetrics.dismissFrame().midY)
        check(alarm.handlePointer(at: snoozePt, phase: .began) && alarm.handlePointer(at: snoozePt, phase: .ended),
              "firingAlarmSnoozeTapAllowedWhileLocked")
        check(alarm.handlePointer(at: dismissPt, phase: .began) && alarm.handlePointer(at: dismissPt, phase: .ended),
              "firingAlarmDismissTapAllowedWhileLocked")
        check(actions.count == 2 && actions[0].0 == .snooze && actions[0].1 == "wake"
              && actions[1].0 == .dismiss && actions[1].1 == "wake",
              "firingAlarmDispatchesSnoozeAndDismissWhileLockedWithShowLiveFalse")

        // Blackshield / screenOff must block controls
        actions.removeAll()
        currentMode = .blackshield
        check(alarm.handlePointer(at: dismissPt, phase: .began) && !alarm.handlePointer(at: dismissPt, phase: .ended),
              "firingAlarmControlsBlockedOnBlackshield")
        check(actions.isEmpty, "blackshieldNeverDispatchesAlarmAction")

        // Snoozed alarm controls while locked obey showLiveActivities
        currentMode = .lockedLogin
        showLive = false
        alarm.apply([snoozed])
        let snoozedDismissPt = CGPoint(x: AlarmMetrics.dismissFrame(phase: .snoozed).midX,
                                       y: AlarmMetrics.dismissFrame(phase: .snoozed).midY)
        check(alarm.handlePointer(at: snoozedDismissPt, phase: .began) && !alarm.handlePointer(at: snoozedDismissPt, phase: .ended),
              "snoozedAlarmDismissBlockedWhenShowLiveFalse")
        check(actions.isEmpty, "snoozedAlarmDoesNotDispatchWhenHiddenOnLockScreen")

        showLive = true
        check(alarm.handlePointer(at: snoozedDismissPt, phase: .began) && alarm.handlePointer(at: snoozedDismissPt, phase: .ended),
              "snoozedAlarmDismissAllowedWhenShowLiveTrue")
        check(actions.count == 1 && actions[0].0 == .dismiss && actions[0].1 == "snooze",
              "snoozedAlarmDispatchesDismissWhenAllowedOnLockScreen")
    }

    // 3. Exact 27.3 MobileTimerSupport relevanceScore formulas
    @MainActor static func testRelevanceScoreFormulas() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firingAlarm = AlarmSnapshot(id: "a1", hour: 7, minute: 0, title: "A1", phase: .firing,
                                        allowsSnooze: true, firedDate: now, snoozeDate: nil)
        let snoozedSoon = AlarmSnapshot(id: "a2", hour: 7, minute: 5, title: "A2", phase: .snoozed,
                                        allowsSnooze: true, firedDate: now, snoozeDate: now.addingTimeInterval(120))
        let snoozedLate = AlarmSnapshot(id: "a3", hour: 7, minute: 10, title: "A3", phase: .snoozed,
                                        allowsSnooze: true, firedDate: now, snoozeDate: now.addingTimeInterval(480))
        let firingTimer = TimerSnapshot(id: "t1", title: "Timer", duration: 60, remaining: 0, fireDate: now, phase: .firing)
        let runningSoon = TimerSnapshot(id: "t2", title: "Timer", duration: 180, remaining: 90,
                                        fireDate: now.addingTimeInterval(90), phase: .running)
        let pausedTimer = TimerSnapshot(id: "t3", title: "Timer", duration: 180, remaining: 90, fireDate: nil, phase: .paused)

        check(ClockAngelRelevance.score(for: firingAlarm) == .greatestFiniteMagnitude, "firingAlarmRelevanceMax")
        check(ClockAngelRelevance.score(for: firingTimer, now: now) == .greatestFiniteMagnitude, "firingTimerRelevanceMax")
        check(ClockAngelRelevance.score(for: snoozedSoon) > ClockAngelRelevance.score(for: snoozedLate),
              "soonerSnoozedAlarmHasHigherRelevanceScore")
        check(ClockAngelRelevance.score(for: snoozedSoon) < .greatestFiniteMagnitude
              && ClockAngelRelevance.score(for: snoozedLate) > 0,
              "snoozedAlarmRelevanceStrictlyBetweenZeroAndMax")
        check(ClockAngelRelevance.score(for: runningSoon, now: now) > ClockAngelRelevance.score(for: snoozedSoon),
              "soonerRunningTimerOutscoresLaterSnoozedAlarm")
        check(ClockAngelRelevance.score(for: pausedTimer, now: now) == 0, "pausedTimerRelevanceZero")
        check(ClockAngelRelevance.scoreForStopwatch() == 0, "stopwatchRelevanceZero")
    }

    // 4. Two firing alarms -> BOTH unsuppressed, primary expanded + adjunct minimal!
    @MainActor static func testTwoFiringAlarmsPrimaryAndAdjunct() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a1 = AlarmStateMapper.map(id: "first", hour: 7, minute: 0, title: "First", firing: true,
                                      snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil)!
        let a2 = AlarmStateMapper.map(id: "second", hour: 7, minute: 1, title: "Second", firing: true,
                                      snoozed: false, allowsSnooze: true, firedDate: now.addingTimeInterval(1), snoozeDate: nil)!
        let registry = makeRegistry()
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        alarm.lockMode = { .lockedLogin }

        alarm.apply([a1, a2])
        check(registry.activities.count == 2, "twoFiringAlarmsRegisterTwoDistinctActivities")
        check(alarm.activityIDs.count == 2, "alarmClientTracksTwoActivityIDs")

        let id1 = alarm.activityIDs[0]
        let id2 = alarm.activityIDs[1]
        check(alarm.view(forActivityID: id1, variant: .expanded) !== alarm.view(forActivityID: id2, variant: .expanded),
              "twoAlarmsOwnIndependentExpandedViews")
        check(alarm.view(forActivityID: id1, variant: .minimal) !== alarm.view(forActivityID: id2, variant: .minimal),
              "twoAlarmsOwnIndependentMinimalViews")

        let standings = ClockAngelRelevance.siblingStandings(in: registry.activities)
        check(standings[id1] == .alerting && standings[id2] == .alerting, "bothFiringAlarmsHaveAlertingStanding")

        let ranked = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: registry.activities,
            clientAt: [id1: 1, id2: 2],
            hasNowPlaying: false,
            expandedElement: .client(id2),
            expandedAt: 3
        )
        check(ranked.count == 2 && ranked[0].element == .client(id2) && ranked[1].element == .client(id1),
              "twoFiringAlarmsBothRankedWithoutSuppression")
        let adjunct = selectAdjunct(beside: .client(id2), candidates: ranked, tightened: true)
        check(adjunct == .client(id1), "secondFiringAlarmAdmittedAsAdjunctMinimalBesideExpandedPrimary")
    }

    // 5. Firing Alarm + Firing Timer -> BOTH unsuppressed (primary expanded + adjunct minimal)!
    @MainActor static func testFiringAlarmAndFiringTimerCoexist() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firingAlarm = AlarmStateMapper.map(id: "wake", hour: 7, minute: 0, title: "Wake", firing: true,
                                               snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil)!
        let registry = makeRegistry()
        let timer = TimerActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        alarm.lockMode = { .unlocked }

        timer.setDebugTimer(duration: 60, remaining: 0, phase: .firing, title: "Pasta")
        alarm.apply([firingAlarm])
        guard let timerID = timer.activityID, let alarmID = alarm.activityID else {
            check(false, "firingAlarmAndTimerHaveIDs"); return
        }
        check(registry.activities.count == 2, "firingAlarmAndFiringTimerCoexistInRegistry")

        let standings = ClockAngelRelevance.siblingStandings(in: registry.activities)
        check(standings[alarmID] == .alerting && standings[timerID] == .alerting,
              "firingAlarmAndFiringTimerBothAlerting")

        // Equal arrival time: Alarm > Timer tie-break puts Alarm primary, Timer adjunct!
        let ranked = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: registry.activities,
            clientAt: [timerID: 5, alarmID: 5],
            hasNowPlaying: false,
            expandedElement: .client(alarmID),
            expandedAt: 6
        )
        check(ranked.map(\.element) == [.client(alarmID), .client(timerID)], "firingAlarmPrimaryAndFiringTimerSecond")
        check(selectAdjunct(beside: .client(alarmID), candidates: ranked, tightened: true) == .client(timerID),
              "firingTimerAdmittedAsAdjunctBesideExpandedFiringAlarm")
    }

    // 6. 1 Firing Alarm + Snoozed Alarm + Running Timer + Stopwatch -> Firing Alarm displaces all non-alerting siblings!
    @MainActor static func testSingleFiringAlarmDisplacesNonAlertingSiblings() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firingAlarm = AlarmStateMapper.map(id: "fire", hour: 7, minute: 0, title: "Fire", firing: true,
                                               snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil)!
        let snoozedAlarm = AlarmStateMapper.map(id: "snooze", hour: 7, minute: 5, title: "Snooze", firing: false,
                                                snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: now.addingTimeInterval(240))!
        let registry = makeRegistry()
        let timer = TimerActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        let stopwatch = StopwatchActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)

        timer.setDebugTimer(duration: 300, remaining: 120, phase: .running)
        stopwatch.setDebugStopwatch(elapsed: 15, phase: .running)
        alarm.apply([firingAlarm, snoozedAlarm])

        check(registry.activities.count == 4, "allFourClockAngelSiblingsRegistered")
        let fireID = alarm.activityIDs[0]
        let snoozeID = alarm.activityIDs[1]
        let timerID = timer.activityID!
        let stopwatchID = stopwatch.activityID!

        let standings = ClockAngelRelevance.siblingStandings(in: registry.activities)
        check(standings[fireID] == .alerting, "firingAlarmIsAlerting")
        check(standings[snoozeID] == .displacedByAlert, "snoozedAlarmDisplacedByAlert")
        check(standings[timerID] == .displacedByAlert, "runningTimerDisplacedByAlert")
        check(standings[stopwatchID] == .displacedByAlert, "stopwatchDisplacedByAlert")

        let ranked = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: registry.activities,
            hasNowPlaying: false
        )
        check(ranked.map(\.element) == [.client(fireID)], "onlyFiringAlarmSurvivesLimitLiveActivitiesPerAppStep")
        check(selectAdjunct(beside: .client(fireID), candidates: ranked, tightened: true) == nil,
              "displacedClockAngelSiblingsCannotBecomeAdjunct")
    }

    // 7. 2 Snoozed Alarms -> sooner snoozeFireDate wins #1 slot; dismissing/expiring #1 immediately reveals #2!
    @MainActor static func testTwoSnoozedAlarmsSoonerWinsAndPromotesOnDismiss() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let late = AlarmStateMapper.map(id: "late", hour: 8, minute: 0, title: "Late", firing: false,
                                        snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: now.addingTimeInterval(540))!
        let soon = AlarmStateMapper.map(id: "soon", hour: 7, minute: 30, title: "Soon", firing: false,
                                        snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: now.addingTimeInterval(120))!
        let registry = makeRegistry()
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)

        // Pass later first to verify ranking is by snoozeFireDate, not input order
        alarm.apply([late, soon])
        check(registry.activities.count == 2, "bothSnoozedAlarmsRegistered")
        let soonID = alarm.activityIDs[0]
        let lateID = alarm.activityIDs[1]
        check(soonID.hasSuffix("clock-alarm.soon") && lateID.hasSuffix("clock-alarm.late"), "orderedBySoonerSnoozeDate")

        let standings1 = ClockAngelRelevance.siblingStandings(in: registry.activities)
        check(standings1[soonID] == .mostRelevant && standings1[lateID] == .lessRelevant,
              "soonerSnoozedIsMostRelevantAndLaterIsLessRelevant")

        let ranked1 = rankPassiveCandidates(airDrop: false, media: [], activities: registry.activities, hasNowPlaying: false)
        check(ranked1.map(\.element) == [.client(soonID)], "onlySoonerSnoozedShownWhenZeroAlerting")

        // Dismiss/expire #1 -> #2 immediately promotes to .mostRelevant!
        alarm.apply([late])
        check(registry.activities.count == 1 && alarm.activityID == lateID, "dismissingFirstEndsOnlyFirst")
        let standings2 = ClockAngelRelevance.siblingStandings(in: registry.activities)
        check(standings2[lateID] == .mostRelevant, "secondSnoozedImmediatelyPromotedToMostRelevant")
        let ranked2 = rankPassiveCandidates(airDrop: false, media: [], activities: registry.activities, hasNowPlaying: false)
        check(ranked2.map(\.element) == [.client(lateID)], "secondSnoozedImmediatelyVisibleAfterFirstDismissed")
    }

    // 8. 0 alerting tie-break (Alarm > Timer > Stopwatch) & external bundle isolation
    @MainActor static func testZeroAlertingClockAngelTieBreakAndNonClockAngelIsolation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sameDeadline = now.addingTimeInterval(180)
        let snoozedAlarm = AlarmStateMapper.map(id: "tie", hour: 7, minute: 30, title: "Tie", firing: false,
                                                snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: sameDeadline)!
        let registry = makeRegistry()
        let stopwatch = StopwatchActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        let timer = TimerActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)

        // Start Stopwatch, then Timer (paused -> score 0), then Snoozed Alarm
        stopwatch.setDebugStopwatch(elapsed: 10, phase: .running)
        timer.setDebugTimer(duration: 180, remaining: 180, phase: .paused)
        let standingsTimerVsStopwatch = ClockAngelRelevance.siblingStandings(in: registry.activities)
        check(standingsTimerVsStopwatch[timer.activityID!] == .mostRelevant
              && standingsTimerVsStopwatch[stopwatch.activityID!] == .lessRelevant,
              "equalZeroScorePrefersTimerOverStopwatch")

        // Equal relevanceScore between Snoozed Alarm and Running Timer -> Alarm > Timer tie-break!
        let exactTimer = ClientActivity(token: 99, pid: 1, bundleID: TimerActivityClient.bundleID,
                                        activityID: "clock-timer", kind: "timer", priority: .standard,
                                        surfaces: [.minimal: ActivitySurface(contextID: 0, width: 22, height: 22)],
                                        order: 0, isAlerting: false,
                                        relevanceScore: ClockAngelRelevance.score(for: snoozedAlarm))
        alarm.apply([snoozedAlarm])
        let alarmAct = registry.activities.first { $0.id == alarm.activityID }!
        let tieStandings = ClockAngelRelevance.siblingStandings(in: [exactTimer, alarmAct])
        check(tieStandings[alarmAct.id] == .mostRelevant && tieStandings[exactTimer.id] == .lessRelevant,
              "equalRelevanceScorePrefersAlarmOverTimer")

        // Non-ClockAngel external bundle still enforces onePerBundle and is never suppressed by ClockAngel
        let extT1 = decodeActivity(HelloReply.self, registry.handle(ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: 200, bundleID: "com.example.ext")))!)!.token
        let extT2 = decodeActivity(HelloReply.self, registry.handle(ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: 201, bundleID: "com.example.ext")))!)!.token
        let surf = [ActivityVariant.minimal.rawValue: ActivitySurface(contextID: 1, width: 22, height: 22)]
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(StartRequest(
            token: extT1, activityID: "e1", kind: "live", priority: .standard, surfaces: surf)))
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(StartRequest(
            token: extT2, activityID: "e2", kind: "live", priority: .standard, surfaces: surf)))
        let extActs = registry.activities.filter { $0.bundleID == "com.example.ext" }
        check(extActs.count == 1 && extActs.first?.activityID == "e2", "externalBundleStillEnforcesOnePerBundle")
        let unsuppressed = ClockAngelRelevance.unsuppressedActivities(from: registry.activities)
        check(unsuppressed.contains(where: { $0.bundleID == "com.example.ext" }),
              "externalBundleNeverSuppressedByClockAngel")
    }

    // 9. Per-alarm pointer dispatch & occurrence revalidation across multiple concurrent alarms
    @MainActor static func testOccurrenceRevalidationAcrossMultipleAlarms() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a1 = AlarmStateMapper.map(id: "alpha", hour: 7, minute: 0, title: "Alpha", firing: true,
                                      snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil)!
        let a2 = AlarmStateMapper.map(id: "beta", hour: 7, minute: 5, title: "Beta", firing: true,
                                      snoozed: false, allowsSnooze: true, firedDate: now.addingTimeInterval(5), snoozeDate: nil)!
        let registry = makeRegistry()
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        alarm.lockMode = { .lockedLogin }

        var captured: [(AlarmAction, AlarmSnapshot)] = []
        alarm.onAction = { captured.append(($0, $1)) }
        alarm.apply([a1, a2])

        let idAlpha = alarm.activityIDs.first { $0.hasSuffix("clock-alarm.alpha") }!
        let idBeta = alarm.activityIDs.first { $0.hasSuffix("clock-alarm.beta") }!
        let dismissPt = CGPoint(x: AlarmMetrics.dismissFrame().midX, y: AlarmMetrics.dismissFrame().midY)

        // Tap dismiss specifically on Beta -> captures exact Beta snapshot, not Alpha
        check(alarm.handlePointer(activityID: idBeta, at: dismissPt, phase: .began), "betaPointerDownCaptured")
        check(alarm.handlePointer(activityID: idBeta, at: dismissPt, phase: .ended), "betaPointerUpDispatched")
        check(captured.count == 1 && captured[0].0 == .dismiss && captured[0].1 == a2,
              "pointerActionTargetsExactAlarmIDAndOccurrence")

        // Changing Beta's firedDate mid-press cancels stale tap (prevents dismissing next occurrence)
        captured.removeAll()
        check(alarm.handlePointer(activityID: idAlpha, at: dismissPt, phase: .began), "alphaPointerDownCaptured")
        var a1NextDay = a1
        a1NextDay.firedDate = now.addingTimeInterval(86400)
        alarm.apply([a1NextDay, a2])
        check(!alarm.handlePointer(activityID: idAlpha, at: dismissPt, phase: .ended),
              "occurrenceChangeCancelsInFlightPress")
        check(captured.isEmpty, "staleOccurrencePressNeverDispatches")
        check(!AlarmActionPolicy.allows(.dismiss, expected: a1, current: a1NextDay),
              "actionPolicyStillRejectsStaleFiredDate")
        check(!AlarmActionPolicy.allows(.dismiss, expected: a1, current: a2),
              "actionPolicyStillRejectsMismatchedAlarmID")
    }
}
