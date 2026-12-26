// The island window: shape springs (IslandAnimator, window-free) and IslandPanel, which draws the 27.3 shape with
// native CALayers (kCACornerCurveID1) and drives it from a display link that is paused whenever nothing moves.
import AppKit
import Darwin
import QuartzCore
import ObjectiveC

func keylineBackdropFailure(classes: GGClassLookup = NSClassFromString) -> String? {
    // island.tsv I14 CABackdropLayer named methods rows 19-24 and inherited CALayer init row 339.
    ggMethodsFailure(classes("CABackdropLayer"), [
        ("init", "@16@0:8"), ("windowServerAware", "c16@0:8"), ("setWindowServerAware:", "v20@0:8c16"),
        ("groupName", "@16@0:8"), ("setGroupName:", "v24@0:8@16"),
        ("groupNamespace", "@16@0:8"), ("setGroupNamespace:", "v24@0:8@16")
    ])
}

/// Verified across Intel QuartzCore builds 25F71..25G342 (`CAFilter` + `inputColorMatrix` with `CAColorMatrix` NSValue).
func keyLineColorMatrixFailure(classes: GGClassLookup = NSClassFromString) -> String? {
    let cls: AnyClass? = classes("CAFilter")
    if let failure = ggMethodFailure(cls, "filterWithType:", "@24@0:8@16", classMethod: true) { return failure }
    return ggMethodsFailure(cls, [
        ("type", "@16@0:8"),
        ("setValue:forKey:", "v32@0:8@16@24"),
        ("valueForKey:", "@24@0:8@16")
    ])
}

/// Builds a `CABackdropLayer` joined to AppKit's behind-window capture group, or nil if unavailable.
func makeKeyLineBackdrop(classes: GGClassLookup = NSClassFromString) -> CALayer? {
    guard keylineBackdropFailure(classes: classes) == nil,
          let b = (classes("CABackdropLayer") as? CALayer.Type)?.init() else { return nil }
    b.setValue(true, forKey: "windowServerAware")
    b.setValue("NSCGSWindowBehindWindowCaptureBackdropGroup", forKey: "groupName")
    b.setValue("hostingNamespacedContext", forKey: "groupNamespace")
    return b
}

/// Builds a `CAFilter("colorMatrix")` configured with `matrix` (27.3 `KeyLineViewComponent` `kCAFilterColorMatrix`
/// at `MenuBarAgent` 0x10033ca04), or nil (fail-closed to `lightenBlendMode`) if `CAFilter` contract or creation fails.
func makeKeyLineColorMatrixFilter(
    _ matrix: KeyLineColorMatrix = KeyLine.adaptiveColorMatrix,
    classes: GGClassLookup = NSClassFromString
) -> NSObject? {
    guard keyLineColorMatrixFailure(classes: classes) == nil,
          let cls = classes("CAFilter") as? NSObject.Type,
          let filter = cls.perform(NSSelectorFromString("filterWithType:"), with: "colorMatrix")?
              .takeUnretainedValue() as? NSObject,
          (filter.value(forKey: "type") as? String) == "colorMatrix" else { return nil }
    let objCType = "{CAColorMatrix=ffffffffffffffffffff}"
    let floats = matrix.elements
    let value = floats.withUnsafeBytes { raw in
        NSValue(bytes: raw.baseAddress!, objCType: objCType)
    }
    filter.setValue(value, forKey: "inputColorMatrix")
    guard let stored = filter.value(forKey: "inputColorMatrix") as? NSValue,
          String(cString: stored.objCType) == objCType else { return nil }
    return filter
}

/// centerHUD.transitions.contentBlurRadius.
private let contentBlurRadius = 16.666

/// The new state presents the very views already shown (same instances, same order): the primary is steady and only the
/// adjunct zone transitions (RE 22.25 (2)), so the content keeps its container, alpha and scale.
func keepsPresentedContent(_ views: [NSView], shown: [NSView]) -> Bool {
    !views.isEmpty && views.count == shown.count && zip(views, shown).allSatisfy { $0 === $1 }
}

/// Mitosis background (CenterHUDMultiZoneMitosisBackgroundViewsComponent, sub_1001a85c8): the black fills of primary and
/// adjunct share one container filtered by gaussianBlur (mitosis.blurRadius while mitosis / recombination runs, else 0;
/// fcsel at 0x1001a8940) then alphaThreshold 0.5 (0x1001a8a34), so close fills join with a neck [V].
enum Metaball {
    static let blurRadius = 6.6667   // centerHUD.mitosis.blurRadius
    static let threshold = 0.5
    /// StandardZoneMitosisBackground uses a one-framebuffer-pixel inset (0x1001be2f8..0x1001be420).
    static func source(_ shape: IslandShape, scale: CGFloat) -> IslandShape {
        let inset = min(1 / scale, shape.frame.width / 2, shape.frame.height / 2)
        return IslandShape(frame: shape.frame.insetBy(dx: inset, dy: inset), cornerRadius: max(0, shape.cornerRadius - inset))
    }
    /// Blur, then alpha -> threshold + k (alpha - threshold) clamped to 0...1, k making the edge about one pixel wide
    /// (slope of a blurred straight edge is 1 / (sqrt(2 pi) sigma)) [I: the private alphaThreshold filter's softness].
    static func filters(scale: CGFloat) -> [CIFilter] {
        let k = (2 * Double.pi).squareRoot() * blurRadius * Double(scale)
        let blur = CIFilter(name: "CIGaussianBlur", parameters: ["inputRadius": blurRadius])!
        let matrix = CIFilter(name: "CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: k),
                                                                 "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: threshold * (1 - k))])!
        return [blur, matrix, CIFilter(name: "CIColorClamp")!]
    }
}

extension PrivacyIndicatorMetrics {
    /// The dot layer: diameter d, radius d / 2 or 0 (MediaLayer _dotLayer), sRGB colour of the kind [V]. The
    /// contrastBorderLayer is not drawn: the dot always sits on the black island here [I].
    static func style(_ l: CALayer, kind: PrivacyIndicatorKind, diameter d: CGFloat, dark: Bool, differentiateWithoutColor: Bool) {
        let c = kind.rgb(dark: dark)
        l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        l.cornerRadius = isSquare(kind, differentiateWithoutColor: differentiateWithoutColor) ? 0 : d / 2
        l.backgroundColor = CGColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }
}

/// 27.3 FluidSpring step (sub_10020ce5c family): exact damped-oscillator solution, omega0 = 2π / response,
/// beta = dampingRatio * omega0; under-, critically and over-damped regimes.
struct FluidSpring {
    var value: Double
    var velocity: Double
    private var previousTarget: Double

    init(value: Double, velocity: Double) {
        self.value = value
        self.velocity = velocity
        previousTarget = value
    }

    mutating func step(to target: Double, response: Double, damping: Double, dt: Double, impulse: Double = 0) {
        guard dt > 0 else { return }
        let w0 = 2 * Double.pi / response, beta = damping * w0, dx = value - target, e = exp(-beta * dt)
        // 0x10020fa04..0x10020fbd8: use the last sampled target, not the presentation value or each input event.
        if impulse > 0 { velocity -= (target - previousTarget) * w0 * w0 * impulse }
        previousTarget = target
        if damping < 1 {
            let wd = w0 * (1 - damping * damping).squareRoot(), a = dx, b = (velocity + beta * dx) / wd
            let c = cos(wd * dt), s = sin(wd * dt)
            value = target + e * (a * c + b * s)
            velocity = e * (-beta * (a * c + b * s) + wd * (b * c - a * s))
        } else if damping == 1 {
            let b = velocity + beta * dx
            value = target + e * (dx + b * dt)
            velocity = e * (b - beta * (dx + b * dt))
        } else {
            let wd = w0 * (damping * damping - 1).squareRoot(), a = dx, b = (velocity + beta * dx) / wd
            let c = cosh(wd * dt), s = sinh(wd * dt)
            value = target + e * (a * c + b * s)
            velocity = e * (-beta * (a * c + b * s) + wd * (b * c + a * s))
        }
    }

    // ponytail: [?] 27.3 keeps its epsilon in the solver state (+0x28); 0.001 pt / 0.01 pt/s until it is read.
    func settled(target: Double) -> Bool { abs(value - target) <= 0.001 && abs(velocity) <= 0.01 }
}

/// One spring-driven scalar with its own target and parameters; snaps to the target once settled.
struct Tween {
    var spring: FluidSpring
    var target: Double
    var response = Springs.transition.response, damping = Springs.transition.damping

    init(_ v: Double) { spring = FluidSpring(value: v, velocity: 0); target = v }
    var value: Double { spring.value }

    private var impulse = 0.0

    mutating func set(_ t: Double, response r: Double, damping d: Double, impulse: Double = 0) {
        target = t
        response = r
        damping = d
        self.impulse = impulse
    }

    mutating func transition(to t: Double, response: Double = Springs.transition.response) {
        set(t, response: response, damping: Springs.transition.damping, impulse: Springs.transitionImpulse(response: response))
    }

    /// Returns true when settled.
    mutating func step(_ dt: Double) -> Bool {
        if spring.settled(target: target) { spring = FluidSpring(value: target, velocity: 0); return true }
        spring.step(to: target, response: response, damping: damping, dt: dt, impulse: impulse)
        return false
    }
}

/// Five springs (midX, maxY, width, height, corner radius); settles exactly on the target.
struct IslandAnimator {
    private var springs: [FluidSpring]
    private var target: [Double]
    private(set) var targetShape: IslandShape
    private(set) var current: IslandShape
    private(set) var isSettled = true
    var sensorHeight: CGFloat
    private var heightFloor: Double
    private var response = Springs.transition.response, damping = Springs.transition.damping

    private static func values(_ s: IslandShape) -> [Double] {
        [s.frame.midX, s.frame.maxY, s.frame.width, s.frame.height, s.cornerRadius]
    }

    init(_ s: IslandShape, sensorHeight: CGFloat = 34) {
        self.sensorHeight = sensorHeight
        heightFloor = min(sensorHeight, s.frame.height)
        target = Self.values(s)
        springs = target.map { FluidSpring(value: $0, velocity: 0) }
        targetShape = s
        current = s
    }

    var targetFrame: CGRect { targetShape.frame }

    private var impulse = 0.0

    /// Defaults to centerHUD.transitions.spring. Non-transition callers supply their own impulse.
    mutating func setTarget(_ s: IslandShape, response: Double = Springs.transition.response,
                            damping: Double = Springs.transition.damping, impulse: Double? = nil) {
        self.response = response
        self.damping = damping
        self.impulse = impulse ?? Springs.transitionImpulse(response: response)
        guard s != targetShape || !isSettled else { return }
        heightFloor = min(sensorHeight, current.frame.height, s.frame.height)
        targetShape = s
        target = Self.values(s)
        isSettled = false
    }

    mutating func step(_ dt: Double) -> IslandShape {
        guard !isSettled, dt > 0 else { return current }
        for i in springs.indices { springs[i].step(to: target[i], response: response, damping: damping, dt: dt, impulse: impulse) }
        // shortcut: sensor-covering floor [I], until the 27.3 overshoot keyframe/settling sequence is fully decoded.
        if springs[3].value < heightFloor {
            springs[3].value = heightFloor
            springs[3].velocity = max(0, springs[3].velocity)
        }
        if springs.indices.allSatisfy({ springs[$0].settled(target: target[$0]) }) {
            springs = target.map { FluidSpring(value: $0, velocity: 0) }
            current = targetShape
            isSettled = true
        } else {
            let v = springs.map(\.value)
            current = IslandShape(frame: CGRect(x: v[0] - v[2] / 2, y: v[1] - v[3], width: v[2], height: v[3]), cornerRadius: v[4])
        }
        return current
    }
}

/// Adjunct container motion (mitosis / recombination), window-free. `reveal` 0 = the hidden frame under the primary's tail
/// (adjunctHidden: half size, centred on the right end), 1 = its own capsule interContainerPadding past the primary.
/// Local motion is composed with the primary's animated edge guide (0x1001a2354..0x1001a2368).
/// FixedHiddenTransition holds a nil hidden model before the scheduled boundary, not a full-size capsule.
struct AdjunctMotion {
    private(set) var reveal: Tween
    private var translation: Tween
    private var boundary = Tween(0)
    let content: CGSize

