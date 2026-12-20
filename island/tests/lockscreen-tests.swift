// Window-free unit tests for Lock Screen (27.3 LockScreenStateObserver state machine, 26.6 CGSession parsing,
// CenterHUD lock-screen visibility/expansion policy, and security boundaries).
import Foundation
import AppKit

private final class SessionClock {
    var locked = true
    var reads = 0
    var now: TimeInterval = 0
    var jobs: [(TimeInterval, DispatchWorkItem)] = []
    func session() -> (isLocked: Bool, onConsole: Bool) {
        reads += 1
        return (locked, true)
    }
    func schedule(_ delay: TimeInterval, _ work: DispatchWorkItem) { jobs.append((now + delay, work)) }
    func advance(to time: TimeInterval) {
        while let next = jobs.indices.min(by: { jobs[$0].0 < jobs[$1].0 }), jobs[next].0 <= time {
            let (deadline, work) = jobs.remove(at: next)
            now = deadline
            work.perform()
        }
        now = time
    }
}

@main
struct LockScreenTests {
    static var passed = 0
    static var failed = 0

    static func check(_ ok: Bool, _ msg: String, file: StaticString = #file, line: UInt = #line) {
        if ok { passed += 1 } else { failed += 1; fputs("FAIL \(file):\(line): \(msg)\n", stderr) }
    }

    static func main() {
        testStateMachine()
        testSessionParsing()
        testVisibilityAndExpansionPolicy()
        testActionSecurityGate()
        testSpaceLevelConstant()
        testDelayedUnlock()
        testSpoofedUnlockAndNewLock()
        testSpaceTracking()
        testCenterHUDHosting()
        testClearWindowManagerTransform()

        print("lockscreen-tests: \(passed) OK, \(failed) FAIL")
        if failed > 0 { exit(1) }
    }

    // 1. Exact 27.3 LockScreenStateObserver decision tree (sub_1004f3c70, sub_1004f3b64)
    static func testStateMachine() {
        let headless = LockScreenMode.resolve(LockScreenInputs(isConsoleConnected: false, isDisplayAwake: true,
                                                               isShieldWindowShown: true, isShowingLockUI: true))
        check(headless == .headless, "no console -> .headless")
        check(headless.shouldHideIsland, "headless hides island")
        check(!headless.shouldDelegateToLockSpace, "headless does not delegate to lock space")

        let screenOff = LockScreenMode.resolve(LockScreenInputs(isConsoleConnected: true, isDisplayAwake: false,
                                                                isShieldWindowShown: true, isShowingLockUI: true))
        check(screenOff == .screenOff, "display asleep -> .screenOff")
        check(screenOff.isScreenDark && screenOff.shouldHideIsland, "screenOff is dark and hides island")
        check(!screenOff.shouldDelegateToLockSpace, "screenOff does not delegate")

        let unlocked = LockScreenMode.resolve(LockScreenInputs(isConsoleConnected: true, isDisplayAwake: true,
                                                               isShieldWindowShown: false, isShowingLockUI: false))
        check(unlocked == .unlocked, "no shield -> .unlocked")
        check(!unlocked.isLocked && !unlocked.isScreenDark && !unlocked.shouldHideIsland && !unlocked.shouldDelegateToLockSpace,
              "unlocked state flags")

        let blackshield = LockScreenMode.resolve(LockScreenInputs(isConsoleConnected: true, isDisplayAwake: true,
                                                                  isShieldWindowShown: true, isShowingLockUI: false))
        check(blackshield == .blackshield, "shield without lockUI -> .blackshield")
        check(blackshield.isLocked && blackshield.isScreenDark && blackshield.shouldHideIsland,
              "blackshield is locked, dark, and hides island (27.3 sub_1004f3b64)")
        check(!blackshield.shouldDelegateToLockSpace, "blackshield does not delegate")

        let lockedLogin = LockScreenMode.resolve(LockScreenInputs(isConsoleConnected: true, isDisplayAwake: true,
                                                                  isShieldWindowShown: true, isShowingLockUI: true))
        check(lockedLogin == .lockedLogin, "shield + lockUI -> .lockedLogin")
        check(lockedLogin.isLocked && !lockedLogin.isScreenDark && !lockedLogin.shouldHideIsland && lockedLogin.shouldDelegateToLockSpace,
              "lockedLogin shows island in lock space")
    }

