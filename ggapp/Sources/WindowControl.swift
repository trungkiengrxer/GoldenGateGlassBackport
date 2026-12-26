// 27 style traffic lights (B4): port of the 27 DesignLibrary.MacWindowControlElement + WindowControlMaterialProvider,
// built with the SwiftUICore 26.6 MaterialProvider SPI.
// WindowControlHook.m puts this view on _NSThemeWidget and calls gg_wc_update when AppKit updates the bezel.
import AppKit
import SwiftUI
import simd

typealias GGColorRGBA = (Double, Double, Double, Double)
private let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
private func srgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color.Resolved {
    Color.Resolved(colorSpace: .sRGB, red: Float(r), green: Float(g), blue: Float(b), opacity: Float(a))
}
private func srgb(_ c: GGColorRGBA) -> Color.Resolved { srgb(c.0, c.1, c.2, c.3) }
private func white(_ w: Double, _ a: Double = 1) -> Color.Resolved { srgb(w, w, w, a) }
private func cgColor(_ c: GGColorRGBA) -> CGColor {
    CGColor(colorSpace: srgbSpace, components: [CGFloat(c.0), CGFloat(c.1), CGFloat(c.2), CGFloat(c.3)])!
}

/// Perceptual 50% mix in Oklab (matches 27.3 `fill.mix(with: isDark ? .white : .black, by: 0.5, in: .perceptual)` at 0x196142450).
private func mixPerceptual50RGBA(_ rgb: (Double, Double, Double), withWhite: Bool) -> GGColorRGBA {
    func toLin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    func toSrgb(_ v: Double) -> Double {
        let u = min(max(v, 0), 1)
        return u <= 0.0031308 ? 12.92 * u : 1.055 * pow(u, 1 / 2.4) - 0.055
    }
    let r = toLin(rgb.0), g = toLin(rgb.1), b = toLin(rgb.2)
    let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    let L = (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s + (withWhite ? 1 : 0)) * 0.5
    let A = (1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s) * 0.5
    let B = (0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s) * 0.5
    let l2 = pow(L + 0.3963377774 * A + 0.2158037573 * B, 3)
    let m2 = pow(L - 0.1055613458 * A - 0.0638541728 * B, 3)
    let s2 = pow(L - 0.0894841775 * A - 1.2914855480 * B, 3)
    return (toSrgb(4.0767416621 * l2 - 3.3077115913 * m2 + 0.2309699292 * s2),
            toSrgb(-1.2684380046 * l2 + 2.6097574011 * m2 - 0.3413193965 * s2),
            toSrgb(-0.0041960863 * l2 - 0.7034186147 * m2 + 1.7076147010 * s2), 1)
}

enum GGWCVariant: Int { case close, minimize, zoom }

/// Exact sRGB colors from macOS 27.3 DesignLibrary.WindowControlColors (0x196143864..0x196145134).
struct GGWCColors: Hashable {
    var variant: GGWCVariant, isDark: Bool, isDimmed: Bool, isGraphite: Bool, increasedContrast: Bool = false

