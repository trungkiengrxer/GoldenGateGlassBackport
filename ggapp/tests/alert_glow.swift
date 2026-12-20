// Regression tests for 27.3 Glass Alert LittleGlow (Sources/AlertGlow.swift).
// Built and launched as a real .app bundle with DYLD_INSERT_LIBRARIES=GGApp.dylib by tests/alert-glow.sh.
import AppKit
import Darwin

var bad = 0
func expect(_ cond: Bool, _ msg: String) {
    print(cond ? "OK  \(msg)" : "FAIL \(msg)")
    if !cond { bad += 1 }
}

typealias DebugFn = @convention(c) () -> UnsafePointer<CChar>
typealias EventFn = @convention(c) (NSEvent) -> Void
typealias OverrideFn = @convention(c) (Int32, Int32) -> Void
typealias StepFn = @convention(c) (Double) -> Void

func sym<T>(_ name: String, as type: T.Type) -> T? {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
    return unsafeBitCast(p, to: T.self)
}

func debugDict() -> [String: Double] {
    guard let fn = sym("gg_alert_glow_debug", as: DebugFn.self) else { return [:] }
    let s = String(cString: fn())
    guard let data = s.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    var out: [String: Double] = [:]
    for (k, v) in obj {
        if let d = v as? Double { out[k] = d }
        else if let i = v as? Int { out[k] = Double(i) }
    }
    return out
}

func sendGlowEvent(_ type: NSEvent.EventType, in window: NSWindow, at pt: NSPoint) {
    guard let fn = sym("gg_alert_glow_event", as: EventFn.self) else { return }
    let ev: NSEvent?
    if type == .mouseExited {
        ev = NSEvent.enterExitEvent(with: .mouseExited, location: pt, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil,
                                    eventNumber: 0, trackingNumber: 0, userData: nil)
    } else {
        ev = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber, context: nil,
                                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
    }
    if let ev { fn(ev) }
}

func setOverrides(reduceTransparency: Int32, syntheticActive: Int32) {
    sym("gg_alert_glow_set_test_overrides", as: OverrideFn.self)?(reduceTransparency, syntheticActive)
}

func stepGlow(for seconds: Double) {
    guard let fn = sym("gg_alert_glow_step_for_test", as: StepFn.self) else { return }
    var t = 0.0
    while t < seconds - 1e-9 {
        fn(1.0 / 120.0)
        t += 1.0 / 120.0
    }
}

func findGlowViews(in window: NSWindow) -> [NSView] {
    guard let root = window.contentView?.superview else { return [] }
    var found: [NSView] = []
    func walk(_ v: NSView) {
        if NSStringFromClass(type(of: v)).contains("GGAlertGlowView") { found.append(v) }
        for s in v.subviews { walk(s) }
    }
    walk(root)
    return found
}

