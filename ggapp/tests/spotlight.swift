// Unit tests for GGSpotlight Option 2 Campo two-platter layout, padded-frame alignment,
// seamless drag-to-detach continuity, 27.3 springs, dark glass styling, and fail-closed contracts.
// Compiled directly against ggapp/Spotlight/SpotlightCampo.swift + ggapp/Sources/Spring.swift + island/Sources/SpotlightWire.swift.
import AppKit
import Foundation
import notify

// Exercise the real synchronous transport, never the live ControlCenter endpoint.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--campo-test-client",
   CommandLine.arguments[2].hasPrefix("test.gg.campo.") {
    let client = GGSpotlightIslandClient(portName: CommandLine.arguments[2])
    guard let geometry = client.queryGeometry(displayID: 1), geometry.supportsTakeoverSignal == true else { exit(2) }
    for phase in [SpotlightCampoPhase.willShow, .dismissed, .willShow] {
        if phase == .willShow { client.beginSession() }
        guard client.sendState(displayID: 1, phase: phase, panelFrame: geometry.sensorRect.cgRect,
                               cornerRadius: 16)?.ok == true else { exit(3) }
    }
    exit(0) // Leave the second invocation active for the PID-exit watchdog.
}

private var failures = 0

private func check(_ cond: Bool, _ name: String, _ detail: String = "") {
    if cond {
        print("OK  \(name)")
    } else {
        print("FAIL \(name)\(detail.isEmpty ? "" : " (\(detail))")")
        failures += 1
    }
}

private func approx(_ a: Double, _ b: Double, eps: Double = 1e-4) -> Bool {
    abs(a - b) <= eps
}

// 1. Verified macOS 27.3 Campo constants (Apple 2x PROLED assets, 4K footage, MenuBarAgent, SpotlightUIInternal)
check(approx(Double(GGSpotlightMetrics.dockedWidth), 480.0), "27.3 Campo docked width is 480 pt")
check(approx(Double(GGSpotlightMetrics.dockedCollapsedHeight), 90.0), "27.3 Campo docked collapsed height is 90 pt")
check(approx(Double(GGSpotlightMetrics.dockedCornerRadius), 45.0), "27.3 Campo docked corner radius is 45 pt")
check(approx(Double(GGSpotlightMetrics.campoWidth), 520.0), "27.3 Campo floating width is 520 pt")
check(approx(Double(GGSpotlightMetrics.campoCollapsedHeight), 86.0), "27.3 Campo floating collapsed height is 86 pt")
check(approx(Double(GGSpotlightMetrics.campoCornerRadius), 43.0), "27.3 Campo floating corner radius is 43 pt")
check(approx(Double(GGSpotlightMetrics.platterGap), 8.0), "27.3 Campo two-platter gap is 8 pt")
check(approx(Double(GGSpotlightMetrics.sensorClearance), 34.0), "27.3 docked top sensor clearance is 34 pt")
check(approx(GGSpotlightMetrics.layoutSpringDamping, 0.7), "27.3 CampoSprings.transitionLayout damping is 0.7")
check(approx(GGSpotlightMetrics.layoutSpringResponse, 0.4), "27.3 CampoSprings.transitionLayout response is 0.4")
check(approx(GGSpotlightMetrics.opacitySpringDamping, 1.0), "27.3 CampoSprings.opacity damping is 1.0")
check(approx(GGSpotlightMetrics.opacitySpringResponse, 0.3), "27.3 CampoSprings.opacity response is 0.3")
check(approx(GGSpotlightMetrics.morphOpenLayoutDamping, 1.0)
      && approx(GGSpotlightMetrics.morphOpenLayoutResponse, 0.34)
      && approx(GGSpotlightMetrics.transitionOpacitySpringDamping, 1.0)
      && approx(GGSpotlightMetrics.transitionOpacitySpringResponse, 0.43)
      && approx(Double(GGSpotlightMetrics.hiddenContentBlurRadius), 20.0)
      && approx(GGSpotlightMetrics.morphCloseLayoutDamping, 1.0)
      && approx(GGSpotlightMetrics.morphCloseLayoutResponse, 0.22)
      && approx(GGSpotlightMetrics.morphCloseOpacityDamping, 1.0)
      && approx(GGSpotlightMetrics.morphCloseOpacityResponse, 0.16)
      && approx(GGSpotlightMetrics.morphCloseSettleDelay, 0.34)
      && approx(GGSpotlightMetrics.throughInertCollapseDelay, 0.195)
      && approx(GGSpotlightMetrics.morphCloseCollisionThreshold, 0.025)
      && approx(GGSpotlightMetrics.floatingCloseFadeDuration, 0.14),
      "critically damped open morph (1.0/0.34), 27.3 transitionOpacity (1.0/0.43), hiddenContentBlurRadius (20 pt), close morph (1.0/0.22, 1.0/0.16, 0.34 s cap), throughInert handoff (0.195 s / 0.025), and floating close fade (0.14 s) match constants")
check(approx(Double(GGSpotlightMetrics.floatingGlassGradientOpacity), 0.90)
      && approx(Double(GGSpotlightMetrics.floatingGlassGradientHeightFactor), 1.05),
      "floating glassGradient matches 27.3 Relab calibration (opacity 0.90, height factor 1.05)")
check(approx(Double(GGSpotlightMetrics.glassFaceAlpha), 0.4), "27.3 CampoGlass face fill alpha is 0.4")
check(approx(Double(GGSpotlightMetrics.specularAlpha), 0.4)
      && approx(Double(GGSpotlightMetrics.specularKeyHeight), 1.0)
      && approx(Double(GGSpotlightMetrics.specularFillHeight), 1.0)
      && approx(Double(GGSpotlightMetrics.specularFillSpreadDegrees), 120.0)
      && approx(Double(GGSpotlightMetrics.specularEffectOffset), -1.0),
      "27.3 CampoGlass.specular constants match verified 0x10058faec values")
check(approx(Double(GGSpotlightMetrics.glassShadowOpacity), 0.25)
      && approx(Double(GGSpotlightMetrics.glassShadowOffsetY), 8.0)
      && approx(Double(GGSpotlightMetrics.glassShadowRadius), 18.0)
      && approx(Double(GGSpotlightMetrics.glassShadowPadding), 64.0),
      "27.3 CampoGlass.shadow constants match 0.25 opacity, 8 pt offset, 18 pt radius, and 64 pt child-window padding")
check(approx(Double(GGSpotlightMetrics.sensorBlendBlurRadius), 18.0)
      && approx(Double(GGSpotlightMetrics.sensorBlendDefaultWidthFactor), 0.75),
      "27.3 SensorGradient constants match blur=18 pt and defaultWidthFactor=0.75")
check(approx(Double(GGSpotlightMetrics.glassGradientExtraHeight), 38.0), "27.3 Campo glassGradientExtraHeight is 38 pt")
check(approx(Double(GGSpotlightMetrics.glassGradientHeight(originY: 0.0, pillHeight: 90.0)), 128.0)
      && approx(Double(GGSpotlightMetrics.glassGradientHeight(originY: 6.0, pillHeight: 90.0)), 140.0),
      "27.3 glassGradient height follows 2*originY + pillHeight + 38 pt formula")
let gradStops = GGSpotlightMetrics.glassGradientStops()
check(gradStops.locations.count == 9
      && approx(Double(gradStops.alphas.first ?? -1), 1.0)
      && approx(Double(gradStops.alphas[4]), 0.5, eps: 0.01)
      && approx(Double(gradStops.alphas.last ?? -1), 0.0),
      "27.3 CampoGlassComponent.glassGradient eases 1.0 -> 0.5 -> 0.0 via easeInOut")
let accGeom = GGSpotlightMetrics.springParameters(
    dampingRatio: GGSpotlightMetrics.accessoryPresentDamping,
    response: GGSpotlightMetrics.accessoryPresentResponse
)
let accFade = GGSpotlightMetrics.springParameters(
    dampingRatio: GGSpotlightMetrics.accessoryPresentFadeDamping,
    response: GGSpotlightMetrics.accessoryPresentFadeResponse
)
let accDismissGeom = GGSpotlightMetrics.springParameters(
    dampingRatio: GGSpotlightMetrics.accessoryDismissDamping,
    response: GGSpotlightMetrics.accessoryDismissResponse
)
let accDismissFade = GGSpotlightMetrics.springParameters(
    dampingRatio: GGSpotlightMetrics.accessoryDismissFadeDamping,
    response: GGSpotlightMetrics.accessoryDismissFadeResponse
)
check(approx(Double(GGSpotlightMetrics.accessoryHiddenScale), 0.98)
      && approx(Double(GGSpotlightMetrics.accessoryHiddenBlurRadius), 36.0)
      && approx(Double(GGSpotlightMetrics.accessoryDismissBlurRadius), 36.0)
      && approx(Double(accGeom.stiffness), 273.396, eps: 0.1)
      && approx(Double(accGeom.damping), 26.985, eps: 0.1)
      && approx(Double(accFade.stiffness), 438.649, eps: 0.1)
      && approx(Double(accFade.damping), 27.227, eps: 0.1)
      && approx(Double(accDismissGeom.stiffness), 815.670, eps: 0.2)
      && approx(Double(accDismissGeom.damping), 57.120, eps: 0.2)
      && approx(Double(accDismissFade.stiffness), 1093.585, eps: 0.2)
      && approx(Double(accDismissFade.damping), 66.139, eps: 0.2),
      "27.3 accessories present/dismiss springs and 36 pt blur radius match verified constants")
let accTFlipped = GGSpotlightMetrics.accessoryStartTransform(size: CGSize(width: 480, height: 370), isFlipped: true)
check(approx(Double(accTFlipped.m11), 0.98)
      && approx(Double(accTFlipped.m22), 0.98)
      && approx(Double(accTFlipped.m41), 480.0 * 0.5 * (1.0 - 0.98), eps: 0.01)
      && approx(Double(accTFlipped.m42), 370.0 * 0.5 * (1.0 - 0.98) - 10.0, eps: 0.01),
      "27.3 accessories start transform scales 0.98 around center and tucks 10 pt toward pill")

// 2. Two-platter layout geometry (collapsed vs expanded, docked vs floating)
let dockedCollapsedLayout = GGSpotlightMetrics.platterLayout(
    unpaddedSize: CGSize(width: 480, height: 90),
    docked: true,
    navBarHeight: 90
)
check(!dockedCollapsedLayout.isSplit, "docked 480x90 bar is single pill (not split)")
check(dockedCollapsedLayout.topPill == CGRect(x: 0, y: 0, width: 480, height: 90), "docked collapsed topPill matches unpadded rect")
check(approx(Double(dockedCollapsedLayout.topRadius), 45.0), "docked collapsed pill radius is 45 pt")
check(dockedCollapsedLayout.resultsCard == nil, "docked collapsed has no results platter")
if let cap = dockedCollapsedLayout.sensorCap {
    check(approx(Double(cap.width), 59.0) && approx(Double(cap.height), 34.0) && approx(Double(cap.midX), 240.0) && approx(Double(cap.maxY), 90.0),
          "docked collapsed places 59x34 sensor cap at top-center", "\(cap)")
} else {
    check(false, "docked collapsed includes top sensor cap")
}

