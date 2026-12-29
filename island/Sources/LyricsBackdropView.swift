import AppKit
import CoreImage
import Metal
import QuartzCore
import SwiftUI

enum LyricsBackdropMetrics {
    static let crossfadeDuration = 0.8
    static let steadyFPS: Float = 15
    static let transitionFPS: Float = 30

    static func frameStep(elapsed: Double, reduceMotion: Bool) -> Double {
        min(max(elapsed, 0), 0.25) * (reduceMotion ? 0.1 : 1)
    }
    static let notchFeather: [CGFloat] = (0...8).map { CGFloat($0) / 8 }

    static func notchMaskStops(sensorHeight: CGFloat, cardHeight: CGFloat)
        -> (solidEnd: CGFloat, featherEnd: CGFloat, normalizedStops: [CGFloat]) {
        let h = max(cardHeight, 1)
        let solidEnd = min(max(sensorHeight, 34) + 4, h)
        let featherEnd = min(solidEnd + 46, h)
        return (solidEnd, featherEnd, [0, solidEnd / h, featherEnd / h])
    }
}

// MediaCoreUI.Backdrop wide lyrics recipe (docs/RE-27-LYRICS.md §8.1).
// Keep the intermediate RGB extended until the three rotating images have been blurred together.
enum LyricsBackdropRenderer {
    static let queue = DispatchQueue(label: "com.goldengate.island.lyricsBackdrop", qos: .userInitiated)
    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [.workingColorSpace: NSNull(), .workingFormat: CIFormat.RGBAh,
                                              .cacheIntermediates: false]
        if let device = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: device, options: options) }
        return CIContext(options: options)
    }()

    // Read the installed asset once. The 32 blue slices are stacked vertically, red varies fastest.
    @MainActor static let cube: Data? = {
        guard let bundle = Bundle(path: "/System/Library/PrivateFrameworks/MediaCoreUI.framework"),
              let image = bundle.image(forResource: "BackdropLUT")?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              image.width == 32, image.height == 1024 else { return nil }
        var pixels = [UInt8](repeating: 0, count: 32 * 1024 * 4)
        guard let ctx = CGContext(data: &pixels, width: 32, height: 1024, bitsPerComponent: 8, bytesPerRow: 128,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 1024))
        return pixels.map { Float($0) / 255 }.withUnsafeBytes { Data($0) }
    }()

    @MainActor static let pinch: LyricsPinch? = {
        guard let cube, let device = MTLCreateSystemDefaultDevice() else { return nil }
        return LyricsPinch(device: device, cube: cube)
    }()

    static func render(_ source: CIImage, previous: CIImage?, blend: Double, time: Double, cube: Data?, pinch: LyricsPinch?, preset: Int) -> CGImage? {
        let art = previous?.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: source, kCIInputTimeKey: blend]) ?? source
        // Quarter-size working surface. Scale the 120 pt full-screen blur with the viewport, not the cover.
        let frame = CGRect(x: 0, y: 0, width: 89, height: 57)
        let saturated = art.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 2.4])
        func layer(_ index: Int, _ transform: CGAffineTransform) -> CIImage {
            let k = 0.5 - CGFloat(index) * 0.0075
            return saturated.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)
            ]).transformed(by: transform.scaledBy(x: 89 / art.extent.width, y: 89 / art.extent.height)
                .translatedBy(x: -art.extent.midX, y: -art.extent.midY))
        }
        let center = CGAffineTransform(translationX: frame.midX, y: frame.midY)
        let angle = 2 * Double.pi * time
        let base = center.rotated(by: angle / 120).scaledBy(x: 1.4, y: 1.4)
        // Core Image's y axis runs opposite to the flipped artwork surface.
        let left = center.translatedBy(x: -0.25 * frame.midX, y: -0.15 * frame.midY).rotated(by: angle / 70).scaledBy(x: 0.7, y: 0.7)
        let right = base.translatedBy(x: 0.7 * frame.midX, y: -0.7 * frame.midX).rotated(by: angle / 90).scaledBy(x: 0.7, y: 0.7)
        let composite = layer(2, right).composited(over: layer(1, left).composited(over: layer(0, base)))
        let blurred = composite.cropped(to: frame).clampedToExtent().applyingGaussianBlur(sigma: 120 * frame.height / 1080)
        if let output = pinch?.draw(blurred.cropped(to: frame), context: context, time: time, preset: preset) { return output }
        // Keep rotating and crossfading even when the installed mesh or Metal is unavailable.
        var result = blurred.cropped(to: frame).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.9, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.9, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.9, w: 0), "inputBiasVector": CIVector(x: 0.1, y: 0.1, z: 0.1, w: 0)
        ])
        if let cube { result = result.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": cube]) }
        return context.createCGImage(result, from: frame, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB), deferred: false)
    }
}

private final class BackdropDisplayLinkProxy: NSObject {
    weak var target: AppleLyricsBackdropView?
    @objc func step(_ link: CADisplayLink) { target?.handleDisplayLink(link) }
}

final class AppleLyricsBackdropView: NSView {
    override var isFlipped: Bool { true }
    private let notchVeil = CAGradientLayer()
    private var artwork: NSImage?
    private var source: CIImage?
    private var previous: CIImage?
    private var fadeStart: CFTimeInterval = 0
    private var isPlaying = false
    private var sensorHeight: CGFloat = 34
    private var reduceMotion = false
    private let preset: Int
    private var animationTime: Double = 0
    private var lastTick: CFTimeInterval?
    private var displayLink: CADisplayLink?
    private var rendering = false

