// Off-screen render surface for IslandActivityKit clients (compiled into ClientKit and GGApp).
// Renders an NSView (or SwiftUI view wrapped in NSHostingView on AppKit clients) inside an invisible
// off-screen borderless window so QuartzCore commits a CAContext that ControlCenter's CALayerHost
// can display across processes (proven by spikes-2026-11-30/probe.swift).
import AppKit
import QuartzCore
#if !GGAPP_NO_NSHOSTINGVIEW
import SwiftUI
#endif

/// Keeps the off-screen window at (-20000, -20000) without AppKit clamping it back onto a visible screen.
private final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor final class RenderSurface {
    private static let offscreenOrigin = NSPoint(x: -20000, y: -20000)

    let window: NSWindow
    private let contentView: NSView
    private let maxSize: CGSize
    private let fixedHeight: CGFloat?
    private let fallbackSize: CGSize

    /// Off-screen borderless window at x = -20000, y = -20000 hosting `contentView` (works in AppKit and Mac Catalyst).
    init(contentView: NSView, maxSize: CGSize, fixedHeight: CGFloat?) {
        self.maxSize = maxSize
        self.fixedHeight = fixedHeight
        self.contentView = contentView
        self.fallbackSize = contentView.frame.size
        let initial = NSRect(origin: Self.offscreenOrigin,
                             size: CGSize(width: max(1, maxSize.width), height: max(1, fixedHeight ?? maxSize.height)))
        let w = OffscreenWindow(contentRect: initial, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.isExcludedFromWindowsMenu = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .stationary, .fullScreenAuxiliary]
        w.alphaValue = 1
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = contentView
        self.window = w
        _ = measure()
        w.orderFrontRegardless()
    }

    #if !GGAPP_NO_NSHOSTINGVIEW
    /// Off-screen borderless window at x = -20000, y = -20000 with an NSHostingView(rootView: view).
    convenience init(view: AnyView, maxSize: CGSize, fixedHeight: CGFloat?) {
        let hostingView = NSHostingView(rootView: view)
        // Keep intrinsicContentSize for fittingSize measurement without minSize/maxSize forcing window resize.
        hostingView.sizingOptions = [.intrinsicContentSize]
        self.init(contentView: hostingView, maxSize: maxSize, fixedHeight: fixedHeight)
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
        let w = rawW.isFinite && rawW > 0 ? min(max(rawW, 1), max(maxSize.width, 1)) : 1
        let h: CGFloat
        if let fixedHeight {
            h = max(fixedHeight, 1)
        } else {
            h = rawH.isFinite && rawH > 0 ? min(max(rawH, 1), max(maxSize.height, 1)) : 1
        }
        let size = CGSize(width: w, height: h)
        window.setFrame(NSRect(origin: Self.offscreenOrigin, size: size), display: true)
        contentView.frame = NSRect(origin: .zero, size: size)
        contentView.layoutSubtreeIfNeeded()
        return size
    }

    /// Id of the CAContext whose `layer` is the root of the content view's layer tree; 0 until AppKit has committed.
    func contextID() -> UInt32 {
        var root = contentView.layer
        while let sup = root?.superlayer { root = sup }
        guard let root,
              let cls = NSClassFromString("CAContext") as? NSObject.Type,
              let all = cls.perform(NSSelectorFromString("allContexts"))?.takeUnretainedValue() as? [NSObject] else {
            return 0
        }
        for ctx in all {
            if let layer = ctx.value(forKey: "layer") as? CALayer, layer === root {
                return (ctx.value(forKey: "contextId") as? NSNumber)?.uint32Value ?? 0
            }
        }
        return 0
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
}
