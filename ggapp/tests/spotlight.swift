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
      "27.3 CampoGlass.shadow constants match 0.25 opacity, 8 pt offset, 18 pt radius, and 64 pt in-window padding")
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

// 9c. Live NSView platter manager + in-window GGSpotlightShadowView + deferred docked dismiss regression tests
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

// 9b2. Verified 27.3 0.7/0.4 open morph spring overshoot when 64 pt in-window padding is available
do {
    var overshootMorph = GGSpotlightMorphState()
    overshootMorph.allowsOvershoot = true
    _ = overshootMorph.beginOpen(reduceMotion: false)
    var maxW: CGFloat = 0
    var minY: CGFloat = 999
    var maxH: CGFloat = 0
    var steps = 0
    while overshootMorph.step(dt: 1.0 / 120.0) && steps < 300 {
        steps += 1
        let f = overshootMorph.frame(sensorRect: morphSensorFlipped, fullRect: morphFullRect, fullRadius: 45.0, isFlipped: true)
        maxW = max(maxW, f.pillRect.width)
        maxH = max(maxH, f.pillRect.height)
        minY = min(minY, f.pillRect.minY)
    }
    let horizOvershootEachSide = (maxW - morphFullRect.width) * 0.5
    let vertOvershootDown = maxH - morphFullRect.height
    check(overshootMorph.phase == .open
          && maxW > morphFullRect.width + 10.0
          && horizOvershootEachSide < GGSpotlightMetrics.glassShadowPadding
          && vertOvershootDown > 0.5 && vertOvershootDown < GGSpotlightMetrics.glassShadowPadding
          && approx(Double(minY), 0.0),
          "27.3 0.7/0.4 open morph with 64 pt in-window padding overshoots ~+4.6% smoothly without horizontal clipping or upward top-edge overflow",
          "maxW=\(maxW) eachSide=\(horizOvershootEachSide) down=\(vertOvershootDown) minY=\(minY)")
}

