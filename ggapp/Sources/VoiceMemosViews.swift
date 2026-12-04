// Voice Memos platter metrics and reference views (27.3 RCRecorderStyleProvider, isIOSMac branch).
// Owned by GGApp's Voice Memos API client; the host only receives rendered client surfaces.
// Must compile on its own with only AppKit and SwiftUI.
import AppKit
import SwiftUI

enum VoiceMemosMetrics {
    /// RE 22.22: sliceDuration = timeWindow / slices = 2.0 / 16 on Mac (27.3 0x10005294c; 26.6 window 0x10000fe69).
    static let sliceDuration = 0.125
    static let compactSlices = 16, minimalSlices = 10   // platterCompactViewSliceCount / MinimalViewSliceCount [V]
    static let sliceWidth: CGFloat = 1.2                // platterWaveformSliceWidth (iOS 1.6) 0x10000ea20 [V]
    static let slicePadding: CGFloat = 1.0              // platterWaveformSlicePadding (iOS 1.2) 0x10000ea50 [V]
    static let compactHeightMultiplier: CGFloat = 0.53  // platterCompactLeadingViewHeightMultiplier 0x10000ebb0 [V]
    static let minimalSize = CGSize(width: 35, height: 15)   // platterMinimalViewWidth / MinimalWaveformViewHeight [V]
    static let activeRGB = (1.0, 0.349, 0.345)          // platterWaveformActiveSliceColor 0x10000eb5c [V]
    static let inactiveAlpha = 0.3                      // platterWaveformInactiveSliceColor white 1, alpha 0.3 [V]

    /// _platterWaveformWidthCompact: (0x10000eb14): n * width + n * padding [V].
    static func waveformWidth(slices n: Int) -> CGFloat { CGFloat(n) * sliceWidth + CGFloat(n) * slicePadding }
    /// Compact leading waveform height = sensor height x 0.53 [I: multiplier of the obstruction height].
    static func compactWaveformHeight(sensorHeight h: CGFloat) -> CGFloat { h * compactHeightMultiplier }
    /// _heightForAmplitude (0x100052038): min + level * (max - min), min = slice width (0x1000529f0), max = the view
    /// height (0x1000529f4) [V]; level 0...1 [I].
    static func sliceHeight(level: Double, maxHeight: CGFloat, scale: CGFloat = 1) -> CGFloat {
        let lo = sliceWidth * scale
        return lo + (maxHeight - lo) * CGFloat(min(max(level, 0), 1))
    }

    /// 27.3 RCPlatterWaveformView _xPositionForSliceAtIndex (0x100051fb8..0x100051fd0):
    /// x(idx) = (w + p) * (idx - (t - n * d) / d) for the continuous time window [t - n * d, t].
    static func sliceX(index: Int, recordingTime t: Double, slices n: Int, scale: CGFloat = 1) -> CGFloat {
        let step = (sliceWidth + slicePadding) * scale
        let tBegin = t - Double(n) * sliceDuration
        return step * CGFloat(Double(index) - tBegin / sliceDuration)
    }

    static let roundedSlicesShare: CGFloat = 0.3   // platterWaveformPercentageOfRoundedSlices 0x10000ea88 [V]
    static let minimumRoundedWidth: CGFloat = 5    // platterWaveformMinimumRoundedSliceWidthPerSide 0x10000ea94 [V]
    /// _maxHeightForSliceAtIndex (0x10005207c) at continuous x inside the active frame [0, n * (w + p)]:
    /// rounded frames of width max(5, n * (w + p) * 0.3 / 2) at both ends (0x1000521f0, 0x100051e44);
    /// inside one the max height is x sqrt(1 - (1 - t)^2), t = distance from the outer edge / width [V].
    static func edgeTaper(x: CGFloat, slices n: Int, scale: CGFloat = 1) -> CGFloat {
        let w = sliceWidth * scale, p = slicePadding * scale
        let active = CGFloat(n) * (w + p), r = max(minimumRoundedWidth, active * roundedSlicesShare / 2)
        let end = x + w
        let d: CGFloat
        if end <= r { d = x } else if x >= active - r { d = active - end } else { return 1 }
        let t = min(max(d / r, 0), 1)
        return (1 - (1 - t) * (1 - t)).squareRoot()
    }

