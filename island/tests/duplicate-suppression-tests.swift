// Window-free regression tests for Dynamic Island duplicate suppression (OSD/banner race, parsing, Menu Bar items).
import AppKit
import ObjectiveC

private var failures = 0
private func check(_ c: Bool, _ name: String) {
    print("\(c ? "OK  " : "FAIL") dup.\(name)")
    if !c { failures += 1 }
}

private final class AudioVideoModule {
    let identifier = "AudioVideoModule"
}

private final class FakeStatusItem: NSObject {
    @objc dynamic var autosaveName: String?
    var module: AnyObject?
    private var hiddenFromBar = false
    private var visible = true
    var setHideFromBarCalls: [Bool] = []
    init(name: String?, module: AnyObject? = nil, initiallyHidden: Bool = false) {
        self.autosaveName = name
        self.module = module
        self.hiddenFromBar = initiallyHidden
    }
    @objc dynamic func _setHideFromBar(_ flag: ObjCBool) {
        setHideFromBarCalls.append(flag.boolValue)
        hiddenFromBar = flag.boolValue
    }
    @objc dynamic func _hideFromBar() -> ObjCBool { ObjCBool(hiddenFromBar) }
    @objc dynamic func isVisible() -> ObjCBool { ObjCBool(visible) }
    @objc dynamic func setVisible(_ flag: ObjCBool) {
        visible = flag.boolValue
    }
}

private final class FakeObjCSelectorStatusItem: NSObject {
    private let mod: AnyObject
    private var hiddenFromBar = false
    private var visible = true
    init(module: AnyObject) { self.mod = module }
    @objc dynamic func autosaveName() -> String? { nil }
    @objc dynamic func module() -> AnyObject? { mod }
    @objc dynamic func _setHideFromBar(_ flag: ObjCBool) { hiddenFromBar = flag.boolValue }
    @objc dynamic func _hideFromBar() -> ObjCBool { ObjCBool(hiddenFromBar) }
    @objc dynamic func isVisible() -> ObjCBool { ObjCBool(visible) }
    @objc dynamic func setVisible(_ flag: ObjCBool) { visible = flag.boolValue }
}

private final class FakeStatusBar: NSObject {
    var items: [AnyObject] = []
    @objc func _statusItems() -> [Any] { items }
}

@main enum DuplicateSuppressionTests {
    static func main() {
        _ = NSApplication.shared
        testOSDParsingAndSynchronousBannerSuppression()
        testMenuBarSuppressionMappingAndLifecycle()
        testRealSystemStatusBarPointerArray()
        testMenuBarHostABICompatibility()
        testIslandLogDedupAndLevels()
        exit(failures == 0 ? 0 : 1)
    }

    static func testOSDParsingAndSynchronousBannerSuppression() {
        // showVolume:max:isEnabled: & showFocusMode:isOn:
        check(parseOSD("showVolume:max:isEnabled:", [0.4, 1.0, true]) == .level(.volume, value: 0.4, fadeMs: 1000),
              "parseOSDVolumeWithMaxEnabled")
        check(parseOSD("showVolume:max:isEnabled:", [0.4, 1.0, false]) == .disabledLevel(.volume, value: 0.4, fadeMs: 1000),
              "parseOSDVolumeDisabledRendersInIsland")
        check(parseOSD("showFocusMode:isOn:", ["Do Not Disturb", true]) != nil,
              "parseOSDFocusModeWithIsOn")
        check(parseOSD("showFocusMode:isOn:", ["Do Not Disturb", false]) == .focus(nil),
              "parseOSDFocusModeOff")

        // Synchronous bridge sink delivery on main thread must set banner suppression immediately (no async race).
        let mainDisplay = CGMainDisplayID()
        var dc = MultiDisplayController()
        _ = dc.updateDisplays([DisplayDescriptor(displayID: mainDisplay, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                 scale: 2, millimeters: .zero, isMain: true, hasHardwareAperture: false)])
        check(!dc.suppressesBanner(now: 100), "baselineNotSuppressed")
        IslandHost.deliverOSD(event: "showLowBattery:", args: [0.15]) { e, a in
            _ = dc.handleOSD(e, a, now: 100)
        }
        check(dc.suppressesBanner(now: 100.1), "lowBatterySuppressesBannerSynchronously")
    }