let dockedExpandedLayout = GGSpotlightMetrics.platterLayout(
    unpaddedSize: CGSize(width: 480, height: 430),
    docked: true,
    navBarHeight: 90
)
check(dockedExpandedLayout.isSplit, "docked 480x430 expanded Spotlight splits into two platters")
check(dockedExpandedLayout.topPill == CGRect(x: 0, y: 340, width: 480, height: 90),
      "docked expanded topPill sits at top (y=340..430)", "\(dockedExpandedLayout.topPill)")
check(approx(Double(dockedExpandedLayout.topRadius), 45.0), "docked expanded topPill keeps 45 pt capsule radius")
if let res = dockedExpandedLayout.resultsCard {
    check(res == CGRect(x: 0, y: 0, width: 480, height: 332), "docked expanded resultsCard fills below 8 pt gap", "\(res)")
    check(approx(Double(dockedExpandedLayout.topPill.minY - res.maxY), 8.0), "exact 8 pt transparent gap between topPill and resultsCard")
    check(approx(Double(dockedExpandedLayout.resultsRadius), 28.0), "results platter uses 28 pt continuous radius")
} else {
    check(false, "docked expanded must produce resultsCard")
}

let floatingCollapsedLayout = GGSpotlightMetrics.platterLayout(
    unpaddedSize: CGSize(width: 520, height: 86),
    docked: false,
    navBarHeight: 86
)
check(!floatingCollapsedLayout.isSplit && floatingCollapsedLayout.sensorCap == nil,
      "floating collapsed has single pill and no sensor cap")
check(approx(Double(floatingCollapsedLayout.topRadius), 43.0), "floating collapsed pill radius is 43 pt")

let floatingExpandedLayout = GGSpotlightMetrics.platterLayout(
    unpaddedSize: CGSize(width: 520, height: 430),
    docked: false,
    navBarHeight: 86
)
check(floatingExpandedLayout.isSplit && floatingExpandedLayout.sensorCap == nil, "floating expanded splits cleanly without sensor cap")
if let res = floatingExpandedLayout.resultsCard {
    check(approx(Double(floatingExpandedLayout.topPill.minY - res.maxY), 8.0), "floating expanded keeps exact 8 pt gap")
    check(res == CGRect(x: 0, y: 0, width: 520, height: 336), "floating expanded resultsCard height is 336 pt", "\(res)")
} else {
    check(false, "floating expanded must produce resultsCard")
}

// 2b. Flipped NUIContainerStackView layout (real macOS 26.6 Spotlight SearchNavigationController.baseContainerView)
let flippedDockedExpanded = GGSpotlightMetrics.platterLayout(
    unpaddedSize: CGSize(width: 480, height: 430),
    docked: true,
    navBarHeight: 90,
    isFlipped: true
)
check(flippedDockedExpanded.isSplit, "flipped docked 480x430 splits into two platters")
check(flippedDockedExpanded.topPill == CGRect(x: 0, y: 0, width: 480, height: 90),
      "flipped topPill sits at y=0..90", "\(flippedDockedExpanded.topPill)")
if let cap = flippedDockedExpanded.sensorCap {
    check(approx(Double(cap.minY), 0.0) && approx(Double(cap.height), 34.0) && approx(Double(cap.midX), 240.0),
          "flipped sensorCap pins to top edge y=0..34", "\(cap)")
} else {
    check(false, "flipped docked layout includes top sensorCap")
}
if let res = flippedDockedExpanded.resultsCard {
    check(res == CGRect(x: 0, y: 98, width: 480, height: 332),
          "flipped resultsCard sits at y=98..430 (8 pt below topPill)", "\(res)")
    check(approx(Double(res.minY - flippedDockedExpanded.topPill.maxY), 8.0),
          "flipped layout preserves exact 8 pt transparent gap")
} else {
    check(false, "flipped docked expanded must produce resultsCard")
}

// 3. Corner radius & collapsed classification
check(GGSpotlightMetrics.isCollapsed(height: 56), "56 pt 26.6 bar is collapsed")
check(GGSpotlightMetrics.isCollapsed(height: 90), "90 pt 27.3 docked bar is collapsed")
check(!GGSpotlightMetrics.isCollapsed(height: 430), "430 pt expanded panel is not collapsed")
check(approx(Double(GGSpotlightMetrics.effectiveCornerRadius(for: CGSize(width: 480, height: 90), docked: true)), 45.0),
      "docked collapsed 480x90 gets 45 pt corner radius")
check(approx(Double(GGSpotlightMetrics.effectiveCornerRadius(for: CGSize(width: 520, height: 86), docked: false)), 43.0),
      "floating collapsed 520x86 gets 43 pt corner radius")
check(approx(Double(GGSpotlightMetrics.effectiveCornerRadius(for: CGSize(width: 480, height: 430), docked: true)), 28.0),
      "expanded 430 pt panel gets 28 pt corner radius")

// 4. Always-dark Campo glass tint + accessibility styles (no gradients)
let darkGlass = GGSpotlightMetrics.campoGlassTint(reduceTransparency: false)
check(approx(Double(darkGlass.alphaComponent), 0.42, eps: 0.05), "dark Campo glass tint matches 27.3 ~0.4 alpha")
let opaqueGlass = GGSpotlightMetrics.campoGlassTint(reduceTransparency: true)
check(opaqueGlass.alphaComponent >= 0.85, "Reduce Transparency raises Campo glass tint opacity")
let topPillTint = GGSpotlightMetrics.topPillGlassTint(docked: true, reduceTransparency: false)
check(approx(Double(topPillTint.alphaComponent), 0.40, eps: 0.01), "top search pill uses exact 27.3 CampoGlass faceFill alpha 0.4")
let transientCollapsed = GGSpotlightMetrics.platterLayout(unpaddedSize: CGSize(width: 480, height: 90), docked: true, navBarHeight: 56, isFlipped: true)
check(!transientCollapsed.isSplit && transientCollapsed.resultsCard == nil, "90 pt collapsed pill never splits on transient 56 pt navBarHeight")

// 5. Padded/unpadded frame alignment (eliminates 26.6 animationWindowPadding 40 pt drift)
let displayFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
let sensorRect = CGRect(x: 726.5, y: 941, width: 59, height: 34)
let dropZone = spotlightDropRegion(sensorRect: sensorRect, displayFrame: displayFrame)
let animPadding = NSDirectionalEdgeInsets(top: 40, leading: 40, bottom: 40, trailing: 40)

let unpaddedDockedOrigin = GGSpotlightMetrics.dockedOrigin(
    windowSize: CGSize(width: 480, height: 90),
    sensorRect: sensorRect,
    displayFrame: displayFrame
)
check(approx(Double(unpaddedDockedOrigin.x + 240), Double(sensorRect.midX)), "unpadded docked Spotlight centers on sensor midX")
check(approx(Double(unpaddedDockedOrigin.y + 90), Double(sensorRect.maxY)), "unpadded docked Spotlight locks top edge to sensor maxY")

let paddedDockedOrigin = GGSpotlightMetrics.dockedPaddedOrigin(
    unpaddedSize: CGSize(width: 480, height: 90),
    padding: animPadding,
    sensorRect: sensorRect,
    displayFrame: displayFrame
)
check(approx(Double(paddedDockedOrigin.x), Double(unpaddedDockedOrigin.x - 40)),
      "padded docked origin shifts left by leading animationWindowPadding (40 pt)")
check(approx(Double(paddedDockedOrigin.y), Double(unpaddedDockedOrigin.y - 40)),
      "padded docked origin shifts down by bottom animationWindowPadding (40 pt)")
// Unpadding back must land exact top edge on sensorRect.maxY:
let paddedRect = CGRect(origin: paddedDockedOrigin, size: CGSize(width: 480 + 80, height: 90 + 80))
let restoredUnpadded = CGRect(
    x: paddedRect.minX + animPadding.leading,
    y: paddedRect.minY + animPadding.bottom,
    width: paddedRect.width - animPadding.leading - animPadding.trailing,
    height: paddedRect.height - animPadding.top - animPadding.bottom
)
check(approx(Double(restoredUnpadded.maxY), Double(sensorRect.maxY)) && approx(Double(restoredUnpadded.midX), Double(sensorRect.midX)),
      "round-trip padded -> unpadded lands exact top-center on sensorRect without 40 pt drift")

// 6. Seamless drag-to-detach _dragOffset continuity (zero jump on handoff)
let dragOffset = GGSpotlightMetrics.detachedDragOffset(
    mouseLocation: CGPoint(x: 756, y: 890),
    unpaddedOrigin: CGPoint(x: 516, y: 865)
)
check(approx(Double(dragOffset.x), 240.0) && approx(Double(dragOffset.y), 25.0),
      "detached dragOffset equals mouseLocation - current unpaddedOrigin for zero-jump handoff")

// 7. Fail-closed runtime contract verification (includes 26.6 padding, dragOffset, shouldCenter, width, separator selectors)
let validSpecs: [String: [String: String]] = [
    "SPSpotlightPanel": [
        "-configureAppearanceAndBehavior": "v16@0:8",
        "-setFrame:display:": "v52@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16c48",
        "-setFrame:display:animate:": "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16c48c52",
        "-setFrameOrigin:": "v32@0:8{CGPoint=dd}16",
        "-setMinSize:": "v32@0:8{CGSize=dd}16",
        "-setMaxSize:": "v32@0:8{CGSize=dd}16",
        "-setLevel:": "v24@0:8q16",
        "-setAlphaValue:": "v24@0:8d16",
        "-orderOut:": "v24@0:8@16",
        "-close": "v16@0:8",
        "-defaultPositionOriginForWindowSize:screen:": "{CGPoint=dd}40@0:8{CGSize=dd}16@32",
        "-constrainFrameRect:toScreen:": "{CGRect={CGPoint=dd}{CGSize=dd}}56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48",
        "-unpaddedFrameWithFrame:": "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16",
        "-paddedFrameWithFrame:": "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16",
        "-setDragOffset:": "v32@0:8{CGPoint=dd}16",
        "-setShouldCenter:": "v20@0:8c16",
        "-mouseDown:": "v24@0:8@16",
        "-mouseDragged:": "v24@0:8@16",
        "-mouseUp:": "v24@0:8@16",
    ],
    "_TtC17SpotlightAppMacOS20MainWindowController": [
        "-invokeSpotlightWithResetPosition:reason:animated:completion:": "v40@0:8c16Q20c28@?32",
        "-dismissSpotlightWithAnimated:completion:": "v28@0:8c16@?20",
        "-spotlightPanel": "@16@0:8",
    ],
    "_TtC17SpotlightAppMacOS15SearchConstants": [
        "+heightCollapsed": "d16@0:8",
        "+windowCornerRadius": "d16@0:8",
        "+standardWindowWidth": "d16@0:8",
        "+separatorHeight": "d16@0:8",
    ],
]

