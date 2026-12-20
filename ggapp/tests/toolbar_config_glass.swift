// Permanent regression tests for 27.3 NSToolbarConfigPanel glass sheet (Sources/ToolbarConfigGlass.swift).
// Built and launched as a real .app bundle with DYLD_INSERT_LIBRARIES=GGApp.dylib by tests/toolbar-config-glass.sh.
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
    guard let fn = sym("gg_toolbar_config_glass_debug", as: DebugFn.self) else { return [:] }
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
    guard let fn = sym("gg_toolbar_config_glass_event", as: EventFn.self) else { return }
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
    sym("gg_toolbar_config_glass_set_test_overrides", as: OverrideFn.self)?(reduceTransparency, syntheticActive)
}

func stepGlow(for seconds: Double) {
    guard let fn = sym("gg_toolbar_config_glass_step_for_test", as: StepFn.self) else { return }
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
        if NSStringFromClass(type(of: v)).contains("GGToolbarConfigGlowView") { found.append(v) }
        for s in v.subviews { walk(s) }
    }
    walk(root)
    return found
}

final class TBDel: NSObject, NSToolbarDelegate {
    let ids: [NSToolbarItem.Identifier] = [.init("one"), .init("two"), .init("three"), .flexibleSpace]
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { ids }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { ids }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let it = NSToolbarItem(itemIdentifier: itemIdentifier)
        it.label = itemIdentifier.rawValue.capitalized
        it.image = NSImage(systemSymbolName: "star", accessibilityDescription: nil)
        return it
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let expectOff = ProcessInfo.processInfo.environment["TOOLBAR_CONFIG_GLASS_OFF"] != nil

let host = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 420),
                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
let tb = NSToolbar(identifier: "gg.test.toolbarConfigGlass")
let del = TBDel()
tb.delegate = del
tb.allowsUserCustomization = true
host.toolbar = tb
host.orderFront(nil)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))

if !expectOff {
    setOverrides(reduceTransparency: 0, syntheticActive: 0)
}

tb.runCustomizationPalette(nil)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))

guard let cfg = host.sheets.first(where: { NSStringFromClass(type(of: $0)) == "NSToolbarConfigPanel" }) else {
    expect(false, "NSToolbarConfigPanel sheet presented")
    exit(1)
}
let fv = cfg.contentView!.superview!
let vevs = fv.subviews.compactMap { $0 as? NSVisualEffectView }
let glass = cfg.contentView?.subviews.compactMap { $0 as? NSGlassEffectView }.first

if expectOff {
    expect(findGlowViews(in: cfg).isEmpty, "disabled/ABI-fail mode attaches no GGToolbarConfigGlowView")
    expect(vevs.allSatisfy { !$0.isHidden }, "disabled/ABI-fail mode leaves NSThemeFrame NSVisualEffectView visible")
    host.endSheet(cfg)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    host.close()
    print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
    exit(bad == 0 ? 0 : 1)
}

// 1. Glass sheet configuration: VEV hidden, clear bg, RegularRecipe glass, r = 16 pt, pass-through 5% LittleGlow.
expect(glass != nil && glass?.style == .regular, "NSToolbarConfigPanel uses RegularRecipe NSGlassEffectView (style == 0)")
expect(abs((glass?.cornerRadius ?? 0) - 16.0) < 0.01, "NSGlassEffectView cornerRadius is 16.0 pt (got \(glass?.cornerRadius ?? -1))")
expect(!vevs.isEmpty && vevs.allSatisfy { $0.isHidden }, "NSThemeFrame redundant NSVisualEffectView is hidden")
expect(!cfg.isOpaque && cfg.backgroundColor.alphaComponent == 0, "NSToolbarConfigPanel is non-opaque with clear backgroundColor")

let glows = findGlowViews(in: cfg)
expect(glows.count == 1 && glows[0].superview === glass, "attaches exactly one GGToolbarConfigGlowView inside NSGlassEffectView")
expect(glows.first?.hitTest(NSPoint(x: 40, y: 40)) == nil, "GGToolbarConfigGlowView is pass-through (hitTest == nil)")
var d = debugDict()
expect(d["attached"] == 1 && d["monitorActive"] == 1 && abs((d["cornerRadius"] ?? 0) - 16.0) < 0.01,
       "tracking active with 16.0 pt cornerRadius (got \(d))")

// 2. Drag-and-drop and control hit-testing remain completely intact.
if let cv = cfg.value(forKey: "_individualItemsCollectionView") as? NSCollectionView {
    let ip = IndexPath(item: 0, section: 0)
    let fakeEv = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                                    timestamp: 0, windowNumber: cfg.windowNumber, context: nil,
                                    eventNumber: 0, clickCount: 1, pressure: 1)!
    let canDrag = cv.delegate?.collectionView?(cv, canDragItemsAt: [ip], with: fakeEv) ?? false
    let writer = cv.delegate?.collectionView?(cv, pasteboardWriterForItemAt: 0)
    expect(canDrag && writer != nil, "palette NSCollectionView item drag-and-drop remains enabled (canDrag=\(canDrag), writer=\(writer != nil))")
    if let itemView = cv.item(at: ip)?.view {
        let pt = fv.convert(NSPoint(x: itemView.bounds.midX, y: itemView.bounds.midY), from: itemView)
        let hit = fv.hitTest(pt)
        expect(hit != nil && !(hit is NSGlassEffectView) && !NSStringFromClass(type(of: hit!)).contains("GGToolbarConfigGlowView"),
               "hitTest on palette item reaches item view (got \(String(describing: hit.map { NSStringFromClass(type(of: $0)) })))")
    }
}
if let rep = cfg.value(forKey: "_defaultToolbarImageRep") as? NSView {
    let pt = fv.convert(NSPoint(x: rep.bounds.midX, y: rep.bounds.midY), from: rep)
    let hit = fv.hitTest(pt)
    expect(hit === rep, "hitTest on defaultToolbarImageRep hits NSToolbarImageRepView")
}

