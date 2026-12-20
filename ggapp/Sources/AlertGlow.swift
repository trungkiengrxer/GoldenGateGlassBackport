// 27.3 style interactive LittleGlow on Glass Alert windows (_NSAlertPanel, modal and sheet).
// 27.3: -[_NSAlertPanel _doOrderWindow:] (AppKit 0x18a790bdc) sets _effectInteractiveVariantName =
// [NSGlassEffectView _windowVariantName] (0x18b2eb5a8 -> SwiftUI.FlexInteraction.Variant.window.name = "window").
// SwiftUICore 27.3 FlexInteraction.Settings.window (0x190b281d4) uses the exact same cursor glow constants as
// Settings.menu (0x190b28098): littleGlowDiameter 160, BigGlow 0, LittleGlow 0.05, dissipation 25, lift 0 (no scale).
// 26.6: _NSAlertPanel already renders Liquid Glass by default (_NSAlertGlassSolariumEnabled = 1, NSGlassView style 0,
// cornerRadius 26.0 pt, upgraded by Recipe.m) for both modal alerts and alert sheets, without FlexInteraction.
// Here: swizzle _NSAlertPanel lifecycle only (leaving NSWindow/NSPanel untouched), attach a pass-through GGFlexGlow
// view inside the native regular NSGlassView when Reduce Transparency is off, drive it from a local event monitor
// only while an alert is ordered in, and tear down cleanly on orderOut:/close/deinit.
import AppKit

private enum GGAlertGlowParams {
    static let bigGlow = 0.0
    static let littleGlow = 0.05
    static let dissipation = 25.0
    static let defaultCornerRadius: CGFloat = 26.0
}

final class GGAlertGlowView: NSView {
    let glow = GGFlexGlow(bigGlow: GGAlertGlowParams.bigGlow,
                          littleGlow: GGAlertGlowParams.littleGlow,
                          dissipation: GGAlertGlowParams.dissipation)
    private var displayLink: CADisplayLink?
    private var timeline = GGPressTimeline()
    private var point = CGPoint.zero
    private(set) var active = false
    private(set) var lastCornerRadius: CGFloat = GGAlertGlowParams.defaultCornerRadius

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        layer?.addSublayer(glow.clip)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { displayLink?.invalidate() }

    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    private var glassCornerRadius: CGFloat {
        if let g = superview as? NSGlassEffectView, g.cornerRadius > 0 { return g.cornerRadius }
        return GGAlertGlowParams.defaultCornerRadius
    }

    override func layout() {
        super.layout()
        let cr = glassCornerRadius
        lastCornerRadius = cr
        glow.layout(bounds, cornerRadius: cr)
    }

    func local(_ screen: NSPoint) -> NSPoint {
        window.map { convert($0.convertPoint(fromScreen: screen), from: nil) } ?? .zero
    }

