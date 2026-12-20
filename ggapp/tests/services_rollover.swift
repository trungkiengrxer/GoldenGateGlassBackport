// Permanent regression tests for 27.3 NSServicesRolloverView glass button (Sources/ServicesRollover.swift).
// Built and launched as a real .app bundle with DYLD_INSERT_LIBRARIES=GGApp.dylib by tests/services-rollover.sh.
import AppKit
import Darwin
import ObjectiveC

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
    guard let fn = sym("gg_services_rollover_debug", as: DebugFn.self) else { return [:] }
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

func setOverrides(reduceTransparency: Int32, reduceMotion: Int32) {
    sym("gg_services_rollover_set_test_overrides", as: OverrideFn.self)?(reduceTransparency, reduceMotion)
}

func stepInteractive(for seconds: Double) {
    guard let fn = sym("gg_services_rollover_step_for_test", as: StepFn.self) else { return }
    var t = 0.0
    while t < seconds - 1e-9 {
        fn(1.0 / 120.0)
        t += 1.0 / 120.0
    }
}

func sendMouse(_ type: NSEvent.EventType, in window: NSWindow, at pt: NSPoint) {
    guard let fn = sym("gg_services_rollover_event", as: EventFn.self),
          let ev = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
    fn(ev)
}

func findViews(named sub: String, in v: NSView) -> [NSView] {
    var out: [NSView] = []
    if NSStringFromClass(type(of: v)).contains(sub) { out.append(v) }
    for s in v.subviews { out.append(contentsOf: findViews(named: sub, in: s)) }
    return out
}

final class FakePicker: NSObject {
    @objc var menu: NSMenu
    init(menu: NSMenu) { self.menu = menu }
}

final class FakeDelegate: NSObject {
    var picker: FakePicker
    var primaryHits = 0
    init(picker: FakePicker) { self.picker = picker }
    @objc func pickerForRolloverCalloutView(_ view: AnyObject) -> AnyObject { picker }
    @objc func handlePrimary(_ sender: Any?) { primaryHits += 1 }
}

func makeRolloverView(delegate: AnyObject, style: Int) -> NSView? {
    guard let cls = NSClassFromString("NSServicesRolloverView") else { return nil }
    let allocSel = NSSelectorFromString("alloc")
    let initSel = NSSelectorFromString("initWithDelegate:style:")
    guard let raw = (cls as AnyObject).perform(allocSel)?.takeUnretainedValue(),
          let imp = class_getMethodImplementation(cls, initSel) else { return nil }
    typealias InitFn = @convention(c) (AnyObject, Selector, AnyObject?, Int) -> Unmanaged<AnyObject>?
    return unsafeBitCast(imp, to: InitFn.self)(raw, initSel, delegate, style)?.takeRetainedValue() as? NSView
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let expectOff = ProcessInfo.processInfo.environment["SERVICES_ROLLOVER_OFF"] != nil

// 1. Real NSTextView with image NSTextAttachment -> NSRolloveringImageTextAttachmentCell -> NSServicesRolloverView.
let img = NSImage(size: NSSize(width: 140, height: 140))
img.lockFocus()
NSColor.systemBlue.setFill()
NSRect(x: 0, y: 0, width: 140, height: 140).fill()
img.unlockFocus()
let fw = FileWrapper(regularFileWithContents: img.tiffRepresentation!)
fw.preferredFilename = "sample.tiff"
let att = NSTextAttachment(fileWrapper: fw)

let tvWin = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 320, height: 240),
                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
tv.isRichText = true
tv.isEditable = true
tv.textStorage?.setAttributedString(NSAttributedString(attachment: att))
tvWin.contentView = tv
tvWin.orderFront(nil)
tv.layoutManager?.ensureLayout(for: tv.textContainer!)
tv.displayIfNeeded()
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))

let realRollovers = findViews(named: "NSServicesRolloverView", in: tv)
expect(realRollovers.count == 1, "real NSTextView image attachment creates NSServicesRolloverView")