    static func testMenuBarSuppressionMappingAndLifecycle() {
        let suppressed = MenuBarCoordinator.suppressedAutosaveNames(
            hasTimer: true, hasFaceTime: true, hasMedia: true, hasNowPlaying: true, hasMusicRecognition: true
        )
        check(suppressed.contains("Timer")
              && suppressed.contains("FaceTime")
              && suppressed.contains("AudioVideoModule")
              && suppressed.contains("SensorIndicators")
              && suppressed.contains("NowPlaying")
              && suppressed.contains("MusicRecognition")
              && suppressed.contains("com.apple.menuextra.timer")
              && suppressed.contains("com.apple.menuextra.faceTime")
              && suppressed.contains("com.apple.menuextra.audiovideo")
              && suppressed.contains("com.apple.menuextra.now-playing")
              && suppressed.contains("com.apple.menuextra.musicrecognition"),
              "mapsAllActiveLiveActivities")
        check(!suppressed.contains("BentoBox-0")
              && !suppressed.contains("Clock")
              && !suppressed.contains("FocusModes")
              && !suppressed.contains("AirDrop")
              && !suppressed.contains("com.apple.menuextra.focusmode")
              && !suppressed.contains("com.apple.menuextra.clock")
              && !suppressed.contains("com.apple.menuextra.airdrop"),
              "neverSuppressesPersistentSystemExtras")

        let timer = FakeStatusItem(name: "Timer")
        let np = FakeStatusItem(name: "NowPlaying")
        let av = FakeStatusItem(name: nil, module: AudioVideoModule())
        let ft = FakeStatusItem(name: "FaceTime")
        let clock = FakeStatusItem(name: "Clock")
        let bento = FakeStatusItem(name: "BentoBox-0")
        let userHidden = FakeStatusItem(name: "NowPlaying", initiallyHidden: true)

        let bar = FakeStatusBar()
        bar.items = [timer, np, av, ft, clock, bento]
        let coord = MenuBarCoordinator(statusBar: bar, statusItemClass: FakeStatusItem.self, enabled: true)

        coord.sync(suppressedNames: Set(["Timer", "NowPlaying", "AudioVideoModule"]))
        check(timer._hideFromBar().boolValue && np._hideFromBar().boolValue && av._hideFromBar().boolValue
              && !ft._hideFromBar().boolValue && !clock._hideFromBar().boolValue && !bento._hideFromBar().boolValue,
              "hidesOnlyActiveItemsIncludingModuleReflection")
        check(timer.isVisible().boolValue && np.isVisible().boolValue && av.isVisible().boolValue,
              "preservesIsVisibleState")

        // Simulate Control Center calling setVisible(true) on a newly visible item (FaceTime) and an already-suppressed item (NowPlaying).
        coord.sync(suppressedNames: Set(["Timer", "NowPlaying", "FaceTime"]))
        check(!av._hideFromBar().boolValue, "restoresModuleReflectedItemWhenUnsuppressed")
        ft.setVisible(ObjCBool(true))
        np.setVisible(ObjCBool(true))
        check(ft._hideFromBar().boolValue && np._hideFromBar().boolValue, "resistsVisibleFlickerWhileSuppressed")

        // Swiping Now Playing off the Island removes it from suppressedNames -> restores immediately.
        coord.sync(suppressedNames: Set(["Timer"]))
        check(timer._hideFromBar().boolValue && !np._hideFromBar().boolValue && !ft._hideFromBar().boolValue,
              "restoresOnlyUnsuppressedItems")

        // MusicRecognition (Shazam) menu bar suppression & restoration (both autosaveName and module identifier).
        let shazam = FakeStatusItem(name: "MusicRecognition")
        let shazamExtra = FakeStatusItem(name: "com.apple.menuextra.musicrecognition")
        bar.items = [shazam, shazamExtra, clock]
        coord.sync(suppressedNames: MenuBarCoordinator.suppressedAutosaveNames(
            hasTimer: false, hasFaceTime: false, hasMedia: false, hasNowPlaying: false, hasMusicRecognition: true
        ))
        check(shazam._hideFromBar().boolValue && shazamExtra._hideFromBar().boolValue && !clock._hideFromBar().boolValue,
              "hidesMusicRecognitionMenuExtra")
        coord.sync(suppressedNames: MenuBarCoordinator.suppressedAutosaveNames(
            hasTimer: false, hasFaceTime: false, hasMedia: false, hasNowPlaying: false, hasMusicRecognition: false
        ))
        check(!shazam._hideFromBar().boolValue && !shazamExtra._hideFromBar().boolValue,
              "restoresMusicRecognitionMenuExtra")

        // User-hidden items must stay hidden after suppression ends.
        bar.items = [userHidden]
        coord.sync(suppressedNames: Set(["NowPlaying"]))
        check(userHidden._hideFromBar().boolValue, "keepsPreHiddenItemHidden")
        coord.sync(suppressedNames: [])
        check(userHidden._hideFromBar().boolValue, "doesNotUnhidePreHiddenItem")

        // Kill switch off clears all suppressions immediately.
        bar.items = [timer, ft]
        coord.sync(suppressedNames: Set(["Timer", "FaceTime"]))
        check(timer._hideFromBar().boolValue && ft._hideFromBar().boolValue, "bothHiddenBeforeDisable")
        coord.setEnabled(false)
        check(!timer._hideFromBar().boolValue && !ft._hideFromBar().boolValue, "disabledRestoresHiddenItems")

        // Late-assigned autosaveName is suppressed immediately via setAutosaveName: hook.
        coord.setEnabled(true)
        let lateItem = FakeStatusItem(name: nil)
        bar.items = [lateItem]
        coord.sync(suppressedNames: Set(["Timer"]))
        check(!lateItem._hideFromBar().boolValue, "unnamedItemNotHiddenBeforeAutosaveAssignment")
        lateItem.autosaveName = "Timer"
        check(lateItem._hideFromBar().boolValue, "lateAutosaveNameSuppressedImmediately")
        lateItem.autosaveName = "Clock"
        check(!lateItem._hideFromBar().boolValue, "reassignedAutosaveNameRestoredImmediately")

        // Pure ObjC selectors module / identifier (neither visible to Mirror).
        let modCls: AnyClass = objc_allocateClassPair(NSObject.self, "GGObjCAudioVideoModule", 0)!
        let idBlock: @convention(block) (AnyObject) -> NSString = { _ in "AudioVideoModule" }
        class_addMethod(modCls, NSSelectorFromString("identifier"), imp_implementationWithBlock(idBlock), "@16@0:8")
        objc_registerClassPair(modCls)
        let modInstance = (modCls as! NSObject.Type).init()
        let objcItem = FakeObjCSelectorStatusItem(module: modInstance)
        bar.items = [objcItem]
        coord.sync(suppressedNames: Set(["AudioVideoModule"]))
        check(objcItem._hideFromBar().boolValue, "objcModuleAndIdentifierSelectorsMatched")
    }