    /// Mitosis toward the primary `target`, from `current` (the primary on screen now). `old`: the same view's motion.
    init(dividing old: AdjunctMotion?, content: CGSize, target: IslandShape, current: IslandShape, in g: IslandGeometry, response: Double) {
        self.content = content
        // 0x100106704 always builds the hidden layout; 0x100106c50 reuses an interrupted existing model.
        reveal = old?.reveal ?? Tween(0)
        reveal.transition(to: 1, response: response)
        translation = old?.translation ?? Tween(Self.hiddenTranslation(content: content, primary: target, in: g))
        translation.transition(to: 0, response: response)
        boundary.transition(to: 1, response: response)
    }

    /// 0x10010d65c targets the same hidden layout in the reverse direction.
    mutating func recombine(target: IslandShape, current: IslandShape, in g: IslandGeometry, response: Double) {
        reveal.transition(to: 0, response: response)
        translation.transition(to: Self.hiddenTranslation(content: content, primary: target, in: g), response: response)
        boundary = Tween(0)
        boundary.transition(to: 1, response: response)
    }

    mutating func finish() {
        reveal = Tween(reveal.target)
        translation = Tween(translation.target)
        boundary = Tween(1)
    }

    var recombinationProgress: Double { boundary.value }
    var contentScale: CGFloat { 0.5 + 0.5 * CGFloat(reveal.value) }

    /// The scheduled boundary has its own normalized timeline, independent of interrupted geometry/velocity.
    mutating func step(_ dt: Double, primary: IslandShape, in g: IslandGeometry) -> Bool {
        _ = boundary.step(dt)
        let moved = reveal.step(dt), translated = translation.step(dt)
        return moved && translated
    }

    /// 0x1001f7b74 / 0x1001f7d6c: LTR container translation, separate from content scale.
    private static func hiddenTranslation(content: CGSize, primary: IslandShape, in g: IslandGeometry) -> Double {
        let visible = g.adjunct(after: primary, content: content)
        return -cornerInset(Double(visible.frame.height) / 4, radius: Double(primary.cornerRadius))
    }

    func shape(primary: IslandShape, in g: IslandGeometry) -> IslandShape {
        let to = g.adjunct(after: primary, content: content), from = g.adjunctHidden(to), k = CGFloat(reveal.value)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
        return IslandShape(frame: CGRect(x: mix(from.frame.minX, to.frame.minX) + CGFloat(translation.value), y: mix(from.frame.minY, to.frame.minY),
                                         width: mix(from.frame.width, to.frame.width), height: mix(from.frame.height, to.frame.height)),
                           cornerRadius: mix(from.cornerRadius, to.cornerRadius))
    }
}

enum IslandState {
    case inert
    case compact(leading: NSView, trailing: NSView?, asymmetric: Bool = false)
    case minimal(NSView, edge: HorizontalEdge = .leading)   // AV module: .trailing (Metrics minimal)
    /// Two containers (mitosis): primary = leading minimal with hasAdjunctZone, adjunct = minimal content in its own
    /// capsule interContainerPadding past it (Metrics adjunct). The adjunct view's frame size is its content size.
    case split(primary: NSView, adjunct: NSView)
    /// `adjunct`: an activity kept in its own capsule interContainerPadding past the expanded body, top edges equal (the
    /// displaced primary after a tap on the adjunct, FOOTAGE-MAC-PROLED 5c.1).
    case expanded(NSView, size: CGSize?, type: ExpandedType?, shape: ShapePreference = .systemBanner, adjunct: NSView? = nil)

    var adjunctView: NSView? {
        switch self {
        case let .split(_, a): a
        case let .expanded(_, _, _, _, a): a
        default: nil
        }
    }
}

/// Per-capsule hover spring (27.3 CenterHUDZoneInteractionComponent: primary and adjunct hover independently).
private struct HoverSpring {
    var scale = Tween(1), x = Tween(0), y = Tween(0)
    private(set) var active = false

    mutating func update(active: Bool, frame: CGRect, pointer: CGPoint?, metrics: HoverMetrics) {
        self.active = active && metrics.scale > 1
        let c = Springs.contentInteraction
        let o = (active ? pointer.map { lean(pointer: $0, in: frame, maximum: metrics.lean) } : nil) ?? .zero
        scale.set(active ? Double(metrics.scale) : 1, response: c.response, damping: c.damping, impulse: c.retargetImpulse)
        x.set(Double(o.x), response: c.response, damping: c.damping, impulse: c.retargetImpulse)
        y.set(Double(o.y), response: c.response, damping: c.damping, impulse: c.retargetImpulse)
    }

    mutating func step(_ dt: Double) -> Bool {
        let s = scale.step(dt), dx = x.step(dt), dy = y.step(dt)
        return s && dx && dy
    }

    func apply(to shape: IslandShape) -> IslandShape {
        hovered(shape, scale: CGFloat(scale.value), offset: CGPoint(x: x.value, y: y.value))
    }

    func contains(_ p: CGPoint, shape: IslandShape, metrics: HoverMetrics, allowRim: Bool) -> Bool {
        let rim = allowRim && active
        let dx = rim ? (metrics.scale - 1) * shape.frame.width / 2 + metrics.lean.x : 0
        let dy = rim ? (metrics.scale - 1) * shape.frame.height / 2 + metrics.lean.y : 0
        let bounds = IslandShape(frame: shape.frame.insetBy(dx: -dx, dy: -dy), cornerRadius: shape.cornerRadius + max(dx, dy))
        return islandPath(bounds).contains(p)
    }
}

/// Fail-closed runtime bridge for background-process cursor visibility on macOS 26.6.
/// Verified in 26.6 SkyLight (`_CGXCanConnectionSetCursor` 0x7ff809407443): background/accessory processes
/// (such as ControlCenter hosting a non-activating panel) must set connection property `SetsCursorInBackground`
/// to `kCFBooleanTrue` (tag bit 0x8 at connection+0x8b) so both `CGDisplayHideCursor` and `CGDisplayShowCursor`
/// pass WindowServer's cursor-ownership gate even while another application is frontmost.
/// Symbols `_SLSMainConnectionID` and `_SLSSetConnectionProperty` are present across Intel builds 25F71..25G342.
struct IslandCursorDriver {
    var enableBackgroundCursor: () -> Bool
    var hideCursor: () -> Bool
    var showCursor: () -> Void
    var currentCursor: () -> NSCursor? = { .arrow }
    var location: () -> CGPoint? = { nil }
    var cursorSeed: () -> UInt32? = { nil }

    static func system(
        displayID: CGDirectDisplayID,
        symbolLookup: @escaping (UnsafeMutableRawPointer?, String) -> UnsafeMutableRawPointer? = { dlsym($0, $1) }
    ) -> IslandCursorDriver {
        typealias MainConnFn = @convention(c) () -> Int32
        typealias SetPropFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

        var configured = false
        var available: Bool?
        let skyLightPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

        // 25G72 SkyLight 0x7ff80938e77b: shared cursor seed, no arguments, UInt32 result.
        let seed = symbolLookup(UnsafeMutableRawPointer(bitPattern: -2), "SLSCurrentCursorSeed").map {
            unsafeBitCast($0, to: (@convention(c) () -> UInt32).self)
        }
        return IslandCursorDriver(
            enableBackgroundCursor: {
                if let cached = available { return cached }
                let handle = dlopen(skyLightPath, RTLD_LAZY)
                let fallback = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
                let mainPtr = handle.flatMap { symbolLookup($0, "SLSMainConnectionID") }
                    ?? symbolLookup(fallback, "CGSMainConnectionID")
                let propPtr = handle.flatMap { symbolLookup($0, "SLSSetConnectionProperty") }
                    ?? symbolLookup(fallback, "CGSSetConnectionProperty")
                guard let mainPtr, let propPtr else {
                    available = false
                    return false
                }
                let mainConn = unsafeBitCast(mainPtr, to: MainConnFn.self)
                let setProp = unsafeBitCast(propPtr, to: SetPropFn.self)
                let cid = mainConn()
                guard cid != 0 else {
                    available = false
                    return false
                }
                let err = setProp(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
                configured = (err == 0)
                available = configured
                return configured
            },
            hideCursor: {
                guard configured else { return false }
                return CGDisplayHideCursor(displayID) == .success
            },
            showCursor: {
                _ = CGDisplayShowCursor(displayID)
            },
            currentCursor: { NSCursor.currentSystem },
            location: { NSEvent.mouseLocation },
            cursorSeed: { seed?() }
        )
    }
}

struct IslandCursorContext: Equatable {
    var pointerInside: Bool
    var zone: Zone
    var campoCoveredOrCollapsing: Bool
    var isDraggingOrPanning: Bool
    var isPanelHiddenOrIdleHidden: Bool

    var allowsCursorEffect: Bool {
        !campoCoveredOrCollapsing && !isDraggingOrPanning && !isPanelHiddenOrIdleHidden
    }

    var shouldHideCursor: Bool { pointerInside && allowsCursorEffect }
}

/// Safe, idempotent 1:1 balanced cursor-hiding state machine for `IslandPanel` hover.
/// Maintains a strict single-bit `isHidden` state, mandatory safety unhide hooks (sleep, session resign,
/// invalidation, deinit), and a lightweight failsafe watchdog timer active ONLY while `isHidden == true`.
final class IslandCursorHider {
    private(set) var isHidden = false
    let driver: IslandCursorDriver
    private let sprite = CALayer()
    private(set) var motion = IslandCursorMotion()
    private(set) var glyph: IslandCursorGlyph?
    private var lastFrame: CFTimeInterval = 0

    private var sampledSeed: UInt32?
    private var sampledAt = -Double.infinity

    func prepareGlyph() -> IslandCursorGlyph? {
        let now = CACurrentMediaTime(), seed = driver.cursorSeed()
        if seed != sampledSeed || now - sampledAt >= watchdogInterval {
            sampledSeed = seed
            sampledAt = now
            glyph = driver.currentCursor().flatMap(IslandCursorGlyph.init)
        }
        return glyph
    }

