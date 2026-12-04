// Real Objective-C dispatch against in-process fakes only. No Focus.framework manager is initialized.
import AppKit
import ObjectiveC

@objc private final class TestFocusActivity: NSObject {
    @objc dynamic var activityIdentifier: String
    @objc dynamic var activityUniqueIdentifier: String
    init(_ identifier: String, unique: String = UUID().uuidString) {
        activityIdentifier = identifier
        activityUniqueIdentifier = unique
    }
}

@objc private final class TestFocusManager: NSObject {
    @objc class func sharedActivityManager() -> NSObject? { nil }
    @objc dynamic var activeActivity: NSObject?
    @objc dynamic var availableActivities: [NSObject] = []
    var lifetime: NSObject?
    var writes: [(NSObject?, Int8, NSObject?, String)] = []
    var replaceDuringDispatch: NSObject?
    var disabledReplacement = false
    @objc func lifetimeOfActivity(_ activity: NSObject) -> NSObject? { lifetime }
    @objc(setActivity:active:reason:)
    func setActivity(_ activity: NSObject?, active: Int8, reason: String) {
        if let replacement = replaceDuringDispatch {
            activeActivity = replacement
            disabledReplacement = active == 0 && (activity == nil || activity === replacement)
        }
        writes.append((activity, active, nil, reason))
    }
    @objc(setActivity:active:withLifetime:reason:)
    func setActivity(_ activity: NSObject?, active: Int8, withLifetime lifetime: NSObject?, reason: String) {
        writes.append((activity, active, lifetime, reason))
    }
}

