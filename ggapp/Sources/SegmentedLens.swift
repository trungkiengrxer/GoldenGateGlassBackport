// macOS 27.3 style NSSegmentedControl sliding selection pill and liquidLens glass bubble.
// 27.3: DesignLibrary.MacSegmentedControlComposer (26C5047e: 0x196131708, 0x1961317b0) slides the selection pill with
// spring(response: 0.35, dampingFraction: 1.0) and lifts a refractive glass capsule with spring(response: 0.25,
// dampingFraction: 1.0) + SwiftUICore FlexInteraction `liquidLens` (0x190b27f5c, smallLoupe 37 pt -> loupe 70 pt:
// bigGlow 0, littleGlow 0, lift 0, velocity-coupled elastic stretch).
// 26.6: NSSegmentedControlAquaduckVisualProvider draws text/dividers in _NSCoreHostingView<AppKitSegmentedControl>
// and the resting pill in a LiftPortalEffect host view, teleporting on selection change with no drag lens.
// Hook NSSegmentedCell tracking & selection setters using
// exact Int8/AnyObject? ObjC ABI; slide a color-matched resting pill in a dedicated pass-through view BELOW
// _NSCoreHostingView (so SwiftUI sublayer reordering can never cover text), and lift a clear lensing
// control material ABOVE _NSCoreHostingView during presses, drags, and click-glides.
import AppKit

/// Recovered 27.3 parameters and the macOS 26 adapter's tracking and geometry choices.
enum GGSegmentedLensParams {
    // DesignLibrary 26C5047e: spring(response:dampingFraction:blendDuration:), blend = 0.
    static let slideResponse = 0.35, slideDamping = 1.0
    static let liftResponse = 0.25, liftDamping = 1.0
    // Tighter tracking while pointer drags across segments
    static let dragPosResponse = 0.12, dragWidthResponse = 0.25
    // SwiftUICore 27.3 0x190b27f5c: smallLoupe (37 pt) -> loupe (70 pt)
    static let smallLoupeHeight = 37.0, loupeHeight = 70.0
    static let smallLoupeNorm = 2000.0, loupeNorm = 2500.0
    // SwiftUICore 26C5047e: liquidLens cursor at 0x190b2793c..0x190b27a98.
    static let smallLoupeMovement = 2.5, loupeMovement = 25.0
    static let smallLoupeMaxScale = 1.10, loupeMaxScale = 1.15
    static let smallLoupeSpringResponse = 0.444, smallLoupeSpringDamping = 0.56
    static let loupeSpringResponse = 0.5, loupeSpringDamping = 1.0
    // 26C5047e 0x1962b99e8. Prefer the measured resting height: toolbar
    // controls need not have the same metrics as inline controls of the same size.
    static func referenceHeight(_ height: Double, size: NSControl.ControlSize) -> Double {
        switch height {
        case 13, 16, 20, 24, 28, 36: return height
        default:
            switch size {
            case .mini: return 16
            case .small: return 20
            case .large: return 28
            case .extraLarge: return 36
            default: return 24
            }
        }
    }
}

// SwiftUICore 26C5047e: ResolvedMovement, applyMovement and the four independent
// spring lanes at 0x190b35388..5520. X/Y scale are deltas from identity; Z/W are drift in points.
struct GGSegmentFlex {
    private var position: SIMD2<Double>?
    private var velocity = SIMD2<Double>.zero
    private var acceleration = SIMD2<Double>.zero
    private var sampleTime = 0.0
    private var time = 0.0
    private var speed = SIMD4<Double>.zero
    private var force = SIMD4<Double>.zero
    private(set) var value = SIMD4<Double>.zero

    static func range(_ length: Double, progress t: Double) -> ClosedRange<Double> {
        let p = GGSegmentedLensParams.self
        let points = p.smallLoupeMovement + (p.loupeMovement - p.smallLoupeMovement) * t
        let limit = p.smallLoupeMaxScale + (p.loupeMaxScale - p.smallLoupeMaxScale) * t
        let side = max(1, length)
        return max(0.9 - 0.15 * t, 1 - points / side)...min(limit, 1 + points / side)
    }

    static func softened(_ delta: Double, in range: ClosedRange<Double>) -> Double {
        let lower = range.lowerBound - 1, upper = range.upperBound - 1
        let edge = min(max(delta, lower), upper)
        let r = (upper - lower) / 3
        guard r > 0, edge != delta else { return edge }
        return edge + r * tanh(0.55 * (delta - edge) / r)
    }

