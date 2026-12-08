// macOS 27.3 style NSSegmentedControl sliding selection pill and liquidLens glass bubble.
// 27.3: DesignLibrary.MacSegmentedControlComposer (0x195e2b208, 0x195e2b2b8) slides the selection pill with
// spring(response: 0.35, dampingFraction: 1.0) and lifts a refractive glass capsule with spring(response: 0.25,
// dampingFraction: 1.0) + SwiftUICore FlexInteraction `liquidLens` (0x190b27f5c, smallLoupe 37 pt -> loupe 70 pt:
// bigGlow 0, littleGlow 0, lift 0, velocity-coupled elastic stretch).
// 26.6: NSSegmentedControlAquaduckVisualProvider draws text/dividers in _NSCoreHostingView<AppKitSegmentedControl>
// and the resting pill in a LiftPortalEffect host view, teleporting on selection change with no drag lens.
// Here (AppKit + QuartzCore only, zero SwiftUI imports): hook NSSegmentedCell tracking & selection setters using
// exact Int8/AnyObject? ObjC ABI; slide a color-matched resting pill in a dedicated pass-through view BELOW
// _NSCoreHostingView (so SwiftUI sublayer reordering can never cover text), and lift a clear lensing
// NSGlassEffectView (_variant = 14) ABOVE _NSCoreHostingView during presses, drags, and click-glides.
import AppKit

/// 27.3 MacSegmentedControlComposer & SwiftUICore liquidLens parameters.
enum GGSegmentedLensParams {
    // DesignLibrary 27.3 0x195e2b208 / 0x195e2b2b8
    static let slideResponse = 0.35, slideDamping = 1.0
    static let liftResponse = 0.25, liftDamping = 1.0
    // Tighter tracking while pointer drags across segments
    static let dragPosResponse = 0.12, dragWidthResponse = 0.25
    // SwiftUICore 27.3 0x190b27f5c: smallLoupe (37 pt) -> loupe (70 pt)
    static let smallLoupeHeight = 37.0, loupeHeight = 70.0
    static let smallLoupeNorm = 2000.0, loupeNorm = 2500.0
    static let smallLoupeMaxStretch = 0.07, loupeMaxStretch = 0.12
    static let smallLoupeSpringResponse = 0.444, smallLoupeSpringDamping = 0.56
    static let loupeSpringResponse = 0.5, loupeSpringDamping = 1.0
    // Lifted lens padding around the resting pill (each side); stays inside the 36 pt toolbar platter
    static let liftPadX = 3.0, liftPadY = 3.0
    // Minimum glass linger duration on fast click-to-another-segment (27.3 LingeringOpacityModifier feel)
    static let clickGlideLinger = 0.16
}

/// Pure physics state of one segmented control pill + liquidLens capsule (unit tested without windows).
struct GGSegmentedLensModel {
    var centerX = GGSpring(value: 0, velocity: 0)
    var width = GGSpring(value: 0, velocity: 0)
    var lift = GGSpring(value: 0, velocity: 0)
    var stretch = GGSpring(value: 0, velocity: 0)

    var targetCenterX = 0.0
    var targetWidth = 0.0
    var pillY = 0.0
    var pillHeight = 0.0
    var restingCornerRadius = 14.0
    var trackWidth = 0.0
    var pressed = false
    var dragging = false
    var glideLift = false
    var lingerRemaining = 0.0
    var active = false

    mutating func snap(to rect: CGRect, cornerRadius: Double) {
        centerX = GGSpring(value: Double(rect.midX), velocity: 0)
        width = GGSpring(value: Double(rect.width), velocity: 0)
        targetCenterX = Double(rect.midX)
        targetWidth = Double(rect.width)
        pillY = Double(rect.minY)
        pillHeight = Double(rect.height)
        restingCornerRadius = cornerRadius
    }

    mutating func beginSlide(from startRect: CGRect, to endRect: CGRect, cornerRadius: Double, trackWidth tw: Double = 0) {
        if !active { snap(to: startRect, cornerRadius: cornerRadius) }
        targetCenterX = Double(endRect.midX)
        targetWidth = Double(endRect.width)
        pillY = Double(endRect.minY)
        pillHeight = Double(endRect.height)
        restingCornerRadius = cornerRadius
        if tw > 0 { trackWidth = tw }
        glideLift = false
        lingerRemaining = 0
        active = true
    }

