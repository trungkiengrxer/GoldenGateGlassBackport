// 27 style interactive glass buttons (A2): registers an interaction definition for .appKit so SwiftUI 26.6 itself
// expands the glass entry shape through PlatformGlassInteractionProxy.updateState. What 26.6 lacks is done here like 27:
// event source (local monitor), spring integrated in-app every frame, two glow layers (26.6 updateGlowLayer is empty).
import AppKit
import SwiftUI

@_silgen_name("gg_debug_log_c") func ggLogC(_ s: UnsafePointer<CChar>)
func ggLog(_ s: String) { s.withCString { ggLogC($0) } }
@_silgen_name("gg_feature_log") func ggFeatureLog(_ name: UnsafePointer<CChar>, _ on: Bool, _ reason: UnsafePointer<CChar>)
@_silgen_name("ggCheckMethod") func ggCheckMethod(_ feature: UnsafePointer<CChar>, _ cls: UnsafePointer<CChar>, _ selector: UnsafePointer<CChar>, _ encoding: UnsafePointer<CChar>, _ classMethod: Bool) -> Bool
@_silgen_name("ggCheckSPI") func ggCheckSPI(_ feature: UnsafePointer<CChar>, _ type: UnsafePointer<CChar>) -> Bool
@_silgen_name("ggCheckVWT") func ggCheckVWT(_ feature: UnsafePointer<CChar>, _ accessor: UnsafePointer<CChar>, _ size: Int, _ stride: Int) -> Bool
@_silgen_name("ggCheckProtocol") func ggCheckProtocol(_ feature: UnsafePointer<CChar>, _ symbol: UnsafePointer<CChar>, _ signatures: UInt32, _ requirements: UInt32, _ flags: UnsafePointer<UInt32>) -> Bool
@_silgen_name("ggCheckRequirement") func ggCheckRequirement(_ feature: UnsafePointer<CChar>, _ proto: UnsafePointer<CChar>, _ requirement: UnsafePointer<CChar>, _ index: UInt32) -> Bool

// GGFlexParams, ggVibrant, GGFlexGlow (the two glow layers): Glow.swift.

/// SwiftUI calls resolvedInteraction -> rep.appendInteractions -> view.init(coreInteractions:) in that order for each
/// glass entry (measured in a test app). The proxy travels from rep to view through this pending variable (main thread only).
private var pendingLink: GGFlexLink?

final class GGFlexLink {
    let proxy: PlatformGlassInteractionProxy
    let cornerRadius: CGFloat
    init(_ c: PlatformGlassInteractionContext) {
        proxy = c.proxy
        // Simplification: control glass has 4 equal corners; take one. Unequal corners would need a CAShapeLayer mask.
        cornerRadius = c.cornerRadii.topLeading
    }
}

struct GGFlexRep: CoreInteractionRepresentable {
    typealias InteractionView = GGFlexView
    let link: GGFlexLink
    static func appendFeature(to buffer: inout CoreInteractionRepresentableFeatureBufferProxy) {}
    func appendInteractions(to proxy: inout CoreInteractionRepresentableInteractionsProxy) { pendingLink = link }
    func updateInteraction(_ interaction: AnyObject, tag: Int) {}
}

final class GGFlexDefinition: PlatformGlassInteractionDefinition {
    override class var system: PlatformSystemDefinition { .appKit }
    override class var interactionType: (any CoreInteractionRepresentable.Type)? { GGFlexRep.self }
    override class func resolvedInteraction(context: PlatformGlassInteractionContext) -> (any CoreInteractionRepresentable)? {
        pendingLink = nil
        // 26.6 calls this for every glass entry; like 27, only glass with `.interactive()` (option supportsFlexInteraction).
        let d = context.glass.debugDescription
        if ggTrace { print("TRACE resolve \(d) corner \(context.cornerRadii.topLeading)") }
        guard d.contains("supportsFlexInteraction") else { return nil }
        return GGFlexRep(link: GGFlexLink(context))
    }
}

final class GGFlexView: NSView, CoreInteractionView {
    typealias Content = GGFlexRep
    var coreInteractions: CoreInteractionRepresentableInteractionsProxy
    let link: GGFlexLink?
    private let glow = GGFlexGlow()
    private var scale = GGSpring(value: 1, velocity: 0)
    private var point = CGPoint.zero
    private(set) var pressed = false
    private var displayLink: CADisplayLink?
    private var timeline = GGPressTimeline()
    private var spec = GGFlexParams.automatic(size: .zero)