    mutating func step(center: CGPoint, size: CGSize, tracking: Bool, dt: Double) {
        let point = SIMD2<Double>(center.x, center.y)
        sampleTime += dt
        if let last = position {
            if sampleTime >= 0.0025 {
                let next = last + (point - last) * 0.3
                let v = velocity * 0.7 + (next - last) / sampleTime * 0.3
                let change = SIMD2(abs(v.x) - abs(velocity.x), abs(v.y) - abs(velocity.y))
                acceleration = acceleration * 0.7 + change / sampleTime * 0.3
                velocity = v
                position = next
                sampleTime = 0
            }
        } else {
            position = point
            sampleTime = 0
        }
        let p = GGSegmentedLensParams.self
        let t = min(max((min(size.width, size.height) - p.smallLoupeHeight) / (p.loupeHeight - p.smallLoupeHeight), 0), 1)
        let q = acceleration / (p.smallLoupeNorm + (p.loupeNorm - p.smallLoupeNorm) * t)
        let rx = Self.range(size.width, progress: t), ry = Self.range(size.height, progress: t)
        let dx = Self.softened(q.x * (rx.upperBound - 1), in: rx)
        let dy = Self.softened(q.y * (ry.upperBound - 1), in: ry)
        let target = SIMD4(dx + Self.softened(q.y * (rx.lowerBound - 1), in: rx),
                           dy + Self.softened(q.x * (ry.lowerBound - 1), in: ry),
                           -copysign(1, velocity.x) * dx * size.width / 2,
                           -copysign(1, velocity.y) * dy * size.height / 2)
        let response = p.smallLoupeSpringResponse + (p.loupeSpringResponse - p.smallLoupeSpringResponse) * t
        let damping = p.smallLoupeSpringDamping + ((tracking ? 0.9 : p.loupeSpringDamping) - p.smallLoupeSpringDamping) * t
        let omega = 2 * Double.pi / response, h = 1.0 / 300
        time += dt
        while time > 0 {
            speed += force * (h / 2)
            value += speed * h
            force = (target - value) * (omega * omega) - speed * (2 * damping * omega)
            speed += force * (h / 2)
            time -= h
        }
    }
}

/// Pure physics state of one segmented control pill + liquidLens capsule (unit tested without windows).
struct GGSegmentedLensModel {
    var centerX = GGSpring(value: 0, velocity: 0)
    var width = GGSpring(value: 0, velocity: 0)
    var lift = GGSpring(value: 0, velocity: 0)
    private var flex = GGSegmentFlex()
    var controlSize: NSControl.ControlSize = .regular

