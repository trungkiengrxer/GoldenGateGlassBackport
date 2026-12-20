// 27.3 style NSToolbarConfigPanel glass sheet ("Customize Toolbar...", r = 16 pt, RegularRecipe glass + 5% LittleGlow).
// 27.3 (AppKit 0x18ade4920..0x18ade4ad0):
// - -[NSToolbarConfigPanel loadData] (0x18ade4920): when [contentView _hasSolariumAppearance], sets styleMask bit 36
//   (0x1000000000), switching to NSGlassContentFrameView (no NSVisualEffectView, clear backgroundColor, r = 16 pt, RegularRecipe).
// - -[NSToolbarConfigPanel _doOrderWindow:] (0x18ade49f8): sets _effectInteractiveVariantName = [NSGlassEffectView _windowVariantName]
//   -> SwiftUICore 27.3 FlexInteraction.Settings.window (dim = 160, BigGlow = 0, LittleGlow = 0.05, dissipation = 25, lift = 0).
// 26.6 (11/11 builds 25F71..25G429):
// - -[NSToolbarConfigPanel loadData] already adds an NSGlassEffectView (style = 0, .regular) to NSToolbarConfigPanelContentView
//   when [contentView _hasSolariumAppearance], but leaves cornerRadius at default 8.0 pt, keeps NSThemeFrame's .sheet
//   NSVisualEffectView behind it, leaves backgroundColor = windowBackgroundColor, and has no interactive LittleGlow.
// Here: swizzle NSToolbarConfigPanel lifecycle only (leaving NSWindow/NSPanel untouched), set glass.cornerRadius = 16.0 pt,
// hide NSThemeFrame's redundant NSVisualEffectView + clear backgroundColor when Reduce Transparency is off, attach a
// pass-through 5% LittleGlow overlay inside the glass view, and fall back cleanly when Reduce Transparency is on.
import AppKit

private enum GGToolbarConfigParams {
    static let bigGlow = 0.0
    static let littleGlow = 0.05
    static let dissipation = 25.0
    static let cornerRadius: CGFloat = 16.0
}

private final class GGToolbarConfigSavedState {
    let backgroundColor: NSColor?
    let isOpaque: Bool
    init(window: NSWindow) {
        self.backgroundColor = window.backgroundColor
        self.isOpaque = window.isOpaque
    }
}