func lookup(_ specs: [String: [String: String]]) -> GGSpotlightContractLookup {
    GGSpotlightContractLookup(
        hasClass: { specs[$0] != nil },
        encoding: { cls, sel, isClass in
            specs[cls]?[(isClass ? "+" : "-") + sel]
        }
    )
}

check(GGSpotlightContracts.validate(lookup: lookup(validSpecs)) == nil,
      "contracts pass when all required 26.6 Option 2 Spotlight classes and encodings match")

var wrongLevel = validSpecs
wrongLevel["SPSpotlightPanel"]?["-setLevel:"] = "v20@0:8i16"
check(GGSpotlightContracts.validate(lookup: lookup(wrongLevel)) != nil, "panel level ABI mismatch fails closed")

var missingPaddingSel = validSpecs
missingPaddingSel["SPSpotlightPanel"]?.removeValue(forKey: "-unpaddedFrameWithFrame:")
if let err = GGSpotlightContracts.validate(lookup: lookup(missingPaddingSel)) {
    check(err.contains("unpaddedFrameWithFrame:"), "missing unpaddedFrameWithFrame: fails closed", err)
} else {
    check(false, "missing unpaddedFrameWithFrame: must fail closed")
}

var wrongEnc = validSpecs
wrongEnc["_TtC17SpotlightAppMacOS20MainWindowController"]?["-dismissSpotlightWithAnimated:completion:"] = "v16@0:8"
if let err = GGSpotlightContracts.validate(lookup: lookup(wrongEnc)) {
    check(err.contains("dismissSpotlightWithAnimated:completion:"), "wrong type encoding fails closed", err)
} else {
    check(false, "wrong type encoding must fail closed")
}

// 8. Docked state machine (rubberband -> detach -> floating -> two-stage preCollapse/-160 pt -> dropRegion -> redock)
let preCollapseZone = GGSpotlightWire.preCollapseRegion(for: dropZone)
check(approx(Double(dropZone.width), Double(sensorRect.width + 40.0))
      && approx(Double(dropZone.height), Double(sensorRect.height + 120.0))
      && approx(Double(preCollapseZone.width), Double(dropZone.width + 320.0))
      && approx(Double(preCollapseZone.height), Double(dropZone.height + 320.0)),
      "27.3 dropRegion (sensor+40 x sensor+120) and preCollapseRegion (-160 pt inset) match verified geometry")

var dragSample = GGSpotlightDragSample()
dragSample.observe(.zero, at: 1)
dragSample.observe(CGPoint(x: 10, y: -20), at: 1.1)
dragSample.observe(CGPoint(x: 400, y: 200), at: 1.1)
check(approx(dragSample.velocity.x, 35) && approx(dragSample.velocity.y, -70), "velocity filters both axes and ignores repeated timestamps")
dragSample.observe(CGPoint(x: 10, y: -20), at: 1.2)
check(approx(dragSample.velocity.x, 22.75), "resting samples decay velocity")
check(GGSpotlightDragSample.relativeVelocity(500, delta: -20) == -8 && GGSpotlightDragSample.relativeVelocity(20, delta: 1) == 0,
      "dock velocity uses signed distance, clamps and avoids small divisors")

var interrupted = GGSpotlightDockStateMachine()
_ = interrupted.prepareInvoke(dockEnabled: true, islandAvailable: true, displayID: 1, resetPosition: false)
interrupted.beginDrag(at: .zero, windowOrigin: .zero)
_ = interrupted.prepareInvoke(dockEnabled: false, islandAvailable: false, displayID: 0, resetPosition: false)
check(!interrupted.isDragging && !interrupted.isDocked, "disabling dock cancels drag without mouseUp")

var sm = GGSpotlightDockStateMachine()
let invokeDocked = sm.prepareInvoke(dockEnabled: true, islandAvailable: true, displayID: 1, resetPosition: false)
check(invokeDocked == .docked(displayID: 1), "invoke with dock enabled + island available starts docked")

sm.beginDrag(at: CGPoint(x: 756, y: 950), windowOrigin: unpaddedDockedOrigin)
let drag1 = sm.updateDrag(to: CGPoint(x: 766, y: 930), windowSize: CGSize(width: 480, height: 90), dropRegion: dropZone)
check(drag1.action == .rubberband(delta: GGSpotlightMetrics.rubberbandOffset(dx: 10, dy: -20)) && !drag1.didCollapseForDragIn,
      "dragging within 48 pt detach threshold rubberbands without detaching")

let drag2 = sm.updateDrag(to: CGPoint(x: 756, y: 890), windowSize: CGSize(width: 480, height: 90), dropRegion: dropZone)
check(drag2.action == .detached && sm.state == .floating,
      "dragging past 48 pt threshold detaches cleanly")

var returning = sm
_ = returning.updateDrag(to: CGPoint(x: 756, y: 950), windowSize: CGSize(width: 520, height: 86), dropRegion: dropZone)
let returned = returning.endDrag(windowFrame: CGRect(x: 496, y: 889, width: 520, height: 86), dropRegion: dropZone, displayID: 1)
check(returned.action == .redocked(displayID: 1), "drag out and back can redock before mouseUp")

let endAfterDetach = sm.endDrag(windowFrame: CGRect(x: 516, y: 600, width: 480, height: 90), dropRegion: dropZone, displayID: 1)
check(endAfterDetach.action == .none && sm.state == .floating, "releasing detached window away from Island stays floating")
check(sm.prepareInvoke(dockEnabled: true, islandAvailable: true, displayID: 1, resetPosition: false) == .floating,
      "re-invoking after user detach remembers floating preference")

// Stage 0: far below preCollapseRegion (y in [661, 1135]); topAnchor.y = 586 -> neither preCollapse nor dropZone
sm.beginDrag(at: CGPoint(x: 756, y: 520), windowOrigin: CGPoint(x: 496, y: 500))
let dragInFar = sm.updateDrag(to: CGPoint(x: 756, y: 520), windowSize: CGSize(width: 520, height: 86), dropRegion: dropZone)
check(dragInFar.action == .floatingDrag(inPreCollapseZone: false, inDropZone: false) && !dragInFar.didCollapseForDragIn && !sm.didCollapseForDragIn,
      "floating drag outside preCollapseRegion keeps results expanded")

// Stage 1: approaching inside -160 pt preCollapseRegion (topAnchor.y = 746, outside dropRegion y >= 821) -> triggers didCollapseForDragIn
let dragInPre = sm.updateDrag(to: CGPoint(x: 756, y: 680), windowSize: CGSize(width: 520, height: 86), dropRegion: dropZone)
check(dragInPre.action == .floatingDrag(inPreCollapseZone: true, inDropZone: false) && dragInPre.didCollapseForDragIn && sm.didCollapseForDragIn,
      "floating drag entering -160 pt preCollapseRegion triggers early didCollapseForDragIn")

// Cancelling drag-in by releasing outside dropRegion keeps floating and signals didCollapseForDragIn for smooth restore
let cancelDragIn = sm.endDrag(windowFrame: CGRect(x: 496, y: 660, width: 520, height: 86), dropRegion: dropZone, displayID: 1)
check(cancelDragIn.action == .none && cancelDragIn.didCollapseForDragIn && !sm.didCollapseForDragIn && sm.state == .floating,
      "releasing outside dropRegion after preCollapse stays floating and resets drag-in collapse flag")

// Stage 2: dragging all the way into exact 27.3 dropRegion and releasing redocks
sm.beginDrag(at: CGPoint(x: 756, y: 520), windowOrigin: CGPoint(x: 496, y: 500))
let dragInNear = sm.updateDrag(to: CGPoint(x: 756, y: 880), windowSize: CGSize(width: 520, height: 86), dropRegion: dropZone)
check(dragInNear.action == .floatingDrag(inPreCollapseZone: true, inDropZone: true) && dragInNear.didCollapseForDragIn,
      "floating drag entering 27.3 dropRegion activates both preCollapse and drop zone")
let redock = sm.endDrag(windowFrame: CGRect(x: 496, y: 896, width: 520, height: 86), dropRegion: dropZone, displayID: 1)
check(redock.action == .redocked(displayID: 1) && redock.didCollapseForDragIn && sm.state == .docked(displayID: 1),
      "releasing inside 27.3 dropRegion redocks cleanly")

check(sm.prepareInvoke(dockEnabled: false, islandAvailable: true, displayID: 1, resetPosition: true) == .floating,
      "dockEnabled=false forces standalone floating mode")
check(sm.prepareInvoke(dockEnabled: true, islandAvailable: false, displayID: 1, resetPosition: true) == .floating,
      "islandAvailable=false falls back to standalone floating mode")

// 9. Wire codec round-trip, CAFilter gaussianBlur SPI check, and Round 8 single-shell morph + sensorCap tests
if let caFilterCls = NSClassFromString("CAFilter") as? NSObject.Type,
   caFilterCls.responds(to: NSSelectorFromString("filterWithType:")),
   let blur = caFilterCls.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?.takeUnretainedValue() as? NSObject {
    blur.setValue("ggAccessoryBlur", forKey: "name")
    blur.setValue(NSNumber(value: Double(GGSpotlightMetrics.accessoryHiddenBlurRadius)), forKey: "inputRadius")
    let nameOk = (blur.value(forKey: "name") as? String) == "ggAccessoryBlur"
    let radiusOk = approx((blur.value(forKey: "inputRadius") as? NSNumber)?.doubleValue ?? -1, 36.0)
    check(nameOk && radiusOk, "CAFilter gaussianBlur supports name and inputRadius=36.0 for results present/dismiss")
} else {
    check(false, "CAFilter gaussianBlur must be available on macOS 26.6")
}

// 9b. Pure single-shell geometric morph state machine (inertPill 59x32 <-> docked 480x90)
let morphFullRect = CGRect(x: 0, y: 0, width: 480, height: 90)
let morphSensorFlipped = GGSpotlightMetrics.morphSensorPillRect(
    in: morphFullRect,
    sensorSize: CGSize(width: 59, height: 32),
    isFlipped: true
)
check(approx(Double(morphSensorFlipped.width), 59.0)
      && approx(Double(morphSensorFlipped.height), 32.0)
      && approx(Double(morphSensorFlipped.midX), 240.0)
      && approx(Double(morphSensorFlipped.minY), 0.0),
      "morphSensorPillRect pins 59x32 sensor pill to top-center in flipped coordinates")
let morphSensorNonFlipped = GGSpotlightMetrics.morphSensorPillRect(
    in: morphFullRect,
    sensorSize: CGSize(width: 59, height: 32),
    isFlipped: false
)
check(approx(Double(morphSensorNonFlipped.maxY), 90.0) && approx(Double(morphSensorNonFlipped.midX), 240.0),
      "morphSensorPillRect pins 59x32 sensor pill to top-center in non-flipped coordinates")