    var targetCenterX = 0.0
    var targetWidth = 0.0
    var pillY = 0.0
    var pillHeight = 0.0
    var restingCornerRadius = 14.0
    var trackWidth = 0.0
    var pressed = false
    var dragging = false
    var allowsLens = true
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
        if !active {
            flex.step(center: CGPoint(x: centerX.value, y: restingFrame.midY), size: restingFrame.size, tracking: false, dt: 0)
        }
        active = true
    }

    mutating func updateDrag(centerX cx: Double, width w: Double) {
        dragging = true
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
    }

    mutating func reset() {
        pressed = false; dragging = false; active = false
        lift = GGSpring(value: 0, velocity: 0)
        flex = GGSegmentFlex()
        centerX.velocity = 0; width.velocity = 0
    }

    /// Advances all springs by `dt`. Returns true once completely settled at rest.
    mutating func step(dt: Double, allowLens: Bool) -> Bool {
        // Catch up to the compositor after a synchronous tab reload, bounded to one spring tail.
        var h = min(dt, dragging ? 0.1 : 0.5)
        let frame = 1.0 / 60
        while h > frame {
            if advance(frame, allowLens: allowLens) { return true }
            h -= frame
        }
        return advance(h, allowLens: allowLens)
    }

    private mutating func advance(_ h: Double, allowLens: Bool) -> Bool {
        let posResp = dragging ? GGSegmentedLensParams.dragPosResponse : GGSegmentedLensParams.slideResponse
        let widResp = dragging ? GGSegmentedLensParams.dragWidthResponse : GGSegmentedLensParams.slideResponse
        centerX.step(to: targetCenterX, response: posResp, damping: GGSegmentedLensParams.slideDamping, dt: h)
        width.step(to: targetWidth, response: widResp, damping: GGSegmentedLensParams.slideDamping, dt: h)

        allowsLens = allowLens
        // Point removal retargets lift immediately. The horizontal spring keeps its own velocity.
        lift.step(to: pressed && allowLens ? 1 : 0, response: GGSegmentedLensParams.liftResponse,
                  damping: GGSegmentedLensParams.liftDamping, dt: h)
        if lensOpacity > 0 {
            flex.step(center: CGPoint(x: centerX.value, y: restingFrame.midY), size: restingFrame.size,
                      tracking: dragging, dt: h)
        } else {
            flex = GGSegmentFlex()
        }

        // Settle the adapter's spring tail to exactly zero before removing the presentation.
        let lensDone = lift.value < 0.015 && abs(lift.velocity) < 0.15
        let done = !pressed
            && abs(centerX.value - targetCenterX) < 0.20 && abs(centerX.velocity) < 2.5
            && abs(width.value - targetWidth) < 0.20 && abs(width.velocity) < 2.5
            && lensDone
        if done {
            centerX = GGSpring(value: targetCenterX, velocity: 0)
            width = GGSpring(value: targetWidth, velocity: 0)
            reset()
        }
        return done
    }

    var restingFrame: CGRect {
        let w = max(1, width.value)
        return CGRect(x: centerX.value - w / 2, y: pillY, width: w, height: max(1, pillHeight))
    }

    var liftedFrame: CGRect {
        let l = min(max(lift.value, 0), 1)
        // The native resting frame already excludes the AppKit selection insets.
        let height = GGSegmentedLensParams.referenceHeight(pillHeight, size: controlSize)
        let dx = ceil(10 * height / 36) * l
        let dy = ceil(8 * height / 36) * l
        let r = restingFrame
        let lw = r.width + dx * 2
        let lh = r.height + dy * 2
        var lx = r.minX - dx
        // Clamp horizontally inside the control track so the lens never overlaps adjacent toolbar items.
        if trackWidth > lw { lx = min(max(lx, 0), trackWidth - lw) }
        return CGRect(x: lx + flex.value.z, y: r.minY - dy + flex.value.w, width: lw, height: lh)
    }

    var contentScale: Double { 1 + 0.10 * min(max(lift.value, 0), 1) }

    // 26C5047e: LingeringOpacityModifier (0x1961319b0) and liftedPresentation
    // (0x196131b70) test progress > 0. The adapter prepares the first glass frame
    // on mouseDown, before the display link can sample the rising spring.
    var lensOpacity: Double {
        allowsLens && (pressed || lift.value > 0) ? 1 : 0
    }

    var restingOpacity: Double {
        if !allowsLens { return 1 }
        if pressed { return 0 }
        let dist = abs(centerX.value - targetCenterX)
        if lensOpacity > 0 && dist >= 8 { return 0 }
        let approach = lensOpacity > 0 ? min(max((8 - dist) / 6, 0), 1) : 1
        return (1 - min(max(lift.value, 0), 1)) * approach
    }

    var scaleX: Double { 1 + flex.value.x }
    var scaleY: Double { 1 + flex.value.y }
}

/// Pass-through host view placed BELOW _NSCoreHostingView so the sliding resting pill never covers text labels.
private final class GGSegmentedPillView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

// Additive compositor spring matching GGSegmentedLensParams.slideResponse / slideDamping (critically damped).
// Shared across lensView, pillLayer, and label portals so all layers stay in exact phase even when
// SwiftUI recreates CGDrawingLayers mid-flight or the main thread blocks on synchronous tab work.
private struct GGActiveSlide {
    let toX: Double
    let d0: Double
    let v0: Double
    let beginTime: CFTimeInterval
    let duration: CFTimeInterval

    static let omega = 2 * Double.pi / GGSegmentedLensParams.slideResponse

    static func make(fromX: Double, toX: Double, velocity: Double, beginTime: CFTimeInterval) -> GGActiveSlide? {
        let d0 = fromX - toX
        guard abs(d0) > 1 else { return nil }
        let probe = CASpringAnimation(keyPath: "position.x")
        probe.mass = 1
        probe.stiffness = omega * omega
        probe.damping = 2 * omega * GGSegmentedLensParams.slideDamping
        probe.initialVelocity = velocity / (-d0)
        return GGActiveSlide(toX: toX, d0: d0, v0: velocity, beginTime: beginTime, duration: probe.settlingDuration)
    }

