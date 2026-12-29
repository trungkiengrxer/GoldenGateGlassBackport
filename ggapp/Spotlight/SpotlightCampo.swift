import AppKit
import Foundation
import ObjectiveC.runtime
import notify
import QuartzCore

/// Verified macOS 27.3 Campo / Siri AI Spotlight geometry, two-platter layout math, spring constants,
/// padded/unpadded frame alignment, and always-dark Campo glass recipes.
/// Constants come from real 27.3 PROLED footage, Apple 2x assets, MenuBarAgent, and SpotlightUIInternal.
struct GGSpotlightMetrics {
    // Docked in Dynamic Island (Mode A): 480 x 90 pt top search pill (34 pt sensor zone + 56 pt search bar), r = 45 pt
    static let dockedWidth: CGFloat = 480.0
    static let dockedCollapsedHeight: CGFloat = 90.0
    static let dockedCornerRadius: CGFloat = 45.0

    // Floating / Detached (Mode B): 520 x 86 pt search pill, r = 43 pt
    static let campoWidth: CGFloat = 520.0
    static let campoCollapsedHeight: CGFloat = 86.0
    static let campoCornerRadius: CGFloat = 43.0

    // Two-platter expanded geometry (accessories.topPadding = 8.0 pt transparent gap + 28 pt results card radius)
    static let expandedCornerRadius: CGFloat = 28.0
    static let platterGap: CGFloat = 8.0
    static let sensorClearance: CGFloat = 34.0
    static let sensorCapWidth: CGFloat = 59.0
    static let edgePadding: CGFloat = 8.0
    static let detachThreshold: CGFloat = 48.0
    // Standalone top-hit / calculator card top inset inside the 28 pt-rounded results platter
    // (26.6 SearchUICollectionViewDataSource overwrites top to selectionBorderWidth=2.0 or 0.0 for above-filter-bar top hits;
    // 16 pt balances the 18 pt horizontal insets and 28 pt concentric outer radius).
    static let aboveFilterTopInsetStandalone: CGFloat = 16.0
    static let aboveFilterTopInsetBelowIndexing: CGFloat = 8.0

    static func aboveFilterTopInset(currentTop: CGFloat, leading: CGFloat, indexingBarVisible: Bool) -> CGFloat {
        let target: CGFloat = indexingBarVisible
            ? aboveFilterTopInsetBelowIndexing
            : min(max(leading, 12.0), aboveFilterTopInsetStandalone)
        return max(currentTop, target)
    }

    // Verified 27.3 CampoSprings
    static let layoutSpringDamping: Double = 0.7
    static let layoutSpringResponse: Double = 0.4
    // Fallback critically damped 1.0/0.34 open morph when SPSpotlightPanel in-window padding is unavailable
    // (when 64 pt horizontal padding is active, GGSpotlightMorphState uses verified 27.3 0.7/0.4 overshoot).
    static let morphOpenLayoutDamping: Double = 1.0
    static let morphOpenLayoutResponse: Double = 0.34
    static let resultsContentFailOpenDelay: TimeInterval = 0.45
    static let opacitySpringDamping: Double = 1.0
    static let opacitySpringResponse: Double = 0.3
    // Verified 27.3 CampoSprings.transitionOpacity (MenuBarAgent.s +0xde0 at 0x1001205ac) & hiddenContentBlurRadius (0x1005fac88)
    static let transitionOpacitySpringDamping: Double = 1.0
    static let transitionOpacitySpringResponse: Double = 0.43
    static let hiddenContentBlurRadius: CGFloat = 20.0
    // Critically damped close morph matching 27.3 dismiss cadence (1.0/0.22; ~0.25 s idle settle, ~0.195 s collision handoff)
    static let morphCloseLayoutDamping: Double = 1.0
    static let morphCloseLayoutResponse: Double = 0.22
    static let morphCloseOpacityDamping: Double = 1.0
    static let morphCloseOpacityResponse: Double = 0.16
    static let morphCloseSettleDelay: TimeInterval = 0.34
    // Verified 27.3 throughInert collision handoff (Springs.transition 0.75/0.3843 crosses collisionProgress 0.9668 at 200 ms)
    static let throughInertCollapseDelay: TimeInterval = 0.195
    static let morphCloseCollisionThreshold: Double = 0.025
    static let floatingCloseFadeDuration: TimeInterval = 0.14
    // shortcut: floating glassGradient calibrated from the real macOS 27.3 Relab photo (CampoUIInternal Mach-O absent).
    static let floatingGlassGradientOpacity: Float = 0.90
    static let floatingGlassGradientHeightFactor: CGFloat = 1.05

    // Verified 27.3 MenuBarAgentSettings.accessories (CenterHUDZoneAccessoryContainerModel)
    static let accessoryHiddenScale: CGFloat = 0.98
    static let accessoryPresentOffsetY: CGFloat = 10.0
    static let accessoryHiddenBlurRadius: CGFloat = 36.0
    static let accessoryDismissBlurRadius: CGFloat = 36.0
    static let accessoryPresentDamping: Double = 0.816
    static let accessoryPresentResponse: Double = 0.38
    static let accessoryPresentFadeDamping: Double = 0.65
    static let accessoryPresentFadeResponse: Double = 0.30
    static let accessoryDismissDamping: Double = 1.0
    static let accessoryDismissResponse: Double = 0.22
    static let accessoryDismissFadeDamping: Double = 1.0
    static let accessoryDismissFadeResponse: Double = 0.19

    /// Converts Apple dampingRatio + response (s) into CASpringAnimation (stiffness, damping) for mass = 1.0.
    static func springParameters(dampingRatio: Double, response: Double) -> (stiffness: CGFloat, damping: CGFloat) {
        let r = max(0.05, response)
        let omega = (2.0 * Double.pi) / r
        return (CGFloat(omega * omega), CGFloat(2.0 * dampingRatio * omega))
    }

    /// Center-anchored start transform (scale 0.98 + 10 pt vertical tuck toward top pill) for 27.3 results present spring.
    static func accessoryStartTransform(size: CGSize, isFlipped: Bool) -> CATransform3D {
        let cx = size.width * 0.5
        let cy = size.height * 0.5
        let s = accessoryHiddenScale
        let dy: CGFloat = isFlipped ? -accessoryPresentOffsetY : accessoryPresentOffsetY
        var t = CATransform3DMakeTranslation(0, dy, 0)
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, s, s, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    // Verified 27.3 CampoGlass dark translucency + CampoGlassComponent.glassGradient (MenuBarAgent.arm64e)
    // Rendered inside SPSpotlightPanel.contentView via native windowPadding (leading/bottom/trailing 64 pt, top 0 docked / 64 floating)
    // so 3*18 + 8 = 62 pt < 64 pt decays cleanly to 0/255 with zero NSWindow clipping and zero separate child window.
    static let glassShadowOpacity: Float = 0.25
    static let glassShadowOffsetY: CGFloat = 8.0
    static let glassShadowRadius: CGFloat = 18.0
    static let glassShadowPadding: CGFloat = 64.0

    /// Asymmetric docked `(0, 64, 64, 64)` avoids shadow bleed onto upper stacked monitors and keeps exact flush top
    /// docking at `sensorRect.maxY`; floating `(64, 64, 64, 64)` provides full 64 pt unclipped shadow headroom on all sides.
    static func windowPadding(docked: Bool) -> NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(
            top: docked ? 0.0 : glassShadowPadding,
            leading: glassShadowPadding,
            bottom: glassShadowPadding,
            trailing: glassShadowPadding
        )
    }
    static let glassFaceAlpha: CGFloat = 0.4
    static let specularAlpha: CGFloat = 0.4
    // Verified 27.3 CampoGlass.specular (MenuBarAgent.s 0x10058faec..0x10058fb9c)
    static let specularKeyHeight: CGFloat = 1.0
    static let specularFillHeight: CGFloat = 1.0
    static let specularFillSpreadDegrees: CGFloat = 120.0
    static let specularEffectOffset: CGFloat = -1.0
    // Verified 27.3 SensorGradient (MenuBarAgent.s 0x1005facc0..0x1005face0, sensorBlendView 0x10007aea0)
    static let sensorBlendBlurRadius: CGFloat = 18.0
    static let sensorBlendDefaultWidthFactor: CGFloat = 0.75
    static let sensorBlendAlphaThresholdStart: CGFloat = 0.0
    static let sensorBlendAlphaThresholdEnd: CGFloat = 0.6
    static let sensorBlendAlphaThresholdAmount: CGFloat = 0.5
    // MenuBarAgentSettings.Campo.glassGradientExtraHeight (0x1005fad00.1, loaded at Campo + 0x3b8 / Settings + 0xcc8)
    static let glassGradientExtraHeight: CGFloat = 38.0
    // MenuBarCore.CampoGlassComponent.glassGradient timing curve (0x1005d84a0: exact cubic-bezier easeInOut)
    static let glassGradientEasing: (CGFloat, CGFloat, CGFloat, CGFloat) = (0.42, 0.0, 0.58, 1.0)

    /// Exact 27.3 CampoGlassComponent.glassGradient height formula (MenuBarAgent.s 0x10007ac00..0x10007ac18):
    /// `2.0 * originY + pillHeight + glassGradientExtraHeight` (38.0 pt).
    static func glassGradientHeight(originY: CGFloat, pillHeight: CGFloat) -> CGFloat {
        2.0 * max(0.0, originY) + max(0.0, pillHeight) + glassGradientExtraHeight
    }

    /// Computes the inert Dynamic Island sensor pill rect in the unpadded host's coordinate space
    /// (top-centered on `topPillRect`, supporting both flipped Y-down NUIContainerStackView and non-flipped Y-up NSView).
    static func morphSensorPillRect(
        in topPillRect: CGRect,
        sensorSize: CGSize,
        isFlipped: Bool
    ) -> CGRect {
        let w = max(16.0, min(sensorSize.width > 1.0 ? sensorSize.width : sensorCapWidth, topPillRect.width))
        let h = max(16.0, min(sensorSize.height > 1.0 ? sensorSize.height : 32.0, topPillRect.height))
        let x = topPillRect.minX + (topPillRect.width - w) * 0.5
        let y = isFlipped ? topPillRect.minY : (topPillRect.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Evaluates exact 27.3 CampoGlassComponent.glassGradient stops: RGBA(0,0,0,1.0) -> RGBA(0,0,0,0.0)
    /// eased by cubic-bezier(0.42, 0.0, 0.58, 1.0) from top (0.0) to bottom (1.0).
    static func glassGradientStops(sampleCount: Int = 9) -> (locations: [CGFloat], alphas: [CGFloat]) {
        let count = max(2, sampleCount)
        let (x1, y1, x2, y2) = glassGradientEasing
        func cubic(_ a: CGFloat, _ b: CGFloat, _ u: CGFloat) -> CGFloat {
            let inv = 1.0 - u
            return 3.0 * inv * inv * u * a + 3.0 * inv * u * u * b + u * u * u
        }
        func solveU(forX x: CGFloat) -> CGFloat {
            var lo: CGFloat = 0.0
            var hi: CGFloat = 1.0
            for _ in 0..<20 {
                let mid = (lo + hi) * 0.5
                if cubic(x1, x2, mid) < x { lo = mid } else { hi = mid }
            }
            return (lo + hi) * 0.5
        }
        var locs: [CGFloat] = []
        var alphas: [CGFloat] = []
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let eased = cubic(y1, y2, solveU(forX: t))
            locs.append(t)
            alphas.append(max(0.0, min(1.0, 1.0 - eased)))
        }
        return (locs, alphas)
    }

    static let nativeSpotlightLevel = NSWindow.Level(rawValue: 23)
    static let dockedSpotlightLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

    struct PlatterLayout: Equatable {
        let isSplit: Bool
        let topPill: CGRect
        let topRadius: CGFloat
        let resultsCard: CGRect?
        let resultsRadius: CGFloat
        let sensorCap: CGRect?
    }

    static func isCollapsed(height: CGFloat) -> Bool {
        height > 0 && height <= 120.0
    }

    static func collapsedWidth(docked: Bool) -> CGFloat {
        docked ? dockedWidth : campoWidth
    }

    static func collapsedHeight(docked: Bool) -> CGFloat {
        docked ? dockedCollapsedHeight : campoCollapsedHeight
    }

    // Browse filters can widen the results window without resizing the search capsule.
    static func searchRect(in bounds: CGRect, docked: Bool, height: CGFloat, isFlipped: Bool) -> CGRect {
        let width = min(bounds.width, collapsedWidth(docked: docked))
        let h = min(bounds.height, height)
        return CGRect(x: bounds.midX - width / 2, y: isFlipped ? bounds.minY : bounds.maxY - h, width: width, height: h)
    }

    static func effectiveCornerRadius(for size: CGSize, docked: Bool = false) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 0 }
        let halfMin = min(size.width, size.height) * 0.5
        if isCollapsed(height: size.height) {
            let cap = docked ? dockedCornerRadius : campoCornerRadius
            return min(halfMin, cap)
        }
        return min(expandedCornerRadius, halfMin)
    }

    /// Computes exact two-platter Campo geometry inside the unpadded container (supports both AppKit Y-up and flipped NUIContainerStackView Y-down).
    /// When collapsed, returns a single capsule pill; when expanded, separates top search pill and bottom results card by 8 pt.
    static func platterLayout(
        unpaddedSize: CGSize,
        docked: Bool,
        navBarHeight: CGFloat? = nil,
        isFlipped: Bool = false
    ) -> PlatterLayout {
        let w = max(0, unpaddedSize.width)
        let h = max(0, unpaddedSize.height)
        let defaultTopH = collapsedHeight(docked: docked)
        // Guard against transient 56 pt SearchNavigationBar height during initial layout of a 90/86 pt collapsed pill.
        let topH = min(h, max(defaultTopH, navBarHeight ?? defaultTopH))
        let topCapRadius = docked ? dockedCornerRadius : campoCornerRadius
        let topR = min(min(w, topH) * 0.5, topCapRadius)
        let capY: CGFloat = isFlipped ? 0 : (h - sensorClearance)
        let capRect: CGRect? = docked && w >= sensorCapWidth && h >= sensorClearance
            ? CGRect(x: (w - sensorCapWidth) * 0.5,
                     y: capY,
                     width: sensorCapWidth,
                     height: sensorClearance)
            : nil

        let split = h > topH + platterGap + 16.0
        let topPill = searchRect(in: CGRect(x: 0, y: 0, width: w, height: h), docked: docked,
                                 height: split ? topH : h, isFlipped: isFlipped)
        guard split else {
            return PlatterLayout(
                isSplit: false,
                topPill: topPill,
                topRadius: min(min(topPill.width, h) * 0.5, topCapRadius),
                resultsCard: nil,
                resultsRadius: expandedCornerRadius,
                sensorCap: capRect
            )
        }

        if isFlipped {
            let resultsY = topPill.maxY + platterGap
            let resultsH = max(0, h - resultsY)
            let resultsCard = CGRect(x: 0, y: resultsY, width: w, height: resultsH)
            return PlatterLayout(
                isSplit: true,
                topPill: topPill,
                topRadius: topR,
                resultsCard: resultsCard,
                resultsRadius: min(expandedCornerRadius, resultsH * 0.5),
                sensorCap: capRect
            )
        }

        let resultsH = max(0, topPill.minY - platterGap)
        let resultsCard = CGRect(x: 0, y: 0, width: w, height: resultsH)
        return PlatterLayout(
            isSplit: true,
            topPill: topPill,
            topRadius: topR,
            resultsCard: resultsCard,
            resultsRadius: min(expandedCornerRadius, resultsH * 0.5),
            sensorCap: capRect
        )
    }

    /// Solid translucent dark Campo glass tint for the expanded results card (always Dark Aqua even in Light Mode; no gradients).
    static func campoGlassTint(reduceTransparency: Bool) -> NSColor {
        if reduceTransparency {
            return NSColor(calibratedWhite: 0.11, alpha: 0.92)
        }
        return NSColor(calibratedWhite: 0.06, alpha: 0.42)
    }

    /// Exact 27.3 CampoGlass.backdrop faceFillColor RGBA(0, 0, 0, 0.4) from MenuBarAgent.arm64e sub_10058fa24.
    static func topPillGlassTint(docked: Bool, reduceTransparency: Bool) -> NSColor {
        _ = docked
        if reduceTransparency {
            return NSColor(calibratedWhite: 0.08, alpha: 0.92)
        }
        return NSColor(calibratedWhite: 0.0, alpha: glassFaceAlpha)
    }

    /// Docked top-center UNPADDED origin in AppKit bottom-left screen coordinates: centers horizontally on sensor.midX
    /// with 8 pt side padding and locks unpadded top edge (maxY) strictly to sensor.maxY across collapse/expand.
    static func dockedOrigin(windowSize: CGSize, sensorRect: CGRect, displayFrame: CGRect) -> CGPoint {
        let minX = displayFrame.minX + edgePadding
        let maxX = max(minX, displayFrame.maxX - edgePadding - windowSize.width)
        let x = min(max(sensorRect.midX - windowSize.width * 0.5, minX), maxX)
        let topY = min(sensorRect.maxY, displayFrame.maxY)
        let y = max(displayFrame.minY + edgePadding, topY - windowSize.height)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// Converts docked unpadded origin into the padded NSWindow origin accounting for 26.6 animationWindowPadding (40 pt).
    static func dockedPaddedOrigin(
        unpaddedSize: CGSize,
        padding: NSDirectionalEdgeInsets,
        sensorRect: CGRect,
        displayFrame: CGRect
    ) -> CGPoint {
        let unpadded = dockedOrigin(windowSize: unpaddedSize, sensorRect: sensorRect, displayFrame: displayFrame)
        return CGPoint(x: unpadded.x - padding.leading, y: unpadded.y - padding.bottom)
    }

    /// Recomputes SPSpotlightPanel._dragOffset at the exact detach threshold so handoff to mouseDragged: has zero jump.
    static func detachedDragOffset(mouseLocation: CGPoint, unpaddedOrigin: CGPoint) -> CGPoint {
        CGPoint(x: mouseLocation.x - unpaddedOrigin.x, y: mouseLocation.y - unpaddedOrigin.y)
    }

    /// Smooth damped rubberband displacement while dragging a docked panel before crossing the 48 pt detach threshold.
    static func rubberbandOffset(dx: CGFloat, dy: CGFloat, threshold: CGFloat = detachThreshold) -> CGSize {
        let dist = hypot(dx, dy)
        guard dist > 0, threshold > 0 else { return .zero }
        let damp = 0.35 / (1.0 + dist / (threshold * 2.0))
        return CGSize(width: dx * damp, height: dy * damp)
    }
}

/// Pure, window-free single-shell geometric morph state machine (`inertPill <-> 480x90`) driven by verified 27.3
/// `CampoSprings.transitionLayout` (`0.7 / 0.4 s`) and `CampoSprings.transitionOpacity` (`1.0 / 0.43 s`).
struct GGSpotlightMorphFrame: Equatable {
    let pillRect: CGRect
    let cornerRadius: CGFloat
    let backingOpacity: Float
    let chromeOpacity: Float
    let contentOpacity: Float
    let contentBlurRadius: CGFloat
}

enum GGSpotlightMorphPhase: Equatable {
    case idleClosed
    case opening
    case open
    case closing
}

struct GGSpotlightMorphState {
    private(set) var phase: GGSpotlightMorphPhase = .idleClosed {
        didSet {
            if !isAnimating || oldValue == .idleClosed || oldValue == .open { heightSpring = layoutSpring }
        }
    }
    private(set) var generation: UInt64 = 0
    // MacIslandCutoutMorph (26C5047e, 0x2663f2c40, 0x2663f30ac): separate width/height curves.
    // The old host has no takeover handoff; keep its single-axis timing paired with it.
    var usesTakeover = false
    // Enabled when SPSpotlightPanel owns 64 pt in-window horizontal/bottom padding so verified 27.3 0.7/0.4
    // open spring overshoot (+4.6% width / +2.7 pt downward height) renders without clipping.
    var allowsOvershoot = false
    private(set) var heightSpring = GGSpring(value: 0, velocity: 0)
    private(set) var layoutSpring = GGSpring(value: 0.0, velocity: 0.0)
    private(set) var opacitySpring = GGSpring(value: 0.0, velocity: 0.0)

    var isAnimating: Bool { phase == .opening || phase == .closing }
    var isOpening: Bool { phase == .opening }
    var isClosing: Bool { phase == .closing }

    /// Starts or retargets open morph; bumps generation to cancel any pending close orderOut while preserving spring velocity.
    @discardableResult
    mutating func beginOpen(reduceMotion: Bool, pullSpeed: Double = 0) -> UInt64 {
        generation &+= 1
        if reduceMotion {
            layoutSpring = GGSpring(value: 1.0, velocity: 0.0)
            opacitySpring = GGSpring(value: 1.0, velocity: 0.0)
            phase = .open
            return generation
        }
        if phase == .idleClosed {
            // Campo 0x2663e1880: a fresh open has one unit left on each axis. 0x2663f328c caps speed at 8.
            // Pointer proxy for touch progress: one docked search height per unit, not a keyboard speed multiplier.
            let speed = usesTakeover && pullSpeed.isFinite ? min(8, max(0, pullSpeed / GGSpotlightMetrics.dockedCollapsedHeight)) : 0
            layoutSpring = GGSpring(value: 0.0, velocity: speed)
            opacitySpring = GGSpring(value: 0.0, velocity: 0.0)
        }
        phase = .opening
        return generation
    }

    /// Starts reverse close morph from current state back into the inert sensor pill; returns generation token for deferred orderOut.
    @discardableResult
    mutating func beginClose(reduceMotion: Bool, pullSpeed: Double = 0) -> UInt64 {
        generation &+= 1
        if reduceMotion {
            layoutSpring = GGSpring(value: 0.0, velocity: 0.0)
            opacitySpring = GGSpring(value: 0.0, velocity: 0.0)
            phase = .idleClosed
            return generation
        }
        if phase == .open || phase == .idleClosed {
            layoutSpring = GGSpring(value: 1.0, velocity: 0.0)
            opacitySpring = GGSpring(value: 1.0, velocity: 0.0)
        }
        phase = .closing
        if usesTakeover, pullSpeed.isFinite, pullSpeed > 0 {
            // 0x2663e1880: relative speed uses each axis's remaining distance. GGSpring stores absolute speed.
            let speed = pullSpeed / GGSpotlightMetrics.dockedCollapsedHeight
            func closingVelocity(_ value: Double) -> Double {
                let remaining = abs(value)
                return remaining > 0.001 ? -min(speed, 8 * remaining) : 0
            }
            layoutSpring.velocity = closingVelocity(layoutSpring.value)
            heightSpring.velocity = closingVelocity(heightSpring.value)
        }
        return generation
    }

    mutating func snapOpen() {
        generation &+= 1
        layoutSpring = GGSpring(value: 1.0, velocity: 0.0)
        opacitySpring = GGSpring(value: 1.0, velocity: 0.0)
        phase = .open
    }

    mutating func resetClosed() {
        generation &+= 1
        layoutSpring = GGSpring(value: 0.0, velocity: 0.0)
        opacitySpring = GGSpring(value: 0.0, velocity: 0.0)
        phase = .idleClosed
    }

    /// Advances layout and opacity springs by `dt` (open: critically damped `1.0/0.34` inside 0-pt window bounds
    /// + 27.3 `1.0/0.43` opacity; close: critically damped `1.0/0.22` & `1.0/0.16`).
    /// When `handoffAtCollision` is true (closing back into an active Live Activity), hands off at 27.3
    /// `throughInert` collision threshold (`lp <= 0.025`, ~195 ms) instead of idling down to 0.006.
    /// Returns true while still animating.
    @discardableResult
    mutating func step(dt: Double, handoffAtCollision: Bool = false) -> Bool {
        guard phase == .opening || phase == .closing else { return false }
        let isOpening = (phase == .opening)
        let target: Double = isOpening ? 1.0 : 0.0
        guard dt.isFinite, dt > 0 else { return true }
        let clampedDt = min(dt, 1.0 / 20.0)
        let openResp = allowsOvershoot ? GGSpotlightMetrics.layoutSpringResponse : GGSpotlightMetrics.morphOpenLayoutResponse
        let openDamp = allowsOvershoot ? GGSpotlightMetrics.layoutSpringDamping : GGSpotlightMetrics.morphOpenLayoutDamping
        let layoutResp = isOpening ? openResp : GGSpotlightMetrics.morphCloseLayoutResponse
        let layoutDamp = isOpening ? openDamp : GGSpotlightMetrics.morphCloseLayoutDamping
        let opResp = isOpening ? GGSpotlightMetrics.transitionOpacitySpringResponse : GGSpotlightMetrics.morphCloseOpacityResponse
        let opDamp = isOpening ? GGSpotlightMetrics.transitionOpacitySpringDamping : GGSpotlightMetrics.morphCloseOpacityDamping

        if usesTakeover {
            let damping = isOpening ? 0.73 : 1.0
            layoutSpring.step(to: target, response: isOpening ? 0.408 : 0.30, damping: damping, dt: clampedDt)
            heightSpring.step(to: target, response: isOpening ? 0.544 : 0.24, damping: damping, dt: clampedDt)
        } else {
            layoutSpring.step(to: target, response: layoutResp, damping: layoutDamp, dt: clampedDt)
            heightSpring = layoutSpring
        }
        opacitySpring.step(to: target, response: opResp, damping: opDamp, dt: clampedDt)

        let done: Bool
        let remaining = max(abs(layoutSpring.value), abs(heightSpring.value))
        if isOpening {
            done = layoutSpring.settled(target: 1.0) && heightSpring.settled(target: 1.0) && opacitySpring.settled(target: 1.0)
        } else if handoffAtCollision {
            done = remaining <= GGSpotlightMetrics.morphCloseCollisionThreshold && opacitySpring.value < 0.02
        } else {
            done = remaining <= 0.006 && opacitySpring.value < 0.015
        }
        if done {
            layoutSpring = GGSpring(value: target, velocity: 0.0)
            opacitySpring = GGSpring(value: target, velocity: 0.0)
            phase = isOpening ? .open : .idleClosed
            return false
        }
        return true
    }

    func frame(
        sensorRect: CGRect,
        fullRect: CGRect,
        fullRadius: CGFloat,
        isFlipped: Bool
    ) -> GGSpotlightMorphFrame {
        // When in-window 64 pt padding is active, allow verified 27.3 0.7/0.4 overshoot (~1.046, capped at 1.12);
        // otherwise hard-clamp to [0, 1] so pillRect never overflows 0-pt padded bounds and shears corners square.
        let maxP: CGFloat = allowsOvershoot ? 1.12 : 1.0
        let lp = max(0.0, min(maxP, CGFloat(layoutSpring.value)))
        let op = max(0.0, min(1.0, opacitySpring.value))
        let sensorR = min(sensorRect.width, sensorRect.height) * 0.5
        let rawW = max(sensorRect.width, sensorRect.width + (fullRect.width - sensorRect.width) * lp)
        let w = allowsOvershoot ? rawW : min(fullRect.width, rawW)
        let hp = max(0.0, min(maxP, CGFloat(heightSpring.value)))
        let rawH = max(sensorRect.height, sensorRect.height + (fullRect.height - sensorRect.height) * hp)
        let h = allowsOvershoot ? rawH : min(fullRect.height, rawH)
        let x = fullRect.midX - w * 0.5
        let y = isFlipped ? fullRect.minY : (fullRect.maxY - h)
        let rawR = sensorR + (fullRadius - sensorR) * min(1.0, hp)
        let r = min(min(w, h) * 0.5, max(sensorR, rawR))
        return GGSpotlightMorphFrame(
            pillRect: CGRect(x: x, y: y, width: w, height: h),
            cornerRadius: r,
            backingOpacity: Float(1.0 - op),
            chromeOpacity: Float(op),
            contentOpacity: Float(op),
            contentBlurRadius: CGFloat(1.0 - op) * GGSpotlightMetrics.hiddenContentBlurRadius
        )
    }
}

/// Pure, window-free docking & drag-to-detach / drag-to-redock state machine for Spotlight Campo.
enum GGSpotlightDockState: Equatable {
    case floating
    case docked(displayID: UInt32)
}

enum GGSpotlightDragAction: Equatable {
    case none
    case rubberband(delta: CGSize)
    case detached
    case floatingDrag(inPreCollapseZone: Bool, inDropZone: Bool)
    case redocked(displayID: UInt32)
}

struct GGSpotlightDragResult: Equatable {
    let action: GGSpotlightDragAction
    let didCollapseForDragIn: Bool

    init(action: GGSpotlightDragAction, didCollapseForDragIn: Bool = false) {
        self.action = action
        self.didCollapseForDragIn = didCollapseForDragIn
    }
}

struct GGSpotlightDragSample {
    private var previous: (CGPoint, CFTimeInterval)?
    private(set) var velocity = CGPoint.zero

    mutating func observe(_ point: CGPoint, at time: CFTimeInterval) {
        if let (origin, last) = previous {
            guard time > last else { return }
            let gain = 0.35 / (time - last)
            velocity.x = 0.65 * velocity.x + (point.x - origin.x) * gain
            velocity.y = 0.65 * velocity.y + (point.y - origin.y) * gain
        }
        previous = (point, time)
    }

    static func relativeVelocity(_ speed: CGFloat, delta: CGFloat) -> Double {
        abs(delta) > 1 ? min(8, max(-8, speed / delta)) : 0
    }
}

struct GGSpotlightDockStateMachine {
    var canPreview: Bool { !dragStartedDocked }
    private(set) var state: GGSpotlightDockState = .floating
    private(set) var userDetached = false
    private(set) var isDragging = false
    private(set) var didCollapseForDragIn = false

    private var dragStartMouse: CGPoint = .zero
    private var dragStartOrigin: CGPoint = .zero
    private var dragStartedDocked = false
    private var dockedDisplayID: UInt32 = 0

    var isDocked: Bool {
        if case .docked = state { return true }
        return false
    }

    private static func rectHitsRegion(_ rect: CGRect, region: CGRect) -> Bool {
        let topAnchor = CGPoint(x: rect.midX, y: rect.maxY)
        let topPillH = min(rect.height, GGSpotlightMetrics.campoCollapsedHeight)
        let topPillCenter = CGPoint(x: rect.midX, y: rect.maxY - topPillH * 0.5)
        return region.contains(topAnchor) || region.contains(topPillCenter)
    }

    mutating func prepareInvoke(
        dockEnabled: Bool,
        islandAvailable: Bool,
        displayID: UInt32,
        resetPosition: Bool
    ) -> GGSpotlightDockState {
        isDragging = false
        dragStartedDocked = false
        didCollapseForDragIn = false
        if resetPosition { userDetached = false }
        guard dockEnabled, islandAvailable, !userDetached else {
            state = .floating
            return state
        }
        state = .docked(displayID: displayID)
        dockedDisplayID = displayID
        return state
    }

    mutating func beginDrag(at mouseLocation: CGPoint, windowOrigin: CGPoint) {
        isDragging = true
        didCollapseForDragIn = false
        dragStartMouse = mouseLocation
        dragStartOrigin = windowOrigin
        if case let .docked(id) = state {
            dragStartedDocked = true
            dockedDisplayID = id
        } else {
            dragStartedDocked = false
        }
    }

    mutating func updateDrag(
        to mouseLocation: CGPoint,
        windowSize: CGSize,
        dropRegion: CGRect?
    ) -> GGSpotlightDragResult {
        guard isDragging else { return GGSpotlightDragResult(action: .none) }
        let dx = mouseLocation.x - dragStartMouse.x
        let dy = mouseLocation.y - dragStartMouse.y

        if dragStartedDocked, case .docked = state {
            // Only downward or horizontal movement pulls Spotlight away from the top Dynamic Island;
            // upward movement into the sensor (e.g. pull-up to close) must never detach or set userDetached.
            let detachDy = min(0, dy)
            if hypot(dx, detachDy) >= GGSpotlightMetrics.detachThreshold {
                state = .floating
                userDetached = true
                return GGSpotlightDragResult(action: .detached)
            }
            let delta = GGSpotlightMetrics.rubberbandOffset(dx: dx, dy: detachDy)
            return GGSpotlightDragResult(action: .rubberband(delta: delta))
        }

        let projected = CGRect(
            x: dragStartOrigin.x + dx,
            y: dragStartOrigin.y + dy,
            width: windowSize.width,
            height: windowSize.height
        )
        let inPreCollapse: Bool
        let inDrop: Bool
        if let dropRegion {
            let preCollapse = GGSpotlightWire.preCollapseRegion(for: dropRegion)
            inPreCollapse = Self.rectHitsRegion(projected, region: preCollapse)
            inDrop = Self.rectHitsRegion(projected, region: dropRegion)
        } else {
            inPreCollapse = false
            inDrop = false
        }
        // Two-stage 27.3 MenuBarClient (0x29e1d9f28..0x29e1d9f88): trigger early drag-in collapse upon entering
        // the -160 pt preCollapseRegion while approaching the Dynamic Island before release.
        if dragStartedDocked && inDrop {
            // A floating sample back in the drop zone, not the detach event itself, re-arms docking.
            dragStartedDocked = false
        }
        if !dragStartedDocked && inPreCollapse && !didCollapseForDragIn {
            didCollapseForDragIn = true
        }
        return GGSpotlightDragResult(
            action: .floatingDrag(inPreCollapseZone: inPreCollapse, inDropZone: inDrop),
            didCollapseForDragIn: didCollapseForDragIn
        )
    }

    mutating func endDrag(
        windowFrame: CGRect,
        dropRegion: CGRect?,
        displayID: UInt32,
        takeoverProximity: CGFloat? = nil
    ) -> GGSpotlightDragResult {
        guard isDragging else { return GGSpotlightDragResult(action: .none) }
        isDragging = false
        let wasDockedStart = dragStartedDocked
        let wasCollapsedForDragIn = didCollapseForDragIn
        dragStartedDocked = false
        didCollapseForDragIn = false

        if case .docked = state {
            return GGSpotlightDragResult(action: .redocked(displayID: dockedDisplayID))
        }

        if !wasDockedStart, let dropRegion {
            if takeoverProximity.map({ $0 >= 0.5 }) ?? Self.rectHitsRegion(windowFrame, region: dropRegion) {
                state = .docked(displayID: displayID)
                dockedDisplayID = displayID
                userDetached = false
                return GGSpotlightDragResult(action: .redocked(displayID: displayID), didCollapseForDragIn: wasCollapsedForDragIn)
            }
        }
        return GGSpotlightDragResult(action: .none, didCollapseForDragIn: wasCollapsedForDragIn)
    }

    mutating func cancelDrag() {
        isDragging = false
        dragStartedDocked = false
        didCollapseForDragIn = false
    }
}

/// Abstraction over ObjC runtime introspection so contract validation is unit-testable without swizzling.
struct GGSpotlightContractLookup {
    let hasClass: (String) -> Bool
    let encoding: (_ className: String, _ selector: String, _ isClassMethod: Bool) -> String?

    static func runtime() -> GGSpotlightContractLookup {
        GGSpotlightContractLookup(
            hasClass: { NSClassFromString($0) != nil },
            encoding: { className, selector, isClassMethod in
                guard let cls: AnyClass = NSClassFromString(className) else { return nil }
                let sel = sel_registerName(selector)
                let method = isClassMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel)
                guard let method, let raw = method_getTypeEncoding(method) else { return nil }
                return String(cString: raw)
            }
        )
    }
}

