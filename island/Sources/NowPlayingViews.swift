// Now Playing island content with the 27.3 NowPlayingUI / MediaCoreUI metrics (docs/RE-27-NOWPLAYING.md; addresses are
// in dyld-extract/NowPlayingUI and dyld-extract/MediaCoreUI of 26C5047e). [I] = inferred, [?] = placeholder.
import AppKit
import QuartzCore
import SwiftUI

func colorMatrixLayoutFailure(size: UInt, stride: UInt, flags: UInt32) -> String? {
    // island.tsv I19._ColorMatrix.layout (25G72 row 63): 80/80, alignment4, flags0x20003.
    size == 80 && stride == 80 && flags == 0x20003 ? nil : "wrong _ColorMatrix value witness layout"
}

func colorMatrixFailure(symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
    let handle = dlopen("/System/Library/Frameworks/SwiftUI.framework/SwiftUI", RTLD_LAZY)
    // island.tsv I19 SwiftUICore named SPI rows 57-59; metadata/VWT association in I19._ColorMatrix.layout.
    if let failure = ggSymbolsFailure(handle, ["$s7SwiftUI4ViewPAAE12_colorMatrixyQrAA06_ColorE0VF",
        "$s7SwiftUI4ViewPAAE12_colorMatrixyQrAA06_ColorE0VFQOMQ", "$s7SwiftUI12_ColorMatrixVACycfC"], symbols: symbols) { return failure }
    guard let metadata = symbols(handle, "$s7SwiftUI12_ColorMatrixVN") else { return "missing _ColorMatrix metadata" }
    let witness = metadata.advanced(by: -MemoryLayout<UnsafeRawPointer>.size).load(as: UnsafeRawPointer.self)
    return colorMatrixLayoutFailure(size: witness.load(fromByteOffset: 64, as: UInt.self),
                                    stride: witness.load(fromByteOffset: 72, as: UInt.self),
                                    flags: witness.load(fromByteOffset: 80, as: UInt32.self))
}

private let colorMatrixAvailable = colorMatrixFailure() == nil

enum NowPlayingExpandedTapAction: Equatable { case openApp(String?), collapse, ignore }

enum NowPlayingMetrics {
    // Compact leading: NowPlayingLeadingActivitySurface.body 0x2a166ac4c (values for a non-zero obstruction).
    static let compactArtwork: CGFloat = 20, compactArtworkPadding: CGFloat = 4, compactArtworkRadius: CGFloat = 5
    static let placeholderFontSize: CGFloat = 10
    static let artworkShadow = (opacity: 0.6, radius: CGFloat(3), y: CGFloat(1))
    // Compact trailing: Waveform(size: .compact) = WaveformSize.custom(16) + padding(.all, 4) (0x2a167a8c8, 0x2a1654c94).
    static let compactWaveform: CGFloat = 16, compactWaveformPadding: CGFloat = 4
    static let waveformMaxFPS = 30.0                                     // WaveformFramerateSettings.custom(5...30, 24)
    static let waveformBackdropBlur: CGFloat = 6                         // ArtworkBackdropView blur 0x2268c29dc (0x4018...)

    // FlippingArtworkView (compact and expanded artwork). A new artwork image flips the face 180 degrees around y; the
    // image swaps just before edge-on, then appears blurred with a white glow that fades out. Same artwork, no flip
    // (27.3 footage 776.65 / 777.35 / 780.0 s: three track changes on one album, the artwork never turns).
    static let flipAnimation = Animation.interpolatingSpring(mass: 1.25, stiffness: 300, damping: 25, initialVelocity: 0)
        .speed(0.5)                                                      // 0x2a1613d80, Transaction at 0x2a161315c
    static let flipSwapLead = 0.05                                       // AnimatableFlipRotation.swapLead (body 0x2a16119e0)
    static let flipPerspective: CGFloat = 0.1                            // rotation3DEffect axis (0, 1, 0) 0x2a160de78
    static let revealBlur = 15.0                                         // blur set on reveal, then animated to 0
    static let glowIntensity = 0.3                                       // ArtworkGlowModifier intensity, .plusLighter
    static let revealAnimation = Animation.easeOut(duration: 0.15)       // blur 15 -> 0, glow on -> off (0x2a1613e28)
    static let placeholderFade = Animation.easeInOut(duration: 0.25)     // no image: fade to placeholder (0x2a1613e04)
    static let flipBackwardTimeout = 3.0                                 // [?] FlipDirectionTracker.timeout (Duration not read)
    // ArtworkLegibilityModifier 0x2a160ec84: backdrop colorMatrix, grey 0.402 at alpha 0.198 - luminance (lifts dark
    // artwork off the black island).
    static let legibilityMatrix: _ColorMatrix = {
        var m = _ColorMatrix()
        (m.m11, m.m22, m.m33, m.m44) = (0, 0, 0, 0.198)
        (m.m15, m.m25, m.m35) = (0.402, 0.402, 0.402)
        (m.m41, m.m42, m.m43) = (-0.213, -0.715, -0.072)
        return m
    }()

    /// Angle shown by AnimatableFlipRotation: flipAngle minus whole half turns (rounded away from zero, frinta).
    static func flipDisplayAngle(_ angle: Double) -> Double { angle - (angle / 180).rounded() * 180 }

    /// Face whose image must swap in at this animated angle, nil before swapLead x 180 degrees ahead of the midpoint.
    static func flipSwapFace(angle: Double, target: Double, lastFace: Int) -> Int? {
        let face = Int((target / 180).rounded())
        guard face != lastFace else { return nil }
        let mid = Double(lastFace + face) * 0.5 * 180, lead = flipSwapLead * 180
        return (face > lastFace ? angle >= mid - lead : angle <= mid + lead) ? face : nil
    }

    /// Faces turned per flip: forward -180 degrees, backward (after "previous") +180 (fcsel at 0x2a1613468).
    static func flipStep(backward: Bool) -> Int { backward ? 1 : -1 }

