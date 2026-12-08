// Hides duplicate Control Center Menu Bar status items (Timer, FaceTime, AudioVideoModule, SensorIndicators,
// NowPlaying, MusicRecognition) while the matching feature is shown on the Dynamic Island, using AppKit's transient
// _setHideFromBar: flag so isVisible and NSUserDefaults visibility preferences remain untouched.
import AppKit
import ObjectiveC

final class MenuBarCoordinator {
    static let timerAutosaveName = "Timer"
    static let faceTimeAutosaveName = "FaceTime"
    static let audioVideoAutosaveName = "AudioVideoModule"
    static let sensorIndicatorsAutosaveName = "SensorIndicators"
    static let nowPlayingAutosaveName = "NowPlaying"
    static let musicRecognitionAutosaveName = "MusicRecognition"

    private typealias StatusItemsFn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    private typealias SetHideFromBarFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
    private typealias HideFromBarFn = @convention(c) (AnyObject, Selector) -> ObjCBool
    private typealias SetVisibleFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
    private typealias SetAutosaveNameFn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
    private typealias AutosaveFn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?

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
                                        hasMedia: Bool, hasNowPlaying: Bool,
                                        hasMusicRecognition: Bool = false) -> Set<String> {
        var names: Set<String> = []
        if hasTimer {
            names.insert(timerAutosaveName)
            names.insert("com.apple.menuextra.timer")
        }
        if hasFaceTime {
            names.insert(faceTimeAutosaveName)
            names.insert("com.apple.menuextra.faceTime")
        }
        if hasMedia {
            names.insert(audioVideoAutosaveName)
            names.insert("AudioVideo")
            names.insert(sensorIndicatorsAutosaveName)
            names.insert("com.apple.menuextra.audiovideo")
        }
        if hasNowPlaying {
            names.insert(nowPlayingAutosaveName)
            names.insert("com.apple.menuextra.now-playing")
        }
        if hasMusicRecognition {
            names.insert(musicRecognitionAutosaveName)
            names.insert("com.apple.menuextra.musicrecognition")
        }
        return names
    }

    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString) -> String? {
        if let f = ggMethodFailure(classes("NSStatusBar"), "_statusItems", "@16@0:8") { return f }
        return ggMethodsFailure(classes("NSStatusItem"), [
            ("_setHideFromBar:", "v20@0:8c16"),
            ("_hideFromBar", "c16@0:8"),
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
            setHiddenFromBar(item, false)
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

        let autosaveSel = NSSelectorFromString("setAutosaveName:")
        if let am = class_getInstanceMethod(cls, autosaveSel),
           let aenc = method_getTypeEncoding(am), String(cString: aenc) == "v24@0:8@16" {
            let aorig = method_getImplementation(am)
            let aorigFn = unsafeBitCast(aorig, to: SetAutosaveNameFn.self)
            let ablock: @convention(block) (AnyObject, AnyObject?) -> Void = { item, name in
                aorigFn(item, autosaveSel, name)
                if Thread.isMainThread {
                    Self.handleAutosaveNameChanged(classKey: key, item: item)
                } else {
                    DispatchQueue.main.async {
                        Self.handleAutosaveNameChanged(classKey: key, item: item)
                    }
                }
            }
            method_setImplementation(am, imp_implementationWithBlock(ablock))
        }
    }

    private static func handleAutosaveNameChanged(classKey: ObjectIdentifier, item: AnyObject) {
        guard let coordinators = hooksByClass[classKey]?.coordinators.allObjects else { return }
        for c in coordinators where c.enabled {
            c.applySuppression(to: item)
        }
    }

    private static func handleSetVisible(classKey: ObjectIdentifier, item: AnyObject, visible: Bool) {
        guard let coordinators = hooksByClass[classKey]?.coordinators.allObjects else { return }
        for c in coordinators {
            if !visible {
                if c.hiddenByUs.contains(item) {
                    c.hiddenByUs.remove(item)
                    c.setHiddenFromBar(item, false)
                }
                continue
            }
            guard c.enabled, c.matchesSuppressed(item) else { continue }
            if !c.isHiddenFromBar(item) {
                c.hiddenByUs.add(item)
                c.setHiddenFromBar(item, true)
            }
        }
    }

    private func applyAll() {
        for item in statusItems() {
            applySuppression(to: item)
        }
    }

    private func applySuppression(to item: AnyObject) {
        if matchesSuppressed(item) {
            if !isHiddenFromBar(item) {
                hiddenByUs.add(item)
                setHiddenFromBar(item, true)
            }
        } else if hiddenByUs.contains(item) {
            hiddenByUs.remove(item)
            setHiddenFromBar(item, false)
        }
    }

    private func restoreAll() {
        let tracked = hiddenByUs.allObjects
        hiddenByUs.removeAllObjects()
        for item in tracked { setHiddenFromBar(item, false) }
    }

    private func matchesSuppressed(_ item: AnyObject) -> Bool {
        itemIdentifiers(of: item).contains { suppressedNames.contains($0) }
    }

    private func itemIdentifiers(of item: AnyObject) -> [String] {
        var ids: [String] = []
        if let name = autosaveName(of: item), !name.isEmpty {
            ids.append(name)
        }
        if let mod = reflectedChild(named: "module", of: item) ?? objcObject(of: item, selector: "module") {
            ids.append(String(describing: type(of: mod)))
            let modID = (reflectedChild(named: "identifier", of: mod) as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (objcObject(of: mod, selector: "identifier") as? String).flatMap { $0.isEmpty ? nil : $0 }
            if let modID { ids.append(modID) }
        }
        return ids
    }

    private func objcObject(of target: Any, selector name: String) -> AnyObject? {
        let object: AnyObject
        if let ns = target as? NSObject {
            object = ns
        } else if Mirror(reflecting: target).displayStyle == .class {
            object = target as AnyObject
        } else {
            return nil
        }
        let sel = NSSelectorFromString(name)
        if let ns = object as? NSObject, !ns.responds(to: sel) { return nil }
        guard let cls = object_getClass(object),
              class_respondsToSelector(cls, sel),
              let m = class_getInstanceMethod(cls, sel),
              let enc = method_getTypeEncoding(m), String(cString: enc) == "@16@0:8" else { return nil }
        return unsafeBitCast(method_getImplementation(m), to: AutosaveFn.self)(object, sel)?.takeUnretainedValue()
    }

    private func reflectedChild(named label: String, of subject: Any) -> Any? {
        var current: Mirror? = Mirror(reflecting: subject)
        while let mirror = current {
            for child in mirror.children where child.label == label {
                let valueMirror = Mirror(reflecting: child.value)
                if valueMirror.displayStyle == .optional {
                    return valueMirror.children.first?.value
                }
                return child.value
            }
            current = mirror.superclassMirror
        }
        return nil
    }

    private func statusItems() -> [AnyObject] {
        guard let bar = statusBar as? NSObject else { return [] }
        let sel = NSSelectorFromString("_statusItems")
        guard let cls = object_getClass(bar), let m = class_getInstanceMethod(cls, sel),
              let raw = unsafeBitCast(method_getImplementation(m), to: StatusItemsFn.self)(bar, sel)?.takeUnretainedValue() else { return [] }
        // AppKit returns NSConcretePointerArray on macOS 26.6; check NSPointerArray before bridging as [AnyObject].
        if let ptrs = raw as? NSPointerArray { return ptrs.allObjects as [AnyObject] }
        if let arr = raw as? [AnyObject] { return arr }
        if let set = raw as? NSSet { return set.allObjects as [AnyObject] }
        if let hash = raw as? NSHashTable<AnyObject> { return hash.allObjects }
        return []
    }

    private func autosaveName(of item: AnyObject) -> String? {
        let sel = NSSelectorFromString("autosaveName")
        guard let cls = object_getClass(item), let m = class_getInstanceMethod(cls, sel) else { return nil }
        return unsafeBitCast(method_getImplementation(m), to: AutosaveFn.self)(item, sel)?.takeUnretainedValue() as? String
    }

    private func isHiddenFromBar(_ item: AnyObject) -> Bool {
        let sel = NSSelectorFromString("_hideFromBar")
        guard let cls = object_getClass(item), let m = class_getInstanceMethod(cls, sel) else { return true }
        return unsafeBitCast(method_getImplementation(m), to: HideFromBarFn.self)(item, sel).boolValue
    }

    private func setHiddenFromBar(_ item: AnyObject, _ hidden: Bool) {
        let sel = NSSelectorFromString("_setHideFromBar:")
        guard let cls = object_getClass(item), let m = class_getInstanceMethod(cls, sel) else { return }
        unsafeBitCast(method_getImplementation(m), to: SetHideFromBarFn.self)(item, sel, ObjCBool(hidden))
    }
}