if expectOff {
    let glasses = realRollovers.first.map { $0.subviews.compactMap { $0 as? NSGlassEffectView } } ?? []
    expect(glasses.isEmpty, "disabled/ABI-fail mode attaches no NSGlassEffectView on NSServicesRolloverView")
    tvWin.close()
    print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
    exit(bad == 0 ? 0 : 1)
}

if let rv = realRollovers.first {
    rv.layoutSubtreeIfNeeded()
    let glass = rv.subviews.compactMap { $0 as? NSGlassEffectView }.first
    expect(glass != nil, "real NSServicesRolloverView installs NSGlassEffectView")
    expect(glass?.style == .clear, "glass view uses .clear style (style == 1)")
    expect(glass?.isHidden == true, "glass view starts hidden before mouseEntered:")
    expect(glass?.contentView is NSComboButton, "glass contentView is NSComboButton")
    if let cb = glass?.contentView as? NSComboButton {
        expect(cb.style == .split, "NSComboButton uses .split style (0)")
    }
    if let g = glass {
        expect(abs(g.frame.width - 42.0) < 0.5 && abs(g.frame.height - 24.0) < 0.5,
               "glass button size is 42x24 pt (got \(g.frame.size))")
        expect(abs(g.frame.minY - 6.0) < 0.5 && abs((rv.bounds.maxX - g.frame.maxX) - 6.0) < 0.5,
               "glass button pinned at top+6, trailing-6 (frame=\(g.frame), host=\(rv.bounds))")
        expect(abs(g.cornerRadius - 12.0) < 0.01, "glass button cornerRadius is 12.0 pt (got \(g.cornerRadius))")
    }
}
tvWin.close()

// 2. Deterministic lifecycle: style 0 untouched, style 1 mouseEntered/mouseExited, menu copy & primaryAction, hitTest, interactive flex/glow, RT/RM.
setOverrides(reduceTransparency: 0, reduceMotion: 0)
let win = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 220, height: 180),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
let container = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 180))
win.contentView = container
win.orderFront(nil)

