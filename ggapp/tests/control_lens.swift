// Permanent unit & live headless 26.6 regression tests for macOS 27.3 NSSwitch & NSSlider liquidLens (Sources/ControlLens.swift).
// Run via: zsh ggapp/tests/control-lens.sh
import AppKit
import QuartzCore

let ggTrace = false
enum GGFlexDriver { static let synthetic = true }
func ggLog(_ s: String) {}
func ggMakeSegmentLens() -> NSView? { nil }
func ggSegmentMaterialSupported() -> Bool { true }

var featureLogs: [(String, Bool, String)] = []
func ggFeatureLog(_ name: String, _ on: Bool, _ reason: String) {
    featureLogs.append((name, on, reason))
}

// Real runtime ObjC method encoding check (mirrors Loader.m ggCheckMethod).
func ggCheckMethod(_ feature: String, _ cls: String, _ sel: String, _ enc: String, _ cm: Bool) -> Bool {
    guard let c: AnyClass = NSClassFromString(cls) else {
        ggFeatureLog(feature, false, "missing class \(cls)")
        return false
    }
    let s = NSSelectorFromString(sel)
    guard let m = cm ? class_getClassMethod(c, s) : class_getInstanceMethod(c, s),
          let raw = method_getTypeEncoding(m) else {
        ggFeatureLog(feature, false, "missing method \(cls) \(sel)")
        return false
    }
    let actual = String(cString: raw)
    if actual == enc { return true }
    ggFeatureLog(feature, false, "\(cls) \(sel) expected \(enc), got \(actual)")
    return false
}

var bad = 0
func expect(_ cond: Bool, _ msg: String) {
    print(cond ? "OK  \(msg)" : "FAIL \(msg)")
    if !cond { bad += 1 }
}

func approx(_ a: Double, _ b: Double, tol: Double = 1e-4) -> Bool {
    abs(a - b) <= tol
}

func filterValue(_ root: CALayer, filterType: String, key: String) -> Any? {
    for case let f as NSObject in root.filters ?? [] {
        if (f.value(forKey: "type") as? String) == filterType {
            return f.value(forKey: key)
        }
    }
    for sub in root.sublayers ?? [] {
        if let v = filterValue(sub, filterType: filterType, key: key) { return v }
    }
    return nil
}

func displacementEffectHeight(_ root: CALayer) -> CGFloat? {
    let effSel = NSSelectorFromString("effect")
    if root.responds(to: effSel),
       let eff = root.value(forKey: "effect") as? NSObject,
       NSStringFromClass(type(of: eff)) == "CASDFGlassDisplacementEffect",
       let h = eff.value(forKey: "height") as? CGFloat {
        return h
    }
    for sub in root.sublayers ?? [] {
        if let h = displacementEffectHeight(sub) { return h }
    }
    return nil
}

func allGroupOpacityDisabled(_ root: CALayer) -> Bool {
    if root.allowsGroupOpacity { return false }
    for sub in root.sublayers ?? [] {
        if !allGroupOpacityDisabled(sub) { return false }
    }
    return true
}

final class CustomKnobSliderCell: NSSliderCell {
    override func drawKnob(_ knobRect: NSRect) {
        NSColor.red.setFill()
        knobRect.fill()
    }
}

// MARK: - 1. Pure V2 Optics Formula Tests (26C5047e ControlClearSpec vs ControlSliderRecipe)

