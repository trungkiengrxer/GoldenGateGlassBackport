// Camera / microphone / screen recording activity for the island (RE-27-BEHAVIOR s22). 27.3 gets these
// as Live Activities; 26.6 has none, so they are read from SystemStatus.framework's media domain (the data behind the
// menu-bar recording indicators). ControlCenter 26.6 holds com.apple.systemstatus.domains = [media] [V]; a process
// without it gets no data.
import AppKit
import os

enum MediaActivity: Hashable {
    case screenRecording, av(AVActivityIcon)
}

func mediaExpansionAfterUpdate(_ expanded: MediaActivity?, activities: [MediaActivity]) -> MediaActivity? {
    guard let expanded else { return nil }
    if case .av = expanded { return activities.first { if case .av = $0 { return true }; return false } }
    return activities.contains(expanded) ? expanded : nil
}

struct MediaAttribution: Equatable {
    var bundleID: String
    var displayName: String
    var bundlePath: String?
}

struct AVApplication: Equatable, Identifiable {
    var attribution: MediaAttribution
    var camera = false
    var microphone = false
    var id: String { attribution.bundleID }
}

/// One identity per application even when multiple devices attribute both sensors to it.
func avApplications(camera: [MediaAttribution], microphone: [MediaAttribution]) -> [AVApplication] {
    var apps: [String: AVApplication] = [:]
    for attribution in camera {
        var app = apps[attribution.bundleID] ?? AVApplication(attribution: attribution)
        app.camera = true
        apps[attribution.bundleID] = app
    }
    for attribution in microphone {
        var app = apps[attribution.bundleID] ?? AVApplication(attribution: attribution)
        app.microphone = true
        apps[attribution.bundleID] = app
    }
    return apps.values.sorted { $0.id < $1.id }
}

/// 26.6 AVFoundation modes: standard 0, wide spectrum 1, voice isolation 2; hidden modes have no UI.
func visibleMicrophoneModes(supported: [Int], hidden: [Int], voiceProcessingBypassed: Bool = false,
                            modulesAllowed: Bool = true) -> Set<Int> {
    guard modulesAllowed, !voiceProcessingBypassed, !Set(supported).intersection([0, 1, 2]).isEmpty else { return [] }
    // Native AppMicModes shows every non-hidden mode, including disabled unsupported choices (0x10019e912...eA1a).
    return Set([0, 1, 2]).subtracting(hidden)
}

/// The same NSArray<NSNumber *> getters used by ControlCenter 26.6 (0x10019e430, 0x10019e7bb).
enum MicrophoneModes {
    private typealias Read = @convention(c) (NSString) -> Unmanaged<NSArray>?
    private typealias IsBypassed = @convention(c) (NSString) -> Bool
    private static let handle = dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY)
    static func compatibilityFailure(symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        ggSymbolsFailure(handle, ["AVControlCenterMicrophoneModesModuleGetSupportedMicrophoneModesForBundleID",
                                  "AVControlCenterMicrophoneModesModuleGetHiddenMicrophoneModesForBundleID",
                                  "AVControlCenterMicrophoneModesModuleIsVoiceProcessingBypassedForBundleID",
                                  "AVControlCenterModulesShouldBeShownForBundleID"], symbols: symbols)
    }
    static func supportsActivity(bundleID: String) -> Bool {
        guard let handle,
              let supported = dlsym(handle, "AVControlCenterMicrophoneModesModuleGetSupportedMicrophoneModesForBundleID"),
              let hidden = dlsym(handle, "AVControlCenterMicrophoneModesModuleGetHiddenMicrophoneModesForBundleID"),
              let bypassed = dlsym(handle, "AVControlCenterMicrophoneModesModuleIsVoiceProcessingBypassedForBundleID"),
              let allowed = dlsym(handle, "AVControlCenterModulesShouldBeShownForBundleID"),
              unsafeBitCast(allowed, to: IsBypassed.self)(bundleID as NSString) else { return false }
        let s = unsafeBitCast(supported, to: Read.self)(bundleID as NSString)?.takeUnretainedValue() as? [NSNumber] ?? []
        let h = unsafeBitCast(hidden, to: Read.self)(bundleID as NSString)?.takeUnretainedValue() as? [NSNumber] ?? []
        return !visibleMicrophoneModes(supported: s.map(\.intValue), hidden: h.map(\.intValue),
                                       voiceProcessingBypassed: unsafeBitCast(bypassed, to: IsBypassed.self)(bundleID as NSString)).isEmpty
    }
    static var changeNotifications: [Notification.Name] {
        ["AVControlCenterMicrophoneModesModuleSupportedMicrophoneModesDidChangeNotification",
         "AVControlCenterMicrophoneModesModuleHiddenMicrophoneModesDidChangeNotification",
         "AVControlCenterMicrophoneModesModuleVoiceProcessingBypassedDidChangeNotification"].compactMap { symbol in
            guard let handle, let p = dlsym(handle, symbol) else { return nil }
            return Notification.Name(p.load(as: NSString.self) as String)
        }
    }
}

