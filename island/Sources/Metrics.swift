// macOS 27.3 (26C5047e) CenterHUD geometry, rebuilt from MenuBarAgent defaults and layout calculators.
// Sources: docs/RE-27-CENTERHUD.md (setting keys = MenuBarAgentSettings.centerHUD.*). AppKit points, origin bottom-left.
// [I] = inferred, [?] = placeholder until the corresponding 27.3 function is read.
import CoreGraphics
import Foundation
import QuartzCore

enum ExpandedType: Int { case standard, pill, shortPill, square, squareLarge, oval, tallRect }   // CenterHUDExpandedLayoutType
enum HorizontalEdge { case leading, trailing }   // CenterHUDHorizontalEdge (side of a minimal view)

/// Element shape preference byte read by sub_1001fe6fc = `preferredContainerShape: ComponentIntegratedContainerShape?`:
/// 0 capsule (pill or shortPill, never standard), 1 roundedRectangle (standard), 2 nil (automatic). RE-27-BEHAVIOR s21.2.
enum ShapePreference { case automatic, standard, defaultPill
    /// SystemBannerUI (slider, battery, Focus): CenterHUDBannerContainer sets preferredContainerShape(.capsule) on the
    /// expanded branch (0x2b1aae39c; GOT 0x2d8097fd0 -> HostedContainerShape.capsule case tag 0x29e23f508) [V].
    static let systemBanner = ShapePreference.defaultPill
    /// Live Activity (AirDrop): ElementRegistryClientSceneSettings has no shape field, so nil = automatic [V field, I].
    static let liveActivity = ShapePreference.automatic
}

struct IslandShape: Equatable {
    var frame: CGRect
    var cornerRadius: CGFloat

    /// Whether this shape's frame holds `other` (half a point of slack for equal edges).
    func covers(_ other: IslandShape) -> Bool { frame.insetBy(dx: -0.5, dy: -0.5).contains(other.frame) }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> IslandShape {
        IslandShape(frame: frame.offsetBy(dx: dx, dy: dy), cornerRadius: cornerRadius)
    }
}

struct Shadow {
    var opacity: Float
    var radius: CGFloat
    var offsetY: CGFloat
}

private enum K {
    static let sensorSize = CGSize(width: 59, height: 34)        // sub_100202d1c literal (59, 34) @0x1005d5900
    static let sensorTopInset: CGFloat = 7                       // sub_100202d1c `fmov v2.2d, #7`; input = whole screen [I]
    static let compactWidthPercentage: CGFloat = 0.5             // layout.compactWidthPercentage
    static let concentricMinimumPadding: CGFloat = 8             // layout.concentricMinimumPadding
    static let maximumMinimalViewWidth: CGFloat = 45             // layout.maximumMinimalViewWidth
    static let adjunctAspectWidthInset: CGFloat = 8              // layout.adjunctAspectWidthInset (box +0x810)
    static let interContainerPadding: CGFloat = 8                // layout.interContainerPadding (box +0x828)
    static let mitosisInitialScaleFactor: CGFloat = 0.5          // mitosis.initialScaleFactor
    static let symmetryMinimumRequired: CGFloat = 0.75           // layout.symmetry.minimumRequired
    static let symmetryEdgePaddingThreshold: CGFloat = 46        // layout.symmetry.edgePaddingThreshold
    static let maximumShortPillHeight: CGFloat = 73              // layout.heightBands
    static let maximumPillHeight: CGFloat = 91
    static let defaultExpandedContentSize = CGSize(width: 250, height: 84)   // layout.defaultExpandedContentSize
    static let squareMin = CGSize(width: 143.667, height: 144.667)           // layout.square.minWidth/minHeight
    static let squareYOffset: CGFloat = 4, squareRadius: CGFloat = 39
    static let squareLargeHeight: CGFloat = 423                              // layout.square.squareLargeContentHeight
    static let ovalMin = CGSize(width: 250, height: 180)                     // layout.oval.minWidth/minHeight
    static let ovalYOffset: CGFloat = 4, ovalRadius: CGFloat = 90
    static let tallRectWidth: CGFloat = 166, tallRectMinHeight: CGFloat = 220 // layout.tallRect
    static let tallRectYOffset: CGFloat = 6, tallRectRadius: CGFloat = 71.333
    // Upper clamp sub_1001f704c: max(sensor, (min(availableWidth - 2 * topGap, 408), ...)); layoutMargin is not added.
    static let maximumExpandedWidth: CGFloat = 408
    // CenterHUDDisplayMetrics.defaultMaximumCornerRadius: 32 on an emulated display (builder emulate branch, `mov x8,
    // #0x4040000000000000` @0x100202a54; the hardware branch reads the display +0xb8 and also falls back to 32).
    // Apple's PROLED page image shows r ≈ 27 on the real panel.
    static let defaultMaximumCornerRadius: CGFloat = 32
}

/// Visual kind of the primary zone (drives hover, shadow and key line).
enum Zone: Equatable {
    case inert, compact, minimal, expanded(ExpandedType)

    /// centerHUD.shadow.<type>: entries exist only for expanded types; inert, compact and minimal have none (island-re;
    /// Apple's Live Activities kit draws only the key line on compact). Radius/offset kept so the fade has a shape.
    var shadow: Shadow {
        switch self {
        case .inert, .compact, .minimal: return Shadow(opacity: 0, radius: 13.333, offsetY: 5)
        case .expanded(let t): return shadowFor(t)
        }
    }
}

struct HoverMetrics: Equatable {
    var scale: CGFloat
    var lean: CGPoint
}

/// CenterHUDInteractionMetrics { hoverScale, leanMaximumOffset } per zone, from centerHUD.interaction.*.
/// Expanded has no hover scale entry; the expanded slider inflates instead (ExpandedSlider isInflated).
func hoverMetrics(_ z: Zone) -> HoverMetrics {
    switch z {
    case .inert: return HoverMetrics(scale: 1.15, lean: CGPoint(x: 2.75, y: 2))   // inertHoverScale / inertHoverLean
    case .compact, .minimal: return HoverMetrics(scale: 1.05, lean: CGPoint(x: 2, y: 1))   // compactHover*; minimal [I]
    case .expanded: return HoverMetrics(scale: 1, lean: .zero)
    }
}

/// Lean toward the pointer, up to `maximum` when the pointer is at (or beyond) the zone edge [I].
func lean(pointer p: CGPoint, in f: CGRect, maximum m: CGPoint) -> CGPoint {
    func unit(_ d: CGFloat, _ half: CGFloat) -> CGFloat { half > 0 ? min(max(d / half, -1), 1) : 0 }
    return CGPoint(x: unit(p.x - f.midX, f.width / 2) * m.x, y: unit(p.y - f.midY, f.height / 2) * m.y)
}

/// Initial uniform scale of incoming content (sub_10011c0c8): min(old / new) per axis, 1 where the new side is <= 0;
/// it then springs to 1 on the transition spring (contentSpring = transitions.spring x responseScale, 0x1000e7ef0).
func contentEntryScale(from old: CGSize, to new: CGSize) -> CGFloat {
    min(new.width > 0 ? old.width / new.width : 1, new.height > 0 ? old.height / new.height : 1)
}

/// Hover transform: scale about the center (CenterHUDZoneInteractionComponent minimumVerticalGrowthPerSide: grows on
/// both sides), then lean offset [I].
func hovered(_ s: IslandShape, scale k: CGFloat, offset o: CGPoint) -> IslandShape {
    let f = s.frame, w = f.width * k, h = f.height * k
    return IslandShape(frame: CGRect(x: f.midX - w / 2 + o.x, y: f.midY - h / 2 + o.y, width: w, height: h), cornerRadius: s.cornerRadius * k)
}

/// 4x5 row-major Core Animation color matrix (`CAColorMatrix`, 20 floats).
struct KeyLineColorMatrix: Equatable {
    var m11, m12, m13, m14, m15: Float
    var m21, m22, m23, m24, m25: Float
    var m31, m32, m33, m34, m35: Float
    var m41, m42, m43, m44, m45: Float

