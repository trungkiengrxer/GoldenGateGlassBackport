import AppKit

enum ScreenshotState: Equatable {
    case countdown(remaining: Int, total: Int)
    case recording(elapsed: Double)
}

enum ScreenshotNativeState {
    static func field(_ value: Any, _ name: String) -> Any? {
        var mirror: Mirror? = Mirror(reflecting: value)
        while let current = mirror {
            if let field = current.children.first(where: { $0.label == name }) {
                let reflected = Mirror(reflecting: field.value)
                return reflected.displayStyle == .optional ? reflected.children.first?.value : field.value
            }
            mirror = current.superclassMirror
        }
        return nil
    }
    static func countdown(_ delegate: Any) -> ScreenshotState? {
        guard let interactive = field(delegate, "interactiveSession"), let toolbar = field(interactive, "toolbar"),
              let model = field(toolbar, "viewModel"), let style = field(model, "_style"),
              field(style, "forVideo") as? Bool == true, field(model, "_showTimerCountdown") as? Bool == true,
              let label = field(model, "_captureTimeDelay") as? String else { return nil }
        let digits = label.trimmingCharacters(in: .whitespaces).prefix(while: { $0.wholeNumberValue != nil })
        guard !digits.isEmpty, digits.count <= 2 else { return nil }
        let seconds = digits.reduce(0) { $0 * 10 + ($1.wholeNumberValue ?? 0) }
        guard seconds > 0, seconds <= 10 else { return nil }
        let delay = field(delegate, "captureDelay") as? Double ?? Double(seconds)
        guard delay.isFinite, delay >= Double(seconds), delay <= 10 else { return nil }
        return .countdown(remaining: seconds, total: Int(delay))
    }
    static func recording(elapsed: Double) -> ScreenshotState? {
        elapsed.isFinite && elapsed >= 0 ? .recording(elapsed: elapsed) : nil
    }
    static func recording(elapsed: Double, creationDate: Double?, now: Double) -> ScreenshotState? {
        if elapsed == 0, let creationDate {
            let duration = now - creationDate
            if duration.isFinite, duration >= 0, duration < 86400 { return .recording(elapsed: duration) }
        }
        return recording(elapsed: elapsed)
    }
    @MainActor static func cancelButton(_ delegate: Any) -> NSObject? {
        guard countdown(delegate) != nil else { return nil }
        func button(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.isEnabled, button.action != nil { return button }
            return view.subviews.lazy.compactMap(button).first
        }
        if let object = delegate as? NSObject, method(object, "touchBar", "@16@0:8"),
           let bar = object.value(forKey: "touchBar") as? NSTouchBar,
           let item = bar.item(forIdentifier: .init("com.apple.screencaptureui.cancel")) as? NSCustomTouchBarItem,
           let cancel = button(item.view) { return cancel }
        // Intel desktops have no Touch Bar. The active countdown toolbar exposes only its Cancel button.
        guard let interactive = field(delegate, "interactiveSession"),
              let toolbar = field(interactive, "toolbar") as? NSWindowController,
              let content = toolbar.window?.contentView else { return nil }
        func buttons(_ value: Any, depth: Int) -> [NSObject] {
            guard depth < 12, let element = value as? NSObject else { return [] }
            // SwiftUI AccessibilityNode implements these selectors without NSAccessibility protocol conformance.
            if method(element, "accessibilityRole", "@16@0:8"),
               element.perform(NSSelectorFromString("accessibilityRole"))?.takeUnretainedValue() as? String == "AXButton" {
                guard booleanMethod(element, "isAccessibilityEnabled"),
                      (element.value(forKey: "accessibilityEnabled") as? NSNumber)?.boolValue == true,
                      booleanMethod(element, "accessibilityPerformPress") else { return [] }
                return [element]
            }
            guard method(element, "accessibilityChildren", "@16@0:8") else { return [] }
            let children = element.perform(NSSelectorFromString("accessibilityChildren"))?.takeUnretainedValue() as? [Any] ?? []
            return children.flatMap { buttons($0, depth: depth + 1) }
        }
        let candidates = buttons(content, depth: 0)
        return candidates.count == 1 ? candidates[0] : nil
    }
    static func booleanMethod(_ object: NSObject, _ name: String) -> Bool {
        method(object, name, "c16@0:8") || method(object, name, "B16@0:8")
    }
    @MainActor static func pressCancel(_ button: NSObject) -> Bool {
        guard booleanMethod(button, "accessibilityPerformPress"),
              let method = class_getInstanceMethod(type(of: button), NSSelectorFromString("accessibilityPerformPress")) else { return false }
        typealias Press = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(method_getImplementation(method), to: Press.self)(button, NSSelectorFromString("accessibilityPerformPress"))
    }
    static func method(_ object: NSObject, _ name: String, _ encoding: String) -> Bool {
        guard let method = class_getInstanceMethod(type(of: object), NSSelectorFromString(name)),
              let actual = method_getTypeEncoding(method) else { return false }
        return String(cString: actual) == encoding
    }
    static func session(_ delegate: Any) -> NSObject? {
        guard let session = field(delegate, "recordingSession") as? NSObject,
              String(reflecting: type(of: session)) == "screencaptureui.ScreenRecordingSession",
              method(session, "recordedTime", "d16@0:8"), method(session, "canStopRecording", "c16@0:8"),
              method(session, "stopRecording", "v16@0:8") else { return nil }
        return session
    }
    /// Sets ScreenRecordingSession.mouseDownTime (Double?, size 9) so native stopRecording trims trailing expansion delay.
    static func setTrimTimestamp(_ session: NSObject, hostTime: Double,
                                 expectedClassName: String? = "screencaptureui.ScreenRecordingSession") -> Bool {
        guard hostTime.isFinite, hostTime >= 0, MemoryLayout<Double?>.size == 9 else { return false }
        if let expectedClassName, String(reflecting: type(of: session)) != expectedClassName { return false }
        guard let ivar = class_getInstanceVariable(type(of: session), "mouseDownTime") else { return false }
        var mirror: Mirror? = Mirror(reflecting: session)
        var hasTypedField = false
        while let current = mirror {
            if let entry = current.children.first(where: { $0.label == "mouseDownTime" }) {
                hasTypedField = type(of: entry.value) == Double?.self
                break
            }
            mirror = current.superclassMirror
        }
        guard hasTypedField else { return false }
        let ptr = Unmanaged.passUnretained(session).toOpaque().advanced(by: ivar_getOffset(ivar))
        ptr.assumingMemoryBound(to: Double?.self).pointee = hostTime
        return true
    }
    static func statusItem(_ session: NSObject) -> NSObject? {
        field(session, "statusItem") as? NSObject
    }