/// Fail-closed runtime contract validator for 26.6 Spotlight.app x86_64 classes and ObjC encodings.
enum GGSpotlightContracts {
    private struct Requirement {
        let className: String
        let selector: String
        let isClassMethod: Bool
        let encoding: String
    }

    private static let required: [Requirement] = [
        Requirement(className: "SPSpotlightPanel", selector: "configureAppearanceAndBehavior", isClassMethod: false, encoding: "v16@0:8"),
        Requirement(className: "SPSpotlightPanel", selector: "setFrame:display:animate:", isClassMethod: false, encoding: "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16c48c52"),
        Requirement(className: "SPSpotlightPanel", selector: "setFrameOrigin:", isClassMethod: false, encoding: "v32@0:8{CGPoint=dd}16"),
        Requirement(className: "SPSpotlightPanel", selector: "setMinSize:", isClassMethod: false, encoding: "v32@0:8{CGSize=dd}16"),
        Requirement(className: "SPSpotlightPanel", selector: "setMaxSize:", isClassMethod: false, encoding: "v32@0:8{CGSize=dd}16"),
        Requirement(className: "SPSpotlightPanel", selector: "setLevel:", isClassMethod: false, encoding: "v24@0:8q16"),
        Requirement(className: "SPSpotlightPanel", selector: "setAlphaValue:", isClassMethod: false, encoding: "v24@0:8d16"),
        Requirement(className: "SPSpotlightPanel", selector: "orderOut:", isClassMethod: false, encoding: "v24@0:8@16"),
        Requirement(className: "SPSpotlightPanel", selector: "close", isClassMethod: false, encoding: "v16@0:8"),
        Requirement(className: "SPSpotlightPanel", selector: "setFrame:display:", isClassMethod: false, encoding: "v52@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16c48"),
        Requirement(className: "SPSpotlightPanel", selector: "defaultPositionOriginForWindowSize:screen:", isClassMethod: false, encoding: "{CGPoint=dd}40@0:8{CGSize=dd}16@32"),
        Requirement(className: "SPSpotlightPanel", selector: "constrainFrameRect:toScreen:", isClassMethod: false, encoding: "{CGRect={CGPoint=dd}{CGSize=dd}}56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48"),
        Requirement(className: "SPSpotlightPanel", selector: "unpaddedFrameWithFrame:", isClassMethod: false, encoding: "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"),
        Requirement(className: "SPSpotlightPanel", selector: "paddedFrameWithFrame:", isClassMethod: false, encoding: "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"),
        Requirement(className: "SPSpotlightPanel", selector: "setDragOffset:", isClassMethod: false, encoding: "v32@0:8{CGPoint=dd}16"),
        Requirement(className: "SPSpotlightPanel", selector: "setShouldCenter:", isClassMethod: false, encoding: "v20@0:8c16"),
        Requirement(className: "SPSpotlightPanel", selector: "mouseDown:", isClassMethod: false, encoding: "v24@0:8@16"),
        Requirement(className: "SPSpotlightPanel", selector: "mouseDragged:", isClassMethod: false, encoding: "v24@0:8@16"),
        Requirement(className: "SPSpotlightPanel", selector: "mouseUp:", isClassMethod: false, encoding: "v24@0:8@16"),
        Requirement(className: "_TtC17SpotlightAppMacOS20MainWindowController", selector: "invokeSpotlightWithResetPosition:reason:animated:completion:", isClassMethod: false, encoding: "v40@0:8c16Q20c28@?32"),
        Requirement(className: "_TtC17SpotlightAppMacOS20MainWindowController", selector: "dismissSpotlightWithAnimated:completion:", isClassMethod: false, encoding: "v28@0:8c16@?20"),
        Requirement(className: "_TtC17SpotlightAppMacOS20MainWindowController", selector: "spotlightPanel", isClassMethod: false, encoding: "@16@0:8"),
        Requirement(className: "_TtC17SpotlightAppMacOS15SearchConstants", selector: "heightCollapsed", isClassMethod: true, encoding: "d16@0:8"),
        Requirement(className: "_TtC17SpotlightAppMacOS15SearchConstants", selector: "windowCornerRadius", isClassMethod: true, encoding: "d16@0:8"),
        Requirement(className: "_TtC17SpotlightAppMacOS15SearchConstants", selector: "standardWindowWidth", isClassMethod: true, encoding: "d16@0:8"),
        Requirement(className: "_TtC17SpotlightAppMacOS15SearchConstants", selector: "separatorHeight", isClassMethod: true, encoding: "d16@0:8"),
    ]

    static func validate(lookup: GGSpotlightContractLookup) -> String? {
        var checkedClasses = Set<String>()
        for req in required {
            if !checkedClasses.contains(req.className) {
                if !lookup.hasClass(req.className) {
                    return "missing class \(req.className)"
                }
                checkedClasses.insert(req.className)
            }
            let actual = lookup.encoding(req.className, req.selector, req.isClassMethod)
            if actual != req.encoding {
                let kind = req.isClassMethod ? "+" : "-"
                return "\(req.className) \(kind)\(req.selector) expected \(req.encoding), got \(actual ?? "missing")"
            }
        }
        return nil
    }

    static func validateToggleDelegate(lookup: GGSpotlightContractLookup = .runtime()) -> Bool {
        lookup.hasClass("SPAppDelegate")
            && lookup.encoding("SPAppDelegate", "toggleSpotlightForScreen:", false) == "v24@0:8@16"
    }

    static func validateDeactivateDelegate(lookup: GGSpotlightContractLookup = .runtime()) -> Bool {
        lookup.hasClass("SPAppDelegate")
            && lookup.encoding("SPAppDelegate", "deactivate", false) == "v16@0:8"
    }

    static func validateDismissWithReasonDelegate(lookup: GGSpotlightContractLookup = .runtime()) -> Bool {
        lookup.hasClass("SPAppDelegate")
            && lookup.encoding("SPAppDelegate", "dismissSpotlightWithReason:animated:completion:", false) == "v36@0:8q16c24@?28"
    }

    static func validatePrepareForScreenDelegate(lookup: GGSpotlightContractLookup = .runtime()) -> Bool {
        lookup.hasClass("SPAppDelegate")
            && lookup.encoding("SPAppDelegate", "prepareForScreen:", false) == "v24@0:8@16"
    }

    static func validateWindowPadding(lookup: GGSpotlightContractLookup = .runtime()) -> Bool {
        lookup.hasClass("SPSpotlightPanel")
            && lookup.encoding("SPSpotlightPanel", "windowPadding", false) == "{NSDirectionalEdgeInsets=dddd}16@0:8"
            && lookup.encoding("SPSpotlightPanel", "setWindowPadding:", false) == "v48@0:8{NSDirectionalEdgeInsets=dddd}16"
            && lookup.encoding("SPSpotlightPanel", "allowedPaddingForProposedPadding:", false) == "{NSDirectionalEdgeInsets=dddd}48@0:8{NSDirectionalEdgeInsets=dddd}16"
            && lookup.encoding("SPSpotlightPanel", "unpaddedFrameWithFrame:", false) == "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"
            && lookup.encoding("SPSpotlightPanel", "paddedFrameWithFrame:", false) == "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"
    }

    static func validateResultsPreferredSize(lookup: GGSpotlightContractLookup = .runtime()) -> Bool {
        lookup.hasClass("_TtC17SpotlightAppMacOS20SearchViewController")
            && lookup.encoding("_TtC17SpotlightAppMacOS20SearchViewController",
                               "resultsViewController:preferredContentSizeDidChange:animated:",
                               false) == "v44@0:8@16{CGSize=dd}24c40"
    }
}

/// Non-interactive solid black top camera-sensor cap matching the Dynamic Island bezel when docked (hidden when floating).
private final class GGSpotlightSensorCapView: NSView {
    static let viewIdentifier = NSUserInterfaceItemIdentifier("GGSpotlightSensorCap")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.viewIdentifier
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        update(frame: frameRect, docked: false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(frame: CGRect, docked: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        self.isHidden = !docked
        if let layer {
            layer.backgroundColor = NSColor.black.cgColor
            layer.cornerCurve = .continuous
            layer.cornerRadius = min(frame.width, frame.height) * 0.5
            layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner,
                .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
            ]
        }
        CATransaction.commit()
    }
}

/// Non-interactive solid black morph backing pill inside the docked top pill during open (`1 -> 0`) and close (`0 -> 1`).
/// Ensures at `t = 0` open and `t = 1` close the `59 x 32` pill is 100% solid black matching `IslandPanel` underneath.
private final class GGSpotlightMorphBackingView: NSView {
    static let viewIdentifier = NSUserInterfaceItemIdentifier("GGSpotlightMorphBacking")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.viewIdentifier
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        update(frame: frameRect, cornerRadius: min(frameRect.width, frameRect.height) * 0.5, opacity: 0.0)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(frame: CGRect, cornerRadius: CGFloat, opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        let clamped = max(0.0, min(1.0, opacity))
        self.isHidden = clamped <= 0.001
        if let layer {
            layer.backgroundColor = NSColor.black.cgColor
            layer.cornerCurve = .continuous
            layer.cornerRadius = cornerRadius
            layer.opacity = clamped
        }
        CATransaction.commit()
    }
}

/// Non-interactive view hosting Apple's macOS 27.3 CampoGlassComponent.glassGradient
/// (RGBA(0,0,0,1)->RGBA(0,0,0,0), easeInOut(0.42,0,0.58,1), height = 2*originY + pillHeight + 38 pt clipped to capsule radius).
/// Placed directly above GGSpotlightTopPlatter and below GGSpotlightSensorBlend / SearchNavigationBar / GGSpotlightSpecularRim.
private final class GGSpotlightGlassGradientView: NSView {
    static let viewIdentifier = NSUserInterfaceItemIdentifier("GGSpotlightTopGlassGradient")
    private let gradientLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.viewIdentifier
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        configureGradient()
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func configureGradient() {
        guard let root = layer else { return }
        root.masksToBounds = true
        root.cornerCurve = .continuous

        let stops = GGSpotlightMetrics.glassGradientStops()
        gradientLayer.colors = stops.alphas.map { NSColor(calibratedWhite: 0.0, alpha: $0).cgColor }
        gradientLayer.locations = stops.locations.map { NSNumber(value: Double($0)) }
        // Standard non-flipped CALayer: (0.5, 1.0) is visual TOP (solid black 1.0), (0.5, 0.0) is visual BOTTOM (clear 0.0).
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.needsDisplayOnBoundsChange = true
        if gradientLayer.superlayer !== root {
            root.addSublayer(gradientLayer)
        }
    }

    func update(frame: CGRect, cornerRadius: CGFloat, docked: Bool, hidden: Bool, topOriginY: CGFloat = 0.0) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Exact pill bounds (no 1.5 pt inset workaround): GGSpotlightSpecularRimView sits ABOVE glassGradient in 27.3 z-order.
        self.frame = frame
        self.isHidden = hidden
        if let root = layer {
            root.cornerRadius = cornerRadius
            root.cornerCurve = .continuous
            root.masksToBounds = true
            if docked {
                // Docked in Dynamic Island: exact 27.3 CampoGlassComponent.glassGradient height
                // `2 * originY + frame.height + 38.0` (MenuBarAgent.s 0x10007ac00), opacity 1.0.
                let gradH = GGSpotlightMetrics.glassGradientHeight(originY: topOriginY, pillHeight: frame.height)
                gradientLayer.opacity = 1.0
                gradientLayer.frame = CGRect(x: 0, y: frame.height - gradH, width: frame.width, height: gradH)
            } else {
                // shortcut: calibrated from the real macOS 27.3 Relab floating photo because CampoUIInternal Mach-O is absent.
                // Deep charcoal upper half for crisp white text contrast fading via easeInOut to smoky translucent bottom glass.
                let gradH = (frame.height * GGSpotlightMetrics.floatingGlassGradientHeightFactor).rounded()
                gradientLayer.opacity = GGSpotlightMetrics.floatingGlassGradientOpacity
                gradientLayer.frame = CGRect(x: 0, y: frame.height - gradH, width: frame.width, height: gradH)
            }
            if gradientLayer.superlayer !== root {
                root.addSublayer(gradientLayer)
            }
        }
        CATransaction.commit()
    }
}

/// Non-interactive soft radial SensorGradient blend view when docked (matching 27.3 `sensorBlendView` 0x10007aea0:
/// `defaultWidthFactor = 0.75`, `blurRadius = 18.0`, soft fade around top-center sensor without any hard opaque sticker oval).
private final class GGSpotlightSensorBlendView: NSView {
    static let viewIdentifier = NSUserInterfaceItemIdentifier("GGSpotlightSensorBlend")
    private let radialLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.viewIdentifier
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        configureLayer()
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func configureLayer() {
        guard let root = layer else { return }
        root.masksToBounds = true
        root.cornerCurve = .continuous
        radialLayer.type = .radial
        // Non-flipped CALayer: (0.5, 1.0) is visual top-center right under the camera sensor; fades radially downward/outward.
        radialLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        radialLayer.endPoint = CGPoint(x: 1.0, y: 0.0)
        radialLayer.colors = [
            NSColor(calibratedWhite: 0.0, alpha: 0.50).cgColor,
            NSColor(calibratedWhite: 0.0, alpha: 0.22).cgColor,
            NSColor(calibratedWhite: 0.0, alpha: 0.05).cgColor,
            NSColor(calibratedWhite: 0.0, alpha: 0.0).cgColor,
        ]
        radialLayer.locations = [0.0, 0.42, 0.76, 1.0]
        radialLayer.needsDisplayOnBoundsChange = true
        if radialLayer.superlayer !== root {
            root.addSublayer(radialLayer)
        }
    }

    func update(frame: CGRect, cornerRadius: CGFloat, docked: Bool, hidden: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        self.isHidden = hidden || !docked
        if let root = layer {
            root.cornerRadius = cornerRadius
            root.cornerCurve = .continuous
            root.masksToBounds = true
            let blendW = (frame.width * GGSpotlightMetrics.sensorBlendDefaultWidthFactor).rounded()
            let blendH = min(frame.height, GGSpotlightMetrics.sensorClearance + GGSpotlightMetrics.sensorBlendBlurRadius)
            radialLayer.frame = CGRect(
                x: (frame.width - blendW) * 0.5,
                y: frame.height - blendH,
                width: blendW,
                height: blendH
            )
            if radialLayer.superlayer !== root {
                root.addSublayer(radialLayer)
            }
        }
        CATransaction.commit()
    }
}

/// Non-interactive dedicated specular rim view matching macOS 27.3 `CampoGlass.specular` (`0x10058faec`) z-order:
/// sits ABOVE `GGSpotlightTopGlassGradient`, `GGSpotlightSensorBlend`, and search bar content (`specularSDF` layer).
/// Renders top key (`height = 1.0`, `angle = 0`, white `alpha = 0.4`) + wide bottom fill (`height = 1.0`, `angle = 180 deg`,
/// `120 deg` spread, white `alpha = 0.4`, `effectOffset = -1.0`) on a crisp capsule `CAShapeLayer` mask.
private final class GGSpotlightSpecularRimView: NSView {
    static let viewIdentifier = NSUserInterfaceItemIdentifier("GGSpotlightSpecularRim")
    private let gradientLayer = CAGradientLayer()
    private let rimMaskLayer = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.viewIdentifier
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        configureRim()
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func configureRim() {
        guard let root = layer else { return }
        root.masksToBounds = false
        let a = GGSpotlightMetrics.specularAlpha
        // Non-flipped CALayer: (0.5, 1.0) is visual TOP (sharp key at angle=0), (0.5, 0.0) is visual BOTTOM (120 deg fill).
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.colors = [
            NSColor(calibratedWhite: 1.0, alpha: a).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: a * 0.35).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: a * 0.15).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: a * 0.40).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: a * 0.80).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: a).cgColor,
        ]
        gradientLayer.locations = [0.0, 0.14, 0.46, 0.72, 0.88, 1.0]
        gradientLayer.needsDisplayOnBoundsChange = true

        rimMaskLayer.fillColor = nil
        rimMaskLayer.strokeColor = NSColor.white.cgColor
        rimMaskLayer.lineWidth = GGSpotlightMetrics.specularKeyHeight
        gradientLayer.mask = rimMaskLayer

        if gradientLayer.superlayer !== root {
            root.addSublayer(gradientLayer)
        }
    }

    func update(frame: CGRect, cornerRadius: CGFloat, reduceTransparency: Bool, hidden: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        self.isHidden = hidden
        if let root = layer {
            let bounds = CGRect(origin: .zero, size: frame.size)
            let inset = abs(GGSpotlightMetrics.specularEffectOffset)
            let pathRect = (bounds.width > inset * 2 && bounds.height > inset * 2)
                ? bounds.insetBy(dx: inset, dy: inset)
                : bounds
            let r = min(min(pathRect.width, pathRect.height) * 0.5, max(0, cornerRadius - inset))
            gradientLayer.frame = bounds
            gradientLayer.opacity = reduceTransparency ? 0.65 : 1.0
            rimMaskLayer.frame = bounds
            rimMaskLayer.lineWidth = GGSpotlightMetrics.specularKeyHeight
            rimMaskLayer.path = CGPath(roundedRect: pathRect, cornerWidth: r, cornerHeight: r, transform: nil)
            gradientLayer.mask = rimMaskLayer
            if gradientLayer.superlayer !== root {
                root.addSublayer(gradientLayer)
            }
        }
        CATransaction.commit()
    }
}

/// Non-interactive outer drop shadow view hosted directly inside `SPSpotlightPanel.contentView` below the hosting view
/// (using native `SPSpotlightPanel.windowPadding` of `64 pt` on padded sides) so the soft 27.3 shadow never clips and
/// moves/scales/fades atomically with the panel without any separate child `NSWindow`.
final class GGSpotlightShadowView: NSView {
    static let topIdentifier = NSUserInterfaceItemIdentifier("GGSpotlightTopShadow")
    static let resultsIdentifier = NSUserInterfaceItemIdentifier("GGSpotlightResultsShadow")

    private let shadowLayer = CALayer()
    private let cutoutMaskLayer = CAShapeLayer()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        configureShadow()
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func configureShadow() {
        guard let root = layer else { return }
        root.masksToBounds = false
        shadowLayer.masksToBounds = false
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = GGSpotlightMetrics.glassShadowOpacity
        // Non-flipped CALayer: negative Y shifts shadow visually downward by 8.0 pt (matching 27.3 effectOffset = 8.0).
        shadowLayer.shadowOffset = CGSize(width: 0, height: -GGSpotlightMetrics.glassShadowOffsetY)
        shadowLayer.shadowRadius = GGSpotlightMetrics.glassShadowRadius
        cutoutMaskLayer.fillRule = .evenOdd
        cutoutMaskLayer.fillColor = NSColor.white.cgColor
        root.mask = cutoutMaskLayer
        if shadowLayer.superlayer !== root {
            root.addSublayer(shadowLayer)
        }
    }

    func update(targetFrame: CGRect, cornerRadius: CGFloat, hidden: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let pad = GGSpotlightMetrics.glassShadowPadding
        let expanded = targetFrame.insetBy(dx: -pad, dy: -pad)
        self.frame = expanded
        self.isHidden = hidden
        if let root = layer {
            root.masksToBounds = false
            let bounds = CGRect(origin: .zero, size: expanded.size)
            let pillRect = CGRect(x: pad, y: pad, width: targetFrame.width, height: targetFrame.height)
            let r = min(min(pillRect.width, pillRect.height) * 0.5, max(0, cornerRadius))
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: r, cornerHeight: r, transform: nil)

            shadowLayer.frame = bounds
            shadowLayer.masksToBounds = false
            shadowLayer.shadowColor = NSColor.black.cgColor
            shadowLayer.shadowOpacity = GGSpotlightMetrics.glassShadowOpacity
            shadowLayer.shadowOffset = CGSize(width: 0, height: -GGSpotlightMetrics.glassShadowOffsetY)
            shadowLayer.shadowRadius = GGSpotlightMetrics.glassShadowRadius
            shadowLayer.shadowPath = pillPath

            let cutout = CGMutablePath()
            cutout.addRect(bounds.insetBy(dx: -24.0, dy: -24.0))
            cutout.addPath(pillPath)
            cutoutMaskLayer.frame = bounds
            cutoutMaskLayer.fillRule = .evenOdd
            cutoutMaskLayer.fillColor = NSColor.white.cgColor
            cutoutMaskLayer.path = cutout
            root.mask = cutoutMaskLayer

            if shadowLayer.superlayer !== root {
                root.addSublayer(shadowLayer)
            }
        }
        CATransaction.commit()
    }
}

/// Dynamically resolved SkyLight/CoreGraphics window event-shape mask (`SLSSetWindowEventShape` + `CGSNewRegionWithRectList`)
/// restricting pointer hit-testing strictly to `[topPill]` or `[topPill, resultsCard]` so 64 pt in-window shadow halo pixels
/// (`alpha ~0.12..0.17`) and the 8 pt transparent gap never swallow outside clicks.
final class GGSpotlightEventShape {
    private typealias MainCIDFn = @convention(c) () -> UInt32
    private typealias NewRegionListFn = @convention(c) (UnsafePointer<CGRect>, UInt32, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
    private typealias ReleaseRegionFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    private typealias SetEventShapeFn = @convention(c) (UInt32, UInt32, UnsafeMutableRawPointer?) -> Int32

    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let slsMainConnectionID: MainCIDFn? = dlsym(rtldDefault, "SLSMainConnectionID").map { unsafeBitCast($0, to: MainCIDFn.self) }
    private static let cgsNewRegionWithRectList: NewRegionListFn? = dlsym(rtldDefault, "CGSNewRegionWithRectList").map { unsafeBitCast($0, to: NewRegionListFn.self) }
    private static let cgsReleaseRegion: ReleaseRegionFn? = dlsym(rtldDefault, "CGSReleaseRegion").map { unsafeBitCast($0, to: ReleaseRegionFn.self) }
    private static let slsSetWindowEventShape: SetEventShapeFn? = dlsym(rtldDefault, "SLSSetWindowEventShape").map { unsafeBitCast($0, to: SetEventShapeFn.self) }

    static var runtimeSymbolsAvailable: Bool {
        slsMainConnectionID != nil
            && cgsNewRegionWithRectList != nil
            && cgsReleaseRegion != nil
            && slsSetWindowEventShape != nil
    }

    var symbolsAvailableOverride: Bool?
    var applyOverride: ((NSWindow?, [CGRect]?) -> Void)?

    var isAvailable: Bool {
        symbolsAvailableOverride ?? Self.runtimeSymbolsAvailable
    }

    private(set) var lastAppliedTopDownRects: [CGRect] = []
    private var lastWindowNumber: Int = 0
    private var hasActiveShape = false

    /// Empirically verified on macOS 26.6 WindowServer: `SLSSetWindowEventShape` / `CGSNewRegionWithRectList`
    /// uses top-down window-local coordinates (`y = 0` at top edge of `NSWindow`, `y = windowHeight` at bottom edge).
    static func skyLightTopDownRects(fromAppKitWindowRects rects: [CGRect], windowHeight: CGFloat) -> [CGRect] {
        guard windowHeight > 0 else { return [] }
        return rects.compactMap { r in
            guard r.width > 0.5, r.height > 0.5 else { return nil }
            let minX = r.minX.rounded(.down)
            let maxX = r.maxX.rounded(.up)
            let topY = max(0.0, (windowHeight - r.maxY).rounded(.down))
            let botY = min(windowHeight, (windowHeight - r.minY).rounded(.up))
            let width = max(0.0, maxX - minX)
            let height = max(0.0, botY - topY)
            guard width > 0.5, height > 0.5 else { return nil }
            return CGRect(x: minX, y: topY, width: width, height: height)
        }
    }

    @discardableResult
    func update(panel: NSWindow, appKitWindowRects: [CGRect]) -> Bool {
        guard isAvailable else { return false }
        let topDown = Self.skyLightTopDownRects(fromAppKitWindowRects: appKitWindowRects, windowHeight: panel.frame.height)
        guard !topDown.isEmpty else {
            reset(panel: panel)
            return false
        }
        if let override = applyOverride {
            if hasActiveShape && lastAppliedTopDownRects == topDown && lastWindowNumber == panel.windowNumber {
                return true
            }
            lastAppliedTopDownRects = topDown
            lastWindowNumber = panel.windowNumber
            hasActiveShape = true
            override(panel, topDown)
            return true
        }
        let wid = panel.windowNumber
        guard wid > 0 else { return false }
        if hasActiveShape && lastWindowNumber == wid && lastAppliedTopDownRects == topDown {
            return true
        }
        guard let mainCID = Self.slsMainConnectionID,
              let newRegion = Self.cgsNewRegionWithRectList,
              let releaseRegion = Self.cgsReleaseRegion,
              let setEventShape = Self.slsSetWindowEventShape else {
            return false
        }
        var region: UnsafeMutableRawPointer?
        let errNew = topDown.withUnsafeBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return -1 }
            return newRegion(base, UInt32(buf.count), &region)
        }
        guard errNew == 0, let reg = region else { return false }
        let errSet = setEventShape(mainCID(), UInt32(wid), reg)
        _ = releaseRegion(reg)
        guard errSet == 0 else { return false }
        lastAppliedTopDownRects = topDown
        lastWindowNumber = wid
        hasActiveShape = true
        return true
    }

    func reset(panel: NSWindow?) {
        let hadShape = hasActiveShape
        lastAppliedTopDownRects = []
        lastWindowNumber = 0
        hasActiveShape = false
        if let override = applyOverride {
            if hadShape { override(panel, nil) }
            return
        }
        guard hadShape, let panel, panel.windowNumber > 0,
              let mainCID = Self.slsMainConnectionID,
              let setEventShape = Self.slsSetWindowEventShape else { return }
        _ = setEventShape(mainCID(), UInt32(panel.windowNumber), nil)
    }
}

/// Manages macOS 27.3 Campo always-dark appearance and native AppKit NSGlassEffectView two-platter rendering
/// strictly inside Spotlight's unpadded container, with in-window `GGSpotlightShadowView` directly inside
/// `SPSpotlightPanel.contentView` (zero separate child `NSWindow`).
final class GGSpotlightPlatterManager: NSObject {
    static let topPlatterID = NSUserInterfaceItemIdentifier("GGSpotlightTopPlatter")
    static let resultsPlatterID = NSUserInterfaceItemIdentifier("GGSpotlightResultsPlatter")

    private static let shadowViewIdentifiers: Set<NSUserInterfaceItemIdentifier> = [
        GGSpotlightShadowView.topIdentifier,
        GGSpotlightShadowView.resultsIdentifier,
    ]
    private static let ownedViewIdentifiers: Set<NSUserInterfaceItemIdentifier> = [
        topPlatterID,
        resultsPlatterID,
        GGSpotlightShadowView.topIdentifier,
        GGSpotlightShadowView.resultsIdentifier,
        GGSpotlightGlassGradientView.viewIdentifier,
        GGSpotlightSensorBlendView.viewIdentifier,
        GGSpotlightSpecularRimView.viewIdentifier,
        GGSpotlightSensorCapView.viewIdentifier,
        GGSpotlightMorphBackingView.viewIdentifier,
    ]

    private static let darkAppearance = NSAppearance(named: .darkAqua)
    private static let hasLegibilityCampoRecipe: Bool = (dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_recipe_campo_kind") != nil)
    private static let selSetCornerRadius = NSSelectorFromString("setCornerRadius:")
    private static let selSetTintColor = NSSelectorFromString("setTintColor:")
    private static let selSetAdaptiveAppearance = NSSelectorFromString("set_adaptiveAppearance:")
    private static let selLayoutMargins = NSSelectorFromString("layoutMargins")
    private static let selSetLayoutMargins = NSSelectorFromString("setLayoutMargins:")
    private static let selSetLayoutMarginsRel = NSSelectorFromString("setLayoutMarginsRelativeArrangement:")
    private static let selSetMinimumLayoutSize = NSSelectorFromString("setMinimumLayoutSize:")
    private static let selSetLayoutSizeWithPriority = NSSelectorFromString("setLayoutSize:withContentPriority:")
    private static let selSetCustomSpacingAfterView = NSSelectorFromString("setCustomSpacing:afterView:")
    private static let selArrangedSubviews = NSSelectorFromString("arrangedSubviews")
    private static let selRemoveArrangedSubview = NSSelectorFromString("removeArrangedSubview:")
    private static let selAddArrangedSubview = NSSelectorFromString("addArrangedSubview:")
    private static let selInsertArrangedSubviewAtIndex = NSSelectorFromString("insertArrangedSubview:atIndex:")
    private static let selHorizontalStackView = NSSelectorFromString("horizontalStackView")
    private static let selStandardTableCellInset = NSSelectorFromString("standardTableCellContentInset")
    private static let blurFilterName = "ggAccessoryBlur"
    private static let blurRadiusKeyPath = "filters.ggAccessoryBlur.inputRadius"
    private static let morphBlurFilterName = "ggMorphContentBlur"

    private weak var panel: NSWindow?
    let eventShape = GGSpotlightEventShape()
    var hasInWindowShadowPadding = false
    var resultsContentFailOpenDelay: TimeInterval = GGSpotlightMetrics.resultsContentFailOpenDelay
    private weak var topShadow: GGSpotlightShadowView?
    private weak var resultsShadow: GGSpotlightShadowView?
    private weak var topPlatter: NSView?
    private weak var topGlassGradient: GGSpotlightGlassGradientView?
    private weak var sensorBlend: GGSpotlightSensorBlendView?
    private weak var specularRim: GGSpotlightSpecularRimView?
    private weak var resultsPlatter: NSView?
    private weak var lastResultsContentView: NSView?
    private weak var trackedIndexingView: NSView?
    private weak var activeIndexingView: NSView?
    private(set) var isIndexingBarVisibleInResults = false
    private weak var lastNavBar: NSView?
    private weak var lastHostView: NSView?
    private weak var sensorCap: GGSpotlightSensorCapView?
    private weak var morphBacking: GGSpotlightMorphBackingView?
    weak var ownerController: GGSpotlightController?
    private var accessibilityObserver: NSObjectProtocol?
    var isAwaitingPanelOrderFront = false
    private var lastSplitState = false
    private var resultsVisible = false
    private var lastIsFlipped = false
    private var isDragInCollapsed = false
    private var resultsAnimToken: UInt64 = 0
    private var lastTopFrame: CGRect = .zero
    private var lastResultsFrame: CGRect = .zero
    private var lastTopWindowRect: CGRect = .zero
    private var lastResultsWindowRect: CGRect = .zero
    private var isRelayingOutHost = false
    private var resultsPendingContentSince: CFTimeInterval?
    private var resultsDidFailOpen = false
    private var resultsFailOpenWorkItem: DispatchWorkItem?
    private weak var observedResultsDocView: NSView?
    private var resultsDocFrameObserver: NSObjectProtocol?

    // Docked single-shell geometric morph state (inertPill <-> 480x90)
    private var morphState = GGSpotlightMorphState()
    private var morphDisplayLink: CADisplayLink?
    private var morphTimer: Timer?
    private var morphLastTick: CFTimeInterval?
    private var morphSensorSize: CGSize = CGSize(width: GGSpotlightMetrics.sensorCapWidth, height: 32.0)
    private var morphInertSize: CGSize = CGSize(width: GGSpotlightMetrics.sensorCapWidth, height: 32.0)
    private var morphFullTopRect: CGRect = .zero
    private var morphFullTopRadius: CGFloat = GGSpotlightMetrics.dockedCornerRadius
    private var morphHostSize: CGSize = .zero
    private var morphDocked = false
    private let morphNavClipMask = CAShapeLayer()
    private var pendingCloseTimer: DispatchWorkItem?
    private var pendingCloseCompletion: (() -> Void)?
    private var morphCloseHandoffAtCollision = false
    private(set) var isWaitingForTakeoverCollapse = false
    private var takeoverCollapseStartTime: CFTimeInterval = 0
    private var pendingOpenCollapseTimer: DispatchWorkItem?
    private(set) var isFloatingClosing = false
    private var floatingCloseToken: UInt64 = 0
    private var floatingCloseWorkItem: DispatchWorkItem?

    // Lightweight in-memory ring for the last close cycle (zero disk I/O during animation; dumped via com.goldengate.spotlight.trace).
    private(set) var lastCloseTrace: [String] = []
    private var closeTraceStart: CFTimeInterval = 0
    private var closeTraceTickCount = 0
    private var closeTraceMaxDtMs: Double = 0
    private var closeTraceMaxCostMs: Double = 0

    var morphGeneration: UInt64 { morphState.generation }
    var isMorphingOpen: Bool { morphState.isOpening }
    var isMorphingClose: Bool { morphState.isClosing }
    var isUsingDisplayLink: Bool { morphDisplayLink != nil }
    var topShadowView: GGSpotlightShadowView? { topShadow }
    var resultsShadowView: GGSpotlightShadowView? { resultsShadow }

    override init() {
        super.init()
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, let panel = self.panel else { return }
            let ctrl = self.ownerController ?? GGSpotlightController.shared
            guard panel.isVisible, ctrl.isPanelActive else { return }
            self.sync(panel: panel, docked: ctrl.isDocked, unpaddedSize: ctrl.unpaddedFrame(of: panel).size)
        }
    }

