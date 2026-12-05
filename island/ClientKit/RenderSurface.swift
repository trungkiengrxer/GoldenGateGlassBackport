// Off-screen render surface for IslandActivityKit clients (compiled into ClientKit and GGApp).
// Renders an NSView (or SwiftUI view wrapped in NSHostingView on AppKit clients) inside an invisible
// off-screen borderless window so QuartzCore commits a CAContext that ControlCenter's CALayerHost
// can display across processes (proven by spikes-2026-11-30/probe.swift), and replays synthesized mouse
// and scroll events sent by the host.
import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import os
#if !GGAPP_NO_NSHOSTINGVIEW
import SwiftUI
#endif

/// Keeps the off-screen window at (-20000, -20000) without AppKit clamping it back onto a visible screen.
private final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor final class RenderSurface {
    private static var reportedContextFailure: String?

    static func reportContextFailure(_ failure: String) {
        guard reportedContextFailure != failure else { return }
        reportedContextFailure = failure
        Logger(subsystem: "com.goldengate.island", category: "client").error("client-layer-host disabled: \(failure, privacy: .public)")
        // ClientKit also ships alone. Report to the host's status writer only when that writer is loaded.
        typealias Log = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?) -> Void
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_island_log_feature") {
            "client-layer-host".withCString { name in
                failure.withCString { unsafeBitCast(symbol, to: Log.self)(name, $0) }
            }
        }
    }
    private static let offscreenOrigin = NSPoint(x: -20000, y: -20000)

    let window: NSWindow
    private let contentView: NSView
    private let maxSize: CGSize
    private let fixedHeight: CGFloat?
    private let allowsZeroWidth: Bool
    private let fallbackSize: CGSize
    private var updateObserver: NSObjectProtocol?
    private var eventCounter = 1
    private var inNestedModalTrack = false
    private var isPointerInside = false
    var onLayoutChange: (() -> Void)?

    /// Off-screen borderless window at x = -20000, y = -20000 hosting `contentView` (works in AppKit and Mac Catalyst).
    init(contentView: NSView, maxSize: CGSize, fixedHeight: CGFloat?, allowsZeroWidth: Bool = false) {
        self.maxSize = maxSize
        self.fixedHeight = fixedHeight
        self.allowsZeroWidth = allowsZeroWidth
        self.contentView = contentView
        self.fallbackSize = contentView.frame.size
        let initial = NSRect(origin: Self.offscreenOrigin,
                             size: CGSize(width: max(1, maxSize.width), height: max(1, fixedHeight ?? maxSize.height)))
        let w = OffscreenWindow(contentRect: initial, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.acceptsMouseMovedEvents = true
        w.isExcludedFromWindowsMenu = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .stationary, .fullScreenAuxiliary]
        w.alphaValue = 1
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = contentView
        self.window = w
        _ = measure()
        w.orderFrontRegardless()
        updateObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didUpdateNotification, object: w, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onLayoutChange?() }
        }
    }

    #if !GGAPP_NO_NSHOSTINGVIEW
    /// Off-screen borderless window at x = -20000, y = -20000 with an NSHostingView(rootView: view).
    convenience init(view: AnyView, maxSize: CGSize, fixedHeight: CGFloat?, allowsZeroWidth: Bool = false) {
        let hostingView = NSHostingView(rootView: view)
        // Keep intrinsicContentSize for fittingSize measurement without minSize/maxSize forcing window resize.
        hostingView.sizingOptions = [.intrinsicContentSize]
        self.init(contentView: hostingView, maxSize: maxSize, fixedHeight: fixedHeight, allowsZeroWidth: allowsZeroWidth)
    }
    #endif

    /// Content view fittingSize (or intrinsicContentSize / frame) clamped to maxSize (height = fixedHeight when given);
    /// resizes the window to it.
    func measure() -> CGSize {
        let fit = contentView.fittingSize
        let intrinsic = contentView.intrinsicContentSize
        let rawW = fit.width.isFinite && fit.width > 0 ? fit.width
            : (intrinsic.width.isFinite && intrinsic.width > 0 ? intrinsic.width : fallbackSize.width)
        let rawH = fit.height.isFinite && fit.height > 0 ? fit.height
            : (intrinsic.height.isFinite && intrinsic.height > 0 ? intrinsic.height : fallbackSize.height)
        let explicitZeroWidth = allowsZeroWidth && (
            (intrinsic.width != NSView.noIntrinsicMetric && intrinsic.width.isFinite && intrinsic.width <= 0)
            || (intrinsic.width == NSView.noIntrinsicMetric && fit.width.isFinite && fit.width <= 0)
        )
        let w = explicitZeroWidth ? 0 : (rawW.isFinite && rawW > 0 ? min(max(rawW, 1), max(maxSize.width, 1)) : 1)
        let h: CGFloat
        if let fixedHeight {
            h = max(fixedHeight, 1)
        } else {
            h = rawH.isFinite && rawH > 0 ? min(max(rawH, 1), max(maxSize.height, 1)) : 1
        }
        let frameSize = CGSize(width: max(w, 1), height: h)
        window.setFrame(NSRect(origin: Self.offscreenOrigin, size: frameSize), display: true)
        contentView.frame = NSRect(origin: .zero, size: frameSize)
        contentView.layoutSubtreeIfNeeded()
        return CGSize(width: w, height: h)
    }

    /// Id of the CAContext whose `layer` is the root of the content view's layer tree; 0 until AppKit has committed.
    func contextID() -> UInt32 {
        if let failure = Self.contextFailure(NSClassFromString("CAContext")) {
            Self.reportContextFailure(failure)
            return 0
        }
        var root = contentView.layer
        while let sup = root?.superlayer { root = sup }
        guard let root,
              let cls = NSClassFromString("CAContext") as? NSObject.Type,
              Self.contextFailure(cls) == nil,
              let all = cls.perform(NSSelectorFromString("allContexts"))?.takeUnretainedValue() as? [NSObject] else {
            return 0
        }
        for ctx in all {
            if let failure = Self.contextFailure(type(of: ctx)) {
                Self.reportContextFailure(failure)
                continue
            }
            if let layer = ctx.value(forKey: "layer") as? CALayer, layer === root {
                return (ctx.value(forKey: "contextId") as? NSNumber)?.uint32Value ?? 0
            }
        }
        return 0
    }

    // island.tsv CAContext supplement rows 1782-1811: +allContexts and -layer @16@0:8, -contextId I16@0:8.
    // Kept local because ClientKit also compiles independently of the Island host.
    static func contextFailure(_ cls: AnyClass?) -> String? {
        guard let cls else { return "missing class CAContext" }
        for (name, types, isClass) in [("allContexts", "@16@0:8", true), ("layer", "@16@0:8", false), ("contextId", "I16@0:8", false)] {
            let selector = NSSelectorFromString(name)
            guard let method = isClass ? class_getClassMethod(cls, selector) : class_getInstanceMethod(cls, selector) else {
                return "missing selector CAContext.\(name)"
            }
            guard let encoding = method_getTypeEncoding(method), String(cString: encoding) == types else {
                return "wrong encoding CAContext.\(name)"
            }
        }
        return nil
    }

    /// Collects interactive control bounds (SwiftUI KeyViewProxy / buttons and enabled AppKit NSControls)
    /// in top-left content coordinates so the host avoids collapsing expanded cards when clicking controls.
    func interactiveRects() -> [ActivityRect] {
        var out: [ActivityRect] = []
        collectInteractiveRects(in: contentView, out: &out)
        return out
    }

    private func collectInteractiveRects(in view: NSView, out: inout [ActivityRect]) {
        guard !view.isHidden, view.alphaValue > 0.01 else { return }
        if view !== contentView, isInteractiveControl(view) {
            let r = view.convert(view.bounds, to: contentView)
            let y = contentView.isFlipped ? r.minY : contentView.bounds.height - r.maxY
            if r.width > 0, r.height > 0 {
                out.append(ActivityRect(x: Double(r.minX), y: Double(y),
                                        width: Double(r.width), height: Double(r.height)))
            }
            return
        }
        for sub in view.subviews {
            collectInteractiveRects(in: sub, out: &out)
        }
    }

    private func isInteractiveControl(_ view: NSView) -> Bool {
        let cls = NSStringFromClass(type(of: view))
        if cls.contains("KeyViewProxy") || cls.contains("SwiftUIAppKitButton") {
            return true
        }
        if let c = view as? NSControl, c.isEnabled {
            if let tf = c as? NSTextField { return tf.isEditable || tf.action != nil }
            return true
        }
        return false
    }

    /// Replays a host-forwarded pointer event (top-left content coordinates) into the off-screen window.
    func sendPointer(phase: ActivityPointerPhase, point: CGPoint) {
        let winPt = NSPoint(x: point.x, y: contentView.bounds.height - point.y)
        let ts = ProcessInfo.processInfo.systemUptime
        let wn = window.windowNumber
        switch phase {
        case .down:
            guard let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [],
                                              timestamp: ts, windowNumber: wn, context: nil,
                                              eventNumber: nextEventNumber(), clickCount: 1, pressure: 1) else { return }
            inNestedModalTrack = true
            window.sendEvent(ev)
            inNestedModalTrack = false
        case .drag:
            guard let ev = NSEvent.mouseEvent(with: .leftMouseDragged, location: winPt, modifierFlags: [],
                                              timestamp: ts, windowNumber: wn, context: nil,
                                              eventNumber: nextEventNumber(), clickCount: 1, pressure: 1) else { return }
            if inNestedModalTrack { NSApp.postEvent(ev, atStart: false) } else { window.sendEvent(ev) }
        case .up:
            guard let ev = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [],
                                              timestamp: ts, windowNumber: wn, context: nil,
                                              eventNumber: nextEventNumber(), clickCount: 1, pressure: 0) else { return }
            if inNestedModalTrack { NSApp.postEvent(ev, atStart: false) } else { window.sendEvent(ev) }
        case .hoverMove:
            if !isPointerInside {
                isPointerInside = true
                if let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: winPt, modifierFlags: [],
                                                      timestamp: ts, windowNumber: wn, context: nil,
                                                      eventNumber: nextEventNumber(), trackingNumber: 0, userData: nil) {
                    window.sendEvent(enter)
                }
            }
            if let move = NSEvent.mouseEvent(with: .mouseMoved, location: winPt, modifierFlags: [],
                                             timestamp: ts, windowNumber: wn, context: nil,
                                             eventNumber: nextEventNumber(), clickCount: 0, pressure: 0) {
                window.sendEvent(move)
            }
        case .hoverExit:
            guard isPointerInside else { return }
            isPointerInside = false
            if let exit = NSEvent.enterExitEvent(with: .mouseExited, location: winPt, modifierFlags: [],
                                                 timestamp: ts, windowNumber: wn, context: nil,
                                                 eventNumber: nextEventNumber(), trackingNumber: 0, userData: nil) {
                window.sendEvent(exit)
            }
        }
    }

    /// Replays a scroll gesture at top-left content coordinates (scrolls NSScrollView directly or forwards CGEvent).
    func sendScroll(point: CGPoint, deltaX: CGFloat, deltaY: CGFloat) {
        let winPt = NSPoint(x: point.x, y: contentView.bounds.height - point.y)
        let viewPt = contentView.convert(winPt, from: nil)
        if let sv = findScrollView(at: viewPt, in: contentView) {
            let clip = sv.contentView
            let docSize = sv.documentView?.bounds.size ?? .zero
            let clipSize = clip.bounds.size
            let maxX = max(0, docSize.width - clipSize.width)
            let maxY = max(0, docSize.height - clipSize.height)
            let cur = clip.bounds.origin
            let nx = min(max(0, cur.x - deltaX), maxX)
            let ny = clip.isFlipped ? min(max(0, cur.y - deltaY), maxY) : min(max(0, cur.y + deltaY), maxY)
            clip.scroll(to: NSPoint(x: nx, y: ny))
            sv.reflectScrolledClipView(clip)
            return
        }
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                               wheel1: Int32(deltaY.rounded()), wheel2: Int32(deltaX.rounded()), wheel3: 0) else { return }
        let mainH = NSScreen.screens.first?.frame.height ?? 1080
        cg.location = CGPoint(x: winPt.x, y: mainH - winPt.y)
        if let ev = NSEvent(cgEvent: cg), let target = contentView.hitTest(viewPt) {
            target.scrollWheel(with: ev)
        }
    }

    private func findScrollView(at pointInContent: NSPoint, in view: NSView) -> NSScrollView? {
        guard !view.isHidden, view.alphaValue > 0.01 else { return nil }
        let local = view.convert(pointInContent, from: contentView)
        guard view.bounds.contains(local) else { return nil }
        for sub in view.subviews.reversed() {
            if let sv = findScrollView(at: pointInContent, in: sub) { return sv }
        }
        return view as? NSScrollView
    }

    private func nextEventNumber() -> Int {
        eventCounter += 1
        return eventCounter
    }

    func close() {
        if let obs = updateObserver {
            NotificationCenter.default.removeObserver(obs)
            updateObserver = nil
        }
        if inNestedModalTrack,
           let up = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil,
                                       eventNumber: nextEventNumber(), clickCount: 1, pressure: 0) {
            NSApp.postEvent(up, atStart: true)
        }
        onLayoutChange = nil
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
}