// A zero-length display-link sample must not consume an artificial 1/240 s of motion.
var stationary = GGSpotlightMorphState()
stationary.usesTakeover = true
stationary.beginOpen(reduceMotion: false)
_ = stationary.step(dt: 0)
check(stationary.layoutSpring.value == 0 && stationary.heightSpring.value == 0, "zero-time open does not jump ahead")

for hz in [30.0, 60.0, 120.0] {
    func afterPull(_ speed: Double) -> GGSpotlightMorphState {
        var state = GGSpotlightMorphState()
        state.usesTakeover = true
        state.beginOpen(reduceMotion: false, pullSpeed: speed)
        for _ in 0..<Int(hz / 10) { _ = state.step(dt: 1 / hz) }
        return state
    }
    let keyboard = afterPull(0), slow = afterPull(90), fast = afterPull(720), extreme = afterPull(1e6)
    check(fast.layoutSpring.value > slow.layoutSpring.value && slow.layoutSpring.value > keyboard.layoutSpring.value
          && fast.heightSpring.value > slow.heightSpring.value && slow.heightSpring.value > keyboard.heightSpring.value,
          "faster pull advances both axes at \(hz) Hz")
    check(fast.layoutSpring.value == extreme.layoutSpring.value && fast.heightSpring.value == extreme.heightSpring.value
          && afterPull(.nan).layoutSpring.value == keyboard.layoutSpring.value, "pull velocity is bounded at \(hz) Hz")
}

var pullClose = GGSpotlightMorphState()
pullClose.usesTakeover = true
pullClose.snapOpen()
pullClose.beginClose(reduceMotion: false, pullSpeed: 720)
check(pullClose.layoutSpring.velocity == -8 && pullClose.heightSpring.velocity == -8,
      "upward pull hands negative velocity to both close axes")
var reversedPull = GGSpotlightMorphState()
reversedPull.usesTakeover = true
reversedPull.beginOpen(reduceMotion: false)
_ = reversedPull.step(dt: 0.05)
let oldWidth = reversedPull.layoutSpring.value, oldHeight = reversedPull.heightSpring.value
reversedPull.beginClose(reduceMotion: false, pullSpeed: 900)
check(reversedPull.layoutSpring.value == oldWidth && reversedPull.heightSpring.value == oldHeight
      && approx(reversedPull.layoutSpring.velocity, -8 * oldWidth) && approx(reversedPull.heightSpring.velocity, -8 * oldHeight),
      "pull reversal limits velocity by remaining progress without a position jump")

var takeover = GGSpotlightMorphState()
takeover.usesTakeover = true
takeover.beginOpen(reduceMotion: false)
for _ in 0..<12 { _ = takeover.step(dt: 1.0 / 120) }
let openingShell = takeover.frame(sensorRect: CGRect(x: 210, y: 0, width: 60, height: 32),
                                  fullRect: CGRect(x: 0, y: 0, width: 480, height: 90), fullRadius: 45, isFlipped: true)
let widthProgress = (openingShell.pillRect.width - 60) / 420
let heightProgress = (openingShell.pillRect.height - 32) / 58
check(widthProgress > heightProgress + 0.05, "takeover width leads height during expansion")
let beforeReversal = takeover.heightSpring
_ = takeover.beginClose(reduceMotion: false)
check(takeover.heightSpring.value == beforeReversal.value && takeover.heightSpring.velocity == beforeReversal.velocity,
      "takeover reversal preserves independent height and velocity")
takeover.snapOpen()
_ = takeover.beginClose(reduceMotion: false)
for _ in 0..<12 { _ = takeover.step(dt: 1.0 / 120) }
check(takeover.heightSpring.value < takeover.layoutSpring.value, "takeover height closes ahead of width")
takeover.beginOpen(reduceMotion: true)
check(takeover.heightSpring.value == 1 && takeover.layoutSpring.value == 1, "reduced motion settles both axes")

var morph = GGSpotlightMorphState()
let openGen1 = morph.beginOpen(reduceMotion: false)
let f0 = morph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
check(morph.phase == .opening
      && f0.pillRect == morphSensorFlipped
      && approx(Double(f0.cornerRadius), 16.0)
      && approx(Double(f0.backingOpacity), 1.0)
      && approx(Double(f0.chromeOpacity), 0.0)
      && approx(Double(f0.contentOpacity), 0.0)
      && approx(Double(f0.contentBlurRadius), 20.0),
      "open morph starts at exact 59x32 r=16 solid black backing with chrome=0 and content blur=20 pt")

var openSteps = 0
var openNeverClipped = true
var openAlwaysCapsule = true
while morph.step(dt: 1.0 / 120.0) && openSteps < 300 {
    openSteps += 1
    let cur = morph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
    if cur.pillRect.width > morphFullRect.width + 0.01
        || cur.pillRect.height > morphFullRect.height + 0.01
        || cur.pillRect.minX < morphFullRect.minX - 0.01 {
        openNeverClipped = false
    }
    if abs(cur.cornerRadius - min(cur.pillRect.width, cur.pillRect.height) * 0.5) > 0.05 {
        openAlwaysCapsule = false
    }
}
let fOpen = morph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
check(morph.phase == .open
      && openSteps > 10 && openSteps < 300
      && openNeverClipped && openAlwaysCapsule
      && fOpen.pillRect == morphFullRect
      && approx(Double(fOpen.cornerRadius), 45.0)
      && approx(Double(fOpen.backingOpacity), 0.0)
      && approx(Double(fOpen.chromeOpacity), 1.0)
      && approx(Double(fOpen.contentBlurRadius), 0.0),
      "open morph settles smoothly onto full 480x90 r=45 pill without exceeding 0-pt window bounds or shearing corners square")

// Reverse close morph + mid-close re-invoke cancellation
let closeGen = morph.beginClose(reduceMotion: false)
check(morph.phase == .closing && closeGen > openGen1, "beginClose enters closing phase and advances generation token")
for _ in 0..<12 { _ = morph.step(dt: 1.0 / 120.0) }
let midCloseFrame = morph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
check(midCloseFrame.pillRect.width < 480.0 && midCloseFrame.pillRect.width > 59.0
      && midCloseFrame.backingOpacity > 0.05 && midCloseFrame.contentBlurRadius > 1.0,
      "mid-close morph shrinks pill continuously while ramping solid black backing and content blur")

let reopenGen = morph.beginOpen(reduceMotion: false)
check(morph.phase == .opening && reopenGen > closeGen && morph.layoutSpring.value > 0.0 && morph.layoutSpring.value < 1.0,
      "mid-close re-invoke cancels pending close generation and reverses smoothly from current spring position")

// Full critically damped close to idleClosed: strictly monotonic (zero undershoot-clamp stall),
// settles naturally below < 3.0 pt & chromeOpacity < 0.015 before the 0.34 s safety cap (no 200 ms frozen tail).
let closeGen2 = morph.beginClose(reduceMotion: false)
var closeSteps = 0
var prevW: CGFloat = 9999.0
var monotonicShrink = true
var lastPreSettleFrame = morph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
while morph.step(dt: 1.0 / 120.0) && closeSteps < 120 {
    closeSteps += 1
    let cur = morph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
    if cur.pillRect.width > prevW + 0.01 { monotonicShrink = false }
    prevW = cur.pillRect.width
    lastPreSettleFrame = cur
}
let closeSettleSeconds = Double(closeSteps + 1) / 120.0
let fClosed = morph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
check(morph.phase == .idleClosed && closeGen2 > reopenGen
      && monotonicShrink && closeSteps > 10 && closeSettleSeconds < GGSpotlightMetrics.morphCloseSettleDelay
      && (lastPreSettleFrame.pillRect.width - morphSensorFlipped.width) < 3.0
      && lastPreSettleFrame.chromeOpacity < 0.015
      && fClosed.pillRect == morphSensorFlipped
      && approx(Double(fClosed.backingOpacity), 1.0)
      && approx(Double(fClosed.chromeOpacity), 0.0)
      && approx(Double(fClosed.contentBlurRadius), 20.0),
      "critically damped close morph shrinks monotonically and settles below <3.0 pt & chromeOpacity<0.015 before 0.34 s cap",
      "steps=\(closeSteps) t=\(closeSettleSeconds) remW=\(lastPreSettleFrame.pillRect.width - morphSensorFlipped.width) chrome=\(lastPreSettleFrame.chromeOpacity)")

// Collision handoff close (returning to Music / active Live Activity): hands off ~200 ms at 27.3 collision threshold (~0.025),
// measurably earlier than a full idle settle from lp=1.0 (~258 ms).
morph.snapOpen()
_ = morph.beginClose(reduceMotion: false)
var fullIdleSteps = 0
while morph.step(dt: 1.0 / 120.0, handoffAtCollision: false) && fullIdleSteps < 120 { fullIdleSteps += 1 }
let fullIdleSec = Double(fullIdleSteps + 1) / 120.0
morph.snapOpen()
_ = morph.beginClose(reduceMotion: false)
var collisionSteps = 0
while morph.step(dt: 1.0 / 120.0, handoffAtCollision: true) && collisionSteps < 120 { collisionSteps += 1 }
let collisionSec = Double(collisionSteps + 1) / 120.0
check(morph.phase == .idleClosed && collisionSec < 0.22 && collisionSec < fullIdleSec,
      "close morph with handoffAtCollision hands off early (~200 ms) for seamless 27.3 throughInert return to Live Activity",
      "collisionSec=\(collisionSec) fullIdleSec=\(fullIdleSec)")

// 9c. Live NSView platter manager + child GGSpotlightShadowWindow + deferred docked dismiss regression tests
_ = NSApplication.shared
final class GGUnitFlippedHost: NSView { override var isFlipped: Bool { true } }
@objc(_TtC17SpotlightAppMacOS19SearchNavigationBar)
final class GGUnitNavBar: NSView {}
func findUnitView(_ root: NSView, id: String) -> NSView? {
    if root.identifier?.rawValue == id { return root }
    for s in root.subviews {
        if let f = findUnitView(s, id: id) { return f }
    }
    return nil
}