@main enum FocusControlsTests {
    static var failures = 0
    static func check(_ value: Bool, _ name: String) {
        print("\(value ? "OK" : "FAIL") focus-controls.\(name)")
        if !value { failures += 1 }
    }
    static func main() {
        let work = FocusActivity(identifier: "test.work", name: "Work", symbol: "moon.fill", colorName: "systemIndigoColor")
        let realWork = TestFocusActivity(work.identifier), other = TestFocusActivity("test.sleep")
        let manager = TestFocusManager(), lifetime = NSObject()
        let classes: GGClassLookup = { name in
            name == "FCActivityManager" ? TestFocusManager.self : name == "_FCActivity" ? TestFocusActivity.self : nil
        }
        check(FocusControls.compatibilityFailure(classes: classes) == nil, "exactIntelABI")
        check(manager.writes.isEmpty && manager.activeActivity == nil, "compatibilityNeverCallsManager")
        check(FocusControls.compatibilityFailure(classes: { _ in nil }) != nil, "missingFeatureFailsClosed")
        let wrong: AnyClass = objc_allocateClassPair(TestFocusManager.self, "GGFocusWrongABI", 0)!
        let noop: @convention(block) (AnyObject) -> Void = { _ in }
        class_addMethod(wrong, NSSelectorFromString("activeActivity"), imp_implementationWithBlock(noop), "v16@0:8")
        objc_registerClassPair(wrong)
        check(FocusControls.compatibilityFailure(classes: { $0 == "FCActivityManager" ? wrong : classes($0) })?.contains("wrong encoding") == true,
              "wrongABIFailsClosed")
        var providerCalls = 0
        let disabled = FocusControls(classes: { _ in nil }, manager: { providerCalls += 1; return manager })
        disabled.observe(.focus(work))
        check(!disabled.toggle(activity: work, isOn: true, mode: .unlocked) && providerCalls == 0 && manager.writes.isEmpty,
              "missingABIStopsBeforeManagerAccess")
        let controls = FocusControls(classes: classes, manager: { manager })
        manager.activeActivity = realWork
        manager.availableActivities = [realWork, other]
        manager.lifetime = lifetime
        controls.observe(.focus(work))
        check(controls.toggle(activity: work, isOn: true, mode: .unlocked), "offDispatched")
        check(manager.writes.count == 1 && manager.writes[0].0 === realWork && manager.writes[0].1 == 0
              && manager.writes[0].3 == "ControlCenter", "targetedIntelOffUsesCapturedIdentityAndSignedChar")
        check(manager.activeActivity === realWork, "dispatchDoesNotFakeObservedSuccess")
        manager.activeActivity = other
        check(!controls.toggle(activity: work, isOn: true, mode: .unlocked) && manager.writes.count == 1,
              "staleBannerNeverDisablesDifferentFocus")
        manager.activeActivity = realWork
        manager.lifetime = NSObject()
        check(!controls.toggle(activity: work, isOn: true, mode: .unlocked), "changedLifetimeRejectsStaleOff")
        manager.lifetime = lifetime
        manager.activeActivity = nil
        controls.observe(.focus(nil))
        check(controls.toggle(activity: work, isOn: false, mode: .unlocked), "restoreDispatched")
        check(manager.writes.count == 2 && manager.writes[1].0 === realWork && manager.writes[1].1 == 1
              && manager.writes[1].2 === lifetime, "restoreRetainsExactActivityAndLifetime")
        manager.activeActivity = other
        check(!controls.toggle(activity: work, isOn: false, mode: .unlocked), "staleOffCannotReplaceNewFocus")
        manager.activeActivity = nil
        manager.availableActivities = [TestFocusActivity(work.identifier)]
        check(!controls.toggle(activity: work, isOn: false, mode: .unlocked), "replacementObjectWithSameIDCannotBeRestored")
        manager.availableActivities = [other]
        check(!controls.toggle(activity: work, isOn: false, mode: .unlocked), "deletedActivityCannotBeRestored")
        manager.availableActivities = [realWork]
        for mode in [LockScreenMode.headless, .screenOff, .blackshield] {
            check(!controls.toggle(activity: work, isOn: false, mode: mode), "hiddenLockModeRejectsAction.\(mode)")
        }
        check(controls.toggle(activity: work, isOn: false, mode: .lockedLogin), "visibleLockBannerAllowsNativeControl")
        let unseeded = FocusControls(classes: classes, manager: { manager })
        unseeded.observe(.focus(nil))
        check(!unseeded.toggle(activity: work, isOn: false, mode: .unlocked), "noCapturedActivityFailsClosed")
        manager.activeActivity = other
        controls.observe(.focus(work))
        manager.activeActivity = realWork
        check(!controls.toggle(activity: work, isOn: true, mode: .unlocked), "staleQueuedEventInvalidatesSnapshot")
        let noLifetime = FocusControls(classes: classes, manager: { manager })
        manager.activeActivity = realWork
        manager.lifetime = nil
        noLifetime.observe(.focus(work))
        manager.activeActivity = nil
        noLifetime.observe(.focus(nil))
        check(noLifetime.toggle(activity: work, isOn: false, mode: .unlocked)
              && manager.writes.last?.0 === realWork && manager.writes.last?.2 == nil,
              "nativeNoLifetimeRestoreUsesPlainSetter")
        let copyAware = FocusControls(classes: classes, manager: { manager })
        manager.activeActivity = realWork
        manager.lifetime = lifetime
        copyAware.observe(.focus(work))
        let copiedWork = TestFocusActivity(work.identifier, unique: realWork.activityUniqueIdentifier)
        manager.activeActivity = copiedWork
        check(copyAware.toggle(activity: work, isOn: true, mode: .unlocked), "getterCopiesPreserveUniqueActivityIdentity")
        manager.activeActivity = nil
        manager.availableActivities = [copiedWork]
        copyAware.observe(.focus(nil))
        check(copyAware.toggle(activity: work, isOn: false, mode: .unlocked), "availableActivityCopiesPermitRestoringCapturedIdentity")
        var pointer = FocusPointerState()
        let frame = CGRect(x: 9.5, y: 9, width: 32, height: 32)
        func gesture(_ phase: IslandPanel.DragPhase, _ point: CGPoint, expanded: Bool = true,
                     revision: UInt64 = 1) -> FocusPointerState.Outcome {
            pointer.handle(phase: phase, point: point, activity: work, isOn: true, expanded: expanded,
                           revision: revision, buttonFrame: frame)
        }
        manager.activeActivity = realWork
        manager.lifetime = lifetime
        controls.observe(.focus(work))
        manager.replaceDuringDispatch = other
        check(controls.toggle(activity: work, isOn: true, mode: .unlocked) && !manager.disabledReplacement,
              "switchInsideSetterNeverTargetsReplacementFocus")
        manager.replaceDuringDispatch = nil
        let writesBeforePress = manager.writes.count
        check(gesture(.began, CGPoint(x: 25, y: 25)) == .none && manager.writes.count == writesBeforePress,
              "mouseDownNeverDispatches")
        check(gesture(.ended, CGPoint(x: 25, y: 25)) == .toggle, "matchingReleaseToggles")
        _ = gesture(.began, CGPoint(x: 25, y: 25))
        check(gesture(.ended, CGPoint(x: 25, y: 25), revision: 2) == .none, "observerChangeCancelsPress")
        _ = gesture(.began, CGPoint(x: 25, y: 25))
        _ = gesture(.changed, CGPoint(x: 100, y: 25))
        check(gesture(.ended, CGPoint(x: 25, y: 25)) == .none, "leavingTargetCancelsEvenAfterReentry")
        _ = gesture(.began, CGPoint(x: 100, y: 25))
        check(gesture(.ended, CGPoint(x: 100, y: 25)) == .collapse, "backgroundReleaseCollapses")
        _ = gesture(.began, CGPoint(x: 25, y: 25), expanded: false)
        check(gesture(.ended, CGPoint(x: 25, y: 25), expanded: false) == .expand, "compactReleaseOnlyExpands")
        _ = gesture(.began, CGPoint(x: 25, y: 25))
        pointer.cancel()
        check(gesture(.ended, CGPoint(x: 25, y: 25)) == .none, "lockExpiryRemovalCancellation")
        print("RESULT failures=\(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
