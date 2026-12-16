// 27.3 AV presentation backed by the running 26.6 controllers, without executable offsets.
import AppKit
import AVFoundation
import os

enum AVMicrophoneMode: Int, CaseIterable {
    case standard = 0, voiceIsolation = 2, wideSpectrum = 1
    var title: String {
        switch self { case .standard: return "Standard"; case .voiceIsolation: return "Voice Isolation"; case .wideSpectrum: return "Wide Spectrum" }
    }
    var symbol: String {
        switch self { case .standard: return "mic.fill"; case .voiceIsolation: return "person.wave.2.fill"; case .wideSpectrum: return "waveform.and.mic" }
    }
}

enum AVVideoEffect: String, CaseIterable {
    case centerStage, portrait, studioLight, ringLight, gestures, backgroundReplacement
    var constant: String {
        switch self {
        case .centerStage: return "AVControlCenterVideoEffectCenterStage"
        case .portrait: return "AVControlCenterVideoEffectBackgroundBlur"
        case .studioLight: return "AVControlCenterVideoEffectStudioLighting"
        case .ringLight: return "AVControlCenterVideoEffectRingLight"
        case .gestures: return "AVControlCenterVideoEffectGestures"
        case .backgroundReplacement: return "AVControlCenterVideoEffectBackgroundReplacement"
        }
    }
    var title: String {
        switch self {
        case .centerStage: return "Center Stage"; case .portrait: return "Portrait"; case .studioLight: return "Studio Light"
        case .ringLight: return "Edge Light"; case .gestures: return "Reactions"; case .backgroundReplacement: return "Background"
        }
    }
    var symbol: String {
        switch self {
        case .centerStage: return "person.crop.rectangle"; case .portrait: return "person.crop.circle"
        case .studioLight: return "lightbulb.max.fill"; case .ringLight: return "circle.square"
        case .gestures: return "hand.raised.fill"; case .backgroundReplacement: return "person.and.background.dotted"
        }
    }
}

struct AVEffectState: Equatable {
    var effect: AVVideoEffect
    var enabled: Bool
    var available: Bool
    var intensity: Double?
    var intensityRange: ClosedRange<Double>?
}

struct AVCameraState: Equatable, Identifiable {
    var id: String
    var name: String
    var aspectRatio: CGFloat
    var frameSenderID: String?
    var effects: [AVEffectState]
    var capturePIDs: Set<Int32> = []
}

struct AVMicrophoneState: Equatable {
    var modes: [AVMicrophoneMode]
    var unsupported: Set<AVMicrophoneMode>
    var selected: AVMicrophoneMode
}

struct AVAppState: Equatable, Identifiable {
    var id: String
    var name: String
    var cameras: [AVCameraState]
    var microphone: AVMicrophoneState?
    var usesMicrophone = false
    var streams: [AVSharedStream] = []
    var isSharingViaLegacyAPI = false
    var tabs: [AVTab] {
        (cameras.contains { !$0.effects.isEmpty } ? [.videoEffects] : [])
            + (microphone?.modes.isEmpty == false ? [.microphone] : [])
    }
}

enum AVTab: Hashable { case videoEffects, microphone }

struct AVPresentation: Equatable {
    private(set) var applications: [AVAppState] = []
    private(set) var selectedAppID: String?
    private(set) var selectedTab: AVTab?
    private(set) var detailsVisible = false
    private(set) var selectedStreamID: String?
    var selectedApp: AVAppState? { applications.first { $0.id == selectedAppID } }
    var selectedStream: AVSharedStream? { selectedApp?.streams.first { $0.id == selectedStreamID } }