let pm = GGSpotlightPlatterManager()
let testPanel = NSPanel(contentRect: NSRect(x: 100, y: 200, width: 480, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
let testContent = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
testContent.wantsLayer = true
testPanel.contentView = testContent
let testHost = GGUnitFlippedHost(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
testHost.wantsLayer = true
testContent.addSubview(testHost)
let testNav = GGUnitNavBar(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
testNav.wantsLayer = true
testHost.addSubview(testNav)
let testRes = NSView(frame: NSRect(x: 0, y: 98, width: 480, height: 300))
testRes.wantsLayer = true
testRes.isHidden = true
testHost.addSubview(testRes)

// Simulate armed open (startTimer: false) -> frame 0 on screen must be exact 59x32 solid black at panel.alphaValue == 1.0
testPanel.alphaValue = 0.0
pm.beginDockedMorphOpen(panel: testPanel, sensorSize: CGSize(width: 59, height: 32), unpaddedSize: CGSize(width: 480, height: 90), startTimer: false)
let dockedCap = findUnitView(testContent, id: "GGSpotlightSensorCap")
let dockedBacking = findUnitView(testContent, id: "GGSpotlightMorphBacking")
let dockedRim = findUnitView(testContent, id: "GGSpotlightSpecularRim")
let dockedCapIdx = dockedCap.flatMap { testHost.subviews.firstIndex(of: $0) } ?? -1
let dockedRimIdx = dockedRim.flatMap { testHost.subviews.firstIndex(of: $0) } ?? -1
// Also verify privacy-widened inertSize (116x34) starts morphBacking at 116x34 while keeping camera sensorCap at 59x34.
pm.beginDockedMorphOpen(
    panel: testPanel,
    sensorSize: CGSize(width: 59, height: 34),
    inertSize: CGSize(width: 116, height: 34),
    unpaddedSize: CGSize(width: 480, height: 90),
    startTimer: false
)
check(approx(Double(dockedBacking?.frame.width ?? 0), 116.0)
      && approx(Double(dockedBacking?.frame.height ?? 0), 34.0)
      && approx(Double(dockedCap?.frame.width ?? 0), 59.0),
      "privacy-widened inertSize matches Island inert pill (116x34) while keeping camera sensorCap at 59 pt")
// Also verify throughInert Leg-1 delay hides panel & shadow while Island collapses Live Activity, then reveals after ~195 ms.
pm.beginDockedMorphOpen(
    panel: testPanel,
    sensorSize: CGSize(width: 59, height: 34),
    inertSize: CGSize(width: 59, height: 34),
    unpaddedSize: CGSize(width: 480, height: 90),
    startTimer: false,
    delayForLiveActivityCollapse: true
)
check(pm.isWaitingForTakeoverCollapse && approx(Double(testPanel.alphaValue), 0.0)
      && (pm.attachedShadowWindow as? GGSpotlightShadowWindow)?.topShadowView.isHidden == true,
      "delayForLiveActivityCollapse holds panel alpha=0 and hides topShadow during 27.3 throughInert Leg 1")
pm.startArmedMorphOpenIfNeeded(panel: testPanel)
check(pm.isWaitingForTakeoverCollapse && approx(Double(testPanel.alphaValue), 0.0),
      "startArmedMorphOpenIfNeeded preserves panel alpha=0 until Leg-1 collapse finishes")
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
check(!pm.isWaitingForTakeoverCollapse && approx(Double(testPanel.alphaValue), 1.0),
      "Leg-2 Spotlight open reveals panel alpha=1.0 automatically after ~195 ms throughInert Leg-1 collapse")
pm.cancelMorphToIdle(panel: testPanel)
pm.beginDockedMorphOpen(panel: testPanel, sensorSize: CGSize(width: 59, height: 34),
                        unpaddedSize: CGSize(width: 480, height: 90), startTimer: false,
                        delayForLiveActivityCollapse: true, usesTakeover: true)
pm.awaitHostCollapse(panel: testPanel, session: 97)
pm.startArmedMorphOpenIfNeeded(panel: testPanel)
notify_post(spotlightReadyNotification(pid: getpid(), session: 96))
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.23))
check(pm.isWaitingForTakeoverCollapse && testPanel.alphaValue == 0, "stale signal and legacy deadline cannot reveal takeover")
notify_post(spotlightReadyNotification(pid: getpid(), session: 97))
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
check(!pm.isWaitingForTakeoverCollapse && testPanel.alphaValue == 1, "current takeover signal starts expansion without watchdog")
// Reset back to closed before re-arming standard 59x32 for the remaining frame-0 checks below.
pm.cancelMorphToIdle(panel: testPanel)
pm.beginDockedMorphOpen(panel: testPanel, sensorSize: CGSize(width: 59, height: 32), unpaddedSize: CGSize(width: 480, height: 90), startTimer: false)
let shadowWin = testPanel.childWindows?.first(where: { $0.identifier == GGSpotlightShadowWindow.windowIdentifier }) as? GGSpotlightShadowWindow
let expectedShadowFrame = testPanel.frame.insetBy(dx: -64, dy: -64)
check(approx(Double(testPanel.alphaValue), 1.0), "docked morph open locks panel.alphaValue to 1.0")
check(shadowWin != nil
      && shadowWin!.ignoresMouseEvents
      && !shadowWin!.hasShadow
      && shadowWin!.frame == expectedShadowFrame
      && findUnitView(testContent, id: "GGSpotlightTopShadow") == nil,
      "GGSpotlightShadowWindow attaches as child window with +/-64 pt unclipped padding (ignoresMouseEvents, no panel shadow, zero clipping in 0-pad panel)")
check(dockedCap != nil && !dockedCap!.isHidden && dockedCapIdx >= 0 && dockedRimIdx > dockedCapIdx
      && approx(Double(dockedCap!.frame.width), 59.0) && approx(Double(dockedCap!.frame.height), 32.0),
      "docked Spotlight mounts 59x32 solid GGSpotlightSensorCap beneath GGSpotlightSpecularRim")
if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
    let topPlatterAt0 = findUnitView(testContent, id: "GGSpotlightTopPlatter")
    check(dockedBacking != nil && !dockedBacking!.isHidden
          && approx(Double(dockedBacking!.layer?.opacity ?? 0), 1.0, eps: 0.05)
          && approx(Double(topPlatterAt0?.frame.width ?? 0), 59.0, eps: 0.5)
          && approx(Double(topPlatterAt0?.frame.height ?? 0), 32.0, eps: 0.5),
          "armed docked morph open holds exact 59x32 solid black backing at opacity 1.0 on frame 0 with zero head-start")
    pm.startArmedMorphOpenIfNeeded(panel: testPanel)

    // Expand results, verify results shadow in child GGSpotlightShadowWindow, then test deferred close + mid-close re-invoke cancellation
    testPanel.setFrame(NSRect(x: 100, y: 200, width: 480, height: 398), display: false)
    testContent.frame = NSRect(x: 0, y: 0, width: 480, height: 398)
    testHost.frame = NSRect(x: 0, y: 0, width: 480, height: 398)
    testNav.frame = NSRect(x: 0, y: 0, width: 480, height: 90)
    testRes.frame = NSRect(x: 0, y: 98, width: 480, height: 300)
    testRes.isHidden = false
    pm.sync(panel: testPanel, docked: true, unpaddedSize: CGSize(width: 480, height: 398), sensorSize: CGSize(width: 59, height: 32))
    check(shadowWin != nil && !shadowWin!.resultsShadowView.isHidden && findUnitView(testContent, id: "GGSpotlightResultsShadow") == nil,
          "GGSpotlightResultsShadow renders inside child GGSpotlightShadowWindow (never clipped by panel bounds)")

    var closeSettledCount = 0
    _ = pm.beginDockedMorphClose(panel: testPanel, sensorSize: CGSize(width: 59, height: 32)) {
        closeSettledCount += 1
    }
    let closeResPlatter = findUnitView(testContent, id: "GGSpotlightResultsPlatter")
    let closeResShadow = shadowWin?.resultsShadowView
    check(pm.isMorphingClose && closeSettledCount == 0 && approx(Double(testPanel.alphaValue), 1.0),
          "docked morph close defers original dismiss at t=0 and keeps panel.alphaValue == 1.0")
    let hasNavCloseBlur = (testNav.layer?.filters ?? []).contains { item in
        (item as? NSObject)?.value(forKey: "name") as? String == "ggMorphContentBlur"
    }
    check(!hasNavCloseBlur
          && shadowWin?.topShadowView.layer?.animation(forKey: "ggTopShadowCloseFade") != nil
          && (NSScreen.main == nil || pm.isUsingDisplayLink),
          "docked morph close drives VSync CADisplayLink, fades top shadow on GPU without per-frame path rebuilds, and skips cold gaussianBlur on navBar")
    check(closeResPlatter != nil && !closeResPlatter!.isHidden
          && closeResPlatter!.layer?.animation(forKey: "ggAccessoryOpacity") != nil
          && closeResPlatter!.layer?.animation(forKey: "ggAccessoryTransform") != nil
          && closeResPlatter!.layer?.animation(forKey: "ggAccessoryBlur") != nil
          && closeResShadow != nil && !closeResShadow!.isHidden
          && closeResShadow!.layer?.animation(forKey: "ggAccessoryOpacity") != nil
          && closeResShadow!.layer?.animation(forKey: "ggAccessoryTransform") != nil
          && !testRes.isHidden
          && testRes.layer?.animation(forKey: "ggAccessoryOpacity") != nil
          && testRes.layer?.animation(forKey: "ggAccessoryTransform") != nil
          && testRes.layer?.animation(forKey: "ggAccessoryBlur") != nil,
          "docked morph close animates results platter, content, and child shadow out via 27.3 dismissSpring/dismissFade/36 pt blur instead of popping hidden at t=0")
    // Immediately re-invoke mid-close -> must cancel pending close settlement, clear dismiss animations, and restore results opacity!
    pm.beginDockedMorphOpen(panel: testPanel, sensorSize: CGSize(width: 59, height: 32), unpaddedSize: CGSize(width: 480, height: 90))
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.56))
    check(closeSettledCount == 0 && !pm.isMorphingClose && !testRes.isHidden
          && testRes.layer?.animation(forKey: "ggAccessoryOpacity") == nil
          && approx(Double(testRes.layer?.opacity ?? 0.0), 1.0, eps: 0.01),
          "re-invoking Spotlight mid-close cancels deferred dismiss callback, clears results dismiss animations, morphs back open, and restores results layer opacity=1.0")

    // Full uninterrupted close -> settles naturally before 0.50 s cap and invokes deferred dismiss callback once
    var fullCloseFired = 0
    _ = pm.beginDockedMorphClose(panel: testPanel, sensorSize: CGSize(width: 59, height: 32)) {
        fullCloseFired += 1
        pm.detachShadowWindow(from: testPanel)
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.56))
    let closeTraceJoined = pm.lastCloseTrace.joined(separator: "\n")
    check(fullCloseFired == 1 && !pm.isMorphingClose && (testPanel.childWindows?.isEmpty ?? true)
          && closeTraceJoined.contains("MORPH_CLOSE_START")
          && (closeTraceJoined.contains("MORPH_CLOSE_SETTLED") || closeTraceJoined.contains("MORPH_CLOSE_CAP")),
          "uninterrupted docked close settles smoothly before 0.50 s cap, records close trace, invokes deferred dismiss once, and detaches shadow window")

    // 9d. GGSpotlightController Round 11 regression tests:
    //     no resignKey at t=0, .dismissed precedes next-frame deferred.invoke(), and mid-handoff re-invoke cancels deferred.invoke().
    final class GGUnitKeyTrackingPanel: NSPanel {
        var fakeKeyWindow = true
        var fakeVisible = true
        var resignKeyCount = 0
        override var isKeyWindow: Bool { fakeKeyWindow }
        override var isVisible: Bool { fakeVisible }
        override func resignKey() {
            resignKeyCount += 1
            super.resignKey()
        }
    }

    let ctrl = GGSpotlightController()
    var timeline: [String] = []
    var onDismissedCallback: (() -> Void)?
    ctrl.islandClient.queryGeometryOverride = { displayID in
        let s = CGRect(x: 726.5, y: 941.0, width: 59.0, height: 32.0)
        return SpotlightGeometryReply(
            ok: true,
            displayID: displayID == 0 ? 1 : displayID,
            islandAvailable: true,
            sensorRect: SpotlightWireRect(s),
            dropRegion: SpotlightWireRect(GGSpotlightWire.dropRegion(sensorRect: s)),
            showWhenIdle: true
        )
    }
    var events: [SpotlightStateEvent] = []
    var rejectRedock = false
    ctrl.islandClient.sendStateOverride = { event in
        events.append(event)
        timeline.append("island:\(event.phase.rawValue)")
        if event.phase == .dismissed { onDismissedCallback?() }
        return SpotlightAckReply(ok: !(rejectRedock && event.phase == .redocked), inDropZone: false, dropRegion: nil)
    }

    let keyPanel = GGUnitKeyTrackingPanel(contentRect: NSRect(x: 516, y: 883, width: 480, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
    let keyContent = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    keyContent.wantsLayer = true
    keyPanel.contentView = keyContent
    let keyHost = GGUnitFlippedHost(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    keyHost.wantsLayer = true
    keyContent.addSubview(keyHost)
    let keyNav = GGUnitNavBar(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    keyNav.wantsLayer = true
    keyHost.addSubview(keyNav)
    let keyRes = NSView(frame: NSRect(x: 0, y: 98, width: 480, height: 300))
    keyRes.wantsLayer = true
    keyRes.isHidden = true
    keyHost.addSubview(keyRes)

    // Rapid invocations and a lazy Apps controller while a live activity is yielding.
    let standardGeometry = ctrl.islandClient.queryGeometryOverride
    ctrl.islandClient.queryGeometryOverride = { id in
        var reply = standardGeometry?(id)
        reply?.hasActiveLiveActivity = true
        reply?.supportsTakeoverSignal = true
        return reply
    }
    ctrl.willInvoke(panel: nil, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel, prepared: false)
    check(ctrl.ownsDockedPanel(keyPanel) && ctrl.platterManager.isWaitingForTakeoverCollapse,
          "lazy Apps panel joins the same takeover instead of opening floating")
    ctrl.handleDismiss(for: keyPanel)
    var hiddenCancels = 0
    for _ in 0..<6 {
        ctrl.willInvoke(panel: keyPanel, resetPosition: true)
        ctrl.didInvoke(panel: keyPanel)
        let intercepted = ctrl.interceptDismiss(panel: keyPanel, invoke: {}, cancel: {})
        if !intercepted && keyPanel.alphaValue == 0 && ctrl.islandClient.claim == nil { hiddenCancels += 1 }
        ctrl.handleOrderOut(for: keyPanel)
    }
    check(hiddenCancels == 6, "rapid cancel before readiness never reveals the search row", "hidden=\(hiddenCancels)")
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    keyHost.frame.size = CGSize(width: 844, height: 398)
    keyNav.frame.size.width = 844
    keyRes.frame.size.width = 844
    keyRes.isHidden = false
    keyPanel.alphaValue = 1
    ctrl.syncFrame(for: keyPanel)
    let waitingGrid = findUnitView(keyHost, id: "GGSpotlightResultsPlatter")
    let waitingShadow = ctrl.platterManager.attachedShadowWindow as? GGSpotlightShadowWindow
    check(keyPanel.alphaValue == 0 && waitingGrid?.isHidden == true && waitingShadow?.resultsShadowView.isHidden == true
          && keyRes.layer?.animation(forKey: "ggAccessoryOpacity") == nil,
          "Apps relayout cannot start results or child shadow before takeover")
    notify_post(spotlightReadyNotification(pid: getpid(), session: ctrl.islandClient.session))
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
    check(keyPanel.alphaValue == 1 && waitingGrid?.isHidden == false && waitingShadow?.resultsShadowView.isHidden == false
          && keyRes.layer?.animation(forKey: "ggAccessoryOpacity") != nil, "Apps results start with the released search row")
    ctrl.handleDismiss(for: keyPanel)
    for earlyCommit in [true, false] {
        ctrl.willInvoke(panel: keyPanel, resetPosition: false)
        ctrl.didInvoke(panel: keyPanel)
        ctrl.updateAppsGesture(panel: keyPanel, active: true)
        if earlyCommit { ctrl.updateAppsGesture(panel: keyPanel, active: false) }
        check(keyPanel.alphaValue == 0, "pinch waits for island even on quick release (early=\(earlyCommit))")
        notify_post(spotlightReadyNotification(pid: getpid(), session: ctrl.islandClient.session))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        ctrl.syncFrame(for: keyPanel)
        let shadow = ctrl.platterManager.attachedShadowWindow as? GGSpotlightShadowWindow
        check(!ctrl.platterManager.isMorphingOpen && keyPanel.alphaValue == 1
              && keyRes.layer?.animation(forKey: "ggAccessoryOpacity") == nil
              && shadow?.resultsShadowView.isHidden == !earlyCommit && shadow?.topShadowView.isHidden == !earlyCommit,
              "Dock drives the whole Apps grid at handoff (early=\(earlyCommit))")
        if !earlyCommit { ctrl.updateAppsGesture(panel: keyPanel, active: false) }
        check(shadow?.resultsShadowView.isHidden == false && shadow?.topShadowView.isHidden == false,
              "pinch commit restores both shadows (early=\(earlyCommit))")
        ctrl.handleDismiss(for: keyPanel)
    }
    keyRes.isHidden = true
    keyHost.frame.size = CGSize(width: 480, height: 90)
    keyNav.frame.size.width = 480
    ctrl.islandClient.queryGeometryOverride = standardGeometry
    events.removeAll()
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    // Trace: a wide Apps grid requests 844 pt, but the island tracks only the search capsule.
    keyPanel.setFrame(NSRect(x: 334, y: 575, width: 844, height: 398), display: false)
    keyHost.frame = keyPanel.contentView!.bounds
    keyNav.frame = NSRect(x: 0, y: 0, width: 844, height: 90)
    keyRes.frame = NSRect(x: 0, y: 98, width: 844, height: 300)
    keyRes.isHidden = false
    ctrl.syncFrame(for: keyPanel)
    let reported = events.last?.panelFrame.cgRect
    check(reported == CGRect(x: keyPanel.frame.midX - 240, y: keyPanel.frame.maxY - 90, width: 480, height: 90)
          && keyPanel.frame.width == 844, "wide Apps grid never widens the island attachment", "\(String(describing: reported))")
    // Expand with results visible
    keyPanel.setFrame(NSRect(x: 516, y: 575, width: 480, height: 398), display: false)
    keyContent.frame = NSRect(x: 0, y: 0, width: 480, height: 398)
    keyHost.frame = NSRect(x: 0, y: 0, width: 480, height: 398)
    keyNav.frame = NSRect(x: 0, y: 0, width: 480, height: 90)
    keyRes.frame = NSRect(x: 0, y: 98, width: 480, height: 300)
    keyRes.isHidden = false
    ctrl.syncFrame(for: keyPanel)

    timeline.removeAll()
    keyPanel.resignKeyCount = 0
    var deferredInvokeCount = 0
    var deferredCancelCount = 0
    let intercepted = ctrl.interceptDismiss(
        panel: keyPanel,
        invoke: {
            deferredInvokeCount += 1
            timeline.append("deferred:invoke")
        },
        cancel: {
            deferredCancelCount += 1
            timeline.append("deferred:cancel")
        }
    )
    check(intercepted && keyPanel.resignKeyCount == 0 && keyPanel.ignoresMouseEvents && deferredInvokeCount == 0,
          "docked interceptDismiss does NOT call panel.resignKey() at t=0 while keeping ignoresMouseEvents=true")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.60))
    let dismissedIdx = timeline.firstIndex(of: "island:dismissed")
    let invokeIdx = timeline.firstIndex(of: "deferred:invoke")
    check(deferredInvokeCount == 1 && deferredCancelCount == 0
          && dismissedIdx != nil && invokeIdx != nil && dismissedIdx! < invokeIdx!
          && keyPanel.resignKeyCount == 0
          && (keyPanel.childWindows?.isEmpty ?? true)
          && keyPanel.level == GGSpotlightMetrics.nativeSpotlightLevel
          && !keyPanel.ignoresMouseEvents,
          "docked close sends .dismissed to Island BEFORE next-frame deferred.invoke(), detaches shadow, and restores level 23",
          "timeline=\(timeline)")

    // Mid-handoff re-invoke: re-invoke right after .dismissed arrives (inside the 16 ms window before deferred.invoke())!
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    ctrl.syncFrame(for: keyPanel)
    var handoffInvokeCount = 0
    var handoffCancelCount = 0
    var triggeredReinvokeInHandoff = false
    onDismissedCallback = {
        guard !triggeredReinvokeInHandoff else { return }
        triggeredReinvokeInHandoff = true
        ctrl.willInvoke(panel: keyPanel, resetPosition: false)
    }
    _ = ctrl.interceptDismiss(
        panel: keyPanel,
        invoke: { handoffInvokeCount += 1 },
        cancel: { handoffCancelCount += 1 }
    )
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.60))
    onDismissedCallback = nil
    check(triggeredReinvokeInHandoff && handoffInvokeCount == 0 && handoffCancelCount == 1,
          "re-invoking during the 16 ms post-.dismissed handoff window cancels deferred.invoke() cleanly via generation token",
          "triggered=\(triggeredReinvokeInHandoff) invoke=\(handoffInvokeCount) cancel=\(handoffCancelCount)")
    ctrl.handleDismiss(for: keyPanel)

    // A synchronous native completion can invoke another session on the same panel.
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    var completionReopened = false
    _ = ctrl.interceptDismiss(panel: keyPanel, invoke: {
        ctrl.willInvoke(panel: keyPanel, resetPosition: true)
        ctrl.didInvoke(panel: keyPanel)
        completionReopened = true
    }, cancel: {})
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.60))
    check(completionReopened && ctrl.ownsDockedPanel(keyPanel), "native completion reopening survives previous teardown")
    let sibling = NSPanel(contentRect: keyPanel.frame, styleMask: .borderless, backing: .buffered, defer: false)
    ctrl.handleOrderOut(for: sibling)
    check(ctrl.ownsDockedPanel(keyPanel), "sibling close does not end active panel")
    let claimedDisplay = ctrl.islandClient.claim?.displayID ?? 1
    let activeSession = ctrl.islandClient.session
    let hide = SpotlightVisibilityRequest(displayID: claimedDisplay, hideSession: activeSession)!
    check(SpotlightVisibilityRequest(state: hide.state) == hide && ctrl.shouldToggle(for: hide), "hide targets the active display and session")
    check(!ctrl.shouldToggle(for: SpotlightVisibilityRequest(displayID: claimedDisplay, hideSession: activeSession - 1)!)
          && !ctrl.shouldToggle(for: SpotlightVisibilityRequest(displayID: claimedDisplay + 1, hideSession: activeSession)!),
          "hide ignores a previous session and another screen")
    check(SpotlightVisibilityRequest(state: 0) == nil && SpotlightVisibilityRequest(displayID: 1, hideSession: UInt64.max) == nil,
          "invalid visibility requests fail closed")
    let outgoing = GGUnitKeyTrackingPanel(contentRect: keyPanel.frame, styleMask: .borderless, backing: .buffered, defer: false)
    outgoing.fakeVisible = true
    ctrl.contentInvalidated(for: outgoing)
    check(ctrl.ownsDockedPanel(keyPanel) && !ctrl.ownsDockedPanel(outgoing),
          "late invalidation from a still-visible outgoing panel cannot take ownership")
    timeline.removeAll()
    ctrl.setDockEnabled(false)
    ctrl.handleDismiss(for: keyPanel)
    check(timeline.filter { $0 == "island:dismissed" }.count == 1, "disable then dismiss releases the island once")
    ctrl.setDockEnabled(true)

    // A synchronous geometry request can pump an invocation before the close is armed.
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    let geometry = ctrl.islandClient.queryGeometryOverride
    var nestedOpen = false
    ctrl.islandClient.queryGeometryOverride = { id in
        ctrl.islandClient.queryGeometryOverride = geometry
        ctrl.willInvoke(panel: keyPanel, resetPosition: true)
        ctrl.didInvoke(panel: keyPanel)
        nestedOpen = true
        return nil
    }
    var staleDismiss = false
    _ = ctrl.interceptDismiss(panel: keyPanel, invoke: { staleDismiss = true }, cancel: {})
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.60))
    check(nestedOpen && !staleDismiss && ctrl.ownsDockedPanel(keyPanel) && !keyPanel.ignoresMouseEvents,
          "reopening during close geometry lookup preserves the new session")
    ctrl.handleDismiss(for: keyPanel)

    events.removeAll()
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    let claimed = events.first { $0.phase == .willShow }
    ctrl.islandClient.queryGeometryOverride = { _ in nil }
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    check(!ctrl.shouldToggle(for: SpotlightVisibilityRequest(displayID: claimedDisplay)!) && !ctrl.shouldToggle(for: hide),
          "show never toggles an open floating panel off and stale hide is ignored")
    let releases = events.filter { $0.phase == .dismissed }
    check(!ctrl.isDocked && claimed != nil && releases.count == 1 && releases[0].session == claimed?.session
          && releases[0].displayID == claimed?.displayID, "floating reinvoke releases the original display and session")
    ctrl.handleDismiss(for: keyPanel)
    ctrl.islandClient.queryGeometryOverride = geometry

    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    rejectRedock = true
    ctrl.handleMouseDown(on: keyPanel)
    ctrl.handleMouseUp(on: keyPanel)
    check(events.contains { $0.phase == .redocked } && !ctrl.isDocked
          && keyPanel.level == GGSpotlightMetrics.nativeSpotlightLevel && keyPanel.frame.width == GGSpotlightMetrics.campoWidth,
          "refused redock restores the floating panel instead of covering the island")
    rejectRedock = false
    ctrl.handleDismiss(for: keyPanel)

    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    let accept = ctrl.islandClient.sendStateOverride
    ctrl.islandClient.sendStateOverride = { event in event.phase == .frameChanged ? nil : accept?(event) }
    ctrl.syncFrame(for: keyPanel)
    check(ctrl.ownsDockedPanel(keyPanel), "a single missing frame ACK does not force detachment")
    ctrl.islandClient.sendStateOverride = accept
    ctrl.islandClient.queryGeometryOverride = { id in
        ctrl.islandClient.queryGeometryOverride = geometry
        ctrl.handleDismiss(for: keyPanel)
        ctrl.willInvoke(panel: keyPanel, resetPosition: true)
        ctrl.didInvoke(panel: keyPanel)
        return geometry?(id)
    }
    ctrl.handleMouseDown(on: keyPanel)
    events.removeAll()
    ctrl.handleMouseUp(on: keyPanel)
    check(events.isEmpty && ctrl.ownsDockedPanel(keyPanel), "reopen during mouseDown geometry does not start a stale drag")
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    ctrl.islandClient.sendStateOverride = { event in
        if event.phase == .frameChanged { return SpotlightAckReply(ok: false, inDropZone: false, dropRegion: nil) }
        return accept?(event)
    }
    ctrl.syncFrame(for: keyPanel)
    check(!ctrl.isDocked && keyPanel.level == GGSpotlightMetrics.nativeSpotlightLevel,
          "a restarted host rejecting the next frame returns Spotlight to floating")
    ctrl.islandClient.sendStateOverride = accept
    ctrl.handleDismiss(for: keyPanel)

    // Detach -> Drag-in -> Redock -> Dismiss regression:
    // .redocked MUST re-arm islandNotifiedActive=true so closing Spotlight sends .dismissed to GGIsland
    // (otherwise GGIsland stays stuck in campoState=.active forever, hiding Music and breaking privacy-dot spring).
    var fakeMouse = CGPoint(x: 756, y: 920)
    ctrl.mouseLocationProvider = { fakeMouse }
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    timeline.removeAll()
    // 1. Drag downward past 48 pt detach threshold -> sends .detached
    ctrl.handleMouseDown(on: keyPanel)
    fakeMouse = CGPoint(x: 756, y: 840)
    _ = ctrl.handleMouseDragged(on: keyPanel)
    keyPanel.setFrame(NSRect(x: 496, y: 720, width: 520, height: 86), display: false)
    ctrl.handleMouseUp(on: keyPanel)
    // 2. Drag back into 27.3 dropRegion and release -> sends .redocked
    fakeMouse = CGPoint(x: 756, y: 760)
    ctrl.handleMouseDown(on: keyPanel)
    fakeMouse = CGPoint(x: 756, y: 930)
    keyPanel.setFrame(NSRect(x: 496, y: 880, width: 520, height: 86), display: false)
    _ = ctrl.handleMouseDragged(on: keyPanel)
    ctrl.handleMouseUp(on: keyPanel)
    // 3. Dismiss Spotlight after redock -> MUST send .dismissed to GGIsland!
    var redockDismissInvoke = 0
    _ = ctrl.interceptDismiss(
        panel: keyPanel,
        invoke: { redockDismissInvoke += 1; timeline.append("deferred:invoke") },
        cancel: {}
    )
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.60))
    let detachIdx = timeline.firstIndex(of: "island:detached")
    let redockIdx = timeline.firstIndex(of: "island:redocked")
    let redockDismissedIdx = timeline.lastIndex(of: "island:dismissed")
    check(detachIdx != nil && redockIdx != nil && redockDismissedIdx != nil
          && detachIdx! < redockIdx! && redockIdx! < redockDismissedIdx!
          && redockDismissInvoke == 1,
          "detach -> redock -> close ALWAYS sends .dismissed to GGIsland (never leaves Island stuck in .active)",
          "timeline=\(timeline) invoke=\(redockDismissInvoke)")
    ctrl.mouseLocationProvider = { NSEvent.mouseLocation }

    // Clear-all-text collapse regression (expanded 520x430 -> collapsed 520x86 while Spotlight stays visible):
    // resultsPlatter and child resultsShadow MUST hide immediately so resultsShadow never shifts upward above the collapsed bar.
    keyPanel.setFrame(NSRect(x: 496, y: 500, width: 520, height: 430), display: false)
    keyContent.frame = NSRect(x: 0, y: 0, width: 520, height: 430)
    keyHost.frame = NSRect(x: 0, y: 0, width: 520, height: 430)
    keyNav.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
    keyRes.frame = NSRect(x: 0, y: 94, width: 520, height: 336)
    keyRes.isHidden = false
    let clearPm = GGSpotlightPlatterManager()
    clearPm.sync(panel: keyPanel, docked: false, unpaddedSize: CGSize(width: 520, height: 430))
    let clearShadowWin = clearPm.attachedShadowWindow as? GGSpotlightShadowWindow
    let hadResultsShadow = (clearShadowWin?.resultsShadowView.isHidden == false)
    // Now shrink panel atomically to 520x86 (clearing all search text) while keyPanel.isVisible == true.
    keyPanel.setFrame(NSRect(x: 496, y: 844, width: 520, height: 86), display: false)
    keyContent.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
    keyHost.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
    keyNav.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
    keyRes.isHidden = true
    clearPm.sync(panel: keyPanel, docked: false, unpaddedSize: CGSize(width: 520, height: 86))
    let clearResPlatter = findUnitView(keyContent, id: "GGSpotlightResultsPlatter")
    check(hadResultsShadow
          && clearResPlatter?.isHidden == true
          && clearShadowWin?.resultsShadowView.isHidden == true
          && clearShadowWin?.resultsShadowView.layer?.animation(forKey: "ggAccessoryOpacity") == nil,
          "clearing all search text hides resultsPlatter and child resultsShadow immediately (no shifted gray box above bar)")
    clearPm.detachShadowWindow(from: keyPanel)

    // Dynamic Island off / dock off regression: Spotlight keeps the new floating Campo UI (520x86, Dark Aqua)
    // and resets from a previous top-of-screen docked frame back to macOS's default position (never stuck under menu bar).
    keyPanel.setFrame(NSRect(x: 516, y: 900, width: 480, height: 90), display: false)
    ctrl.setDockEnabled(false)
    ctrl.willInvoke(panel: keyPanel, resetPosition: false)
    ctrl.didInvoke(panel: keyPanel)
    let floatingVF = (keyPanel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
    check(!ctrl.isDocked
          && keyPanel.level == GGSpotlightMetrics.nativeSpotlightLevel
          && approx(Double(keyPanel.frame.width), Double(GGSpotlightMetrics.campoWidth), eps: 1.0)
          && approx(Double(keyPanel.frame.height), Double(GGSpotlightMetrics.campoCollapsedHeight), eps: 1.0)
          && keyPanel.frame.maxY < floatingVF.maxY - 20.0
          && keyPanel.appearance?.name == .darkAqua,
          "when Dynamic Island / docking is off, Spotlight keeps new 520x86 Campo UI at default floating position (not stuck at top)",
          "frame=\(keyPanel.frame) vf=\(floatingVF)")
    ctrl.handleDismiss(for: keyPanel)
    ctrl.setDockEnabled(true)
}

