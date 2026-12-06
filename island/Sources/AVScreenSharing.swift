import AppKit
import SwiftUI
import ScreenCaptureKit

enum AVSharedContent: Equatable {
    case display(UInt32), windows([UInt32]), applications([String]), unknown
    var title: String {
        switch self {
        case .display(let id): return NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }?.localizedName ?? "Screen"
        case .windows(let ids): return ids.count == 1 ? "Window" : "\(ids.count) Windows"
        case .applications(let ids): return ids.count == 1 ? "Application" : "\(ids.count) Applications"
        case .unknown: return "Shared Content"
        }
    }
}

enum AVStreamAction: Hashable { case stop, change, addWindows
    var title: String {
        switch self {
        case .stop: return "Stop Sharing"
        case .change: return "Change Screen"
        case .addWindows: return "Add Windows"
        }
    }
}

struct AVSharedStream: Equatable, Identifiable {
    var id: String
    var nativeID: Int
    var bundleID: String
    var aspectRatio: CGFloat
    var content: AVSharedContent
    var actions: Set<AVStreamAction> = [.stop]
    var items: [String] = []
}

enum NativeSharingSnapshot {
    static func decode(_ values: [Any], bundleID: String, pickerInfo: Any?) -> [AVSharedStream] {
        let picker = pickerInfo.flatMap { NativeAVSnapshot.field($0, "picker") }
        let defaults = picker.flatMap { NativeAVSnapshot.field($0, "defaultConfiguration") }
        let custom = picker.flatMap { NativeAVSnapshot.field($0, "customConfigurations") }
        var seen = Set<String>()
        return values.compactMap { value in
            guard let id = NativeAVSnapshot.field(value, "frameworkID") as? String, !id.isEmpty,
                  let nativeID = NativeAVSnapshot.field(value, "id") as? Int,
                  let owner = NativeAVSnapshot.field(value, "bundleID").flatMap(NativeAVSnapshot.identity),
                  owner == bundleID, seen.insert(id).inserted else { return nil }
            let ratio = NativeAVSnapshot.field(value, "aspectRatio") as? CGFloat ?? 16 / 9
            let content = NativeAVSnapshot.field(value, "selection").map(decodeSelection) ?? .unknown
            let config = custom.flatMap { dictionary in
                Mirror(reflecting: dictionary).children.first { NativeAVSnapshot.field($0.value, "key") as? Int == nativeID }
                    .flatMap { NativeAVSnapshot.field($0.value, "value") }
            } ?? defaults
            var actions: Set<AVStreamAction> = [.stop]
            if config.flatMap({ NativeAVSnapshot.field($0, "allowsRepicking") as? Bool }) == true,
               let modes = config.flatMap({ NativeAVSnapshot.field($0, "allowedModes") as? SCContentSharingPickerMode }) {
                if case .display = content, modes.contains(.singleDisplay) { actions.insert(.change) }
                if case .windows = content, modes.contains(.multipleWindows) { actions.insert(.addWindows) }
            }
            return AVSharedStream(id: id, nativeID: nativeID, bundleID: owner,
                                  aspectRatio: ratio.isFinite && ratio > 0 ? ratio : 16 / 9, content: content, actions: actions)
        }
    }
    static func decodeSelection(_ value: Any) -> AVSharedContent {
        guard let entry = Mirror(reflecting: value).children.first else { return .unknown }
        let parts = Mirror(reflecting: entry.value).children.map(\.value)
        switch entry.label {
        case "display": return (entry.value as? UInt32).map(AVSharedContent.display) ?? .unknown
        case "window": return (entry.value as? UInt32).map { .windows([$0]) } ?? .unknown
        case "windows": return (parts.first as? [UInt32]).map(AVSharedContent.windows) ?? .unknown
        case "application": return (parts.first as? String).map { .applications([$0]) } ?? .unknown
        case "applications": return (parts.first as? [String]).map(AVSharedContent.applications) ?? .unknown
        default: return .unknown
        }
    }
}