    deinit {
        stopMorphTimer()
        cancelPendingOpenCollapse()
        pendingCloseTimer?.cancel()
        floatingCloseWorkItem?.cancel()
        stopObservingResultsContent()
        eventShape.reset(panel: panel)
        if let observer = accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    private func directChild(of root: NSView, containing descendant: NSView) -> NSView? {
        var cur: NSView? = descendant
        while let v = cur {
            if v.superview === root { return v }
            cur = v.superview
        }
        return nil
    }

    private func ensureInWindowShadow(
        id: NSUserInterfaceItemIdentifier,
        existing: inout GGSpotlightShadowView?,
        in content: NSView,
        below anchor: NSView?
    ) -> GGSpotlightShadowView {
        let shadow: GGSpotlightShadowView
        if let v = existing, v.superview === content {
            shadow = v
        } else if let found = content.subviews.first(where: { $0.identifier == id }) as? GGSpotlightShadowView {
            existing = found
            shadow = found
        } else {
            let v = GGSpotlightShadowView(identifier: id)
            v.isHidden = true
            if let anchor, anchor.superview === content {
                content.addSubview(v, positioned: .below, relativeTo: anchor)
            } else if let firstNonShadow = content.subviews.first(where: { sub in
                guard let sid = sub.identifier else { return true }
                return !Self.shadowViewIdentifiers.contains(sid)
            }) {
                content.addSubview(v, positioned: .below, relativeTo: firstNonShadow)
            } else {
                content.addSubview(v)
            }
            existing = v
            return v
        }
        if let anchor, anchor.superview === content,
           let sIdx = content.subviews.firstIndex(where: { $0 === shadow }),
           let aIdx = content.subviews.firstIndex(where: { $0 === anchor }),
           sIdx > aIdx {
            content.addSubview(shadow, positioned: .below, relativeTo: anchor)
        }
        return shadow
    }

    func hideShadowsAndResetEventShape(for panel: NSWindow?) {
        topShadow?.isHidden = true
        resultsShadow?.isHidden = true
        stopObservingResultsContent()
        eventShape.reset(panel: panel ?? self.panel)
    }

    private func rectInContentView(from hostRect: CGRect, host: NSView, content: NSView) -> CGRect {
        host.convert(hostRect, to: content)
    }

    /// Walks visible subviews of `resultsView` to distinguish an empty async `NSCollectionView`/`NSTableView`
    /// (Applications / Search loading) from populated results or non-collection cards (FTE / SwiftUI / unit tests).
    /// Fails open (`true`) when neither an `NSCollectionView` nor `NSTableView` is present.
    static func resultsViewHasRenderedContent(_ resultsView: NSView?) -> Bool {
        guard let root = resultsView else { return true }
        var foundDataView = false
        var stack: [NSView] = [root]
        while let v = stack.popLast() {
            if v.isHidden { continue }
            if let cv = v as? NSCollectionView {
                foundDataView = true
                let sections = cv.numberOfSections
                if sections > 0 {
                    for s in 0..<sections {
                        if cv.numberOfItems(inSection: s) > 0 {
                            return true
                        }
                    }
                }
                continue
            }
            if let tv = v as? NSTableView {
                foundDataView = true
                if tv.numberOfRows > 0 {
                    return true
                }
                continue
            }
            for sub in v.subviews {
                stack.append(sub)
            }
        }
        return !foundDataView
    }

    private static func findResultsDataView(in root: NSView) -> NSView? {
        var stack: [NSView] = [root]
        while let v = stack.popLast() {
            if v.isHidden { continue }
            if v is NSCollectionView || v is NSTableView { return v }
            for sub in v.subviews { stack.append(sub) }
        }
        return nil
    }

    private func stopObservingResultsContent(resetFailOpen: Bool = true) {
        resultsFailOpenWorkItem?.cancel()
        resultsFailOpenWorkItem = nil
        resultsPendingContentSince = nil
        if resetFailOpen {
            resultsDidFailOpen = false
        }
        if let observer = resultsDocFrameObserver {
            NotificationCenter.default.removeObserver(observer)
            resultsDocFrameObserver = nil
        }
        observedResultsDocView = nil
    }

    private func resyncAfterResultsContentChange(panel: NSWindow) {
        if let ctrl = ownerController {
            guard ctrl.isPanelActive else { return }
            ctrl.syncFrame(for: panel)
        } else {
            sync(panel: panel, docked: morphDocked, unpaddedSize: morphHostSize)
        }
    }

    private func observeResultsContentIfNeeded(in resultsView: NSView, panel: NSWindow, remainingDelay: TimeInterval) {
        if let dataView = Self.findResultsDataView(in: resultsView) {
            let docView = dataView.enclosingScrollView?.documentView ?? dataView
            if observedResultsDocView !== docView {
                if let observer = resultsDocFrameObserver {
                    NotificationCenter.default.removeObserver(observer)
                    resultsDocFrameObserver = nil
                }
                observedResultsDocView = docView
                docView.postsFrameChangedNotifications = true
                resultsDocFrameObserver = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: docView,
                    queue: .main
                ) { [weak self, weak panel] _ in
                    guard let self, let panel else { return }
                    self.resyncAfterResultsContentChange(panel: panel)
                }
            }
        }
        if resultsFailOpenWorkItem == nil {
            let work = DispatchWorkItem { [weak self, weak panel] in
                guard let self, let panel else { return }
                self.resultsFailOpenWorkItem = nil
                self.resyncAfterResultsContentChange(panel: panel)
            }
            resultsFailOpenWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, remainingDelay), execute: work)
        }
    }

    func applyDarkAppearance(to panel: NSWindow) {
        self.panel = panel
        if panel.hasShadow {
            // SPSpotlightPanel (styleMask 0x88 NSNextStepFrame) draws a 1px SkyLight top-edge hairline at y=0
            // across the full rectangular window width once SwiftUI's root SDFLayer is hidden.
            panel.hasShadow = false
        }
        guard let dark = Self.darkAppearance else { return }
        if panel.appearance?.name != .darkAqua {
            panel.appearance = dark
        }
        if let content = panel.contentView, content.appearance?.name != .darkAqua {
            content.appearance = dark
        }
    }

    // Shadows live inside SPSpotlightPanel.contentView, so Dock's setSystemAlpha/setSystemFrame
    // scales and fades the window + shadows together seamlessly during 4-finger pinch/spread.
    enum AppsGesture { case none, tracking, committedBeforeReady }
    var appsGesture = AppsGesture.none

    func updateAppsGesture(panel: NSWindow, active: Bool) {
        guard active || appsGesture == .tracking else { return }
        appsGesture = active ? .tracking : (isWaitingForTakeoverCollapse ? .committedBeforeReady : .none)
        if isWaitingForTakeoverCollapse { return }
        if active {
            finishMorphOpenImmediately(panel: panel)
            clearResultsAnimations(platter: resultsPlatter, content: lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)
        }
        topShadow?.isHidden = !hasInWindowShadowPadding
        resultsShadow?.isHidden = !hasInWindowShadowPadding || !resultsVisible || isDragInCollapsed
    }

    func resetPresentationState() {
        appsGesture = .none
        isAwaitingPanelOrderFront = false
        resultsAnimToken &+= 1
        resultsVisible = false
        isDragInCollapsed = false
        isIndexingBarVisibleInResults = false
        clearResultsAnimations(platter: resultsPlatter, content: lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)
        hideShadowsAndResetEventShape(for: panel)
    }

    private func stopMorphTimer() {
        morphDisplayLink?.invalidate()
        morphDisplayLink = nil
        morphTimer?.invalidate()
        morphTimer = nil
        morphLastTick = nil
    }

    private func cancelPendingClose() {
        pendingCloseTimer?.cancel()
        pendingCloseTimer = nil
        pendingCloseCompletion = nil
        morphCloseHandoffAtCollision = false
    }

    private var readyToken: Int32 = NOTIFY_TOKEN_INVALID

    func awaitHostCollapse(panel: NSWindow, session: UInt64) {
        guard isWaitingForTakeoverCollapse else { return }
        let name = spotlightReadyNotification(pid: getpid(), session: session)
        let generation = morphState.generation
        let status = notify_register_dispatch(name, &readyToken, .main) { [weak self, weak panel] token in
            guard let self, let panel, token == self.readyToken, self.morphState.generation == generation,
                  self.isWaitingForTakeoverCollapse else { return }
            let armed = self.pendingOpenCollapseTimer != nil
            self.cancelPendingOpenCollapse()
            if armed { self.startArmedMorphOpenIfNeeded(panel: panel) }
        }
        if status != NOTIFY_STATUS_OK { readyToken = NOTIFY_TOKEN_INVALID }
    }

    private func cancelPendingOpenCollapse() {
        if readyToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(readyToken)
            readyToken = NOTIFY_TOKEN_INVALID
        }
        pendingOpenCollapseTimer?.cancel()
        pendingOpenCollapseTimer = nil
        isWaitingForTakeoverCollapse = false
    }

    private func cancelFloatingCloseFade() {
        floatingCloseToken &+= 1
        isFloatingClosing = false
        floatingCloseWorkItem?.cancel()
        floatingCloseWorkItem = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [
            morphBacking?.layer,
            topGlassGradient?.layer,
            sensorBlend?.layer,
            specularRim?.layer,
            topShadow?.layer,
            resultsShadow?.layer,
            lastNavBar?.layer,
            lastResultsContentView?.layer,
        ].compactMap({ $0 }) {
            layer.removeAnimation(forKey: "ggFloatingCloseFade")
        }
        CATransaction.commit()
    }

    private func startMorphTimer() {
        guard morphDisplayLink == nil && morphTimer == nil else { return }
        morphLastTick = nil
        // Prefer display-synced CADisplayLink (matching IslandPanel) to eliminate 120 Hz Timer vs 60 Hz VSync beat stutter.
        // Fall back to a 60 Hz Timer only when no display is attached (pure headless environments).
        if let screen = panel?.screen ?? NSScreen.main {
            let link = screen.displayLink(target: self, selector: #selector(morphDisplayLinkTick(_:)))
            link.add(to: .main, forMode: .common)
            morphDisplayLink = link
            return
        }
        morphLastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepMorphTick(timestamp: CACurrentMediaTime(), fallbackDuration: 1.0 / 60.0)
        }
        RunLoop.main.add(timer, forMode: .common)
        morphTimer = timer
    }

    @objc private func morphDisplayLinkTick(_ link: CADisplayLink) {
        let dur = link.duration > 0 ? link.duration : (1.0 / 60.0)
        let ts = link.timestamp > 0 ? link.timestamp : CACurrentMediaTime()
        stepMorphTick(timestamp: ts, fallbackDuration: dur)
    }

    func appendCloseTrace(_ line: String) {
        if lastCloseTrace.count < 120 {
            lastCloseTrace.append(line)
        }
    }

    private func restoreMorphVisualsToSettled() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        morphBacking?.layer?.removeAnimation(forKey: "ggFloatingCloseFade")
        morphBacking?.isHidden = true
        morphBacking?.layer?.opacity = 0.0
        topPlatter?.isHidden = false
        topShadow?.layer?.removeAnimation(forKey: "ggTopShadowCloseFade")
        topShadow?.layer?.removeAnimation(forKey: "ggFloatingCloseFade")
        topShadow?.layer?.opacity = 1.0
        resultsShadow?.layer?.removeAnimation(forKey: "ggFloatingCloseFade")
        resultsShadow?.layer?.opacity = 1.0
        topGlassGradient?.layer?.removeAnimation(forKey: "ggFloatingCloseFade")
        topGlassGradient?.isHidden = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        topGlassGradient?.layer?.opacity = 1.0
        sensorBlend?.layer?.removeAnimation(forKey: "ggFloatingCloseFade")
        sensorBlend?.layer?.opacity = 1.0
        specularRim?.layer?.removeAnimation(forKey: "ggFloatingCloseFade")
        specularRim?.isHidden = false
        specularRim?.layer?.opacity = 1.0
        if let navBar = lastNavBar {
            navBar.wantsLayer = true
            if let l = navBar.layer {
                l.removeAnimation(forKey: "ggFloatingCloseFade")
                l.opacity = 1.0
                l.mask = nil
                Self.removeNamedBlurFilter(Self.morphBlurFilterName, from: l)
            }
        }
        if !isDragInCollapsed, let resContent = lastResultsContentView {
            resContent.wantsLayer = true
            resContent.layer?.removeAnimation(forKey: "ggFloatingCloseFade")
            resContent.layer?.opacity = 1.0
        }
        CATransaction.commit()
    }

    func beginDockedMorphOpen(
        panel: NSWindow,
        sensorSize: CGSize,
        inertSize: CGSize? = nil,
        unpaddedSize: CGSize,
        startTimer: Bool = true,
        delayForLiveActivityCollapse: Bool = false,
        usesTakeover: Bool = false,
        pullSpeed: Double = 0
    ) {
        morphState.usesTakeover = usesTakeover
        morphState.allowsOvershoot = hasInWindowShadowPadding
        self.panel = panel
        cancelPendingOpenCollapse()
        cancelPendingClose()
        cancelFloatingCloseFade()
        clearResultsAnimations(platter: resultsPlatter, content: lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let waitForLeg1 = delayForLiveActivityCollapse && !reduceMotion
        isWaitingForTakeoverCollapse = waitForLeg1
        takeoverCollapseStartTime = CACurrentMediaTime()
        panel.alphaValue = waitForLeg1 ? 0.0 : 1.0
        panel.contentView?.layer?.removeAllAnimations()
        if sensorSize.width > 1.0 && sensorSize.height > 1.0 {
            morphSensorSize = sensorSize
        }
        let targetInert = inertSize ?? sensorSize
        if targetInert.width > 1.0 && targetInert.height > 1.0 {
            morphInertSize = targetInert
        }
        if appsGesture == .tracking && !waitForLeg1 {
            morphState.snapOpen()
            sync(panel: panel, docked: true, unpaddedSize: unpaddedSize, sensorSize: morphSensorSize)
            stopMorphTimer()
            restoreMorphVisualsToSettled()
            return
        }
        morphState.beginOpen(reduceMotion: reduceMotion, pullSpeed: pullSpeed)
        sync(panel: panel, docked: true, unpaddedSize: unpaddedSize, sensorSize: morphSensorSize)
        if morphState.isAnimating {
            applyCurrentMorphFrame()
            if waitForLeg1 {
                topShadow?.isHidden = true
                stopMorphTimer()
                if startTimer {
                    scheduleLeg2OpenStart(panel: panel)
                }
            } else if startTimer {
                startMorphTimer()
            } else {
                stopMorphTimer()
            }
        } else {
            stopMorphTimer()
            restoreMorphVisualsToSettled()
        }
    }

    private func scheduleLeg2OpenStart(panel: NSWindow) {
        pendingOpenCollapseTimer?.cancel()
        let gen = morphState.generation
        let elapsed = CACurrentMediaTime() - takeoverCollapseStartTime
        // For a signal-capable host this is a watchdog, not the handoff clock.
        let timeout = readyToken == NOTIFY_TOKEN_INVALID ? GGSpotlightMetrics.throughInertCollapseDelay : 1.5 * 0.3843
        let remaining = max(0.0, timeout - elapsed)
        let launch = { [weak self, weak panel] in
            guard let self, let panel,
                  self.morphState.generation == gen,
                  self.morphState.isOpening,
                  self.isWaitingForTakeoverCollapse else { return }
            self.cancelPendingOpenCollapse()
            self.startArmedMorphOpenIfNeeded(panel: panel)
        }
        if remaining <= 0.002 {
            launch()
            return
        }
        let work = DispatchWorkItem(block: launch)
        pendingOpenCollapseTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    /// Starts the open-morph display link right after `[panel makeKeyAndOrderFront:]` completes so frame 0 on screen
    /// is exact inert solid black with zero head-start (or waits for 27.3 `throughInert` Leg-1 collapse when taking over Music/Live Activity).
    func startArmedMorphOpenIfNeeded(panel: NSWindow) {
        self.panel = panel
        panel.contentView?.layer?.removeAllAnimations()
        guard morphState.isOpening else {
            panel.alphaValue = 1.0
            return
        }
        if isWaitingForTakeoverCollapse {
            panel.alphaValue = 0.0
            topShadow?.isHidden = true
            scheduleLeg2OpenStart(panel: panel)
            return
        }
        if appsGesture != .none {
            finishMorphOpenImmediately(panel: panel)
            sync(panel: panel, docked: true, unpaddedSize: morphHostSize, sensorSize: morphSensorSize)
            if appsGesture == .committedBeforeReady { appsGesture = .none }
            return
        }
        // Apps may have finished layout while the island was still visible. Start the
        // results transition and both child shadows on the same handoff as the pill.
        sync(panel: panel, docked: true, unpaddedSize: morphHostSize, sensorSize: morphSensorSize)
        panel.alphaValue = 1.0
        applyCurrentMorphFrame()
        morphLastTick = nil
        startMorphTimer()
    }

    @discardableResult
    func beginDockedMorphClose(
        panel: NSWindow,
        sensorSize: CGSize,
        inertSize: CGSize? = nil,
        handoffAtCollision: Bool = false,
        pullSpeed: Double = 0,
        onSettled: @escaping () -> Void
    ) -> UInt64 {
        cancelPendingOpenCollapse()
        cancelPendingClose()
        cancelFloatingCloseFade()
        morphCloseHandoffAtCollision = handoffAtCollision
        if sensorSize.width > 1.0 && sensorSize.height > 1.0 {
            morphSensorSize = sensorSize
        }
        let targetInert = inertSize ?? sensorSize
        if targetInert.width > 1.0 && targetInert.height > 1.0 {
            morphInertSize = targetInert
        }
        // Defense in depth: if a sibling SPSpotlightPanel (e.g. appBrowseWindowController) ever moved views
        // out from under platterManager, re-bind strictly to the dismissing panel BEFORE reading morphFullTopRect.
        if self.panel !== panel
            || topPlatter?.window !== panel
            || lastNavBar?.window !== panel
            || morphFullTopRect.width <= 10 {
            let unpadded = GGSpotlightController.shared.unpaddedFrame(of: panel)
            sync(panel: panel, docked: true, unpaddedSize: unpadded.size, sensorSize: morphSensorSize)
        }
        self.panel = panel
        panel.alphaValue = 1.0
        panel.contentView?.layer?.removeAllAnimations()

        let hadResults = resultsVisible
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion, resultsVisible, let rv = resultsPlatter, !rv.isHidden {
            // Animate the results card & child shadow out in parallel with the pill shrink morph using verified 27.3
            // dismissSpring (1.0/0.22) + dismissFade (1.0/0.19) + 36 pt blur (never mutating Spotlight's resultsView.isHidden).
            let dismissSize = rv.bounds.size.height > 0 ? rv.bounds.size : lastResultsFrame.size
            animateResultsDismiss(
                platter: rv,
                content: lastResultsContentView,
                shadow: resultsShadow,
                size: dismissSize,
                isFlipped: lastIsFlipped,
                hideOnCompletion: true,
                keepContentHidden: true,
                indexingView: isIndexingBarVisibleInResults ? activeIndexingView : nil
            )
            resultsVisible = false
        } else {
            // Immediately hide results card visually via layer opacity (NEVER mutate Spotlight's own results view isHidden,
            // or NUIContainerStackView treats it as removed and stretches SearchNavigationBar to ~400 pt on subsequent opens).
            clearResultsAnimations(platter: resultsPlatter, content: lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            resultsPlatter?.isHidden = true
            resultsShadow?.isHidden = true
            if let resContent = lastResultsContentView {
                resContent.wantsLayer = true
                resContent.layer?.opacity = 0.0
            }
            if isIndexingBarVisibleInResults, let idxContent = activeIndexingView {
                idxContent.wantsLayer = true
                idxContent.layer?.opacity = 0.0
            }
            CATransaction.commit()
            resultsVisible = false
        }

        let gen = morphState.beginClose(reduceMotion: reduceMotion, pullSpeed: pullSpeed)
        if reduceMotion {
            stopMorphTimer()
            restoreMorphVisualsToSettled()
            onSettled()
            return gen
        }

        // Top shadow opacity is driven directly by opacitySpring in applyTopPillGeometry (no fixed CABasicAnimation).
        topShadow?.layer?.removeAnimation(forKey: "ggTopShadowCloseFade")

        pendingCloseCompletion = onSettled
        closeTraceStart = CACurrentMediaTime()
        closeTraceTickCount = 0
        closeTraceMaxDtMs = 0
        closeTraceMaxCostMs = 0
        applyCurrentMorphFrame()
        startMorphTimer()
        let clockKind = morphDisplayLink != nil ? "displayLink" : "timer"
        let hz = (panel.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60
        let sameWin = (topPlatter?.window === panel && lastNavBar?.window === panel) ? 1 : 0
        appendCloseTrace(String(format: "MORPH_CLOSE_START clock=%@ hz=%ld results=%d sameWin=%d rect=(%.0f,%.0f,%.0f,%.0f)",
                                clockKind, hz, hadResults ? 1 : 0, sameWin,
                                morphFullTopRect.minX, morphFullTopRect.minY, morphFullTopRect.width, morphFullTopRect.height))

        let work = DispatchWorkItem { [weak self] in
            self?.completeCloseMorphIfCurrent(generation: gen)
        }
        pendingCloseTimer = work
        let watchdog = morphState.usesTakeover ? 1.5 * 0.30 : GGSpotlightMetrics.morphCloseSettleDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + watchdog, execute: work)
        return gen
    }

    private func completeCloseMorphIfCurrent(generation: UInt64) {
        guard morphState.generation == generation, morphState.isClosing else { return }
        stopMorphTimer()
        pendingCloseTimer?.cancel()
        pendingCloseTimer = nil
        morphState.resetClosed()
        applyCurrentMorphFrame()
        let elapsedMs = (CACurrentMediaTime() - closeTraceStart) * 1000.0
        appendCloseTrace(String(format: "MORPH_CLOSE_CAP t=%.1fms ticks=%d maxDt=%.1fms maxCost=%.2fms",
                                elapsedMs, closeTraceTickCount, closeTraceMaxDtMs, closeTraceMaxCostMs))
        let completion = pendingCloseCompletion
        pendingCloseCompletion = nil
        completion?()
    }

    func finishMorphOpenImmediately(panel: NSWindow) {
        guard morphState.isOpening || morphState.isClosing || isWaitingForTakeoverCollapse else { return }
        cancelPendingOpenCollapse()
        stopMorphTimer()
        cancelPendingClose()
        panel.alphaValue = 1.0
        morphState.snapOpen()
        restoreMorphVisualsToSettled()
        if morphFullTopRect.width > 10 && morphFullTopRect.height > 10 {
            applyTopPillGeometry(
                rect: morphFullTopRect,
                cornerRadius: morphFullTopRadius,
                docked: morphDocked,
                chromeOpacity: 1.0,
                backingOpacity: 0.0
            )
        }
    }

    /// Fast, unified dark-pill fade for floating Spotlight dismiss. Hides NSGlassEffectView platters on frame 0
    /// so macOS 26.6 WindowServer's CASDFLayer never lingers as a pale white translucent capsule while fading out.
    func beginFloatingCloseFade(panel: NSWindow, onSettled: @escaping () -> Void) {
        stopMorphTimer()
        cancelPendingClose()
        cancelFloatingCloseFade()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            restoreMorphVisualsToSettled()
            onSettled()
            return
        }
        if self.panel !== panel
            || topPlatter?.window !== panel
            || lastNavBar?.window !== panel
            || morphFullTopRect.width <= 10 {
            let unpadded = GGSpotlightController.shared.unpaddedFrame(of: panel)
            sync(panel: panel, docked: false, unpaddedSize: unpadded.size)
        }
        self.panel = panel
        panel.alphaValue = 1.0
        panel.contentView?.layer?.removeAllAnimations()
        clearResultsAnimations(platter: resultsPlatter, content: lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)

        floatingCloseToken &+= 1
        let token = floatingCloseToken
        isFloatingClosing = true
        let dur = GGSpotlightMetrics.floatingCloseFadeDuration
        let timing = CAMediaTimingFunction(name: .easeOut)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Hide NSGlassEffectView platters immediately so WindowServer drops CASDFLayer refraction at t=0.
        topPlatter?.isHidden = true
        resultsPlatter?.isHidden = true
        if let mb = morphBacking, morphFullTopRect.width > 10 && morphFullTopRect.height > 10 {
            mb.update(frame: morphFullTopRect, cornerRadius: morphFullTopRadius, opacity: 0.72)
        }
        let fadeTargets: [(CALayer, Float)] = [
            morphBacking?.layer.map { ($0, 0.72) },
            topGlassGradient?.layer.map { ($0, $0.presentation()?.opacity ?? $0.opacity) },
            specularRim?.layer.map { ($0, $0.presentation()?.opacity ?? $0.opacity) },
            lastNavBar?.layer.map { ($0, $0.presentation()?.opacity ?? $0.opacity) },
            topShadow.flatMap { $0.isHidden ? nil : $0.layer.map { ($0, $0.presentation()?.opacity ?? $0.opacity) } },
            resultsShadow.flatMap { $0.isHidden ? nil : $0.layer.map { ($0, $0.presentation()?.opacity ?? $0.opacity) } },
            resultsVisible ? lastResultsContentView?.layer.map { ($0, $0.presentation()?.opacity ?? $0.opacity) } : nil,
            (resultsVisible && isIndexingBarVisibleInResults) ? activeIndexingView?.layer.map { ($0, $0.presentation()?.opacity ?? $0.opacity) } : nil,
        ].compactMap { $0 }
        for (layer, _) in fadeTargets {
            layer.removeAnimation(forKey: "ggFloatingCloseFade")
            layer.opacity = 0.0
        }
        CATransaction.commit()

        for (layer, fromOp) in fadeTargets where fromOp > 0.001 {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fromOp
            fade.toValue = 0.0
            fade.duration = dur
            fade.timingFunction = timing
            layer.add(fade, forKey: "ggFloatingCloseFade")
        }
        resultsVisible = false

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.floatingCloseToken == token else { return }
            self.isFloatingClosing = false
            self.floatingCloseWorkItem = nil
            onSettled()
        }
        floatingCloseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dur, execute: work)
    }

    func cancelMorphToIdle(panel: NSWindow, dismissing: Bool = false) {
        // Native orderOut runs after this callback and synchronous IPC may pump the run loop.
        // Never expose the settled search field when cancelling an open that has not appeared.
        let stayHidden = dismissing && (isWaitingForTakeoverCollapse || panel.alphaValue == 0)
        cancelPendingOpenCollapse()
        stopMorphTimer()
        cancelPendingClose()
        cancelFloatingCloseFade()
        panel.alphaValue = stayHidden ? 0 : 1
        morphState.resetClosed()
        isIndexingBarVisibleInResults = false
        restoreMorphVisualsToSettled()
    }

    private func stepMorphTick(timestamp: CFTimeInterval, fallbackDuration: CFTimeInterval) {
        let tickWallStart = CACurrentMediaTime()
        if let p = panel, p.alphaValue < 0.999 {
            p.alphaValue = 1.0
        }
        let dt: CFTimeInterval
        if let last = morphLastTick {
            dt = timestamp - last
        } else {
            dt = fallbackDuration
        }
        morphLastTick = timestamp
        let wasClosing = morphState.isClosing
        let gen = morphState.generation
        let stillRunning = morphState.step(dt: dt, handoffAtCollision: morphCloseHandoffAtCollision)
        applyCurrentMorphFrame()
        if wasClosing {
            let costMs = (CACurrentMediaTime() - tickWallStart) * 1000.0
            let dtMs = dt * 1000.0
            closeTraceTickCount += 1
            if dtMs > closeTraceMaxDtMs { closeTraceMaxDtMs = dtMs }
            if costMs > closeTraceMaxCostMs { closeTraceMaxCostMs = costMs }
            let tMs = (CACurrentMediaTime() - closeTraceStart) * 1000.0
            let w = morphFullTopRect.width > 10
                ? max(morphInertSize.width, morphInertSize.width + (morphFullTopRect.width - morphInertSize.width) * CGFloat(morphState.layoutSpring.value))
                : 0
            let h = morphFullTopRect.height > 10
                ? max(morphInertSize.height, morphInertSize.height + (morphFullTopRect.height - morphInertSize.height) * CGFloat(morphState.heightSpring.value))
                : 0
            appendCloseTrace(String(format: "TICK #%02d t=%.1fms dt=%.1fms cost=%.2fms size=%.1fx%.1f lp=%.4f op=%.4f",
                                    closeTraceTickCount, tMs, dtMs, costMs, w, h,
                                    morphState.layoutSpring.value, morphState.opacitySpring.value))
        }
        if !stillRunning {
            stopMorphTimer()
            if wasClosing {
                pendingCloseTimer?.cancel()
                pendingCloseTimer = nil
                let elapsedMs = (CACurrentMediaTime() - closeTraceStart) * 1000.0
                appendCloseTrace(String(format: "MORPH_CLOSE_SETTLED t=%.1fms ticks=%d maxDt=%.1fms maxCost=%.2fms",
                                        elapsedMs, closeTraceTickCount, closeTraceMaxDtMs, closeTraceMaxCostMs))
                if morphState.generation == gen {
                    let completion = pendingCloseCompletion
                    pendingCloseCompletion = nil
                    completion?()
                }
            } else {
                restoreMorphVisualsToSettled()
            }
        }
    }

    private func setCornerRadiusOnly(_ cornerRadius: CGFloat, on view: NSView) {
        if view.responds(to: Self.selSetCornerRadius),
           let imp = class_getMethodImplementation(type(of: view), Self.selSetCornerRadius) {
            typealias SetDoubleIMP = @convention(c) (AnyObject, Selector, Double) -> Void
            unsafeBitCast(imp, to: SetDoubleIMP.self)(view, Self.selSetCornerRadius, Double(cornerRadius))
        }
    }

    private func applyTopPillGeometry(
        rect: CGRect,
        cornerRadius: CGFloat,
        docked: Bool,
        chromeOpacity: Float,
        backingOpacity: Float
    ) {
        let reduceTrans = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let topOriginY: CGFloat = lastIsFlipped ? max(0, rect.minY) : max(0, morphHostSize.height - rect.maxY)
        let isClosing = morphState.isClosing
        let hideGlassForOpaqueBacking = (isClosing || morphState.phase == .idleClosed) && chromeOpacity <= 0.02
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let tv = topPlatter {
            if hideGlassForOpaqueBacking {
                tv.isHidden = true
            } else {
                tv.frame = rect
                tv.isHidden = false
                // Fast-path during morph ticks: skip redundant _adaptiveAppearance / tintColor resets.
                setCornerRadiusOnly(cornerRadius, on: tv)
            }
        }
        let hideTopShadow = !hasInWindowShadowPadding || chromeOpacity <= 0.001 || isWaitingForTakeoverCollapse
        if !hasInWindowShadowPadding {
            topShadow?.isHidden = true
        } else if isClosing || morphState.phase == .idleClosed {
            // Tie close shadow opacity directly to opacitySpring without per-frame CGPath/mask rebuilds.
            if let topShad = topShadow {
                topShad.isHidden = hideTopShadow
                topShad.layer?.opacity = hideTopShadow ? 0.0 : chromeOpacity
            }
        } else if let content = panel?.contentView, let host = lastHostView {
            let anchor = directChild(of: content, containing: host)
            let topShad = ensureInWindowShadow(id: GGSpotlightShadowView.topIdentifier, existing: &topShadow, in: content, below: anchor)
            let shadowRect = rectInContentView(from: rect, host: host, content: content)
            topShad.update(targetFrame: shadowRect, cornerRadius: cornerRadius, hidden: hideTopShadow)
            topShad.layer?.opacity = hideTopShadow ? 0.0 : chromeOpacity
        }
        if let gv = topGlassGradient {
            if hideGlassForOpaqueBacking {
                gv.isHidden = true
            } else {
                gv.update(frame: rect, cornerRadius: cornerRadius, docked: docked, hidden: reduceTrans, topOriginY: topOriginY)
                gv.layer?.opacity = chromeOpacity
            }
        }
        if let bv = sensorBlend {
            if hideGlassForOpaqueBacking {
                bv.isHidden = true
            } else {
                bv.update(frame: rect, cornerRadius: cornerRadius, docked: docked, hidden: reduceTrans)
                bv.layer?.opacity = chromeOpacity
            }
        }
        if let mb = morphBacking {
            mb.update(frame: rect, cornerRadius: cornerRadius, opacity: backingOpacity)
        }
        if let rv = specularRim {
            if hideGlassForOpaqueBacking || chromeOpacity <= 0.001 {
                rv.isHidden = true
            } else {
                rv.update(frame: rect, cornerRadius: cornerRadius, reduceTransparency: reduceTrans, hidden: false)
                rv.layer?.opacity = chromeOpacity
            }
        }
        CATransaction.commit()
    }

    private func applyCurrentMorphFrame() {
        guard morphFullTopRect.width > 10 && morphFullTopRect.height > 10 else { return }
        let inertRect = GGSpotlightMetrics.morphSensorPillRect(
            in: morphFullTopRect,
            sensorSize: morphInertSize,
            isFlipped: lastIsFlipped
        )
        let sensorRect = GGSpotlightMetrics.morphSensorPillRect(
            in: morphFullTopRect,
            sensorSize: morphSensorSize,
            isFlipped: lastIsFlipped
        )
        let mf = morphState.frame(
            sensorRect: inertRect,
            fullRect: morphFullTopRect,
            fullRadius: morphFullTopRadius,
            isFlipped: lastIsFlipped
        )
        applyTopPillGeometry(
            rect: mf.pillRect,
            cornerRadius: mf.cornerRadius,
            docked: true,
            chromeOpacity: mf.chromeOpacity,
            backingOpacity: mf.backingOpacity
        )
        if let cap = sensorCap,
           cap.isHidden
            || abs(cap.frame.minX - sensorRect.minX) > 0.25
            || abs(cap.frame.minY - sensorRect.minY) > 0.25
            || abs(cap.frame.width - sensorRect.width) > 0.25
            || abs(cap.frame.height - sensorRect.height) > 0.25 {
            cap.update(frame: sensorRect, docked: true)
        }
        if let navBar = lastNavBar {
            navBar.wantsLayer = true
            if let l = navBar.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                l.opacity = mf.contentOpacity
                if morphState.isAnimating || morphState.phase == .idleClosed {
                    let dyInHost = mf.pillRect.minY - navBar.frame.minY
                    let localY: CGFloat = (navBar.isFlipped == lastIsFlipped)
                        ? dyInHost
                        : (navBar.bounds.height - dyInHost - mf.pillRect.height)
                    let localRect = CGRect(
                        x: mf.pillRect.minX - navBar.frame.minX,
                        y: localY,
                        width: mf.pillRect.width,
                        height: mf.pillRect.height
                    )
                    let clipR = min(min(localRect.width, localRect.height) * 0.5, mf.cornerRadius)
                    morphNavClipMask.frame = navBar.bounds
                    morphNavClipMask.fillColor = NSColor.white.cgColor
                    morphNavClipMask.path = CGPath(roundedRect: localRect, cornerWidth: clipR, cornerHeight: clipR, transform: nil)
                    l.mask = morphNavClipMask
                    // Keep 27.3 content blur during open morph; intentionally skip hot-attaching CAFilter("gaussianBlur")
                    // to the live 480x90 NSTextField SearchNavigationBar on close tick 1 to avoid a CoreAnimation/GPU hitch.
                    if morphState.isOpening && mf.contentOpacity >= 0.04 && mf.contentBlurRadius > 0.05 {
                        _ = Self.attachNamedBlurFilter(Self.morphBlurFilterName, radius: mf.contentBlurRadius, to: l)
                    } else {
                        Self.removeNamedBlurFilter(Self.morphBlurFilterName, from: l)
                    }
                } else {
                    l.mask = nil
                    Self.removeNamedBlurFilter(Self.morphBlurFilterName, from: l)
                }
                CATransaction.commit()
            }
        }
    }

    func resetCloseTrace(header: String) {
        lastCloseTrace = [header]
    }

    func setDragInCollapsed(_ collapsed: Bool, panel: NSWindow, animateRestore: Bool = true) {
        guard collapsed != isDragInCollapsed else { return }
        isDragInCollapsed = collapsed
        let idxView = isIndexingBarVisibleInResults ? activeIndexingView : nil
        if collapsed {
            if hasInWindowShadowPadding && lastTopWindowRect.width > 1.0 {
                _ = eventShape.update(panel: panel, appKitWindowRects: [lastTopWindowRect])
            }
            guard resultsVisible, let rv = resultsPlatter else { return }
            let size = rv.bounds.size.height > 0 ? rv.bounds.size : lastResultsFrame.size
            animateResultsDismiss(
                platter: rv,
                content: lastResultsContentView,
                shadow: resultsShadow,
                size: size,
                isFlipped: lastIsFlipped,
                hideOnCompletion: true,
                keepContentHidden: true,
                indexingView: idxView
            )
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for contentLayer in [lastResultsContentView?.layer, idxView?.layer].compactMap({ $0 }) {
                contentLayer.opacity = 1.0
                contentLayer.transform = CATransform3DIdentity
                Self.removeBlurFilter(from: contentLayer)
            }
            CATransaction.commit()
            guard resultsVisible, let rv = resultsPlatter else { return }
            let size = rv.bounds.size.height > 0 ? rv.bounds.size : lastResultsFrame.size
            rv.isHidden = false
            resultsShadow?.isHidden = !hasInWindowShadowPadding
            if hasInWindowShadowPadding && lastTopWindowRect.width > 1.0 {
                var rects = [lastTopWindowRect]
                if lastResultsWindowRect.width > 1.0 { rects.append(lastResultsWindowRect) }
                _ = eventShape.update(panel: panel, appKitWindowRects: rects)
            }
            if animateRestore && panel.isVisible {
                animateResultsPresent(
                    platter: rv,
                    content: lastResultsContentView,
                    shadow: hasInWindowShadowPadding ? resultsShadow : nil,
                    size: size,
                    isFlipped: lastIsFlipped,
                    indexingView: idxView
                )
            } else {
                clearResultsAnimations(platter: rv, content: lastResultsContentView, shadow: resultsShadow, indexingView: idxView)
            }
        }
    }

    func sync(panel: NSWindow, docked: Bool, unpaddedSize: CGSize, sensorSize: CGSize? = nil) {
        if morphState.isClosing || isFloatingClosing { return }
        if isWaitingForTakeoverCollapse && panel.alphaValue != 0 { panel.alphaValue = 0 }
        if let sensorSize, sensorSize.width > 1.0 && sensorSize.height > 1.0 {
            morphSensorSize = sensorSize
        }
        applyDarkAppearance(to: panel)
        guard let content = panel.contentView else { return }

        let tree = discoverTree(in: content)
        let dark = Self.darkAppearance
        for view in [tree.hostingView, tree.navHost, tree.navBar, tree.resultsView].compactMap({ $0 }) {
            if let dark, view.appearance?.name != .darkAqua {
                view.appearance = dark
            }
        }
        for bg in tree.backgroundColorViews {
            if bg.alphaValue != 0.0 {
                bg.alphaValue = 0.0
            }
        }

        let isFlipped = tree.navHost?.isFlipped ?? false
        let targetTopH = GGSpotlightMetrics.collapsedHeight(docked: docked)

        // Apply top sensor clearance & collapsed height inside SearchNavigationBar (balanced 22/12 pt docked, centered 15/15 pt floating).
        var needsHostRelayout = false
        if let navBar = tree.navBar {
            if applyNavBarLayout(navBar, docked: docked, targetHeight: targetTopH) {
                needsHostRelayout = true
            }
        }
        if let sep = tree.separator {
            if applySeparatorGap(sep) {
                needsHostRelayout = true
            }
        }
        let hostHeightForSplit = (tree.navHost?.bounds.size.height ?? 0) > 10 ? tree.navHost!.bounds.size.height : unpaddedSize.height
        let willSplit = hostHeightForSplit > targetTopH + GGSpotlightMetrics.platterGap + 16.0
        if let host = tree.navHost, let navBar = tree.navBar {
            // LineView (NSBox) is permanently hidden so it never draws a 1px box outline in the gap;
            // reserve the exact 8 pt transparent gap purely via NUIContainerStackView customSpacing.
            let desiredSpacing: CGFloat = willSplit ? GGSpotlightMetrics.platterGap : 0.0
            if applyStackCustomSpacing(desiredSpacing, after: navBar, in: host) {
                needsHostRelayout = true
            }
        }
        if syncIndexingViewPlacement(tree: tree, isSplit: willSplit) {
            needsHostRelayout = true
        }
        if needsHostRelayout, let host = tree.navHost, !isRelayingOutHost {
            isRelayingOutHost = true
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            isRelayingOutHost = false
        }
        let visibleIndexingView: NSView? = {
            guard willSplit,
                  let idxView = activeIndexingView,
                  idxView.superview === tree.navHost,
                  !idxView.isHidden,
                  idxView.frame.height > 1.0 else { return nil }
            return idxView
        }()
        isIndexingBarVisibleInResults = (visibleIndexingView != nil)

        let maxAllowedNavBarH = targetTopH + 16.0
        let navBarHeight: CGFloat? = tree.navBar.flatMap {
            ($0.frame.height >= 50 && $0.frame.height <= maxAllowedNavBarH) ? $0.frame.height : nil
        }
        let hostSize = (tree.navHost?.bounds.size.width ?? 0) > 10 ? tree.navHost!.bounds.size : unpaddedSize
        let layout = GGSpotlightMetrics.platterLayout(
            unpaddedSize: hostSize,
            docked: docked,
            navBarHeight: navBarHeight,
            isFlipped: isFlipped
        )

        // Always style Spotlight's native outer NSGlassView (when present) to non-adaptive Dark Campo glass.
        if let outer = tree.outerGlass {
            configureGlassView(outer, cornerRadius: layout.isSplit ? layout.resultsRadius : layout.topRadius, isTopPill: !layout.isSplit, docked: docked)
        }

        let outerOwnsNavBar: Bool = {
            guard let outer = tree.outerGlass, let navBar = tree.navBar else { return false }
            return navBar.isDescendant(of: outer)
        }()

        // On macOS 26.6 Solarium, Spotlight renders its 1-block GlassEffect via SwiftUI CABackdropLayer/CASDF layers
        // (tree.outerGlass == nil). Replace that 1-block glass with our own Dark Liquid Glass platter(s) in BOTH
        // collapsed and expanded states so Light Mode never bleeds through and expanded mode splits with an 8 pt gap.
        let useSolariumPlatters = (tree.outerGlass == nil && tree.navHost != nil)
        let canSplit = layout.isSplit && tree.navHost != nil && !outerOwnsNavBar

        if let host = tree.navHost, (useSolariumPlatters || canSplit) {
            if useSolariumPlatters {
                suppressSwiftUIGlassLayers(in: content, preserving: host)
                clearClippingAncestors(from: host, upTo: content)
            } else {
                tree.outerGlass?.isHidden = true
                host.clipsToBounds = false
                host.superview?.clipsToBounds = false
            }

            lastHostView = host
            content.clipsToBounds = false
            content.layer?.masksToBounds = false

            let topView = ensureGlassPlatter(id: Self.topPlatterID, existing: &topPlatter, in: host)
            var topRect = layout.topPill
            if let navBar = tree.navBar, navBar.frame.width > 10 {
                var frame = navBar.frame
                frame.origin.x = topRect.minX
                frame.size.width = topRect.width
                // NUI owns its arranged view's frame and will stretch it again on the next layout pass.
                // Its margins constrain the actual search row. Plain NSView hosts need the frame fallback.
                if !navBar.responds(to: Self.selSetLayoutMargins), navBar.frame != frame { navBar.frame = frame }
                if frame.height >= targetTopH - 1.0, frame.height <= maxAllowedNavBarH {
                    topRect = frame
                }
            }
            let topRadius = min(min(topRect.width, topRect.height) * 0.5,
                                docked ? GGSpotlightMetrics.dockedCornerRadius : GGSpotlightMetrics.campoCornerRadius)
            topView.frame = topRect
            topView.isHidden = false
            configureGlassView(topView, cornerRadius: topRadius, isTopPill: true, docked: docked)

            // Unclipped outer drop shadow mounted directly inside SPSpotlightPanel.contentView strictly below the
            // hosting view using native windowPadding (top: docked ? 0 : 64, leading/bottom/trailing: 64) so it renders
            // in SPSpotlightPanel's single backing texture with zero separate child NSWindow and stays visible during
            // 4-finger pinch/spread gestures. Fails closed (omits outer shadow) when in-window padding is unavailable.
            let shadowAnchor = directChild(of: content, containing: tree.hostingView ?? host)
            if hasInWindowShadowPadding {
                let topShad = ensureInWindowShadow(
                    id: GGSpotlightShadowView.topIdentifier,
                    existing: &topShadow,
                    in: content,
                    below: shadowAnchor
                )
                topShad.update(
                    targetFrame: rectInContentView(from: topRect, host: host, content: content),
                    cornerRadius: topRadius,
                    hidden: isWaitingForTakeoverCollapse
                )
            } else {
                topShadow?.isHidden = true
                resultsShadow?.isHidden = true
            }

            // Exact 27.3 CampoGlassComponent.glassGradient directly ABOVE topPlatter (exact pill bounds, no 1.5 pt inset).
            let reduceTrans = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            let topOriginY: CGFloat = isFlipped ? max(0, topRect.minY) : max(0, hostSize.height - topRect.maxY)
            let gradView = ensureGlassGradient(above: topView, in: host)
            gradView.update(frame: topRect, cornerRadius: topRadius, docked: docked, hidden: reduceTrans, topOriginY: topOriginY)

            // Soft radial 27.3 SensorGradient blend ABOVE glassGradient when docked (below navBar text; no hard oval).
            let blendView = ensureSensorBlend(above: gradView, in: host)
            blendView.update(frame: topRect, cornerRadius: topRadius, docked: docked, hidden: reduceTrans)

            // Solid black sensor covering matching exact Dynamic Island sensorFrame when docked (hidden when floating).
            let sensorRectInHost = GGSpotlightMetrics.morphSensorPillRect(
                in: topRect,
                sensorSize: morphSensorSize,
                isFlipped: isFlipped
            )
            let capView = ensureSensorCap(above: blendView, in: host)
            capView.update(frame: sensorRectInHost, docked: docked)

            // Solid black morph backing inside top pill during docked open/close geometric morph (hidden when settled).
            let backingView = ensureMorphBacking(above: capView, in: host)
            backingView.update(frame: topRect, cornerRadius: topRadius, opacity: 0.0)

            // Dedicated 27.3 CampoGlass.specular rim ABOVE glassGradient, sensorBlend, sensorCap, and search bar content.
            let rimAnchor: NSView = (tree.navBar?.superview === host ? tree.navBar! : backingView)
            let rimView = ensureSpecularRim(above: rimAnchor, in: host)
            rimView.update(frame: topRect, cornerRadius: topRadius, reduceTransparency: reduceTrans, hidden: false)

            lastNavBar = tree.navBar
            morphFullTopRect = topRect
            morphFullTopRadius = topRadius
            morphHostSize = hostSize
            morphDocked = docked

            var activeResultsRect: CGRect = .zero
            var showResults = false
            lastIsFlipped = isFlipped
            if layout.isSplit && !morphState.usesTakeover && (morphState.isOpening || isWaitingForTakeoverCollapse) {
                // Fast typist expanded search results mid-open: snap morph open cleanly so results never clip.
                cancelPendingOpenCollapse()
                stopMorphTimer()
                panel.alphaValue = 1.0
                morphState.snapOpen()
                restoreMorphVisualsToSettled()
            }
            if layout.isSplit {
                let resultsView = ensureGlassPlatter(id: Self.resultsPlatterID, existing: &resultsPlatter, in: host)
                let resRect = computeResultsPlatterRect(
                    topRect: topRect,
                    resultsSub: tree.resultsView,
                    indexingSub: visibleIndexingView,
                    fallback: layout.resultsCard ?? .zero,
                    isFlipped: isFlipped
                )
                let hasGeom = !isWaitingForTakeoverCollapse && resRect.height >= 16.0 && resRect.width > 10.0
                var contentReady = true
                if hasGeom, let resContent = tree.resultsView {
                    if Self.resultsViewHasRenderedContent(resContent) {
                        stopObservingResultsContent(resetFailOpen: true)
                        contentReady = true
                    } else if resultsDidFailOpen {
                        stopObservingResultsContent(resetFailOpen: false)
                        contentReady = true
                    } else {
                        let now = CACurrentMediaTime()
                        let started = resultsPendingContentSince ?? {
                            resultsPendingContentSince = now
                            return now
                        }()
                        let elapsed = now - started
                        if elapsed >= resultsContentFailOpenDelay {
                            resultsDidFailOpen = true
                            stopObservingResultsContent(resetFailOpen: false)
                            contentReady = true
                        } else {
                            contentReady = false
                            observeResultsContentIfNeeded(in: resContent, panel: panel, remainingDelay: resultsContentFailOpenDelay - elapsed)
                        }
                    }
                } else if !hasGeom {
                    stopObservingResultsContent(resetFailOpen: true)
                }
                showResults = hasGeom && contentReady
                let resRadius = min(GGSpotlightMetrics.expandedCornerRadius, max(0, resRect.height * 0.5))
                if showResults {
                    activeResultsRect = resRect
                    lastResultsContentView = tree.resultsView
                    resultsView.frame = resRect
                    resultsView.isHidden = isDragInCollapsed
                    let resShad: GGSpotlightShadowView?
                    if hasInWindowShadowPadding {
                        let shadowBelow = topShadow ?? shadowAnchor
                        let created = ensureInWindowShadow(
                            id: GGSpotlightShadowView.resultsIdentifier,
                            existing: &resultsShadow,
                            in: content,
                            below: shadowBelow
                        )
                        created.update(
                            targetFrame: rectInContentView(from: resRect, host: host, content: content),
                            cornerRadius: resRadius,
                            hidden: isDragInCollapsed
                        )
                        resShad = created
                    } else {
                        resultsShadow?.isHidden = true
                        resShad = nil
                    }
                    configureGlassView(resultsView, cornerRadius: resRadius, isTopPill: false, docked: docked)
                    if let idxView = visibleIndexingView {
                        let topCorners: CACornerMask = isFlipped
                            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                            : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                        let bottomCorners: CACornerMask = isFlipped
                            ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                        clipResultsContainer(idxView, cornerRadius: resRadius, maskedCorners: topCorners)
                        clipResultsContainer(tree.resultsView, cornerRadius: resRadius, maskedCorners: bottomCorners)
                    } else {
                        clipResultsContainer(activeIndexingView, cornerRadius: 0)
                        clipResultsContainer(tree.resultsView, cornerRadius: resRadius)
                    }
                    if !isDragInCollapsed {
                        for sub in [tree.resultsView, visibleIndexingView].compactMap({ $0 }) {
                            if sub.layer?.opacity != 1.0,
                               sub.layer?.animation(forKey: "ggAccessoryOpacity") == nil {
                                CATransaction.begin()
                                CATransaction.setDisableActions(true)
                                sub.layer?.opacity = 1.0
                                CATransaction.commit()
                            }
                        }
                    }
                    if appsGesture == .none && !isDragInCollapsed && !resultsVisible && panel.isVisible && !isAwaitingPanelOrderFront {
                        animateResultsPresent(platter: resultsView, content: tree.resultsView, shadow: resShad, size: resRect.size, isFlipped: isFlipped, indexingView: visibleIndexingView)
                    }
                } else {
                    clearResultsAnimations(platter: resultsView, content: tree.resultsView ?? lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)
                    resultsView.isHidden = true
                    resultsShadow?.isHidden = true
                    clipResultsContainer(activeIndexingView, cornerRadius: 0)
                    clipResultsContainer(tree.resultsView, cornerRadius: 0)
                }
            } else {
                stopObservingResultsContent()
                clearResultsAnimations(platter: resultsPlatter, content: tree.resultsView ?? lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)
                resultsPlatter?.isHidden = true
                resultsShadow?.isHidden = true
                clipResultsContainer(activeIndexingView, cornerRadius: 0)
                clipResultsContainer(tree.resultsView, cornerRadius: 0)
            }
            // Only mark results presented once the panel is actually ordered front so animateResultsPresent
            // is never skipped after a pre-orderFront willInvoke sync.
            resultsVisible = showResults && !isAwaitingPanelOrderFront

            let topWinRect = host.convert(topRect, to: nil)
            let resWinRect = (showResults && !isDragInCollapsed) ? host.convert(activeResultsRect, to: nil) : .zero
            lastTopWindowRect = topWinRect
            lastResultsWindowRect = resWinRect
            if hasInWindowShadowPadding {
                var shapeRects = [topWinRect]
                if resWinRect.width > 1.0 && resWinRect.height > 1.0 {
                    shapeRects.append(resWinRect)
                }
                _ = eventShape.update(panel: panel, appKitWindowRects: shapeRects)
            } else {
                eventShape.reset(panel: panel)
            }

            let framesChanged = abs(topRect.width - lastTopFrame.width) > 1.0
                || abs(topRect.height - lastTopFrame.height) > 1.0
                || abs(activeResultsRect.width - lastResultsFrame.width) > 1.0
                || abs(activeResultsRect.height - lastResultsFrame.height) > 1.0
            if layout.isSplit != lastSplitState || framesChanged {
                lastSplitState = layout.isSplit
                lastTopFrame = topRect
                lastResultsFrame = activeResultsRect
            }

            // Re-apply active docked open morph frame so subview sync never flashes full 480x90 mid-morph.
            if docked && morphState.isOpening {
                applyCurrentMorphFrame()
            } else {
                restoreMorphVisualsToSettled()
            }
        } else {
            // Legacy/fallback collapsed (when outer NSGlassView exists): reuse native single NSGlassView pill.
            tree.outerGlass?.isHidden = false
            if let outer = tree.outerGlass {
                configureGlassView(outer, cornerRadius: layout.isSplit ? layout.resultsRadius : layout.topRadius, isTopPill: true, docked: docked)
            }
            clearResultsAnimations(platter: resultsPlatter, content: tree.resultsView ?? lastResultsContentView, shadow: resultsShadow, indexingView: activeIndexingView)
            resultsVisible = false
            isDragInCollapsed = false
            isIndexingBarVisibleInResults = false
            clipResultsContainer(activeIndexingView, cornerRadius: 0)
            stopObservingResultsContent()
            topShadow?.isHidden = true
            resultsShadow?.isHidden = true
            if hasInWindowShadowPadding, let outer = tree.outerGlass {
                _ = eventShape.update(panel: panel, appKitWindowRects: [outer.convert(outer.bounds, to: nil)])
            } else {
                eventShape.reset(panel: panel)
            }
            topPlatter?.isHidden = true
            topGlassGradient?.isHidden = true
            sensorBlend?.isHidden = true
            sensorCap?.isHidden = true
            morphBacking?.isHidden = true
            specularRim?.isHidden = true
            resultsPlatter?.isHidden = true
            if !layout.isSplit {
                tree.separator?.alphaValue = 0.0
            }
            if layout.isSplit != lastSplitState {
                lastSplitState = layout.isSplit
            }
        }
    }

    private func computeResultsPlatterRect(
        topRect: CGRect,
        resultsSub: NSView?,
        indexingSub: NSView? = nil,
        fallback: CGRect,
        isFlipped: Bool
    ) -> CGRect {
        guard let contentSub = resultsSub, !contentSub.isHidden, contentSub.frame.width > 10, contentSub.frame.height >= 16 else {
            return fallback
        }
        let hasIndexing = (indexingSub != nil && !indexingSub!.isHidden && indexingSub!.frame.height > 1.0)
        if isFlipped {
            let minAllowedY = topRect.maxY + GGSpotlightMetrics.platterGap
            let rawTop = hasIndexing ? min(contentSub.frame.minY, indexingSub!.frame.minY) : contentSub.frame.minY
            let rawBottom = hasIndexing ? max(contentSub.frame.maxY, indexingSub!.frame.maxY) : contentSub.frame.maxY
            let topEdge = max(rawTop, minAllowedY)
            let h = max(0, rawBottom - topEdge)
            return CGRect(x: fallback.minX, y: topEdge, width: fallback.width, height: h)
        } else {
            let maxAllowedY = max(0, topRect.minY - GGSpotlightMetrics.platterGap)
            let rawBottom = hasIndexing ? min(contentSub.frame.minY, indexingSub!.frame.minY) : contentSub.frame.minY
            let rawTop = hasIndexing ? max(contentSub.frame.maxY, indexingSub!.frame.maxY) : contentSub.frame.maxY
            let h = max(0, min(rawTop - rawBottom, maxAllowedY - rawBottom))
            return CGRect(x: fallback.minX, y: rawBottom, width: fallback.width, height: h)
        }
    }

    private static func makeGaussianBlurFilter(name: String, radius: CGFloat) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel),
              let filter = cls.perform(sel, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else {
            return nil
        }
        filter.setValue(name, forKey: "name")
        filter.setValue(NSNumber(value: Double(radius)), forKey: "inputRadius")
        return filter
    }

    private static func isNamedBlurFilter(_ item: Any, name targetName: String) -> Bool {
        guard let obj = item as? NSObject,
              obj.responds(to: NSSelectorFromString("name")),
              let name = obj.value(forKey: "name") as? String else { return false }
        return name == targetName
    }

    private static func attachNamedBlurFilter(_ name: String, radius: CGFloat, to layer: CALayer) -> Bool {
        if let existing = layer.filters {
            for item in existing where isNamedBlurFilter(item, name: name) {
                if let obj = item as? NSObject {
                    obj.setValue(NSNumber(value: Double(radius)), forKey: "inputRadius")
                    layer.setValue(NSNumber(value: Double(radius)), forKeyPath: "filters.\(name).inputRadius")
                    return true
                }
            }
        }
        guard let filter = makeGaussianBlurFilter(name: name, radius: radius) else { return false }
        var existing = (layer.filters ?? []).filter { !isNamedBlurFilter($0, name: name) }
        existing.append(filter)
        layer.filters = existing
        return true
    }

    private static func removeNamedBlurFilter(_ name: String, from layer: CALayer) {
        guard let existing = layer.filters else { return }
        let filtered = existing.filter { !isNamedBlurFilter($0, name: name) }
        layer.filters = filtered.isEmpty ? nil : filtered
    }

    private static func attachBlurFilter(radius: CGFloat, to layer: CALayer) -> Bool {
        guard let filter = makeGaussianBlurFilter(name: blurFilterName, radius: radius) else { return false }
        var existing = (layer.filters ?? []).filter { !isNamedBlurFilter($0, name: blurFilterName) }
        existing.append(filter)
        layer.filters = existing
        return true
    }

    private static func removeBlurFilter(from layer: CALayer) {
        layer.removeAnimation(forKey: "ggAccessoryBlur")
        removeNamedBlurFilter(blurFilterName, from: layer)
    }

    private func animateResultsPresent(
        platter: NSView,
        content: NSView?,
        shadow: GGSpotlightShadowView?,
        size: CGSize,
        isFlipped: Bool,
        indexingView: NSView? = nil
    ) {
        platter.wantsLayer = true
        content?.wantsLayer = true
        indexingView?.wantsLayer = true
        shadow?.wantsLayer = true

        resultsAnimToken &+= 1
        let token = resultsAnimToken

        let visualTargets = [platter.layer, content?.layer, indexingView?.layer].compactMap { $0 }
        let allTargets = [platter.layer, content?.layer, indexingView?.layer, shadow?.layer].compactMap { $0 }
        guard !allTargets.isEmpty else { return }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fadeParams = GGSpotlightMetrics.springParameters(
            dampingRatio: GGSpotlightMetrics.accessoryPresentFadeDamping,
            response: GGSpotlightMetrics.accessoryPresentFadeResponse
        )
        let geomParams = GGSpotlightMetrics.springParameters(
            dampingRatio: GGSpotlightMetrics.accessoryPresentDamping,
            response: GGSpotlightMetrics.accessoryPresentResponse
        )
        let startTransform = GGSpotlightMetrics.accessoryStartTransform(size: size, isFlipped: isFlipped)
        let shadowStartTransform = shadow.map {
            GGSpotlightMetrics.accessoryStartTransform(size: $0.bounds.size, isFlipped: $0.superview?.isFlipped ?? false)
        } ?? startTransform
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in allTargets {
            layer.removeAnimation(forKey: "ggAccessoryOpacity")
            layer.removeAnimation(forKey: "ggAccessoryTransform")
            layer.removeAnimation(forKey: "ggAccessoryBlur")
            layer.opacity = 1.0
            layer.transform = CATransform3DIdentity
            Self.removeBlurFilter(from: layer)
        }
        CATransaction.commit()

        CATransaction.begin()
        if !reduceMotion {
            CATransaction.setCompletionBlock { [weak self, weak platter, weak content, weak indexingView] in
                guard let self, self.resultsAnimToken == token else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if let l = platter?.layer { Self.removeBlurFilter(from: l) }
                if let l = content?.layer { Self.removeBlurFilter(from: l) }
                if let l = indexingView?.layer { Self.removeBlurFilter(from: l) }
                CATransaction.commit()
            }
        }

        for layer in allTargets {
            if reduceMotion {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.0
                fade.toValue = 1.0
                fade.duration = 0.15
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fade.beginTime = now
                layer.add(fade, forKey: "ggAccessoryOpacity")
            } else {
                let fade = CASpringAnimation(keyPath: "opacity")
                fade.mass = 1.0
                fade.stiffness = fadeParams.stiffness
                fade.damping = fadeParams.damping
                fade.fromValue = 0.0
                fade.toValue = 1.0
                fade.duration = fade.settlingDuration
                fade.beginTime = now
                layer.add(fade, forKey: "ggAccessoryOpacity")

                let isShadow = (layer === shadow?.layer)
                let move = CASpringAnimation(keyPath: "transform")
                move.mass = 1.0
                move.stiffness = geomParams.stiffness
                move.damping = geomParams.damping
                move.fromValue = NSValue(caTransform3D: isShadow ? shadowStartTransform : startTransform)
                move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                move.duration = move.settlingDuration
                move.beginTime = now
                layer.add(move, forKey: "ggAccessoryTransform")
            }
        }

        if !reduceMotion {
            for layer in visualTargets {
                if Self.attachBlurFilter(radius: 0.0, to: layer) {
                    let blur = CASpringAnimation(keyPath: Self.blurRadiusKeyPath)
                    blur.mass = 1.0
                    blur.stiffness = geomParams.stiffness
                    blur.damping = geomParams.damping
                    blur.fromValue = NSNumber(value: Double(GGSpotlightMetrics.accessoryHiddenBlurRadius))
                    blur.toValue = NSNumber(value: 0.0)
                    blur.duration = blur.settlingDuration
                    blur.beginTime = now
                    layer.add(blur, forKey: "ggAccessoryBlur")
                }
            }
        }
        CATransaction.commit()
    }

    private func animateResultsDismiss(
        platter: NSView,
        content: NSView?,
        shadow: GGSpotlightShadowView?,
        size: CGSize,
        isFlipped: Bool,
        hideOnCompletion: Bool,
        keepContentHidden: Bool = false,
        indexingView: NSView? = nil
    ) {
        platter.wantsLayer = true
        content?.wantsLayer = true
        indexingView?.wantsLayer = true
        shadow?.wantsLayer = true

        resultsAnimToken &+= 1
        let token = resultsAnimToken

        let visualTargets = [platter.layer, content?.layer, indexingView?.layer].compactMap { $0 }
        let allTargets = [platter.layer, content?.layer, indexingView?.layer, shadow?.layer].compactMap { $0 }
        guard !allTargets.isEmpty else {
            if hideOnCompletion {
                platter.isHidden = true
                shadow?.isHidden = true
            }
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fadeParams = GGSpotlightMetrics.springParameters(
            dampingRatio: GGSpotlightMetrics.accessoryDismissFadeDamping,
            response: GGSpotlightMetrics.accessoryDismissFadeResponse
        )
        let geomParams = GGSpotlightMetrics.springParameters(
            dampingRatio: GGSpotlightMetrics.accessoryDismissDamping,
            response: GGSpotlightMetrics.accessoryDismissResponse
        )
        let endTransform = GGSpotlightMetrics.accessoryStartTransform(size: size, isFlipped: isFlipped)
        let shadowEndTransform = shadow.map {
            GGSpotlightMetrics.accessoryStartTransform(size: $0.bounds.size, isFlipped: $0.superview?.isFlipped ?? false)
        } ?? endTransform
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak platter, weak content, weak indexingView, weak shadow] in
            guard let self, self.resultsAnimToken == token else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let l = platter?.layer {
                Self.removeBlurFilter(from: l)
                l.opacity = 1.0
                l.transform = CATransform3DIdentity
            }
            if let l = shadow?.layer {
                l.opacity = 1.0
                l.transform = CATransform3DIdentity
            }
            for l in [content?.layer, indexingView?.layer].compactMap({ $0 }) {
                Self.removeBlurFilter(from: l)
                if !keepContentHidden {
                    l.opacity = 1.0
                    l.transform = CATransform3DIdentity
                }
            }
            if hideOnCompletion {
                platter?.isHidden = true
                shadow?.isHidden = true
            }
            CATransaction.commit()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in allTargets {
            layer.removeAnimation(forKey: "ggAccessoryOpacity")
            layer.removeAnimation(forKey: "ggAccessoryTransform")
            layer.removeAnimation(forKey: "ggAccessoryBlur")
            layer.opacity = 0.0
            if !reduceMotion {
                let isShadow = (layer === shadow?.layer)
                layer.transform = isShadow ? shadowEndTransform : endTransform
            }
        }
        CATransaction.commit()

        for layer in allTargets {
            if reduceMotion {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1.0
                fade.toValue = 0.0
                fade.duration = 0.15
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fade.beginTime = now
                layer.add(fade, forKey: "ggAccessoryOpacity")
            } else {
                let fade = CASpringAnimation(keyPath: "opacity")
                fade.mass = 1.0
                fade.stiffness = fadeParams.stiffness
                fade.damping = fadeParams.damping
                fade.fromValue = 1.0
                fade.toValue = 0.0
                fade.duration = fade.settlingDuration
                fade.beginTime = now
                layer.add(fade, forKey: "ggAccessoryOpacity")

                let isShadow = (layer === shadow?.layer)
                let move = CASpringAnimation(keyPath: "transform")
                move.mass = 1.0
                move.stiffness = geomParams.stiffness
                move.damping = geomParams.damping
                move.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
                move.toValue = NSValue(caTransform3D: isShadow ? shadowEndTransform : endTransform)
                move.duration = move.settlingDuration
                move.beginTime = now
                layer.add(move, forKey: "ggAccessoryTransform")
            }
        }

        if !reduceMotion {
            for layer in visualTargets {
                if Self.attachBlurFilter(radius: GGSpotlightMetrics.accessoryDismissBlurRadius, to: layer) {
                    let blur = CASpringAnimation(keyPath: Self.blurRadiusKeyPath)
                    blur.mass = 1.0
                    blur.stiffness = geomParams.stiffness
                    blur.damping = geomParams.damping
                    blur.fromValue = NSNumber(value: 0.0)
                    blur.toValue = NSNumber(value: Double(GGSpotlightMetrics.accessoryDismissBlurRadius))
                    blur.duration = blur.settlingDuration
                    blur.beginTime = now
                    layer.add(blur, forKey: "ggAccessoryBlur")
                }
            }
        }
        CATransaction.commit()
    }

    private func clearResultsAnimations(platter: NSView?, content: NSView?, shadow: GGSpotlightShadowView? = nil, indexingView: NSView? = nil) {
        resultsAnimToken &+= 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [platter?.layer, content?.layer, indexingView?.layer, shadow?.layer].compactMap({ $0 }) {
            layer.removeAnimation(forKey: "ggAccessoryOpacity")
            layer.removeAnimation(forKey: "ggAccessoryTransform")
            Self.removeBlurFilter(from: layer)
            layer.opacity = 1.0
            layer.transform = CATransform3DIdentity
        }
        CATransaction.commit()
    }

    private func clipResultsContainer(
        _ view: NSView?,
        cornerRadius: CGFloat,
        maskedCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    ) {
        guard let view else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.maskedCorners = maskedCorners
        layer.masksToBounds = cornerRadius > 0
        CATransaction.commit()
    }

    private func clearClippingAncestors(from host: NSView, upTo root: NSView) {
        var cur: NSView? = host
        while let v = cur {
            v.clipsToBounds = false
            if let layer = v.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.masksToBounds = false
                layer.borderWidth = 0
                if v !== host {
                    layer.mask = nil
                    layer.cornerRadius = 0
                    layer.backgroundColor = nil
                }
                CATransaction.commit()
            }
            if v === root { break }
            cur = v.superview
        }
    }

    private func hasGlassFilter(_ layer: CALayer) -> Bool {
        let lists = [layer.filters, layer.backgroundFilters].compactMap { $0 }
        for filters in lists {
            for item in filters {
                if let obj = item as? NSObject {
                    let desc = obj.description.lowercased()
                    if desc.contains("glass") {
                        return true
                    }
                    if obj.responds(to: NSSelectorFromString("name")),
                       let name = obj.value(forKey: "name") as? String,
                       name.lowercased().contains("glass") {
                        return true
                    }
                    if obj.responds(to: NSSelectorFromString("type")),
                       let type = obj.value(forKey: "type") as? String,
                       type.lowercased().contains("glass") {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func suppressSwiftUIGlassLayers(in root: NSView, preserving host: NSView) {
        guard let rootLayer = root.layer else { return }
        var protected = Set<ObjectIdentifier>()
        if let hostLayer = host.layer { protected.insert(ObjectIdentifier(hostLayer)) }
        if let l = topShadow?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = resultsShadow?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = topPlatter?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = topGlassGradient?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = sensorBlend?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = specularRim?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = resultsPlatter?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = sensorCap?.layer { protected.insert(ObjectIdentifier(l)) }
        if let l = morphBacking?.layer { protected.insert(ObjectIdentifier(l)) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        func walk(_ layer: CALayer) {
            if protected.contains(ObjectIdentifier(layer)) { return }
            let clsName = NSStringFromClass(type(of: layer))
            if clsName == "CABackdropLayer"
                || clsName.contains("SDFLayer")
                || clsName.contains("CASDF")
                || clsName.contains("SDFPortal")
                || hasGlassFilter(layer) {
                layer.isHidden = true
                layer.opacity = 0
                return
            }
            if let subs = layer.sublayers {
                for sub in subs {
                    walk(sub)
                }
            }
        }
        walk(rootLayer)
        CATransaction.commit()
    }

    private struct DiscoveredTree {
        var hostingView: NSView?
        var outerGlass: NSView?
        var navBar: NSView?
        var navHost: NSView?
        var separator: NSView?
        var indexingView: NSView?
        var resultsView: NSView?
        var backgroundColorViews: [NSView] = []
    }

    private func discoverTree(in root: NSView) -> DiscoveredTree {
        var tree = DiscoveredTree()
        func walk(_ view: NSView) {
            let clsName = NSStringFromClass(type(of: view))
            let isOwned = view.identifier.map { Self.ownedViewIdentifiers.contains($0) } ?? false
            if !isOwned {
                if tree.hostingView == nil && clsName.contains("NSHostingView") {
                    tree.hostingView = view
                }
                if tree.outerGlass == nil && (clsName == "NSGlassView" || clsName == "NSGlassEffectView") {
                    tree.outerGlass = view
                }
                if tree.navBar == nil && clsName.contains("SearchNavigationBar") {
                    tree.navBar = view
                    tree.navHost = view.superview
                }
                if tree.indexingView == nil && clsName.contains("IndexingView") {
                    tree.indexingView = view
                }
                if clsName.contains("SearchUIBackgroundColorView") {
                    tree.backgroundColorViews.append(view)
                }
            }
            for sub in view.subviews {
                walk(sub)
            }
        }
        walk(root)

        if let host = tree.navHost, let navBar = tree.navBar {
            for sub in host.subviews {
                if sub === navBar { continue }
                if let id = sub.identifier, Self.ownedViewIdentifiers.contains(id) { continue }
                if sub === tree.outerGlass { continue }
                let clsName = NSStringFromClass(type(of: sub))
                if clsName.contains("IndexingView") { continue }
                if clsName.contains("LineView") {
                    tree.separator = sub
                } else if tree.separator == nil && !sub.isHidden && sub.frame.height > 0 && sub.frame.height <= 12.0 {
                    tree.separator = sub
                } else if !sub.isHidden && sub.frame.height > 20.0 {
                    if tree.resultsView == nil || sub.frame.height > tree.resultsView!.frame.height {
                        tree.resultsView = sub
                    }
                }
            }
        }
        return tree
    }

    private func ensureGlassPlatter(id: NSUserInterfaceItemIdentifier, existing: inout NSView?, in host: NSView) -> NSView {
        if let v = existing, v.superview === host {
            return v
        }
        if let found = host.subviews.first(where: { $0.identifier == id }) {
            existing = found
            return found
        }
        let view: NSView
        if let cls = (NSClassFromString("NSGlassEffectView") ?? NSClassFromString("NSGlassView")) as? NSView.Type {
            view = cls.init(frame: .zero)
        } else {
            let vef = NSVisualEffectView(frame: .zero)
            vef.material = .hudWindow
            vef.blendingMode = .behindWindow
            vef.state = .active
            view = vef
        }
        view.identifier = id
        view.wantsLayer = true
        view.appearance = Self.darkAppearance
        // Insert strictly ABOVE any shadow views and BELOW Spotlight's own content subviews.
        if let anchor = host.subviews.first(where: { sub in
            guard let sid = sub.identifier else { return true }
            return !Self.shadowViewIdentifiers.contains(sid)
        }) {
            host.addSubview(view, positioned: .below, relativeTo: anchor)
        } else {
            host.addSubview(view)
        }
        existing = view
        return view
    }

    private func ensureGlassGradient(above topPlatter: NSView, in host: NSView) -> GGSpotlightGlassGradientView {
        if let g = topGlassGradient, g.superview === host {
            return g
        }
        if let found = host.subviews.first(where: { $0.identifier == GGSpotlightGlassGradientView.viewIdentifier }) as? GGSpotlightGlassGradientView {
            topGlassGradient = found
            return found
        }
        let g = GGSpotlightGlassGradientView(frame: topPlatter.frame)
        host.addSubview(g, positioned: .above, relativeTo: topPlatter)
        topGlassGradient = g
        return g
    }

    private func ensureSensorBlend(above gradView: NSView, in host: NSView) -> GGSpotlightSensorBlendView {
        if let b = sensorBlend, b.superview === host {
            return b
        }
        if let found = host.subviews.first(where: { $0.identifier == GGSpotlightSensorBlendView.viewIdentifier }) as? GGSpotlightSensorBlendView {
            sensorBlend = found
            return found
        }
        let b = GGSpotlightSensorBlendView(frame: gradView.frame)
        host.addSubview(b, positioned: .above, relativeTo: gradView)
        sensorBlend = b
        return b
    }

    private func ensureSpecularRim(above anchor: NSView, in host: NSView) -> GGSpotlightSpecularRimView {
        let rim: GGSpotlightSpecularRimView
        if let r = specularRim, r.superview === host {
            rim = r
        } else if let found = host.subviews.first(where: { $0.identifier == GGSpotlightSpecularRimView.viewIdentifier }) as? GGSpotlightSpecularRimView {
            specularRim = found
            rim = found
        } else {
            let r = GGSpotlightSpecularRimView(frame: anchor.frame)
            host.addSubview(r, positioned: .above, relativeTo: anchor)
            specularRim = r
            return r
        }
        if let rimIdx = host.subviews.firstIndex(where: { $0 === rim }),
           let anchorIdx = host.subviews.firstIndex(where: { $0 === anchor }),
           rimIdx < anchorIdx {
            host.addSubview(rim, positioned: .above, relativeTo: anchor)
        }
        return rim
    }

    private func ensureSensorCap(above anchor: NSView, in host: NSView) -> GGSpotlightSensorCapView {
        if let cap = sensorCap, cap.superview === host {
            return cap
        }
        if let found = host.subviews.first(where: { $0.identifier == GGSpotlightSensorCapView.viewIdentifier }) as? GGSpotlightSensorCapView {
            sensorCap = found
            return found
        }
        let cap = GGSpotlightSensorCapView(frame: .zero)
        host.addSubview(cap, positioned: .above, relativeTo: anchor)
        sensorCap = cap
        return cap
    }

    private func ensureMorphBacking(above anchor: NSView, in host: NSView) -> GGSpotlightMorphBackingView {
        if let mb = morphBacking, mb.superview === host {
            return mb
        }
        if let found = host.subviews.first(where: { $0.identifier == GGSpotlightMorphBackingView.viewIdentifier }) as? GGSpotlightMorphBackingView {
            morphBacking = found
            return found
        }
        let mb = GGSpotlightMorphBackingView(frame: .zero)
        host.addSubview(mb, positioned: .above, relativeTo: anchor)
        morphBacking = mb
        return mb
    }

    private func configureGlassView(_ view: NSView, cornerRadius: CGFloat, isTopPill: Bool, docked: Bool) {
        if let dark = Self.darkAppearance, view.appearance?.name != .darkAqua {
            view.appearance = dark
        }
        if view.responds(to: Self.selSetAdaptiveAppearance) {
            typealias SetIntIMP = @convention(c) (AnyObject, Selector, Int) -> Void
            if let imp = class_getMethodImplementation(type(of: view), Self.selSetAdaptiveAppearance) {
                unsafeBitCast(imp, to: SetIntIMP.self)(view, Self.selSetAdaptiveAppearance, 0)
            }
        }
        if view.responds(to: Self.selSetTintColor) {
            let reduceTrans = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            let tint: NSColor?
            if !reduceTrans && Self.hasLegibilityCampoRecipe
                && (view.identifier == Self.topPlatterID || view.identifier == Self.resultsPlatterID) {
                // GGLegibility Recipe.m drives exact 27.3 CampoGlass.backdrop (GG_R_CLEAR) on GGSpotlightTopPlatter
                // and untinted 27.3 Dark Regular Liquid Glass (GG_R_REGULAR) on GGSpotlightResultsPlatter;
                // clearing NSGlassEffectView.tintColor eliminates double-tinting mud on both platters.
                tint = nil
            } else {
                tint = isTopPill
                    ? GGSpotlightMetrics.topPillGlassTint(docked: docked, reduceTransparency: reduceTrans)
                    : GGSpotlightMetrics.campoGlassTint(reduceTransparency: reduceTrans)
            }
            typealias SetColorIMP = @convention(c) (AnyObject, Selector, NSColor?) -> Void
            if let imp = class_getMethodImplementation(type(of: view), Self.selSetTintColor) {
                unsafeBitCast(imp, to: SetColorIMP.self)(view, Self.selSetTintColor, tint)
            }
        }
        if view.responds(to: Self.selSetCornerRadius) {
            typealias SetDoubleIMP = @convention(c) (AnyObject, Selector, Double) -> Void
            if let imp = class_getMethodImplementation(type(of: view), Self.selSetCornerRadius) {
                unsafeBitCast(imp, to: SetDoubleIMP.self)(view, Self.selSetCornerRadius, Double(cornerRadius))
            }
        }
    }

    @discardableResult
    private func applyNavBarLayout(_ navBar: NSView, docked: Bool, targetHeight: CGFloat) -> Bool {
        var changed = false
        if navBar.responds(to: Self.selSetMinimumLayoutSize),
           let imp = class_getMethodImplementation(type(of: navBar), Self.selSetMinimumLayoutSize) {
            typealias SetSizeIMP = @convention(c) (AnyObject, Selector, CGSize) -> Void
            if abs(navBar.frame.height - targetHeight) > 0.5 { changed = true }
            unsafeBitCast(imp, to: SetSizeIMP.self)(navBar, Self.selSetMinimumLayoutSize, CGSize(width: 0, height: targetHeight))
        }
        guard navBar.responds(to: Self.selSetLayoutMargins),
              let setImp = class_getMethodImplementation(type(of: navBar), Self.selSetLayoutMargins) else { return changed }
        var left: CGFloat = 0
        var right: CGFloat = 0
        var prevTop: CGFloat = -1
        var prevBottom: CGFloat = -1
        if navBar.responds(to: Self.selLayoutMargins),
           let getImp = class_getMethodImplementation(type(of: navBar), Self.selLayoutMargins) {
            typealias GetMarginsIMP = @convention(c) (AnyObject, Selector) -> NSEdgeInsets
            let existing = unsafeBitCast(getImp, to: GetMarginsIMP.self)(navBar, Self.selLayoutMargins)
            left = existing.left
            right = existing.right
            prevTop = existing.top
            prevBottom = existing.bottom
        }
        // Docked 90 pt: 16.5 pt top + 57 pt search stack + 16.5 pt bottom = exact 90.0 pt (optically dead-center).
        // Floating 86 pt: 14.5 pt top + 57 pt search stack + 14.5 pt bottom = exact 86.0 pt (optically dead-center).
        let targetTop: CGFloat = docked ? 16.5 : 14.5
        let targetBottom: CGFloat = docked ? 16.5 : 14.5
        // The horizontal stack already supplies the icon/text padding. Inset its entire row, not the results.
        let width = navBar.superview?.bounds.width ?? navBar.frame.width
        let inset = max(0, (width - GGSpotlightMetrics.collapsedWidth(docked: docked)) / 2)
        if abs(prevTop - targetTop) > 0.25 || abs(prevBottom - targetBottom) > 0.25
            || abs(left - inset) > 0.25 || abs(right - inset) > 0.25 {
            changed = true
            typealias SetMarginsIMP = @convention(c) (AnyObject, Selector, NSEdgeInsets) -> Void
            let margins = NSEdgeInsets(top: targetTop, left: inset, bottom: targetBottom, right: inset)
            unsafeBitCast(setImp, to: SetMarginsIMP.self)(navBar, Self.selSetLayoutMargins, margins)
        }
        return changed
    }

    @discardableResult
    private func applySeparatorGap(_ separator: NSView) -> Bool {
        var changed = false
        // SpotlightAppMacOS.LineView is an NSBox subclass: permanently hide it and strip its NSBox border
        // so stretching/resizing never draws a 1px dark box wire across the 8 pt transparent gap.
        if !separator.isHidden {
            separator.isHidden = true
            changed = true
        }
        if separator.alphaValue != 0.0 {
            separator.alphaValue = 0.0
        }
        if let box = separator as? NSBox {
            box.isTransparent = true
            box.fillColor = .clear
            box.borderColor = .clear
        }
        for sub in separator.subviews {
            if !sub.isHidden { sub.isHidden = true }
            if sub.alphaValue != 0.0 { sub.alphaValue = 0.0 }
            sub.layer?.isHidden = true
            sub.layer?.opacity = 0
            sub.layer?.borderWidth = 0
            sub.layer?.backgroundColor = nil
        }
        separator.layer?.isHidden = true
        separator.layer?.opacity = 0
        separator.layer?.borderWidth = 0
        separator.layer?.backgroundColor = nil
        return changed
    }

    private var lastStackSpacing: CGFloat = -1
    private var lastIndexingStackSpacing: CGFloat = -1

    private static func standardTableCellContentInset() -> CGFloat {
        if let cls = NSClassFromString("TLKUtilities") as? NSObject.Type,
           cls.responds(to: selStandardTableCellInset),
           let meta = object_getClass(cls),
           let imp = class_getMethodImplementation(meta, selStandardTableCellInset) {
            typealias GetDoubleIMP = @convention(c) (AnyClass, Selector) -> Double
            let val = unsafeBitCast(imp, to: GetDoubleIMP.self)(cls, selStandardTableCellInset)
            if val > 0 && val.isFinite {
                return CGFloat(val)
            }
        }
        return 18.0
    }

    private func arrangedSubviews(of view: NSView) -> [NSView]? {
        guard view.responds(to: Self.selArrangedSubviews),
              let imp = class_getMethodImplementation(type(of: view), Self.selArrangedSubviews) else {
            return nil
        }
        typealias GetArrIMP = @convention(c) (AnyObject, Selector) -> NSArray?
        return unsafeBitCast(imp, to: GetArrIMP.self)(view, Self.selArrangedSubviews) as? [NSView]
    }

    private func removeArrangedSubview(_ subview: NSView, from container: NSView) {
        if container.responds(to: Self.selRemoveArrangedSubview),
           let imp = class_getMethodImplementation(type(of: container), Self.selRemoveArrangedSubview) {
            typealias RemoveIMP = @convention(c) (AnyObject, Selector, AnyObject) -> Void
            unsafeBitCast(imp, to: RemoveIMP.self)(container, Self.selRemoveArrangedSubview, subview)
        }
    }

    private func addArrangedSubview(_ subview: NSView, to container: NSView) {
        if container.responds(to: Self.selAddArrangedSubview),
           let imp = class_getMethodImplementation(type(of: container), Self.selAddArrangedSubview) {
            typealias AddIMP = @convention(c) (AnyObject, Selector, AnyObject) -> Void
            unsafeBitCast(imp, to: AddIMP.self)(container, Self.selAddArrangedSubview, subview)
        }
    }

    private func insertArrangedSubview(_ subview: NSView, at index: Int, in container: NSView) {
        if container.responds(to: Self.selInsertArrangedSubviewAtIndex),
           let imp = class_getMethodImplementation(type(of: container), Self.selInsertArrangedSubviewAtIndex) {
            typealias InsertIMP = @convention(c) (AnyObject, Selector, AnyObject, Int) -> Void
            unsafeBitCast(imp, to: InsertIMP.self)(container, Self.selInsertArrangedSubviewAtIndex, subview, index)
        }
    }

    private func configureIndexingViewForTopPlacement(_ indexingView: NSView) {
        if let dark = Self.darkAppearance, indexingView.appearance?.name != .darkAqua {
            indexingView.appearance = dark
        }
        if indexingView.responds(to: Self.selSetLayoutMargins),
           let imp = class_getMethodImplementation(type(of: indexingView), Self.selSetLayoutMargins) {
            typealias SetMarginsIMP = @convention(c) (AnyObject, Selector, NSEdgeInsets) -> Void
            unsafeBitCast(imp, to: SetMarginsIMP.self)(indexingView, Self.selSetLayoutMargins, NSEdgeInsetsZero)
        }
        let hStack: NSView? = {
            if indexingView.responds(to: Self.selHorizontalStackView),
               let imp = class_getMethodImplementation(type(of: indexingView), Self.selHorizontalStackView) {
                typealias GetViewIMP = @convention(c) (AnyObject, Selector) -> AnyObject?
                if let obj = unsafeBitCast(imp, to: GetViewIMP.self)(indexingView, Self.selHorizontalStackView) as? NSView {
                    return obj
                }
            }
            return indexingView.subviews.first { NSStringFromClass(type(of: $0)).contains("NUIContainerStackView") }
        }()
        if let hStack {
            if hStack.responds(to: Self.selSetLayoutMarginsRel),
               let imp = class_getMethodImplementation(type(of: hStack), Self.selSetLayoutMarginsRel) {
                typealias SetBoolIMP = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(imp, to: SetBoolIMP.self)(hStack, Self.selSetLayoutMarginsRel, true)
            }
            if hStack.responds(to: Self.selSetLayoutMargins),
               let imp = class_getMethodImplementation(type(of: hStack), Self.selSetLayoutMargins) {
                let inset = Self.standardTableCellContentInset()
                // Exact macOS 27.2.1 -[SPUIIndexingView initWithPlacement:1] margins.
                let margins = NSEdgeInsets(top: 18.0, left: inset, bottom: 14.0, right: inset)
                typealias SetMarginsIMP = @convention(c) (AnyObject, Selector, NSEdgeInsets) -> Void
                unsafeBitCast(imp, to: SetMarginsIMP.self)(hStack, Self.selSetLayoutMargins, margins)
            }
            if let arranged = arrangedSubviews(of: indexingView),
               arranged.count >= 2,
               arranged[0] !== hStack,
               arranged.contains(where: { $0 === hStack }) {
                // Reorder legacy [separator, horizontalStackView] -> 27.2.1 placement==1 [horizontalStackView, separator].
                for sub in arranged where sub !== hStack {
                    removeArrangedSubview(sub, from: indexingView)
                    sub.removeFromSuperview()
                    addArrangedSubview(sub, to: indexingView)
                }
            }
        }
    }

    @discardableResult
    private func syncIndexingViewPlacement(tree: DiscoveredTree, isSplit: Bool) -> Bool {
        guard let idxView = tree.indexingView ?? trackedIndexingView else {
            activeIndexingView = nil
            isIndexingBarVisibleInResults = false
            return false
        }
        trackedIndexingView = idxView
        var changed = false

        // macOS 27 SearchNavigationBar no longer owns indexingView (.headonly sets placement=nil).
        if let navBar = tree.navBar, idxView.superview === navBar {
            removeArrangedSubview(idxView, from: navBar)
            idxView.removeFromSuperview()
            changed = true
        }
        configureIndexingViewForTopPlacement(idxView)

        let hasResults = (tree.resultsView != nil && !tree.resultsView!.isHidden && tree.resultsView!.frame.height >= 16.0)
        if isSplit && hasResults, let host = tree.navHost, let resView = tree.resultsView {
            if let arranged = arrangedSubviews(of: host),
               host.responds(to: Self.selInsertArrangedSubviewAtIndex),
               let resIdx = arranged.firstIndex(where: { $0 === resView }) {
                let idxIdx = arranged.firstIndex(where: { $0 === idxView })
                if idxIdx == nil || idxIdx != resIdx - 1 {
                    if idxIdx != nil {
                        removeArrangedSubview(idxView, from: host)
                        idxView.removeFromSuperview()
                    }
                    let updatedResIdx = arrangedSubviews(of: host)?.firstIndex(where: { $0 === resView }) ?? 0
                    insertArrangedSubview(idxView, at: updatedResIdx, in: host)
                    lastIndexingStackSpacing = -1
                    changed = true
                }
            } else if idxView.superview !== host {
                host.addSubview(idxView, positioned: .below, relativeTo: resView)
                lastIndexingStackSpacing = -1
                changed = true
            }
            if host.responds(to: Self.selSetCustomSpacingAfterView),
               let imp = class_getMethodImplementation(type(of: host), Self.selSetCustomSpacingAfterView),
               abs(lastIndexingStackSpacing - 0.0) > 0.25 {
                lastIndexingStackSpacing = 0.0
                typealias SetSpacingIMP = @convention(c) (AnyObject, Selector, CGFloat, AnyObject) -> Void
                unsafeBitCast(imp, to: SetSpacingIMP.self)(host, Self.selSetCustomSpacingAfterView, 0.0, idxView)
                changed = true
            }
            activeIndexingView = idxView
        } else {
            if let host = tree.navHost, idxView.superview === host {
                removeArrangedSubview(idxView, from: host)
                idxView.removeFromSuperview()
                lastIndexingStackSpacing = -1
                changed = true
            } else if let sup = idxView.superview, sup !== tree.navBar {
                removeArrangedSubview(idxView, from: sup)
                idxView.removeFromSuperview()
                lastIndexingStackSpacing = -1
                changed = true
            }
            clipResultsContainer(idxView, cornerRadius: 0)
            activeIndexingView = nil
            isIndexingBarVisibleInResults = false
        }
        return changed
    }

    @discardableResult
    private func applyStackCustomSpacing(_ spacing: CGFloat, after view: NSView, in host: NSView) -> Bool {
        guard host.responds(to: Self.selSetCustomSpacingAfterView),
              let imp = class_getMethodImplementation(type(of: host), Self.selSetCustomSpacingAfterView) else { return false }
        guard abs(lastStackSpacing - spacing) > 0.25 else { return false }
        lastStackSpacing = spacing
        typealias SetSpacingIMP = @convention(c) (AnyObject, Selector, CGFloat, AnyObject) -> Void
        unsafeBitCast(imp, to: SetSpacingIMP.self)(host, Self.selSetCustomSpacingAfterView, spacing, view)
        return true
    }
}

/// Thin CFMessagePort client speaking to GGIsland.dylib's SpotlightCampoHost.
final class GGSpotlightIslandClient {
    private let portName: String
    private(set) var session: UInt64 = 0
    private(set) var claim: (displayID: UInt32, session: UInt64, releaseID: UUID)?
    private var sequence: UInt64 = 0

    func beginSession() {
        session &+= 1
        if session == 0 { session = 1 }
    }

    var queryGeometryOverride: ((UInt32) -> SpotlightGeometryReply?)?
    var sendStateOverride: ((SpotlightStateEvent) -> SpotlightAckReply?)?

    init(portName: String = spotlightCampoPortName) {
        self.portName = portName
    }

    private func send(_ message: SpotlightCampoMessage, payload: Data) -> Data? {
        guard let remote = CFMessagePortCreateRemote(nil, portName as CFString) else { return nil }
        defer { CFMessagePortInvalidate(remote) }
        var reply: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(
            remote,
            message.rawValue,
            payload as CFData,
            0.15,
            0.15,
            CFRunLoopMode.defaultMode.rawValue,
            &reply
        )
        guard status == kCFMessagePortSuccess, let raw = reply?.takeRetainedValue() else { return nil }
        return raw as Data
    }

    func queryGeometry(displayID: UInt32, fromPull: Bool = false, hideSession: UInt32? = nil) -> SpotlightGeometryReply? {
        if let override = queryGeometryOverride {
            return override(displayID)
        }
        let req = SpotlightQueryRequest(displayID: displayID, fromPull: fromPull ? true : nil, hideSession: hideSession)
        guard let raw = send(.queryGeometry, payload: encodeSpotlightWire(req)) else { return nil }
        return decodeSpotlightWire(SpotlightGeometryReply.self, from: raw)
    }

    @discardableResult
    func sendState(
        displayID: UInt32,
        phase: SpotlightCampoPhase,
        panelFrame: CGRect,
        cornerRadius: CGFloat,
        dragDelta: CGSize = .zero
    ) -> SpotlightAckReply? {
        // Record the attempted owner before synchronous IPC: delivery can precede a timeout or a nested invoke.
        var ownerSession = session
        var releaseID: UUID?
        switch phase {
        case .willShow, .redocked, .draggingIn:
            if claim?.displayID != displayID || claim?.session != session {
                claim = (displayID, session, UUID())
            }
            releaseID = claim?.releaseID
        case .dismissed, .detached:
            if let previous = claim, previous.displayID == displayID {
                ownerSession = previous.session
                releaseID = previous.releaseID
                claim = nil
            }
        case .frameChanged, .draggingOut:
            break
        }
        let invocation = session
        sequence &+= 1
        let ev = SpotlightStateEvent(
            pid: getpid(),
            displayID: displayID,
            phase: phase,
            panelFrame: SpotlightWireRect(panelFrame),
            cornerRadius: Double(cornerRadius),
            dragDeltaX: Double(dragDelta.width),
            dragDeltaY: Double(dragDelta.height), session: ownerSession, sequence: sequence, releaseID: releaseID
        )
        let payload = encodeSpotlightWire(ev)
        if let ack = deliver(ev, payload: payload) { return ack }
        if phase == .dismissed || phase == .detached {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.sequence == ev.sequence, self.session == invocation,
                   self.deliver(ev, payload: payload) != nil { return }
                // No ACK after the replay, or another invocation superseded it. Release only this exact claim.
                if let id = ev.releaseID { notify_post(spotlightReleaseNotification(id)) }
            }
        }
        return nil
    }

    private func deliver(_ event: SpotlightStateEvent, payload: Data) -> SpotlightAckReply? {
        if let override = sendStateOverride { return override(event) }
        if queryGeometryOverride != nil {
            return SpotlightAckReply(ok: true, inDropZone: false, dropRegion: nil)
        }
        guard let raw = send(.stateUpdate, payload: payload) else { return nil }
        return decodeSpotlightWire(SpotlightAckReply.self, from: raw)
    }
}

/// Value-type screen descriptor so multi-display targeting and drag-redock logic are unit-testable
/// without instantiating synthetic `NSScreen` subclasses.
struct GGSpotlightScreenInfo {
    let displayID: UInt32
    let frame: CGRect
    let visibleFrame: CGRect
    weak var nsScreen: NSScreen?

    init(screen: NSScreen) {
        self.displayID = GGSpotlightController.displayID(for: screen)
        self.frame = screen.frame
        self.visibleFrame = screen.visibleFrame
        self.nsScreen = screen
    }

    init(displayID: UInt32, frame: CGRect, visibleFrame: CGRect? = nil, nsScreen: NSScreen? = nil) {
        self.displayID = displayID
        self.frame = frame
        self.visibleFrame = visibleFrame ?? CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - 25)
        self.nsScreen = nsScreen
    }
}

/// Coordinates Option 2 Campo two-platter glass, pre-invoke padded positioning, Island docking, and seamless drag-to-detach/re-dock.
final class GGSpotlightController {
    static let shared = GGSpotlightController()

    private static let selUnpaddedFrame = NSSelectorFromString("unpaddedFrameWithFrame:")
    private static let selPaddedFrame = NSSelectorFromString("paddedFrameWithFrame:")
    private static let selWindowPadding = NSSelectorFromString("windowPadding")
    private static let selSetWindowPadding = NSSelectorFromString("setWindowPadding:")
    private static let selAllowedPadding = NSSelectorFromString("allowedPaddingForProposedPadding:")
    private static let selSetDragOffset = NSSelectorFromString("setDragOffset:")
    private static let selSetDragging = NSSelectorFromString("setDragging:")
    private static let selSetShouldCenter = NSSelectorFromString("setShouldCenter:")
    private static let selDefaultPositionOrigin = NSSelectorFromString("defaultPositionOriginForWindowSize:screen:")

    private static let appsPinchInvokeReason: UInt64 = 0x16

    let islandClient = GGSpotlightIslandClient()
    let platterManager = GGSpotlightPlatterManager()
    private var dockMachine = GGSpotlightDockStateMachine()
    private var wacPaddingReady = false
    private var windowPaddingContractValid = false
    var inWindowShadowPaddingOverride: Bool?

    init() {
        platterManager.ownerController = self
    }

    func setWacPaddingReady(_ ready: Bool) {
        wacPaddingReady = ready
        windowPaddingContractValid = ready && GGSpotlightContracts.validateWindowPadding()
        platterManager.hasInWindowShadowPadding = hasInWindowShadowPadding
    }

    var hasInWindowShadowPadding: Bool {
        if let override = inWindowShadowPaddingOverride {
            return override && platterManager.eventShape.isAvailable
        }
        return wacPaddingReady && windowPaddingContractValid && platterManager.eventShape.isAvailable
    }

    func hasInWindowShadowPadding(for panel: NSWindow) -> Bool {
        hasInWindowShadowPadding
            && panel.responds(to: Self.selWindowPadding)
            && panel.responds(to: Self.selSetWindowPadding)
            && panel.responds(to: Self.selAllowedPadding)
    }

    func desiredWindowPadding(docked: Bool) -> NSDirectionalEdgeInsets? {
        guard hasInWindowShadowPadding else { return nil }
        return GGSpotlightMetrics.windowPadding(docked: docked)
    }

    func windowPadding(of panel: NSWindow) -> NSDirectionalEdgeInsets {
        guard panel.responds(to: Self.selWindowPadding),
              let imp = class_getMethodImplementation(type(of: panel), Self.selWindowPadding) else {
            return NSDirectionalEdgeInsets()
        }
        typealias GetPaddingIMP = @convention(c) (AnyObject, Selector) -> NSDirectionalEdgeInsets
        return unsafeBitCast(imp, to: GetPaddingIMP.self)(panel, Self.selWindowPadding)
    }

    private func setWindowPadding(_ padding: NSDirectionalEdgeInsets, on panel: NSWindow) {
        guard panel.responds(to: Self.selSetWindowPadding),
              let imp = class_getMethodImplementation(type(of: panel), Self.selSetWindowPadding) else { return }
        typealias SetPaddingIMP = @convention(c) (AnyObject, Selector, NSDirectionalEdgeInsets) -> Void
        unsafeBitCast(imp, to: SetPaddingIMP.self)(panel, Self.selSetWindowPadding, padding)
    }

    func applyDesiredWindowPadding(to panel: NSWindow, docked: Bool) {
        let enabled = hasInWindowShadowPadding(for: panel)
        platterManager.hasInWindowShadowPadding = enabled
        guard enabled else { return }
        let desired = GGSpotlightMetrics.windowPadding(docked: docked)
        let current = windowPadding(of: panel)
        if abs(current.top - desired.top) > 0.25
            || abs(current.leading - desired.leading) > 0.25
            || abs(current.bottom - desired.bottom) > 0.25
            || abs(current.trailing - desired.trailing) > 0.25 {
            let wasAdjusting = isAdjustingFrame
            isAdjustingFrame = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            setWindowPadding(desired, on: panel)
            CATransaction.commit()
            isAdjustingFrame = wasAdjusting
        }
    }

    func adjustWindowPadding(_ incoming: NSDirectionalEdgeInsets, for panel: NSWindow) -> NSDirectionalEdgeInsets? {
        guard !isAdjustingFrame, !isInactiveSiblingPanel(panel), hasInWindowShadowPadding(for: panel) else { return nil }
        let desired = GGSpotlightMetrics.windowPadding(docked: dockMachine.isDocked)
        if abs(incoming.top - desired.top) > 0.25
            || abs(incoming.leading - desired.leading) > 0.25
            || abs(incoming.bottom - desired.bottom) > 0.25
            || abs(incoming.trailing - desired.trailing) > 0.25 {
            return desired
        }
        return nil
    }

    func allowedWindowPadding(for panel: NSWindow) -> NSDirectionalEdgeInsets? {
        guard !isInactiveSiblingPanel(panel), hasInWindowShadowPadding(for: panel) else { return nil }
        return GGSpotlightMetrics.windowPadding(docked: dockMachine.isDocked)
    }
    var mouseLocationProvider: () -> CGPoint = { NSEvent.mouseLocation }
    var screenListProvider: () -> [GGSpotlightScreenInfo] = { NSScreen.screens.map(GGSpotlightScreenInfo.init) }
    var mainScreenInfoProvider: () -> GGSpotlightScreenInfo? = { NSScreen.main.map(GGSpotlightScreenInfo.init) }
    var panelScreenInfoProvider: (NSWindow) -> GGSpotlightScreenInfo? = { $0.screen.map(GGSpotlightScreenInfo.init) }
    private var preparedTargetScreenInfo: GGSpotlightScreenInfo?
    private var dockEnabled = true
    private var cachedGeometry: SpotlightGeometryReply?
    private var lastDockedPaddedOrigin: CGPoint = .zero
    private var lastDockedUnpaddedSize: CGSize = .zero
    private var floatingTopCenter: CGPoint?
    private var shouldUseDefaultFloatingOrigin = false
    private var dragStartMouse: CGPoint = .zero
    private weak var activePanel: NSWindow?
    private var dragSample = GGSpotlightDragSample()
    private var dockLink: CADisplayLink?
    private var dockDelta = CGPoint.zero
    private var dockX = GGSpring(value: 0, velocity: 0)
    private var dockY = GGSpring(value: 0, velocity: 0)
    private var localMouseUpMonitor: Any?
    private var sentDraggingOut = false

    private func removeDragMouseUpMonitor() {
        if let monitor = localMouseUpMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseUpMonitor = nil
        }
    }

    private func resetPanelDragging(on panel: NSWindow) {
        guard panel.responds(to: Self.selSetDragging),
              let method = class_getInstanceMethod(type(of: panel), Self.selSetDragging),
              let enc = method_getTypeEncoding(method),
              strcmp(enc, "v20@0:8c16") == 0 else { return }
        let imp = method_getImplementation(method)
        typealias SetBoolIMP = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(imp, to: SetBoolIMP.self)(panel, Self.selSetDragging, false)
    }

    private func cancelActiveDrag(on panel: NSWindow?) {
        removeDragMouseUpMonitor()
        stopDockMotion()
        if dockMachine.isDragging {
            dockMachine.cancelDrag()
        }
        if let panel {
            resetPanelDragging(on: panel)
        }
    }

    private func installDragMouseUpMonitor(for panel: NSWindow) {
        removeDragMouseUpMonitor()
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self, weak panel] event in
            guard let self else { return event }
            guard let panel, self.activePanel === panel, self.dockMachine.isDragging else {
                self.removeDragMouseUpMonitor()
                return event
            }
            self.handleMouseUp(on: panel)
            // If a subview swallowed -[SPSpotlightPanel mouseUp:], SPSpotlightPanel._dragging would remain YES
            // and block subsequent -[SPSpotlightPanel mouseDown:] drags; clear it once event dispatch unwinds.
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, let panel, !self.dockMachine.isDragging else { return }
                self.resetPanelDragging(on: panel)
            }
            return event
        }
    }

    private func stopDockMotion() {
        dockLink?.invalidate()
        dockLink = nil
    }

    private func startDockMotion(panel: NSWindow, from start: CGPoint, screen: NSScreen) {
        stopDockMotion()
        dockDelta = CGPoint(x: lastDockedPaddedOrigin.x - start.x, y: lastDockedPaddedOrigin.y - start.y)
        guard hypot(dockDelta.x, dockDelta.y) > 1 else { return }
        dockX = GGSpring(value: 0, velocity: GGSpotlightDragSample.relativeVelocity(dragSample.velocity.x, delta: dockDelta.x))
        dockY = GGSpring(value: 0, velocity: GGSpotlightDragSample.relativeVelocity(dragSample.velocity.y, delta: dockDelta.y))
        let link = screen.displayLink(target: self, selector: #selector(stepDockMotion(_:)))
        dockLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func stepDockMotion(_ link: CADisplayLink) {
        guard link === dockLink, let panel = activePanel, isPanelActive, isDocked, !dockMachine.isDragging,
              panel.isVisible, !isCloseMorphOrHandoffActive else { stopDockMotion(); return }
        // MacIslandMitosis 0x2663f5df4/5e44: duration/bounce -> response/ratio for unit mass.
        let dt = link.duration > 0 ? link.duration : 1.0 / 60
        dockX.step(to: 1, response: 0.48, damping: 0.80, dt: dt)
        dockY.step(to: 1, response: 0.38, damping: 0.85, dt: dt)
        let finished = dockX.settled(target: 1) && dockY.settled(target: 1)
        let point = finished ? lastDockedPaddedOrigin : CGPoint(
            x: lastDockedPaddedOrigin.x - dockDelta.x * (1 - dockX.value),
            y: lastDockedPaddedOrigin.y - dockDelta.y * (1 - dockY.value))
        isAdjustingFrame = true
        panel.setFrameOrigin(point)
        isAdjustingFrame = false
        if finished { stopDockMotion(); syncFrame(for: panel) }
    }

    private static let selReleaseKeyFocus = NSSelectorFromString("_releaseKeyFocus")
    private var releasedKeyFocusForClose = false
    var keyFocusReleaser: (() -> Int32)?
    var appDeactivator: (() -> Void)?

    private var isAdjustingFrame = false
    private(set) var isPanelActive = false
    private var isClosingPendingGeometry = false
    private var immediateDismissDepth = 0
    private var islandNotifiedActive: Bool { islandClient.claim != nil }
    private var pendingOrigOrderOut: (() -> Void)?
    private var pendingDeferredDismiss: (invoke: () -> Void, cancel: () -> Void)?

    private func drainStolenKeyFocus(deactivateIfActive: Bool = false) {
        if let releaser = keyFocusReleaser {
            for _ in 0..<8 {
                if releaser() != 0 { break }
            }
        } else if let app = NSApp,
                  NSStringFromClass(type(of: app)) == "SPApplication",
                  app.responds(to: Self.selReleaseKeyFocus),
                  let imp = class_getMethodImplementation(type(of: app), Self.selReleaseKeyFocus) {
            typealias ReleaseIMP = @convention(c) (AnyObject, Selector) -> Int32
            let fn = unsafeBitCast(imp, to: ReleaseIMP.self)
            for _ in 0..<8 {
                if fn(app, Self.selReleaseKeyFocus) != 0 { break }
            }
        }
        if deactivateIfActive {
            if let deactivator = appDeactivator {
                deactivator()
            } else if let app = NSApp,
                      NSStringFromClass(type(of: app)) == "SPApplication",
                      app.isActive {
                app.deactivate()
            }
        }
    }

    private func flushDeferredDismiss(for panel: NSWindow) {
        panel.ignoresMouseEvents = false
        let deferred = pendingDeferredDismiss
        pendingDeferredDismiss = nil
        let runOrderOut = pendingOrigOrderOut
        pendingOrigOrderOut = nil
        if let deferred {
            isRunningDeferredDismiss = true
            deferred.invoke()
            isRunningDeferredDismiss = false
        } else {
            runOrderOut?()
        }
    }

    private func hasAnyOtherVisibleKeySpotlightWindow(excluding panel: NSWindow) -> Bool {
        guard let windows = NSApp?.windows else { return false }
        return windows.contains { w in
            w !== panel
                && NSStringFromClass(type(of: w)).contains("SPSpotlightPanel")
                && w.isVisible
                && w.isKeyWindow
        }
    }
    private var handoffLink: CADisplayLink?
    private var pendingHandoffWorkItem: DispatchWorkItem? {
        didSet {
            handoffLink?.invalidate()
            handoffLink = nil
        }
    }

    @objc private func handoffFrame(_ link: CADisplayLink) {
        guard link === handoffLink else { return }
        handoffLink?.invalidate()
        handoffLink = nil
        pendingHandoffWorkItem?.perform()
    }
    private var isRunningDeferredDismiss = false

    private var isCloseMorphOrHandoffActive: Bool {
        isClosingPendingGeometry || platterManager.isMorphingClose || platterManager.isFloatingClosing || pendingHandoffWorkItem != nil
    }

    func beginImmediateDismiss() {
        immediateDismissDepth += 1
    }

    func endImmediateDismiss() {
        if immediateDismissDepth > 0 { immediateDismissDepth -= 1 }
    }

    func setPreparedTargetScreen(_ screen: NSScreen?) {
        preparedTargetScreenInfo = screen.map(GGSpotlightScreenInfo.init)
    }

    func setPreparedTargetScreenInfo(_ info: GGSpotlightScreenInfo?) {
        preparedTargetScreenInfo = info
    }

    private func screenInfo(for displayID: UInt32) -> GGSpotlightScreenInfo? {
        guard displayID != 0 else { return nil }
        return screenListProvider().first(where: { $0.displayID == displayID })
    }

    private func resolveTargetScreen(for panel: NSWindow, pullDisplay: UInt32?) -> GGSpotlightScreenInfo? {
        let screens = screenListProvider()
        if let pullDisplay, let match = screens.first(where: { $0.displayID == pullDisplay }) {
            return match
        }
        if let prepared = preparedTargetScreenInfo,
           screens.isEmpty || screens.contains(where: { $0.displayID == prepared.displayID }) {
            return prepared
        }
        if let main = mainScreenInfoProvider() {
            return main
        }
        return panelScreenInfoProvider(panel)
    }

    private func dragTargetScreen(for panel: NSWindow, mouse: CGPoint) -> GGSpotlightScreenInfo? {
        screenListProvider().first(where: { $0.frame.contains(mouse) })
            ?? panelScreenInfoProvider(panel)
            ?? mainScreenInfoProvider()
    }

    /// Only an invocation can transfer ownership. An outgoing sibling can still be visible during layout.
    private func isInactiveSiblingPanel(_ panel: NSWindow) -> Bool {
        guard let active = activePanel, active !== panel else { return false }
        return isPanelActive || isCloseMorphOrHandoffActive
    }

    var isDocked: Bool { dockMachine.isDocked }
    var isDragging: Bool { dockMachine.isDragging }

    func updateAppsGesture(panel: NSWindow, active: Bool) {
        guard activePanel === panel, isPanelActive, dockMachine.isDocked, !isCloseMorphOrHandoffActive else { return }
        platterManager.updateAppsGesture(panel: panel, active: active)
    }

    func ownsDockedPanel(_ panel: NSWindow) -> Bool {
        activePanel === panel && dockMachine.isDocked && (isPanelActive || isCloseMorphOrHandoffActive)
    }

    func shouldToggle(for request: SpotlightVisibilityRequest) -> Bool {
        if let session = request.hideSession {
            return isPanelActive && isDocked && !isCloseMorphOrHandoffActive
                && islandClient.claim?.displayID == request.displayID && islandClient.session == UInt64(session)
        }
        // A detached panel is already open even though the Island router reports idle.
        return !isPanelActive && !isCloseMorphOrHandoffActive && activePanel?.isVisible != true
    }

    private var visibilityToken: Int32 = NOTIFY_TOKEN_INVALID
    private var invokingPullDisplay: UInt32?
    private var lazyInvocation: (reset: Bool, pullDisplay: UInt32?, reason: UInt64)?
    private var closingPullSession: UInt32?

    func observeVisibility(name: String = spotlightVisibilityNotificationName, toggle: @escaping (NSScreen) -> Void) {
        guard visibilityToken == NOTIFY_TOKEN_INVALID else { return }
        notify_register_dispatch(name, &visibilityToken, .main) { [weak self] token in
            var state: UInt64 = 0
            guard let self, notify_get_state(token, &state) == NOTIFY_STATUS_OK,
                  let request = SpotlightVisibilityRequest(state: state), self.shouldToggle(for: request),
                  let screen = NSScreen.screens.first(where: { Self.displayID(for: $0) == request.displayID }) else { return }
            self.invokingPullDisplay = request.hideSession == nil ? request.displayID : nil
            self.closingPullSession = request.hideSession
            defer { self.invokingPullDisplay = nil; self.closingPullSession = nil }
            toggle(screen)
        }
    }

    deinit {
        removeDragMouseUpMonitor()
        if visibilityToken != NOTIFY_TOKEN_INVALID { notify_cancel(visibilityToken) }
    }

    func setDockEnabled(_ enabled: Bool) {
        let wasEnabled = dockEnabled
        dockEnabled = enabled
        if !enabled {
            let panel = activePanel
            cancelActiveDrag(on: panel)
            sentDraggingOut = false
            let session = islandClient.session
            if let panel, islandNotifiedActive, !isCloseMorphOrHandoffActive {
                notifyIslandDismissed(for: panel)
                guard session == islandClient.session, !dockEnabled else { return }
            }
            cachedGeometry = nil
            floatingTopCenter = nil
            shouldUseDefaultFloatingOrigin = true
            _ = dockMachine.prepareInvoke(dockEnabled: false, islandAvailable: false, displayID: 0, resetPosition: false)
            platterManager.appsGesture = .none
            if wasEnabled, let panel, isPanelActive, !isCloseMorphOrHandoffActive {
                platterManager.cancelMorphToIdle(panel: panel)
                platterManager.setDragInCollapsed(false, panel: panel, animateRestore: false)
                applyDesiredWindowPadding(to: panel, docked: false)
                panel.level = GGSpotlightMetrics.nativeSpotlightLevel
                syncFrame(for: panel)
            }
        } else if !wasEnabled {
            shouldUseDefaultFloatingOrigin = false
        }
    }

    func standardWindowWidth() -> Double {
        Double(GGSpotlightMetrics.collapsedWidth(docked: dockMachine.isDocked))
    }

    func heightCollapsed() -> Double {
        Double(GGSpotlightMetrics.collapsedHeight(docked: dockMachine.isDocked))
    }

    func separatorHeight() -> Double {
        Double(GGSpotlightMetrics.platterGap)
    }

    func windowCornerRadius() -> Double {
        Double(dockMachine.isDocked ? GGSpotlightMetrics.dockedCornerRadius : GGSpotlightMetrics.campoCornerRadius)
    }

    func unpaddedFrame(of panel: NSWindow) -> CGRect {
        let raw = panel.frame
        guard panel.responds(to: Self.selUnpaddedFrame),
              let imp = class_getMethodImplementation(type(of: panel), Self.selUnpaddedFrame) else {
            return raw
        }
        typealias FrameIMP = @convention(c) (AnyObject, Selector, NSRect) -> NSRect
        return unsafeBitCast(imp, to: FrameIMP.self)(panel, Self.selUnpaddedFrame, raw)
    }

    private func paddedFrame(of panel: NSWindow, for unpadded: CGRect) -> CGRect {
        guard panel.responds(to: Self.selPaddedFrame),
              let imp = class_getMethodImplementation(type(of: panel), Self.selPaddedFrame) else {
            return unpadded
        }
        typealias FrameIMP = @convention(c) (AnyObject, Selector, NSRect) -> NSRect
        return unsafeBitCast(imp, to: FrameIMP.self)(panel, Self.selPaddedFrame, unpadded)
    }

    private func setDragOffset(_ offset: CGPoint, on panel: NSWindow) {
        guard panel.responds(to: Self.selSetDragOffset),
              let imp = class_getMethodImplementation(type(of: panel), Self.selSetDragOffset) else { return }
        typealias SetPointIMP = @convention(c) (AnyObject, Selector, NSPoint) -> Void
        unsafeBitCast(imp, to: SetPointIMP.self)(panel, Self.selSetDragOffset, offset)
    }

    private func setShouldCenter(_ shouldCenter: Bool, on panel: NSWindow) {
        guard panel.responds(to: Self.selSetShouldCenter),
              let imp = class_getMethodImplementation(type(of: panel), Self.selSetShouldCenter) else { return }
        typealias SetBoolIMP = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(imp, to: SetBoolIMP.self)(panel, Self.selSetShouldCenter, shouldCenter)
    }

    private func topPillScreenRect(from unpadded: CGRect, docked: Bool) -> CGRect {
        GGSpotlightMetrics.searchRect(in: unpadded, docked: docked,
                                      height: GGSpotlightMetrics.collapsedHeight(docked: docked), isFlipped: false)
    }

    func configurePanel(_ panel: NSWindow) {
        if isInactiveSiblingPanel(panel) { return }
        activePanel = panel
        applyDesiredWindowPadding(to: panel, docked: dockMachine.isDocked)
        let unpadded = unpaddedFrame(of: panel)
        platterManager.sync(panel: panel, docked: dockMachine.isDocked, unpaddedSize: unpadded.size, sensorSize: cachedGeometry?.sensorRect.cgRect.size)
    }

    private func targetUnpaddedSize(for current: CGSize, docked: Bool) -> CGSize {
        let targetW = (current.width > 10 && current.width <= 650.0)
            ? GGSpotlightMetrics.collapsedWidth(docked: docked)
            : max(current.width, GGSpotlightMetrics.collapsedWidth(docked: docked))
        let targetH = GGSpotlightMetrics.isCollapsed(height: current.height)
            ? GGSpotlightMetrics.collapsedHeight(docked: docked)
            : max(current.height, GGSpotlightMetrics.collapsedHeight(docked: docked))
        return CGSize(width: targetW, height: targetH)
    }

    func contentInvalidated(for panel: NSWindow, deferred: Bool = false) {
        if isInactiveSiblingPanel(panel) { return }
        if deferred {
            guard activePanel === panel, isPanelActive, panel.isVisible else { return }
        }
        activePanel = panel
        syncFrame(for: panel)
    }

    private func ensurePanelSizeBounds(_ targetPaddedSize: CGSize, on panel: NSWindow) {
        let curMin = panel.minSize
        if curMin.width > targetPaddedSize.width || curMin.height > targetPaddedSize.height {
            panel.minSize = NSSize(
                width: min(curMin.width, targetPaddedSize.width),
                height: min(curMin.height, targetPaddedSize.height)
            )
        }
        let curMax = panel.maxSize
        if curMax.width < targetPaddedSize.width || curMax.height < targetPaddedSize.height {
            panel.maxSize = NSSize(
                width: max(curMax.width, targetPaddedSize.width),
                height: max(curMax.height, targetPaddedSize.height)
            )
        }
    }

    private func defaultFloatingOrigin(for size: CGSize, panel: NSWindow, screen: GGSpotlightScreenInfo?) -> CGPoint {
        let targetScreen = screen ?? panelScreenInfoProvider(panel) ?? mainScreenInfoProvider()
        if let nsScreen = targetScreen?.nsScreen,
           panel.responds(to: Self.selDefaultPositionOrigin),
           let imp = class_getMethodImplementation(type(of: panel), Self.selDefaultPositionOrigin) {
            typealias DefaultOriginIMP = @convention(c) (AnyObject, Selector, NSSize, AnyObject) -> NSPoint
            let origin = unsafeBitCast(imp, to: DefaultOriginIMP.self)(panel, Self.selDefaultPositionOrigin, size, nsScreen)
            if origin.x.isFinite && origin.y.isFinite && (origin.x != 0 || origin.y != 0) {
                return CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
            }
        }
        let vf = targetScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
        let x = (vf.midX - size.width * 0.5).rounded()
        let y = (vf.minY + vf.height * 0.72 - size.height).rounded()
        return CGPoint(x: x, y: y)
    }

    private func clampedFloatingOrigin(anchor: CGPoint, size: CGSize, screen: GGSpotlightScreenInfo?) -> CGPoint {
        var x = (anchor.x - size.width * 0.5).rounded()
        var y = (anchor.y - size.height).rounded()
        if let s = screen ?? mainScreenInfoProvider() {
            let pad = GGSpotlightMetrics.edgePadding
            let df = s.frame
            let vf = s.visibleFrame
            let minX = df.minX + pad
            let maxX = max(minX, df.maxX - pad - size.width)
            x = min(max(x, minX), maxX)
            let minY = vf.minY + pad
            let maxY = max(minY, vf.maxY - pad - size.height)
            y = min(max(y, minY), maxY)
        }
        return CGPoint(x: x, y: y)
    }

    /// Prevents SPSpotlightPanel.didInvalidateContent's setMinSize:(w, 56) from clamping below 90/86 pt Campo pill height.
    /// Computes padding delta via paddedFrameWithFrame: (never unpaddedFrameWithFrame:, which SPSpotlightPanel clamps up to heightCollapsed).
    func adjustMinSize(_ size: NSSize, for panel: NSWindow) -> NSSize? {
        guard !isInactiveSiblingPanel(panel) else { return nil }
        guard size.width > 10 || size.height > 10 else { return nil }
        let docked = dockMachine.isDocked
        let targetW = GGSpotlightMetrics.collapsedWidth(docked: docked)
        let targetH = GGSpotlightMetrics.collapsedHeight(docked: docked)
        let targetPadded = paddedFrame(of: panel, for: CGRect(x: 0, y: 0, width: targetW, height: targetH)).size
        let padW = max(0, targetPadded.width - targetW)
        let padH = max(0, targetPadded.height - targetH)
        let rawUnpaddedW = max(0, size.width - padW)
        let rawUnpaddedH = max(0, size.height - padH)
        var newW = size.width
        var newH = size.height
        if rawUnpaddedW > 10 && rawUnpaddedW <= 650.0 { newW = min(size.width, targetPadded.width) }
        if rawUnpaddedH > 10 && rawUnpaddedH <= 120.0 { newH = targetPadded.height }
        guard abs(newW - size.width) > 0.5 || abs(newH - size.height) > 0.5 else { return nil }
        return NSSize(width: newW, height: newH)
    }

    /// Prevents SPSpotlightPanel.didInvalidateContent's setMaxSize:(w, 56) from slicing the bottom half off our 90/86 pt pill!
    /// Compares raw incoming size directly against paddedFrame(targetW, targetH) because SPSpotlightPanel.unpaddedSize: clamps upward.
    func adjustMaxSize(_ size: NSSize, for panel: NSWindow) -> NSSize? {
        guard !isInactiveSiblingPanel(panel) else { return nil }
        guard size.width > 10 || size.height > 10 else { return nil }
        let docked = dockMachine.isDocked
        let targetW = GGSpotlightMetrics.collapsedWidth(docked: docked)
        let targetH = GGSpotlightMetrics.collapsedHeight(docked: docked)
        let minAllowed = paddedFrame(of: panel, for: CGRect(x: 0, y: 0, width: targetW, height: targetH)).size
        var newW = size.width
        var newH = size.height
        if newW > 10 && newW < minAllowed.width { newW = minAllowed.width }
        if newH > 10 && newH < minAllowed.height { newH = minAllowed.height }
        guard abs(newW - size.width) > 0.5 || abs(newH - size.height) > 0.5 else { return nil }
        return NSSize(width: newW, height: newH)
    }

    /// Pre-adjusts incoming setFrame: rects BEFORE AppKit moves the window so Spotlight never flashes, clips, or jumps.
    func adjustIncomingFrame(_ frameRect: NSRect, for panel: NSWindow) -> NSRect? {
        guard !isAdjustingFrame, !dockMachine.isDragging, !isInactiveSiblingPanel(panel) else { return nil }
        let unpadded = unpaddedRect(for: frameRect, on: panel)
        guard unpadded.width > 10, unpadded.height > 10 else { return nil }
        let docked = dockMachine.isDocked
        let desiredSize = targetUnpaddedSize(for: unpadded.size, docked: docked)

        if case let .docked(displayID) = dockMachine.state,
           let geom = cachedGeometry, geom.ok, geom.islandAvailable,
           let screen = screenInfo(for: displayID) ?? panelScreenInfoProvider(panel) ?? mainScreenInfoProvider() {
            let targetOrigin = GGSpotlightMetrics.dockedOrigin(
                windowSize: desiredSize,
                sensorRect: geom.sensorRect.cgRect,
                displayFrame: screen.frame
            )
            let targetPadded = paddedFrame(of: panel, for: CGRect(origin: targetOrigin, size: desiredSize))
            ensurePanelSizeBounds(targetPadded.size, on: panel)
            if dockLink != nil {
                lastDockedPaddedOrigin = targetPadded.origin
                lastDockedUnpaddedSize = desiredSize
                return targetPadded.offsetBy(dx: -dockDelta.x * (1 - dockX.value), dy: -dockDelta.y * (1 - dockY.value))
            }
            if abs(frameRect.minX - targetPadded.minX) > 0.5
                || abs(frameRect.minY - targetPadded.minY) > 0.5
                || abs(frameRect.width - targetPadded.width) > 0.5
                || abs(frameRect.height - targetPadded.height) > 0.5 {
                lastDockedPaddedOrigin = targetPadded.origin
                lastDockedUnpaddedSize = desiredSize
                return targetPadded
            }
        } else {
            // Floating mode: keep top-center anchor frozen across search expansion/collapse so Spotlight never jumps X or Y.
            let currentUnpadded = unpaddedFrame(of: panel)
            let anchor: CGPoint
            if let locked = floatingTopCenter, isPanelActive {
                anchor = locked
            } else if currentUnpadded.width > 10 && currentUnpadded.height > 10 && isPanelActive {
                anchor = CGPoint(x: currentUnpadded.midX, y: currentUnpadded.maxY)
                floatingTopCenter = anchor
            } else {
                anchor = CGPoint(x: unpadded.midX, y: unpadded.maxY)
            }
            let newOrigin = clampedFloatingOrigin(anchor: anchor, size: desiredSize, screen: panelScreenInfoProvider(panel) ?? mainScreenInfoProvider())
            let targetPadded = paddedFrame(of: panel, for: CGRect(origin: newOrigin, size: desiredSize))
            ensurePanelSizeBounds(targetPadded.size, on: panel)
            if abs(frameRect.minX - targetPadded.minX) > 0.5
                || abs(frameRect.minY - targetPadded.minY) > 0.5
                || abs(frameRect.width - targetPadded.width) > 0.5
                || abs(frameRect.height - targetPadded.height) > 0.5 {
                return targetPadded
            }
        }
        return nil
    }

    /// Pre-adjusts incoming setFrameOrigin: calls BEFORE AppKit moves the window so Spotlight stays pinned across search.
    func adjustIncomingOrigin(_ point: NSPoint, for panel: NSWindow) -> NSPoint? {
        guard !isAdjustingFrame, !dockMachine.isDragging, !isInactiveSiblingPanel(panel) else { return nil }
        if dockLink != nil { return panel.frame.origin }
        let unpadded = unpaddedFrame(of: panel)
        guard unpadded.width > 10, unpadded.height > 10 else { return nil }

        if case let .docked(displayID) = dockMachine.state,
           let geom = cachedGeometry, geom.ok, geom.islandAvailable,
           let screen = screenInfo(for: displayID) ?? panelScreenInfoProvider(panel) ?? mainScreenInfoProvider() {
            let desiredSize = targetUnpaddedSize(for: unpadded.size, docked: true)
            let targetOrigin = GGSpotlightMetrics.dockedOrigin(
                windowSize: desiredSize,
                sensorRect: geom.sensorRect.cgRect,
                displayFrame: screen.frame
            )
            let targetPadded = paddedFrame(of: panel, for: CGRect(origin: targetOrigin, size: desiredSize))
            if abs(point.x - targetPadded.minX) > 0.5 || abs(point.y - targetPadded.minY) > 0.5 {
                lastDockedPaddedOrigin = targetPadded.origin
                return targetPadded.origin
            }
        } else if isPanelActive, let anchor = floatingTopCenter {
            let desiredSize = targetUnpaddedSize(for: unpadded.size, docked: false)
            let newOrigin = clampedFloatingOrigin(anchor: anchor, size: desiredSize, screen: panelScreenInfoProvider(panel) ?? mainScreenInfoProvider())
            let targetPadded = paddedFrame(of: panel, for: CGRect(origin: newOrigin, size: desiredSize))
            if abs(point.x - targetPadded.minX) > 0.5 || abs(point.y - targetPadded.minY) > 0.5 {
                return targetPadded.origin
            }
        }
        return nil
    }

    private func unpaddedRect(for frameRect: NSRect, on panel: NSWindow) -> CGRect {
        guard panel.responds(to: Self.selUnpaddedFrame),
              let imp = class_getMethodImplementation(type(of: panel), Self.selUnpaddedFrame) else {
            return frameRect
        }
        typealias FrameIMP = @convention(c) (AnyObject, Selector, NSRect) -> NSRect
        return unsafeBitCast(imp, to: FrameIMP.self)(panel, Self.selUnpaddedFrame, frameRect)
    }

    func syncFrame(for panel: NSWindow) {
        if isInactiveSiblingPanel(panel) { return }
        if isCloseMorphOrHandoffActive { return }
        activePanel = panel
        if isAdjustingFrame {
            platterManager.hasInWindowShadowPadding = hasInWindowShadowPadding(for: panel)
            platterManager.sync(panel: panel, docked: dockMachine.isDocked, unpaddedSize: unpaddedFrame(of: panel).size, sensorSize: cachedGeometry?.sensorRect.cgRect.size)
            return
        }
        let docked = dockMachine.isDocked
        if !dockMachine.isDragging {
            applyDesiredWindowPadding(to: panel, docked: docked)
        } else {
            platterManager.hasInWindowShadowPadding = hasInWindowShadowPadding(for: panel)
        }
        var unpadded = unpaddedFrame(of: panel)

        // Clamp standard 640 pt Spotlight width to 480 (docked) / 520 (floating) and collapsed height to 90 / 86.
        if unpadded.width > 10 && unpadded.height > 10 && !dockMachine.isDragging {
            let desiredSize = targetUnpaddedSize(for: unpadded.size, docked: docked)
            if abs(unpadded.width - desiredSize.width) > 0.5 || abs(unpadded.height - desiredSize.height) > 0.5 {
                let newOrigin: CGPoint
                if case let .docked(displayID) = dockMachine.state,
                   let geom = cachedGeometry, geom.ok, geom.islandAvailable,
                   let screen = screenInfo(for: displayID) ?? panelScreenInfoProvider(panel) ?? mainScreenInfoProvider() {
                    newOrigin = GGSpotlightMetrics.dockedOrigin(
                        windowSize: desiredSize,
                        sensorRect: geom.sensorRect.cgRect,
                        displayFrame: screen.frame
                    )
                } else {
                    let anchor = floatingTopCenter ?? CGPoint(x: unpadded.midX, y: unpadded.maxY)
                    newOrigin = clampedFloatingOrigin(anchor: anchor, size: desiredSize, screen: panelScreenInfoProvider(panel) ?? mainScreenInfoProvider())
                }
                let targetPadded = paddedFrame(of: panel, for: CGRect(origin: newOrigin, size: desiredSize))
                isAdjustingFrame = true
                ensurePanelSizeBounds(targetPadded.size, on: panel)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                panel.setFrame(targetPadded, display: true)
                CATransaction.commit()
                isAdjustingFrame = false
                unpadded = unpaddedFrame(of: panel)
            }
        }

        platterManager.sync(panel: panel, docked: docked, unpaddedSize: unpadded.size, sensorSize: cachedGeometry?.sensorRect.cgRect.size)

        // NEVER send .frameChanged to GGIsland after Spotlight has been dismissed / ordered out!
        guard isPanelActive && panel.isVisible else { return }

        if case let .docked(displayID) = dockMachine.state, !dockMachine.isDragging, dockLink == nil {
            if panel.level != GGSpotlightMetrics.dockedSpotlightLevel {
                panel.level = GGSpotlightMetrics.dockedSpotlightLevel
            }
            if let geom = cachedGeometry, geom.ok, geom.islandAvailable,
               let screen = screenInfo(for: displayID) ?? panelScreenInfoProvider(panel) ?? mainScreenInfoProvider() {
                // Keep top edge strictly pinned to sensor.maxY across collapse <-> expand without 40 pt drift.
                let targetUnpaddedOrigin = GGSpotlightMetrics.dockedOrigin(
                    windowSize: unpadded.size,
                    sensorRect: geom.sensorRect.cgRect,
                    displayFrame: screen.frame
                )
                let targetPadded = paddedFrame(of: panel, for: CGRect(origin: targetUnpaddedOrigin, size: unpadded.size))
                if abs(panel.frame.minX - targetPadded.minX) > 0.5 || abs(panel.frame.minY - targetPadded.minY) > 0.5 {
                    lastDockedPaddedOrigin = targetPadded.origin
                    isAdjustingFrame = true
                    panel.setFrameOrigin(targetPadded.origin)
                    isAdjustingFrame = false
                }
            }
            let updatedUnpadded = unpaddedFrame(of: panel)
            let pill = topPillScreenRect(from: updatedUnpadded, docked: true)
            let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: true)
            let session = islandClient.session
            let ack = islandClient.sendState(displayID: displayID, phase: .frameChanged, panelFrame: pill, cornerRadius: radius)
            // A restarted host no longer owns this invocation. A timeout alone does not establish that.
            if ack?.ok == false, islandClient.session == session, islandClient.claim?.session == session,
               islandClient.claim?.displayID == displayID, activePanel === panel, isPanelActive, !dockMachine.isDragging {
                fallBackToFloating(panel: panel)
            }
        }
    }

    func preferredDockedOrigin(for windowSize: CGSize, screen: NSScreen?) -> CGPoint? {
        guard dockMachine.isDocked, let targetScreen = screen ?? NSScreen.main else { return nil }
        let displayID = Self.displayID(for: targetScreen)
        let geom = refreshGeometry(displayID: displayID)
        guard let geom, geom.ok, geom.islandAvailable else { return nil }
        return GGSpotlightMetrics.dockedOrigin(
            windowSize: windowSize,
            sensorRect: geom.sensorRect.cgRect,
            displayFrame: targetScreen.frame
        )
    }

    func constrainedFrame(_ frameRect: NSRect, panel: NSWindow, toScreen screen: NSScreen?) -> NSRect? {
        guard let targetScreen = screen ?? NSScreen.main else { return nil }
        if dockMachine.isDocked || dockMachine.isDragging {
            // Allow Spotlight to cross the menu bar both while docked AND while dragging (eliminates 23 pt jump on detach/redock).
            let unpadded = unpaddedRect(for: frameRect, on: panel)
            let df = targetScreen.frame
            let minX = df.minX + GGSpotlightMetrics.edgePadding
            let maxX = max(minX, df.maxX - GGSpotlightMetrics.edgePadding - unpadded.width)
            let x = min(max(unpadded.origin.x, minX), maxX)
            let y = min(max(unpadded.origin.y, df.minY + GGSpotlightMetrics.edgePadding), df.maxY - unpadded.height)
            return paddedFrame(of: panel, for: CGRect(x: x, y: y, width: unpadded.width, height: unpadded.height))
        }
        // In floating mode with 64 pt in-window shadow padding, constrain the unpadded platter frame against
        // visibleFrame so AppKit's default NSWindow constraint does not shove Spotlight down by 64 pt near the menu bar.
        guard hasInWindowShadowPadding(for: panel) else { return nil }
        let unpadded = unpaddedRect(for: frameRect, on: panel)
        let df = targetScreen.frame
        let vf = targetScreen.visibleFrame
        let pad = GGSpotlightMetrics.edgePadding
        let minX = df.minX + pad
        let maxX = max(minX, df.maxX - pad - unpadded.width)
        let x = min(max(unpadded.origin.x, minX), maxX)
        let minY = vf.minY + pad
        let maxY = max(minY, vf.maxY - pad - unpadded.height)
        let y = min(max(unpadded.origin.y, minY), maxY)
        return paddedFrame(of: panel, for: CGRect(x: x, y: y, width: unpadded.width, height: unpadded.height))
    }

    /// Runs BEFORE MainWindowController calls [panel makeKeyAndOrderFront:nil] so there is ZERO center-of-screen flash.
    @discardableResult
    func willInvoke(panel: NSWindow?, resetPosition: Bool, reason: UInt64 = 0, pullDisplay explicitPullDisplay: UInt32? = nil) -> UInt64 {
        stopDockMotion()
        islandClient.beginSession()
        let session = islandClient.session
        let pullDisplay = explicitPullDisplay ?? invokingPullDisplay
        invokingPullDisplay = nil
        lazyInvocation = panel == nil ? (resetPosition, pullDisplay, reason) : nil
        if let panel {
            prepareInvocation(panel: panel, resetPosition: resetPosition, session: session, pullDisplay: pullDisplay, reason: reason)
            guard islandClient.session == session, activePanel === panel, isPanelActive else { return 0 }
        }
        return session
    }

    private func prepareInvocation(panel: NSWindow, resetPosition: Bool, session: UInt64, pullDisplay: UInt32? = nil, reason: UInt64 = 0) {
        cancelActiveDrag(on: panel)
        sentDraggingOut = false
        activePanel = panel
        let isAppsPinch = (reason == Self.appsPinchInvokeReason)
        platterManager.appsGesture = .none
        platterManager.isAwaitingPanelOrderFront = !panel.isVisible
        let wasClosing = isCloseMorphOrHandoffActive
        isClosingPendingGeometry = false
        pendingHandoffWorkItem?.cancel()
        pendingHandoffWorkItem = nil
        pendingOrigOrderOut = nil
        if let deferred = pendingDeferredDismiss {
            pendingDeferredDismiss = nil
            deferred.cancel()
        }
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1.0
        panel.contentView?.layer?.removeAllAnimations()
        isPanelActive = true
        platterManager.applyDarkAppearance(to: panel)
        if wasClosing && releasedKeyFocusForClose {
            releasedKeyFocusForClose = false
            panel.resignKey()
        } else {
            releasedKeyFocusForClose = false
        }
        let screen = resolveTargetScreen(for: panel, pullDisplay: pullDisplay)
        preparedTargetScreenInfo = nil
        let displayID = screen?.displayID ?? 0
        let fromPull = pullDisplay == displayID
        let geom = dockEnabled ? refreshGeometry(displayID: displayID, fromPull: fromPull) : nil
        guard session == islandClient.session, activePanel === panel, isPanelActive else { return }
        let islandReady = (geom?.ok == true && geom?.islandAvailable == true)
        let nextState = dockMachine.prepareInvoke(
            dockEnabled: dockEnabled,
            islandAvailable: islandReady,
            displayID: geom?.displayID ?? displayID,
            resetPosition: resetPosition || fromPull
        )

        // A willShow on the same screen replaces the previous owner without an intermediate idle frame.
        if let previous = islandClient.claim, nextState != .docked(displayID: previous.displayID) || screen == nil {
            notifyIslandDismissed(for: panel)
            guard session == islandClient.session, activePanel === panel, isPanelActive else { return }
        }
        if resetPosition || fromPull { floatingTopCenter = nil }

        if case let .docked(activeDisplay) = nextState, let geom, let screen {
            floatingTopCenter = nil
            platterManager.appsGesture = isAppsPinch ? .tracking : .none
            setShouldCenter(false, on: panel)
            applyDesiredWindowPadding(to: panel, docked: true)
            let unpadded = unpaddedFrame(of: panel)
            let targetSize = targetUnpaddedSize(for: unpadded.size, docked: true)
            let targetUnpaddedOrigin = GGSpotlightMetrics.dockedOrigin(
                windowSize: targetSize,
                sensorRect: geom.sensorRect.cgRect,
                displayFrame: screen.frame
            )
            let targetUnpadded = CGRect(origin: targetUnpaddedOrigin, size: targetSize)
            let targetPadded = paddedFrame(of: panel, for: targetUnpadded)
            lastDockedPaddedOrigin = targetPadded.origin
            lastDockedUnpaddedSize = targetSize
            panel.level = GGSpotlightMetrics.dockedSpotlightLevel
            isAdjustingFrame = true
            ensurePanelSizeBounds(targetPadded.size, on: panel)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrame(targetPadded, display: false)
            CATransaction.commit()
            isAdjustingFrame = false
            // Arm single-shell geometric morph at t=0 (exact inert pill solid black) BEFORE makeKeyAndOrderFront: runs;
            // when a Live Activity (Music, Timer, 2-pill split) is active, wait for 27.3 throughInert Leg 1 (~195 ms)
            // while GGIsland smoothly shrinks it into the hole, then expand Leg 2 cleanly.
            platterManager.beginDockedMorphOpen(
                panel: panel,
                sensorSize: geom.sensorRect.cgRect.size,
                inertSize: geom.inertRect?.cgRect.size ?? geom.sensorRect.cgRect.size,
                unpaddedSize: targetSize,
                startTimer: false,
                delayForLiveActivityCollapse: geom.hasActiveLiveActivity ?? false,
                usesTakeover: geom.supportsTakeoverSignal == true,
                pullSpeed: fromPull && activeDisplay == displayID ? (geom.pullSpeed ?? 0) : 0
            )
            let pill = topPillScreenRect(from: targetUnpadded, docked: true)
            let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: true)
            if geom.supportsTakeoverSignal == true {
                platterManager.awaitHostCollapse(panel: panel, session: session)
            }
            let ack = islandClient.sendState(displayID: activeDisplay, phase: .willShow, panelFrame: pill, cornerRadius: radius)
            guard session == islandClient.session, activePanel === panel, isPanelActive else { return }
            if ack?.ok != true { fallBackToFloating(panel: panel) }
        } else {
            platterManager.cancelMorphToIdle(panel: panel)
            applyDesiredWindowPadding(to: panel, docked: false)
            panel.level = GGSpotlightMetrics.nativeSpotlightLevel
            let unpadded = unpaddedFrame(of: panel)
            if unpadded.width > 10 && unpadded.height > 10 {
                let targetSize = targetUnpaddedSize(for: unpadded.size, docked: false)
                let targetScreen = screen ?? mainScreenInfoProvider() ?? panelScreenInfoProvider(panel)
                let leftNearMenuBar = targetScreen.map { unpadded.maxY > ($0.visibleFrame.maxY - 4.0) } ?? false
                let useDefaultPos = resetPosition
                    || shouldUseDefaultFloatingOrigin
                    || (floatingTopCenter == nil && (!dockEnabled || !islandReady || leftNearMenuBar))
                let anchor: CGPoint
                if useDefaultPos {
                    let defOrigin = defaultFloatingOrigin(for: targetSize, panel: panel, screen: targetScreen)
                    anchor = CGPoint(x: defOrigin.x + targetSize.width * 0.5, y: defOrigin.y + targetSize.height)
                    shouldUseDefaultFloatingOrigin = false
                } else {
                    anchor = floatingTopCenter ?? CGPoint(x: unpadded.midX, y: unpadded.maxY)
                }
                floatingTopCenter = anchor
                let targetOrigin = clampedFloatingOrigin(anchor: anchor, size: targetSize, screen: targetScreen)
                let targetPadded = paddedFrame(of: panel, for: CGRect(origin: targetOrigin, size: targetSize))
                isAdjustingFrame = true
                ensurePanelSizeBounds(targetPadded.size, on: panel)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                panel.setFrame(targetPadded, display: false)
                CATransaction.commit()
                isAdjustingFrame = false
                // Pre-sync floating dark glass + glassGradient before makeKeyAndOrderFront: so frame 0 never flashes white.
                platterManager.sync(panel: panel, docked: false, unpaddedSize: targetSize)
            }
        }
    }

    /// Runs immediately after MainWindowController.invokeSpotlight... returns (same runloop turn) to lock layout & glass.
    func didInvoke(panel: NSWindow, prepared: Bool = true) {
        // A lazy panel may only exist after the native invocation. A prepared panel must still own the call.
        let session = islandClient.session
        if !prepared {
            guard let intent = lazyInvocation else { return }
            lazyInvocation = nil
            prepareInvocation(panel: panel, resetPosition: intent.reset, session: session, pullDisplay: intent.pullDisplay, reason: intent.reason)
        }
        guard islandClient.session == session, activePanel === panel, isPanelActive else { return }
        platterManager.isAwaitingPanelOrderFront = false
        if !platterManager.isWaitingForTakeoverCollapse {
            panel.alphaValue = 1.0
        }
        panel.contentView?.layer?.removeAllAnimations()
        if !dockMachine.isDocked && floatingTopCenter == nil {
            let unpadded = unpaddedFrame(of: panel)
            if unpadded.width > 10 && unpadded.height > 10 {
                floatingTopCenter = CGPoint(x: unpadded.midX, y: unpadded.maxY)
            }
        }
        syncFrame(for: panel)
        guard session == islandClient.session, activePanel === panel, isPanelActive else { return }
        if dockMachine.isDocked {
            platterManager.startArmedMorphOpenIfNeeded(panel: panel)
        }
        // Re-sync on the next runloop turn after SwiftUI/AppKit finishes laying out SearchNavigationBar and GlassEffect layers.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.isPanelActive, self.activePanel === panel,
                  self.islandClient.session == session else { return }
            self.syncFrame(for: panel)
        }
    }

    private func fallBackToFloating(panel: NSWindow) {
        let session = islandClient.session
        cancelActiveDrag(on: panel)
        sentDraggingOut = false
        // A timeout may follow delivery. Release the attempted owner before falling back.
        notifyIslandDismissed(for: panel)
        guard session == islandClient.session, activePanel === panel, isPanelActive else { return }
        stopDockMotion()
        platterManager.appsGesture = .none
        platterManager.cancelMorphToIdle(panel: panel)
        _ = dockMachine.prepareInvoke(dockEnabled: dockEnabled, islandAvailable: false, displayID: 0, resetPosition: false)
        applyDesiredWindowPadding(to: panel, docked: false)
        panel.level = GGSpotlightMetrics.nativeSpotlightLevel
        shouldUseDefaultFloatingOrigin = true
        syncFrame(for: panel)
    }

    private func notifyIslandDismissed(for panel: NSWindow) {
        guard let displayID = islandClient.claim?.displayID else { return }
        let pill = topPillScreenRect(from: unpaddedFrame(of: panel), docked: dockMachine.isDocked)
        let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: dockMachine.isDocked)
        islandClient.sendState(displayID: displayID, phase: .dismissed, panelFrame: pill, cornerRadius: radius)
    }

    private func startDockedCloseMorph(panel: NSWindow, origOrderOut: (() -> Void)?, source: String) {
        pendingHandoffWorkItem?.cancel()
        pendingHandoffWorkItem = nil
        if let origOrderOut {
            pendingOrigOrderOut = origOrderOut
        }
        platterManager.resetCloseTrace(
            header: "=== GGSpotlight Close Trace @ \(Date()) pid=\(getpid()) source=\(source) visible=\(panel.isVisible) key=\(panel.isKeyWindow) docked=\(dockMachine.isDocked) ==="
        )
        let hadDraggingOut = sentDraggingOut
        cancelActiveDrag(on: panel)
        sentDraggingOut = false
        isPanelActive = false
        isClosingPendingGeometry = true
        panel.alphaValue = 1.0
        panel.contentView?.layer?.removeAllAnimations()
        panel.ignoresMouseEvents = true
        drainStolenKeyFocus(deactivateIfActive: false)
        releasedKeyFocusForClose = true
        panel.level = GGSpotlightMetrics.dockedSpotlightLevel
        let displayID: UInt32
        if case let .docked(id) = dockMachine.state {
            displayID = id
        } else {
            displayID = cachedGeometry?.displayID ?? (panelScreenInfoProvider(panel) ?? mainScreenInfoProvider())?.displayID ?? 0
        }
        let session = islandClient.session
        // If Spotlight was in rubberband / .draggingOut when close started (e.g. upward pull-to-close or Escape mid-drag),
        // snap panel back to canonical docked origin and send .redocked on frame 0 BEFORE the close morph runs so
        // IslandPanel transitions .draggingOut -> .active immediately and clears SpotlightMitosisGeometry.neck.
        if hadDraggingOut {
            if let geom = cachedGeometry, geom.ok, geom.islandAvailable,
               let screen = screenInfo(for: displayID) ?? panelScreenInfoProvider(panel) ?? mainScreenInfoProvider() {
                let unpadded = unpaddedFrame(of: panel)
                let dockedSize = targetUnpaddedSize(for: unpadded.size, docked: true)
                let targetUnpaddedOrigin = GGSpotlightMetrics.dockedOrigin(
                    windowSize: dockedSize,
                    sensorRect: geom.sensorRect.cgRect,
                    displayFrame: screen.frame
                )
                let targetPadded = paddedFrame(of: panel, for: CGRect(origin: targetUnpaddedOrigin, size: dockedSize))
                lastDockedPaddedOrigin = targetPadded.origin
                lastDockedUnpaddedSize = dockedSize
                if abs(panel.frame.minX - targetPadded.minX) > 0.5 || abs(panel.frame.minY - targetPadded.minY) > 0.5 {
                    isAdjustingFrame = true
                    panel.setFrameOrigin(targetPadded.origin)
                    isAdjustingFrame = false
                }
            }
            if let claimedDisplay = islandClient.claim?.displayID {
                let currentUnpadded = unpaddedFrame(of: panel)
                let pill = topPillScreenRect(from: currentUnpadded, docked: true)
                let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: true)
                _ = islandClient.sendState(displayID: claimedDisplay, phase: .redocked, panelFrame: pill, cornerRadius: radius)
                guard session == islandClient.session, activePanel === panel,
                      isClosingPendingGeometry,
                      pendingDeferredDismiss != nil || pendingOrigOrderOut != nil else {
                    if islandClient.session == session { isClosingPendingGeometry = false }
                    if !isPanelActive {
                        flushDeferredDismiss(for: panel)
                        endInvocation(for: panel)
                    }
                    return
                }
            }
        }
        let pull = closingPullSession.flatMap { UInt64($0) == session ? $0 : nil }
        closingPullSession = nil
        let fresh = displayID != 0 ? refreshGeometry(displayID: displayID, fromPull: pull != nil, hideSession: pull) : nil
        let latestGeom = fresh ?? cachedGeometry
        guard session == islandClient.session, activePanel === panel,
              isClosingPendingGeometry,
              pendingDeferredDismiss != nil || pendingOrigOrderOut != nil else {
            if islandClient.session == session { isClosingPendingGeometry = false }
            if !isPanelActive {
                flushDeferredDismiss(for: panel)
                endInvocation(for: panel)
            }
            return
        }
        isClosingPendingGeometry = false
        let sensorSize = latestGeom?.sensorRect.cgRect.size ?? CGSize(width: GGSpotlightMetrics.sensorCapWidth, height: 32.0)
        let inertSize = latestGeom?.inertRect?.cgRect.size ?? sensorSize
        let handoffAtCollision = latestGeom?.hasActiveLiveActivity ?? false
        platterManager.beginDockedMorphClose(
            panel: panel,
            sensorSize: sensorSize,
            inertSize: inertSize,
            handoffAtCollision: handoffAtCollision,
            pullSpeed: pull != nil && fresh?.displayID == displayID ? (fresh?.pullSpeed ?? 0) : 0
        ) { [weak self, weak panel] in
            guard let self, let panel else { return }
            if self.isPanelActive && self.islandClient.session != session { return }
            guard self.islandClient.session == session, self.activePanel === panel else {
                if !self.isPanelActive {
                    self.releasedKeyFocusForClose = false
                    self.flushDeferredDismiss(for: panel)
                    self.endInvocation(for: panel)
                }
                return
            }
            let handoffGen = self.platterManager.morphGeneration
            // Zero-blink handoff: notify GGIsland .dismissed FIRST while our solid black pill covers the sensor,
            // then hide panel alpha on the next frame BEFORE running gOrigDismissSpotlight(NO) (~61 ms) so
            // SPSpotlightPanel never obscures IslandPanel expanding back into Music / 2-pill Live Activity.
            let tNotify0 = CACurrentMediaTime()
            self.notifyIslandDismissed(for: panel)
            if self.isPanelActive && self.islandClient.session != session { return }
            guard self.islandClient.session == session, self.activePanel === panel,
                  self.platterManager.morphGeneration == handoffGen else {
                if !self.isPanelActive {
                    self.releasedKeyFocusForClose = false
                    self.flushDeferredDismiss(for: panel)
                    self.endInvocation(for: panel)
                }
                return
            }
            let notifyMs = (CACurrentMediaTime() - tNotify0) * 1000.0
            self.platterManager.appendCloseTrace(String(format: "HANDOFF_ISLAND_DISMISSED cost=%.2fms", notifyMs))
            let handoff = DispatchWorkItem { [weak self, weak panel] in
                guard let self, let panel else { return }
                if self.isPanelActive && self.islandClient.session != session { return }
                guard self.activePanel === panel, self.islandClient.session == session,
                      self.platterManager.morphGeneration == handoffGen else {
                    if !self.isPanelActive {
                        self.releasedKeyFocusForClose = false
                        self.flushDeferredDismiss(for: panel)
                        self.endInvocation(for: panel)
                    }
                    return
                }
                let tHandoff0 = CACurrentMediaTime()
                self.pendingHandoffWorkItem = nil
                panel.alphaValue = 0.0
                self.platterManager.hideShadowsAndResetEventShape(for: panel)
                self.releasedKeyFocusForClose = false
                self.flushDeferredDismiss(for: panel)
                guard self.islandClient.session == session, self.activePanel === panel else { return }
                panel.alphaValue = 1.0
                self.endInvocation(for: panel)
                let handoffMs = (CACurrentMediaTime() - tHandoff0) * 1000.0
                self.platterManager.appendCloseTrace(String(format: "HANDOFF_ORIG_DISMISS cost=%.2fms", handoffMs))
                if ProcessInfo.processInfo.environment["GG_SPOTLIGHT_TRACE"] != nil {
                    self.dumpCloseTrace()
                }
            }
            self.pendingHandoffWorkItem = handoff
            if let screen = panel.screen ?? NSScreen.main {
                let link = screen.displayLink(target: self, selector: #selector(self.handoffFrame(_:)))
                self.handoffLink = link
                link.add(to: .main, forMode: .common)
                // A paused display may not deliver the next frame. Allow one missed refresh,
                // not a second full close animation after the morph watchdog has already fired.
                let period = link.duration > 0 ? link.duration : 1 / Double(screen.maximumFramesPerSecond > 0 ? screen.maximumFramesPerSecond : 60)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2 * period) { [weak self, weak link] in
                    guard let self, let link, self.handoffLink === link else { return }
                    self.handoffFrame(link)
                }
            } else { DispatchQueue.main.async(execute: handoff) }
        }
    }

    func dumpCloseTrace() {
        let home = ProcessInfo.processInfo.environment["GG_HOME"] ?? NSHomeDirectory()
        let dir = (home as NSString).appendingPathComponent("Library/Logs/GoldenGate")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let outPath = (dir as NSString).appendingPathComponent("spotlight-close-trace.txt")
        let lines = platterManager.lastCloseTrace.isEmpty
            ? ["=== GGSpotlight Close Trace @ \(Date()) pid=\(getpid()) (no close captured yet) ==="]
            : platterManager.lastCloseTrace
        try? (lines.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
    }

    private func startFloatingCloseFade(panel: NSWindow, source: String) {
        pendingHandoffWorkItem?.cancel()
        pendingHandoffWorkItem = nil
        cancelActiveDrag(on: panel)
        sentDraggingOut = false
        platterManager.resetCloseTrace(
            header: "=== GGSpotlight Close Trace @ \(Date()) pid=\(getpid()) source=\(source)_floating visible=\(panel.isVisible) key=\(panel.isKeyWindow) docked=false ==="
        )
        isPanelActive = false
        panel.alphaValue = 1.0
        panel.contentView?.layer?.removeAllAnimations()
        panel.ignoresMouseEvents = true
        drainStolenKeyFocus(deactivateIfActive: false)
        releasedKeyFocusForClose = true
        let session = islandClient.session
        platterManager.beginFloatingCloseFade(panel: panel) { [weak self, weak panel] in
            guard let self, let panel else { return }
            if self.isPanelActive && self.islandClient.session != session { return }
            guard self.activePanel === panel, self.islandClient.session == session else {
                if !self.isPanelActive {
                    self.releasedKeyFocusForClose = false
                    self.flushDeferredDismiss(for: panel)
                    self.endInvocation(for: panel)
                }
                return
            }
            self.platterManager.hideShadowsAndResetEventShape(for: panel)
            self.releasedKeyFocusForClose = false
            self.flushDeferredDismiss(for: panel)
            guard self.islandClient.session == session, self.activePanel === panel else { return }
            self.endInvocation(for: panel)
            if self.islandClient.session == session { self.platterManager.cancelMorphToIdle(panel: panel) }
        }
    }

    /// Defers docked & floating `dismissSpotlightWithAnimated:completion:` until our Campo close transition finishes
    /// (docked: critically damped 480x90 -> 59x32 morph; floating: fast 0.14 s dark fade with NSGlassEffectView hidden
    /// on frame 0 so macOS 26.6 WindowServer never lingers a white translucent capsule for 0.88 s).
    func interceptDismiss(
        panel: NSWindow,
        invoke: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> Bool {
        guard activePanel == nil || activePanel === panel else { return false }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion && immediateDismissDepth == 0 {
            if isCloseMorphOrHandoffActive {
                panel.alphaValue = 1.0
                panel.contentView?.layer?.removeAllAnimations()
                cancel()
                return true
            }
            if platterManager.appsGesture == .none && !platterManager.isWaitingForTakeoverCollapse && (isPanelActive || platterManager.isMorphingOpen) && panel.isVisible {
                if let prev = pendingDeferredDismiss {
                    pendingDeferredDismiss = nil
                    prev.cancel()
                }
                pendingDeferredDismiss = (invoke: invoke, cancel: cancel)
                if dockMachine.isDocked {
                    startDockedCloseMorph(panel: panel, origOrderOut: nil, source: "interceptDismiss")
                } else {
                    startFloatingCloseFade(panel: panel, source: "interceptDismiss")
                }
                return true
            }
        }
        platterManager.resetCloseTrace(
            header: "=== GGSpotlight Close Trace @ \(Date()) pid=\(getpid()) source=interceptDismiss_BYPASS docked=\(dockMachine.isDocked) reduceMotion=\(reduceMotion) active=\(isPanelActive) visible=\(panel.isVisible) ==="
        )
        pendingHandoffWorkItem?.cancel()
        pendingHandoffWorkItem = nil
        if let prev = pendingDeferredDismiss {
            pendingDeferredDismiss = nil
            prev.cancel()
        }
        platterManager.cancelMorphToIdle(panel: panel, dismissing: true)
        platterManager.hideShadowsAndResetEventShape(for: panel)
        endInvocation(for: panel)
        return false
    }

    func handleDismiss(for panel: NSWindow) {
        guard activePanel == nil || activePanel === panel else { return }
        pendingHandoffWorkItem?.cancel()
        pendingHandoffWorkItem = nil
        if let prev = pendingDeferredDismiss {
            pendingDeferredDismiss = nil
            prev.cancel()
        }
        platterManager.cancelMorphToIdle(panel: panel, dismissing: true)
        platterManager.hideShadowsAndResetEventShape(for: panel)
        endInvocation(for: panel)
    }

    /// Intercepts `[panel orderOut:]` during docked dismiss so the pill morphs cleanly back into `59 x 32` solid black
    /// before calling the original `orderOut:` and notifying `GGIsland` `.dismissed`. Returns `true` when deferred.
    func interceptOrderOut(panel: NSWindow, origOrderOut: @escaping () -> Void) -> Bool {
        guard activePanel == nil || activePanel === panel else { return false }
        if isRunningDeferredDismiss {
            platterManager.hideShadowsAndResetEventShape(for: panel)
            return false
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion && immediateDismissDepth == 0 && isCloseMorphOrHandoffActive {
            panel.alphaValue = 1.0
            panel.contentView?.layer?.removeAllAnimations()
            if pendingDeferredDismiss == nil {
                pendingOrigOrderOut = origOrderOut
            }
            return true
        }
        if dockMachine.isDocked && !reduceMotion && immediateDismissDepth == 0 {
            if platterManager.appsGesture == .none && !platterManager.isWaitingForTakeoverCollapse && (isPanelActive || platterManager.isMorphingOpen) && panel.isVisible {
                let session = islandClient.session
                startDockedCloseMorph(panel: panel, origOrderOut: origOrderOut, source: "interceptOrderOut")
                return isCloseMorphOrHandoffActive || (islandClient.session != session && isPanelActive)
            }
        }
        pendingHandoffWorkItem?.cancel()
        pendingHandoffWorkItem = nil
        pendingOrigOrderOut = nil
        panel.ignoresMouseEvents = false
        platterManager.cancelMorphToIdle(panel: panel, dismissing: true)
        platterManager.hideShadowsAndResetEventShape(for: panel)
        endInvocation(for: panel)
        return false
    }

    func endInvocation(for panel: NSWindow) {
        guard activePanel == nil || activePanel === panel else { return }
        lazyInvocation = nil
        let session = islandClient.session
        cancelActiveDrag(on: panel)
        sentDraggingOut = false
        pendingHandoffWorkItem?.cancel()
        pendingHandoffWorkItem = nil
        notifyIslandDismissed(for: panel)
        guard islandClient.session == session else { return }
        isPanelActive = false
        isClosingPendingGeometry = false
        preparedTargetScreenInfo = nil
        _ = dockMachine.prepareInvoke(dockEnabled: false, islandAvailable: false, displayID: 0, resetPosition: false)
        pendingOrigOrderOut = nil
        if !isPanelActive && pendingDeferredDismiss != nil {
            flushDeferredDismiss(for: panel)
        } else if let prev = pendingDeferredDismiss {
            pendingDeferredDismiss = nil
            prev.cancel()
        }
        panel.ignoresMouseEvents = false
        platterManager.resetPresentationState()
        platterManager.hideShadowsAndResetEventShape(for: panel)
        panel.level = GGSpotlightMetrics.nativeSpotlightLevel
        if !isPanelActive && !isCloseMorphOrHandoffActive && !hasAnyOtherVisibleKeySpotlightWindow(excluding: panel) {
            releasedKeyFocusForClose = false
            drainStolenKeyFocus(deactivateIfActive: true)
        }
    }

    func handleOrderOut(for panel: NSWindow) {
        guard activePanel == nil || activePanel === panel else { return }
        platterManager.cancelMorphToIdle(panel: panel, dismissing: true)
        platterManager.hideShadowsAndResetEventShape(for: panel)
        endInvocation(for: panel)
    }

    func handleMouseDown(on panel: NSWindow) {
        guard dockEnabled, activePanel === panel, isPanelActive else { return }
        let session = islandClient.session
        if platterManager.isWaitingForTakeoverCollapse { return }
        platterManager.finishMorphOpenImmediately(panel: panel)
        if let screen = panel.screen ?? NSScreen.main {
            _ = refreshGeometry(displayID: Self.displayID(for: screen))
        }
        guard session == islandClient.session, activePanel === panel, dockEnabled, isPanelActive else { return }
        removeDragMouseUpMonitor()
        resetPanelDragging(on: panel)
        let unpadded = unpaddedFrame(of: panel)
        let mouse = mouseLocationProvider()
        stopDockMotion()
        dragSample = GGSpotlightDragSample()
        dragSample.observe(unpadded.origin, at: CACurrentMediaTime())
        dragStartMouse = mouse
        if case let .docked(displayID) = dockMachine.state,
           let geom = cachedGeometry, geom.ok, geom.islandAvailable,
           let screen = screenInfo(for: displayID) ?? panelScreenInfoProvider(panel) ?? mainScreenInfoProvider() {
            let dockedSize = targetUnpaddedSize(for: unpadded.size, docked: true)
            let canonicalOrigin = GGSpotlightMetrics.dockedOrigin(
                windowSize: dockedSize,
                sensorRect: geom.sensorRect.cgRect,
                displayFrame: screen.frame
            )
            lastDockedPaddedOrigin = paddedFrame(of: panel, for: CGRect(origin: canonicalOrigin, size: dockedSize)).origin
            lastDockedUnpaddedSize = dockedSize
        } else {
            lastDockedPaddedOrigin = panel.frame.origin
            lastDockedUnpaddedSize = unpadded.size
        }
        dockMachine.beginDrag(at: mouse, windowOrigin: unpadded.origin)
        installDragMouseUpMonitor(for: panel)
    }

    /// Returns true if GGSpotlight handled rubberband drag (skipping original mouseDragged:).
    func handleMouseDragged(on panel: NSWindow) -> Bool {
        guard dockEnabled, activePanel === panel, dockMachine.isDragging else { return false }
        let mouse = mouseLocationProvider()
        let targetScreen = dragTargetScreen(for: panel, mouse: mouse)
        if !dockMachine.isDocked, let screen = targetScreen {
            reconcileDragDisplay(screen, panel: panel)
        }
        let unpadded = unpaddedFrame(of: panel)
        let dropRect = (cachedGeometry?.ok == true && cachedGeometry?.islandAvailable == true)
            ? cachedGeometry?.dropRegion.cgRect : nil
        let result = dockMachine.updateDrag(to: mouse, windowSize: unpadded.size, dropRegion: dropRect)
        let displayID = cachedGeometry?.displayID ?? targetScreen?.displayID ?? 0

        switch result.action {
        case let .rubberband(delta):
            panel.setFrameOrigin(CGPoint(x: lastDockedPaddedOrigin.x + delta.width, y: lastDockedPaddedOrigin.y + delta.height))
            let currentUnpadded = unpaddedFrame(of: panel)
            let pill = topPillScreenRect(from: currentUnpadded, docked: true)
            let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: true)
            let rawDelta = CGSize(width: mouse.x - dragStartMouse.x, height: min(0, mouse.y - dragStartMouse.y))
            sentDraggingOut = true
            islandClient.sendState(displayID: displayID, phase: .draggingOut, panelFrame: pill, cornerRadius: radius, dragDelta: rawDelta)
            return true
        case .detached:
            sentDraggingOut = false
            // Transition smoothly from docked 480x90 -> floating 520x86 and recalibrate _dragOffset for zero-jump handoff.
            let currentUnpadded = unpaddedFrame(of: panel)
            applyDesiredWindowPadding(to: panel, docked: false)
            let floatSize = targetUnpaddedSize(for: currentUnpadded.size, docked: false)
            let floatOrigin = CGPoint(
                x: (currentUnpadded.midX - floatSize.width * 0.5).rounded(),
                y: (currentUnpadded.maxY - floatSize.height).rounded()
            )
            let floatUnpadded = CGRect(origin: floatOrigin, size: floatSize)
            let floatPadded = paddedFrame(of: panel, for: floatUnpadded)
            panel.level = GGSpotlightMetrics.nativeSpotlightLevel
            isAdjustingFrame = true
            ensurePanelSizeBounds(floatPadded.size, on: panel)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrame(floatPadded, display: true)
            CATransaction.commit()
            isAdjustingFrame = false
            panel.contentView?.needsLayout = true
            let updatedUnpadded = unpaddedFrame(of: panel)
            floatingTopCenter = CGPoint(x: updatedUnpadded.midX, y: updatedUnpadded.maxY)
            setDragOffset(GGSpotlightMetrics.detachedDragOffset(mouseLocation: mouse, unpaddedOrigin: updatedUnpadded.origin), on: panel)
            platterManager.sync(panel: panel, docked: false, unpaddedSize: updatedUnpadded.size)
            let pill = topPillScreenRect(from: updatedUnpadded, docked: false)
            let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: false)
            islandClient.sendState(displayID: islandClient.claim?.displayID ?? displayID, phase: .detached, panelFrame: pill, cornerRadius: radius)
            return false
        case .floatingDrag:
            if result.didCollapseForDragIn {
                platterManager.setDragInCollapsed(true, panel: panel)
            }
            return false
        case .redocked, .none:
            return false
        }
    }

    // AppKit applies the mouse delta inside the original mouseDragged:. Publish that frame, not the previous one.
    func afterMouseDragged(on panel: NSWindow) {
        guard activePanel === panel, dockEnabled, dockMachine.isDragging, !dockMachine.isDocked else { return }
        let unpadded = unpaddedFrame(of: panel)
        dragSample.observe(unpadded.origin, at: CACurrentMediaTime())
        guard let geom = cachedGeometry, geom.ok, geom.islandAvailable, dockMachine.canPreview else { return }
        let pill = topPillScreenRect(from: unpadded, docked: false)
        let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: false)
        islandClient.sendState(displayID: geom.displayID, phase: .draggingIn, panelFrame: pill, cornerRadius: radius)
    }

    private func reconcileDragDisplay(_ screen: GGSpotlightScreenInfo, panel: NSWindow) {
        let id = screen.displayID
        guard id != cachedGeometry?.displayID else { return }
        let session = islandClient.session
        if islandNotifiedActive { notifyIslandDismissed(for: panel) }
        guard session == islandClient.session, dockMachine.isDragging else { return }
        _ = refreshGeometry(displayID: id)
    }

    func handleMouseUp(on panel: NSWindow) {
        guard dockEnabled, activePanel === panel, dockMachine.isDragging else {
            removeDragMouseUpMonitor()
            return
        }
        removeDragMouseUpMonitor()
        let mouse = mouseLocationProvider()
        let screen = dragTargetScreen(for: panel, mouse: mouse)
        if !dockMachine.isDocked, let screen { reconcileDragDisplay(screen, panel: panel) }
        guard dockMachine.isDragging else { return }
        let displayID = cachedGeometry?.displayID ?? screen?.displayID ?? 0
        let dropRect = (cachedGeometry?.ok == true && cachedGeometry?.islandAvailable == true)
            ? cachedGeometry?.dropRegion.cgRect : nil
        let unpadded = unpaddedFrame(of: panel)
        let near = cachedGeometry.flatMap { geom -> CGFloat? in
            guard geom.ok, geom.islandAvailable, geom.supportsTakeoverSignal == true else { return nil }
            return GGSpotlightWire.proximity(content: topPillScreenRect(from: unpadded, docked: false),
                                             target: geom.inertRect?.cgRect ?? geom.sensorRect.cgRect)
        }
        let result = dockMachine.endDrag(windowFrame: unpadded, dropRegion: dropRect, displayID: displayID,
                                         takeoverProximity: near)

        if case let .redocked(targetDisplay) = result.action {
            guard let geom = cachedGeometry, geom.ok, geom.islandAvailable, let screen else {
                sentDraggingOut = false
                fallBackToFloating(panel: panel)
                return
            }
            platterManager.setDragInCollapsed(false, panel: panel, animateRestore: false)
            applyDesiredWindowPadding(to: panel, docked: true)
            let dockedSize = targetUnpaddedSize(for: unpadded.size, docked: true)
            let targetUnpaddedOrigin = GGSpotlightMetrics.dockedOrigin(
                windowSize: dockedSize,
                sensorRect: geom.sensorRect.cgRect,
                displayFrame: screen.frame
            )
            let targetUnpadded = CGRect(origin: targetUnpaddedOrigin, size: dockedSize)
            let targetPadded = paddedFrame(of: panel, for: targetUnpadded)
            lastDockedPaddedOrigin = targetPadded.origin
            lastDockedUnpaddedSize = dockedSize
            floatingTopCenter = nil
            panel.level = GGSpotlightMetrics.dockedSpotlightLevel
            isAdjustingFrame = true
            ensurePanelSizeBounds(targetPadded.size, on: panel)
            var initial = targetPadded
            if geom.supportsTakeoverSignal == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
               let motionScreen = screen.nsScreen ?? NSScreen.main {
                // Preserve the top-center anchor while changing from floating to docked dimensions.
                let start = CGPoint(x: targetPadded.minX + unpadded.midX - targetUnpadded.midX,
                                    y: targetPadded.minY + unpadded.maxY - targetUnpadded.maxY)
                startDockMotion(panel: panel, from: start, screen: motionScreen)
                if dockLink != nil { initial.origin = start }
            }
            panel.setFrame(initial, display: true)
            isAdjustingFrame = false
            panel.contentView?.needsLayout = true
            platterManager.sync(panel: panel, docked: true, unpaddedSize: dockedSize, sensorSize: geom.sensorRect.cgRect.size)
            let pill = topPillScreenRect(from: targetUnpadded, docked: true)
            let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: true)
            sentDraggingOut = false
            let session = islandClient.session
            let ack = islandClient.sendState(displayID: targetDisplay, phase: .redocked, panelFrame: pill, cornerRadius: radius)
            guard session == islandClient.session, activePanel === panel, isPanelActive else { return }
            if ack?.ok != true { fallBackToFloating(panel: panel) }
        } else if !dockMachine.isDocked {
            sentDraggingOut = false
            if result.didCollapseForDragIn {
                platterManager.setDragInCollapsed(false, panel: panel, animateRestore: true)
            }
            floatingTopCenter = CGPoint(x: unpadded.midX, y: unpadded.maxY)
            if let ownerDisplay = islandClient.claim?.displayID {
                let pill = topPillScreenRect(from: unpadded, docked: false)
                let radius = GGSpotlightMetrics.effectiveCornerRadius(for: pill.size, docked: false)
                islandClient.sendState(displayID: ownerDisplay, phase: .detached, panelFrame: pill, cornerRadius: radius)
            }
        } else {
            sentDraggingOut = false
        }
    }

    func dumpLiveState() {
        let home = ProcessInfo.processInfo.environment["GG_HOME"] ?? NSHomeDirectory()
        let dir = (home as NSString).appendingPathComponent("Library/Logs/GoldenGate")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let outPath = (dir as NSString).appendingPathComponent("spotlight-dump.txt")

        var lines: [String] = []
        lines.append("=== GGSpotlight Live Dump @ \(Date()) pid=\(getpid()) ===")
        lines.append("dockEnabled=\(dockEnabled) dockState=\(dockMachine.state) isDocked=\(dockMachine.isDocked)")
        if let g = cachedGeometry {
            lines.append("cachedGeometry ok=\(g.ok) avail=\(g.islandAvailable) sensor=\(g.sensorRect.cgRect) drop=\(g.dropRegion.cgRect)")
        } else {
            lines.append("cachedGeometry=nil")
        }

        let panel = activePanel ?? NSApp.windows.first(where: { NSStringFromClass(type(of: $0)) == "SPSpotlightPanel" })
        guard let panel else {
            lines.append("panel=nil (NSApp.windows count=\(NSApp.windows.count))")
            try? (lines.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
            return
        }

        let unpadded = unpaddedFrame(of: panel)
        let pad = windowPadding(of: panel)
        let frameViewCls = panel.contentView?.superview.map { NSStringFromClass(type(of: $0)) } ?? "nil"
        lines.append("panel=\(NSStringFromClass(type(of: panel))) styleMask=0x\(String(panel.styleMask.rawValue, radix: 16)) frameView=\(frameViewCls) visible=\(panel.isVisible) level=\(panel.level.rawValue) hasShadow=\(panel.hasShadow) childWindows=\(panel.childWindows?.count ?? 0) inWindowPad=\(hasInWindowShadowPadding(for: panel)) pad=(\(pad.top),\(pad.leading),\(pad.bottom),\(pad.trailing)) appearance=\(panel.appearance?.name.rawValue ?? "nil") effective=\(panel.effectiveAppearance.name.rawValue)")
        lines.append("  frame=\(panel.frame) unpadded=\(unpadded)")

        if let content = panel.contentView {
            lines.append("--- NSView Tree ---")
            func dumpView(_ v: NSView, depth: Int) {
                let pad = String(repeating: "  ", count: depth)
                let cls = NSStringFromClass(type(of: v))
                let id = v.identifier?.rawValue ?? "-"
                var extra = ""
                if v.responds(to: NSSelectorFromString("_adaptiveAppearance")),
                   let val = v.value(forKey: "_adaptiveAppearance") {
                    extra += " adaptive=\(val)"
                }
                if v.responds(to: NSSelectorFromString("cornerRadius")),
                   let val = v.value(forKey: "cornerRadius") {
                    extra += " r=\(val)"
                }
                lines.append("\(pad)\(cls) id=\(id) frame=\(v.frame) hidden=\(v.isHidden) alpha=\(v.alphaValue) flipped=\(v.isFlipped) app=\(v.effectiveAppearance.name.rawValue)\(extra)")
                for sub in v.subviews {
                    dumpView(sub, depth: depth + 1)
                }
            }
            dumpView(content, depth: 0)

            if let rootLayer = content.layer {
                lines.append("--- CALayer Tree ---")
                func dumpLayer(_ l: CALayer, depth: Int) {
                    let pad = String(repeating: "  ", count: depth)
                    let cls = NSStringFromClass(type(of: l))
                    let fCount = l.filters?.count ?? 0
                    let bfCount = l.backgroundFilters?.count ?? 0
                    let fDesc = (l.filters ?? []).map { ($0 as AnyObject).description }.joined(separator: ",")
                    let bfDesc = (l.backgroundFilters ?? []).map { ($0 as AnyObject).description }.joined(separator: ",")
                    var filt = ""
                    if fCount > 0 { filt += " filters=[\(fDesc)]" }
                    if bfCount > 0 { filt += " bgFilters=[\(bfDesc)]" }
                    if l.mask != nil { filt += " HAS_MASK" }
                    lines.append("\(pad)\(cls) frame=\(l.frame) hidden=\(l.isHidden) op=\(l.opacity) r=\(l.cornerRadius) clip=\(l.masksToBounds)\(filt)")
                    for sub in l.sublayers ?? [] {
                        dumpLayer(sub, depth: depth + 1)
                    }
                }
                dumpLayer(rootLayer, depth: 0)
            }
        }

        try? (lines.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)

        if let content = panel.contentView, content.bounds.width > 0, content.bounds.height > 0,
           let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.cacheDisplay(in: content.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                let pngPath = (dir as NSString).appendingPathComponent("spotlight-snapshot.png")
                try? png.write(to: URL(fileURLWithPath: pngPath))
            }
        }
    }

    /// Automated live self-test triggered only by Darwin notify `com.goldengate.spotlight.selftest`.
    /// Exercises open -> search query expansion -> 8 pt split check -> collapse -> detach/redock -> dismiss.
    func runLiveSelfTest() {
        let home = ProcessInfo.processInfo.environment["GG_HOME"] ?? NSHomeDirectory()
        let dir = (home as NSString).appendingPathComponent("Library/Logs/GoldenGate")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let outPath = (dir as NSString).appendingPathComponent("spotlight-selftest.txt")

        var log: [String] = ["=== GGSpotlight Live SelfTest @ \(Date()) pid=\(getpid()) ==="]
        func flush() {
            try? (log.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
        }
        func findView(_ root: NSView, matching: (NSView) -> Bool) -> NSView? {
            if matching(root) { return root }
            for sub in root.subviews {
                if let found = findView(sub, matching: matching) { return found }
            }
            return nil
        }

        // Step 1: Ensure Spotlight is open
        if let delegate = NSApp.delegate {
            let selVis = NSSelectorFromString("spotlightIsVisible")
            let visible: Bool = delegate.responds(to: selVis)
                ? unsafeBitCast(class_getMethodImplementation(type(of: delegate), selVis)!, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(delegate, selVis)
                : false
            if !visible {
                let selToggle = NSSelectorFromString("toggleSpotlightForScreen:")
                if delegate.responds(to: selToggle) {
                    unsafeBitCast(class_getMethodImplementation(type(of: delegate), selToggle)!, to: (@convention(c) (AnyObject, Selector, AnyObject?) -> Void).self)(delegate, selToggle, NSScreen.main)
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            guard let panel = self.activePanel ?? NSApp.windows.first(where: { NSStringFromClass(type(of: $0)) == "SPSpotlightPanel" }),
                  let content = panel.contentView else {
                log.append("FAIL: no SPSpotlightPanel")
                flush()
                return
            }

            // Clear any pre-existing query first so STEP1 measures a true collapsed pill.
            if let field = findView(content, matching: { NSStringFromClass(type(of: $0)).contains("SearchField") }) as? NSTextField,
               !field.stringValue.isEmpty {
                panel.makeFirstResponder(field)
                field.stringValue = ""
                NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
                if let target = field.target, let action = field.action {
                    NSApp.sendAction(action, to: target, from: field)
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self else { return }
                let collapsedFrame = self.unpaddedFrame(of: panel)
                let sdfHiddenCollapsed: Bool = {
                    var hidden = true
                    func checkL(_ l: CALayer) {
                        let n = NSStringFromClass(type(of: l))
                        if n.contains("SDFLayer") && l.superlayer === content.layer?.sublayers?.first {
                            if !l.isHidden { hidden = false }
                        }
                        for s in l.sublayers ?? [] { checkL(s) }
                    }
                    if let rl = content.layer { checkL(rl) }
                    return hidden
                }()
            let sensorCapView = findView(content) { $0.identifier == GGSpotlightSensorCapView.viewIdentifier }
                let gradView = findView(content) { $0.identifier == GGSpotlightGlassGradientView.viewIdentifier }
                let rimView = findView(content) { $0.identifier == GGSpotlightSpecularRimView.viewIdentifier }
                let topShadView = findView(content) { $0.identifier == GGSpotlightShadowView.topIdentifier }
                let topShadOk = (panel.childWindows?.isEmpty ?? true) && (topShadView != nil && !(topShadView!.isHidden))
                let lineView = findView(content) { NSStringFromClass(type(of: $0)).contains("LineView") }
                let sensorCapMatchesDock = self.isDocked ? (sensorCapView != nil && !(sensorCapView!.isHidden)) : (sensorCapView == nil || sensorCapView!.isHidden)
                log.append("STEP1_COLLAPSED frame=\(collapsedFrame) maxSize=\(panel.maxSize) level=\(panel.level.rawValue) docked=\(self.isDocked) sdfHidden=\(sdfHiddenCollapsed) sensorCapOk=\(sensorCapMatchesDock) gradActive=\(gradView != nil && !(gradView!.isHidden)) rimActive=\(rimView != nil && !(rimView!.isHidden)) topShadow=\(topShadOk) lineHidden=\(lineView?.isHidden ?? true)")
                flush()

                // Step 2: Type "Safari" into SearchField to trigger real Spotlight expansion
                if let field = findView(content, matching: { NSStringFromClass(type(of: $0)).contains("SearchField") }) as? NSTextField {
                    panel.makeFirstResponder(field)
                    field.stringValue = "Safari"
                    NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
                    if let target = field.target, let action = field.action {
                        NSApp.sendAction(action, to: target, from: field)
                    }
                    log.append("STEP2_TYPED query=Safari")
                } else {
                    log.append("STEP2_TYPED_FAIL no SearchField")
                }
                flush()

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in
                    guard let self else { return }
                    let expFrame = self.unpaddedFrame(of: panel)
                    let topV = findView(content) { $0.identifier == GGSpotlightPlatterManager.topPlatterID }
                    let resV = findView(content) { $0.identifier == GGSpotlightPlatterManager.resultsPlatterID }
                    let lineNow = findView(content) { NSStringFromClass(type(of: $0)).contains("LineView") }
                    let gap = (topV != nil && resV != nil && !resV!.isHidden) ? (resV!.frame.minY - topV!.frame.maxY) : -1
                    let topXDelta = abs(expFrame.midX - collapsedFrame.midX)
                    let topYDelta = abs(expFrame.maxY - collapsedFrame.maxY)
                    let widthAligned = (topV != nil && resV != nil) ? (abs(topV!.frame.width - resV!.frame.width) <= 0.5) : false
                    log.append("STEP3_EXPANDED frame=\(expFrame) level=\(panel.level.rawValue) topXDelta=\(topXDelta) topYDelta=\(topYDelta) topPlatter=\(topV?.frame ?? .zero) resPlatter=\(resV?.frame ?? .zero) resHidden=\(resV?.isHidden ?? true) gap=\(gap) widthAligned=\(widthAligned) lineHidden=\(lineNow?.isHidden ?? true)")
                    self.dumpLiveState()
                    flush()

                    // Step 3: Clear query & collapse back; verify setMaxSize:(480,56) cannot clip pill height
                    if let field = findView(content, matching: { NSStringFromClass(type(of: $0)).contains("SearchField") }) as? NSTextField {
                        field.stringValue = ""
                        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
                    }

                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                        guard let self else { return }
                        panel.maxSize = NSSize(width: 480, height: 56)
                        let backFrame = self.unpaddedFrame(of: panel)
                        log.append("STEP4_COLLAPSED_BACK frame=\(backFrame) maxSizeAfter56=\(panel.maxSize) level=\(panel.level.rawValue) topXDelta=\(abs(backFrame.midX - collapsedFrame.midX)) topYDelta=\(abs(backFrame.maxY - collapsedFrame.maxY))")

                        // Step 4: Dismiss Spotlight so external check can verify Dynamic Island alpha == 1
                        if let delegate = NSApp.delegate {
                            let selDismiss = NSSelectorFromString("dismissSpotlight")
                            if delegate.responds(to: selDismiss) {
                                unsafeBitCast(class_getMethodImplementation(type(of: delegate), selDismiss)!, to: (@convention(c) (AnyObject, Selector) -> Void).self)(delegate, selDismiss)
                            }
                        }

                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                            guard let self else { return }
                            log.append("STEP5_DISMISSED visible=\(panel.isVisible) isPanelActive=\(self.isPanelActive) islandNotifiedActive=\(self.islandNotifiedActive) level=\(panel.level.rawValue)")
                            flush()
                        }
                    }
                }
            }
        }
    }

    private func refreshGeometry(displayID: UInt32, fromPull: Bool = false, hideSession: UInt32? = nil) -> SpotlightGeometryReply? {
        let session = islandClient.session
        let reply = islandClient.queryGeometry(displayID: displayID, fromPull: fromPull, hideSession: hideSession)
        guard session == islandClient.session else { return nil }
        cachedGeometry = reply
        return reply
    }

    static func displayID(for screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

@_cdecl("gg_spotlight_validate_runtime")
public func gg_spotlight_validate_runtime(_ errBuf: UnsafeMutablePointer<CChar>?, _ errCap: Int) -> Int32 {
    if let err = GGSpotlightContracts.validate(lookup: .runtime()) {
        if let errBuf, errCap > 0 {
            err.withCString { cstr in
                strncpy(errBuf, cstr, errCap - 1)
                errBuf[errCap - 1] = 0
            }
        }
        return 0
    }
    return 1
}

@_cdecl("gg_spotlight_validate_window_padding")
public func gg_spotlight_validate_window_padding() -> Int32 {
    (GGSpotlightContracts.validateWindowPadding() && GGSpotlightEventShape.runtimeSymbolsAvailable) ? 1 : 0
}

@_cdecl("gg_spotlight_set_wac_padding_ready")
public func gg_spotlight_set_wac_padding_ready(_ ready: Int32) {
    GGSpotlightController.shared.setWacPaddingReady(ready != 0)
}

@_cdecl("gg_spotlight_window_padding_values")
public func gg_spotlight_window_padding_values(
    _ outTop: UnsafeMutablePointer<Double>?,
    _ outLeading: UnsafeMutablePointer<Double>?,
    _ outBottom: UnsafeMutablePointer<Double>?,
    _ outTrailing: UnsafeMutablePointer<Double>?
) -> Int32 {
    let ctrl = GGSpotlightController.shared
    guard let pad = ctrl.desiredWindowPadding(docked: ctrl.isDocked) else { return 0 }
    outTop?.pointee = Double(pad.top)
    outLeading?.pointee = Double(pad.leading)
    outBottom?.pointee = Double(pad.bottom)
    outTrailing?.pointee = Double(pad.trailing)
    return 1
}

@_cdecl("gg_spotlight_adjust_window_padding")
public func gg_spotlight_adjust_window_padding(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ top: Double,
    _ leading: Double,
    _ bottom: Double,
    _ trailing: Double,
    _ outPadding: UnsafeMutablePointer<NSDirectionalEdgeInsets>?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    let incoming = NSDirectionalEdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)
    guard let adjusted = GGSpotlightController.shared.adjustWindowPadding(incoming, for: panel) else { return 0 }
    outPadding?.pointee = adjusted
    return 1
}

@_cdecl("gg_spotlight_allowed_window_padding")
public func gg_spotlight_allowed_window_padding(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ outPadding: UnsafeMutablePointer<NSDirectionalEdgeInsets>?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    guard let allowed = GGSpotlightController.shared.allowedWindowPadding(for: panel) else { return 0 }
    outPadding?.pointee = allowed
    return 1
}

@_cdecl("gg_spotlight_can_toggle_delegate")
public func gg_spotlight_can_toggle_delegate() -> Int32 {
    GGSpotlightContracts.validateToggleDelegate() ? 1 : 0
}

@_cdecl("gg_spotlight_observe_visibility")
public func gg_spotlight_observe_visibility() {
    guard ProcessInfo.processInfo.environment["GG_SPOTLIGHT_TEST_HOST"] == nil else { return }
    GGSpotlightController.shared.observeVisibility { screen in
        let selector = NSSelectorFromString("toggleSpotlightForScreen:")
        guard let delegate = NSApp.delegate, delegate.responds(to: selector),
              GGSpotlightContractLookup.runtime().encoding(NSStringFromClass(type(of: delegate)), NSStringFromSelector(selector), false) == "v24@0:8@16",
              let imp = class_getMethodImplementation(type(of: delegate), selector) else { return }
        typealias Toggle = @convention(c) (AnyObject, Selector, NSScreen) -> Void
        unsafeBitCast(imp, to: Toggle.self)(delegate, selector, screen)
    }
}

@_cdecl("gg_spotlight_set_dock_enabled")
public func gg_spotlight_set_dock_enabled(_ enabled: Int32) {
    GGSpotlightController.shared.setDockEnabled(enabled != 0)
}

@_cdecl("gg_spotlight_owns_panel")
public func gg_spotlight_owns_panel(_ panelPtr: UnsafeMutableRawPointer?) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    return GGSpotlightController.shared.ownsDockedPanel(panel) ? 1 : 0
}

@_cdecl("gg_spotlight_apps_gesture")
public func gg_spotlight_apps_gesture(_ panelPtr: UnsafeMutableRawPointer?, _ active: Int32) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.updateAppsGesture(panel: panel, active: active != 0)
}

