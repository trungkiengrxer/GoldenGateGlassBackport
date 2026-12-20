// Apple Music LyricsX-faithful Dynamic Island lyrics UI:
// CoreAnimation CALayer + LineProgressGradientLayer + CADisplayLink (60-120 Hz) word/syllable sweep,
// verified Apple syllable lift/emphasis/glow springs, event-driven boundary scheduler,
// 3-dot breathing interlude, expanded Lyrics view (356 x 216), and centered compact live lyric wing.
// Verified contracts: docs/RE-27-LYRICS.md.
import AppKit
import CoreText
import QuartzCore
import SwiftUI

// MARK: - Interactive Target & Layout Metrics

enum LyricsHeaderButton: Equatable {
    case playPause
    case back
    case pin
}

enum LyricsCompactMetrics {
    static let preferredTrailingWidth: CGFloat = 196
    static let minimumTrailingWidth: CGFloat = 76
    static let fontSize: CGFloat = 12
    static let waveformGap: CGFloat = 6
    static let sweepFeatherWidth: CGFloat = 10
    static let marqueeFeather: CGFloat = NowPlayingMetrics.marqueeFeather // 6 pt (MediaCoreUI.MaskView [V])
    static let interludeDotSide: CGFloat = 5
    static let interludeDotGap: CGFloat = 4

    /// Computes leading and trailing horizontal edge feather widths for the compact lyric viewport.
    /// - Fitting text (`contentWidth <= viewportWidth`): `(0, 0)` (no edge mask, centered cleanly).
    /// - Overflowing text at rest (`scrollOffset == 0`): `(0, feather)` so the first glyph is NEVER dimmed at rest.
    /// - Scrolling left (`scrollOffset < 0`): leading feather ramps smoothly `0 -> feather` across the first `feather` pt.
    static func edgeMaskFeathers(
        contentWidth: CGFloat,
        viewportWidth: CGFloat,
        scrollOffset: CGFloat,
        feather: CGFloat = marqueeFeather
    ) -> (leading: CGFloat, trailing: CGFloat) {
        guard contentWidth > viewportWidth + 0.5, viewportWidth > 0, feather > 0 else {
            return (0, 0)
        }
        let scrolled = max(0, -scrollOffset)
        return (min(feather, scrolled), min(feather, viewportWidth * 0.25))
    }
}

enum LyricsExpandedMetrics {
    static let width: CGFloat = 356
    static let height: CGFloat = 216
    static let size = CGSize(width: width, height: height)

    static let horizontalPadding: CGFloat = 16
    static let topPadding: CGFloat = 14
    static let headerHeight: CGFloat = 38
    static let artworkSide: CGFloat = 38
    static let artworkRadius: CGFloat = 9
    static let headerButtonSide: CGFloat = 30
    static let headerButtonSpacing: CGFloat = 8

    static let viewportTop: CGFloat = 60
    static let viewportBottomInset: CGFloat = 14
    static var viewportHeight: CGFloat { height - viewportTop - viewportBottomInset }
    static let activeAnchorFraction: CGFloat = 0.38
    static let lineSpacing: CGFloat = 13
    static let interludeDotSide: CGFloat = 8
    static let interludeDotGap: CGFloat = 6
    static let interludeClearanceBelow: CGFloat = 16
    static let interludeClearanceAbove: CGFloat = 14

    // Verified macOS 26.6 CoreGlyphs/nofill_to_fill.strings pairing: matching fill variants avoid outline->fill flash.
    static let lockUnlockedSymbol = "lock.open.fill"
    static let lockLockedSymbol = "lock.fill"

    /// Computes vertical positioning for synced lyrics lines and the 3-dot interlude so the dots
    /// never collide with either the upcoming line (intro/mid-song) or the previous line (mid-song).
    static func syncedInterludeGeometry(
        entries: [LyricsLineLayoutEntry],
        focusIndex: Int,
        hasInterlude: Bool
    ) -> (autoOffset: CGFloat, interludeY: CGFloat, pastLineShift: CGFloat) {
        let anchorY = viewportHeight * activeAnchorFraction
        let interludeY = max(CGFloat(14), anchorY - 16)
        guard focusIndex >= 0 && focusIndex < entries.count else {
            return (anchorY, interludeY, 0)
        }
        var autoOffset = anchorY - entries[focusIndex].midY
        var pastLineShift: CGFloat = 0
        if hasInterlude {
            let minFocusTop = interludeY + interludeDotSide + interludeClearanceBelow
            autoOffset = max(autoOffset, minFocusTop - entries[focusIndex].top)
            if focusIndex > 0 {
                let prevBottom = entries[focusIndex - 1].top + entries[focusIndex - 1].height + autoOffset
                let maxPrevBottom = interludeY - interludeClearanceAbove
                if prevBottom > maxPrevBottom {
                    pastLineShift = prevBottom - maxPrevBottom
                }
            }
        }
        return (autoOffset, interludeY, pastLineShift)
    }

    static let bottomRightPadding: CGFloat = 14
    static let pinButtonSide: CGFloat = 24
    static let miniWaveformSide: CGFloat = 14
    static let bottomClusterSpacing: CGFloat = 8

    // Opt-in quote-bubble toggle button inside stock NowPlayingExpanded (286 x 153).
    // Centered at x = 28 pt (40 pt left of prev at x = 68 pt), 28 x 28 hit box -> x in [14, 42],
    // cleanly clearing NowPlayingMetrics.control(at:) which extends left to 68 - 24 = 44 pt.
    static let lyricsToggleButtonSize = CGSize(width: 28, height: 28)
    static var lyricsToggleButtonCenter: CGPoint {
        let top = NowPlayingMetrics.margin + NowPlayingMetrics.artwork
            + NowPlayingMetrics.timelineTop + NowPlayingMetrics.timelineRow + NowPlayingMetrics.controlsTop
        return CGPoint(x: 28, y: top + NowPlayingMetrics.controlsRow / 2)
    }
    static var lyricsToggleButtonFrame: CGRect {
        let c = lyricsToggleButtonCenter, s = lyricsToggleButtonSize
        return CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
    }

    // Header & chrome hit rects inside NowPlayingLyricsExpanded (356 x 216, top-left origin).
    static let artworkFrame = CGRect(x: horizontalPadding, y: topPadding, width: artworkSide, height: artworkSide)
    static let backButtonFrame = CGRect(
        x: width - horizontalPadding - headerButtonSide,
        y: topPadding + (headerHeight - headerButtonSide) / 2,
        width: headerButtonSide,
        height: headerButtonSide
    )
    static let playPauseButtonFrame = CGRect(
        x: backButtonFrame.minX - headerButtonSpacing - headerButtonSide,
        y: backButtonFrame.minY,
        width: headerButtonSide,
        height: headerButtonSide
    )
    static let pinButtonFrame = CGRect(
        x: width - bottomRightPadding - pinButtonSide,
        y: height - bottomRightPadding - pinButtonSide,
        width: pinButtonSide,
        height: pinButtonSide
    )
    static var viewportFrame: CGRect {
        CGRect(x: 0, y: viewportTop, width: width, height: viewportHeight)
    }

    static func isLyricsToggleHit(_ p: CGPoint) -> Bool {
        lyricsToggleButtonFrame.contains(p)
    }

    static func isArtworkHit(_ p: CGPoint) -> Bool {
        artworkFrame.contains(p)
    }

    static func headerButton(at p: CGPoint) -> LyricsHeaderButton? {
        if playPauseButtonFrame.insetBy(dx: -2, dy: -2).contains(p) { return .playPause }
        if backButtonFrame.insetBy(dx: -2, dy: -2).contains(p) { return .back }
        if pinButtonFrame.insetBy(dx: -3, dy: -3).contains(p) { return .pin }
        return nil
    }

    static func lineIndex(at p: CGPoint, lineFrames: [Int: CGRect]) -> Int? {
        guard viewportFrame.contains(p), headerButton(at: p) == nil else { return nil }
        for (idx, frame) in lineFrames where frame.contains(p) {
            return idx
        }
        return nil
    }

    static func localizedLoadingText(language: String = BannerMetrics.language) -> String {
        language.hasPrefix("vi") ? "Đang tải lời bài hát..." : "Loading Lyrics..."
    }

    static func localizedUnavailableText(language: String = BannerMetrics.language) -> String {
        language.hasPrefix("vi") ? "Chưa có lời bài hát" : "Lyrics Not Available"
    }
}

// MARK: - Apple Music LyricsX Verified Animation & Visual Metrics

enum LyricsAnimationMetrics {
    struct SpringSpec: Equatable {
        let mass: Double
        let stiffness: Double
        let damping: Double
        let response: Double
        let dampingRatio: Double

        var swiftUIAnimation: Animation {
            .interpolatingSpring(mass: mass, stiffness: stiffness, damping: damping)
        }

        func caSpring(keyPath: String) -> CASpringAnimation {
            let anim = CASpringAnimation(keyPath: keyPath)
            anim.mass = CGFloat(mass)
            anim.stiffness = CGFloat(stiffness)
            anim.damping = CGFloat(damping)
            anim.initialVelocity = 0
            anim.duration = anim.settlingDuration
            anim.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            return anim
        }
    }

    struct InterludeVisualState: Equatable {
        let containerScale: CGFloat
        let containerOpacity: Double
        let dotOpacities: [Double]
    }

    // Verified Apple Music LyricsX spring constants (docs/RE-27-LYRICS.md Section 1.1-1.3).
    static func fromDampingResponse(dampingRatio: Double, response: Double, mass: Double = 1.0) -> SpringSpec {
        let w = 2.0 * .pi / max(response, 1e-4)
        let stiffness = mass * w * w
        let damping = dampingRatio * 2.0 * sqrt(stiffness * mass)
        return SpringSpec(mass: mass, stiffness: stiffness, damping: damping, response: response, dampingRatio: dampingRatio)
    }

    /// Fallback fixed line-change spring (`LyricsSpecs.lineChangeSpringTimingParametersValues` 0x1001d2d2c).
    static let fallbackLineChangeSpring: SpringSpec = {
        let mass = 1.0, stiffness = 100.0, damping = 18.0
        let response = 2.0 * .pi / sqrt(stiffness / mass)
        let dampingRatio = damping / (2.0 * sqrt(stiffness * mass))
        return SpringSpec(mass: mass, stiffness: stiffness, damping: damping, response: response, dampingRatio: dampingRatio)
    }()

    /// Dynamic line-change scroll spring (`LyricsSpecs` sub_1001d1a10 via sub_1001e0994):
    /// `t = clamp((min(d, 0.75) - 0.2) / 0.55, 0, 1)`
    /// `dampingRatio = 0.78 + (1 - t) * 0.12` (0.90 at <= 0.2 s -> 0.78 at >= 0.75 s)
    /// `response = 0.48 + t * 0.27` (0.48 s at <= 0.2 s -> 0.75 s at >= 0.75 s)
    static func lineChangeSpring(availableDuration d: Double?) -> SpringSpec {
        guard let d, d.isFinite, d > 0 else { return fallbackLineChangeSpring }
        let clamped = min(d, 0.75)
        let t = min(max((clamped - 0.2) / 0.55, 0), 1)
        let dampingRatio = 0.78 + (1.0 - t) * 0.12
        let response = 0.48 + t * 0.27
        return fromDampingResponse(dampingRatio: dampingRatio, response: response)
    }

    /// Tap-to-jump scroll spring (`SyncedLyricsVisualExperienceManager` sub_1001dcbd4).
    static let tapToJumpSpring: SpringSpec = {
        let mass = 2.0, stiffness = 260.0, damping = 50.0
        let response = 2.0 * .pi / sqrt(stiffness / mass)
        let dampingRatio = damping / (2.0 * sqrt(stiffness * mass))
        return SpringSpec(mass: mass, stiffness: stiffness, damping: damping, response: response, dampingRatio: dampingRatio)
    }()

    /// Syllable vertical lift & settle-back spring (`SyncedLyricsLineLayer.Syllable` sub_100189c0c, `0x10016dfb0`,
    /// and WordLayer glow-OFF spring `0x10018e450`).
    static let syllableLiftSpring: SpringSpec = {
        let mass = 1.0, stiffness = 14.0, damping = 7.0
        let response = 2.0 * .pi / sqrt(stiffness / mass)
        let dampingRatio = damping / (2.0 * sqrt(stiffness * mass))
        return SpringSpec(mass: mass, stiffness: stiffness, damping: damping, response: response, dampingRatio: dampingRatio)
    }()

    /// Background vocal show/hide springs (`SBS_TextContentLayer` sub_10018ecc0).
    static let bgVocalShowSpring: SpringSpec = {
        let mass = 1.0, stiffness = 30.0, damping = 9.0
        let response = 2.0 * .pi / sqrt(stiffness / mass)
        let dampingRatio = damping / (2.0 * sqrt(stiffness * mass))
        return SpringSpec(mass: mass, stiffness: stiffness, damping: damping, response: response, dampingRatio: dampingRatio)
    }()
    static let bgVocalHideSpring = fromDampingResponse(dampingRatio: 1.0, response: 0.2)

    static func emphasisUpSpring(duration: Double) -> SpringSpec {
        fromDampingResponse(dampingRatio: 1.0, response: min(max(duration, 0.2), 3.0))
    }
    static let emphasisDownSpring = fromDampingResponse(dampingRatio: 1.0, response: 1.5)

    // Cascading per-line stagger delay (macOS sidebar/compact cadence: 0.02 s).
    static let lineDelay: Double = 0.02
    static func cascadeDelay(rank k: Int) -> Double {
        Double(max(k - 1, 0)) * lineDelay
    }

    // Typography & visual hierarchy constants scaled from Apple Music LyricsX for 356 pt card.
    static let lyricFontSize: CGFloat = 18
    static let bgVocalFontRatio: CGFloat = 0.63
    static let bgVocalFontSize: CGFloat = 11.5
    static let bgVocalTopSpacing: CGFloat = 6
    static let vocalGroupWidthCoefficient: CGFloat = 0.85