    var fillRGB: (Double, Double, Double) {   // 0x196143864
        if isDimmed { let w = isDark ? 0.1372549 : 0.8627451; return (w, w, w) }
        if isGraphite { return (0.255, 0.282, 0.31) }
        switch variant {
        case .close: return (1.0, 0.063, 0.0)
        case .minimize: return (1.0, 0.553, 0.0)
        case .zoom: return (0.235, 0.71, 0.0)
        }
    }
    var fillRGBA: GGColorRGBA { let c = fillRGB; return (c.0, c.1, c.2, 1) }
    var fill: Color.Resolved { srgb(fillRGBA) }
    var gradientRGBA: (GGColorRGBA, GGColorRGBA) {   // 0x196143bfc, 0x196143e9c, IC 0x196144758
        if isDimmed { return isDark ? ((0.9804, 0.9804, 0.9804, 0.2), (0.9373, 0.9373, 0.9373, 0.16)) : ((0.894, 0.894, 0.937, 0.3), (0.878, 0.878, 0.922, 0.3)) }
        if increasedContrast {
            if isGraphite {
                return isDark ? ((0.871, 0.875, 0.88, 0.58), (0.871, 0.875, 0.88, 0.52))
                    : ((0.673, 0.6762, 0.68, 1), (0.693, 0.6961, 0.7, 1))
            }
            switch (variant, isDark) {
            case (.close, true): return ((0.78, 0.3307, 0.3026, 1), (0.82, 0.3603, 0.3362, 1))
            case (.close, false): return ((0.7, 0.2349, 0.203, 1), (0.77, 0.2872, 0.2541, 0.8))
            case (.minimize, true): return ((0.77, 0.5328, 0, 1), (0.77, 0.6267, 0.154, 1))
            case (.minimize, false): return ((0.72, 0.468, 0, 0.92), (0.82, 0.6287, 0, 0.92))
            case (.zoom, true): return ((0.2328, 0.54, 0.1559, 1), (0.2386, 0.57, 0.1781, 1))
            case (.zoom, false): return ((0.2652, 0.61, 0.0914, 1), (0.3613, 0.63, 0.2269, 0.73))
            }
        }
        if isGraphite { return isDark ? ((0.871, 0.875, 0.88, 0.58), (0.871, 0.875, 0.88, 0.52)) : ((0.871, 0.875, 0.88, 1), (0.891, 0.895, 0.9, 1)) }
        switch (variant, isDark) {
        case (.close, true): return ((0.9804, 0.4157, 0.3804, 1), (0.9373, 0.4118, 0.3843, 1))
        case (.close, false): return ((1.0, 0.4275, 0.3882, 1), (0.9608, 0.4471, 0.4118, 0.8))
        case (.minimize, true): return ((0.9804, 0.7098, 0.102, 1), (0.9961, 0.8118, 0.2039, 1))
        case (.minimize, false): return ((0.9843, 0.702, 0.08627, 0.92), (1.0, 0.8196, 0.2039, 0.92))
        case (.zoom, true): return ((0.3381, 0.7843, 0.2265, 1), (0.3218, 0.7686, 0.2401, 1))
        case (.zoom, false): return ((0.3529, 0.8118, 0.1216, 1), (0.4745, 0.8275, 0.298, 0.73))
        }
    }
    var gradient: (Color.Resolved, Color.Resolved) { let g = gradientRGBA; return (srgb(g.0), srgb(g.1)) }
    var rimRGBA: GGColorRGBA {   // 0x196144f08: dark rim of highlight A (light appearance)
        if isDimmed { return (0, 0, 0, 1) }
        if isGraphite { return (0.357, 0.361, 0.38, 1) }
        switch variant {
        case .close: return (0.7961, 0, 0, 1)
        case .minimize: return (0.7529, 0.3686, 0, 1)
        case .zoom: return (0.1647, 0.498, 0, 1)
        }
    }
    var rim: Color.Resolved { srgb(rimRGBA) }
    var borderRGBA: GGColorRGBA { mixPerceptual50RGBA(fillRGB, withWhite: isDark) }   // 0x19614222c (showBorders)
    var border: Color.Resolved { srgb(borderRGBA) }
    var shadowOpacity: Float {   // G3 (0x196294568..0x1962949f8)
        if isGraphite { return isDark ? 0.3 : 0.24 }
        if !isDark { return isDimmed ? 0.5 : 0.3 }
        if isDimmed { return 0.1 }
        return variant == .close ? 0.4 : 0.54
    }
    /// 27.3 glyph RGBA (0x196142c68): white directly when increasedContrast; otherwise dark color (caller applies *0.7 + plusDarker).
    var glyphRGBA: GGColorRGBA {
        if increasedContrast { return (1, 1, 1, 1) }
        if isDimmed { return (0, 0, 0, 0.4) }
        if isGraphite { return (0.38, 0.42, 0.459, 1) }
        switch variant {
        case .close: return (isDark ? 0.55 : 0.639, 0, 0, 1)
        case .minimize: return isDark ? (0.65, 0.228, 0, 1) : (0.756, 0.27, 0, 1)
        case .zoom: return isDark ? (0.18, 0.45, 0, 1) : (0.213, 0.533, 0, 1)
        }
    }
    /// 27.3 glyph color (0x196142c68): white directly when increasedContrast; otherwise dark color with .opacity(0.7) + plusDarker.
    var glyph: Color {
        if increasedContrast { return .white }
        if isDimmed { return Color.black.opacity(0.4) }
        let g = glyphRGBA
        return Color(.sRGB, red: g.0, green: g.1, blue: g.2)
    }
}

struct GGWCGradientFill: _Material_CustomFillProvider {
    var c0: Color.Resolved, c1: Color.Resolved
    func makeCALayer() -> CALayer? { let g = CAGradientLayer(); updateCALayer(g); return g }
    func updateCALayer(_ layer: CALayer) {
        guard let g = layer as? CAGradientLayer else { return }
        g.colors = [c0.cgColor, c1.cgColor]
        g.startPoint = CGPoint(x: 0.5, y: 0)
        g.endPoint = CGPoint(x: 0.5, y: 0.75)
    }
    func draw(in context: inout GraphicsContext, bounds: CGRect) {
        context.fill(Path(bounds), with: .linearGradient(Gradient(colors: [Color(c0), Color(c1)]),
            startPoint: CGPoint(x: bounds.midX, y: bounds.minY), endPoint: CGPoint(x: bounds.midX, y: bounds.minY + 0.75 * bounds.height)))
    }
}

/// Layer stack of 27 WindowControlMaterialProvider.resolveLayers (0x195f78670):
/// [sdf(G1).opacity(k), sdf(group[G2 gradient, highlight, G3 plusDarker].mask(circle))]. There is no solid fill layer:
/// the fill is only the color of G1/G3, so the gradient (alpha < 1 in the light appearance) lets the titlebar show through.
struct GGWindowControlMaterialProvider: MaterialProvider {
    var colors: GGWCColors