let pm = GGSpotlightPlatterManager()
pm.hasInWindowShadowPadding = true
let testPanel = NSPanel(contentRect: NSRect(x: 100, y: 200, width: 608, height: 154), styleMask: .borderless, backing: .buffered, defer: false)
let testContent = NSView(frame: NSRect(x: 0, y: 0, width: 608, height: 154))
testContent.wantsLayer = true
testPanel.contentView = testContent
let testHost = GGUnitFlippedHost(frame: NSRect(x: 64, y: 64, width: 480, height: 90))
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
      && pm.topShadowView?.isHidden == true,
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
let inWindowTopShadow = findUnitView(testContent, id: "GGSpotlightTopShadow")
let topShadowIdx = inWindowTopShadow.flatMap { testContent.subviews.firstIndex(of: $0) } ?? -1
let testHostIdx = testContent.subviews.firstIndex(of: testHost) ?? -1
check(approx(Double(testPanel.alphaValue), 1.0), "docked morph open locks panel.alphaValue to 1.0")
check((testPanel.childWindows?.isEmpty ?? true)
      && !testPanel.hasShadow
      && inWindowTopShadow != nil
      && topShadowIdx >= 0 && testHostIdx > topShadowIdx,
      "Option A1 mounts GGSpotlightTopShadow directly inside panel.contentView below host with ZERO child windows")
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

    // Expand results, verify in-window results shadow inside panel.contentView below host, then test deferred close + mid-close re-invoke
    testPanel.setFrame(NSRect(x: 100, y: 200, width: 608, height: 462), display: false)
    testContent.frame = NSRect(x: 0, y: 0, width: 608, height: 462)
    testHost.frame = NSRect(x: 64, y: 64, width: 480, height: 398)
    testNav.frame = NSRect(x: 0, y: 0, width: 480, height: 90)
    testRes.frame = NSRect(x: 0, y: 98, width: 480, height: 300)
    testRes.isHidden = false
    pm.sync(panel: testPanel, docked: true, unpaddedSize: CGSize(width: 480, height: 398), sensorSize: CGSize(width: 59, height: 32))
    let inWindowResShadow = findUnitView(testContent, id: "GGSpotlightResultsShadow")
    let resShadowIdx = inWindowResShadow.flatMap { testContent.subviews.firstIndex(of: $0) } ?? -1
    let hostIdxNow = testContent.subviews.firstIndex(of: testHost) ?? -1
    check((testPanel.childWindows?.isEmpty ?? true)
          && inWindowResShadow != nil && !inWindowResShadow!.isHidden
          && resShadowIdx >= 0 && hostIdxNow > resShadowIdx,
          "GGSpotlightResultsShadow renders directly inside panel.contentView below host with ZERO child windows")

    var closeSettledCount = 0
    _ = pm.beginDockedMorphClose(panel: testPanel, sensorSize: CGSize(width: 59, height: 32)) {
        closeSettledCount += 1
    }
    let closeResPlatter = findUnitView(testContent, id: "GGSpotlightResultsPlatter")
    let closeResShadow = pm.resultsShadowView
    check(pm.isMorphingClose && closeSettledCount == 0 && approx(Double(testPanel.alphaValue), 1.0),
          "docked morph close defers original dismiss at t=0 and keeps panel.alphaValue == 1.0")
    let hasNavCloseBlur = (testNav.layer?.filters ?? []).contains { item in
        (item as? NSObject)?.value(forKey: "name") as? String == "ggMorphContentBlur"
    }
    check(!hasNavCloseBlur
          && pm.topShadowView?.layer?.animation(forKey: "ggTopShadowCloseFade") == nil
          && approx(Double(pm.topShadowView?.layer?.opacity ?? -1), 1.0, eps: 0.05)
          && (NSScreen.main == nil || pm.isUsingDisplayLink),
          "docked morph close drives VSync CADisplayLink, ties top shadow opacity to opacitySpring without per-frame path rebuilds, and skips cold gaussianBlur on navBar")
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
          "docked morph close animates results platter, content, and in-window shadow out via 27.3 dismissSpring/dismissFade/36 pt blur instead of popping hidden at t=0")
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
        pm.hideShadowsAndResetEventShape(for: testPanel)
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.56))
    let closeTraceJoined = pm.lastCloseTrace.joined(separator: "\n")
    check(fullCloseFired == 1 && !pm.isMorphingClose && (testPanel.childWindows?.isEmpty ?? true)
          && pm.topShadowView?.isHidden == true
          && closeTraceJoined.contains("MORPH_CLOSE_START")
          && (closeTraceJoined.contains("MORPH_CLOSE_SETTLED") || closeTraceJoined.contains("MORPH_CLOSE_CAP")),
          "uninterrupted docked close settles smoothly before 0.50 s cap, records close trace, invokes deferred dismiss once, and hides in-window shadows")

    // 9d. GGSpotlightController Round 11 + Option A1 regression tests:
    //     no resignKey at t=0, .dismissed precedes next-frame deferred.invoke(), mid-handoff re-invoke, and asymmetric padding.
    final class GGUnitKeyTrackingPanel: NSPanel {
        var fakeKeyWindow = true
        var fakeVisible = true
        var resignKeyCount = 0
        private var _windowPadding = NSDirectionalEdgeInsets()
        @objc var windowPadding: NSDirectionalEdgeInsets {
            get { _windowPadding }
            set {
                let unpadded = unpaddedFrameWithFrame(frame)
                _windowPadding = newValue
                setFrame(paddedFrameWithFrame(unpadded), display: false)
            }
        }
        override var isKeyWindow: Bool { fakeKeyWindow }
        override var isVisible: Bool { fakeVisible }
        override func resignKey() {
            resignKeyCount += 1
            super.resignKey()
        }
        @objc func allowedPaddingForProposedPadding(_ proposed: NSDirectionalEdgeInsets) -> NSDirectionalEdgeInsets {
            var out = proposed
            let unpadded = unpaddedFrameWithFrame(frame)
            let padded = CGRect(
                x: unpadded.minX - proposed.leading,
                y: unpadded.minY - proposed.bottom,
                width: unpadded.width + proposed.leading + proposed.trailing,
                height: unpadded.height + proposed.top + proposed.bottom
            )
            let vf = (screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1512, height: 957)
            let inter = padded.intersection(vf)
            let topOverflow = max(0.0, padded.maxY - (inter.isNull ? vf.maxY : inter.maxY))
            out.top = max(0.0, proposed.top - topOverflow)
            return out
        }
        @objc func unpaddedFrameWithFrame(_ frame: NSRect) -> NSRect {
            NSRect(
                x: frame.minX + windowPadding.leading,
                y: frame.minY + windowPadding.bottom,
                width: max(0, frame.width - windowPadding.leading - windowPadding.trailing),
                height: max(0, frame.height - windowPadding.top - windowPadding.bottom)
            )
        }
        @objc func paddedFrameWithFrame(_ frame: NSRect) -> NSRect {
            NSRect(
                x: frame.minX - windowPadding.leading,
                y: frame.minY - windowPadding.bottom,
                width: frame.width + windowPadding.leading + windowPadding.trailing,
                height: frame.height + windowPadding.top + windowPadding.bottom
            )
        }
    }

    let ctrl = GGSpotlightController()
    ctrl.inWindowShadowPaddingOverride = true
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
    keyHost.frame = NSRect(x: 64, y: 64, width: 844, height: 398)
    keyNav.frame.size.width = 844
    keyRes.frame.size.width = 844
    keyRes.isHidden = false
    keyPanel.alphaValue = 1
    ctrl.syncFrame(for: keyPanel)
    let waitingGrid = findUnitView(keyHost, id: "GGSpotlightResultsPlatter")
    check(keyPanel.alphaValue == 0 && waitingGrid?.isHidden == true && (ctrl.platterManager.resultsShadowView?.isHidden ?? true)
          && keyRes.layer?.animation(forKey: "ggAccessoryOpacity") == nil,
          "Apps relayout cannot start results or in-window shadow before takeover")
    notify_post(spotlightReadyNotification(pid: getpid(), session: ctrl.islandClient.session))
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
    check(keyPanel.alphaValue == 1 && waitingGrid?.isHidden == false && ctrl.platterManager.resultsShadowView?.isHidden == false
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
        check(!ctrl.platterManager.isMorphingOpen && keyPanel.alphaValue == 1
              && (keyPanel.childWindows?.isEmpty ?? true)
              && keyRes.layer?.animation(forKey: "ggAccessoryOpacity") == nil
              && ctrl.platterManager.resultsShadowView?.isHidden == false
              && ctrl.platterManager.topShadowView?.isHidden == false,
              "Dock drives the whole Apps grid at handoff with in-window shadows VISIBLE (early=\(earlyCommit))")
        if !earlyCommit { ctrl.updateAppsGesture(panel: keyPanel, active: false) }
        check(ctrl.platterManager.resultsShadowView?.isHidden == false && ctrl.platterManager.topShadowView?.isHidden == false,
              "pinch commit keeps both in-window shadows visible (early=\(earlyCommit))")
        ctrl.handleDismiss(for: keyPanel)
    }
    keyRes.isHidden = true
    keyHost.frame = NSRect(x: 64, y: 64, width: 480, height: 90)
    keyNav.frame.size.width = 480
    ctrl.islandClient.queryGeometryOverride = standardGeometry
    events.removeAll()
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    // Trace: a wide Apps grid requests 844 pt, but the island tracks only the search capsule.
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 334, y: 575, width: 844, height: 398)), display: false)
    let wideUnpadded = ctrl.unpaddedFrame(of: keyPanel)
    keyHost.frame = NSRect(x: 64, y: 64, width: wideUnpadded.width, height: wideUnpadded.height)
    keyNav.frame = NSRect(x: 0, y: 0, width: 844, height: 90)
    keyRes.frame = NSRect(x: 0, y: 98, width: 844, height: 300)
    keyRes.isHidden = false
    ctrl.syncFrame(for: keyPanel)
    let reported = events.last?.panelFrame.cgRect
    let wideAfterSync = ctrl.unpaddedFrame(of: keyPanel)
    check(reported == CGRect(x: wideAfterSync.midX - 240, y: wideAfterSync.maxY - 90, width: 480, height: 90)
          && approx(Double(wideAfterSync.width), 844.0),
          "wide Apps grid never widens the island attachment", "\(String(describing: reported)) unpadded=\(wideAfterSync)")
    // Expand with results visible
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 516, y: 575, width: 480, height: 398)), display: false)
    keyHost.frame = NSRect(x: 64, y: 64, width: 480, height: 398)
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
          && keyPanel.level == GGSpotlightMetrics.nativeSpotlightLevel
          && approx(Double(ctrl.unpaddedFrame(of: keyPanel).width), Double(GGSpotlightMetrics.campoWidth)),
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
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 496, y: 720, width: 520, height: 86)), display: false)
    ctrl.handleMouseUp(on: keyPanel)
    // 2. Drag back into 27.3 dropRegion and release -> sends .redocked
    fakeMouse = CGPoint(x: 756, y: 760)
    ctrl.handleMouseDown(on: keyPanel)
    fakeMouse = CGPoint(x: 756, y: 930)
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 496, y: 880, width: 520, height: 86)), display: false)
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
    // resultsPlatter and in-window resultsShadow MUST hide immediately so resultsShadow never shifts upward above the collapsed bar.
    keyPanel.windowPadding = GGSpotlightMetrics.windowPadding(docked: false)
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 496, y: 500, width: 520, height: 430)), display: false)
    keyHost.frame = NSRect(x: 64, y: 64, width: 520, height: 430)
    keyNav.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
    keyRes.frame = NSRect(x: 0, y: 94, width: 520, height: 336)
    keyRes.isHidden = false
    let clearPm = GGSpotlightPlatterManager()
    clearPm.hasInWindowShadowPadding = true
    clearPm.sync(panel: keyPanel, docked: false, unpaddedSize: CGSize(width: 520, height: 430))
    let hadResultsShadow = (clearPm.resultsShadowView?.isHidden == false)
    // Now shrink panel atomically to 520x86 (clearing all search text) while keyPanel.isVisible == true.
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 496, y: 844, width: 520, height: 86)), display: false)
    keyHost.frame = NSRect(x: 64, y: 64, width: 520, height: 86)
    keyNav.frame = NSRect(x: 0, y: 0, width: 520, height: 86)
    keyRes.isHidden = true
    clearPm.sync(panel: keyPanel, docked: false, unpaddedSize: CGSize(width: 520, height: 86))
    let clearResPlatter = findUnitView(keyContent, id: "GGSpotlightResultsPlatter")
    check(hadResultsShadow
          && clearResPlatter?.isHidden == true
          && clearPm.resultsShadowView?.isHidden == true
          && clearPm.resultsShadowView?.layer?.animation(forKey: "ggAccessoryOpacity") == nil,
          "clearing all search text hides resultsPlatter and in-window resultsShadow immediately (no shifted gray box above bar)")
    clearPm.hideShadowsAndResetEventShape(for: keyPanel)

    // Dynamic Island off / dock off regression: Spotlight keeps the new floating Campo UI (520x86, Dark Aqua)
    // and resets from a previous top-of-screen docked frame back to macOS's default position (never stuck under menu bar).
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 516, y: 900, width: 480, height: 90)), display: false)
    ctrl.setDockEnabled(false)
    ctrl.willInvoke(panel: keyPanel, resetPosition: false)
    ctrl.didInvoke(panel: keyPanel)
    let floatingVF = (keyPanel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
    let floatingUnpadded = ctrl.unpaddedFrame(of: keyPanel)
    check(!ctrl.isDocked
          && keyPanel.level == GGSpotlightMetrics.nativeSpotlightLevel
          && approx(Double(floatingUnpadded.width), Double(GGSpotlightMetrics.campoWidth), eps: 1.0)
          && approx(Double(floatingUnpadded.height), Double(GGSpotlightMetrics.campoCollapsedHeight), eps: 1.0)
          && floatingUnpadded.maxY < floatingVF.maxY - 20.0
          && keyPanel.appearance?.name == .darkAqua,
          "when Dynamic Island / docking is off, Spotlight keeps new 520x86 Campo UI at default floating position (not stuck at top)",
          "unpadded=\(floatingUnpadded) vf=\(floatingVF)")
    ctrl.handleDismiss(for: keyPanel)
    ctrl.setDockEnabled(true)

    // --- Audit 2026-12-19 TDD Regression Tests (AUD-P0-02, AUD-P0-05, AUD-P0-06a, AUD-P1-02, AUD-P1-06) ---

    // AUD-P0-02(a): Fail-closed SPAppDelegate contract validators + immediate reverse pinch dismiss (deactivate / reason 0x12).
    let validDelegateSpecs: [String: [String: String]] = [
        "SPAppDelegate": [
            "-deactivate": "v16@0:8",
            "-dismissSpotlightWithReason:animated:completion:": "v36@0:8q16c24@?28",
            "-prepareForScreen:": "v24@0:8@16",
        ],
    ]
    let brokenDelegateSpecs: [String: [String: String]] = [
        "SPAppDelegate": [
            "-deactivate": "v24@0:8@16",
            "-dismissSpotlightWithReason:animated:completion:": "v28@0:8c16@?20",
            "-prepareForScreen:": "v16@0:8",
        ],
    ]
    check(GGSpotlightContracts.validateDeactivateDelegate(lookup: lookup(validDelegateSpecs))
          && GGSpotlightContracts.validateDismissWithReasonDelegate(lookup: lookup(validDelegateSpecs))
          && GGSpotlightContracts.validatePrepareForScreenDelegate(lookup: lookup(validDelegateSpecs))
          && !GGSpotlightContracts.validateDeactivateDelegate(lookup: lookup(brokenDelegateSpecs))
          && !GGSpotlightContracts.validateDismissWithReasonDelegate(lookup: lookup(brokenDelegateSpecs))
          && !GGSpotlightContracts.validatePrepareForScreenDelegate(lookup: lookup(brokenDelegateSpecs)),
          "AUD-P0-02a/06a: SPAppDelegate deactivate, dismissWithReason, and prepareForScreen contract checks fail closed")

    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    events.removeAll()
    ctrl.beginImmediateDismiss()
    let spreadIntercepted = ctrl.interceptDismiss(panel: keyPanel, invoke: {}, cancel: {})
    ctrl.endImmediateDismiss()
    let spreadDismissedImmediately = events.contains { $0.phase == .dismissed }
    check(!spreadIntercepted && !ctrl.platterManager.isMorphingClose
          && spreadDismissedImmediately
          && (keyPanel.childWindows?.isEmpty ?? true)
          && !ctrl.isPanelActive,
          "AUD-P0-02a: reverse pinch deactivate/reason 0x12 bypasses 340 ms close morph and releases Island + shadows immediately",
          "intercepted=\(spreadIntercepted) morphing=\(ctrl.platterManager.isMorphingClose) dismissed=\(spreadDismissedImmediately)")

    // AUD-P0-02(b) + Option A1: reason == 0x16 sets appsGesture = .tracking immediately in willInvoke so didInvoke skips
    // open morph & animateResultsPresent, while in-window shadows stay VISIBLE inside SPSpotlightPanel.contentView (zero child windows)!
    keyPanel.windowPadding = GGSpotlightMetrics.windowPadding(docked: true)
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 516, y: 543, width: 480, height: 398)), display: false)
    keyHost.frame = NSRect(x: 64, y: 64, width: 480, height: 398)
    keyNav.frame = NSRect(x: 0, y: 0, width: 480, height: 90)
    keyRes.frame = NSRect(x: 0, y: 98, width: 480, height: 300)
    keyRes.isHidden = false
    ctrl.willInvoke(panel: keyPanel, resetPosition: false, reason: 0x16)
    ctrl.didInvoke(panel: keyPanel)
    check(ctrl.platterManager.appsGesture == .tracking
          && !ctrl.platterManager.isMorphingOpen
          && (keyPanel.childWindows?.isEmpty ?? true)
          && ctrl.platterManager.topShadowView?.isHidden == false
          && ctrl.platterManager.resultsShadowView?.isHidden == false
          && keyRes.layer?.animation(forKey: "ggAccessoryOpacity") == nil,
          "Option A1: reason 0x16 keeps in-window shadows VISIBLE during appsGesture == .tracking while suppressing open morph/results anim",
          "gesture=\(ctrl.platterManager.appsGesture) morphOpen=\(ctrl.platterManager.isMorphingOpen) topHidden=\(String(describing: ctrl.platterManager.topShadowView?.isHidden))")
    ctrl.updateAppsGesture(panel: keyPanel, active: false)
    check(ctrl.platterManager.appsGesture == .none && ctrl.platterManager.topShadowView?.isHidden == false,
          "Option A1: committing reason 0x16 pinch via setIsInvokingWithGesture:NO keeps in-window shadows visible cleanly")
    ctrl.handleDismiss(for: keyPanel)
    keyRes.isHidden = true
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 516, y: 851, width: 480, height: 90)), display: false)
    keyHost.frame = NSRect(x: 64, y: 64, width: 480, height: 90)
    keyNav.frame = NSRect(x: 0, y: 0, width: 480, height: 90)

    // AUD-P0-02(c): Stuck appsGesture on fallBackToFloating and setDockEnabled(false) must reset appsGesture cleanly.
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    ctrl.updateAppsGesture(panel: keyPanel, active: true)
    let visibleDuringTracking1 = (ctrl.platterManager.appsGesture == .tracking && ctrl.platterManager.topShadowView?.isHidden == false)
    let savedSendState = ctrl.islandClient.sendStateOverride
    ctrl.islandClient.sendStateOverride = { event in
        if event.phase == .frameChanged { return SpotlightAckReply(ok: false, inDropZone: false, dropRegion: nil) }
        return savedSendState?(event)
    }
    ctrl.syncFrame(for: keyPanel)
    ctrl.islandClient.sendStateOverride = savedSendState
    check(visibleDuringTracking1
          && ctrl.platterManager.appsGesture == .none
          && ctrl.platterManager.topShadowView?.isHidden == false
          && approx(Double(keyPanel.windowPadding.top), 64.0),
          "AUD-P0-02c: fallBackToFloating resets appsGesture to .none, switches padding to floating (64,64,64,64), and keeps in-window topShadow visible",
          "gesture=\(ctrl.platterManager.appsGesture) topPad=\(keyPanel.windowPadding.top)")
    ctrl.handleDismiss(for: keyPanel)

    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    ctrl.updateAppsGesture(panel: keyPanel, active: true)
    let visibleDuringTracking2 = (ctrl.platterManager.appsGesture == .tracking && ctrl.platterManager.topShadowView?.isHidden == false)
    ctrl.setDockEnabled(false)
    check(visibleDuringTracking2
          && ctrl.platterManager.appsGesture == .none
          && ctrl.platterManager.topShadowView?.isHidden == false
          && approx(Double(keyPanel.windowPadding.top), 64.0),
          "AUD-P0-02c: setDockEnabled(false) resets appsGesture to .none, switches padding to floating (64,64,64,64), and keeps in-window topShadow visible",
          "gesture=\(ctrl.platterManager.appsGesture) topPad=\(keyPanel.windowPadding.top)")
    ctrl.handleDismiss(for: keyPanel)
    ctrl.setDockEnabled(true)

    // Option A1: finishMorphOpenImmediately while appsGesture == .tracking keeps in-window topShadow VISIBLE (single backing texture).
    pm.cancelMorphToIdle(panel: testPanel)
    pm.appsGesture = .tracking
    pm.beginDockedMorphOpen(panel: testPanel, sensorSize: CGSize(width: 59, height: 34),
                            unpaddedSize: CGSize(width: 480, height: 90), startTimer: false,
                            delayForLiveActivityCollapse: true, usesTakeover: true)
    pm.finishMorphOpenImmediately(panel: testPanel)
    check(pm.topShadowView?.isHidden == false && (testPanel.childWindows?.isEmpty ?? true),
          "Option A1: finishMorphOpenImmediately keeps in-window topShadow visible during appsGesture == .tracking",
          "topShadowHidden=\(String(describing: pm.topShadowView?.isHidden))")
    pm.appsGesture = .none
    pm.cancelMorphToIdle(panel: testPanel)

    // AUD-P0-05(a): Reentrant handleDismiss inside startDockedCloseMorph's refreshGeometry must NOT run close morph
    // on an already-closed panel or emit a second .dismissed.
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    events.removeAll()
    let savedGeomA = ctrl.islandClient.queryGeometryOverride
    var reentrantCloseDismissed = false
    ctrl.islandClient.queryGeometryOverride = { id in
        ctrl.islandClient.queryGeometryOverride = savedGeomA
        reentrantCloseDismissed = true
        ctrl.handleDismiss(for: keyPanel)
        return savedGeomA?(id)
    }
    var reentrantCloseInvokeCount = 0
    _ = ctrl.interceptDismiss(panel: keyPanel, invoke: { reentrantCloseInvokeCount += 1 }, cancel: {})
    let morphStartedAfterClose = ctrl.platterManager.isMorphingClose
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
    let dismissedCountA = events.filter { $0.phase == .dismissed }.count
    check(reentrantCloseDismissed && !morphStartedAfterClose && reentrantCloseInvokeCount == 0 && dismissedCountA == 1,
          "AUD-P0-05a: reentrant dismiss during startDockedCloseMorph refreshGeometry aborts close morph and sends .dismissed once",
          "morphStarted=\(morphStartedAfterClose) invoke=\(reentrantCloseInvokeCount) dismissed=\(dismissedCountA)")

    // AUD-P0-05(a2): Reentrant normal interceptDismiss during startDockedCloseMorph's refreshGeometry sees
    // isCloseMorphOrHandoffActive == true and cancels the duplicate without breaking the active close morph.
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    events.removeAll()
    var nestedDupCancelled = 0
    var nestedDupIntercepted = false
    ctrl.islandClient.queryGeometryOverride = { id in
        ctrl.islandClient.queryGeometryOverride = savedGeomA
        nestedDupIntercepted = ctrl.interceptDismiss(panel: keyPanel, invoke: {}, cancel: { nestedDupCancelled += 1 })
        return savedGeomA?(id)
    }
    var outerInvokeCount = 0
    _ = ctrl.interceptDismiss(panel: keyPanel, invoke: { outerInvokeCount += 1 }, cancel: {})
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.55))
    let dismissedCountA2 = events.filter { $0.phase == .dismissed }.count
    check(nestedDupIntercepted && nestedDupCancelled == 1 && outerInvokeCount == 1 && dismissedCountA2 == 1,
          "AUD-P0-05a: duplicate interceptDismiss during close refreshGeometry sees closing state and cancels cleanly",
          "dupInt=\(nestedDupIntercepted) dupCancel=\(nestedDupCancelled) outerInv=\(outerInvokeCount) dismissed=\(dismissedCountA2)")

    // AUD-P0-05(a3): Reentrant handleDismiss inside interceptOrderOut's refreshGeometry returns false so original orderOut runs.
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    events.removeAll()
    ctrl.islandClient.queryGeometryOverride = { id in
        ctrl.islandClient.queryGeometryOverride = savedGeomA
        ctrl.handleDismiss(for: keyPanel)
        return savedGeomA?(id)
    }
    let orderOutDeferredAfterReentrantDismiss = ctrl.interceptOrderOut(panel: keyPanel, origOrderOut: {})
    let dismissedCountA3 = events.filter { $0.phase == .dismissed }.count
    check(!orderOutDeferredAfterReentrantDismiss && !ctrl.platterManager.isMorphingClose && dismissedCountA3 == 1,
          "AUD-P0-05a: reentrant dismiss during interceptOrderOut refreshGeometry lets original orderOut run without morph or double .dismissed",
          "deferred=\(orderOutDeferredAfterReentrantDismiss) morph=\(ctrl.platterManager.isMorphingClose) dismissed=\(dismissedCountA3)")

    // AUD-P0-05(b): Reentrant dismiss during prepareInvocation sendState(.willShow) returns aborted session (0).
    let savedSendB = ctrl.islandClient.sendStateOverride
    var firedReentrantDuringWillShow = false
    ctrl.islandClient.sendStateOverride = { event in
        if event.phase == .willShow && !firedReentrantDuringWillShow {
            firedReentrantDuringWillShow = true
            let ack = savedSendB?(event)
            ctrl.handleDismiss(for: keyPanel)
            return ack
        }
        return savedSendB?(event)
    }
    let abortedSession = ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.islandClient.sendStateOverride = savedSendB
    check(firedReentrantDuringWillShow && abortedSession == 0 && !ctrl.ownsDockedPanel(keyPanel),
          "AUD-P0-05b: reentrant dismiss during sendState(.willShow) aborts willInvoke with session 0",
          "session=\(abortedSession)")

    // AUD-P1-02: accessibilityObserver must NOT unhide in-window topShadow when panel is hidden/inactive.
    let sharedCtrl = GGSpotlightController.shared
    sharedCtrl.platterManager.hasInWindowShadowPadding = true
    let hiddenPanel = GGUnitKeyTrackingPanel(contentRect: NSRect(x: 200, y: 500, width: 648, height: 214), styleMask: .borderless, backing: .buffered, defer: false)
    hiddenPanel.fakeVisible = true
    let hiddenContent = NSView(frame: NSRect(x: 0, y: 0, width: 648, height: 214))
    hiddenContent.wantsLayer = true
    hiddenPanel.contentView = hiddenContent
    let hiddenHost = GGUnitFlippedHost(frame: NSRect(x: 64, y: 64, width: 520, height: 86))
    hiddenHost.wantsLayer = true
    hiddenContent.addSubview(hiddenHost)
    let hiddenNav = GGUnitNavBar(frame: NSRect(x: 0, y: 0, width: 520, height: 86))
    hiddenHost.addSubview(hiddenNav)
    sharedCtrl.platterManager.sync(panel: hiddenPanel, docked: false, unpaddedSize: CGSize(width: 520, height: 86))
    sharedCtrl.platterManager.hideShadowsAndResetEventShape(for: hiddenPanel)
    hiddenPanel.fakeVisible = false
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    let leakedTopShadowVisible = sharedCtrl.platterManager.topShadowView?.isHidden == false
    check((hiddenPanel.childWindows?.isEmpty ?? true) && !leakedTopShadowVisible,
          "AUD-P1-02: accessibilityDisplayOptionsDidChangeNotification does not unhide shadow on hidden/inactive panel",
          "topVisible=\(leakedTopShadowVisible)")

    // AUD-P1-06: Docked close topShadow opacity tracks opacitySpring (no fixed 0.14 s ggTopShadowCloseFade animation).
    pm.cancelMorphToIdle(panel: testPanel)
    pm.beginDockedMorphOpen(panel: testPanel, sensorSize: CGSize(width: 59, height: 32), unpaddedSize: CGSize(width: 480, height: 90), startTimer: false)
    pm.finishMorphOpenImmediately(panel: testPanel)
    _ = pm.beginDockedMorphClose(panel: testPanel, sensorSize: CGSize(width: 59, height: 32)) {}
    let noFixedShadowAnim = (pm.topShadowView?.layer?.animation(forKey: "ggTopShadowCloseFade") == nil)
    let startShadowOpacity = pm.topShadowView?.layer?.opacity ?? -1
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
    let endShadowHidden = (pm.topShadowView?.isHidden == true)
    check(noFixedShadowAnim && approx(Double(startShadowOpacity), 1.0, eps: 0.05) && endShadowHidden,
          "AUD-P1-06: close topShadow opacity follows opacitySpring instead of fixed 0.14 s CABasicAnimation",
          "noFixedAnim=\(noFixedShadowAnim) startOp=\(startShadowOpacity) endHidden=\(endShadowHidden)")
    pm.hideShadowsAndResetEventShape(for: testPanel)

    // AUD-P0-06a: Multi-display prepareInvocation target screen priority:
    // screen matching pullDisplay -> preparedTargetScreen -> mainScreenInfoProvider() -> panel.screen (never stale panel.screen first).
    let screen1 = GGSpotlightScreenInfo(displayID: 101, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
    let screen2 = GGSpotlightScreenInfo(displayID: 202, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080))
    let sensor1 = CGRect(x: 726.5, y: 941.0, width: 59.0, height: 32.0)
    let sensor2 = CGRect(x: 1512.0 + 930.5, y: 1048.0, width: 59.0, height: 32.0)
    let savedGeomMulti = ctrl.islandClient.queryGeometryOverride
    var queriedDisplays: [UInt32] = []
    ctrl.islandClient.queryGeometryOverride = { id in
        queriedDisplays.append(id)
        if id == 202 {
            return SpotlightGeometryReply(
                ok: true,
                displayID: 202,
                islandAvailable: true,
                sensorRect: SpotlightWireRect(sensor2),
                dropRegion: SpotlightWireRect(GGSpotlightWire.dropRegion(sensorRect: sensor2)),
                showWhenIdle: true
            )
        }
        return SpotlightGeometryReply(
            ok: true,
            displayID: 101,
            islandAvailable: true,
            sensorRect: SpotlightWireRect(sensor1),
            dropRegion: SpotlightWireRect(GGSpotlightWire.dropRegion(sensorRect: sensor1)),
            showWhenIdle: true
        )
    }
    ctrl.screenListProvider = { [screen1, screen2] }
    ctrl.mainScreenInfoProvider = { screen1 }
    ctrl.panelScreenInfoProvider = { _ in screen1 }

    // Priority 1: pullDisplay=202 overrides stale panel.screen=101 AND mainScreen=101.
    queriedDisplays.removeAll()
    events.removeAll()
    ctrl.willInvoke(panel: keyPanel, resetPosition: true, reason: 1, pullDisplay: 202)
    ctrl.didInvoke(panel: keyPanel)
    let pullShowEvent = events.first { $0.phase == .willShow }
    check(queriedDisplays.first == 202 && pullShowEvent?.displayID == 202 && keyPanel.frame.minX >= 1512.0,
          "AUD-P0-06a: prepareInvocation prefers pullDisplay (screen 2) over stale panel.screen (screen 1)",
          "queried=\(queriedDisplays) willShowDisplay=\(String(describing: pullShowEvent?.displayID)) frame=\(keyPanel.frame)")
    ctrl.handleDismiss(for: keyPanel)

    // Priority 2: preparedTargetScreen=screen2 overrides mainScreen=screen1 and stale panel.screen=screen1 (and is consumed).
    queriedDisplays.removeAll()
    events.removeAll()
    ctrl.setPreparedTargetScreenInfo(screen2)
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    let preparedShowEvent = events.first { $0.phase == .willShow }
    check(queriedDisplays.first == 202 && preparedShowEvent?.displayID == 202 && keyPanel.frame.minX >= 1512.0,
          "AUD-P0-06a: prepareInvocation prefers preparedTargetScreen (screen 2) over stale panel.screen (screen 1)",
          "queried=\(queriedDisplays) willShowDisplay=\(String(describing: preparedShowEvent?.displayID))")
    ctrl.handleDismiss(for: keyPanel)

    // Priority 3: NSScreen.main (screen 2) overrides stale parked panel.screen (screen 1).
    queriedDisplays.removeAll()
    events.removeAll()
    ctrl.mainScreenInfoProvider = { screen2 }
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    let mainShowEvent = events.first { $0.phase == .willShow }
    check(queriedDisplays.first == 202 && mainShowEvent?.displayID == 202 && keyPanel.frame.minX >= 1512.0,
          "AUD-P0-06a: prepareInvocation prefers mainScreen (screen 2) over stale parked panel.screen (screen 1)",
          "queried=\(queriedDisplays) willShowDisplay=\(String(describing: mainShowEvent?.displayID))")
    ctrl.handleDismiss(for: keyPanel)

    // AUD-P1-06a: Cross-display drag unifies handleMouseDragged and handleMouseUp target screen via mouseLocationProvider().
    // Panel starts docked on screen1 (panel.screen stays screen1 while straddling), dragged into screen2 drop zone -> redocks on 202!
    ctrl.mainScreenInfoProvider = { screen1 }
    var crossMouse = CGPoint(x: 756, y: 920)
    ctrl.mouseLocationProvider = { crossMouse }
    ctrl.willInvoke(panel: keyPanel, resetPosition: true)
    ctrl.didInvoke(panel: keyPanel)
    events.removeAll()
    // 1. Detach on screen1
    ctrl.handleMouseDown(on: keyPanel)
    crossMouse = CGPoint(x: 756, y: 840)
    _ = ctrl.handleMouseDragged(on: keyPanel)
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: 496, y: 720, width: 520, height: 86)), display: false)
    ctrl.handleMouseUp(on: keyPanel)
    // 2. Drag across to screen2 drop zone while panelScreenInfoProvider remains screen1 (straddling displays)
    crossMouse = CGPoint(x: 756, y: 760)
    ctrl.handleMouseDown(on: keyPanel)
    crossMouse = CGPoint(x: sensor2.midX, y: sensor2.midY - 20.0)
    keyPanel.setFrame(keyPanel.paddedFrameWithFrame(NSRect(x: sensor2.midX - 260.0, y: sensor2.maxY - 86.0, width: 520, height: 86)), display: false)
    _ = ctrl.handleMouseDragged(on: keyPanel)
    events.removeAll()
    ctrl.handleMouseUp(on: keyPanel)
    let crossRedockEvent = events.first { $0.phase == .redocked }
    let crossUnpadded = ctrl.unpaddedFrame(of: keyPanel)
    check(ctrl.isDocked && crossRedockEvent?.displayID == 202 && crossUnpadded.minX >= 1512.0,
          "AUD-P1-06a: cross-display mouseUp uses mouseLocationProvider screen (202) even when panel.screen is stale (101)",
          "docked=\(ctrl.isDocked) redockDisplay=\(String(describing: crossRedockEvent?.displayID)) unpadded=\(crossUnpadded)")
    ctrl.handleDismiss(for: keyPanel)

    // Restore providers for any subsequent tests.
    ctrl.screenListProvider = { NSScreen.screens.map(GGSpotlightScreenInfo.init) }
    ctrl.mainScreenInfoProvider = { NSScreen.main.map(GGSpotlightScreenInfo.init) }
    ctrl.panelScreenInfoProvider = { $0.screen.map(GGSpotlightScreenInfo.init) }
    ctrl.mouseLocationProvider = { NSEvent.mouseLocation }
    ctrl.islandClient.queryGeometryOverride = savedGeomMulti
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
pm.hideShadowsAndResetEventShape(for: testPanel)
check((testPanel.childWindows?.isEmpty ?? true) && pm.topShadowView?.isHidden == true,
      "hideShadowsAndResetEventShape hides in-window shadows with zero child windows")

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