    // Expanded: NowPlayingActivitySurface.body 0x2a1673ce4 and NowPlayingActivitySessionView (solo layout).
    static let expandedWidth: CGFloat = 286                              // frame(width: 286) [V], DynamicEnabler 286
    // Margins 16 on all sides: NowPlayingActivityContext default margins 16 (0x2a167ee28) [V]; footage drlYGnbWurM
    // 775.9 s artwork at 15.9 from the left/top, waveform frame ending 16.3 from the right, controls 16.3 above the
    // bottom; Apple's PROLED image 15.5 / 14.6. (11 = hostedSceneMetrics.expanded.layoutMargin is not what reaches it.)
    static let margin: CGFloat = 16
    // Artwork 50 on screen: drlYGnbWurM 775.9 s 50.3 (laid out at 16...66, the title starts 10 after it), paused 778.5 s
    // 40 = 0.8 x 50 about the same centre (41, 41); XWXKHTb6o3w 703.47 s 50.7; Apple's image 50.7. [?] The solo frame
    // literal is 55 (first / multiple 42, radius 12 / 7) at 0x2a166e378; what turns it into 50 is not read.
    static let artwork: CGFloat = 50, artworkRadius: CGFloat = 12
    static let artworkFrame = CGRect(x: margin, y: margin, width: artwork, height: artwork)
    static func expandedTapAction(at point: CGPoint, bundleID: String?, lockMode: LockScreenMode) -> NowPlayingExpandedTapAction {
        if artworkFrame.contains(point) {
            return LockScreenPolicy.allowsAction(.openApp, mode: lockMode) ? .openApp(bundleID) : .ignore
        }
        return .collapse
    }
    static let appIcon: CGFloat = 16, appIconOffset: CGFloat = 2         // 0x2a166f074 (16, 16), (2, 2) [I placement]
    /// AppIcon(AppIconViewModel(appBundleIdentifier:)) overlays the artwork, but no footage of Apple Music shows it
    /// (drlYGnbWurM, XWXKHTb6o3w, Apple's image). [?] The condition is not read: hidden for Music only.
    static func showsAppIcon(bundleID: String?) -> Bool { bundleID != nil && bundleID != "com.apple.Music" }
    static let metadataPadding: CGFloat = 10                             // padding(.horizontal, 10)
    /// Title / artist line pitch: 15.8 in drlYGnbWurM, 15.4 in Apple's image, i.e. the 13 pt font's own line height
    /// (ascender - descender, no leading). SwiftUI on macOS 26 makes the line 18 with the glyphs at its top, so each line
    /// gets a top-aligned frame of this height (baseline 13 below the line top, footage 13.05).
    static let metadataLine: CGFloat = {
        // The text-style font reports 18 (its line height); the plain system font of that size has no extra leading.
        let f = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .headline).pointSize)
        return ceil(f.ascender - f.descender)
    }()
    static let pausedArtworkScale: CGFloat = 0.8, pausedArtworkOpacity = 0.5   // ArtworkProminence (0.8, 0.5) 0x2a160d334
    static let prominenceScaleAnimation = Animation.interpolatingSpring(mass: 1.25, stiffness: 300, damping: 25, initialVelocity: 0)
    static let waveform: CGFloat = 22, waveformFrame = CGSize(width: 25, height: 50)   // WaveformSize regular; frame 25 x 50
    static let timelineTop: CGFloat = 12, controlsTop: CGFloat = 15     // padding(.top, 12) / (.top, 15) 0x2a166c524 [I order]
    /// Timeline row = its caption2 medium labels (TimelineControlTimeLabelLockScreenStyleView; CapsuleProgress is only
    /// 10). SwiftUI on macOS 26 lays the 10 pt line out 15 tall; the footage fits 13 (drlYGnbWurM 775.9 s: track centre
    /// 84, arrows 113...129, bottom 151.8 with margins 16 and artwork 50), the same missing leading as the metadata lines.
    static let timelineRow: CGFloat = 13
    // Timeline: the session view takes CapsuleProgressStyle preset 0x2a15f81e8 (swift_once at 0x2a166d9c0): height 10,
    // filled Color.secondary, filled while dragging .primary, unfilled .quaternary, rubberBandMode .nowPlayingActivity,
    // interactionScale 1 (no inflation). Track clipped to a Capsule, filled part is a plain rect (CapsuleProgress.Body).
    static let capsuleHeight: CGFloat = 10
    static let timelineSpacing: CGFloat = 8                              // [?] HStack spacing nil (system default)
    // RubberBandMode.nowPlayingActivity = RubberBandConfiguration (0x2a160bd58, picked at 0x2a160a1c8).
    static let rubberMaxOvershoot = 0.04, rubberResistance = 2.0, rubberVerticalCompression = 0.2
    static let snapBack = Animation.spring(response: 0.4, dampingFraction: 0.8)
    // TimelineControlStyle.InteractionAnimation onBegin / onEnd (0x2a162ebb4 preset, 0x2a166c524).
    static let scrubBegin = Animation.spring(Spring(mass: 1, stiffness: 288, damping: 26.5))
    static let scrubEnd = Animation.spring(Spring(mass: 2, stiffness: 500, damping: 40))
    static let timelineHitSlop: CGFloat = 6                              // [?] DraggableViewModifier contentShape inset
    /// TimelineProgressInterpolatingView.Body = TimelineView(.animation(minimumInterval: nil, paused:)) (0x2a163d084):
    /// the progress follows every frame. [?] The paused condition reads UserInteractionState; here: idle while paused.
    static func timelinePaused(isPlaying: Bool, scrubbing: Bool) -> Bool { !isPlaying && !scrubbing }

    // MetadataMarquee: NowPlayingUI MarqueeConfiguration 0x2a161c0d4 (spacing 10, rate 30 pt/s, delay 1.5 s, feathering
    // 6 / 6, frame rate 30-60). MediaCoreUI Marquee 0x2268b058c: CAKeyframeAnimation "transform.translation.x" values
    // [0, a, D - a, D], keyTimes [0, r / T, (T - r) / T, 1], timing functions quadratic ease-in (1/3, 0, 2/3, 1/3), linear,
    // ease-out (1/3, 1/3, 2/3, 1), r = 0.5 s (T / 2 when T < 1), duration T = D / rate; wrapped in a CAAnimationGroup of
    // duration T + delay (or the CoordinatedMarquees maximum), beginTime now + delay, repeatCount infinity.
    static let marqueeSpacing: CGFloat = 10, marqueeRate = 30.0, marqueeDelay = 1.5, marqueeFeather: CGFloat = 6
    static let marqueeRamp = 0.5
    static let marqueeMaxFPS = 60.0

    /// Loop length of one marquee (its group duration); coordinated lines all use the longest one.
    static func marqueeCycle(distance d: Double) -> Double { d / marqueeRate + marqueeDelay }

    /// Translation (negative = to the left) `t` seconds after the content appeared; `d` = content width + spacing.
    static func marqueeOffset(_ t: Double, distance d: Double, period: Double) -> Double {
        let travel = d / marqueeRate
        guard t >= marqueeDelay, d > 0 else { return 0 }
        // Group duration = max(own, coordinated maximum) (0x2268b058c compares with animationDurationMax).
        let tau = (t - marqueeDelay).truncatingRemainder(dividingBy: max(period, marqueeCycle(distance: d)))
        guard tau < travel else { return 0 }   // the copy now sits where the original was
        let r = travel >= 2 * marqueeRamp ? marqueeRamp : travel / 2
        let v = d / (travel - r), a = 0.5 * r * v
        let x = tau < r ? a * (tau / r) * (tau / r)
            : tau < travel - r ? a + v * (tau - r)
            : d - a * ((travel - tau) / r) * ((travel - tau) / r)
        return -x
    }
    static let controlFont: CGFloat = 24, centerControlFont: CGFloat = 30, controlSpacing: CGFloat = 45   // (24, 30) (18, 45)
    /// 27.3 sub_2a15fa7ac: hidden sizing symbols keep every transport control at a constant layout box
    /// ("stop.fill" @ 30 pt = 32 x 28; "30.arrow.trianglehead.clockwise" @ 24 pt = 28 x 31).
    static func sizingSymbol(_ name: String) -> String {
        switch name {
        case "play.fill", "pause.fill", "stop.fill": return "stop.fill"
        case "forward.fill", "backward.fill": return "30.arrow.trianglehead.clockwise"
        default:
            return name.contains(".arrow.trianglehead.") ? "30.arrow.trianglehead.clockwise" : name
        }
    }
    /// Controls row = tallest TransportControl hidden sizing Image in the HStack (31 for side controls).
    static let sideControlBox = glyphSize(sizingSymbol("backward.fill"), controlFont)
    static let centerControlBox = glyphSize(sizingSymbol("stop.fill"), centerControlFont)
    static let controlsRow: CGFloat = max(centerControlBox.height, sideControlBox.height)
    // TransportControlDefaultStyle (0x2a163f3f4, background 0x2a163f6f8): glyph scale 0.8 while pressed; a Circle of
    // white @ 0.1 (dark scheme) behind it at scale 1.5 and opacity 1 while pressed, 1.75 and 0 otherwise; pressing animates
    // linear(0.2), releasing interpolatingSpring(mass 1, stiffness 845.74, damping 58.163); hit area inset -10.
    static let pressedScale: CGFloat = 0.8, highlightOpacity = 0.1
    static func highlightScale(pressed: Bool) -> CGFloat { pressed ? 1.5 : 1.75 }
    static let pressAnimation = Animation.linear(duration: 0.2)
    static let releaseAnimation = Animation.interpolatingSpring(mass: 1, stiffness: 845.74, damping: 58.163, initialVelocity: 0)
    // Animated glyphs = PackageView (NowPlayingPackages.swift): PackageAsset.scale 2.6 for playPauseStop and nextPrevious
    // (0x2a15fcdd0, 0x2a15fea40), applied as PackageView.scaleEffect; nextPrevious = .multiple([State 1 ... State 4],
    // 0.8 s each), isHorizontallyFlipped for previous.
    static let packageAssetScale: CGFloat = 2.6, packageCanvas: CGFloat = 84
    /// Points per package root unit on screen. [?] How CAPackageViewLayer maps the 84 canvas before the 2.6 is not read;
    /// the old guess (fill the SF glyph box) drew the arrows 35 x 20 and the pause 25 tall. Footage drlYGnbWurM (775.9 /
    /// 778.5 s, threshold 128) against the package laid out with its 27.3 state scale (root sublayerTransform included):
    /// pause 20.4 x 27.4 for 21.05 x 28.1 -> 0.975 (fitted: the playing state); play 26.4 x 29.2 for 25.8 x 28.8 would
    /// want 1.02 [?]; arrows 28.1 x 15.9 for 31.93 x 18.33 -> 0.88.
    static func packageScale(_ file: PackageGlyph.File) -> CGFloat { file == .playPause ? 0.975 : 0.88 }
    static func nextPreviousState(taps n: Int) -> String { "State \(n % 4 + 1)" }   // [I] one state per tap, cycling

    static func glyphSize(_ name: String, _ size: CGFloat) -> CGSize {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))?.size ?? CGSize(width: size, height: size)
    }
    // [I] The client's shape preference is not read. The default (pill, radius h / 2 = 73.5) puts the artwork corner
    // outside the island at margin 11, against the HIG's concentric margins; standard keeps it inside.
    static let expandedType = ExpandedType.standard

    static var expandedHeight: CGFloat {
        margin + artwork + timelineTop + timelineRow + controlsTop + controlsRow + margin
    }

    static func compactLeadingSize(sensorHeight h: CGFloat) -> CGSize { minimalSize(sensorHeight: h, obstructed: true) }

    /// NowPlayingLeadingActivitySurface (0x2a166ac4c) branches only on the context's obstruction: non-zero -> 20 / 4 / 5 /
    /// placeholder 10, zero -> 16 / 5 / 3 / 9 (ArtworkViewStyle).
    static func leadingArtwork(obstructed: Bool) -> (side: CGFloat, padding: CGFloat, radius: CGFloat, placeholder: CGFloat) {
        obstructed ? (compactArtwork, compactArtworkPadding, compactArtworkRadius, placeholderFontSize) : (16, 5, 3, 9)
    }

    /// Minimal = the compact-leading artwork (IntegratedViewGroup_V1 minimal closure 0x2a166757c branches to the
    /// compact-leading one 0x2a1667414) [V], for split primary and adjunct alike. Which obstruction the host sends to a
    /// minimal scene is not read [?]: compact receives the sensor's.
    static func minimalSize(sensorHeight h: CGFloat, obstructed: Bool) -> CGSize {
        let a = leadingArtwork(obstructed: obstructed)
        return CGSize(width: a.side + 2 * a.padding, height: h)
    }

    static func compactTrailingSize(sensorHeight h: CGFloat) -> CGSize {
        CGSize(width: compactWaveform + 2 * compactWaveformPadding, height: h)
    }

    static func playPauseSymbol(_ playing: Bool) -> String { playing ? "pause.fill" : "play.fill" }

    /// Width of an SF Symbol at a point size, regular weight (TransportControl is sized by a hidden Image of its glyph).
    static func glyphWidth(_ name: String, _ size: CGFloat) -> CGFloat {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))?.size.width ?? size
    }

    /// x centers of previous, play/pause, next in the expanded content (width 286): constant sizing symbols, spacing 45.
    static func controlCenters(isPlaying: Bool = true) -> [CGFloat] {
        let side = sideControlBox.width, mid = centerControlBox.width
        let x0 = (expandedWidth - (side + controlSpacing + mid + controlSpacing + side)) / 2
        return [x0 + side / 2, x0 + side + controlSpacing + mid / 2, x0 + side + controlSpacing + mid + controlSpacing + side / 2]
    }

    /// Transport control under a point of the expanded content (origin top-left, width 286). The hosted SwiftUI views
    /// do not take the mouse (the island view does), so the host maps clicks with this.
    static func control(at p: CGPoint, isPlaying: Bool = true) -> NowPlayingCommand? {
        let top = margin + artwork + timelineTop + timelineRow + controlsTop
        let centers = controlCenters(isPlaying: isPlaying)
        let dy = abs(p.y - (top + controlsRow / 2))
        for (x, cmd) in zip(centers, [NowPlayingCommand.previousTrack, .togglePlayPause, .nextTrack]) {
            let box = cmd == .togglePlayPause ? centerControlBox : sideControlBox
            if abs(p.x - x) <= box.width / 2 + 10 && dy <= box.height / 2 + 10 { return cmd }
        }
        return nil
    }

    /// DraggableViewModifier rubber band (0x2a160ae98): beyond either end the value moves 1 - 1 / (excess * R + 1) of the
    /// maximum overshoot.
    static func rubberBand(_ p: Double) -> Double {
        func eased(_ x: Double) -> Double { rubberMaxOvershoot * (1 - 1 / (x * rubberResistance + 1)) }
        return p < 0 ? -eased(-p) : (p > 1 ? 1 + eased(p - 1) : p)
    }

    /// Track stretch while overshooting (0x2a160a180): x 1 + o, y 1 - compression * o / maxOvershoot, anchored on the
    /// opposite end.
    static func stretch(_ value: Double) -> (x: CGFloat, y: CGFloat, anchor: UnitPoint) {
        let o = value < 0 ? -value : (value > 1 ? value - 1 : 0)
        return (CGFloat(1 + o), CGFloat(1 - rubberVerticalCompression * o / rubberMaxOvershoot), value < 0 ? .trailing : .leading)
    }

    /// Elapsed / remaining labels get a fixed width (min label trailing-aligned, max label leading-aligned,
    /// ContentInlineSliderView 0x2a162ada0), caption2 medium with monospaced digits. Each is as wide as its own text at
    /// the duration's digit count: the elapsed label starts at the margin in the footage (drlYGnbWurM 775.9 s, Apple's
    /// image), so it is not padded to the wider remaining label. [I] w per label.
    static func labelWidths(duration: Double) -> (elapsed: CGFloat, remaining: CGFloat) {
        let d = (duration.isFinite && duration > 0) ? duration : 0
        let size = NSFont.preferredFont(forTextStyle: .caption2).pointSize
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        func w(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }
        return (w(NowPlayingInfo.label(d)), w(NowPlayingInfo.label(-d)))
    }

    /// Capsule track in the expanded content (origin top-left, width 286).
    static func trackFrame(duration: Double) -> CGRect {
        let w = labelWidths(duration: duration)
        let x = margin + w.elapsed + timelineSpacing
        return CGRect(x: x, y: margin + artwork + timelineTop + (timelineRow - capsuleHeight) / 2,
                      width: max(0, expandedWidth - margin - w.remaining - timelineSpacing - x), height: capsuleHeight)
    }

    /// The whole slider row is draggable when duration is known and positive (livestreams/unknown duration do not swallow clicks).
    static func timelineHit(_ p: CGPoint, duration: Double?) -> Bool {
        guard let d = duration, d.isFinite, d > 0 else { return false }
        let top = margin + artwork + timelineTop
        return p.x >= margin && p.x <= expandedWidth - margin
            && p.y >= top - timelineHitSlop && p.y <= top + timelineRow + timelineHitSlop
            && control(at: p) == nil
    }

    /// MediaCoreUI WaveformLayer bar layout (0x22677a3e0), six bars in a side x side square, origin top-left.
    static func waveformBars(side: CGFloat, values: [Double], scale: CGFloat) -> [CGRect] {
        let n = CGFloat(values.count), bw = side * 0.125 * 5 / 6, slot = 1.08 * bw
        let gap = n > 1 ? (side - slot * n) / (n - 1) : 0
        return values.enumerated().map { i, v in
            let v = CGFloat(max(v, 0))
            let w = (1 + 0.12 * v) * bw, h = max(bw, min(v, 1) * side)
            return CGRect(x: CGFloat(i) * (slot + gap) + (slot - w) / 2, y: (side - h) / 2, width: w, height: h)
        }
    }

    // Level without live audio: 26.6 ControlCenter has no audio tap on other processes, and 27.3's WaveformLayer then
    // runs its canned BouncyBarsAsset (MediaCoreUI.framework/Resources/BouncyBars.caar): five layers, each a
    // CAKeyframeAnimation of bounds.size.height (% of a 100 pt frame), duration 2.66 s, repeat forever, cubic. The layer
    // picks one of three variants at random (0x2268f4fb0, random(3)), which permute the same five rows.
    static let bouncePeriod = 2.66
    private static let bounceRows: [(values: [Double], times: [Double])] = [
        ([49, 51, 42.9, 78.9, 65.5, 31, 47.3, 51, 53.2, 68.8, 70.9, 49],
         [0, 0.091, 0.1818, 0.273, 0.3636, 0.4545, 0.5454, 0.6363, 0.7272, 0.8181, 0.909, 1]),
        ([77, 48, 77, 55.2, 45.1, 46.1, 88.1, 70, 90.7, 53.4, 51.9, 77],
         [0, 0.091, 0.1818, 0.2727, 0.3636, 0.4545, 0.5454, 0.6363, 0.7272, 0.8181, 0.909, 1]),
        ([60, 68, 58, 82.9, 68, 79, 61.4, 88, 57.1, 82.9, 62, 60],
         [0, 0.091, 0.1818, 0.2727, 0.3636, 0.4545, 0.5454, 0.6363, 0.7272, 0.8181, 0.909, 1]),
        ([33, 58.9, 68, 46.9, 93.7, 59.9, 71.7, 52, 68.8, 44, 73, 33],
         [0, 0.091, 0.1818, 0.2727, 0.3636, 0.4545, 0.5454, 0.6363, 0.7272, 0.8181, 0.909, 1]),
        ([40, 24, 48.9, 57, 42.1, 33.9, 25, 72, 29, 58.8, 50.1, 40],
         [0, 0.091, 0.1818, 0.2727, 0.3636, 0.4545, 0.5454, 0.6363, 0.7272, 0.8181, 0.909, 1]),
    ]
    private static let bounceVariants = [[0, 1, 2, 3, 4], [4, 2, 0, 1, 3], [3, 0, 1, 2, 4]]   // VariantA / B / C layer rows

    /// Bar level 0...1 at time t. The asset animates only min(bars, 5) layers; the sixth bar of the sixBars layout gets
    /// the first row half a period later [I] (27.3 leaves it unanimated in the canned path).
    static func bounce(_ t: Double, bar i: Int, variant: Int) -> Double {
        let rows = bounceVariants[variant % 3], row = bounceRows[rows[i % 5]]
        var phase = (t + (i >= 5 ? bouncePeriod / 2 : 0)).truncatingRemainder(dividingBy: bouncePeriod) / bouncePeriod
        if phase < 0 { phase += 1 }
        return cubicKeyframe(row.values, row.times, at: phase) / 100
    }

    /// CAKeyframeAnimation calculationMode cubic: Catmull-Rom through the keyframes; the loop is closed (first == last).
    private static func cubicKeyframe(_ v: [Double], _ k: [Double], at p: Double) -> Double {
        let n = v.count - 1
        var s = 0
        while s < n - 1 && p > k[s + 1] { s += 1 }
        let u = (p - k[s]) / (k[s + 1] - k[s])
        let p0 = v[s == 0 ? n - 1 : s - 1], p1 = v[s], p2 = v[s + 1], p3 = v[s + 1 == n ? 1 : s + 2]
        return 0.5 * ((2 * p1) + (-p0 + p2) * u + (2 * p0 - 5 * p1 + 4 * p2 - p3) * u * u + (-p0 + 3 * p1 - 3 * p2 + p3) * u * u * u)
    }
}

