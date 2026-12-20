// Maintained, window-free state/action/selection regressions. No alarms or calls are created.
import AppKit
import Foundation
import ObjectiveC
import SwiftUI

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK  " : "FAIL") alarmFaceTime.\(name)")
    if !value { failures += 1 }
}

@objc final class AlarmActionFixture: NSObject {
    var identifier: String?
    var dismissAction: UInt64?
    var operation = ""
    @objc(snoozeAlarmWithIdentifier:) func snooze(_ id: NSString) -> NSObject {
        identifier = id as String; operation = "snooze"; return NSObject()
    }
    @objc(dismissAlarmWithIdentifier:) func dismiss(_ id: NSString) -> NSObject {
        identifier = id as String; operation = "dismiss"; dismissAction = nil; return NSObject()
    }
    @objc(dismissAlarmWithIdentifier:dismissAction:) func dismiss(_ id: NSString, action: UInt64) -> NSObject {
        identifier = id as String; operation = "dismiss"; dismissAction = action; return NSObject()
    }
}

@objc final class FaceTimeCenterFixture: NSObject {
    var lastOperation = ""
    var lastCall: AnyObject?
    @objc(disconnectCall:) func disconnectCall(_ call: AnyObject) {
        lastOperation = "disconnect"; lastCall = call
    }
    @objc(answerCall:) func answerCall(_ call: AnyObject) {
        lastOperation = "answer"; lastCall = call
    }
    @objc(holdActiveAndAnswerCall:) func holdActiveAndAnswerCall(_ call: AnyObject) {
        lastOperation = "holdAndAnswer"; lastCall = call
    }
    @objc(holdCall:) func holdCall(_ call: AnyObject) {
        lastOperation = "hold"; lastCall = call
    }
    @objc(unholdCall:) func unholdCall(_ call: AnyObject) {
        lastOperation = "unhold"; lastCall = call
    }
    @objc(swapCalls) func swapCalls() {
        lastOperation = "swap"; lastCall = nil
    }
}

@objc final class FaceTimeCallFixture: NSObject {
    var mutedValue: CChar?
    var sendingVideoValue: CChar?
    @objc(setMuted:) func setMuted(_ muted: CChar) -> CChar {
        mutedValue = muted; return 1
    }
    @objc(setIsSendingVideo:) func setIsSendingVideo(_ sending: CChar) {
        sendingVideoValue = sending
    }
}

@objc final class FaceTimeConversationManagerFixture: NSObject {
    var leftUUID: UUID?
    @objc(leaveConversationWithUUID:) func leaveConversation(_ uuid: NSUUID) {
        leftUUID = uuid as UUID
    }
}

