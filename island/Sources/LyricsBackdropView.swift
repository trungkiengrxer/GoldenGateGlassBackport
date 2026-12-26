// Apple Music MediaCoreUI.Backdrop faithful animated colorful artwork backdrop for Expanded Lyrics (356 x 216).
// Verified contracts from macOS 26.6 / 27.3 MediaCoreUI (CompositeRenderer 0x22681c9f8, RotatingArtworkRenderer
// 0x22681f1b0, PinchRenderer 0x22681d0b4, Specs.Environment 0x226946c40, ArtworkLUT.png).
// Includes a full-width pure #000000 top veil covering the physical MacBook Pro camera notch (y = 0...sensorHeight + 4)
// so the cutout seam is never exposed.
import AppKit
import CoreImage
import QuartzCore
import SwiftUI

enum LyricsBackdropMetrics {
    struct LayerSpec: Equatable {
        let scale: CGFloat
        let offsetX: CGFloat
        let offsetY: CGFloat
        let timeScale: Double
        let parentIndex: Int?
    }

    // Verified MediaCoreUI.Backdrop (isBehindLyrics == true, wide 356 x 216, Dark Mode) constants [V].
    static let saturation: Double = 2.4
    static let fullScreenBlurRadius: CGFloat = 120.0
    static let thumbnailSize: Int = 64
    static let thumbnailBlurRadius: Double = 16.0
    static let blackScrimAlpha: Double = 0.50
    static let whiteScrimAlpha: Double = 0.10
    static let legibilityScrimOpacity: CGFloat = 0.22
    static let nullArtworkGray: Double = 0.30
    static let crossfadeDuration: CFTimeInterval = 0.8
    static let crossfadeControlPoints: (Float, Float, Float, Float) = (0.0, 0.0, 0.3, 1.0)
    static let warpTimingSpeed: Double = 3.5
    static let steadyFPS: Float = 15.0
    static let transitionFPS: Float = 30.0
    static let reduceMotionTimeScale: Double = 0.1

    // 3 rotating artwork layers (sub_226819dd0, sub_226819f20, 0x22681a080..0x22681a0d4) [V].
    static let layers: [LayerSpec] = [
        LayerSpec(scale: 1.4, offsetX: 0.0, offsetY: 0.0, timeScale: 120.0, parentIndex: nil),
        LayerSpec(scale: 0.7, offsetX: -0.25, offsetY: 0.15, timeScale: 70.0, parentIndex: nil),
        LayerSpec(scale: 0.7, offsetX: 0.70, offsetY: 0.70, timeScale: 90.0, parentIndex: 0),
    ]

    /// Organic warp oscillation (PinchRenderer 0x22681be64..0x22681be88): period = 2 * pi * 3.5 ≈ 21.99 s.
    static func warpMix(at time: Double) -> Double {
        (sin(time / warpTimingSpeed) + 1.0) * 0.5
    }

    /// Rotation angle in radians for a layer with revolution period `timeScale`.
    static func rotationAngle(at time: Double, timeScale: Double) -> Double {
        guard timeScale > 0 else { return 0 }
        return (2.0 * .pi * time) / timeScale
    }

    static let notchFeather: [CGFloat] = (0...8).map { CGFloat($0) / 8 }

    /// Full-width top pure-#000000 veil covering the physical camera notch (`y = 0 ... max(sensorHeight, 34) + 4`)
    /// and feathering smoothly over `+46 pt` into the colorful backdrop below.
    static func notchMaskStops(
        sensorHeight: CGFloat,
        cardHeight: CGFloat
    ) -> (solidEnd: CGFloat, featherEnd: CGFloat, normalizedStops: [CGFloat]) {
        let h = max(cardHeight, 1)
        let solidEnd = min(max(sensorHeight, 34) + 4, h)
        let featherEnd = min(solidEnd + 46, h)
        return (solidEnd, featherEnd, [0.0, solidEnd / h, featherEnd / h])
    }