// Regression: Option A1 In-Window Shadow Padding, Asymmetric Docked/Floating Round-Trip,
// SLSSetWindowEventShape Top-Down Hit-Testing, Fail-Closed Fallback, and Empty NSCollectionView/NSTableView Gating.
do {
    // 1. Padding contract & SearchViewController preferredContentSize contract fail-closed checks
    let validPadSpecs: [String: [String: String]] = [
        "SPSpotlightPanel": [
            "-windowPadding": "{NSDirectionalEdgeInsets=dddd}16@0:8",
            "-setWindowPadding:": "v48@0:8{NSDirectionalEdgeInsets=dddd}16",
            "-allowedPaddingForProposedPadding:": "{NSDirectionalEdgeInsets=dddd}48@0:8{NSDirectionalEdgeInsets=dddd}16",
            "-unpaddedFrameWithFrame:": "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16",
            "-paddedFrameWithFrame:": "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16",
        ],
        "_TtC17SpotlightAppMacOS20SearchViewController": [
            "-resultsViewController:preferredContentSizeDidChange:animated:": "v44@0:8@16{CGSize=dd}24c40",
        ],
    ]
    var brokenPadSpecs = validPadSpecs
    brokenPadSpecs["SPSpotlightPanel"]?["-setWindowPadding:"] = "v16@0:8"
    brokenPadSpecs["_TtC17SpotlightAppMacOS20SearchViewController"]?["-resultsViewController:preferredContentSizeDidChange:animated:"] = "v16@0:8"
    check(GGSpotlightContracts.validateWindowPadding(lookup: lookup(validPadSpecs))
          && !GGSpotlightContracts.validateWindowPadding(lookup: lookup(brokenPadSpecs))
          && GGSpotlightContracts.validateResultsPreferredSize(lookup: lookup(validPadSpecs))
          && !GGSpotlightContracts.validateResultsPreferredSize(lookup: lookup(brokenPadSpecs)),
          "Option A1: SPSpotlightPanel padding contract and SearchViewController preferredContentSize contract fail closed")

    // 2. Asymmetric docked (0,64,64,64) vs floating (64,64,64,64) padding math & round-trip geometry (zero drift)
    let dockPad = GGSpotlightMetrics.windowPadding(docked: true)
    let floatPad = GGSpotlightMetrics.windowPadding(docked: false)
    check(approx(Double(dockPad.top), 0.0) && approx(Double(dockPad.leading), 64.0)
          && approx(Double(dockPad.bottom), 64.0) && approx(Double(dockPad.trailing), 64.0)
          && approx(Double(floatPad.top), 64.0) && approx(Double(floatPad.leading), 64.0)
          && approx(Double(floatPad.bottom), 64.0) && approx(Double(floatPad.trailing), 64.0),
          "Option A1: windowPadding uses asymmetric (0,64,64,64) docked and (64,64,64,64) floating")

    final class FakePaddedPanel: NSWindow {
        var fakeVisible = false
        private var _windowPadding = NSDirectionalEdgeInsets()
        @objc var windowPadding: NSDirectionalEdgeInsets {
            get { _windowPadding }
            set {
                let unpadded = unpaddedFrameWithFrame(frame)
                _windowPadding = newValue
                setFrame(paddedFrameWithFrame(unpadded), display: false)
            }
        }
        override var isVisible: Bool { fakeVisible }
        @objc func allowedPaddingForProposedPadding(_ proposed: NSDirectionalEdgeInsets) -> NSDirectionalEdgeInsets { proposed }
        @objc func unpaddedFrameWithFrame(_ frame: NSRect) -> NSRect {
            NSRect(
                x: frame.minX + windowPadding.leading,
                y: frame.minY + windowPadding.bottom,
                width: max(0, frame.width - windowPadding.leading - windowPadding.trailing),
                height: max(0, frame.height - windowPadding.top - windowPadding.bottom)
            )
        }
        @objc func paddedFrameWithFrame(_ frame: NSRect) -> NSRect {
            NSRect(
                x: frame.minX - windowPadding.leading,
                y: frame.minY - windowPadding.bottom,
                width: frame.width + windowPadding.leading + windowPadding.trailing,
                height: frame.height + windowPadding.top + windowPadding.bottom
            )
        }
    }

    let padPanel = FakePaddedPanel(contentRect: NSRect(x: 538, y: 460, width: 844, height: 620),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
    let padContent = NSView(frame: NSRect(x: 0, y: 0, width: 844, height: 620))
    padContent.wantsLayer = true
    let padHost = GGUnitFlippedHost(frame: NSRect(x: 64, y: 64, width: 844, height: 620))
    padHost.wantsLayer = true
    let padNav = GGUnitNavBar(frame: NSRect(x: 182, y: 0, width: 480, height: 90))
    let padRes = NSView(frame: NSRect(x: 0, y: 98, width: 844, height: 522))
    padNav.wantsLayer = true
    padRes.wantsLayer = true
    padHost.addSubview(padNav)
    padHost.addSubview(padRes)
    padContent.addSubview(padHost)
    padPanel.contentView = padContent

    let padCtrl = GGSpotlightController()
    padCtrl.inWindowShadowPaddingOverride = true
    var recordedEventShapes: [[CGRect]?] = []
    padCtrl.platterManager.eventShape.applyOverride = { _, rects in
        recordedEventShapes.append(rects)
    }
    let disp = GGSpotlightScreenInfo(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                     visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1046))
    let sensor = CGRect(x: 930.5, y: 1046, width: 59, height: 34)
    padCtrl.screenListProvider = { [disp] }
    padCtrl.mainScreenInfoProvider = { disp }
    padCtrl.panelScreenInfoProvider = { _ in disp }
    padCtrl.islandClient.queryGeometryOverride = { id in
        SpotlightGeometryReply(
            ok: true,
            displayID: id == 0 ? 1 : id,
            islandAvailable: true,
            sensorRect: SpotlightWireRect(sensor),
            dropRegion: SpotlightWireRect(GGSpotlightWire.dropRegion(sensorRect: sensor)),
            showWhenIdle: true
        )
    }
    padCtrl.islandClient.sendStateOverride = { _ in
        SpotlightAckReply(ok: true, inDropZone: false, dropRegion: nil)
    }

    // 3. Docked top=0 keeps panel.frame.maxY flush at sensor.maxY (zero upper-monitor bleed) + ZERO child windows
    padPanel.fakeVisible = false
    padCtrl.willInvoke(panel: padPanel, resetPosition: false)
    let dockedUnpadded = padCtrl.unpaddedFrame(of: padPanel)
    check((padPanel.childWindows?.isEmpty ?? true)
          && approx(Double(padPanel.windowPadding.top), 0.0)
          && approx(Double(padPanel.windowPadding.leading), 64.0)
          && approx(Double(padPanel.frame.maxY), Double(sensor.maxY))
          && approx(Double(dockedUnpadded.maxY), Double(sensor.maxY))
          && padCtrl.platterManager.isAwaitingPanelOrderFront,
          "Option A1: docked invoke sets (0,64,64,64) padding with panel.frame.maxY == sensor.maxY (zero upper-monitor bleed, zero child windows)",
          "frame=\(padPanel.frame) unpadded=\(dockedUnpadded) pad=\(padPanel.windowPadding)")

    // 4. didInvoke updates in-window shadows + SkyLight top-down event shape rects [topPill, resultsCard]
    padHost.frame = NSRect(x: 64, y: 64, width: 844, height: 620)
    padPanel.fakeVisible = true
    padCtrl.didInvoke(panel: padPanel)
    let lastExpandedRects = recordedEventShapes.compactMap { $0 }.last ?? []
    // Top-down window coords for 972x684 window (top=0, leading=64, bottom=64, trailing=64):
    // topPill: x=64+182=246, y=0 (top of window!), w=480, h=90
    // resultsCard: x=64, y=98 (8 pt transparent gap!), w=844, h=522
    check(GGSpotlightEventShape.runtimeSymbolsAvailable
          && (padPanel.childWindows?.isEmpty ?? true)
          && padCtrl.platterManager.topShadowView?.superview === padContent
          && padCtrl.platterManager.resultsShadowView?.superview === padContent
          && padCtrl.platterManager.topShadowView?.isHidden == false
          && padCtrl.platterManager.resultsShadowView?.isHidden == false
          && lastExpandedRects.count == 2
          && approx(Double(lastExpandedRects[0].minX), 246.0, eps: 1.0)
          && approx(Double(lastExpandedRects[0].minY), 0.0, eps: 1.0)
          && approx(Double(lastExpandedRects[0].width), 480.0, eps: 1.0)
          && approx(Double(lastExpandedRects[0].height), 90.0, eps: 1.0)
          && approx(Double(lastExpandedRects[1].minX), 64.0, eps: 1.0)
          && approx(Double(lastExpandedRects[1].minY), 98.0, eps: 1.0)
          && approx(Double(lastExpandedRects[1].width), 844.0, eps: 1.0)
          && approx(Double(lastExpandedRects[1].height), 522.0, eps: 1.0),
          "Option A1: SLSSetWindowEventShape applies exact top-down [topPill, resultsCard] rects excluding 64 pt shadow halo and 8 pt gap",
          "rects=\(lastExpandedRects)")

    // 5. Docked <-> Floating round-trip preserves exact unpadded geometry with zero drift
    padCtrl.setDockEnabled(false)
    let floatPadActual = padPanel.windowPadding
    let floatUnpadded = padCtrl.unpaddedFrame(of: padPanel)
    padHost.frame = NSRect(x: 64, y: 64, width: floatUnpadded.width, height: floatUnpadded.height)
    padCtrl.syncFrame(for: padPanel)
    let floatTopDown = recordedEventShapes.compactMap { $0 }.last ?? []
    check(approx(Double(floatPadActual.top), 64.0)
          && approx(Double(floatPadActual.bottom), 64.0)
          && approx(Double(padPanel.frame.width), Double(floatUnpadded.width + 128.0))
          && approx(Double(padPanel.frame.height), Double(floatUnpadded.height + 128.0))
          && floatTopDown.first.map({ approx(Double($0.minY), 64.0, eps: 1.0) }) == true,
          "Option A1: floating mode uses symmetric (64,64,64,64) padding and shifts top-down event shape y to 64 pt",
          "pad=\(floatPadActual) topDown=\(floatTopDown)")

    // Dismiss resets event shape to nil and hides in-window shadows
    padCtrl.handleDismiss(for: padPanel)
    check(recordedEventShapes.last.map { $0 == nil } == true
          && (padPanel.childWindows?.isEmpty ?? true)
          && padCtrl.platterManager.topShadowView?.isHidden == true
          && padCtrl.platterManager.resultsShadowView?.isHidden == true,
          "Option A1: dismiss resets SLSSetWindowEventShape to nil and hides in-window shadows")

    // 6. Fail-closed fallback when in-window padding / SkyLight event shape is unavailable:
    //    zero padding, zero child windows, outer shadows omitted, platters stay 100% functional!
    let fcPanel = FakePaddedPanel(contentRect: NSRect(x: 500, y: 500, width: 520, height: 86),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
    let fcContent = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 86))
    fcContent.wantsLayer = true
    let fcHost = GGUnitFlippedHost(frame: NSRect(x: 0, y: 0, width: 520, height: 86))
    fcHost.wantsLayer = true
    let fcNav = GGUnitNavBar(frame: NSRect(x: 0, y: 0, width: 520, height: 86))
    fcHost.addSubview(fcNav)
    fcContent.addSubview(fcHost)
    fcPanel.contentView = fcContent
    let fcCtrl = GGSpotlightController()
    fcCtrl.inWindowShadowPaddingOverride = false
    fcCtrl.setDockEnabled(false)
    fcPanel.fakeVisible = true
    fcCtrl.willInvoke(panel: fcPanel, resetPosition: true)
    fcCtrl.didInvoke(panel: fcPanel)
    let fcTopPlatter = findUnitView(fcContent, id: "GGSpotlightTopPlatter")
    check((fcPanel.childWindows?.isEmpty ?? true)
          && approx(Double(fcPanel.windowPadding.top), 0.0)
          && approx(Double(fcPanel.windowPadding.leading), 0.0)
          && fcTopPlatter != nil && !fcTopPlatter!.isHidden
          && (fcCtrl.platterManager.topShadowView == nil || fcCtrl.platterManager.topShadowView!.isHidden),
          "Option A1 fail-closed: when padding contract unavailable, applies zero padding, omits outer shadow, attaches zero child windows, keeps Spotlight functional")
    fcCtrl.handleDismiss(for: fcPanel)

    // 7. Empty NSCollectionView & NSTableView gating (fixes ~250-350 ms empty dark grey Applications flash) + fail-open cap
    final class MockCVDataSource: NSObject, NSCollectionViewDataSource {
        var count = 0
        func numberOfSections(in collectionView: NSCollectionView) -> Int { count > 0 ? 1 : 0 }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { count }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            NSCollectionViewItem()
        }
    }
    final class MockTVDataSource: NSObject, NSTableViewDataSource {
        var rows = 0
        func numberOfRows(in tableView: NSTableView) -> Int { rows }
    }

    let plainView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let cvContainer = NSView(frame: NSRect(x: 0, y: 0, width: 844, height: 522))
    let cv = NSCollectionView(frame: cvContainer.bounds)
    cv.collectionViewLayout = NSCollectionViewFlowLayout()
    let cvDS = MockCVDataSource()
    cv.dataSource = cvDS
    cv.reloadData()
    cvContainer.addSubview(cv)

    let tvContainer = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 300))
    let tv = NSTableView(frame: tvContainer.bounds)
    let tvDS = MockTVDataSource()
    tv.dataSource = tvDS
    tv.reloadData()
    tvContainer.addSubview(tv)

    let plainReady = GGSpotlightPlatterManager.resultsViewHasRenderedContent(plainView)
    let emptyCVReady = GGSpotlightPlatterManager.resultsViewHasRenderedContent(cvContainer)
    let emptyTVReady = GGSpotlightPlatterManager.resultsViewHasRenderedContent(tvContainer)
    cvDS.count = 8
    cv.reloadData()
    tvDS.rows = 3
    tv.reloadData()
    let populatedCVReady = GGSpotlightPlatterManager.resultsViewHasRenderedContent(cvContainer)
    let populatedTVReady = GGSpotlightPlatterManager.resultsViewHasRenderedContent(tvContainer)
    check(plainReady && !emptyCVReady && !emptyTVReady && populatedCVReady && populatedTVReady,
          "resultsViewHasRenderedContent gates empty NSCollectionView/NSTableView, passes populated views, and fails open on plain/FTE views")

    // Live sync test: empty NSCollectionView holds resultsPlatter & resultsShadow hidden until items populate -> fires animateResultsPresent!
    cvDS.count = 0
    cv.reloadData()
    let appPanel = FakePaddedPanel(contentRect: NSRect(x: 474, y: 362, width: 972, height: 684),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
    appPanel.fakeVisible = true
    appPanel.windowPadding = dockPad
    let appContent = NSView(frame: NSRect(x: 0, y: 0, width: 972, height: 684))
    appContent.wantsLayer = true
    let appHost = GGUnitFlippedHost(frame: NSRect(x: 64, y: 64, width: 844, height: 620))
    appHost.wantsLayer = true
    let appNav = GGUnitNavBar(frame: NSRect(x: 182, y: 0, width: 480, height: 90))
    cvContainer.frame = NSRect(x: 0, y: 98, width: 844, height: 522)
    cvContainer.wantsLayer = true
    appHost.addSubview(appNav)
    appHost.addSubview(cvContainer)
    appContent.addSubview(appHost)
    appPanel.contentView = appContent

    let appPm = GGSpotlightPlatterManager()
    appPm.hasInWindowShadowPadding = true
    var appShapes: [[CGRect]?] = []
    appPm.eventShape.applyOverride = { _, rects in appShapes.append(rects) }
    appPm.sync(panel: appPanel, docked: true, unpaddedSize: CGSize(width: 844, height: 620))
    let appResPlatter = findUnitView(appContent, id: "GGSpotlightResultsPlatter")
    let hiddenWhileEmpty = (appResPlatter?.isHidden == true
                            && (appPm.resultsShadowView == nil || appPm.resultsShadowView!.isHidden)
                            && (appShapes.compactMap { $0 }.last?.count == 1))
    // Now populate items and re-sync (simulating async Applications query arrival) -> flips showResults false -> true and runs animateResultsPresent!
    cvDS.count = 12
    cv.reloadData()
    appPm.sync(panel: appPanel, docked: true, unpaddedSize: CGSize(width: 844, height: 620))
    let revealedWithAnim = (appResPlatter?.isHidden == false
                            && appPm.resultsShadowView?.isHidden == false
                            && appResPlatter?.layer?.animation(forKey: "ggAccessoryOpacity") != nil
                            && appPm.resultsShadowView?.layer?.animation(forKey: "ggAccessoryOpacity") != nil
                            && (appShapes.compactMap { $0 }.last?.count == 2))
    check(hiddenWhileEmpty && revealedWithAnim,
          "empty NSCollectionView holds resultsPlatter/resultsShadow hidden (1 event-shape rect) until items arrive, then reveals with animateResultsPresent (2 rects)",
          "hiddenWhileEmpty=\(hiddenWhileEmpty) revealedWithAnim=\(revealedWithAnim)")

    // Fail-open cap test: truly empty NSCollectionView reveals cleanly after resultsContentFailOpenDelay
    // AND follow-up sync() calls stay latched open without restarting the countdown or re-animating (bug #1 regression).
    cvDS.count = 0
    cv.reloadData()
    appPm.resetPresentationState()
    appPm.resultsContentFailOpenDelay = 0.08
    appPm.sync(panel: appPanel, docked: true, unpaddedSize: CGSize(width: 844, height: 620))
    let hiddenBeforeCap = (appResPlatter?.isHidden == true)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.14))
    let revealedAfterCap = (appResPlatter?.isHidden == false && appPm.resultsShadowView?.isHidden == false)
    appResPlatter?.layer?.removeAllAnimations()
    appPm.sync(panel: appPanel, docked: true, unpaddedSize: CGSize(width: 844, height: 620))
    let stayedVisibleOnResync = (appResPlatter?.isHidden == false
                                 && appPm.resultsShadowView?.isHidden == false
                                 && appResPlatter?.layer?.animation(forKey: "ggAccessoryOpacity") == nil)
    check(hiddenBeforeCap && revealedAfterCap && stayedVisibleOnResync,
          "truly empty NSCollectionView fails open after cap and stays latched open across subsequent syncs without flickering",
          "before=\(hiddenBeforeCap) after=\(revealedAfterCap) resync=\(stayedVisibleOnResync)")
    appPm.hideShadowsAndResetEventShape(for: appPanel)

    // 8. Reviewer #43 regressions:
    //    (a) allowedWindowPadding(for:) always returns desired (64,64,64,64) when floating near visibleFrame.maxY (bug #2)
    //    (b) deferred contentInvalidated after dismiss never unhides topShadow or re-applies eventShape (bug #3)
    //    (c) fractional edge rounding in skyLightTopDownRects encloses both right and bottom fractional edges (bug #4)
    let nearTopPanel = FakePaddedPanel(contentRect: NSRect(x: 500, y: 1046 - 12 - 86, width: 520, height: 86),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
    nearTopPanel.fakeVisible = true
    let nearTopContent = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 86))
    nearTopContent.wantsLayer = true
    let nearTopHost = GGUnitFlippedHost(frame: NSRect(x: 64, y: 64, width: 520, height: 86))
    nearTopHost.wantsLayer = true
    let nearTopNav = GGUnitNavBar(frame: NSRect(x: 0, y: 0, width: 520, height: 86))
    nearTopHost.addSubview(nearTopNav)
    nearTopContent.addSubview(nearTopHost)
    nearTopPanel.contentView = nearTopContent
    let nearTopCtrl = GGSpotlightController()
    nearTopCtrl.inWindowShadowPaddingOverride = true
    nearTopCtrl.setDockEnabled(false)
    var nearTopShapes: [[CGRect]?] = []
    nearTopCtrl.platterManager.eventShape.applyOverride = { _, rects in nearTopShapes.append(rects) }
    nearTopCtrl.willInvoke(panel: nearTopPanel, resetPosition: false)
    nearTopCtrl.didInvoke(panel: nearTopPanel)
    let allowedNearTop = nearTopCtrl.allowedWindowPadding(for: nearTopPanel)
    check(allowedNearTop.map { approx(Double($0.top), 64.0) && approx(Double($0.leading), 64.0)
                               && approx(Double($0.bottom), 64.0) && approx(Double($0.trailing), 64.0) } == true,
          "allowedWindowPadding returns full (64,64,64,64) when floating near visibleFrame.maxY (no top-clamp desync)")

    nearTopCtrl.handleDismiss(for: nearTopPanel)
    nearTopPanel.fakeVisible = false
    let shapesCountAfterDismiss = nearTopShapes.count
    nearTopCtrl.contentInvalidated(for: nearTopPanel, deferred: true)
    check(nearTopShapes.count == shapesCountAfterDismiss
          && nearTopCtrl.platterManager.topShadowView?.isHidden == true,
          "deferred contentInvalidated after dismiss does not unhide topShadow or re-apply SLSSetWindowEventShape")

    let fracInput = CGRect(x: 64.4, y: 64.4, width: 480.4, height: 90.4)
    let fracOut = GGSpotlightEventShape.skyLightTopDownRects(fromAppKitWindowRects: [fracInput], windowHeight: 200.0)
    // AppKit x: [64.4, 544.8] -> [64, 545] (w=481); AppKit y: [64.4, 154.8] -> top-down [45.2, 135.6] -> [45, 136] (h=91)
    check(fracOut.count == 1
          && approx(Double(fracOut[0].minX), 64.0)
          && approx(Double(fracOut[0].maxX), 545.0)
          && approx(Double(fracOut[0].minY), 45.0)
          && approx(Double(fracOut[0].maxY), 136.0),
          "skyLightTopDownRects rounds minX/topY down and maxX/botY up so fractional edges are never clipped",
          "fracOut=\(fracOut)")
}