    static let activeSungOpacity: Double = 1.0
    static let activeUnsungOpacity: Double = 0.48
    static let inactiveOpacity: Double = 0.38
    static let scrollingInactiveOpacity: Double = 0.55

    static let activeScale: CGFloat = 1.0
    static let inactiveScale: CGFloat = 0.95
    static let touchDownScale: CGFloat = 0.95
    static let bgVocalDeselectedScale: CGFloat = 0.90

    static let sweepFeatherWidth: CGFloat = 14
    static let syllableLift: CGFloat = 2.0
    static let emphasisMaxScale: CGFloat = 1.14
    static let emphasisGlowMaxOpacity: Double = 0.4
    static let emphasisGlowRadius: CGFloat = 5.0 // Verified Apple Music WordLayer specs[+0x238] [V]

    static let manualScrollHoldDuration: TimeInterval = 3.5

    /// Verified Apple Music `WordLayer.sub_10018bb2c` (`0x10018c640..0x10018c720` [V]) per-glyph stagger step:
    /// `step = min((duration / max(N, 1)) * 0.4, 0.4)`.
    static func glyphEmphasisStep(duration: Double, glyphCount: Int) -> Double {
        let n = Double(max(glyphCount, 1))
        return min((max(duration, 0) / n) * 0.4, 0.4)
    }

    /// Verified Apple Music `WordLayer` Phase 1 scale-up delay (`0x10018c6d8` [V]): 1-based `(i + 1) * step`.
    static func glyphScaleUpDelay(index: Int, duration: Double, glyphCount: Int) -> Double {
        Double(max(index, 0) + 1) * glyphEmphasisStep(duration: duration, glyphCount: glyphCount)
    }

    /// Verified Apple Music `WordLayer` Phase 2 settle-down delay (`0x10018cf2c` [V]): `(2.0 * D / N) + (i + 1) * step`.
    static func glyphSettleDelay(index: Int, duration: Double, glyphCount: Int) -> Double {
        let n = Double(max(glyphCount, 1))
        return (2.0 * max(duration, 0) / n) + glyphScaleUpDelay(index: index, duration: duration, glyphCount: glyphCount)
    }

    /// Verified Apple Music `GlyphLayer` symmetric spread + upward emphasis pop (`0x10018cd50..0x10018ce30` [V]):
    /// - `dx = 0.5 * (scale - 1.0) * (glyphX - wordW * 0.5)` (expands symmetrically outward from word horizontal center)
    /// - `dy = 0.25 * (glyphY * (1.0 + scale) - wordH * (scale - 1.0)) - lift - glyphY`
    ///   (adds `-0.25 * wordH * (scale - 1.0)` subtle upward emphasis pop on top of `-lift`)
    static func glyphEmphasisOriginOffset(
        glyphX: CGFloat,
        glyphY: CGFloat,
        wordW: CGFloat,
        wordH: CGFloat,
        scale: CGFloat,
        lift: CGFloat = syllableLift
    ) -> CGPoint {
        let dx = 0.5 * (scale - 1.0) * (glyphX - wordW * 0.5)
        let dy = 0.25 * (glyphY * (1.0 + scale) - wordH * (scale - 1.0)) - lift - glyphY
        return CGPoint(x: dx, y: dy)
    }

    /// Verified Apple `Line.sub_1001689d4` syllable feather multiplier (`0x100169144..0x100169334`):
    /// `1.0` on last syllable, `0.25` for short split syllables (`< 3` chars with next syllable),
    /// `0.5` for `< 3` glyph standalone words, and `1.0` on per-word sweep otherwise.
    static func syllableFeatherWidth(
        baseFeather: CGFloat,
        wordText: String,
        isLast: Bool,
        hasNextSyllable: Bool
    ) -> CGFloat {
        let count = wordText.trimmingCharacters(in: .whitespaces).count
        let mult: CGFloat
        if isLast {
            mult = 1.0
        } else if count < 3 && hasNextSyllable {
            mult = 0.25
        } else if count < 3 {
            mult = 0.5
        } else {
            mult = 1.0
        }
        return max(4, baseFeather * mult)
    }

    /// Progressive Gaussian blur curve tuned for 18 pt compact lyrics (keeping adjacent lines comfortably previewable
    /// while preserving Apple Music depth): Active `0.0 pt`, next (`d = 1`) `0.6 pt`, `d = 2` `1.1 pt`, `d >= 3` `1.6 pt`
    /// cap, past `1.2 pt`. Returns `0` while manually scrolling or under Reduce Motion.
    static func blurRadius(
        lineIndex: Int,
        activeIndices: Range<Int>,
        isScrolling: Bool = false,
        reduceMotion: Bool = false
    ) -> CGFloat {
        if isScrolling || reduceMotion { return 0 }
        guard !activeIndices.isEmpty else {
            let d = max(lineIndex, 0) + 1
            return CGFloat(min(0.1 + Double(d) * 0.5, 1.6))
        }
        if activeIndices.contains(lineIndex) { return 0 }
        if lineIndex < activeIndices.lowerBound { return 1.2 }
        let lastSelected = activeIndices.upperBound - 1
        let d = lineIndex - lastSelected
        return CGFloat(min(0.1 + Double(d) * 0.5, 1.6))
    }

    static func lineOpacity(lineIndex: Int, activeIndices: Range<Int>, isScrolling: Bool) -> Double {
        if activeIndices.contains(lineIndex) { return activeSungOpacity }
        if isScrolling { return scrollingInactiveOpacity }
        guard !activeIndices.isEmpty else {
            if lineIndex == 0 { return 0.55 }
            if lineIndex == 1 { return 0.42 }
            return 0.32
        }
        if lineIndex < activeIndices.lowerBound {
            return inactiveOpacity // 0.38
        }
        let d = lineIndex - (activeIndices.upperBound - 1)
        if d == 1 { return 0.48 }
        if d == 2 { return inactiveOpacity } // 0.38
        return 0.30
    }

    /// Apple Music `MusicInstrumentalContentLayer` verified 3-dot breathing & exit choreography:
    /// - Breath: uniform scale oscillating smoothly between `0.90x` and `1.20x` (~2 s half-cycle).
    /// - Countdown fill: dots sequentially ramp from `0.1` to `1.0` across `t0 + 1.0 ... tEnd - 1.8`.
    /// - Exit (last `1.8 s`): `1.0 s` swell to `1.20x`, then `0.5 s` ease-in shrink to `0.20x` + `0.3 s` fade to `0.0`.
    static func interludeFrame(interlude: InstrumentalInterlude, at time: Double) -> InterludeVisualState {
        let dur = max(interlude.end - interlude.start, 0.001)
        let elapsed = min(max(time - interlude.start, 0), dur)
        let remaining = dur - elapsed

        let fillStart = min(1.0, dur * 0.15)
        let fillEnd = max(fillStart + 0.01, dur - 1.8)
        let perDot = (fillEnd - fillStart) / 3.0
        let dotOpacities: [Double] = (0..<3).map { idx in
            let start = fillStart + Double(idx) * perDot
            let frac = min(max((elapsed - start) / perDot, 0), 1)
            return 0.1 + 0.9 * frac
        }

        if dur >= 2.0 && remaining <= 1.8 {
            let exitElapsed = 1.8 - remaining
            if exitElapsed < 1.0 {
                let p = min(max(exitElapsed / 1.0, 0), 1)
                let eased = 1.0 - pow(1.0 - p, 2.2)
                let scale = 1.0 + 0.20 * eased
                return InterludeVisualState(containerScale: CGFloat(scale), containerOpacity: 1.0, dotOpacities: dotOpacities)
            }
            let shrinkElapsed = exitElapsed - 1.0
            let shrinkP = min(max(shrinkElapsed / 0.5, 0), 1)
            let scale = 1.20 - 1.00 * (shrinkP * shrinkP)
            let fadeP = min(max(shrinkElapsed / 0.3, 0), 1)
            let opacity = max(0.0, 1.0 - fadeP * fadeP)
            return InterludeVisualState(containerScale: CGFloat(scale), containerOpacity: opacity, dotOpacities: dotOpacities)
        }

        let breathSpan = max(dur - 1.8, 0.5)
        let cycles = max(1.0, floor(breathSpan / 4.0))
        let cycleDur = breathSpan / cycles
        let tBreath = max(elapsed - 0.2, 0)
        let wave = 0.5 - 0.5 * cos((tBreath / cycleDur) * 2.0 * .pi)
        let scale = 0.90 + 0.30 * wave
        return InterludeVisualState(containerScale: CGFloat(scale), containerOpacity: 1.0, dotOpacities: dotOpacities)
    }
}

// MARK: - Event-Driven Boundary Scheduler (Replaces 30 FPS Outer SwiftUI TimelineView)

enum LyricsBoundarySchedule {
    /// Returns the exact playback timestamp (in track seconds, before headstart) of the next active-line
    /// or interlude transition strictly after `time`, or `nil` when no further boundaries remain.
    static func nextBoundary(
        in doc: LyricsDocument,
        at time: Double,
        headstart: Double = LyricsEngine.defaultHeadstart
    ) -> Double? {
        guard doc.kind != .plain, !doc.lines.isEmpty, time.isFinite else { return nil }
        let threshold = time + 0.005
        var best: Double?

        func consider(_ rawTime: Double) {
            let boundary = max(0, rawTime - headstart)
            guard boundary > threshold else { return }
            if let current = best {
                if boundary < current { best = boundary }
            } else {
                best = boundary
            }
        }

        for line in doc.lines {
            consider(line.start)
            if let end = line.end, end.isFinite, end > line.start {
                consider(end)
            }
        }
        return best
    }
}

/// Schedules a single one-shot timer for the next lyric line / interlude boundary so SwiftUI only re-evaluates
/// once every ~1.5-4 s instead of thrashing at 30 Hz.
final class LyricsBoundaryDriver: ObservableObject {
    @Published private(set) var tick: UInt64 = 0
    private var timer: DispatchSourceTimer?

    deinit {
        cancel()
    }

    func cancel() {
        timer?.cancel()
        timer = nil
    }

    func reschedule(model: NowPlayingModel, nowMediaTime: Double = CACurrentMediaTime()) {
        cancel()
        guard model.isPlaying,
              let doc = model.lyricsDocument,
              doc.kind != .plain else { return }
        let rate = model.clockSmoother.rate
        guard rate > 0.01 else { return }
        let elapsed = model.smoothedElapsed(atMediaTime: nowMediaTime)
        guard let nextTrackTime = LyricsBoundarySchedule.nextBoundary(in: doc, at: elapsed) else { return }

        let delay = max((nextTrackTime - elapsed) / rate, 0.03)
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + delay, leeway: .milliseconds(8))
        source.setEventHandler { [weak self, weak model] in
            guard let self else { return }
            self.timer?.cancel()
            self.timer = nil
            self.tick &+= 1
            if let model {
                self.reschedule(model: model, nowMediaTime: CACurrentMediaTime())
            }
        }
        timer = source
        source.resume()
    }
}

// MARK: - CoreText Word Placement & Deterministic Line Layout Cache

struct AppleLyricsWordPlacement: Equatable {
    let wordIndex: Int
    let rowIndex: Int
    let rect: CGRect
    let text: String
    let isLastInRow: Bool
}

struct AppleLyricsLineLayout: Equatable {
    let placements: [AppleLyricsWordPlacement]
    let totalHeight: CGFloat
    let rowHeight: CGFloat
    let contentWidth: CGFloat

    static let empty = AppleLyricsLineLayout(placements: [], totalHeight: 0, rowHeight: 0, contentWidth: 0)

