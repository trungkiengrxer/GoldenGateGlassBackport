// macOS 27.3 liquidLens for NSSwitch and linear NSSlider.
// 27.3 (26C5047e): DesignLibrary.MacSwitchSliderKnob -> GenericKnob<Capsule> (0x196158a6c, 0x19615c9dc) uses
// ControlClearSpec V2 for NSSwitch (Configuration.control | forceActiveAppearance) and ControlSliderRecipe V2
// for linear NSSlider (Configuration.controlSlider | forceActiveAppearance, SliderSpecModifier 0x19621b430),
// plus SwiftUICore FlexInteraction(.liquidLens) (MacSwitchEngineering 0x19613d500, MacLinearSliderKnob 0x19611e6c0).
// Circular sliders (NSSliderTypeCircular / DesignLibrary.DialKnob 0x1960e43f8) do NOT use liquidLens on 27.3.
// 26.6 (25G72): NSSwitch and linear NSSlider already run Aquaduck LiftPortalView with exact 27.3 lift scales
// (1.55x switch, 1.25x slider), resting shadows, and springs, but render V1 frosted `.control` glass
// (inputBlurRadius=5, inverted displacementMap=+0.25*D, White=0.95) and lack FlexInteraction(.liquidLens).
// Upgrade LiftPortalView's SwiftUI.SDFLayer filters in-place to V2 optics and drive GGSegmentFlex stretch/drift
// on LiftPortalView during pointer tracking without replacing AppKit's visual providers.
import AppKit
import QuartzCore

enum GGControlLensKind {
    case switchControl
    case linearSlider
}

/// Pure, testable V2 optics override for 26.6 Aquaduck LiftPortalView's SwiftUI.SDFLayer tree.
enum GGControlLensOptics {
    struct Parameters: Equatable {
        let blurRadius: CGFloat
        let faceWhite: CGFloat
        let faceBlack: CGFloat
        let faceSaturation: CGFloat
        let innerRefractionHeight: CGFloat
        let innerRefractionAmount: CGFloat
        let displacementHeight: CGFloat
        let displacementAmount: CGFloat
        let aberrationAmount: CGFloat
        let ringShadowOpacity: CGFloat?   // nil = leave untouched (Switch); 0.15 Light / 0.40 Dark (Slider)
    }

    // 26C5047e ControlClearSpec V2 (0x19621a0b4) vs ControlSliderRecipe V2 (0x19621b430..0x19621b764).
    static func parameters(for kind: GGControlLensKind, minimumDistance d: CGFloat, isDark: Bool) -> Parameters {
        switch kind {
        case .switchControl:
            return Parameters(
                blurRadius: 0,
                faceWhite: 1,
                faceBlack: 0,
                faceSaturation: 1,
                innerRefractionHeight: min(0.10 * d, 20),
                innerRefractionAmount: -0.15 * d,
                displacementHeight: 0.16 * d,
                displacementAmount: -0.20 * d,
                aberrationAmount: d / 19.0,
                ringShadowOpacity: nil
            )
        case .linearSlider:
            return Parameters(
                blurRadius: 0,
                faceWhite: 1,
                faceBlack: 0,
                faceSaturation: 1,
                innerRefractionHeight: min(0.18 * d, 20),
                innerRefractionAmount: -0.30 * d,
                displacementHeight: 0,
                displacementAmount: 0,
                aberrationAmount: 0,
                ringShadowOpacity: isDark ? 0.40 : 0.15
            )
        }
    }

    static func findElementLayer(in root: CALayer) -> CALayer? {
        if NSStringFromClass(type(of: root)) == "CASDFElementLayer" { return root }
        for child in root.sublayers ?? [] {
            if let hit = findElementLayer(in: child) { return hit }
        }
        return nil
    }

    static func findSDFLayer(in root: CALayer) -> CALayer? {
        if NSStringFromClass(type(of: root)).contains("SDFLayer") { return root }
        for child in root.sublayers ?? [] {
            if let hit = findSDFLayer(in: child) { return hit }
        }
        return nil
    }

