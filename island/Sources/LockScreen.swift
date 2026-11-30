// Lock Screen support for the Dynamic Island (27.3 LockScreenStateObserver + CenterHUDUserInteractionStateComponent
// -> 26.6 SkyLight unmanaged space at kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock = 400).
// Pure state machine and security policy are window-free and unit-tested in lockscreen-tests.swift.
import AppKit
import CoreGraphics
import Foundation
import notify
import os

private let lockLog = Logger(subsystem: "com.goldengate.island", category: "lockscreen")

/// Exact 27.3 MenuBarCore.LockScreenStateObserver.Mode (sub_1004f3c70) [V].
enum LockScreenMode: Equatable {
    case headless
    case unlocked
    case screenOff
    case blackshield
    case lockedLogin

    static func resolve(_ i: LockScreenInputs) -> LockScreenMode {
        if !i.isConsoleConnected { return .headless }
        if !i.isDisplayAwake { return .screenOff }
        if !i.isShieldWindowShown { return .unlocked }
        return i.isShowingLockUI ? .lockedLogin : .blackshield
    }

    var isLocked: Bool { self == .lockedLogin || self == .blackshield || self == .screenOff }
    /// Exact 27.3 sub_1004f3b64 (`(mode & 0xfe) == 2`): screenOff or blackshield [V].
    var isScreenDark: Bool { self == .screenOff || self == .blackshield }
    var shouldDelegateToLockSpace: Bool { self == .lockedLogin }
    var shouldHideIsland: Bool { isScreenDark || self == .headless }
}

struct LockScreenInputs: Equatable {
    var isConsoleConnected: Bool = true
    var isDisplayAwake: Bool = true
    var isShieldWindowShown: Bool = false
    var isShowingLockUI: Bool = false
}

/// Authoritative CoreGraphics session dictionary parser (cannot be spoofed by untrusted same-user notifications).
enum LockScreenSessionParser {
    static func parse(_ dict: [String: Any]?) -> (isLocked: Bool, onConsole: Bool) {
        guard let dict else { return (false, true) }
        func bool(_ key: String, default fallback: Bool) -> Bool {
            if let b = dict[key] as? Bool { return b }
            if let n = dict[key] as? NSNumber { return n.boolValue }
            return fallback
        }
        return (bool("CGSSessionScreenIsLocked", default: false),
                bool(kCGSessionOnConsoleKey as String, default: true))
    }

    static func current() -> (isLocked: Bool, onConsole: Bool) {
        let dict = CGSessionCopyCurrentDictionary() as? [String: Any]
        return parse(dict)
    }
}

enum LockScreenAction: Equatable {
    case openFile
    case openApp
    case stopRecording
    case stopVoiceMemos
    case mediaTransport
    case timerControl
    case volumeBrightness
    case lowPowerMode
}

/// 27.3 CenterHUD lock-screen visibility, expansion (sub_1001f3270, 0x1000b21e8, 0x1000ad3f0, 0x1000b9e5c) [V]
/// and security boundary rules (never launch apps, open files, or reveal private actions while locked).
enum LockScreenPolicy {
    static func allowsBannerDisplay(mode: LockScreenMode) -> Bool {
        !mode.shouldHideIsland
    }

    static func allowsDisplay(_ element: PassiveElement, bundleID: String?, isAirDropFinished: Bool,
                              mode: LockScreenMode, showLiveActivities: Bool = true) -> Bool {
        if mode.shouldHideIsland { return false }
        if !mode.isLocked { return true }
        switch element {
        case .airDrop:
            return !isAirDropFinished   // never show "Open file" prompt on lock screen
        case .nowPlaying, .media:
            return true
        case .client:
            if bundleID == TimerActivityClient.bundleID { return true }
            return showLiveActivities
        }
    }

    static func allowsUserExpansion(_ element: PassiveElement, bundleID: String?, mode: LockScreenMode) -> Bool {
        if mode.shouldHideIsland { return false }
        if case .media(.av) = element { return false }   // 27.3 0x1000b9e5c: AV module never expands
        if !mode.isLocked { return true }
        switch element {
        case .nowPlaying:
            return true
        case .client:
            return bundleID == TimerActivityClient.bundleID
        case .airDrop, .media:
            return false
        }
    }