    /// Apple MediaCoreUI `rotation_fragment` + `pinch_fragment` + `BackdropLUT` (Assets.car/ArtworkLUT.png) color transform:
    /// dark-mode black scrim (0.50), BT.709 saturation (2.4x), white scrim lift (0.10), and neon Red/Blue gamut rolloff
    /// matching measured ArtworkLUT.png endpoints: Red (1,0,0) -> (0.694, 0.055, 0.059), Blue (0,0,1) -> (0.035, 0.035, 0.710),
    /// grayscale & secondary hues preserved at identity.
    static func applyColorTreatment(r: Double, g: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        func clamp01(_ v: Double) -> Double { min(max(v, 0), 1) }

        // 1. Dark-mode black scrim (mix with black by 0.50).
        let keep = 1.0 - blackScrimAlpha
        let sr = clamp01(r) * keep
        let sg = clamp01(g) * keep
        let sb = clamp01(b) * keep

        // 2. BT.709 saturation matrix (0.2126, 0.7152, 0.0722) at 2.4x.
        let lum = 0.2126 * sr + 0.7152 * sg + 0.0722 * sb
        let satR = clamp01(lum + saturation * (sr - lum))
        let satG = clamp01(lum + saturation * (sg - lum))
        let satB = clamp01(lum + saturation * (sb - lum))

        // 3. pinch_fragment subtle white scrim lift (0.10).
        let w = whiteScrimAlpha
        let wr = satR + (1.0 - satR) * w
        let wg = satG + (1.0 - satG) * w
        let wb = satB + (1.0 - satB) * w

        // 4. BackdropLUT neon Red/Blue gamut rolloff.
        let redExcess = max(0.0, wr - max(wg, wb))
        let blueExcess = max(0.0, wb - max(wr, wg))
        let lr = clamp01(wr - 0.306 * redExcess + 0.035 * blueExcess)
        let lg = clamp01(wg + 0.055 * redExcess + 0.035 * blueExcess)
        let lb = clamp01(wb + 0.059 * redExcess - 0.290 * blueExcess)
        return (lr, lg, lb)
    }
}

private struct ProcessedBackdropImages {
    let base: CGImage?
    let radialBlob: CGImage?
}

private enum LyricsBackdropImageProcessor {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let queue = DispatchQueue(label: "com.goldengate.island.lyricsBackdrop", qos: .userInitiated)

    static func processAsync(artwork: NSImage?, completion: @escaping (ProcessedBackdropImages) -> Void) {
        let sourceCG = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        queue.async {
            let result = process(cgImage: sourceCG)
            DispatchQueue.main.async { completion(result) }
        }
    }

    static func processSync(artwork: NSImage?) -> ProcessedBackdropImages {
        let sourceCG = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        return process(cgImage: sourceCG)
    }

    private static func process(cgImage: CGImage?) -> ProcessedBackdropImages {
        let side = LyricsBackdropMetrics.thumbnailSize
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: side * side * 4)

        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return ProcessedBackdropImages(base: nil, radialBlob: nil) }

        if let cgImage {
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let r = Double(pixels[i]) / 255.0
                let g = Double(pixels[i + 1]) / 255.0
                let b = Double(pixels[i + 2]) / 255.0
                let treated = LyricsBackdropMetrics.applyColorTreatment(r: r, g: g, b: b)
                pixels[i] = UInt8((treated.r * 255.0).rounded())
                pixels[i + 1] = UInt8((treated.g * 255.0).rounded())
                pixels[i + 2] = UInt8((treated.b * 255.0).rounded())
                pixels[i + 3] = 255
            }
        } else {
            let gVal = LyricsBackdropMetrics.nullArtworkGray * (1.0 - LyricsBackdropMetrics.blackScrimAlpha)
            let byte = UInt8((min(max(gVal, 0), 1) * 255.0).rounded())
            for i in stride(from: 0, to: pixels.count, by: 4) {
                pixels[i] = byte
                pixels[i + 1] = byte
                pixels[i + 2] = byte
                pixels[i + 3] = 255
            }
        }

        guard let treatedCG = ctx.makeImage() else { return ProcessedBackdropImages(base: nil, radialBlob: nil) }
        guard cgImage != nil else { return ProcessedBackdropImages(base: treatedCG, radialBlob: makeRadialBlob(from: treatedCG, side: side)) }

        let extent = CGRect(x: 0, y: 0, width: side, height: side)
        let ciImage = CIImage(cgImage: treatedCG)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: LyricsBackdropMetrics.thumbnailBlurRadius)
            .cropped(to: extent)
        let blurred = ciContext.createCGImage(ciImage, from: extent) ?? treatedCG
        return ProcessedBackdropImages(base: blurred, radialBlob: makeRadialBlob(from: blurred, side: side))
    }

    /// Pre-bakes a smooth cosine radial alpha falloff (`alpha = 0` for `r >= 0.94`, strictly inside the inscribed
    /// circle) into `layer1`/`layer2` so rotating secondary artwork blobs blend organically with zero rectangular seams.
    private static func makeRadialBlob(from source: CGImage, side: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return source }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))

        let invSide = 1.0 / Double(side)
        for y in 0..<side {
            let ny = ((Double(y) + 0.5) * invSide) * 2.0 - 1.0
            for x in 0..<side {
                let nx = ((Double(x) + 0.5) * invSide) * 2.0 - 1.0
                let t = min(max(hypot(nx, ny) / 0.94, 0.0), 1.0)
                let alpha = 0.5 * (1.0 + cos(.pi * t))
                let idx = (y * side + x) * 4
                pixels[idx] = UInt8((Double(pixels[idx]) * alpha).rounded())
                pixels[idx + 1] = UInt8((Double(pixels[idx + 1]) * alpha).rounded())
                pixels[idx + 2] = UInt8((Double(pixels[idx + 2]) * alpha).rounded())
                pixels[idx + 3] = UInt8((255.0 * alpha).rounded())
            }
        }
        return ctx.makeImage() ?? source
    }
}