// 10. Rubberband close-neck, local leftMouseUp fallback, upward-pull non-detach, and handleMouseUp unavailable-Island regressions
do {
    // 10a. Pure state machine: upward pull into Dynamic Island (dy > 0, |dx| < 48) NEVER detaches or sets userDetached,
    // and cancelDrag() clears isDragging without altering docked state or userDetached.
    var upSm = GGSpotlightDockStateMachine()
    _ = upSm.prepareInvoke(dockEnabled: true, islandAvailable: true, displayID: 1, resetPosition: false)
    upSm.beginDrag(at: CGPoint(x: 756, y: 860), windowOrigin: unpaddedDockedOrigin)
    let upward = upSm.updateDrag(to: CGPoint(x: 762, y: 925), windowSize: CGSize(width: 480, height: 90), dropRegion: dropZone)
    check(upSm.state == .docked(displayID: 1) && !upSm.userDetached && upward.action != .detached,
          "upward pull into Dynamic Island (dy=+65 pt, dx=+6 pt) does not detach or set userDetached",
          "state=\(upSm.state) userDetached=\(upSm.userDetached) action=\(upward.action)")
    upSm.cancelDrag()
    check(!upSm.isDragging && upSm.state == .docked(displayID: 1) && !upSm.userDetached,
          "cancelDrag clears isDragging while preserving docked state and userDetached=false")

    final class GGDragTestPanel: NSPanel {
        var fakeKeyWindow = true
        var fakeVisible = true
        @objc var dragging = false
        private var _windowPadding = NSDirectionalEdgeInsets()
        @objc var windowPadding: NSDirectionalEdgeInsets {
            get { _windowPadding }
            set {
                let unpadded = unpaddedFrameWithFrame(frame)
                _windowPadding = newValue
                setFrame(paddedFrameWithFrame(unpadded), display: false)
            }
        }
        override var isKeyWindow: Bool { fakeKeyWindow }
        override var isVisible: Bool { fakeVisible }
        @objc func allowedPaddingForProposedPadding(_ proposed: NSDirectionalEdgeInsets) -> NSDirectionalEdgeInsets { proposed }
        @objc func unpaddedFrameWithFrame(_ frame: NSRect) -> NSRect {
            NSRect(
                x: frame.minX + windowPadding.leading,
                y: frame.minY + windowPadding.bottom,
                width: max(0, frame.width - windowPadding.leading - windowPadding.trailing),
                height: max(0, frame.height - windowPadding.top - windowPadding.bottom)
            )
        }
        @objc func paddedFrameWithFrame(_ frame: NSRect) -> NSRect {
            NSRect(
                x: frame.minX - windowPadding.leading,
                y: frame.minY - windowPadding.bottom,
                width: frame.width + windowPadding.leading + windowPadding.trailing,
                height: frame.height + windowPadding.top + windowPadding.bottom
            )
        }
    }

    let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let scrInfo = GGSpotlightScreenInfo(displayID: 1, frame: screenFrame)
    let dragSensor = CGRect(x: 726.5, y: 941.0, width: 59.0, height: 32.0)
    let dragDrop = GGSpotlightWire.dropRegion(sensorRect: dragSensor)

    let panel = GGDragTestPanel(contentRect: NSRect(x: 516, y: 883, width: 480, height: 90),
                                styleMask: [.borderless], backing: .buffered, defer: false)
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    content.wantsLayer = true
    let host = GGUnitFlippedHost(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    host.wantsLayer = true
    let nav = GGUnitNavBar(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    host.addSubview(nav)
    content.addSubview(host)
    panel.contentView = content

    let ctrl = GGSpotlightController()
    ctrl.inWindowShadowPaddingOverride = true
    ctrl.screenListProvider = { [scrInfo] }
    ctrl.mainScreenInfoProvider = { scrInfo }
    ctrl.panelScreenInfoProvider = { _ in scrInfo }
    var fakeMouse = CGPoint(x: 756, y: 920)
    ctrl.mouseLocationProvider = { fakeMouse }

    var geomOk = true
    var geomAvail = true
    ctrl.islandClient.queryGeometryOverride = { _ in
        SpotlightGeometryReply(
            ok: geomOk,
            displayID: 1,
            islandAvailable: geomAvail,
            sensorRect: SpotlightWireRect(dragSensor),
            dropRegion: SpotlightWireRect(dragDrop),
            showWhenIdle: true
        )
    }
    var phases: [SpotlightCampoPhase] = []
    ctrl.islandClient.sendStateOverride = { ev in
        phases.append(ev.phase)
        return SpotlightAckReply(ok: true, inDropZone: false, dropRegion: nil)
    }

    let expectedDockedOrigin = GGSpotlightMetrics.dockedOrigin(
        windowSize: CGSize(width: 480, height: 90),
        sensorRect: dragSensor,
        displayFrame: screenFrame
    )

    // 10b. Rubberband drag (< 48 pt, sending .draggingOut) followed by dismiss/close WITHOUT mouseUp:
    // MUST clear isDragging and send a non-dragging update (.redocked/.frameChanged) BEFORE close morph settles
    // (on frame 0 of close, before .dismissed) so IslandPanel clears SpotlightMitosisGeometry.neck immediately!
    ctrl.willInvoke(panel: panel, resetPosition: true)
    ctrl.didInvoke(panel: panel)
    phases.removeAll()
    fakeMouse = CGPoint(x: 756, y: 920)
    panel.dragging = true
    ctrl.handleMouseDown(on: panel)
    fakeMouse = CGPoint(x: 756, y: 900)
    let handledRubberband = ctrl.handleMouseDragged(on: panel)
    let displacedY = ctrl.unpaddedFrame(of: panel).minY
    let hadDraggingOut = phases.contains(.draggingOut)

    var closeInvokeCount = 0
    let deferredClose = ctrl.interceptDismiss(panel: panel, invoke: { closeInvokeCount += 1 }, cancel: {})
    let phasesAtFrame0 = phases
    let draggingAtFrame0 = ctrl.isDragging
    let panelDraggingAtFrame0 = panel.dragging
    let snappedOriginAtFrame0 = ctrl.unpaddedFrame(of: panel).origin
    let dragOutIdx0 = phasesAtFrame0.firstIndex(of: .draggingOut)
    let clearNeckIdx0 = phasesAtFrame0.lastIndex(where: { $0 == .redocked || $0 == .frameChanged })
    let dismissedIdx0 = phasesAtFrame0.firstIndex(of: .dismissed)

    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.50))
    let finalDismissedIdx = phases.lastIndex(of: .dismissed)
    check(handledRubberband && hadDraggingOut && displacedY < expectedDockedOrigin.y - 1.0
          && !draggingAtFrame0 && !panelDraggingAtFrame0
          && approx(Double(snappedOriginAtFrame0.y), Double(expectedDockedOrigin.y), eps: 0.5)
          && dragOutIdx0 != nil && clearNeckIdx0 != nil && clearNeckIdx0! > dragOutIdx0!
          && (!deferredClose || dismissedIdx0 == nil)
          && finalDismissedIdx != nil && finalDismissedIdx! > clearNeckIdx0!
          && closeInvokeCount == (deferredClose ? 1 : 0),
          "rubberband drag (<48 pt) followed by dismiss WITHOUT mouseUp clears isDragging + .draggingOut on frame 0 BEFORE close morph settles",
          "phasesAtFrame0=\(phasesAtFrame0) phases=\(phases) dragging0=\(draggingAtFrame0) panelDrag0=\(panelDraggingAtFrame0) snapped=\(snappedOriginAtFrame0) expected=\(expectedDockedOrigin)")
    if !deferredClose { ctrl.handleDismiss(for: panel) }

    // 10c. Rubberband drag followed by local leftMouseUp (bypassing SPSpotlightPanel.mouseUp:, simulating a subview eating mouseUp:)
    // MUST snap back cleanly, clear isDragging and panel.dragging, keep userDetached=false, and send .redocked.
    ctrl.willInvoke(panel: panel, resetPosition: true)
    ctrl.didInvoke(panel: panel)
    phases.removeAll()
    fakeMouse = CGPoint(x: 756, y: 920)
    ctrl.handleMouseDown(on: panel)
    panel.dragging = true
    fakeMouse = CGPoint(x: 756, y: 896)
    _ = ctrl.handleMouseDragged(on: panel)
    let displacedBeforeLocalUp = ctrl.unpaddedFrame(of: panel).minY
    if let upEv = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 100, y: 100), modifierFlags: [],
                                     timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0) {
        NSApp.sendEvent(upEv)
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    let snappedAfterLocalUp = ctrl.unpaddedFrame(of: panel).origin
    let localUpDragOutIdx = phases.firstIndex(of: .draggingOut)
    let localUpRedockIdx = phases.lastIndex(of: .redocked)
    check(displacedBeforeLocalUp < expectedDockedOrigin.y - 1.0
          && !ctrl.isDragging && !panel.dragging && ctrl.isDocked
          && approx(Double(snappedAfterLocalUp.y), Double(expectedDockedOrigin.y), eps: 0.5)
          && localUpDragOutIdx != nil && localUpRedockIdx != nil && localUpRedockIdx! > localUpDragOutIdx!,
          "rubberband drag followed by local leftMouseUp (bypassing panel mouseUp:) snaps back cleanly and sends .redocked",
          "phases=\(phases) dragging=\(ctrl.isDragging) panelDrag=\(panel.dragging) snapped=\(snappedAfterLocalUp)")
    ctrl.handleDismiss(for: panel)

    // 10d. Re-invoking via pullDisplay (fromPull == true) after user detach ALWAYS opens docked (never floating),
    // and clicking on a displaced docked panel never corrupts lastDockedPaddedOrigin.
    ctrl.willInvoke(panel: panel, resetPosition: true)
    ctrl.didInvoke(panel: panel)
    fakeMouse = CGPoint(x: 756, y: 920)
    ctrl.handleMouseDown(on: panel)
    fakeMouse = CGPoint(x: 756, y: 840) // detach downward (> 48 pt)
    _ = ctrl.handleMouseDragged(on: panel)
    ctrl.handleMouseUp(on: panel)
    ctrl.handleDismiss(for: panel)
    ctrl.willInvoke(panel: panel, resetPosition: false, reason: 1, pullDisplay: 1)
    ctrl.didInvoke(panel: panel)
    let dockedAfterPull = ctrl.isDocked
    // Displace panel downward artificially (simulating interrupted rubberband) then click -> rubberband stays anchored to canonical docked origin
    panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: panel.frame.minY - 22.0))
    fakeMouse = CGPoint(x: 756, y: 920)
    ctrl.handleMouseDown(on: panel)
    fakeMouse = CGPoint(x: 756, y: 910) // -10 pt drag
    _ = ctrl.handleMouseDragged(on: panel)
    let rbDelta = GGSpotlightMetrics.rubberbandOffset(dx: 0, dy: -10)
    let expectedRubberbandY = expectedDockedOrigin.y + rbDelta.height
    let actualRubberbandY = ctrl.unpaddedFrame(of: panel).minY
    ctrl.handleMouseUp(on: panel)
    check(dockedAfterPull && approx(Double(actualRubberbandY), Double(expectedRubberbandY), eps: 1.0),
          "pullDisplay re-docks even after prior user detach, and handleMouseDown anchors rubberband to canonical docked origin",
          "dockedAfterPull=\(dockedAfterPull) actualY=\(actualRubberbandY) expectedY=\(expectedRubberbandY)")
    ctrl.handleDismiss(for: panel)

    // 10e. handleMouseUp when cachedGeometry has ok == false OR islandAvailable == false mid-rubberband:
    // MUST fall back to floating cleanly and clear .draggingOut (.dismissed) instead of docking to an unavailable Island.
    for (label, nextOk, nextAvail) in [("ok==false", false, true), ("islandAvailable==false", true, false)] {
        geomOk = true
        geomAvail = true
        ctrl.willInvoke(panel: panel, resetPosition: true)
        ctrl.didInvoke(panel: panel)
        phases.removeAll()
        geomOk = nextOk
        geomAvail = nextAvail
        fakeMouse = CGPoint(x: 756, y: 920)
        ctrl.handleMouseDown(on: panel)
        fakeMouse = CGPoint(x: 756, y: 900)
        _ = ctrl.handleMouseDragged(on: panel)
        let hadOut = phases.contains(.draggingOut)
        ctrl.handleMouseUp(on: panel)
        let fellBack = !ctrl.isDocked
            && !ctrl.isDragging
            && panel.level == GGSpotlightMetrics.nativeSpotlightLevel
            && approx(Double(ctrl.unpaddedFrame(of: panel).width), Double(GGSpotlightMetrics.campoWidth), eps: 0.5)
            && !phases.contains(.redocked)
            && phases.last == .dismissed
        check(hadOut && fellBack,
              "handleMouseUp with \(label) mid-rubberband falls back to floating cleanly and clears .draggingOut without redocking",
              "phases=\(phases) docked=\(ctrl.isDocked) level=\(panel.level.rawValue) width=\(ctrl.unpaddedFrame(of: panel).width)")
        ctrl.handleDismiss(for: panel)
    }
    geomOk = true
    geomAvail = true
}