    func offset(at now: CFTimeInterval) -> Double {
        let dt = now - beginTime
        guard dt > 0 else { return d0 }
        guard dt < duration else { return 0 }
        return exp(-Self.omega * dt) * (d0 + (v0 + Self.omega * d0) * dt)
    }

    func velocity(at now: CFTimeInterval) -> Double {
        let dt = now - beginTime
        guard dt > 0 else { return v0 }
        guard dt < duration else { return 0 }
        return exp(-Self.omega * dt) * (v0 - Self.omega * (v0 + Self.omega * d0) * dt)
    }

    func animation(inverted: Bool = false) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: "position.x")
        spring.isAdditive = true
        spring.mass = 1
        spring.stiffness = Self.omega * Self.omega
        spring.damping = 2 * Self.omega * GGSegmentedLensParams.slideDamping
        spring.fromValue = inverted ? -d0 : d0
        spring.toValue = 0
        spring.initialVelocity = v0 / (-d0)
        spring.duration = duration
        spring.beginTime = beginTime
        spring.fillMode = .backwards
        return spring
    }
}

// Mirror individual drawing layers, not the host. Flattening the host loses the
// label-specific plusL/plusD blends in inactive windows and duplicates the native pill.
private final class GGSegmentContent {
    private let inside: CALayer, outside: CALayer
    private let cutout = CAShapeLayer(), capsule = CALayer(), magnifier = CALayer()
    private(set) weak var source: CALayer?

    init?(below lens: CALayer, source: CALayer) {
        guard let portal = NSClassFromString("CAPortalLayer") as? CALayer.Type,
              let parent = lens.superlayer else { return nil }
        self.source = source
        inside = portal.init()
        outside = portal.init()
        cutout.fillRule = .evenOdd
        outside.mask = cutout
        capsule.backgroundColor = CGColor.black
        magnifier.mask = capsule
        magnifier.addSublayer(inside)
        inside.setValue(source, forKey: "sourceLayer")
        outside.setValue(source, forKey: "sourceLayer")
        outside.setValue(true, forKey: "hidesSourceLayer")
        parent.insertSublayer(outside, below: lens)
        parent.insertSublayer(magnifier, below: lens)
    }

    func detach() {
        outside.setValue(nil, forKey: "sourceLayer")
        inside.setValue(nil, forKey: "sourceLayer")
        outside.removeFromSuperlayer()
        magnifier.removeFromSuperlayer()
    }

    func update(frame: CGRect, zoom: CGFloat) {
        guard let source, let parent = magnifier.superlayer else { return }
        let rect = parent.convert(frame, to: source)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        // CAPortalLayer reproduces the source around its center, not its top left.
        let anchor = CGPoint(x: source.bounds.midX, y: source.bounds.midY)
        outside.bounds = source.bounds
        outside.position = source.convert(anchor, to: parent)
        outside.compositingFilter = source.compositingFilter
        magnifier.compositingFilter = source.compositingFilter
        outside.opacity = source.opacity
        magnifier.opacity = source.opacity
        // Keep the mask's local origin at the moving lens center. The source moves
        // backwards inside it, so changing zoom never shifts the center sample.
        let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
        magnifier.position = CGPoint(x: frame.midX, y: frame.midY)
        magnifier.bounds = local.applying(CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom))
        magnifier.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))
        inside.bounds = source.bounds
        inside.position = CGPoint(x: anchor.x - center.x, y: anchor.y - center.y)
        let radius = min(rect.width, rect.height) / 2
        capsule.frame = magnifier.bounds
        capsule.cornerRadius = radius / zoom
        cutout.bounds = CGRect.zero.insetBy(dx: -parent.bounds.width, dy: -parent.bounds.height)
        cutout.position = center
        let hole = CGMutablePath()
        hole.addRect(cutout.bounds)
        hole.addRoundedRect(in: local, cornerWidth: radius, cornerHeight: radius)
        cutout.path = hole
    }

    // Match the compositor slide while the main thread is unavailable.
    func slide(_ active: GGActiveSlide?) {
        for layer in [cutout, magnifier, inside] {
            layer.removeAnimation(forKey: "gg.segmentSlide")
            if let active {
                layer.add(active.animation(inverted: layer === inside), forKey: "gg.segmentSlide")
            }
        }
    }
}