    @discardableResult
    static func apply(to root: CALayer, kind: GGControlLensKind, isDark: Bool,
                      reduceTransparency: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) -> Bool {
        guard !reduceTransparency else { return false }
        guard let element = findElementLayer(in: root) else { return false }
        let d = min(element.bounds.width, element.bounds.height)
        guard d > 0 else { return false }
        let p = parameters(for: kind, minimumDistance: d, isDark: isDark)

        func setFilterKey(_ layer: CALayer, filter: NSObject, name: String, key: String, value: Any, keys: Set<String>) {
            guard keys.contains(key) else { return }
            layer.setValue(value, forKeyPath: "filters.\(name).\(key)")
        }

        let effSel = NSSelectorFromString("effect")
        let typeSel = NSSelectorFromString("type")
        let keysSel = NSSelectorFromString("inputKeys")

        func walk(_ layer: CALayer) {
            layer.allowsGroupOpacity = false
            if layer.responds(to: effSel),
               let effect = layer.value(forKey: "effect") as? NSObject,
               NSStringFromClass(type(of: effect)) == "CASDFGlassDisplacementEffect",
               let copy = effect.copy() as? NSObject {
                copy.setValue(p.displacementHeight, forKey: "height")
                layer.setValue(copy, forKey: "effect")
            }
            for case let f as NSObject in layer.filters ?? [] where f.responds(to: typeSel) {
                guard let type = f.value(forKey: "type") as? String else { continue }
                let name = (f.value(forKey: "name") as? String) ?? type
                let keys = Set((f.responds(to: keysSel) ? (f.value(forKey: "inputKeys") as? [String]) : nil) ?? [])
                switch type {
                case "glassBackground":
                    setFilterKey(layer, filter: f, name: name, key: "inputBlurRadius", value: p.blurRadius, keys: keys)
                    setFilterKey(layer, filter: f, name: name, key: "inputFaceColorMatrixWhite", value: p.faceWhite, keys: keys)
                    setFilterKey(layer, filter: f, name: name, key: "inputFaceColorMatrixBlack", value: p.faceBlack, keys: keys)
                    setFilterKey(layer, filter: f, name: name, key: "inputFaceColorMatrixSaturation", value: p.faceSaturation, keys: keys)
                    setFilterKey(layer, filter: f, name: name, key: "inputFaceColorMatrixFillColor", value: CGColor.clear, keys: keys)
                    setFilterKey(layer, filter: f, name: name, key: "inputInnerRefractionHeight", value: p.innerRefractionHeight, keys: keys)
                    setFilterKey(layer, filter: f, name: name, key: "inputInnerRefractionAmount", value: p.innerRefractionAmount, keys: keys)
                    if let shadowOp = p.ringShadowOpacity {
                        setFilterKey(layer, filter: f, name: name, key: "inputShadowOpacity", value: shadowOp, keys: keys)
                    }
                case "displacementMap":
                    setFilterKey(layer, filter: f, name: name, key: "inputAmount", value: p.displacementAmount, keys: keys)
                case "glassForeground":
                    setFilterKey(layer, filter: f, name: name, key: "inputAberrationAmount", value: p.aberrationAmount, keys: keys)
                default:
                    break
                }
            }
            layer.sublayers?.forEach(walk)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        walk(root)
        CATransaction.commit()
        return true
    }
}

/// Pure, testable liquidLens velocity-coupled stretch/drift state built on GGSegmentFlex (SegmentedLens.swift).
struct GGControlLensPhysics {
    private var flex = GGSegmentFlex()
    private(set) var tracking = false
    private(set) var active = false
    private var center = CGPoint.zero
    private var size = CGSize.zero

    var value: SIMD4<Double> { flex.value }
    var scaleX: Double { active ? 1.0 + flex.value.x : 1.0 }
    var scaleY: Double { active ? 1.0 + flex.value.y : 1.0 }
    var driftX: Double { active ? flex.value.z : 0.0 }
    var driftY: Double { active ? flex.value.w : 0.0 }

    mutating func begin(center: CGPoint, size: CGSize, reduceMotion: Bool) {
        self.center = center
        self.size = size
        if reduceMotion {
            reset()
            return
        }
        if !active {
            flex = GGSegmentFlex()
            flex.step(center: center, size: size, tracking: false, dt: 0)
        }
        tracking = true
        active = true
    }

    mutating func update(center: CGPoint, size: CGSize) {
        self.center = center
        self.size = size
    }

    mutating func end() {
        tracking = false
    }

    mutating func reset() {
        flex = GGSegmentFlex()
        tracking = false
        active = false
    }