    /// Contiguous 20-float row-major storage matching C `CAColorMatrix`.
    var elements: [Float] {
        [m11, m12, m13, m14, m15,
         m21, m22, m23, m24, m25,
         m31, m32, m33, m34, m35,
         m41, m42, m43, m44, m45]
    }

    /// Evaluates the 4x5 color matrix against an sRGB pixel `(r, g, b, a)` with `[0, 1]` channel clamping,
    /// matching QuartzCore `kCAFilterColorMatrix` straight-alpha output `(r', g', b', a')`.
    func evaluate(r: Double, g: Double, b: Double, a: Double = 1) -> (r: Double, g: Double, b: Double, a: Double) {
        func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
        return (
            clamp(Double(m11) * r + Double(m12) * g + Double(m13) * b + Double(m14) * a + Double(m15)),
            clamp(Double(m21) * r + Double(m22) * g + Double(m23) * b + Double(m24) * a + Double(m25)),
            clamp(Double(m31) * r + Double(m32) * g + Double(m33) * b + Double(m34) * a + Double(m35)),
            clamp(Double(m41) * r + Double(m42) * g + Double(m43) * b + Double(m44) * a + Double(m45))
        )
    }

    /// Source-over composite of the matrix output onto the opaque sRGB backdrop `(r, g, b, 1)`.
    func compositeOver(r: Double, g: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        let out = evaluate(r: r, g: g, b: b, a: 1)
        return (out.r * out.a + r * (1 - out.a),
                out.g * out.a + g * (1 - out.a),
                out.b * out.a + b * (1 - out.a))
    }
}

/// Active rendering mode for the Dynamic Island keyline ring.
enum KeyLineRenderMode: Equatable {
    case adaptiveColorMatrix   // 27.3 CABackdropLayer + CAFilter("colorMatrix") with KeyLine.adaptiveColorMatrix
    case lightenFallback       // fail-closed fallback when CAFilter("colorMatrix") or CABackdropLayer is unavailable
    case reduceTransparency    // opaque non-translucent stroke when Reduce Transparency is enabled
}

/// Selects the active keyline render mode from accessibility state and private-API availability.
func resolveKeyLineRenderMode(reduceTransparency: Bool, hasBackdrop: Bool, hasColorMatrixFilter: Bool) -> KeyLineRenderMode {
    if reduceTransparency { return .reduceTransparency }
    if hasBackdrop && hasColorMatrixFilter { return .adaptiveColorMatrix }
    return .lightenFallback
}

/// MenuBarAgentSettings.KeyLine (27.3 `26C5047e` `MenuBarAgent.arm64e`, `sub_10058dd84` 0x10058de28..0x10058decc,
/// literals @0x1005fad60..0x1005fada8; `KeyLineSpecification` at 0x1001c2e40; `KeyLineViewComponent` 0x10033c0e4..0x10033d3fc):
/// - `darkBackgroundOpacity` 0.35 (@0x1005fad60), `lightBackgroundOpacity` 1.0 (@0x1005fad68), `fixedLstar` 50 (0x10058de34),
///   `defaultTintColor` 0.916 grey (@0x1005fad70), `lumaDarkThreshold`/`lumaLightThreshold` 0.05 (0x10058de68),
///   `centerHUD.keyLine.thickness` 2, `isOutset` true.
/// - `adaptiveColorMatrix` (0x10058de8c..0x10058decc; `MacSystemUI.ColorMatrix` -> `CAColorMatrix` at 0x100237ae0..0x100237be8):
///   RGB bias = 0.943 (0x10058deac / @0x1005fada0), alpha = clamp(0.12*A - 0.213*R - 0.715*G - 0.072*B, 0, 1)
///   (@0x1005fad80 = (-0.213, -0.715), @0x1005fad90 = (-0.072, 0.12)), applied via `CAFilter("colorMatrix")`
///   (`kCAFilterColorMatrix`, `DisplayItemFilter.Mode` tag 1 at 0x10033ca04) on `CABackdropLayer`.
/// - Over dark backgrounds (`L_709 < 0.12`, including pure black and saturated dark colors) this produces a smooth
///   luminance-driven neutral rim (`0.113` / `29/255` on pure black, tapering smoothly to 0 at `L_709 = 0.12`).
///   Over bright/mid-grey/white and bright saturated backdrops (`L_709 >= 0.12`), alpha clamps to 0 (invisible -
///   the solid black island already contrasts cleanly without per-channel `lighten` halos). Gone in inert.
enum KeyLine {
    static let thickness: CGFloat = 2, darkOpacity = 0.35, lightOpacity = 1.0
    static let tintLstar50 = 0.4663   // sRGB of a grey with L* 50: Y = (66 / 116)^3, 1.055 Y^(1/2.4) - 0.055
    static let lumaThreshold = 0.05   // lumaDarkThreshold / lumaLightThreshold (0x10058de68)
    static let adaptiveColorMatrix = KeyLineColorMatrix(
        m11: 0, m12: 0, m13: 0, m14: 0, m15: 0.943,
        m21: 0, m22: 0, m23: 0, m24: 0, m25: 0.943,
        m31: 0, m32: 0, m33: 0, m34: 0, m35: 0.943,
        m41: -0.213, m42: -0.715, m43: -0.072, m44: 0.12, m45: 0
    )
    /// Opaque stroke grey when Reduce Transparency is enabled: 27.3 dark keyline result on black (`tintLstar50 * darkOpacity`).
    static let reduceTransparencyGray: CGFloat = CGFloat(tintLstar50 * darkOpacity)
    /// Fail-closed fallback when `CAFilter("colorMatrix")` is unavailable (kit DROP_SHADOW #262626, blend LIGHTEN, alpha 1).
    static let lightenGray: CGFloat = 0.149
    static let appearSpring = (damping: 1.0, response: 0.75)        // centerHUD.keyLine.appearForSwoopSpring
    static let disappearSpring = (damping: 1.0, response: 1.2)      // centerHUD.keyLine.disappearToInertSpring
    static let mitosisRestorationProgress = 0.7
}

/// Key line visibility (the group's opacity): 1 with content, 0 in inert.
func keyLineOpacity(_ z: Zone) -> Double { z == .inert ? 0 : 1 }

/// User choice, not 27.3: with nothing to show the island collapses to the idle pill (27.3 toInert), then hides once the
/// shape has settled, unless the user keeps the idle pill (`defaults write -g GGIsland.showWhenIdle -bool YES`; read at
/// every change, so it applies from the next show).
func idleHidden(_ z: Zone, showWhenIdle: Bool, settled: Bool) -> Bool { z == .inert && !showWhenIdle && settled }

/// 27.3 never hides the island: a software CenterHUD keeps the black inert pill (RE-27-CENTERHUD s9). The hide follows
/// the iPhone Duo under-display camera (YouTube qMOZBcfpEF4, 2.90-3.28 s, measured per frame): the pill stays solid black
/// with sharp edges (no fade, no blur) and shrinks to a point at its centre, height ~e^(-6.8 t), width ~e^(-8.7 t) so it
/// rounds towards a circle; under 5 % after 0.45 s [V footage, I exponential fit]. Showing is not affected: the full pill
/// comes back at once and grows as 27.3 fromInert.
enum IdleHide {
    static let heightRate = 6.8, widthRate = 8.7, duration = 0.45

    /// Width and height factors of the idle pill t s after the hide started (always full when not hiding).
    static func factors(_ t: Double, hiding: Bool) -> (w: Double, h: Double) {
        guard hiding else { return (1, 1) }
        return t >= duration ? (0, 0) : (exp(-widthRate * t), exp(-heightRate * t))
    }
}
func showsIdlePill(_ d: UserDefaults = .standard) -> Bool { d.bool(forKey: "GGIsland.showWhenIdle") }
let islandSettingsNotification = "com.goldengate.island.settings"

func shouldShowIdlePill(showWhenIdle: Bool, privacyDiameter: CGFloat, hasHiddenActivity: Bool) -> Bool {
    showWhenIdle || privacyDiameter > 0 || hasHiddenActivity
}