    required init(coreInteractions: CoreInteractionRepresentableInteractionsProxy) {
        self.coreInteractions = coreInteractions
        link = pendingLink
        pendingLink = nil
        super.init(frame: .zero)
        guard link != nil else { return }
        wantsLayer = true
        layer?.addSublayer(glow.clip)
        GGFlexDriver.shared.register(self)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// SwiftUI places the glass entry content layers under this view's layer with y pointing down like every SwiftUI
    /// view. Without flipping, AppKit sets geometryFlipped on the layer (parent flipped, child not) and the content flips vertically.
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func coreAddInteraction(_ interaction: AnyObject) {}
    func coreRemoveInteraction(_ interaction: AnyObject) {}
    func coreSetParentGestureContainerProxy(_ proxy: CoreInteractionViewParentGestureContainerProxy) {}

    var currentScale: Double { scale.value }
    var currentGlow: Double { glow.bigOpacity }

    override func layout() {
        super.layout()
        glow.layout(bounds, cornerRadius: link?.cornerRadius ?? 0)
    }

    func press(at p: NSPoint) {
        pressed = true
        timeline.set(true, at: CACurrentMediaTime())
        point = p
        spec = GGFlexParams.automatic(size: bounds.size)
        glow.begin(at: p, dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, spec: spec)
        startTicking()
    }

    func drag(to p: NSPoint) { point = p }

    func release() { pressed = false; timeline.set(false, at: CACurrentMediaTime()); startTicking() }

    private func startTicking() {
        guard displayLink == nil, window != nil else { if window == nil { pressed = false }; return }
        let dl = displayLink(target: self, selector: #selector(tick(_:)))
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    @objc private func tick(_ dl: CADisplayLink) {
        guard let link else { return }
        if pressed && !GGFlexDriver.synthetic && NSEvent.pressedMouseButtons & 1 == 0 {   // lost mouseUp
            pressed = false; timeline.set(false, at: CACurrentMediaTime())
        }
        let ws = NSWorkspace.shared
        let sSpec = spec
        // Integrates by the real press/release times (GGPressTimeline): clicks shorter than a frame still get the effect.
        // Simplification: 27 turns the glow off per accessibilityReduceHighlightingEffects (absent on 26.6); Reduce Transparency stands in.
        var glowOff = false
        timeline.advance(to: CACurrentMediaTime()) { on, dt in
            let target = on && !ws.accessibilityDisplayShouldReduceMotion ? GGFlexParams.targetScale(size: bounds.size, lift: sSpec.lift) : 1
            let (r, z) = on ? (sSpec.pressResponse, sSpec.pressDamping) : (sSpec.releaseResponse, sSpec.releaseDamping)
            scale.step(to: target, response: r, damping: z, dt: dt)
            glowOff = glow.step(on: on && !ws.accessibilityDisplayShouldReduceTransparency, at: point, dt: dt)
        }
        let settled = !pressed && scale.settled(target: 1) && glowOff
        if settled { scale = GGSpring(value: 1, velocity: 0); timeline.reset() }
        let s = scale.value
        link.proxy.updateState(PlatformGlassInteractionState(scale: CGSize(width: s, height: s), translation: .zero).active(!settled))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        layer?.sublayerTransform = settled ? CATransform3DIdentity
            : CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), s, s, 1), -c.x, -c.y, 0)
        CATransaction.commit()
        if settled { dl.invalidate(); displayLink = nil }
    }

    /// Leaving the window mid-bounce: return to rest at once (glass, transform, glow) so nothing is stuck when reattached.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        displayLink?.invalidate(); displayLink = nil; pressed = false
        if scale.value != 1 { link?.proxy.updateState(PlatformGlassInteractionState(scale: CGSize(width: 1, height: 1), translation: .zero).active(false)) }
        scale = GGSpring(value: 1, velocity: 0)
        timeline.reset()
        glow.reset()
        layer?.sublayerTransform = CATransform3DIdentity
    }
}

/// One driver for the whole app: receives the mouse through a local monitor (events are not blocked, buttons work as before).
final class GGFlexDriver {
    static let shared = GGFlexDriver()
    /// Tests send fake events through sendEvent: the real mouse button is not pressed, so skip the "lost mouseUp" check.
    static let synthetic = ProcessInfo.processInfo.environment["GG_SYNTH_EVENTS"] != nil
    private let views = NSHashTable<GGFlexView>.weakObjects()
    private var monitor: Any?
    private weak var active: GGFlexView?