    /// Steps liquidLens springs by `dt`. Returns true once settled at identity (|value| < 0.002).
    mutating func step(dt: Double, reduceMotion: Bool) -> Bool {
        if reduceMotion {
            reset()
            return true
        }
        guard active else { return true }
        var remaining = min(max(dt, 0), tracking ? 0.1 : 0.5)
        let frame = 1.0 / 60.0
        while remaining > frame {
            flex.step(center: center, size: size, tracking: tracking, dt: frame)
            remaining -= frame
        }
        if remaining > 0 {
            flex.step(center: center, size: size, tracking: tracking, dt: remaining)
        }
        let v = flex.value
        let peak = max(max(abs(v.x), abs(v.y)), max(abs(v.z), abs(v.w)))
        if !tracking && peak < 0.002 {
            reset()
            return true
        }
        return false
    }

    func layerTransform(bounds: CGRect, anchorPoint: CGPoint) -> CATransform3D {
        guard active else { return CATransform3DIdentity }
        let sx = scaleX, sy = scaleY, dx = driftX, dy = driftY
        if abs(sx - 1.0) < 0.0005 && abs(sy - 1.0) < 0.0005 && abs(dx) < 0.05 && abs(dy) < 0.05 {
            return CATransform3DIdentity
        }
        let cx = bounds.midX
        let cy = bounds.midY
        let ox = cx - (bounds.minX + bounds.width * anchorPoint.x)
        let oy = cy - (bounds.minY + bounds.height * anchorPoint.y)
        let centeredScale = CATransform3DConcat(
            CATransform3DConcat(CATransform3DMakeTranslation(-ox, -oy, 0), CATransform3DMakeScale(sx, sy, 1)),
            CATransform3DMakeTranslation(ox, oy, 0)
        )
        return CATransform3DConcat(centeredScale, CATransform3DMakeTranslation(dx, dy, 0))
    }
}

/// Runtime helper calling zero-arg ObjC BOOL selectors using exact Int8 ABI.
private func ggBoolMsg(_ obj: AnyObject, _ selName: String) -> Bool {
    let sel = NSSelectorFromString(selName)
    guard obj.responds(to: sel),
          let cls = object_getClass(obj),
          let imp = class_getMethodImplementation(cls, sel) else { return false }
    typealias Fn = @convention(c) (AnyObject, Selector) -> Int8
    return unsafeBitCast(imp, to: Fn.self)(obj, sel) != 0
}

func ggFindLiftPortalView(in view: NSView) -> NSView? {
    if NSStringFromClass(type(of: view)).contains("LiftPortalView") { return view }
    for sub in view.subviews {
        if let hit = ggFindLiftPortalView(in: sub) { return hit }
    }
    return nil
}

/// Returns the backing CALayer hosting the lifted knob (LiftPortalView itself may be layer-less;
/// its immediate _NSCoreHostingView<LiftPortalEffect> child owns the NSViewBackingLayer + SwiftUI.SDFLayer).
func ggFindLiftPortalLayer(in view: NSView) -> CALayer? {
    guard let portal = ggFindLiftPortalView(in: view) else { return nil }
    if let layer = portal.layer { return layer }
    for sub in portal.subviews {
        if let layer = sub.layer { return layer }
    }
    return nil
}

/// Per-control driver that patches LiftPortalView optics and applies liquidLens flex transform.
final class GGControlLensController: NSObject {
    weak var control: NSControl?
    let kind: GGControlLensKind
    var physics = GGControlLensPhysics()
    private weak var portalView: NSView?
    private weak var observedElement: CALayer?
    private var boundsObservation: NSKeyValueObservation?
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var trackingEndedAt: CFTimeInterval = 0
    private var lastPoint = CGPoint.zero
    private(set) var opticsAppliedCount = 0

    // Maximum post-release window to keep watching SwiftUI.SDFLayer (covers 0.67s Switch keyframe + Slider lower spring).
    private static let postTrackingWindow: CFTimeInterval = 0.85

    init(control: NSControl, kind: GGControlLensKind) {
        self.control = control
        self.kind = kind
    }

    deinit {
        finishImmediately()
    }

