// Window-free unit tests for Lock Screen (27.3 LockScreenStateObserver state machine, 26.6 CGSession parsing,
// CenterHUD lock-screen visibility/expansion policy, and security boundaries).
import Foundation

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
        check(!nilRes.isLocked && nilRes.onConsole, "nil session dict defaults to unlocked on console")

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
        let otherClient = PassiveElement.client("2/custom")

        // Banners: allowed on unlocked & lockedLogin, blocked on screenOff/blackshield
        check(LockScreenPolicy.allowsBannerDisplay(mode: .unlocked), "banner allowed unlocked")
        check(LockScreenPolicy.allowsBannerDisplay(mode: .lockedLogin), "banner allowed lockedLogin")
        check(!LockScreenPolicy.allowsBannerDisplay(mode: .blackshield), "banner blocked blackshield")
        check(!LockScreenPolicy.allowsBannerDisplay(mode: .screenOff), "banner blocked screenOff")

        // Display on lockedLogin
        check(LockScreenPolicy.allowsDisplay(.nowPlaying, bundleID: nil, isAirDropFinished: false, mode: .lockedLogin),
              "Now Playing visible on lock screen")
        check(LockScreenPolicy.allowsDisplay(timerEl, bundleID: TimerActivityClient.bundleID, isAirDropFinished: false, mode: .lockedLogin),
              "Timer visible on lock screen")
        check(!LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: .lockedLogin),
              "AirDrop finished (Open file) hidden on lock screen")
        check(LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: .unlocked),
              "AirDrop finished visible when unlocked")
        check(!LockScreenPolicy.allowsDisplay(otherClient, bundleID: "com.example.app", isAirDropFinished: false,
                                              mode: .lockedLogin, showLiveActivities: false),
              "generic client hidden when showLiveActivities=false on lock screen")

        // Expansion rules on lockedLogin (27.3 allowsUserExpansionOnLockScreen)
        check(LockScreenPolicy.allowsUserExpansion(.nowPlaying, bundleID: nil, mode: .lockedLogin),
              "Now Playing can expand on lock screen")
        check(LockScreenPolicy.allowsUserExpansion(timerEl, bundleID: TimerActivityClient.bundleID, mode: .lockedLogin),
              "Timer can expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.airDrop, bundleID: nil, mode: .lockedLogin),
              "AirDrop cannot expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.media(.screenRecording), bundleID: nil, mode: .lockedLogin),
              "Screen Recording cannot expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.media(.voiceMemos), bundleID: nil, mode: .lockedLogin),
              "Voice Memos cannot expand on lock screen")
        check(!LockScreenPolicy.allowsUserExpansion(.media(.av(.camera)), bundleID: nil, mode: .lockedLogin),
              "AV module cannot expand on lock screen (27.3 0x1000b9e5c)")
        check(!LockScreenPolicy.allowsUserExpansion(otherClient, bundleID: "com.example.app", mode: .lockedLogin),
              "generic third-party client cannot expand on lock screen")

        // Collapse on lock transition
        check(LockScreenPolicy.shouldCollapseOnLock(expanded: .airDrop, bundleID: nil, mode: .lockedLogin),
              "AirDrop expanded collapses on lock")
        check(LockScreenPolicy.shouldCollapseOnLock(expanded: .media(.screenRecording), bundleID: nil, mode: .lockedLogin),
              "Screen Recording expanded collapses on lock")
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
        check(!LockScreenPolicy.allowsAction(.stopRecording, mode: .lockedLogin), "stopRecording blocked locked")
        check(!LockScreenPolicy.allowsAction(.stopVoiceMemos, mode: .lockedLogin), "stopVoiceMemos blocked locked")
        check(LockScreenPolicy.allowsAction(.mediaTransport, mode: .lockedLogin), "mediaTransport allowed locked")
        check(LockScreenPolicy.allowsAction(.timerControl, mode: .lockedLogin), "timerControl allowed locked")
        check(LockScreenPolicy.allowsAction(.volumeBrightness, mode: .lockedLogin), "volumeBrightness allowed locked")
        check(LockScreenPolicy.allowsAction(.lowPowerMode, mode: .lockedLogin), "lowPowerMode allowed locked")
    }

    // 5. SkyLight absolute space level constant
    static func testSpaceLevelConstant() {
        check(LockScreenSpace.lockScreenSpaceLevel == 400, "kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock = 400 [V]")
    }
}