@main struct ControlLensTests {
static func main() {

do {
    let sw = GGControlLensOptics.parameters(for: .switchControl, minimumDistance: 31, isDark: false)
    expect(sw.blurRadius == 0 && sw.faceWhite == 1 && sw.faceBlack == 0 && sw.faceSaturation == 1,
           "switch V2 optics: blur=0 and identity face matrix")
    expect(approx(Double(sw.innerRefractionHeight), 3.1) && approx(Double(sw.innerRefractionAmount), -4.65),
           "switch V2 optics: innerRefraction height=0.10*D (3.1), amount=-0.15*D (-4.65)")
    expect(approx(Double(sw.displacementHeight), 4.96) && approx(Double(sw.displacementAmount), -6.2),
           "switch V2 optics: displacement height=0.16*D (4.96), amount=-0.20*D (-6.2)")
    expect(approx(Double(sw.aberrationAmount), 31.0 / 19.0) && sw.ringShadowOpacity == nil,
           "switch V2 optics: aberration=D/19 and ringShadowOpacity=nil")
    let swClamp = GGControlLensOptics.parameters(for: .switchControl, minimumDistance: 250, isDark: false)
    expect(swClamp.innerRefractionHeight == 20, "switch V2 optics: innerRefractionHeight clamps at 20 pt")

    let slLight = GGControlLensOptics.parameters(for: .linearSlider, minimumDistance: 20, isDark: false)
    let slDark = GGControlLensOptics.parameters(for: .linearSlider, minimumDistance: 20, isDark: true)
    expect(slLight.blurRadius == 0 && slLight.faceWhite == 1 && slLight.faceBlack == 0 && slLight.faceSaturation == 1,
           "slider V2 optics: blur=0 and identity face matrix")
    expect(approx(Double(slLight.innerRefractionHeight), 3.6) && approx(Double(slLight.innerRefractionAmount), -6.0),
           "slider V2 optics: boosted innerRefraction height=0.18*D (3.6), amount=-0.30*D (-6.0)")
    expect(slLight.displacementHeight == 0 && slLight.displacementAmount == 0 && slLight.aberrationAmount == 0,
           "slider V2 optics: zero displacement and zero chromatic aberration")
    expect(slLight.ringShadowOpacity == 0.15 && slDark.ringShadowOpacity == 0.40,
           "slider V2 optics: ringShadowOpacity 0.15 Light / 0.40 Dark")
    let slClamp = GGControlLensOptics.parameters(for: .linearSlider, minimumDistance: 200, isDark: false)
    expect(slClamp.innerRefractionHeight == 20, "slider V2 optics: innerRefractionHeight clamps at 20 pt")
}

// MARK: - 2. Pure Physics Tests (GGControlLensPhysics built on GGSegmentFlex)

do {
    // Horizontal fast drag stretches X, compresses Y, drifts, and settles cleanly to identity.
    var p = GGControlLensPhysics()
    let sz = CGSize(width: 25, height: 20)
    p.begin(center: CGPoint(x: 20, y: 14), size: sz, reduceMotion: false)
    var peakScaleX = 1.0, minScaleY = 1.0, peakDriftX = 0.0
    for i in 1...18 {
        p.update(center: CGPoint(x: 20 + Double(i) * 10, y: 14), size: sz)
        _ = p.step(dt: 1.0 / 120.0, reduceMotion: false)
        peakScaleX = max(peakScaleX, p.scaleX)
        minScaleY = min(minScaleY, p.scaleY)
        peakDriftX = max(peakDriftX, abs(p.driftX))
    }
    expect(peakScaleX > 1.01 && peakScaleX <= 1.15 && minScaleY < 0.995 && minScaleY >= 0.75 && peakDriftX > 0.05,
           "horizontal drag triggers bounded liquidLens stretch & drift (sx=\(peakScaleX), sy=\(minScaleY), dx=\(peakDriftX))")
    p.end()
    var settled = false
    for _ in 0..<400 {
        if p.step(dt: 1.0 / 120.0, reduceMotion: false) { settled = true; break }
    }
    let id = p.layerTransform(bounds: CGRect(x: 0, y: 0, width: 25, height: 20), anchorPoint: CGPoint(x: 0.5, y: 0.5))
    expect(settled && !p.active && CATransform3DIsIdentity(id),
           "horizontal drag settles cleanly to CATransform3DIdentity (settled=\(settled))")

    // Vertical drag stretches Y and compresses X.
    var pv = GGControlLensPhysics()
    let vsz = CGSize(width: 20, height: 25)
    pv.begin(center: CGPoint(x: 14, y: 20), size: vsz, reduceMotion: false)
    var peakScaleY = 1.0, minScaleX = 1.0
    for i in 1...18 {
        pv.update(center: CGPoint(x: 14, y: 20 + Double(i) * 10), size: vsz)
        _ = pv.step(dt: 1.0 / 120.0, reduceMotion: false)
        peakScaleY = max(peakScaleY, pv.scaleY)
        minScaleX = min(minScaleX, pv.scaleX)
    }
    expect(peakScaleY > 1.01 && peakScaleY <= 1.15 && minScaleX < 0.995 && minScaleX >= 0.75,
           "vertical drag triggers bounded vertical liquidLens stretch (sx=\(minScaleX), sy=\(peakScaleY))")

    // Reduce Motion disables stretch/drift completely and stays at identity.
    var prm = GGControlLensPhysics()
    prm.begin(center: CGPoint(x: 20, y: 14), size: sz, reduceMotion: true)
    prm.update(center: CGPoint(x: 150, y: 14), size: sz)
    let rmSettled = prm.step(dt: 1.0 / 60.0, reduceMotion: true)
    let rmT = prm.layerTransform(bounds: CGRect(x: 0, y: 0, width: 25, height: 20), anchorPoint: CGPoint(x: 0.5, y: 0.5))
    expect(rmSettled && !prm.active && prm.scaleX == 1 && prm.scaleY == 1 && CATransform3DIsIdentity(rmT),
           "reduceMotion disables liquidLens stretch and keeps CATransform3DIdentity")
}

// MARK: - 3. Live 26.6 Headless AppKit Integration Tests

_ = NSApplication.shared
ggControlLensInstall()
expect(featureLogs.contains { $0.0 == "controlLens" && $0.1 == true },
       "ggControlLensInstall passes all 14 live 26.6 ObjC encoding checks (logs=\(featureLogs))")

let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260),
                   styleMask: [.titled], backing: .buffered, defer: false)