    static func statusItemCompatibilityFailure(classes: (String) -> AnyClass? = NSClassFromString) -> String? {
        guard let cls = classes("NSStatusItem") else { return "missing class NSStatusItem" }
        for (sel, enc) in [("_setHidden:", "v20@0:8c16"), ("_isHidden", "c16@0:8")] {
            guard let m = class_getInstanceMethod(cls, NSSelectorFromString(sel)),
                  let actual = method_getTypeEncoding(m), String(cString: actual) == enc else {
                return "missing or wrong encoding NSStatusItem.\(sel)"
            }
        }
        return nil
    }

    static func read(_ delegate: Any) -> ScreenshotState? {
        if let session = session(delegate), let time = session.value(forKey: "recordedTime") as? Double {
            let creation = field(session, "screenRecording").flatMap { field($0, "creationDate") as? Double }
            return recording(elapsed: time, creationDate: creation, now: Date.timeIntervalSinceReferenceDate)
        }
        return countdown(delegate)
    }
}

/// Hides ScreenRecordingSession's legacy Menu Bar status item while the Island displays Screen Recording,
/// using AppKit's transient _setHidden: flag without touching persistent defaults.
@MainActor
final class ScreenshotStatusItemHider {
    private typealias SetHiddenFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
    private typealias IsHiddenFn = @convention(c) (AnyObject, Selector) -> ObjCBool

    private let supported: Bool
    private weak var hiddenItem: NSObject?

    init(statusItemClass: AnyClass? = NSClassFromString("NSStatusItem")) {
        self.supported = ScreenshotNativeState.statusItemCompatibilityFailure(classes: { _ in statusItemClass }) == nil
    }

    func update(session: NSObject?, active: Bool) {
        guard supported else { return }
        guard active else {
            restore()
            return
        }
        guard let item = session.flatMap(ScreenshotNativeState.statusItem),
              ScreenshotNativeState.method(item, "_setHidden:", "v20@0:8c16"),
              ScreenshotNativeState.method(item, "_isHidden", "c16@0:8") else { return }
        if hiddenItem !== item {
            restore()
            if isHidden(item) { return }   // already hidden before Island took over; preserve state
            hiddenItem = item
            setHidden(item, true)
        } else if !isHidden(item) {
            setHidden(item, true)
        }
    }

    private func restore() {
        guard let item = hiddenItem else { return }
        hiddenItem = nil
        setHidden(item, false)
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