/// Springs (FluidSpringParameters dampingRatio / response).
enum Springs {
    static let transition = (damping: 0.75, response: 0.3843)            // centerHUD.transitions.spring
    static let contentInteraction = (damping: 1.0, response: 0.3974, retargetImpulse: 0.02)
    // MenuBarAgent 0x1002169e4: scale both response and impulse, except for the impulse-free content spring.
    static func transitionImpulse(response: Double) -> Double { 0.008 * (response / transition.response) }
    static let momentaryArrivalResponseScale = 0.6                       // centerHUD.transitionPolicy
    static let momentaryDepartureResponseScale = 1.0
    static let expandedReplacementResponseScale = 0.6                   // transitionPolicy +0x5e0
    static let longPressDuration = 0.2                                   // centerHUD.interaction.longPressDuration
    static let longPressExpansionResponseScale = 0.78                    // 27.3 longPress expansion responseScale (0.30 s)
    /// centerHUD.settling.collisionProgress: throughInert starts its fromInert leg once the toInert leg passes this
    /// (Begin.afterProgress, written at 0x100186b60).
    static let collisionProgress = 0.9668
}

/// centerHUD.shadow.<type> (opacity, radius, offsetY; offsetX is 0). nil = compact/minimal, which have no own entry [I].
func shadow(for type: ExpandedType?) -> Shadow { shadowFor(type) }

private func shadowFor(_ type: ExpandedType?) -> Shadow {
    switch type {
    case .pill: return Shadow(opacity: 0.4, radius: 16.667, offsetY: 5)
    case .standard, .tallRect: return Shadow(opacity: 0.4, radius: 16.667, offsetY: 10.667)
    case .square, .squareLarge, .oval: return Shadow(opacity: 0.35, radius: 20, offsetY: 9.333)
    case .shortPill, nil: return Shadow(opacity: 0.25, radius: 13.333, offsetY: 5)
    }
}

/// sub_1001fe6fc: 73 / 91 height bands; the default preference never yields standard; no height -> pill.
func expandedType(height: CGFloat?, preference: ShapePreference) -> ExpandedType {
    guard let h = height, h > 0 else { return .pill }
    let auto: ExpandedType = h <= K.maximumShortPillHeight ? .shortPill : (h <= K.maximumPillHeight ? .pill : .standard)
    switch preference {
    case .standard: return .standard
    case .automatic: return auto
    case .defaultPill: return auto == .shortPill ? .shortPill : .pill
    }
}

/// PKGPrivacyIndicatorMediaType { camera, microphone, systemScreenRecording, systemAudioRecording } (SkyLight 27.3) [V].
enum PrivacyIndicatorKind: CaseIterable {
    case camera, microphone, screenRecording, systemAudio

    /// MediaLayer (0x182bfe938, block 0x182bfec0c-0x182bfee58), sRGB by Context.appearance (+0x44): light / dark menu bar [V].
    func rgb(dark: Bool) -> (r: Int, g: Int, b: Int) {
        switch self {
        case .camera: return dark ? (50, 215, 75) : (40, 205, 65)
        case .microphone: return dark ? (255, 159, 10) : (255, 149, 0)
        case .screenRecording: return dark ? (99, 97, 241) : (84, 82, 204)
        case .systemAudio: return dark ? (191, 90, 242) : (175, 82, 222)
        }
    }

    /// One dot per location (MediaIndicatorController.mediaType: a single value) [V]; which type wins with several is
    /// not read [?]: declaration order, so camera beats microphone as on iOS [I].
    static func shown(in kinds: Set<PrivacyIndicatorKind>) -> PrivacyIndicatorKind? { allCases.first(where: kinds.contains) }
}

enum PrivacyIndicatorMetrics {
    /// PKGPrivacyIndicatorWindowContainer (0x182c35b34-0x182c35c98): centre x = CenterHUD rect maxX + 6 (RTL minX - 6),
    /// y = midY [V]. The island draws LTR only.
    static let centerOffset: CGFloat = 6
    /// The CenterHUD default rect is not the sensor: WS::Displays::Display::evaluate_display_parts (SkyLight
    /// 0x18286f80c-0x18286f86c) widens the aperture by max(0, d13 - d12) x corner_expansion_factor per side, the factor
    /// read at run time (0x18286fc98) [V shape, ? value]. 4 pt fits FOOTAGE-MAC-PROLED 4 (dot-only pill 114, camera
    /// +47 right, dot centre 40 from the pill centre) [I].
    static let centerHUDRectExpansion: CGFloat = 4
    /// layout.privacyIndicatorPadding: between the indicator's outer edge and a trailing minimal view (sub_1001fa96c) [V].
    static let padding: CGFloat = 6
    /// Footage (FOOTAGE-MAC-PROLED 4): the dot fades in from ~0.17 s to 0.4 s after the shape starts; on exit it stays
    /// 0.22 s (the island first shrinks to the dot-only pill), then fades in ~0.07 s while the pill shrinks to idle [I].
    /// MediaIndicatorController.Phase / minOnTime values are not read [?].
    static let appearDelay = 0.17, appearDuration = 0.23, exitHold = 0.22, exitFade = 0.07

    /// Round; microphone with differentiateWithoutColor (+0x49) has radius 0 (0x182bfeb08) [V].
    static func isSquare(_ kind: PrivacyIndicatorKind, differentiateWithoutColor: Bool) -> Bool {
        kind == .microphone && differentiateWithoutColor
    }

    /// sub_182c08990: key = max(pointW / physW, pointH / physH) (fcsel ls at 0x182c089c4); first table entry whose density
    /// exceeds the key or lies within 0.1 of it, else the last [V]. Entries 85.5-110.0 all give 5, folded into one.
    static func diameter(pointsPerInch key: CGFloat) -> CGFloat {
        let table: [(density: CGFloat, diameter: CGFloat)] = [(110.0, 5), (116.4, 5.5), (127.5, 6), (128.1, 6), (148.9, 7),
                                                               (151.5, 7), (174.6, 8), (186.3, 8.5), (219.0, 10)]
        return table.first { abs($0.density - key) < 0.1 || key < $0.density }?.diameter ?? 10
    }

    static func pointsPerInch(points: CGSize, millimeters: CGSize) -> CGFloat {
        guard millimeters.width > 0, millimeters.height > 0 else { return 0 }
        return max(points.width / (millimeters.width / 25.4), points.height / (millimeters.height / 25.4))
    }
}

struct IslandGeometry {
    static let maximumExpandedWidth = K.maximumExpandedWidth
    let screen: CGRect
    let scale: CGFloat
    let sensor: CGRect
    let maximumCornerRadius: CGFloat
    let hasHardwareAperture: Bool
    /// Diameter of the trailing privacy indicator, 0 when none (CenterHUDPrivacyIndicatorGeometry.trailing).
    var privacyIndicatorDiameter: CGFloat = 0

    init(screen: CGRect, scale: CGFloat, sensorFrame: CGRect? = nil,
         maximumCornerRadius: CGFloat = K.defaultMaximumCornerRadius,
         hasHardwareAperture: Bool = false) {
        self.screen = screen
        self.scale = scale
        self.maximumCornerRadius = maximumCornerRadius
        self.hasHardwareAperture = hasHardwareAperture
        self.sensor = sensorFrame ?? CGRect(x: screen.minX + (screen.width - K.sensorSize.width) / 2,
                                            y: screen.maxY - K.sensorTopInset - K.sensorSize.height,
                                            width: K.sensorSize.width, height: K.sensorSize.height)
    }