// 11. Regression tests (2026-12-26): indexing view relocation, calculator above-filter top inset, and focus release.
do {
    class MockStackView: NSView {
        var arranged: [NSView] = []
        var layoutMargins: NSEdgeInsets = NSEdgeInsetsZero
        var layoutMarginsRelativeArrangement = false
        override var isFlipped: Bool { true }
        @objc func arrangedSubviews() -> NSArray { arranged as NSArray }
        @objc func addArrangedSubview(_ v: NSView) {
            if !arranged.contains(where: { $0 === v }) { arranged.append(v) }
            if v.superview !== self { addSubview(v) }
        }
        @objc func insertArrangedSubview(_ v: NSView, atIndex idx: Int) {
            arranged.removeAll { $0 === v }
            let clamped = max(0, min(idx, arranged.count))
            arranged.insert(v, at: clamped)
            if v.superview !== self { addSubview(v) }
        }
        @objc func removeArrangedSubview(_ v: NSView) {
            arranged.removeAll { $0 === v }
        }
        @objc func setLayoutMargins(_ m: NSEdgeInsets) { layoutMargins = m }
        @objc func setLayoutMarginsRelativeArrangement(_ flag: Bool) { layoutMarginsRelativeArrangement = flag }
        @objc func setCustomSpacing(_ spacing: CGFloat, afterView view: NSView) { _ = spacing; _ = view }
        @objc func setMinimumLayoutSize(_ size: CGSize) { _ = size }
    }
    class MockIndexingStack: NSView {
        var arranged: [NSView] = []
        var hStack: MockStackView
        var layoutMargins: NSEdgeInsets = NSEdgeInsetsZero
        override var isFlipped: Bool { true }
        init(frame: NSRect, hStack: MockStackView) {
            self.hStack = hStack
            super.init(frame: frame)
        }
        required init?(coder: NSCoder) { fatalError() }
        @objc func horizontalStackView() -> NSView { hStack }
        @objc func arrangedSubviews() -> NSArray { arranged as NSArray }
        @objc func addArrangedSubview(_ v: NSView) {
            if !arranged.contains(where: { $0 === v }) { arranged.append(v) }
            if v.superview !== self { addSubview(v) }
        }
        @objc func removeArrangedSubview(_ v: NSView) {
            arranged.removeAll { $0 === v }
        }
        @objc func setLayoutMargins(_ m: NSEdgeInsets) { layoutMargins = m }
    }

    // Rename subclasses via Objective-C runtime isn't needed since discoverTree matches substring "IndexingView" and "SearchNavigationBar".
    final class MockSearchNavigationBar: MockStackView {}
    final class MockSPSpotlightIndexingView: MockIndexingStack {}

    // 11a. aboveFilterTopInset metrics
    check(approx(Double(GGSpotlightMetrics.aboveFilterTopInset(currentTop: 2.0, leading: 18.0, indexingBarVisible: false)), 16.0)
          && approx(Double(GGSpotlightMetrics.aboveFilterTopInset(currentTop: 0.0, leading: 18.0, indexingBarVisible: false)), 16.0)
          && approx(Double(GGSpotlightMetrics.aboveFilterTopInset(currentTop: 0.0, leading: 18.0, indexingBarVisible: true)), 8.0)
          && approx(Double(GGSpotlightMetrics.aboveFilterTopInset(currentTop: 20.0, leading: 18.0, indexingBarVisible: false)), 20.0)
          && approx(Double(GGSpotlightMetrics.aboveFilterTopInset(currentTop: 0.0, leading: 10.0, indexingBarVisible: false)), 12.0),
          "aboveFilterTopInset applies 16 pt standalone (from 0 or 2 pt), 8 pt below indexing bar, clamps leading floor to 12, and preserves larger insets")

    // 11b. Indexing view relocation, placement==1 order & margins, unioned platter rect, corner masks, and detach on collapse
    let panel = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 844, height: 420),
                         styleMask: [.borderless], backing: .buffered, defer: false)
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 844, height: 420))
    root.wantsLayer = true
    panel.contentView = root
    let host = MockStackView(frame: NSRect(x: 0, y: 0, width: 844, height: 420))
    host.wantsLayer = true
    root.addSubview(host)

    let navBar = MockSearchNavigationBar(frame: NSRect(x: 0, y: 0, width: 844, height: 90))
    navBar.wantsLayer = true
    host.addArrangedSubview(navBar)

    let sep = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 1))
    let hStack = MockStackView(frame: NSRect(x: 0, y: 0, width: 480, height: 40))
    let idxView = MockSPSpotlightIndexingView(frame: NSRect(x: 0, y: 90, width: 844, height: 44), hStack: hStack)
    idxView.wantsLayer = true
    idxView.addArrangedSubview(sep)      // legacy order: [separator, horizontalStackView]
    idxView.addArrangedSubview(hStack)
    navBar.addArrangedSubview(idxView)

    let resView = NSView(frame: NSRect(x: 0, y: 142, width: 844, height: 278))
    resView.wantsLayer = true
    host.addArrangedSubview(resView)

    let pm = GGSpotlightPlatterManager()
    pm.sync(panel: panel, docked: true, unpaddedSize: CGSize(width: 844, height: 420))
    let topPlatter = host.subviews.first { $0.identifier == GGSpotlightPlatterManager.topPlatterID }
    let resPlatter = host.subviews.first { $0.identifier == GGSpotlightPlatterManager.resultsPlatterID }
    let relocatedIdx = host.arranged.firstIndex { $0 === idxView }
    let resIdx = host.arranged.firstIndex { $0 === resView }
    check(idxView.superview === host
          && navBar.arranged.isEmpty
          && relocatedIdx != nil && resIdx != nil && relocatedIdx == resIdx! - 1
          && approx(Double(topPlatter?.frame.height ?? 0), 90.0)
          && approx(Double(topPlatter?.frame.width ?? 0), 480.0),
          "indexingView relocates out of SearchNavigationBar directly before resultsView while top pill stays 480x90",
          "superview=\(String(describing: idxView.superview)) arranged=\(host.arranged.count) top=\(String(describing: topPlatter?.frame))")
    check(idxView.arranged.count == 2 && idxView.arranged[0] === hStack && idxView.arranged[1] === sep
          && hStack.layoutMarginsRelativeArrangement
          && approx(Double(hStack.layoutMargins.top), 18.0)
          && approx(Double(hStack.layoutMargins.bottom), 14.0)
          && hStack.layoutMargins.left >= 16.0 && hStack.layoutMargins.right >= 16.0,
          "indexingView uses macOS 27 placement==1 order [horizontalStackView, separator] and margins (18, inset, 14, inset)",
          "margins=\(hStack.layoutMargins) firstIsHStack=\(idxView.arranged.first === hStack)")
    check(pm.isIndexingBarVisibleInResults
          && resPlatter != nil
          && resPlatter!.frame.minY <= idxView.frame.minY + 8.1
          && idxView.layer?.maskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner]
          && resView.layer?.maskedCorners == [.layerMinXMaxYCorner, .layerMaxXMaxYCorner],
          "visible indexingView unions into results platter rect with split top/bottom rounded corner masks",
          "resPlatter=\(String(describing: resPlatter?.frame)) idxMask=\(String(describing: idxView.layer?.maskedCorners)) resMask=\(String(describing: resView.layer?.maskedCorners))")

    // Collapse back to single pill -> indexingView must detach cleanly and never inflate top pill
    resView.isHidden = true
    host.frame = NSRect(x: 0, y: 0, width: 480, height: 90)
    pm.sync(panel: panel, docked: true, unpaddedSize: CGSize(width: 480, height: 90))
    check(idxView.superview == nil && !pm.isIndexingBarVisibleInResults && idxView.layer?.cornerRadius == 0,
          "collapsed sync detaches indexingView cleanly and resets corner radius",
          "superview=\(String(describing: idxView.superview)) vis=\(pm.isIndexingBarVisibleInResults)")

    // 11c. Focus release at t=0 without resignKey, mid-close re-invoke resignKey, and non-dropped deferred dismiss on stale morphGeneration
    final class FocusPanel: NSPanel {
        var resignKeyCount = 0
        var makeKeyOrderFrontCount = 0
        var fakeVisible = true
        override var isVisible: Bool { fakeVisible }
        override func resignKey() {
            resignKeyCount += 1
            super.resignKey()
        }
        override func makeKeyAndOrderFront(_ sender: Any?) {
            makeKeyOrderFrontCount += 1
        }
    }
    let focusCtrl = GGSpotlightController()
    focusCtrl.setDockEnabled(true)
    var remainingFocusSteals: Int32 = 2
    var releaseCalls = 0
    var deactivateCalls = 0
    focusCtrl.keyFocusReleaser = {
        releaseCalls += 1
        if remainingFocusSteals > 0 {
            remainingFocusSteals -= 1
            return 0
        }
        return 1
    }
    focusCtrl.appDeactivator = { deactivateCalls += 1 }
    var focusDismissHook: (() -> Void)?
    focusCtrl.islandClient.queryGeometryOverride = { displayID in
        SpotlightGeometryReply(
            ok: true, displayID: displayID == 0 ? 1 : displayID, islandAvailable: true,
            sensorRect: SpotlightWireRect(CGRect(x: 726.5, y: 941, width: 59, height: 32)),
            dropRegion: SpotlightWireRect(CGRect(x: 706.5, y: 821, width: 99, height: 152)),
            showWhenIdle: true
        )
    }
    focusCtrl.islandClient.sendStateOverride = { event in
        if event.phase == .dismissed { focusDismissHook?() }
        return SpotlightAckReply(ok: true, inDropZone: false, dropRegion: nil)
    }
    let focusPanel = FocusPanel(contentRect: NSRect(x: 516, y: 851, width: 480, height: 90),
                                styleMask: [.borderless], backing: .buffered, defer: false)
    let fContent = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    fContent.wantsLayer = true
    focusPanel.contentView = fContent

    focusCtrl.willInvoke(panel: focusPanel, resetPosition: true)
    focusCtrl.didInvoke(panel: focusPanel)
    var deferredInvokes = 0
    var deferredCancels = 0
    let intercepted = focusCtrl.interceptDismiss(panel: focusPanel, invoke: { deferredInvokes += 1 }, cancel: { deferredCancels += 1 })
    check(intercepted && focusPanel.resignKeyCount == 0 && releaseCalls >= 2 && remainingFocusSteals == 0,
          "docked close drains stolen key focus via releaser at t=0 without calling panel.resignKey()",
          "intercepted=\(intercepted) resign=\(focusPanel.resignKeyCount) releaseCalls=\(releaseCalls) rem=\(remainingFocusSteals)")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.55))
    check(deferredInvokes == 1 && deferredCancels == 0 && deactivateCalls >= 1,
          "docked close completes deferred dismiss and calls appDeactivator on endInvocation",
          "invokes=\(deferredInvokes) cancels=\(deferredCancels) deactivate=\(deactivateCalls)")

    // Mid-close re-invoke must resignKey once and NOT call makeKeyAndOrderFront inside prepareInvocation
    focusPanel.resignKeyCount = 0
    focusPanel.makeKeyOrderFrontCount = 0
    remainingFocusSteals = 1
    focusCtrl.willInvoke(panel: focusPanel, resetPosition: true)
    focusCtrl.didInvoke(panel: focusPanel)
    _ = focusCtrl.interceptDismiss(panel: focusPanel, invoke: {}, cancel: {})
    focusCtrl.willInvoke(panel: focusPanel, resetPosition: false)
    check(focusPanel.resignKeyCount == 1 && focusPanel.makeKeyOrderFrontCount == 0,
          "mid-close re-invoke calls resignKey once and avoids duplicate makeKeyAndOrderFront in prepareInvocation",
          "resign=\(focusPanel.resignKeyCount) mkof=\(focusPanel.makeKeyOrderFrontCount)")
    focusCtrl.handleDismiss(for: focusPanel)

    // Stale morphGeneration bump during .dismissed handoff while !isPanelActive must still flush deferred dismiss
    var staleInvokes = 0
    var staleCancels = 0
    var bumpedOnce = false
    focusCtrl.willInvoke(panel: focusPanel, resetPosition: true)
    focusCtrl.didInvoke(panel: focusPanel)
    focusDismissHook = {
        guard !bumpedOnce else { return }
        bumpedOnce = true
        focusCtrl.platterManager.cancelMorphToIdle(panel: focusPanel, dismissing: true)
    }
    _ = focusCtrl.interceptDismiss(panel: focusPanel, invoke: { staleInvokes += 1 }, cancel: { staleCancels += 1 })
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.55))
    focusDismissHook = nil
    check(bumpedOnce && staleInvokes == 1 && staleCancels == 0,
          "stale morphGeneration bump during dismiss handoff while inactive still flushes deferred dismiss",
          "bumped=\(bumpedOnce) invokes=\(staleInvokes) cancels=\(staleCancels)")
}