let content = win.contentView!

// 3a. Live NSSwitch: programmatic state change does NOT trigger tracking; highlighted lift gets V2 ControlClearSpec.
do {
    let sw = NSSwitch()
    sw.state = .on
    sw.sizeToFit()
    content.addSubview(sw)
    sw.layoutSubtreeIfNeeded()

    let beforeCount = GGControlLensDriver.shared.switchTrackCount
    sw.state = .off
    sw.state = .on
    expect(GGControlLensDriver.shared.switchTrackCount == beforeCount,
           "programmatic NSSwitch.state change does not trigger tracking hook")
    expect(GGControlLensDriver.shared.isEligibleSwitch(sw),
           "live 26.6 NSSwitch is eligible (Aquaduck + LiftPortalView present)")

    // Lift NSSwitch knob to materialize 26.6 V1 SwiftUI.SDFLayer.
    sw.isHighlighted = true
    sw.needsLayout = true
    sw.layoutSubtreeIfNeeded()
    guard let root = ggFindLiftPortalLayer(in: sw) else {
        expect(false, "live NSSwitch exposes LiftPortalView layer")
        fatalError()
    }
    let preBlur = (filterValue(root, filterType: "glassBackground", key: "inputBlurRadius") as? NSNumber)?.doubleValue ?? -1
    expect(preBlur > 0, "live 26.6 NSSwitch initially renders V1 frosted glass (inputBlurRadius=\(preBlur))")

    // Reduce Transparency must skip clear-glass override cleanly.
    let rtSkipped = GGControlLensOptics.apply(to: root, kind: .switchControl, isDark: false, reduceTransparency: true)
    let afterRTBlur = (filterValue(root, filterType: "glassBackground", key: "inputBlurRadius") as? NSNumber)?.doubleValue ?? -1
    expect(!rtSkipped && approx(afterRTBlur, preBlur),
           "reduceTransparency=true skips V2 clear-glass override (blur preserved=\(afterRTBlur))")

    // Apply V2 ControlClearSpec optics in-place.
    let applied = GGControlLensOptics.apply(to: root, kind: .switchControl, isDark: false, reduceTransparency: false)
    let elem = GGControlLensOptics.findElementLayer(in: root)
    let d = Double(min(elem?.bounds.width ?? 0, elem?.bounds.height ?? 0))
    let blur = (filterValue(root, filterType: "glassBackground", key: "inputBlurRadius") as? NSNumber)?.doubleValue ?? -1
    let white = (filterValue(root, filterType: "glassBackground", key: "inputFaceColorMatrixWhite") as? NSNumber)?.doubleValue ?? -1
    let black = (filterValue(root, filterType: "glassBackground", key: "inputFaceColorMatrixBlack") as? NSNumber)?.doubleValue ?? -1
    let inA = (filterValue(root, filterType: "glassBackground", key: "inputInnerRefractionAmount") as? NSNumber)?.doubleValue ?? 0
    let inH = (filterValue(root, filterType: "glassBackground", key: "inputInnerRefractionHeight") as? NSNumber)?.doubleValue ?? 0
    let dmA = (filterValue(root, filterType: "displacementMap", key: "inputAmount") as? NSNumber)?.doubleValue ?? 0
    let dispH = Double(displacementEffectHeight(root) ?? -1)
    let ab = (filterValue(root, filterType: "glassForeground", key: "inputAberrationAmount") as? NSNumber)?.doubleValue ?? -1
    expect(applied && d > 0 && blur == 0 && white == 1 && black == 0,
           "live NSSwitch V2 optics applied: blur=0, White=1, Black=0 (d=\(d))")
    expect(approx(inA, -0.15 * d) && approx(inH, min(0.10 * d, 20)) && approx(dmA, -0.20 * d) && approx(dispH, 0.16 * d) && approx(ab, d / 19.0),
           "live NSSwitch V2 refraction/displacement/aberration match 27.3 ControlClearSpec (inA=\(inA), inH=\(inH), dmA=\(dmA), dispH=\(dispH), ab=\(ab))")
    expect(allGroupOpacityDisabled(root), "live NSSwitch sets allowsGroupOpacity=false across SDFLayer tree")

    // Verify controller tracking hook + clean identity reset on finishImmediately.
    let ctrl = GGControlLensDriver.shared.controller(for: sw, kind: .switchControl)
    ctrl.beginTracking(at: NSPoint(x: 10, y: 12), reduceMotion: false, reduceTransparency: false)
    ctrl.continueTracking(to: NSPoint(x: 45, y: 12), reduceTransparency: false)
    ctrl.stopTracking(at: NSPoint(x: 45, y: 12), reduceTransparency: false)
    ctrl.finishImmediately()
    expect(CATransform3DIsIdentity(root.transform), "NSSwitch controller finishImmediately restores CATransform3DIdentity")

    sw.removeFromSuperview()
}