    /// Computes exact CoreText word placements and wrapped row height for `words` within `maxWidth`.
    /// Shared by BOTH `LyricsComputedLayout` and `AppleLyricsLineView` so activation has 0.0 pt height delta.
    static func compute(
        words: [LyricWord],
        maxWidth: CGFloat,
        font: NSFont,
        alignment: HorizontalAlignment,
        lineSpacing: CGFloat = 2
    ) -> AppleLyricsLineLayout {
        let rowHeight = ceil(font.ascender - font.descender + font.leading)
        guard !words.isEmpty else {
            return AppleLyricsLineLayout(placements: [], totalHeight: rowHeight, rowHeight: rowHeight, contentWidth: 0)
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let spaceWidth = measureTextWidth(" ", attributes: attrs)

        struct Cluster {
            let wordIndices: [Int]
            let widths: [CGFloat]
            let totalWidth: CGFloat
            let trailingSpace: Bool
        }

        // Group indivisible split syllables (`trailingSpace == false`) into clusters so words never wrap mid-syllable.
        var clusters: [Cluster] = []
        var bufIndices: [Int] = []
        var bufWidths: [CGFloat] = []
        var bufWidth: CGFloat = 0

        for (i, w) in words.enumerated() {
            let width = measureTextWidth(w.text, attributes: attrs)
            bufIndices.append(i)
            bufWidths.append(width)
            bufWidth += width
            if w.trailingSpace || i == words.count - 1 {
                clusters.append(Cluster(
                    wordIndices: bufIndices,
                    widths: bufWidths,
                    totalWidth: bufWidth,
                    trailingSpace: w.trailingSpace && i < words.count - 1
                ))
                bufIndices = []
                bufWidths = []
                bufWidth = 0
            }
        }

        struct Row {
            var clusters: [Cluster] = []
            var width: CGFloat = 0
        }

        var rows: [Row] = []
        var current = Row()
        let wrapLimit = max(40, maxWidth)

        for cluster in clusters {
            let gap: CGFloat = current.clusters.isEmpty ? 0 : spaceWidth
            if !current.clusters.isEmpty && (current.width + gap + cluster.totalWidth) > wrapLimit {
                rows.append(current)
                current = Row(clusters: [cluster], width: cluster.totalWidth)
            } else {
                current.clusters.append(cluster)
                current.width += gap + cluster.totalWidth
            }
        }
        if !current.clusters.isEmpty { rows.append(current) }

        var placements: [AppleLyricsWordPlacement] = []
        placements.reserveCapacity(words.count)
        var widest: CGFloat = 0

        for (rowIdx, row) in rows.enumerated() {
            widest = max(widest, row.width)
            let y = CGFloat(rowIdx) * (rowHeight + lineSpacing)
            var x: CGFloat
            switch alignment {
            case .trailing:
                x = max(0, maxWidth - row.width)
            case .center:
                x = max(0, (maxWidth - row.width) / 2)
            default:
                x = 0
            }
            for (cIdx, cluster) in row.clusters.enumerated() {
                for (wOffset, wordIdx) in cluster.wordIndices.enumerated() {
                    let w = cluster.widths[wOffset]
                    let isLast = (cIdx == row.clusters.count - 1) && (wOffset == cluster.wordIndices.count - 1)
                    placements.append(AppleLyricsWordPlacement(
                        wordIndex: wordIdx,
                        rowIndex: rowIdx,
                        rect: CGRect(x: x, y: y, width: w, height: rowHeight),
                        text: words[wordIdx].text,
                        isLastInRow: isLast
                    ))
                    x += w
                }
                if cIdx < row.clusters.count - 1 {
                    x += spaceWidth
                }
            }
        }

        let totalHeight = max(rowHeight, CGFloat(rows.count) * rowHeight + CGFloat(max(rows.count - 1, 0)) * lineSpacing)
        return AppleLyricsLineLayout(placements: placements, totalHeight: totalHeight, rowHeight: rowHeight, contentWidth: widest)
    }

    static func measureTextWidth(_ text: String, attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

struct LyricsLineLayoutEntry: Equatable {
    let index: Int
    let top: CGFloat
    let height: CGFloat
    let mainHeight: CGFloat
    let bgHeight: CGFloat
    let maxTextWidth: CGFloat

    init(
        index: Int,
        top: CGFloat,
        height: CGFloat,
        mainHeight: CGFloat? = nil,
        bgHeight: CGFloat = 0,
        maxTextWidth: CGFloat
    ) {
        self.index = index
        self.top = top
        self.height = height
        self.mainHeight = mainHeight ?? max(0, height - 4)
        self.bgHeight = bgHeight
        self.maxTextWidth = maxTextWidth
    }

    var midY: CGFloat { top + height / 2 }
}

struct LyricsComputedLayout: Equatable {
    let entries: [LyricsLineLayoutEntry]
    let totalHeight: CGFloat

    static let empty = LyricsComputedLayout(entries: [], totalHeight: 0)

    static func compute(for doc: LyricsDocument) -> LyricsComputedLayout {
        typealias M = LyricsExpandedMetrics
        typealias A = LyricsAnimationMetrics

        let fullWidth = M.width - 2 * M.horizontalPadding
        let duetWidth = floor(fullWidth * A.vocalGroupWidthCoefficient)
        let hasOpposite = doc.lines.contains(where: \.isOppositeAgent)

        let mainFont: NSFont = doc.kind == .plain
            ? .systemFont(ofSize: 15, weight: .semibold)
            : .boldSystemFont(ofSize: A.lyricFontSize)
        let bgFont = NSFont.boldSystemFont(ofSize: A.bgVocalFontSize)
        let mainLineHeight = ceil(mainFont.ascender - mainFont.descender + mainFont.leading)
        let bgLineHeight = ceil(bgFont.ascender - bgFont.descender + bgFont.leading)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.lineSpacing = 2

        let mainAttrs: [NSAttributedString.Key: Any] = [.font: mainFont, .paragraphStyle: paragraphStyle]
        let bgAttrs: [NSAttributedString.Key: Any] = [.font: bgFont, .paragraphStyle: paragraphStyle]

        var entries: [LyricsLineLayoutEntry] = []
        entries.reserveCapacity(doc.lines.count)
        var y: CGFloat = 0

        for (i, line) in doc.lines.enumerated() {
            let maxW = (hasOpposite && doc.kind != .plain) ? duetWidth : fullWidth
            let align: HorizontalAlignment = line.isOppositeAgent ? .trailing : .leading

            let mainH: CGFloat
            if doc.kind == .word && !line.words.isEmpty {
                mainH = AppleLyricsLineLayout.compute(
                    words: line.words,
                    maxWidth: maxW,
                    font: mainFont,
                    alignment: align
                ).totalHeight
            } else if line.text.isEmpty {
                mainH = mainLineHeight
            } else {
                let rect = (line.text as NSString).boundingRect(
                    with: CGSize(width: max(40, maxW - 4), height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: mainAttrs
                )
                mainH = max(mainLineHeight, ceil(rect.height))
            }

            var bgH: CGFloat = 0
            if let bg = line.backgroundText, !bg.isEmpty, doc.kind != .plain {
                if doc.kind == .word && !line.backgroundWords.isEmpty {
                    bgH = AppleLyricsLineLayout.compute(
                        words: line.backgroundWords,
                        maxWidth: maxW,
                        font: bgFont,
                        alignment: align
                    ).totalHeight
                } else {
                    let bgRect = (bg as NSString).boundingRect(
                        with: CGSize(width: max(40, maxW - 4), height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: bgAttrs
                    )
                    bgH = max(bgLineHeight, ceil(bgRect.height))
                }
            }

            let totalH = mainH + (bgH > 0 ? A.bgVocalTopSpacing + bgH : 0) + 4
            entries.append(LyricsLineLayoutEntry(
                index: i,
                top: y,
                height: totalH,
                mainHeight: mainH,
                bgHeight: bgH,
                maxTextWidth: maxW
            ))
            y += totalH + M.lineSpacing
        }

        let totalHeight = max(0, y - (doc.lines.isEmpty ? 0 : M.lineSpacing))
        return LyricsComputedLayout(entries: entries, totalHeight: totalHeight)
    }
}

// MARK: - CoreAnimation Primitives (Apple Music LineProgressGradientLayer + DisplayLink Proxy)

private let disabledLayerActions: [String: CAAction] = [
    "bounds": NSNull(),
    "position": NSNull(),
    "frame": NSNull(),
    "opacity": NSNull(),
    "locations": NSNull(),
    "contents": NSNull(),
    "transform": NSNull(),
    "sublayers": NSNull(),
    "shadowOpacity": NSNull(),
    "shadowRadius": NSNull(),
]

/// Weak target proxy so `CADisplayLink` never creates a retain cycle with its owning `NSView`.
private final class LyricsDisplayLinkProxy: NSObject {
    weak var owner: AnyObject?
    private let handler: (AnyObject) -> Void

    init<T: AnyObject>(owner: T, handler: @escaping (T) -> Void) {
        self.owner = owner
        self.handler = { obj in
            if let typed = obj as? T { handler(typed) }
        }
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        handler(owner)
    }
}

/// Persistent GPU mask matching Apple Music `LineProgressGradientLayer` (`0x1001eac90..0x1001eb8ec` [V]):
/// solid white `fillLayer` + trailing `[white, clear]` `CAGradientLayer` updated via frame-only writes.
private final class LineProgressGradientLayer: CALayer {
    private let fillLayer = CALayer()
    private let gradLayer = CAGradientLayer()

    override init() {
        super.init()
        setup()
    }

    override init(layer: Any) {
        super.init(layer: layer)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        masksToBounds = true
        actions = disabledLayerActions

        fillLayer.backgroundColor = CGColor(gray: 1, alpha: 1)
        fillLayer.actions = disabledLayerActions
        addSublayer(fillLayer)

        gradLayer.colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)]
        gradLayer.startPoint = CGPoint(x: 0, y: 0.5)
        gradLayer.endPoint = CGPoint(x: 1, y: 0.5)
        gradLayer.actions = disabledLayerActions
        addSublayer(gradLayer)
    }

    func setSweep(progress: Double, width: CGFloat, feather: CGFloat, height: CGFloat) {
        let clamped = min(max(progress, 0), 1)
        if clamped <= 0 || width <= 0 || height <= 0 {
            fillLayer.frame = .zero
            gradLayer.frame = .zero
            return
        }
        if clamped >= 1 {
            fillLayer.frame = CGRect(x: 0, y: 0, width: width, height: height)
            gradLayer.frame = .zero
            return
        }
        let f = min(feather, max(width * 0.65, 4))
        let sweepEnd = CGFloat(clamped) * (width + f)
        let solidW = max(0, sweepEnd - f)
        let gradW = max(0, min(f, sweepEnd))
        fillLayer.frame = CGRect(x: 0, y: 0, width: solidW, height: height)
        gradLayer.frame = CGRect(x: solidW, y: 0, width: gradW, height: height)
    }

    /// Sets a continuous sweep ending at pixel coordinate `sweepX` (used for single-row compact lines).
    func setSweepX(_ sweepX: CGFloat, totalWidth: CGFloat, feather: CGFloat, height: CGFloat) {
        if sweepX <= 0 || totalWidth <= 0 || height <= 0 {
            fillLayer.frame = .zero
            gradLayer.frame = .zero
            return
        }
        if sweepX >= totalWidth + feather {
            fillLayer.frame = CGRect(x: 0, y: 0, width: totalWidth, height: height)
            gradLayer.frame = .zero
            return
        }
        let solidW = max(0, min(totalWidth, sweepX - feather))
        let gradStart = solidW
        let gradEnd = min(totalWidth, sweepX)
        let gradW = max(0, gradEnd - gradStart)
        fillLayer.frame = CGRect(x: 0, y: 0, width: solidW, height: height)
        gradLayer.frame = CGRect(x: gradStart, y: 0, width: gradW, height: height)
    }
}

/// Pre-rasterizes a single-line lyric word/phrase into a sharp Retina `CGImage` with vertical padding
/// so tall ascenders and stacked Vietnamese diacritics never clip.
private func rasterizeLyricText(
    _ text: String,
    font: NSFont,
    color: NSColor,
    width: CGFloat,
    height: CGFloat,
    scale: CGFloat,
    padX: CGFloat = 2,
    padY: CGFloat = 3
) -> (image: CGImage, size: CGSize)? {
    let sc = max(scale, 1)
    let drawW = ceil(width + 2 * padX)
    let drawH = ceil(height + 2 * padY)
    let pxW = max(1, Int(ceil(drawW * sc)))
    let pxH = max(1, Int(ceil(drawH * sc)))

    guard let ctx = CGContext(
        data: nil,
        width: pxW,
        height: pxH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ) else { return nil }

    ctx.scaleBy(x: sc, y: sc)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(false)

    // Flip to AppKit top-left drawing coordinates so NSAttributedString draws upright with row 0 at top.
    ctx.translateBy(x: 0, y: drawH)
    ctx.scaleBy(x: 1, y: -1)

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let attr = NSAttributedString(string: text, attributes: [
        .font: font,
        .foregroundColor: color,
    ])
    attr.draw(at: CGPoint(x: padX, y: padY))
    NSGraphicsContext.restoreGraphicsState()

    guard let img = ctx.makeImage() else { return nil }
    return (img, CGSize(width: drawW, height: drawH))
}

// MARK: - CoreAnimation Active Word-Synced Line View (Expanded Lyrics)

final class AppleLyricsLineView: NSView {
    private enum EmphasisState { case idle, up, settled }
    private enum GlyphWavePhase { case idle, scaledUp, settledLifted }
    private enum WordGlowPhase { case off, on, settledOff }

    private final class WordSlot {
        let word: LyricWord
        let liftContainer = CALayer()
        let emphasisContainer = CALayer()
        let unsungLayer = CALayer()
        let sungLayer = CALayer()
        let sweepMask = LineProgressGradientLayer()
        let maskWidth: CGFloat
        let maskHeight: CGFloat
        let effectiveFeather: CGFloat
        var lastSweepState: Int = -1
        var isLifted = false
        var emphasisState: EmphasisState = .idle

        init(word: LyricWord, maskWidth: CGFloat, maskHeight: CGFloat, effectiveFeather: CGFloat) {
            self.word = word
            self.maskWidth = maskWidth
            self.maskHeight = maskHeight
            self.effectiveFeather = effectiveFeather
        }
    }

    /// Verified Apple Music `GlyphLayer` slot (`0x10018bb2c..0x10018e618` [V]):
    /// each grapheme in a held multi-syllable/single-syllable word animates its own staggered wave scale,
    /// symmetric outward spread, upward pop, settle-to-lifted position, and proportional syllable sweep.
    private final class GlyphSlot {
        let timingWord: LyricWord
        let glyphLayer = CALayer()
        let unsungLayer = CALayer()
        let sungLayer = CALayer()
        let sweepMask = LineProgressGradientLayer()
        let baseCenter: CGPoint
        let glyphCenterX: CGFloat
        let maskWidth: CGFloat
        let maskHeight: CGFloat
        let effectiveFeather: CGFloat
        var lastSweepState: Int = -1
        var phase: GlyphWavePhase = .idle

        init(
            timingWord: LyricWord,
            baseCenter: CGPoint,
            glyphCenterX: CGFloat,
            maskWidth: CGFloat,
            maskHeight: CGFloat,
            effectiveFeather: CGFloat
        ) {
            self.timingWord = timingWord
            self.baseCenter = baseCenter
            self.glyphCenterX = glyphCenterX
            self.maskWidth = maskWidth
            self.maskHeight = maskHeight
            self.effectiveFeather = effectiveFeather
        }
    }

    private final class WordWaveSlot {
        let group: LyricWordGroup
        let wordGlowLayer = CALayer()
        let wordWidth: CGFloat
        let wordHeight: CGFloat
        var glyphs: [GlyphSlot] = []
        var glowPhase: WordGlowPhase = .off

        init(group: LyricWordGroup, wordWidth: CGFloat, wordHeight: CGFloat) {
            self.group = group
            self.wordWidth = wordWidth
            self.wordHeight = wordHeight
        }
    }

    private struct LayoutKey: Equatable {
        let lineID: Int
        let words: [LyricWord]
        let maxWidth: CGFloat
        let fontSize: CGFloat
        let fontWeight: NSFont.Weight
        let alignment: HorizontalAlignment
        let featherWidth: CGFloat
        let allowLiftAndEmphasis: Bool
        let backingScale: CGFloat
    }

    private weak var model: NowPlayingModel?
    private var slots: [WordSlot] = []
    private var waveSlots: [WordWaveSlot] = []
    private var currentKey: LayoutKey?
    private var currentLayout: AppleLyricsLineLayout = .empty

    var waveSlotCount: Int { waveSlots.count }
    var waveGlyphCounts: [Int] { waveSlots.map(\.glyphs.count) }

    private var unsungOpacity: Double = LyricsAnimationMetrics.activeUnsungOpacity
    private var inactiveOpacity: Double = LyricsAnimationMetrics.inactiveOpacity
    private var allowLiftAndEmphasis = true
    private var isActive = false
    private var isPlaying = false
    private var reduceMotion = false

    private var displayLink: CADisplayLink?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.actions = disabledLayerActions
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.actions = disabledLayerActions
    }

    deinit {
        stopDisplayLink()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: currentKey?.maxWidth ?? NSView.noIntrinsicMetric, height: currentLayout.totalHeight)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else {
            syncDisplayLink()
            updateVisuals(atMediaTime: CACurrentMediaTime(), animated: false)
        }
    }

    override func layout() {
        super.layout()
        updateVisuals(atMediaTime: CACurrentMediaTime(), animated: false)
    }

    func configure(
        model: NowPlayingModel,
        lineID: Int,
        words: [LyricWord],
        maxWidth: CGFloat,
        fontSize: CGFloat,
        fontWeight: NSFont.Weight,
        alignment: HorizontalAlignment,
        unsungOpacity: Double,
        inactiveOpacity: Double,
        featherWidth: CGFloat,
        allowLiftAndEmphasis: Bool,
        isActive: Bool,
        isPlaying: Bool,
        reduceMotion: Bool
    ) {
        self.model = model
        self.unsungOpacity = unsungOpacity
        self.inactiveOpacity = inactiveOpacity
        self.allowLiftAndEmphasis = allowLiftAndEmphasis
        let activeChanged = self.isActive != isActive
        self.isActive = isActive
        self.isPlaying = isPlaying
        self.reduceMotion = reduceMotion

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let key = LayoutKey(
            lineID: lineID,
            words: words,
            maxWidth: maxWidth,
            fontSize: fontSize,
            fontWeight: fontWeight,
            alignment: alignment,
            featherWidth: featherWidth,
            allowLiftAndEmphasis: allowLiftAndEmphasis,
            backingScale: scale
        )
        if key != currentKey {
            currentKey = key
            rebuildSlots(for: key)
            invalidateIntrinsicContentSize()
            updateVisuals(atMediaTime: CACurrentMediaTime(), animated: false)
        } else {
            updateVisuals(atMediaTime: CACurrentMediaTime(), animated: activeChanged && window != nil)
        }
        syncDisplayLink()
    }

    private func rebuildSlots(for key: LayoutKey) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        for slot in slots {
            slot.liftContainer.removeFromSuperlayer()
        }
        slots.removeAll(keepingCapacity: true)
        for wave in waveSlots {
            wave.wordGlowLayer.removeFromSuperlayer()
        }
        waveSlots.removeAll(keepingCapacity: true)

        guard let root = layer else { return }
        let font = NSFont.systemFont(ofSize: key.fontSize, weight: key.fontWeight)
        let layout = AppleLyricsLineLayout.compute(
            words: key.words,
            maxWidth: key.maxWidth,
            font: font,
            alignment: key.alignment
        )
        currentLayout = layout

        var placementByIndex: [Int: AppleLyricsWordPlacement] = [:]
        placementByIndex.reserveCapacity(layout.placements.count)
        for p in layout.placements {
            placementByIndex[p.wordIndex] = p
        }

        let padX: CGFloat = 2
        let padY: CGFloat = 3
        let whiteColor = NSColor.white

        // Group syllables into Apple Music `LyricsX` words (`0x1001c3094..0x1001c4360` [V]):
        // emphasis-eligible words use per-grapheme `WordWaveSlot` (`GlyphLayer` wave);
        // normal words keep the lightweight `WordSlot` fast path.
        let groups = LyricWordGroup.group(key.words)
        for group in groups {
            let groupPlacements = (0..<group.syllables.count).compactMap { offset in
                placementByIndex[group.startIndex + offset]
            }
            guard groupPlacements.count == group.syllables.count, let firstP = groupPlacements.first, let lastP = groupPlacements.last else {
                continue
            }
            let sameRow = groupPlacements.allSatisfy { $0.rowIndex == firstP.rowIndex }
            let trimmedGroupText = group.text.trimmingCharacters(in: .whitespaces)

            if key.allowLiftAndEmphasis && group.isEmphasisEligible && sameRow && !trimmedGroupText.isEmpty {
                if let wave = buildWaveSlot(
                    group: group,
                    firstPlacement: firstP,
                    lastPlacement: lastP,
                    font: font,
                    key: key,
                    padX: padX,
                    padY: padY,
                    color: whiteColor
                ) {
                    root.addSublayer(wave.wordGlowLayer)
                    waveSlots.append(wave)
                    continue
                }
            }

            // Standard fast-path WordSlot for non-emphasized syllables.
            for placement in groupPlacements {
                let word = key.words[placement.wordIndex]
                let isLast = placement.wordIndex == key.words.count - 1
                let hasNextSyllable = !word.trailingSpace && !isLast
                let effFeather = LyricsAnimationMetrics.syllableFeatherWidth(
                    baseFeather: key.featherWidth,
                    wordText: word.text,
                    isLast: isLast,
                    hasNextSyllable: hasNextSyllable
                )
                let raster = rasterizeLyricText(
                    word.text,
                    font: font,
                    color: whiteColor,
                    width: placement.rect.width,
                    height: placement.rect.height,
                    scale: key.backingScale,
                    padX: padX,
                    padY: padY
                )
                let layerSize = raster?.size ?? CGSize(width: placement.rect.width + 2 * padX, height: placement.rect.height + 2 * padY)
                let containerFrame = CGRect(
                    x: placement.rect.minX - padX,
                    y: placement.rect.minY - padY,
                    width: layerSize.width,
                    height: layerSize.height
                )

                let slot = WordSlot(word: word, maskWidth: layerSize.width, maskHeight: layerSize.height, effectiveFeather: effFeather)

                slot.liftContainer.frame = containerFrame
                slot.liftContainer.masksToBounds = false
                slot.liftContainer.actions = disabledLayerActions

                slot.emphasisContainer.frame = CGRect(origin: .zero, size: layerSize)
                slot.emphasisContainer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                slot.emphasisContainer.position = CGPoint(x: layerSize.width / 2, y: layerSize.height / 2)
                slot.emphasisContainer.masksToBounds = false
                slot.emphasisContainer.shadowColor = NSColor.white.cgColor
                slot.emphasisContainer.shadowOffset = .zero
                slot.emphasisContainer.shadowRadius = LyricsAnimationMetrics.emphasisGlowRadius
                slot.emphasisContainer.shadowOpacity = 0
                slot.emphasisContainer.actions = disabledLayerActions

                slot.unsungLayer.frame = CGRect(origin: .zero, size: layerSize)
                slot.unsungLayer.contents = raster?.image
                slot.unsungLayer.contentsScale = key.backingScale
                slot.unsungLayer.opacity = Float(unsungOpacity)
                slot.unsungLayer.actions = disabledLayerActions

                slot.sungLayer.frame = CGRect(origin: .zero, size: layerSize)
                slot.sungLayer.contents = raster?.image
                slot.sungLayer.contentsScale = key.backingScale
                slot.sungLayer.opacity = 1.0
                slot.sungLayer.actions = disabledLayerActions

                slot.sweepMask.frame = CGRect(origin: .zero, size: layerSize)
                slot.sweepMask.setSweep(progress: 0, width: layerSize.width, feather: effFeather, height: layerSize.height)
                slot.sungLayer.mask = slot.sweepMask

                slot.emphasisContainer.addSublayer(slot.unsungLayer)
                slot.emphasisContainer.addSublayer(slot.sungLayer)
                slot.liftContainer.addSublayer(slot.emphasisContainer)
                root.addSublayer(slot.liftContainer)
                slots.append(slot)
            }
        }
    }