    mutating func update(_ apps: [AVAppState]) {
        let previousID = selectedAppID
        applications = apps
        if !apps.contains(where: { $0.id == selectedAppID }) { selectedAppID = apps.first?.id }
        let tabs = selectedApp?.tabs ?? []
        if !tabs.contains(where: { $0 == selectedTab }) { selectedTab = tabs.first }
        // 27.3 TabViewVisibility: camera previews start with tab detail hidden (0x10037a264).
        if previousID != selectedAppID || selectedApp?.cameras.isEmpty == true {
            detailsVisible = selectedApp?.cameras.isEmpty != false
        }
        if selectedAppID == nil { detailsVisible = false }
        if selectedStream == nil { selectedStreamID = selectedApp?.streams.first?.id }
    }
    mutating func selectApp(_ id: String) {
        guard applications.contains(where: { $0.id == id }), selectedAppID != id else { return }
        selectedAppID = id
        selectedTab = selectedApp?.tabs.first
        detailsVisible = selectedApp?.cameras.isEmpty != false
        selectedStreamID = selectedApp?.streams.first?.id
    }
    mutating func selectStream(_ id: String) {
        if selectedApp?.streams.contains(where: { $0.id == id }) == true { selectedStreamID = id }
    }
    mutating func selectTab(_ tab: AVTab) {
        guard selectedApp?.tabs.contains(tab) == true else { return }
        selectedTab = tab
    }
    mutating func toggleDetails() { if selectedTab != nil { detailsVisible.toggle() } }
}

enum NativeAVSnapshot {
    static func unwrapped(_ value: Any?) -> Any? {
        guard let value else { return nil }
        let mirror = Mirror(reflecting: value)
        return mirror.displayStyle == .optional ? mirror.children.first?.value : value
    }
    static func field(_ value: Any, _ name: String) -> Any? {
        var mirror: Mirror? = Mirror(reflecting: value)
        while let m = mirror {
            if let child = m.children.first(where: { $0.label == name }) { return unwrapped(child.value) }
            mirror = m.superclassMirror
        }
        return nil
    }
    static func elements(_ value: Any?) -> [Any] {
        guard let value = unwrapped(value) else { return [] }
        let m = Mirror(reflecting: value)
        guard m.displayStyle == .collection || m.displayStyle == .set else { return [] }
        return m.children.map(\.value)
    }
    static func values(_ value: Any?) -> [Any] {
        guard let value, Mirror(reflecting: value).displayStyle == .dictionary else { return [] }
        return Mirror(reflecting: value).children.compactMap { field($0.value, "value") }
    }
    static func identity(_ value: Any) -> String? {
        // Native BundleIdentifier is CustomStringConvertible and CustomReflectable.
        let id = (value as? String) ?? (value as? CustomStringConvertible)?.description
        guard let id, id.contains("."), !id.contains(" "), !id.contains("(") else { return nil }
        return id
    }
    private static func mode(_ value: Any) -> AVMicrophoneMode? {
        switch String(describing: value) {
        case "standard": return .standard
        case "voiceIsolation": return .voiceIsolation
        case "wideSpectrum": return .wideSpectrum
        default: return nil
        }
    }
    private static func videoEffect(_ value: Any) -> AVVideoEffect? {
        let name = String(describing: value)
        // Native VideoEffect.description uses "background" (27.3 0x100342a20).
        return name == "background" ? .backgroundReplacement : AVVideoEffect(rawValue: name)
    }
    static func decodeCamera(_ value: Any, bundleID: String, senders: [String: String]) -> AVCameraState? {
        guard let id = field(value, "id") as? String, !id.isEmpty,
              let name = field(value, "name") as? String else { return nil }
        let effects = elements(field(value, "appEffects")).first { (field($0, "bundleIDs") as? Set<String>)?.contains(bundleID) == true }
        let enabled = Set(elements(effects.flatMap { field($0, "enabledEffects") }).compactMap(videoEffect))
        let unavailable = Set(elements(effects.flatMap { field($0, "unavailableEffects") }).compactMap(videoEffect))
        let adjustable = Set(elements(field(value, "adjustableEffects")).compactMap(videoEffect))
        let intensities = effects.flatMap { field($0, "effectIntensities") }
        let decoded = elements(field(value, "supportedEffects")).compactMap { native -> AVEffectState? in
            guard let effect = videoEffect(native) else { return nil }
            let intensity = intensities.flatMap { dictionary in
                Mirror(reflecting: dictionary).children.first { entry in
                    field(entry.value, "key").flatMap(videoEffect) == effect
                }.flatMap { field($0.value, "value") }
            }
            let current = intensity.flatMap { field($0, "current") as? Double }
            let low = intensity.flatMap { field($0, "min") as? Double }, high = intensity.flatMap { field($0, "max") as? Double }
            let range: ClosedRange<Double>?
            if adjustable.contains(effect), let low, let high, low.isFinite, high.isFinite, low < high { range = low...high }
            else { range = nil }
            return AVEffectState(effect: effect, enabled: enabled.contains(effect), available: effects != nil && !unavailable.contains(effect),
                                 intensity: current?.isFinite == true ? current : nil, intensityRange: range)
        }
        let ratio = field(value, "aspectRatio") as? CGFloat ?? 4 / 3
        return AVCameraState(id: id, name: name, aspectRatio: ratio.isFinite && ratio > 0 ? ratio : 4 / 3,
                             frameSenderID: senders[id], effects: decoded)
    }
    static func decodeApplications(_ values: [Any]) -> [AVAppState] {
        var result: [AVAppState] = []
        var seen = Set<String>()
        for value in values {
            guard let nativeID = field(value, "bundleID"), let id = identity(nativeID), seen.insert(id).inserted else { continue }
            let senders = field(value, "frameSenders") as? [String: String] ?? [:]
            let cameras = elements(field(value, "cameras")).compactMap { decodeCamera($0, bundleID: id, senders: senders) }
            let mic = field(value, "microphone")
            let microphone: AVMicrophoneState? = mic.flatMap { mic in
                guard let selected = field(mic, "activeMode").flatMap(mode) else { return nil }
                let modes = elements(field(mic, "modes")).compactMap(mode)
                let unsupported = Set(elements(field(mic, "unsupportedModes")).compactMap { field($0, "micMode").flatMap(mode) })
                return AVMicrophoneState(modes: modes, unsupported: unsupported, selected: selected)
            }
            let streams = NativeSharingSnapshot.decode(elements(field(value, "sharedContentStreams")), bundleID: id, pickerInfo: field(value, "pickerInfo"))
            let legacy = field(value, "isSharingViaLegacyAPI") as? Bool ?? false
            guard !cameras.isEmpty || mic != nil || !streams.isEmpty || legacy else { continue }
            result.append(AVAppState(id: id, name: field(value, "displayName") as? String ?? id,
                                     cameras: cameras, microphone: microphone, usesMicrophone: mic != nil,
                                     streams: streams, isSharingViaLegacyAPI: legacy))
        }
        return result
    }