    mutating func beginPress(from startRect: CGRect, target endRect: CGRect, cornerRadius: Double, trackWidth tw: Double = 0) {
        if !active { snap(to: startRect, cornerRadius: cornerRadius) }
        pressed = true
        dragging = false
        targetCenterX = Double(endRect.midX)
        targetWidth = Double(endRect.width)
        pillY = Double(endRect.minY)
        pillHeight = Double(endRect.height)
        restingCornerRadius = cornerRadius
        if tw > 0 { trackWidth = tw }
        let dist = abs(Double(endRect.midX) - centerX.value)
        glideLift = dist > 6
        lingerRemaining = glideLift ? GGSegmentedLensParams.clickGlideLinger : 0
        active = true
    }

    mutating func updateDrag(centerX cx: Double, width w: Double) {
        dragging = true
        glideLift = false
        lingerRemaining = 0
        targetCenterX = cx
        targetWidth = w
    }

    mutating func endPress(target endRect: CGRect) {
        pressed = false
        dragging = false
        targetCenterX = Double(endRect.midX)
        targetWidth = Double(endRect.width)
        pillY = Double(endRect.minY)
        pillHeight = Double(endRect.height)
        if abs(targetCenterX - centerX.value) > 10 {
            glideLift = true
            lingerRemaining = max(lingerRemaining, GGSegmentedLensParams.clickGlideLinger * 0.75)
        }
    }

    mutating func reset() {
        pressed = false; dragging = false; glideLift = false; lingerRemaining = 0; active = false
        lift = GGSpring(value: 0, velocity: 0)
        stretch = GGSpring(value: 0, velocity: 0)
        centerX.velocity = 0; width.velocity = 0
    }

    /// Advances all springs by `dt`. Returns true once completely settled at rest.
    mutating func step(dt: Double, allowLens: Bool) -> Bool {
        let h = min(dt, 0.1)
        let posResp = dragging ? GGSegmentedLensParams.dragPosResponse : GGSegmentedLensParams.slideResponse
        let widResp = dragging ? GGSegmentedLensParams.dragWidthResponse : GGSegmentedLensParams.slideResponse
        centerX.step(to: targetCenterX, response: posResp, damping: GGSegmentedLensParams.slideDamping, dt: h)
        width.step(to: targetWidth, response: widResp, damping: GGSegmentedLensParams.slideDamping, dt: h)

        if lingerRemaining > 0 { lingerRemaining = max(0, lingerRemaining - h) }
        if !pressed && glideLift && lingerRemaining <= 0 && abs(centerX.value - targetCenterX) <= 10 {
            glideLift = false
        }
        let liftTarget = ((pressed || glideLift) && allowLens) ? 1.0 : 0.0
        lift.step(to: liftTarget, response: GGSegmentedLensParams.liftResponse, damping: GGSegmentedLensParams.liftDamping, dt: h)

        // SwiftUICore 27.3 liquidLens velocity stretch (smallLoupe 37 pt -> loupe 70 pt)
        let lensH = pillHeight + GGSegmentedLensParams.liftPadY * 2
        let t = min(max((lensH - GGSegmentedLensParams.smallLoupeHeight) / (GGSegmentedLensParams.loupeHeight - GGSegmentedLensParams.smallLoupeHeight), 0), 1)
        let norm = GGSegmentedLensParams.smallLoupeNorm + (GGSegmentedLensParams.loupeNorm - GGSegmentedLensParams.smallLoupeNorm) * t
        let maxS = GGSegmentedLensParams.smallLoupeMaxStretch + (GGSegmentedLensParams.loupeMaxStretch - GGSegmentedLensParams.smallLoupeMaxStretch) * t
        let sResp = GGSegmentedLensParams.smallLoupeSpringResponse + (GGSegmentedLensParams.loupeSpringResponse - GGSegmentedLensParams.smallLoupeSpringResponse) * t
        let sDamp = GGSegmentedLensParams.smallLoupeSpringDamping + (GGSegmentedLensParams.loupeSpringDamping - GGSegmentedLensParams.smallLoupeSpringDamping) * t
        let stretchTarget = allowLens ? min(abs(centerX.velocity) / norm, maxS) * min(max(lift.value, 0), 1) : 0
        stretch.step(to: stretchTarget, response: sResp, damping: sDamp, dt: h)

        // Don't let an invisible stretch tail (lift < 0.015) hold the control in active state.
        let lensDone = lift.value < 0.015 && abs(lift.velocity) < 0.15
        let done = !pressed && !glideLift
            && abs(centerX.value - targetCenterX) < 0.35 && abs(centerX.velocity) < 4.0
            && abs(width.value - targetWidth) < 0.35 && abs(width.velocity) < 4.0
            && lensDone
        if done {
            centerX = GGSpring(value: targetCenterX, velocity: 0)
            width = GGSpring(value: targetWidth, velocity: 0)
            lift = GGSpring(value: 0, velocity: 0)
            stretch = GGSpring(value: 0, velocity: 0)
            active = false
        }
        return done
    }