func findGlassView(in window: NSWindow) -> NSGlassEffectView? {
    window.contentView?.superview?.subviews.compactMap { $0 as? NSGlassEffectView }.first
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let expectOff = ProcessInfo.processInfo.environment["ALERT_GLOW_OFF"] != nil

if expectOff {
    let alert = NSAlert()
    alert.messageText = "Disabled Check"
    alert.addButton(withTitle: "OK")
    alert.layout()
    alert.window.orderFront(nil)
    expect(findGlowViews(in: alert.window).isEmpty, "disabled/ABI-fail mode attaches no GGAlertGlowView on modal alert")
    alert.window.close()
    print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
    exit(bad == 0 ? 0 : 1)
}

// 1. Modal _NSAlertPanel attachment, cornerRadius 26, hitTest nil, inactive guard, active 5% LittleGlow, cleanup.
setOverrides(reduceTransparency: 0, syntheticActive: 0)
let modal = NSAlert()
modal.messageText = "Modal Alert Glow Test"
modal.informativeText = "Testing 27.3 alert LittleGlow."
modal.addButton(withTitle: "OK")
modal.addButton(withTitle: "Cancel")
modal.layout()
modal.window.orderFront(nil)

let modalGlass = findGlassView(in: modal.window)
expect(modalGlass != nil && modalGlass?.style == .regular, "26.6 modal _NSAlertPanel has native regular NSGlassView (style == 0)")
let modalGlows = findGlowViews(in: modal.window)
expect(modalGlows.count == 1 && modalGlows[0].superview === modalGlass, "modal alert attaches exactly one GGAlertGlowView inside NSGlassView")
expect(modalGlows.first?.hitTest(NSPoint(x: 40, y: 40)) == nil, "GGAlertGlowView is pass-through (hitTest == nil)")
var d = debugDict()
expect(d["attached"] == 1 && d["monitorActive"] == 1 && abs((d["cornerRadius"] ?? 0) - 26.0) < 0.01,
       "modal alert tracking active with 26.0 pt cornerRadius (got \(d))")

// Inactive window guard: mouseDown while inactive must NOT glow.
let center = NSPoint(x: modal.window.frame.width * 0.5, y: modal.window.frame.height * 0.5)
sendGlowEvent(.leftMouseDown, in: modal.window, at: center)
stepGlow(for: 0.4)
d = debugDict()
expect(d["active"] == 0 && (d["little"] ?? -1) == 0 && (d["big"] ?? -1) == 0,
       "inactive alert window stays dark on mouseDown (got \(d))")

// Active window: press rises LittleGlow to 0.05, BigGlow stays 0, no scale transform.
setOverrides(reduceTransparency: 0, syntheticActive: 1)
sendGlowEvent(.leftMouseDown, in: modal.window, at: center)
stepGlow(for: 0.5)
d = debugDict()
expect(d["active"] == 1 && abs((d["little"] ?? 0) - 0.05) < 0.005 && (d["big"] ?? -1) == 0,
       "active alert press drives LittleGlow to 0.05 and BigGlow 0 (got \(d))")
if let layer = modalGlows.first?.layer {
    expect(CATransform3DEqualToTransform(layer.transform, CATransform3DIdentity)
           && CATransform3DEqualToTransform(layer.sublayerTransform, CATransform3DIdentity),
           "alert glow applies zero flex/scale growth")
}

// Drag past 25 pt dissipation halves LittleGlow to 0.025.
sendGlowEvent(.leftMouseDragged, in: modal.window, at: NSPoint(x: center.x + 35, y: center.y))
stepGlow(for: 2.0)
d = debugDict()
expect(abs((d["little"] ?? 0) - 0.025) < 0.004 && (d["big"] ?? -1) == 0,
       "drag past 25 pt halves LittleGlow to 0.025 (got \(d))")

// mouseExited releases and fades out cleanly.
sendGlowEvent(.mouseExited, in: modal.window, at: NSPoint(x: -10, y: -10))
stepGlow(for: 3.0)
d = debugDict()
expect(d["active"] == 0 && (d["little"] ?? -1) == 0, "mouseExited releases and fades LittleGlow to 0 (got \(d))")

// Cleanup on orderOut: removes view and tears down monitor.
modal.window.orderOut(nil)
d = debugDict()
expect(findGlowViews(in: modal.window).isEmpty && d["attached"] == 0 && d["monitorActive"] == 0,
       "orderOut: detaches GGAlertGlowView and removes local monitor (got \(d))")

// Re-ordering in re-attaches, and close() detaches cleanly.
modal.window.orderFront(nil)
expect(findGlowViews(in: modal.window).count == 1, "re-ordering modal alert re-attaches GGAlertGlowView")
modal.window.close()
d = debugDict()
expect(findGlowViews(in: modal.window).isEmpty && d["attached"] == 0 && d["monitorActive"] == 0,
       "close() detaches GGAlertGlowView and stops monitor (got \(d))")

// 2. Alert sheet (beginSheetModalForWindow:) attachment, glow, and cleanup on endSheet.
let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
                    styleMask: [.titled], backing: .buffered, defer: false)
host.orderFront(nil)
let sheetAlert = NSAlert()
sheetAlert.messageText = "Sheet Alert Glow Test"
sheetAlert.informativeText = "Testing alert sheet glow."
sheetAlert.addButton(withTitle: "OK")
sheetAlert.beginSheetModal(for: host) { _ in }
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.06))

