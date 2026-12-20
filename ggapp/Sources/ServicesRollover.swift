// 27.3 style NSServicesRolloverView glass rollover button (42x24 pt, .clear, r=12, interactive, NSComboButton).
// 27.3 (AppKit 0x18a9145b4..0x18a915210):
// - -[NSServicesRolloverView initWithDelegate:style:] (0x18a91512c): when style == 1, calls _installGlassRolloverButton.
// - _installGlassRolloverButton (0x18a9145b4): creates NSComboButton (style = .split, target = self, action = _primaryAction:)
//   inside an NSGlassEffectView (style = .clear, setEffectIsInteractive = YES, hidden = YES), pinned at top + 6, trailing - 6,
//   width = 42, height = 24.
// - layout (0x18a9149d4): cornerRadius = glass.bounds.height * 0.5 (12 pt capsule).
// - mouseEntered: (0x18a914a40): queries [delegate pickerForRolloverCalloutView:self].menu; if non-separator count > 1,
//   copies menu, hides first actionable item on the copy, sets comboButton.image (11 pt Regular Large symbol config,
//   fallback "pencil.tip.crop.circle") and comboButton.menu = menuCopy, and unhides the glass view.
// - _primaryAction: (0x18a914c60): invokes menu.performActionForItem(at:) (or NSApp.sendAction fallback).
// - mouseExited: (0x18a914d44): hides the glass view.
// - hitTest: (0x18a914e30): delegates to super.hitTest:, returning nil when hit == self so clicks on the attachment pass through.
// 26.6 (11/11 builds 25F71..25G429): NSServicesRolloverView has no glass button and NSGlassEffectView lacks FlexInteraction.
// Here: swizzle NSServicesRolloverView lifecycle, attach the 27.3 glass + NSComboButton hierarchy via associated state,
// and drive 27.3 interactive glass (ultraSmall: +2.5 pt lift, BigGlow 0.75, LittleGlow 0.2625) via GGFlexGlow +
// CAPresentationModifier (AppKit + QuartzCore only, zero SwiftUI SPI). Reduce Transparency suppresses glow; Reduce Motion suppresses lift.
import AppKit
import ObjectiveC

private enum GGServicesRolloverParams {
    static let width: CGFloat = 42.0
    static let height: CGFloat = 24.0
    static let topInset: CGFloat = 6.0
    static let trailingInset: CGFloat = -6.0
    static let symbolPointSize: CGFloat = 11.0
    static let fallbackSymbolName = "pencil.tip.crop.circle"
}

private enum GGRolloverPresentation {
    static let cls: AnyClass? = NSClassFromString("CAPresentationModifier")
    typealias InitFn = @convention(c) (AnyObject, Selector, NSString, AnyObject, ObjCBool) -> Unmanaged<AnyObject>

    static func transformModifier(on layer: CALayer) -> NSObject? {
        let sel = NSSelectorFromString("initWithKeyPath:initialValue:additive:")
        guard let cls,
              let imp = class_getMethodImplementation(cls, sel),
              layer.responds(to: NSSelectorFromString("addPresentationModifier:")),
              let raw = (cls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { return nil }
        let m = unsafeBitCast(imp, to: InitFn.self)(raw, sel, "transform", NSValue(caTransform3D: CATransform3DIdentity), true).takeRetainedValue()
        layer.perform(NSSelectorFromString("addPresentationModifier:"), with: m)
        return m as? NSObject
    }

    static func set(_ m: NSObject, _ t: CATransform3D) {
        m.perform(NSSelectorFromString("setValue:"), with: NSValue(caTransform3D: t))
    }
}

/// Pass-through interactive flex + glow overlay hosted inside the 42x24 .clear NSGlassEffectView.
final class GGServicesRolloverInteractiveView: NSView {
    let glow = GGFlexGlow()
    private var scale = GGSpring(value: 1, velocity: 0)
    private var timeline = GGPressTimeline()
    private var point = CGPoint.zero
    private var spec = GGFlexParams.automatic(size: CGSize(width: GGServicesRolloverParams.width, height: GGServicesRolloverParams.height))
    private var modifier: NSObject?
    private var displayLink: CADisplayLink?
    private(set) var active = false
    var currentScale: Double { scale.value }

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
        let cr = (superview as? NSGlassEffectView)?.cornerRadius ?? (bounds.height * 0.5)
        glow.layout(bounds, cornerRadius: cr > 0 ? cr : bounds.height * 0.5)
    }