enum AVScreenSharingControls {
    static var manager: NSObject? {
        guard let cls = NSClassFromString("SCControlCenterManager"),
              ggMethodFailure(cls, "sharedManager", "@16@0:8", classMethod: true) == nil else { return nil }
        return (cls as AnyObject).perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject
    }
    static func object(_ value: NSObject, _ key: String) -> NSObject? {
        guard ggMethodFailure(type(of: value), key, "@16@0:8") == nil else { return nil }
        return value.value(forKey: key) as? NSObject
    }
    static func flag(_ value: NSObject, _ key: String) -> Bool {
        guard ggMethodFailure(type(of: value), key, "c16@0:8") == nil else { return false }
        return (value.value(forKey: key) as? NSNumber)?.boolValue == true
    }
    static func match(_ stream: AVSharedStream, in values: [NSObject]) -> NSObject? {
        let matches = values.filter {
            object($0, "streamID") as? String == stream.id && object($0, "mainAppBundleID") as? String == stream.bundleID
        }
        return matches.count == 1 ? matches[0] : nil
    }
    static func rawStream(_ stream: AVSharedStream, manager: NSObject) -> NSObject? {
        match(stream, in: object(manager, "streams") as? [NSObject] ?? [])
    }
    static func items(_ raw: NSObject) -> [String] {
        guard let filter = object(raw, "streamContentFilter") as? SCContentFilter else { return [] }
        switch filter.style {
        case .window: return filter.includedWindows.map { window in
            window.title.flatMap { $0.isEmpty ? nil : $0 } ?? window.owningApplication?.applicationName ?? "Window"
        }
        case .application: return filter.includedApplications.map(\.applicationName)
        default: return []
        }
    }
    static func actions(_ stream: AVSharedStream, raw: NSObject) -> Set<AVStreamAction> {
        var result = stream.actions
        if !flag(raw, "canReplace") { result.remove(.change) }
        if !flag(raw, "canAdd") { result.remove(.addWindows) }
        return result
    }
    static func refresh(_ apps: [AVAppState]) -> [AVAppState] {
        guard let manager, let values = object(manager, "streams") as? [NSObject] else { return apps.map { app in
            var app = app
            for index in app.streams.indices { app.streams[index].actions = [] }
            return app
        } }
        return refresh(apps, streams: values, legacyBundleIDs: object(manager, "legacyStreamBundleIdentifiers") as? [String] ?? [])
    }
    private static func streamBundleID(_ raw: NSObject) -> (id: String, bundleID: String)? {
        guard let id = object(raw, "streamID") as? String, !id.isEmpty,
              let bundleID = object(raw, "mainAppBundleID") as? String, !bundleID.isEmpty,
              bundleID != "com.apple.screencaptureui",
              bundleID != "com.apple.systemuiserver",
              !bundleID.hasPrefix("/usr/sbin/screencapture.") else { return nil }
        return (id, bundleID)
    }
    static var hasActiveSharing: Bool {
        guard let manager else { return false }
        return hasActiveSharing(
            streams: object(manager, "streams") as? [NSObject] ?? [],
            legacyBundleIDs: object(manager, "legacyStreamBundleIdentifiers") as? [String] ?? []
        )
    }
    static func hasActiveSharing(streams values: [NSObject], legacyBundleIDs: [String] = []) -> Bool {
        values.contains { streamBundleID($0) != nil } || !legacyBundleIDs.isEmpty
    }
    static func refresh(_ apps: [AVAppState], streams values: [NSObject], legacyBundleIDs: [String] = []) -> [AVAppState] {
        var result = apps.map { app in
            var app = app
            for index in app.streams.indices {
                let stream = app.streams[index]
                if let raw = match(stream, in: values) {
                    app.streams[index].actions = actions(stream, raw: raw)
                    app.streams[index].items = items(raw)
                } else { app.streams[index].actions = [] }
            }
            return app
        }
        // 26.x can omit sharing-only applications from AudioVideoController.applications.
        for raw in values {
            guard let (id, bundleID) = streamBundleID(raw),
                  !result.contains(where: { $0.streams.contains(where: { $0.id == id && $0.bundleID == bundleID }) }) else { continue }
            let content: AVSharedContent
            if let filter = object(raw, "streamContentFilter") as? SCContentFilter {
                switch filter.style {
                case .display:
                    content = (object(filter, "display") as? SCDisplay).map { .display($0.displayID) } ?? .unknown
                case .window: content = .windows(filter.includedWindows.map(\.windowID))
                case .application: content = .applications(filter.includedApplications.map(\.bundleIdentifier))
                default: content = .unknown
                }
            } else { content = .unknown }
            let ratio = ggMethodFailure(type(of: raw), "previewAspectRatio", "d16@0:8") == nil
                ? (raw.value(forKey: "previewAspectRatio") as? Double ?? 16 / 9) : 16 / 9
            var allowed: Set<AVStreamAction> = [.stop]
            if object(raw, "picker") != nil {
                if case .display = content, flag(raw, "canReplace") { allowed.insert(.change) }
                if case .windows = content, flag(raw, "canAdd") { allowed.insert(.addWindows) }
            }
            let stream = AVSharedStream(id: id, nativeID: 0, bundleID: bundleID,
                aspectRatio: ratio.isFinite && ratio > 0 ? ratio : 16 / 9, content: content, actions: allowed, items: items(raw))
            if let index = result.firstIndex(where: { $0.id == bundleID }) { result[index].streams.append(stream) }
            else {
                let name = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleID }?.localizedName
                    ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.deletingPathExtension().lastPathComponent ?? bundleID
                result.append(AVAppState(id: bundleID, name: name, cameras: [], microphone: nil, streams: [stream]))
            }
        }
        for index in result.indices { result[index].streams.sort { $0.id < $1.id } }
        for id in legacyBundleIDs where !result.contains(where: { $0.id == id }) {
            let name = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }?.localizedName ?? id
            result.append(AVAppState(id: id, name: name, cameras: [], microphone: nil, isSharingViaLegacyAPI: true))
        }
        return result.sorted { $0.id < $1.id }
    }
    static func perform(_ action: AVStreamAction, stream: AVSharedStream) -> Bool {
        guard let manager, let raw = rawStream(stream, manager: manager), actions(stream, raw: raw).contains(action) else { return false }
        if action == .stop {
            guard ggMethodFailure(type(of: manager), "stopStreamForStreamID:", "v24@0:8@16") == nil else { return false }
            manager.perform(NSSelectorFromString("stopStreamForStreamID:"), with: stream.id as NSString)
            return true
        }
        // Reuse ControlCenter's native picker and its app-owned configuration, including all exclusions.
        guard let picker = object(raw, "picker"), let configuration = object(picker, "serialize"),
              let serializedStream = object(raw, "serialize"),
              ggMethodFailure(type(of: manager), "didRequestPickerWithConfiguration:withStream:", "v32@0:8@16@24") == nil else { return false }
        manager.perform(NSSelectorFromString("didRequestPickerWithConfiguration:withStream:"), with: configuration, with: serializedStream)
        return true
    }
}

