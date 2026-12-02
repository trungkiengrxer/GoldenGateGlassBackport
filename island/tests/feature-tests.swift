// Maintained window-free feature checks. These inspect APIs, never start services or change settings.
import AppKit
import ObjectiveC
import SwiftUI

private final class UnsupportedPackageLayer: CALayer {
    override func value(forKey key: String) -> Any? {
        key == "states" || key == "stateTransitions" ? "unsupported collection" : super.value(forKey: key)
    }
}

@main struct FeatureTests {
    static var failures = 0
    static func check(_ value: Bool, _ name: String) {
        print("\(value ? "OK  " : "FAIL") feature.\(name)")
        if !value { failures += 1 }
    }

    static func main() {
        if ProcessInfo.processInfo.environment["GG_TEST_VOICE_FAULT"] != nil {
            dlopen("/System/Library/PrivateFrameworks/LinkServices.framework/LinkServices", RTLD_NOW)
            let cls: AnyClass = NSClassFromString("LNAction")!
            var count: UInt32 = 0
            let methods = class_copyMethodList(cls, &count)!
            defer { free(methods) }
            let method = (0..<Int(count)).map { methods[$0] }.first {
                NSStringFromSelector(method_getName($0)) == "initWithIdentifier:mangledTypeName:openAppWhenRun:parameters:"
            }!
            var actionCalls = 0
            let fake: @convention(block) (AnyObject, AnyObject, AnyObject, Bool, AnyObject) -> AnyObject? = { _, _, _, _, _ in
                actionCalls += 1
                return nil
            }
            let original = method_setImplementation(method, imp_implementationWithBlock(fake))
            defer { method_setImplementation(method, original) }
            check(voiceMemosStopFailure()?.contains("wrong encoding") == true, "voiceWrongEncoding")
            VoiceMemosStopper.stop()
            check(actionCalls == 0, "voiceWrongEncodingPreventsPrivateAction")
            check(MobileTimerBridge.compatibilityFailure() == nil && MediaRemote.compatibilityFailure() == nil,
                  "voiceFailureKeepsIndependentFeaturesOn")
            exit(failures == 0 ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["GG_TEST_COLOR_FAULT"] != nil {
            check(colorMatrixFailure() != nil, "injectedColorFailure")
            let artwork = NowPlayingArtwork(model: NowPlayingModel(), side: 20, radius: 5)
            _ = artwork.body
            check(true, "artworkConstructedWithoutSPI")
            check(MediaRemote.compatibilityFailure() == nil && LayerHostView.compatibilityFailure() == nil,
                  "artworkFailureKeepsIndependentFeaturesOn")
            exit(failures == 0 ? 0 : 1)
        }
        let missing = { (_: String) -> AnyClass? in nil }
        check(MediaStatusMonitor.compatibilityFailure() == nil, "mediaStatusOn")
        check(MediaStatusMonitor.compatibilityFailure(classes: missing) != nil, "mediaStatusMissingClass")
        for name in ["STMediaStatusDomainCameraCaptureAttribution", "STMediaStatusDomainMicrophoneRecordingAttribution",
                     "STMediaStatusDomainScreenCaptureAttribution"] {
            check(MediaStatusMonitor.compatibilityFailure(classes: { $0 == name ? nil : NSClassFromString($0) }) != nil,
                  "mediaStatusMissingWrapper.\(name)")
        }
        check(MobileTimerBridge.compatibilityFailure() == nil, "timersOn")
        check(MobileTimerBridge.compatibilityFailure(classes: missing) != nil, "timersMissingClass")
        check(MediaRemote.compatibilityFailure() == nil, "nowPlayingOn")
        check(MediaRemote.compatibilityFailure(symbols: { _, _ in nil }) != nil, "nowPlayingMissingSymbol")
        check(PackageGlyph.compatibilityFailure() == nil, "packagesOn")
        check(PackageGlyph.compatibilityFailure(classes: missing) != nil, "packagesMissingClass")
        check(PackageGlyph.resourceFailure(directory: "/nonexistent/golden-gate") != nil, "packageMissingResource")
        check(privateSymbolFailure() == nil, "privateSymbolsOn")
        check(privateSymbolFailure(classes: missing) != nil, "privateSymbolsMissingClass")
        check(SystemControls.brightnessFailure() == nil, "brightnessOn")
        check(SystemControls.brightnessFailure(symbols: { _, _ in nil }) != nil, "brightnessMissingSymbol")
        check(energyModeFailure() == nil, "energyModeOn")
        check(energyModeFailure(symbols: { _, _ in nil }) != nil, "energyModeMissingSymbol")
        check(voiceMemosStopFailure() == nil, "voiceMemosOn")
        check(voiceMemosStopFailure(classes: missing) != nil, "voiceMemosMissingClass")
        check(voiceMemosActionFailure(path: "/nonexistent/golden-gate") != nil, "voiceMemosMissingResource")
        check(LockScreenSpace.compatibilityFailure() == nil, "lockScreenOn")
        check(LockScreenSpace.compatibilityFailure(symbols: { _, _ in nil }) != nil, "lockScreenMissingSymbol")
        check(keylineBackdropFailure() == nil, "backdropOn")
        check(keylineBackdropFailure(classes: missing) != nil, "backdropMissingClass")
        check(LayerHostView.compatibilityFailure() == nil, "layerHostOn")
        check(LayerHostView.compatibilityFailure(classes: missing) != nil, "layerHostMissingClass")

        // A wrong encoding and a missing selector must be rejected before invocation.
        let cls: AnyClass = objc_allocateClassPair(NSObject.self, "GGIslandFeatureWrongMethods", 0)!
        let wrong: @convention(block) (AnyObject) -> Void = { _ in }
        class_addMethod(cls, NSSelectorFromString("contextId"), imp_implementationWithBlock(wrong), "v16@0:8")
        objc_registerClassPair(cls)
        check(ggMethodFailure(cls, "contextId", "I16@0:8")?.contains("wrong encoding") == true, "wrongEncoding")
        check(ggMethodFailure(cls, "missing", "@16@0:8")?.contains("missing selector") == true, "missingSelector")
        check(SystemControls.brightnessFailure() == nil && privateSymbolFailure() == nil,
              "classEncodingAndSymbolFailuresRemainIsolated")

        check(colorMatrixFailure() == nil, "colorMatrixOn")
        check(colorMatrixFailure(symbols: { _, _ in nil }) != nil, "colorMatrixMissingSymbol")
        check(colorMatrixLayoutFailure(size: 64, stride: 80, flags: 0x20003) != nil, "wrongLayout")
        check(colorMatrixLayoutFailure(size: 80, stride: 80, flags: 0x20003) == nil, "validLayout")
        check(MediaRemote.compatibilityFailure() == nil && LayerHostView.compatibilityFailure() == nil,
              "layoutAndResourceFailuresRemainIsolated")

        // Alter one real notification global's resolved value, leaving every other lookup intact.
        var wrongConstant: CFString = "GGIslandWrongNotification" as CFString
        withUnsafeMutablePointer(to: &wrongConstant) { pointer in
            let lookup: GGSymbolLookup = { handle, name in
                name == "MTTimerManagerTimersAdded" ? UnsafeMutableRawPointer(pointer) : ggLookupSymbol(handle, name)
            }
            check(MobileTimerBridge.compatibilityFailure(symbols: lookup)?.contains("wrong constant") == true,
                  "timerWrongConstant")
            check(MediaRemote.compatibilityFailure() == nil && energyModeFailure() == nil,
                  "constantFailureRemainsIsolated")
        }
        var wrongLevel: UInt32 = 399
        withUnsafeMutablePointer(to: &wrongLevel) { pointer in
            let lookup: GGSymbolLookup = { handle, name in
                name == "kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock" ? UnsafeMutableRawPointer(pointer) : ggLookupSymbol(handle, name)
            }
            check(LockScreenSpace.compatibilityFailure(symbols: lookup)?.contains("wrong lock-screen space level") == true,
                  "wrongLockLevel")
            check(MobileTimerBridge.compatibilityFailure() == nil && MediaRemote.compatibilityFailure() == nil,
                  "levelFailureRemainsIsolated")
        }

        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("gg-island-feature-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let actions = scratch.appendingPathComponent("extract.actionsdata")
        try! Data("{}".utf8).write(to: actions)
        check(voiceMemosActionFailure(path: actions.path) != nil, "voiceMemosMalformedResource")
        check(PackageGlyph.compatibilityFailure() == nil && privateSymbolFailure() == nil,
              "actionResourceFailureRemainsIsolated")
        for file in [PackageGlyph.File.playPause, .nextPrevious] {
            try! FileManager.default.copyItem(atPath: PackageGlyph.directory + file.rawValue,
                                              toPath: scratch.path + "/" + file.rawValue)
        }
        let caml = scratch.appendingPathComponent(PackageGlyph.File.playPause.rawValue + "/main.caml")
        try! Data("<caml/>".utf8).write(to: caml)
        check(PackageGlyph.resourceFailure(directory: scratch.path) != nil, "packageMalformedResource")
        let originalCAML = try! Data(contentsOf: URL(fileURLWithPath: PackageGlyph.directory + PackageGlyph.File.playPause.rawValue + "/main.caml"))
        let document = try! XMLDocument(data: originalCAML, options: [.nodeLoadExternalEntitiesNever])
        let playStates = try! document.nodes(forXPath: "//*[local-name()='LKState' and @name='play']")
        check(!playStates.isEmpty, "packageFaultRemovesActualState")
        for state in playStates { state.detach() }
        try! document.xmlData.write(to: caml)
        check(PackageGlyph.resourceFailure(directory: scratch.path) != nil, "packageMissingPlayStateWithLayerStillPresent")
        // Merely finding expected names in malformed text must not accept a package.
        try! Data(#"<broken name="play" name="pause" name="stop" name="origin" name="path-play-tint-shape" name="path-pause-tint-shape" name="stop-tint-bg""#.utf8).write(to: caml)
        check(PackageGlyph.resourceFailure(directory: scratch.path) != nil, "packageInvalidXMLWithExpectedNames")
        check(voiceMemosStopFailure() == nil && SystemControls.brightnessFailure() == nil,
              "packageResourceFailureRemainsIsolated")
        // Empty layers return nil for these dynamic collections; reject before KVC retargeting.
        check(PackageGlyph.dynamicArrays(CALayer()) == nil, "dynamicLayerMissingArraysRejected")
        check(PackageGlyph.dynamicArrays(UnsupportedPackageLayer()) == nil, "dynamicLayerWrongArraysRejected")
        check(PackageGlyph(.playPause) != nil && PackageGlyph(.nextPrevious) != nil, "dynamicPackageArraysSupported")

        check(RenderSurface.contextFailure(NSClassFromString("CAContext")) == nil, "clientContextOn")
        check(RenderSurface.contextFailure(nil)?.contains("missing class") == true, "clientContextMissingClass")
        check(RenderSurface.contextFailure(cls) != nil, "clientContextWrongShape")

        let home = scratch.appendingPathComponent("home").path
        setenv("GG_HOME", home, 1)
        RenderSurface.reportContextFailure("wrong encoding CAContext.contextId")
        let contextLog = (try? String(contentsOfFile: home + "/Library/Logs/GoldenGate/ggisland.log", encoding: .utf8)) ?? ""
        check(contextLog.contains("feature client-layer-host=off (wrong encoding CAContext.contextId)"), "clientContextReportsFailure")
        try? FileManager.default.removeItem(atPath: home + "/Library/Logs/GoldenGate/ggisland.log")
        ggFeatureLog("timers", nil)
        ggFeatureLog("timers", "missing class MTTimer")
        let log = try! String(contentsOfFile: home + "/Library/Logs/GoldenGate/ggisland.log", encoding: .utf8)
        let prefix = #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} \+0000 \["# + String(getpid()) + #"\] feature timers="#
        check(log.range(of: "^" + prefix + #"on \(checks passed\)\n"# + prefix + #"off \(missing class MTTimer\)\n$"#,
                        options: .regularExpression) != nil, "fullProducerLogRows")
        exit(failures == 0 ? 0 : 1)
    }
}