final class GGToolbarConfigGlowView: NSView {
    let glow = GGFlexGlow(bigGlow: GGToolbarConfigParams.bigGlow,
                          littleGlow: GGToolbarConfigParams.littleGlow,
                          dissipation: GGToolbarConfigParams.dissipation)
    private var displayLink: CADisplayLink?
    private var timeline = GGPressTimeline()
    private var point = CGPoint.zero
    private(set) var active = false
    private(set) var lastCornerRadius: CGFloat = GGToolbarConfigParams.cornerRadius

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        layer?.addSublayer(glow.clip)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { displayLink?.invalidate() }

    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if let g = superview as? NSGlassEffectView, !GGToolbarConfigGlassDriver.shared.reduceTransparency {
            if g.cornerRadius != GGToolbarConfigParams.cornerRadius {
                g.cornerRadius = GGToolbarConfigParams.cornerRadius
            }
            if let frameView = window?.contentView?.superview {
                for sub in frameView.subviews where sub is NSVisualEffectView {
                    if !sub.isHidden { sub.isHidden = true }
                }
            }
        }
        let cr = (superview as? NSGlassEffectView)?.cornerRadius ?? GGToolbarConfigParams.cornerRadius
        lastCornerRadius = cr > 0 ? cr : GGToolbarConfigParams.cornerRadius
        glow.layout(bounds, cornerRadius: lastCornerRadius)
    }

    func local(_ screen: NSPoint) -> NSPoint {
        window.map { convert($0.convertPoint(fromScreen: screen), from: nil) } ?? .zero
    }

    func press(at p: NSPoint) {
        guard let w = window, GGToolbarConfigGlassDriver.shared.canGlow(in: w) else {
            release()
            return
        }
        active = true
        point = p
        let cr = (superview as? NSGlassEffectView)?.cornerRadius ?? GGToolbarConfigParams.cornerRadius
        lastCornerRadius = cr > 0 ? cr : GGToolbarConfigParams.cornerRadius
        glow.layout(bounds, cornerRadius: lastCornerRadius)
        timeline.set(true, at: CACurrentMediaTime())
        glow.begin(at: p, dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        startTicking()
    }

    func move(to p: NSPoint) {
        guard active else { return }
        guard let w = window, GGToolbarConfigGlassDriver.shared.canGlow(in: w) else {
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
        let allowed = window.map { GGToolbarConfigGlassDriver.shared.canGlow(in: $0) } ?? false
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
        let allowed = window.map { GGToolbarConfigGlassDriver.shared.canGlow(in: $0) } ?? false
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

final class GGToolbarConfigGlassDriver {
    static let shared = GGToolbarConfigGlassDriver()
    private let trackedPanels = NSHashTable<NSWindow>.weakObjects()
    private let savedStates = NSMapTable<NSWindow, GGToolbarConfigSavedState>.weakToStrongObjects()
    private let attached = NSMapTable<NSWindow, GGToolbarConfigGlowView>.weakToWeakObjects()
    private var monitor: Any?
    private var trackingObservers: [NSObjectProtocol] = []
    private var accessibilityObserver: NSObjectProtocol?
    private var willCloseObserver: NSObjectProtocol?
    private(set) var presses = 0
    private weak var last: GGToolbarConfigGlowView?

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
        return window.isKeyWindow || window.sheetParent?.isKeyWindow == true
    }

    private func contentGlassView(in window: NSWindow) -> NSGlassEffectView? {
        guard let contentView = window.contentView else { return nil }
        for sub in contentView.subviews {
            if let g = sub as? NSGlassEffectView { return g }
        }
        return nil
    }

    private func setFrameVisualEffectViewsHidden(_ hidden: Bool, in window: NSWindow) {
        guard let frameView = window.contentView?.superview else { return }
        for sub in frameView.subviews where sub is NSVisualEffectView {
            sub.isHidden = hidden
        }
    }

    func applyStyle(to window: NSWindow, attachGlow: Bool) {
        guard let glass = contentGlassView(in: window) else {
            detach(from: window)
            return
        }
        if savedStates.object(forKey: window) == nil {
            savedStates.setObject(GGToolbarConfigSavedState(window: window), forKey: window)
        }
        trackedPanels.add(window)
        ensurePanelLifecycleObservers()
        glass.style = .regular
        glass.cornerRadius = GGToolbarConfigParams.cornerRadius

        if reduceTransparency {
            setFrameVisualEffectViewsHidden(false, in: window)
            if let saved = savedStates.object(forKey: window) {
                if let bg = saved.backgroundColor { window.backgroundColor = bg }
                window.isOpaque = saved.isOpaque
            }
            detachGlowOnly(from: window)
            pruneTrackingIfEmpty()
            return
        }

        setFrameVisualEffectViewsHidden(true, in: window)
        window.isOpaque = false
        window.backgroundColor = .clear

        guard attachGlow else { return }
        if let existing = attached.object(forKey: window), existing.superview === glass {
            existing.needsLayout = true
            ensureTracking()
            return
        }
        if let existing = glass.subviews.compactMap({ $0 as? GGToolbarConfigGlowView }).first {
            attached.setObject(existing, forKey: window)
            last = existing
            ensureTracking()
            return
        }
        let v = GGToolbarConfigGlowView(frame: glass.bounds)
        glass.addSubview(v, positioned: .above, relativeTo: nil)
        v.layoutSubtreeIfNeeded()
        attached.setObject(v, forKey: window)
        last = v
        ensureTracking()
    }

    private func detachGlowOnly(from window: NSWindow) {
        if let v = attached.object(forKey: window) {
            v.teardown()
            attached.removeObject(forKey: window)
        } else if let glass = contentGlassView(in: window) {
            for sub in glass.subviews where sub is GGToolbarConfigGlowView {
                (sub as? GGToolbarConfigGlowView)?.teardown()
            }
        }
    }

    func detach(from window: NSWindow) {
        detachGlowOnly(from: window)
        trackedPanels.remove(window)
        pruneTrackingIfEmpty()
        prunePanelLifecycleObserversIfEmpty()
    }

    func refreshAllPanels() {
        let panels = trackedPanels.allObjects
        for w in panels {
            applyStyle(to: w, attachGlow: w.isVisible)
        }
        prunePanelLifecycleObserversIfEmpty()
    }

    private func liveEntries() -> [(NSWindow, GGToolbarConfigGlowView)] {
        var out: [(NSWindow, GGToolbarConfigGlowView)] = []
        let en = attached.keyEnumerator()
        while let obj = en.nextObject() {
            if let w = obj as? NSWindow, let v = attached.object(forKey: w), v.window === w {
                out.append((w, v))
            }
        }
        return out
    }

    private func ensurePanelLifecycleObservers() {
        if accessibilityObserver == nil {
            accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.refreshAllPanels()
                }
        }
        if willCloseObserver == nil {
            willCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] n in
                    guard let w = n.object as? NSWindow else { return }
                    self?.detach(from: w)
                }
        }
    }

    private func prunePanelLifecycleObserversIfEmpty() {
        guard trackedPanels.allObjects.isEmpty else { return }
        if let obs = accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            accessibilityObserver = nil
        }
        if let obs = willCloseObserver {
            NotificationCenter.default.removeObserver(obs)
            willCloseObserver = nil
        }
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
        trackingObservers.append(nc.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
            guard let w = n.object as? NSWindow else { return }
            self?.attached.object(forKey: w)?.release()
        })
        trackingObservers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            for (_, v) in self?.liveEntries() ?? [] { v.release() }
        })
    }

    private func pruneTrackingIfEmpty() {
        guard liveEntries().isEmpty else { return }
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        for obs in trackingObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        trackingObservers.removeAll()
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
                    if presses == 1 { ggLog("toolbarConfigGlass: press \(Int(v.bounds.width))x\(Int(v.bounds.height))") }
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
        return "{\"attached\": \(entries.count), \"monitorActive\": \(monitor != nil ? 1 : 0), \"accessibilityObserverActive\": \(accessibilityObserver != nil ? 1 : 0), \"presses\": \(presses), \"active\": \(v?.active == true ? 1 : 0), \"little\": \(v?.glow.littleOpacity ?? 0), \"big\": \(v?.glow.bigOpacity ?? 0), \"cornerRadius\": \(cr)}"
    }
}