// 3. Inactive window stays dark; active press drives 5% LittleGlow with 0 BigGlow and 0 scale.
let center = NSPoint(x: cfg.frame.width * 0.5, y: cfg.frame.height * 0.5)
sendGlowEvent(.leftMouseDown, in: cfg, at: center)
stepGlow(for: 0.4)
d = debugDict()
expect(d["active"] == 0 && (d["little"] ?? -1) == 0 && (d["big"] ?? -1) == 0,
       "inactive config panel stays dark on mouseDown (got \(d))")

setOverrides(reduceTransparency: 0, syntheticActive: 1)
sendGlowEvent(.leftMouseDown, in: cfg, at: center)
stepGlow(for: 0.5)
d = debugDict()
expect(d["active"] == 1 && abs((d["little"] ?? 0) - 0.05) < 0.005 && (d["big"] ?? -1) == 0,
       "active press drives LittleGlow to 0.05 and BigGlow 0 (got \(d))")
if let layer = glows.first?.layer {
    expect(CATransform3DEqualToTransform(layer.transform, CATransform3DIdentity)
           && CATransform3DEqualToTransform(layer.sublayerTransform, CATransform3DIdentity),
           "config panel glow applies zero scale/lift")
}

// Drag past 25 pt halves LittleGlow to 0.025.
sendGlowEvent(.leftMouseDragged, in: cfg, at: NSPoint(x: center.x + 35, y: center.y))
stepGlow(for: 2.0)
d = debugDict()
expect(abs((d["little"] ?? 0) - 0.025) < 0.004 && (d["big"] ?? -1) == 0,
       "drag past 25 pt halves LittleGlow to 0.025 (got \(d))")

// mouseExited releases and fades out.
sendGlowEvent(.mouseExited, in: cfg, at: NSPoint(x: -10, y: -10))
stepGlow(for: 3.0)
d = debugDict()
expect(d["active"] == 0 && (d["little"] ?? -1) == 0, "mouseExited releases and fades LittleGlow to 0 (got \(d))")

// 4. Reduce Transparency ON -> OFF via real NSWorkspace.accessibilityDisplayOptionsDidChangeNotification.
setOverrides(reduceTransparency: 1, syntheticActive: 1)
NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
d = debugDict()
expect(vevs.allSatisfy { !$0.isHidden } && findGlowViews(in: cfg).isEmpty
       && d["attached"] == 0 && d["monitorActive"] == 0 && d["accessibilityObserverActive"] == 1,
       "Reduce Transparency ON via notification restores VEV, detaches glow/monitor, keeps accessibility observer (got \(d))")

setOverrides(reduceTransparency: 0, syntheticActive: 1)
NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
d = debugDict()
expect(vevs.allSatisfy { $0.isHidden } && findGlowViews(in: cfg).count == 1
       && d["attached"] == 1 && d["monitorActive"] == 1 && d["accessibilityObserverActive"] == 1,
       "Reduce Transparency OFF via notification re-applies glass sheet and glow (got \(d))")

// 5. Sheet dismissal tears down glow, monitor, and accessibility observer cleanly.
host.endSheet(cfg)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
d = debugDict()
expect(findGlowViews(in: cfg).isEmpty && d["attached"] == 0 && d["monitorActive"] == 0 && d["accessibilityObserverActive"] == 0,
       "endSheet detaches GGToolbarConfigGlowView, clears monitor and accessibility observer (got \(d))")

// 6. Opening NSToolbarConfigPanel while Reduce Transparency is ALREADY ON, then toggling RT OFF via notification.
setOverrides(reduceTransparency: 1, syntheticActive: 1)
tb.runCustomizationPalette(nil)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
guard let cfg2 = host.sheets.first(where: { NSStringFromClass(type(of: $0)) == "NSToolbarConfigPanel" }) else {
    expect(false, "second NSToolbarConfigPanel sheet presented while RT ON")
    exit(1)
}
let vevs2 = cfg2.contentView!.superview!.subviews.compactMap { $0 as? NSVisualEffectView }
d = debugDict()
expect(vevs2.allSatisfy { !$0.isHidden } && findGlowViews(in: cfg2).isEmpty
       && d["attached"] == 0 && d["monitorActive"] == 0 && d["accessibilityObserverActive"] == 1,
       "opening while RT ON stays in VEV fallback and still registers accessibility observer (got \(d))")

setOverrides(reduceTransparency: 0, syntheticActive: 1)
NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
let glass2 = cfg2.contentView?.subviews.compactMap { $0 as? NSGlassEffectView }.first
d = debugDict()
expect(vevs2.allSatisfy { $0.isHidden } && !cfg2.isOpaque && cfg2.backgroundColor.alphaComponent == 0
       && abs((glass2?.cornerRadius ?? 0) - 16.0) < 0.01
       && findGlowViews(in: cfg2).count == 1 && d["attached"] == 1 && d["monitorActive"] == 1,
       "toggling RT OFF via notification upgrades panel opened under RT ON to glass sheet + glow (got \(d))")

host.endSheet(cfg2)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
d = debugDict()
expect(findGlowViews(in: cfg2).isEmpty && d["attached"] == 0 && d["monitorActive"] == 0 && d["accessibilityObserverActive"] == 0,
       "second endSheet clears all observers and monitor cleanly (got \(d))")
host.close()

setOverrides(reduceTransparency: -1, syntheticActive: -1)
print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
exit(bad == 0 ? 0 : 1)
