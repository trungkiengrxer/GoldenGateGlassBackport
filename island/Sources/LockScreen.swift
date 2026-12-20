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
        guard let dict else { return (true, true) }
        func bool(_ key: String, default fallback: Bool) -> Bool {
            if let b = dict[key] as? Bool { return b }
            if let n = dict[key] as? NSNumber { return n.boolValue }
            return fallback
        }
        return (bool("CGSSessionScreenIsLocked", default: false),
                bool(kCGSessionOnConsoleKey as String, default: true))
    }

    static func current() -> (isLocked: Bool, onConsole: Bool) {
        // island.tsv I18 CGSessionCopyCurrentDictionary->SLSessionCopyCurrentDictionary rows 285-286.
        typealias Copy = @convention(c) () -> Unmanaged<CFDictionary>?
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSessionCopyCurrentDictionary") else {
            return parse(nil)
        }
        let dict = unsafeBitCast(pointer, to: Copy.self)()?.takeRetainedValue() as? [String: Any]
        return parse(dict)
    }
}

enum LockScreenAction: Equatable {
    case openFile
    case openApp
    case stopScreenRecording
    case mediaTransport
    case timerControl
    case alarmControl
    case volumeBrightness
    case lowPowerMode
}

/// 27.3 CenterHUD lock-screen visibility, expansion (sub_1001f3270, 0x1000b21e8, 0x1000ad3f0, 0x1000b9e5c,
/// sub_10000aebc, 0x10000bd28) [V] and security boundary rules (never launch apps, open files, or reveal private actions while locked).
enum LockScreenPolicy {
    private static func isTimer(_ element: PassiveElement, bundleID: String?, kind: String?) -> Bool {
        guard bundleID == TimerActivityClient.bundleID, case let .client(id) = element else { return false }
        if let kind { return kind == "timer" }
        return id.hasSuffix("/" + TimerActivityClient.rawActivityID)
    }

    private static func isAlarm(_ element: PassiveElement, bundleID: String?, kind: String?) -> Bool {
        guard bundleID == AlarmActivityClient.bundleID, case let .client(id) = element else { return false }
        if let kind { return kind == "alarm" }
        return AlarmActivityClient.matchesActivityID(id)
    }

    static func allowsBannerDisplay(mode: LockScreenMode) -> Bool {
        !mode.shouldHideIsland
    }

    static func allowsDisplay(_ element: PassiveElement, bundleID: String?, isAirDropFinished: Bool,
                              mode: LockScreenMode, activityKind: String? = nil, showLiveActivities: Bool = true,
                              showsOnLockScreen: Bool = false, isAlerting: Bool = false) -> Bool {
        if mode.shouldHideIsland { return false }
        if !mode.isLocked { return true }
        switch element {
        case .airDrop:
            return !isAirDropFinished   // never show "Open file" prompt on lock screen
        case .nowPlaying, .media:
            return true
        case .client:
            if isTimer(element, bundleID: bundleID, kind: activityKind) { return true }
            if isAlarm(element, bundleID: bundleID, kind: activityKind) {
                // 27.3 0x10000bd28: firing Alarm (alertAssertion != nil) breaks through even when showLiveActivities == false;
                // sub_10000aebc: snoozed Alarm shows on Lock Screen iff showLiveActivities == true.
                return isAlerting || showLiveActivities
            }
            return showLiveActivities && showsOnLockScreen
        }
    }

    static func allowsUserExpansion(_ element: PassiveElement, bundleID: String?, mode: LockScreenMode,
                                    activityKind: String? = nil,
                                    showLiveActivities: Bool = true,
                                    showsOnLockScreen: Bool = false,
                                    allowsLockScreenExpansion: Bool = false,
                                    isAlerting: Bool = false) -> Bool {
        if mode.shouldHideIsland { return false }
        if !mode.isLocked { return true }
        switch element {
        case .nowPlaying:
            return true
        case .client:
            // ClockAngel also owns Stopwatch; neither Timer nor Alarm exceptions grant Stopwatch or unknown kinds lock-screen access.
            if isTimer(element, bundleID: bundleID, kind: activityKind) { return true }
            if isAlarm(element, bundleID: bundleID, kind: activityKind) {
                return isAlerting || showLiveActivities
            }
            return showLiveActivities && showsOnLockScreen && allowsLockScreenExpansion
        case .airDrop, .media:
            return false
        }
    }

