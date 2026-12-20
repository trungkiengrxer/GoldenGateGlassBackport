import AppKit
import QuartzCore

var failures = 0

func expect(_ cond: Bool, _ msg: String) {
    if cond {
        print("OK  \(msg)")
    } else {
        print("FAIL \(msg)")
        failures += 1
    }
}

typealias DebugFn = @convention(c) () -> UnsafePointer<CChar>
typealias OverrideRTFn = @convention(c) (Int32) -> Void
typealias SetStyleFn = @convention(c) (AnyObject, Selector, Int, Int) -> Void
typealias RegContainerFn = @convention(c) (AnyObject, Selector, AnyObject, Int) -> Void

func pocketDebugLines() -> [String] {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_pocket_debug") else { return [] }
    let fn = unsafeBitCast(sym, to: DebugFn.self)
    return String(cString: fn()).split(separator: "\n").map(String.init)
}

func setReduceTransparencyOverride(_ mode: Int32) {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_pocket_set_reduce_transparency_override") else {
        expect(false, "dlsym gg_pocket_set_reduce_transparency_override")
        return
    }
    unsafeBitCast(sym, to: OverrideRTFn.self)(mode)
}

func recipeForPocket(_ p: NSView) -> Int? {
    let ptrStr = String(format: "%p", unsafeBitCast(p, to: Int.self))
    for line in pocketDebugLines() {
        let head = line.split(separator: "|", omittingEmptySubsequences: false).first?.split(separator: " ") ?? []
        if head.count >= 3, String(head[0]) == ptrStr {
            return Int(head[2])
        }
    }
    return nil
}

func ggHostView(_ p: NSView, named rootName: String) -> NSView? {
    p.subviews.first { $0.layer?.name == rootName }
}

func native26Visible(_ p: NSView) -> Bool {
    for s in p.subviews {
        let c = NSStringFromClass(type(of: s))
        if (c.contains("PocketBlur") || c.contains("NSHardPocketView") || c.contains("LuminanceAdjustment"))
            && !s.isHidden && s.alphaValue > 0.5 {
            return true
        }
    }
    return false
}

func makeWindow(title: String? = nil, withToolbar: Bool = true) -> (NSWindow, NSScrollView) {
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
        styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    if let title {
        w.title = title
        w.titleVisibility = .visible
    } else {
        w.titleVisibility = .hidden
    }
    if withToolbar {
        w.toolbar = NSToolbar(identifier: "pocket273-\(UUID().uuidString)")
        w.toolbarStyle = .unified
    }
    let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
    sv.hasVerticalScroller = true
    w.contentView = sv
    return (w, sv)
}

func settle(_ windows: [NSWindow], seconds: Double = 0.08) {
    for w in windows {
        w.contentView?.superview?.layoutSubtreeIfNeeded()
        w.contentView?.layoutSubtreeIfNeeded()
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    for w in windows {
        w.contentView?.superview?.layoutSubtreeIfNeeded()
        w.contentView?.layoutSubtreeIfNeeded()
    }
}

func attachBottomContainer(_ sv: NSScrollView, height: CGFloat = 36) -> NSView {
    let bar = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: height))
    sv.addSubview(bar)
    let sel = NSSelectorFromString("registerPocketContainer:onEdge:")
    if sv.responds(to: sel), let imp = class_getMethodImplementation(NSScrollView.self, sel) {
        unsafeBitCast(imp, to: RegContainerFn.self)(sv, sel, bar, 1)
    }
    return bar
}

func setPocketStyle(_ sv: NSScrollView, style: Int, edge: Int) {
    let sel = NSSelectorFromString("setScrollPocketStyle:onEdge:")
    if sv.responds(to: sel), let imp = class_getMethodImplementation(NSScrollView.self, sel) {
        unsafeBitCast(imp, to: SetStyleFn.self)(sv, sel, style, edge)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let pocketOff = ProcessInfo.processInfo.environment["POCKET_OFF"] == "1"

// ---- Build test windows ----

// 1. Plain NSScrollView (untitled toolbar, no header/banner/ruler)
let (wPlain, svPlain) = makeWindow(title: nil)
svPlain.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 1000))
wPlain.orderBack(nil)

// 2. NSTableView with default translucent NSTableHeaderView (NSBannerView inside _headerClipView)
let (wTable, svTable) = makeWindow(title: nil)
let tv = NSTableView(frame: NSRect(x: 0, y: 0, width: 420, height: 1000))
let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
col.title = "Name"; col.width = 200
tv.addTableColumn(col)
svTable.documentView = tv
wTable.orderBack(nil)