    func draw(contact: CGPoint?, at point: CGPoint, in panel: IslandPanel, snap: Bool) {
        guard let glyph else { forceUnhide(); return }
        let now = CACurrentMediaTime()
        if !isHidden {
            guard contact != nil else { return }
            hideIfNeeded()
            guard isHidden else { self.glyph = nil; return }
            lastFrame = now
        }
        motion.update(contact: contact, pointer: point, snap: snap)
        if motion.moving { motion.step(now - lastFrame, pointer: point) }
        lastFrame = now
        guard contact != nil || motion.growing else { forceUnhide(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if sprite.superlayer == nil {
            sprite.contents = glyph.image
            sprite.bounds = CGRect(origin: .zero, size: glyph.size)
            sprite.zPosition = 2
            panel.contentView?.layer?.addSublayer(sprite)
        }
        let anchor = motion.anchor ?? point
        sprite.anchorPoint = CGPoint(x: (glyph.hotspot.x + anchor.x - point.x) / glyph.size.width,
                                     y: 1 - (glyph.hotspot.y + point.y - anchor.y) / glyph.size.height)
        sprite.position = panel.convertPoint(fromScreen: anchor)
        sprite.setAffineTransform(CGAffineTransform(scaleX: motion.scale, y: motion.scale))
        sprite.isHidden = motion.scale <= 0.001
        CATransaction.commit()
    }
    private let watchdogInterval: TimeInterval
    private let notificationCenter: NotificationCenter?
    private let isPointerStillInside: () -> Bool
    private let onWatchdogForceUnhide: (() -> Void)?
    private var watchdog: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var invalidated = false

    init(
        driver: IslandCursorDriver,
        watchdogInterval: TimeInterval = 0.1,
        notificationCenter: NotificationCenter? = NSWorkspace.shared.notificationCenter,
        isPointerStillInside: @escaping () -> Bool,
        onWatchdogForceUnhide: (() -> Void)? = nil
    ) {
        self.driver = driver
        self.watchdogInterval = watchdogInterval
        self.notificationCenter = notificationCenter
        self.isPointerStillInside = isPointerStillInside
        self.onWatchdogForceUnhide = onWatchdogForceUnhide
        if let nc = notificationCenter {
            let names: [Notification.Name] = [
                NSWorkspace.willSleepNotification,
                NSWorkspace.sessionDidResignActiveNotification
            ]
            workspaceObservers = names.map { name in
                nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.forceUnhide()
                }
            }
        }
    }

    deinit {
        invalidate()
    }

    var isWatchdogActive: Bool { watchdog != nil }

    func update(context: IslandCursorContext) {
        guard !invalidated else {
            forceUnhide()
            return
        }
        if context.shouldHideCursor {
            hideIfNeeded()
        } else {
            forceUnhide()
        }
    }

    func hideIfNeeded() {
        guard !invalidated, !isHidden else { return }
        guard driver.enableBackgroundCursor(), driver.hideCursor() else { return }
        isHidden = true
        armWatchdog()
    }

    func forceUnhide() {
        disarmWatchdog()
        guard isHidden else { return }
        sampledAt = -Double.infinity
        glyph = nil
        sprite.removeFromSuperlayer()
        sprite.contents = nil
        motion = IslandCursorMotion()
        isHidden = false
        driver.showCursor()
    }

    func checkWatchdog() {
        guard isHidden else {
            disarmWatchdog()
            return
        }
        if !isPointerStillInside() {
            forceUnhide()
            onWatchdogForceUnhide?()
        }
    }

    func invalidate() {
        invalidated = true
        forceUnhide()
        if let nc = notificationCenter, !workspaceObservers.isEmpty {
            for obs in workspaceObservers { nc.removeObserver(obs) }
            workspaceObservers.removeAll()
        }
    }

    private func armWatchdog() {
        guard watchdog == nil, watchdogInterval > 0 else { return }
        let t = Timer(timeInterval: watchdogInterval, repeats: true) { [weak self] _ in
            self?.checkWatchdog()
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    private func disarmWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
    }
}

/// Non-activating panel at the top center of a screen, above the menu bar and below menus. The inert state is the
/// sensor-sized idle pill (like the PROLED hardware island), hidden with IdleHide once settled there
/// unless GGIsland.showWhenIdle is set.
final class IslandPanel: NSPanel {
    private(set) var geometry: IslandGeometry
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    /// Local clients must re-layout when the sensor or its fixed privacy indicator changes.
    var onObstructionChange: (() -> Void)?
    enum DragPhase { case began, changed, ended }
    /// Mouse down/drag/up inside the island, in the coordinates of the current content view.
    var onDrag: ((CGPoint, DragPhase) -> Void)?
    /// Pointer movement inside the island (top-left coordinates in the current content view), or nil on exit.
    var onPointerMove: ((CGPoint?) -> Void)?
    /// Scroll wheel inside the island (top-left coordinates in the current content view, deltaX, deltaY).
    var onScroll: ((CGPoint, CGFloat, CGFloat) -> Void)?
    /// Direct pointer gesture in panel window coordinates (with optional content-view point and timestamp).
    var onDirectDrag: ((CGPoint, CGPoint?, DragPhase, TimeInterval) -> Void)?
    /// Scroll gesture in panel window coordinates, optional content coordinates, phase, deltas, natural-scroll flag, and timestamp.
    var onScrollGesture: ((CGPoint, CGPoint?, NSEvent.Phase, NSEvent.Phase, CGFloat, CGFloat, Bool, TimeInterval) -> Void)?
    /// True when at least one Live Activity is hidden via swipe so the inert pill stays reachable to swipe-reveal.
    var hasHiddenActivity = false {
        didSet {
            guard hasHiddenActivity != oldValue else { return }
            refreshIdleVisibility()
        }
    }
    func refreshIdleVisibility() {
        guard zone == .inert else { return }
        setHidden(idleHidden(.inert, showWhenIdle: showsIdle, settled: animator.isSettled))
        render(animator.current)
        wake()
    }

    private var campoOwnsPrimary: Bool {
        switch campoState {
        case .active: return !campoTakeoverCollapsing
        case .draggingOut: return true
        case .idle, .preCollapse, .dropPreview: return false
        }
    }

    private var deferredPresentation: (state: IslandState, momentary: Bool, responseScale: Double?)?

    func setCampoState(_ state: SpotlightCampoHostState) {
        defer { syncCursorHiding() }
        let prev = campoState
        campoState = state
        if state == .idle, let latest = deferredPresentation {
            deferredPresentation = nil
            campoTakeoverCollapsing = false
            campoCollapseBoundary = Tween(1)
            present(latest.state, momentary: latest.momentary, responseScale: latest.responseScale)
            front.scale.set(1, response: Springs.transition.response, damping: Springs.transition.damping)
            fade.set(1, response: Springs.transition.response, damping: Springs.transition.damping)
            return
        }
        let rest = layout(shown).target
        let dir = SpotlightCampoPanelPolicy.directive(
            for: state,
            inertFrame: geometry.inert.frame,
            inertCornerRadius: geometry.inert.cornerRadius,
            sensorFrame: geometry.sensor,
            restFrame: rest.frame,
            restCornerRadius: rest.cornerRadius,
            isInertZone: zone == .inert,
            restKeyLineOpacity: keyLineOpacity(zone)
        )
        // Never toggle ignoresMouseEvents = true/false on a transparent borderless NSPanel: calling
        // ignoresMouseEvents = false clears WindowServer's per-pixel alpha event shape and makes the entire
        // 520x480 frame permanently swallow mouse clicks for all apps underneath. Rely on hitPath.
        alphaValue = dir.alphaValue
        if dir.forcesSensorBackingVisible {
            hidden = false
            hideTime = IdleHide.duration
        } else if state != .idle {
            setHidden(false)
        }
        if dir.snapsToInert {
            // Genuine 27.3 CenterHUDPrimaryThroughInertZoneModelComponent Leg 1 (ToInert):
            // when Spotlight takes over an active Live Activity (e.g. Music compact or 2-pill split),
            // smoothly shrink the pill, fade/blur its content, and recombine any 2nd pill on
            // Springs.transition (0.75/0.3843) until Springs.collisionProgress (0.9668, ~200 ms)
            // instead of snapping to the camera hole in 1 frame.
            if case .active = state {
                if let leg = pending {
                    // Already moving toward inert: transfer the running boundary, not a fresh spring.
                    deferredPresentation = (leg.state, leg.momentary, leg.responseScale)
                    pending = nil
                    campoCollapseBoundary = leg.boundary
                    campoTakeoverCollapsing = true
                }
                if campoTakeoverCollapsing {
                    // Preserve in-progress ToInert collapse across follow-up .frameChanged updates.
                    wake()
                    return
                }
                let wasAlreadyActive: Bool = {
                    switch prev {
                    case .active, .draggingOut, .dropPreview: return true
                    case .idle, .preCollapse: return false
                    }
                }()
                if !wasAlreadyActive && zone != .inert {
                    let t = Springs.transition
                    campoTakeoverCollapsing = true
                    campoCollapseBoundary = Tween(0)
                    campoCollapseBoundary.transition(to: 1)
                    primaryHover = HoverSpring()
                    adjHover = HoverSpring()
                    let current = animator.current
                    animator.setTarget(geometry.inert, response: t.response, damping: t.damping)
                    fade.set(0, response: t.response, damping: t.damping)
                    front.scale.set(Double(contentEntryScale(from: geometry.inert.frame.size, to: current.frame.size)),
                                    response: t.response, damping: t.damping)
                    shadowAlpha.set(0, response: t.response, damping: t.damping)
                    keyLineAlpha.set(0, response: KeyLine.disappearSpring.response, damping: KeyLine.disappearSpring.damping)
                    if adjunct != nil {
                        pendingAdjunct = nil
                        recombine(primary: geometry.inert, current: current, response: t.response)
                    }
                    render(animator.current)
                    wake()
                    return
                }
            }
            campoTakeoverCollapsing = false
            campoCollapseBoundary = Tween(1)
            // SPSpotlightPanel (level 26, above IslandPanel level 25) owns the continuous inert <-> 480x90
            // morph shell. Keep IslandPanel solid black at exact inertPill (alphaValue = 1.0, no 480x90
            // expansion, no fade-to-zero, no rim/shadow/content leak) as a rock-solid sensor backing.
            animator = IslandAnimator(geometry.inert, sensorHeight: geometry.sensor.height)
            primaryHover = HoverSpring()
            adjHover = HoverSpring()
            fade = Tween(0)
            outgoingFade = Tween(0)
            keyLineAlpha = Tween(dir.keyLineOpacity)
            shadowAlpha = Tween(0)
            render(animator.current)
            wake()
            return
        }
        let wasCollapsing = campoTakeoverCollapsing
        campoTakeoverCollapsing = false
        campoCollapseBoundary = Tween(1)
        switch state {
        case .dropPreview:
            let target = IslandShape(frame: dir.targetFrame, cornerRadius: dir.targetCornerRadius)
            let t = Springs.transition
            animator.setTarget(target, response: 0.4, damping: 0.7, impulse: 0)
            keyLineAlpha.set(dir.keyLineOpacity, response: 0.25, damping: 1.0)
            let fromTakenOver: Bool = {
                switch prev {
                case .active, .draggingOut: return true
                case .idle, .preCollapse, .dropPreview: return false
                }
            }()
            if fromTakenOver {
                fade = Tween(0)
                outgoingFade = Tween(0)
                if let a = adjunct {
                    if a.view.superview === island { a.view.removeFromSuperview() }
                    adjunct = nil
                }
                pendingAdjunct = nil
            } else if prev != .dropPreview {
                fade.set(0, response: t.response, damping: t.damping)
                outgoingFade.set(0, response: t.response, damping: t.damping)
                if adjunct != nil {
                    pendingAdjunct = nil
                    recombine(primary: target, current: animator.current, response: t.response)
                }
            }
            render(animator.current)
            wake()
        case .preCollapse:
            animator.setTarget(IslandShape(frame: dir.targetFrame, cornerRadius: dir.targetCornerRadius),
                               response: 0.4, damping: 0.7, impulse: 0)
            keyLineAlpha.set(dir.keyLineOpacity, response: 0.25, damping: 1.0)
            if prev == .dropPreview, zone != .inert {
                let t = Springs.transition
                front.scale.set(1, response: t.response, damping: t.damping)
                fade.set(1, response: t.response, damping: t.damping)
                if let adjView = shown.adjunctView {
                    divide(adjView, primary: rest, current: animator.current, response: t.response)
                }
            }
            wake()
        case .idle:
            let returningFromTakeover: Bool = {
                switch prev {
                case .active, .draggingOut: return true
                case .idle, .preCollapse, .dropPreview: return false
                }
            }()
            if returningFromTakeover {
                let t = Springs.transition
                animator.setTarget(IslandShape(frame: dir.targetFrame, cornerRadius: dir.targetCornerRadius),
                                   response: t.response, damping: t.damping)
                shadowAlpha.set(Double(zone.shadow.opacity), response: t.response, damping: t.damping)
                if zone != .inert {
                    if wasCollapsing {
                        // User aborted mid-ToInert collapse: reverse smoothly from current mid-shrink state.
                        front.scale.set(1, response: t.response, damping: t.damping)
                        fade.set(1, response: t.response, damping: t.damping)
                        if let adjView = shown.adjunctView {
                            divide(adjView, primary: rest, current: animator.current, response: t.response)
                        }
                    } else {
                        // Genuine 27.3 FromInert + Mitosis return: unblur/scale primary content out of inert
                        // and bud the 2nd pill cleanly from primary's right end instead of popping on screen in 1 frame.
                        let oldSize = animator.current.frame.size
                        let newSize = dir.targetFrame.size
                        front.scale = Tween(Double(contentEntryScale(from: oldSize, to: newSize)))
                        front.scale.set(1, response: t.response, damping: t.damping)
                        fade = Tween(0)
                        fade.set(1, response: t.response, damping: t.damping)
                        if let adjView = shown.adjunctView {
                            if let previous = adjunct?.view, previous !== adjView { previous.removeFromSuperview() }
                            adjunct = nil
                            pendingAdjunct = nil
                            divide(adjView, primary: rest, current: animator.current, response: t.response)
                        }
                    }
                }
                let k = zone == .inert ? KeyLine.disappearSpring : KeyLine.appearSpring
                keyLineAlpha.set(dir.keyLineOpacity, response: k.response, damping: k.damping)
            } else {
                if prev != .idle {
                    animator.setTarget(IslandShape(frame: dir.targetFrame, cornerRadius: dir.targetCornerRadius),
                                       response: 0.4, damping: 0.7, impulse: 0)
                    shadowAlpha.set(Double(zone.shadow.opacity), response: 0.4, damping: 0.7)
                    if prev == .dropPreview, zone != .inert {
                        let t = Springs.transition
                        front.scale.set(1, response: t.response, damping: t.damping)
                        fade.set(1, response: t.response, damping: t.damping)
                        if let adjView = shown.adjunctView {
                            divide(adjView, primary: rest, current: animator.current, response: t.response)
                        }
                    }
                }
                keyLineAlpha.set(dir.keyLineOpacity, response: 0.25, damping: 1.0)
            }
            if zone == .inert {
                setHidden(idleHidden(.inert, showWhenIdle: showsIdle, settled: animator.isSettled))
            } else {
                setHidden(false)
            }
            render(animator.current)
            wake()
        case .active, .draggingOut:
            break
        }
    }

    private(set) var expandedType: ExpandedType?
    private(set) var zone: Zone = .inert

    private enum Anchor { case leading(CGFloat), trailing(CGFloat), center }
    private let island = IslandView()
    private let primaryBackground = CALayer()
    private let adjunctBackground = CALayer()
    private let campoNeckLayer = CAShapeLayer()
    private let keyLineMaskContainer = CALayer()
    private let primaryKeyLineMask = CALayer()
    private let adjunctKeyLineMask = CALayer()
    private let keyLineGroup = CALayer()
    let keyLineBackdrop: CALayer?
    let keyLineColorMatrixFilter: NSObject?
    private let keyLineFallbackLayer = CALayer()
    private(set) var keyLineRenderMode: KeyLineRenderMode = .lightenFallback
    /// Incoming and outgoing content live in separate containers so each can carry its own transform (27.3 keeps one
    /// CenterHUDZoneContentItemModel { geometry, blurRadius, opacity, affineTransform } per item); each is masked to the island.
    private final class ContentLayer {
        let view = NSView(), mask = CALayer()
        var scale = Tween(1)
    }
    private var front = ContentLayer(), back = ContentLayer()   // front: incoming, back: outgoing
    private var animator: IslandAnimator
    private var fade = Tween(1)
    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
        didSet { if reduceTransparency != oldValue { updateKeyLineAppearance() } }
    }
    private var outgoingFade = Tween(0)
    private(set) var awaitingArrival = false
    private var primaryHover = HoverSpring(), adjHover = HoverSpring()
    private var panX = Tween(0), panY = Tween(0)
    private var panOnAdjunct = false
    private var panPointerY: CGFloat?
    private var keyLineAlpha = Tween(0), shadowAlpha = Tween(0)
    private var campoState: SpotlightCampoHostState = .idle
    private var campoTakeoverCollapsing = false
    var onCampoReady: (() -> Void)?
    var hasCampoActivity: Bool {
        if let deferredPresentation {
            if case .inert = deferredPresentation.state { return false }
            return true
        }
        return zone != .inert || pending != nil
    }
    var isCampoReady: Bool { campoOwnsPrimary && !campoTakeoverCollapsing }
    var isCampoCovered: Bool {
        switch campoState {
        case .active, .draggingOut, .dropPreview: return true
        case .idle, .preCollapse: return false
        }
    }
    var isThroughInertPending: Bool { pending != nil }
    var isContentCovered: Bool { isThroughInertPending || isCampoCovered }
    var onContentRevealed: (() -> Void)?
    private var campoCollapseBoundary = Tween(1)
    /// User hide when idle (IdleHide): whether the black fill is hidden or hiding, and the time since that last changed.
    private var hidden = false, hideTime = IdleHide.duration
    private(set) var pointer: CGPoint?            // screen point while the pointer is over the island
    private var isPointerDragging = false
    private var retired = false
    private(set) var cursorHider: IslandCursorHider!
    var isCursorCaptureActive: () -> Bool = { false }
    private var cursorPoint: CGPoint?
    private var previousCursorPoint: CGPoint?
    private var followsShape = false         // in-place resize: centered content is sized to the current shape each frame
    private var incoming: [(NSView, Anchor)] = []
    private var outgoing: [(NSView, Anchor)] = []
    /// Adjunct container: own shape spring, content alpha/blur and whether it is recombining.
    private struct Adjunct {
        var view: NSView
        var motion: AdjunctMotion
        var fade = Tween(0)
        var leaving = false
    }
    private var adjunct: Adjunct?
    private var pendingAdjunct: (view: NSView, response: Double)?
    /// Metaball bridge while mitosis / recombination runs; the sharp backgrounds preserve each capsule's silhouette.
    private let blobContainer = CALayer()
    private let blobPrimary = CALayer()
    private let blobAdjunct = CALayer()
    private let blobCampoNeck = CAShapeLayer()
    private var mitosis = false
    private var mitosisProgress = Tween(1)
    /// ProLED 60 fps adjunct-tap neutral pill hold (FOOTAGE-MAC-PROLED.md 5c.1 & 5c.4: ~70 ms after merge before expanding).
    private static let adjunctPromotionNeutralHold = 0.07
    /// throughInert second leg: boundary timeline, independent of the primary's interrupted geometry.
    private var pending: (state: IslandState, momentary: Bool, responseScale: Double?, boundary: Tween, neutralHoldRemaining: Double)?
    private var shown: IslandState = .inert   // last state passed to show, re-laid out when the privacy indicator changes
    /// Privacy indicator dot, fixed on screen at the sensor's maxX + 6 (WindowServer draws it there on 27.3).
    private let privacyDot = CALayer()
    private var privacyDiameter: CGFloat
    private var privacyKind: PrivacyIndicatorKind?
    private var privacyFadingOut = false
    private let captureView: NSVisualEffectView
    private var privacyExit: DispatchWorkItem?
    private var appearanceObservation: NSKeyValueObservation?
    private var accessibilityObserver: NSObjectProtocol?
    private var link: CADisplayLink!
    private var lastTimestamp: CFTimeInterval?
    let displayID: CGDirectDisplayID

    var isIdle: Bool { link.isPaused }
    /// Display-link intervals of animated frames (demo frame-pacing check).
    var frameIntervals: [Double] = []
    var currentShape: IslandShape { animator.current }
    var targetShape: IslandShape { animator.targetShape }
    /// What is on screen: the current shape with pan rubberbanding, hover scale, and lean applied.
    var displayedShape: IslandShape {
        let localShown = splitShapes(for: animator.current).shown
        let screenFrame = SpotlightCampoPanelPolicy.displayedScreenRect(
            campoOwnsPrimary: campoOwnsPrimary,
            inertScreenRect: geometry.inert.frame,
            localShownRect: localShown.frame,
            panelFrame: frame
        )
        let r = campoOwnsPrimary ? geometry.inert.cornerRadius : localShown.cornerRadius
        return IslandShape(frame: screenFrame, cornerRadius: r)
    }

    var displayedAdjunctShape: IslandShape? {
        guard !campoOwnsPrimary else { return nil }
        return splitShapes(for: animator.current).adjunct?
            .offsetBy(dx: frame.minX, dy: frame.minY)
    }

    convenience init(screen: NSScreen) {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let desc = DisplayDescriptor(displayID: CGDirectDisplayID(id), frame: screen.frame, scale: screen.backingScaleFactor,
                                     millimeters: id != 0 ? CGDisplayScreenSize(CGDirectDisplayID(id)) : .zero,
                                     isMain: true, hasHardwareAperture: false)
        let metrics = DisplayComponent.displayMetrics(emulate: true, descriptor: desc)
            ?? CenterHUDDisplayMetrics(style: .emulated, displayID: CGDirectDisplayID(id), displayFrame: screen.frame,
                                       availableFrame: screen.frame,
                                       dynamicSensorFrame: IslandGeometry(screen: screen.frame, scale: screen.backingScaleFactor).sensor,
                                       physicalSensorFrame: IslandGeometry(screen: screen.frame, scale: screen.backingScaleFactor).physicalSensor,
                                       defaultMaximumCornerRadius: 32, scale: screen.backingScaleFactor, millimeters: .zero)
        self.init(displayMetrics: metrics)
    }

    init(
        displayMetrics metrics: CenterHUDDisplayMetrics,
        keyLineClasses: GGClassLookup = NSClassFromString,
        cursorDriver: IslandCursorDriver? = nil
    ) {
        displayID = metrics.displayID
        geometry = metrics.geometry
        animator = IslandAnimator(geometry.inert, sensorHeight: geometry.sensor.height)
        keyLineBackdrop = makeKeyLineBackdrop(classes: keyLineClasses)
        keyLineColorMatrixFilter = makeKeyLineColorMatrixFilter(classes: keyLineClasses)
        // Density of the real panel (SkyLight keys the table on points per inch; no physical size gives 5).
        privacyDiameter = PrivacyIndicatorMetrics.diameter(pointsPerInch: PrivacyIndicatorMetrics.pointsPerInch(
            points: metrics.displayFrame.size, millimeters: metrics.millimeters))
        let size = CGSize(width: 520, height: 480)   // squareLarge (430 x 423) + offsets + shadow
        let frame = CGRect(x: metrics.displayFrame.midX - size.width / 2, y: metrics.displayFrame.maxY - size.height,
                           width: size.width, height: size.height)
        captureView = NSVisualEffectView()
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false

        island.wantsLayer = true
        island.frame = CGRect(origin: .zero, size: size)
        island.panel = self
        // Software background: gainMapMode automatic resolves to software on a display without the hardware style
        // (sub_100202d80); HIG: "Live Activities in the Dynamic Island use a black opaque background".
        // Native CALayers with kCACornerCurveID1 match MenuBarAgent 27.3 (CenterHUDStandardZoneBackgroundViewComponent
        // & CenterHUDZoneShadowViewComponent).
        for bg in [primaryBackground, adjunctBackground] {
            bg.backgroundColor = NSColor.black.cgColor
            bg.cornerCurve = islandCornerCurve
            bg.shadowColor = NSColor.black.cgColor
            bg.shadowOpacity = 0
            if bg.responds(to: NSSelectorFromString("setShadowPathIsBounds:")) {
                bg.setValue(true, forKey: "shadowPathIsBounds")
            }
        }
        primaryBackground.name = "primaryBackground"
        adjunctBackground.name = "adjunctBackground"
        adjunctBackground.isHidden = true
        campoNeckLayer.name = "campoNeck"
        campoNeckLayer.fillColor = NSColor.black.cgColor
        campoNeckLayer.isHidden = true
        island.layerUsesCoreImageFilters = true
        blobContainer.name = "blobContainer"
        blobContainer.frame = island.bounds   // filters render within the layer's bounds
        blobContainer.filters = Metaball.filters(scale: metrics.scale)
        for source in [blobPrimary, blobAdjunct] {
            source.backgroundColor = NSColor.black.cgColor
            source.cornerCurve = islandCornerCurve
            blobContainer.addSublayer(source)
        }
        blobPrimary.name = "blobPrimary"
        blobAdjunct.name = "blobAdjunct"
        blobAdjunct.isHidden = true
        blobCampoNeck.name = "blobCampoNeck"
        blobCampoNeck.fillColor = NSColor.black.cgColor
        blobCampoNeck.isHidden = true
        blobContainer.addSublayer(blobCampoNeck)
        island.layer!.addSublayer(blobContainer)
        island.layer!.addSublayer(primaryBackground)
        island.layer!.addSublayer(adjunctBackground)
        island.layer!.addSublayer(campoNeckLayer)
        // Key line: macOS 27.3 `KeyLineViewComponent` (`MenuBarAgent` 0x10033c0e4..0x10033ca04) filters a behind-window
        // `CABackdropLayer` through `CAFilter("colorMatrix")` with `KeyLine.adaptiveColorMatrix` (RGB bias 0.943,
        // alpha = clamp(0.12 - L_709, 0, 1)), masked by native CALayers with borderWidth = KeyLine.thickness and
        // kCACornerCurveID1 (`sub_10033d51c`). Fails closed to `lightenBlendMode` (#262626) if `CAFilter` is
        // unavailable, and uses an opaque non-translucent stroke when Reduce Transparency is enabled.
        keyLineMaskContainer.name = "keyLineMaskContainer"
        keyLineMaskContainer.frame = island.bounds
        for mask in [primaryKeyLineMask, adjunctKeyLineMask] {
            mask.backgroundColor = nil
            mask.borderColor = NSColor.white.cgColor
            mask.borderWidth = KeyLine.thickness
            mask.cornerCurve = islandCornerCurve
            keyLineMaskContainer.addSublayer(mask)
        }
        primaryKeyLineMask.name = "primaryKeyLineMask"
        adjunctKeyLineMask.name = "adjunctKeyLineMask"
        adjunctKeyLineMask.isHidden = true
        keyLineGroup.name = "keyLineGroup"
        keyLineGroup.mask = keyLineMaskContainer
        keyLineGroup.opacity = 0
        if let backdrop = keyLineBackdrop {
            backdrop.frame = island.bounds
            keyLineGroup.addSublayer(backdrop)
        }
        keyLineFallbackLayer.frame = island.bounds
        keyLineGroup.addSublayer(keyLineFallbackLayer)
        keyLineGroup.frame = island.bounds
        island.layer!.addSublayer(keyLineGroup)
        for c in [back, front] {
            c.view.frame = island.bounds
            c.view.wantsLayer = true
            c.view.layerUsesCoreImageFilters = true
            c.mask.name = "contentMask"
            c.mask.backgroundColor = NSColor.black.cgColor
            c.mask.cornerCurve = islandCornerCurve
            c.view.layer!.mask = c.mask
            island.addSubview(c.view)
        }
        privacyDot.opacity = 0
        privacyDot.zPosition = 1   // Opaque hosted NSView layers must never cover the system privacy indicator.
        island.layer!.addSublayer(privacyDot)   // above the content containers
        applyContentsScale(metrics.scale)
        contentView = island
        // AppKit turns on WindowServer's behind-window capture for a window only while it shows an NSVisualEffectView
        // (.behindWindow); the key line backdrop joins that capture group. Measured in IslandDemo keyline-idle: alpha 0
        // turns the capture off again, and WindowServer draws the material above the black background whatever the
        // layer order (a 1 px dot of 38/255), so 1 x 1 pt at alpha 0.01 at the centre of the idle pill (reads 0).
        // hitTest never returns subviews.
        let inert = geometry.inert.frame
        captureView.frame = CGRect(x: inert.midX - frame.minX, y: inert.midY - frame.minY, width: 1, height: 1)
        captureView.blendingMode = .behindWindow
        captureView.state = .active
        captureView.alphaValue = 0.01
        island.addSubview(captureView, positioned: .below, relativeTo: nil)
        updateKeyLineAppearance()

        link = island.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        link.isPaused = true
        appearanceObservation = NSApp?.observe(\.effectiveAppearance, options: []) { [weak self] _, _ in
            if Thread.isMainThread { self?.refreshPrivacyIndicatorStyle() }
            else { DispatchQueue.main.async { self?.refreshPrivacyIndicatorStyle() } }
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            self?.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            self?.refreshPrivacyIndicatorStyle()
            self?.wake()
        }
        hidden = idleHidden(.inert, showWhenIdle: showsIdlePill(), settled: true)
        let resolvedCursorDriver = cursorDriver ?? IslandCursorDriver.system(displayID: displayID)
        cursorHider = IslandCursorHider(
            driver: resolvedCursorDriver,
            isPointerStillInside: { [weak self] in
                guard let self, self.cursorContext.allowsCursorEffect,
                      let hider = self.cursorHider, let point = hider.driver.location() ?? self.cursorPoint,
                      let glyph = hider.prepareGlyph() else { return false }
                if hider.motion.growing { return self.frame.contains(point) && !self.link.isPaused }
                return glyph.contact(at: point, in: self.cursorSensor) != nil
            },
            onWatchdogForceUnhide: { [weak self] in
                guard let self else { return }
                let point = self.cursorHider.driver.location() ?? self.cursorPoint
                self.cursorPoint = point
                if let point, self.containsHit(screenPoint: point) { return }
                self.island.resetTracking()
                guard self.pointer != nil else { return }
                self.pointer = nil
                self.updateHover()
                self.wake()
                self.onHover?(false)
                self.onPointerMove?(nil)
            }
        )
        render(animator.current)
    }

    deinit {
        cursorHider?.invalidate()
        appearanceObservation?.invalidate()
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        cursorHider?.forceUnhide()
    }

    func retireDisplay() {
        retired = true
        cursorHider?.invalidate()
        link.invalidate()
        orderOut(nil)
    }

    // MenuBarAgent 26C5047e 0x10012fda4, 0x10014065c, 0x10013966c: fixed sensor covering,
    // independent of compact wings, adjunct, hover and expanded content. [I] Reuse the privacy envelope.
    private var cursorSensor: IslandShape {
        if zone == .inert { return animator.isSettled ? displayedShape : geometry.inert }
        let f = geometry.panMinimumSensor
        return IslandShape(frame: f, cornerRadius: f.height / 2)
    }

    var cursorContext: IslandCursorContext {
        IslandCursorContext(
            pointerInside: cursorPoint.flatMap { cursorHider?.glyph?.contact(at: $0, in: cursorSensor) } != nil,
            zone: zone,
            campoCoveredOrCollapsing: campoOwnsPrimary || campoTakeoverCollapsing || campoState != .idle,
            isDraggingOrPanning: isPointerDragging || NSEvent.pressedMouseButtons != 0
                || abs(panX.value) > 0.01 || abs(panY.value) > 0.01
                || abs(panX.target) > 0.01 || abs(panY.target) > 0.01,
            isPanelHiddenOrIdleHidden: hidden || retired || !isVisible || alphaValue <= 0.01 || pending != nil || isCursorCaptureActive()
        )
    }

    private func syncCursorHiding() {
        guard let hider = cursorHider, cursorPoint != nil || hider.isHidden else { return }
        guard cursorContext.allowsCursorEffect, let point = hider.driver.location() ?? cursorPoint,
              frame.contains(point) else { hider.forceUnhide(); return }
        cursorPoint = point
        let sensor = cursorSensor
        let near = sensor.frame.insetBy(dx: -NSCursor.arrow.image.size.width, dy: -NSCursor.arrow.image.size.height)
        guard hider.isHidden || near.contains(point), let glyph = hider.prepareGlyph() else {
            hider.forceUnhide()
            return
        }
        let contact = glyph.contact(at: point, in: sensor)
        if contact == nil && (!hider.isHidden || reduceMotion) { hider.forceUnhide(); return }
        // [I] Approximate the top-edge ray test (SkyLight 0x18277d75c) with the last movement vector.
        let last = previousCursorPoint ?? point
        let dx = point.x - last.x, dy = point.y - last.y
        let snap = dy > 0 && dy >= 0.75 * hypot(dx, dy) &&
            abs(point.x + dx / dy * (geometry.screen.maxY - point.y) - sensor.frame.midX) <= sensor.frame.width / 2
        hider.draw(contact: contact, at: point, in: self, snap: reduceMotion || snap)
        if hider.motion.moving { wake() }
    }

    private func applyContentsScale(_ scale: CGFloat) {
        let layers: [CALayer] = [
            primaryBackground, adjunctBackground, campoNeckLayer,
            blobContainer, blobPrimary, blobAdjunct, blobCampoNeck,
            keyLineGroup, keyLineMaskContainer, primaryKeyLineMask, adjunctKeyLineMask,
            front.mask, back.mask, privacyDot, keyLineFallbackLayer
        ]
        for layer in layers { layer.contentsScale = scale }
        keyLineBackdrop?.contentsScale = scale
    }

    private func applyShape(_ s: IslandShape, to layer: CALayer) {
        layer.frame = s.frame
        layer.cornerRadius = min(max(0, s.cornerRadius), min(max(0, s.frame.width), max(0, s.frame.height)) / 2)
    }

    /// Updates frame, geometry, filter scale, and indicator density when display resolution/arrangement changes.
    func updateDisplayMetrics(_ metrics: CenterHUDDisplayMetrics) {
        let dotDiameter = geometry.privacyIndicatorDiameter > 0
            ? PrivacyIndicatorMetrics.diameter(pointsPerInch: PrivacyIndicatorMetrics.pointsPerInch(
                points: metrics.displayFrame.size, millimeters: metrics.millimeters))
            : 0
        privacyDiameter = PrivacyIndicatorMetrics.diameter(pointsPerInch: PrivacyIndicatorMetrics.pointsPerInch(
            points: metrics.displayFrame.size, millimeters: metrics.millimeters))
        var g = metrics.geometry
        g.privacyIndicatorDiameter = dotDiameter
        geometry = g
        animator.sensorHeight = g.sensor.height
        let size = frame.size
        let newOrigin = CGPoint(x: metrics.displayFrame.midX - size.width / 2, y: metrics.displayFrame.maxY - size.height)
        setFrame(CGRect(origin: newOrigin, size: size), display: false)
        blobContainer.filters = Metaball.filters(scale: metrics.scale)
        applyContentsScale(metrics.scale)
        let inert = geometry.inert.frame
        captureView.frame = CGRect(x: inert.midX - frame.minX, y: inert.midY - frame.minY, width: 1, height: 1)
        if let c = geometry.privacyIndicatorCenter {
            privacyDot.position = CGPoint(x: c.x - frame.minX, y: c.y - frame.minY)
        }
        if campoOwnsPrimary {
            animator = IslandAnimator(geometry.inert, sensorHeight: g.sensor.height)
            render(geometry.inert)
        } else if case .expanded = zone, !isContentCovered {
            let (target, views, z) = layout(shown)
            zone = z
            if case .expanded(let t) = z { expandedType = t }
            incoming = views
            for (v, _) in views { v.layoutSubtreeIfNeeded() }
            animator = IslandAnimator(target, sensorHeight: g.sensor.height)
            if var a = adjunct, !a.leaving {
                a.motion = AdjunctMotion(dividing: a.motion, content: a.motion.content, target: target,
                                         current: target, in: geometry, response: Springs.transition.response)
                a.motion.finish()
                adjunct = a
            }
            updateHover(allowRim: false)
            render(target)
        } else { relayout() }
        onObstructionChange?()
    }

    private func setHidden(_ h: Bool) {
        guard h != hidden else { return }
        hidden = h
        hideTime = 0
        syncCursorHiding()
    }

    /// Configures the keyline backdrop/fallback sublayers for adaptive color matrix, fail-closed lighten, or Reduce Transparency.
    private func updateKeyLineAppearance() {
        let mode = resolveKeyLineRenderMode(
            reduceTransparency: reduceTransparency,
            hasBackdrop: keyLineBackdrop != nil,
            hasColorMatrixFilter: keyLineColorMatrixFilter != nil
        )
        keyLineRenderMode = mode
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch mode {
        case .adaptiveColorMatrix:
            keyLineBackdrop?.isHidden = false
            keyLineBackdrop?.filters = keyLineColorMatrixFilter.map { [$0] }
            keyLineFallbackLayer.isHidden = true
            keyLineFallbackLayer.compositingFilter = nil
            captureView.isHidden = false
        case .lightenFallback:
            keyLineBackdrop?.isHidden = false
            keyLineBackdrop?.filters = nil
            keyLineFallbackLayer.isHidden = false
            keyLineFallbackLayer.backgroundColor = NSColor(
                srgbRed: KeyLine.lightenGray, green: KeyLine.lightenGray, blue: KeyLine.lightenGray, alpha: 1
            ).cgColor
            keyLineFallbackLayer.compositingFilter = "lightenBlendMode"
            captureView.isHidden = false
        case .reduceTransparency:
            keyLineBackdrop?.isHidden = true
            keyLineBackdrop?.filters = nil
            keyLineFallbackLayer.isHidden = false
            keyLineFallbackLayer.backgroundColor = NSColor(
                srgbRed: KeyLine.reduceTransparencyGray, green: KeyLine.reduceTransparencyGray,
                blue: KeyLine.reduceTransparencyGray, alpha: 1
            ).cgColor
            keyLineFallbackLayer.compositingFilter = nil
            captureView.isHidden = true
        }
        CATransaction.commit()
    }

    /// `momentary`: the element comes and goes on its own (HUD, banner); it arrives with
    /// transitionPolicy.momentaryArrivalResponseScale.
    /// `throughInert`: another element replaces the shown one (CenterHUDPrimaryZoneTransitionConfiguration.throughInert
    /// { from, to, waypoint }): collapse to the inert pill, then grow into `state` once the collapse passes
    /// Springs.collisionProgress [V mode and value, I when the resolver picks it: a different primary element].
    func show(_ state: IslandState, momentary: Bool = false, throughInert: Bool, responseScale: Double? = nil) {
        if case .inert = state {
            return show(state, momentary: momentary, responseScale: responseScale)
        }
        guard throughInert, !reduceMotion, !campoTakeoverCollapsing, !campoOwnsPrimary else {
            return show(state, momentary: momentary, responseScale: responseScale)
        }
        if let existing = pending {
            pending = (state, momentary, responseScale ?? existing.responseScale, existing.boundary, existing.neutralHoldRemaining)
            wake()
            return
        }
        guard zone != .inert else {
            return show(state, momentary: momentary, responseScale: responseScale)
        }
        let isAdjunctTapPromotion: Bool = {
            guard case .split = shown, adjunct != nil, case .expanded = state else { return false }
            return true
        }()
        present(.inert, momentary: false, responseScale: responseScale)
        var boundary = Tween(0)
        boundary.transition(to: 1, response: Springs.transition.response * (responseScale ?? 1))
        pending = (state, momentary, responseScale, boundary,
                   isAdjunctTapPromotion ? Self.adjunctPromotionNeutralHold : 0)
    }

    /// Shape, anchored views and zone of a state. Anchors are edge-relative, so they hold when only the shape changes.
    private func layout(_ state: IslandState) -> (target: IslandShape, views: [(NSView, Anchor)], zone: Zone) {
        switch state {
        case .inert:
            return (geometry.inert, [], .inert)
        case let .compact(leading, trailing, asymmetric):
            let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
            let l = asymmetric
                ? geometry.compactAsymmetric(leading: leading.frame.width, trailing: trailing?.frame.width, isRTL: isRTL)
                : geometry.compact(leading: leading.frame.width, trailing: trailing?.frame.width, isRTL: isRTL)
            var views: [(NSView, Anchor)] = [(leading, isRTL
                ? .trailing(l.shape.frame.maxX - l.leadingX)
                : .leading(l.leadingX - l.shape.frame.minX))]
            if let trailing, let x = l.trailingX {
                views.append((trailing, isRTL ? .leading(x - l.shape.frame.minX) : .trailing(l.shape.frame.maxX - x)))
            }
            return (l.shape, views, .compact)
        case let .minimal(view, edge):
            let l = geometry.minimal(width: view.frame.width, edge: edge)
            return (l.shape, [(view, edge == .leading ? .leading(l.contentX - l.shape.frame.minX) : .trailing(l.shape.frame.maxX - l.contentX))], .minimal)
        case let .split(primary, _):
            let l = geometry.minimal(width: primary.frame.width, edge: .leading, hasAdjunct: true)
            return (l.shape, [(primary, .leading(l.contentX - l.shape.frame.minX))], .minimal)
        case let .expanded(view, size, type, shape, _):
            let l = geometry.expanded(content: size, type: type, preference: shape)
            view.setFrameSize(l.shape.frame.size)
            return (l.shape, [(view, .center)], .expanded(l.type))
        }
    }

    func show(_ state: IslandState, momentary: Bool = false, responseScale: Double? = nil) {
        present(state, momentary: momentary, responseScale: responseScale)
    }

    private func present(_ state: IslandState, momentary: Bool, responseScale: Double?) {
        if pending != nil, case .inert = state, !campoTakeoverCollapsing, !campoOwnsPrimary, campoState != .dropPreview {
            pending = nil
            wake()
            syncCursorHiding()
            return
        }
        pending = nil
        if campoTakeoverCollapsing || campoOwnsPrimary || campoState == .dropPreview {
            // Do not swap either container during the host's collapse or drop preview. Last writer wins, including .inert.
            deferredPresentation = (state, momentary, responseScale)
            syncCursorHiding()
            return
        }
        let defaultScale = momentary ? Springs.momentaryArrivalResponseScale : Springs.momentaryDepartureResponseScale
        shown = state
        let (target, views, z) = layout(state)
        zone = z
        if case .expanded(let t) = zone { expandedType = t } else { expandedType = nil }
        let t = Springs.transition
        let response = t.response * (responseScale ?? defaultScale)
        panOnAdjunct = false
        panPointerY = nil
        panX.set(0, response: response, damping: t.damping)
        panY.set(0, response: response, damping: t.damping)
        let s = zone.shadow
        for bg in [primaryBackground, adjunctBackground] {
            bg.shadowRadius = s.radius
            bg.shadowOffset = CGSize(width: 0, height: -s.offsetY)
        }
        shadowAlpha.set(Double(s.opacity), response: response, damping: t.damping)
        let k = zone == .inert ? KeyLine.disappearSpring : KeyLine.appearSpring
        keyLineAlpha.set(keyLineOpacity(zone), response: k.response, damping: k.damping)
        setHidden(idleHidden(zone, showWhenIdle: showsIdle, settled: false))

        // Content choreography (sub_10011a8a8, island-re): the new item is set at once to blur 16.666, opacity 0 and
        // scale min(old / new) (sub_10011c0c8), then springs to blur 0, opacity 1, identity on the transition spring;
        // the old item springs to blur 16.666, opacity 0 and the reverse scale [I reverse].
        let old = animator.current.frame.size, new = target.frame.size
        if keepsPresentedContent(views.map(\.0), shown: incoming.map(\.0)) {
            incoming = views   // same views: new anchors only, no swap, blur, fade or entry scale
        } else {
            for (v, _) in outgoing where v.superview === back.view { v.removeFromSuperview() }
            // Retargeting the new item (e.g. Campo collapse) must not fade its predecessor back in.
            outgoingFade = Tween(min(max(fade.value, 0), 1))
            outgoingFade.set(0, response: response, damping: t.damping)
            outgoing = incoming
            incoming = views
            swap(&front, &back)   // the old front keeps its views and becomes the outgoing container
            followsShape = false  // a presented view keeps its final size; it scales in (entry scale) instead of reflowing
            back.scale.set(Double(contentEntryScale(from: new, to: old)), response: response, damping: t.damping)
            front.scale = Tween(Double(contentEntryScale(from: old, to: new)))
            front.scale.set(1, response: response, damping: t.damping)
            for (v, _) in incoming {
                v.layer?.setAffineTransform(.identity)
                v.alphaValue = 0
                front.view.addSubview(v)
                v.layoutSubtreeIfNeeded()   // presentation.stallDeadline: present only once the client content is laid out
                v.displayIfNeeded()
            }
            fade = Tween(0)
            fade.set(1, response: response, damping: t.damping)
        }
        awaitingArrival = momentary && fade.value < 1
        let current = animator.current, targetChanged = target.frame != animator.targetFrame
        animator.setTarget(target, response: response, damping: t.damping)
        if let view = state.adjunctView { divide(view, primary: target, current: current, response: response) }
        else {
            pendingAdjunct = nil
            recombine(primary: target, current: current, response: response)
        }
        updateHover(allowRim: !targetChanged)
        syncCursorHiding()
        wake()
    }

    /// Mitosis (CenterHUDAdjunctMitosisZoneModelComponent, AdjunctMotion): the adjunct buds from the primary's right end
    /// to its own capsule while its content clears from transitions.contentBlurRadius.
    /// A replacement waits for recombination's collision milestone (0x10018a778..0x10018a794);
    /// the same view stays steady or reverses an interrupted recombination [I spring interpolation].
    private func divide(_ view: NSView, primary: IslandShape, current: IslandShape, response: Double) {
        let t = Springs.transition, same = adjunct?.view === view
        if same, adjunct?.leaving == false, adjunct?.motion.content == view.frame.size {
            pendingAdjunct = nil
            return
        }
        if !same, adjunct != nil {
            pendingAdjunct = (view, response)
            recombine(primary: primary, current: current, response: response)
            return
        }
        pendingAdjunct = nil
        let motion = AdjunctMotion(dividing: same ? adjunct?.motion : nil, content: view.frame.size, target: primary,
                                   current: current, in: geometry, response: response)
        adjunct = Adjunct(view: view, motion: motion, fade: same ? adjunct!.fade : Tween(0))
        if view.superview !== island { view.alphaValue = 0; island.addSubview(view) }
        adjunct!.fade.set(1, response: response, damping: t.damping)
        mitosis = true
        mitosisProgress = Tween(0)
        mitosisProgress.set(1, response: response, damping: t.damping)
    }

    /// Recombination follows the animated primary guide into the hidden layout, including expansion of the primary.
    private func recombine(primary: IslandShape, current: IslandShape, response: Double) {
        guard var a = adjunct, !a.leaving else { return }
        let t = Springs.transition
        a.motion.recombine(target: primary, current: current, in: geometry, response: response)
        a.fade.set(0, response: response, damping: t.damping)
        a.leaving = true
        adjunct = a
        mitosis = true
        mitosisProgress = Tween(0)
        mitosisProgress.set(1, response: response, damping: t.damping)
    }

    /// Resizes expanded content in place (slider inflation): new shape target, same content view, no crossfade.
    /// Driven by the pointer, so it uses centerHUD.interaction.contentInteractionSpring.
    /// The content view then takes the animated shape's size every frame (one source of geometry: content and island ride
    /// the same resize spring; the content lays itself out from its own size).
    func reshape(expanded size: CGSize) {
        let l = geometry.expanded(content: size, type: nil, preference: .systemBanner)   // slider only
        followsShape = true
        let c = Springs.contentInteraction
        animator.setTarget(l.shape, response: c.response, damping: c.damping, impulse: c.retargetImpulse)
        wake()
    }

    /// Privacy indicators in use (camera, microphone, screen / system audio recording). Draws one dot (PrivacyIndicatorKind
    /// .shown) at the sensor's maxX + 6 and widens the inert pill and minimal views around it (27.3 MenuBarAgent). An
    /// empty set keeps the dot PrivacyIndicatorMetrics.exitHold, then fades it and shrinks to the indicator-free shape.
    func setPrivacyIndicators(_ kinds: Set<PrivacyIndicatorKind>) {
        if kinds.isEmpty && (privacyExit != nil || privacyFadingOut) { return }
        privacyExit?.cancel()
        privacyExit = nil
        guard let kind = PrivacyIndicatorKind.shown(in: kinds) else {
            guard geometry.privacyIndicatorDiameter > 0 else { return }
            let exit = DispatchWorkItem { [weak self] in self?.removePrivacyIndicator() }
            privacyExit = exit
            DispatchQueue.main.asyncAfter(deadline: .now() + PrivacyIndicatorMetrics.exitHold, execute: exit)
            return
        }
        let appearing = geometry.privacyIndicatorDiameter == 0
        let cancellingExit = privacyFadingOut
        privacyFadingOut = false
        privacyKind = kind
        geometry.privacyIndicatorDiameter = privacyDiameter
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyPrivacyDotStyle(kind: kind)
        if let c = geometry.privacyIndicatorCenter { privacyDot.position = CGPoint(x: c.x - frame.minX, y: c.y - frame.minY) }
        if appearing || cancellingExit {
            privacyDot.removeAllAnimations()
            privacyDot.opacity = 1
        }
        if appearing { fadePrivacyDot(from: 0, to: 1, delay: PrivacyIndicatorMetrics.appearDelay, duration: PrivacyIndicatorMetrics.appearDuration) }
        CATransaction.commit()
        if appearing {
            relayout()
            onObstructionChange?()
        }
    }

    private func applyPrivacyDotStyle(kind: PrivacyIndicatorKind) {
        // Context.appearance is the menu bar's appearance; the app's effective appearance stands in for it [I].
        let appearance = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        PrivacyIndicatorMetrics.style(privacyDot, kind: kind, diameter: privacyDiameter, dark: dark,
                                      differentiateWithoutColor: NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor)
    }

    private func refreshPrivacyIndicatorStyle() {
        guard let kind = privacyKind, geometry.privacyIndicatorDiameter > 0, !privacyFadingOut else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyPrivacyDotStyle(kind: kind)
        CATransaction.commit()
    }

    private func removePrivacyIndicator() {
        privacyExit = nil
        privacyKind = nil
        privacyFadingOut = true
        geometry.privacyIndicatorDiameter = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        privacyDot.opacity = 0
        fadePrivacyDot(from: 1, to: 0, delay: 0, duration: PrivacyIndicatorMetrics.exitFade)
        CATransaction.commit()
        relayout()
        onObstructionChange?()
    }

    private func fadePrivacyDot(from: Float, to: Float, delay: Double, duration: Double) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.beginTime = CACurrentMediaTime() + delay
        a.duration = duration
        a.fillMode = .backwards
        privacyDot.add(a, forKey: "fade")
    }