    static func shouldCollapseOnLock(expanded: PassiveElement?, bundleID: String?, mode: LockScreenMode,
                                     activityKind: String? = nil,
                                     showLiveActivities: Bool = true,
                                     showsOnLockScreen: Bool = false,
                                     allowsLockScreenExpansion: Bool = false,
                                     isAlerting: Bool = false) -> Bool {
        guard mode.isLocked, let expanded else { return false }
        return !allowsUserExpansion(expanded, bundleID: bundleID, mode: mode, activityKind: activityKind,
                                    showLiveActivities: showLiveActivities,
                                    showsOnLockScreen: showsOnLockScreen,
                                    allowsLockScreenExpansion: allowsLockScreenExpansion,
                                    isAlerting: isAlerting)
    }

    static func allowsAction(_ action: LockScreenAction, mode: LockScreenMode) -> Bool {
        guard mode.isLocked else { return true }
        switch action {
        case .openFile, .openApp, .stopScreenRecording:
            return false
        case .mediaTransport, .timerControl, .alarmControl, .volumeBrightness, .lowPowerMode:
            return true
        }
    }
}

// MARK: - 26.6 SkyLight Lock-Screen Space Delegation

/// Owns the island panels' persistent unmanaged desktop target or separate level-400 lock target.
final class LockScreenSpace {
    enum Target { case lockScreen, centerHUD }

    static func compatibilityFailure(target: Target = .lockScreen, symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        // island.tsv I17 named SkyLight exports rows 2-8 and uint32 lock-space level row 9.
        if let failure = ggSymbolsFailure(handle, ["SLSMainConnectionID", "SLSSpaceCreate", "SLSSpaceDestroy",
            "SLSSpaceSetAbsoluteLevel", "SLSShowSpaces", "SLSSpaceAddWindowsAndRemoveFromSpaces", "SLSRemoveWindowsFromSpaces"], symbols: symbols) { return failure }
        if target == .centerHUD {
            guard centerHUDLevel(handle: handle, symbols: symbols) != nil else { return "missing or invalid desktop HUD space level" }
            return ggSymbolsFailure(handle, ["SLSSpaceGetAbsoluteLevel", "SLSSpaceGetType", "SLSCopySpacesForWindows"], symbols: symbols)
        }
        guard let level = symbols(handle, "kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock"),
              level.load(as: UInt32.self) == 400 else { return "wrong lock-screen space level" }
        return ggSymbolsFailure(UnsafeMutableRawPointer(bitPattern: -2), ["CGSessionCopyCurrentDictionary"], symbols: symbols)
    }
    /// kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock (verified 400 in 26.6 & 27.3 SkyLight) [V].
    static let lockScreenSpaceLevel: Int32 = 400

    private static func centerHUDLevel(handle: UnsafeMutableRawPointer?, symbols: GGSymbolLookup) -> Int32? {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26 {
            // ControlCenter 26.6 0x10024b400..60e creates its type-3 Space at the default level.
            // Avoids 26's entitlement-restricted 750...799 range; swipe composition still needs visual validation.
            guard let pointer = symbols(handle, "kSLSSpaceAbsoluteLevelDefault"),
                  pointer.load(as: Int32.self) == 0 else { return nil }
            return 0
        }
        // MenuBarAgent 27.3 0x1001d7470 loads the exported Int32 and subtracts one with overflow checking.
        guard let pointer = symbols(handle, "kSLSSpaceAbsoluteLevelPrivacyIndicator") else { return nil }
        let level = pointer.load(as: Int32.self)
        return level > 1 ? level - 1 : nil
    }