/// ArtworkTreatment from the artwork's mean Rec.601 luminance. MediaCoreUI 0x226822da4 classifies (< 0.6 lighten by
/// 0.6 - L, > 0.7 darken by L - 0.7); 0x2268246cc builds the treatment: saturation 1.25, plus 4 (0.6 - L) when lightening.
struct ArtworkTreatment: Equatable {
    var lightening = 0.0, darkening = 0.0, saturation = 1.25
    static let neutral = ArtworkTreatment()

    init() {}

    init(luminance l: Double) {
        guard l > 0, l <= 1 else { return }
        if l < 0.6 { lightening = 0.6 - l; saturation += 4 * (0.6 - l) }
        if l > 0.7 { darkening = l - 0.7 }
    }

    init(image: NSImage) {
        var px = [UInt8](repeating: 0, count: 4)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { self.init(); return }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        self.init(luminance: (0.299 * Double(px[0]) + 0.587 * Double(px[1]) + 0.114 * Double(px[2])) / 255)
    }
}

/// 27.3 FlipModel.reactTo / flipEdge (NowPlayingUI log strings): how a new artwork image reaches the face. The seed is
/// the image itself (NowPlayingModel makes a new one only when the artwork bytes change).
struct FlipModel {
    enum Reaction: Equatable { case placeholder, firstDraw, unchanged, flip, buffered }
    private(set) var seed: NSImage?
    private(set) var pending: NSImage?
    private(set) var targetFace = 0, shownFace = 0