    /// 26.6 excludes cameras with no effects from moduleApplications; 27.3 can still show their preview.
    static func addingSensors(_ apps: [AVAppState], cameras: [Any], cameraAttributions: [Any], microphoneAttributions: [Any]) -> [AVAppState] {
        var result = apps
        for (attributions, isCamera) in [(cameraAttributions, true), (microphoneAttributions, false)] {
            for attribution in attributions {
                guard let id = field(attribution, "bundleIdentifier") as? String, !id.isEmpty,
                      let name = field(attribution, "displayName") as? String else { continue }
                let index: Int
                if let existing = result.firstIndex(where: { $0.id == id }) { index = existing }
                else { index = result.count; result.append(AVAppState(id: id, name: name, cameras: [], microphone: nil)) }
                if isCamera {
                    let ids = field(attribution, "sensorIdentifiers") as? Set<String> ?? []
                    let matched = cameras.filter { camera in
                        let cameraID = field(camera, "id") as? String ?? ""
                        if !ids.isEmpty { return ids.contains(cameraID) }
                        return elements(field(camera, "appEffects")).contains {
                            (field($0, "bundleIDs") as? Set<String>)?.contains(id) == true
                        }
                    }.compactMap { decodeCamera($0, bundleID: id, senders: [:]) }
                    let pid = capturePID(attribution)
                    for var camera in matched {
                        if let pid { camera.capturePIDs.insert(pid) }
                        if let existing = result[index].cameras.firstIndex(where: { $0.id == camera.id }) {
                            result[index].cameras[existing].capturePIDs.formUnion(camera.capturePIDs)
                        } else { result[index].cameras.append(camera) }
                    }
                } else { result[index].usesMicrophone = true }
            }
        }
        return result.sorted { $0.id < $1.id }
    }
    private static func capturePID(_ attribution: Any) -> Int32? {
        guard let identity = field(attribution, "executableIdentity") as? NSObject,
              let ivar = class_getInstanceVariable(type(of: identity), "_bsAuditToken"),
              let encoding = ivar_getTypeEncoding(ivar), String(cString: encoding) == "@\"BSAuditToken\"",
              let token = object_getIvar(identity, ivar) as? NSObject,
              ggMethodFailure(type(of: token), "pid", "i16@0:8") == nil,
              let pid = token.value(forKey: "pid") as? Int32, pid > 0 else { return nil }
        return pid
    }
}