// 3. NSTableView with headerView = nil
let (wTableNoHdr, svTableNoHdr) = makeWindow(title: nil)
let tvNoHdr = NSTableView(frame: NSRect(x: 0, y: 0, width: 420, height: 1000))
let col2 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c2"))
col2.width = 200
tvNoHdr.addTableColumn(col2)
tvNoHdr.headerView = nil
svTableNoHdr.documentView = tvNoHdr
wTableNoHdr.orderBack(nil)

// 4. NSTableView with NSTableHeaderView drawsBackground = false (no NSBannerView -> should NOT force Hard)
let (wTableNoBg, svTableNoBg) = makeWindow(title: nil)
let tvNoBg = NSTableView(frame: NSRect(x: 0, y: 0, width: 420, height: 1000))
let col3 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c3"))
col3.title = "NoBg"; col3.width = 200
tvNoBg.addTableColumn(col3)
tvNoBg.headerView?.setValue(false, forKey: "drawsBackground")
svTableNoBg.documentView = tvNoBg
wTableNoBg.orderBack(nil)

// 5. NSScrollView with visible horizontal NSRulerView
let (wRuler, svRuler) = makeWindow(title: nil)
svRuler.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 1000))
svRuler.hasHorizontalRuler = true
svRuler.rulersVisible = true
wRuler.orderBack(nil)

// 6. Titled window with bottom pocket via findBarView (.belowContent)
let (wFindBottom, svFindBottom) = makeWindow(title: "Titled Window")
svFindBottom.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 1000))
svFindBottom.findBarPosition = .belowContent
svFindBottom.findBarView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 32))
svFindBottom.isFindBarVisible = true
wFindBottom.orderBack(nil)

// 7. Titled window with bottom pocket via registerPocketContainer:onEdge:1 (for Conditional -> Hard check)
let (wRegBottom, svRegBottom) = makeWindow(title: "Titled Bottom Reg")
svRegBottom.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 1000))
_ = attachBottomContainer(svRegBottom, height: 36)
wRegBottom.orderBack(nil)

let allWindows = [wPlain, wTable, wTableNoHdr, wTableNoBg, wRuler, wFindBottom, wRegBottom]
settle(allWindows)