    var isFlipping: Bool { shownFace != targetFace }

    mutating func react(to image: NSImage?, backward: Bool) -> Reaction {
        guard let image else {
            // MediaRemote can publish the title before the artwork. Keep the settled seed
            // and any in-flight flip alive across a transient nil gap so late artwork
            // coalesces onto the rotating face instead of popping via .firstDraw.
            pending = nil
            return .placeholder
        }
        if isFlipping {
            if pending === image { return .unchanged }
            pending = image
            return .buffered
        }
        guard let old = seed else { seed = image; return .firstDraw }
        guard image !== old else { return .unchanged }
        pending = image
        targetFace += NowPlayingMetrics.flipStep(backward: backward)
        return .flip
    }

    /// The flip reached `face`'s swap point: returns the buffered image to reveal (nil for a duplicate boundary
    /// or when a transient nil gap reached the midpoint without replacement artwork).
    mutating func edge(_ face: Int) -> NSImage? {
        guard face == targetFace, face != shownFace else { return nil }
        shownFace = face
        let next = pending
        pending = nil
        if let next { seed = next }
        return next
    }
}

/// Smooths noisy MediaRemote playback elapsed/timestamp updates into a monotonic clock for high-refresh lyrics & UI.
struct PlaybackClockSmoother: Equatable {
    static let deadbandSeconds = 0.08
    static let snapThresholdSeconds = 1.0
    static let emaFactor = 0.25
    static let seekGraceSeconds = 1.5

    private(set) var anchorElapsed: Double = 0
    private(set) var anchorMediaTime: Double = 0
    private(set) var rate: Double = 0
    private(set) var duration: Double?
    private(set) var isPlaying: Bool = false
    private var seekGraceUntil: Double = -.infinity
    private var hasAnchor: Bool = false

    mutating func update(info: NowPlayingInfo?, isPlaying: Bool, itemChanged: Bool, mediaTime: Double, now: Date = Date()) {
        guard let info else {
            hasAnchor = false
            anchorElapsed = 0
            anchorMediaTime = 0
            rate = 0
            duration = nil
            self.isPlaying = false
            seekGraceUntil = -.infinity
            return
        }
        let newDuration: Double? = (info.duration.map { $0.isFinite && $0 > 0 } == true) ? info.duration : nil
        let reported = clamp(info.elapsed(at: now), duration: newDuration)
        let newRate = isPlaying && info.rate.isFinite ? max(info.rate, 0) : 0.0

        if !hasAnchor || itemChanged || isPlaying != self.isPlaying || abs(newRate - self.rate) > 0.01 {
            anchorElapsed = reported
            anchorMediaTime = mediaTime
            rate = newRate
            duration = newDuration
            self.isPlaying = isPlaying
            hasAnchor = true
            if itemChanged { seekGraceUntil = -.infinity }
            return
        }

        let predicted = elapsed(at: mediaTime)
        let drift = reported - predicted
        duration = newDuration
        rate = newRate
        self.isPlaying = isPlaying

        if mediaTime < seekGraceUntil && abs(drift) > 0.5 {
            // Ignore stale pre-seek MediaRemote echo during post-seek grace window.
            return
        }
        if abs(drift) > Self.snapThresholdSeconds {
            anchorElapsed = reported
            anchorMediaTime = mediaTime
        } else if abs(drift) <= Self.deadbandSeconds + 1e-9 {
            // Deadband: keep monotonic prediction unchanged (zero micro-snap).
            return
        } else {
            anchorElapsed = clamp(predicted + drift * Self.emaFactor, duration: newDuration)
            anchorMediaTime = mediaTime
        }
    }

    mutating func recordUserSeek(to seconds: Double, mediaTime: Double) {
        guard seconds.isFinite else { return }
        anchorElapsed = clamp(seconds, duration: duration)
        anchorMediaTime = mediaTime
        seekGraceUntil = mediaTime + Self.seekGraceSeconds
        hasAnchor = true
    }

    func elapsed(at mediaTime: Double) -> Double {
        guard hasAnchor else { return 0 }
        let dt = max(mediaTime - anchorMediaTime, 0)
        return clamp(anchorElapsed + rate * dt, duration: duration)
    }

    private func clamp(_ seconds: Double, duration: Double?) -> Double {
        let nonNeg = max(seconds.isFinite ? seconds : 0, 0)
        if let d = duration, d.isFinite, d > 0 { return min(nonNeg, d) }
        return nonNeg
    }
}

/// View state shared by the compact and expanded views. Main queue.
final class NowPlayingModel: ObservableObject {
    @Published private(set) var info: NowPlayingInfo?
    @Published private(set) var isPlaying = false
    @Published private(set) var bundleID: String?
    private(set) var clockSmoother = PlaybackClockSmoother()

    func smoothedElapsed(atMediaTime mediaTime: Double = CACurrentMediaTime()) -> Double {
        clockSmoother.elapsed(at: mediaTime)
    }

    func smoothedElapsed(at date: Date) -> Double {
        clockSmoother.elapsed(at: CACurrentMediaTime() + date.timeIntervalSinceNow)
    }
    private(set) var image: NSImage?
    private var lastCover: (data: Data, image: NSImage)?
    private(set) var appIcon: NSImage?
    private(set) var treatment = ArtworkTreatment.neutral
    private(set) var playChange = Date.distantPast
    private var playStartAmplitude = 0.0
    private var settleWork: DispatchWorkItem?
    /// BouncyBarsAsset variant, chosen at random once per waveform owner (WaveformLayer, 0x2268f4fb0).
    let waveformVariant = Int.random(in: 0..<3)

    func waveformAmplitude(at date: Date = Date(), ramp: Double = 0.25) -> Double {
        let dt = max(date.timeIntervalSince(playChange), 0)
        let target = isPlaying ? 1.0 : 0.0
        let t = ramp > 0 ? min(dt / ramp, 1) : 1
        return playStartAmplitude + (target - playStartAmplitude) * t
    }

    private(set) var skipIntervals: [NowPlayingCommand: Double] = [:]

    private(set) var playerPID: Int32 = 0

