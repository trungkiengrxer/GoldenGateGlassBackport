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
        check(registry.activities.first?.showsOnLockScreen == false, "alarmLockVisibilityFailsClosedUntilNativePolicyVerified")
        alarm.isLocked = { false }
        let dismissPoint = CGPoint(x: AlarmMetrics.dismissFrame().midX, y: AlarmMetrics.dismissFrame().midY)
        check(registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(dismissPoint) }) == true,
            "alarmControlCapturesRealMouseDownBeforeOccurrenceCanChange")
        check(!alarm.handlePointer(at: dismissPoint, phase: .ended), "alarmReleaseWithoutDownDoesNothing")
        check(alarm.handlePointer(at: dismissPoint, phase: .began), "alarmPressCapturesOccurrence")
        alarm.cancelPointer()
        check(!alarm.handlePointer(at: dismissPoint, phase: .ended), "alarmLockCancellationDropsPendingPress")
        alarm.apply(nil)
        check(registry.activities.count == 1 && registry.activities.first?.kind == "timer", "alarmRemovalRestoresExistingTimer")
        timer.clearDebugTimer()
        check(MobileAlarmBridge.compatibilityFailure() == nil, "intelAlarmABI")
        check(MobileAlarmBridge.compatibilityFailure(classes: { _ in nil }) != nil, "missingAlarmClassDisablesOnlyAlarm")
        check(!LockScreenPolicy.allowsDisplay(.client("alarm"), bundleID: "com.apple.ClockAngel", isAirDropFinished: false,
            mode: .lockedLogin, activityKind: "alarm", showsOnLockScreen: false), "timerDisplayExceptionDoesNotRevealAlarmTitle")
        check(!LockScreenPolicy.allowsDisplay(.client("alarm"), bundleID: "com.apple.ClockAngel", isAirDropFinished: false,
            mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false, showsOnLockScreen: true), "alarmRespectsLockVisibilityPreference")
        check(!LockScreenPolicy.allowsUserExpansion(.client("alarm"), bundleID: "com.apple.ClockAngel", mode: .lockedLogin,
            activityKind: "alarm", showsOnLockScreen: true, allowsLockScreenExpansion: false), "timerLockExceptionDoesNotUnlockAlarm")
        check(LockScreenPolicy.allowsUserExpansion(.client("timer"), bundleID: "com.apple.ClockAngel", mode: .lockedLogin,
            activityKind: "timer"), "existingTimerLockControlsPreserved")

        check(FaceTimeStateMapper.map(id: "call", isFaceTime: false, active: true, connected: true,
            onHold: false, outgoing: true, ended: false, video: true, muted: false, connectedAt: now, name: "Test") == nil,
            "cameraAppNeverBecomesFaceTimeCall")
        check(FaceTimeStateMapper.map(id: "call", isFaceTime: true, active: true, connected: true,
            onHold: false, outgoing: true, ended: true, video: true, muted: false, connectedAt: now, name: "Test") == nil,
            "endedCallRemovesActivity")
        let call = FaceTimeStateMapper.map(id: "call", isFaceTime: true, active: true, connected: true,
            onHold: false, outgoing: true, ended: false, video: true, muted: false, connectedAt: now, name: "Test")!
        check(call.phase == .connected && call.elapsed(at: now.addingTimeInterval(65)) == 65, "elapsedUsesNativeConnectionDate")
        check(call.elapsed(at: now.addingTimeInterval(-1)) == 0, "elapsedClampsClockRollback")
        check(FaceTimeMetrics.subtitle(call, now: now.addingTimeInterval(65.8)).hasSuffix("1:05"), "callElapsedDoesNotRoundIntoNextSecond")
        check(AlarmStateMapper.map(id: "a", hour: 7, minute: 30, title: nil, firing: false,
            snoozed: true, allowsSnooze: true, firedDate: now, snoozeDate: Date(timeIntervalSince1970: 1e100)) == nil,
            "unrepresentableSnoozeDateCannotOverflowCountdown")
        check(FaceTimeSelection.active(from: [call, call]) == nil, "ambiguousCallIdentityFailsClosed")
        check(FaceTimeSelection.active(from: []) == nil, "callDeathRemovesSelection")
        check(AlarmSelection.active(from: []) == nil, "alarmDeathRemovesSelection")
        let incoming = FaceTimeStateMapper.map(id: "incoming", isFaceTime: true, active: true, connected: false,
            onHold: false, outgoing: false, ended: false, video: false, muted: false, connectedAt: nil, name: nil)!
        check(incoming.phase == .ringing && incoming.name == "FaceTime", "incomingDoesNotInventElapsedTime")
        check(!FaceTimeActionPolicy.allows(.end, expected: incoming, current: incoming, locked: false), "ringingKeepsSystemAnswerDeclineUI")
        check(!FaceTimeActionPolicy.allows(.mute, expected: incoming, current: incoming, locked: false), "noMuteBeforeConnected")
        check(FaceTimeActionPolicy.allows(.mute, expected: call, current: call, locked: false), "muteActiveFaceTimeCall")
        var externallyMuted = call
        externallyMuted.muted = true
        check(!FaceTimeActionPolicy.allows(.mute, expected: call, current: externallyMuted, locked: false), "staleMuteTapCannotUnmuteExternalChange")
        check(!FaceTimeActionPolicy.allows(.end, expected: call, current: call, locked: true), "lockedCallControlsFailClosed")
        var replacement = call
        replacement.id = "replacement"
        check(!FaceTimeActionPolicy.allows(.end, expected: call, current: replacement, locked: false), "oldTapCannotEndReplacementCall")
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
        var wrongNotification: CFString = "NotTheNativeNotification" as CFString
        withUnsafeMutablePointer(to: &wrongNotification) { pointer in
            check(MobileAlarmBridge.compatibilityFailure(symbols: { handle, name in
                name == "MTAlarmManagerAlarmFired" ? UnsafeMutableRawPointer(pointer) : ggLookupSymbol(handle, name)
            })?.contains("wrong constant") == true, "wrongAlarmNotificationFailsClosed")
        }
        check(adjunctBesideExpanded(.client("call"), consequentialClientIDs: ["call"]), "nativeCallRemainsBesideExpanded")
        check(adjunctBesideExpanded(expanded: .nowPlaying, elements: [.nowPlaying, .client("call")],
            consequentialClientIDs: ["call"]) == .client("call"), "consequentialIdentityReachesExpandedSelector")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(1).midX, y: FaceTimeMetrics.buttonFrame(1).midY)) == .mute,
            "callMuteHitMatchesRenderedButton")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(4).midX, y: FaceTimeMetrics.buttonFrame(4).midY)) == .end,
            "callEndHitMatchesRenderedButton")
        check(FaceTimeMetrics.action(at: CGPoint(x: FaceTimeMetrics.buttonFrame(0).midX, y: FaceTimeMetrics.buttonFrame(0).midY)) == nil,
            "unverifiedCameraControlNeverDispatches")
        check(FaceTimeMetrics.action(at: CGPoint(x: 33, y: 91), isRTL: true) == .end, "callEndMirrorsWithRTLRenderer")
        check(FaceTimeMetrics.action(at: CGPoint(x: 252, y: 91), isRTL: true) == nil, "rtlCameraPositionCannotAccidentallyEndCall")
        check(!adjunctBesideExpanded(.client("timer"), consequentialClientIDs: ["call"]), "timerStillRecombinesBesideExpanded")
        let faceTime = FaceTimeActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        faceTime.apply(incoming)
        check(registry.activities.isEmpty, "incomingCallKeepsNativePresentation")
        faceTime.apply(call, appIsFrontmost: true)
        check(registry.activities.isEmpty, "foregroundCallKeepsAVAndNativeWindow")
        faceTime.apply(call)
        check(registry.activities.count == 1 && registry.activities.first?.bundleID == "com.apple.InCallService", "backgroundFaceTimeUsesNativeClientIdentity")
        check(registry.activities.first?.hidesAttachedAVModule == false, "unverifiedCallPolicyNeverHidesPrivacyModule")
        check(registry.activities.first?.showsOnLockScreen == false, "callIdentityNeverLeaksOnLockScreen")
        check(faceTime.view(for: .expanded) != nil, "faceTimeHasLocalExpandedSurface")
        faceTime.isLocked = { false }
        let mutePoint = CGPoint(x: FaceTimeMetrics.buttonFrame(1).midX, y: FaceTimeMetrics.buttonFrame(1).midY)
        check(registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(mutePoint) }) == true,
            "callControlCapturesRealMouseDownBeforeCallCanChange")
        check(faceTime.handlePointer(at: mutePoint, phase: .began), "callPressCapturesOccurrence")
        faceTime.cancelPointer()
        check(!faceTime.handlePointer(at: mutePoint, phase: .ended), "callLockCancellationDropsPendingPress")
        faceTime.apply(nil)
        check(registry.activities.isEmpty && faceTime.activityID == nil, "callRemovalClearsLocalSurface")
        MainActor.assumeIsolated {
            renderCall(call); renderCall(call, isRTL: true)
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

    @MainActor static func renderCall(_ call: FaceTimeSnapshot, isRTL: Bool = false) {
        let model = FaceTimeViewModel(call)
        let renderer = ImageRenderer(content: FaceTimeExpanded(model: model)
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight).background(Color.black))
        renderer.scale = 2
        guard let image = renderer.cgImage else { check(false, "callRendersWithoutWindow"); return }
        check(image.width == 570 && image.height == 248, "callExpandedRenderSize")
        let bitmap = NSBitmapImageRep(cgImage: image)
        var minX = image.width, maxX = -1, minY = image.height, maxY = -1
        for y in 0..<image.height { for x in 0..<image.width {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                  color.redComponent > 0.8, color.greenComponent < 0.4, color.blueComponent < 0.4 else { continue }
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        let center = CGPoint(x: Double(minX + maxX + 1) / 4, y: Double(minY + maxY + 1) / 4)
        let hit = FaceTimeMetrics.buttonFrame(4, isRTL: isRTL)
        check(maxX >= minX && abs(center.x - hit.midX) <= 1 && abs(center.y - hit.midY) <= 1,
            "callEndHitMatchesRenderedRedCircle RTL=\(isRTL) center=\(center) hit=\(hit)")
        if !isRTL, let path = ProcessInfo.processInfo.environment["GG_ALARM_FACETIME_PREVIEW"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