/// System bundles whose ScreenStatus screenCaptureAttribution represents macOS Screen Recording.
private let screenRecordingSystemBundles: Set<String> = ["com.apple.screencaptureui", "com.apple.systemuiserver"]

/// Attributed apps produce screen recording and one AV module (camera icon wins).
/// Opt-in client surfaces replace only their own microphone activity, never the privacy indicator.
func mediaActivities(camera: [String], mic: [String], screen: [String],
                     replacingMicrophoneBundles: Set<String> = [], sharing: Bool = false) -> [MediaActivity] {
    let otherMic = mic.filter { !replacingMicrophoneBundles.contains($0) }
    return (screen.contains(where: { screenRecordingSystemBundles.contains($0) }) ? [.screenRecording] : [])
        + (AVActivityIcon.current(camera: !camera.isEmpty, mic: !otherMic.isEmpty, sharing: sharing).map { [.av($0)] } ?? [])
}

/// Privacy indicator kinds (the WindowServer dot, RE 22.11): every attributed app counts.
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
    private(set) var cameraBundles: [String] = []
    private(set) var microphoneBundles: [String] = []
    private(set) var screenBundles: [String] = []
    private(set) var sharingBundles: [String] = []
    private(set) var hasSharingActivity = false
    private var nativeApplications: [AVAppState]?
    private var observers: [NSObjectProtocol] = []
    private let domain: NSObject
    private let log = Logger(subsystem: "com.goldengate.island", category: "media")
    private var lastSummary = ""
    private var systemUIServerConfirmed = false
    private var systemUIServerDebounce: DispatchWorkItem?
    static let systemUIServerRecordingDelay: TimeInterval = 0.25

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
        if let failure = MicrophoneModes.compatibilityFailure() {
            log.notice("Mic Modes unavailable; microphone keeps privacy dot only: \(failure, privacy: .public)")
        }
        for name in MicrophoneModes.changeNotifications {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
        refresh()
    }

    deinit {
        systemUIServerDebounce?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func refresh() { update(domain.value(forKey: "data") as AnyObject?) }

    func useNativeApplications(_ apps: [AVAppState]) {
        guard nativeApplications != apps else { return }
        nativeApplications = apps
        refresh()
    }

    private func update(_ data: AnyObject?) {
        let cameraApps = Self.attributions(data, "cameraAttributions"), micApps = Self.attributions(data, "microphoneAttributions")
        let camera = cameraApps.map(\.bundleID), mic = micApps.map(\.bundleID)
        let screen = Self.attributions(data, "screenCaptureAttributions").map(\.bundleID)
        let audio = Self.attributions(data, "systemAudioRecordingAttributions").map(\.bundleID)
        let summary = "camera=\(camera) mic=\(mic) screen=\(screen) audio=\(audio)"
        if summary != lastSummary {
            lastSummary = summary
            log.notice("media status \(summary, privacy: .public)")
        }
        let hasUI = screen.contains("com.apple.screencaptureui")
        let hasSys = screen.contains("com.apple.systemuiserver")
        if !hasSys {
            systemUIServerDebounce?.cancel()
            systemUIServerDebounce = nil
            systemUIServerConfirmed = false
        } else if hasUI {
            systemUIServerDebounce?.cancel()
            systemUIServerDebounce = nil
            systemUIServerConfirmed = true
        } else if !systemUIServerConfirmed, systemUIServerDebounce == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.systemUIServerConfirmed = true
                self.systemUIServerDebounce = nil
                self.refresh()
            }
            systemUIServerDebounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.systemUIServerRecordingDelay, execute: work)
        }
        let effectiveScreen = screen.filter { $0 != "com.apple.systemuiserver" || systemUIServerConfirmed }
        // Eligibility comes from AVFoundation, independently of the unfiltered privacy attributions.
        let micWithModes = Self.microphoneBundlesWithModes(mic: mic, nativeApplications: nativeApplications)
        let sharing = (nativeApplications ?? []).filter { !$0.streams.isEmpty || $0.isSharingViaLegacyAPI }.map(\.id).sorted()
        cameraBundles = camera
        microphoneBundles = micWithModes
        screenBundles = effectiveScreen
        sharingBundles = sharing
        hasSharingActivity = !sharing.isEmpty
        onChange?(mediaActivities(camera: camera, mic: micWithModes, screen: effectiveScreen, sharing: hasSharingActivity),
                  privacyKinds(camera: camera, mic: mic, screen: screen, systemAudio: audio))
    }

    static func microphoneBundlesWithModes(
        mic: [String],
        nativeApplications: [AVAppState]?,
        supportsActivity: (String) -> Bool = MicrophoneModes.supportsActivity(bundleID:)
    ) -> [String] {
        let activeMic = Set(mic)
        guard !activeMic.isEmpty else { return [] }
        guard let apps = nativeApplications else {
            return activeMic.filter(supportsActivity).sorted()
        }
        let nativeByID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return activeMic.filter { id in
            if let app = nativeByID[id] {
                return app.usesMicrophone && app.microphone?.modes.isEmpty == false
            }
            return supportsActivity(id)
        }.sorted()
    }

    /// Read identity and user-visible names from the same SystemStatus snapshot as the privacy dots.
    static func attributions(_ data: AnyObject?, _ key: String) -> [MediaAttribution] {
        guard let d = data as? NSObject, d.responds(to: NSSelectorFromString(key)) else { return [] }
        let v = d.value(forKey: key)
        let items = (v as? NSArray as? [NSObject]) ?? ((v as? NSSet)?.allObjects as? [NSObject]) ?? []
        return items.enumerated().map { index, a in
            let entity = get(get(a, "activityAttribution") ?? a, "attributedEntity")
            let id = (get(entity, "bundleIdentifier") as? String).flatMap { $0.isEmpty ? nil : $0 }
            let path = (get(entity, "bundlePath") as? String).flatMap { $0.isEmpty ? nil : $0 }
            let name = [get(entity, "localizedDisplayName") as? String,
                        get(entity, "localizedExecutableDisplayName") as? String].compactMap { $0 }.first { !$0.isEmpty }
                ?? path.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? id ?? "Unknown application"
            // Missing identity must never remove a real sensor attribution or its privacy dot.
            return MediaAttribution(bundleID: id ?? path ?? "unattributed:\(key):\(index)", displayName: name, bundlePath: path)
        }
    }

    private static func get(_ o: NSObject?, _ key: String) -> NSObject? {
        guard let o, ggMethodFailure(type(of: o), key, "@16@0:8") == nil else { return nil }
        return o.value(forKey: key) as? NSObject
    }
}