    func update(_ s: NowPlayingSource.State) {
        let playerChanged = s.playerPID != playerPID || s.bundleID != bundleID
        let itemChanged = playerChanged || (info.map { s.info?.matchesItem($0) != true } ?? (s.info != nil))
        if let button = pressed {
            if itemChanged || (button.skipAction.map { skipIntervals[$0] != s.skipIntervals[$0] } ?? false) {
                cancelPress()
            }
        }
        skipIntervals = s.skipIntervals
        playerPID = s.playerPID
        if s.info == nil || playerChanged {
            lastCover = nil
            backwardUntil = .distantPast
        }
        if s.info?.artwork != info?.artwork || playerChanged {
            image = s.info?.artwork.flatMap { data in
                if let lastCover, lastCover.data == data { return lastCover.image }
                guard let decoded = NSImage(data: data) else { return nil }
                lastCover = (data, decoded)
                return decoded
            }
            treatment = image.map(ArtworkTreatment.init(image:)) ?? .neutral
        }
        if s.bundleID != bundleID {
            appIcon = s.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        if scrubStart != nil {
            let validDuration = s.info?.duration.map { $0.isFinite && $0 > 0 } ?? false
            if itemChanged || !validDuration { cancelScrub() }
        }
        if itemChanged {
            lyricsTrackRevision &+= 1
            compactLyricsSuppressedForTrack = false
            resetLyricsScroll()
            lyricsLineFrames = [:]
            cancelLyricsPresses()
        }
        if s.info == nil {
            setShowingLyrics(false)
            compactLyricsSuppressedForTrack = false
        }
        if s.isPlaying != isPlaying {
            let now = Date()
            playStartAmplitude = waveformAmplitude(at: now)
            playChange = now
            settleWork?.cancel()
            settleWork = nil
            if !s.isPlaying {
                // Re-render once the bars have settled so the paused waveform's timeline can stop.
                let w = DispatchWorkItem { [weak self] in
                    guard let self, !self.isPlaying else { return }
                    self.objectWillChange.send()
                }
                settleWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
            }
        }
        clockSmoother.update(info: s.info, isPlaying: s.isPlaying, itemChanged: itemChanged, mediaTime: CACurrentMediaTime())
        info = s.info
        isPlaying = s.isPlaying
        bundleID = s.bundleID
    }

    // MARK: Timeline scrubbing (DraggableViewModifier: relative drag, rubber band, commit on release)

    /// Rubber-banded drag value while scrubbing (may leave 0...1 by the overshoot), nil otherwise.
    @Published private(set) var scrub: Double?
    private var scrubStart: (x: CGFloat, value: Double)?

    var scrubValue: Double? { scrub.map { min(max($0, 0), 1) } }

    func beginScrub(x: CGFloat, now: Date = Date()) {
        guard x.isFinite, let i = info, let d = i.duration, d.isFinite, d > 0 else { return }
        let v = i.progress(at: now)
        scrubStart = (x, v)
        scrub = v
    }

    func moveScrub(x: CGFloat) {
        guard x.isFinite, let s = scrubStart, let d = info?.duration, d.isFinite, d > 0 else { return }
        let trackWidth = Double(NowPlayingMetrics.trackFrame(duration: d).width)
        guard trackWidth > 0 else { return }
        scrub = NowPlayingMetrics.rubberBand(s.value + Double(x - s.x) / trackWidth)
    }

    func cancelScrub() { scrubStart = nil; scrub = nil }

    /// Ends the drag; returns the seek target in seconds. The elapsed time jumps there at once (optimistic, like
    /// TimelineProgressInterpolatingView.__optimisticSeekValue) until MediaRemote reports the new position.
    func endScrub(now: Date = Date()) -> Double? {
        defer { scrubStart = nil; scrub = nil }
        guard scrubStart != nil, let v = scrubValue, var i = info, let d = i.duration, d.isFinite, d > 0 else { return nil }
        i.elapsed = v * d
        i.timestamp = now
        info = i
        clockSmoother.recordUserSeek(to: i.elapsed, mediaTime: CACurrentMediaTime())
        return i.elapsed
    }

    // MARK: Transport buttons (pressed highlight, symbol effect on release)

    @Published private(set) var pressed: NowPlayingCommand?
    @Published private(set) var skipCount: [NowPlayingCommand: Int] = [:]

    func press(_ c: NowPlayingCommand) { pressed = c }
    func cancelPress() {
        pressed = nil
        cancelLyricsPresses()
    }

    /// Ends a press; returns the command to send (LongPressingButton fires the tap on release).
    func release(now: Date = Date()) -> NowPlayingCommand? {
        guard let c = pressed else { return nil }
        pressed = nil
        let action = transportAction(c)
        skipCount[action, default: 0] += 1
        if action == .previousTrack { backwardUntil = now.addingTimeInterval(NowPlayingMetrics.flipBackwardTimeout) }
        if action == .nextTrack { backwardUntil = .distantPast }
        return action
    }

    func transportAction(_ button: NowPlayingCommand) -> NowPlayingCommand {
        guard let skip = button.skipAction, skipIntervals[skip] != nil else { return button }
        return skip
    }

    // FlipDirectionTracker: the next artwork flips backward for a while after "previous", forward otherwise.
    private var backwardUntil = Date.distantPast

    func flipsBackward(at now: Date = Date()) -> Bool { now < backwardUntil }

    // MARK: Opt-in Synced Lyrics State (GGIsland.syncedLyrics)

    @Published private(set) var lyricsEnabled = false
    @Published private(set) var lyricsBackdropEnabled = false
    @Published private(set) var lyricsSensorHeight: CGFloat = 34
    @Published private(set) var lyricsBackdropNotchMask = false
    @Published private(set) var lyricsStatus: LyricsStatus = .idle
    @Published private(set) var lyricsLayout: LyricsComputedLayout = .empty
    @Published private(set) var showingLyrics = false
    @Published private(set) var lyricsPinned = false
    @Published private(set) var compactLyricsSuppressedForTrack = false
    @Published private(set) var lyricsButtonPressed = false
    @Published private(set) var lyricsHeaderPressed: LyricsHeaderButton?
    @Published var lyricsHovered = false
    @Published private(set) var lyricsPressedLineIndex: Int?
    @Published private(set) var lyricsScrollOffset: CGFloat = 0
    @Published private(set) var lyricsManualScrollUntil: Date = .distantPast
    @Published private(set) var lyricsTapJumpUntil: Date = .distantPast
    @Published private(set) var lyricsTrackRevision: UInt64 = 0
    private(set) var lyricsLineFrames: [Int: CGRect] = [:]
    private var lyricsScrollResetWork: DispatchWorkItem?

    var lyricsDocument: LyricsDocument? {
        if case let .loaded(doc) = lyricsStatus { return doc }
        return nil
    }

    var hasSyncedLyrics: Bool {
        guard let doc = lyricsDocument else { return false }
        return (doc.kind == .word || doc.kind == .line) && !doc.lines.isEmpty
    }

    var showsLyricsBackdrop: Bool {
        lyricsEnabled && lyricsBackdropEnabled
    }

    func setLyricsBackdropEnabled(_ enabled: Bool) {
        guard lyricsBackdropEnabled != enabled else { return }
        lyricsBackdropEnabled = enabled
    }

    func setLyricsSensorHeight(_ height: CGFloat) {
        guard height.isFinite, height > 0, abs(lyricsSensorHeight - height) > 0.01 else { return }
        lyricsSensorHeight = height
    }

    func setLyricsBackdropNotchMask(_ enabled: Bool) {
        guard lyricsBackdropNotchMask != enabled else { return }
        lyricsBackdropNotchMask = enabled
    }

    func setLyricsEnabled(_ enabled: Bool) {
        guard lyricsEnabled != enabled else { return }
        lyricsEnabled = enabled
        compactLyricsSuppressedForTrack = false
        if !enabled {
            lyricsStatus = .idle
            lyricsLayout = .empty
            showingLyrics = false
            lyricsPinned = false
            lyricsLineFrames = [:]
            resetLyricsScroll()
            cancelLyricsPresses()
        }
    }

    func setLyricsStatus(_ status: LyricsStatus) {
        guard lyricsStatus != status else { return }
        lyricsStatus = status
        if case let .loaded(doc) = status {
            lyricsLayout = LyricsComputedLayout.compute(for: doc)
        } else {
            lyricsLayout = .empty
        }
        lyricsLineFrames = [:]
        resetLyricsScroll()
    }

    func setShowingLyrics(_ showing: Bool) {
        let next = showing && lyricsEnabled
        if next { compactLyricsSuppressedForTrack = false }
        guard showingLyrics != next else { return }
        showingLyrics = next
        if !next { lyricsPinned = false }
        lyricsLineFrames = [:]
        resetLyricsScroll()
        cancelLyricsPresses()
    }

    /// Invoked when the user explicitly taps Back-to-Player from Expanded Lyrics: returns to normal Now Playing
    /// and suppresses auto-widening compact lyrics for the remainder of the current track (cleared on next track
    /// or when the user manually opens Lyrics again).
    func suppressCompactLyricsForCurrentTrack() {
        compactLyricsSuppressedForTrack = true
        setShowingLyrics(false)
    }

    func toggleLyricsPinned() {
        guard showingLyrics && lyricsEnabled else { return }
        lyricsPinned.toggle()
    }

    func setLyricsButtonPressed(_ pressed: Bool) {
        if lyricsButtonPressed != pressed { lyricsButtonPressed = pressed }
    }

    func setLyricsHeaderPressed(_ button: LyricsHeaderButton?) {
        if lyricsHeaderPressed != button { lyricsHeaderPressed = button }
    }

    func setLyricsPressedLineIndex(_ index: Int?) {
        if lyricsPressedLineIndex != index { lyricsPressedLineIndex = index }
    }

    func cancelLyricsPresses() {
        if lyricsButtonPressed { lyricsButtonPressed = false }
        if lyricsHeaderPressed != nil { lyricsHeaderPressed = nil }
        if lyricsPressedLineIndex != nil { lyricsPressedLineIndex = nil }
    }

    func updateLyricsLineFrames(_ frames: [Int: CGRect]) {
        lyricsLineFrames = frames
    }

    func applyLyricsScroll(deltaY: CGFloat, now: Date = Date()) {
        guard deltaY.isFinite, deltaY != 0 else { return }
        let maxExtent = max(lyricsLayout.totalHeight, LyricsExpandedMetrics.viewportHeight)
        if lyricsDocument?.kind == .plain {
            let maxScroll = LyricsExpandedMetrics.plainMaxScroll(totalHeight: lyricsLayout.totalHeight)
            lyricsScrollOffset = min(max(lyricsScrollOffset + deltaY, -maxScroll), 0)
            return
        }
        lyricsScrollOffset = min(max(lyricsScrollOffset + deltaY, -maxExtent), maxExtent)
        lyricsManualScrollUntil = now.addingTimeInterval(LyricsAnimationMetrics.manualScrollHoldDuration)
        lyricsScrollResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard Date() >= self.lyricsManualScrollUntil else { return }
            self.lyricsScrollOffset = 0
            self.lyricsManualScrollUntil = .distantPast
            self.objectWillChange.send()
        }
        lyricsScrollResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LyricsAnimationMetrics.manualScrollHoldDuration + 0.05, execute: work)
    }

    func resetLyricsScroll() {
        lyricsScrollResetWork?.cancel()
        lyricsScrollResetWork = nil
        if lyricsScrollOffset != 0 { lyricsScrollOffset = 0 }
        if lyricsManualScrollUntil != .distantPast { lyricsManualScrollUntil = .distantPast }
    }

    func markLyricsTapJump(now: Date = Date()) {
        resetLyricsScroll()
        lyricsTapJumpUntil = now.addingTimeInterval(0.75)
    }

    func applyOptimisticSeek(to seconds: Double, now: Date = Date()) {
        guard seconds.isFinite, var i = info else { return }
        let clamped: Double
        if let d = i.duration, d.isFinite, d > 0 {
            clamped = min(max(seconds, 0), d)
        } else {
            clamped = max(seconds, 0)
        }
        i.elapsed = clamped
        i.timestamp = now
        info = i
        clockSmoother.recordUserSeek(to: clamped, mediaTime: CACurrentMediaTime())
    }
}