// Browse shortcuts are handled by Spotlight. Replay the resulting layout changes, not synthetic key events.
for docked in [true, false] {
    let width: CGFloat = docked ? 480 : 520, height: CGFloat = docked ? 90 : 86
    for (index, resultWidth) in [CGFloat(844), width, 844, width].enumerated() {
        let size = CGSize(width: resultWidth, height: 430)
        let expected = CGRect(x: (resultWidth - width) / 2, y: 0, width: width, height: height)
        testPanel.setFrame(CGRect(origin: .zero, size: size), display: false)
        testContent.frame = CGRect(origin: .zero, size: size)
        testHost.frame = testContent.bounds
        testNav.frame = CGRect(x: 0, y: 0, width: resultWidth, height: height)
        testRes.frame = CGRect(x: 0, y: height + 8, width: resultWidth, height: 422 - height)
        testRes.isHidden = false
        pm.sync(panel: testPanel, docked: docked, unpaddedSize: size)
        let top = findUnitView(testHost, id: "GGSpotlightTopPlatter")
        let bottom = findUnitView(testHost, id: "GGSpotlightResultsPlatter")
        check(top?.frame == expected && testNav.frame == expected && bottom?.frame == testRes.frame,
              "browse layout step \(index) keeps search centered (docked: \(docked))", "nav=\(testNav.frame) top=\(String(describing: top?.frame)) bottom=\(String(describing: bottom?.frame))")
        let normal = GGSpotlightMetrics.platterLayout(unpaddedSize: size, docked: docked)
        check(normal.topPill == CGRect(x: expected.minX, y: 430 - height, width: width, height: height)
              && normal.resultsCard?.width == resultWidth, "unflipped browse layout step \(index) (docked: \(docked))")
    }
}