// 3b. Live linear NSSlider (horizontal + tick marks + vertical): V2 ControlSliderRecipe optics & tracking.
do {
    let sl = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    sl.frame = NSRect(x: 20, y: 80, width: 200, height: 28)
    content.addSubview(sl)
    sl.layoutSubtreeIfNeeded()
    let cell = sl.cell as! NSSliderCell

    let beforeSliderCount = GGControlLensDriver.shared.sliderTrackCount
    sl.doubleValue = 0.75
    sl.doubleValue = 0.5
    expect(GGControlLensDriver.shared.sliderTrackCount == beforeSliderCount,
           "programmatic NSSlider.doubleValue change does not trigger tracking hook")
    expect(GGControlLensDriver.shared.isEligibleLinearSlider(cell, in: sl) === sl,
           "live 26.6 linear NSSlider is eligible")

    let kr = cell.knobRect(flipped: sl.isFlipped)
    let pt = NSPoint(x: kr.midX, y: kr.midY)
    cell.highlight(true, withFrame: sl.bounds, in: sl)
    _ = cell.startTracking(at: pt, in: sl)
    _ = cell.continueTracking(last: pt, current: NSPoint(x: pt.x + 20, y: pt.y), in: sl)
    sl.needsLayout = true
    sl.layoutSubtreeIfNeeded()
    CATransaction.flush()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
    sl.layoutSubtreeIfNeeded()

    expect(GGControlLensDriver.shared.sliderTrackCount == beforeSliderCount + 1,
           "live linear NSSlider startTracking triggers GGControlLensDriver hook")
    if let root = ggFindLiftPortalLayer(in: sl) {
        let appliedLight = GGControlLensOptics.apply(to: root, kind: .linearSlider, isDark: false, reduceTransparency: false)
        let elem = GGControlLensOptics.findElementLayer(in: root)
        let d = Double(min(elem?.bounds.width ?? 0, elem?.bounds.height ?? 0))
        let blur = (filterValue(root, filterType: "glassBackground", key: "inputBlurRadius") as? NSNumber)?.doubleValue ?? -1
        let white = (filterValue(root, filterType: "glassBackground", key: "inputFaceColorMatrixWhite") as? NSNumber)?.doubleValue ?? -1
        let inA = (filterValue(root, filterType: "glassBackground", key: "inputInnerRefractionAmount") as? NSNumber)?.doubleValue ?? 0
        let inH = (filterValue(root, filterType: "glassBackground", key: "inputInnerRefractionHeight") as? NSNumber)?.doubleValue ?? 0
        let shOpL = (filterValue(root, filterType: "glassBackground", key: "inputShadowOpacity") as? NSNumber)?.doubleValue ?? -1
        let dmA = (filterValue(root, filterType: "displacementMap", key: "inputAmount") as? NSNumber)?.doubleValue ?? -1
        let dispH = Double(displacementEffectHeight(root) ?? -1)
        let ab = (filterValue(root, filterType: "glassForeground", key: "inputAberrationAmount") as? NSNumber)?.doubleValue ?? -1
        expect(appliedLight && d > 0 && blur == 0 && white == 1,
               "live linear NSSlider V2 optics applied: blur=0, White=1 (d=\(d))")
        expect(approx(inA, -0.30 * d) && approx(inH, min(0.18 * d, 20)) && dmA == 0 && dispH == 0 && ab == 0 && approx(shOpL, 0.15),
               "live linear NSSlider matches 27.3 ControlSliderRecipe Light (inA=\(inA), inH=\(inH), dmA=\(dmA), dispH=\(dispH), ab=\(ab), shOp=\(shOpL))")

        _ = GGControlLensOptics.apply(to: root, kind: .linearSlider, isDark: true, reduceTransparency: false)
        let shOpD = (filterValue(root, filterType: "glassBackground", key: "inputShadowOpacity") as? NSNumber)?.doubleValue ?? -1
        expect(approx(shOpD, 0.40), "live linear NSSlider Dark sets ringShadow inputShadowOpacity=0.40 (got \(shOpD))")
    } else {
        expect(false, "live linear NSSlider exposes LiftPortalView layer")
    }
    cell.stopTracking(last: pt, current: pt, in: sl, mouseIsUp: true)
    cell.highlight(false, withFrame: sl.bounds, in: sl)
    GGControlLensDriver.shared.existingController(for: sl)?.finishImmediately()
    sl.removeFromSuperview()

    // Tick-mark linear slider & vertical linear slider eligibility.
    let slTicks = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    slTicks.numberOfTickMarks = 5
    slTicks.allowsTickMarkValuesOnly = true
    slTicks.frame = NSRect(x: 20, y: 120, width: 200, height: 28)
    content.addSubview(slTicks)
    slTicks.layoutSubtreeIfNeeded()
    expect(GGControlLensDriver.shared.isEligibleLinearSlider(slTicks.cell as! NSSliderCell, in: slTicks) === slTicks,
           "linear NSSlider with tick marks & allowsTickMarkValuesOnly is eligible")
    slTicks.removeFromSuperview()

    let slVert = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    slVert.isVertical = true
    slVert.frame = NSRect(x: 260, y: 20, width: 28, height: 180)
    content.addSubview(slVert)
    slVert.layoutSubtreeIfNeeded()
    expect(GGControlLensDriver.shared.isEligibleLinearSlider(slVert.cell as! NSSliderCell, in: slVert) === slVert,
           "vertical linear NSSlider is eligible")
    slVert.removeFromSuperview()
}