    private static func scaleTransform(_ s: Double, about q: CGPoint, in l: CALayer) -> CATransform3D {
        let b = l.bounds, ap = l.anchorPoint
        let c = CGPoint(x: q.x - (b.minX + b.width * ap.x), y: q.y - (b.minY + b.height * ap.y))
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-c.x, -c.y, 0), CATransform3DMakeScale(s, s, 1)),
                                   CATransform3DMakeTranslation(c.x, c.y, 0))
    }

    func press(at p: NSPoint) {
        active = true
        point = p
        spec = GGFlexParams.automatic(size: bounds.size)
        let cr = (superview as? NSGlassEffectView)?.cornerRadius ?? (bounds.height * 0.5)
        glow.layout(bounds, cornerRadius: cr > 0 ? cr : bounds.height * 0.5)
        timeline.set(true, at: CACurrentMediaTime())
        glow.begin(at: p, dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, spec: spec)
        startTicking()
    }

    func move(to p: NSPoint) {
        guard active else { return }
        point = p
    }

    func release() {
        guard active else { return }
        active = false
        timeline.set(false, at: CACurrentMediaTime())
        startTicking()
    }

    func resetImmediate() {
        displayLink?.invalidate()
        displayLink = nil
        active = false
        scale = GGSpring(value: 1, velocity: 0)
        timeline.reset()
        glow.reset()
        if let modifier { GGRolloverPresentation.set(modifier, CATransform3DIdentity) }
    }

    func stepForTest(dt: Double) {
        let rt = GGServicesRolloverDriver.shared.reduceTransparency
        let rm = GGServicesRolloverDriver.shared.reduceMotion
        let target = active && !rm ? GGFlexParams.targetScale(size: bounds.size, lift: spec.lift) : 1
        let (r, z) = active ? (spec.pressResponse, spec.pressDamping) : (spec.releaseResponse, spec.releaseDamping)
        scale.step(to: target, response: r, damping: z, dt: dt)
        let off = glow.step(on: active && !rt, at: point, dt: dt)
        if !active && scale.settled(target: 1) && off {
            scale = GGSpring(value: 1, velocity: 0)
            timeline.reset()
        }
        applyTransform(settled: !active && scale.settled(target: 1) && off)
    }

    private func applyTransform(settled: Bool) {
        if modifier == nil, let l = superview?.layer { modifier = GGRolloverPresentation.transformModifier(on: l) }
        guard let modifier, let p = superview, let l = p.layer else { return }
        let center = CGPoint(x: p.bounds.midX, y: p.bounds.midY)
        GGRolloverPresentation.set(modifier, settled ? CATransform3DIdentity : Self.scaleTransform(scale.value, about: center, in: l))
    }

    private func startTicking() {
        guard displayLink == nil, window != nil else { return }
        if modifier == nil, let l = superview?.layer { modifier = GGRolloverPresentation.transformModifier(on: l) }
        let dl = displayLink(target: self, selector: #selector(tick(_:)))
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    @objc private func tick(_ dl: CADisplayLink) {
        let synthetic = GGFlexDriver.synthetic
        if active && !synthetic && NSEvent.pressedMouseButtons & 1 == 0 {
            active = false
            timeline.set(false, at: CACurrentMediaTime())
        }
        if active && !synthetic, let w = window {
            point = convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        }
        let rt = GGServicesRolloverDriver.shared.reduceTransparency
        let rm = GGServicesRolloverDriver.shared.reduceMotion
        let sSpec = spec
        var glowOff = false
        timeline.advance(to: CACurrentMediaTime()) { on, dt in
            let target = on && !rm ? GGFlexParams.targetScale(size: bounds.size, lift: sSpec.lift) : 1
            let (r, z) = on ? (sSpec.pressResponse, sSpec.pressDamping) : (sSpec.releaseResponse, sSpec.releaseDamping)
            scale.step(to: target, response: r, damping: z, dt: dt)
            glowOff = glow.step(on: on && !rt, at: point, dt: dt)
        }
        let settled = !active && scale.settled(target: 1) && glowOff
        if settled {
            scale = GGSpring(value: 1, velocity: 0)
            timeline.reset()
        }
        applyTransform(settled: settled)
        if settled {
            dl.invalidate()
            displayLink = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        resetImmediate()
    }
}

/// Per-NSServicesRolloverView state associated via objc_setAssociatedObject (released automatically on view dealloc).
final class GGServicesRolloverState: NSObject {
    let comboButton: NSComboButton
    let glassView: NSGlassEffectView
    let interactiveView: GGServicesRolloverInteractiveView
    var primaryMenuItem: NSMenuItem?

    init(host: NSView) {
        let initialImg = GGServicesRolloverState.actionImage(from: nil)
        let cb = NSComboButton(image: initialImg, menu: nil, target: nil, action: nil)
        cb.style = .split
        let gv = NSGlassEffectView(frame: NSRect(x: 0, y: 0, width: GGServicesRolloverParams.width, height: GGServicesRolloverParams.height))
        gv.style = .clear
        gv.cornerRadius = GGServicesRolloverParams.height * 0.5
        gv.contentView = cb
        gv.isHidden = true
        gv.translatesAutoresizingMaskIntoConstraints = false

        let iv = GGServicesRolloverInteractiveView(frame: gv.bounds)
        gv.addSubview(iv, positioned: .above, relativeTo: nil)

        self.comboButton = cb
        self.glassView = gv
        self.interactiveView = iv
        super.init()

        cb.target = self
        cb.action = #selector(primaryAction(_:))

        host.addSubview(gv)
        NSLayoutConstraint.activate([
            gv.topAnchor.constraint(equalTo: host.topAnchor, constant: GGServicesRolloverParams.topInset),
            gv.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: GGServicesRolloverParams.trailingInset),
            gv.widthAnchor.constraint(equalToConstant: GGServicesRolloverParams.width),
            gv.heightAnchor.constraint(equalToConstant: GGServicesRolloverParams.height),
        ])
    }

    deinit {
        interactiveView.resetImmediate()
        GGServicesRolloverDriver.shared.pruneAfterDealloc()
    }

    static func actionImage(from item: NSMenuItem?) -> NSImage {
        let base = item?.image
            ?? NSImage(systemSymbolName: GGServicesRolloverParams.fallbackSymbolName, accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 14, height: 14))
        let cfg = NSImage.SymbolConfiguration(pointSize: GGServicesRolloverParams.symbolPointSize,
                                              weight: .regular,
                                              scale: .large)
        return base.withSymbolConfiguration(cfg) ?? base
    }

    static func firstActionableMenuItem(in menu: NSMenu) -> NSMenuItem? {
        menu.items.first(where: { !$0.isSeparatorItem })
    }

    static func nonSeparatorItemCount(in menu: NSMenu) -> Int {
        menu.items.reduce(0) { $0 + ($1.isSeparatorItem ? 0 : 1) }
    }

    func show(with menu: NSMenu?) {
        guard let menu, Self.nonSeparatorItemCount(in: menu) > 1 else {
            hide()
            return
        }
        let menuCopy = (menu.copy() as? NSMenu) ?? menu
        let primary = Self.firstActionableMenuItem(in: menuCopy)
        primaryMenuItem = primary
        primary?.isHidden = true
        comboButton.image = Self.actionImage(from: primary)
        comboButton.menu = menuCopy
        glassView.isHidden = false
        updateCornerRadius()
        GGServicesRolloverDriver.shared.registerVisible(state: self)
    }

    func hide() {
        interactiveView.resetImmediate()
        glassView.isHidden = true
        GGServicesRolloverDriver.shared.unregister(state: self)
    }

    func updateCornerRadius() {
        let h = glassView.bounds.height
        if h > 0 { glassView.cornerRadius = h * 0.5 }
    }

    @objc func primaryAction(_ sender: Any?) {
        guard let item = primaryMenuItem, item.isEnabled, let action = item.action else { return }
        if let menu = item.menu {
            let idx = menu.index(of: item)
            if idx >= 0 {
                menu.performActionForItem(at: idx)
                return
            }
        }
        NSApp.sendAction(action, to: item.target, from: item)
    }
}