    func resolveLayers(in context: Material.Context) -> [Material.Layer] {
        typealias S = Material.Layer.SDFLayer
        typealias G = Material.Layer.SDFLayer.GroupLayer
        let c = colors, fill = c.fill, w = white(1)
        func ring(_ col: Color.Resolved, _ r: CGFloat, _ dy: CGFloat) -> S {
            S.group(type: .compositing, layers: [
                G(S.shadow(inset: 0, color: col, radius: r, offset: CGSize(width: 0, height: dy), knockout: false, inverted: false), blend: .mode(.normal), opacity: 1),
                G(S.shadow(inset: 1, color: col, radius: r, offset: CGSize(width: 0, height: dy), knockout: false, inverted: false), blend: .mode(.destinationOut), opacity: 1),
            ], filters: [.gaussianBlur(radius: r, isOpaque: false, isDithered: false)])
        }
        // G1: fill colored rim offset down 1 pt (colored shadow at the bottom), outer layer without mask; light appearance only.
        let g1 = ring(fill, 1, 1)
        let g1Opacity = c.isGraphite ? 0.1 : (c.isDark || c.isDimmed ? 0 : 0.2)
        let (gs, ge) = c.gradient
        let g2 = G(S.customFill(GGWCGradientFill(c0: gs, c1: ge)), blend: .mode(.normal), opacity: 1)
        let g3 = G(ring(c.isDimmed ? (c.isDark ? white(0) : white(0.70196078)) : fill, 2, 4), blend: .mode(.plusDarker), opacity: c.shadowOpacity)
        // Highlight (0x195f7a558 light / 0x195f7acf8 dark): key/fill highlight drawn with backdropAwareColorMatrix (recolors
        // the body underneath: light darkens into colored side rims, dark brightens into top/bottom streaks), clipped to a
        // 0.7 pt rim, the whole group blended hardLight (light) or normal (dark) over the gradient.
        // Two places where 26.6 draws differently from 27 (measured):
        // - CASDFKeyFillHighlightEffect draws nothing (even when calling QuartzCore directly). The sdf_key_fill_highlight
        //   shader = sum of two sdf_glass_highlight with the same formula, and the key/fill angle ranges do not overlap, so two
        //   glassHighlight_v2 (CASDFGlassHighlightEffect, curvature 0 = solid band like KeyFill) are used. GlassHighlight
        //   spread is a half angle (threshold cos(spread)), 27 KeyFill spread is the full angle: pass spread/2 (compared with
        //   27 screenshots: rim only on the sides/top and bottom).
        // - SDFLayer.color(_:inset:) ignores inset (effectOffset 0), so the 27 destinationOut "inset 0.7" clip layer erases
        //   the whole rim. The 27 band = [27 inset (-1/-0.5, negative is outward, the part outside the disc is masked off),
        //   height 2] intersected with the rim [0, 0.7]: build the band [27 inset, inner edge] directly. The inner edge uses
        //   0.9 instead of 0.7: 26.6 SDF edge AA is off by half a pixel, and 0.9 gives the 2x pixel profile closest to real 27
        //   screenshots (measured).
        func keyFill(inset: CGFloat, color: Color.Resolved, key: Double, fill: Double, spread: Double, amount: CGFloat) -> S {
            func one(_ a: Double) -> G {
                G(S.glassHighlight_v2(inset: inset, color: Color.ResolvedHDR(color), height: 0.9 - inset, angle: .radians(a), appliesDisplayAngle: false,
                                      curvature: 0, spread: .radians(spread / 2), amount: amount), blend: .mode(.normal), opacity: 1)
            }
            return S.group(type: .compositing, layers: [one(key), one(fill)], filters: [])
        }
        var m = _ColorMatrix()
        let h: S, outer: G.Blend
        if c.isDark {   // highlight B + M_B; 27 uses alpha 0.56 for screenSharing, 1 for normal lights
            h = keyFill(inset: -0.5, color: w, key: 0, fill: .pi, spread: 1.3962634, amount: 0.15)
            (m.m11, m.m12, m.m13, m.m15) = (0.947, -0.179, -0.018, 0.5)
            (m.m21, m.m22, m.m23, m.m25) = (-0.053, 0.821, -0.018, 0.5)
            (m.m31, m.m32, m.m33, m.m35) = (-0.053, -0.179, 0.982, 0.5)
            outer = .mode(.normal)
        } else {        // highlight A + M_A; dimmed: black α 0.5, amount 0.2; normal: rim color, amount 0.1567
            h = keyFill(inset: -1, color: c.isDimmed ? white(0, 0.5) : c.rim, key: .pi / 2, fill: 3 * .pi / 2, spread: 2.0943951,
                        amount: c.isDimmed ? 0.2 : 0.1567)
            (m.m11, m.m12, m.m13) = (0.841, -0.536, -0.054)
            (m.m21, m.m22, m.m23) = (-0.159, 0.464, -0.054)
            (m.m31, m.m32, m.m33) = (-0.16, -0.536, 0.946)
            outer = .mode(.hardLight)
        }
        let highlight = G(S.group(type: .compositing, layers: [
            G(h, blend: .backdropAwareColorMatrix(m), opacity: 1),
        ], filters: []), blend: outer, opacity: 1)
        let body = S.group(type: .compositing, layers: [g2, highlight, g3], filters: [])
        return [Material.Layer.sdf(g1).opacity(g1Opacity), .sdf(body.mask(S.color(w, inset: 0)))]
    }
}

final class GGWCModel: ObservableObject {
    @Published var variant = GGWCVariant.close
    @Published var glyph = "WindowControls/Close"
    @Published var state = 0          // NSControlInteractionState measured on 26.6: 0 normal, 1 disabled, 2 pressed, 4 rollover
    @Published var active = true
    @Published var obscured = false
    @Published var size: CGFloat = 14
    /// Drag gesture in progress (nil when not held): t = mouse translation, b = the part of the translation still inside
    /// the light frame (27 FlexValue.ResolvedLocalGesture, 0x190c20ae4), in SwiftUI axes (y down).
    var drag: GGWCDrag?
    @Published var flex = GGWCFlex()
    var pressed: Bool { state != 1 && (state == 2 || drag != nil) }
}

struct GGWCDrag: Equatable { var t = CGSize.zero, b = CGSize.zero }