    /// Grid-aligned edgeTaper at slice x = i * (w + p) (used by static SwiftUI fallback views).
    static func edgeTaper(index i: Int, slices n: Int, scale: CGFloat = 1) -> CGFloat {
        edgeTaper(x: CGFloat(i) * (sliceWidth + slicePadding) * scale, slices: n, scale: scale)
    }

    // Expanded (VoiceMemos.ExpandedView body 0x10013bf08)
    static let expandedSize = CGSize(width: 292, height: 86)   // bannerSize, isIOSMac branch (0x10000e7f8) [V]
    static let stopButtonSize: CGFloat = 44                     // platterStopButtonHeight, Mac (iOS 57) 0x10000e9cc [V]
    static let expandedSliceScale: CGFloat = 2.3                // platterWaveformSliceScaleFactorForExpandedMode [V]
    static let timeToStopSpacing: CGFloat = 8                   // RCPlatterTimeView _interitemSpacing (0x100092090) [V]
    /// platterCustomLeadingViewLeadingPadding = round((bannerSize.h - stopButtonHeight) / 2) (0x10000ebbc) [V].
    static var expandedPadding: CGFloat { ((expandedSize.height - stopButtonSize) / 2).rounded() }
    /// HStack default spacing between the waveform and the time view [I: platform default].
    static let expandedStackSpacing: CGFloat = 8
    /// The leading waveform representable's sizeThatFits (sub_100103240), expanded style: proposed width and 0.53 x the
    /// proposed height [V]. Both children are flexible, so each takes half of the content (equal split [I]).
    static var expandedWaveformWidth: CGFloat { (expandedSize.width - 2 * expandedPadding - expandedStackSpacing) / 2 }
    static var expandedWaveformHeight: CGFloat { expandedSize.height * compactHeightMultiplier }
    /// _activeSliceFrame (0x100051e44): n * w + n * p from the leading edge; its end is the playhead [V].
    static var expandedActiveWidth: CGFloat { CGFloat(compactSlices) * (sliceWidth + slicePadding) * expandedSliceScale }
    /// numberOfInactiveSlices (0x100052678): floor((bounds.w - active.maxX) / (w + p)) grey dots after the playhead [V].
    static var expandedInactiveSlices: Int {
        Int(((expandedWaveformWidth - expandedActiveWidth) / ((sliceWidth + slicePadding) * expandedSliceScale)).rounded(.down))
    }
    /// Stop button pinned to the trailing edge (inside the padding), centred vertically (0x1000916d8); top-left origin.
    static func stopButtonFrame(in size: CGSize) -> CGRect {
        CGRect(x: size.width - expandedPadding - stopButtonSize, y: (size.height - stopButtonSize) / 2,
               width: stopButtonSize, height: stopButtonSize)
    }
    /// PlatterStopButton.ca (identical on 26.6), state "zoom" for a recording time view (mica 1, 0x100091224): Oval 239
    /// line 16.6 scale 0.246, stop 25.35 x 25.17 radius 6.6 scale 1.149, colour (1, 0.3504, 0.3462), container x 1/3 [V].
    /// The 23 x 23 root layer fills the button: RCPlatterStopButton layoutSubviews (0x100030d50) sets the package view to
    /// platterStopButtonHeight square, BSUICAPackageView layoutSubviews (BaseBoardUI 0x1d7a03a24) scales the package by
    /// min(bounds / package size) about the centre [V]. Width used for both sides of the square (0.07 pt apart) [I].
    static let stopGlyphScale: CGFloat = stopButtonSize / 23
    static let stopRingDiameter: CGFloat = 239 * 0.246 / 3 * stopGlyphScale
    static let stopRingLine: CGFloat = 16.6 * 0.246 / 3 * stopGlyphScale
    static let stopSquareSize: CGFloat = 25.347625732422 * 1.149 / 3 * stopGlyphScale
    static let stopSquareRadius: CGFloat = 6.6 * 1.149 / 3 * stopGlyphScale
    static var stopColor: Color { Color(.sRGB, red: 1, green: 0.3504, blue: 0.3462) }
    /// platterTimeLabelCustomModeFont: monospaced digits, title3 size, medium (0x10000e8f8) [V]; 26.6 size [I].
    static var expandedTimeFont: Font {
        .system(size: NSFont.preferredFont(forTextStyle: .title3).pointSize, weight: .medium).monospacedDigit()
    }
    /// RCPlatterTimeView text [? format]: m:ss, h:mm:ss past an hour.
    static func timeText(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds / 60 % 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
    static var activeColor: Color { Color(.sRGB, red: activeRGB.0, green: activeRGB.1, blue: activeRGB.2) }
    /// platterTimeLabelCompactModeFont: monospacedDigitSystemFont(size: subheadline pointSize, weight: .medium) [V];
    /// subheadline size from the 26.6 text style [I].
    static var timeFont: Font {
        .system(size: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium).monospacedDigit()
    }
}

/// Slice indices `[k - count + 1 ... k]` where `k = floor(t / 0.125)` is the slice currently being recorded
/// (including the partial one, as 27.3 `_updateAmplitudes` does, RE-27-BEHAVIOR 22.22).
func voiceMemosSliceIndices(recordingTime t: Double, count: Int = 16) -> [Int] {
    guard count > 0 else { return [] }
    let k = Int(floor(t / VoiceMemosMetrics.sliceDuration))
    return Array((k - count + 1)...k)
}

/// The `count + 1` slice indices overlapping the continuous window `[t - count * 0.125, t]`, oldest first
/// (covers both the slice scrolling off the leading edge and the partial slice entering at the trailing edge).
func voiceMemosVisibleSliceIndices(recordingTime t: Double, count: Int = 16) -> [Int] {
    guard count > 0 else { return [] }
    let first = Int(floor((t - Double(count) * VoiceMemosMetrics.sliceDuration) / VoiceMemosMetrics.sliceDuration))
    return Array(first...(first + count))
}

/// 27.3 VoiceMemos.TimeIntervalGate (0x1000fa33c..0x1000fa3b0), instantiated in RCElementRegistryScene
/// (0x100137ef4..0x100137ef8) with minimumInterval = 1/30 s (0x3fa1111111111111) and relative tolerance
/// 2^-26 (0x3e50000000000000 at 0x1000fa3f8).
struct VoiceMemosTimeGate {
    static let defaultInterval = 1.0 / 30.0
    static let relativeTolerance = 0x1p-26