    /// Retargets the shown state's shape after the indicator changed; content stays (edge-relative anchors). Expanded
    /// shapes ignore the indicator and may have been resized in place, so they are left alone.
    private func relayout() {
        if case .expanded = zone { return }
        let target = layout(shown).target, t = Springs.transition, current = animator.current
        let targetChanged = target.frame != animator.targetFrame
        animator.setTarget(target, response: t.response, damping: t.damping)
        if let view = shown.adjunctView { divide(view, primary: target, current: current, response: t.response) }
        setHidden(idleHidden(zone, showWhenIdle: showsIdle, settled: false))
        updateHover(allowRim: !targetChanged)
        syncCursorHiding()
        wake()
    }

    /// The idle pill stays visible while it holds a privacy indicator or a swipe-hidden activity.
    private var showsIdle: Bool {
        shouldShowIdlePill(showWhenIdle: showsIdlePill(), privacyDiameter: geometry.privacyIndicatorDiameter,
                          hasHiddenActivity: hasHiddenActivity)
    }

    /// Tracks live horizontal swipe displacement using 27.3 pan tracking spring (0.694 / 0.85).
    func setPan(translation: CGPoint, onAdjunct: Bool = false, pointerY: CGFloat? = nil) {
        let s = PanMetrics.trackingSpring
        panOnAdjunct = onAdjunct
        panPointerY = pointerY
        panX.set(Double(translation.x), response: s.response, damping: s.damping, impulse: s.retargetImpulse)
        panY.set(Double(translation.y), response: s.response, damping: s.damping, impulse: s.retargetImpulse)
        syncCursorHiding()
        wake()
    }