let sheetGlows = findGlowViews(in: sheetAlert.window)
d = debugDict()
expect(sheetGlows.count == 1 && d["attached"] == 1 && d["monitorActive"] == 1 && abs((d["cornerRadius"] ?? 0) - 26.0) < 0.01,
       "alert sheet attaches GGAlertGlowView with 26.0 pt cornerRadius (got \(d))")
let sc = NSPoint(x: sheetAlert.window.frame.width * 0.5, y: sheetAlert.window.frame.height * 0.5)
sendGlowEvent(.leftMouseDown, in: sheetAlert.window, at: sc)
stepGlow(for: 0.5)
d = debugDict()
expect(d["active"] == 1 && abs((d["little"] ?? 0) - 0.05) < 0.005 && (d["big"] ?? -1) == 0,
       "alert sheet press drives LittleGlow to 0.05 (got \(d))")

// Toggling Reduce Transparency ON mid-press immediately suppresses glow.
setOverrides(reduceTransparency: 1, syntheticActive: 1)
stepGlow(for: 3.0)
d = debugDict()
expect(d["active"] == 0 && (d["little"] ?? -1) == 0,
       "Reduce Transparency toggled ON mid-press turns LittleGlow off (got \(d))")

host.endSheet(sheetAlert.window)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.06))
d = debugDict()
expect(findGlowViews(in: sheetAlert.window).isEmpty && d["attached"] == 0 && d["monitorActive"] == 0,
       "endSheet detaches sheet GGAlertGlowView and clears monitor (got \(d))")
host.close()

// 3. Reduce Transparency ON before orderFront skips attachment completely.
setOverrides(reduceTransparency: 1, syntheticActive: 1)
let rtAlert = NSAlert()
rtAlert.messageText = "Reduce Transparency"
rtAlert.addButton(withTitle: "OK")
rtAlert.layout()
rtAlert.window.orderFront(nil)
d = debugDict()
expect(findGlowViews(in: rtAlert.window).isEmpty && d["attached"] == 0 && d["monitorActive"] == 0,
       "Reduce Transparency ON prevents attaching GGAlertGlowView (got \(d))")
rtAlert.window.close()

// 4. Zero crash when NSGlassView is absent or non-regular (style != 0).
setOverrides(reduceTransparency: 0, syntheticActive: 1)
let noGlassAlert = NSAlert()
noGlassAlert.messageText = "No Glass"
noGlassAlert.addButton(withTitle: "OK")
noGlassAlert.layout()
findGlassView(in: noGlassAlert.window)?.removeFromSuperview()
noGlassAlert.window.orderFront(nil)
sendGlowEvent(.leftMouseDown, in: noGlassAlert.window, at: NSPoint(x: 50, y: 50))
sendGlowEvent(.leftMouseDragged, in: noGlassAlert.window, at: NSPoint(x: 80, y: 50))
sendGlowEvent(.leftMouseUp, in: noGlassAlert.window, at: NSPoint(x: 80, y: 50))
d = debugDict()
expect(findGlowViews(in: noGlassAlert.window).isEmpty && d["attached"] == 0,
       "missing NSGlassView causes zero crash and no attachment (got \(d))")
noGlassAlert.window.close()

let clearGlassAlert = NSAlert()
clearGlassAlert.messageText = "Non-Regular Glass"
clearGlassAlert.addButton(withTitle: "OK")
clearGlassAlert.layout()
if let g = findGlassView(in: clearGlassAlert.window) {
    g.style = .clear
}
clearGlassAlert.window.orderFront(nil)
d = debugDict()
expect(findGlowViews(in: clearGlassAlert.window).isEmpty && d["attached"] == 0,
       "non-regular NSGlassView (style != 0) is skipped safely (got \(d))")
clearGlassAlert.window.close()

setOverrides(reduceTransparency: -1, syntheticActive: -1)
print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
exit(bad == 0 ? 0 : 1)