/// FlippingArtworkView.body (0x2a16119e0): placeholder fill, image or glyph, .compositingGroup .blur(blur, opaque: true)
/// .clipShape, ArtworkGlowModifier, ArtworkLegibilityModifier, AnimatableFlipRotation. Each instance keeps its own flip
/// state like the 27.3 @State, so a new compact or expanded view starts with a first draw.
struct NowPlayingArtwork: View {
    @ObservedObject var model: NowPlayingModel
    var side: CGFloat, radius: CGFloat
    var placeholderFont = NowPlayingMetrics.placeholderFontSize
    typealias M = NowPlayingMetrics

    @State private var flip = FlipModel()
    @State private var shown: NSImage?
    @State private var fadingCover: NSImage?
    @State private var angle = 0.0
    @State private var blur = 0.0
    @State private var glow = false

    var body: some View {
        // ArtworkLegibilityModifier: a backdrop of the face (over the black island) through the color matrix.
        legibleFace
            .modifier(FlipRotation(angle: angle, target: angle, lastFace: flip.shownFace, onMidFlip: reveal))
            .shadow(color: .black.opacity(M.artworkShadow.opacity), radius: M.artworkShadow.radius, x: 0, y: M.artworkShadow.y)
            .onChange(of: model.image, initial: true) { _, img in react(img) }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    private var legibleFace: AnyView {
        if colorMatrixAvailable { return colorMatrixFace() }
        return AnyView(face)
    }

    @inline(never) private func colorMatrixFace() -> AnyView {
        AnyView(face.overlay { face.background(.black).compositingGroup()._colorMatrix(M.legibilityMatrix).clipShape(shape) })
    }

    @ViewBuilder private var face: some View {
        // Before the first reaction (an off-screen render) the model's image is drawn directly.
        let image = flip.seed == nil ? model.image : shown
        ZStack {
            shape.fill(.primary.opacity(0.2))                    // float 0x3e4ccccd
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                // Image(systemName: placeholder).foregroundStyle(.secondary).font(.system(size:)) (0x2a1612614, no weight).
                Image(systemName: "music.note")   // [?] ArtworkViewModel._placeholder comes from the session
                    .font(.system(size: placeholderFont))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .compositingGroup()
        .blur(radius: blur, opaque: true)
        .clipShape(shape)
        // ArtworkGlowModifier 0x2a160e54c: white rounded rect, opacity isActive ? intensity : 0, BlendMode.plusLighter.
        .overlay(shape.fill(.white).opacity(glow ? M.glowIntensity : 0).blendMode(.plusLighter))
    }

    private func react(_ image: NSImage?) {
        var f = flip
        switch f.react(to: image, backward: model.flipsBackward()) {
        case .placeholder:
            if f.isFlipping {
                // Keep the rotating outgoing face until the midpoint edge swaps cleanly to
                // placeholder (or to replacement artwork buffered before the midpoint).
                flip = f
            } else {
                fadingCover = shown
                withAnimation(M.placeholderFade, completionCriteria: .logicallyComplete) {
                    flip = f
                    shown = nil
                } completion: {
                    fadingCover = nil
                }
            }
        case .firstDraw: flip = f; shown = image
        case .flip:
            // If metadata raced the cover, turn the outgoing face before its fade finishes.
            if shown == nil { shown = fadingCover }
            flip = f
            withAnimation(M.flipAnimation) { angle = Double(f.targetFace) * 180 }
        case .unchanged:
            flip = f
            if !f.isFlipping && shown == nil { shown = image }
        case .buffered: flip = f
        }
    }

    /// flipEdge: the buffered image appears blurred and glowing, both fade out (case 4 of 0x2a161315c).
    private func reveal(_ face: Int) {
        let previousFace = flip.shownFace
        let image = flip.edge(face)
        guard flip.shownFace != previousFace else { return }
        shown = image
        guard image != nil else { return }
        blur = M.revealBlur
        glow = true
        withAnimation(M.revealAnimation) { blur = 0; glow = false }
    }
}

/// AnimatableFlipRotation (0x2a160da34 animatableData setter, 0x2a160de78 body): rotation3DEffect of the shown angle
/// around y, and a mid-flip callback swapLead ahead of edge-on.
struct FlipRotation: ViewModifier, Animatable {
    var angle: Double
    let target: Double
    let lastFace: Int
    let onMidFlip: (Int) -> Void

    var animatableData: Double {
        get { angle }
        set {
            angle = newValue
            if let face = NowPlayingMetrics.flipSwapFace(angle: newValue, target: target, lastFace: lastFace) {
                let report = onMidFlip
                DispatchQueue.main.async { report(face) }   // FlipModel.edge drops duplicate boundaries
            }
        }
    }

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(NowPlayingMetrics.flipDisplayAngle(angle)), axis: (0, 1, 0), anchor: .center,
                                 anchorZ: 0, perspective: NowPlayingMetrics.flipPerspective)
    }
}

/// MediaCoreUI Marquee with the NowPlayingUI configuration. Body = ViewThatFits { content, MarqueeingContent }: content
/// that fits is drawn as is; wider content scrolls as two copies `marqueeSpacing` apart, masked by MaskView (gradient,
/// color, gradient; 6 pt feathers extended outward via negative padding, MediaCoreUI 0x2268b3464..0x2268b3b04) and inset
/// on `boundsRestrictedEdges` by +feather (MarqueeingContent 0x2268acc14..0x2268ace34). Reports its loop length for
/// CoordinatedMarquees; `period` is the coordinated maximum (0 = its own).
struct NowPlayingMarquee<Content: View>: View {
    var period: Double
    var boundsRestrictedEdges: Set<HorizontalEdge> = []
    var onCycle: (Double) -> Void = { _ in }
    var offsetOverride: CGFloat? = nil
    @ViewBuilder var content: Content
    @State private var distance = 0.0
    @State private var start = Date()
    typealias M = NowPlayingMetrics