    /// Snaps an un-committed pan back using 27.3 pan settle spring (0.6 / 0.512).
    func cancelPan() {
        let s = PanMetrics.settleSpring
        panX.set(0, response: s.response, damping: s.damping)
        panY.set(0, response: s.response, damping: s.damping)
        syncCursorHiding()
        wake()
    }

    private func panned(_ shape: IslandShape, sensor: CGRect) -> (shape: IslandShape, blur: Double) {
        guard abs(panX.value) > 0.01 || abs(panY.value) > 0.01 else { return (shape, 0) }
        let yFraction = panPointerY.map {
            shape.frame.height > 0 ? min(max(Double((shape.frame.maxY - $0) / shape.frame.height), 0), 1) : 0
        } ?? 0.5
        let res = PanLayout.primary(resting: shape.frame, sensor: sensor, containerWidth: geometry.screen.width,
                                    translation: CGPoint(x: panX.value, y: panY.value), yFraction: yFraction)
        return (IslandShape(frame: res.frame, cornerRadius: shape.cornerRadius),
                res.contentTransitionProgress * PanMetrics.maxContentBlur)
    }

    private func splitShapes(for shape: IslandShape) -> (
        local: IslandShape,
        panLocal: IslandShape,
        shown: IslandShape,
        adjunct: IslandShape?,
        panBlur: Double
    ) {
        let local = shape.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let minSensorLocal = geometry.panMinimumSensor.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let panPrimary = (panOnAdjunct && adjunct != nil) ? (local, 0.0) : panned(local, sensor: minSensorLocal)
        let panLocal = panPrimary.0
        let shown = primaryHover.apply(to: panLocal)
        let primaryHoverShiftX = shown.frame.maxX - panLocal.frame.maxX
        let panWorld = panLocal.offsetBy(dx: frame.minX, dy: frame.minY)
        let adj = adjunct.map { a -> IslandShape in
            let s = a.motion.shape(primary: panWorld, in: geometry)
            var af = s.frame.offsetBy(dx: -frame.minX + primaryHoverShiftX, dy: -frame.minY)
            if panOnAdjunct, abs(panX.value) > 0.01 {
                af = PanLayout.adjunct(resting: af, deltaX: panX.value)
            }
            return adjHover.apply(to: IslandShape(frame: af, cornerRadius: s.cornerRadius))
        }
        return (local, panLocal, shown, adj, panPrimary.1)
    }