private final class BackdropDisplayLinkProxy: NSObject {
    weak var target: AppleLyricsBackdropView?

    init(target: AppleLyricsBackdropView) {
        self.target = target
    }

    @objc func step(_ link: CADisplayLink) {
        target?.handleDisplayLink(link)
    }
}

final class AppleLyricsBackdropView: NSView {
    private final class ArtworkLayerGroup {
        let container = CALayer()
        let layer0 = CALayer()
        let layer1 = CALayer()
        let layer2 = CALayer()

        init(images: ProcessedBackdropImages) {
            container.masksToBounds = true
            container.isGeometryFlipped = true
            layer0.contents = images.base
            layer1.contents = images.radialBlob
            layer2.contents = images.radialBlob
            for layer in [layer0, layer1, layer2] {
                layer.contentsGravity = .resizeAspectFill
                layer.magnificationFilter = .linear
                layer.minificationFilter = .linear
                layer.actions = [
                    "position": NSNull(),
                    "bounds": NSNull(),
                    "transform": NSNull(),
                    "opacity": NSNull(),
                ]
            }
            layer1.opacity = 0.85
            layer2.opacity = 0.85
            // models[2] is parented to models[0] (inherits 120 s rotation + own 90 s spin) [V].
            layer0.addSublayer(layer2)
            container.addSublayer(layer0)
            container.addSublayer(layer1)
        }

        func layout(in bounds: CGRect, at time: Double) {
            container.frame = bounds
            let side = max(bounds.width, bounds.height)
            guard side > 0 else { return }

            let specs = LyricsBackdropMetrics.layers
            let warp = LyricsBackdropMetrics.warpMix(at: time)
            let w0 = CGFloat(1.0 + 0.04 * (warp - 0.5))
            let w12 = CGFloat(1.0 + 0.08 * (warp - 0.5))

            let s0 = side * specs[0].scale
            let s1 = side * specs[1].scale
            let s2 = side * specs[2].scale

            let a0 = CGFloat(LyricsBackdropMetrics.rotationAngle(at: time, timeScale: specs[0].timeScale))
            let a1 = CGFloat(LyricsBackdropMetrics.rotationAngle(at: time, timeScale: specs[1].timeScale))
            let a2 = CGFloat(LyricsBackdropMetrics.rotationAngle(at: time, timeScale: specs[2].timeScale))

            layer0.bounds = CGRect(x: 0, y: 0, width: s0, height: s0)
            layer0.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer0.transform = CATransform3DScale(CATransform3DMakeRotation(a0, 0, 0, 1), w0, w0, 1)

            layer1.bounds = CGRect(x: 0, y: 0, width: s1, height: s1)
            layer1.position = CGPoint(
                x: bounds.midX + specs[1].offsetX * side,
                y: bounds.midY + specs[1].offsetY * side
            )
            layer1.transform = CATransform3DScale(CATransform3DMakeRotation(a1, 0, 0, 1), w12, w12, 1)

            layer2.bounds = CGRect(x: 0, y: 0, width: s2, height: s2)
            layer2.position = CGPoint(
                x: s0 * 0.5 + specs[2].offsetX * side * 0.5,
                y: s0 * 0.5 + specs[2].offsetY * side * 0.5
            )
            layer2.transform = CATransform3DScale(CATransform3DMakeRotation(a2, 0, 0, 1), w12, w12, 1)
        }
    }