// Defense-in-depth: transiently stretched navBar (~400 pt) must NEVER collapse 2-platter split into a single giant slab
pm.cancelMorphToIdle(panel: testPanel)
testPanel.setFrame(NSRect(x: 100, y: 200, width: 520, height: 430), display: false)
testContent.frame = NSRect(x: 0, y: 0, width: 520, height: 430)
testHost.frame = NSRect(x: 0, y: 0, width: 520, height: 430)
testNav.frame = NSRect(x: 0, y: 0, width: 520, height: 400)
testRes.frame = NSRect(x: 0, y: 94, width: 520, height: 336)
testRes.isHidden = false
pm.sync(panel: testPanel, docked: false, unpaddedSize: CGSize(width: 520, height: 430))
let stretchedTop = findUnitView(testContent, id: "GGSpotlightTopPlatter")
let stretchedRes = findUnitView(testContent, id: "GGSpotlightResultsPlatter")
check(stretchedTop != nil && approx(Double(stretchedTop!.frame.height), 86.0, eps: 0.5)
      && stretchedRes != nil && !stretchedRes!.isHidden && approx(Double(stretchedRes!.frame.height), 336.0, eps: 0.5),
      "stretched 400 pt navBar is capped so 2-platter split stays intact (top=86 pt, results=336 pt)")