/// Per-control overlay (subview of NSSegmentedControl, passes all hit tests through) driving the sliding pill and glass lens.
final class GGSegmentedLensOverlay: NSView {
    private weak var control: NSSegmentedControl?
    var model = GGSegmentedLensModel()
    private let pillView = GGSegmentedPillView(frame: .zero)
    private let pillLayer = CALayer()
    private let pillFill1 = CALayer()
    private let pillFill2 = CALayer()
    private var lensView: NSView?
    private var labels: [GGSegmentContent] = []

    private func clearLabels() {
        labels.forEach { $0.detach() }
        labels.removeAll()
    }

    private func updateLabels(below lens: CALayer, frame: CGRect) {
        let sources = hostingView()?.layer?.sublayers?.filter {
            !$0.isHidden && NSStringFromClass(type(of: $0)).hasSuffix("CGDrawingLayer")
        } ?? []
        if !labels.elementsEqual(sources, by: { $0.source === $1 }) {
            clearLabels()
            labels = sources.compactMap { GGSegmentContent(below: lens, source: $0) }
            labels.forEach { $0.slide(activeSlide) }
        }
        labels.forEach { $0.update(frame: frame, zoom: model.contentScale) }
    }
    private weak var nativeHost: NSView?
    private let hiddenNativeLayers = NSMapTable<CALayer, NSNumber>.weakToStrongObjects()
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var buttonUpSince: CFTimeInterval?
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

    private func findNativePillHosts() -> [NSView] {
        guard let host = hostingView() else { return [] }
        return host.subviews.filter { NSStringFromClass(type(of: $0)).contains("LiftPortalEffect") }
    }