    func register(_ v: GGFlexView) {
        views.add(v)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] e in
            self?.handle(e); return e
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
            if let a = self?.active, a.window === n.object as? NSWindow { a.release(); self?.active = nil }
        }
    }

    private func handle(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown:
            active?.release(); active = nil
            guard let w = e.window else { return }
            for v in views.allObjects where v.window === w && !v.isHiddenOrHasHiddenAncestor {
                let p = v.convert(e.locationInWindow, from: nil)
                if v.bounds.contains(p) { active = v; v.press(at: p); return }
            }
        case .leftMouseDragged:
            if let a = active { a.drag(to: a.convert(e.locationInWindow, from: nil)) }
        default:
            active?.release(); active = nil
        }
    }

    var debugJSON: String {
        let all = views.allObjects
        let v = active ?? all.first
        return "{\"entries\": \(all.count), \"scale\": \(v?.currentScale ?? 1), \"bigGlow\": \(v?.currentGlow ?? 0)}"
    }
}

private var debugBuffer = [CChar]()
@_cdecl("gg_flex_debug") public func ggFlexDebug() -> UnsafePointer<CChar> {
    debugBuffer = Array(GGFlexDriver.shared.debugJSON.utf8CString)
    return debugBuffer.withUnsafeBufferPointer { $0.baseAddress! }
}

let ggTrace = ProcessInfo.processInfo.environment["GG_TRACE"] != nil

/// Replaces the `_Glass.regular` that DesignLibrary calls: 27 builds MacGlassButton glass with
/// `_Glass.interactive(state != .disabled)`, 26.6 does not. Called from DesignLibrary's GOT slot, so the `_Glass.regular`
/// inside goes through this dylib's GOT, no recursion. ABI: static getter of a resilient struct = swiftcc function with no
/// arguments, indirect return.
/// Simplification: the disabled state is unknown here, so disabled buttons bounce too (27 does not); fixing it needs a patch of
/// the MacGlassButton body.
@_silgen_name("gg_glass_regular") public func ggGlassRegular() -> _Glass { _Glass.regular.interactive(true) }

@_silgen_name("gg_patch_got") func ggPatchGOT(_ image: UnsafePointer<CChar>, _ target: UnsafeMutableRawPointer?, _ repl: UnsafeMutableRawPointer?) -> Int32
@_silgen_name("gg_setting_c") func ggSettingC(_ key: UnsafePointer<CChar>) -> Bool