@_cdecl("gg_spotlight_waiting_for_island")
public func gg_spotlight_waiting_for_island(_ panelPtr: UnsafeMutableRawPointer?) -> Int32 {
    guard GGSpotlightController.shared.platterManager.isWaitingForTakeoverCollapse else { return 0 }
    return gg_spotlight_owns_panel(panelPtr)
}

@_cdecl("gg_spotlight_is_docked")
public func gg_spotlight_is_docked() -> Int32 {
    GGSpotlightController.shared.isDocked ? 1 : 0
}

@_cdecl("gg_spotlight_is_dragging")
public func gg_spotlight_is_dragging() -> Int32 {
    GGSpotlightController.shared.isDragging ? 1 : 0
}

@_cdecl("gg_spotlight_const_width")
public func gg_spotlight_const_width() -> Double {
    GGSpotlightController.shared.standardWindowWidth()
}

@_cdecl("gg_spotlight_const_height_collapsed")
public func gg_spotlight_const_height_collapsed() -> Double {
    GGSpotlightController.shared.heightCollapsed()
}

@_cdecl("gg_spotlight_const_separator_height")
public func gg_spotlight_const_separator_height() -> Double {
    GGSpotlightController.shared.separatorHeight()
}

@_cdecl("gg_spotlight_const_corner_radius")
public func gg_spotlight_const_corner_radius() -> Double {
    GGSpotlightController.shared.windowCornerRadius()
}