    /// Builds an Apple Music `WordLayer` + per-grapheme `GlyphLayer` tree using CoreText `CTLineGetOffsetForStringIndex`
    /// on the grouped word text so kerning is preserved with 0 pt jump when the wave activates.
    private func buildWaveSlot(
        group: LyricWordGroup,
        firstPlacement: AppleLyricsWordPlacement,
        lastPlacement: AppleLyricsWordPlacement,
        font: NSFont,
        key: LayoutKey,
        padX: CGFloat,
        padY: CGFloat,
        color: NSColor
    ) -> WordWaveSlot? {
        let fullText = group.text
        guard !fullText.isEmpty else { return nil }

        let attr = NSAttributedString(string: fullText, attributes: [.font: font])
        let ctLine = CTLineCreateWithAttributedString(attr)
        let ctWordW = max(CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil)), 1)
        let wordH = firstPlacement.rect.height
        let sumW = max(lastPlacement.rect.maxX - firstPlacement.rect.minX, ctWordW)
        let wordW = ctWordW
        // Keep the grouped word centered within its layout slot when kerning differs by sub-point fractions.
        let originX = firstPlacement.rect.minX + (sumW - wordW) * 0.5
        let originY = firstPlacement.rect.minY

        struct SyllableSpan {
            let word: LyricWord
            let utf16Start: Int
            let utf16End: Int
            let minX: CGFloat
            let maxX: CGFloat
        }
        var sylSpans: [SyllableSpan] = []
        sylSpans.reserveCapacity(group.syllables.count)
        var uCursor = 0
        for syl in group.syllables {
            let len = syl.text.utf16.count
            let uEnd = uCursor + len
            let sx0 = CGFloat(CTLineGetOffsetForStringIndex(ctLine, uCursor, nil))
            let sx1 = CGFloat(CTLineGetOffsetForStringIndex(ctLine, uEnd, nil))
            sylSpans.append(SyllableSpan(
                word: syl,
                utf16Start: uCursor,
                utf16End: uEnd,
                minX: min(sx0, sx1),
                maxX: max(sx0, sx1)
            ))
            uCursor = uEnd
        }

        let wave = WordWaveSlot(group: group, wordWidth: wordW, wordHeight: wordH)
        wave.wordGlowLayer.frame = CGRect(x: originX, y: originY, width: wordW, height: wordH)
        wave.wordGlowLayer.masksToBounds = false
        wave.wordGlowLayer.shadowColor = NSColor.white.cgColor
        wave.wordGlowLayer.shadowOffset = .zero
        wave.wordGlowLayer.shadowRadius = LyricsAnimationMetrics.emphasisGlowRadius
        wave.wordGlowLayer.shadowOpacity = 0
        wave.wordGlowLayer.actions = disabledLayerActions

        let isLastWordInLine = (group.startIndex + group.syllables.count) == key.words.count
        var idx = fullText.startIndex
        while idx < fullText.endIndex {
            let nextIdx = fullText.index(after: idx)
            let glyphStr = String(fullText[idx..<nextIdx])
            let u0 = idx.utf16Offset(in: fullText)
            let u1 = nextIdx.utf16Offset(in: fullText)
            let x0 = CGFloat(CTLineGetOffsetForStringIndex(ctLine, u0, nil))
            let x1 = CGFloat(CTLineGetOffsetForStringIndex(ctLine, u1, nil))
            let glyphMinX = min(x0, x1)
            let glyphMaxX = max(x0, x1)
            let glyphW = max(glyphMaxX - glyphMinX, 1)

            // Apportion the owning syllable's timing proportionally across its graphemes.
            let owner = sylSpans.first(where: { u0 >= $0.utf16Start && u0 < $0.utf16End }) ?? sylSpans.last!
            let sylDur = max(owner.word.end - owner.word.start, 0.001)
            let sylSpanW = owner.maxX - owner.minX
            let frac0: Double
            let frac1: Double
            if sylSpanW > 0.1 {
                frac0 = min(max(Double((glyphMinX - owner.minX) / sylSpanW), 0), 1)
                frac1 = min(max(Double((glyphMaxX - owner.minX) / sylSpanW), frac0), 1)
            } else {
                let sylLen = max(owner.utf16End - owner.utf16Start, 1)
                frac0 = min(max(Double(u0 - owner.utf16Start) / Double(sylLen), 0), 1)
                frac1 = min(max(Double(u1 - owner.utf16Start) / Double(sylLen), frac0), 1)
            }
            let gStart = owner.word.start + frac0 * sylDur
            let gEnd = max(gStart + 0.001, owner.word.start + frac1 * sylDur)
            let timingWord = LyricWord(text: glyphStr, start: gStart, end: gEnd, trailingSpace: false)

            let effFeather = LyricsAnimationMetrics.syllableFeatherWidth(
                baseFeather: key.featherWidth,
                wordText: glyphStr,
                isLast: isLastWordInLine && nextIdx == fullText.endIndex,
                hasNextSyllable: nextIdx != fullText.endIndex
            )
            let raster = rasterizeLyricText(
                glyphStr,
                font: font,
                color: color,
                width: glyphW,
                height: wordH,
                scale: key.backingScale,
                padX: padX,
                padY: padY
            )
            let layerSize = raster?.size ?? CGSize(width: glyphW + 2 * padX, height: wordH + 2 * padY)
            let baseCenter = CGPoint(
                x: glyphMinX - padX + layerSize.width / 2,
                y: -padY + layerSize.height / 2
            )
            let glyphCenterX = (glyphMinX + glyphMaxX) * 0.5

            let gSlot = GlyphSlot(
                timingWord: timingWord,
                baseCenter: baseCenter,
                glyphCenterX: glyphCenterX,
                maskWidth: layerSize.width,
                maskHeight: layerSize.height,
                effectiveFeather: effFeather
            )

            gSlot.glyphLayer.bounds = CGRect(origin: .zero, size: layerSize)
            gSlot.glyphLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            gSlot.glyphLayer.position = baseCenter
            gSlot.glyphLayer.masksToBounds = false
            gSlot.glyphLayer.actions = disabledLayerActions

            gSlot.unsungLayer.frame = CGRect(origin: .zero, size: layerSize)
            gSlot.unsungLayer.contents = raster?.image
            gSlot.unsungLayer.contentsScale = key.backingScale
            gSlot.unsungLayer.opacity = Float(unsungOpacity)
            gSlot.unsungLayer.actions = disabledLayerActions

            gSlot.sungLayer.frame = CGRect(origin: .zero, size: layerSize)
            gSlot.sungLayer.contents = raster?.image
            gSlot.sungLayer.contentsScale = key.backingScale
            gSlot.sungLayer.opacity = 1.0
            gSlot.sungLayer.actions = disabledLayerActions

            gSlot.sweepMask.frame = CGRect(origin: .zero, size: layerSize)
            gSlot.sweepMask.setSweep(progress: 0, width: layerSize.width, feather: effFeather, height: layerSize.height)
            gSlot.sungLayer.mask = gSlot.sweepMask

            gSlot.glyphLayer.addSublayer(gSlot.unsungLayer)
            gSlot.glyphLayer.addSublayer(gSlot.sungLayer)
            wave.wordGlowLayer.addSublayer(gSlot.glyphLayer)
            wave.glyphs.append(gSlot)

            idx = nextIdx
        }

        return wave.glyphs.isEmpty ? nil : wave
    }

    private func syncDisplayLink() {
        let needsRunning = window != nil && isActive && isPlaying && (!slots.isEmpty || !waveSlots.isEmpty)
        if needsRunning {
            if displayLink == nil {
                let proxy = LyricsDisplayLinkProxy(owner: self) { view in
                    view.updateVisuals(atMediaTime: CACurrentMediaTime(), animated: true)
                }
                let link = self.displayLink(target: proxy, selector: #selector(LyricsDisplayLinkProxy.tick(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
            displayLink?.isPaused = false
        } else {
            displayLink?.isPaused = true
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func updateVisuals(atMediaTime mediaTime: Double, animated: Bool) {
        guard !slots.isEmpty || !waveSlots.isEmpty else { return }
        let elapsed = model?.smoothedElapsed(atMediaTime: mediaTime) ?? 0
        // Apple Music `TextLayer.sub_10016e348` [V]: passes `t = elapsed + animationHeadstart (0.1 s)` to sweep, lift, emphasis.
        let t = elapsed + LyricsEngine.defaultHeadstart
        let useMotion = animated && !reduceMotion

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if !isActive {
            for slot in slots {
                slot.unsungLayer.opacity = Float(inactiveOpacity)
                slot.sungLayer.opacity = 0
                slot.lastSweepState = -1

                // Verified Apple Music `TextLayer.isSelected = false` (0x10016df54..0x10016e250):
                // syllables stay lifted while line is active and settle back with CASpringAnimation(1, 14, 7) on deselect.
                if slot.isLifted {
                    slot.isLifted = false
                    animateLift(slot.liftContainer, to: 0, animated: useMotion)
                }
                if slot.emphasisState != .idle {
                    slot.emphasisState = .idle
                    animateScale(slot.emphasisContainer, to: 1.0, spec: LyricsAnimationMetrics.emphasisDownSpring, animated: useMotion)
                    animateGlow(slot.emphasisContainer, to: 0, spec: LyricsAnimationMetrics.syllableLiftSpring, animated: useMotion)
                }
            }
            // Verified Apple Music `WordLayer` deselect reset (`0x10018b3fc..0x10018b840` [V]):
            // remove active wave animations and settle glow + every glyph scale/position back to resting with emphasisDownSpring (1.0, 1.5).
            for wave in waveSlots {
                if wave.glowPhase != .off {
                    wave.glowPhase = .off
                    animateGlow(wave.wordGlowLayer, to: 0, spec: LyricsAnimationMetrics.emphasisDownSpring, animated: useMotion)
                }
                for g in wave.glyphs {
                    g.unsungLayer.opacity = Float(inactiveOpacity)
                    g.sungLayer.opacity = 0
                    g.lastSweepState = -1
                    if g.phase != .idle {
                        g.phase = .idle
                        animateScale(g.glyphLayer, to: 1.0, spec: LyricsAnimationMetrics.emphasisDownSpring, animated: useMotion)
                        animatePosition(g.glyphLayer, to: g.baseCenter, spec: LyricsAnimationMetrics.emphasisDownSpring, animated: useMotion)
                    }
                }
            }
            return
        }

        let liftTarget = -LyricsAnimationMetrics.syllableLift
        let scale = currentKey?.backingScale ?? 2.0

        for slot in slots {
            slot.unsungLayer.opacity = Float(unsungOpacity)
            slot.sungLayer.opacity = 1.0

            let progress = LyricsEngine.wordProgress(slot.word, at: t)
            if progress <= 0 {
                if slot.lastSweepState != 0 {
                    slot.sweepMask.setSweep(progress: 0, width: slot.maskWidth, feather: slot.effectiveFeather, height: slot.maskHeight)
                    slot.lastSweepState = 0
                }
            } else if progress >= 1 {
                if slot.lastSweepState != 2 {
                    slot.sweepMask.setSweep(progress: 1, width: slot.maskWidth, feather: slot.effectiveFeather, height: slot.maskHeight)
                    slot.lastSweepState = 2
                }
            } else {
                slot.sweepMask.setSweep(progress: progress, width: slot.maskWidth, feather: slot.effectiveFeather, height: slot.maskHeight)
                slot.lastSweepState = 1
            }

            // Syllable vertical lift (stays lifted until line deselect or backward scrub).
            if allowLiftAndEmphasis {
                if t >= slot.word.start {
                    if !slot.isLifted {
                        slot.isLifted = true
                        animateLift(slot.liftContainer, to: reduceMotion ? 0 : liftTarget, animated: useMotion)
                    }
                } else if slot.isLifted {
                    slot.isLifted = false
                    animateLift(slot.liftContainer, to: 0, animated: useMotion)
                }

                // Fallback emphasis for any single slot if not routed to WordWaveSlot.
                if slot.word.isEmphasisEligible {
                    let dur = max(slot.word.end - slot.word.start, 0.01)
                    let factor = slot.word.emphasisFactor
                    if t >= slot.word.start && t < slot.word.end {
                        if slot.emphasisState != .up {
                            slot.emphasisState = .up
                            let targetScale = reduceMotion ? 1.0 : (1.0 + factor * (LyricsAnimationMetrics.emphasisMaxScale - 1.0))
                            let targetGlow = Float(LyricsAnimationMetrics.emphasisGlowMaxOpacity * factor)
                            let upSpec = LyricsAnimationMetrics.emphasisUpSpring(duration: dur)
                            slot.emphasisContainer.shouldRasterize = true
                            slot.emphasisContainer.rasterizationScale = scale
                            animateScale(slot.emphasisContainer, to: targetScale, spec: upSpec, animated: useMotion)
                            animateGlow(slot.emphasisContainer, to: targetGlow, spec: upSpec, animated: useMotion)
                        }
                    } else if t >= slot.word.end {
                        if slot.emphasisState == .up {
                            slot.emphasisState = .settled
                            animateScale(slot.emphasisContainer, to: 1.0, spec: LyricsAnimationMetrics.emphasisDownSpring, animated: useMotion)
                            animateGlow(slot.emphasisContainer, to: 0, spec: LyricsAnimationMetrics.syllableLiftSpring, animated: useMotion)
                        }
                    } else if slot.emphasisState != .idle {
                        slot.emphasisState = .idle
                        animateScale(slot.emphasisContainer, to: 1.0, spec: LyricsAnimationMetrics.emphasisDownSpring, animated: useMotion)
                        animateGlow(slot.emphasisContainer, to: 0, spec: LyricsAnimationMetrics.emphasisDownSpring, animated: useMotion)
                    }
                }
            }
        }

        // Verified Apple Music `WordLayer` + `GlyphLayer` held-word wave (`0x10018bb2c..0x10018e618` [V]).
        let liftMag: CGFloat = reduceMotion ? 0 : LyricsAnimationMetrics.syllableLift
        for wave in waveSlots {
            let group = wave.group
            let dur = max(group.duration, 0.01)
            let factor = group.emphasisFactor
            let targetScale = reduceMotion ? 1.0 : (1.0 + factor * (LyricsAnimationMetrics.emphasisMaxScale - 1.0))
            let upSpec = LyricsAnimationMetrics.emphasisUpSpring(duration: dur)
            let downSpec = LyricsAnimationMetrics.emphasisDownSpring
            let n = wave.glyphs.count

            // 1. Update per-glyph feathered sweep masks.
            for g in wave.glyphs {
                g.unsungLayer.opacity = Float(unsungOpacity)
                g.sungLayer.opacity = 1.0

                let progress = LyricsEngine.wordProgress(g.timingWord, at: t)
                if progress <= 0 {
                    if g.lastSweepState != 0 {
                        g.sweepMask.setSweep(progress: 0, width: g.maskWidth, feather: g.effectiveFeather, height: g.maskHeight)
                        g.lastSweepState = 0
                    }
                } else if progress >= 1 {
                    if g.lastSweepState != 2 {
                        g.sweepMask.setSweep(progress: 1, width: g.maskWidth, feather: g.effectiveFeather, height: g.maskHeight)
                        g.lastSweepState = 2
                    }
                } else {
                    g.sweepMask.setSweep(progress: progress, width: g.maskWidth, feather: g.effectiveFeather, height: g.maskHeight)
                    g.lastSweepState = 1
                }
            }

            // 2. Backward scrub before group start (`0x10018d400`): settle glow & glyphs back to idle resting.
            if t < group.start {
                if wave.glowPhase != .off {
                    wave.glowPhase = .off
                    animateGlow(wave.wordGlowLayer, to: 0, spec: downSpec, animated: useMotion)
                }
                for g in wave.glyphs where g.phase != .idle {
                    g.phase = .idle
                    animateScale(g.glyphLayer, to: 1.0, spec: downSpec, animated: useMotion)
                    animatePosition(g.glyphLayer, to: g.baseCenter, spec: downSpec, animated: useMotion)
                }
                continue
            }

            // 3. Word-level white bloom glow: ON at group.start (upSpec, delay 0), OFF at group.end (CASpring 1, 14, 7).
            if t < group.end {
                if wave.glowPhase != .on {
                    wave.glowPhase = .on
                    let targetGlow = Float(LyricsAnimationMetrics.emphasisGlowMaxOpacity * factor)
                    animateGlow(wave.wordGlowLayer, to: targetGlow, spec: upSpec, animated: useMotion)
                }
            } else if wave.glowPhase == .on {
                wave.glowPhase = .settledOff
                animateGlow(wave.wordGlowLayer, to: 0, spec: LyricsAnimationMetrics.syllableLiftSpring, animated: useMotion)
            }

            // 4. Staggered per-glyph wave: Phase 1 scale-up + spread + upward pop, Phase 2 settle-to-lifted (-lift).
            for (i, g) in wave.glyphs.enumerated() {
                let upTime = group.start + LyricsAnimationMetrics.glyphScaleUpDelay(index: i, duration: dur, glyphCount: n)
                let settleTime = group.start + LyricsAnimationMetrics.glyphSettleDelay(index: i, duration: dur, glyphCount: n)

                if t >= settleTime {
                    if g.phase != .settledLifted {
                        g.phase = .settledLifted
                        let liftedPos = CGPoint(x: g.baseCenter.x, y: g.baseCenter.y - liftMag)
                        animateScale(g.glyphLayer, to: 1.0, spec: upSpec, animated: useMotion)
                        animatePosition(g.glyphLayer, to: liftedPos, spec: upSpec, animated: useMotion)
                    }
                } else if t >= upTime {
                    if g.phase != .scaledUp {
                        g.phase = .scaledUp
                        let delta = reduceMotion ? .zero : LyricsAnimationMetrics.glyphEmphasisOriginOffset(
                            glyphX: g.glyphCenterX,
                            glyphY: 0,
                            wordW: wave.wordWidth,
                            wordH: wave.wordHeight,
                            scale: CGFloat(targetScale),
                            lift: liftMag
                        )
                        let peakPos = CGPoint(x: g.baseCenter.x + delta.x, y: g.baseCenter.y + delta.y)
                        animateScale(g.glyphLayer, to: targetScale, spec: upSpec, animated: useMotion)
                        animatePosition(g.glyphLayer, to: peakPos, spec: upSpec, animated: useMotion)
                    }
                } else if g.phase != .idle {
                    g.phase = .idle
                    animateScale(g.glyphLayer, to: 1.0, spec: downSpec, animated: useMotion)
                    animatePosition(g.glyphLayer, to: g.baseCenter, spec: downSpec, animated: useMotion)
                }
            }
        }
    }

    private func animateLift(_ layer: CALayer, to y: CGFloat, animated: Bool) {
        let fromY = (layer.presentation()?.value(forKeyPath: "transform.translation.y") as? NSNumber)?.doubleValue
            ?? (layer.value(forKeyPath: "transform.translation.y") as? NSNumber)?.doubleValue ?? 0
        layer.setValue(Double(y), forKeyPath: "transform.translation.y")
        layer.removeAnimation(forKey: "syllableLift")
        guard animated else { return }
        let anim = LyricsAnimationMetrics.syllableLiftSpring.caSpring(keyPath: "transform.translation.y")
        anim.fromValue = fromY
        anim.toValue = Double(y)
        layer.add(anim, forKey: "syllableLift")
    }

    private func animateScale(_ layer: CALayer, to s: Double, spec: LyricsAnimationMetrics.SpringSpec, animated: Bool) {
        let fromS = (layer.presentation()?.value(forKeyPath: "transform.scale") as? NSNumber)?.doubleValue
            ?? (layer.value(forKeyPath: "transform.scale") as? NSNumber)?.doubleValue ?? 1.0
        layer.setValue(s, forKeyPath: "transform.scale")
        layer.removeAnimation(forKey: "emphasisScale")
        guard animated else { return }
        let anim = spec.caSpring(keyPath: "transform.scale")
        anim.fromValue = fromS
        anim.toValue = s
        layer.add(anim, forKey: "emphasisScale")
    }

    private func animatePosition(_ layer: CALayer, to pos: CGPoint, spec: LyricsAnimationMetrics.SpringSpec, animated: Bool) {
        let fromPos = layer.presentation()?.position ?? layer.position
        layer.position = pos
        layer.removeAnimation(forKey: "emphasisPos")
        guard animated else { return }
        let anim = spec.caSpring(keyPath: "position")
        anim.fromValue = NSValue(point: fromPos)
        anim.toValue = NSValue(point: pos)
        layer.add(anim, forKey: "emphasisPos")
    }

    private func animateGlow(_ layer: CALayer, to opacity: Float, spec: LyricsAnimationMetrics.SpringSpec, animated: Bool) {
        let fromOp = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        layer.shadowOpacity = opacity
        layer.removeAnimation(forKey: "emphasisGlow")
        guard animated else { return }
        let anim = spec.caSpring(keyPath: "shadowOpacity")
        anim.fromValue = fromOp
        anim.toValue = opacity
        layer.add(anim, forKey: "emphasisGlow")
    }
}

private struct AppleLyricsWordLineRepresentable: NSViewRepresentable {
    let model: NowPlayingModel
    let lineID: Int
    let words: [LyricWord]
    let maxWidth: CGFloat
    let fontSize: CGFloat
    let fontWeight: NSFont.Weight
    let alignment: HorizontalAlignment
    let unsungOpacity: Double
    let inactiveOpacity: Double
    let featherWidth: CGFloat
    let allowLiftAndEmphasis: Bool
    let isActive: Bool
    let isPlaying: Bool
    let reduceMotion: Bool

    func makeNSView(context: Context) -> AppleLyricsLineView {
        let view = AppleLyricsLineView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: AppleLyricsLineView, context: Context) {
        nsView.configure(
            model: model,
            lineID: lineID,
            words: words,
            maxWidth: maxWidth,
            fontSize: fontSize,
            fontWeight: fontWeight,
            alignment: alignment,
            unsungOpacity: unsungOpacity,
            inactiveOpacity: inactiveOpacity,
            featherWidth: featherWidth,
            allowLiftAndEmphasis: allowLiftAndEmphasis,
            isActive: isActive,
            isPlaying: isPlaying,
            reduceMotion: reduceMotion
        )
    }
}

// MARK: - CoreAnimation Compact Live Lyric View (Single 60-120 Hz CADisplayLink + Leading-Edge Fix)

final class AppleCompactLyricView: NSView {
    private struct WordSpan {
        let word: LyricWord
        let minX: CGFloat
        let maxX: CGFloat
    }

    private struct RenderKey: Equatable {
        let lineID: Int
        let text: String
        let words: [LyricWord]
        let isWordSynced: Bool
        let viewportWidth: CGFloat
        let viewportHeight: CGFloat
        let backingScale: CGFloat
    }

    private weak var model: NowPlayingModel?
    private var currentKey: RenderKey?
    private var isPlaying = false
    private var reduceMotion = false

    private let trackLayer = CALayer()
    private let edgeMaskLayer = CAGradientLayer()

    // Copy 1 (and Copy 2 when overflowing for seamless Apple marquee loop).
    private var unsungCopies: [CALayer] = []
    private var sungCopies: [CALayer] = []
    private var sweepMasks: [LineProgressGradientLayer] = []
    private var wordSpans: [WordSpan] = []
    private var wordGroups: [LyricWordGroup] = []
    private var activeCompactGlowStart: Double?

    private var contentWidth: CGFloat = 0
    private var textLayerHeight: CGFloat = 0
    private var lineAppearedAtMediaTime: Double = 0
    private var lastLeadingFeather: CGFloat = -1
    private var lastTrailingFeather: CGFloat = -1
    private var displayLink: CADisplayLink?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        stopDisplayLink()
    }

    private func setup() {
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.actions = disabledLayerActions

        trackLayer.masksToBounds = false
        trackLayer.actions = disabledLayerActions
        layer?.addSublayer(trackLayer)

        edgeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        edgeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
        edgeMaskLayer.colors = [
            CGColor(gray: 1, alpha: 0),
            CGColor(gray: 1, alpha: 1),
            CGColor(gray: 1, alpha: 1),
            CGColor(gray: 1, alpha: 0),
        ]
        edgeMaskLayer.actions = disabledLayerActions
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else {
            syncDisplayLink()
            updateVisuals(atMediaTime: CACurrentMediaTime())
        }
    }

    override func layout() {
        super.layout()
        updateVisuals(atMediaTime: CACurrentMediaTime())
    }

    func configure(
        model: NowPlayingModel,
        line: LyricLine,
        isWordSynced: Bool,
        viewportWidth: CGFloat,
        viewportHeight: CGFloat,
        isPlaying: Bool,
        reduceMotion: Bool
    ) {
        self.model = model
        self.isPlaying = isPlaying
        self.reduceMotion = reduceMotion

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let key = RenderKey(
            lineID: line.id,
            text: line.text,
            words: isWordSynced ? line.words : [],
            isWordSynced: isWordSynced && !line.words.isEmpty,
            viewportWidth: viewportWidth,
            viewportHeight: viewportHeight,
            backingScale: scale
        )
        if key != currentKey {
            let lineChanged = currentKey?.lineID != key.lineID || currentKey?.text != key.text
            currentKey = key
            if lineChanged {
                lineAppearedAtMediaTime = CACurrentMediaTime()
            }
            rebuildLayers(for: key)
        }
        updateVisuals(atMediaTime: CACurrentMediaTime())
        syncDisplayLink()
    }

    private func rebuildLayers(for key: RenderKey) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        for l in unsungCopies { l.removeFromSuperlayer() }
        for l in sungCopies { l.removeFromSuperlayer() }
        unsungCopies.removeAll()
        sungCopies.removeAll()
        sweepMasks.removeAll()
        wordSpans.removeAll()
        wordGroups = key.isWordSynced ? LyricWordGroup.group(key.words) : []
        activeCompactGlowStart = nil
        lastLeadingFeather = -1
        lastTrailingFeather = -1

        let font = NSFont.systemFont(ofSize: LyricsCompactMetrics.fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let rowHeight = ceil(font.ascender - font.descender + font.leading)
        let spaceW = AppleLyricsLineLayout.measureTextWidth(" ", attributes: attrs)
        let padX: CGFloat = 1
        let padY: CGFloat = 3

        let displayText: String
        if key.isWordSynced {
            var cursorX: CGFloat = 0
            var joined = ""
            for (idx, word) in key.words.enumerated() {
                let w = AppleLyricsLineLayout.measureTextWidth(word.text, attributes: attrs)
                wordSpans.append(WordSpan(word: word, minX: cursorX + padX, maxX: cursorX + padX + w))
                cursorX += w
                joined += word.text
                if word.trailingSpace && idx < key.words.count - 1 {
                    cursorX += spaceW
                    joined += " "
                }
            }
            contentWidth = ceil(cursorX)
            displayText = joined
        } else {
            contentWidth = ceil(AppleLyricsLineLayout.measureTextWidth(key.text, attributes: attrs))
            displayText = key.text
        }

        let raster = rasterizeLyricText(
            displayText,
            font: font,
            color: .white,
            width: contentWidth,
            height: rowHeight,
            scale: key.backingScale,
            padX: padX,
            padY: padY
        )
        let layerSize = raster?.size ?? CGSize(width: contentWidth + 2 * padX, height: rowHeight + 2 * padY)
        textLayerHeight = layerSize.height

        let overflows = contentWidth > key.viewportWidth + 0.5
        let copyCount = overflows ? 2 : 1
        let stride = contentWidth + NowPlayingMetrics.marqueeSpacing

        for copyIdx in 0..<copyCount {
            let x = CGFloat(copyIdx) * stride - padX
            let frame = CGRect(x: x, y: 0, width: layerSize.width, height: layerSize.height)

            let unsung = CALayer()
            unsung.frame = frame
            unsung.contents = raster?.image
            unsung.contentsScale = key.backingScale
            unsung.opacity = key.isWordSynced ? Float(LyricsAnimationMetrics.activeUnsungOpacity) : 0.95
            unsung.actions = disabledLayerActions
            trackLayer.addSublayer(unsung)
            unsungCopies.append(unsung)

            if key.isWordSynced {
                let sung = CALayer()
                sung.frame = frame
                sung.contents = raster?.image
                sung.contentsScale = key.backingScale
                sung.opacity = 1.0
                sung.shadowColor = NSColor.white.cgColor
                sung.shadowOffset = .zero
                sung.shadowRadius = 3.0
                sung.shadowOpacity = 0
                sung.actions = disabledLayerActions

                let mask = LineProgressGradientLayer()
                mask.frame = CGRect(origin: .zero, size: layerSize)
                sung.mask = mask

                trackLayer.addSublayer(sung)
                sungCopies.append(sung)
                sweepMasks.append(mask)
            }
        }
    }

    private func syncDisplayLink() {
        let overflows = (currentKey.map { contentWidth > $0.viewportWidth + 0.5 } ?? false)
        let needsRunning = window != nil && isPlaying && ((currentKey?.isWordSynced == true) || (overflows && !reduceMotion))
        if needsRunning {
            if displayLink == nil {
                let proxy = LyricsDisplayLinkProxy(owner: self) { view in
                    view.updateVisuals(atMediaTime: CACurrentMediaTime())
                }
                let link = self.displayLink(target: proxy, selector: #selector(LyricsDisplayLinkProxy.tick(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
            displayLink?.isPaused = false
        } else {
            displayLink?.isPaused = true
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func updateVisuals(atMediaTime mediaTime: Double) {
        guard let key = currentKey, let root = layer else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let vw = max(bounds.width, key.viewportWidth)
        let vh = max(bounds.height, key.viewportHeight)
        let yCentered = floor((vh - textLayerHeight) / 2)
        let overflows = contentWidth > vw + 0.5

        let scrollOffset: CGFloat
        if overflows && !reduceMotion {
            let dt = max(mediaTime - lineAppearedAtMediaTime, 0)
            let distance = Double(contentWidth + NowPlayingMetrics.marqueeSpacing)
            let period = NowPlayingMetrics.marqueeCycle(distance: distance)
            scrollOffset = CGFloat(NowPlayingMetrics.marqueeOffset(dt, distance: distance, period: period))
        } else {
            scrollOffset = 0
        }

        let baseX: CGFloat = overflows ? scrollOffset : floor((vw - contentWidth) / 2)
        trackLayer.frame = CGRect(x: baseX, y: yCentered, width: contentWidth, height: textLayerHeight)

        // Leading-edge fade fix (#74): at rest (offset == 0) leading feather is 0 so the first letter is 100% opaque;
        // ramps 0 -> 6 pt smoothly only while scrolling left (offset < 0). Fitting lines have no edge mask at all.
        let feathers = LyricsCompactMetrics.edgeMaskFeathers(
            contentWidth: contentWidth,
            viewportWidth: vw,
            scrollOffset: scrollOffset
        )
        if feathers.leading <= 0 && feathers.trailing <= 0 {
            if root.mask != nil { root.mask = nil }
        } else {
            if root.mask !== edgeMaskLayer { root.mask = edgeMaskLayer }
            edgeMaskLayer.frame = CGRect(x: 0, y: 0, width: vw, height: vh)
            if abs(feathers.leading - lastLeadingFeather) > 0.05 || abs(feathers.trailing - lastTrailingFeather) > 0.05 {
                lastLeadingFeather = feathers.leading
                lastTrailingFeather = feathers.trailing
                let leadLoc = min(0.45, max(0, feathers.leading / max(vw, 1)))
                let trailLoc = max(0.55, min(1, 1 - feathers.trailing / max(vw, 1)))
                let leadAlpha: CGFloat = feathers.leading > 0.05 ? 0 : 1
                let trailAlpha: CGFloat = feathers.trailing > 0.05 ? 0 : 1
                edgeMaskLayer.colors = [
                    CGColor(gray: 1, alpha: leadAlpha),
                    CGColor(gray: 1, alpha: 1),
                    CGColor(gray: 1, alpha: 1),
                    CGColor(gray: 1, alpha: trailAlpha),
                ]
                edgeMaskLayer.locations = [
                    NSNumber(value: 0.0),
                    NSNumber(value: Double(leadLoc)),
                    NSNumber(value: Double(trailLoc)),
                    NSNumber(value: 1.0),
                ]
            }
        }

        // Update 60-120 Hz continuous word sweep across Copy 1 (and Copy 2 if overflowing),
        // plus subtle held-word white bloom glow (no scale change so 34 pt compact pill never clips).
        if key.isWordSynced && !wordSpans.isEmpty {
            let elapsed = model?.smoothedElapsed(atMediaTime: mediaTime) ?? 0
            let t = elapsed + LyricsEngine.defaultHeadstart
            let feather = LyricsCompactMetrics.sweepFeatherWidth
            let totalMaskW = contentWidth + 2
            let sweepX = computeSweepX(at: t, feather: feather, totalWidth: totalMaskW)
            for mask in sweepMasks {
                mask.setSweepX(sweepX, totalWidth: totalMaskW, feather: feather, height: textLayerHeight)
            }

            let held = wordGroups.first { $0.isEmphasisEligible && t >= $0.start && t < $0.end }
            let useMotion = window != nil && !reduceMotion
            if let held {
                if activeCompactGlowStart != held.start {
                    activeCompactGlowStart = held.start
                    let targetGlow = Float(0.32 * held.emphasisFactor)
                    let spec = LyricsAnimationMetrics.emphasisUpSpring(duration: max(held.duration, 0.2))
                    for sung in sungCopies {
                        animateCompactGlow(sung, to: targetGlow, spec: spec, animated: useMotion)
                    }
                }
            } else if activeCompactGlowStart != nil {
                activeCompactGlowStart = nil
                for sung in sungCopies {
                    animateCompactGlow(sung, to: 0, spec: LyricsAnimationMetrics.syllableLiftSpring, animated: useMotion)
                }
            }
        }
    }

    private func animateCompactGlow(_ layer: CALayer, to opacity: Float, spec: LyricsAnimationMetrics.SpringSpec, animated: Bool) {
        let fromOp = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        layer.shadowOpacity = opacity
        layer.removeAnimation(forKey: "compactHeldGlow")
        guard animated else { return }
        let anim = spec.caSpring(keyPath: "shadowOpacity")
        anim.fromValue = fromOp
        anim.toValue = opacity
        layer.add(anim, forKey: "compactHeldGlow")
    }

    private func computeSweepX(at t: Double, feather: CGFloat, totalWidth: CGFloat) -> CGFloat {
        guard let first = wordSpans.first, let last = wordSpans.last else { return 0 }
        if t <= first.word.start { return 0 }
        if t >= last.word.end { return totalWidth + feather }

        for (idx, span) in wordSpans.enumerated() {
            if t < span.word.start {
                return idx > 0 ? wordSpans[idx - 1].maxX + feather * 0.35 : 0
            }
            if t <= span.word.end {
                let p = LyricsEngine.wordProgress(span.word, at: t)
                let startX = span.minX
                let endX = span.maxX + (idx == wordSpans.count - 1 ? feather : feather * 0.35)
                return startX + CGFloat(p) * (endX - startX)
            }
        }
        return totalWidth + feather
    }
}

private struct AppleCompactLyricRepresentable: NSViewRepresentable {
    let model: NowPlayingModel
    let line: LyricLine
    let isWordSynced: Bool
    let viewportWidth: CGFloat
    let viewportHeight: CGFloat
    let isPlaying: Bool
    let reduceMotion: Bool

    func makeNSView(context: Context) -> AppleCompactLyricView {
        let view = AppleCompactLyricView(frame: CGRect(x: 0, y: 0, width: viewportWidth, height: viewportHeight))
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: AppleCompactLyricView, context: Context) {
        nsView.configure(
            model: model,
            line: line,
            isWordSynced: isWordSynced,
            viewportWidth: viewportWidth,
            viewportHeight: viewportHeight,
            isPlaying: isPlaying,
            reduceMotion: reduceMotion
        )
    }
}

// MARK: - Instrumental Interlude 3-Dot Breathing View (Dedicated 60 Hz Only While Active)

struct InstrumentalInterludeView: View {
    let interlude: InstrumentalInterlude
    let time: Double
    let dotSide: CGFloat
    let dotGap: CGFloat
    let reduceMotion: Bool

    var body: some View {
        let state = LyricsAnimationMetrics.interludeFrame(interlude: interlude, at: time)
        let scale: CGFloat = reduceMotion ? 1.0 : state.containerScale
        HStack(spacing: dotGap) {
            ForEach(0..<3, id: \.self) { idx in
                Circle()
                    .fill(Color.white.opacity(state.dotOpacities[idx]))
                    .frame(width: dotSide, height: dotSide)
            }
        }
        .scaleEffect(scale, anchor: .center)
        .opacity(state.containerOpacity)
    }
}

private struct LiveInstrumentalInterludeView: View {
    @ObservedObject var model: NowPlayingModel
    let interlude: InstrumentalInterlude
    let dotSide: CGFloat
    let dotGap: CGFloat
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !model.isPlaying)) { _ in
            InstrumentalInterludeView(
                interlude: interlude,
                time: model.smoothedElapsed(),
                dotSide: dotSide,
                dotGap: dotGap,
                reduceMotion: reduceMotion
            )
        }
    }
}

// MARK: - Expanded Lyrics View (356 x 216, Event-Driven Shell + CoreAnimation Active Lines)

struct NowPlayingLyricsExpanded: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: NowPlayingModel
    @StateObject private var boundaryDriver = LyricsBoundaryDriver()
    typealias M = LyricsExpandedMetrics
    typealias A = LyricsAnimationMetrics

    @State private var titleCycle = 0.0
    @State private var artistCycle = 0.0

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                header
                viewport
            }
            bottomRightCluster
        }
        .frame(width: M.width, height: M.height)
        .background {
            if model.showsLyricsBackdrop {
                LyricsBackdropRepresentable(
                    artwork: model.image,
                    isPlaying: model.isPlaying,
                    sensorHeight: model.lyricsSensorHeight,
                    maskHardwareNotch: model.lyricsBackdropNotchMask,
                    reduceMotion: reduceMotion
                )
                .frame(width: M.width, height: M.height)
                .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { boundaryDriver.reschedule(model: model) }
        .onDisappear { boundaryDriver.cancel() }
        .onChange(of: model.isPlaying) { _, _ in boundaryDriver.reschedule(model: model) }
        .onChange(of: model.info) { _, _ in boundaryDriver.reschedule(model: model) }
        .onChange(of: model.lyricsStatus) { _, _ in boundaryDriver.reschedule(model: model) }
        .onChange(of: model.lyricsTrackRevision) { _, _ in boundaryDriver.reschedule(model: model) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            NowPlayingArtwork(model: model, side: M.artworkSide, radius: M.artworkRadius, placeholderFont: 12)
                .id(model.bundleID).id(model.playerPID)
            VStack(alignment: .leading, spacing: 1) {
                let title = model.info?.title ?? ""
                let artist = model.info?.artist ?? ""
                NowPlayingMarquee(period: max(titleCycle, artistCycle), onCycle: { titleCycle = $0 }) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                }
                .id(title)
                .frame(height: 16, alignment: .leading)
                NowPlayingMarquee(period: max(titleCycle, artistCycle), onCycle: { artistCycle = $0 }) {
                    Text(artist).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
                .id(artist)
                .frame(height: 14, alignment: .leading)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: M.headerButtonSpacing) {
                headerCircleButton(
                    .playPause,
                    symbol: model.isPlaying ? "pause.fill" : "play.fill",
                    fontSize: 13,
                    opticalOffset: CGPoint(x: model.isPlaying ? 0 : 1, y: 0),
                    activeTint: false
                )
                headerCircleButton(
                    .back,
                    symbol: "quote.bubble.fill",
                    fontSize: 13,
                    opticalOffset: CGPoint(x: 0, y: 0.5),
                    activeTint: true
                )
            }
        }
        .padding(.horizontal, M.horizontalPadding)
        .padding(.top, M.topPadding)
        .frame(height: M.topPadding + M.headerHeight, alignment: .top)
    }

    private func headerCircleButton(
        _ kind: LyricsHeaderButton,
        symbol: String,
        fontSize: CGFloat,
        opticalOffset: CGPoint = .zero,
        activeTint: Bool = false
    ) -> some View {
        let pressed = model.lyricsHeaderPressed == kind
        let bgOpacity: Double = activeTint ? (pressed ? 0.34 : 0.24) : (pressed ? 0.26 : 0.16)
        let fgOpacity: Double = activeTint ? 0.95 : 0.92
        return ZStack {
            Circle()
                .fill(Color.white.opacity(bgOpacity))
            Image(systemName: symbol)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(.white.opacity(fgOpacity))
                .offset(x: opticalOffset.x, y: opticalOffset.y)
        }
        .frame(width: M.headerButtonSide, height: M.headerButtonSide)
        .scaleEffect(pressed ? 0.85 : 1.0)
        .animation(
            reduceMotion ? nil : (pressed ? NowPlayingMetrics.pressAnimation : NowPlayingMetrics.releaseAnimation),
            value: pressed
        )
    }

    private var viewport: some View {
        let _ = boundaryDriver.tick
        let now = Date()
        let elapsed = model.smoothedElapsed()
        let isManualScrolling = now < model.lyricsManualScrollUntil
        return viewportContent(elapsed: elapsed, now: now, isManualScrolling: isManualScrolling)
            .frame(width: M.width, height: M.viewportHeight)
            .padding(.top, M.viewportTop - (M.topPadding + M.headerHeight))
            .padding(.bottom, M.viewportBottomInset)
    }

    @ViewBuilder
    private func viewportContent(elapsed: Double, now: Date, isManualScrolling: Bool) -> some View {
        switch model.lyricsStatus {
        case .loading:
            statusPlaceholder(M.localizedLoadingText())
        case .idle, .unavailable:
            statusPlaceholder(M.localizedUnavailableText())
        case .loaded(let doc):
            if doc.lines.isEmpty {
                statusPlaceholder(M.localizedUnavailableText())
            } else if doc.kind == .plain {
                plainLyricsViewport(doc: doc)
            } else {
                syncedLyricsViewport(doc: doc, elapsed: elapsed, now: now, isManualScrolling: isManualScrolling)
            }
        }
    }

    private func statusPlaceholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func plainLyricsViewport(doc: LyricsDocument) -> some View {
        let layout = model.lyricsLayout
        let maxScroll = max(0, layout.totalHeight - M.viewportHeight + 24)
        let clampedOffset = min(max(model.lyricsScrollOffset, -maxScroll), 0)
        return ZStack(alignment: .topLeading) {
            ForEach(visibleEntries(in: layout, contentOffset: clampedOffset), id: \.index) { entry in
                let line = doc.lines[entry.index]
                Text(line.text)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: entry.maxTextWidth, alignment: .leading)
                    .offset(x: M.horizontalPadding, y: entry.top + clampedOffset + 8)
            }
        }
        .frame(width: M.width, height: M.viewportHeight, alignment: .topLeading)
        .clipped()
        .mask(edgeFadeMask(isManualScrolling: true))
    }

    private func syncedLyricsViewport(
        doc: LyricsDocument,
        elapsed: Double,
        now: Date,
        isManualScrolling: Bool
    ) -> some View {
        let layout = model.lyricsLayout
        let activeState = LyricsEngine.activeState(in: doc, at: elapsed)
        let activeIndices = activeState.activeIndices
        let focusIndex = resolveFocusIndex(doc: doc, activeState: activeState, elapsed: elapsed)
        let anchorY = M.viewportHeight * M.activeAnchorFraction
        let showInterlude = activeState.interlude != nil && !isManualScrolling
        let geom = M.syncedInterludeGeometry(entries: layout.entries, focusIndex: focusIndex, hasInterlude: showInterlude)

        let scrollDelta = isManualScrolling ? model.lyricsScrollOffset : 0
        let minOffset = min(anchorY - layout.totalHeight, M.viewportHeight - layout.totalHeight - 16)
        let maxOffset = anchorY
        let rawOffset = geom.autoOffset + scrollDelta
        let contentOffset = isManualScrolling ? min(max(rawOffset, minOffset), maxOffset) : geom.autoOffset
        let pastShift: CGFloat = showInterlude ? geom.pastLineShift : 0

        let availableDuration: Double? = {
            guard let idx = activeState.activeIndex, idx + 1 < doc.lines.count else { return nil }
            return doc.lines[idx + 1].start - doc.lines[idx].start
        }()
        let isTapJump = now < model.lyricsTapJumpUntil
        let scrollSpring: Animation? = {
            if reduceMotion || isManualScrolling { return nil }
            return isTapJump
                ? A.tapToJumpSpring.swiftUIAnimation
                : A.lineChangeSpring(availableDuration: availableDuration).swiftUIAnimation
        }()

        let entries = visibleEntries(in: layout, contentOffset: contentOffset, focusIndex: focusIndex, pastShift: pastShift)
        let reportFrames = computeHitFrames(entries: entries, contentOffset: contentOffset, focusIndex: focusIndex, pastShift: pastShift)

        return ZStack(alignment: .topLeading) {
            ForEach(entries, id: \.index) { entry in
                let idx = entry.index
                let line = doc.lines[idx]
                let isActive = activeIndices.contains(idx)
                let keepWordViewMounted = doc.kind == .word && !line.words.isEmpty && (isActive || abs(idx - focusIndex) <= 1)
                let isPressed = model.lyricsPressedLineIndex == idx
                let blur = A.blurRadius(
                    lineIndex: idx,
                    activeIndices: activeIndices,
                    isScrolling: isManualScrolling,
                    reduceMotion: reduceMotion
                )
                let opacity = A.lineOpacity(
                    lineIndex: idx,
                    activeIndices: activeIndices,
                    isScrolling: isManualScrolling
                )
                let scale: CGFloat = isPressed ? A.touchDownScale : (isActive ? A.activeScale : A.inactiveScale)
                let rank = max(0, min(8, idx - focusIndex + 1))
                let lineAnim: Animation? = scrollSpring.map { spring in
                    isTapJump ? spring : spring.delay(A.cascadeDelay(rank: rank))
                }
                let xOrigin: CGFloat = line.isOppositeAgent
                    ? (M.width - M.horizontalPadding - entry.maxTextWidth)
                    : M.horizontalPadding
                let anchor: UnitPoint = line.isOppositeAgent ? .trailing : .leading
                let lineY = entry.top + contentOffset - (idx < focusIndex ? pastShift : 0)

                lyricLineView(
                    line: line,
                    entry: entry,
                    docKind: doc.kind,
                    isActive: isActive,
                    keepWordViewMounted: keepWordViewMounted,
                    opacity: opacity
                )
                .scaleEffect(scale, anchor: anchor)
                .blur(radius: blur)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: isActive)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isManualScrolling)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isPressed)
                .offset(x: xOrigin, y: lineY)
                .animation(lineAnim, value: focusIndex)
                .animation(isManualScrolling || reduceMotion ? nil : scrollSpring, value: showInterlude)
                .animation(isManualScrolling || reduceMotion ? nil : scrollSpring, value: isManualScrolling)
            }

            if let interlude = activeState.interlude, showInterlude {
                LiveInstrumentalInterludeView(
                    model: model,
                    interlude: interlude,
                    dotSide: M.interludeDotSide,
                    dotGap: M.interludeDotGap,
                    reduceMotion: reduceMotion
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, M.horizontalPadding)
                .offset(y: geom.interludeY)
                .transition(.opacity)
            }
        }
        .frame(width: M.width, height: M.viewportHeight, alignment: .topLeading)
        .clipped()
        .mask(edgeFadeMask(isManualScrolling: isManualScrolling))
        .onChange(of: reportFrames, initial: true) { _, next in model.updateLyricsLineFrames(next) }
        .onChange(of: doc) { _, _ in model.updateLyricsLineFrames(reportFrames) }
        .onChange(of: model.lyricsTrackRevision) { _, _ in model.updateLyricsLineFrames(reportFrames) }
    }

    @ViewBuilder
    private func lyricLineView(
        line: LyricLine,
        entry: LyricsLineLayoutEntry,
        docKind: LyricSyncKind,
        isActive: Bool,
        keepWordViewMounted: Bool,
        opacity: Double
    ) -> some View {
        let hAlign: HorizontalAlignment = line.isOppositeAgent ? .trailing : .leading
        let fAlign: Alignment = line.isOppositeAgent ? .trailing : .leading
        let tAlign: TextAlignment = line.isOppositeAgent ? .trailing : .leading

        VStack(alignment: hAlign, spacing: A.bgVocalTopSpacing) {
            if keepWordViewMounted {
                AppleLyricsWordLineRepresentable(
                    model: model,
                    lineID: line.id,
                    words: line.words,
                    maxWidth: entry.maxTextWidth,
                    fontSize: A.lyricFontSize,
                    fontWeight: .bold,
                    alignment: hAlign,
                    unsungOpacity: A.activeUnsungOpacity,
                    inactiveOpacity: opacity,
                    featherWidth: A.sweepFeatherWidth,
                    allowLiftAndEmphasis: true,
                    isActive: isActive,
                    isPlaying: model.isPlaying,
                    reduceMotion: reduceMotion
                )
                .frame(width: entry.maxTextWidth, height: entry.mainHeight, alignment: fAlign)
            } else {
                Text(line.text)
                    .font(.system(size: A.lyricFontSize, weight: .bold))
                    .foregroundStyle(Color.white.opacity(opacity))
                    .multilineTextAlignment(tAlign)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: entry.maxTextWidth, alignment: fAlign)
            }

            if let bg = line.backgroundText, !bg.isEmpty {
                backgroundVocalView(
                    line: line,
                    text: bg,
                    entry: entry,
                    docKind: docKind,
                    isActive: isActive,
                    keepWordViewMounted: keepWordViewMounted && !line.backgroundWords.isEmpty,
                    hAlign: hAlign,
                    fAlign: fAlign,
                    tAlign: tAlign
                )
            }
        }
    }

    @ViewBuilder
    private func backgroundVocalView(
        line: LyricLine,
        text: String,
        entry: LyricsLineLayoutEntry,
        docKind: LyricSyncKind,
        isActive: Bool,
        keepWordViewMounted: Bool,
        hAlign: HorizontalAlignment,
        fAlign: Alignment,
        tAlign: TextAlignment
    ) -> some View {
        Group {
            if keepWordViewMounted {
                AppleLyricsWordLineRepresentable(
                    model: model,
                    lineID: line.id &+ 1_000_000,
                    words: line.backgroundWords,
                    maxWidth: entry.maxTextWidth,
                    fontSize: A.bgVocalFontSize,
                    fontWeight: .bold,
                    alignment: hAlign,
                    unsungOpacity: 0.45,
                    inactiveOpacity: 0.30,
                    featherWidth: 10,
                    allowLiftAndEmphasis: false,
                    isActive: isActive,
                    isPlaying: model.isPlaying,
                    reduceMotion: reduceMotion
                )
                .frame(width: entry.maxTextWidth, height: max(entry.bgHeight, 14), alignment: fAlign)
                .opacity(0.65)
            } else {
                Text(text)
                    .font(.system(size: A.bgVocalFontSize, weight: .bold))
                    .foregroundStyle(Color.white.opacity(isActive ? 0.65 : 0.30))
                    .multilineTextAlignment(tAlign)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: entry.maxTextWidth, alignment: fAlign)
        .scaleEffect(isActive ? 1.0 : A.bgVocalDeselectedScale, anchor: hAlign == .trailing ? .trailing : .leading)
        .opacity(isActive ? 1.0 : 0.45)
        .animation(
            reduceMotion ? nil : (isActive ? A.bgVocalShowSpring.swiftUIAnimation : A.bgVocalHideSpring.swiftUIAnimation),
            value: isActive
        )
    }

    private func resolveFocusIndex(doc: LyricsDocument, activeState: ActiveLyricState, elapsed: Double) -> Int {
        if let active = activeState.activeIndex { return active }
        if let idx = doc.lines.firstIndex(where: { $0.start >= elapsed }) { return idx }
        return max(0, doc.lines.count - 1)
    }

    private func visibleEntries(
        in layout: LyricsComputedLayout,
        contentOffset: CGFloat,
        focusIndex: Int = 0,
        pastShift: CGFloat = 0
    ) -> [LyricsLineLayoutEntry] {
        let topBound: CGFloat = -120
        let bottomBound: CGFloat = M.viewportHeight + 160
        return layout.entries.filter { entry in
            let y = entry.top + contentOffset - (entry.index < focusIndex ? pastShift : 0)
            return (y + entry.height) >= topBound && y <= bottomBound
        }
    }

    private func computeHitFrames(
        entries: [LyricsLineLayoutEntry],
        contentOffset: CGFloat,
        focusIndex: Int,
        pastShift: CGFloat
    ) -> [Int: CGRect] {
        var frames: [Int: CGRect] = [:]
        frames.reserveCapacity(entries.count)
        for entry in entries {
            let y = M.viewportTop + entry.top + contentOffset - (entry.index < focusIndex ? pastShift : 0)
            let rect = CGRect(x: M.horizontalPadding, y: y, width: M.width - 2 * M.horizontalPadding, height: entry.height)
            let clipped = rect.intersection(M.viewportFrame)
            if !clipped.isNull && clipped.height >= 4 {
                frames[entry.index] = clipped
            }
        }
        return frames
    }

    private func edgeFadeMask(isManualScrolling: Bool) -> some View {
        let topStop: CGFloat = isManualScrolling ? 0.10 : 0.18
        let bottomStop: CGFloat = isManualScrolling ? 0.90 : 0.78
        return LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: topStop),
                .init(color: .black, location: bottomStop),
                .init(color: .clear, location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var bottomRightCluster: some View {
        let pressed = model.lyricsHeaderPressed == .pin
        return HStack(spacing: M.bottomClusterSpacing) {
            NowPlayingWaveform(model: model, side: M.miniWaveformSide)
                .opacity(0.85)
            ZStack {
                Circle()
                    .fill(Color.white.opacity(model.lyricsPinned ? 0.26 : (pressed ? 0.22 : 0.14)))
                Image(systemName: model.lyricsPinned ? M.lockLockedSymbol : M.lockUnlockedSymbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(model.lyricsPinned ? Color.white.opacity(0.95) : Color.white.opacity(0.65))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace.magic(fallback: .replace)))
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78), value: model.lyricsPinned)
            }
            .frame(width: M.pinButtonSide, height: M.pinButtonSide)
            .scaleEffect(pressed ? 0.85 : 1.0)
            .animation(
                reduceMotion ? nil : (pressed ? NowPlayingMetrics.pressAnimation : NowPlayingMetrics.releaseAnimation),
                value: pressed
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, M.bottomRightPadding)
        .padding(.bottom, M.bottomRightPadding)
    }
}

