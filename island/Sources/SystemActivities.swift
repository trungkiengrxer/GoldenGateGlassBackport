// System activity views from 27.3: screen recording (screencaptureui ScreenRecording Live Activity)
// and the camera / microphone AV module (ControlCenter AudioVideoLAMinimalView).
// Values and addresses: docs/RE-27-BEHAVIOR.md section 22. [V] read from the binary, [I] inferred, [?] unknown.
import AppKit
import SwiftUI

// MARK: Screen recording (screencaptureui 27.3)

enum ScreenRecordingMetrics {
    static let dotSize: CGFloat = 11     // RecordingDot: frame(11, 11) + Color.red (0x10002c02c) [V]
    static let frameSize: CGFloat = 17   // CompactLeadingView / MinimalView frame(17, 17) (0x100028cbc, 0x1000280b8) [V]
    /// FlashingModifier (0x10002c0c0): opacity dimmed ? (intense ? 0.6 : 0.8) : 1 [V].
    static func flashOpacity(dimmed: Bool, intense: Bool) -> Double { dimmed ? (intense ? 0.6 : 0.8) : 1 }
    /// linear(duration: intense ? 0.5 : 0.75).repeatForever(autoreverses: true) (0x10002c22c) [V].
    static func flashDuration(intense: Bool) -> Double { intense ? 0.5 : 0.75 }

    // Expanded (ExpandedView body 0x10002b0f4, built in the IntegratedContentView expanded closure 0x100027e40).
    static let expandedMinSize = CGSize(width: 260, height: 60)   // containerSize = max(minimumSize, (260, 60)) [V]
    static let layoutMargin: CGFloat = 11                         // expanded HostedMetrics margins (section 2 table) [V field, I branch]
    static let labelLeading: CGFloat = 15 + layoutMargin          // .padding(.leading, 15 + margins.leading) 0x10002b4e4 [V]
    static let durationSpacing: CGFloat = 5                       // RecordingDurationView HStack spacing (0x10002d6dc) [V]
    static let stopRingSize: CGFloat = 40, stopRingLine: CGFloat = 2          // StopButton 0x10002cc30 / 0x10002cc14 [V]
    static let stopSquareSize: CGFloat = 17, stopSquareRadius: CGFloat = 4    // 0x10002d0b8 / 0x10002d098 [V]
    /// Font.system(size: NSFont.systemFontSize) (global 0x100025048); its capHeight and -descender feed the height [V].
    static var font: NSFont { .systemFont(ofSize: NSFont.systemFontSize) }

    /// 0x10002a550: top of the label line, below the obstruction; nil without one [V].
    static func textTop(obstruction: CGFloat) -> CGFloat? {
        obstruction > 0 ? max(obstruction + 1.5, expandedMinSize.height / 2 + 5.5) : nil
    }
    /// 0x10002a5c0: max(container height, textTop + capHeight + descent + margins.bottom) [V].
    static func expandedHeight(obstruction: CGFloat, capHeight: CGFloat = font.capHeight, descent: CGFloat = -font.descender) -> CGFloat {
        guard let t = textTop(obstruction: obstruction) else { return expandedMinSize.height }
        return max(expandedMinSize.height, t + capHeight + descent + layoutMargin)
    }
    static func expandedSize(obstruction: CGFloat) -> CGSize {
        CGSize(width: expandedMinSize.width, height: expandedHeight(obstruction: obstruction))
    }
    /// The 40 pt ring, centred in the height x height frame at the trailing edge (0x10002b5a4); top-left origin [I hit
    /// area = the ring's square].
    static func stopButtonFrame(in size: CGSize,
                                isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> CGRect {
        let h = size.height, inset = (h - stopRingSize) / 2
        let x = isRTL ? inset : size.width - h + inset
        return CGRect(x: x, y: inset, width: stopRingSize, height: stopRingSize)
    }
    /// 0x10002cf34: spins from -2 pi to 0 (clockwise) when pressed [V].
    static func stopRingAngle(spinning: Bool) -> Double { spinning ? 0 : -2 * .pi }
}

/// ExpandedView: HStack(.top) { duration + "Screen Recording" .font(13) .padding(.leading, 26), Spacer, StopButton
/// .frame(h, h) } .frame(width: 260, height: h, alignment: .top). With an obstruction the two lines sit in a
/// ZStack(.topLeading): the duration's first baseline at h / 2 (guide 0x10002acc8), the label's cap top at textTop
/// (guide 0x10002ae00) [V]. The island always reports its sensor as the obstruction [I], so the VStack branch is unused.
struct ScreenRecordingExpanded: View {
    var startDate: Date
    var obstructionHeight: CGFloat
    var stopPressed = false