@_cdecl("gg_spotlight_adjust_above_filter_top_inset")
public func gg_spotlight_adjust_above_filter_top_inset(_ currentTop: Double, _ leading: Double) -> Double {
    let indexingVisible = GGSpotlightController.shared.platterManager.isIndexingBarVisibleInResults
    return Double(GGSpotlightMetrics.aboveFilterTopInset(
        currentTop: CGFloat(currentTop),
        leading: CGFloat(leading),
        indexingBarVisible: indexingVisible
    ))
}

@_cdecl("gg_spotlight_on_configure_panel")
public func gg_spotlight_on_configure_panel(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.configurePanel(panel)
}

@_cdecl("gg_spotlight_adjust_incoming_frame")
public func gg_spotlight_adjust_incoming_frame(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ x: Double,
    _ y: Double,
    _ w: Double,
    _ h: Double,
    _ outRect: UnsafeMutablePointer<NSRect>?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    guard let adjusted = GGSpotlightController.shared.adjustIncomingFrame(NSRect(x: x, y: y, width: w, height: h), for: panel) else {
        return 0
    }
    outRect?.pointee = adjusted
    return 1
}

@_cdecl("gg_spotlight_adjust_incoming_origin")
public func gg_spotlight_adjust_incoming_origin(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ x: Double,
    _ y: Double,
    _ outOrigin: UnsafeMutablePointer<NSPoint>?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    guard let adjusted = GGSpotlightController.shared.adjustIncomingOrigin(NSPoint(x: x, y: y), for: panel) else {
        return 0
    }
    outOrigin?.pointee = adjusted
    return 1
}