    private func findNativePillHost() -> NSView? {
        findNativePillHosts().first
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

    private func ensureLensView() -> Bool {
        if lensView != nil { return true }
        guard let host = ggMakeSegmentLens() else { return false }
        host.isHidden = true
        addSubview(host)
        lensView = host
        return true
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

    private func suppressNativeLayer(_ layer: CALayer) {
        if hiddenNativeLayers.object(forKey: layer) == nil {
            hiddenNativeLayers.setObject(NSNumber(value: layer.opacity), forKey: layer)
        }
        layer.opacity = 0
    }

    func hideNativePill(_ hide: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if hide {
            let hosts = findNativePillHosts()
            if let first = hosts.first { nativeHost = first }
            // WindowPortal may render the source outside this wrapper's opacity group.
            // Suppress its drawing faces across all active portal hosts, not just one wrapper.
            let targets = hosts.isEmpty ? [nativeHost].compactMap { $0 } : hosts
            for h in targets {
                if let layer = h.layer { leafPillLayers(in: layer).forEach(suppressNativeLayer) }
            }
        }
        if hide, let control {
            // A shared track can be inset from the control (Calendar: 181pt in 188pt).
            // A pressed face fits one segment; do not classify it by the whole control width.
            let maxW = (0..<control.segmentCount).compactMap { segmentRect($0)?.width }.max() ?? 0
            for sl in hostingView()?.layer?.sublayers ?? [] {
                if type(of: sl) == CALayer.self && sl.backgroundColor != nil && sl.bounds.width > 4 && sl.bounds.width <= maxW {
                    suppressNativeLayer(sl)
                }
            }
        } else {
            for case let layer as CALayer in hiddenNativeLayers.keyEnumerator() {
                layer.opacity = hiddenNativeLayers.object(forKey: layer)?.floatValue ?? 1
            }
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
        buttonUpSince = nil
        needsLayout = true
        pressStartPoint = point
        startedOnSelected = (hitIdx == originSegment)
        grabOffsetX = startedOnSelected ? (point.x - startRect.midX) : 0
        ensurePillViewBelowHost()
        model.controlSize = control.controlSize
        model.allowsLens = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        guard !model.allowsLens || ensureLensView() else { return }
        model.beginPress(from: startRect, target: targetRect, cornerRadius: Double(pillLayer.cornerRadius), trackWidth: Double(control.bounds.width))
        hideNativePill(true)
        applyVisuals()
        // Submit the additive compositor slide immediately so a fast click or back-to-back
        // click whose mouseUp action blocks the main thread still animates on WindowServer.
        CATransaction.flush()
        startTicking()
    }

    private func applyLandingOpacity(_ rOp: Float) {
        guard !model.pressed && abs(model.centerX.value - model.targetCenterX) < 8, let layer = nativeHost?.layer else { return }
        for face in leafPillLayers(in: layer) {
            if let opacity = hiddenNativeLayers.object(forKey: face) { face.opacity = opacity.floatValue * rOp }
        }
    }

    override func layout() {
        super.layout()
        // AppKit inserts pressed highlights and recreated selection pills during layout,
        // potentially before the next display-link tick.
        if model.active {
            hideNativePill(true)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            applyLandingOpacity(Float(model.restingOpacity))
            CATransaction.commit()
        }
    }

    func updateDrag(to point: NSPoint) {
        guard model.pressed, let control else { return }
        if !model.dragging && abs(point.x - pressStartPoint.x) < 6 { return }
        guard let first = pillRect(for: 0), let last = pillRect(for: control.segmentCount - 1) else { return }
        let fade = 1 - min(max((abs(point.x - pressStartPoint.x) - 16) / 32, 0), 1)
        let desiredCenter = point.x - (startedOnSelected ? grabOffsetX * fade : 0)
        let hoverIdx = segmentIndex(atX: desiredCenter) ?? max(0, control.selectedSegment)
        let hoverWidth = pillRect(for: hoverIdx)?.width ?? first.width
        let minCenter = first.minX + hoverWidth / 2
        let maxCenter = last.maxX - hoverWidth / 2
        let clampedX = minCenter <= maxCenter ? min(max(desiredCenter, minCenter), maxCenter) : (first.minX + last.maxX) / 2
        model.updateDrag(centerX: Double(clampedX), width: Double(hoverWidth))
    }

    func prepareRelease(at point: NSPoint) {
        guard model.pressed, model.dragging, let control else { return }
        let idx = segmentIndex(atX: point.x) ?? control.selectedSegment
        guard let rect = pillRect(for: idx) else { return }
        model.dragging = false
        model.targetCenterX = Double(rect.midX)
        model.targetWidth = Double(rect.width)
        applyVisuals()
        CATransaction.flush()
    }

    func endPress(finalSegment: Int, releasedAt: CFTimeInterval = CACurrentMediaTime()) {
        guard model.pressed else { return }
        if let endRect = pillRect(for: finalSegment) {
            // Sample only the actual press duration up to mouseUp with pressed=true, never
            // synchronous app action work that ran after release.
            if lastTick > 0 && releasedAt > lastTick {
                _ = model.step(dt: releasedAt - lastTick, allowLens: model.allowsLens)
                lastTick = releasedAt
            }
            model.endPress(target: endRect)
            let now = CACurrentMediaTime()
            if lastTick > 0 && now > lastTick {
                let settled = model.step(dt: now - lastTick, allowLens: model.allowsLens)
                lastTick = now
                if settled { finishImmediately(); return }
            }
            needsLayout = true
            hideNativePill(true)
            applyVisuals()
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
        let now = CACurrentMediaTime()
        // The physical button can be up before AppKit commits the new segment.
        // Normal stopTracking ends the press immediately. Only recover a missing
        // callback after 100 ms of consecutive button-up observations.
        if model.pressed && !GGFlexDriver.synthetic && NSEvent.pressedMouseButtons & 1 == 0 {
            if let buttonUpSince {
                if now - buttonUpSince >= 0.1 { endPress(finalSegment: control.selectedSegment) }
            } else {
                buttonUpSince = now
            }
        } else {
            buttonUpSince = nil
        }
        let dt = lastTick > 0 ? max(1.0 / 240, now - lastTick) : (1.0 / 60)
        lastTick = now

        let allowLens = lensView != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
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

    // AppKit can synchronously rebuild tab content on mouse-up. Let the compositor
    // continue the exact same critically-damped slide additively, never during a drag.
    private var activeSlide: GGActiveSlide?
    private func layerNow() -> CFTimeInterval {
        layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
    }
    private func clearSlideAnimations() {
        let key = "gg.segmentSlide"
        pillLayer.removeAnimation(forKey: key)
        lensView?.layer?.removeAnimation(forKey: key)
        labels.forEach { $0.slide(nil) }
    }
    private func syncSlide(now: CFTimeInterval) {
        if let slide = activeSlide {
            model.centerX.value = slide.toX + slide.offset(at: now)
            model.centerX.velocity = slide.velocity(at: now)
            if now >= slide.beginTime + slide.duration {
                activeSlide = nil
                clearSlideAnimations()
            }
        }
        let target = (!model.active || model.dragging) ? nil : model.targetCenterX
        if activeSlide?.toX == target { return }
        clearSlideAnimations()
        activeSlide = nil
        guard let target, let slide = GGActiveSlide.make(fromX: model.centerX.value, toX: target, velocity: model.centerX.velocity, beginTime: now) else { return }
        activeSlide = slide
        let key = "gg.segmentSlide"
        pillLayer.add(slide.animation(), forKey: key)
        lensView?.layer?.add(slide.animation(), forKey: key)
        labels.forEach { $0.slide(slide) }
    }

    private func applyVisuals() {
        let now = layerNow()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        syncSlide(now: now)
        let slideOffset = activeSlide?.offset(at: now) ?? 0
        let rf = model.restingFrame
        let lf = model.liftedFrame
        let rOp = Float(model.restingOpacity)
        let lOp = CGFloat(model.lensOpacity)

        // Fade the real LiftPortalEffect back under the descending lens. Its blend
        // filters don't render identically outside the native hosting hierarchy.
        let landing = !model.pressed && abs(model.centerX.value - model.targetCenterX) < 8 && nativeHost?.layer != nil
        if landing { applyLandingOpacity(rOp) }
        // A plusL copy outside its native group renders as a dark fill, not glass.
        pillLayer.isHidden = landing || lOp > 0 || rOp == 0
        pillLayer.frame = rf.offsetBy(dx: -slideOffset, dy: 0)
        pillLayer.opacity = rOp
        pillFill1.frame = pillLayer.bounds
        pillFill2.frame = pillLayer.bounds

        if lOp == 0 { clearLabels() }
        if let g = lensView {
            if lOp == 0 {
                g.isHidden = true
                g.layer?.transform = CATransform3DIdentity
            } else {
                let shiftedLF = lf.offsetBy(dx: -slideOffset, dy: 0)
                g.isHidden = false
                g.frame = shiftedLF
                g.alphaValue = lOp
                if let gl = g.layer {
                    let sx = model.scaleX, sy = model.scaleY
                    updateLabels(below: gl, frame: shiftedLF.insetBy(dx: lf.width * (1 - sx) / 2, dy: lf.height * (1 - sy) / 2))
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
        activeSlide = nil
        clearSlideAnimations()
        model.reset()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        clearLabels()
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
                let releaseTime = CACurrentMediaTime()
                if up != 0, Thread.isMainThread, let ctrl = view as? NSSegmentedControl,
                   let o = GGSegmentedLensDriver.shared.overlays.object(forKey: ctrl), o.model.pressed, o.model.dragging {
                    o.prepareRelease(at: cur)
                }
                orig(me, sel, last, cur, view, up)
                if Thread.isMainThread, let ctrl = view as? NSSegmentedControl,
                   let o = GGSegmentedLensDriver.shared.overlays.object(forKey: ctrl), o.model.pressed {
                    o.endPress(finalSegment: ctrl.selectedSegment, releasedAt: releaseTime)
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
    guard ggSegmentMaterialSupported(),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "rectForSegment:inFrame:", "{CGRect={CGPoint=dd}{CGSize=dd}}56@0:8q16{CGRect={CGPoint=dd}{CGSize=dd}}24", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "startTrackingAt:inView:", "c40@0:8{CGPoint=dd}16@32", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "continueTracking:at:inView:", "c56@0:8{CGPoint=dd}16{CGPoint=dd}32@48", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "stopTracking:at:inView:mouseIsUp:", "v60@0:8{CGPoint=dd}16{CGPoint=dd}32@48c56", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "setSelectedSegment:", "v24@0:8q16", false),
          ggCheckMethod("segmentedLens", "NSSegmentedCell", "setSelected:forSegment:", "v28@0:8c16q20", false) else { return }
    GGSegmentedLensDriver.shared.install()
    ggFeatureLog("segmentedLens", true, "checks passed")
}