private var rolloverStateKey: UInt8 = 0

final class GGServicesRolloverDriver {
    static let shared = GGServicesRolloverDriver()
    private let visibleStates = NSHashTable<GGServicesRolloverState>.weakObjects()
    private var monitor: Any?
    private weak var activeView: GGServicesRolloverInteractiveView?
    private weak var lastView: GGServicesRolloverInteractiveView?
    private(set) var presses = 0

    // Test-only overrides (nil = use live macOS state).
    var reduceTransparencyOverride: Bool?
    var reduceMotionOverride: Bool?

    var reduceTransparency: Bool {
        reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func state(for view: NSView) -> GGServicesRolloverState? {
        objc_getAssociatedObject(view, &rolloverStateKey) as? GGServicesRolloverState
    }

    func installButton(on view: NSView) {
        guard state(for: view) == nil else { return }
        let st = GGServicesRolloverState(host: view)
        objc_setAssociatedObject(view, &rolloverStateKey, st, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    func registerVisible(state: GGServicesRolloverState) {
        visibleStates.add(state)
        lastView = state.interactiveView
        ensureTracking()
    }

    func unregister(state: GGServicesRolloverState) {
        visibleStates.remove(state)
        if activeView === state.interactiveView { activeView = nil }
        pruneTrackingIfEmpty()
    }

    func pruneAfterDealloc() {
        if Thread.isMainThread {
            pruneTrackingIfEmpty()
        } else {
            DispatchQueue.main.async { self.pruneTrackingIfEmpty() }
        }
    }

    private func liveStates() -> [GGServicesRolloverState] {
        visibleStates.allObjects.filter { !$0.glassView.isHidden && $0.glassView.window != nil }
    }

    private func ensureTracking() {
        guard monitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in
            self?.handle(e)
            return e
        }
    }

    private func pruneTrackingIfEmpty() {
        guard liveStates().isEmpty else { return }
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }

    func handle(_ e: NSEvent) {
        let states = liveStates()
        guard !states.isEmpty else { pruneTrackingIfEmpty(); return }
        let screen = e.window.map { $0.convertPoint(toScreen: e.locationInWindow) } ?? NSEvent.mouseLocation
        switch e.type {
        case .leftMouseDown:
            activeView?.release()
            activeView = nil
            for st in states {
                guard let w = st.glassView.window else { continue }
                if let ew = e.window, ew !== w { continue }
                let p = st.interactiveView.convert(w.convertPoint(fromScreen: screen), from: nil)
                if st.interactiveView.bounds.contains(p) {
                    presses += 1
                    activeView = st.interactiveView
                    lastView = st.interactiveView
                    st.interactiveView.press(at: p)
                    if presses == 1 { ggLog("servicesRollover: glass press \(Int(st.glassView.bounds.width))x\(Int(st.glassView.bounds.height))") }
                    RunLoop.main.perform(inModes: [.default]) { [weak self, weak iv = st.interactiveView] in
                        guard let self, let iv, self.activeView === iv, GGFlexDriver.synthetic || NSEvent.pressedMouseButtons & 1 == 0 else { return }
                        iv.release()
                        if self.activeView === iv { self.activeView = nil }
                    }
                    break
                }
            }
        case .leftMouseDragged:
            if let iv = activeView, let w = iv.window {
                let p = iv.convert(w.convertPoint(fromScreen: screen), from: nil)
                iv.move(to: p)
            }
        case .leftMouseUp:
            activeView?.release()
            activeView = nil
        default:
            break
        }
    }

    func stepAllForTest(dt: Double) {
        for st in visibleStates.allObjects {
            st.interactiveView.stepForTest(dt: dt)
        }
    }

    var debugJSON: String {
        let live = liveStates()
        let iv = activeView ?? lastView ?? live.first?.interactiveView
        return "{\"visible\": \(live.count), \"monitorActive\": \(monitor != nil ? 1 : 0), \"presses\": \(presses), \"active\": \(iv?.active == true ? 1 : 0), \"scale\": \(iv?.currentScale ?? 1), \"big\": \(iv?.glow.bigOpacity ?? 0), \"little\": \(iv?.glow.littleOpacity ?? 0)}"
    }
}

private var rolloverDebugBuffer = [CChar]()
@_cdecl("gg_services_rollover_debug") public func ggServicesRolloverDebug() -> UnsafePointer<CChar> {
    rolloverDebugBuffer = Array(GGServicesRolloverDriver.shared.debugJSON.utf8CString)
    return rolloverDebugBuffer.withUnsafeBufferPointer { $0.baseAddress! }
}

@_cdecl("gg_services_rollover_event") public func ggServicesRolloverEvent(_ e: NSEvent) {
    if servicesRolloverInstalled { GGServicesRolloverDriver.shared.handle(e) }
}

@_cdecl("gg_services_rollover_set_test_overrides") public func ggServicesRolloverSetTestOverrides(_ reduceTransparency: Int32, _ reduceMotion: Int32) {
    GGServicesRolloverDriver.shared.reduceTransparencyOverride = reduceTransparency < 0 ? nil : (reduceTransparency != 0)
    GGServicesRolloverDriver.shared.reduceMotionOverride = reduceMotion < 0 ? nil : (reduceMotion != 0)
}

@_cdecl("gg_services_rollover_step_for_test") public func ggServicesRolloverStepForTest(_ dt: Double) {
    GGServicesRolloverDriver.shared.stepAllForTest(dt: dt)
}

private func swizzleRollover(_ cls: AnyClass, _ sel: Selector, _ makeBlock: (IMP) -> Any) -> Bool {
    guard let m = class_getInstanceMethod(cls, sel) else { return false }
    let old = method_getImplementation(m)
    let imp = imp_implementationWithBlock(makeBlock(old))
    if !class_addMethod(cls, sel, imp, method_getTypeEncoding(m)) {
        method_setImplementation(m, imp)
    }
    return true
}

private var servicesRolloverInstalled = false
@_cdecl("gg_services_rollover_install") public func ggServicesRolloverInstall() {
    guard !servicesRolloverInstalled else { return }
    servicesRolloverInstalled = true
    guard ggCheckMethod("servicesRollover", "NSServicesRolloverView", "initWithDelegate:style:", "@32@0:8@16q24", false),
          ggCheckMethod("servicesRollover", "NSServicesRolloverView", "mouseEntered:", "v24@0:8@16", false),
          ggCheckMethod("servicesRollover", "NSServicesRolloverView", "mouseExited:", "v24@0:8@16", false),
          ggCheckMethod("servicesRollover", "NSServicesRolloverView", "hitTest:", "@32@0:8{CGPoint=dd}16", false),
          ggCheckMethod("servicesRollover", "NSServicesRolloverView", "delegate", "@16@0:8", false),
          ggCheckMethod("servicesRollover", "NSView", "layout", "v16@0:8", false),
          ggCheckMethod("servicesRollover", "NSSharingServicePicker", "menu", "@16@0:8", false),
          ggCheckMethod("servicesRollover", "NSComboButton", "comboButtonWithImage:menu:target:action:", "@48@0:8@16@24@32:40", true),
          ggCheckMethod("servicesRollover", "NSComboButton", "setStyle:", "v24@0:8q16", false),
          ggCheckMethod("servicesRollover", "NSGlassEffectView", "setStyle:", "v24@0:8q16", false),
          ggCheckMethod("servicesRollover", "NSGlassEffectView", "setCornerRadius:", "v24@0:8d16", false),
          ggCheckMethod("servicesRollover", "NSGlassEffectView", "setContentView:", "v24@0:8@16", false) else { return }
    guard let cls = NSClassFromString("NSServicesRolloverView"),
          let superCls = class_getSuperclass(cls),
          let superHitMethod = class_getInstanceMethod(superCls, #selector(NSView.hitTest(_:))) else {
        ggFeatureLog("servicesRollover", false, "missing class NSServicesRolloverView")
        return
    }
    let superHitImp = method_getImplementation(superHitMethod)

    let initSel = NSSelectorFromString("initWithDelegate:style:")
    typealias InitFn = @convention(c) (AnyObject, Selector, AnyObject?, Int) -> AnyObject?
    let initOK = swizzleRollover(cls, initSel) { old in
        let orig = unsafeBitCast(old, to: InitFn.self)
        let blk: @convention(block) (AnyObject, AnyObject?, Int) -> AnyObject? = { obj, delegate, style in
            let ret = orig(obj, initSel, delegate, style)
            if style == 1, let v = ret as? NSView {
                GGServicesRolloverDriver.shared.installButton(on: v)
            }
            return ret
        }
        return blk
    }

    let layoutSel = #selector(NSView.layout)
    typealias LayoutFn = @convention(c) (AnyObject, Selector) -> Void
    let layoutOK = swizzleRollover(cls, layoutSel) { old in
        let orig = unsafeBitCast(old, to: LayoutFn.self)
        let blk: @convention(block) (AnyObject) -> Void = { obj in
            orig(obj, layoutSel)
            if let v = obj as? NSView, let st = GGServicesRolloverDriver.shared.state(for: v) {
                st.updateCornerRadius()
            }
        }
        return blk
    }

    let enterSel = #selector(NSResponder.mouseEntered(with:))
    typealias EventFn = @convention(c) (AnyObject, Selector, NSEvent) -> Void
    let pickerSel = NSSelectorFromString("pickerForRolloverCalloutView:")
    let menuSel = NSSelectorFromString("menu")
    let delSel = NSSelectorFromString("delegate")
    let enterOK = swizzleRollover(cls, enterSel) { old in
        let orig = unsafeBitCast(old, to: EventFn.self)
        let blk: @convention(block) (AnyObject, NSEvent) -> Void = { obj, event in
            guard let v = obj as? NSView, let st = GGServicesRolloverDriver.shared.state(for: v) else {
                orig(obj, enterSel, event)
                return
            }
            if let ta = event.trackingArea, !v.trackingAreas.contains(where: { $0 === ta }) {
                orig(obj, enterSel, event)
                return
            }
            let delegate = obj.perform(delSel)?.takeUnretainedValue()
            let picker = (delegate?.responds(to: pickerSel) == true)
                ? delegate?.perform(pickerSel, with: obj)?.takeUnretainedValue()
                : nil
            let menu = (picker?.responds(to: menuSel) == true)
                ? picker?.perform(menuSel)?.takeUnretainedValue() as? NSMenu
                : nil
            st.show(with: menu)
        }
        return blk
    }

    let exitSel = #selector(NSResponder.mouseExited(with:))
    let exitOK = swizzleRollover(cls, exitSel) { old in
        let orig = unsafeBitCast(old, to: EventFn.self)
        let blk: @convention(block) (AnyObject, NSEvent) -> Void = { obj, event in
            guard let v = obj as? NSView, let st = GGServicesRolloverDriver.shared.state(for: v) else {
                orig(obj, exitSel, event)
                return
            }
            if let ta = event.trackingArea, !v.trackingAreas.contains(where: { $0 === ta }) {
                orig(obj, exitSel, event)
                return
            }
            st.hide()
        }
        return blk
    }

    let hitSel = #selector(NSView.hitTest(_:))
    typealias HitFn = @convention(c) (AnyObject, Selector, NSPoint) -> NSView?
    let superHit = unsafeBitCast(superHitImp, to: HitFn.self)
    let hitOK = swizzleRollover(cls, hitSel) { old in
        let orig = unsafeBitCast(old, to: HitFn.self)
        let blk: @convention(block) (AnyObject, NSPoint) -> NSView? = { obj, pt in
            guard let v = obj as? NSView, GGServicesRolloverDriver.shared.state(for: v) != nil else {
                return orig(obj, hitSel, pt)
            }
            guard obj.perform(delSel)?.takeUnretainedValue() != nil else { return nil }
            let hit = superHit(obj, hitSel, pt)
            return hit === v ? nil : hit
        }
        return blk
    }

    guard initOK && layoutOK && enterOK && exitOK && hitOK else {
        ggFeatureLog("servicesRollover", false, "swizzle failed on NSServicesRolloverView")
        return
    }
    ggFeatureLog("servicesRollover", true, "checks passed")
}
