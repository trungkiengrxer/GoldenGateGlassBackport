// Camera / microphone / screen recording / Voice Memos activity for the island (RE-27-BEHAVIOR s22). 27.3 gets these
// as Live Activities; 26.6 has none, so they are read from SystemStatus.framework's media domain (the data behind the
// menu-bar recording indicators). ControlCenter 26.6 holds com.apple.systemstatus.domains = [media] [V]; a process
// without it gets no data.
import Foundation
import os

enum MediaActivity: Hashable {
    case screenRecording, voiceMemos, av(AVActivityIcon)
}

/// Bundle ids of the attributed apps per kind -> the activities, screen recording > Voice Memos > AV module [I order].
/// Camera and mic of other apps make one AV module (camera icon wins).
func mediaActivities(camera: [String], mic: [String], screen: [String]) -> [MediaActivity] {
    let vm = "com.apple.VoiceMemos", otherMic = mic.filter { $0 != vm }
    return (screen.contains("com.apple.screencaptureui") ? [.screenRecording] : [])
        + (mic.contains(vm) ? [.voiceMemos] : [])
        + (AVActivityIcon.current(camera: !camera.isEmpty, mic: !otherMic.isEmpty).map { [.av($0)] } ?? [])
}

/// Privacy indicator kinds (the WindowServer dot, RE 22.11): any attributed app, Voice Memos and screen capture included.
func privacyKinds(camera: [String], mic: [String], screen: [String], systemAudio: [String]) -> Set<PrivacyIndicatorKind> {
    var k = Set<PrivacyIndicatorKind>()
    if !camera.isEmpty { k.insert(.camera) }
    if !mic.isEmpty { k.insert(.microphone) }
    if !screen.isEmpty { k.insert(.screenRecording) }
    if !systemAudio.isEmpty { k.insert(.systemAudio) }
    return k
}

/// The activity shown alone (highest priority).
func mediaActivity(camera: [String], mic: [String], screen: [String]) -> MediaActivity? {
    mediaActivities(camera: camera, mic: mic, screen: screen).first
}

/// Split (mitosis, RE 22.8): the first two elements as (primary, adjunct), only when both have a minimal view.
func splitPair<T>(_ elements: [T], hasMinimal: (T) -> Bool) -> (T, T)? {
    guard elements.count >= 2, hasMinimal(elements[0]), hasMinimal(elements[1]) else { return nil }
    return (elements[0], elements[1])
}

/// Calls onChange on the main queue with the current activities (empty when none). Private API reached through the ObjC
/// runtime; every selector is checked with responds(to:) first so a renamed key cannot raise inside ControlCenter.
final class MediaStatusMonitor {
    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString) -> String? {
        guard dlopen("/System/Library/PrivateFrameworks/SystemStatus.framework/SystemStatus", RTLD_LAZY) != nil else {
            return "SystemStatus unavailable"
        }
        guard let base = classes("STStatusDomain"), let domain = classes("STMediaStatusDomain") else {
            return "missing class STStatusDomain or STMediaStatusDomain"
        }
        var parent: AnyClass? = domain
        while let current = parent, current !== base { parent = class_getSuperclass(current) }
        guard parent != nil else { return "STMediaStatusDomain is not STStatusDomain" }
        // island.tsv I04 STStatusDomain, STMediaStatusDomainData and attribution/entity rows 243-267, 287.
        for (name, methods) in [
            ("STMediaStatusDomain", [("init", "@16@0:8"), ("data", "@16@0:8"), ("observeDataWithBlock:", "v24@0:8@?16")]),
            ("STMediaStatusDomainData", ["cameraAttributions", "microphoneAttributions", "screenCaptureAttributions", "systemAudioRecordingAttributions"].map { ($0, "@16@0:8") }),
            ("STMediaStatusDomainCameraCaptureAttribution", [("activityAttribution", "@16@0:8")]),
            ("STMediaStatusDomainMicrophoneRecordingAttribution", [("activityAttribution", "@16@0:8")]),
            ("STMediaStatusDomainScreenCaptureAttribution", [("activityAttribution", "@16@0:8")]),
            ("STActivityAttribution", [("attributedEntity", "@16@0:8")]),
            ("STAttributedEntity", [("bundleIdentifier", "@16@0:8"), ("bundlePath", "@16@0:8")])
        ] {
            if let failure = ggMethodsFailure(classes(name), methods) { return failure }
        }
        return nil
    }
    var onChange: (([MediaActivity], Set<PrivacyIndicatorKind>) -> Void)?
    private let domain: NSObject
    private let log = Logger(subsystem: "com.goldengate.island", category: "media")
    private var lastSummary = ""

    init?() {
        guard Self.compatibilityFailure() == nil,
              let cls = NSClassFromString("STMediaStatusDomain") as? NSObject.Type else { return nil }
        domain = cls.init()
        let observe = NSSelectorFromString("observeDataWithBlock:")
        guard domain.responds(to: observe) else { return nil }
        let block: @convention(block) (AnyObject?) -> Void = { [weak self] data in
            DispatchQueue.main.async { self?.update(data) }
        }
        domain.perform(observe, with: unsafeBitCast(block, to: AnyObject.self))
        if domain.responds(to: NSSelectorFromString("data")) { update(domain.value(forKey: "data") as AnyObject?) }
    }

    private func update(_ data: AnyObject?) {
        let camera = Self.bundleIDs(data, "cameraAttributions"), mic = Self.bundleIDs(data, "microphoneAttributions")
        let screen = Self.bundleIDs(data, "screenCaptureAttributions"), audio = Self.bundleIDs(data, "systemAudioRecordingAttributions")
        // Every change (26.6 Voice Memos recording seen 2026-11-23: mic=["com.apple.VoiceMemos"] for the 6 s of recording).
        let summary = "camera=\(camera) mic=\(mic) screen=\(screen) audio=\(audio)"
        if summary != lastSummary {
            lastSummary = summary
            log.notice("media status \(summary, privacy: .public)")
        }
        // 27.3 builds the AV module for mic only with mic modes (AudioVideoController.AppInfo, sub_10036e1c0); CoreSpeech
        // (Siri, dictation) gets the dot alone (RE 22.15). ponytail: [I] 26.6 has no per-app mic modes, apps only stands in.
        let micApps = Self.bundleIDs(data, "microphoneAttributions", appsOnly: true)
        onChange?(mediaActivities(camera: camera, mic: micApps, screen: screen),
                  privacyKinds(camera: camera, mic: mic, screen: screen, systemAudio: audio))
    }

    /// data.<key> is a collection of attributions; each -> activityAttribution -> attributedEntity -> bundleIdentifier.
    /// appsOnly keeps entities whose bundlePath is an .app.
    private static func bundleIDs(_ data: AnyObject?, _ key: String, appsOnly: Bool = false) -> [String] {
        guard let d = data as? NSObject, d.responds(to: NSSelectorFromString(key)) else { return [] }
        let v = d.value(forKey: key)
        let items = (v as? NSArray as? [NSObject]) ?? ((v as? NSSet)?.allObjects as? [NSObject]) ?? []
        return items.compactMap { a in
            let entity = get(get(a, "activityAttribution") ?? a, "attributedEntity")
            if appsOnly, (get(entity, "bundlePath") as? String)?.hasSuffix(".app") != true { return nil }
            return get(entity, "bundleIdentifier") as? String
        }
    }

    private static func get(_ o: NSObject?, _ key: String) -> NSObject? {
        guard let o, ggMethodFailure(type(of: o), key, "@16@0:8") == nil else { return nil }
        return o.value(forKey: key) as? NSObject
    }
}
