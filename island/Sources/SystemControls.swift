// Volume (CoreAudio, default output device, virtual main volume) and display brightness (DisplayServices, private,
// loaded with dlsym) for the draggable island slider.
import CoreAudio
import CoreGraphics
import Foundation
import IOKit.ps

enum SystemControls {
    static func brightnessFailure(symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        // island.tsv I10 DisplayServicesGetBrightness / DisplayServicesSetBrightness rows 114-115.
        ggSymbolsFailure(displayServices, ["DisplayServicesGetBrightness", "DisplayServicesSetBrightness"], symbols: symbols)
    }
    private static let coreBrightness = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
    static func keyboardBrightnessFailure(classes: GGClassLookup = NSClassFromString) -> String? {
        _ = coreBrightness
        let c: AnyClass? = classes("KeyboardBrightnessClient")
        return ggMethodFailure(c, "init", "@16@0:8")
            ?? ggMethodFailure(c, "copyKeyboardBacklightIDs", "@16@0:8")
            ?? ggMethodFailure(c, "isKeyboardBuiltIn:", "c24@0:8Q16")
            ?? ggMethodFailure(c, "setBrightness:forKeyboard:", "c28@0:8f16Q20")
    }

    /// CoreBrightness 26.6 checked Objective-C ABI, never a cached ARM offset. No client is created until a drag.
    @discardableResult static func setKeyboardBrightness(_ value: Double) -> Bool {
        guard value.isFinite, keyboardBrightnessFailure() == nil,
              let c = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return false }
        let client = c.init()
        guard let ids = client.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber] else { return false }
        typealias BuiltIn = @convention(c) (AnyObject, Selector, UInt64) -> Int8
        typealias Set = @convention(c) (AnyObject, Selector, Float, UInt64) -> Int8
        let builtInSelector = NSSelectorFromString("isKeyboardBuiltIn:")
        let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")
        let builtIn = unsafeBitCast(client.method(for: builtInSelector), to: BuiltIn.self)
        let set = unsafeBitCast(client.method(for: setSelector), to: Set.self)
        let builtIns = ids.filter { builtIn(client, builtInSelector, $0.uint64Value) != 0 }
        guard let id = builtIns.count == 1 ? builtIns.first : (ids.count == 1 ? ids.first : nil) else { return false }
        return set(client, setSelector, Float(min(max(value, 0), 1)), id.uint64Value) != 0
    }

    /// kAudioHardwareServiceDeviceProperty_VirtualMainVolume ('vmvc', AudioToolbox AudioServices.h).
    private static var volumeAddress = AudioObjectPropertyAddress(mSelector: 0x766d_7663, mScope: kAudioObjectPropertyScopeOutput,
                                                                  mElement: kAudioObjectPropertyElementMain)
    /// kAudioDevicePropertyMute ('mute', CoreAudio AudioHardwareBase.h).
    private static var muteAddress = AudioObjectPropertyAddress(mSelector: 0x6d75_7465, mScope: kAudioObjectPropertyScopeOutput,
                                                                mElement: kAudioObjectPropertyElementMain)
    static let unmuteThreshold = 0.001

    private static func outputDevice() -> AudioObjectID? {
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    static func volume() -> Double? {
        guard let d = outputDevice(), AudioObjectHasProperty(d, &volumeAddress) else { return nil }
        var v = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(d, &volumeAddress, 0, nil, &size, &v) == noErr ? Double(v) : nil
    }

    static func shouldClearMute(forVolume value: Double) -> Bool {
        value.isFinite && value > unmuteThreshold
    }

    @discardableResult
    static func clearMuteIfNeeded(forVolume value: Double,
                                  hasProperty: () -> Bool,
                                  isSettable: () -> Bool,
                                  isMuted: () -> Bool = { true },
                                  writeUnmute: () -> OSStatus) -> Bool {
        guard shouldClearMute(forVolume: value), hasProperty(), isMuted(), isSettable() else { return false }
        return writeUnmute() == noErr
    }

    static func setVolume(_ value: Double) {
        guard value.isFinite, let d = outputDevice() else { return }
        var v = Float32(min(max(value, 0), 1))
        AudioObjectSetPropertyData(d, &volumeAddress, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        clearMuteIfNeeded(
            forVolume: Double(v),
            hasProperty: { AudioObjectHasProperty(d, &muteAddress) },
            isSettable: {
                var settable = DarwinBoolean(false)
                return AudioObjectIsPropertySettable(d, &muteAddress, &settable) == noErr && settable.boolValue
            },
            isMuted: {
                var muted = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
                return AudioObjectGetPropertyData(d, &muteAddress, 0, nil, &size, &muted) == noErr && muted != 0
            },
            writeUnmute: {
                var muted = UInt32(0)
                return AudioObjectSetPropertyData(d, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muted)
            }
        )
    }

    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getBrightness = displayServices.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetFn.self) }
    private static let setBrightnessFn = displayServices.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetFn.self) }

    static func brightness(display: CGDirectDisplayID) -> Double? {
        var v = Float(0)
        guard brightnessFailure() == nil, let f = getBrightness, f(display, &v) == 0 else { return nil }
        return Double(v)
    }

    @discardableResult
    static func setBrightness(_ value: Double, display: CGDirectDisplayID) -> Bool {
        guard brightnessFailure() == nil, let f = setBrightnessFn else { return false }
        return f(display, Float(min(max(value, 0), 1))) == 0
    }
}