final class AVScreenPreview: NSView {
    private var display = CALayer()
    private var preview: NSObject?
    private var stream: AVSharedStream?
    private var generation = UUID()
    private(set) var hasFrame = false
    private(set) var failure: String?
    var diagnostic: String { "preview=\(preview != nil) frame=\(hasFrame) error=\(failure ?? "none") bounds=\(display.frame)" }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(display)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() { super.layout(); display.frame = bounds }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); display.frame = bounds }
    func pause() {
        generation = UUID()
        if let preview, ggMethodFailure(type(of: preview), "stopWithCompletionHandler:", "v24@0:8@?16") == nil {
            let done: @convention(block) (NSObject?) -> Void = { _ in }
            preview.perform(NSSelectorFromString("stopWithCompletionHandler:"), with: unsafeBitCast(done, to: AnyObject.self))
        }
        preview = nil
        hasFrame = false
        display.removeFromSuperlayer()
        display = CALayer()
        display.frame = bounds
        layer?.addSublayer(display)
    }
    func stop() {
        stream = nil
        pause()
    }
    func resume() {
        startIfAttached()
    }
    func show(_ stream: AVSharedStream) {
        if self.stream?.id == stream.id, self.stream?.bundleID == stream.bundleID, preview != nil { return }
        pause()
        self.stream = stream
        resume()
    }
    private func startIfAttached() {
        guard preview == nil, let stream, let window,
              let manager = AVScreenSharingControls.manager,
              AVScreenSharingControls.rawStream(stream, manager: manager) != nil,
              let cls = NSClassFromString("SCPreview"),
              ggMethodFailure(cls, "initWithStreamID:previewContent:delegate:layer:windowID:", "@52@0:8@16q24@32@40I48") == nil,
              ggMethodFailure(cls, "startWithCompletionHandler:", "v24@0:8@?16") == nil,
              ggMethodFailure(cls, "stopWithCompletionHandler:", "v24@0:8@?16") == nil,
              let alloc = class_getClassMethod(cls, NSSelectorFromString("alloc")),
              let initialize = class_getInstanceMethod(cls, NSSelectorFromString("initWithStreamID:previewContent:delegate:layer:windowID:")) else { return }
        typealias Allocate = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>
        typealias Initialize = @convention(c) (UnsafeMutableRawPointer, Selector, NSString, Int, NSObject, CALayer, UInt32) -> Unmanaged<NSObject>?
        let allocated = unsafeBitCast(method_getImplementation(alloc), to: Allocate.self)(cls, NSSelectorFromString("alloc"))
        preview = unsafeBitCast(method_getImplementation(initialize), to: Initialize.self)(allocated.toOpaque(),
            NSSelectorFromString("initWithStreamID:previewContent:delegate:layer:windowID:"), stream.id as NSString,
            0, self, display, UInt32(clamping: window.windowNumber))?.takeRetainedValue()
        guard let preview else { return }
        let token = generation
        let done: @convention(block) (NSObject?) -> Void = { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.failure = error?.description
            }
        }
        preview.perform(NSSelectorFromString("startWithCompletionHandler:"), with: unsafeBitCast(done, to: AnyObject.self))
    }
    @objc func previewDidReceiveFirstFrame(_ value: NSObject) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.preview === value else { return }
            self.hasFrame = true
        }
    }
    @objc func preview(_ value: NSObject, didPause paused: CChar) {}
    @objc func previewAttributesDidChange(_ value: NSObject) {}
    @objc func previewDidStop(_ value: NSObject) { clearIfCurrent(value) }
    @objc func previewServerDied(_ value: NSObject) { clearIfCurrent(value) }
    private func clearIfCurrent(_ value: NSObject) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.preview === value else { return }
            self.stop()
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { pause() } else { resume() }
    }
}

struct AVScreenPreviewView: NSViewRepresentable {
    var stream: AVSharedStream
    func makeNSView(context: Context) -> AVScreenPreview { AVScreenPreview(frame: .zero) }
    func updateNSView(_ view: AVScreenPreview, context: Context) { view.show(stream) }
    static func dismantleNSView(_ view: AVScreenPreview, coordinator: ()) { view.stop() }
}
