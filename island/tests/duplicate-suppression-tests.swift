// Window-free regression tests for Dynamic Island duplicate suppression (OSD/banner race, parsing, Menu Bar items).
import AppKit
import ObjectiveC

private var failures = 0
private func check(_ c: Bool, _ name: String) {
    print("\(c ? "OK  " : "FAIL") dup.\(name)")
    if !c { failures += 1 }
}

private final class FakeStatusItem: NSObject {
    @objc var autosaveName: String?
    private var hidden = false
    var setHiddenCalls: [Bool] = []
    init(name: String?, initiallyHidden: Bool = false) {
        self.autosaveName = name
        self.hidden = initiallyHidden
    }
    @objc dynamic func _setHidden(_ flag: ObjCBool) {
        setHiddenCalls.append(flag.boolValue)
        hidden = flag.boolValue
    }
    @objc dynamic func _isHidden() -> ObjCBool { ObjCBool(hidden) }
    @objc dynamic func isVisible() -> ObjCBool { ObjCBool(!hidden) }
    @objc dynamic func setVisible(_ flag: ObjCBool) {
        hidden = !flag.boolValue
    }
}

private final class FakeStatusBar: NSObject {
    var items: [FakeStatusItem] = []
    @objc func _statusItems() -> [Any] { items }
}

@main enum DuplicateSuppressionTests {
    static func main() {
        _ = NSApplication.shared
        testOSDParsingAndSynchronousBannerSuppression()
        testMenuBarSuppressionMappingAndLifecycle()
        testMenuBarHostABICompatibility()
        testIslandLogDedupAndLevels()
        exit(failures == 0 ? 0 : 1)
    }

    static func testOSDParsingAndSynchronousBannerSuppression() {
        // showVolume:max:isEnabled: & showFocusMode:isOn:
        check(parseOSD("showVolume:max:isEnabled:", [0.4, 1.0, true]) == .level(.volume, value: 0.4, fadeMs: 1000),
              "parseOSDVolumeWithMaxEnabled")
        check(parseOSD("showVolume:max:isEnabled:", [0.4, 1.0, false]) == nil,
              "parseOSDVolumeDisabledIgnored")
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
            hasTimer: true, hasFaceTime: true, hasMedia: true, hasNowPlaying: true
        )
        check(suppressed == Set(["com.apple.menuextra.timer",
                                 "com.apple.menuextra.faceTime",
                                 "com.apple.menuextra.audiovideo",
                                 "com.apple.menuextra.now-playing"]),
              "mapsAllActiveLiveActivities")
        check(!suppressed.contains("com.apple.menuextra.focusmode")
              && !suppressed.contains("com.apple.menuextra.clock")
              && !suppressed.contains("com.apple.menuextra.airdrop"),
              "neverSuppressesPersistentSystemExtras")

        let timer = FakeStatusItem(name: "com.apple.menuextra.timer")
        let np = FakeStatusItem(name: "com.apple.menuextra.now-playing")
        let av = FakeStatusItem(name: "com.apple.menuextra.audiovideo")
        let ft = FakeStatusItem(name: "com.apple.menuextra.faceTime")
        let clock = FakeStatusItem(name: "com.apple.menuextra.clock")
        let userHidden = FakeStatusItem(name: "com.apple.menuextra.now-playing", initiallyHidden: true)

        let bar = FakeStatusBar()
        bar.items = [timer, np, av, ft, clock]
        let coord = MenuBarCoordinator(statusBar: bar, statusItemClass: FakeStatusItem.self, enabled: true)

        coord.sync(suppressedNames: Set(["com.apple.menuextra.timer", "com.apple.menuextra.now-playing"]))
        check(timer._isHidden().boolValue && np._isHidden().boolValue
              && !av._isHidden().boolValue && !ft._isHidden().boolValue && !clock._isHidden().boolValue,
              "hidesOnlyActiveItems")

        // Simulate Control Center re-calling setVisible(true) while item stays active on Island.
        np.setVisible(ObjCBool(true))
        check(np._isHidden().boolValue, "resistsVisibleFlickerWhileSuppressed")

        // Swiping Now Playing off the Island removes it from suppressedNames -> restores immediately.
        coord.sync(suppressedNames: Set(["com.apple.menuextra.timer"]))
        check(timer._isHidden().boolValue && !np._isHidden().boolValue, "restoresOnlyUnsuppressedItems")

        // User-hidden items must stay hidden after suppression ends.
        bar.items = [userHidden]
        coord.sync(suppressedNames: Set(["com.apple.menuextra.now-playing"]))
        check(userHidden._isHidden().boolValue, "keepsPreHiddenItemHidden")
        coord.sync(suppressedNames: [])
        check(userHidden._isHidden().boolValue, "doesNotUnhidePreHiddenItem")

        // Kill switch off clears all suppressions immediately.
        bar.items = [timer, ft]
        coord.sync(suppressedNames: Set(["com.apple.menuextra.timer", "com.apple.menuextra.faceTime"]))
        check(timer._isHidden().boolValue && ft._isHidden().boolValue, "bothHiddenBeforeDisable")
        coord.setEnabled(false)
        check(!timer._isHidden().boolValue && !ft._isHidden().boolValue, "disabledRestoresHiddenItems")
    }

    static func testMenuBarHostABICompatibility() {
        check(MenuBarCoordinator.compatibilityFailure() == nil, "hostAppKitStatusItemABIValid")
        let missing: GGClassLookup = { _ in nil }
        check(MenuBarCoordinator.compatibilityFailure(classes: missing) != nil, "missingClassFailsCheck")
        let cls: AnyClass = objc_allocateClassPair(NSObject.self, "GGWrongStatusItem", 0)!
        let bad: @convention(block) (AnyObject) -> Void = { _ in }
        class_addMethod(cls, NSSelectorFromString("_setHidden:"), imp_implementationWithBlock(bad), "v16@0:8")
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