private var toolbarConfigDebugBuffer = [CChar]()
@_cdecl("gg_toolbar_config_glass_debug") public func ggToolbarConfigGlassDebug() -> UnsafePointer<CChar> {
    toolbarConfigDebugBuffer = Array(GGToolbarConfigGlassDriver.shared.debugJSON.utf8CString)
    return toolbarConfigDebugBuffer.withUnsafeBufferPointer { $0.baseAddress! }
}

@_cdecl("gg_toolbar_config_glass_event") public func ggToolbarConfigGlassEvent(_ e: NSEvent) {
    if toolbarConfigGlassInstalled { GGToolbarConfigGlassDriver.shared.handle(e) }
}

@_cdecl("gg_toolbar_config_glass_set_test_overrides") public func ggToolbarConfigGlassSetTestOverrides(_ reduceTransparency: Int32, _ syntheticActive: Int32) {
    GGToolbarConfigGlassDriver.shared.reduceTransparencyOverride = reduceTransparency < 0 ? nil : (reduceTransparency != 0)
    GGToolbarConfigGlassDriver.shared.syntheticActiveOverride = syntheticActive < 0 ? nil : (syntheticActive != 0)
}

@_cdecl("gg_toolbar_config_glass_step_for_test") public func ggToolbarConfigGlassStepForTest(_ dt: Double) {
    GGToolbarConfigGlassDriver.shared.stepAllForTest(dt: dt)
}

private func swizzleToolbarConfig(_ cls: AnyClass, _ sel: Selector, _ makeBlock: (IMP) -> Any) -> Bool {
    guard let m = class_getInstanceMethod(cls, sel) else { return false }
    let old = method_getImplementation(m)
    let imp = imp_implementationWithBlock(makeBlock(old))
    if !class_addMethod(cls, sel, imp, method_getTypeEncoding(m)) {
        method_setImplementation(m, imp)
    }
    return true
}