/// Copy collections on their owning serial queues; never retain a Mirror across a native mutation.
final class NativeAVSource {
    private var refreshing = false
    private var pendingRefresh: (([AVAppState]) -> Void)?
    private(set) var failure: String?
    func refresh(_ completion: @escaping ([AVAppState]) -> Void) {
        guard !refreshing else { pendingRefresh = completion; return }
        guard let delegate = NSApp?.delegate,
              let center = NativeAVSnapshot.field(delegate, "controlCenter"),
              let module = NativeAVSnapshot.field(center, "audioVideo"),
              let controller = NativeAVSnapshot.field(module, "controller"),
              String(reflecting: type(of: controller)) == "ControlCenterApp.AudioVideoController",
              let queue = NativeAVSnapshot.field(controller, "queue") as? DispatchQueue,
              let environment = NativeAVSnapshot.field(controller, "environment"),
              let video = NativeAVSnapshot.field(environment, "videoEffectsController"),
              let videoQueue = NativeAVSnapshot.field(video, "queue") as? DispatchQueue,
              let sensors = NativeAVSnapshot.field(environment, "sensorIndicatorsController"),
              let sensorQueue = NativeAVSnapshot.field(sensors, "queue") as? DispatchQueue else {
            failure = "native AV controller schema unavailable"
            completion([])
            return
        }
        refreshing = true
        queue.async {
            let apps = NativeAVSnapshot.decodeApplications(NativeAVSnapshot.values(NativeAVSnapshot.field(controller, "applications")))
            videoQueue.async {
                let cameras = NativeAVSnapshot.elements(NativeAVSnapshot.field(video, "cameras"))
                sensorQueue.async {
                    let state = NativeAVSnapshot.field(sensors, "_attributions")
                    let camera = NativeAVSnapshot.elements(state.flatMap { NativeAVSnapshot.field($0, "activeCamera") })
                    let mic = NativeAVSnapshot.elements(state.flatMap { NativeAVSnapshot.field($0, "activeMic") })
                    let result = NativeAVSnapshot.addingSensors(apps, cameras: cameras, cameraAttributions: camera, microphoneAttributions: mic)
                    DispatchQueue.main.async {
                        self.failure = nil
                        completion(AVScreenSharingControls.refresh(result))
                        self.refreshing = false
                        if let pending = self.pendingRefresh {
                            self.pendingRefresh = nil
                            self.refresh(pending)
                        }
                    }
                }
            }
        }
    }
}

enum AVSystemControls {
    private static let handle = dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY)
    static func setMicrophone(_ mode: AVMicrophoneMode, bundleID: String) -> Bool {
        typealias SetMode = @convention(c) (Int, NSString) -> Bool
        guard let handle, let p = dlsym(handle, "AVControlCenterMicrophoneModesModuleSetMicrophoneModeForBundleID") else { return false }
        return unsafeBitCast(p, to: SetMode.self)(mode.rawValue, bundleID as NSString)
    }
    static func setEffect(_ effect: AVVideoEffect, enabled: Bool, bundleID: String) -> Bool {
        typealias SetEffect = @convention(c) (NSString, Bool, NSString) -> Void
        guard let handle, let p = dlsym(handle, "AVControlCenterVideoEffectsModuleSetEffectEnabledForBundleID"),
              let constant = dlsym(handle, effect.constant) else { return false }
        unsafeBitCast(p, to: SetEffect.self)(constant.load(as: NSString.self), enabled, bundleID as NSString)
        return true
    }
    static func setIntensity(_ effect: AVVideoEffect, value: Double, bundleID: String) -> Bool {
        typealias SetIntensity = @convention(c) (NSString, Float, NSString) -> Void
        guard value.isFinite, let handle, let p = dlsym(handle, "AVControlCenterVideoEffectsModuleSetEffectIntensityForBundleID"),
              let constant = dlsym(handle, effect.constant) else { return false }
        unsafeBitCast(p, to: SetIntensity.self)(constant.load(as: NSString.self), Float(value), bundleID as NSString)
        return true
    }
}
