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
    var trackMinX = 0.0
    var trackMaxX = 0.0
    var dragTranslation = 0.0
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
        dragTranslation = 0
    }

    mutating func beginSlide(from startRect: CGRect, to endRect: CGRect, cornerRadius: Double, trackWidth tw: Double = 0, trackMinX minX: Double = 0, trackMaxX maxX: Double = 0) {
        if !active { snap(to: startRect, cornerRadius: cornerRadius) }
        dragTranslation = 0
        targetCenterX = Double(endRect.midX)
        targetWidth = Double(endRect.width)
        pillY = Double(endRect.minY)
        pillHeight = Double(endRect.height)
        restingCornerRadius = cornerRadius
        if maxX > minX { trackMinX = minX; trackMaxX = maxX }
        else if tw > 0 { trackMinX = 0; trackMaxX = tw }
        active = true
    }

    mutating func beginPress(from startRect: CGRect, target endRect: CGRect, cornerRadius: Double, trackWidth tw: Double = 0, trackMinX minX: Double = 0, trackMaxX maxX: Double = 0) {
        if !active { snap(to: startRect, cornerRadius: cornerRadius) }
        pressed = true
        dragging = false
        dragTranslation = 0
        targetCenterX = Double(endRect.midX)
        targetWidth = Double(endRect.width)
        pillY = Double(endRect.minY)
        pillHeight = Double(endRect.height)
        restingCornerRadius = cornerRadius
        if maxX > minX { trackMinX = minX; trackMaxX = maxX }
        else if tw > 0 { trackMinX = 0; trackMaxX = tw }
        if !active {
            flex.step(center: CGPoint(x: restingFrame.midX, y: restingFrame.midY), size: restingFrame.size, tracking: false, dt: 0)
        }
        active = true
    }

    // 26C5047e 0x196132f4c: direct 1:1 pointer translation added to unexpanded active segment rect (zero deadzone, fixed initial width).
    mutating func updateDrag(translation tx: Double) {
        dragging = true
        dragTranslation = tx
    }

    mutating func updateDrag(centerX cx: Double, width w: Double) {
        dragging = true
        dragTranslation = 0
        centerX = GGSpring(value: cx, velocity: 0)
        targetCenterX = cx
        targetWidth = w
    }

    mutating func endPress(target endRect: CGRect) {
        let curMidX = Double(restingFrame.midX)
        let prevTx = dragTranslation
        let wasDragging = dragging
        pressed = false
        dragging = false
        dragTranslation = 0
        if wasDragging {
            let clamped = abs(curMidX - (centerX.value + prevTx)) > 0.01
            centerX = GGSpring(value: curMidX, velocity: clamped ? 0 : centerX.velocity)
        }
        targetCenterX = Double(endRect.midX)
        targetWidth = Double(endRect.width)
        pillY = Double(endRect.minY)
        pillHeight = Double(endRect.height)
    }

    mutating func reset() {
        pressed = false; dragging = false; active = false
        dragTranslation = 0
        lift = GGSpring(value: 0, velocity: 0)
        flex = GGSegmentFlex()
        centerX.velocity = 0; width.velocity = 0
    }

    /// Advances all springs by `dt`. Returns true once completely settled at rest.
    mutating func step(dt: Double, allowLens: Bool, canSettle: Bool = true,
                       stepSlide: Bool = true, stepLift: Bool = true,
                       beforeSubstep: ((inout GGSegmentedLensModel, Double) -> Void)? = nil) -> Bool {
        // Catch up to the compositor after a synchronous tab reload, bounded to one spring tail.
        var h = min(dt, dragging ? 0.1 : 0.5)
        var elapsed = 0.0
        let frame = 1.0 / 60
        while h > frame {
            elapsed += frame
            beforeSubstep?(&self, elapsed)
            if advance(frame, allowLens: allowLens, canSettle: canSettle, stepSlide: stepSlide, stepLift: stepLift) { return true }
            h -= frame
        }
        elapsed += h
        beforeSubstep?(&self, elapsed)
        return advance(h, allowLens: allowLens, canSettle: canSettle, stepSlide: stepSlide, stepLift: stepLift)
    }

    private mutating func advance(_ h: Double, allowLens: Bool, canSettle: Bool,
                                  stepSlide: Bool, stepLift: Bool) -> Bool {
        // 26C5047e 0x196131708: activeSegmentIndex always animates with spring(response: 0.35, dampingFraction: 1.0).
        if stepSlide {
            centerX.step(to: targetCenterX, response: GGSegmentedLensParams.slideResponse, damping: GGSegmentedLensParams.slideDamping, dt: h)
            width.step(to: targetWidth, response: GGSegmentedLensParams.slideResponse, damping: GGSegmentedLensParams.slideDamping, dt: h)
        }

        allowsLens = allowLens
        // 26C5047e 0x1961317b0: isLensing animates lift, scale, and opacities with spring(response: 0.25, dampingFraction: 1.0).
        if stepLift {
            lift.step(to: pressed && allowLens ? 1 : 0, response: GGSegmentedLensParams.liftResponse,
                      damping: GGSegmentedLensParams.liftDamping, dt: h)
        }
        if lensOpacity > 0 {
            let rf = restingFrame
            flex.step(center: CGPoint(x: rf.midX, y: rf.midY), size: rf.size,
                      tracking: dragging, dt: h)
        } else {
            flex = GGSegmentFlex()
        }

        // Settle the adapter's spring tail to zero before removing the presentation.
        let lensDone = lift.value < 0.008 && abs(lift.velocity) < 0.10
        let done = canSettle && !pressed && !dragging && dragTranslation == 0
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
        var minX = centerX.value + dragTranslation - w / 2
        // 26C5047e 0x196132f4c: clamp the unexpanded rect inside the track bounds, never the expanded glass capsule.
        if trackMaxX - trackMinX > w {
            minX = min(max(minX, trackMinX), trackMaxX - w)
        }
        return CGRect(x: minX, y: pillY, width: w, height: max(1, pillHeight))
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
        // 26C5047e 0x19612c3b0..418: expanded glass capsule stays symmetrically centered on restingFrame.
        return CGRect(x: r.minX - dx + flex.value.z, y: r.minY - dy + flex.value.w, width: lw, height: lh)
    }

    var contentScale: Double { 1 + 0.10 * min(max(lift.value, 0), 1) }

    // 26C5047e 0x19612f41c..430 & 0x196130204..218: glass opacity and resting pill opacity
    // crossfade smoothly with the 0.25/1.0 lift spring (no binary plateau or dist<8 delay).
    var lensOpacity: Double {
        allowsLens ? min(max(lift.value, 0), 1) : 0
    }

    var restingOpacity: Double {
        allowsLens ? (1 - min(max(lift.value, 0), 1)) : 1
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
struct GGActiveSlide {
    let toX: Double
    let d0: Double
    let v0: Double
    let fromW: Double
    let toW: Double
    let vw0: Double
    let beginTime: CFTimeInterval
    let duration: CFTimeInterval

    static let omega = 2 * Double.pi / GGSegmentedLensParams.slideResponse

    private static func settlingDuration(d0: Double, v0: Double) -> CFTimeInterval {
        let safeD: Double
        if abs(d0) >= 1e-3 {
            safeD = d0
        } else if abs(v0) >= 0.5 {
            safeD = v0 > 0 ? -1e-3 : 1e-3
        } else {
            return 0
        }
        let probe = CASpringAnimation(keyPath: "position.x")
        probe.mass = 1
        probe.stiffness = omega * omega
        probe.damping = 2 * omega * GGSegmentedLensParams.slideDamping
        probe.initialVelocity = v0 / (-safeD)
        return probe.settlingDuration
    }

    static func make(fromX: Double, toX: Double, velocity: Double, fromW: Double, toW: Double, widthVelocity: Double, beginTime: CFTimeInterval) -> GGActiveSlide? {
        let d0 = fromX - toX
        let dw0 = fromW - toW
        guard abs(d0) > 1 || abs(velocity) > 2.5 || abs(dw0) > 1 || abs(widthVelocity) > 2.5 else { return nil }
        let dur = max(settlingDuration(d0: d0, v0: velocity), settlingDuration(d0: dw0, v0: widthVelocity))
        guard dur > 0 else { return nil }
        return GGActiveSlide(toX: toX, d0: d0, v0: velocity, fromW: fromW, toW: toW, vw0: widthVelocity, beginTime: beginTime, duration: dur)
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

    func width(at now: CFTimeInterval) -> Double {
        let dt = now - beginTime
        let dw0 = fromW - toW
        guard dt > 0 else { return fromW }
        guard dt < duration else { return toW }
        return max(1, toW + exp(-Self.omega * dt) * (dw0 + (vw0 + Self.omega * dw0) * dt))
    }

    func widthVelocity(at now: CFTimeInterval) -> Double {
        let dt = now - beginTime
        let dw0 = fromW - toW
        guard dt > 0 else { return vw0 }
        guard dt < duration else { return 0 }
        return exp(-Self.omega * dt) * (vw0 - Self.omega * (vw0 + Self.omega * dw0) * dt)
    }

    func animation(anchorOffsetFactor: Double = 0) -> CASpringAnimation? {
        let dw0 = fromW - toW
        let d0Adj = d0 - anchorOffsetFactor * dw0
        let v0Adj = v0 - anchorOffsetFactor * vw0
        let safeD0: Double
        if abs(d0Adj) >= 1e-3 {
            safeD0 = d0Adj
        } else if abs(v0Adj) >= 0.5 {
            safeD0 = v0Adj > 0 ? -1e-3 : 1e-3
        } else {
            return nil
        }
        let spring = CASpringAnimation(keyPath: "position.x")
        spring.isAdditive = true
        spring.mass = 1
        spring.stiffness = Self.omega * Self.omega
        spring.damping = 2 * Self.omega * GGSegmentedLensParams.slideDamping
        spring.fromValue = safeD0
        spring.toValue = 0
        spring.initialVelocity = v0Adj / (-safeD0)
        spring.duration = anchorOffsetFactor == 0 ? duration : max(duration, spring.settlingDuration)
        spring.beginTime = beginTime
        spring.fillMode = .backwards
        return spring
    }

    func scaleXAnimation(nativeWidth: Double) -> CASpringAnimation? {
        guard nativeWidth > 1 else { return nil }
        let rawFrom = fromW / nativeWidth
        let scaleTo = toW / nativeWidth
        let rawDelta = scaleTo - rawFrom
        let vScale = vw0 / nativeWidth
        let scaleFrom: Double
        let delta: Double
        if abs(rawDelta) >= 1e-3 {
            scaleFrom = rawFrom
            delta = rawDelta
        } else if abs(vScale) >= 0.01 {
            delta = vScale > 0 ? 1e-3 : -1e-3
            scaleFrom = scaleTo - delta
        } else {
            return nil
        }
        let spring = CASpringAnimation(keyPath: "transform.scale.x")
        spring.isAdditive = false
        spring.mass = 1
        spring.stiffness = Self.omega * Self.omega
        spring.damping = 2 * Self.omega * GGSegmentedLensParams.slideDamping
        spring.fromValue = scaleFrom
        spring.toValue = scaleTo
        spring.initialVelocity = vScale / delta
        spring.duration = max(duration, spring.settlingDuration)
        spring.beginTime = beginTime
        spring.fillMode = .both
        spring.isRemovedOnCompletion = false
        return spring
    }
}

// Bidirectional additive compositor spring matching GGSegmentedLensParams.liftResponse / liftDamping (0.25 / 1.0).
// Runs glass-lens / resting-pill opacity crossfade on WindowServer across both press (0 -> 1) and release (lift -> 0),
// so the pill never disappears at t=0 or stalls across synchronous app tab-reload blocks.
struct GGActiveLift {
    let to: Double
    let d0: Double
    let v0: Double
    let beginTime: CFTimeInterval
    let duration: CFTimeInterval

    static let omega = 2 * Double.pi / GGSegmentedLensParams.liftResponse

    static func make(from value: Double, to target: Double, velocity: Double, beginTime: CFTimeInterval) -> GGActiveLift? {
        let d0 = value - target
        guard abs(d0) > 0.008 || (abs(d0) >= 1e-4 && abs(velocity) >= 0.10) else { return nil }
        let probe = CASpringAnimation(keyPath: "opacity")
        probe.mass = 1
        probe.stiffness = omega * omega
        probe.damping = 2 * omega * GGSegmentedLensParams.liftDamping
        probe.initialVelocity = velocity / (-d0)
        return GGActiveLift(to: target, d0: d0, v0: velocity, beginTime: beginTime, duration: probe.settlingDuration)
    }

    func offset(at now: CFTimeInterval) -> Double {
        let dt = now - beginTime
        guard dt > 0 else { return d0 }
        guard dt < duration else { return 0 }
        return exp(-Self.omega * dt) * (d0 + (v0 + Self.omega * d0) * dt)
    }

    func value(at now: CFTimeInterval) -> Double {
        max(0, min(1, to + offset(at: now)))
    }

    func velocity(at now: CFTimeInterval) -> Double {
        let dt = now - beginTime
        guard dt > 0 else { return v0 }
        guard dt < duration else { return 0 }
        return exp(-Self.omega * dt) * (v0 - Self.omega * (v0 + Self.omega * d0) * dt)
    }

    func animation(scale: Double = 1.0) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: "opacity")
        spring.isAdditive = true
        spring.mass = 1
        spring.stiffness = Self.omega * Self.omega
        spring.damping = 2 * Self.omega * GGSegmentedLensParams.liftDamping
        spring.fromValue = Float(d0 * scale)
        spring.toValue = Float(0)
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
        // CAPortalLayer reproduces the source around its center, not its top left.
        let anchor = CGPoint(x: source.bounds.midX, y: source.bounds.midY)
        let sourceCenter = source.convert(anchor, to: parent)
        outside.bounds = source.bounds
        outside.position = sourceCenter
        outside.compositingFilter = source.compositingFilter
        outside.opacity = source.opacity

        // 26C5047e 0x19612f848..88c: scale each segment around its own center inside a moving capsule mask
        // so glyphs crossing the lens rim never drift into a dead zone.
        magnifier.frame = parent.bounds
        magnifier.compositingFilter = source.compositingFilter
        magnifier.opacity = source.opacity
        inside.bounds = source.bounds
        inside.position = sourceCenter
        inside.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))

        let radius = min(frame.width, frame.height) / 2
        capsule.bounds = CGRect(origin: .zero, size: frame.size)
        capsule.position = CGPoint(x: frame.midX, y: frame.midY)
        capsule.cornerRadius = radius
        capsule.cornerCurve = .circular

        let rect = parent.convert(frame, to: source)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
        cutout.bounds = CGRect.zero.insetBy(dx: -parent.bounds.width, dy: -parent.bounds.height)
        cutout.position = center
        let hole = CGMutablePath()
        hole.addRect(cutout.bounds)
        hole.addRoundedRect(in: local, cornerWidth: radius, cornerHeight: radius)
        cutout.path = hole
    }

    // Match the compositor slide on both complementary masks while inside stays anchored at its segment center.
    func slide(_ active: GGActiveSlide?) {
        for layer in [cutout, capsule] {
            layer.removeAnimation(forKey: "gg.segmentSlide")
            if let anim = active?.animation() {
                layer.add(anim, forKey: "gg.segmentSlide")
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
    private var pillFills: [CALayer] = []
    private var pillFillBaseOpacities: [Float] = []
    private var sampledAccentPill = false
    private var lensView: NSView?
    private var labels: [GGSegmentContent] = []

    private func clearLabels() {
        labels.forEach { $0.detach() }
        labels.removeAll()
    }

    private func labelSources() -> [CALayer] {
        guard let host = hostingView(), let root = host.layer else { return [] }
        let portalLayers = Set(findNativePillHosts().compactMap { $0.layer })
        var out: [CALayer] = []
        func walk(_ layer: CALayer) {
            if layer.isHidden || portalLayers.contains(layer) { return }
            let name = NSStringFromClass(type(of: layer))
            if name.hasSuffix("CGDrawingLayer") || name.hasSuffix("ImageLayer") {
                out.append(layer)
                return
            }
            for sub in layer.sublayers ?? [] { walk(sub) }
        }
        walk(root)
        return out
    }

    private func updateLabels(below lens: CALayer, frame: CGRect) {
        let sources = labelSources()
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
    var onMetrics: ((Double, Double, Double, Double, Double) -> Void)?

    init(control: NSSegmentedControl) {
        self.control = control
        super.init(frame: control.bounds)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        pillView.wantsLayer = true
        pillView.autoresizingMask = [.width, .height]
        pillView.layer?.allowsGroupOpacity = false
        pillLayer.isHidden = true
        pillLayer.masksToBounds = false
        pillLayer.allowsGroupOpacity = false
        pillLayer.cornerCurve = .continuous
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
        findNativePillHosts().first { h in
            guard let l = h.layer else { return false }
            return !leafPillLayers(in: l).isEmpty
        }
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

    private static func isChromatic(_ color: CGColor?) -> Bool {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = color?.converted(to: space, intent: .defaultIntent, options: nil),
              let comps = c.components, comps.count >= 4, comps[3] > 0.5 else { return false }
        let hi = max(comps[0], max(comps[1], comps[2]))
        let lo = min(comps[0], min(comps[1], comps[2]))
        return hi - lo > 0.08
    }

    /// Samples the native LiftPortalEffect pill's exact fill color(s), blend mode, corner radius, and segment insets.
    private func sampleNativePillStyle() {
        guard let control, let host = findNativePillHost(), let hl = host.layer else { return }
        nativeHost = host
        let leaves = leafPillLayers(in: hl)
        guard let first = leaves.first else { return }

        sampledAccentPill = leaves.contains { Self.isChromatic($0.backgroundColor) }

        CATransaction.begin(); CATransaction.setDisableActions(true)
        pillLayer.cornerRadius = first.cornerRadius
        pillLayer.cornerCurve = first.cornerCurve
        while pillFills.count < leaves.count {
            let fill = CALayer()
            pillLayer.addSublayer(fill)
            pillFills.append(fill)
        }
        while pillFills.count > leaves.count {
            pillFills.removeLast().removeFromSuperlayer()
        }
        pillFillBaseOpacities = leaves.map { leaf in
            hiddenNativeLayers.object(forKey: leaf)?.floatValue ?? leaf.opacity
        }
        for (fill, leaf) in zip(pillFills, leaves) {
            fill.backgroundColor = leaf.backgroundColor
            fill.compositingFilter = leaf.compositingFilter
            fill.filters = leaf.filters
            fill.cornerRadius = leaf.cornerRadius > 0 ? leaf.cornerRadius : first.cornerRadius
            fill.cornerCurve = leaf.cornerCurve
            fill.masksToBounds = false
            fill.isHidden = false
        }
        CATransaction.commit()

        let sel = control.selectedSegment
        guard sel >= 0, sel < control.segmentCount, let segRect = segmentRect(sel), segRect.width > 1 else { return }
        if let ctrlLayer = control.layer {
            let pr = first.convert(first.bounds, to: ctrlLayer)
            // Require horizontal alignment so rapid clicks do not measure a stale LiftPortalEffect from the prior segment.
            if pr.width > 1 && pr.height > 1 && pr.width <= segRect.width + 2 && abs(pr.midX - segRect.midX) < 12 {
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
                if model.active {
                    let (tMin, tMax) = trackBounds(for: control)
                    model.trackMinX = tMin
                    model.trackMaxX = tMax
                }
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

    private func ensureLensView(initialSize: CGSize) -> Bool {
        if lensView != nil { return true }
        guard let host = ggMakeSegmentLens() else { return false }
        host.isHidden = true
        host.frame = CGRect(origin: .zero, size: initialSize)
        addSubview(host)
        // Lay out CASDFElementLayer and run applyControlOptics before the first visible frame.
        host.layoutSubtreeIfNeeded()
        lensView = host
        return true
    }

    private func shouldAllowLens(_ control: NSSegmentedControl) -> Bool {
        // 26C5047e 0x18b3c501c, 0x19612bb40, 0x1960c2884: never lift untinted clear glass over white-on-accent text.
        !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            && control.selectedSegmentBezelColor == nil
            && !sampledAccentPill
    }

    private func trackBounds(for control: NSSegmentedControl) -> (Double, Double) {
        if let first = pillRect(for: 0), let last = pillRect(for: control.segmentCount - 1), last.maxX > first.minX {
            return (Double(first.minX), Double(last.maxX))
        }
        return (0, Double(control.bounds.width))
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

    private func suppressNativeLayersInTransaction() {
        let hosts = findNativePillHosts()
        if let first = hosts.first { nativeHost = first }
        // WindowPortal may render the source outside this wrapper's opacity group.
        // Suppress its drawing faces across all active portal hosts, not just one wrapper.
        let targets = hosts.isEmpty ? [nativeHost].compactMap { $0 } : hosts
        for h in targets {
            if let layer = h.layer { leafPillLayers(in: layer).forEach(suppressNativeLayer) }
        }
        guard let control else { return }
        // A shared track can be inset from the control (Calendar: 181pt in 188pt).
        // A pressed face fits one segment; do not classify it by the whole control width.
        let maxW = (0..<control.segmentCount).compactMap { segmentRect($0)?.width }.max() ?? 0
        for sl in hostingView()?.layer?.sublayers ?? [] {
            guard type(of: sl) == CALayer.self && sl.backgroundColor != nil else { continue }
            // Pressed-segment highlight
            if sl.bounds.width > 4 && sl.bounds.width <= maxW {
                suppressNativeLayer(sl)
            } else if model.allowsLens && (model.pressed || model.lift.value > 0 || activeLift != nil) && sl.bounds.width <= 2 && sl.bounds.height > 4 {
                // 26C5047e 0x1960c3e90..3fe8: lensing controls remove 1pt vertical dividers.
                suppressNativeLayer(sl)
            }
        }
    }

    func hideNativePill(_ hide: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if hide {
            suppressNativeLayersInTransaction()
        } else {
            for case let layer as CALayer in hiddenNativeLayers.keyEnumerator() {
                layer.removeAnimation(forKey: "gg.segmentSlide")
                layer.removeAnimation(forKey: "gg.segmentScaleX")
                layer.removeAnimation(forKey: "gg.segmentLift")
                layer.transform = CATransform3DIdentity
                layer.opacity = hiddenNativeLayers.object(forKey: layer)?.floatValue ?? 1
            }
            hiddenNativeLayers.removeAllObjects()
        }
        CATransaction.commit()
    }

    private func usesNativeLandingCrossfade() -> Bool {
        model.allowsLens && !sampledAccentPill
    }

    private func allNativePillFaces() -> [CALayer] {
        let hosts = findNativePillHosts()
        let targets = hosts.isEmpty ? [nativeHost].compactMap { $0 } : hosts
        return targets.compactMap { $0.layer }.flatMap { leafPillLayers(in: $0) }
    }

    private func clearNativeLandingStateInTransaction() {
        for face in allNativePillFaces() {
            face.removeAnimation(forKey: "gg.segmentSlide")
            face.removeAnimation(forKey: "gg.segmentScaleX")
            face.removeAnimation(forKey: "gg.segmentLift")
            face.transform = CATransform3DIdentity
        }
    }

    private func nativeFaceMidX(_ face: CALayer, in ctrlLayer: CALayer) -> Double {
        let ap = face.anchorPoint
        let ox = face.bounds.midX - (face.bounds.minX + face.bounds.width * ap.x)
        let oy = face.bounds.midY - (face.bounds.minY + face.bounds.height * ap.y)
        let center = CGPoint(x: face.position.x + ox, y: face.position.y + oy)
        return Double((face.superlayer?.convert(center, to: ctrlLayer) ?? center).x)
    }

    // 26C5047e 0x196130204..218 & 0x19612f41c..430: slide and crossfade ONE active native LiftPortalEffect
    // pill across both press (1 -> 0) and release (0 -> 1) inside its native toolbar backdrop group so
    // restingOpacity + lensOpacity stays continuous from t=0 with zero disappearance or early destination ghost.
    private func applyNativePillInTransaction(_ rOp: Float, rf: CGRect) {
        guard let ctrlLayer = control?.layer else { return }
        let hosts = findNativePillHosts()
        let targets = hosts.isEmpty ? [nativeHost].compactMap { $0 } : hosts
        let destHost: NSView? = !model.pressed ? targets.first { h in
            guard let l = h.layer else { return false }
            return leafPillLayers(in: l).contains { abs(nativeFaceMidX($0, in: ctrlLayer) - model.targetCenterX) < 12 }
        } : nil
        let chosenHost = destHost ?? targets.first { h in
            guard let l = h.layer else { return false }
            return !leafPillLayers(in: l).isEmpty
        } ?? targets.first
        let destCenterX = model.dragging ? Double(rf.midX) : model.targetCenterX
        let destWidth = model.dragging ? Double(rf.width) : model.targetWidth

        for h in targets {
            guard let hl = h.layer else { continue }
            let isChosen = (h === chosenHost)
            for face in leafPillLayers(in: hl) {
                guard isChosen else {
                    face.removeAnimation(forKey: "gg.segmentSlide")
                    face.removeAnimation(forKey: "gg.segmentScaleX")
                    face.removeAnimation(forKey: "gg.segmentLift")
                    face.transform = CATransform3DIdentity
                    face.opacity = 0
                    continue
                }
                let nativeMidX = nativeFaceMidX(face, in: ctrlLayer)
                let nativeW = Double(face.bounds.width)
                let anchorOx = Double(face.bounds.midX - (face.bounds.minX + face.bounds.width * face.anchorPoint.x))
                let anchorFactor = nativeW > 1 ? anchorOx / nativeW : 0
                let baseOp = hiddenNativeLayers.object(forKey: face)?.floatValue ?? 1

                if let liftAnim = activeLift {
                    face.opacity = baseOp * Float(1 - liftAnim.to)
                    if face.animation(forKey: "gg.segmentLift") == nil {
                        face.add(liftAnim.animation(scale: -Double(baseOp)), forKey: "gg.segmentLift")
                    }
                } else {
                    face.removeAnimation(forKey: "gg.segmentLift")
                    face.opacity = baseOp * rOp
                }

                if let slide = activeSlide {
                    let scaleAnim = slide.scaleXAnimation(nativeWidth: nativeW)
                    let targetScaleX = nativeW > 1 ? destWidth / nativeW : 1.0
                    let shiftX = destCenterX - nativeMidX - (targetScaleX - 1.0) * anchorOx
                    if scaleAnim == nil && abs(targetScaleX - 1.0) > 0.005 {
                        face.transform = CATransform3DConcat(
                            CATransform3DMakeScale(targetScaleX, 1, 1),
                            CATransform3DMakeTranslation(shiftX, 0, 0)
                        )
                    } else if abs(shiftX) > 0.01 {
                        face.transform = CATransform3DMakeTranslation(shiftX, 0, 0)
                    } else {
                        face.transform = CATransform3DIdentity
                    }
                    if let faceSlideAnim = slide.animation(anchorOffsetFactor: scaleAnim != nil ? anchorFactor : 0) {
                        if face.animation(forKey: "gg.segmentSlide") == nil {
                            face.add(faceSlideAnim, forKey: "gg.segmentSlide")
                        }
                    } else {
                        face.removeAnimation(forKey: "gg.segmentSlide")
                    }
                    if let scaleAnim {
                        let curTo = (face.animation(forKey: "gg.segmentScaleX") as? CASpringAnimation)?.toValue as? Double
                        let wantTo = scaleAnim.toValue as? Double ?? 0
                        if curTo == nil || abs(curTo! - wantTo) > 0.005 {
                            face.removeAnimation(forKey: "gg.segmentScaleX")
                            face.add(scaleAnim, forKey: "gg.segmentScaleX")
                        }
                    } else {
                        face.removeAnimation(forKey: "gg.segmentScaleX")
                    }
                } else {
                    face.removeAnimation(forKey: "gg.segmentSlide")
                    face.removeAnimation(forKey: "gg.segmentScaleX")
                    let scaleX = nativeW > 1 ? Double(rf.width) / nativeW : 1.0
                    let shiftX = Double(rf.midX) - nativeMidX - (scaleX - 1.0) * anchorOx
                    if abs(scaleX - 1.0) > 0.005 || abs(shiftX) > 0.01 {
                        face.transform = CATransform3DConcat(
                            CATransform3DMakeScale(scaleX, 1, 1),
                            CATransform3DMakeTranslation(shiftX, 0, 0)
                        )
                    } else {
                        face.transform = CATransform3DIdentity
                    }
                }
            }
        }
    }

    func beginPress(at point: NSPoint, originSegment: Int) {
        guard let control, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              hostingView() != nil else { return }
        let hitIdx = segmentIndex(atX: point.x) ?? originSegment
        guard hitIdx >= 0, control.isEnabled(forSegment: hitIdx), segmentRect(hitIdx) != nil else { return }
        let preNow = layerNow()
        syncSlide(now: preNow)
        syncLift(now: preNow)
        clearLiftAnimations()
        activeLift = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        clearNativeLandingStateInTransaction()
        CATransaction.commit()
        sampleNativePillStyle()
        guard let targetRect = pillRect(for: hitIdx) else { return }
        let startRect = (originSegment >= 0 ? pillRect(for: originSegment) : nil) ?? targetRect
        buttonUpSince = nil
        needsLayout = true
        pressStartPoint = point
        ensurePillViewBelowHost()
        model.controlSize = control.controlSize
        model.allowsLens = shouldAllowLens(control)
        guard !model.allowsLens || ensureLensView(initialSize: startRect.size) else { return }
        let (tMin, tMax) = trackBounds(for: control)
        model.beginPress(from: startRect, target: targetRect, cornerRadius: Double(pillLayer.cornerRadius), trackMinX: tMin, trackMaxX: tMax)
        if model.allowsLens {
            let startNow = layerNow()
            if let liftAnim = GGActiveLift.make(from: model.lift.value, to: 1.0, velocity: model.lift.velocity, beginTime: startNow) {
                activeLift = liftAnim
                attachLiftAnimations(liftAnim)
            }
        }
        applyVisuals()
        // Submit the additive compositor slide and lift crossfade immediately so the resting pill
        // glides out and morphs into the glass lens from t=0 even if the main thread or display link stalls.
        CATransaction.flush()
        startTicking()
    }

    override func layout() {
        super.layout()
        // AppKit inserts pressed highlights and recreated selection pills during layout,
        // potentially before the next display-link tick. Combine suppression + crossfade in one transaction.
        if model.active {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            suppressNativeLayersInTransaction()
            if usesNativeLandingCrossfade() {
                applyNativePillInTransaction(Float(model.restingOpacity), rf: model.restingFrame)
            }
            CATransaction.commit()
        }
    }

    func updateDrag(to point: NSPoint) {
        guard model.pressed else { return }
        // 26C5047e 0x1960c6fb0 & 0x196132f4c: zero deadzone, direct 1:1 pointer translation.
        let tx = Double(point.x - pressStartPoint.x)
        if !model.dragging && abs(tx) <= 0.01 { return }
        model.updateDrag(translation: tx)
        applyVisuals()
    }

    // Runs BEFORE orig(stopTracking:at:inView:mouseIsUp:) so synchronous tab-reload blocks
    // (Calendar Year, Activity Monitor CPU/Network) still fade the lens smoothly on WindowServer.
    func prepareRelease(at point: NSPoint) {
        guard model.pressed, let control else { return }
        let now = layerNow()
        let hadActiveSlide = (activeSlide != nil)
        syncSlide(now: now)
        syncLift(now: now)
        if !hadActiveSlide && lastTick > 0 {
            let nowWall = CACurrentMediaTime()
            if nowWall > lastTick {
                _ = model.step(dt: min(nowWall - lastTick, 0.1), allowLens: model.allowsLens, canSettle: false, stepSlide: true, stepLift: false)
                lastTick = nowWall
            }
        }
        if model.dragging,
           control.bounds.contains(point),
           let idx = segmentIndex(atX: point.x),
           control.isEnabled(forSegment: idx),
           let rect = pillRect(for: idx) {
            let curMidX = Double(model.restingFrame.midX)
            let clamped = abs(curMidX - (model.centerX.value + model.dragTranslation)) > 0.01
            model.dragging = false
            model.dragTranslation = 0
            model.centerX = GGSpring(value: curMidX, velocity: clamped ? 0 : model.centerX.velocity)
            model.targetCenterX = Double(rect.midX)
            model.targetWidth = Double(rect.width)
        }
        if model.allowsLens {
            clearLiftAnimations()
            activeLift = nil
            if let liftAnim = GGActiveLift.make(from: model.lift.value, to: 0.0, velocity: model.lift.velocity, beginTime: now) {
                activeLift = liftAnim
                attachLiftAnimations(liftAnim)
            }
        }
        applyVisuals()
        CATransaction.flush()
    }

    func endPress(finalSegment: Int, releasedAt: CFTimeInterval = CACurrentMediaTime()) {
        guard model.pressed else { return }
        if let control {
            // Ensure SwiftUI has moved LiftPortalEffect to finalSegment and measured insets (e.g. originSegment == -1)
            // before computing endRect, trackBounds, or attaching landing transforms/animations.
            control.layoutSubtreeIfNeeded()
            if !measuredStyle { sampleNativePillStyle() }
            model.allowsLens = shouldAllowLens(control)
        }
        if let control, let endRect = pillRect(for: finalSegment) {
            let now = layerNow()
            let hadActiveSlide = (activeSlide != nil)
            let hadActiveLift = (activeLift != nil)
            let wasDescending = (activeLift?.to == 0.0)
            syncSlide(now: now)
            syncLift(now: now)
            let (tMin, tMax) = trackBounds(for: control)
            model.trackMinX = tMin
            model.trackMaxX = tMax
            if !wasDescending && activeLift != nil {
                clearLiftAnimations()
                activeLift = nil
            }
            var advanced = false
            if !hadActiveSlide && lastTick > 0 && releasedAt > lastTick {
                _ = model.step(dt: min(releasedAt - lastTick, 0.1), allowLens: model.allowsLens, canSettle: false, stepSlide: true, stepLift: false)
                advanced = true
            }
            if !hadActiveLift && lastTick > 0 && releasedAt > lastTick {
                // Cap pre-release catch-up so a starved press never blooms late right on mouse-up.
                _ = model.step(dt: min(releasedAt - lastTick, 1.0 / 30.0), allowLens: model.allowsLens, canSettle: false, stepSlide: false, stepLift: true)
                advanced = true
            }
            if advanced { lastTick = releasedAt }
            model.endPress(target: endRect)
            if !wasDescending && model.allowsLens,
               let liftAnim = GGActiveLift.make(from: model.lift.value, to: 0.0, velocity: model.lift.velocity, beginTime: now) {
                activeLift = liftAnim
                attachLiftAnimations(liftAnim)
            }
            lastTick = CACurrentMediaTime()
            let done = !model.pressed && !model.dragging && model.dragTranslation == 0
                && abs(model.centerX.value - model.targetCenterX) < 0.20 && abs(model.centerX.velocity) < 2.5
                && abs(model.width.value - model.targetWidth) < 0.20 && abs(model.width.velocity) < 2.5
                && model.lift.value < 0.008 && abs(model.lift.velocity) < 0.10
            if done { finishImmediately(); return }
            needsLayout = true
            CATransaction.begin(); CATransaction.setDisableActions(true)
            clearNativeLandingStateInTransaction()
            applyVisuals()
            CATransaction.commit()
            CATransaction.flush()
            startTicking()
        } else {
            finishImmediately()
        }
    }

    func beginProgrammaticSlide(from oldIndex: Int, to newIndex: Int) {
        guard !model.pressed, oldIndex != newIndex, oldIndex >= 0, newIndex >= 0,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              hostingView() != nil, let control,
              segmentRect(oldIndex) != nil, segmentRect(newIndex) != nil else { return }
        let preNow = layerNow()
        syncSlide(now: preNow)
        syncLift(now: preNow)
        clearLiftAnimations()
        activeLift = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        clearNativeLandingStateInTransaction()
        CATransaction.commit()
        control.layoutSubtreeIfNeeded()
        sampleNativePillStyle()
        guard let startRect = pillRect(for: oldIndex), let endRect = pillRect(for: newIndex) else { return }
        ensurePillViewBelowHost()
        let (tMin, tMax) = trackBounds(for: control)
        model.allowsLens = shouldAllowLens(control)
        model.beginSlide(from: startRect, to: endRect, cornerRadius: Double(pillLayer.cornerRadius), trackMinX: tMin, trackMaxX: tMax)
        if model.allowsLens,
           let liftAnim = GGActiveLift.make(from: model.lift.value, to: 0.0, velocity: model.lift.velocity, beginTime: layerNow()) {
            activeLift = liftAnim
            attachLiftAnimations(liftAnim)
        }
        applyVisuals()
        CATransaction.flush()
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
        dl.add(to: .main, forMode: .eventTracking)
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
        let rawDt = lastTick > 0 ? max(1.0 / 240, now - lastTick) : (1.0 / 60)
        // When no compositor lift animation is running, cap dt during descent so deferred
        // main-thread work cannot skip crossfade frames into a 1-frame hard pop-off.
        let dt = (activeLift == nil && !model.pressed && model.allowsLens && (model.lift.value > 0.008 || abs(model.lift.velocity) >= 0.10))
            ? min(rawDt, 1.0 / 30.0) : rawDt
        lastTick = now

        let lNow = layerNow()
        let slideBefore = activeSlide
        let liftBefore = activeLift
        let hTotal = min(dt, model.dragging ? 0.1 : 0.5)
        let tStart = lNow - hTotal
        let slideStillRunning = slideBefore.map { lNow < $0.beginTime + $0.duration } ?? false
        let liftStillRunning = liftBefore.map {
            lNow < $0.beginTime + $0.duration
                && !(abs($0.value(at: lNow) - $0.to) < 0.008 && abs($0.velocity(at: lNow)) < 0.10)
        } ?? false
        let allowLens = lensView != nil && shouldAllowLens(control)
        // Sample compositor-owned springs analytically at each substep so GGSegmentFlex never
        // double-steps or collapses a stall into a single constant-position impulse.
        let settled = model.step(
            dt: dt,
            allowLens: allowLens,
            canSettle: !slideStillRunning && !liftStillRunning,
            stepSlide: slideBefore == nil,
            stepLift: liftBefore == nil,
            beforeSubstep: (slideBefore != nil || liftBefore != nil) ? { m, elapsed in
                let t = tStart + elapsed
                if let slideBefore {
                    m.centerX.value = slideBefore.toX + slideBefore.offset(at: t)
                    m.centerX.velocity = slideBefore.velocity(at: t)
                    m.width.value = slideBefore.width(at: t)
                    m.width.velocity = slideBefore.widthVelocity(at: t)
                }
                if let liftBefore {
                    m.lift.value = liftBefore.value(at: t)
                    m.lift.velocity = liftBefore.velocity(at: t)
                }
            } : nil
        )
        if settled {
            finishImmediately()
        } else {
            syncSlide(now: lNow)
            syncLift(now: lNow)
            if !measuredStyle { sampleNativePillStyle() }
            ensurePillViewBelowHost()
            applyVisuals()
        }
        onMetrics?(Double(model.restingFrame.midX), model.width.value, model.lift.value, model.scaleX, model.scaleY)
    }

    // AppKit can synchronously rebuild tab content on mouse-up. Let the compositor
    // continue the exact same critically-damped slide and lift-fade additively.
    private var activeSlide: GGActiveSlide?
    private var activeLift: GGActiveLift?
    private func layerNow() -> CFTimeInterval {
        layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
    }
    private func clearSlideAnimations() {
        let key = "gg.segmentSlide"
        let scaleKey = "gg.segmentScaleX"
        pillLayer.removeAnimation(forKey: key)
        lensView?.layer?.removeAnimation(forKey: key)
        labels.forEach { $0.slide(nil) }
        for case let layer as CALayer in hiddenNativeLayers.keyEnumerator() {
            layer.removeAnimation(forKey: key)
            layer.removeAnimation(forKey: scaleKey)
        }
        for face in allNativePillFaces() {
            face.removeAnimation(forKey: key)
            face.removeAnimation(forKey: scaleKey)
        }
    }
    private func clearLiftAnimations() {
        let key = "gg.segmentLift"
        lensView?.layer?.removeAnimation(forKey: key)
        for fill in pillFills { fill.removeAnimation(forKey: key) }
        for case let layer as CALayer in hiddenNativeLayers.keyEnumerator() {
            layer.removeAnimation(forKey: key)
        }
        for face in allNativePillFaces() {
            face.removeAnimation(forKey: key)
        }
    }
    private func attachLiftAnimations(_ liftAnim: GGActiveLift) {
        let key = "gg.segmentLift"
        lensView?.layer?.removeAnimation(forKey: key)
        lensView?.layer?.add(liftAnim.animation(scale: 1.0), forKey: key)
        if !usesNativeLandingCrossfade() {
            for (fill, baseOp) in zip(pillFills, pillFillBaseOpacities) {
                fill.removeAnimation(forKey: key)
                fill.add(liftAnim.animation(scale: -Double(baseOp)), forKey: key)
            }
        }
    }
    private func syncLift(now: CFTimeInterval) {
        guard let liftAnim = activeLift else { return }
        model.lift.value = liftAnim.value(at: now)
        model.lift.velocity = liftAnim.velocity(at: now)
        if now >= liftAnim.beginTime + liftAnim.duration ||
            (abs(model.lift.value - liftAnim.to) < 0.008 && abs(model.lift.velocity) < 0.10) {
            model.lift = GGSpring(value: liftAnim.to, velocity: 0)
            activeLift = nil
            clearLiftAnimations()
        }
    }
    private func syncSlide(now: CFTimeInterval) {
        if let slide = activeSlide {
            model.centerX.value = slide.toX + slide.offset(at: now)
            model.centerX.velocity = slide.velocity(at: now)
            model.width.value = slide.width(at: now)
            model.width.velocity = slide.widthVelocity(at: now)
            if now >= slide.beginTime + slide.duration {
                activeSlide = nil
                clearSlideAnimations()
            }
        }
        let target = (!model.active || model.dragging) ? nil : model.targetCenterX
        if let cur = activeSlide, cur.toX == target, abs(cur.toW - model.targetWidth) < 0.01 { return }
        clearSlideAnimations()
        activeSlide = nil
        guard let target, let slide = GGActiveSlide.make(fromX: model.centerX.value, toX: target, velocity: model.centerX.velocity, fromW: model.width.value, toW: model.targetWidth, widthVelocity: model.width.velocity, beginTime: now) else { return }
        activeSlide = slide
        let key = "gg.segmentSlide"
        if let anim = slide.animation() {
            pillLayer.add(anim, forKey: key)
            lensView?.layer?.add(anim, forKey: key)
        }
        labels.forEach { $0.slide(slide) }
    }

    private func applyVisuals() {
        let now = layerNow()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        suppressNativeLayersInTransaction()
        syncSlide(now: now)
        syncLift(now: now)
        let slideOffset = activeSlide?.offset(at: now) ?? 0
        let rf = model.restingFrame
        let lf = model.liftedFrame
        let rOp = Float(model.restingOpacity)
        let lOp = CGFloat(model.lensOpacity)

        // Slide and crossfade the native LiftPortalEffect directly underneath the glass lens
        // across both press (1 -> 0) and release (0 -> 1) so blend mode matches pixel-for-pixel
        // with zero disappearance at t=0 and zero early destination ghost.
        let useNative = usesNativeLandingCrossfade() && (!findNativePillHosts().isEmpty || nativeHost?.layer != nil)
        if useNative { applyNativePillInTransaction(rOp, rf: rf) }
        let pillModelOp: Float = (activeLift != nil && !useNative) ? Float(1 - activeLift!.to) : rOp
        pillLayer.isHidden = useNative || (activeLift == nil && rOp <= 0.001)
        pillLayer.frame = rf.offsetBy(dx: -slideOffset, dy: 0)
        pillLayer.opacity = 1
        for (fill, baseOp) in zip(pillFills, pillFillBaseOpacities) {
            fill.frame = pillLayer.bounds
            fill.opacity = baseOp * pillModelOp
        }

        let showLens = model.allowsLens && (lOp > 0 || activeLift != nil)
        if !showLens { clearLabels() }
        if let g = lensView {
            if !showLens {
                g.isHidden = true
                g.layer?.opacity = 0
                g.layer?.transform = CATransform3DIdentity
            } else {
                let shiftedLF = lf.offsetBy(dx: -slideOffset, dy: 0)
                let wasHidden = g.isHidden
                g.isHidden = false
                g.alphaValue = 1
                if abs(g.frame.width - shiftedLF.width) > 0.01 || abs(g.frame.height - shiftedLF.height) > 0.01 {
                    g.frame = shiftedLF
                } else if abs(g.frame.minX - shiftedLF.minX) > 0.001 || abs(g.frame.minY - shiftedLF.minY) > 0.001 {
                    g.setFrameOrigin(shiftedLF.origin)
                }
                if wasHidden { g.layoutSubtreeIfNeeded() }
                if let gl = g.layer {
                    gl.allowsGroupOpacity = false
                    if let liftAnim = activeLift {
                        gl.opacity = Float(liftAnim.to)
                        if gl.animation(forKey: "gg.segmentLift") == nil {
                            gl.add(liftAnim.animation(scale: 1.0), forKey: "gg.segmentLift")
                        }
                    } else {
                        gl.removeAnimation(forKey: "gg.segmentLift")
                        gl.opacity = Float(lOp)
                    }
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
        activeLift = nil
        clearSlideAnimations()
        clearLiftAnimations()
        model.reset()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        clearLabels()
        pillLayer.isHidden = true
        lensView?.isHidden = true
        lensView?.layer?.opacity = 0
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
        control.trackingMode == .selectOne && control.segmentCount > 1 && control.isEnabled
            && control.window != nil && !control.isHiddenOrHasHiddenAncestor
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
                   let o = GGSegmentedLensDriver.shared.overlays.object(forKey: ctrl), o.model.pressed {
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