    private typealias MainConnFn = @convention(c) () -> Int32
    // 26.6 SkyLight: create 0x7ff8094f41ae takes an optional dictionary and returns a 64-bit space ID;
    // add 0x7ff8094f27cb, destroy 0x7ff8094f44ef and show 0x7ff8094f2c27 have no status return [V].
    private typealias SpaceCreateFn = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SpaceDestroyFn = @convention(c) (Int32, UInt64) -> Void
    private typealias SpaceSetLevelFn = @convention(c) (Int32, UInt64, Int32) -> Void
    private typealias SpaceGetLevelFn = @convention(c) (Int32, UInt64) -> Int32
    private typealias CopySpacesFn = @convention(c) (Int32, UInt32, CFArray) -> Unmanaged<CFArray>?
    private typealias ShowSpacesFn = @convention(c) (Int32, CFArray) -> Void
    private typealias AddWindowsFn = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias RemoveWindowsFn = @convention(c) (Int32, CFArray, CFArray) -> Void

    private struct API {
        let mainConn: MainConnFn
        let create: SpaceCreateFn
        let destroy: SpaceDestroyFn
        let setLevel: SpaceSetLevelFn
        let getLevel: SpaceGetLevelFn?
        let getType: SpaceGetLevelFn?
        let copySpaces: CopySpacesFn?
        let show: ShowSpacesFn
        let addWindows: AddWindowsFn
        let removeWindows: RemoveWindowsFn
    }

    private let api: API?
    private let absoluteLevel: Int32
    private let target: Target
    private(set) var spaceID: UInt64 = 0
    private(set) var runtimeFailure: String?
    private var delegatedWindows: Set<Int> = []
    var delegatedWindowCount: Int { delegatedWindows.count }