private var flexInstalled = false
private func flexChecks() -> Bool {
    // app.tsv A05-A07/A12/A22-A23, rows 109/111/173/364: exported names, layouts and requirement order.
    for type in ["PlatformGlassInteraction", "PlatformSystemDefinition", "CoreInteraction", "_GlassVMa", "_GlassV16debugDescription"] {
        if !type.withCString({ ggCheckSPI("flex", $0) }) { return false }
    }
    let layouts: [(String, Int, Int)] = [
        ("$s7SwiftUI29PlatformGlassInteractionStateVMa", 33, 40),
        ("$s7SwiftUI24PlatformSystemDefinitionVMa", 1, 1),
        ("$s7SwiftUI29PlatformGlassInteractionProxyVMa", 24, 24),
        ("$s7SwiftUI31PlatformGlassInteractionContextVMa", 200, 200),
        ("$s7SwiftUI45CoreInteractionRepresentableInteractionsProxyVMa", 8, 8),
        ("$s7SwiftUI46CoreInteractionRepresentableFeatureBufferProxyVMa", 16, 16),
        ("$s7SwiftUI46CoreInteractionViewParentGestureContainerProxyVMa", 32, 32),
        ("$s7SwiftUI6_GlassVMa", 41, 48)]
    for (name, size, stride) in layouts {
        if !name.withCString({ ggCheckVWT("flex", $0, size, stride) }) { return false }
    }
    let view: [UInt32] = [8, 7, 2, 0x13, 0x14, 0x16, 0x11, 0x11, 0x11]
    let rep: [UInt32] = [8, 7, 1, 0x11, 0x11]
    guard ggCheckProtocol("flex", "$s7SwiftUI19CoreInteractionViewMp", 2, 9, view),
          ggCheckProtocol("flex", "$s7SwiftUI28CoreInteractionRepresentableMp", 2, 5, rep),
          ggCheckRequirement("flex", "$s7SwiftUI19CoreInteractionViewMp", "$s7Content7SwiftUI19CoreInteractionViewPTl", 1),
          ggCheckRequirement("flex", "$s7SwiftUI28CoreInteractionRepresentableMp", "$s15InteractionView7SwiftUI04CoreA13RepresentablePTl", 1),
          let descriptor = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "$s7SwiftUI34PlatformGlassInteractionDefinitionCMn"),
          descriptor.load(as: UInt32.self) & 0x80000000 != 0,
          descriptor.load(fromByteOffset: 44, as: UInt32.self) == 10,
          descriptor.load(fromByteOffset: 48, as: UInt32.self) == 4 else {
        ggFeatureLog("flex", false, "interaction protocol/vtable mismatch"); return false
    }
    // app.tsv A06/A07 full records: named anchors identify same-flag requirements, not just their kinds.
    let viewRequirements = [
        "$s7SwiftUI19CoreInteractionViewP7ContentAC_AA0cD13RepresentableTn", "$s7Content7SwiftUI19CoreInteractionViewPTl",
        "$s7SwiftUI19CoreInteractionViewP16coreInteractionsxAA0cd13RepresentableG5ProxyV_tcfCTq",
        "$s7SwiftUI19CoreInteractionViewP16coreInteractionsAA0cd13RepresentableG5ProxyVvgTq",
        "$s7SwiftUI19CoreInteractionViewP16coreInteractionsAA0cd13RepresentableG5ProxyVvsTq",
        "$s7SwiftUI19CoreInteractionViewP16coreInteractionsAA0cd13RepresentableG5ProxyVvMTq",
        "$s7SwiftUI19CoreInteractionViewP07coreAddD0yyyXlFTq", "$s7SwiftUI19CoreInteractionViewP010coreRemoveD0yyyXlFTq",
        "$s7SwiftUI19CoreInteractionViewP34coreSetParentGestureContainerProxyyyAA0cdehijK0VFTq"]
    let representableRequirements = [
        "$s7SwiftUI28CoreInteractionRepresentableP0D4ViewAC_AA0cdF0Tn", "$s15InteractionView7SwiftUI04CoreA13RepresentablePTl",
        "$s7SwiftUI28CoreInteractionRepresentableP13appendFeature2toyAA0cdeG11BufferProxyVz_tFZTq",
        "$s7SwiftUI28CoreInteractionRepresentableP18appendInteractions2toyAA0cdeG5ProxyVz_tFTq",
        "$s7SwiftUI28CoreInteractionRepresentableP06updateD0_3tagyyXl_SitFTq"]
    for (i, name) in viewRequirements.enumerated() {
        if !name.withCString({ ggCheckRequirement("flex", "$s7SwiftUI19CoreInteractionViewMp", $0, UInt32(i)) }) { return false }
    }
    for (i, name) in representableRequirements.enumerated() {
        if !name.withCString({ ggCheckRequirement("flex", "$s7SwiftUI28CoreInteractionRepresentableMp", $0, UInt32(i)) }) { return false }
    }
    return true
}
@_cdecl("gg_flex_install") public func ggFlexInstall() {
    guard !flexInstalled else { return }
    flexInstalled = true
    guard flexChecks() else { ggFeatureLog("flexGlassButton", false, "flex checks failed"); return }
    PlatformGlassInteractionDefinition.setDefinition(GGFlexDefinition.self, system: .appKit)
    let cur = PlatformGlassInteractionDefinition.appKit
    ggLog("flex: definition .appKit = \(cur.map { String(describing: $0) } ?? "nil")")
    ggFeatureLog("flex", true, "checks passed")
    guard ggSettingC("GGApp.flexGlassButton") else { ggFeatureLog("flexGlassButton", false, "disabled in settings"); return }
    guard ggCheckSPI("flexGlassButton", "_GlassV7regular"), ggCheckSPI("flexGlassButton", "_GlassV11interactive") else { return }
    let target = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "$s7SwiftUI6_GlassV7regularACvgZ")
    let repl = dlsym(UnsafeMutableRawPointer(bitPattern: -3), "gg_glass_regular")
    let n = ggPatchGOT("/DesignLibrary", target, repl)
    ggLog("flex: patched \(n) DesignLibrary GOT slots for _Glass.regular")
    ggFeatureLog("flexGlassButton", target != nil && repl != nil && n >= 0, "missing symbol or shared GOT slot")
    if ggTrace { print("TRACE patched GOT \(n)") }
}