    var body: some View {
        let m = ScreenRecordingMetrics.self
        let h = m.expandedHeight(obstruction: obstructionHeight), top = m.textTop(obstruction: obstructionHeight) ?? 0
        HStack(alignment: .top) {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: 0, height: 0)   // pins the guides' zero to the container top
                // RecordingDurationView (0x10002d5c0, 0x10002d664): HStack(.center, spacing: 5) { RecordingDot,
                // stopwatch(startingAt:, showsHours: true, maxFieldCount: 3, maxPrecision: .seconds(1)) weight medium
                // red } .modifier(FlashingModifier(intense: true)) [V].
                HStack(alignment: .center, spacing: m.durationSpacing) {
                    RecordingDot()
                    Text(.currentDate, format: .stopwatch(startingAt: startDate, showsHours: true, maxFieldCount: 3, maxPrecision: .seconds(1)))
                        .fontWeight(.medium)
                        .foregroundStyle(.red)
                }
                .modifier(RecordingFlashing(intense: true))
                .alignmentGuide(.top) { $0[.firstTextBaseline] - h / 2 }
                Text("Screen Recording")
                    .alignmentGuide(.top) { $0[.firstTextBaseline] - m.font.capHeight - top }
            }
            .frame(height: h, alignment: .topLeading)
            .font(.system(size: NSFont.systemFontSize))
            .padding(.leading, m.labelLeading)
            Spacer()
            ScreenRecordingStopButton(pressed: stopPressed)
                .frame(width: h, height: h)
        }
        .frame(width: m.expandedMinSize.width, height: h, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

/// StopButton label (0x10002cb94): white ring Circle stroke 2 in 40 x 40 around a red RoundedRectangle 17 x 17 radius 4.
/// Once pressed the ring trims from 0.1 (easeIn 0.2) and spins, linear(1).repeatForever, rotation -2 pi -> 0 (clockwise) [V values].
/// [I] Circle shape, continuous corners, autoreverses false. The action is wired by the host (hit-tested in Bootstrap).
struct ScreenRecordingStopButton: View {
    var pressed = false
    @State private var spin = false

    var body: some View {
        let m = ScreenRecordingMetrics.self
        ZStack {
            Circle()
                .trim(from: pressed ? 0.1 : 0, to: 1)
                .stroke(Color.white, style: StrokeStyle(lineWidth: m.stopRingLine))
                .rotationEffect(.radians(m.stopRingAngle(spinning: spin)))
                .animation(.easeIn(duration: 0.2), value: pressed)
                .animation(spin ? .linear(duration: 1).repeatForever(autoreverses: false) : nil, value: spin)
            RoundedRectangle(cornerRadius: m.stopSquareRadius, style: .continuous)
                .fill(Color.red)
                .frame(width: m.stopSquareSize, height: m.stopSquareSize)
        }
        .frame(width: m.stopRingSize, height: m.stopRingSize)
        .onChange(of: pressed) { spin = pressed }
    }
}

/// RecordingDot with FlashingModifier, in the 17 x 17 compact leading / minimal frame. While recording the compact
/// trailing view is Color.clear with width 0 (0x100029f80) [V], so the island shows the dot alone.
/// `intense` false [?]: the caller's flag is not read yet.
struct ScreenRecordingDot: View {
    var animates = true

    var body: some View {
        RecordingDot()
            .modifier(RecordingFlashing(intense: false, animates: animates))
            .frame(width: ScreenRecordingMetrics.frameSize, height: ScreenRecordingMetrics.frameSize)
    }
}

/// RecordingDot: Circle().foregroundStyle(Color.red).frame(11, 11) (body type, 0x10002c02c) [V].
struct RecordingDot: View {
    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: ScreenRecordingMetrics.dotSize, height: ScreenRecordingMetrics.dotSize)
    }
}

/// FlashingModifier: opacity + animation(value: dimmed) + onAppear (body type, 0x10002c0c0) [V].
struct RecordingFlashing: ViewModifier {
    var intense: Bool
    var animates = true
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(ScreenRecordingMetrics.flashOpacity(dimmed: dimmed, intense: intense))
            .animation(.linear(duration: ScreenRecordingMetrics.flashDuration(intense: intense)).repeatForever(autoreverses: true), value: dimmed)
            .onAppear { if animates { dimmed = true } }   // the modifier flips its LazyState once on appear [I]
    }
}

// MARK: Camera / microphone AV module (ControlCenter 27.3)

/// AudioVideoLAActivityIcon cases backed by the native 26.x AV and sharing controllers.
enum AVActivityIcon: CaseIterable {
    case camera, mic, sharingContent

    /// Image(systemName:) globals (inits 0x1003b0ab0 "video.fill", 0x1003b0b54 "mic.fill") [V].
    var symbol: String {
        switch self {
        case .camera: return "video.fill"
        case .mic: return "mic.fill"
        case .sharingContent: return "rectangle.inset.filled.and.cursorarrow"
        }
    }
    /// Color.green / Color.orange (inits 0x1003b0ae8, 0x1003b0b88) [V].
    var color: Color {
        switch self {
        case .camera: return .green
        case .mic: return .orange
        case .sharingContent: return .indigo
        }
    }
    /// AudioVideoLAModel.activityIcon: camera wins over mic [I order].
    static func current(camera: Bool, mic: Bool, sharing: Bool = false) -> AVActivityIcon? {
        sharing ? .sharingContent : (camera ? .camera : (mic ? .mic : nil))
    }
    /// ForEach closure 0x1003a872c: opacity icon == activityIcon ? 1 : 0, the others accessibilityHidden [V].
    static func opacity(of icon: AVActivityIcon, current: AVActivityIcon) -> Double { icon == current ? 1 : 0 }
}

/// AudioVideoLAMinimalView (0x1003a85e8): ZStack(.center) of every icon, only the current one visible, padding 0
/// when integrated in the island (2 in the menu bar) [V]. No font modifier, so the host's default body font [I].
struct AVModuleMinimal: View {
    var current: AVActivityIcon
    var body: some View {
        ZStack {
            ForEach(AVActivityIcon.allCases, id: \.self) { icon in
                Image(systemName: icon.symbol)
                    .foregroundStyle(icon.color)
                    .opacity(AVActivityIcon.opacity(of: icon, current: current))
                    .accessibilityHidden(icon != current)
            }
        }
        .font(.body)
    }
}