    func roundPx(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
    func floorPx(_ v: CGFloat) -> CGFloat { (v * scale).rounded(.down) / scale }

    /// Physical sensor frame in emulate: sub_100202d48 of the dynamic frame, x + t, top 1 pt lower, w - 2t, h - 1, with t =
    /// table @0x1005d5910 {0.5, 0.7643325, 0.575, 0.6}[layout.cornerCurve = 3 (ID1)] = 0.6 (island-re). The inert zone then
    /// rounds it outwards to pixels (sub_1002e32f4: minX floor, maxX ceil) in sub_1001fa708.
    var physicalSensor: CGRect {
        let t: CGFloat = 0.6
        let minX = (((sensor.minX + t) * scale).rounded(.down)) / scale, maxX = (((sensor.maxX - t) * scale).rounded(.up)) / scale
        return CGRect(x: minX, y: sensor.minY, width: maxX - minX, height: sensor.height - 1)
    }

    /// The empty island: layout.emptySensorRegionHeight = physical (contentSensorRegionHeight = dynamic), read by
    /// sub_1002007ec. States with content stay anchored to the dynamic `sensor`.
    /// With a privacy indicator (sub_1001fa708): the dynamic frame, inset by -(the larger side's outer edge distance +
    /// pad(indicator width)) on both sides, rounded outwards to pixels, radius min(32, min(w, h) / 2) [V].
    var inert: IslandShape {
        guard privacyIndicatorDiameter > 0 else { return IslandShape(frame: physicalSensor, cornerRadius: physicalSensor.height / 2) }
        let e = indicatorExtension
        let minX = ((sensor.minX - e) * scale).rounded(.down) / scale, maxX = ((sensor.maxX + e) * scale).rounded(.up) / scale
        let f = CGRect(x: minX, y: sensor.minY, width: maxX - minX, height: sensor.height)
        return IslandShape(frame: f, cornerRadius: min(K.defaultMaximumCornerRadius, min(f.width, f.height) / 2))
    }

    /// Minimum capsule rect enclosing both the dynamic sensor and any active privacy indicator (27.3 sub_100096558).
    var panMinimumSensor: CGRect {
        privacyIndicatorDiameter > 0 ? sensor.union(inert.frame) : sensor
    }

    var privacyIndicatorCenter: CGPoint? {
        privacyIndicatorDiameter > 0 ? CGPoint(x: sensor.maxX + centerFromSensor, y: sensor.midY) : nil
    }

    /// Privacy indicator center for a specific rendered shape. On non-notch unified compact asymmetric pills
    /// (`!hasHardwareAperture`), the pill has no physical sensor cutout at `sensor.maxX`, so the dot sits in a
    /// dedicated concentric edge slot beside the trailing waveform instead of overlapping lyric text.
    func privacyIndicatorCenter(for stateShape: IslandShape, isUnifiedCompactAsymmetric: Bool, isRTL: Bool = false) -> CGPoint? {
        guard privacyIndicatorDiameter > 0 else { return nil }
        guard isUnifiedCompactAsymmetric && !hasHardwareAperture else { return privacyIndicatorCenter }
        let d = privacyIndicatorDiameter
        let edgePad = pad(d)
        let x = isRTL ? stateShape.frame.minX + edgePad + d / 2 : stateShape.frame.maxX - edgePad - d / 2
        return CGPoint(x: roundPx(x), y: stateShape.frame.midY)
    }

    /// Space reserved between the trailing view and the pill edge when a unified non-notch pill carries the privacy dot.
    private var unifiedPrivacySlot: CGFloat {
        privacyIndicatorDiameter > 0 ? (PrivacyIndicatorMetrics.padding + privacyIndicatorDiameter) : 0
    }

    /// Local client obstruction, top-left coordinates anchored at the physical sensor's top centre.
    /// HostedSceneInitialMetricsBundle has a separate obstructionFrameIncludingPrivacyIndicator [V].
    /// Its union with the host's existing dot bounds is the local-client adaptation [I]; do not move the dot.
    var clientObstruction: CGRect {
        var rect = sensor
        if let center = privacyIndicatorCenter {
            let d = privacyIndicatorDiameter
            rect = rect.union(CGRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d))
        }
        return CGRect(x: rect.minX - sensor.midX, y: sensor.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Expanded-content obstruction height (MenuBarAgent sub_100200cd0): physicalSensorFrame expanded by 1 framebuffer
    /// pixel on each side, top pulled up to the sensor top, rounded outward to pixels (34.5 pt on 2x emulate) [V].
    var expandedObstructionHeight: CGFloat {
        guard scale > 0 else { return sensor.height }
        let px = 1 / scale
        let top = (sensor.maxY * scale).rounded(.up) / scale
        let bottom = ((physicalSensor.minY - px) * scale).rounded(.down) / scale
        return max(0, top - bottom)
    }

    private var centerFromSensor: CGFloat { PrivacyIndicatorMetrics.centerHUDRectExpansion + PrivacyIndicatorMetrics.centerOffset }

    /// sub_100201a9c: distance from the sensor edge to the indicator's outer edge (Side.outerEdgeX - maxX). Outer edge =
    /// centre + diameter / 2 and indicatorWidth = diameter [I: WindowServer's requiredWidth is not read].
    private var indicatorOuterEdge: CGFloat {
        privacyIndicatorDiameter > 0 ? centerFromSensor + privacyIndicatorDiameter / 2 : 0
    }

    /// Outer edge + concentric pad of the indicator width, kept >= 0 (sub_1001fa708 0x1001fa7d0-0x1001fa888) [V].
    private var indicatorExtension: CGFloat {
        privacyIndicatorDiameter > 0 ? max(0, indicatorOuterEdge + pad(privacyIndicatorDiameter)) : 0
    }

    /// privacyIndicatorPadding + outer edge, kept >= 0: what a trailing view needs past the sensor to clear the dot
    /// (compact 0x1001f8a1c, minimal 0x1001faaec) [V].
    private var indicatorPast: CGFloat {
        privacyIndicatorDiameter > 0 ? max(0, PrivacyIndicatorMetrics.padding + indicatorOuterEdge) : 0
    }

    /// Concentric padding (RE 4.1 step 3): a round content view sits on a circle concentric with the pill cap.
    private func pad(_ w: CGFloat) -> CGFloat {
        roundPx(max(K.concentricMinimumPadding, sensor.height / 2 + 1 / scale - w / 2))
    }

    /// sub_1002026b0: the shorter side only needs 0.75 of the longer one when the longer one keeps > 46 pt to the edge.
    private func symmetric(_ l: CGFloat, _ r: CGFloat) -> (CGFloat, CGFloat) {
        let edgeL = sensor.minX - l - screen.minX, edgeR = screen.maxX - sensor.maxX - r
        if r < l && edgeL > K.symmetryEdgePaddingThreshold { return (l, max(r, roundPx(K.symmetryMinimumRequired * l))) }
        if l < r && edgeR > K.symmetryEdgePaddingThreshold { return (max(l, roundPx(K.symmetryMinimumRequired * r)), r) }
        let m = max(l, r)
        return (m, m)
    }

    private func pill(_ l: CGFloat, _ r: CGFloat) -> IslandShape {
        IslandShape(frame: CGRect(x: sensor.minX - l, y: sensor.minY, width: sensor.width + l + r, height: sensor.height),
                    cornerRadius: sensor.height / 2)
    }

    /// sub_1001f87e4. Returns the shape and the x of each content view.
    /// Trailing privacy indicator: when the physical trailing wing has a view, it adds privacyIndicatorPadding + outer
    /// edge (indicatorPast); when the physical trailing wing is empty, it uses indicatorExtension (concentric dot cap
    /// padding matching inert / minimal(.leading)) before balancing [V].
    func compact(leading: CGFloat, trailing: CGFloat?, isRTL: Bool = false) -> (shape: IslandShape, leadingX: CGFloat, trailingX: CGFloat?) {
        let sideMax = floorPx((K.compactWidthPercentage * screen.width - sensor.width) / 2)
        let wl = min(sideMax, leading), pl = pad(wl)
        let wr = trailing.flatMap { $0 > 0 ? min(sideMax, $0) : nil }, pr = wr.map(pad)
        let leadingExtent = wl + pl, trailingExtent = wr.map { $0 + pr! } ?? 0
        // Semantic wings mirror, but WindowServer's privacy indicator stays on its physical side.
        let physicalTrailing = isRTL ? leadingExtent : trailingExtent
        let rightWithPrivacy = physicalTrailing > 0 ? physicalTrailing + indicatorPast : indicatorExtension
        let (l, r) = symmetric(isRTL ? trailingExtent : leadingExtent, rightWithPrivacy)
        let s = pill(l, r)
        // Outer-edge concentric padding (0x1001f8e4c-0x1001f8e70); balancing slack lies on the sensor side.
        return (s, isRTL ? s.frame.maxX - pl - wl : s.frame.minX + pl,
                wr.map { isRTL ? s.frame.minX + pr! : s.frame.maxX - pr! - $0 })
    }

    /// Inner gap between leading artwork and trailing lyric+waveform inside the centered unified compact lyrics pill
    /// on non-notch / emulated displays (where there is no physical camera in the middle).
    static let compactUnifiedInnerGap: CGFloat = 8

    /// Maximum trailing content width available for `compactAsymmetric(leading:trailing:isRTL:)` without exceeding
    /// either the 520 pt `IslandPanel` half-width budget (accounting for 1.05x hover scale, 2 pt lean, and 2 pt keyline
    /// on both 59 pt emulated and 190 pt hardware notches) or `min(460, screen.width * 0.48)` total pill width.
    func compactAsymmetricMaxTrailingWidth(leading: CGFloat, isRTL: Bool = false) -> CGFloat {
        let totalMax = min(CGFloat(460), floorPx(screen.width * 0.48))
        if !hasHardwareAperture {
            // Centered unified pill around sensor.midX: no wasted 59 pt sensor gap.
            let panelWidthBudget = min(totalMax, CGFloat(480))
            let wl = max(0, leading)
            let pl = pad(wl)
            let edgeDotPad = privacyIndicatorDiameter > 0 ? pad(privacyIndicatorDiameter) : 0
            let reservedEnd = privacyIndicatorDiameter > 0 ? (unifiedPrivacySlot + edgeDotPad) : K.concentricMinimumPadding
            let avail = max(0, panelWidthBudget - pl - wl - Self.compactUnifiedInnerGap - reservedEnd)
            var wr = max(0, floorPx(avail))
            if privacyIndicatorDiameter <= 0 && wr > 0 && wr + pad(wr) > panelWidthBudget - pl - wl - Self.compactUnifiedInnerGap {
                wr = max(0, floorPx(panelWidthBudget - pl - wl - Self.compactUnifiedInnerGap - pad(wr)))
            }
            return wr
        }
        // Hardware notch: anchored around physical sensor; panel half-width 260 pt -> reserve 20 pt for hover/lean/keyline.
        let panelHalfBudget: CGFloat = 240
        let halfMax = max(0, floorPx(panelHalfBudget - sensor.width / 2))
        let leftScreenMax = max(0, floorPx(sensor.minX - screen.minX))
        let rightScreenMax = max(0, floorPx(screen.maxX - sensor.maxX))
        let leftMax = min(halfMax, leftScreenMax)
        let rightMax = min(halfMax, rightScreenMax)

        let leadingSideMax = isRTL ? rightMax : leftMax
        let leadingPrivacy = isRTL ? indicatorPast : 0
        let maxLeadingContent = max(0, floorPx(leadingSideMax - leadingPrivacy - K.concentricMinimumPadding))
        let wl = min(max(0, leading), maxLeadingContent)
        let pl = pad(wl)
        let leadingExtent = min(leadingSideMax, wl + pl + leadingPrivacy)

        let trailingSideMax = isRTL ? leftMax : rightMax
        let trailingBudget = min(trailingSideMax, max(0, totalMax - sensor.width - leadingExtent))
        let trailingPrivacy = isRTL ? 0 : indicatorPast
        let avail = max(0, trailingBudget - trailingPrivacy)
        var wr = max(0, floorPx(avail - K.concentricMinimumPadding))
        if wr > 0 && wr + pad(wr) > avail {
            wr = max(0, floorPx(avail - pad(wr)))
        }
        return wr
    }

    /// Compact pill geometry used exclusively for NowPlaying live compact lyrics:
    /// - Non-notch / emulated displays (`!hasHardwareAperture`): centers the unified pill symmetrically at `sensor.midX`
    ///   with no empty 59 pt camera gap, keeping the pill balanced at screen center and well clear of right menu bar items.
    /// - Hardware notch displays (`hasHardwareAperture == true`): anchors around the physical camera notch with tight caps
    ///   so hovered pills never clip inside `IslandPanel`'s 520 pt window.
    func compactAsymmetric(leading: CGFloat, trailing: CGFloat?, isRTL: Bool = false) -> (shape: IslandShape, leadingX: CGFloat, trailingX: CGFloat?) {
        let totalMax = min(CGFloat(460), floorPx(screen.width * 0.48))
        if !hasHardwareAperture {
            let panelWidthBudget = min(totalMax, CGFloat(480))
            let wl = max(0, leading)
            let pl = pad(wl)
            let hasDot = privacyIndicatorDiameter > 0
            if let t = trailing, t > 0 {
                let maxW = compactAsymmetricMaxTrailingWidth(leading: leading, isRTL: isRTL)
                let wr = min(t, maxW)
                let dotSlot = unifiedPrivacySlot
                let endPad = hasDot ? pad(privacyIndicatorDiameter) : pad(wr)
                let rawW = pl + wl + Self.compactUnifiedInnerGap + wr + dotSlot + endPad
                let w = roundPx(min(panelWidthBudget, max(sensor.width, rawW)))
                let frame = CGRect(x: roundPx(sensor.midX - w / 2), y: sensor.minY, width: w, height: sensor.height)
                let shape = IslandShape(frame: frame, cornerRadius: min(maximumCornerRadius, frame.height / 2))
                let leadingX = isRTL ? frame.maxX - pl - wl : frame.minX + pl
                let trailingX = isRTL ? frame.minX + endPad + dotSlot : frame.maxX - endPad - dotSlot - wr
                return (shape, leadingX, trailingX)
            } else {
                let dotSlot = unifiedPrivacySlot
                let endPad = hasDot ? pad(privacyIndicatorDiameter) : K.concentricMinimumPadding
                let rawW = pl + wl + dotSlot + endPad
                let w = roundPx(min(panelWidthBudget, max(sensor.width, rawW)))
                let frame = CGRect(x: roundPx(sensor.midX - w / 2), y: sensor.minY, width: w, height: sensor.height)
                let shape = IslandShape(frame: frame, cornerRadius: min(maximumCornerRadius, frame.height / 2))
                let leadingX = isRTL ? frame.maxX - pl - wl : frame.minX + pl
                return (shape, leadingX, nil)
            }
        }

        let panelHalfBudget: CGFloat = 240
        let halfMax = max(0, floorPx(panelHalfBudget - sensor.width / 2))
        let leftScreenMax = max(0, floorPx(sensor.minX - screen.minX))
        let rightScreenMax = max(0, floorPx(screen.maxX - sensor.maxX))
        let leftMax = min(halfMax, leftScreenMax)
        let rightMax = min(halfMax, rightScreenMax)

        let leadingSideMax = isRTL ? rightMax : leftMax
        let leadingPrivacy = isRTL ? indicatorPast : 0
        let maxLeadingContent = max(0, floorPx(leadingSideMax - leadingPrivacy - K.concentricMinimumPadding))
        let wl = min(max(0, leading), maxLeadingContent)
        let pl = pad(wl)
        let leadingExtent = min(leadingSideMax, wl + pl + leadingPrivacy)

        let trailingSideMax = isRTL ? leftMax : rightMax
        let trailingBudget = min(trailingSideMax, max(0, totalMax - sensor.width - leadingExtent))
        let trailingPrivacy = isRTL ? 0 : indicatorPast

        let wr: CGFloat?
        let pr: CGFloat?
        let trailingExtent: CGFloat
        if let t = trailing, t > 0 {
            let maxW = compactAsymmetricMaxTrailingWidth(leading: leading, isRTL: isRTL)
            let clamped = min(t, maxW)
            let p = pad(clamped)
            let extent = min(trailingBudget, clamped + p + trailingPrivacy)
            wr = clamped
            pr = p
            trailingExtent = extent
        } else {
            wr = nil
            pr = nil
            trailingExtent = isRTL ? 0 : min(trailingSideMax, indicatorExtension)
        }

        let l = isRTL ? trailingExtent : leadingExtent
        let r = isRTL ? leadingExtent : trailingExtent
        let s = pill(l, r)
        return (s, isRTL ? s.frame.maxX - pl - wl : s.frame.minX + pl,
                wr.map { isRTL ? s.frame.minX + pr! : s.frame.maxX - pr! - $0 })
    }

    /// sub_1001fa96c: one content view, width capped at 45, extended on `edge` (CenterHUDHorizontalEdge, input byte
    /// read at 0x1001faad8) then balanced; content at that outer edge + padding (sub_100202114, 0x1001facd0) [V].
    /// A standalone AV module uses .trailing (0x1000d13ec) [V]; standard minimal .leading (0x1000d6a48) [I which caller].
    /// `hasAdjunct` (CenterHUDPrimaryMinimalConfiguration.hasAdjunctZone): a leading minimal drops its trailing
    /// extension so the adjunct sits next to the sensor (`movi v3, #0` at 0x1001fabf8, no privacy indicator) [V].
    /// Trailing privacy indicator (0x1001faaec-0x1001fab6c, 0x1001fac04): a trailing view adds privacyIndicatorPadding +
    /// the outer edge distance; a leading view's trailing side gets the inert extension, kept with an adjunct [V].
    func minimal(width: CGFloat, edge: HorizontalEdge = .leading, hasAdjunct: Bool = false) -> (shape: IslandShape, contentX: CGFloat) {
        let w = min(width, K.maximumMinimalViewWidth), p = pad(w)
        var (l, r) = edge == .leading ? symmetric(w + p, indicatorExtension) : symmetric(0, w + p + indicatorPast)
        if hasAdjunct && edge == .leading { r = indicatorExtension }
        let s = pill(l, r)
        return (s, edge == .leading ? s.frame.minX + p : s.frame.maxX - p - w)
    }

    /// Adjunct container (mitosis), sub_1001f7570: height = sensor height, width = max(sensorH, aspect * sensorH -
    /// 2 * layout.adjunctAspectWidthInset), pixel-rounded, radius min(w, h) / 2 capped at defaultMaximumCornerRadius [V].
    /// x = primary trailing edge + layout.interContainerPadding (sub_1001f79c4 reads box +0x828) [V value, I reference].
    func adjunct(after primary: IslandShape, content: CGSize) -> IslandShape {
        let h = sensor.height, aspect = content.height > 0 ? content.width / content.height : 1
        let w = roundPx(max(h, aspect * h - 2 * K.adjunctAspectWidthInset))
        return IslandShape(frame: CGRect(x: primary.frame.maxX + K.interContainerPadding, y: primary.frame.maxY - h, width: w, height: h),
                           cornerRadius: min(min(w, h) / 2, maximumCornerRadius))
    }

    /// Where the adjunct starts its mitosis and ends its recombination (sub_1001f79c4 flag branch): size x
    /// mitosis.initialScaleFactor (box +0x630 [I field]), vertically centred, right edge interContainerPadding before
    /// the final left edge, i.e. tucked under the primary's trailing end [V arithmetic, I reference frame].
    func adjunctHidden(_ a: IslandShape) -> IslandShape {
        let k = K.mitosisInitialScaleFactor, w = a.frame.width * k, h = a.frame.height * k
        return IslandShape(frame: CGRect(x: a.frame.minX - K.interContainerPadding - w, y: a.frame.midY - h / 2, width: w, height: h),
                           cornerRadius: a.cornerRadius * k)
    }

    /// sub_1001f9440 (sizes, radii and vertical offsets per type). `type` is a client-chosen square/oval/tallRect/squareLarge.
    func expanded(content: CGSize?, type: ExpandedType?, preference: ShapePreference) -> (shape: IslandShape, type: ExpandedType) {
        let valid = content.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        let c = valid ?? K.defaultExpandedContentSize
        let t = type ?? expandedType(height: valid?.height, preference: preference)
        let maxW = K.maximumExpandedWidth
        var size: CGSize, radius: CGFloat, yOffset: CGFloat = 0
        switch t {
        case .standard, .pill, .shortPill:
            size = CGSize(width: min(max(c.width, sensor.width), maxW), height: min(max(c.height, sensor.height), K.squareLargeHeight))
            radius = min(size.width, size.height) / 2
            if t == .standard { radius = min(radius, maximumCornerRadius) }
        case .square:
            let w = min(maxW, max(K.squareMin.width, c.width))
            size = CGSize(width: w, height: w * K.squareMin.height / K.squareMin.width)
            radius = K.squareRadius; yOffset = K.squareYOffset
        case .squareLarge:
            size = CGSize(width: maxW, height: K.squareLargeHeight); radius = maximumCornerRadius
        case .oval:
            let w = min(maxW, max(K.ovalMin.width, c.width))
            size = CGSize(width: w, height: w * K.ovalMin.height / K.ovalMin.width)
            radius = K.ovalRadius; yOffset = K.ovalYOffset
        case .tallRect:
            size = CGSize(width: K.tallRectWidth, height: max(c.height, K.tallRectMinHeight))
            radius = K.tallRectRadius; yOffset = K.tallRectYOffset
        }
        size = CGSize(width: roundPx(size.width), height: roundPx(size.height))
        let top = sensor.maxY - yOffset   // top edge anchored to the sensor top [I]
        let frame = CGRect(x: sensor.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
        return (IslandShape(frame: frame, cornerRadius: roundPx(radius)), t)
    }
}

// MARK: - Corner curve (ViewCornerCurve case 3, the layout.cornerCurve default; sub_10020223c, literals @0x1005d56a0)
// 27.3 uses cornerInset for the gap between the primary and adjunct pills (mitosis, caller 0x1001f7b74).

private let curveA = 1.2738875, curveB = -0.2738875
private let curveK = -0.0690355937
private let curveC = (-4.82147, 16.0335, -17.858, 4.90132, 2.74464)
private let curveExtent = 1.528665

private func curveF(_ a: Double, _ b: Double) -> Double {
    let mx = max(a, b), rho = mx == 0 ? 0 : min(a, b) / mx
    let poly = (((curveC.0 * rho + curveC.1) * rho + curveC.2) * rho + curveC.3) * rho + curveC.4
    return hypot(a, b) + curveK * rho * rho * poly - 1
}

/// Inset of the outline at distance x along an edge from the corner, for corner radius r (0 beyond 1.2 r).
func cornerInset(_ x: Double, radius r: Double) -> Double {
    let e = curveExtent * r
    guard r > 0, x < e else { return 0 }
    let a = max(curveA * (1 - x / e) + curveB, 0)
    var lo = 0.0, hi = 1.0
    for _ in 0..<32 {
        let m = (lo + hi) / 2
        if curveF(a, max(curveA * m + curveB, 0)) <= 0 { lo = m } else { hi = m }
    }
    return e * (1 - (lo + hi) / 2)
}

/// Native corner curve for CenterHUD layers (macOS 27.3 `MenuBarAgent` `centerHUD.layout.cornerCurve` default case 3
/// -> `QuartzCore/_kCACornerCurveID1`, bit-identical in macOS 26.6 `QuartzCore` Metal shader `supercircle_id1_image`
/// with a `1.20 * r` effective bend span and exact G1 tangent join).
let islandCornerCurve = CALayerCornerCurve(rawValue: "id1")

/// Closed circular rounded-rect path retained for pointer hit-testing and geometry bounds.
/// Rendered outlines use native `CALayer`s with `islandCornerCurve` (`kCACornerCurveID1`, `1.20 * r` bend span in
/// QuartzCore's Metal `supercircle_id1_image` shader; `+[CALayer cornerCurveExpansionFactor:]` returns `1.0` for
/// `ID1`, while the renderer allocates the full `1.528665 * r` corner quad and clamps the bend to `1.20 * r`).
/// The radius is capped at half the shorter side, so pills are capsules.
func islandPath(_ s: IslandShape) -> CGPath {
    let f = s.frame, r = min(s.cornerRadius, min(f.width, f.height) / 2)
    return CGPath(roundedRect: f, cornerWidth: r, cornerHeight: r, transform: nil)
}

enum PanSource { case direct, indirect }
enum PanDirection: Equatable { case collapse, expand, none }

/// Horizontal pan / swipe interaction constants (MenuBarAgentSettings.CenterHUD.Interaction.Pan, 0x04a0..0x05b8).
enum PanMetrics {
    static let xRubberbanding = 0.45
    static let yRubberbandingStretch = 0.08
    static let yRubberbandingCompress = 0.25
    static let yRangeBeginTracking = 0.8
    static let yRangeEndTracking = 1.0
    static let upOffsetFactor = 16.0
    static let minEdgePadding = 1.0 / 3.0
    static let sensorXSafetyMargin = 1.1
    static let outwardResizeGain = 1.0
    static let startSideDeadZone = 4.0
    static let recombineXScaleStretch = 0.5
    static let recombineXScaleCompress = 0.5
    static let recombineXRubberbandingStretch = 0.1
    static let recombineXRubberbandingCompress = 0.25
    static let hysteresis = 10.0
    static let indirectHysteresis = 10.0
    static let flickVelocityThreshold = 150.0
    static let indirectFlickVelocityThreshold = 2000.0
    static let maxContentBlur = 10.0
    static let indirectSwipeSensitivity = 0.5
    static let trackingSpring = (damping: 0.694, response: 0.85, retargetImpulse: 0.02)
    static let settleSpring = (damping: 0.6, response: 0.512)

    /// Peak undershoot past 0 for unit step x(0)=1, v(0)=0 with retargetImpulse (27.3 sub_100217360).
    static func springUndershoot(damping: Double, response: Double, retargetImpulse: Double) -> Double {
        guard response > 0, damping >= 0, damping < 1 else { return 0 }
        let wn = 2 * .pi / response
        let beta = damping * wn
        let wd = wn * sqrt(1 - damping * damping)
        let v0 = wn * wn * retargetImpulse
        let b = (beta + v0) / wd
        var theta = atan2(v0 * wd, wn * wn + beta * v0)
        if theta <= 0 { theta += .pi }
        var peak = 0.0
        for k in 0...1 {
            let t = (theta + Double(k) * .pi) / wd
            let x = exp(-beta * t) * (cos(wd * t) + b * sin(wd * t))
            if -x > peak { peak = -x }
        }
        return peak
    }

    static let maxPanSpringOvershoot = max(
        springUndershoot(damping: trackingSpring.damping, response: trackingSpring.response, retargetImpulse: trackingSpring.retargetImpulse),
        springUndershoot(damping: settleSpring.damping, response: settleSpring.response, retargetImpulse: 0)
    )

    /// 27.3 symmetric rubberband easing (sub_1002e335c).
    static func rubberBand(lo: Double = 0, hi: Double = 0, limit: Double, value: Double) -> Double {
        guard limit > 0 else { return min(max(value, lo), hi) }
        if value < lo {
            let d = lo - value
            return lo - limit * (1 - 1 / (d * 0.55 / limit + 1))
        }
        if value > hi {
            let d = value - hi
            return hi + limit * (1 - 1 / (d * 0.55 / limit + 1))
        }
        return value
    }
}

/// Tracks pan hysteresis, scaled translation, and peak flick velocity (0x100095920..0x1000966cc).
struct PanTracker {
    let source: PanSource
    let isRTL: Bool
    private(set) var rawTranslation: CGPoint = .zero
    private(set) var velocityX: Double = 0
    private(set) var peakVelocityX: Double = 0
    private(set) var didCrossHysteresis = false

    init(source: PanSource, isRTL: Bool = false) {
        self.source = source
        self.isRTL = isRTL
    }

    private var scale: Double { source == .indirect ? PanMetrics.indirectSwipeSensitivity : 1.0 }
    private func normalizedX(_ x: Double) -> Double { (isRTL ? -x : x) * scale }

    mutating func update(translation: CGPoint, velocityX v: Double) {
        rawTranslation = translation
        let scaled = normalizedX(Double(translation.x))
        let h = source == .indirect ? PanMetrics.indirectHysteresis : PanMetrics.hysteresis
        if abs(scaled) > h { didCrossHysteresis = true }
        let nv = isRTL ? -v : v
        velocityX = nv
        if abs(nv) > abs(peakVelocityX) { peakVelocityX = nv }
    }

    /// Scaled translation for visual pan feedback (27.3 sub_100095920 / sub_100096434 / sub_1000966cc).
    var visualTranslation: CGPoint {
        let sx = normalizedX(Double(rawTranslation.x))
        guard didCrossHysteresis || abs(sx) >= PanMetrics.startSideDeadZone else { return .zero }
        let sy = Double(rawTranslation.y) * scale
        let hy = source == .indirect ? PanMetrics.indirectHysteresis : PanMetrics.hysteresis
        let magY = abs(sy) - hy
        let adjustedY = magY > 0 ? (sy < 0 ? -magY : magY) : 0
        return CGPoint(x: sx, y: adjustedY)
    }

    /// Release decision (0x1000961bc & 0x100096434).
    func releaseDirection(canCollapse: Bool) -> PanDirection {
        let sx = normalizedX(Double(rawTranslation.x))
        let dir: PanDirection
        if didCrossHysteresis {
            dir = sx > 0 ? .expand : (sx < 0 ? .collapse : .none)
        } else if abs(sx) < PanMetrics.startSideDeadZone {
            return .none
        } else {
            let v = abs(velocityX) >= abs(peakVelocityX) ? velocityX : peakVelocityX
            let threshold = source == .indirect ? PanMetrics.indirectFlickVelocityThreshold : PanMetrics.flickVelocityThreshold
            guard abs(v) > threshold else { return .none }
            dir = v > 0 ? .expand : .collapse
        }
        return dir == .collapse && !canCollapse ? .none : dir
    }
}

/// Primary and adjunct frame calculations during interactive pan (0x1001fb054, 0x1001fb2e4).
enum PanLayout {
    struct PrimaryResult {
        let frame: CGRect
        let contentTransitionProgress: Double
        let direction: PanDirection
    }

    static func primary(resting: CGRect, sensor: CGRect, containerWidth: CGFloat, translation: CGPoint, yFraction: Double = 0.5) -> PrimaryResult {
        let dx = Double(translation.x), dy = Double(translation.y)
        let w = Double(resting.width), h = Double(resting.height)
        guard w > 0, h > 0 else { return PrimaryResult(frame: resting, contentTransitionProgress: 0, direction: .none) }

        // 0x1001fb098..0x1001fb0c0: minimum symmetric width around resting.midX covering sensor.
        let maxHalf = max(Double(resting.midX - sensor.minX), Double(sensor.maxX - resting.midX))
        let minCoverW = 2 * maxHalf

        let rawScaleX = (w + dx * PanMetrics.outwardResizeGain) / w
        let roomX: Double
        if rawScaleX < 1 {
            roomX = max(min(1 - (minCoverW * PanMetrics.sensorXSafetyMargin) / w, 1), 0)
        } else {
            let avail = Double(containerWidth)
            roomX = avail > 0 ? max(1 - (w + 2 * PanMetrics.minEdgePadding) / avail, 0) : 0
        }
        let xLimit = min(PanMetrics.xRubberbanding, roomX)
        let adjScaleX = 1 + PanMetrics.rubberBand(limit: xLimit, value: rawScaleX - 1)

        // 0x1001fb178..0x1001fb230, sub_1001fb3e0, sub_1001fb44c: Y scale & room-clamped compression.
        let clampedYFrac = min(max(yFraction, 0), 1)
        let rawScaleY = (h + dy * clampedYFrac) / h
        let denom = (h + PanMetrics.upOffsetFactor) * (1 + max(0, PanMetrics.maxPanSpringOvershoot))
        let excessHeight = max(0, Double(sensor.minY - resting.minY))
        let minScaleY = denom > 0 ? min(max(1 - excessHeight / denom, 0), 1) : 1

        let floorScale = PanMetrics.yRangeBeginTracking - PanMetrics.yRubberbandingCompress
        let effectiveLo: Double
        let effectiveCompressLimit: Double
        if minScaleY > floorScale {
            let span = 1 - floorScale
            if span > 0 {
                let t = max(0, 1 - minScaleY) / span
                effectiveLo = 1 - (1 - PanMetrics.yRangeBeginTracking) * t
                effectiveCompressLimit = PanMetrics.yRubberbandingCompress * t
            } else {
                effectiveLo = 1
                effectiveCompressLimit = 0
            }
        } else {
            effectiveLo = PanMetrics.yRangeBeginTracking
            effectiveCompressLimit = PanMetrics.yRubberbandingCompress
        }
        let yLimit = rawScaleY < 1 ? effectiveCompressLimit : PanMetrics.yRubberbandingStretch
        let adjScaleY = PanMetrics.rubberBand(lo: effectiveLo, hi: PanMetrics.yRangeEndTracking, limit: yLimit, value: rawScaleY)

        // 0x1001fb234..0x1001fb2a4: top-pinned vertical scaling with upOffsetFactor, then Rect.formUnion(minimumRect).
        let newW = CGFloat(w * adjScaleX), newH = CGFloat(h * adjScaleY)
        let upOffset = CGFloat(adjScaleY <= 1 ? PanMetrics.upOffsetFactor * (1 - adjScaleY) : 0)
        let newCenterY = resting.midY + CGFloat(0.5 * h * (1 - adjScaleY)) + upOffset
        let rawFrame = CGRect(x: resting.midX - newW / 2, y: newCenterY - newH / 2, width: newW, height: newH)
        let frame = rawFrame.union(sensor)

        // sub_1001fb39c: content transition progress on horizontal shrink only.
        let shrinkRoom = w - min(minCoverW, w)
        let progress = shrinkRoom > 0 ? min(max((w - Double(newW)) / shrinkRoom, 0), 1) : 0
        let dir: PanDirection = dx == 0 ? .none : (dx < 0 ? .collapse : .expand)
        return PrimaryResult(frame: frame, contentTransitionProgress: progress, direction: dir)
    }

    static func adjunct(resting: CGRect, deltaX: Double) -> CGRect {
        let w = Double(resting.width)
        guard w > 0 else { return resting }
        let scaleGain = deltaX < 0 ? PanMetrics.recombineXScaleCompress : PanMetrics.recombineXScaleStretch
        let limit = deltaX < 0 ? PanMetrics.recombineXRubberbandingCompress : PanMetrics.recombineXRubberbandingStretch
        let rawScale = (w + deltaX * scaleGain) / w
        let adjScale = 1 + PanMetrics.rubberBand(limit: limit, value: rawScale - 1)
        return CGRect(x: resting.minX, y: resting.minY, width: CGFloat(w * adjScale), height: resting.height)
    }
}

/// CenterHUD display style (MenuBarAgent sub_100202c90): 0 hardware aperture, 1 emulated software CenterHUD, 2 none (menu bar).
enum DisplayStyle: Int, Equatable {
    case hardware = 0
    case emulated = 1
    case none = 2
}

/// Display properties evaluated by DisplayComponent / sub_100202c90.
struct DisplayDescriptor: Equatable {
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let scale: CGFloat
    let millimeters: CGSize
    let isMain: Bool
    let hasHardwareAperture: Bool
    let hardwareEnabled: Bool
    let hardwareMaximumCornerRadius: CGFloat?
    let hardwareSensorFrame: CGRect?

    init(displayID: CGDirectDisplayID, frame: CGRect, scale: CGFloat, millimeters: CGSize = .zero,
         isMain: Bool, hasHardwareAperture: Bool = false, hardwareEnabled: Bool = true,
         hardwareMaximumCornerRadius: CGFloat? = nil, hardwareSensorFrame: CGRect? = nil) {
        self.displayID = displayID
        self.frame = frame
        self.scale = scale
        self.millimeters = millimeters
        self.isMain = isMain
        self.hasHardwareAperture = hasHardwareAperture
        self.hardwareEnabled = hardwareEnabled
        self.hardwareMaximumCornerRadius = hardwareMaximumCornerRadius
        self.hardwareSensorFrame = hardwareSensorFrame
    }
}

/// Per-display CenterHUD display metrics (sub_100202814, sub_100202d1c, sub_100202d48).
struct CenterHUDDisplayMetrics: Equatable {
    let style: DisplayStyle
    let displayID: CGDirectDisplayID
    let displayFrame: CGRect
    let availableFrame: CGRect
    let dynamicSensorFrame: CGRect
    let physicalSensorFrame: CGRect
    let defaultMaximumCornerRadius: CGFloat
    let scale: CGFloat
    let millimeters: CGSize

    /// Proposed legacy-query envelope: display-local top-origin points, including the gap above the physical sensor.
    /// Server part construction: 27.3 SkyLight 0x18286fa5c..fab4. Legacy propagation/Retina units need hardware validation.
    var legacyObstructionRect: CGRect? {
        let f = displayFrame, sensor = physicalSensorFrame
        guard style != .none, f.width.isFinite, f.height.isFinite, f.minX.isFinite, f.minY.isFinite,
              sensor.minX.isFinite, sensor.minY.isFinite, sensor.width.isFinite, sensor.height.isFinite,
              !f.isEmpty, !sensor.isEmpty, f.contains(sensor) else { return nil }
        return CGRect(x: sensor.minX - f.minX, y: 0, width: sensor.width, height: f.maxY - sensor.minY)
    }

    var geometry: IslandGeometry {
        IslandGeometry(screen: displayFrame, scale: scale,
                       sensorFrame: dynamicSensorFrame,
                       maximumCornerRadius: defaultMaximumCornerRadius,
                       hasHardwareAperture: style == .hardware)
    }
}

/// DisplayComponent + sub_100202c90 style selector and per-display metrics builder.
enum DisplayComponent {
    static func style(disabled: Bool = false, emulate: Bool, descriptor: DisplayDescriptor) -> DisplayStyle {
        if disabled { return .none }
        if descriptor.hasHardwareAperture { return descriptor.hardwareEnabled ? .hardware : .none }
        if emulate && descriptor.isMain { return .emulated }
        return .none
    }

    static func displayMetrics(disabled: Bool = false, emulate: Bool, descriptor: DisplayDescriptor) -> CenterHUDDisplayMetrics? {
        let s = style(disabled: disabled, emulate: emulate, descriptor: descriptor)
        guard s != .none else { return nil }
        let f = descriptor.frame
        let dynSensor: CGRect
        let radius: CGFloat
        if s == .hardware, let hwSensor = descriptor.hardwareSensorFrame {
            dynSensor = hwSensor
            radius = descriptor.hardwareMaximumCornerRadius ?? K.defaultMaximumCornerRadius
        } else {
            dynSensor = CGRect(x: f.minX + (f.width - K.sensorSize.width) / 2,
                               y: f.maxY - K.sensorTopInset - K.sensorSize.height,
                               width: K.sensorSize.width, height: K.sensorSize.height)
            radius = s == .hardware
                ? (descriptor.hardwareMaximumCornerRadius ?? K.defaultMaximumCornerRadius)
                : K.defaultMaximumCornerRadius
        }
        let phys = CGRect(x: dynSensor.minX + 0.6, y: dynSensor.minY,
                          width: dynSensor.width - 1.2, height: dynSensor.height - 1)
        return CenterHUDDisplayMetrics(style: s, displayID: descriptor.displayID, displayFrame: f, availableFrame: f,
                                       dynamicSensorFrame: dynSensor, physicalSensorFrame: phys,
                                       defaultMaximumCornerRadius: radius, scale: descriptor.scale,
                                       millimeters: descriptor.millimeters)
    }

    static func resolveAll(_ descriptors: [DisplayDescriptor], disabled: Bool = false, emulate: Bool) -> [CenterHUDDisplayMetrics] {
        descriptors.compactMap { displayMetrics(disabled: disabled, emulate: emulate, descriptor: $0) }
    }
}