    var restingFrame: CGRect {
        let w = max(1, width.value)
        return CGRect(x: centerX.value - w / 2, y: pillY, width: w, height: max(1, pillHeight))
    }

    var liftedFrame: CGRect {
        let l = min(max(lift.value, 0), 1)
        let dx = GGSegmentedLensParams.liftPadX * l
        let dy = GGSegmentedLensParams.liftPadY * l
        let r = restingFrame
        let lw = r.width + dx * 2
        let lh = r.height + dy * 2
        var lx = r.minX - dx
        // Clamp horizontally inside the control track so the lens never overlaps adjacent toolbar items.
        if trackWidth > lw { lx = min(max(lx, 0), trackWidth - lw) }
        return CGRect(x: lx, y: r.minY - dy, width: lw, height: lh)
    }

    var liftedCornerRadius: Double {
        let l = min(max(lift.value, 0), 1)
        let cap = Double(liftedFrame.height) / 2
        return restingCornerRadius + (cap - restingCornerRadius) * l
    }

    /// Opacity of the resting pill behind the labels: fades out smoothly as the glass lens lifts.
    var restingOpacity: Double {
        let l = min(max(lift.value, 0), 1)
        return max(0, 1 - l * 1.4)
    }

    /// Opacity of the lifted glass lens above the labels: rises quickly on press/glide, lingers smoothly on release.
    var lensOpacity: Double {
        let l = min(max(lift.value, 0), 1)
        if l < 0.015 { return 0 }
        return (pressed || glideLift) ? min(1, l * 1.45) : min(1, l * 1.2)
    }

    var scaleX: Double { 1 + max(0, stretch.value) }
    var scaleY: Double { 1 / (1 + max(0, stretch.value) * 0.65) }
}

/// Pass-through host view placed BELOW _NSCoreHostingView so the sliding resting pill never covers text labels.
private final class GGSegmentedPillView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// Per-control overlay (subview of NSSegmentedControl, passes all hit tests through) driving the sliding pill and glass lens.
final class GGSegmentedLensOverlay: NSView {
    private weak var control: NSSegmentedControl?
    var model = GGSegmentedLensModel()
    private let pillView = GGSegmentedPillView(frame: .zero)
    private let pillLayer = CALayer()
    private let pillFill1 = CALayer()
    private let pillFill2 = CALayer()
    private var lensView: NSGlassEffectView?
    private weak var nativeHost: NSView?
    private let hiddenNativeLayers = NSHashTable<CALayer>.weakObjects()
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    // Measured resting pill insets relative to NSSegmentedCell.rectForSegment(_:inFrame:)
    private var outerInset: CGFloat = 0
    private var innerInset: CGFloat = 0
    private var topInset: CGFloat = 0
    private var botInset: CGFloat = 0
    private var measuredStyle = false
    private var pressStartPoint = NSPoint.zero
    private var grabOffsetX: CGFloat = 0
    private var startedOnSelected = false
    var onMetrics: ((Double, Double, Double, Double, Double) -> Void)?