    var body: some View {
        let leadingPad: CGFloat = boundsRestrictedEdges.contains(.leading) ? M.marqueeFeather : 0
        let trailingPad: CGFloat = boundsRestrictedEdges.contains(.trailing) ? M.marqueeFeather : 0
        ViewThatFits(in: .horizontal) {
            content
            TimelineView(.animation(minimumInterval: 1 / M.marqueeMaxFPS, paused: distance == 0)) { tl in
                let xOffset = offsetOverride ?? CGFloat(M.marqueeOffset(tl.date.timeIntervalSince(start), distance: distance, period: period))
                HStack(spacing: M.marqueeSpacing) {
                    content.fixedSize()
                        .onGeometryChange(for: Double.self) { Double($0.size.width + M.marqueeSpacing) } action: { d in
                            distance = d
                            start = Date()
                            onCycle(M.marqueeCycle(distance: d))
                        }
                    content.fixedSize()
                }
                .offset(x: xOffset)
                // Ideal width 0: ViewThatFits then hands this child the real width (AnimatingContent sizes to the proposal).
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                // MediaCoreUI.MaskView.body (0x2268b3720..0x2268b3790): negative horizontal padding pushes the 6 pt
                // leading/trailing gradients outside [0, W] so solid black covers [0, W] and x = 0 stays 100% opaque at rest.
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: M.marqueeFeather)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: M.marqueeFeather)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.leading, -M.marqueeFeather)
                    .padding(.trailing, -M.marqueeFeather)
                }
                // MediaCoreUI.MarqueeingContent.body (0x2268acc14..0x2268ace34): inset bounds-restricted edges by +feather
                // so outward feathers stay strictly within clipped containers without dimming the first glyph at rest.
                .padding(.leading, leadingPad)
                .padding(.trailing, trailingPad)
            }
            .onDisappear { distance = 0; onCycle(0) }
        }
    }
}

/// Six-bar waveform tinted by the artwork (WaveformTheme.artwork + ArtworkTreatment), white without artwork.
struct NowPlayingWaveform: View {
    @ObservedObject var model: NowPlayingModel
    var side: CGFloat
    @Environment(\.displayScale) private var scale

    private static let ramp = 0.25   // [?] bars grow from / settle to dots

    var body: some View {
        let settled = !model.isPlaying && Date().timeIntervalSince(model.playChange) > Self.ramp
        let sc = max(scale, 1)
        TimelineView(.animation(minimumInterval: 1 / NowPlayingMetrics.waveformMaxFPS, paused: settled)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let a = model.waveformAmplitude(at: tl.date, ramp: Self.ramp)
            let values = (0..<6).map { NowPlayingMetrics.bounce(t, bar: $0, variant: model.waveformVariant) * a }
            fill.mask {
                Canvas { ctx, _ in
                    for r in NowPlayingMetrics.waveformBars(side: side, values: values, scale: sc) {
                        let radius = (r.width / 2 * sc).rounded() / sc
                        ctx.fill(Path(roundedRect: r, cornerRadius: radius), with: .color(.white))
                    }
                }
            }
        }
        .frame(width: side, height: side)
    }

    /// MediaCoreUI ArtworkBackdropView.body (0x2268c29dc): image .frame .aspectRatio .saturation(treatment.saturation)
    /// .overlay(black @ darkening) .overlay(white @ lightening) .compositingGroup .blur(radius: 6), masked by the bars.
    /// opaque: the backdrop is not faded at the 16 pt frame edge [I], otherwise the outer bars turn dim and grey.
    @ViewBuilder private var fill: some View {
        if let img = model.image {
            let t = model.treatment
            Image(nsImage: img).resizable().scaledToFill()
                .frame(width: side, height: side)
                .saturation(t.saturation)
                .overlay(Color.black.opacity(t.darkening))
                .overlay(Color.white.opacity(t.lightening))
                .compositingGroup()
                .blur(radius: NowPlayingMetrics.waveformBackdropBlur, opaque: true)
                .clipped()
        } else {
            Color.white
        }
    }
}

/// NowPlayingLeadingActivitySurface: compact leading and minimal (split primary or adjunct) are the same view.
struct NowPlayingCompactLeading: View {
    @ObservedObject var model: NowPlayingModel
    var sensorHeight: CGFloat
    var obstructed = true   // the context's obstruction is non-zero (compact gets the sensor's)

    var body: some View {
        let a = NowPlayingMetrics.leadingArtwork(obstructed: obstructed)
        NowPlayingArtwork(model: model, side: a.side, radius: a.radius, placeholderFont: a.placeholder)
            .id(model.bundleID).id(model.playerPID)
            .padding(.horizontal, a.padding)
            .frame(height: sensorHeight)
            .environment(\.colorScheme, .dark)   // the island is black: .primary / .secondary must be the dark-mode ones
    }
}

typealias NowPlayingMinimal = NowPlayingCompactLeading

struct NowPlayingCompactTrailing: View {
    @ObservedObject var model: NowPlayingModel
    var sensorHeight: CGFloat

    var body: some View {
        NowPlayingWaveform(model: model, side: NowPlayingMetrics.compactWaveform)
            .padding(NowPlayingMetrics.compactWaveformPadding)
            .frame(height: sensorHeight)
            .environment(\.colorScheme, .dark)
    }
}

// Skip.caar rotates only the outer ring. Intel supplies the static symbols, not the package.
struct SkipGlyph: View {
    let reduceMotion: Bool
    let backward: Bool
    let seconds: Double
    let taps: Int
    let box: CGSize

    // State 1 and State 2 trade the fast and delayed spring between nested layers.
    private func pulse<V: View>(_ view: V, peak: CGFloat, stiffness: Double, damping: Double) -> some View {
        let fast = Animation.interpolatingSpring(mass: 1, stiffness: stiffness, damping: damping)
        let slow = Animation.interpolatingSpring(mass: 1, stiffness: 209.146, damping: 13.7851).delay(0.198244)
        let odd = !taps.isMultiple(of: 2)
        return view
            .scaleEffect(odd ? peak : 1 / peak)
            .animation(reduceMotion ? nil : (odd ? fast : slow), value: taps)
            .scaleEffect(odd ? 1 / peak : peak)
            .animation(reduceMotion ? nil : (odd ? slow : fast), value: taps)
    }

    var body: some View {
        let direction = backward ? "gobackward" : "goforward"
        let secondState = !taps.isMultiple(of: 2)
        let spin = secondState ? Animation.interpolatingSpring(mass: 2, stiffness: 270, damping: 36)
                               : Animation.interpolatingSpring(mass: 1, stiffness: 114.887, damping: 16.6051)
        // The ring is centered below the arrowhead in the 24 pt system glyph.
        let center = UnitPoint(x: 0.5, y: 0.5 + 2 / box.height)
        let label = seconds.formatted(.number.grouping(.never))
        let ring = Image(systemName: direction)
            .font(.system(size: NowPlayingMetrics.controlFont))
            .frame(width: box.width, height: box.height)
            .rotationEffect(.degrees(reduceMotion ? 0 : Double(taps) * (backward ? -360 : 360)), anchor: center)
            .animation(reduceMotion ? nil : spin, value: taps)
        let number = Text(label).font(.system(size: 11, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.5).frame(width: 17)
        ZStack {
            pulse(ring, peak: 1.05, stiffness: 1574.62, damping: 79.363)
            pulse(number, peak: 1.1, stiffness: 617.051, damping: 49.681).offset(y: 2)
        }
        .frame(width: box.width, height: box.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(backward ? "−" : "+")\(label) s"))
    }
}

struct NowPlayingExpanded: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: NowPlayingModel
    typealias M = NowPlayingMetrics

    var body: some View {
        VStack(spacing: 0) {
            NowPlayingHeader(model: model)
            PlaybackRows(model: model).padding(.top, M.timelineTop)
        }
        .padding(M.margin)
        .frame(width: M.expandedWidth, height: M.expandedHeight)
        .environment(\.colorScheme, .dark)
    }

    static let lyricsToggleSymbol = "quote.bubble"
}

/// Artwork, title / artist and waveform: the top row of both the player and the lyrics card.
struct NowPlayingHeader: View {
    @ObservedObject var model: NowPlayingModel
    /// Width kept free before the waveform (the lyrics card's buttons).
    var trailingReserve: CGFloat = 0
    typealias M = NowPlayingMetrics
    @State private var titleCycle = 0.0
    @State private var artistCycle = 0.0

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // ArtworkProminence (0x2a166c2ac scale, 0x2a166c3e0 opacity, values 0x2a160d334): not playing -> scale 0.8
            // around the center and opacity 0.5; the app icon overlay comes after it and keeps its place.
            NowPlayingArtwork(model: model, side: M.artwork, radius: M.artworkRadius)
                .id(model.bundleID).id(model.playerPID)
                .scaleEffect(model.isPlaying ? 1 : M.pausedArtworkScale)
                .animation(M.prominenceScaleAnimation, value: model.isPlaying)
                .opacity(model.isPlaying ? 1 : M.pausedArtworkOpacity)
                .animation(.easeOut, value: model.isPlaying)   // [I] which animation drives which effect
                .overlay(alignment: .bottomTrailing) {
                    if M.showsAppIcon(bundleID: model.bundleID), let icon = model.appIcon {
                        Image(nsImage: icon).resizable().frame(width: M.appIcon, height: M.appIcon)
                            .offset(x: M.appIconOffset, y: M.appIconOffset)
                    }
                }
            // Solo layout aligns the row to the top; the text sits below the sensor, at the artwork's bottom [I].
            // MetadataView: a MetadataMarquee per line, CoordinatedMarquees (both loop with the longer cycle). Text
            // changes are not animated (no contentTransition in NowPlayingUI).
            VStack(alignment: .leading, spacing: 0) {
                let title = model.info?.title ?? "", artist = model.info?.artist ?? ""
                NowPlayingMarquee(period: max(titleCycle, artistCycle), onCycle: { titleCycle = $0 }) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                }
                .id(title)
                .frame(height: M.metadataLine, alignment: .top)
                NowPlayingMarquee(period: max(titleCycle, artistCycle), onCycle: { artistCycle = $0 }) {
                    Text(artist).font(.body).foregroundStyle(.secondary)
                }
                .id(artist)
                .frame(height: M.metadataLine, alignment: .top)
            }
            .lineLimit(1)
            .padding(.horizontal, M.metadataPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.trailing, trailingReserve)
            NowPlayingWaveform(model: model, side: M.waveform)
                .frame(width: M.waveformFrame.width, height: M.waveformFrame.height)
        }
        .frame(height: M.artwork)
    }
}