/// 27 windowControl FlexInteraction transform (FlexValue.applyInteraction 0x190c225d0, Settings.windowControl):
/// lift s = (m + 2)/m; per axis k = (|t| - |b|)/D + |b|/(4D), D = 3825.649, that axis +k, the other -k, drift sign(t)·k·side.
struct GGWCFlex: Equatable {
    var sx: CGFloat = 1, sy: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0
    init() {}
    init(size w: CGFloat, drag: GGWCDrag) {
        let D: CGFloat = 3825.649
        func k(_ t: CGFloat, _ b: CGFloat) -> CGFloat { (abs(t) - abs(b)) / D + abs(b) / (4 * D) }
        let kx = k(drag.t.width, drag.b.width), ky = k(drag.t.height, drag.b.height), s = (w + 2) / w
        sx = s + kx - ky; sy = s + ky - kx
        dx = (drag.t.width < 0 ? -kx : kx) * w; dy = (drag.t.height < 0 ? -ky : ky) * w
    }
}

/// Scale X/Y and drift X/Y share a clock. Consume the old target before switching targets,
/// including a press that began and ended between display callbacks.
struct GGWCMotion {
    private var position: SIMD4<Double>
    private var velocity = SIMD4<Double>.zero
    private var acceleration = SIMD4<Double>.zero
    private var target: SIMD4<Double>
    private var last: CFTimeInterval = 0

    var value: GGWCFlex {
        var f = GGWCFlex()
        (f.sx, f.sy, f.dx, f.dy) = (position.x, position.y, position.z, position.w)
        return f
    }
    init(_ initial: GGWCFlex = GGWCFlex()) {
        position = SIMD4(initial.sx, initial.sy, initial.dx, initial.dy)
        target = position
    }
    var settled: Bool { position == target && velocity == .zero && acceleration == .zero }

    mutating func set(_ f: GGWCFlex, at now: CFTimeInterval) {
        let next = SIMD4<Double>(f.sx, f.sy, f.dx, f.dy)
        guard next != target else { return }
        advance(to: now)
        target = next
    }

    mutating func advance(to now: CFTimeInterval) {
        defer { last = now }
        guard !settled else { return }
        let w = 2 * Double.pi / 0.355
        var dt = min(now - last, 1)
        while dt > 0 {
            let h = min(dt, 1.0 / 300)
            velocity += acceleration * (h / 2)
            position += velocity * h
            acceleration = (target - position) * (w * w) - velocity * (0.8 * w)
            velocity += acceleration * (h / 2)
            dt -= h
        }
        if simd_abs(position - target).max() < 0.0005 && simd_abs(velocity).max() < 0.01 && simd_abs(acceleration).max() < 0.06 {
            position = target
            velocity = .zero
            acceleration = .zero
        }
    }
}

private let designLibrary = Bundle(path: "/System/Library/PrivateFrameworks/DesignLibrary.framework")
private var glyphCache: [String: NSImage] = [:]
private func glyphImage(_ name: String) -> NSImage? {
    if let i = glyphCache[name] { return i }
    let i = designLibrary?.image(forResource: name)
    glyphCache[name] = i
    return i
}

/// Tracks dynamic Graphite accent and Increase Contrast changes without adding SwiftUI Environment ABI imports.
final class GGWCSystemPrefs: ObservableObject {
    static let shared = GGWCSystemPrefs()
    @Published var isGraphite = GGWCSystemPrefs.readGraphite()
    @Published var increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    private let listeners = NSHashTable<GGWCCatalystHost>.weakObjects()

    func register(_ view: GGWCCatalystHost) { listeners.add(view) }
    private func notifyListeners() { for v in listeners.allObjects { v.refreshAppearance() } }

    private init() {
        NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            let g = Self.readGraphite()
            if self?.isGraphite != g { self?.isGraphite = g; self?.notifyListeners() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            let ic = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            if self?.increasedContrast != ic { self?.increasedContrast = ic; self?.notifyListeners() }
        }
    }
    private static func readGraphite() -> Bool {
        (UserDefaults.standard.object(forKey: "AppleAccentColor") as? Int) == -1
    }
}

struct GGWindowControl: View {
    @ObservedObject var model: GGWCModel
    @ObservedObject private var prefs = GGWCSystemPrefs.shared
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var pressed: Bool { model.pressed }
    // Measured 26.6 states: 0 normal, 1 disabled, 2 pressed, 4 mouse inside the light group (rollover). Glyphs show on press/rollover.
    var revealGlyph: Bool { model.state == 2 || model.state == 4 }
    // 27.3 isDimmed (0x196140cac): disabled, or normal state with an inactive window; press/rollover shows color.
    var dimmed: Bool { model.state == 1 || (model.state == 0 && !model.active) }
    // 27.3 updateFlexEffect (0x190b3535c): identity when Reduce Motion is enabled or controlSize >= large.
    var flex: GGWCFlex { reduceMotion || model.state == 1 || model.size >= 26 ? GGWCFlex() : model.flex }