@main enum AlarmFaceTimeTests {
    static func main() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firing = AlarmStateMapper.map(id: "a", hour: 7, minute: 30, title: "Wake up", firing: true,
            snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil)!
        check(firing.phase == .firing && firing.title == "Wake up", "firingAlarmIsNotTimer")
        check(AlarmStateMapper.map(id: "a", hour: 7, minute: 30, title: nil, firing: false,
            snoozed: false, allowsSnooze: true, firedDate: nil, snoozeDate: nil) == nil, "scheduledAlarmDoesNotInventLiveActivity")
        check(AlarmStateMapper.map(id: "", hour: 7, minute: 30, title: nil, firing: true,
            snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil) == nil, "missingAlarmIdentityFailsClosed")
        check(AlarmStateMapper.map(id: "a", hour: 24, minute: 30, title: nil, firing: true,
            snoozed: false, allowsSnooze: true, firedDate: now, snoozeDate: nil) == nil, "invalidAlarmTimeRejected")
        let snoozed = AlarmStateMapper.map(id: "b", hour: 8, minute: 0, title: "  ", firing: false,
            snoozed: true, allowsSnooze: true, firedDate: now.addingTimeInterval(-30), snoozeDate: now.addingTimeInterval(90))!
        check(snoozed.phase == .snoozed && snoozed.title == "Alarm", "snoozeUsesAlarmFallbackTitle")
        check(snoozed.remaining(at: now) == 90, "snoozeCountsDownToDaemonDate")
        check(snoozed.remaining(at: now.addingTimeInterval(100)) == 0, "snoozeNeverSynthesizesFiring")
        check(AlarmStateMapper.map(id: "b", hour: 8, minute: 0, title: nil, firing: false,
            snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: nil) == nil, "missingSnoozeDateFailsClosed")
        check(AlarmSelection.active(from: [snoozed, firing])?.id == "a", "firingPrecedesSnoozed")
        check(AlarmSelection.active(from: [snoozed, snoozed]) == nil, "duplicateAlarmIdentityRejected")
        check(AlarmActionPolicy.dismissAction(for: snoozed) == 6, "snoozedDismissUsesNativeActionSix")
        check(AlarmActionPolicy.dismissAction(for: firing) == nil, "firingDismissKeepsNativeDefault")
        check(AlarmActionPolicy.allows(.dismiss, expected: snoozed, current: snoozed), "snoozedDismissKeepsOccurrenceGuard")
        let fixture = AlarmActionFixture()
        _ = MobileAlarmBridge.submit(.snooze, snapshot: firing, manager: fixture)
        check(fixture.identifier == firing.id && fixture.operation == "snooze", "alarmDispatchPassesStringIdentifier")
        _ = MobileAlarmBridge.submit(.dismiss, snapshot: snoozed, manager: fixture)
        check(fixture.identifier == snoozed.id && fixture.dismissAction == 6, "snoozedDispatchUsesCheckedUInt64ABI")
        _ = MobileAlarmBridge.submit(.dismiss, snapshot: firing, manager: fixture)
        check(fixture.identifier == firing.id && fixture.dismissAction == nil, "firingDispatchUsesDefaultDismissSelector")
        check(MobileAlarmBridge.submit(.dismiss, snapshot: firing, manager: NSObject()) == nil, "incompatibleActionTargetFailsClosed")
        check(AlarmActionPolicy.allows(.snooze, expected: firing, current: firing), "snoozeRequiresFiringAlarm")
        check(!AlarmActionPolicy.allows(.snooze, expected: firing, current: snoozed), "staleAlarmActionRejected")
        var nextOccurrence = firing
        nextOccurrence.firedDate = now.addingTimeInterval(86400)
        check(!AlarmActionPolicy.allows(.dismiss, expected: firing, current: nextOccurrence), "oldTapCannotDismissNextOccurrence")
        var unknownOccurrence = firing
        unknownOccurrence.firedDate = nil
        check(!AlarmActionPolicy.allows(.dismiss, expected: unknownOccurrence, current: unknownOccurrence), "unknownAlarmOccurrenceCannotBeDismissed")
        var noSnooze = firing
        noSnooze.allowsSnooze = false
        check(!AlarmActionPolicy.allows(.snooze, expected: noSnooze, current: noSnooze), "disabledSnoozeCannotMutateAlarm")
        check(AlarmMetrics.compactIcon == 20 && AlarmMetrics.compactSnoozedIcon == 17, "alarmCompactIconSizesMatch273")
        check(AlarmMetrics.minimalIcon == 15 && AlarmMetrics.minimalSnoozedIcon == 13, "alarmMinimalIconSizesMatch273")
        check(AlarmMetrics.expandedIcon == 30, "alarmExpandedIconSizeMatches273")
        check(AlarmMetrics.wiggleAnchor == UnitPoint(x: 0.48, y: 0.13) && AlarmMetrics.wiggleDuration == 0.05,
            "alarmWiggleParametersMatch273")
        let firingRenderer = ImageRenderer(content: AlarmIcon(snapshot: firing, size: AlarmMetrics.compactIcon))
        let snoozedRenderer = ImageRenderer(content: AlarmIcon(snapshot: snoozed, size: AlarmMetrics.compactSnoozedIcon))
        check(firingRenderer.cgImage != nil && snoozedRenderer.cgImage != nil, "alarmIconRendersFiringAndSnoozed")
        check(AlarmMetrics.action(at: CGPoint(x: 212, y: 31), snapshot: firing) == .dismiss, "alarmDismissHitTarget")
        check(AlarmMetrics.action(at: CGPoint(x: 166, y: 31), snapshot: firing) == .snooze, "alarmSnoozeHitTarget")
        check(AlarmMetrics.action(at: CGPoint(x: 166, y: 31), snapshot: snoozed) == nil, "snoozedAlarmHasNoSnoozeButton")
        // ClockAngel 27.3 Snooze branch puts controls before Spacer/countdown, unlike firing.
        check(AlarmMetrics.action(at: CGPoint(x: 30, y: 31), snapshot: snoozed) == .dismiss, "snoozedAlarmDismissesFromNativeLeadingControl")
        check(AlarmMetrics.action(at: CGPoint(x: 230, y: 31), snapshot: snoozed) == nil, "snoozedCountdownIsNotTrailingDismissTarget")
        check(AlarmMetrics.action(at: CGPoint(x: 230, y: 31), snapshot: snoozed, isRTL: true) == .dismiss,
            "snoozedDismissMirrorsWithRTLRenderer")
        check(AlarmMetrics.action(at: CGPoint(x: 30, y: 31), snapshot: firing, isRTL: true) == .dismiss,
            "firingDismissMirrorsWithRTLRenderer")
        let registry = ActivityRegistry { HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45,
            minimalHeight: 34, expandedMaxWidth: 408, sensorWidth: 59) }
        let timer = TimerActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        timer.setDebugTimer(duration: 120, remaining: 90, phase: .paused)
        check(registry.activities.first?.kind == "timer", "existingTimerStillPublishes")
        timer.setSuppressedByAlarm(true)
        check(registry.activities.isEmpty, "alarmYieldsSingleClockActivitySlot")
        timer.setSuppressedByAlarm(false)
        check(registry.activities.first?.kind == "timer", "timerReturnsAfterAlarmWithoutRestart")
        let alarm = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        alarm.onPresenceChange = { timer.setSuppressedByAlarm($0) }
        alarm.apply(firing)
        check(registry.activities.count == 1 && registry.activities.first?.kind == "alarm", "alarmUsesSingleClockAngelSlot")
        check(registry.activities.first?.showsOnLockScreen == true
            && registry.activities.first?.allowsLockScreenExpansion == true
            && registry.activities.first?.isAlerting == true, "firingAlarmPublishesLockScreenAndAlertingPolicy")
        alarm.isLocked = { false }
        let dismissPoint = CGPoint(x: AlarmMetrics.dismissFrame().midX, y: AlarmMetrics.dismissFrame().midY)
        check(registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(dismissPoint) }) == true,
            "alarmControlCapturesRealMouseDownBeforeOccurrenceCanChange")
        check(!alarm.handlePointer(at: dismissPoint, phase: .ended), "alarmReleaseWithoutDownDoesNothing")
        check(alarm.handlePointer(at: dismissPoint, phase: .began), "alarmPressCapturesOccurrence")
        alarm.cancelPointer()
        check(!alarm.handlePointer(at: dismissPoint, phase: .ended), "alarmLockCancellationDropsPendingPress")
        check(alarm.activePhase == .firing, "alarmPublishesFiringReplacement")
        alarm.apply(snoozed)
        check(alarm.activePhase == .snoozed, "alarmReplacesOnlyCountdownAfterSnooze")
        alarm.apply(nil)
        check(alarm.activePhase == nil, "endedAlarmCannotReplaceNotifications")
        check(registry.activities.count == 1 && registry.activities.first?.kind == "timer", "alarmRemovalRestoresExistingTimer")
        timer.clearDebugTimer()
        check(MobileAlarmBridge.compatibilityFailure() == nil, "intelAlarmABI")
        check(MobileAlarmBridge.compatibilityFailure(classes: { _ in nil }) != nil, "missingAlarmClassDisablesOnlyAlarm")
        check(LockScreenPolicy.allowsDisplay(.client("1/clock-alarm.a"), bundleID: "com.apple.ClockAngel", isAirDropFinished: false,
            mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false, showsOnLockScreen: true, isAlerting: true),
            "firingAlarmBreaksThroughLockScreenWhenLiveActivitiesDisabled")
        check(LockScreenPolicy.allowsUserExpansion(.client("1/clock-alarm.a"), bundleID: "com.apple.ClockAngel", mode: .lockedLogin,
            activityKind: "alarm", showLiveActivities: false, showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: true),
            "firingAlarmAllowsLockScreenControlsWithoutUnlock")
        check(!LockScreenPolicy.allowsDisplay(.client("1/clock-alarm.a"), bundleID: "com.apple.ClockAngel", isAirDropFinished: false,
            mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false, showsOnLockScreen: true, isAlerting: false),
            "snoozedAlarmHiddenOnLockScreenWhenLiveActivitiesDisabled")
        check(LockScreenPolicy.allowsDisplay(.client("1/clock-alarm.a"), bundleID: "com.apple.ClockAngel", isAirDropFinished: false,
            mode: .lockedLogin, activityKind: "alarm", showLiveActivities: true, showsOnLockScreen: true, isAlerting: false),
            "snoozedAlarmVisibleOnLockScreenWhenLiveActivitiesEnabled")
        check(LockScreenPolicy.allowsUserExpansion(.client("timer"), bundleID: "com.apple.ClockAngel", mode: .lockedLogin,
            activityKind: "timer"), "existingTimerLockControlsPreserved")

        // FaceTime mapper, selection, subtitle, initials
        check(FaceTimeStateMapper.map(id: "call", isFaceTime: false, active: true, connected: true,
            onHold: false, outgoing: true, ended: false, video: true, muted: false, connectedAt: now, name: "Test") == nil,
            "cameraAppNeverBecomesFaceTimeCall")
        check(FaceTimeStateMapper.map(id: "call", isFaceTime: true, active: true, connected: true,
            onHold: false, outgoing: true, ended: true, video: true, muted: false, connectedAt: now, name: "Test") == nil,
            "endedCallRemovesActivity")
        let call = FaceTimeStateMapper.map(id: "call", isFaceTime: true, active: true, connected: true,
            onHold: false, outgoing: true, ended: false, video: true, muted: false, connectedAt: now, name: "John Doe",
            sendingVideo: true, sharingScreen: false)!
        check(call.phase == .connected && call.elapsed(at: now.addingTimeInterval(65)) == 65, "elapsedUsesNativeConnectionDate")
        check(call.elapsed(at: now.addingTimeInterval(-1)) == 0, "elapsedClampsClockRollback")
        check(FaceTimeMetrics.subtitle(call, now: now.addingTimeInterval(65.8)) == "FaceTime Video - 1:05",
            "callElapsedDoesNotRoundIntoNextSecond")
        let audioCall = FaceTimeStateMapper.map(id: "audio", isFaceTime: true, active: true, connected: true,
            onHold: false, outgoing: true, ended: false, video: false, muted: false, connectedAt: now, name: "Alice")!
        check(FaceTimeMetrics.subtitle(audioCall, now: now.addingTimeInterval(65)) == "FaceTime Audio - 1:05",
            "audioCallSubtitle")
        check(AlarmStateMapper.map(id: "a", hour: 7, minute: 30, title: nil, firing: false,
            snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: Date(timeIntervalSince1970: 1e100)) == nil,
            "unrepresentableSnoozeDateCannotOverflowCountdown")
        check(FaceTimeSelection.active(from: [call, call]) == nil, "ambiguousCallIdentityFailsClosed")
        check(FaceTimeSelection.active(from: []) == nil, "callDeathRemovesSelection")
        check(AlarmSelection.active(from: []) == nil, "alarmDeathRemovesSelection")

        let incoming = FaceTimeStateMapper.map(id: "incoming", isFaceTime: true, active: true, connected: false,
            onHold: false, outgoing: false, ended: false, video: false, muted: false, connectedAt: nil, name: nil)!
        let incomingVideo = FaceTimeStateMapper.map(id: "incoming-v", isFaceTime: true, active: true, connected: false,
            onHold: false, outgoing: false, ended: false, video: true, muted: false, connectedAt: nil, name: "Jane Smith",
            canAnswer: true)!
        check(incoming.phase == .ringing && incoming.name == "FaceTime" && incoming.canAnswer, "incomingDoesNotInventElapsedTime")
        check(FaceTimeMetrics.subtitle(incoming, now: now) == "Incoming FaceTime Audio", "incomingAudioSubtitle")
        check(FaceTimeMetrics.subtitle(incomingVideo, now: now) == "Incoming FaceTime Video", "incomingVideoSubtitle")
        let heldCall = FaceTimeStateMapper.map(id: "held", isFaceTime: true, active: true, connected: false,
            onHold: true, outgoing: true, ended: false, video: true, muted: false, connectedAt: now, name: "Held")!
        let connectingCall = FaceTimeStateMapper.map(id: "conn", isFaceTime: true, active: true, connected: false,
            onHold: false, outgoing: true, ended: false, video: false, muted: false, connectedAt: nil, name: "Dialing")!
        check(FaceTimeMetrics.subtitle(heldCall, now: now) == "On Hold", "heldCallSubtitle")
        check(FaceTimeMetrics.subtitle(connectingCall, now: now) == "Connecting…", "connectingCallSubtitle")
        let multiSelected = FaceTimeSelection.active(from: [heldCall, incomingVideo, call])!
        check(multiSelected.id == incomingVideo.id && multiSelected.hasOtherCalls, "ringingPrecedesConnectedAndMarksOtherCalls")
        let twoActiveSelected = FaceTimeSelection.active(from: [heldCall, call])!
        check(twoActiveSelected.id == call.id && twoActiveSelected.hasOtherCalls, "connectedPrecedesHeldAndMarksOtherCalls")

        // Initials monogram extraction
        check(FaceTimeMetrics.initials(for: "John Doe") == "JD", "initialsTwoWords")
        check(FaceTimeMetrics.initials(for: "Alice") == "A", "initialsSingleWord")
        check(FaceTimeMetrics.initials(for: "Trần Trung Kiên") == "TK", "initialsDiacriticsFirstLast")
        check(FaceTimeMetrics.initials(for: "FaceTime") == nil, "initialsSkipsLiteralFaceTime")
        check(FaceTimeMetrics.initials(for: "+1 (555) 123-4567") == nil, "initialsSkipsPhoneNumber")
        check(FaceTimeMetrics.initials(for: "   ") == nil, "initialsSkipsEmpty")

        // FaceTimeActionPolicy guards
        check(!FaceTimeActionPolicy.allows(.end, expected: incoming, current: incoming, locked: false), "ringingRejectsEndUseDecline")
        check(FaceTimeActionPolicy.allows(.decline, expected: incoming, current: incoming, locked: false), "ringingAllowsDecline")
        check(FaceTimeActionPolicy.allows(.answer, expected: incoming, current: incoming, locked: false), "ringingAllowsAnswer")
        check(!FaceTimeActionPolicy.allows(.answer, expected: incoming, current: incoming, locked: true), "ringingAnswerBlockedWhenLocked")
        check(!FaceTimeActionPolicy.allows(.decline, expected: incoming, current: incoming, locked: true), "ringingDeclineBlockedWhenLocked")
        var unanswerable = incoming
        unanswerable.canAnswer = false
        check(!FaceTimeActionPolicy.allows(.answer, expected: unanswerable, current: unanswerable, locked: false),
            "ringingAnswerRequiresCanAnswerCall")
        check(!FaceTimeActionPolicy.allows(.answer, expected: incoming, current: unanswerable, locked: false),
            "staleCanAnswerChangeRejected")
        var ringingWithOther = incomingVideo
        ringingWithOther.hasOtherCalls = true
        var capsNoHoldAnswer = FaceTimeCapabilities.all
        capsNoHoldAnswer.canHoldAndAnswer = false
        check(!FaceTimeActionPolicy.allows(.answer, expected: ringingWithOther, current: ringingWithOther,
            locked: false, capabilities: capsNoHoldAnswer), "holdAndAnswerBlockedIfSelectorMissing")
        check(!FaceTimeActionPolicy.allows(.answer, expected: incomingVideo, current: ringingWithOther, locked: false),
            "staleHasOtherCallsChangeRejected")
        check(!FaceTimeActionPolicy.allows(.mute, expected: incoming, current: incoming, locked: false), "noMuteBeforeConnected")
        check(FaceTimeActionPolicy.allows(.mute, expected: call, current: call, locked: false), "muteActiveFaceTimeCall")
        var externallyMuted = call
        externallyMuted.muted = true
        check(!FaceTimeActionPolicy.allows(.mute, expected: call, current: externallyMuted, locked: false),
            "staleMuteTapCannotUnmuteExternalChange")
        check(FaceTimeActionPolicy.allows(.toggleVideo, expected: call, current: call, locked: false),
            "videoToggleAllowedOnConnectedVideoCall")
        check(!FaceTimeActionPolicy.allows(.toggleVideo, expected: audioCall, current: audioCall, locked: false),
            "videoToggleBlockedOnAudioCall")
        var cameraToggledExternally = call
        cameraToggledExternally.sendingVideo = false
        check(!FaceTimeActionPolicy.allows(.toggleVideo, expected: call, current: cameraToggledExternally, locked: false),
            "staleVideoToggleRejected")
        var capsNoVideo = FaceTimeCapabilities.all
        capsNoVideo.canToggleVideo = false
        check(!FaceTimeActionPolicy.allows(.toggleVideo, expected: call, current: call, locked: false, capabilities: capsNoVideo),
            "videoToggleBlockedWhenSelectorUnavailable")
        check(FaceTimeActionPolicy.allows(.holdOrSwap, expected: call, current: call, locked: false), "holdAllowedWhenConnected")
        check(FaceTimeActionPolicy.allows(.holdOrSwap, expected: heldCall, current: heldCall, locked: false), "unholdAllowedWhenHeld")
        check(!FaceTimeActionPolicy.allows(.holdOrSwap, expected: connectingCall, current: connectingCall, locked: false),
            "holdBlockedWhileConnecting")
        check(FaceTimeActionPolicy.allows(.openFaceTime, expected: call, current: call, locked: false), "openFaceTimeAllowedWhenUnlocked")
        check(!FaceTimeActionPolicy.allows(.openFaceTime, expected: call, current: call, locked: true), "openFaceTimeBlockedWhenLocked")
        check(!FaceTimeActionPolicy.allows(.end, expected: call, current: call, locked: true), "lockedCallControlsFailClosed")
        var replacement = call
        replacement.id = "replacement"
        check(!FaceTimeActionPolicy.allows(.end, expected: call, current: replacement, locked: false), "oldTapCannotEndReplacementCall")

        // Bridge ABI checks and optional selector resilience
        check(FaceTimeBridge.compatibilityFailure() == nil, "intelFaceTimeABI")
        check(FaceTimeBridge.compatibilityFailure(classes: { _ in nil }) != nil, "missingCallAPIPreservesAVFallback")
        check(FaceTimeBridge.compatibilityFailure(symbols: { _, _ in nil }) != nil, "missingCallNotificationsDisableOnlyCallFeature")
        check(MobileAlarmBridge.compatibilityFailure(symbols: { _, _ in nil }) != nil, "missingAlarmNotificationsDisableOnlyAlarmFeature")
        let wrongCall: AnyClass = objc_allocateClassPair(NSClassFromString("TUCall"), "GGAlarmFaceTimeWrongMute", 0)!
        let wrongMute: @convention(block) (AnyObject, CChar) -> Void = { _, _ in }
        class_addMethod(wrongCall, NSSelectorFromString("setMuted:"), imp_implementationWithBlock(wrongMute), "v20@0:8c16")
        objc_registerClassPair(wrongCall)
        check(FaceTimeBridge.compatibilityFailure(classes: { $0 == "TUCall" ? wrongCall : NSClassFromString($0) })?.contains("wrong encoding") == true,
            "voidMuteABICannotBeInvokedAsChar")

        // Optional selectors missing on another 26.x build must NOT fail compatibilityFailure, and probe reports false
        let minimalCenter: AnyClass = objc_allocateClassPair(NSClassFromString("TUCallCenter"), "GGMinimalCallCenter", 0)!
        objc_registerClassPair(minimalCenter)
        check(FaceTimeBridge.compatibilityFailure(classes: { name in
            if name == "TUCallCenter" { return NSClassFromString("TUCallCenter") }
            return NSClassFromString(name)
        }) == nil, "optionalSelectorsDoNotBreakCoreCompatibility")
        let probedLive = FaceTimeCapabilities.probe()
        check(probedLive.canAnswer && probedLive.canHoldAndAnswer && probedLive.canHold && probedLive.canUnhold
            && probedLive.canSwap && probedLive.canReadSendingVideo && probedLive.canToggleVideo
            && probedLive.canReadSharingScreen && probedLive.canReadCallerNameFromNetwork
            && probedLive.canReadAudioAndVideoCalls && probedLive.canObserveConversations
            && probedLive.canLeaveConversation,
            "liveMacOS26OptionalSelectorsPresent")
        let probedMissing = FaceTimeCapabilities.probe(classes: { _ in NSObject.self })
        check(probedMissing == .minimal, "missingOptionalSelectorsDegradeCleanly")

        // Bridge execute dispatch against real Objective-C fixture selectors
        let ftCenter = FaceTimeCenterFixture()
        let ftCall = FaceTimeCallFixture()
        check(FaceTimeBridge.execute(.answer, snapshot: incomingVideo, call: ftCall, center: ftCenter)
            && ftCenter.lastOperation == "answer" && ftCenter.lastCall === ftCall, "executeAnswerInvokesAnswerCall")
        check(FaceTimeBridge.execute(.answer, snapshot: ringingWithOther, call: ftCall, center: ftCenter)
            && ftCenter.lastOperation == "holdAndAnswer", "executeHoldAndAnswerInvokesHoldActiveAndAnswerCall")
        check(FaceTimeBridge.execute(.decline, snapshot: incomingVideo, call: ftCall, center: ftCenter)
            && ftCenter.lastOperation == "disconnect", "executeDeclineInvokesDisconnectCall")
        check(FaceTimeBridge.execute(.end, snapshot: call, call: ftCall, center: ftCenter)
            && ftCenter.lastOperation == "disconnect", "executeEndInvokesDisconnectCall")
        check(FaceTimeBridge.execute(.holdOrSwap, snapshot: call, call: ftCall, center: ftCenter)
            && ftCenter.lastOperation == "hold", "executeHoldInvokesHoldCall")
        check(FaceTimeBridge.execute(.holdOrSwap, snapshot: heldCall, call: ftCall, center: ftCenter)
            && ftCenter.lastOperation == "unhold", "executeUnholdInvokesUnholdCall")
        check(FaceTimeBridge.execute(.holdOrSwap, snapshot: twoActiveSelected, call: ftCall, center: ftCenter)
            && ftCenter.lastOperation == "swap", "executeSwapInvokesSwapCalls")
        check(FaceTimeBridge.execute(.mute, snapshot: call, call: ftCall, center: ftCenter)
            && ftCall.mutedValue == 1, "executeMuteSetsMutedOne")
        check(FaceTimeBridge.execute(.toggleVideo, snapshot: call, call: ftCall, center: ftCenter)
            && ftCall.sendingVideoValue == 0, "executeToggleVideoTurnsOffSendingVideo")
        var videoOffCall = call
        videoOffCall.sendingVideo = false
        check(FaceTimeBridge.execute(.toggleVideo, snapshot: videoOffCall, call: ftCall, center: ftCenter)
            && ftCall.sendingVideoValue == 1, "executeToggleVideoTurnsOnSendingVideo")
        check(!FaceTimeBridge.execute(.mute, snapshot: call, call: NSObject(), center: ftCenter),
            "executeRejectsIncompatibleCallTarget")

        // Conversation (FaceTime Link / Group FaceTime) mapper, policy, hit rects, and leave dispatch
        let convUUID = UUID()
        let waitingConv = FaceTimeConversationMapper.map(
            uuid: convUUID, isFaceTimeProvider: true, hasJoined: true, onCurrentDevice: true,
            video: true, videoEnabled: true, videoPaused: false, audioEnabled: true,
            screenEnabled: false, remoteParticipantCount: 0, timebase: now, name: "  "
        )!
        check(waitingConv.id == "conv:\(convUUID.uuidString)" && waitingConv.name == "FaceTime"
            && waitingConv.waitingForOthers && waitingConv.isConversationOnly && waitingConv.connectedAt == nil
            && FaceTimeMetrics.subtitle(waitingConv, now: now.addingTimeInterval(40)) == "Waiting for Others",
            "conversationWaitingForOthersUsesWaitingSubtitleWithoutTimer")
        let activeConv = FaceTimeConversationMapper.map(
            uuid: convUUID, isFaceTimeProvider: true, hasJoined: true, onCurrentDevice: true,
            video: true, videoEnabled: true, videoPaused: false, audioEnabled: false,
            screenEnabled: true, remoteParticipantCount: 2, timebase: now, name: "Team Sync"
        )!
        check(!activeConv.waitingForOthers && activeConv.muted && activeConv.sharingScreen
            && activeConv.connectedAt == now
            && FaceTimeMetrics.subtitle(activeConv, now: now.addingTimeInterval(65)) == "FaceTime Video - 1:05",
            "conversationWithRemoteParticipantsShowsElapsedTime")
        check(FaceTimeConversationMapper.map(
            uuid: convUUID, isFaceTimeProvider: true, hasJoined: false, onCurrentDevice: true,
            video: true, videoEnabled: true, videoPaused: false, audioEnabled: true,
            screenEnabled: false, remoteParticipantCount: 0, timebase: nil, name: nil
        ) == nil, "unjoinedConversationIgnored")
        check(FaceTimeConversationMapper.map(
            uuid: convUUID, isFaceTimeProvider: true, hasJoined: true, onCurrentDevice: false,
            video: true, videoEnabled: true, videoPaused: false, audioEnabled: true,
            screenEnabled: false, remoteParticipantCount: 0, timebase: nil, name: nil
        ) == nil, "otherDeviceConversationIgnored")
        check(FaceTimeConversationMapper.map(
            uuid: convUUID, isFaceTimeProvider: false, hasJoined: true, onCurrentDevice: true,
            video: true, videoEnabled: true, videoPaused: false, audioEnabled: true,
            screenEnabled: false, remoteParticipantCount: 0, timebase: nil, name: nil
        ) == nil, "nonFaceTimeConversationProviderIgnored")
        check(FaceTimeActionPolicy.allows(.end, expected: waitingConv, current: waitingConv, locked: false)
            && FaceTimeActionPolicy.allows(.openFaceTime, expected: waitingConv, current: waitingConv, locked: false)
            && !FaceTimeActionPolicy.allows(.mute, expected: waitingConv, current: waitingConv, locked: false)
            && !FaceTimeActionPolicy.allows(.toggleVideo, expected: waitingConv, current: waitingConv, locked: false)
            && !FaceTimeActionPolicy.allows(.holdOrSwap, expected: waitingConv, current: waitingConv, locked: false)
            && !FaceTimeActionPolicy.allows(.answer, expected: waitingConv, current: waitingConv, locked: false)
            && !FaceTimeActionPolicy.allows(.decline, expected: waitingConv, current: waitingConv, locked: false)
            && !FaceTimeActionPolicy.allows(.end, expected: waitingConv, current: waitingConv, locked: true)
            && !FaceTimeActionPolicy.allows(.end, expected: waitingConv, current: waitingConv, locked: false, capabilities: .minimal),
            "conversationActionPolicyAllowsOnlyEndAndOpenFaceTime")
        let convRects = FaceTimeMetrics.interactiveRects(for: waitingConv, sensorHeight: 34)
        check(convRects.count == 3
            && convRects.contains(FaceTimeMetrics.headerFrame(sensorHeight: 34))
            && convRects.contains(FaceTimeMetrics.buttonFrame(3, sensorHeight: 34))
            && convRects.contains(FaceTimeMetrics.buttonFrame(4, sensorHeight: 34)),
            "conversationInteractiveRectsExposeHeaderOpenAndEndOnly")
        let convManagerFixture = FaceTimeConversationManagerFixture()
        check(FaceTimeBridge.executeConversation(.end, uuid: convUUID, conversationManager: convManagerFixture)
            && convManagerFixture.leftUUID == convUUID,
            "executeConversationEndDispatchesLeaveConversationWithUUID")
        check(!FaceTimeBridge.executeConversation(.mute, uuid: convUUID, conversationManager: convManagerFixture)
            && !FaceTimeBridge.executeConversation(.end, uuid: convUUID, conversationManager: NSObject()),
            "executeConversationRejectsNonEndAndIncompatibleTarget")

        var wrongNotification: CFString = "NotTheNativeNotification" as CFString
        withUnsafeMutablePointer(to: &wrongNotification) { pointer in
            check(MobileAlarmBridge.compatibilityFailure(symbols: { handle, name in
                name == "MTAlarmManagerAlarmFired" ? UnsafeMutableRawPointer(pointer) : ggLookupSymbol(handle, name)
            })?.contains("wrong constant") == true, "wrongAlarmNotificationFailsClosed")
        }

        // [FT-1] Obstruction clearance + LTR/RTL button geometry
        check(FaceTimeMetrics.topClearance(sensorHeight: 34) == 20, "topClearanceMatchesSensorHeight")
        check(FaceTimeMetrics.expandedSize(sensorHeight: 34) == CGSize(width: 285, height: 144), "expandedSizeIncludesTopClearance")
        check(FaceTimeMetrics.headerFrame(sensorHeight: 34).minY >= 34, "headerSitsStrictlyBelowSensorHeight")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(0).midX, y: FaceTimeMetrics.buttonFrame(0).midY),
            snapshot: call) == .toggleVideo, "callCameraHitMatchesRenderedButton")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(1).midX, y: FaceTimeMetrics.buttonFrame(1).midY),
            snapshot: call) == .mute, "callMuteHitMatchesRenderedButton")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(2).midX, y: FaceTimeMetrics.buttonFrame(2).midY),
            snapshot: call) == .holdOrSwap, "callHoldHitMatchesRenderedButton")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(3).midX, y: FaceTimeMetrics.buttonFrame(3).midY),
            snapshot: call) == .openFaceTime, "callOpenFaceTimeHitMatchesRenderedButton")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(4).midX, y: FaceTimeMetrics.buttonFrame(4).midY),
            snapshot: call) == .end, "callEndHitMatchesRenderedButton")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.headerFrame().midX, y: FaceTimeMetrics.headerFrame().midY),
            snapshot: call) == .openFaceTime, "callHeaderHitOpensFaceTime")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(0).midX, y: FaceTimeMetrics.buttonFrame(0).midY),
            snapshot: audioCall) == nil, "audioCallDisablesCameraHit")
        check(FaceTimeMetrics.action(at: CGPoint(x: 33, y: 111), snapshot: call, isRTL: true) == .end,
            "callEndMirrorsWithRTLRenderer")
        check(FaceTimeMetrics.action(at: CGPoint(x: 252, y: 111), snapshot: call, isRTL: true) == .toggleVideo,
            "rtlCameraMirrorsOppositeEndCall")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.ringingButtonFrame(0).midX, y: FaceTimeMetrics.ringingButtonFrame(0).midY),
            snapshot: incomingVideo) == .decline, "ringingDeclineHitLTR")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.ringingButtonFrame(1).midX, y: FaceTimeMetrics.ringingButtonFrame(1).midY),
            snapshot: incomingVideo) == .answer, "ringingAnswerHitLTR")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.ringingButtonFrame(0, isRTL: true).midX,
            y: FaceTimeMetrics.ringingButtonFrame(0, isRTL: true).midY), snapshot: incomingVideo, isRTL: true) == .decline,
            "ringingDeclineHitRTL")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.ringingButtonFrame(1, isRTL: true).midX,
            y: FaceTimeMetrics.ringingButtonFrame(1, isRTL: true).midY), snapshot: incomingVideo, isRTL: true) == .answer,
            "ringingAnswerHitRTL")

        // Adjunct and client lifecycle checks
        check(adjunctBesideExpanded(.client("call"), consequentialClientIDs: ["call"]), "nativeCallRemainsBesideExpanded")
        check(adjunctBesideExpanded(expanded: .nowPlaying, elements: [.nowPlaying, .client("call")],
            consequentialClientIDs: ["call"]) == .client("call"), "consequentialIdentityReachesExpandedSelector")
        check(!adjunctBesideExpanded(.client("timer"), consequentialClientIDs: ["call"]), "timerStillRecombinesBesideExpanded")

        // [FT-3] True zero-width compactTrailing & 27.3 trailing indicator states + [FT-2] workspace observer + [FT-4] press
        var expandRequests: [(String, Bool)] = []
        registry.onExpandRequest = { id, expand in expandRequests.append((id, expand)) }
        var currentFrontmost: String? = "com.apple.Safari"
        var openedFaceTimeCount = 0
        var faceTime: FaceTimeActivityClient? = FaceTimeActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        faceTime!.frontmostBundleID = { currentFrontmost }
        faceTime!.openFaceTimeHandler = { openedFaceTimeCount += 1; return true }
        faceTime!.isLocked = { false }

        // Incoming .ringing shows in island, auto-expands when unlocked, stays hidden on lock screen, and keeps AV module visible
        faceTime!.apply(incomingVideo)
        check(registry.activities.count == 1 && registry.activities.first?.showsOnLockScreen == false
            && registry.activities.first?.allowsLockScreenExpansion == false
            && registry.activities.first?.hidesAttachedAVModule == false,
            "incomingCallPublishesWithoutLockScreenLeakOrHidingAV")
        check(expandRequests.last?.1 == true, "incomingRingingRequestsExpansionWhenUnlocked")
        check(registry.activities.first?.surfaces[.compactTrailing]?.width == 24
            && faceTime!.view(for: .compactTrailing) != nil, "ringingShowsGreenTrailingBadge")
        let declinePoint = CGPoint(x: FaceTimeMetrics.ringingButtonFrame(0).midX, y: FaceTimeMetrics.ringingButtonFrame(0).midY)
        let answerPoint = CGPoint(x: FaceTimeMetrics.ringingButtonFrame(1).midX, y: FaceTimeMetrics.ringingButtonFrame(1).midY)
        check(registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(declinePoint) }) == true
            && registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(answerPoint) }) == true,
            "ringingPublishesAnswerAndDeclineInteractiveRects")

        // Frontmost hiding + instant NSWorkspace notification restoration [FT-2]
        currentFrontmost = "com.apple.FaceTime"
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        check(registry.activities.isEmpty, "workspaceNotificationHidesImmediatelyWhenFaceTimeFrontmost")
        currentFrontmost = "com.apple.Safari"
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        check(registry.activities.count == 1, "workspaceNotificationRestoresImmediatelyWhenLeavingFaceTime")

        // Connected without screen share -> true 0-width compactTrailing [FT-3] and hides attached AV module
        faceTime!.apply(call)
        check(registry.activities.count == 1 && registry.activities.first?.bundleID == "com.apple.InCallService",
            "backgroundFaceTimeUsesNativeClientIdentity")
        check(registry.activities.first?.hidesAttachedAVModule == true, "activeCallHidesAttachedAVModule")
        check(registry.activities.first?.showsOnLockScreen == false, "callIdentityNeverLeaksOnLockScreen")
        check(registry.activities.first?.surfaces[.compactTrailing]?.width == 0
            && faceTime!.view(for: .compactTrailing) == nil, "connectedWithoutScreenShareUsesZeroWidthTrailing")
        check(faceTime!.view(for: .expanded) != nil, "faceTimeHasLocalExpandedSurface")

        // Geometry check: 0 trailing width matches nil trailing (no 1 pt ghost inflation)
        var geom = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
        geom.privacyIndicatorDiameter = 6
        check(geom.compact(leading: 27, trailing: 0).shape == geom.compact(leading: 27, trailing: nil).shape,
            "zeroWidthCompactTrailingMatchesNilTrailing")
        check(geom.compact(leading: 27, trailing: 0).shape.frame.width < geom.compact(leading: 27, trailing: 1).shape.frame.width,
            "zeroWidthCompactTrailingAvoidsGhost1PtInflation")

        // Connecting, held, and screen-sharing compact trailing states
        faceTime!.apply(connectingCall)
        check(registry.activities.first?.surfaces[.compactTrailing]?.width == 0
            && faceTime!.view(for: .compactTrailing) == nil, "connectingUsesZeroWidthTrailing")
        faceTime!.apply(heldCall)
        check(registry.activities.first?.surfaces[.compactTrailing]?.width == 20
            && faceTime!.view(for: .compactTrailing) != nil, "heldShowsPauseTrailingBadge")
        var sharingCall = call
        sharingCall.sharingScreen = true
        faceTime!.apply(sharingCall)
        check(registry.activities.first?.surfaces[.compactTrailing]?.width == 22
            && faceTime!.view(for: .compactTrailing) != nil, "screenShareShowsTrailingBadge")

        // Graceful degradation when optional selectors unavailable
        faceTime!.apply(call)
        faceTime!.capabilities = .minimal
        let camPoint = CGPoint(x: FaceTimeMetrics.buttonFrame(0).midX, y: FaceTimeMetrics.buttonFrame(0).midY)
        let mutePoint = CGPoint(x: FaceTimeMetrics.buttonFrame(1).midX, y: FaceTimeMetrics.buttonFrame(1).midY)
        let holdPoint = CGPoint(x: FaceTimeMetrics.buttonFrame(2).midX, y: FaceTimeMetrics.buttonFrame(2).midY)
        let openPoint = CGPoint(x: FaceTimeMetrics.buttonFrame(3).midX, y: FaceTimeMetrics.buttonFrame(3).midY)
        let headerPoint = CGPoint(x: FaceTimeMetrics.headerFrame().midX, y: FaceTimeMetrics.headerFrame().midY)
        check(registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(camPoint) }) == false
            && registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(holdPoint) }) == false
            && registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(mutePoint) }) == true,
            "minimalCapabilitiesDropUnavailableOptionalRectsWithoutBreakingCore")
        faceTime!.capabilities = .all

        // [FT-4] Pointer press tracking, drag-off, cancel, openFaceTime via button & header
        check(registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(mutePoint) }) == true,
            "callControlCapturesRealMouseDownBeforeCallCanChange")
        check(faceTime!.handlePointer(at: mutePoint, phase: .began), "callPressCapturesOccurrence")
        let expandedModelView = faceTime!.view(for: .expanded) as? NSHostingView<FaceTimeExpanded>
        check(expandedModelView?.rootView.model.pressedAction == .mute, "ft4SetsPressedActionOnBegan")
        check(faceTime!.handlePointer(at: CGPoint(x: 5, y: 5), phase: .changed), "dragOffConsumed")
        check(expandedModelView?.rootView.model.pressedAction == nil, "ft4ClearsPressedActionOnDragOff")
        check(faceTime!.handlePointer(at: mutePoint, phase: .changed), "dragBackInConsumed")
        check(expandedModelView?.rootView.model.pressedAction == .mute, "ft4RestoresPressedActionOnDragBack")
        faceTime!.cancelPointer()
        check(expandedModelView?.rootView.model.pressedAction == nil, "ft4ClearsPressedActionOnCancel")
        check(!faceTime!.handlePointer(at: mutePoint, phase: .ended), "callLockCancellationDropsPendingPress")

        // Open FaceTime via button 3 and via header tap
        check(faceTime!.handlePointer(at: openPoint, phase: .began)
            && faceTime!.handlePointer(at: openPoint, phase: .ended)
            && openedFaceTimeCount == 1, "openFaceTimeButtonInvokesHandler")
        check(faceTime!.handlePointer(at: headerPoint, phase: .began)
            && expandedModelView?.rootView.model.pressedHeader == true
            && faceTime!.handlePointer(at: headerPoint, phase: .ended)
            && openedFaceTimeCount == 2, "headerTapOpensFaceTime")
        faceTime!.isLocked = { true }
        check(faceTime!.handlePointer(at: openPoint, phase: .began)
            && expandedModelView?.rootView.model.pressedAction == nil
            && !faceTime!.handlePointer(at: openPoint, phase: .ended)
            && openedFaceTimeCount == 2, "lockedOpenFaceTimeBlocked")

        // Clear activity & verify deinit removes workspace observer cleanly
        faceTime!.apply(nil)
        check(registry.activities.isEmpty && faceTime!.activityID == nil, "callRemovalClearsLocalSurface")
        faceTime = nil
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        check(registry.activities.isEmpty, "deinitRemovesWorkspaceObserver")
        registry.onExpandRequest = nil

        MainActor.assumeIsolated {
            renderCall(call); renderCall(call, isRTL: true)
            var mutedCall = call; mutedCall.muted = true
            renderMutedCall(mutedCall); renderMutedCall(mutedCall, isRTL: true)
            renderRingingCall(incomingVideo); renderRingingCall(incomingVideo, isRTL: true)
            renderSnoozedAlarm(snoozed); renderSnoozedAlarm(snoozed, isRTL: true)
        }
        print("alarmFaceTime: \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor static func renderSnoozedAlarm(_ snapshot: AlarmSnapshot, isRTL: Bool = false) {
        let model = AlarmViewModel(snapshot)
        model.now = snapshot.snoozeDate!.addingTimeInterval(-90)
        let renderer = ImageRenderer(content: AlarmExpanded(model: model)
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
            .background(Color.black))
        renderer.scale = 2
        guard let image = renderer.cgImage else { check(false, "snoozedAlarmRendersWithoutWindow"); return }
        check(image.width == 520 && image.height == 126, "snoozedAlarmExpandedRenderSize")
        let bitmap = NSBitmapImageRep(cgImage: image)
        func grayButton(atX x: Int) -> Bool {
            guard let color = bitmap.colorAt(x: x * 2, y: 47 * 2)?.usingColorSpace(.sRGB) else { return false }
            // Test geometry, not color-profile conversion: separate the gray circle from black and orange text.
            return color.redComponent > 0.1 && color.redComponent < 0.5
                && abs(color.redComponent - color.greenComponent) < 0.02
                && abs(color.redComponent - color.blueComponent) < 0.02
        }
        check(grayButton(atX: isRTL ? 230 : 30), "snoozedAlarmRendersNativeLeadingDismissCircle RTL=\(isRTL)")
        check(!grayButton(atX: isRTL ? 30 : 230), "snoozedAlarmTrailingAreaContainsCountdownNotDismiss RTL=\(isRTL)")
        if !isRTL, let path = ProcessInfo.processInfo.environment["GG_ALARM_SNOOZE_PREVIEW"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    @MainActor static func scanBoundingCenter(
        in bitmap: NSBitmapImageRep, width: Int, height: Int,
        matching: (NSColor) -> Bool
    ) -> (center: CGPoint, minY: Int)? {
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), matching(color) else { continue }
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return nil }
        return (CGPoint(x: Double(minX + maxX + 1) / 4, y: Double(minY + maxY + 1) / 4), minY)
    }

    @MainActor static func minNonBlackPixelY(in bitmap: NSBitmapImageRep, width: Int, height: Int) -> Int? {
        for y in 0..<height {
            for x in 0..<width {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.redComponent > 0.03 || c.greenComponent > 0.03 || c.blueComponent > 0.03 {
                    return y
                }
            }
        }
        return nil
    }

    @MainActor static func renderCall(_ call: FaceTimeSnapshot, isRTL: Bool = false) {
        let model = FaceTimeViewModel(call)
        model.now = call.connectedAt?.addingTimeInterval(65) ?? Date()
        let renderer = ImageRenderer(content: FaceTimeExpanded(model: model, sensorHeight: 34)
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight).background(Color.black))
        renderer.scale = 2
        guard let image = renderer.cgImage else { check(false, "callRendersWithoutWindow"); return }
        check(image.width == 570 && image.height == 288, "callExpandedRenderSize RTL=\(isRTL)")
        let bitmap = NSBitmapImageRep(cgImage: image)
        let firstY = minNonBlackPixelY(in: bitmap, width: image.width, height: image.height) ?? 0
        check(firstY >= 68, "ft1ActiveCallHeaderClearsSensorHeight34 RTL=\(isRTL) firstY=\(firstY)")
        let redHit = scanBoundingCenter(in: bitmap, width: image.width, height: image.height) {
            $0.redComponent > 0.8 && $0.greenComponent < 0.4 && $0.blueComponent < 0.4
        }
        let hit = FaceTimeMetrics.buttonFrame(4, isRTL: isRTL, sensorHeight: 34)
        check(redHit != nil && abs(redHit!.center.x - hit.midX) <= 1 && abs(redHit!.center.y - hit.midY) <= 1,
            "callEndHitMatchesRenderedRedCircle RTL=\(isRTL) center=\(String(describing: redHit?.center)) hit=\(hit)")
        if !isRTL, let path = ProcessInfo.processInfo.environment["GG_ALARM_FACETIME_PREVIEW"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    @MainActor static func renderMutedCall(_ call: FaceTimeSnapshot, isRTL: Bool = false) {
        let model = FaceTimeViewModel(call)
        let renderer = ImageRenderer(content: FaceTimeExpanded(model: model, sensorHeight: 34)
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight).background(Color.black))
        renderer.scale = 2
        guard let image = renderer.cgImage else { check(false, "mutedCallRendersWithoutWindow"); return }
        let bitmap = NSBitmapImageRep(cgImage: image)
        let muteHit = FaceTimeMetrics.buttonFrame(1, isRTL: isRTL, sensorHeight: 34)
        // Scan around muteHit only (other buttons contain white SF symbols) and verify solid white circle bounds.
        let xStart = max(0, Int((muteHit.minX - 2) * 2))
        let xEnd = min(image.width - 1, Int((muteHit.maxX + 2) * 2))
        let yStart = max(0, Int((muteHit.minY - 2) * 2))
        let yEnd = min(image.height - 1, Int((muteHit.maxY + 2) * 2))
        var minX = image.width, maxX = -1, minY = image.height, maxY = -1
        for y in yStart...yEnd {
            for x in xStart...xEnd {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      c.redComponent > 0.9, c.greenComponent > 0.9, c.blueComponent > 0.9 else { continue }
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let center = CGPoint(x: Double(minX + maxX + 1) / 4, y: Double(minY + maxY + 1) / 4)
        let renderedWidth = Double(maxX - minX + 1) / 2
        let holdHit = FaceTimeMetrics.buttonFrame(2, isRTL: isRTL, sensorHeight: 34)
        let holdRim = bitmap.colorAt(x: Int((holdHit.minX + 5) * 2), y: Int(holdHit.midY * 2))?.usingColorSpace(.sRGB)
        check(maxX >= minX && abs(center.x - muteHit.midX) <= 1 && abs(center.y - muteHit.midY) <= 1
            && abs(renderedWidth - FaceTimeMetrics.buttonSize) <= 1
            && (holdRim?.redComponent ?? 1) < 0.4,
            "callMuteHitMatchesRenderedWhiteCircle RTL=\(isRTL) center=\(center) w=\(renderedWidth) hit=\(muteHit)")
    }

    @MainActor static func renderRingingCall(_ call: FaceTimeSnapshot, isRTL: Bool = false) {
        let model = FaceTimeViewModel(call)
        let renderer = ImageRenderer(content: FaceTimeExpanded(model: model, sensorHeight: 34)
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight).background(Color.black))
        renderer.scale = 2
        guard let image = renderer.cgImage else { check(false, "ringingCallRendersWithoutWindow"); return }
        check(image.width == 570 && image.height == 288, "ringingExpandedRenderSize RTL=\(isRTL)")
        let bitmap = NSBitmapImageRep(cgImage: image)
        let firstY = minNonBlackPixelY(in: bitmap, width: image.width, height: image.height) ?? 0
        check(firstY >= 68, "ft1RingingCallHeaderClearsSensorHeight34 RTL=\(isRTL) firstY=\(firstY)")
        let declineScan = scanBoundingCenter(in: bitmap, width: image.width, height: image.height) {
            $0.redComponent > 0.8 && $0.greenComponent < 0.4 && $0.blueComponent < 0.4
        }
        let answerScan = scanBoundingCenter(in: bitmap, width: image.width, height: image.height) {
            $0.greenComponent > 0.65 && $0.redComponent < 0.35 && $0.blueComponent < 0.45
        }
        let declineHit = FaceTimeMetrics.ringingButtonFrame(0, isRTL: isRTL, sensorHeight: 34)
        let answerHit = FaceTimeMetrics.ringingButtonFrame(1, isRTL: isRTL, sensorHeight: 34)
        check(declineScan != nil && abs(declineScan!.center.x - declineHit.midX) <= 1 && abs(declineScan!.center.y - declineHit.midY) <= 1,
            "ringingDeclineHitMatchesRenderedRedCapsule RTL=\(isRTL) center=\(String(describing: declineScan?.center)) hit=\(declineHit)")
        check(answerScan != nil && abs(answerScan!.center.x - answerHit.midX) <= 1 && abs(answerScan!.center.y - answerHit.midY) <= 1,
            "ringingAnswerHitMatchesRenderedGreenCapsule RTL=\(isRTL) center=\(String(describing: answerScan?.center)) hit=\(answerHit)")
    }
}