@_cdecl("gg_spotlight_adjust_min_size")
public func gg_spotlight_adjust_min_size(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ w: Double,
    _ h: Double,
    _ outSize: UnsafeMutablePointer<NSSize>?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    guard let adjusted = GGSpotlightController.shared.adjustMinSize(NSSize(width: w, height: h), for: panel) else {
        return 0
    }
    outSize?.pointee = adjusted
    return 1
}

@_cdecl("gg_spotlight_adjust_max_size")
public func gg_spotlight_adjust_max_size(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ w: Double,
    _ h: Double,
    _ outSize: UnsafeMutablePointer<NSSize>?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    guard let adjusted = GGSpotlightController.shared.adjustMaxSize(NSSize(width: w, height: h), for: panel) else {
        return 0
    }
    outSize?.pointee = adjusted
    return 1
}

@_cdecl("gg_spotlight_on_frame_change")
public func gg_spotlight_on_frame_change(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.syncFrame(for: panel)
}

@_cdecl("gg_spotlight_on_content_invalidated")
public func gg_spotlight_on_content_invalidated(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.contentInvalidated(for: panel, deferred: false)
}

@_cdecl("gg_spotlight_on_deferred_content_invalidated")
public func gg_spotlight_on_deferred_content_invalidated(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.contentInvalidated(for: panel, deferred: true)
}