    private func wake() {
        if link.isPaused { lastTimestamp = nil }
        link.isPaused = false
    }

    /// Hover scale and lean toward the pointer per capsule (centerHUD.interaction, contentInteractionSpring).
    private func updateHover(allowRim: Bool = true) {
        let target = animator.targetShape, m = hoverMetrics(zone)
        let primaryActive = pointer.map { primaryHover.contains($0, shape: target, metrics: m, allowRim: allowRim) } ?? false
        primaryHover.update(active: primaryActive, frame: target.frame, pointer: pointer, metrics: m)

        let adjTarget: IslandShape? = adjunct.flatMap { a in
            guard !a.leaving else { return nil }
            let base = geometry.adjunct(after: target, content: a.motion.content)
            let shift = primaryHover.apply(to: target).frame.maxX - target.frame.maxX
            return IslandShape(frame: base.frame.offsetBy(dx: shift, dy: 0), cornerRadius: base.cornerRadius)
        }
        // Adjunct uses compact/minimal interaction metrics (adjunctHoverScale 1.05, adjunctHoverLean (2, 1)).
        let adjMetrics = hoverMetrics(.minimal)
        let adjActive = !primaryActive && (pointer.flatMap { p in
            adjTarget.map { adjHover.contains(p, shape: $0, metrics: adjMetrics, allowRim: allowRim) }
        } ?? false)
        adjHover.update(active: adjActive, frame: adjTarget?.frame ?? .zero, pointer: pointer, metrics: adjMetrics)
    }