    init(control: NSSegmentedControl) {
        self.control = control
        super.init(frame: control.bounds)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        pillView.wantsLayer = true
        pillView.autoresizingMask = [.width, .height]
        pillLayer.isHidden = true
        pillLayer.masksToBounds = true
        pillLayer.cornerCurve = .continuous
        pillLayer.addSublayer(pillFill1)
        pillLayer.addSublayer(pillFill2)
        pillFill2.isHidden = true
        pillView.layer?.addSublayer(pillLayer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    private func hostingView() -> NSView? {
        control?.subviews.first { NSStringFromClass(type(of: $0)).contains("AppKitSegmentedControl") }
    }

    private func findNativePillHost() -> NSView? {
        guard let host = hostingView() else { return nil }
        return host.subviews.first { NSStringFromClass(type(of: $0)).contains("LiftPortalEffect") }
    }

    private func leafPillLayers(in layer: CALayer) -> [CALayer] {
        var found: [CALayer] = []
        func walk(_ l: CALayer) {
            if l.backgroundColor != nil && l.bounds.width > 1 && l.bounds.height > 1 {
                found.append(l)
            }
            for s in l.sublayers ?? [] { walk(s) }
        }
        walk(layer)
        return found
    }

    /// Samples the native LiftPortalEffect pill's exact fill color(s), blend mode, corner radius, and segment insets.
    private func sampleNativePillStyle() {
        guard let control, let host = findNativePillHost(), let hl = host.layer else { return }
        nativeHost = host
        let leaves = leafPillLayers(in: hl)
        guard let first = leaves.first else { return }

        CATransaction.begin(); CATransaction.setDisableActions(true)
        pillLayer.cornerRadius = first.cornerRadius
        pillLayer.cornerCurve = first.cornerCurve
        pillFill1.backgroundColor = first.backgroundColor
        pillFill1.compositingFilter = first.compositingFilter
        pillFill1.filters = first.filters
        if leaves.count >= 2 {
            pillFill2.isHidden = false
            pillFill2.backgroundColor = leaves[1].backgroundColor
            pillFill2.compositingFilter = leaves[1].compositingFilter
            pillFill2.filters = leaves[1].filters
        } else {
            pillFill2.isHidden = true
        }
        CATransaction.commit()

        let sel = control.selectedSegment
        guard sel >= 0, sel < control.segmentCount, let segRect = segmentRect(sel), segRect.width > 1 else { return }
        if let ctrlLayer = control.layer {
            let pr = first.convert(first.bounds, to: ctrlLayer)
            if pr.width > 1 && pr.height > 1 && pr.width <= segRect.width + 2 {
                topInset = max(0, pr.minY - segRect.minY)
                botInset = max(0, segRect.maxY - pr.maxY)
                let leftGap = max(0, pr.minX - segRect.minX)
                let rightGap = max(0, segRect.maxX - pr.maxX)
                if sel == 0 {
                    outerInset = leftGap
                    innerInset = rightGap
                } else if sel == control.segmentCount - 1 {
                    innerInset = leftGap
                    outerInset = rightGap
                } else {
                    innerInset = min(leftGap, rightGap)
                    outerInset = max(topInset, innerInset)
                }
                measuredStyle = true
            }
        }
    }

    /// Keeps pillView strictly BELOW _NSCoreHostingView (behind every CGDrawingLayer label) and synced to control.bounds.
    private func ensurePillViewBelowHost() {
        guard let control, let host = hostingView() else { return }
        if frame != control.bounds { frame = control.bounds }
        if pillView.frame != control.bounds { pillView.frame = control.bounds }
        if pillView.superview !== control {
            pillView.removeFromSuperview()
            control.addSubview(pillView, positioned: .below, relativeTo: host)
        } else if let pi = control.subviews.firstIndex(of: pillView),
                  let hi = control.subviews.firstIndex(of: host), pi > hi {
            pillView.removeFromSuperview()
            control.addSubview(pillView, positioned: .below, relativeTo: host)
        }
    }

    private func ensureLensView() -> NSGlassEffectView {
        if let v = lensView { return v }
        let g = NSGlassEffectView(frame: .zero)
        g.wantsLayer = true
        g.setValue(14, forKey: "_variant")   // 26.6 clear zero-blur lensing capsule with specular rim
        g.isHidden = true
        addSubview(g)
        lensView = g
        return g
    }

    private func segmentRect(_ index: Int) -> CGRect? {
        guard let control, let cell = control.cell as? NSSegmentedCell,
              index >= 0, index < control.segmentCount, control.bounds.width > 1 else { return nil }
        typealias RectFn = @convention(c) (AnyObject, Selector, Int, NSRect) -> NSRect
        let sel = NSSelectorFromString("rectForSegment:inFrame:")
        guard let imp = class_getMethodImplementation(type(of: cell), sel) else { return nil }
        let r = unsafeBitCast(imp, to: RectFn.self)(cell, sel, index, control.bounds)
        return r.width > 1 && r.height > 1 ? r : nil
    }

    func pillRect(for index: Int) -> CGRect? {
        guard let control, let r = segmentRect(index) else { return nil }
        let count = control.segmentCount
        let left = (index == 0) ? outerInset : innerInset
        let right = (index == count - 1) ? outerInset : innerInset
        return CGRect(
            x: r.minX + left,
            y: r.minY + topInset,
            width: max(1, r.width - left - right),
            height: max(1, r.height - topInset - botInset)
        )
    }

    func segmentIndex(atX x: CGFloat) -> Int? {
        guard let control, control.segmentCount > 0 else { return nil }
        for i in 0..<control.segmentCount {
            if let r = segmentRect(i), x >= r.minX && x <= r.maxX { return i }
        }
        if let first = segmentRect(0), x < first.minX { return 0 }
        return control.segmentCount - 1
    }

    func hideNativePill(_ hide: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let h = findNativePillHost() ?? nativeHost {
            nativeHost = h
            h.layer?.opacity = hide ? 0 : 1
        }
        if hide, let control {
            // Suppress 26.6's static pressed-segment highlight CALayer while animating, without touching
            // dividers (width <= 2) or the full-width standalone track background (width >= bounds.width - 2).
            let maxW = control.bounds.width - 2
            for sl in hostingView()?.layer?.sublayers ?? [] {
                if type(of: sl) == CALayer.self && sl.backgroundColor != nil && sl.bounds.width > 4 && sl.bounds.width < maxW {
                    sl.opacity = 0
                    hiddenNativeLayers.add(sl)
                }
            }
        } else {
            for sl in hiddenNativeLayers.allObjects { sl.opacity = 1 }
            hiddenNativeLayers.removeAllObjects()
        }
        CATransaction.commit()
    }

    func beginPress(at point: NSPoint, originSegment: Int) {
        guard let control, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              hostingView() != nil else { return }
        sampleNativePillStyle()
        let hitIdx = segmentIndex(atX: point.x) ?? originSegment
        guard hitIdx >= 0, control.isEnabled(forSegment: hitIdx) else { return }
        guard let targetRect = pillRect(for: hitIdx) else { return }
        let startRect = (originSegment >= 0 ? pillRect(for: originSegment) : nil) ?? targetRect
        pressStartPoint = point
        startedOnSelected = (hitIdx == originSegment)
        grabOffsetX = startedOnSelected ? (point.x - startRect.midX) : 0
        ensurePillViewBelowHost()
        _ = ensureLensView()
        model.beginPress(from: startRect, target: targetRect, cornerRadius: Double(pillLayer.cornerRadius), trackWidth: Double(control.bounds.width))
        hideNativePill(true)
        applyVisuals()
        startTicking()
    }

    func updateDrag(to point: NSPoint) {
        guard model.pressed, let control else { return }
        if !model.dragging && abs(point.x - pressStartPoint.x) < 3 { return }
        guard let first = pillRect(for: 0), let last = pillRect(for: control.segmentCount - 1) else { return }
        let desiredCenter = point.x - (startedOnSelected ? grabOffsetX : 0)
        if startedOnSelected && abs(point.x - pressStartPoint.x) > 16 { grabOffsetX *= 0.8 }
        let hoverIdx = segmentIndex(atX: desiredCenter) ?? max(0, control.selectedSegment)
        let hoverWidth = pillRect(for: hoverIdx)?.width ?? first.width
        let minCenter = first.minX + hoverWidth / 2
        let maxCenter = last.maxX - hoverWidth / 2
        let clampedX = minCenter <= maxCenter ? min(max(desiredCenter, minCenter), maxCenter) : (first.minX + last.maxX) / 2
        model.updateDrag(centerX: Double(clampedX), width: Double(hoverWidth))
    }

    func endPress(finalSegment: Int) {
        guard model.pressed else { return }
        if let endRect = pillRect(for: finalSegment) {
            model.endPress(target: endRect)
            hideNativePill(true)
            startTicking()
        } else {
            finishImmediately()
        }
    }

    func beginProgrammaticSlide(from oldIndex: Int, to newIndex: Int) {
        guard !model.pressed, oldIndex != newIndex, oldIndex >= 0, newIndex >= 0,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              hostingView() != nil, let control else { return }
        sampleNativePillStyle()
        guard let startRect = pillRect(for: oldIndex), let endRect = pillRect(for: newIndex) else { return }
        ensurePillViewBelowHost()
        model.beginSlide(from: startRect, to: endRect, cornerRadius: Double(pillLayer.cornerRadius), trackWidth: Double(control.bounds.width))
        hideNativePill(true)
        applyVisuals()
        startTicking()
    }

    private func startTicking() {
        guard displayLink == nil, window != nil else {
            if window == nil { finishImmediately() }
            return
        }
        lastTick = CACurrentMediaTime()
        let dl = displayLink(target: self, selector: #selector(tick(_:)))
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    @objc private func tick(_ dl: CADisplayLink) {
        guard let control, window != nil else { finishImmediately(); return }
        // Watchdog: if AppKit exits tracking without stopTracking:at:inView:mouseIsUp:, never leave pressed stuck true.
        if model.pressed && !GGFlexDriver.synthetic && NSEvent.pressedMouseButtons & 1 == 0 {
            endPress(finalSegment: control.selectedSegment)
        }
        let now = CACurrentMediaTime()
        let dt = lastTick > 0 ? max(1.0 / 240, now - lastTick) : (1.0 / 60)
        lastTick = now

        let allowLens = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let settled = model.step(dt: dt, allowLens: allowLens)
        if settled {
            finishImmediately()
        } else {
            if !measuredStyle { sampleNativePillStyle() }
            ensurePillViewBelowHost()
            hideNativePill(true)
            applyVisuals()
        }
        onMetrics?(model.centerX.value, model.width.value, model.lift.value, model.scaleX, model.scaleY)
    }

    private func applyVisuals() {
        let rf = model.restingFrame
        let lf = model.liftedFrame
        let rOp = Float(model.restingOpacity)
        let lOp = CGFloat(model.lensOpacity)

        CATransaction.begin(); CATransaction.setDisableActions(true)
        pillLayer.isHidden = rOp < 0.005
        pillLayer.frame = rf
        pillLayer.opacity = rOp
        pillFill1.frame = pillLayer.bounds
        pillFill2.frame = pillLayer.bounds

        if let g = lensView {
            if lOp < 0.015 {
                g.isHidden = true
                g.layer?.transform = CATransform3DIdentity
            } else {
                g.isHidden = false
                g.frame = lf
                g.cornerRadius = CGFloat(model.liftedCornerRadius)
                g.alphaValue = lOp
                if let gl = g.layer {
                    let sx = model.scaleX, sy = model.scaleY
                    if abs(sx - 1) > 0.001 || abs(sy - 1) > 0.001 {
                        let c = CGPoint(x: gl.bounds.midX, y: gl.bounds.midY)
                        let ap = gl.anchorPoint
                        let ox = c.x - (gl.bounds.minX + gl.bounds.width * ap.x)
                        let oy = c.y - (gl.bounds.minY + gl.bounds.height * ap.y)
                        gl.transform = CATransform3DConcat(
                            CATransform3DConcat(CATransform3DMakeTranslation(-ox, -oy, 0), CATransform3DMakeScale(sx, sy, 1)),
                            CATransform3DMakeTranslation(ox, oy, 0)
                        )
                    } else {
                        gl.transform = CATransform3DIdentity
                    }
                }
            }
        }
        CATransaction.commit()
    }

    func finishImmediately() {
        displayLink?.invalidate(); displayLink = nil; lastTick = 0
        model.reset()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pillLayer.isHidden = true
        lensView?.isHidden = true
        lensView?.layer?.transform = CATransform3DIdentity
        CATransaction.commit()
        hideNativePill(false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { finishImmediately() }
    }
}

final class GGSegmentedLensDriver {
    static let shared = GGSegmentedLensDriver()
    private let overlays = NSMapTable<NSSegmentedControl, GGSegmentedLensOverlay>.weakToWeakObjects()
    private weak var activeOverlay: GGSegmentedLensOverlay?
    private weak var lastOverlay: GGSegmentedLensOverlay?
    private var slides = 0, presses = 0, drags = 0
    private var lastMetrics: (Double, Double, Double, Double, Double) = (0, 0, 0, 1, 1)

    private func eligible(_ control: NSSegmentedControl) -> Bool {
        control.trackingMode == .selectOne && control.segmentCount > 1 && control.isEnabled && control.window != nil
    }

    private func overlay(for control: NSSegmentedControl) -> GGSegmentedLensOverlay {
        if let existing = overlays.object(forKey: control) { return existing }
        let o = GGSegmentedLensOverlay(control: control)
        o.onMetrics = { [weak self] cx, w, l, sx, sy in self?.lastMetrics = (cx, w, l, sx, sy) }
        control.addSubview(o, positioned: .above, relativeTo: nil)
        overlays.setObject(o, forKey: control)
        return o
    }

    func install() {
        guard let cls: AnyClass = NSClassFromString("NSSegmentedCell") else { return }

        // 1. startTrackingAt:inView: (exact Int8 / AnyObject? ObjC ABI; never truncate non-0/1 BOOL)
        do {
            let sel = NSSelectorFromString("startTrackingAt:inView:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, AnyObject?) -> Int8
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, AnyObject?) -> Int8 = { me, pt, view in
                let ctrl = view as? NSSegmentedControl
                let originSel = ctrl?.selectedSegment ?? -1
                let ok = orig(me, sel, pt, view)
                if ok != 0, Thread.isMainThread, let ctrl, GGSegmentedLensDriver.shared.eligible(ctrl) {
                    let o = GGSegmentedLensDriver.shared.overlay(for: ctrl)
                    GGSegmentedLensDriver.shared.activeOverlay = o
                    GGSegmentedLensDriver.shared.lastOverlay = o
                    GGSegmentedLensDriver.shared.presses += 1
                    o.beginPress(at: pt, originSegment: originSel)
                }
                return ok
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 2. continueTracking:at:inView:
        do {
            let sel = NSSelectorFromString("continueTracking:at:inView:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, NSPoint, AnyObject?) -> Int8
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, NSPoint, AnyObject?) -> Int8 = { me, last, cur, view in
                let ok = orig(me, sel, last, cur, view)
                if ok != 0, Thread.isMainThread, let ctrl = view as? NSSegmentedControl,
                   let o = GGSegmentedLensDriver.shared.overlays.object(forKey: ctrl), o.model.pressed {
                    let wasDragging = o.model.dragging
                    o.updateDrag(to: cur)
                    if !wasDragging && o.model.dragging { GGSegmentedLensDriver.shared.drags += 1 }
                }
                return ok
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 3. stopTracking:at:inView:mouseIsUp:
        do {
            let sel = NSSelectorFromString("stopTracking:at:inView:mouseIsUp:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, NSPoint, NSPoint, AnyObject?, Int8) -> Void
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, NSPoint, NSPoint, AnyObject?, Int8) -> Void = { me, last, cur, view, up in
                orig(me, sel, last, cur, view, up)
                if Thread.isMainThread, let ctrl = view as? NSSegmentedControl,
                   let o = GGSegmentedLensDriver.shared.overlays.object(forKey: ctrl), o.model.pressed {
                    o.endPress(finalSegment: ctrl.selectedSegment)
                    if GGSegmentedLensDriver.shared.activeOverlay === o { GGSegmentedLensDriver.shared.activeOverlay = nil }
                }
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 4. setSelectedSegment: (programmatic / keyboard selection changes)
        do {
            let sel = NSSelectorFromString("setSelectedSegment:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, Int) -> Void
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, Int) -> Void = { me, seg in
                let cell = me as? NSSegmentedCell
                let ctrl = cell?.controlView as? NSSegmentedControl
                let old = cell?.selectedSegment ?? -1
                orig(me, sel, seg)
                if Thread.isMainThread, let ctrl, let cell, GGSegmentedLensDriver.shared.eligible(ctrl) {
                    let now = cell.selectedSegment
                    if old >= 0, now >= 0, old != now {
                        let o = GGSegmentedLensDriver.shared.overlay(for: ctrl)
                        if !o.model.pressed {
                            GGSegmentedLensDriver.shared.lastOverlay = o
                            GGSegmentedLensDriver.shared.slides += 1
                            o.beginProgrammaticSlide(from: old, to: now)
                        }
                    }
                }
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        // 5. setSelected:forSegment:
        do {
            let sel = NSSelectorFromString("setSelected:forSegment:")
            guard let m = class_getInstanceMethod(cls, sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, Int8, Int) -> Void
            let orig = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            let blk: @convention(block) (AnyObject, Int8, Int) -> Void = { me, flag, seg in
                let cell = me as? NSSegmentedCell
                let ctrl = cell?.controlView as? NSSegmentedControl
                let old = cell?.selectedSegment ?? -1
                orig(me, sel, flag, seg)
                if flag != 0, Thread.isMainThread, let ctrl, let cell, GGSegmentedLensDriver.shared.eligible(ctrl) {
                    let now = cell.selectedSegment
                    if old >= 0, now >= 0, old != now {
                        let o = GGSegmentedLensDriver.shared.overlay(for: ctrl)
                        if !o.model.pressed {
                            GGSegmentedLensDriver.shared.lastOverlay = o
                            GGSegmentedLensDriver.shared.slides += 1
                            o.beginProgrammaticSlide(from: old, to: now)
                        }
                    }
                }
            }
            method_setImplementation(m, imp_implementationWithBlock(blk))
        }

        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let o = self.activeOverlay, o.window === n.object as? NSWindow else { return }
            o.finishImmediately()
            self.activeOverlay = nil
        }
        ggLog("segmentedLens: installed")
    }

    var debugJSON: String {
        let o = activeOverlay ?? lastOverlay
        let active = (o?.model.active == true) ? 1 : 0
        let cx = o?.model.centerX.value ?? lastMetrics.0
        let w = o?.model.width.value ?? lastMetrics.1
        let l = o?.model.lift.value ?? lastMetrics.2
        let sx = o?.model.scaleX ?? lastMetrics.3
        let sy = o?.model.scaleY ?? lastMetrics.4
        return "{\"slides\": \(slides), \"presses\": \(presses), \"drags\": \(drags), \"active\": \(active), \"centerX\": \(cx), \"width\": \(w), \"lift\": \(l), \"scaleX\": \(sx), \"scaleY\": \(sy)}"
    }
}

private var segmentedLensDebugBuffer = [CChar]()
@_cdecl("gg_segmented_lens_debug") public func ggSegmentedLensDebug() -> UnsafePointer<CChar> {
    segmentedLensDebugBuffer = Array(GGSegmentedLensDriver.shared.debugJSON.utf8CString)
    return segmentedLensDebugBuffer.withUnsafeBufferPointer { $0.baseAddress! }
}

private var segmentedLensInstalled = false
@_cdecl("gg_segmented_lens_install") public func ggSegmentedLensInstall() {
    guard !segmentedLensInstalled else { return }
    segmentedLensInstalled = true
    guard ggCheckMethod("segmentedLens", "NSSegmentedCell", "rectForSegment:inFrame:", "{CGRect={CGPoint=dd}{CGSize=dd}}56@0:8q16{CGRect={CGPoint=dd}{CGSize=dd}}24", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "startTrackingAt:inView:", "c40@0:8{CGPoint=dd}16@32", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "continueTracking:at:inView:", "c56@0:8{CGPoint=dd}16{CGPoint=dd}32@48", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "stopTracking:at:inView:mouseIsUp:", "v60@0:8{CGPoint=dd}16{CGPoint=dd}32@48c56", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "setSelectedSegment:", "v24@0:8q16", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "setSelected:forSegment:", "v28@0:8c16q20", false),
          ggCheckMethod("segmentedLens", "NSGlassEffectView", "set_variant:", "v24@0:8q16", false),
          ggCheckMethod("segmentedLens", "NSGlassEffectView", "setCornerRadius:", "v24@0:8d16", false) else { return }
    GGSegmentedLensDriver.shared.install()
    ggFeatureLog("segmentedLens", true, "checks passed")
}