@_cdecl("gg_spotlight_dump_live")
public func gg_spotlight_dump_live() {
    GGSpotlightController.shared.dumpLiveState()
}

@_cdecl("gg_spotlight_dump_trace")
public func gg_spotlight_dump_trace() {
    GGSpotlightController.shared.dumpCloseTrace()
}

@_cdecl("gg_spotlight_run_selftest")
public func gg_spotlight_run_selftest() {
    GGSpotlightController.shared.runLiveSelfTest()
}

@_cdecl("gg_spotlight_docked_origin")
public func gg_spotlight_docked_origin(
    _ width: Double,
    _ height: Double,
    _ screenPtr: UnsafeMutableRawPointer?,
    _ outX: UnsafeMutablePointer<Double>?,
    _ outY: UnsafeMutablePointer<Double>?
) -> Int32 {
    let screen = screenPtr.map { Unmanaged<NSScreen>.fromOpaque($0).takeUnretainedValue() }
    guard let origin = GGSpotlightController.shared.preferredDockedOrigin(for: CGSize(width: width, height: height), screen: screen) else {
        return 0
    }
    outX?.pointee = Double(origin.x)
    outY?.pointee = Double(origin.y)
    return 1
}

@_cdecl("gg_spotlight_constrain_frame")
public func gg_spotlight_constrain_frame(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ x: Double,
    _ y: Double,
    _ width: Double,
    _ height: Double,
    _ screenPtr: UnsafeMutableRawPointer?,
    _ outRect: UnsafeMutablePointer<NSRect>?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    let screen = screenPtr.map { Unmanaged<NSScreen>.fromOpaque($0).takeUnretainedValue() }
    let rect = NSRect(x: x, y: y, width: width, height: height)
    guard let constrained = GGSpotlightController.shared.constrainedFrame(rect, panel: panel, toScreen: screen) else {
        return 0
    }
    outRect?.pointee = constrained
    return 1
}