if pocketOff {
    let pTop = svTable.value(forKey: "_topPocket") as? NSView
    let pBot = svFindBottom.value(forKey: "_bottomPocket") as? NSView
    expect(pTop != nil && pBot != nil, "off/abi: AppKit still creates top and bottom NSScrollPocket")
    if let pTop {
        expect(ggHostView(pTop, named: "GGHardPocket") == nil && ggHostView(pTop, named: "GGThinFilm") == nil,
               "off/abi: no GG pocket host views installed on top pocket")
    }
    if let pBot {
        expect(ggHostView(pBot, named: "GGHardPocket") == nil && ggHostView(pBot, named: "GGThinFilm") == nil,
               "off/abi: no GG pocket host views installed on bottom pocket")
    }
    print(failures == 0 ? "TOTAL: all passed" : "TOTAL: \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

// ---- ON mode checks ----

// Ensure live test runs with RT off regardless of host accessibility settings
setReduceTransparencyOverride(0)
NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
settle(allWindows)

// 1. Plain top pocket -> Conditional (3), top geometry + top gradient mask
if let pPlain = svPlain.value(forKey: "_topPocket") as? NSView {
    expect(recipeForPocket(pPlain) == 3, "plain untitled top pocket -> Conditional (3), got \(String(describing: recipeForPocket(pPlain)))")
    if let film = ggHostView(pPlain, named: "GGThinFilm"), !film.isHidden {
        let h = pPlain.bounds.height
        expect(abs(film.frame.minY - (-0.5)) < 0.01 && abs(film.frame.height - (h + 0.5)) < 0.01,
               "top GGThinFilm host frame extends -0.5 below minY (frame=\(film.frame), h=\(h))")
        let blur = film.layer?.sublayers?.first { $0.name == "ThinFilmContentBlurFill" }
        let sep = film.layer?.sublayers?.first { $0.name == "Separator" }
        expect(blur != nil && abs(blur!.frame.minY - 0.5) < 0.01 && abs(blur!.frame.height - h) < 0.01,
               "top ThinFilmContentBlurFill frame anchored at y=0.5 (frame=\(String(describing: blur?.frame)))")
        expect(sep != nil && abs(sep!.frame.minY - 0.0) < 0.01 && abs(sep!.frame.height - 0.5) < 0.01,
               "top Separator placed at bottom y=0 (frame=\(String(describing: sep?.frame)))")
        let mask = blur?.mask as? CAGradientLayer
        expect(mask != nil && abs(mask!.startPoint.x - 0.5) < 0.01 && abs(mask!.startPoint.y - 0.0) < 0.01
               && abs(mask!.endPoint.x - 0.5) < 0.01 && abs(mask!.endPoint.y - 1.0) < 0.01,
               "top CAGradientLayer mask (0.5,0)->(0.5,1) (got \(String(describing: mask?.startPoint))->\(String(describing: mask?.endPoint)))")
    } else {
        expect(false, "plain top pocket missing visible GGThinFilm")
    }
} else {
    expect(false, "plain scroll view missing _topPocket")
}

// 2. NSTableView + NSTableHeaderView (NSBannerView inside _headerClipView) -> Hard (1)
if let pTable = svTable.value(forKey: "_topPocket") as? NSView {
    expect(recipeForPocket(pTable) == 1, "NSTableHeaderView top pocket -> Hard (1), got \(String(describing: recipeForPocket(pTable)))")
    let hard = ggHostView(pTable, named: "GGHardPocket")
    let film = ggHostView(pTable, named: "GGThinFilm")
    expect(hard != nil && !hard!.isHidden, "NSTableHeaderView installs visible GGHardPocket")
    expect(film == nil || film!.isHidden, "NSTableHeaderView hides GGThinFilm")
    expect(!native26Visible(pTable), "NSTableHeaderView hides 26.6 native pocket layers")
} else {
    expect(false, "table scroll view missing _topPocket")
}

// 3. NSTableView without headerView -> Conditional (3)
if let pNoHdr = svTableNoHdr.value(forKey: "_topPocket") as? NSView {
    expect(recipeForPocket(pNoHdr) == 3, "NSTableView headerView=nil -> Conditional (3), got \(String(describing: recipeForPocket(pNoHdr)))")
} else {
    expect(false, "table no-header missing _topPocket")
}

// 4. NSTableHeaderView drawsBackground=false (no NSBannerView) -> Conditional (3)
if let pNoBg = svTableNoBg.value(forKey: "_topPocket") as? NSView {
    expect(recipeForPocket(pNoBg) == 3, "NSTableHeaderView drawsBackground=false -> Conditional (3), got \(String(describing: recipeForPocket(pNoBg)))")
} else {
    expect(false, "table no-bg missing _topPocket")
}

// 5. Horizontal NSRulerView -> Hard (1), then hiding rulers -> Conditional (3)
if let pRuler = svRuler.value(forKey: "_topPocket") as? NSView {
    expect(recipeForPocket(pRuler) == 1, "visible horizontal NSRulerView -> Hard (1), got \(String(describing: recipeForPocket(pRuler)))")
    svRuler.rulersVisible = false
    pRuler.needsLayout = true
    settle([wRuler])
    expect(recipeForPocket(pRuler) == 3, "after hiding horizontal NSRulerView -> Conditional (3), got \(String(describing: recipeForPocket(pRuler)))")
} else {
    expect(false, "ruler scroll view missing _topPocket")
}

// 6. Bottom pocket via findBarView (.belowContent) in a TITLED window
if let pTopFind = svFindBottom.value(forKey: "_topPocket") as? NSView,
   let pBotFind = svFindBottom.value(forKey: "_bottomPocket") as? NSView {
    expect(recipeForPocket(pTopFind) == 2, "titled window top pocket -> ThinFilm (2), got \(String(describing: recipeForPocket(pTopFind)))")
    expect(recipeForPocket(pBotFind) == 3, "titled window bottom findBar pocket skips titleOver -> Conditional (3), got \(String(describing: recipeForPocket(pBotFind)))")
    if let film = ggHostView(pBotFind, named: "GGThinFilm"), !film.isHidden {
        let h = pBotFind.bounds.height
        expect(abs(film.frame.minY - 0.0) < 0.01 && abs(film.frame.height - (h + 0.5)) < 0.01,
               "bottom GGThinFilm host frame anchored at y=0, height h+0.5 (frame=\(film.frame), h=\(h))")
        let blur = film.layer?.sublayers?.first { $0.name == "ThinFilmContentBlurFill" }
        let sep = film.layer?.sublayers?.first { $0.name == "Separator" }
        expect(blur != nil && abs(blur!.frame.minY - 0.0) < 0.01 && abs(blur!.frame.height - h) < 0.01,
               "bottom ThinFilmContentBlurFill anchored at (0,0,w,h) (frame=\(String(describing: blur?.frame)))")
        expect(sep != nil && abs(sep!.frame.minY - h) < 0.01 && abs(sep!.frame.height - 0.5) < 0.01,
               "bottom Separator placed at top border y=h (frame=\(String(describing: sep?.frame)), h=\(h))")
        let mask = blur?.mask as? CAGradientLayer
        expect(mask != nil && abs(mask!.startPoint.x - 0.5) < 0.01 && abs(mask!.startPoint.y - 1.0) < 0.01
               && abs(mask!.endPoint.x - 0.5) < 0.01 && abs(mask!.endPoint.y - 0.0) < 0.01,
               "bottom CAGradientLayer mask flipped (0.5,1)->(0.5,0) (got \(String(describing: mask?.startPoint))->\(String(describing: mask?.endPoint)))")
    } else {
        expect(false, "bottom findBar pocket missing visible GGThinFilm")
    }
} else {
    expect(false, "findBar scroll view missing _topPocket or _bottomPocket")
}

// 7. Bottom pocket via registerPocketContainer:onEdge:1 -> Conditional (3), then style=2 -> Hard (1) with top separator
if let pBotReg = svRegBottom.value(forKey: "_bottomPocket") as? NSView {
    expect(recipeForPocket(pBotReg) == 3, "bottom registered pocket -> Conditional (3), got \(String(describing: recipeForPocket(pBotReg)))")
    setPocketStyle(svRegBottom, style: 2, edge: 1)
    pBotReg.needsLayout = true
    settle([wRegBottom])
    expect(recipeForPocket(pBotReg) == 1, "bottom pocket style=2 -> Hard (1), got \(String(describing: recipeForPocket(pBotReg)))")
    if let hard = ggHostView(pBotReg, named: "GGHardPocket"), !hard.isHidden {
        let h = pBotReg.bounds.height
        let blur = hard.layer?.sublayers?.first { $0.name == "HardPocketContentBlur" }
        let sep = hard.layer?.sublayers?.first { $0.name == "Separator" }
        expect(abs(hard.frame.minY - 0.0) < 0.01 && abs(hard.frame.height - (h + 0.5)) < 0.01,
               "bottom GGHardPocket host frame at y=0, height h+0.5 (frame=\(hard.frame), h=\(h))")
        expect(blur != nil && abs(blur!.frame.minY - 0.0) < 0.01 && abs(blur!.frame.height - h) < 0.01,
               "bottom HardPocketContentBlur anchored at (0,0,w,h)")
        expect(sep != nil && abs(sep!.frame.minY - h) < 0.01 && abs(sep!.frame.height - 0.5) < 0.01,
               "bottom HardPocket Separator placed at top border y=h (frame=\(String(describing: sep?.frame)), h=\(h))")
    } else {
        expect(false, "bottom Hard pocket missing visible GGHardPocket")
    }
} else {
    expect(false, "registered bottom scroll view missing _bottomPocket")
}

// 8. Reduce Transparency toggle via real NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
if let pTable = svTable.value(forKey: "_topPocket") as? NSView,
   let pBotFind = svFindBottom.value(forKey: "_bottomPocket") as? NSView {
    setReduceTransparencyOverride(1)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    settle([wTable, wFindBottom])
    expect(recipeForPocket(pTable) == 0, "Reduce Transparency ON: table top pocket -> None (0), got \(String(describing: recipeForPocket(pTable)))")
    expect(recipeForPocket(pBotFind) == 0, "Reduce Transparency ON: bottom pocket -> None (0), got \(String(describing: recipeForPocket(pBotFind)))")
    expect(ggHostView(pTable, named: "GGHardPocket")?.isHidden ?? true, "Reduce Transparency ON: hides GGHardPocket")
    expect(ggHostView(pBotFind, named: "GGThinFilm")?.isHidden ?? true, "Reduce Transparency ON: hides GGThinFilm")
    expect(native26Visible(pTable), "Reduce Transparency ON: restores native 26.6 opaque pocket")

    setReduceTransparencyOverride(0)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    settle([wTable, wFindBottom])
    expect(recipeForPocket(pTable) == 1, "Reduce Transparency OFF: restores table top pocket -> Hard (1), got \(String(describing: recipeForPocket(pTable)))")
    expect(recipeForPocket(pBotFind) == 3, "Reduce Transparency OFF: restores bottom pocket -> Conditional (3), got \(String(describing: recipeForPocket(pBotFind)))")
    setReduceTransparencyOverride(-1)
}

print(failures == 0 ? "TOTAL: all passed" : "TOTAL: \(failures) failed")
exit(failures == 0 ? 0 : 1)