    // 2. Authoritative CGSessionCopyCurrentDictionary parsing
    static func testSessionParsing() {
        let nilRes = LockScreenSessionParser.parse(nil)
        check(nilRes.isLocked && nilRes.onConsole, "unavailable CGSession cannot confirm an unlock")

        let lockedDict: [String: Any] = ["CGSSessionScreenIsLocked": NSNumber(value: true), "kCGSSessionOnConsoleKey": NSNumber(value: true)]
        let lockedRes = LockScreenSessionParser.parse(lockedDict)
        check(lockedRes.isLocked && lockedRes.onConsole, "parses NSNumber true locked + onConsole")

        let offConsole: [String: Any] = ["CGSSessionScreenIsLocked": false, "kCGSSessionOnConsoleKey": false]
        let offRes = LockScreenSessionParser.parse(offConsole)
        check(!offRes.isLocked && !offRes.onConsole, "parses off-console session")
    }

    // 3. 27.3 CenterHUD lock-screen visibility & expansion rules (sub_1001f3270, 0x1000b21e8, 0x1000ad3f0, 0x1000b9e5c)
    static func testVisibilityAndExpansionPolicy() {
        let timerEl = PassiveElement.client("1/clock-timer")
        let alarmEl = PassiveElement.client("1/clock-alarm.morning")
        let stopwatchEl = PassiveElement.client("1/clock-stopwatch")
        let otherClient = PassiveElement.client("2/custom")

        // Banners: allowed on unlocked & lockedLogin, blocked on screenOff/blackshield
        check(LockScreenPolicy.allowsBannerDisplay(mode: .unlocked), "banner allowed unlocked")
        check(LockScreenPolicy.allowsBannerDisplay(mode: .lockedLogin), "banner allowed lockedLogin")
        check(!LockScreenPolicy.allowsBannerDisplay(mode: .blackshield), "banner blocked blackshield")
        check(!LockScreenPolicy.allowsBannerDisplay(mode: .screenOff), "banner blocked screenOff")

        check(!LockScreenPolicy.allowsDisplay(otherClient, bundleID: TimerActivityClient.bundleID, isAirDropFinished: false,
                                               mode: .lockedLogin, activityKind: "unknown"), "unknown Clock activity does not inherit Timer visibility")
        check(!LockScreenPolicy.allowsUserExpansion(otherClient, bundleID: TimerActivityClient.bundleID, mode: .lockedLogin,
                                                     activityKind: "unknown"), "unknown Clock activity cannot expand by default")

        // Display on lockedLogin
        check(LockScreenPolicy.allowsDisplay(.nowPlaying, bundleID: nil, isAirDropFinished: false, mode: .lockedLogin),
              "Now Playing visible on lock screen")
        check(LockScreenPolicy.allowsDisplay(timerEl, bundleID: TimerActivityClient.bundleID, isAirDropFinished: false, mode: .lockedLogin),
              "Timer visible on lock screen")
        // 27.3 Alarm Lock Screen policy (sub_10000aebc + 0x10000bd28)
        check(LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                             mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false,
                                             showsOnLockScreen: true, isAlerting: true),
              "firing Alarm breaks through on lock screen even when showLiveActivities=false")
        check(LockScreenPolicy.allowsUserExpansion(alarmEl, bundleID: AlarmActivityClient.bundleID, mode: .lockedLogin,
                                                   activityKind: "alarm", showLiveActivities: false,
                                                   showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: true),
              "firing Alarm can auto-expand and stay expanded on lock screen even when showLiveActivities=false")
        check(!LockScreenPolicy.shouldCollapseOnLock(expanded: alarmEl, bundleID: AlarmActivityClient.bundleID, mode: .lockedLogin,
                                                     activityKind: "alarm", showLiveActivities: false,
                                                     showsOnLockScreen: true, allowsLockScreenExpansion: true, isAlerting: true),
              "firing Alarm does not collapse on lock screen")
        check(!LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                              mode: .blackshield, activityKind: "alarm", showLiveActivities: true,
                                              showsOnLockScreen: true, isAlerting: true),
              "firing Alarm stays hidden on blackshield")
        check(LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                             mode: .lockedLogin, activityKind: "alarm", showLiveActivities: true,
                                             showsOnLockScreen: true, isAlerting: false),
              "snoozed Alarm visible on lock screen when showLiveActivities=true")
        check(!LockScreenPolicy.allowsDisplay(alarmEl, bundleID: AlarmActivityClient.bundleID, isAirDropFinished: false,
                                              mode: .lockedLogin, activityKind: "alarm", showLiveActivities: false,
                                              showsOnLockScreen: true, isAlerting: false),
              "snoozed Alarm hidden on lock screen when showLiveActivities=false")
        check(!LockScreenPolicy.allowsDisplay(stopwatchEl, bundleID: StopwatchActivityClient.bundleID, isAirDropFinished: false,
                                              mode: .lockedLogin, activityKind: "stopwatch", showLiveActivities: true,
                                              showsOnLockScreen: false),
              "Stopwatch still hidden on lock screen")
        check(!LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: .lockedLogin),
              "AirDrop finished (Open file) hidden on lock screen")
        check(LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: .unlocked),
              "AirDrop finished visible when unlocked")
        check(!LockScreenPolicy.allowsDisplay(otherClient, bundleID: "com.example.app", isAirDropFinished: false,
                                              mode: .lockedLogin, showLiveActivities: false),
              "generic client hidden when showLiveActivities=false on lock screen")

        check(LockScreenPolicy.allowsUserExpansion(.media(.av(.camera)), bundleID: nil, mode: .unlocked),
              "camera attribution can expand while unlocked")
        check(LockScreenPolicy.allowsUserExpansion(.media(.av(.mic)), bundleID: nil, mode: .unlocked),
              "microphone attribution can expand while unlocked")
        // Expansion rules on lockedLogin (27.3 allowsUserExpansionOnLockScreen)
        check(LockScreenPolicy.allowsUserExpansion(.nowPlaying, bundleID: nil, mode: .lockedLogin),
              "Now Playing can expand on lock screen")
        check(LockScreenPolicy.allowsUserExpansion(timerEl, bundleID: TimerActivityClient.bundleID, mode: .lockedLogin),
              "Timer can expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.airDrop, bundleID: nil, mode: .lockedLogin),
              "AirDrop cannot expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.media(.screenRecording), bundleID: nil, mode: .lockedLogin),
              "Screen Recording cannot expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.client("test/recorder"), bundleID: "test.recorder", mode: .lockedLogin),
              "Recording client cannot expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.media(.av(.camera)), bundleID: nil, mode: .lockedLogin),
              "AV module cannot expand on lock screen (27.3 0x1000b9e5c)")
        check(!LockScreenPolicy.allowsUserExpansion(.media(.av(.mic)), bundleID: nil, mode: .lockedLogin),
              "microphone attribution cannot expand while locked")
        check(!LockScreenPolicy.allowsUserExpansion(otherClient, bundleID: "com.example.app", mode: .lockedLogin),
              "generic third-party client cannot expand on lock screen")

        // Collapse on lock transition
        check(LockScreenPolicy.shouldCollapseOnLock(expanded: .airDrop, bundleID: nil, mode: .lockedLogin),
              "AirDrop expanded collapses on lock")
        check(LockScreenPolicy.shouldCollapseOnLock(expanded: .media(.screenRecording), bundleID: nil, mode: .lockedLogin),
              "Screen Recording expanded collapses on lock")
        check(LockScreenPolicy.shouldCollapseOnLock(expanded: .media(.av(.camera)), bundleID: nil, mode: .lockedLogin)
                && LockScreenPolicy.shouldCollapseOnLock(expanded: .media(.av(.mic)), bundleID: nil, mode: .lockedLogin),
              "camera and microphone names collapse on lock")
        check(!LockScreenPolicy.shouldCollapseOnLock(expanded: timerEl, bundleID: TimerActivityClient.bundleID, mode: .lockedLogin),
              "Timer expanded stays open on lock")
        check(!LockScreenPolicy.shouldCollapseOnLock(expanded: .nowPlaying, bundleID: nil, mode: .lockedLogin),
              "Now Playing expanded stays open on lock")
    }

    // 4. Security gate: no app launch / file open / recording stop while locked
    static func testActionSecurityGate() {
        check(LockScreenPolicy.allowsAction(.openFile, mode: .unlocked), "openFile allowed unlocked")
        check(!LockScreenPolicy.allowsAction(.openFile, mode: .lockedLogin), "openFile blocked locked")
        check(!LockScreenPolicy.allowsAction(.openApp, mode: .lockedLogin), "openApp blocked locked")
        check(!LockScreenPolicy.allowsAction(.stopScreenRecording, mode: .lockedLogin), "stopScreenRecording blocked locked")
        check(!LockScreenPolicy.allowsUserExpansion(.client("test/recorder"), bundleID: "test.recorder", mode: .lockedLogin),
              "Client recording controls blocked locked")
        check(LockScreenPolicy.allowsAction(.mediaTransport, mode: .lockedLogin), "mediaTransport allowed locked")
        check(LockScreenPolicy.allowsAction(.timerControl, mode: .lockedLogin), "timerControl allowed locked")
        check(LockScreenPolicy.allowsAction(.alarmControl, mode: .lockedLogin), "alarmControl allowed locked")
        check(LockScreenPolicy.allowsAction(.alarmControl, mode: .unlocked), "alarmControl allowed unlocked")
        check(LockScreenPolicy.allowsAction(.volumeBrightness, mode: .lockedLogin), "volumeBrightness allowed locked")
        check(LockScreenPolicy.allowsAction(.lowPowerMode, mode: .lockedLogin), "lowPowerMode allowed locked")
    }

    // 5. SkyLight absolute space level constant
    static func testDelayedUnlock() {
        let clock = SessionClock()
        let observer = LockScreenObserver(sessionProvider: clock.session, schedule: clock.schedule, observeSystem: false)
        observer.handleLockUIHidden()
        observer.handleLockSignal(locked: false)
        check(observer.mode.isLocked, "26.6 early unlock signals cannot override CGSession")
        clock.advance(to: 0.3)
        clock.locked = false
        clock.advance(to: 0.4)
        check(observer.mode == .unlocked, "26.6 delayed CGSession unlock reconciles without another notification")
        let reads = clock.reads
        clock.advance(to: 10)
        check(clock.reads == reads, "successful unlock cancels remaining reconciliation")
        observer.handleLockSignal(locked: true)
        observer.reconcileIfNeeded()
        check(observer.mode == .unlocked, "new activity can immediately recover stale lock state")
        observer.setDebugOverride(.lockedLogin)
        observer.reconcileIfNeeded()
        check(observer.mode == .lockedLogin, "activity recovery preserves debug override")
        observer.setDebugOverride(nil)
    }

    static func testSpoofedUnlockAndNewLock() {
        let clock = SessionClock()
        let observer = LockScreenObserver(sessionProvider: clock.session, schedule: clock.schedule, observeSystem: false)
        observer.handleLockSignal(locked: false)
        clock.advance(to: 10)
        check(observer.mode.isLocked, "spoofed unlock stays locked when CGSession remains locked")
        check(clock.reads == 6, "unlock reconciliation performs exactly four bounded rechecks")
        observer.handleLockUIHidden()
        observer.handleLockSignal(locked: true)
        clock.locked = false
        let reads = clock.reads
        clock.advance(to: 20)
        check(observer.mode == .lockedLogin && clock.reads == reads, "new lock signal cancels pending unlock checks")
    }

    static func testSpaceTracking() {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                            styleMask: .borderless, backing: .buffered, defer: false)
        let space = LockScreenSpace()
        check(space.delegate(windowNumber: panel.windowNumber), "SkyLight void add-window call succeeds")
        check(space.delegatedWindowCount == 1, "delegated window is tracked regardless of return register")
        check(space.delegate(windowNumber: panel.windowNumber) && space.delegatedWindowCount == 1,
              "repeated delegation is idempotent")
        space.undelegate(windowNumber: panel.windowNumber)
        check(space.delegatedWindowCount == 0, "unlock removes tracked window from lock space")
        panel.close()
    }

    static func testSpaceLevelConstant() {
        check(LockScreenSpace.lockScreenSpaceLevel == 400, "kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock = 400 [V]")
    }

    static func testCenterHUDHosting() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                            styleMask: .borderless, backing: .buffered, defer: false)
        let space = LockScreenSpace(target: .centerHUD)
        check(LockScreenSpace.compatibilityFailure(target: .centerHUD) == nil, "desktop HUD hosting contract available")
        let delegated = space.delegate(windowNumber: panel.windowNumber)
        let injectedFailure = ProcessInfo.processInfo.environment["GG_TEST_HOSTING_FAULT"] != nil
        check(delegated != injectedFailure, "default-level unmanaged HUD succeeds unless server contract is rejected")
        if !delegated {
            check(space.runtimeFailure != nil && space.spaceID == 0 && space.delegatedWindowCount == 0,
                  "server-rejected HUD level leaves no delegated windows or Space")
            check(!space.delegate(windowNumber: panel.windowNumber) && space.spaceID == 0,
                  "unsupported HUD target stays disabled without repeated allocation")
            check(LockScreenSpace.compatibilityFailure() == nil, "HUD level rejection preserves independent lock hosting")
            panel.close()
            return
        }
        let first = space.spaceID
        space.undelegate(windowNumber: panel.windowNumber)
        check(space.delegate(windowNumber: panel.windowNumber) && space.spaceID == first && first != 0,
              "HUD target survives detach and reattach across lock routing")
        check(space.delegate(windowNumber: panel.windowNumber) && space.delegatedWindowCount == 1,
              "persistent HUD delegation stays idempotent")
        // 25G72 SkyLight 0x7ff8094f34d4 / 0x7ff8094f6478: inspect the real server association and level.
        typealias MainConnection = @convention(c) () -> Int32
        typealias CopySpaces = @convention(c) (Int32, UInt32, CFArray) -> Unmanaged<CFArray>?
        typealias GetLevel = @convention(c) (Int32, UInt64) -> Int32
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)!
        let connection = unsafeBitCast(dlsym(handle, "SLSMainConnectionID")!, to: MainConnection.self)()
        let copySpaces = unsafeBitCast(dlsym(handle, "SLSCopySpacesForWindows")!, to: CopySpaces.self)
        let getLevel = unsafeBitCast(dlsym(handle, "SLSSpaceGetAbsoluteLevel")!, to: GetLevel.self)
        let is26 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26
        let expected = is26 ? dlsym(handle, "kSLSSpaceAbsoluteLevelDefault")!.load(as: Int32.self)
            : dlsym(handle, "kSLSSpaceAbsoluteLevelPrivacyIndicator")!.load(as: Int32.self) - 1
        let windows = [NSNumber(value: panel.windowNumber)] as CFArray
        panel.collectionBehavior.remove(.canJoinAllSpaces)
        let associated = copySpaces(connection, 15, windows)?.takeRetainedValue() as? [NSNumber]
        check(associated == [NSNumber(value: space.spaceID)],
              "WindowServer associates panel with persistent HUD Space after collection behavior update")
        check(getLevel(connection, space.spaceID) == expected, "WindowServer stores native default level on macOS 26")
        let lockSpace = LockScreenSpace()
        check(lockSpace.delegate(windowNumber: panel.windowNumber), "atomic handoff from centerHUD to lockSpace succeeds")
        space.forget(windowNumber: panel.windowNumber)
        let onLock = copySpaces(connection, 15, windows)?.takeRetainedValue() as? [NSNumber]
        check(onLock == [NSNumber(value: lockSpace.spaceID)] && space.delegatedWindowCount == 0,
              "mask 15 handoff moves window atomically to lockSpace without leaving centerHUD attached")
        check(space.delegate(windowNumber: panel.windowNumber), "atomic handoff back to centerHUD succeeds")
        lockSpace.forget(windowNumber: panel.windowNumber)
        let backOnHUD = copySpaces(connection, 15, windows)?.takeRetainedValue() as? [NSNumber]
        check(backOnHUD == [NSNumber(value: space.spaceID)] && lockSpace.delegatedWindowCount == 0,
              "mask 15 handoff returns window atomically to centerHUD")
        space.undelegate(windowNumber: panel.windowNumber)
        let detached = copySpaces(connection, 15, windows)?.takeRetainedValue() as? [NSNumber]
        check(detached?.contains(NSNumber(value: first)) == false, "undelegation removes actual server association")
        panel.close()
        check(LockScreenSpace.compatibilityFailure(target: .centerHUD, symbols: { _, _ in nil }) != nil,
              "missing HUD symbols fail without invoking server")
    }

    static func testClearWindowManagerTransform() {
        typealias MainConnFn = @convention(c) () -> Int32
        typealias GetTransformFn = @convention(c) (Int32, UInt32, Int32, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<CGAffineTransform>) -> Int32
        typealias SetTransformFn = @convention(c) (Int32, UInt32, Int32, Int32, CGAffineTransform) -> Int32
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let mainPtr = dlsym(handle, "SLSMainConnectionID"),
              let getPtr = dlsym(handle, "SLSGetWindowTransformAtPlacement"),
              let setPtr = dlsym(handle, "SLSSetWindowTransformAtPlacement") else {
            check(false, "SkyLight transform symbols available for regression test")
            return
        }
        let mainConn = unsafeBitCast(mainPtr, to: MainConnFn.self)
        let getXf = unsafeBitCast(getPtr, to: GetTransformFn.self)
        let setXf = unsafeBitCast(setPtr, to: SetTransformFn.self)
        let cid = mainConn()
        let panel = NSPanel(contentRect: NSRect(x: -2000, y: -2000, width: 100, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let wid = UInt32(panel.windowNumber)
        let placement: Int32 = 0x30000000
        let stale = CGAffineTransform(a: 1.1111112, b: 0, c: 0, d: 1.1111112, tx: -806.6667, ty: -60.0)
        check(setXf(cid, wid, placement, 0, stale) == 0, "inject stale 0.9x WindowManager transform")
        var flags: Int32 = 0
        var before = CGAffineTransform.identity
        check(getXf(cid, wid, placement, &flags, &before) == 0 && abs(before.a - 1.0) > 0.05,
              "read back injected stale transform before cleanup")
        check(LockScreenSpace.clearWindowManagerTransform(windowNumber: panel.windowNumber),
              "clearWindowManagerTransform resets stale WindowManager transform")
        var after = CGAffineTransform.identity
        flags = -1
        check(getXf(cid, wid, placement, &flags, &after) == 0 && flags == 0 && after == .identity,
              "WindowManager placement is identity with zero flags after cleanup")
        check(!LockScreenSpace.clearWindowManagerTransform(windowNumber: panel.windowNumber),
              "clearWindowManagerTransform is a no-op when already identity")
        panel.close()
    }
}