    @objc private func tick(_ l: CADisplayLink) {
        let dt = lastTimestamp.map { min(max(l.timestamp - $0, 0), 1.0 / 30) } ?? l.duration
        if let last = lastTimestamp, frameIntervals.count < 600 { frameIntervals.append(l.timestamp - last) }   // bounded
        lastTimestamp = l.timestamp
        advance(dt: dt)
    }

    /// Resolve spatial transitions in one frame, preserving direct manipulation and normal completion callbacks.
    private func finishReducedMotion() {
        if let p = pending { show(p.state, momentary: p.momentary, responseScale: p.responseScale) }
        if campoTakeoverCollapsing { campoCollapseBoundary = Tween(1) }
        animator = IslandAnimator(animator.targetShape, sensorHeight: geometry.sensor.height)
        primaryHover = HoverSpring()
        adjHover = HoverSpring()
        panX = Tween(panX.target)
        panY = Tween(panY.target)
        fade = Tween(fade.target)
        outgoingFade = Tween(0)
        front.scale = Tween(front.scale.target)
        back.scale = Tween(back.scale.target)
        keyLineAlpha = Tween(keyLineAlpha.target)
        shadowAlpha = Tween(shadowAlpha.target)
        mitosisProgress = Tween(1)
        if let next = pendingAdjunct {
            if let view = adjunct?.view, view.superview === island { view.removeFromSuperview() }
            adjunct = nil
            divide(next.view, primary: animator.current, current: animator.current, response: next.response)
        }
        if var a = adjunct {
            a.motion.finish()
            a.fade = Tween(a.fade.target)
            adjunct = a
        }
    }

    /// Advances panel springs by `dt` seconds and renders one frame.
    func advance(dt: Double) {
        let revealing = reduceMotion && pending != nil
        if reduceMotion { finishReducedMotion() }
        let shape = animator.step(dt)
        if var p = pending {
            _ = p.boundary.step(dt)
            if p.boundary.value >= Springs.collisionProgress {
                if p.neutralHoldRemaining > 0 {
                    p.neutralHoldRemaining = max(0, p.neutralHoldRemaining - dt)
                    pending = p
                } else {
                    show(p.state, momentary: p.momentary, responseScale: p.responseScale)
                    onContentRevealed?()
                }
            } else {
                pending = p
            }
        }
        let wasWaiting = campoTakeoverCollapsing
        if campoTakeoverCollapsing {
            _ = campoCollapseBoundary.step(dt)
            if campoCollapseBoundary.value >= Springs.collisionProgress {
                campoTakeoverCollapsing = false
                campoCollapseBoundary = Tween(1)
                animator = IslandAnimator(geometry.inert, sensorHeight: geometry.sensor.height)
                fade = Tween(0)
                outgoingFade = Tween(0)
                keyLineAlpha = Tween(0)
                shadowAlpha = Tween(0)
            }
        }
        if campoState == .idle {
            setHidden(idleHidden(zone, showWhenIdle: showsIdle, settled: animator.isSettled))
        }
        hideTime = reduceMotion ? IdleHide.duration : min(hideTime + dt, IdleHide.duration)
        let tweens = [fade.step(dt), primaryHover.step(dt), adjHover.step(dt),
                      panX.step(dt), panY.step(dt), keyLineAlpha.step(dt), shadowAlpha.step(dt),
                      front.scale.step(dt), back.scale.step(dt), mitosisProgress.step(dt),
                      hideTime >= IdleHide.duration, outgoingFade.step(dt)]
        var adjunctSettled = true
        if var a = adjunct {
            let moved = a.motion.step(dt, primary: shape, in: geometry)
            adjunctSettled = a.fade.step(dt) && moved
            adjunct = a
            if a.leaving, (pendingAdjunct != nil && a.motion.recombinationProgress >= Springs.collisionProgress) || adjunctSettled {
                // A minimal view may already have moved into the primary content container after a role swap.
                if a.view.superview === island {
                    a.view.layer?.setAffineTransform(.identity)
                    a.view.removeFromSuperview()
                }
                adjunct = nil
                if let next = pendingAdjunct {
                    divide(next.view, primary: layout(shown).target,
                           current: shape, response: next.response)
                    updateHover(allowRim: false)
                    adjunctSettled = false
                }
            }
        }
        // 0x100107800: mitosis remains enabled until the adjunct transition reports completed.
        if adjunctSettled { mitosis = false }
        if (panOnAdjunct || panPointerY != nil), tweens[3], tweens[4], abs(panX.value) <= 0.01, abs(panY.value) <= 0.01 {
            panOnAdjunct = false
            panPointerY = nil
        }
        render(shape)
        syncCursorHiding()
        // Use the first arrival at 1.0 (CenterHUD transitions.timeoutStartProgress), not spring settlement.
        if (revealing || awaitingArrival) && !isContentCovered && fade.value >= 1 {
            awaitingArrival = false
            onContentRevealed?()
        }
        if wasWaiting && isCampoReady { onCampoReady?() }
        if pending == nil && !campoTakeoverCollapsing && animator.isSettled && !tweens.contains(false) && adjunctSettled {
            for (v, _) in outgoing where v.superview === back.view { v.removeFromSuperview() }
            outgoing = []
            link.isPaused = !cursorHider.motion.moving
        }
    }