    init(target: Target = .lockScreen) {
        self.target = target
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        absoluteLevel = target == .centerHUD ? (Self.centerHUDLevel(handle: handle, symbols: ggLookupSymbol) ?? 0) : Self.lockScreenSpaceLevel
        guard Self.compatibilityFailure(target: target) == nil,
              let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else {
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
                      getLevel: sym("SLSSpaceGetAbsoluteLevel", SpaceGetLevelFn.self),
                      getType: sym("SLSSpaceGetType", SpaceGetLevelFn.self),
                      copySpaces: sym("SLSCopySpacesForWindows", CopySpacesFn.self),
                      show: show, addWindows: addWindows, removeWindows: removeWindows)
        } else {
            api = nil
            lockLog.error("SkyLight lock-screen space symbols unavailable")
        }
    }

    deinit {
        for w in Array(delegatedWindows) { undelegate(windowNumber: w) }
        if let api, spaceID != 0 {
            api.destroy(api.mainConn(), spaceID)
            spaceID = 0
        }
    }

    @discardableResult
    func delegate(windowNumber: Int) -> Bool {
        guard let api, runtimeFailure == nil, windowNumber > 0 else { return false }
        if delegatedWindows.contains(windowNumber) { return true }
        let cid = api.mainConn()
        if spaceID == 0 {
            spaceID = api.create(cid, 1, nil)
            guard spaceID != 0 else { return false }
            api.setLevel(cid, spaceID, absoluteLevel)
            if target == .centerHUD, api.getLevel?(cid, spaceID) != absoluteLevel || api.getType?(cid, spaceID) != 3 {
                runtimeFailure = "WindowServer rejected unmanaged desktop HUD Space contract"
                api.destroy(cid, spaceID)
                spaceID = 0
                ggFeatureLog("centerhud-hosting", runtimeFailure)
                return false
            }
            api.show(cid, [NSNumber(value: spaceID)] as CFArray)
        }
        api.addWindows(cid, spaceID, [NSNumber(value: windowNumber)] as CFArray, 15)
        if target == .centerHUD {
            // SkyLight 26.6 0x7ff8093463af..407: mask 7 excludes unmanaged Spaces; mask 15 includes both kinds.
            let spaces = api.copySpaces?(cid, 15, [NSNumber(value: windowNumber)] as CFArray)?.takeRetainedValue() as? [NSNumber]
            guard spaces == [NSNumber(value: spaceID)] else {
                api.removeWindows(cid, [NSNumber(value: windowNumber)] as CFArray, [NSNumber(value: spaceID)] as CFArray)
                runtimeFailure = "WindowServer did not exclusively associate window with unmanaged HUD Space"
                if delegatedWindows.isEmpty { api.destroy(cid, spaceID); spaceID = 0 }
                ggFeatureLog("centerhud-hosting", runtimeFailure)
                return false
            }
        }
        delegatedWindows.insert(windowNumber)
        lockLog.info("delegated island window \(windowNumber) to unmanaged space \(self.spaceID) at level \(self.absoluteLevel)")
        return true
    }

    func undelegate(windowNumber: Int) {
        guard let api, spaceID != 0, delegatedWindows.contains(windowNumber) else { return }
        let cid = api.mainConn()
        api.removeWindows(cid, [NSNumber(value: windowNumber)] as CFArray, [NSNumber(value: spaceID)] as CFArray)
        delegatedWindows.remove(windowNumber)
        lockLog.info("undelegated island window \(windowNumber) from lock space")
    }

    /// Updates local tracking after another unmanaged Space atomically took ownership via mask 15.
    func forget(windowNumber: Int) {
        delegatedWindows.remove(windowNumber)
    }

    /// Clears any residual WindowManager placement (0x30000000) transform left by ScaleScreenLock transitions.
    @discardableResult
    static func clearWindowManagerTransform(windowNumber: Int) -> Bool {
        guard windowNumber > 0,
              let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let mainPtr = dlsym(handle, "SLSMainConnectionID"),
              let getPtr = dlsym(handle, "SLSGetWindowTransformAtPlacement"),
              let setPtr = dlsym(handle, "SLSSetWindowTransformAtPlacement") else {
            return false
        }
        typealias GetTransformAtPlacementFn = @convention(c) (Int32, UInt32, Int32, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<CGAffineTransform>) -> Int32
        typealias SetTransformAtPlacementFn = @convention(c) (Int32, UInt32, Int32, Int32, CGAffineTransform) -> Int32
        let mainConn = unsafeBitCast(mainPtr, to: MainConnFn.self)
        let getTransform = unsafeBitCast(getPtr, to: GetTransformAtPlacementFn.self)
        let setTransform = unsafeBitCast(setPtr, to: SetTransformAtPlacementFn.self)
        let placement: Int32 = 0x30000000
        let cid = mainConn()
        var flags: Int32 = 0
        var xf = CGAffineTransform.identity
        guard getTransform(cid, UInt32(windowNumber), placement, &flags, &xf) == 0 else { return false }
        let isStale = flags != 0
            || abs(xf.a - 1) > 1e-4 || abs(xf.d - 1) > 1e-4
            || abs(xf.b) > 1e-4 || abs(xf.c) > 1e-4
            || abs(xf.tx) > 1e-4 || abs(xf.ty) > 1e-4
        guard isStale else { return false }
        let errSet = setTransform(cid, UInt32(windowNumber), placement, 0, .identity)
        lockLog.notice("cleared stale WindowManager transform on island window \(windowNumber) (flags=\(flags), a=\(xf.a), d=\(xf.d), tx=\(xf.tx), ty=\(xf.ty), err=\(errSet))")
        return errSet == 0
    }
}

// MARK: - 26.6 Live Lock Screen Observer