// MARK: - Compact-Mode Live Lyrics Wing & Cached Trailing Container

private struct CompactLyricBlurSlideModifier: ViewModifier {
    let offsetY: CGFloat
    let blurRadius: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .offset(y: offsetY)
            .blur(radius: blurRadius)
            .opacity(opacity)
    }
}

struct NowPlayingCompactLyrics: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: NowPlayingModel
    @StateObject private var boundaryDriver = LyricsBoundaryDriver()
    var sensorHeight: CGFloat
    var trailingWidth: CGFloat
    var onDisplayableChange: (Bool) -> Void = { _ in }

    @State private var lastDisplayable: Bool?

    var body: some View {
        let _ = boundaryDriver.tick
        let waveformSlot = NowPlayingMetrics.compactWaveform + 2 * NowPlayingMetrics.compactWaveformPadding
        let textWidth = max(0, trailingWidth - waveformSlot - LyricsCompactMetrics.waveformGap)
        let elapsed = model.smoothedElapsed()
        let state = activeState(at: elapsed)
        let hasContent = isDisplayable(state)

        HStack(spacing: LyricsCompactMetrics.waveformGap) {
            lyricSlot(state: state, width: textWidth)
                .frame(width: textWidth, height: sensorHeight, alignment: .center)
                .clipped()
            NowPlayingWaveform(model: model, side: NowPlayingMetrics.compactWaveform)
                .padding(NowPlayingMetrics.compactWaveformPadding)
        }
        .frame(width: trailingWidth, height: sensorHeight, alignment: .trailing)
        .environment(\.colorScheme, .dark)
        .onAppear { boundaryDriver.reschedule(model: model) }
        .onDisappear { boundaryDriver.cancel() }
        .onChange(of: model.isPlaying) { _, _ in boundaryDriver.reschedule(model: model) }
        .onChange(of: model.info) { _, _ in boundaryDriver.reschedule(model: model) }
        .onChange(of: model.lyricsStatus) { _, _ in boundaryDriver.reschedule(model: model) }
        .onChange(of: model.lyricsTrackRevision) { _, _ in boundaryDriver.reschedule(model: model) }
        .onChange(of: hasContent, initial: true) { _, next in
            if lastDisplayable != next {
                lastDisplayable = next
                onDisplayableChange(next)
            }
        }
    }

    private func activeState(at elapsed: Double) -> ActiveLyricState {
        guard let doc = model.lyricsDocument, doc.kind == .word || doc.kind == .line else { return .empty }
        return LyricsEngine.activeState(in: doc, at: elapsed)
    }

    private func isDisplayable(_ state: ActiveLyricState) -> Bool {
        if let line = state.activeLine, !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return state.interlude != nil
    }

    @ViewBuilder
    private func lyricSlot(state: ActiveLyricState, width: CGFloat) -> some View {
        let transition: AnyTransition = reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .modifier(
                    active: CompactLyricBlurSlideModifier(offsetY: 7, blurRadius: 4, opacity: 0),
                    identity: CompactLyricBlurSlideModifier(offsetY: 0, blurRadius: 0, opacity: 1)
                ),
                removal: .modifier(
                    active: CompactLyricBlurSlideModifier(offsetY: -7, blurRadius: 4, opacity: 0),
                    identity: CompactLyricBlurSlideModifier(offsetY: 0, blurRadius: 0, opacity: 1)
                )
            )

        ZStack(alignment: .center) {
            if let line = state.activeLine, !line.text.isEmpty {
                let isWordSynced = (model.lyricsDocument?.kind == .word) && !line.words.isEmpty
                AppleCompactLyricRepresentable(
                    model: model,
                    line: line,
                    isWordSynced: isWordSynced,
                    viewportWidth: width,
                    viewportHeight: sensorHeight,
                    isPlaying: model.isPlaying,
                    reduceMotion: reduceMotion
                )
                .frame(width: width, height: sensorHeight)
                .id("line-\(line.id)")
                .transition(transition)
            } else if let interlude = state.interlude {
                LiveInstrumentalInterludeView(
                    model: model,
                    interlude: interlude,
                    dotSide: LyricsCompactMetrics.interludeDotSide,
                    dotGap: LyricsCompactMetrics.interludeDotGap,
                    reduceMotion: reduceMotion
                )
                .id("interlude-\(Int(interlude.start))")
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: state.activeIndex)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: state.interlude != nil)
    }
}