struct PlaybackRows: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: NowPlayingModel
    typealias M = NowPlayingMetrics

    var body: some View {
        VStack(spacing: M.controlsTop) {
            timeline.frame(height: M.timelineRow)
            controls.frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    if model.lyricsEnabled { modeButton(.advanceShuffle).offset(x: -2) }
                }
                .overlay(alignment: .trailing) {
                    if model.lyricsEnabled { lyricsToggleButton.offset(x: 2) }
                }
                .frame(height: M.controlsRow)
        }
    }

    private func modeButton(_ command: NowPlayingCommand) -> some View {
        let shuffle = command == .advanceShuffle
        let mode = (shuffle ? model.info?.shuffleMode : model.info?.repeatMode) ?? 0
        let symbol = shuffle ? "shuffle" : (mode == 2 ? "repeat.1" : "repeat")
        let pressed = model.pressed == command
        return Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white.opacity(mode > 1 ? 1 : 0.8))
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .frame(width: 28, height: 28)
            .background { Circle().fill(.white.opacity(mode > 1 ? 0.2 : 0)) }
            .scaleEffect(pressed ? M.pressedScale : 1)
            .animation(reduceMotion ? nil : M.releaseAnimation, value: mode)
            .animation(reduceMotion ? nil : (pressed ? M.pressAnimation : M.releaseAnimation), value: pressed)
    }

    private var lyricsToggleButton: some View {
        let pressed = model.lyricsButtonPressed
        let glyphOpacity: Double = {
            if model.hasSyncedLyrics { return 0.88 }
            if case .loading = model.lyricsStatus { return 0.58 }
            if model.lyricsDocument != nil { return 0.58 }
            return 0.38
        }()
        return ZStack {
            Circle()
                .fill(Color.white.opacity(pressed ? 0.16 : 0.0))
            Image(systemName: NowPlayingExpanded.lyricsToggleSymbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.white.opacity(glyphOpacity))
                .offset(y: 0.5)
        }
        .frame(width: LyricsExpandedMetrics.lyricsToggleButtonSize.width,
               height: LyricsExpandedMetrics.lyricsToggleButtonSize.height)
        .scaleEffect(pressed ? 0.85 : 1.0)
        .animation(reduceMotion ? nil : (pressed ? M.pressAnimation : M.releaseAnimation), value: pressed)
    }

    /// ContentInlineSliderView: [elapsed, fixed width, trailing] [CapsuleProgress] [remaining, fixed width, leading];
    /// labels caption2 medium, Color.secondary, primary while dragging (TimelineControlTimeLabelLockScreenStyleView).
    private var timeline: some View {
        TimelineView(.animation(minimumInterval: nil,
                                paused: M.timelinePaused(isPlaying: model.isPlaying, scrubbing: model.scrub != nil))) { tl in
            let info = model.info
            let rawDuration = info?.duration
            let d = (rawDuration.map { $0.isFinite && $0 > 0 } == true) ? (rawDuration ?? 0) : 0
            let scrubbing = d > 0 && model.scrub != nil
            let p = d > 0 ? min(max(model.scrubValue ?? info?.progress(at: tl.date) ?? 0, 0), 1) : 0
            let e = scrubbing ? p * d : (info?.elapsed(at: tl.date) ?? 0)
            let remaining = d > 0 ? -(d - e) : 0
            let st = M.stretch(scrubbing ? (model.scrub ?? p) : p), w = M.labelWidths(duration: max(d, e, 0))
            HStack(spacing: M.timelineSpacing) {
                Text(NowPlayingInfo.label(e)).frame(width: w.elapsed, alignment: .trailing)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.quaternary)
                        Rectangle().fill(scrubbing ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondary))
                            .frame(width: max(0, g.size.width * p))
                    }
                    .frame(height: M.capsuleHeight)
                    .clipShape(Capsule())
                    .scaleEffect(x: st.x, y: st.y, anchor: st.anchor)
                    .animation(scrubbing ? nil : M.snapBack, value: st.x)
                    .frame(maxHeight: .infinity)
                }
                Text(NowPlayingInfo.label(remaining)).frame(width: w.remaining, alignment: .leading)
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(scrubbing ? Color.primary : Color.secondary)
            .animation(scrubbing ? M.scrubBegin : M.scrubEnd, value: scrubbing)
        }
    }

    private var controls: some View {
        HStack(spacing: M.controlSpacing) {
            sideControl(.previousTrack, box: M.sideControlBox)
            playPauseControl
            sideControl(.nextTrack, box: M.sideControlBox)
        }
        .foregroundStyle(.primary)
    }

    private var playPauseControl: some View {
        let box = M.centerControlBox
        return control(.togglePlayPause, box: box) {
            glyph(.playPause, model.isPlaying ? "pause" : "play", symbol: M.playPauseSymbol(model.isPlaying),
                  size: M.centerControlFont, box: box, flipped: false)
        }
    }

    private func sideControl(_ button: NowPlayingCommand, box: CGSize) -> some View {
        let backward = button == .previousTrack
        let action = model.transportAction(button)
        return control(button, box: box) {
            if let seconds = model.skipIntervals[action] {
                SkipGlyph(reduceMotion: reduceMotion, backward: backward, seconds: seconds,
                          taps: model.skipCount[action, default: 0], box: box)
            } else {
                glyph(.nextPrevious, M.nextPreviousState(taps: model.skipCount[button, default: 0]),
                      symbol: backward ? "backward.fill" : "forward.fill", size: M.controlFont, box: box, flipped: backward)
            }
        }
    }

    /// The system package when it loads (PackageView), the plain SF Symbol otherwise; sized to the constant 27.3 box.
    @ViewBuilder
    private func glyph(_ file: PackageGlyph.File, _ state: String, symbol: String, size: CGFloat, box: CGSize, flipped: Bool) -> some View {
        if PackageGlyph.isAvailable(file) {
            PackageGlyphView(file: file, state: state, box: box, flipped: flipped).frame(width: box.width, height: box.height)
        } else {
            Image(systemName: symbol).font(.system(size: size)).frame(width: box.width, height: box.height)
        }
    }

    /// TransportControlsStyle font: Font.system(size:) with no weight (0x2a1643278); TransportControlDefaultStyle
    /// (0x2a163f3f4): scale 0.8 on label, then highlight Circle behind it (scale 1.5 / 1.75), then press/release animation.
    private func control<G: View>(_ c: NowPlayingCommand, box: CGSize, @ViewBuilder glyph: () -> G) -> some View {
        let pressed = model.pressed == c
        return glyph()
            .frame(width: box.width, height: box.height)
            .scaleEffect(pressed ? M.pressedScale : 1)
            .background {
                Circle().fill(Color.white.opacity(M.highlightOpacity))
                    .scaleEffect(M.highlightScale(pressed: pressed))
                    .opacity(pressed ? 1 : 0)
            }
            .animation(pressed ? M.pressAnimation : M.releaseAnimation, value: pressed)
            .frame(height: M.controlsRow)
    }
}