    private func render(_ shape: IslandShape) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let layoutShapes = splitShapes(for: shape)
        let local = layoutShapes.local
        let panLocal = layoutShapes.panLocal
        let panBlur = layoutShapes.panBlur
        let k = CGFloat(primaryHover.scale.value), offset = CGPoint(x: primaryHover.x.value, y: primaryHover.y.value)
        let inertLocal = IslandShape(
            frame: SpotlightCampoPanelPolicy.windowLocalRect(fromScreen: geometry.inert.frame, panelFrame: frame),
            cornerRadius: geometry.inert.cornerRadius
        )
        let shown = campoOwnsPrimary ? inertLocal : layoutShapes.shown
        let path = islandPath(shown)
        // IdleHide shrinks the black fill only: the key line and shadow are already 0 when idle, and the 1 pt capture
        // view must stay as it is to keep the key line backdrop alive.
        let f = campoOwnsPrimary ? (w: CGFloat(1), h: CGFloat(1)) : IdleHide.factors(hideTime, hiding: hidden), sf = shown.frame
        let w = sf.width * f.w, h = sf.height * f.h
        let fillShape: IslandShape = f == (1, 1) ? shown
            : IslandShape(frame: CGRect(x: sf.midX - w / 2, y: sf.midY - h / 2, width: w, height: h), cornerRadius: min(w, h) / 2)
        // Adjunct capsule: keeps interContainerPadding past primary's hovered & panned trailing edge, with its own hover transform.
        let hideAdjunct = campoOwnsPrimary
        let adj = hideAdjunct ? nil : layoutShapes.adjunct
        var hit = path
        if let adj {
            let h2 = CGMutablePath(); h2.addPath(path); h2.addPath(islandPath(adj)); hit = h2
        }
        let campoNeck: SpotlightMitosisNeck? = {
            guard case let .draggingOut(screenPill, _, dragDelta) = campoState else { return nil }
            let localPill = screenPill.offsetBy(dx: -frame.minX, dy: -frame.minY)
            return SpotlightMitosisGeometry.neck(sensorRect: shown.frame, spotlightTopPill: localPill, dragDelta: dragDelta)
        }()
        let joined = mitosis && adj != nil
        // Separate ordinary backgrounds and inset mitosis sources, as in 0x1001b4694..0x1001b46e8.
        if fillShape.frame.width > 0 && fillShape.frame.height > 0 {
            applyShape(fillShape, to: primaryBackground)
            primaryBackground.isHidden = false
        } else {
            primaryBackground.frame = fillShape.frame
            primaryBackground.cornerRadius = 0
            primaryBackground.isHidden = true
        }
        if let adj, adj.frame.width > 0 && adj.frame.height > 0 {
            applyShape(adj, to: adjunctBackground)
            adjunctBackground.isHidden = false
        } else {
            adjunctBackground.isHidden = true
        }
        if let neck = campoNeck {
            campoNeckLayer.path = neck.path
            campoNeckLayer.isHidden = false
        } else {
            campoNeckLayer.path = nil
            campoNeckLayer.isHidden = true
        }
        // At rest the blob keeps a 1 pt square: blurred to alpha 1 / (2 pi sigma^2) < 0.004 it is cut by the threshold, but
        // the filters stay compiled, so the first merge does not stall (ControlCenter 2026-11-23: one 150 ms hold on the
        // first collapse after launch) [I cause: Core Image kernel compile on first use].
        if joined, let adj {
            applyShape(Metaball.source(shown, scale: geometry.scale), to: blobPrimary)
            applyShape(Metaball.source(adj, scale: geometry.scale), to: blobAdjunct)
            blobAdjunct.isHidden = false
            blobCampoNeck.path = nil
            blobCampoNeck.isHidden = true
        } else if let neck = campoNeck {
            applyShape(Metaball.source(shown, scale: geometry.scale), to: blobPrimary)
            blobAdjunct.isHidden = true
            blobCampoNeck.path = neck.path
            blobCampoNeck.isHidden = false
        } else {
            blobPrimary.frame = CGRect(x: local.frame.midX, y: local.frame.midY, width: 1, height: 1)
            blobPrimary.cornerRadius = 0
            blobAdjunct.isHidden = true
            blobCampoNeck.path = nil
            blobCampoNeck.isHidden = true
        }
        alphaValue = 1
        let shadowOpacity: Float = campoOwnsPrimary ? 0 : Float(max(shadowAlpha.value, 0))
        primaryBackground.shadowOpacity = shadowOpacity
        adjunctBackground.shadowOpacity = (adj != nil && !campoOwnsPrimary) ? shadowOpacity : 0
        let t = KeyLine.thickness
        func applyKeyLineMask(_ s: IslandShape, to layer: CALayer) {
            let r = min(max(0, s.cornerRadius), min(max(0, s.frame.width), max(0, s.frame.height)) / 2)
            layer.frame = s.frame.insetBy(dx: -t, dy: -t)
            layer.cornerRadius = r + t
        }
        applyKeyLineMask(shown, to: primaryKeyLineMask)
        // Ring the adjunct only once it is clear of the primary's trailing edge.
        if let adj, adj.frame.minX >= shown.frame.maxX {
            applyKeyLineMask(adj, to: adjunctKeyLineMask)
            adjunctKeyLineMask.isHidden = false
        } else {
            adjunctKeyLineMask.isHidden = true
        }
        keyLineGroup.opacity = (campoOwnsPrimary || hidden) ? 0
            : (joined && mitosisProgress.value < KeyLine.mitosisRestorationProgress
               ? 0 : Float(min(max(keyLineAlpha.value, 0), 1)))
        island.hitPath = (hidden || pending != nil || campoState != .idle) ? nil : hit   // hidden or Campo-yielded island takes no clicks or hover
        if hideAdjunct, let a = adjunct, a.view.superview === island {
            a.view.alphaValue = 0
        } else if let a = adjunct, let adj, a.view.superview === island {
            let s = a.view.bounds.size, p = min(max(a.fade.value, 0), 1)
            a.view.setFrameOrigin(CGPoint(x: adj.frame.midX - s.width / 2, y: adj.frame.midY - s.height / 2))
            a.view.alphaValue = p
            a.view.wantsLayer = true
            let scale = a.motion.contentScale * CGFloat(adjHover.scale.value)
            a.view.layer?.setAffineTransform(CGAffineTransform(translationX: s.width * (1 - scale) / 2,
                                                              y: s.height * (1 - scale) / 2).scaledBy(x: scale, y: scale))
            let blur = (1 - p) * contentBlurRadius
            a.view.layer?.filters = blur > 0.05 ? [CIFilter(name: "CIGaussianBlur", parameters: ["inputRadius": blur])!] : nil
        }
        // Content is laid out on the unhovered shape, then scaled about its center by the hover scale and its item scale.
        let shownClampedRadius = min(max(0, shown.cornerRadius), min(max(0, shown.frame.width), max(0, shown.frame.height)) / 2)
        for c in [front, back] {
            // sublayerTransform applies about the layer's anchor point; AppKit layers use (0, 0), not the center.
            guard let layer = c.view.layer else { continue }
            let anchor = CGPoint(x: layer.bounds.width * layer.anchorPoint.x, y: layer.bounds.height * layer.anchorPoint.y)
            let d = CGPoint(x: panLocal.frame.midX - anchor.x, y: panLocal.frame.midY - anchor.y), s = k * CGFloat(c.scale.value)
            let a = CGAffineTransform(translationX: d.x + offset.x, y: d.y + offset.y).scaledBy(x: s, y: s).translatedBy(x: -d.x, y: -d.y)
            layer.sublayerTransform = CATransform3DMakeAffineTransform(a)
            // The mask is transformed by sublayerTransform too: give it the island frame & radius in pre-transform space so
            // it clips to exactly the island on screen with native kCACornerCurveID1.
            if abs(s) > 1e-6 {
                let inverse = a.inverted()
                c.mask.isHidden = false
                c.mask.frame = shown.frame.applying(inverse)
                c.mask.cornerRadius = shownClampedRadius / abs(s)
            } else {
                c.mask.isHidden = true
                c.mask.frame = .zero
                c.mask.cornerRadius = 0
            }
        }
        let campoContentScale = campoOwnsPrimary ? 0.0 : 1.0
        let rawFade = min(max(fade.value, 0), 1)
        place(incoming, panLocal.frame, alpha: rawFade * campoContentScale, followShape: followsShape, extraBlur: panBlur)
        // Keep the privacy dot in the dedicated concentric end slot for non-notch unified compact lyrics pills
        // so it never sits on top of lyric text; all other states keep the sensor-adjacent position.
        if geometry.privacyIndicatorDiameter > 0 {
            let isUnifiedAsymmetric: Bool = {
                if case .compact(_, _, true) = self.shown, !geometry.hasHardwareAperture { return true }
                return false
            }()
            if isUnifiedAsymmetric {
                let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
                if let c = geometry.privacyIndicatorCenter(for: shown, isUnifiedCompactAsymmetric: true, isRTL: isRTL) {
                    privacyDot.position = c
                }
            } else if let c = geometry.privacyIndicatorCenter {
                privacyDot.position = CGPoint(x: c.x - frame.minX, y: c.y - frame.minY)
            }
        }
        // A view can already have moved to the new primary or adjunct during a split role change.
        outgoing.removeAll { $0.0.superview !== back.view }
        place(outgoing, panLocal.frame, alpha: min(max(outgoingFade.value, 0), 1) * campoContentScale, followShape: false, extraBlur: panBlur)
        CATransaction.commit()
    }

    private func place(_ views: [(NSView, Anchor)], _ f: CGRect, alpha: Double, followShape: Bool, extraBlur: Double) {
        let blur = (1 - alpha) * contentBlurRadius + extraBlur
        for (v, a) in views {
            if followShape, case .center = a {
                let targetSize = CGSize(width: geometry.roundPx(f.width), height: geometry.roundPx(f.height))
                if v.frame.size != targetSize { v.setFrameSize(targetSize) }
            }
            let s = v.frame.size
            let x: CGFloat
            let y: CGFloat
            switch a {
            case .leading(let o):
                x = f.minX + o
                y = f.midY - s.height / 2
            case .trailing(let o):
                x = f.maxX - o   // o = distance from the right edge to the view's left edge
                y = f.midY - s.height / 2
            case .center:
                x = f.midX - s.width / 2
                y = followShape ? (f.maxY - s.height) : (f.midY - s.height / 2)
            }
            v.setFrameOrigin(CGPoint(x: x, y: y))
            v.alphaValue = alpha
            v.wantsLayer = true
            v.layer?.filters = blur > 0.05 ? [CIFilter(name: "CIGaussianBlur", parameters: ["inputRadius": blur])!] : nil
        }
    }

    /// Hit the full animated capsule, not just the (often much smaller) icon inside it.
    func containsAdjunct(contentPoint p: CGPoint) -> Bool {
        guard !isContentCovered, let primary = incoming.first?.0, let a = adjunct, !a.leaving,
              a.view === shown.adjunctView, let shape = splitShapes(for: animator.current).adjunct else { return false }
        let local = primary.isFlipped ? p : CGPoint(x: p.x, y: primary.bounds.height - p.y)
        return islandPath(shape).contains(island.convert(local, from: primary))
    }

    func containsHit(windowPoint: NSPoint) -> Bool {
        island.hitPath?.contains(island.convert(windowPoint, from: nil)) == true
    }
    func containsHit(screenPoint: NSPoint) -> Bool {
        containsHit(windowPoint: convertPoint(fromScreen: screenPoint))
    }

    fileprivate func clicked() { onClick?() }
    fileprivate func trackCursor(at windowPoint: NSPoint) {
        previousCursorPoint = cursorPoint
        cursorPoint = convertPoint(toScreen: windowPoint)
        syncCursorHiding()
    }

    func pointerMoved(_ inside: Bool, at windowPoint: NSPoint) {
        let wasInside = pointer != nil
        pointer = inside ? convertPoint(toScreen: windowPoint) : nil
        updateHover()
        trackCursor(at: windowPoint)
        wake()
        if inside != wasInside { onHover?(inside) }
        onPointerMove?(inside ? contentPoint(windowPoint) : nil)
    }
    func dragged(_ windowPoint: NSPoint, _ phase: DragPhase, timestamp: TimeInterval) {
        defer { syncCursorHiding() }
        switch phase {
        case .began: isPointerDragging = true
        case .changed: break
        case .ended:
            isPointerDragging = false
            cursorPoint = nil // Do not hide again on the click that opens expanded content.
            let inside = containsHit(windowPoint: windowPoint)
            let wasInside = pointer != nil
            pointer = inside ? convertPoint(toScreen: windowPoint) : nil
            if !inside { island.resetTracking() }
            updateHover()
            wake()
            if inside != wasInside { onHover?(inside) }
            if !inside && wasInside { onPointerMove?(nil) }
        }
        let cp = contentPoint(windowPoint)
        if let cp { onDrag?(cp, phase) }
        onDirectDrag?(windowPoint, cp, phase, timestamp)
    }
    fileprivate func scrolled(_ event: NSEvent) {
        let cp = contentPoint(event.locationInWindow)
        if let cp { onScroll?(cp, event.scrollingDeltaX, event.scrollingDeltaY) }
        onScrollGesture?(event.locationInWindow, cp, event.phase, event.momentumPhase, event.scrollingDeltaX,
                         event.scrollingDeltaY, event.isDirectionInvertedFromDevice, event.timestamp)
    }
    private func contentPoint(_ windowPoint: NSPoint) -> CGPoint? {
        guard let v = incoming.first?.0 else { return nil }
        var p = v.convert(windowPoint, from: nil)
        if !v.isFlipped { p.y = v.bounds.height - p.y }
        return p
    }
}

private final class IslandView: NSView {
    weak var panel: IslandPanel?
    var hitPath: CGPath?
    private var inside = false
    private var pressOrigin: NSPoint?

    func resetTracking() { inside = false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        hitPath?.contains(convert(point, from: superview)) == true ? self : nil
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    private func track(_ e: NSEvent) {
        let now = hitPath?.contains(convert(e.locationInWindow, from: nil)) == true
        if now || now != inside { inside = now; panel?.pointerMoved(now, at: e.locationInWindow) }
        else { panel?.trackCursor(at: e.locationInWindow) }
    }
    override func mouseMoved(with event: NSEvent) { track(event) }
    override func mouseEntered(with event: NSEvent) { track(event) }
    override func mouseExited(with event: NSEvent) {
        if inside { inside = false; panel?.pointerMoved(false, at: event.locationInWindow) }
    }
    override func mouseDown(with event: NSEvent) {
        pressOrigin = event.locationInWindow
        panel?.dragged(event.locationInWindow, .began, timestamp: event.timestamp)
    }
    override func mouseDragged(with event: NSEvent) { panel?.dragged(event.locationInWindow, .changed, timestamp: event.timestamp) }
    override func mouseUp(with event: NSEvent) {
        let origin = pressOrigin
        pressOrigin = nil
        let moved = origin.map { hypot(event.locationInWindow.x - $0.x, event.locationInWindow.y - $0.y) } ?? 0
        let insideHit = hitPath?.contains(convert(event.locationInWindow, from: nil)) == true
        panel?.dragged(event.locationInWindow, .ended, timestamp: event.timestamp)
        if moved < PanMetrics.startSideDeadZone, insideHit { panel?.clicked() }
    }
    override func scrollWheel(with event: NSEvent) {
        panel?.scrolled(event)
    }
}