    func press(at p: NSPoint) {
        guard let w = window, GGAlertGlowDriver.shared.canGlow(in: w) else {
            release()
            return
        }
        active = true
        point = p
        let cr = glassCornerRadius
        lastCornerRadius = cr
        glow.layout(bounds, cornerRadius: cr)
        timeline.set(true, at: CACurrentMediaTime())
        glow.begin(at: p, dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        startTicking()
    }

    func move(to p: NSPoint) {
        guard active else { return }
        guard let w = window, GGAlertGlowDriver.shared.canGlow(in: w) else {
            release()
            return
        }
        point = p
    }

    func release() {
        guard active else { return }
        active = false
        timeline.set(false, at: CACurrentMediaTime())
        startTicking()
    }

    func teardown() {
        displayLink?.invalidate()
        displayLink = nil
        active = false
        timeline.reset()
        glow.reset()
        removeFromSuperview()
    }

    func stepForTest(dt: Double) {
        let allowed = window.map { GGAlertGlowDriver.shared.canGlow(in: $0) } ?? false
        if active && !allowed { active = false }
        let off = glow.step(on: active && allowed, at: point, dt: dt)
        if !active && off { timeline.reset() }
    }

    private func startTicking() {
        guard displayLink == nil, window != nil else { return }
        let dl = displayLink(target: self, selector: #selector(tick(_:)))
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    @objc private func tick(_ dl: CADisplayLink) {
        let allowed = window.map { GGAlertGlowDriver.shared.canGlow(in: $0) } ?? false
        if active && !allowed { release() }
        var off = false
        timeline.advance(to: CACurrentMediaTime()) { on, dt in
            off = glow.step(on: on && allowed, at: point, dt: dt)
        }
        if !active && off {
            timeline.reset()
            dl.invalidate()
            displayLink = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        displayLink?.invalidate()
        displayLink = nil
        active = false
        timeline.reset()
        glow.reset()
    }
}

final class GGAlertGlowDriver {
    static let shared = GGAlertGlowDriver()
    private let attached = NSMapTable<NSWindow, GGAlertGlowView>.weakToWeakObjects()
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private(set) var presses = 0
    private weak var last: GGAlertGlowView?

    // Test-only overrides (nil = use live macOS state).
    var reduceTransparencyOverride: Bool?
    var syntheticActiveOverride: Bool?

    var reduceTransparency: Bool {
        reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    func canGlow(in window: NSWindow) -> Bool {
        guard !reduceTransparency else { return false }
        if let over = syntheticActiveOverride { return over && window.isVisible }
        guard window.isVisible else { return false }
        return window.isKeyWindow || NSApp.modalWindow === window || window.sheetParent?.isKeyWindow == true
    }

    /// Native regular NSGlassView inside _NSAlertPanel's NSThemeFrame (style == 0). Nil when absent or non-regular.
    private func nativeGlassView(in window: NSWindow) -> NSGlassEffectView? {
        guard let frameView = window.contentView?.superview else { return nil }
        for sub in frameView.subviews {
            if let g = sub as? NSGlassEffectView, g.style == .regular { return g }
        }
        return nil
    }

    func attach(to window: NSWindow) {
        if reduceTransparency {
            detach(from: window)
            return
        }
        guard let glass = nativeGlassView(in: window) else {
            detach(from: window)
            return
        }
        if let existing = attached.object(forKey: window), existing.superview === glass {
            existing.needsLayout = true
            ensureTracking()
            return
        }
        if let existing = glass.subviews.compactMap({ $0 as? GGAlertGlowView }).first {
            attached.setObject(existing, forKey: window)
            last = existing
            ensureTracking()
            return
        }
        let v = GGAlertGlowView(frame: glass.bounds)
        glass.addSubview(v, positioned: .above, relativeTo: nil)
        v.layoutSubtreeIfNeeded()
        attached.setObject(v, forKey: window)
        last = v
        ensureTracking()
    }

    func detach(from window: NSWindow) {
        if let v = attached.object(forKey: window) {
            v.teardown()
            attached.removeObject(forKey: window)
        } else if let glass = nativeGlassView(in: window) {
            for sub in glass.subviews where sub is GGAlertGlowView {
                (sub as? GGAlertGlowView)?.teardown()
            }
        }
        pruneTrackingIfEmpty()
    }

    private func liveEntries() -> [(NSWindow, GGAlertGlowView)] {
        var out: [(NSWindow, GGAlertGlowView)] = []
        let en = attached.keyEnumerator()
        while let obj = en.nextObject() {
            if let w = obj as? NSWindow, let v = attached.object(forKey: w), v.window === w {
                out.append((w, v))
            }
        }
        return out
    }

    private func ensureTracking() {
        guard monitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp,
            .mouseMoved, .mouseExited
        ]
        monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in
            self?.handle(e)
            return e
        }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
            guard let w = n.object as? NSWindow else { return }
            self?.attached.object(forKey: w)?.release()
        })
        observers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] n in
            guard let w = n.object as? NSWindow else { return }
            self?.detach(from: w)
        })
        observers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            for (_, v) in self?.liveEntries() ?? [] { v.release() }
        })
    }

    private func pruneTrackingIfEmpty() {
        guard liveEntries().isEmpty else { return }
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        for obs in observers { NotificationCenter.default.removeObserver(obs) }
        observers.removeAll()
    }

    func handle(_ e: NSEvent) {
        let entries = liveEntries()
        guard !entries.isEmpty else { pruneTrackingIfEmpty(); return }
        let screen = e.window.map { $0.convertPoint(toScreen: e.locationInWindow) } ?? NSEvent.mouseLocation
        switch e.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            for (w, v) in entries {
                if let ew = e.window, ew !== w { v.release(); continue }
                let p = v.local(screen)
                if v.bounds.contains(p) && canGlow(in: w) {
                    presses += 1
                    last = v
                    if presses == 1 { ggLog("alertGlow: alert press \(Int(v.bounds.width))x\(Int(v.bounds.height))") }
                    if ggTrace { print("TRACE alertGlow: press \(p)") }
                    v.press(at: p)
                } else {
                    v.release()
                }
            }
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            for (w, v) in entries {
                if let ew = e.window, ew !== w { continue }
                let p = v.local(screen)
                let inside = v.bounds.contains(p)
                if v.active && (!inside || !canGlow(in: w)) {
                    v.release()
                } else if v.active {
                    v.move(to: p)
                } else if inside && canGlow(in: w) {
                    last = v
                    v.press(at: p)
                }
            }
        case .mouseMoved:
            for (w, v) in entries where v.active {
                let p = v.local(screen)
                if v.bounds.contains(p) && canGlow(in: w) { v.move(to: p) } else { v.release() }
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp, .mouseExited:
            for (_, v) in entries { v.release() }
        default:
            break
        }
    }

    func stepAllForTest(dt: Double) {
        for (_, v) in liveEntries() { v.stepForTest(dt: dt) }
    }

    var debugJSON: String {
        let entries = liveEntries()
        let v = entries.first(where: { $0.1.active })?.1 ?? last ?? entries.first?.1
        let cr = v?.lastCornerRadius ?? 0
        return "{\"attached\": \(entries.count), \"monitorActive\": \(monitor != nil ? 1 : 0), \"presses\": \(presses), \"active\": \(v?.active == true ? 1 : 0), \"little\": \(v?.glow.littleOpacity ?? 0), \"big\": \(v?.glow.bigOpacity ?? 0), \"cornerRadius\": \(cr)}"
    }
}

