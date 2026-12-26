// Unit checks for macOS 27.3 traffic light parity (Sources/WindowControl.swift):
// exact 27.3 sRGB colors, increasedContrast gradients/white glyph/Oklab border,
// GGWCFlex lift/stretch/drift math, disabled/size guards, and zoom glyph selection.
import AppKit
import SwiftUI

let ggTrace = false
func ggLog(_ s: String) {}
func ggFeatureLog(_ name: String, _ on: Bool, _ reason: String) {}
var stubCatalyst = false
@_cdecl("gg_wc_hook") func gg_wc_hook() -> Bool { false }
@_cdecl("gg_wc_spi_check") func gg_wc_spi_check() -> Bool { false }
@_cdecl("gg_wc_use_catalyst") func gg_wc_use_catalyst() -> Bool { stubCatalyst }

var fail = 0
func check(_ ok: Bool, _ name: String) {
    print("\(ok ? "OK " : "FAIL") \(name)")
    if !ok { fail = 1 }
}
func near(_ a: Float, _ b: Double, _ eps: Double = 0.001) -> Bool { abs(Double(a) - b) < eps }
func nearC(_ c: Color.Resolved, _ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Bool {
    near(c.red, r) && near(c.green, g) && near(c.blue, b) && near(c.opacity, a)
}

// 1. Exact 27.3 normal & increasedContrast gradients (DesignLibrary 0x196143bfc, 0x196143e9c, 0x196144758).
let closeDark = GGWCColors(variant: .close, isDark: true, isDimmed: false, isGraphite: false)
check(nearC(closeDark.fill, 1.0, 0.063, 0.0), "27.3 close fill exact sRGB")
check(nearC(closeDark.gradient.0, 0.9804, 0.4157, 0.3804) && nearC(closeDark.gradient.1, 0.9373, 0.4118, 0.3843), "27.3 close dark gradient")

let closeICLight = GGWCColors(variant: .close, isDark: false, isDimmed: false, isGraphite: false, increasedContrast: true)
check(nearC(closeICLight.gradient.0, 0.7, 0.2349, 0.203, 1) && nearC(closeICLight.gradient.1, 0.77, 0.2872, 0.2541, 0.8), "27.3 close increasedContrast light gradient")

let closeICDark = GGWCColors(variant: .close, isDark: true, isDimmed: false, isGraphite: false, increasedContrast: true)
check(nearC(closeICDark.gradient.0, 0.78, 0.3307, 0.3026, 1) && nearC(closeICDark.gradient.1, 0.82, 0.3603, 0.3362, 1), "27.3 close increasedContrast dark gradient")

let minICLight = GGWCColors(variant: .minimize, isDark: false, isDimmed: false, isGraphite: false, increasedContrast: true)
check(nearC(minICLight.gradient.0, 0.72, 0.468, 0, 0.92) && nearC(minICLight.gradient.1, 0.82, 0.6287, 0, 0.92), "27.3 minimize increasedContrast light gradient")

let zoomICDark = GGWCColors(variant: .zoom, isDark: true, isDimmed: false, isGraphite: false, increasedContrast: true)
check(nearC(zoomICDark.gradient.0, 0.2328, 0.54, 0.1559, 1) && nearC(zoomICDark.gradient.1, 0.2386, 0.57, 0.1781, 1), "27.3 zoom increasedContrast dark gradient")

let graphICLight = GGWCColors(variant: .close, isDark: false, isDimmed: false, isGraphite: true, increasedContrast: true)
check(nearC(graphICLight.gradient.0, 0.673, 0.6762, 0.68, 1) && nearC(graphICLight.gradient.1, 0.693, 0.6961, 0.7, 1), "27.3 graphite increasedContrast light gradient")

let graphICDark = GGWCColors(variant: .close, isDark: true, isDimmed: false, isGraphite: true, increasedContrast: true)
check(nearC(graphICDark.gradient.0, 0.871, 0.875, 0.88, 0.58) && nearC(graphICDark.gradient.1, 0.871, 0.875, 0.88, 0.52), "27.3 graphite increasedContrast dark falls back to normal graphite dark")

// 2. Increased contrast glyph is white even when dimmed (0x196142d54).
let dimmedIC = GGWCColors(variant: .close, isDark: false, isDimmed: true, isGraphite: false, increasedContrast: true)
check(dimmedIC.glyph == .white, "27.3 increasedContrast glyph is white before dimmed check")

// 3. Perceptual 50% Oklab border mix (0x19614222c): darker than fill in light, lighter than fill in dark.
let bLight = closeICLight.border
let bDark = closeICDark.border
check(bLight.red < closeICLight.fill.red && bLight.red > 0.2, "27.3 showBorders light mixes fill toward black perceptually")
check(bDark.green > closeICDark.fill.green && bDark.blue > closeICDark.fill.blue, "27.3 showBorders dark mixes fill toward white perceptually")

// 4. 27.3 GGWCFlex math (SwiftUICore 0x190b35b4c, D = 3825.649).
let liftOnly = GGWCFlex(size: 14, drag: GGWCDrag())
check(abs(liftOnly.sx - 16.0 / 14.0) < 1e-6 && abs(liftOnly.sy - 16.0 / 14.0) < 1e-6 && liftOnly.dx == 0 && liftOnly.dy == 0, "27.3 lift is (14+2)/14 with zero drift")

let dragRight = GGWCFlex(size: 14, drag: GGWCDrag(t: CGSize(width: 300, height: 0), b: CGSize(width: 7, height: 0)))
let expectedK = (300.0 - 7.0) / 3825.649 + 7.0 / (4.0 * 3825.649)
check(abs(dragRight.sx - (16.0 / 14.0 + expectedK)) < 1e-6 && abs(dragRight.sy - (16.0 / 14.0 - expectedK)) < 1e-6
      && abs(dragRight.dx - expectedK * 14.0) < 1e-6 && dragRight.dy == 0, "27.3 horizontal drag stretch/shrink/drift")

// Press and release before the first display callback. Advancing only the new target loses this click.
var motion = GGWCMotion()
motion.set(liftOnly, at: 10)
motion.set(GGWCFlex(), at: 10.016)
let released = motion.value.sx
check(released > 1 && released < 1.01, "16 ms press contributes motion without forcing a full lift")
motion.advance(to: 10.080)
check(motion.value.sx > released && motion.value.sx < 1.04 && motion.value.sy == motion.value.sx,
      "short press keeps expanding after release, even before the first frame")
let beforeRepress = motion.value
motion.set(dragRight, at: 10.080)
check(motion.value == beforeRepress, "repressing does not snap to the new target")
motion.advance(to: 10.180)
check(motion.value.dx > 0 && motion.value.sx > motion.value.sy && motion.value.dy == 0,
      "drag drives independent stretch and drift axes")
motion.set(GGWCFlex(), at: 10.180)
motion.advance(to: 10.450)
check(motion.value.sx < 1, "release rebounds below the resting scale")
motion.advance(to: 11.400)
check(motion.settled && motion.value == GGWCFlex(), "all axes return to exact identity and stop")
motion.set(liftOnly, at: 12)
motion.set(GGWCFlex(), at: 12)
check(motion.settled && motion.value == GGWCFlex(), "zero elapsed time does not create a synthetic pulse")

// 5. Disabled state guard & zoomKind / edited glyph selection.
let m = GGWCModel()
m.state = 1
m.drag = GGWCDrag()
let vDisabled = GGWindowControl(model: m)
check(!vDisabled.pressed && vDisabled.dimmed, "disabled traffic light (state 1) never enters pressed/flex state")

let host = ggWCMake() as! GGWCHost
ggWCUpdate(host, 27, false, false, 4, true, 0)
check(host.model.glyph == "WindowControls/Zoom", "zoomKind 0 selects Zoom (+) glyph (Option-key mode)")
ggWCUpdate(host, 27, false, false, 4, true, 1)
check(host.model.glyph == "WindowControls/FullScreenEnter", "zoomKind 1 selects FullScreenEnter glyph")
ggWCUpdate(host, 25, true, false, 4, true, 0)
check(host.model.glyph == "WindowControls/CloseUnsaved", "close edited selects CloseUnsaved glyph")

// 6. Catalyst QuartzCore renderer fallback (no NSHostingView): creation, visuals, drag/disabled guard, hitTest.
stubCatalyst = true
let catView = ggWCMake()
check(catView is GGWCCatalystHost, "Catalyst mode returns GGWCCatalystHost instead of NSHostingView")
let cat = catView as! GGWCCatalystHost
cat.frame = NSRect(x: 0, y: 0, width: 14, height: 14)
cat.appearance = NSAppearance(named: .aqua)
ggWCUpdate(cat, 25, false, false, 0, true, 1)
check(cat.hitTest(NSPoint(x: 7, y: 7)) == nil, "Catalyst host hitTest returns nil")
check(cat.glyphLayer.opacity == 0, "Catalyst host hides glyph in normal state 0")
ggWCUpdate(cat, 25, false, false, 4, true, 1)
check(cat.glyphLayer.opacity == 1 && cat.glyphLayer.contents != nil, "Catalyst host shows tinted glyph on rollover state 4")
check((cat.glyphLayer.compositingFilter as? String) == "plusD", "Catalyst host uses plusD glyph blend in normal contrast")
ggWCUpdate(cat, 25, false, true, 4, true, 1)
check(cat.content.opacity == 0, "Catalyst host hides content when obscured")
ggWCUpdate(cat, 25, false, false, 0, true, 1)
ggWCDrag(cat, NSPoint(x: 7, y: 7), 0)
ggWCDrag(cat, NSPoint(x: 307, y: 7), 1)
let xf = cat.content.transform
check(abs(xf.m11 - (16.0 / 14.0 + expectedK)) < 1e-5 && abs(xf.m22 - (16.0 / 14.0 - expectedK)) < 1e-5
      && abs(xf.m41 - expectedK * 14.0) < 1e-5 && abs(xf.m42) < 1e-5, "Catalyst host applies exact 27.3 FlexInteraction transform")
ggWCDrag(cat, .zero, 2)
check(CATransform3DEqualToTransform(cat.content.transform, CATransform3DIdentity), "Catalyst host resets transform on drag end")
ggWCUpdate(cat, 25, false, false, 1, true, 1)
ggWCDrag(cat, NSPoint(x: 7, y: 7), 0)
check(CATransform3DEqualToTransform(cat.content.transform, CATransform3DIdentity), "Catalyst host ignores drag flex when disabled (state 1)")
ggWCDrag(cat, .zero, 2)

exit(Int32(fail))