    private var isDark: Bool {
        control?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func currentKnobGeometry(fallbackPoint: CGPoint) -> (CGPoint, CGSize) {
        guard let control else { return (fallbackPoint, .zero) }
        if kind == .linearSlider, let slider = control as? NSSlider, let cell = slider.cell as? NSSliderCell {
            let kr = cell.knobRect(flipped: slider.isFlipped)
            return (CGPoint(x: kr.midX, y: kr.midY), CGSize(width: kr.width * 1.25, height: kr.height * 1.25))
        }
        // NSSwitch: clamp drag X inside track bounds for continuous liquidLens velocity during drag.
        let b = control.bounds
        let x = min(max(fallbackPoint.x, b.minX), b.maxX)
        let knobSize: CGSize
        if let pv = portalView ?? ggFindLiftPortalView(in: control), pv.bounds.width > 0, pv.bounds.height > 0 {
            knobSize = pv.bounds.size
        } else {
            knobSize = CGSize(width: b.width * 0.92, height: b.height * 1.29)
        }
        return (CGPoint(x: x, y: b.midY), knobSize)
    }

    @discardableResult
    func refreshOptics(reduceTransparency: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) -> Bool {
        guard let control else { return false }
        let pv = portalView ?? ggFindLiftPortalView(in: control)
        portalView = pv
        guard let root = ggFindLiftPortalLayer(in: control) else { return false }
        if let element = GGControlLensOptics.findElementLayer(in: root), element !== observedElement {
            observedElement = element
            boundsObservation = element.observe(\.bounds) { [weak self] _, _ in
                guard let self else { return }
                _ = self.refreshOptics()
            }
        }
        let applied = GGControlLensOptics.apply(to: root, kind: kind, isDark: isDark, reduceTransparency: reduceTransparency)
        if applied { opticsAppliedCount += 1 }
        return applied
    }

    func beginTracking(at point: CGPoint,
                       reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                       reduceTransparency: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) {
        guard let control else { return }
        portalView = ggFindLiftPortalView(in: control)
        lastPoint = point
        trackingEndedAt = 0
        let (center, size) = currentKnobGeometry(fallbackPoint: point)
        physics.begin(center: center, size: size, reduceMotion: reduceMotion)
        _ = refreshOptics(reduceTransparency: reduceTransparency)
        ensureDisplayLink()
    }

    func continueTracking(to point: CGPoint,
                          reduceTransparency: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) {
        lastPoint = point
        let (center, size) = currentKnobGeometry(fallbackPoint: point)
        physics.update(center: center, size: size)
        _ = refreshOptics(reduceTransparency: reduceTransparency)
        ensureDisplayLink()
    }

    func stopTracking(at point: CGPoint,
                      reduceTransparency: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) {
        lastPoint = point
        let (center, size) = currentKnobGeometry(fallbackPoint: point)
        physics.update(center: center, size: size)
        physics.end()
        trackingEndedAt = CACurrentMediaTime()
        _ = refreshOptics(reduceTransparency: reduceTransparency)
        ensureDisplayLink()
    }

    private func ensureDisplayLink() {
        guard displayLink == nil, let control, control.window != nil else { return }
        lastTick = CACurrentMediaTime()
        let link = control.displayLink(target: self, selector: #selector(onFrame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func onFrame(_ link: CADisplayLink) {
        guard let control, control.window != nil else {
            finishImmediately()
            return
        }
        let now = link.timestamp > 0 ? link.timestamp : CACurrentMediaTime()
        let dt = lastTick > 0 ? max(0, now - lastTick) : (1.0 / 60.0)
        lastTick = now

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        let (center, size) = currentKnobGeometry(fallbackPoint: lastPoint)
        if physics.tracking { physics.update(center: center, size: size) }
        let settled = physics.step(dt: dt, reduceMotion: reduceMotion)

        let pv = portalView ?? ggFindLiftPortalView(in: control)
        portalView = pv
        var sdfVisible = false
        if let root = ggFindLiftPortalLayer(in: control) {
            if let sdf = GGControlLensOptics.findSDFLayer(in: root), sdf.opacity > 0.001 {
                sdfVisible = true
                _ = refreshOptics(reduceTransparency: reduceTransparency)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.transform = physics.layerTransform(bounds: root.bounds, anchorPoint: root.anchorPoint)
            CATransaction.commit()
        }

        if !physics.tracking && settled {
            let elapsed = trackingEndedAt > 0 ? (CACurrentMediaTime() - trackingEndedAt) : Self.postTrackingWindow
            if !sdfVisible || elapsed >= Self.postTrackingWindow {
                stopDisplayLink()
            }
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTick = 0
    }

    func finishImmediately() {
        stopDisplayLink()
        boundsObservation?.invalidate()
        boundsObservation = nil
        observedElement = nil
        physics.reset()
        let root = control.flatMap { ggFindLiftPortalLayer(in: $0) }
            ?? portalView?.layer
            ?? portalView?.subviews.first(where: { $0.layer != nil })?.layer
        if let root {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.transform = CATransform3DIdentity
            CATransaction.commit()
        }
    }
}

final class GGControlLensDriver {
    static let shared = GGControlLensDriver()
    private let controllers = NSMapTable<NSControl, GGControlLensController>.weakToStrongObjects()
    private weak var activeController: GGControlLensController?
    private(set) var switchTrackCount = 0
    private(set) var sliderTrackCount = 0
    private(set) var skippedSliderCount = 0

    func isEligibleSwitch(_ sw: NSSwitch) -> Bool {
        sw.isEnabled && sw.window != nil && !sw.isHiddenOrHasHiddenAncestor
            && ggBoolMsg(sw, "usesAquaduck")
            && ggFindLiftPortalView(in: sw) != nil
    }

    func isEligibleLinearSlider(_ cell: NSSliderCell, in view: NSView?) -> NSSlider? {
        guard let slider = view as? NSSlider,
              slider.isEnabled,
              slider.window != nil,
              !slider.isHiddenOrHasHiddenAncestor,
              cell.sliderType == .linear,
              ggBoolMsg(cell, "usesAquaduck"),
              !ggBoolMsg(cell, "_hasCustomDrawKnob"),
              !ggBoolMsg(cell, "_usesCustomTrackImage"),
              ggFindLiftPortalView(in: slider) != nil else { return nil }
        return slider
    }

    func controller(for control: NSControl, kind: GGControlLensKind) -> GGControlLensController {
        if let existing = controllers.object(forKey: control) { return existing }
        let c = GGControlLensController(control: control, kind: kind)
        controllers.setObject(c, forKey: control)
        return c
    }

    func existingController(for control: NSControl) -> GGControlLensController? {
        controllers.object(forKey: control)
    }

    func install() {
        installSwitchHooks()
        installSliderHooks()

        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let c = self.activeController, c.control?.window === n.object as? NSWindow else { return }
            c.finishImmediately()
            self.activeController = nil
        }
        ggLog("controlLens: installed")
    }

    private func installSwitchHooks() {
        guard let cls: AnyClass = NSClassFromString("NSSwitch") else { return }

        // 1. -[NSSwitch _startTrackingAt:]
        do {
            let sel = NSSelectorFromString("_startTrackingAt:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint) -> Int8
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint) -> Int8 = { me, pt in
                let ok = orig(me, sel, pt)
                if ok != 0, Thread.isMainThread, let sw = me as? NSSwitch,
                   GGControlLensDriver.shared.isEligibleSwitch(sw) {
                    let c = GGControlLensDriver.shared.controller(for: sw, kind: .switchControl)
                    GGControlLensDriver.shared.activeController = c
                    GGControlLensDriver.shared.switchTrackCount += 1
                    c.beginTracking(at: pt)
                }
                return ok
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 2. -[NSSwitch _continueTrackingFromPoint:toPoint:]
        do {
            let sel = NSSelectorFromString("_continueTrackingFromPoint:toPoint:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, NSPoint) -> Int8
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, NSPoint) -> Int8 = { me, from, to in
                let ok = orig(me, sel, from, to)
                if ok != 0, Thread.isMainThread, let sw = me as? NSSwitch,
                   let c = GGControlLensDriver.shared.existingController(for: sw) {
                    c.continueTracking(to: to)
                }
                return ok
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 3. -[NSSwitch _stopTrackingFromPoint:endingAtPoint:]
        do {
            let sel = NSSelectorFromString("_stopTrackingFromPoint:endingAtPoint:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, NSPoint) -> Void
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, NSPoint) -> Void = { me, from, end in
                orig(me, sel, from, end)
                if Thread.isMainThread, let sw = me as? NSSwitch,
                   let c = GGControlLensDriver.shared.existingController(for: sw) {
                    c.stopTracking(at: end)
                    if GGControlLensDriver.shared.activeController === c {
                        GGControlLensDriver.shared.activeController = nil
                    }
                }
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }
    }

    private func installSliderHooks() {
        guard let cls: AnyClass = NSClassFromString("NSSliderCell") else { return }

        // 1. -[NSSliderCell startTrackingAt:inView:]
        do {
            let sel = NSSelectorFromString("startTrackingAt:inView:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, AnyObject?) -> Int8
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, AnyObject?) -> Int8 = { me, pt, view in
                let ok = orig(me, sel, pt, view)
                if ok != 0, Thread.isMainThread, let cell = me as? NSSliderCell {
                    if let slider = GGControlLensDriver.shared.isEligibleLinearSlider(cell, in: view as? NSView) {
                        let c = GGControlLensDriver.shared.controller(for: slider, kind: .linearSlider)
                        GGControlLensDriver.shared.activeController = c
                        GGControlLensDriver.shared.sliderTrackCount += 1
                        c.beginTracking(at: pt)
                    } else if view is NSSlider {
                        GGControlLensDriver.shared.skippedSliderCount += 1
                    }
                }
                return ok
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 2. -[NSSliderCell continueTracking:at:inView:]
        do {
            let sel = NSSelectorFromString("continueTracking:at:inView:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, NSPoint, AnyObject?) -> Int8
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, NSPoint, AnyObject?) -> Int8 = { me, last, cur, view in
                let ok = orig(me, sel, last, cur, view)
                if ok != 0, Thread.isMainThread, let slider = view as? NSSlider,
                   let c = GGControlLensDriver.shared.existingController(for: slider) {
                    c.continueTracking(to: cur)
                }
                return ok
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 3. -[NSSliderCell stopTracking:at:inView:mouseIsUp:]
        do {
            let sel = NSSelectorFromString("stopTracking:at:inView:mouseIsUp:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, NSPoint, AnyObject?, Int8) -> Void
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, NSPoint, AnyObject?, Int8) -> Void = { me, last, cur, view, up in
                orig(me, sel, last, cur, view, up)
                if Thread.isMainThread, let slider = view as? NSSlider,
                   let c = GGControlLensDriver.shared.existingController(for: slider) {
                    c.stopTracking(at: cur)
                    if GGControlLensDriver.shared.activeController === c {
                        GGControlLensDriver.shared.activeController = nil
                    }
                }
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }
    }
}

private var controlLensInstalled = false
@_cdecl("gg_control_lens_install") public func ggControlLensInstall() {
    guard !controlLensInstalled else { return }
    controlLensInstalled = true
    let f = "controlLens"
    guard ggCheckMethod(f, "NSSwitch", "_startTrackingAt:", "c32@0:8{CGPoint=dd}16", false),
          ggCheckMethod(f, "NSSwitch", "_continueTrackingFromPoint:toPoint:", "c48@0:8{CGPoint=dd}16{CGPoint=dd}32", false),
          ggCheckMethod(f, "NSSwitch", "_stopTrackingFromPoint:endingAtPoint:", "v48@0:8{CGPoint=dd}16{CGPoint=dd}32", false),
          ggCheckMethod(f, "NSSwitch", "usesAquaduck", "c16@0:8", false),
          ggCheckMethod(f, "NSSliderCell", "startTrackingAt:inView:", "c40@0:8{CGPoint=dd}16@32", false),
          ggCheckMethod(f, "NSSliderCell", "continueTracking:at:inView:", "c56@0:8{CGPoint=dd}16{CGPoint=dd}32@48", false),
          ggCheckMethod(f, "NSSliderCell", "stopTracking:at:inView:mouseIsUp:", "v60@0:8{CGPoint=dd}16{CGPoint=dd}32@48c56", false),
          ggCheckMethod(f, "NSSliderCell", "usesAquaduck", "c16@0:8", false),
          ggCheckMethod(f, "NSSliderCell", "_hasCustomDrawKnob", "c16@0:8", false),
          ggCheckMethod(f, "NSSliderCell", "_usesCustomTrackImage", "c16@0:8", false),
          ggCheckMethod(f, "CASDFLayer", "effect", "@16@0:8", false),
          ggCheckMethod(f, "CASDFLayer", "setEffect:", "v24@0:8@16", false),
          ggCheckMethod(f, "CASDFGlassDisplacementEffect", "height", "d16@0:8", false),
          ggCheckMethod(f, "CASDFGlassDisplacementEffect", "setHeight:", "v24@0:8d16", false) else { return }
    GGControlLensDriver.shared.install()
    ggFeatureLog(f, true, "checks passed")
}