    override var isFlipped: Bool { true }

    private let groupsHost = CALayer()
    private let legibilityScrim = CALayer()
    private let notchVeil = CAGradientLayer()

    private var currentGroup: ArtworkLayerGroup?
    private var outgoingGroup: ArtworkLayerGroup?
    private var crossfadeCleanupWork: DispatchWorkItem?
    private var crossfadeEndMediaTime: CFTimeInterval = 0

    private var lastArtworkID: ObjectIdentifier?
    private var hasConfiguredArtwork = false
    private var artworkGeneration: UInt64 = 0

    private var isPlaying = false
    private var sensorHeight: CGFloat = 34
    private var maskHardwareNotch = false
    private var reduceMotion = false

    private var animationTime: Double = 0
    private var lastTickTimestamp: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: BackdropDisplayLinkProxy?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        crossfadeCleanupWork?.cancel()
        teardownDisplayLink()
    }

    private func setupLayers() {
        let root = CALayer()
        root.isGeometryFlipped = true
        root.masksToBounds = true
        root.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

        groupsHost.isGeometryFlipped = true
        groupsHost.masksToBounds = true
        groupsHost.actions = ["bounds": NSNull(), "position": NSNull()]

        legibilityScrim.backgroundColor = CGColor(
            srgbRed: 0,
            green: 0,
            blue: 0,
            alpha: LyricsBackdropMetrics.legibilityScrimOpacity
        )
        legibilityScrim.actions = ["bounds": NSNull(), "position": NSNull()]

        // Full-width top pure-#000000 veil camouflaging the physical MacBook Pro camera notch.
        // Inside flipped root layer (root.isGeometryFlipped = true), default CAGradientLayer maps y = 0.0 to top.
        notchVeil.startPoint = CGPoint(x: 0.5, y: 0.0)
        notchVeil.endPoint = CGPoint(x: 0.5, y: 1.0)
        // Smoothstep feather: a linear ramp shows a faint band right under the hole, where the solid black ends.
        notchVeil.colors = [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)] + LyricsBackdropMetrics.notchFeather.map {
            CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1 - $0 * $0 * (3 - 2 * $0))
        }
        notchVeil.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull()]

        root.addSublayer(groupsHost)
        root.addSublayer(legibilityScrim)
        root.addSublayer(notchVeil)
        self.layer = root
    }

    func configure(artwork: NSImage?, isPlaying: Bool, sensorHeight: CGFloat, maskHardwareNotch: Bool = false, reduceMotion: Bool) {
        self.isPlaying = isPlaying
        self.reduceMotion = reduceMotion
        if abs(self.sensorHeight - sensorHeight) > 0.01 || self.maskHardwareNotch != maskHardwareNotch {
            self.sensorHeight = sensorHeight
            self.maskHardwareNotch = maskHardwareNotch
            updateNotchVeilLayout()
        }

        let nextID = artwork.map(ObjectIdentifier.init)
        if !hasConfiguredArtwork || nextID != lastArtworkID {
            let isFirstPaint = !hasConfiguredArtwork
            hasConfiguredArtwork = true
            lastArtworkID = nextID
            artworkGeneration &+= 1
            let gen = artworkGeneration

            if isFirstPaint {
                let processed = LyricsBackdropImageProcessor.processSync(artwork: artwork)
                installInitialGroup(images: processed)
            } else {
                LyricsBackdropImageProcessor.processAsync(artwork: artwork) { [weak self] processed in
                    guard let self, self.artworkGeneration == gen else { return }
                    self.crossfadeToGroup(images: processed)
                }
            }
        }

        syncDisplayLink()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        groupsHost.frame = bounds
        legibilityScrim.frame = bounds
        updateNotchVeilLayout()
        currentGroup?.layout(in: bounds, at: animationTime)
        outgoingGroup?.layout(in: bounds, at: animationTime)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            teardownDisplayLink()
        } else {
            syncDisplayLink()
        }
    }

    private func updateNotchVeilLayout() {
        notchVeil.isHidden = !maskHardwareNotch
        guard maskHardwareNotch else { return }
        notchVeil.frame = bounds
        let stops = LyricsBackdropMetrics.notchMaskStops(sensorHeight: sensorHeight, cardHeight: bounds.height)
        let h = max(bounds.height, 1)
        notchVeil.locations = [0] + LyricsBackdropMetrics.notchFeather.map {
            NSNumber(value: Double((stops.solidEnd + (stops.featherEnd - stops.solidEnd) * $0) / h))
        }
    }

    private func installInitialGroup(images: ProcessedBackdropImages) {
        crossfadeCleanupWork?.cancel()
        crossfadeCleanupWork = nil
        outgoingGroup?.container.removeFromSuperlayer()
        outgoingGroup = nil
        currentGroup?.container.removeFromSuperlayer()

        let group = ArtworkLayerGroup(images: images)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        groupsHost.addSublayer(group.container)
        group.layout(in: bounds, at: animationTime)
        CATransaction.commit()
        currentGroup = group
    }

    private func crossfadeToGroup(images: ProcessedBackdropImages) {
        crossfadeCleanupWork?.cancel()
        crossfadeCleanupWork = nil
        outgoingGroup?.container.removeFromSuperlayer()
        outgoingGroup = currentGroup

        let incoming = ArtworkLayerGroup(images: images)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        incoming.container.opacity = 1.0
        groupsHost.addSublayer(incoming.container)
        incoming.layout(in: bounds, at: animationTime)
        CATransaction.commit()
        currentGroup = incoming

        let duration = LyricsBackdropMetrics.crossfadeDuration
        let cp = LyricsBackdropMetrics.crossfadeControlPoints
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 0.0
        anim.toValue = 1.0
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(controlPoints: cp.0, cp.1, cp.2, cp.3)
        incoming.container.add(anim, forKey: "backdropCrossfade")

        crossfadeEndMediaTime = CACurrentMediaTime() + duration
        syncDisplayLink()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.outgoingGroup?.container.removeFromSuperlayer()
            self.outgoingGroup = nil
            self.crossfadeCleanupWork = nil
            self.syncDisplayLink()
        }
        crossfadeCleanupWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05, execute: work)
    }

    private func syncDisplayLink() {
        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let inCrossfade = CACurrentMediaTime() < crossfadeEndMediaTime
        let shouldRun = window != nil && !increaseContrast && (isPlaying || inCrossfade)

        guard shouldRun else {
            displayLink?.isPaused = true
            lastTickTimestamp = 0
            return
        }

        if displayLink == nil {
            let proxy = BackdropDisplayLinkProxy(target: self)
            let link = self.displayLink(target: proxy, selector: #selector(BackdropDisplayLinkProxy.step(_:)))
            link.add(to: .main, forMode: .common)
            displayLinkProxy = proxy
            displayLink = link
        }

        let targetFPS = inCrossfade ? LyricsBackdropMetrics.transitionFPS : LyricsBackdropMetrics.steadyFPS
        displayLink?.preferredFrameRateRange = CAFrameRateRange(
            minimum: LyricsBackdropMetrics.steadyFPS,
            maximum: LyricsBackdropMetrics.transitionFPS,
            preferred: targetFPS
        )
        displayLink?.isPaused = false
    }

    private func teardownDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        lastTickTimestamp = 0
    }

    fileprivate func handleDisplayLink(_ link: CADisplayLink) {
        let ts = link.timestamp
        if lastTickTimestamp > 0 {
            let rawDT = min(max(ts - lastTickTimestamp, 0), 0.25)
            let dt = reduceMotion ? rawDT * LyricsBackdropMetrics.reduceMotionTimeScale : rawDT
            animationTime += dt
        }
        lastTickTimestamp = ts

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        currentGroup?.layout(in: bounds, at: animationTime)
        outgoingGroup?.layout(in: bounds, at: animationTime)
        CATransaction.commit()

        if crossfadeEndMediaTime > 0 && CACurrentMediaTime() >= crossfadeEndMediaTime {
            crossfadeEndMediaTime = 0
            syncDisplayLink()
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
        view.configure(artwork: artwork, isPlaying: isPlaying, sensorHeight: sensorHeight, maskHardwareNotch: maskHardwareNotch, reduceMotion: reduceMotion)
        return view
    }

    func updateNSView(_ nsView: AppleLyricsBackdropView, context: Context) {
        nsView.configure(artwork: artwork, isPlaying: isPlaying, sensorHeight: sensorHeight, maskHardwareNotch: maskHardwareNotch, reduceMotion: reduceMotion)
    }
}