private var alertDebugBuffer = [CChar]()
@_cdecl("gg_alert_glow_debug") public func ggAlertGlowDebug() -> UnsafePointer<CChar> {
    alertDebugBuffer = Array(GGAlertGlowDriver.shared.debugJSON.utf8CString)
    return alertDebugBuffer.withUnsafeBufferPointer { $0.baseAddress! }
}

@_cdecl("gg_alert_glow_event") public func ggAlertGlowEvent(_ e: NSEvent) {
    if alertGlowInstalled { GGAlertGlowDriver.shared.handle(e) }
}

@_cdecl("gg_alert_glow_set_test_overrides") public func ggAlertGlowSetTestOverrides(_ reduceTransparency: Int32, _ syntheticActive: Int32) {
    GGAlertGlowDriver.shared.reduceTransparencyOverride = reduceTransparency < 0 ? nil : (reduceTransparency != 0)
    GGAlertGlowDriver.shared.syntheticActiveOverride = syntheticActive < 0 ? nil : (syntheticActive != 0)
}

@_cdecl("gg_alert_glow_step_for_test") public func ggAlertGlowStepForTest(_ dt: Double) {
    GGAlertGlowDriver.shared.stepAllForTest(dt: dt)
}

private func swizzleAlertPanel(_ cls: AnyClass, _ sel: Selector, _ makeBlock: (IMP) -> Any) -> Bool {
    guard let m = class_getInstanceMethod(cls, sel) else { return false }
    let old = method_getImplementation(m)
    let imp = imp_implementationWithBlock(makeBlock(old))
    if !class_addMethod(cls, sel, imp, method_getTypeEncoding(m)) {
        method_setImplementation(m, imp)
    }
    return true
}

private var alertGlowInstalled = false
@_cdecl("gg_alert_glow_install") public func ggAlertGlowInstall() {
    guard !alertGlowInstalled else { return }
    alertGlowInstalled = true
    guard ggCheckMethod("alertGlow", "_NSAlertPanel", "orderWindow:relativeTo:", "v32@0:8q16q24", false),
          ggCheckMethod("alertGlow", "_NSAlertPanel", "orderOut:", "v24@0:8@16", false),
          ggCheckMethod("alertGlow", "_NSAlertPanel", "close", "v16@0:8", false),
          ggCheckMethod("alertGlow", "NSGlassEffectView", "style", "q16@0:8", false),
          ggCheckMethod("alertGlow", "NSGlassEffectView", "cornerRadius", "d16@0:8", false) else { return }
    guard let cls = NSClassFromString("_NSAlertPanel") else {
        ggFeatureLog("alertGlow", false, "missing class _NSAlertPanel")
        return
    }

    let orderSel = NSSelectorFromString("orderWindow:relativeTo:")
    typealias OrderFn = @convention(c) (AnyObject, Selector, Int, Int) -> Void
    let orderOK = swizzleAlertPanel(cls, orderSel) { old in
        let orig = unsafeBitCast(old, to: OrderFn.self)
        let blk: @convention(block) (AnyObject, Int, Int) -> Void = { obj, place, otherWin in
            orig(obj, orderSel, place, otherWin)
            guard let win = obj as? NSWindow else { return }
            if place != NSWindow.OrderingMode.out.rawValue {
                GGAlertGlowDriver.shared.attach(to: win)
            } else {
                GGAlertGlowDriver.shared.detach(from: win)
            }
        }
        return blk
    }

    let outSel = NSSelectorFromString("orderOut:")
    typealias OutFn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
    let outOK = swizzleAlertPanel(cls, outSel) { old in
        let orig = unsafeBitCast(old, to: OutFn.self)
        let blk: @convention(block) (AnyObject, AnyObject?) -> Void = { obj, sender in
            if let win = obj as? NSWindow { GGAlertGlowDriver.shared.detach(from: win) }
            orig(obj, outSel, sender)
        }
        return blk
    }

    let closeSel = NSSelectorFromString("close")
    typealias CloseFn = @convention(c) (AnyObject, Selector) -> Void
    let closeOK = swizzleAlertPanel(cls, closeSel) { old in
        let orig = unsafeBitCast(old, to: CloseFn.self)
        let blk: @convention(block) (AnyObject) -> Void = { obj in
            if let win = obj as? NSWindow { GGAlertGlowDriver.shared.detach(from: win) }
            orig(obj, closeSel)
        }
        return blk
    }

    guard orderOK && outOK && closeOK else {
        ggFeatureLog("alertGlow", false, "swizzle failed on _NSAlertPanel")
        return
    }
    ggFeatureLog("alertGlow", true, "checks passed")
}