@_cdecl("gg_spotlight_will_invoke")
public func gg_spotlight_will_invoke(_ panelPtr: UnsafeMutableRawPointer?, _ resetPosition: Int32, _ reason: UInt64) -> UInt64 {
    let panel = panelPtr.map { Unmanaged<NSWindow>.fromOpaque($0).takeUnretainedValue() }
    return GGSpotlightController.shared.willInvoke(panel: panel, resetPosition: resetPosition != 0, reason: reason)
}

@_cdecl("gg_spotlight_begin_immediate_dismiss")
public func gg_spotlight_begin_immediate_dismiss() {
    GGSpotlightController.shared.beginImmediateDismiss()
}

@_cdecl("gg_spotlight_end_immediate_dismiss")
public func gg_spotlight_end_immediate_dismiss() {
    GGSpotlightController.shared.endImmediateDismiss()
}

@_cdecl("gg_spotlight_set_target_screen")
public func gg_spotlight_set_target_screen(_ screenPtr: UnsafeMutableRawPointer?) {
    let screen = screenPtr.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSScreen }
    GGSpotlightController.shared.setPreparedTargetScreen(screen)
}

@_cdecl("gg_spotlight_did_invoke")
public func gg_spotlight_did_invoke(_ panelPtr: UnsafeMutableRawPointer?, _ session: UInt64, _ prepared: Int32) {
    let controller = GGSpotlightController.shared
    guard let panelPtr, controller.islandClient.session == session else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    controller.didInvoke(panel: panel, prepared: prepared != 0)
}

public typealias GGSpotlightDeferredDismissFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

@_cdecl("gg_spotlight_on_dismiss")
public func gg_spotlight_on_dismiss(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.handleDismiss(for: panel)
}

@_cdecl("gg_spotlight_intercept_dismiss")
public func gg_spotlight_intercept_dismiss(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ ctx: UnsafeMutableRawPointer?,
    _ invokeFn: GGSpotlightDeferredDismissFn?,
    _ cancelFn: GGSpotlightDeferredDismissFn?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    var consumed = false
    let deferred = GGSpotlightController.shared.interceptDismiss(
        panel: panel,
        invoke: {
            guard !consumed else { return }
            consumed = true
            invokeFn?(ctx)
        },
        cancel: {
            guard !consumed else { return }
            consumed = true
            cancelFn?(ctx)
        }
    )
    return deferred ? 1 : 0
}

@_cdecl("gg_spotlight_on_order_out")
public func gg_spotlight_on_order_out(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.handleOrderOut(for: panel)
}

public typealias GGSpotlightOrigOrderOutFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void

@_cdecl("gg_spotlight_intercept_order_out")
public func gg_spotlight_intercept_order_out(
    _ panelPtr: UnsafeMutableRawPointer?,
    _ senderPtr: UnsafeMutableRawPointer?,
    _ origFn: GGSpotlightOrigOrderOutFn?
) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    let senderObj: AnyObject? = senderPtr.map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
    let deferred = GGSpotlightController.shared.interceptOrderOut(panel: panel) { [weak panel, senderObj] in
        guard let panel, let origFn else { return }
        let p = Unmanaged.passUnretained(panel).toOpaque()
        let s = senderObj.map { Unmanaged.passUnretained($0).toOpaque() }
        origFn(p, s)
    }
    return deferred ? 1 : 0
}

@_cdecl("gg_spotlight_on_mouse_down")
public func gg_spotlight_on_mouse_down(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.handleMouseDown(on: panel)
}

@_cdecl("gg_spotlight_on_mouse_dragged")
public func gg_spotlight_on_mouse_dragged(_ panelPtr: UnsafeMutableRawPointer?) -> Int32 {
    guard let panelPtr else { return 0 }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    return GGSpotlightController.shared.handleMouseDragged(on: panel) ? 1 : 0
}

@_cdecl("gg_spotlight_after_mouse_dragged")
public func gg_spotlight_after_mouse_dragged(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    GGSpotlightController.shared.afterMouseDragged(on: Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue())
}

@_cdecl("gg_spotlight_on_mouse_up")
public func gg_spotlight_on_mouse_up(_ panelPtr: UnsafeMutableRawPointer?) {
    guard let panelPtr else { return }
    let panel = Unmanaged<NSWindow>.fromOpaque(panelPtr).takeUnretainedValue()
    GGSpotlightController.shared.handleMouseUp(on: panel)
}

public typealias GGSpotlightTestIslandStateFn = @convention(c) (UnsafePointer<CChar>?) -> Void

@_cdecl("gg_spotlight_set_test_island")
public func gg_spotlight_set_test_island(
    _ enabled: Int32,
    _ sensorX: Double,
    _ sensorY: Double,
    _ sensorW: Double,
    _ sensorH: Double,
    _ stateFn: GGSpotlightTestIslandStateFn?
) {
    guard ProcessInfo.processInfo.environment["GG_SPOTLIGHT_TEST_HOST"] != nil else { return }
    if enabled != 0 {
        let sensor = CGRect(x: sensorX, y: sensorY, width: sensorW, height: sensorH)
        let drop = GGSpotlightWire.dropRegion(sensorRect: sensor)
        GGSpotlightController.shared.islandClient.queryGeometryOverride = { displayID in
            SpotlightGeometryReply(
                ok: true,
                displayID: displayID == 0 ? 1 : displayID,
                islandAvailable: true,
                sensorRect: SpotlightWireRect(sensor),
                dropRegion: SpotlightWireRect(drop),
                showWhenIdle: true,
                hasActiveLiveActivity: enabled == 2,
                supportsTakeoverSignal: enabled == 2
            )
        }
        GGSpotlightController.shared.islandClient.sendStateOverride = { event in
            event.phase.rawValue.withCString { cstr in
                stateFn?(cstr)
            }
            return SpotlightAckReply(ok: true, inDropZone: false, dropRegion: nil)
        }
    } else {
        // Disabling the synthetic Island must not reconnect this test host to the user's live session.
        GGSpotlightController.shared.islandClient.queryGeometryOverride = { _ in nil }
        GGSpotlightController.shared.islandClient.sendStateOverride = nil
    }
}

@_cdecl("gg_spotlight_set_test_mouse")
public func gg_spotlight_set_test_mouse(_ enabled: Int32, _ x: Double, _ y: Double) {
    guard ProcessInfo.processInfo.environment["GG_SPOTLIGHT_TEST_HOST"] != nil else { return }
    if enabled != 0 {
        let pt = CGPoint(x: x, y: y)
        GGSpotlightController.shared.mouseLocationProvider = { pt }
    } else {
        GGSpotlightController.shared.mouseLocationProvider = { NSEvent.mouseLocation }
    }
}

/// Verified macOS 27.3 AppKit `_NSTextCursorIntelligenceEffect` (`0x18abc42a8..0x18abc4b14`)
/// and `SpotlightUIInternal.SearchField.sub_2b0c186d4` (`0x2b0c18d24`) backport for macOS 26.5-26.7.5.
final class GGSpotlightCursorIntelligenceEffect: NSObject {
    static let glowOpacity: Float = 0.5
    static let glowBlurRadius: Double = 2.0
    static let glowExtraWidth: CGFloat = 2.0
    static let glowCompositingFilterType = "plusL"

    static let gradientContainerOpacity: Float = 0.4
    static let gradientBlurRadius: Double = 5.0
    static let gradientWidthFactor: CGFloat = 4.0
    static let gradientContainerHeightFactor: CGFloat = 1.13
    static let gradientLayerHeightFactor: CGFloat = 1.31
    static let gradientCompositingFilterType = "plusLIgnoreAlpha"
    static let gradientLocations: [NSNumber] = [0.0, 0.33, 0.66, 1.0]
    static let gradientStartPoint = CGPoint(x: 0.5, y: 0.0)
    static let gradientEndPoint = CGPoint(x: 0.5, y: 1.0)

    private static var assocKey: UInt8 = 0

    weak var hostLayer: CALayer?
    let glowLayer: CALayer
    let gradientContainerLayer: CALayer
    let gradientLayer: CAGradientLayer
    private(set) var isEnabled: Bool = false

    private static func makeCAFilter(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel) else { return nil }
        return cls.perform(sel, with: type)?.takeUnretainedValue() as? NSObject
    }

    init(hostLayer: CALayer) {
        self.hostLayer = hostLayer

        // _setupGlowLayer (AppKit 27.3 0x18abc4358)
        let glow = CALayer()
        glow.backgroundColor = NSColor.white.cgColor
        glow.opacity = Self.glowOpacity
        if let plusL = Self.makeCAFilter(Self.glowCompositingFilterType) {
            glow.compositingFilter = plusL
        }
        if let blur = Self.makeCAFilter("gaussianBlur") {
            blur.setValue(NSNumber(value: Self.glowBlurRadius), forKey: "inputRadius")
            glow.filters = [blur]
        }
        self.glowLayer = glow

        // _setupGradientLayer (AppKit 27.3 0x18abc44f4)
        let gradContainer = CALayer()
        gradContainer.opacity = Self.gradientContainerOpacity
        let grad = CAGradientLayer()
        grad.colors = [
            NSColor(srgbRed: 1.0, green: 0.6, blue: 0.2, alpha: 1.0).cgColor,
            NSColor(srgbRed: 1.0, green: 0.85, blue: 0.3, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.3, green: 0.9, blue: 0.9, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.3, green: 0.5, blue: 1.0, alpha: 1.0).cgColor,
        ]
        grad.locations = Self.gradientLocations
        grad.startPoint = Self.gradientStartPoint
        grad.endPoint = Self.gradientEndPoint
        gradContainer.addSublayer(grad)
        if let blur = Self.makeCAFilter("gaussianBlur") {
            blur.setValue(NSNumber(value: Self.gradientBlurRadius), forKey: "inputRadius")
            gradContainer.filters = [blur]
        }
        if let plusLIgnoreAlpha = Self.makeCAFilter(Self.gradientCompositingFilterType) {
            gradContainer.compositingFilter = plusLIgnoreAlpha
        }
        self.gradientContainerLayer = gradContainer
        self.gradientLayer = grad

        super.init()
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if enabled {
            if let host = hostLayer {
                host.insertSublayer(gradientContainerLayer, at: 0)
                host.insertSublayer(glowLayer, at: 0)
            }
            layoutIfNeeded()
        } else {
            glowLayer.removeFromSuperlayer()
            gradientContainerLayer.removeFromSuperlayer()
        }
        CATransaction.commit()
    }

    // layoutIfNeeded (AppKit 27.3 0x18abc4830)
    func layoutIfNeeded() {
        guard let host = hostLayer else { return }
        let b = host.bounds
        let w = b.width
        let h = b.height
        let midX = b.midX
        let midY = b.midY

        let glowW = w + Self.glowExtraWidth
        glowLayer.bounds = CGRect(x: 0, y: 0, width: glowW, height: h)
        glowLayer.position = CGPoint(x: midX, y: midY)
        glowLayer.cornerRadius = glowW * 0.5

        let gradW = w * Self.gradientWidthFactor
        let containerH = h * Self.gradientContainerHeightFactor
        gradientContainerLayer.bounds = CGRect(x: 0, y: 0, width: gradW, height: containerH)
        gradientContainerLayer.position = CGPoint(x: midX, y: midY)

        let gradH = h * Self.gradientLayerHeightFactor
        gradientLayer.bounds = CGRect(x: 0, y: 0, width: gradW, height: gradH)
        gradientLayer.position = CGPoint(x: gradW * 0.5, y: containerH * 0.5)
    }

    private static func hasSpotlightSearchAncestor(_ view: NSView?) -> Bool {
        var cur = view
        while let v = cur {
            let name = NSStringFromClass(type(of: v))
            if name.contains("SearchField") || name.contains("DeleteHandlingTextView") {
                return true
            }
            cur = v.superview
        }
        return false
    }

    private static func isSpotlightSearchFieldIndicator(_ indicator: NSView) -> Bool {
        if hasSpotlightSearchAncestor(indicator.superview) {
            return true
        }
        if let overlay = indicator.superview,
           NSStringFromClass(type(of: overlay)) == "NSTextIndicatorOverlay" {
            let sel = NSSelectorFromString("observedClipView")
            if overlay.responds(to: sel),
               let clip = overlay.perform(sel)?.takeUnretainedValue() as? NSView {
                if hasSpotlightSearchAncestor(clip) {
                    return true
                }
                if let clipView = clip as? NSClipView, let doc = clipView.documentView {
                    let docName = NSStringFromClass(type(of: doc))
                    if docName.contains("DeleteHandlingTextView") || docName.contains("SearchField") {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// Mirrors 27.3 `SpotlightUIInternal.SearchField.sub_2b0c186d4`: enabled for Spotlight's SearchField
    /// inside `SPSpotlightPanel` unless the cursor is hidden (`insertionPointColor == NSColor.clear`).
    static func shouldEnable(for indicator: NSView, origColor: NSColor?) -> Bool {
        guard let window = indicator.window,
              NSStringFromClass(type(of: window)) == "SPSpotlightPanel" else {
            return false
        }
        if let origColor, origColor.isEqual(NSColor.clear) {
            return false
        }
        return isSpotlightSearchFieldIndicator(indicator)
    }

    private static func indicatorLayer(for indicator: NSView) -> CALayer? {
        indicator.layer?.sublayers?.first(where: { $0.name == "indicator" })
    }

    @discardableResult
    static func sync(indicator: NSView, origColor: NSColor?) -> GGSpotlightCursorIntelligenceEffect? {
        let enabled = shouldEnable(for: indicator, origColor: origColor)
        var effect = objc_getAssociatedObject(indicator, &assocKey) as? GGSpotlightCursorIntelligenceEffect
        if enabled {
            guard let host = indicatorLayer(for: indicator) else { return effect }
            if effect == nil || effect?.hostLayer !== host {
                effect?.setEnabled(false)
                let created = GGSpotlightCursorIntelligenceEffect(hostLayer: host)
                objc_setAssociatedObject(indicator, &assocKey, created, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                effect = created
            }
        }
        guard let effect else { return nil }
        if effect.isEnabled != enabled {
            effect.setEnabled(enabled)
            indicator.needsDisplay = true
        }
        return effect
    }

    static func layout(indicator: NSView, origColor: NSColor?) {
        guard let effect = sync(indicator: indicator, origColor: origColor), effect.isEnabled else { return }
        effect.layoutIfNeeded()
    }
}

@_cdecl("gg_spotlight_cursor_should_enable")
public func gg_spotlight_cursor_should_enable(_ indicatorPtr: UnsafeMutableRawPointer?, _ origColorPtr: UnsafeMutableRawPointer?) -> Int32 {
    guard let indicatorPtr else { return 0 }
    let indicator = Unmanaged<NSView>.fromOpaque(indicatorPtr).takeUnretainedValue()
    let origColor = origColorPtr.map { Unmanaged<NSColor>.fromOpaque($0).takeUnretainedValue() }
    return GGSpotlightCursorIntelligenceEffect.shouldEnable(for: indicator, origColor: origColor) ? 1 : 0
}

@_cdecl("gg_spotlight_cursor_sync")
public func gg_spotlight_cursor_sync(_ indicatorPtr: UnsafeMutableRawPointer?, _ origColorPtr: UnsafeMutableRawPointer?) {
    guard let indicatorPtr else { return }
    let indicator = Unmanaged<NSView>.fromOpaque(indicatorPtr).takeUnretainedValue()
    let origColor = origColorPtr.map { Unmanaged<NSColor>.fromOpaque($0).takeUnretainedValue() }
    _ = GGSpotlightCursorIntelligenceEffect.sync(indicator: indicator, origColor: origColor)
}

@_cdecl("gg_spotlight_cursor_layout")
public func gg_spotlight_cursor_layout(_ indicatorPtr: UnsafeMutableRawPointer?, _ origColorPtr: UnsafeMutableRawPointer?) {
    guard let indicatorPtr else { return }
    let indicator = Unmanaged<NSView>.fromOpaque(indicatorPtr).takeUnretainedValue()
    let origColor = origColorPtr.map { Unmanaged<NSColor>.fromOpaque($0).takeUnretainedValue() }
    GGSpotlightCursorIntelligenceEffect.layout(indicator: indicator, origColor: origColor)
}