/// Observes macOS 26.6 lock/unlock/sleep/console transitions and reconciles against CGSessionCopyCurrentDictionary.
final class LockScreenObserver {
    private let sessionProvider: () -> (isLocked: Bool, onConsole: Bool)
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var reconciliation: [DispatchWorkItem] = []
    private var reconciliationGeneration = 0
    private var inputs: LockScreenInputs
    private var debugOverride: LockScreenMode?
    private var distObservers: [NSObjectProtocol] = []
    private var wsObservers: [NSObjectProtocol] = []
    private var darwinTokens: [Int32] = []
    private(set) var mode: LockScreenMode
    var onChange: ((LockScreenMode, Bool) -> Void)?   // (newMode, isDebugOverride)

    init(sessionProvider: @escaping () -> (isLocked: Bool, onConsole: Bool) = LockScreenSessionParser.current,
         schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }, observeSystem: Bool = true) {
        self.sessionProvider = sessionProvider
        self.schedule = schedule
        let s = sessionProvider()
        let initial = LockScreenInputs(isConsoleConnected: s.onConsole, isDisplayAwake: true,
                                       isShieldWindowShown: s.isLocked, isShowingLockUI: s.isLocked)
        inputs = initial
        mode = LockScreenMode.resolve(initial)

        guard observeSystem else { return }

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
            self?.reconcileAfterUnlockSignal { $0.isDisplayAwake = true }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.update { $0.isDisplayAwake = false }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileAfterUnlockSignal { $0.isDisplayAwake = true }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileSession { $0.isConsoleConnected = false }
        })
        wsObservers.append(ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileAfterUnlockSignal { $0.isConsoleConnected = true }
        })

        registerDarwin("com.apple.sessionagent.screenLockUIIsShown") { [weak self] in
            self?.cancelReconciliation()
            self?.reconcileSession { $0.isShowingLockUI = true }
        }
        registerDarwin("com.apple.sessionagent.screenLockUIIsHidden") { [weak self] in
            self?.handleLockUIHidden()
        }
        registerDarwin("com.apple.sessionagent.screenIsLocked") { [weak self] in
            self?.handleLockSignal(locked: true)
        }
    }

    deinit {
        cancelReconciliation()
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

    func handleLockSignal(locked: Bool) {
        cancelReconciliation()
        let s = sessionProvider()
        update { i in
            i.isConsoleConnected = s.onConsole
            // Verify against CGSession so a spoofed unlock notification cannot unlock while CGSession is still locked.
            let effectiveLocked = locked || s.isLocked
            i.isShieldWindowShown = effectiveLocked
            i.isShowingLockUI = effectiveLocked
        }
        if !locked && s.isLocked { scheduleReconciliation() }
    }

    func handleLockUIHidden() {
        reconcileAfterUnlockSignal { $0.isShowingLockUI = false }
    }

    func reconcileIfNeeded() {
        guard debugOverride == nil, mode.isLocked else { return }
        reconcileSession { _ in }
    }

    private func reconcileAfterUnlockSignal(_ mutate: (inout LockScreenInputs) -> Void) {
        cancelReconciliation()
        reconcileSession(mutate)
        if inputs.isShieldWindowShown { scheduleReconciliation() }
    }

    private func scheduleReconciliation() {
        let generation = reconciliationGeneration
        // 26.6 unlock notifications precede CGSession by hundreds of ms. Bound retries; never trust notifications alone.
        for delay in [0.15, 0.4, 0.8, 1.5] {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.reconciliationGeneration == generation else { return }
                self.reconcileSession { _ in }
            }
            reconciliation.append(work)
            schedule(delay, work)
        }
    }

    private func cancelReconciliation() {
        reconciliationGeneration &+= 1
        for work in reconciliation { work.cancel() }
        reconciliation.removeAll()
    }

    private func reconcileSession(_ mutate: (inout LockScreenInputs) -> Void) {
        let s = sessionProvider()
        if !s.isLocked { cancelReconciliation() }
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