    static func shouldCollapseOnLock(expanded: PassiveElement?, bundleID: String?, mode: LockScreenMode) -> Bool {
        guard mode.isLocked, let expanded else { return false }
        return !allowsUserExpansion(expanded, bundleID: bundleID, mode: mode)
    }

    static func allowsAction(_ action: LockScreenAction, mode: LockScreenMode) -> Bool {
        guard mode.isLocked else { return true }
        switch action {
        case .openFile, .openApp, .stopRecording, .stopVoiceMemos:
            return false
        case .mediaTransport, .timerControl, .volumeBrightness, .lowPowerMode:
            return true
        }
    }
}

// MARK: - 26.6 SkyLight Lock-Screen Space Delegation

/// Places ONLY the island's own NSPanel into an unmanaged SkyLight space at level 400
/// (`kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock`) while locked, and removes it on unlock so the panel
/// stays at normal `.statusBar` level (below menus) during normal desktop use.
final class LockScreenSpace {
    /// kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock (verified 400 in 26.6 & 27.3 SkyLight) [V].
    static let lockScreenSpaceLevel: Int32 = 400

    private typealias MainConnFn = @convention(c) () -> Int32
    private typealias SpaceCreateFn = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SpaceDestroyFn = @convention(c) (Int32, UInt64) -> Int32
    private typealias SpaceSetLevelFn = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpacesFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindowsFn = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private typealias RemoveWindowsFn = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private struct API {
        let mainConn: MainConnFn
        let create: SpaceCreateFn
        let destroy: SpaceDestroyFn
        let setLevel: SpaceSetLevelFn
        let show: ShowSpacesFn
        let addWindows: AddWindowsFn
        let removeWindows: RemoveWindowsFn
    }

    private let api: API?
    private var spaceID: UInt64 = 0
    private var delegatedWindow: Int?

    init() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else {
            api = nil
            return
        }
        func sym<T>(_ name: String, _: T.Type) -> T? {
            dlsym(h, name).map { unsafeBitCast($0, to: T.self) }
        }
        if let mainConn = sym("SLSMainConnectionID", MainConnFn.self),
           let create = sym("SLSSpaceCreate", SpaceCreateFn.self),
           let destroy = sym("SLSSpaceDestroy", SpaceDestroyFn.self),
           let setLevel = sym("SLSSpaceSetAbsoluteLevel", SpaceSetLevelFn.self),
           let show = sym("SLSShowSpaces", ShowSpacesFn.self),
           let addWindows = sym("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindowsFn.self),
           let removeWindows = sym("SLSRemoveWindowsFromSpaces", RemoveWindowsFn.self) {
            api = API(mainConn: mainConn, create: create, destroy: destroy, setLevel: setLevel,
                      show: show, addWindows: addWindows, removeWindows: removeWindows)
        } else {
            api = nil
            lockLog.error("SkyLight lock-screen space symbols unavailable")
        }
    }

    deinit {
        if let w = delegatedWindow { undelegate(windowNumber: w) }
        if let api, spaceID != 0 {
            _ = api.destroy(api.mainConn(), spaceID)
            spaceID = 0
        }
    }

    @discardableResult
    func delegate(windowNumber: Int) -> Bool {
        guard let api, windowNumber > 0 else { return false }
        if delegatedWindow == windowNumber { return true }
        let cid = api.mainConn()
        if spaceID == 0 {
            spaceID = api.create(cid, 1, 0)
            guard spaceID != 0 else { return false }
            _ = api.setLevel(cid, spaceID, Self.lockScreenSpaceLevel)
            _ = api.show(cid, [NSNumber(value: spaceID)] as CFArray)
        }
        let err = api.addWindows(cid, spaceID, [NSNumber(value: windowNumber)] as CFArray, 7)
        if err == 0 {
            delegatedWindow = windowNumber
            lockLog.info("delegated island window \(windowNumber) to lock space \(self.spaceID) at level \(Self.lockScreenSpaceLevel)")
            return true
        }
        lockLog.error("SLSSpaceAddWindowsAndRemoveFromSpaces failed: \(err)")
        return false
    }