// 27.3 _NSTextCursorIntelligenceEffect parity tests (AppKit 0x18abc42a8..0x18abc4b14, SpotlightUIInternal 0x2b0c186d4)
do {
    let host = CALayer()
    host.bounds = CGRect(x: 0, y: 0, width: 2.0, height: 24.0)
    let effect = GGSpotlightCursorIntelligenceEffect(hostLayer: host)
    check(!effect.isEnabled && (host.sublayers ?? []).isEmpty,
          "27.3 cursor intelligence effect starts disabled with no sublayers")

    effect.setEnabled(true)
    let subs = host.sublayers ?? []
    check(effect.isEnabled && subs.count == 2 && subs[0] === effect.glowLayer && subs[1] === effect.gradientContainerLayer,
          "27.3 cursor intelligence effect inserts [glowLayer, gradientContainerLayer] at index 0",
          "count=\(subs.count)")

    let glow = effect.glowLayer
    let glowFilter = (glow.filters?.first as? NSObject)
    let glowFilterName = glowFilter?.value(forKey: "type") as? String ?? glowFilter?.value(forKey: "name") as? String
    let glowBlurRadius = (glowFilter?.value(forKey: "inputRadius") as? NSNumber)?.doubleValue ?? -1
    let glowComp = (glow.compositingFilter as? NSObject)
    let glowCompType = glowComp?.value(forKey: "type") as? String ?? glowComp?.value(forKey: "name") as? String
    check(approx(Double(glow.opacity), 0.5)
          && glowCompType == "plusL"
          && glowFilterName == "gaussianBlur"
          && approx(glowBlurRadius, 2.0)
          && approx(Double(glow.bounds.width), 4.0)
          && approx(Double(glow.bounds.height), 24.0)
          && approx(Double(glow.position.x), 1.0)
          && approx(Double(glow.position.y), 12.0)
          && approx(Double(glow.cornerRadius), 2.0),
          "27.3 cursor glowLayer matches opacity=0.5, plusL, gaussianBlur(2.0), bounds=(4,24), pos=(1,12), r=2.0",
          "op=\(glow.opacity) comp=\(glowCompType ?? "nil") blur=\(glowFilterName ?? "nil")(\(glowBlurRadius)) b=\(glow.bounds) p=\(glow.position) r=\(glow.cornerRadius)")

    let gradCont = effect.gradientContainerLayer
    let gradFilter = (gradCont.filters?.first as? NSObject)
    let gradFilterName = gradFilter?.value(forKey: "type") as? String ?? gradFilter?.value(forKey: "name") as? String
    let gradBlurRadius = (gradFilter?.value(forKey: "inputRadius") as? NSNumber)?.doubleValue ?? -1
    let gradComp = (gradCont.compositingFilter as? NSObject)
    let gradCompType = gradComp?.value(forKey: "type") as? String ?? gradComp?.value(forKey: "name") as? String
    let grad = effect.gradientLayer
    let locs = (grad.locations ?? []).map { $0.doubleValue }
    let cgColors = (grad.colors ?? []).map { $0 as! CGColor }
    func srgbMatches(_ cg: CGColor, _ r: Double, _ g: Double, _ b: Double, _ a: Double) -> Bool {
        guard let ns = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) else { return false }
        return approx(Double(ns.redComponent), r, eps: 1e-3)
            && approx(Double(ns.greenComponent), g, eps: 1e-3)
            && approx(Double(ns.blueComponent), b, eps: 1e-3)
            && approx(Double(ns.alphaComponent), a, eps: 1e-3)
    }
    let colorsOk = cgColors.count == 4
        && srgbMatches(cgColors[0], 1.0, 0.6, 0.2, 1.0)
        && srgbMatches(cgColors[1], 1.0, 0.85, 0.3, 1.0)
        && srgbMatches(cgColors[2], 0.3, 0.9, 0.9, 1.0)
        && srgbMatches(cgColors[3], 0.3, 0.5, 1.0, 1.0)
    let locsOk = locs.count == 4
        && approx(locs[0], 0.0) && approx(locs[1], 0.33) && approx(locs[2], 0.66) && approx(locs[3], 1.0)
    check(approx(Double(gradCont.opacity), 0.4, eps: 1e-3)
          && gradCompType == "plusLIgnoreAlpha"
          && gradFilterName == "gaussianBlur"
          && approx(gradBlurRadius, 5.0)
          && approx(Double(gradCont.bounds.width), 8.0)
          && approx(Double(gradCont.bounds.height), 24.0 * 1.13)
          && approx(Double(gradCont.position.x), 1.0)
          && approx(Double(gradCont.position.y), 12.0)
          && grad.superlayer === gradCont
          && approx(Double(grad.bounds.width), 8.0)
          && approx(Double(grad.bounds.height), 24.0 * 1.31)
          && approx(Double(grad.position.x), 4.0)
          && approx(Double(grad.position.y), 24.0 * 1.13 * 0.5)
          && approx(Double(grad.startPoint.x), 0.5) && approx(Double(grad.startPoint.y), 0.0)
          && approx(Double(grad.endPoint.x), 0.5) && approx(Double(grad.endPoint.y), 1.0)
          && colorsOk && locsOk,
          "27.3 cursor gradientContainerLayer & gradientLayer match opacity=0.4, plusLIgnoreAlpha, gaussianBlur(5.0), 4 sRGB stops, and 4x/1.13x/1.31x geometry",
          "op=\(gradCont.opacity) comp=\(gradCompType ?? "nil") blur=\(gradFilterName ?? "nil")(\(gradBlurRadius)) cb=\(gradCont.bounds) gb=\(grad.bounds) gp=\(grad.position) colors=\(colorsOk) locs=\(locs)")

    // Resize updates geometry via layoutIfNeeded
    host.bounds = CGRect(x: 0, y: 0, width: 2.0, height: 30.0)
    effect.layoutIfNeeded()
    check(approx(Double(glow.bounds.height), 30.0)
          && approx(Double(glow.position.y), 15.0)
          && approx(Double(gradCont.bounds.height), 30.0 * 1.13)
          && approx(Double(grad.bounds.height), 30.0 * 1.31)
          && approx(Double(grad.position.y), 30.0 * 1.13 * 0.5),
          "27.3 cursor intelligence effect layoutIfNeeded tracks hostLayer resize")

    effect.setEnabled(false)
    check(!effect.isEnabled && (host.sublayers ?? []).isEmpty,
          "27.3 cursor intelligence effect setEnabled(false) detaches glow and gradient sublayers")

    // Eligibility checks matching 27.3 SearchField.sub_2b0c186d4
    @objc(SPSpotlightPanel) class TestCursorPanel: NSPanel {}
    @objc(_TtC17SpotlightAppMacOS11SearchField) class TestCursorSearchField: NSSearchField {}
    @objc(_TtC17SpotlightAppMacOS22DeleteHandlingTextView) class TestCursorTextView: NSTextView {}
    @objc(_TtC17SpotlightAppMacOS22KeyboardAliasTextField) class TestAliasTextField: NSTextField {}

    let spWin = TestCursorPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 90), styleMask: [.borderless], backing: .buffered, defer: false)
    let spRoot = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 90))
    spWin.contentView = spRoot
    let sf = TestCursorSearchField(frame: NSRect(x: 16, y: 16, width: 400, height: 32))
    let tv = TestCursorTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 32))
    let ind = NSView(frame: NSRect(x: 0, y: 0, width: 2, height: 24))
    sf.addSubview(tv)
    tv.addSubview(ind)
    spRoot.addSubview(sf)

    check(GGSpotlightCursorIntelligenceEffect.shouldEnable(for: ind, origColor: NSColor.labelColor),
          "cursor intelligence enables inside SPSpotlightPanel SearchField/DeleteHandlingTextView with visible color")
    check(GGSpotlightCursorIntelligenceEffect.shouldEnable(for: ind, origColor: nil),
          "cursor intelligence enables when origColor is nil (default textInsertionPointColor)")
    check(!GGSpotlightCursorIntelligenceEffect.shouldEnable(for: ind, origColor: NSColor.clear),
          "cursor intelligence disables when origColor is clearColor (27.3 isCursorHidden)")

    let aliasField = TestAliasTextField(frame: NSRect(x: 16, y: 50, width: 120, height: 22))
    let aliasInd = NSView(frame: NSRect(x: 0, y: 0, width: 2, height: 18))
    aliasField.addSubview(aliasInd)
    spRoot.addSubview(aliasField)
    check(!GGSpotlightCursorIntelligenceEffect.shouldEnable(for: aliasInd, origColor: NSColor.labelColor),
          "cursor intelligence stays off for unrelated text fields inside SPSpotlightPanel")

    let otherWin = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
    let otherRoot = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
    otherWin.contentView = otherRoot
    let otherSF = TestCursorSearchField(frame: NSRect(x: 0, y: 0, width: 200, height: 32))
    let otherInd = NSView(frame: NSRect(x: 0, y: 0, width: 2, height: 24))
    otherSF.addSubview(otherInd)
    otherRoot.addSubview(otherSF)
    check(!GGSpotlightCursorIntelligenceEffect.shouldEnable(for: otherInd, origColor: NSColor.labelColor),
          "cursor intelligence stays off outside SPSpotlightPanel")
}

if failures == 0 {
    print("TOTAL: all passed")
    exit(0)
} else {
    print("TOTAL: \(failures) failed")
    exit(1)
}