let menu = NSMenu()
let picker = FakePicker(menu: menu)
let del = FakeDelegate(picker: picker)
let primaryItem = NSMenuItem(title: "Markup", action: #selector(FakeDelegate.handlePrimary(_:)), keyEquivalent: "")
primaryItem.target = del
primaryItem.image = NSImage(systemSymbolName: "pencil.tip.crop.circle", accessibilityDescription: nil)
let secondItem = NSMenuItem(title: "More...", action: nil, keyEquivalent: "")
menu.addItem(NSMenuItem.separator())
menu.addItem(primaryItem)
menu.addItem(secondItem)

if let style0 = makeRolloverView(delegate: del, style: 0) {
    expect(style0.subviews.compactMap { $0 as? NSGlassEffectView }.isEmpty, "style == 0 does not install glass rollover button")
}

guard let rv = makeRolloverView(delegate: del, style: 1) else {
    expect(false, "allocated style == 1 NSServicesRolloverView")
    exit(1)
}
rv.frame = NSRect(x: 10, y: 10, width: 160, height: 120)
container.addSubview(rv)
rv.layoutSubtreeIfNeeded()
guard let glass = rv.subviews.compactMap({ $0 as? NSGlassEffectView }).first,
      let cb = glass.contentView as? NSComboButton else {
    expect(false, "style == 1 rollover view has NSGlassEffectView + NSComboButton")
    exit(1)
}

let ta = rv.trackingAreas.first
let enterEv = NSEvent.enterExitEvent(with: .mouseEntered, location: NSPoint(x: 50, y: 50), modifierFlags: [],
                                     timestamp: 1, windowNumber: win.windowNumber, context: nil,
                                     eventNumber: 1, trackingNumber: 1, userData: nil)!
// Override trackingArea matching via direct call when trackingAreas has the view's trackingArea:
// NSEvent.enterExitEvent has nil trackingArea, which our hook accepts for synthetic events when trackingArea == nil.
rv.mouseEntered(with: enterEv)
expect(!glass.isHidden, "mouseEntered: with 2 non-separator items unhides glass button")
expect(primaryItem.isHidden == false, "picker's original menu is copied, not mutated (original primary item stays visible)")
expect(cb.menu !== menu && cb.menu.items[1].isHidden == true, "comboButton.menu hides first actionable item on its copy")
expect(cb.image != nil, "comboButton.image populated from first actionable item")

// Primary action invokes first actionable menu item.
cb.performClick(nil)
expect(del.primaryHits == 1, "NSComboButton primary action invokes first actionable menu item (hits=\(del.primaryHits))")

// hitTest passes through outside the glass button, hits inside the glass button.
let outsidePt = container.convert(NSPoint(x: 20, y: 60), from: rv)
expect(rv.hitTest(outsidePt) == nil, "hitTest outside glass button returns nil (passes through to NSTextView)")
let insidePt = container.convert(NSPoint(x: glass.frame.midX, y: glass.frame.midY), from: rv)
let hitInside = rv.hitTest(insidePt)
expect(hitInside != nil && hitInside !== rv, "hitTest inside visible glass button hits NSComboButton/descendant (got \(String(describing: hitInside)))")

// Interactive glass press: ultraSmall lift + BigGlow + LittleGlow.
let glassWinCenter = rv.convert(NSPoint(x: glass.frame.midX, y: glass.frame.midY), to: nil)
sendMouse(.leftMouseDown, in: win, at: glassWinCenter)
stepInteractive(for: 0.25)
var d = debugDict()
expect(d["visible"] == 1 && d["monitorActive"] == 1 && d["active"] == 1
       && (d["scale"] ?? 1) > 1.03 && (d["big"] ?? 0) > 0.5 && (d["little"] ?? 0) > 0.15,
       "interactive press drives lift + BigGlow + LittleGlow (got \(d))")

// Release settles cleanly back to rest.
sendMouse(.leftMouseUp, in: win, at: glassWinCenter)
stepInteractive(for: 2.0)
d = debugDict()
expect(d["active"] == 0 && abs((d["scale"] ?? 0) - 1.0) < 0.002 && (d["big"] ?? -1) == 0 && (d["little"] ?? -1) == 0,
       "release settles scale to 1.0 and glow to 0 (got \(d))")

// Reduce Transparency suppresses glow; Reduce Motion suppresses lift.
setOverrides(reduceTransparency: 1, reduceMotion: 1)
sendMouse(.leftMouseDown, in: win, at: glassWinCenter)
stepInteractive(for: 0.25)
d = debugDict()
expect(abs((d["scale"] ?? 0) - 1.0) < 0.001 && (d["big"] ?? -1) == 0 && (d["little"] ?? -1) == 0,
       "Reduce Transparency + Reduce Motion suppress glow and lift (got \(d))")
sendMouse(.leftMouseUp, in: win, at: glassWinCenter)
stepInteractive(for: 0.5)
setOverrides(reduceTransparency: 0, reduceMotion: 0)

// Single-item menu stays hidden.
let singleMenu = NSMenu()
singleMenu.addItem(NSMenuItem(title: "More...", action: nil, keyEquivalent: ""))
picker.menu = singleMenu
rv.mouseEntered(with: enterEv)
expect(glass.isHidden, "mouseEntered: with <= 1 non-separator item keeps glass button hidden")

// Re-show then mouseExited hides and tears down monitor.
picker.menu = menu
rv.mouseEntered(with: enterEv)
expect(!glass.isHidden, "re-enter with 2 items shows glass button again")
let exitEv = NSEvent.enterExitEvent(with: .mouseExited, location: NSPoint(x: -5, y: -5), modifierFlags: [],
                                    timestamp: 2, windowNumber: win.windowNumber, context: nil,
                                    eventNumber: 2, trackingNumber: 1, userData: nil)!
rv.mouseExited(with: exitEv)
d = debugDict()
expect(glass.isHidden && d["visible"] == 0 && d["monitorActive"] == 0,
       "mouseExited: hides glass button and removes local monitor (got \(d))")
expect(ta != nil, "NSServicesRolloverView retains its native NSTrackingArea")

rv.removeFromSuperview()
win.close()
setOverrides(reduceTransparency: -1, reduceMotion: -1)
print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
exit(bad == 0 ? 0 : 1)