    init(frame frameRect: NSRect, preset: Int = .random(in: 0..<5)) {
        self.preset = preset
        super.init(frame: frameRect)
        wantsLayer = true
        let root = CALayer()
        root.isGeometryFlipped = true
        root.masksToBounds = true
        root.backgroundColor = CGColor(gray: 0.15, alpha: 1)
        root.actions = ["contents": NSNull()]
        notchVeil.startPoint = CGPoint(x: 0.5, y: 0)
        notchVeil.endPoint = CGPoint(x: 0.5, y: 1)
        notchVeil.colors = [CGColor(gray: 0, alpha: 1)] + LyricsBackdropMetrics.notchFeather.map {
            CGColor(gray: 0, alpha: 1 - $0 * $0 * (3 - 2 * $0))
        }
        notchVeil.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull(), "hidden": NSNull()]
        root.addSublayer(notchVeil)
        layer = root
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { displayLink?.invalidate() }

    func configure(artwork: NSImage?, isPlaying: Bool, sensorHeight: CGFloat, maskHardwareNotch: Bool = false, reduceMotion: Bool) {
        self.isPlaying = isPlaying
        self.reduceMotion = reduceMotion
        self.sensorHeight = sensorHeight
        notchVeil.isHidden = !maskHardwareNotch
        updateNotchVeilLayout()
        if artwork !== self.artwork {
            self.artwork = artwork
            previous = window == nil || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? nil : source
            fadeStart = CACurrentMediaTime()
            if let cg = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let input = CIImage(cgImage: cg)
                let image = input.transformed(by: CGAffineTransform(scaleX: 128 / input.extent.width, y: 128 / input.extent.height))
                source = image
                if previous == nil {
                    layer?.contents = LyricsBackdropRenderer.render(image, previous: nil, blend: 1, time: animationTime, cube: LyricsBackdropRenderer.cube, pinch: LyricsBackdropRenderer.pinch, preset: preset)
                }
            } else {
                previous = nil
                source = nil
                layer?.contents = nil
            }
        }
        syncDisplayLink()
    }

    override func layout() {
        super.layout()
        updateNotchVeilLayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            lastTick = nil
            displayLink?.invalidate()
            displayLink = nil
        } else { syncDisplayLink() }
    }

    private func updateNotchVeilLayout() {
        guard !notchVeil.isHidden else { return }
        notchVeil.frame = bounds
        let stops = LyricsBackdropMetrics.notchMaskStops(sensorHeight: sensorHeight, cardHeight: bounds.height)
        let h = max(bounds.height, 1)
        notchVeil.locations = [0] + LyricsBackdropMetrics.notchFeather.map {
            NSNumber(value: Double((stops.solidEnd + (stops.featherEnd - stops.solidEnd) * $0) / h))
        }
    }

    private func syncDisplayLink() {
        guard window != nil, source != nil, previous != nil || (isPlaying && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast) else {
            lastTick = nil
            displayLink?.isPaused = true
            return
        }
        if displayLink == nil {
            let proxy = BackdropDisplayLinkProxy()
            proxy.target = self
            let link = self.displayLink(target: proxy, selector: #selector(BackdropDisplayLinkProxy.step(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        let fps = previous == nil ? LyricsBackdropMetrics.steadyFPS : LyricsBackdropMetrics.transitionFPS
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        displayLink?.isPaused = false
    }

    fileprivate func handleDisplayLink(_ link: CADisplayLink) {
        guard !rendering, let source else { return }
        if isPlaying, let lastTick {
            animationTime += LyricsBackdropMetrics.frameStep(elapsed: link.timestamp - lastTick, reduceMotion: reduceMotion)
        }
        lastTick = isPlaying ? link.timestamp : nil
        let progress = min(1, max(0, (link.timestamp - fadeStart) / LyricsBackdropMetrics.crossfadeDuration))
        if previous != nil && progress == 1 {
            previous = nil
            syncDisplayLink()
        }
        // Invert the x component of MediaCoreUI's cubic timing curve (0, 0, 0.3, 1).
        var t = sqrt(progress)
        for _ in 0..<3 where t > 0 { t -= (t * t * (0.9 + 0.1 * t) - progress) / (t * (1.8 + 0.3 * t)) }
        let blend = t * t * (3 - 2 * t)
        let cube = LyricsBackdropRenderer.cube
        let pinch = LyricsBackdropRenderer.pinch
        rendering = true
        LyricsBackdropRenderer.queue.async { [weak self, previous, animationTime, preset] in
            let frame = LyricsBackdropRenderer.render(source, previous: previous, blend: blend, time: animationTime, cube: cube, pinch: pinch, preset: preset)
            DispatchQueue.main.async {
                guard let self else { return }
                self.rendering = false
                if self.source === source, let frame { self.layer?.contents = frame }
            }
        }
    }
}

struct LyricsBackdropRepresentable: NSViewRepresentable {
    let artwork: NSImage?
    let isPlaying: Bool
    let sensorHeight: CGFloat
    var maskHardwareNotch: Bool = false
    let reduceMotion: Bool

    func makeNSView(context: Context) -> AppleLyricsBackdropView {
        let view = AppleLyricsBackdropView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: AppleLyricsBackdropView, context: Context) {
        nsView.configure(artwork: artwork, isPlaying: isPlaying, sensorHeight: sensorHeight, maskHardwareNotch: maskHardwareNotch, reduceMotion: reduceMotion)
    }
}