    func undelegate(windowNumber: Int) {
        guard let api, spaceID != 0, delegatedWindow == windowNumber else { return }
        let cid = api.mainConn()
        _ = api.removeWindows(cid, [NSNumber(value: windowNumber)] as CFArray, [NSNumber(value: spaceID)] as CFArray)
        delegatedWindow = nil
        lockLog.info("undelegated island window \(windowNumber) from lock space")
    }
}

// MARK: - 26.6 Live Lock Screen Observer

/// Observes macOS 26.6 lock/unlock/sleep/console transitions and reconciles against CGSessionCopyCurrentDictionary.
final class LockScreenObserver {
    private var inputs: LockScreenInputs
    private var debugOverride: LockScreenMode?
    private var distObservers: [NSObjectProtocol] = []
    private var wsObservers: [NSObjectProtocol] = []
    private var darwinTokens: [Int32] = []
    private(set) var mode: LockScreenMode
    var onChange: ((LockScreenMode, Bool) -> Void)?   // (newMode, isDebugOverride)

    init() {
        let s = LockScreenSessionParser.current()
        let initial = LockScreenInputs(isConsoleConnected: s.onConsole, isDisplayAwake: true,
                                       isShieldWindowShown: s.isLocked, isShowingLockUI: s.isLocked)
        inputs = initial
        mode = LockScreenMode.resolve(initial)

        let dnc = DistributedNotificationCenter.default()
        distObservers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.handleLockSignal(locked: true)
        })
        distObservers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.handleLockSignal(locked: false)
        })

        let ws = NSWorkspace.shared.notificationCenter
        wsObservers.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.update { $0.isDisplayAwake = false }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileSession { $0.isDisplayAwake = true }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.update { $0.isDisplayAwake = false }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileSession { $0.isDisplayAwake = true }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileSession { $0.isConsoleConnected = false }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileSession { $0.isConsoleConnected = true }
        })

        registerDarwin("com.apple.sessionagent.screenLockUIIsShown") { [weak self] in
            self?.reconcileSession { $0.isShowingLockUI = true }
        }
        registerDarwin("com.apple.sessionagent.screenLockUIIsHidden") { [weak self] in
            self?.reconcileSession { $0.isShowingLockUI = false }
        }
        registerDarwin("com.apple.sessionagent.screenIsLocked") { [weak self] in
            self?.reconcileSession { _ in }
        }
    }

    deinit {
        let dnc = DistributedNotificationCenter.default()
        for o in distObservers { dnc.removeObserver(o) }
        let ws = NSWorkspace.shared.notificationCenter
        for o in wsObservers { ws.removeObserver(o) }
        for t in darwinTokens { notify_cancel(t) }
    }

    func setDebugOverride(_ overrideMode: LockScreenMode?) {
        debugOverride = overrideMode
        emit()
    }

    private func registerDarwin(_ name: String, handler: @escaping () -> Void) {
        var tok: Int32 = 0
        if notify_register_dispatch(name, &tok, .main, { _ in handler() }) == NOTIFY_STATUS_OK {
            darwinTokens.append(tok)
        }
    }

    private func handleLockSignal(locked: Bool) {
        let s = LockScreenSessionParser.current()
        update { i in
            i.isConsoleConnected = s.onConsole
            // Verify against CGSession so a spoofed unlock notification cannot unlock while CGSession is still locked.
            let effectiveLocked = locked || s.isLocked
            i.isShieldWindowShown = effectiveLocked
            i.isShowingLockUI = effectiveLocked
        }
    }

    private func reconcileSession(_ mutate: (inout LockScreenInputs) -> Void) {
        let s = LockScreenSessionParser.current()
        update { i in
            i.isConsoleConnected = s.onConsole
            i.isShieldWindowShown = s.isLocked
            if !s.isLocked { i.isShowingLockUI = false }
            mutate(&i)
        }
    }

    private func update(_ mutate: (inout LockScreenInputs) -> Void) {
        mutate(&inputs)
        emit()
    }

    private func emit() {
        let next = debugOverride ?? LockScreenMode.resolve(inputs)
        guard next != mode else { return }
        mode = next
        lockLog.notice("lock mode -> \(String(describing: next), privacy: .public) (debug=\(self.debugOverride != nil))")
        onChange?(next, debugOverride != nil)
    }
}