    var body: some View {
        let colors = GGWCColors(variant: model.variant, isDark: scheme == .dark, isDimmed: dimmed,
                                isGraphite: prefs.isGraphite, increasedContrast: prefs.increasedContrast)
        let mat = Material(provider: GGWindowControlMaterialProvider(colors: colors))
        ZStack {
            Color.clear.materialEffect(mat, in: _ShapeSet(elements: [_ShapeSet.Element(Capsule(), tags: _ShapeSet.Tags(rawValue: .max))], smoothness: 0))
            if let img = glyphImage(model.glyph) {
                if colors.increasedContrast {
                    Image(nsImage: img).renderingMode(.template).foregroundStyle(Color.white)
                        .opacity(revealGlyph ? 1 : 0)
                        .animation(.spring(response: 0.1, dampingFraction: 1), value: revealGlyph)
                } else {
                    Image(nsImage: img).renderingMode(.template).foregroundStyle(colors.glyph.opacity(0.7).blendMode(.plusDarker))
                        .opacity(revealGlyph ? 1 : 0)
                        .animation(.spring(response: 0.1, dampingFraction: 1), value: revealGlyph)
                }
            }
            if colors.increasedContrast {
                Circle().stroke(Color(colors.border), style: StrokeStyle(lineWidth: 0.75))
            }
        }
        .frame(width: model.size, height: model.size)
        .scaleEffect(x: flex.sx, y: flex.sy)
        .offset(x: flex.dx, y: flex.dy)
        .opacity(model.obscured ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

protocol GGWCHostView: NSView {
    func applyUpdate(variant: GGWCVariant, glyph: String, obscured: Bool, state: Int, active: Bool, size: CGFloat)
    func applyDrag(at p: NSPoint, phase: Int)
}

final class GGWCHost: NSHostingView<GGWindowControl>, GGWCHostView {
    let model: GGWCModel
    private var motion = GGWCMotion()
    private var link: CADisplayLink?
    var start: NSPoint?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { start = nil; model.drag = nil }
        syncFlex()
    }

    private func syncFlex() {
        if window == nil || model.state == 1 || model.size >= 26 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion = GGWCMotion()
        } else {
            let target = model.pressed ? GGWCFlex(size: model.size, drag: model.drag ?? GGWCDrag()) : GGWCFlex()
            motion.set(target, at: CACurrentMediaTime())
        }
        if !motion.settled && link == nil {
            let dl = displayLink(target: self, selector: #selector(tickFlex))
            dl.add(to: .main, forMode: .common)
            link = dl
        }
        publishFlex()
    }

    @objc private func tickFlex() {
        motion.advance(to: CACurrentMediaTime())
        publishFlex()
    }

    private func publishFlex() {
        if motion.settled { link?.invalidate(); link = nil }
        if model.flex != motion.value { model.flex = motion.value }
    }

    init(model: GGWCModel) { self.model = model; super.init(rootView: GGWindowControl(model: model)) }
    required init(rootView: GGWindowControl) { model = rootView.model; super.init(rootView: rootView) }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    func applyUpdate(variant: GGWCVariant, glyph: String, obscured: Bool, state: Int, active: Bool, size: CGFloat) {
        if model.variant != variant { model.variant = variant }
        if model.glyph != glyph { model.glyph = glyph }
        if model.active != active { model.active = active }
        if model.obscured != obscured { model.obscured = obscured }
        if model.state != state || (size > 0 && model.size != size) {
            if model.state != state { model.state = state }
            if size > 0 && model.size != size { model.size = size }
            syncFlex()
        }
    }

    func applyDrag(at p: NSPoint, phase: Int) {
        if ggTrace { print("TRACE wc drag \(model.variant) phase \(phase) p \(p)") }
        switch phase {
        case 0: start = p; model.drag = GGWCDrag()
        case 1:
            guard let s = start else { return }
            let bx = min(max(p.x, 0), bounds.width) - s.x, by = min(max(p.y, 0), bounds.height) - s.y
            let f: CGFloat = isFlipped ? 1 : -1   // to SwiftUI axes (y down)
            let d = GGWCDrag(t: CGSize(width: p.x - s.x, height: (p.y - s.y) * f), b: CGSize(width: bx, height: by * f))
            if model.drag != d { model.drag = d }
        default: start = nil; model.drag = nil
        }
        syncFlex()
    }
}

private func makeCAFilter(_ type: String) -> NSObject? {
    guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
    return cls.perform(NSSelectorFromString("filterWithType:"), with: type)?.takeUnretainedValue() as? NSObject
}

private func makeBlurFilter(_ radius: Double) -> NSObject? {
    guard let f = makeCAFilter("gaussianBlur") else { return nil }
    f.setValue(radius, forKey: "inputRadius")
    f.setValue(false, forKey: "inputNormalizeEdges")
    f.setValue(false, forKey: "inputDither")
    return f
}

private func makeVibrantMatrix(_ matrix: [Float]) -> NSObject? {
    guard let f = makeCAFilter("vibrantColorMatrix") else { return nil }
    f.setValue(true, forKey: "inputBackdropAware")
    matrix.withUnsafeBytes {
        f.setValue(NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}"), forKey: "inputColorMatrix")
    }
    return f
}

private func makeSDFLayer(offset: Double = 0, compositing: String? = nil) -> (CALayer, CALayer) {
    let sdf = (NSClassFromString("CASDFLayer") as! CALayer.Type).init()
    let el = (NSClassFromString("CASDFElementLayer") as! CALayer.Type).init()
    sdf.setValue(offset, forKey: "effectOffset")
    if let compositing { sdf.compositingFilter = compositing }
    el.setValue("bounds", forKey: "mode")
    el.setValue("union", forKey: "operation")
    sdf.addSublayer(el)
    return (sdf, el)
}

private func makeShadowEffect(color: CGColor, radius: Double, dy: Double) -> NSObject {
    let e = (NSClassFromString("CASDFShadowEffect") as! NSObject.Type).init()
    e.setValue(color, forKey: "color")
    e.setValue(radius, forKey: "radius")
    e.setValue(NSValue(size: CGSize(width: 0, height: dy)), forKey: "offset")
    return e
}

private func makeHighlightEffect(color: CGColor, angle: Double, spread: Double, height: Double, amount: Double) -> NSObject {
    let e = (NSClassFromString("CASDFGlassHighlightEffect") as! NSObject.Type).init()
    e.setValue(color, forKey: "color")
    e.setValue(angle, forKey: "angle")
    e.setValue(spread, forKey: "spread")
    e.setValue(height, forKey: "height")
    e.setValue(0.0, forKey: "curvature")
    e.setValue(amount, forKey: "amount")
    e.setValue(false, forKey: "global")
    return e
}

private func tintedGlyphImage(_ name: String, rgba: GGColorRGBA, scale: CGFloat) -> CGImage? {
    guard let img = glyphImage(name), img.size.width > 0, img.size.height > 0 else { return nil }
    let s = max(scale, 1), w = Int((img.size.width * s).rounded()), h = Int((img.size.height * s).rounded())
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: srgbSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.scaleBy(x: s, y: s)
    let rect = CGRect(origin: .zero, size: img.size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    ctx.setBlendMode(.sourceIn)
    ctx.setFillColor(cgColor(rgba))
    ctx.fill(rect)
    return ctx.makeImage()
}

/// Pure AppKit + QuartzCore 27.3 traffic light renderer for Mac Catalyst processes (which bind SwiftUI to
/// /System/iOSSupport without NSHostingView). Reproduces GGWindowControlMaterialProvider's exact CASDF layer stack
/// and FlexInteraction spring without referencing any SwiftUI symbol.
final class GGWCCatalystHost: NSView, GGWCHostView {
    private var variant = GGWCVariant.close
    private var glyph = "WindowControls/Close"
    private var state = 0
    private var active = true
    private var obscured = false
    private var size: CGFloat = 14
    private var drag: GGWCDrag?
    private var start: NSPoint?

    let content = CALayer()
    private let g1Group = CALayer()
    private let g1Outer: CALayer, g1Cut: CALayer
    private let bodyLayer = CALayer()
    private let bodyMask: CALayer
    private let gradLayer = CAGradientLayer()
    private let hlOuter = CALayer()
    private let hlMat = CALayer()
    private let hlKey: CALayer, hlFill: CALayer
    private let g3Group = CALayer()
    private let g3Outer: CALayer, g3Cut: CALayer
    let glyphLayer = CALayer()
    let borderLayer = CAShapeLayer()
    private let elements: [CALayer]

    private var appliedColors: GGWCColors?
    private var appliedGlyphKey = ""
    private var appliedSize: CGFloat = 0
    private var hasUpdated = false

    private var motion = GGWCMotion()
    private var glyphOp = GGSpring(value: 0, velocity: 0)
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0

    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    var currentColors: GGWCColors {
        GGWCColors(variant: variant, isDark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
                   isDimmed: state == 1 || (state == 0 && !active),
                   isGraphite: GGWCSystemPrefs.shared.isGraphite,
                   increasedContrast: GGWCSystemPrefs.shared.increasedContrast)
    }
    private var revealGlyph: Bool { state == 2 || state == 4 }
    private var targetFlex: GGWCFlex {
        let pressed = state != 1 && (state == 2 || drag != nil)
        return pressed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && size < 26
            ? GGWCFlex(size: size, drag: drag ?? GGWCDrag()) : GGWCFlex()
    }

    override init(frame: NSRect) {
        let (g1o, g1oe) = makeSDFLayer(offset: 0)
        // Positive effectOffset shrinks the SDF inward by 1 pt, so destOut carves the 1 pt ring of 27.3 shadow(inset: 1).
        let (g1c, g1ce) = makeSDFLayer(offset: 1, compositing: "destOut")
        let (bm, bme) = makeSDFLayer(offset: 0)
        let (hk, hke) = makeSDFLayer(offset: -1)
        let (hf, hfe) = makeSDFLayer(offset: -1)
        let (g3o, g3oe) = makeSDFLayer(offset: 0)
        let (g3c, g3ce) = makeSDFLayer(offset: 1, compositing: "destOut")
        (g1Outer, g1Cut, bodyMask, hlKey, hlFill, g3Outer, g3Cut) = (g1o, g1c, bm, hk, hf, g3o, g3c)
        elements = [g1oe, g1ce, bme, hke, hfe, g3oe, g3ce]
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        let fillWhite = (NSClassFromString("CASDFFillEffect") as! NSObject.Type).init()
        fillWhite.setValue(cgColor((1, 1, 1, 1)), forKey: "color")
        bodyMask.setValue(fillWhite, forKey: "effect")
        g1Group.filters = makeBlurFilter(1).map { [$0] }
        g1Group.addSublayer(g1Outer); g1Group.addSublayer(g1Cut)
        gradLayer.startPoint = CGPoint(x: 0.5, y: 0)
        gradLayer.endPoint = CGPoint(x: 0.5, y: 0.75)
        hlMat.addSublayer(hlKey); hlMat.addSublayer(hlFill)
        hlOuter.addSublayer(hlMat)
        g3Group.compositingFilter = "plusD"
        g3Group.filters = makeBlurFilter(2).map { [$0] }
        g3Group.addSublayer(g3Outer); g3Group.addSublayer(g3Cut)
        bodyLayer.mask = bodyMask
        bodyLayer.addSublayer(gradLayer); bodyLayer.addSublayer(hlOuter); bodyLayer.addSublayer(g3Group)
        glyphLayer.opacity = 0
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 0.75
        borderLayer.isHidden = true
        content.addSublayer(g1Group); content.addSublayer(bodyLayer); content.addSublayer(glyphLayer); content.addSublayer(borderLayer)
        layer?.addSublayer(content)
        GGWCSystemPrefs.shared.register(self)
        layoutLayers()
        refreshAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { displayLink?.invalidate() }

    override func layout() {
        super.layout()
        let s = min(bounds.width, bounds.height)
        if s > 0 && s != size { size = s }
        layoutLayers()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        appliedGlyphKey = ""
        refreshGlyph()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            displayLink?.invalidate(); displayLink = nil; lastTick = 0
            drag = nil; start = nil
            snapSprings()
        } else {
            appliedGlyphKey = ""
            refreshAppearance()
            syncAnimation(animate: false)
        }
    }

    func applyUpdate(variant: GGWCVariant, glyph: String, obscured: Bool, state: Int, active: Bool, size: CGFloat) {
        let wasFirst = !hasUpdated
        hasUpdated = true
        self.variant = variant
        self.glyph = glyph
        self.state = state
        self.active = active
        self.obscured = obscured
        if size > 0 && self.size != size { self.size = size; layoutLayers() }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.opacity = obscured ? 0 : 1
        CATransaction.commit()
        refreshAppearance()
        syncAnimation(animate: !wasFirst && window != nil)
    }

    func applyDrag(at p: NSPoint, phase: Int) {
        if ggTrace { print("TRACE wc drag \(variant) phase \(phase) p \(p)") }
        switch phase {
        case 0: start = p; drag = GGWCDrag()
        case 1:
            guard let s = start else { return }
            let bx = min(max(p.x, 0), bounds.width) - s.x, by = min(max(p.y, 0), bounds.height) - s.y
            let f: CGFloat = isFlipped ? 1 : -1
            let d = GGWCDrag(t: CGSize(width: p.x - s.x, height: (p.y - s.y) * f), b: CGSize(width: bx, height: by * f))
            if drag != d { drag = d }
        default: start = nil; if drag != nil { drag = nil }
        }
        syncAnimation(animate: window != nil)
    }

    private func layoutLayers() {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.bounds = rect
        content.position = CGPoint(x: bounds.midX, y: bounds.midY)
        if appliedSize != size {
            appliedSize = size
            for l in [g1Group, g1Outer, g1Cut, bodyLayer, bodyMask, gradLayer, hlOuter, hlMat, hlKey, hlFill, g3Group, g3Outer, g3Cut, borderLayer] {
                l.frame = rect
            }
            for el in elements { el.frame = rect; el.cornerRadius = size / 2 }
            let gSize = glyphImage(glyph)?.size ?? CGSize(width: size, height: size)
            glyphLayer.frame = CGRect(x: (size - gSize.width) / 2, y: (size - gSize.height) / 2, width: gSize.width, height: gSize.height)
            borderLayer.path = CGPath(ellipseIn: rect, transform: nil)
        }
        CATransaction.commit()
    }

    func refreshAppearance() {
        let c = currentColors
        if appliedColors != c {
            appliedColors = c
            let fillCG = cgColor(c.fillRGBA)
            let (gs, ge) = c.gradientRGBA
            let g3CG = c.isDimmed ? cgColor(c.isDark ? (0, 0, 0, 1) : (0.70196078, 0.70196078, 0.70196078, 1)) : fillCG
            let g1Op: Float = c.isGraphite ? 0.1 : (c.isDark || c.isDimmed ? 0 : 0.2)
            let inset: Double, hlColor: CGColor, keyAngle: Double, fillAngle: Double, spread: Double, amount: Double
            let matrix: [Float], outerBlend: String?
            if c.isDark {
                (inset, hlColor, keyAngle, fillAngle, spread, amount) = (-0.5, cgColor((1, 1, 1, 1)), 0, .pi, 1.3962634, 0.15)
                matrix = [0.947, -0.179, -0.018, 0, 0.5,
                          -0.053, 0.821, -0.018, 0, 0.5,
                          -0.053, -0.179, 0.982, 0, 0.5,
                          0, 0, 0, 1, 0]
                outerBlend = nil
            } else {
                (inset, hlColor, keyAngle, fillAngle, spread, amount) = (-1, cgColor(c.isDimmed ? (0, 0, 0, 0.5) : c.rimRGBA),
                    .pi / 2, 3 * .pi / 2, 2.0943951, c.isDimmed ? 0.2 : 0.1567)
                matrix = [0.841, -0.536, -0.054, 0, 0,
                          -0.159, 0.464, -0.054, 0, 0,
                          -0.16, -0.536, 0.946, 0, 0,
                          0, 0, 0, 1, 0]
                outerBlend = "hardLightBlendMode"
            }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            g1Group.opacity = g1Op
            let g1Eff = makeShadowEffect(color: fillCG, radius: 1, dy: 1)
            g1Outer.setValue(g1Eff, forKey: "effect")
            g1Cut.setValue(g1Eff, forKey: "effect")
            gradLayer.colors = [cgColor(gs), cgColor(ge)]
            hlOuter.compositingFilter = outerBlend
            hlMat.filters = makeVibrantMatrix(matrix).map { [$0] }
            hlKey.setValue(inset, forKey: "effectOffset")
            hlFill.setValue(inset, forKey: "effectOffset")
            hlKey.setValue(makeHighlightEffect(color: hlColor, angle: keyAngle, spread: spread / 2, height: 0.9 - inset, amount: amount), forKey: "effect")
            hlFill.setValue(makeHighlightEffect(color: hlColor, angle: fillAngle, spread: spread / 2, height: 0.9 - inset, amount: amount), forKey: "effect")
            g3Group.opacity = c.shadowOpacity
            let g3Eff = makeShadowEffect(color: g3CG, radius: 2, dy: 4)
            g3Outer.setValue(g3Eff, forKey: "effect")
            g3Cut.setValue(g3Eff, forKey: "effect")
            borderLayer.strokeColor = cgColor(c.borderRGBA)
            borderLayer.isHidden = !c.increasedContrast
            CATransaction.commit()
        }
        refreshGlyph()
    }

    private func refreshGlyph() {
        let c = currentColors
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let raw = c.glyphRGBA
        let rgba: GGColorRGBA = c.increasedContrast ? raw : (raw.0, raw.1, raw.2, raw.3 * 0.7)
        let key = "\(glyph)|\(c.increasedContrast)|\(rgba.0)|\(rgba.1)|\(rgba.2)|\(rgba.3)|\(scale)"
        guard appliedGlyphKey != key else { return }
        appliedGlyphKey = key
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glyphLayer.contents = tintedGlyphImage(glyph, rgba: rgba, scale: scale)
        glyphLayer.contentsScale = scale
        glyphLayer.compositingFilter = c.increasedContrast ? nil : "plusD"
        CATransaction.commit()
    }

    private func syncAnimation(animate: Bool) {
        if !animate { snapSprings(); return }
        if state == 1 || size >= 26 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion = GGWCMotion()
        } else {
            motion.set(targetFlex, at: CACurrentMediaTime())
        }
        if motion.settled && glyphOp.settled(target: revealGlyph ? 1 : 0) { snapSprings(); return }
        if displayLink == nil, window != nil {
            lastTick = CACurrentMediaTime()
            let dl = displayLink(target: self, selector: #selector(tick(_:)))
            dl.add(to: .main, forMode: .common)
            displayLink = dl
        }
    }

    private func snapSprings() {
        motion = GGWCMotion(targetFlex)
        glyphOp = GGSpring(value: revealGlyph ? 1 : 0, velocity: 0)
        applySpringsToLayers()
    }

    @objc private func tick(_ dl: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(max(now - lastTick, 1.0 / 240.0), 0.05)
        lastTick = now
        let gTarget = revealGlyph ? 1.0 : 0.0
        motion.advance(to: now)
        glyphOp.step(to: gTarget, response: 0.1, damping: 1.0, dt: dt)
        if motion.settled && glyphOp.settled(target: gTarget) {
            snapSprings()
            dl.invalidate(); displayLink = nil; lastTick = 0
        } else {
            applySpringsToLayers()
        }
    }

    private func applySpringsToLayers() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let f = motion.value
        content.transform = CATransform3DScale(CATransform3DMakeTranslation(f.dx, f.dy, 0), f.sx, f.sy, 1)
        glyphLayer.opacity = Float(min(max(glyphOp.value, 0), 1))
        CATransaction.commit()
    }
}

/// FlexInteraction gesture, taken from the _NSThemeWidgetCell tracking loop (WindowControlHook.m): phase 0 begin,
/// 1 drag, 2 end; p in host coordinates. The button tracking loop runs until mouse up, even when dragged outside.
@_cdecl("gg_wc_drag") public func ggWCDrag(_ v: NSView, _ p: NSPoint, _ phase: Int) {
    (v as? GGWCHostView)?.applyDrag(at: p, phase: phase)
}

@_silgen_name("gg_wc_use_catalyst") func ggWCUseCatalyst() -> Bool
@inline(never) private func makeSwiftUIWCHost() -> NSView { GGWCHost(model: GGWCModel()) }
@_cdecl("gg_wc_make") public func ggWCMake() -> NSView {
    ggWCUseCatalyst() ? GGWCCatalystHost() : makeSwiftUIWCHost()
}

/// zoomKind: 0 zoom, 1 enter full screen, 2 exit full screen.
@_cdecl("gg_wc_update") public func ggWCUpdate(_ v: NSView, _ buttonID: Int, _ edited: Bool, _ obscured: Bool,
                                               _ state: Int, _ active: Bool, _ zoomKind: Int) {
    guard let host = v as? GGWCHostView else { return }
    let variant: GGWCVariant = buttonID == 25 ? .close : buttonID == 26 ? .minimize : .zoom
    let glyph: String
    switch variant {
    case .close: glyph = edited ? "WindowControls/CloseUnsaved" : "WindowControls/Close"
    case .minimize: glyph = "WindowControls/Minimize"
    case .zoom: glyph = ["WindowControls/Zoom", "WindowControls/FullScreenEnter", "WindowControls/FullScreenExit"][max(0, min(2, zoomKind))]
    }
    if ggTrace { print("TRACE wc id \(buttonID) state \(state) t=\(ProcessInfo.processInfo.systemUptime)") }
    host.applyUpdate(variant: variant, glyph: glyph, obscured: obscured, state: state, active: active,
                     size: min(v.bounds.width, v.bounds.height))
}

@_silgen_name("gg_wc_hook") func ggWCHook() -> Bool
@_silgen_name("gg_wc_spi_check") func ggWCSpiCheck() -> Bool
private var wcInstalled = false
@_cdecl("gg_wc_install") public func ggWCInstall() {
    guard !wcInstalled else { return }
    wcInstalled = true
    guard ggWCSpiCheck() else { return }
    // app.tsv A95: all six glyph renditions are required by the existing control states.
    for name in ["Close", "CloseUnsaved", "Minimize", "Zoom", "FullScreenEnter", "FullScreenExit"] {
        guard glyphImage("WindowControls/" + name) != nil else {
            ggFeatureLog("trafficLights", false, "missing WindowControls glyph"); return
        }
    }
    let hooked = ggWCHook()
    ggLog("traffic lights: \(hooked ? "hooked" : "could not hook (missing class/selector)")")
    if hooked { ggFeatureLog("trafficLights", true, "checks passed") }
}