func energyModeFailure(symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
    // island.tsv I11 IOPMSetEnergyModePreference row 118; Step 0 mode/source fixes remain unchanged.
    ggSymbolsFailure(UnsafeMutableRawPointer(bitPattern: -2), ["IOPMSetEnergyModePreference"], symbols: symbols)
}

/// Internal battery (public IOPowerSources) and Low Power Mode, for the charging / low battery banners.
enum PowerSource {
    struct Reading { var level: Double; var isCharging: Bool; var source: String }

    /// nil on a machine without an internal battery.
    static func read() -> Reading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Double, let max = d[kIOPSMaxCapacityKey] as? Double, max > 0 else { continue }
            return Reading(level: min(current / max, 1), isCharging: isOnACPower(d),
                           source: d[kIOPSPowerSourceStateKey] as? String ?? kIOPSBatteryPowerValue)
        }
        return nil
    }

    /// RE-27-BEHAVIOR s19.2 (0x1000c9b70, 0x100571454): the charging banner follows Power Source State == "AC Power",
    /// not Is Charging (plugging in at 100% still shows it, "Fully Charged").
    // ponytail: [I] 27.3 also drops it while Smart Charging holds; not read on 26.6.
    static func isOnACPower(_ d: [String: Any]) -> Bool { d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue }

    private static var handler: (() -> Void)?

    /// Calls `change` on the main run loop after every power source change.
    static func observe(_ change: @escaping () -> Void) {
        handler = change
        guard let source = IOPSNotificationCreateRunLoopSource({ _ in PowerSource.handler?() }, nil)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    /// Returns the IOKit energy mode string for Low Power Mode (`island.tsv` `I11.mode.LowPowerMode` / `I11.mode.Automatic`).
    static func energyMode(lowPower: Bool) -> String { lowPower ? "LowPowerMode" : "Automatic" }

    /// Sets the energy mode of the current power source (`island.tsv` `I11.mode.LowPowerMode` "LowPowerMode",
    /// `I11.mode.Automatic` "Automatic", `I11.source.ACPower` "AC Power", `I11.source.BatteryPower` "Battery Power";
    /// invalid strings such as "Low Power" are rejected by IOKit with `0xe00002c2`, `I11.invalid-mode-return`).
    @discardableResult
    static func setLowPowerMode(_ on: Bool,
                                source: String? = nil,
                                setPreference: ((CFString, CFString) -> Int32)? = nil) -> Bool {
        let mode = energyMode(lowPower: on)
        let targetSource = source ?? read()?.source ?? kIOPSBatteryPowerValue
        if let setPreference {
            return setPreference(mode as CFString, targetSource as CFString) == 0
        }
        typealias Fn = @convention(c) (CFString, CFString) -> Int32
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPMSetEnergyModePreference").map({ unsafeBitCast($0, to: Fn.self) })
        else { return false }
        return f(mode as CFString, targetSource as CFString) == 0
    }
}