    let minimumInterval: Double
    var lastAcceptedTime: Double?

    init(minimumInterval: Double = defaultInterval) {
        self.minimumInterval = minimumInterval
    }

    mutating func shouldAccept(_ time: Double) -> Bool {
        guard let last = lastAcceptedTime else {
            lastAcceptedTime = time
            return true
        }
        if time < last {
            lastAcceptedTime = time
            return true
        }
        let target = last + minimumInterval
        if time >= target || abs(time - target) < minimumInterval * Self.relativeTolerance {
            lastAcceptedTime = time
            return true
        }
        return false
    }
}

/// RCPlatterWaveformView: slices of width 1.2 with padding 1.0, centred vertically; active slices red, inactive
/// white 0.3. Levels are 0...1, newest last; missing levels draw as inactive dots [I].
struct VoiceMemosWaveform: View {
    var levels: [Double]
    var slices: Int
    var height: CGFloat
    var scale: CGFloat = 1   // expanded style: slice width and padding x 2.3 (_sliceScale 0x100052dac) [V]
    var waiting = 0          // inactive slices after the playhead (expanded), minimum height, white 0.3 [V]

    var body: some View {
        let m = VoiceMemosMetrics.self
        HStack(spacing: m.slicePadding * scale) {
            ForEach(0..<(slices + waiting), id: \.self) { i in
                let k = i - (slices - levels.count), active = i < slices && k >= 0
                // heightForSlice (0x100051fd4): min(amplitude height, tapered max); inactive slices are not tapered [V]
                let h = active ? min(m.sliceHeight(level: levels[k], maxHeight: height, scale: scale),
                                     height * m.edgeTaper(index: i, slices: slices, scale: scale))
                               : m.sliceHeight(level: 0, maxHeight: height, scale: scale)
                Capsule()   // [I] rounded slice
                    .fill(active ? m.activeColor : Color.white.opacity(m.inactiveAlpha))
                    .frame(width: m.sliceWidth * scale, height: h)
            }
        }
        // compact / minimal: the style provider width n * (w + p); expanded: the caller's frame (sizeThatFits) [V]
        .frame(width: scale == 1 ? m.waveformWidth(slices: slices) : nil, height: height)
    }
}

/// Compact leading: RCPlatterLeadingWaveformView, 16 slices, height = sensor x 0.53 [V count, I height].
struct VoiceMemosCompactLeading: View {
    var levels: [Double]
    var sensorHeight: CGFloat
    var body: some View {
        VoiceMemosWaveform(levels: levels, slices: VoiceMemosMetrics.compactSlices,
                           height: VoiceMemosMetrics.compactWaveformHeight(sensorHeight: sensorHeight))
    }
}

/// Compact trailing: RCPlatterTimeView, red (platterDefaultTimeLabelColor = active slice colour, 0x10000e8f0) [V].
struct VoiceMemosCompactTrailing: View {
    var seconds: Int
    var body: some View {
        Text(VoiceMemosMetrics.timeText(seconds))
            .font(VoiceMemosMetrics.timeFont)
            .foregroundStyle(VoiceMemosMetrics.activeColor)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Minimal: RCPlatterMinimalWaveformView, 10 slices in 35 x 15 [V].
struct VoiceMemosMinimal: View {
    var levels: [Double]
    var body: some View {
        VoiceMemosWaveform(levels: levels, slices: VoiceMemosMetrics.minimalSlices, height: VoiceMemosMetrics.minimalSize.height)
            .frame(width: VoiceMemosMetrics.minimalSize.width, height: VoiceMemosMetrics.minimalSize.height)
    }
}

/// Expanded: HStack(.center) { leading waveform (expanded style: half the content, 121 x 45.58; 16 active slices up
/// to the playhead, then 7 grey dots), time view (flex width, .leading) } .padding(.horizontal, 21)
/// .frame(width: 292, height: 86) [V]. The time view pins the stop
/// button to its trailing edge and the label 8 before it (RCPlatterTimeView 0x1000916d8, state 1 shows both).
/// [I] width stays 292: the widening in 0x10013c9a8 only acts when the time label overlaps the obstruction band.
struct VoiceMemosExpanded: View {
    var levels: [Double]
    var seconds: Int

    var body: some View {
        let m = VoiceMemosMetrics.self
        HStack(alignment: .center, spacing: m.expandedStackSpacing) {
            VoiceMemosWaveform(levels: levels, slices: m.compactSlices, height: m.expandedWaveformHeight, scale: m.expandedSliceScale,
                               waiting: m.expandedInactiveSlices)
                .frame(width: m.expandedWaveformWidth, alignment: .leading)
            HStack(spacing: m.timeToStopSpacing) {
                Spacer(minLength: 0)
                Text(VoiceMemosMetrics.timeText(seconds))
                    .font(m.expandedTimeFont)
                    .foregroundStyle(m.activeColor)   // [I] state 1 uses platterDefaultTimeLabelColor, as compact
                    .lineLimit(1)
                    .fixedSize()
                VoiceMemosStopButton()
                    .frame(width: m.stopButtonSize, height: m.stopButtonSize)
            }
        }
        .padding(.horizontal, m.expandedPadding)
        .frame(width: m.expandedSize.width, height: m.expandedSize.height)
    }
}

/// PlatterStopButton.ca "zoom": white ring around the red rounded stop square, the 23 pt document scaled to the button.
/// The tap goes RCPlatterStopButton -> RCPlatterTimeView -> PlatterTimeViewDelegateAdapter.onDidTapStopRecording
/// (in-process in VoiceMemos 27.3); the host wires the 26.6 action.
struct VoiceMemosStopButton: View {
    var body: some View {
        let m = VoiceMemosMetrics.self
        ZStack {
            Circle()
                .stroke(Color.white, lineWidth: m.stopRingLine)
                .frame(width: m.stopRingDiameter, height: m.stopRingDiameter)
            RoundedRectangle(cornerRadius: m.stopSquareRadius, style: .continuous)   // cornerCurve continuous [V]
                .fill(m.stopColor)
                .frame(width: m.stopSquareSize, height: m.stopSquareSize)
        }
    }
}