// 3c. Circular NSSlider ([NOT ON 27.3]) and custom-drawn NSSliderCell MUST be skipped cleanly.
do {
    let circ = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    circ.sliderType = .circular
    circ.sizeToFit()
    content.addSubview(circ)
    circ.layoutSubtreeIfNeeded()
    let cCell = circ.cell as! NSSliderCell
    let tracksBefore = GGControlLensDriver.shared.sliderTrackCount
    let skipsBefore = GGControlLensDriver.shared.skippedSliderCount
    expect(GGControlLensDriver.shared.isEligibleLinearSlider(cCell, in: circ) == nil && ggFindLiftPortalView(in: circ) == nil,
           "circular NSSlider is ineligible and has no LiftPortalView")
    _ = cCell.startTracking(at: NSPoint(x: circ.bounds.midX, y: circ.bounds.midY), in: circ)
    cCell.stopTracking(last: .zero, current: .zero, in: circ, mouseIsUp: true)
    expect(GGControlLensDriver.shared.sliderTrackCount == tracksBefore && GGControlLensDriver.shared.skippedSliderCount == skipsBefore + 1,
           "circular NSSlider tracking is skipped cleanly without attaching controller")
    circ.removeFromSuperview()

    let custom = NSSlider(frame: NSRect(x: 20, y: 160, width: 200, height: 28))
    let customCell = CustomKnobSliderCell()
    customCell.minValue = 0; customCell.maxValue = 1; customCell.doubleValue = 0.5
    custom.cell = customCell
    content.addSubview(custom)
    custom.layoutSubtreeIfNeeded()
    let tracksBefore2 = GGControlLensDriver.shared.sliderTrackCount
    let skipsBefore2 = GGControlLensDriver.shared.skippedSliderCount
    expect(GGControlLensDriver.shared.isEligibleLinearSlider(customCell, in: custom) == nil,
           "custom-drawn NSSliderCell subclass (_hasCustomDrawKnob) is ineligible")
    let ckr = customCell.knobRect(flipped: custom.isFlipped)
    _ = customCell.startTracking(at: NSPoint(x: ckr.midX, y: ckr.midY), in: custom)
    customCell.stopTracking(last: .zero, current: .zero, in: custom, mouseIsUp: true)
    expect(GGControlLensDriver.shared.sliderTrackCount == tracksBefore2 && GGControlLensDriver.shared.skippedSliderCount == skipsBefore2 + 1,
           "custom-drawn NSSliderCell tracking is skipped cleanly")
    custom.removeFromSuperview()
}

print(bad == 0 ? "TOTAL: all passed" : "TOTAL: \(bad) failed")
exit(bad == 0 ? 0 : 1)
}
}