    static func testRealSystemStatusBarPointerArray() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        item.autosaveName = MenuBarCoordinator.timerAutosaveName

        func realIsHiddenFromBar(_ obj: NSStatusItem) -> Bool {
            let sel = NSSelectorFromString("_hideFromBar")
            guard let cls = object_getClass(obj), let m = class_getInstanceMethod(cls, sel) else { return false }
            typealias Fn = @convention(c) (AnyObject, Selector) -> ObjCBool
            return unsafeBitCast(method_getImplementation(m), to: Fn.self)(obj, sel).boolValue
        }

        let coord = MenuBarCoordinator(enabled: true, installHook: true)
        coord.sync(suppressedNames: Set([MenuBarCoordinator.timerAutosaveName]))
        check(realIsHiddenFromBar(item) && item.isVisible, "realSystemStatusBarHidesPointerArrayItem")

        item.isVisible = true
        check(realIsHiddenFromBar(item), "realSystemStatusBarResistsSetVisible")

        coord.sync(suppressedNames: [])
        check(!realIsHiddenFromBar(item), "realSystemStatusBarRestoresItem")

        let lateReal = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(lateReal) }
        coord.sync(suppressedNames: Set([MenuBarCoordinator.timerAutosaveName]))
        check(!realIsHiddenFromBar(lateReal), "realSystemStatusBarUnnamedNotHidden")
        lateReal.autosaveName = MenuBarCoordinator.timerAutosaveName
        check(realIsHiddenFromBar(lateReal), "realSystemStatusBarLateAutosaveSuppressedImmediately")
    }

    static func testMenuBarHostABICompatibility() {
        check(MenuBarCoordinator.compatibilityFailure() == nil, "hostAppKitStatusItemABIValid")
        let missing: GGClassLookup = { _ in nil }
        check(MenuBarCoordinator.compatibilityFailure(classes: missing) != nil, "missingClassFailsCheck")
        let cls: AnyClass = objc_allocateClassPair(NSObject.self, "GGWrongStatusItem", 0)!
        let bad: @convention(block) (AnyObject) -> Void = { _ in }
        class_addMethod(cls, NSSelectorFromString("_setHideFromBar:"), imp_implementationWithBlock(bad), "v16@0:8")
        objc_registerClassPair(cls)
        check(MenuBarCoordinator.compatibilityFailure(classes: { $0 == "NSStatusItem" ? cls : NSClassFromString($0) }) != nil,
              "wrongEncodingFailsCheck")
    }

    static func testIslandLogDedupAndLevels() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gg-island-log-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let logFile = dir.appendingPathComponent("Library/Logs/GoldenGate/ggisland.log").path
        let prefsFile = dir.appendingPathComponent("prefs.plist").path
        setenv("GG_HOME", dir.path, 1)
        setenv("GG_PREFS", prefsFile, 1)
        defer { unsetenv("GG_HOME"); unsetenv("GG_PREFS") }

        NSDictionary(dictionary: ["GGApp.logLevel": "standard"]).write(toFile: prefsFile, atomically: true)
        ggFeatureLog("mission-control-policy", nil)
        ggFeatureLog("mission-control-policy", nil)
        let dedup = (try? String(contentsOfFile: logFile, encoding: .utf8)) ?? ""
        let count = dedup.split(whereSeparator: \.isNewline).filter { $0.contains("feature mission-control-policy=on") }.count
        check(count == 1, "islandLogDeduplicatesRepeatedStatus")

        try? FileManager.default.removeItem(atPath: logFile)
        NSDictionary(dictionary: ["GGApp.logLevel": "errors"]).write(toFile: prefsFile, atomically: true)
        ggFeatureLog("timers", nil)
        ggFeatureLog("timers", "missing class MTTimer")
        let errOnly = (try? String(contentsOfFile: logFile, encoding: .utf8)) ?? ""
        check(!errOnly.contains("feature timers=on") && errOnly.contains("feature timers=off (missing class MTTimer)"),
              "islandLogErrorsOnlyFiltersOkRows")
    }
}