/// Cached trailing container hosted in `IslandHost` so switching between stock compact (`waveform`) and
/// compact-lyrics (`lyric + waveform`) reuses the exact same `NSView` instance (`IslandPanel.keepsPresentedContent`),
/// animating the pill resize smoothly on springs without blur-crossfade flicker.
struct NowPlayingCompactTrailingContainer: View {
    @ObservedObject var model: NowPlayingModel
    @StateObject private var boundaryDriver = LyricsBoundaryDriver()
    var sensorHeight: CGFloat
    var showsLyrics: Bool
    var trailingWidth: CGFloat
    var onDisplayableChange: (Bool) -> Void = { _ in }

    @State private var lastDisplayable: Bool?

    var body: some View {
        if showsLyrics {
            NowPlayingCompactLyrics(
                model: model,
                sensorHeight: sensorHeight,
                trailingWidth: trailingWidth,
                onDisplayableChange: onDisplayableChange
            )
        } else {
            let _ = boundaryDriver.tick
            let shouldWatch = model.lyricsEnabled && model.isPlaying && model.hasSyncedLyrics && !model.compactLyricsSuppressedForTrack
            let hasContent = shouldWatch ? compactHasContent() : false
            NowPlayingCompactTrailing(model: model, sensorHeight: sensorHeight)
                .onAppear { if shouldWatch { boundaryDriver.reschedule(model: model) } }
                .onDisappear { boundaryDriver.cancel() }
                .onChange(of: shouldWatch) { _, active in
                    if active { boundaryDriver.reschedule(model: model) }
                    else { boundaryDriver.cancel() }
                }
                .onChange(of: model.info) { _, _ in if shouldWatch { boundaryDriver.reschedule(model: model) } }
                .onChange(of: model.lyricsStatus) { _, _ in if shouldWatch { boundaryDriver.reschedule(model: model) } }
                .onChange(of: hasContent, initial: true) { _, next in
                    guard shouldWatch else { return }
                    if lastDisplayable != next {
                        lastDisplayable = next
                        onDisplayableChange(next)
                    }
                }
        }
    }

    private func compactHasContent() -> Bool {
        guard let doc = model.lyricsDocument, doc.kind == .word || doc.kind == .line else { return false }
        let elapsed = model.smoothedElapsed()
        let state = LyricsEngine.activeState(in: doc, at: elapsed)
        if let line = state.activeLine, !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return state.interlude != nil
    }
}