testPanel.setFrame(NSRect(x: 100, y: 200, width: 520, height: 86), display: false)
testContent.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
testHost.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
testNav.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
testRes.isHidden = true
pm.sync(panel: testPanel, docked: false, unpaddedSize: CGSize(width: 520, height: 86))
let floatingCap = findUnitView(testContent, id: "GGSpotlightSensorCap")
let floatingGrad = findUnitView(testContent, id: "GGSpotlightTopGlassGradient")
let floatingGradSub = floatingGrad?.layer?.sublayers?.first
check(floatingCap == nil || floatingCap!.isHidden, "floating Spotlight hides solid GGSpotlightSensorCap")
check(floatingGradSub != nil
      && approx(Double(floatingGradSub!.opacity), 0.90, eps: 0.01)
      && approx(Double(floatingGradSub!.frame.height), (86.0 * 1.05).rounded(), eps: 0.5),
      "floating glassGradient uses 0.90 opacity and 1.05x pill height")
pm.detachShadowWindow(from: testPanel)
check(testPanel.childWindows?.isEmpty ?? true, "detaching shadow window removes child window cleanly")

let wireEv = SpotlightStateEvent(pid: 42, displayID: 1, phase: .draggingOut, panelFrame: SpotlightWireRect(CGRect(x: 516, y: 885, width: 480, height: 90)), cornerRadius: 45, dragDeltaX: 5, dragDeltaY: -18)
check(decodeSpotlightWire(SpotlightStateEvent.self, from: encodeSpotlightWire(wireEv)) == wireEv,
      "SpotlightWire binary plist round-trips cleanly")

do {
    let name = "test.gg.campo.\(UUID().uuidString)"
    let sensor = CGRect(x: 490, y: 768, width: 60, height: 32)
    var changes: [SpotlightCampoHostState] = []
    let visibility = name + ".visibility"
    let receiver = GGSpotlightController()
    var screens: [NSScreen] = []
    receiver.observeVisibility(name: visibility) { screens.append($0) }
    let host = SpotlightCampoHost(portName: name, visibilityName: visibility, geometryProvider: { id in
        SpotlightCampoHostGeometry(displayID: id, sensorRect: sensor, displayFrame: CGRect(x: 0, y: 0, width: 1040, height: 800), showWhenIdle: true)
    }, onStateChange: { _, state in changes.append(state) })
    defer { host?.stop() }
    let screen = NSScreen.screens.last!
    let screenID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
    host?.requestVisibility(SpotlightVisibilityRequest(displayID: screenID)!, pullSpeed: 320)
    func speed(_ id: UInt32, fromPull: Bool) -> Double? {
        let req = SpotlightQueryRequest(displayID: id, fromPull: fromPull)
        guard let raw = host?.router.handle(SpotlightCampoMessage.queryGeometry.rawValue, encodeSpotlightWire(req)) else { return nil }
        return decodeSpotlightWire(SpotlightGeometryReply.self, from: raw)?.pullSpeed
    }
    check(speed(screenID, fromPull: false) == nil && speed(screenID &+ 1, fromPull: true) == nil
          && speed(screenID, fromPull: true) == 320 && speed(screenID, fromPull: true) == nil,
          "only one matching pull invocation consumes velocity; keyboard and other displays do not")
    let receivedBy = Date().addingTimeInterval(1)
    while screens.isEmpty && Date() < receivedBy { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
    check(screens == [screen], "pull notification resolves the requested screen without a global toggle")
    withExtendedLifetime(receiver) {}
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--campo-test-client", name]
    try child.run()
    let deadline = Date().addingTimeInterval(5)
    while (child.isRunning || changes.count < 4) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    let active = SpotlightCampoHostState.active(frame: sensor, cornerRadius: 16)
    check(!child.isRunning && child.terminationStatus == 0 && changes == [active, .idle, active, .idle],
          "two-process Campo releases on dismissal and on client exit", "states=\(changes)")
} catch {
    check(false, "launch isolated Campo client", error.localizedDescription)
}

// Drop the first terminal request before delivery, or just its reply after the router applied it.
for delivered in [false, true] {
    let client = GGSpotlightIslandClient(portName: "test.gg.campo.\(UUID().uuidString)")
    let sensor = CGRect(x: 490, y: 768, width: 60, height: 32)
    var releases = 0
    let router = SpotlightCampoRouter(geometryProvider: { id in
        SpotlightCampoHostGeometry(displayID: id, sensorRect: sensor, displayFrame: CGRect(x: 0, y: 0, width: 1040, height: 800), showWhenIdle: true)
    }, onStateChange: { _, state in if state == .idle { releases += 1 } })
    var terminal: [SpotlightStateEvent] = []
    client.sendStateOverride = { event in
        if event.phase == .dismissed { terminal.append(event) }
        let drop = event.phase == .dismissed && terminal.count == 1
        if drop && !delivered { return nil }
        let ack = router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(event))
        return drop ? nil : ack.flatMap { decodeSpotlightWire(SpotlightAckReply.self, from: $0) }
    }
    client.beginSession()
    client.sendState(displayID: 1, phase: .willShow, panelFrame: sensor, cornerRadius: 16)
    client.sendState(displayID: 1, phase: .dismissed, panelFrame: sensor, cornerRadius: 16)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    check(terminal.count == 2 && terminal.first == terminal.last && router.state(for: 1) == .idle && releases == 1,
          "terminal replay releases once (initial delivery: \(delivered))")
    terminal.removeAll()
    client.beginSession()
    client.sendState(displayID: 1, phase: .willShow, panelFrame: sensor, cornerRadius: 16)
    client.sendState(displayID: 1, phase: .dismissed, panelFrame: sensor, cornerRadius: 16)
    client.beginSession()
    client.sendState(displayID: 1, phase: .willShow, panelFrame: sensor, cornerRadius: 16)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    check(terminal.count == 1 && router.state(for: 1) != .idle, "reopen cancels pending replay (initial delivery: \(delivered))")
}

// Both terminal attempts can fail while Spotlight stays alive. A replacement must survive a late release.
for replace in [false, true] {
    let client = GGSpotlightIslandClient(portName: "test.gg.campo.\(UUID().uuidString)")
    var failed = 0
    let router = SpotlightCampoRouter(geometryProvider: { id in
        SpotlightCampoHostGeometry(displayID: id, sensorRect: .zero, displayFrame: .zero, showWhenIdle: true)
    }, onStateChange: { _, _ in })
    client.sendStateOverride = { event in
        if event.phase == .detached { failed += 1; return nil }
        return router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(event))
            .flatMap { decodeSpotlightWire(SpotlightAckReply.self, from: $0) }
    }
    client.beginSession()
    client.sendState(displayID: 1, phase: .willShow, panelFrame: .zero, cornerRadius: 16)
    client.sendState(displayID: 1, phase: .detached, panelFrame: .zero, cornerRadius: 16)
    if replace {
        DispatchQueue.main.async {
            client.sendState(displayID: 1, phase: .redocked, panelFrame: .zero, cornerRadius: 16)
        }
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    check(failed == 2 && (router.state(for: 1) != .idle) == replace,
          "lost terminal and retry reconcile without touching a new claim (redocked: \(replace))")
}

// An absent synthetic Island must remain synthetic, never fall back to the user's live IPC port.
let previousTestHost = ProcessInfo.processInfo.environment["GG_SPOTLIGHT_TEST_HOST"]
setenv("GG_SPOTLIGHT_TEST_HOST", "1", 1)
gg_spotlight_set_test_island(0, 0, 0, 0, 0, nil)
let isolatedClient = GGSpotlightController.shared.islandClient
check(isolatedClient.queryGeometryOverride != nil
      && isolatedClient.queryGeometry(displayID: 1) == nil
      && isolatedClient.sendState(displayID: 1, phase: .dismissed, panelFrame: .zero, cornerRadius: 0)?.ok == true,
      "disabled synthetic Island keeps geometry and state IPC isolated from the live user session")
if let previousTestHost { setenv("GG_SPOTLIGHT_TEST_HOST", previousTestHost, 1) }
else { unsetenv("GG_SPOTLIGHT_TEST_HOST") }

if failures == 0 {
    print("TOTAL: all passed")
    exit(0)
} else {
    print("TOTAL: \(failures) failed")
    exit(1)
}
