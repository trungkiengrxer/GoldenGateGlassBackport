// Hides duplicate Control Center Menu Bar status items (timer, FaceTime, Camera/Mic/ScreenSharing, Now Playing)
// while the matching feature is shown on the Dynamic Island, using AppKit's transient _setHidden: flag so
// NSUserDefaults visibility preferences remain untouched.
import AppKit
import ObjectiveC

final class MenuBarCoordinator {
    static let timerAutosaveName = "com.apple.menuextra.timer"
    static let faceTimeAutosaveName = "com.apple.menuextra.faceTime"
    static let audioVideoAutosaveName = "com.apple.menuextra.audiovideo"
    static let nowPlayingAutosaveName = "com.apple.menuextra.now-playing"

    private typealias StatusItemsFn = @convention(c) (AnyObject, Selector) -> Unmanaged<NSArray>?
    private typealias SetHiddenFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
    private typealias IsHiddenFn = @convention(c) (AnyObject, Selector) -> ObjCBool
    private typealias SetVisibleFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
    private typealias AutosaveFn = @convention(c) (AnyObject, Selector) -> Unmanaged<NSString>?

    private struct HookState {
        let origIMP: IMP
        let coordinators = NSHashTable<MenuBarCoordinator>.weakObjects()
    }

    private static var hooksByClass: [ObjectIdentifier: HookState] = [:]

    private let statusBar: AnyObject?
    private let statusItemClass: AnyClass?
    private let hiddenByUs = NSHashTable<AnyObject>.weakObjects()
    private(set) var suppressedNames: Set<String> = []
    private(set) var enabled: Bool

    static func suppressedAutosaveNames(hasTimer: Bool, hasFaceTime: Bool,
                                        hasMedia: Bool, hasNowPlaying: Bool) -> Set<String> {
        var names: Set<String> = []
        if hasTimer { names.insert(timerAutosaveName) }
        if hasFaceTime { names.insert(faceTimeAutosaveName) }
        if hasMedia { names.insert(audioVideoAutosaveName) }
        if hasNowPlaying { names.insert(nowPlayingAutosaveName) }
        return names
    }

    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString) -> String? {
        if let f = ggMethodFailure(classes("NSStatusBar"), "_statusItems", "@16@0:8") { return f }
        return ggMethodsFailure(classes("NSStatusItem"), [
            ("_setHidden:", "v20@0:8c16"),
            ("_isHidden", "c16@0:8"),
            ("setVisible:", "v20@0:8c16"),
            ("autosaveName", "@16@0:8"),
        ])
    }

    init(statusBar: AnyObject? = nil,
         statusItemClass: AnyClass? = NSClassFromString("NSStatusItem"),
         enabled: Bool = false,
         installHook: Bool = true) {
        self.statusBar = statusBar ?? MainActor.assumeIsolated { NSStatusBar.system }
        self.statusItemClass = statusItemClass
        self.enabled = enabled
        if installHook, enabled { installSetVisibleHook() }
    }

    deinit {
        for item in hiddenByUs.allObjects {
            setHidden(item, false)
        }
    }

    func setEnabled(_ on: Bool) {
        guard enabled != on else { return }
        enabled = on
        if on {
            installSetVisibleHook()
            applyAll()
        } else {
            restoreAll()
        }
    }

    func sync(suppressedNames next: Set<String>) {
        suppressedNames = next
        guard enabled else { return }
        applyAll()
    }

    private func installSetVisibleHook() {
        guard let cls = statusItemClass else { return }
        let key = ObjectIdentifier(cls)
        if let existing = Self.hooksByClass[key] {
            if !existing.coordinators.contains(self) { existing.coordinators.add(self) }
            return
        }
        let sel = NSSelectorFromString("setVisible:")
        guard let m = class_getInstanceMethod(cls, sel),
              let enc = method_getTypeEncoding(m), String(cString: enc) == "v20@0:8c16" else { return }
        let orig = method_getImplementation(m)
        let state = HookState(origIMP: orig)
        state.coordinators.add(self)
        Self.hooksByClass[key] = state
        let origFn = unsafeBitCast(orig, to: SetVisibleFn.self)
        let block: @convention(block) (AnyObject, ObjCBool) -> Void = { item, flag in
            origFn(item, sel, flag)
            if Thread.isMainThread {
                Self.handleSetVisible(classKey: key, item: item, visible: flag.boolValue)
            } else {
                DispatchQueue.main.async {
                    Self.handleSetVisible(classKey: key, item: item, visible: flag.boolValue)
                }
            }
        }
        method_setImplementation(m, imp_implementationWithBlock(block))
    }

    private static func handleSetVisible(classKey: ObjectIdentifier, item: AnyObject, visible: Bool) {
        guard let coordinators = hooksByClass[classKey]?.coordinators.allObjects else { return }
        for c in coordinators {
            if !visible {
                c.hiddenByUs.remove(item)
                continue
            }
            guard c.enabled, let name = c.autosaveName(of: item), c.suppressedNames.contains(name) else { continue }
            c.hiddenByUs.add(item)
            c.setHidden(item, true)
        }
    }

    private func applyAll() {
        for item in statusItems() {
            if let name = autosaveName(of: item), suppressedNames.contains(name) {
                if !isHidden(item) {
                    hiddenByUs.add(item)
                    setHidden(item, true)
                }
            } else if hiddenByUs.contains(item) {
                hiddenByUs.remove(item)
                setHidden(item, false)
            }
        }
    }

    private func restoreAll() {
        let tracked = hiddenByUs.allObjects
        hiddenByUs.removeAllObjects()
        for item in tracked { setHidden(item, false) }
    }

    private func statusItems() -> [AnyObject] {
        guard let bar = statusBar as? NSObject else { return [] }
        let sel = NSSelectorFromString("_statusItems")
        guard let cls = object_getClass(bar), let m = class_getInstanceMethod(cls, sel) else { return [] }
        let fn = unsafeBitCast(method_getImplementation(m), to: StatusItemsFn.self)
        guard let arr = fn(bar, sel)?.takeUnretainedValue() else { return [] }
        return arr as [AnyObject]
    }

    private func autosaveName(of item: AnyObject) -> String? {
        let sel = NSSelectorFromString("autosaveName")
        guard let cls = object_getClass(item), let m = class_getInstanceMethod(cls, sel) else { return nil }
        let fn = unsafeBitCast(method_getImplementation(m), to: AutosaveFn.self)
        return fn(item, sel)?.takeUnretainedValue() as String?
    }

    private func isHidden(_ item: AnyObject) -> Bool {
        let sel = NSSelectorFromString("_isHidden")
        guard let cls = object_getClass(item), let m = class_getInstanceMethod(cls, sel) else { return true }
        return unsafeBitCast(method_getImplementation(m), to: IsHiddenFn.self)(item, sel).boolValue
    }

    private func setHidden(_ item: AnyObject, _ hidden: Bool) {
        let sel = NSSelectorFromString("_setHidden:")
        guard let cls = object_getClass(item), let m = class_getInstanceMethod(cls, sel) else { return }
        unsafeBitCast(method_getImplementation(m), to: SetHiddenFn.self)(item, sel, ObjCBool(hidden))
    }
}