private var toolbarConfigGlassInstalled = false
@_cdecl("gg_toolbar_config_glass_install") public func ggToolbarConfigGlassInstall() {
    guard !toolbarConfigGlassInstalled else { return }
    toolbarConfigGlassInstalled = true
    guard ggCheckMethod("toolbarConfigGlass", "NSToolbarConfigPanel", "loadData", "v16@0:8", false),
          ggCheckMethod("toolbarConfigGlass", "NSToolbarConfigPanel", "orderWindow:relativeTo:", "v32@0:8q16q24", false),
          ggCheckMethod("toolbarConfigGlass", "NSToolbarConfigPanel", "orderOut:", "v24@0:8@16", false),
          ggCheckMethod("toolbarConfigGlass", "NSToolbarConfigPanel", "close", "v16@0:8", false),
          ggCheckMethod("toolbarConfigGlass", "NSGlassEffectView", "style", "q16@0:8", false),
          ggCheckMethod("toolbarConfigGlass", "NSGlassEffectView", "setStyle:", "v24@0:8q16", false),
          ggCheckMethod("toolbarConfigGlass", "NSGlassEffectView", "cornerRadius", "d16@0:8", false),
          ggCheckMethod("toolbarConfigGlass", "NSGlassEffectView", "setCornerRadius:", "v24@0:8d16", false) else { return }
    guard let cls = NSClassFromString("NSToolbarConfigPanel") else {
        ggFeatureLog("toolbarConfigGlass", false, "missing class NSToolbarConfigPanel")
        return
    }

    let loadSel = NSSelectorFromString("loadData")
    typealias VoidFn = @convention(c) (AnyObject, Selector) -> Void
    let loadOK = swizzleToolbarConfig(cls, loadSel) { old in
        let orig = unsafeBitCast(old, to: VoidFn.self)
        let blk: @convention(block) (AnyObject) -> Void = { obj in
            orig(obj, loadSel)
            if let win = obj as? NSWindow {
                GGToolbarConfigGlassDriver.shared.applyStyle(to: win, attachGlow: win.isVisible)
            }
        }
        return blk
    }

    let orderSel = NSSelectorFromString("orderWindow:relativeTo:")
    typealias OrderFn = @convention(c) (AnyObject, Selector, Int, Int) -> Void
    let orderOK = swizzleToolbarConfig(cls, orderSel) { old in
        let orig = unsafeBitCast(old, to: OrderFn.self)
        let blk: @convention(block) (AnyObject, Int, Int) -> Void = { obj, place, otherWin in
            orig(obj, orderSel, place, otherWin)
            guard let win = obj as? NSWindow else { return }
            if place != NSWindow.OrderingMode.out.rawValue {
                GGToolbarConfigGlassDriver.shared.applyStyle(to: win, attachGlow: true)
            } else {
                GGToolbarConfigGlassDriver.shared.detach(from: win)
            }
        }
        return blk
    }

    let outSel = NSSelectorFromString("orderOut:")
    typealias OutFn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
    let outOK = swizzleToolbarConfig(cls, outSel) { old in
        let orig = unsafeBitCast(old, to: OutFn.self)
        let blk: @convention(block) (AnyObject, AnyObject?) -> Void = { obj, sender in
            if let win = obj as? NSWindow { GGToolbarConfigGlassDriver.shared.detach(from: win) }
            orig(obj, outSel, sender)
        }
        return blk
    }

    let closeSel = NSSelectorFromString("close")
    let closeOK = swizzleToolbarConfig(cls, closeSel) { old in
        let orig = unsafeBitCast(old, to: VoidFn.self)
        let blk: @convention(block) (AnyObject) -> Void = { obj in
            if let win = obj as? NSWindow { GGToolbarConfigGlassDriver.shared.detach(from: win) }
            orig(obj, closeSel)
        }
        return blk
    }

    guard loadOK && orderOK && outOK && closeOK else {
        ggFeatureLog("toolbarConfigGlass", false, "swizzle failed on NSToolbarConfigPanel")
        return
    }
    ggFeatureLog("toolbarConfigGlass", true, "checks passed")
}
