// AirDrop compact island views from 27.3 AirDropUI (IntegratedViewGroup_V1 at 0x100089970). The progress ring is the
// airdrop-progress.ca package redrawn in SwiftUI (the package is not on 26.6 and is not copied).
// Values and addresses: docs/RE-27-BEHAVIOR.md section 21. [V] read from the binary, [I] inferred, [?] unknown.
import AppKit
import SwiftUI

enum AirDropMetrics {
    /// AirDropSymbolSystemApertureIcon: Image(_internalSystemName: "airdrop") (0x10008e118), private on 26.6 [V].
    static let symbol = "airdrop"
    static let iconSize: CGFloat = 18          // 0x1000899ec [V]
    static let padding: CGFloat = 2            // EdgeInsets(0, 2, 0, 2), 0x1000899d4 / 0x10008a590 [V]
    /// 20 when the host reports an obstruction, 16 when obstructionSize is .zero (0x10008a3c4) [V]; the island here
    /// always has a (fake) sensor, so 20 [I].
    static let ringSize: CGFloat = 20
    static let iconRGB = (0.043, 0.608, 1.0)   // Color(.sRGB, ...) global 0x1000e4b30, set at 0x100045cfc [V]

    static func compactLeadingSize(sensorHeight h: CGFloat) -> CGSize { CGSize(width: padding + iconSize + padding, height: h) }
    /// Minimal shares the compactLeading closure (0x10008df5c -> 0x100089994, no session input) [V]: same 22 x H for the
    /// split primary and adjunct; any per-slot scaling is the host's [I].
    static func minimalSize(sensorHeight h: CGFloat) -> CGSize { compactLeadingSize(sensorHeight: h) }
    static func compactTrailingSize(sensorHeight h: CGFloat) -> CGSize { CGSize(width: padding + ringSize + padding, height: h) }

    // MARK: Ring (airdrop-progress.ca/main.caml, root 50 x 50; 200-unit shape scaled 0.423 * 2.596 / 3 = 0.366) [V]

    /// `progress fill` strokeStart = 0.999 - max(fractionCompleted, 0.01) (0x1000395d8), clamped like CA.
    static func strokeStart(_ fraction: Double) -> Double { max(0.999 - max(fraction, 0.01), 0) }
    /// currentMicaState (0x1000a128c): "compact-done" when fractionCompleted >= 1 (0x1000a1448), else "compact".
    static func isDone(_ p: AirDropProgress) -> Bool { p.fraction >= 1 }
    /// Path centre line is a circle of radius about 21.9 of 50 [V numbers, I circle fit].
    static let diameterRatio = 0.876
    /// lineWidth 15.6, compact-done 10.6, times 0.366, over 50.
    static func lineRatio(done: Bool) -> Double { (done ? 10.6 : 15.6) * 0.366036 / 50 }
    static let trackRGB = (-0.07883, 0.1984, 0.433)   // `back fill` strokeColor (extended sRGB)
    /// `progress fill` strokeColor; compact-done sets it to white.
    static func fillRGB(done: Bool) -> (Double, Double, Double) { done ? (1, 1, 1) : (0.04583, 0.6083, 1.002) }

    /// compact-done draws the `check` shape (strokeEnd 0 -> 1, colour 0.9726, lineWidth 29.1, layer scale 2.405).
    /// Path points mapped into root units over 50, y down: move 0, line 1, curve(to 3, c1 1, c2 2), curve(to 5, c1 4, c2 5).
    static let checkPoints = [CGPoint(x: 15.242, y: 26.069), CGPoint(x: 20.294, y: 32.561), CGPoint(x: 22.160, y: 34.506),
                              CGPoint(x: 23.906, y: 31.912), CGPoint(x: 25.652, y: 29.318), CGPoint(x: 33.847, y: 16.553)]
        .map { CGPoint(x: $0.x / 50, y: $0.y / 50) }
    static let checkLineRatio = 29.1 * 0.175 * 2.405 / 3 / 50
    static let checkWhite = 0.9726
    /// State transitions of the package (compact <-> compact-done, zoom <-> zoom-done): CASpringAnimation mass 2,
    /// stiffness 300, damping 50 (main.caml) [V]; SwiftUI runs the same spring to rest instead of CA's 0.8 s cut [I].
    static let stateSpring = Animation.interpolatingSpring(mass: 2, stiffness: 300, damping: 50)
    /// Before done (main.caml base values, all reached on stateSpring except the scale) [V]: the `saving` layer (#7, centre
    /// 75.67, 75.30 of 150) sits at scale 1 and grows to 2.405 on a damping-20 spring (CA duration 1.455; compact
    /// beginTime 0.01, dropped); the check (#6) is blue (0.04465, 0.6083, 1.002), line 25.4, blur 37.5. Ratios here are
    /// at the final scale (x 0.175 x 2.405 / 3, over 50) because the view scales the drawn check as a whole.
    static let checkSpring = Animation.interpolatingSpring(mass: 2, stiffness: 300, damping: 20)
    static let checkStartScale: CGFloat = 1 / 2.405
    static let checkAnchor = UnitPoint(x: 75.672157287597 / 150, y: 75.299247741699 / 150)
    static let checkBlueRGB = (0.04465, 0.6083, 1.002)
    static let checkStartLineRatio = 25.4 * 0.175 * 2.405 / 3 / 50
    static let checkBlurRatio = 37.5 * 0.175 * 2.405 / 3 / 50
    /// zoom-done: `stop button` opacity 1 -> 0 and gaussianBlur 0 -> 25 in the 150 layer scaled 1/3, on stateSpring [V].
    static let stopBlurRatio = 25.0 / 3 / 50

    // MARK: Count overlay (AirDropSystemApertureProgress body 0x10009fb88) [V]

    /// count >= 2 (0x1000a035c) with no state check, so 27.3 keeps the number over the compact-done check mark [V].
    /// 27.3 counts the transfers of the banner session (array count set at 0x10000cbfc) [I element type].
    static func showsCount(_ p: AirDropProgress) -> Bool { p.itemCount >= 2 }
    /// NSNumberFormatter (style [?]).
    static func countText(_ n: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: n), number: .none) }
    static let countFrame = ringSize * 0.6   // 0x1000a0528

    // MARK: Expanded rows (RE-27-BEHAVIOR 21.2.1 - 21.2.4)

    /// 0x1000891b8: 274 unless a single transfer failed (234); both rows here are 274 [V].
    static let expandedWidth: CGFloat = 274

    /// zoom (expanded, in flight): line 13.1, zoom-done 7.7, times 0.366, over 50 (main.caml) [V numbers, I conversion].
    static func zoomLineRatio(done: Bool) -> Double { (done ? 7.7 : 13.1) * 0.366036 / 50 }
    static let zoomCheckLineRatio = 26 * 0.175 * 2.405 / 3 / 50
    /// `stop button` 48 x 48, corner 13 continuous, scale 1.05, in the 150 layer scaled 1/3; colour (0.04465, 0.6083, 1.002).
    static let stopSideRatio = 48 * 1.05 / 3 / 50
    static let stopCornerRatio = 13 * 1.05 / 3 / 50
    static let stopRGB = (0.04465, 0.6083, 1.002)

    /// AirDropProgressView in the island on macOS (isHostedInJindo): HStack spacing 8 (0x100036178), padding
    /// EdgeInsets(11, 16, 11, 11) (0x1000360e8), frame(minHeight: 60) (0x100038330), ring 38 (0x100036818),
    /// wrapped in LowersBelowObstructionLayout (0x100047200..0x100047910) with ScaledMetric(14, .subheadline)
    /// baseline clearance (0x100048fe0) [V].
    static let progressInsets = EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 11)
    static let progressSpacing: CGFloat = 8
    static let progressMinHeight: CGFloat = 60
    static let progressObstructionClearance: CGFloat = 14
    static let expandedRingSize: CGFloat = 38
    static let progressTitle = "AirDrop"   // String(localized: "AIRDROP"), same in en and vi

    /// AirDropModernReadyForOpenView, macOS liveActivitiesUI + isHostedInJindo branch:
    /// VStack(.leading, spacing: 16).padding(16) (0x1000497d0..0x10004988c) ->
    /// HStack(.top, spacing: 12) (0x10004b248) -> VStack(.leading, spacing: 8) (0x10004b988) with 32 x 27 icon
    /// (0x10004c8f0) above AirDropDescriptionView, then ViewThatFits(.horizontal) button row (spacing 8 on macOS,
    /// 0x100052d68..0x100052d74). BannerManager waitingForOpenResponse timeout is 7.0 s (0x10009d4a0) [V].
    static let readyPadding: CGFloat = 16
    static let readyOuterSpacing: CGFloat = 16
    static let readySpacing: CGFloat = 12
    static let readyContentSpacing: CGFloat = 8
    static let readyButtonSpacing: CGFloat = 8
    static let readyIconSize = CGSize(width: 32, height: 27)
    static let readyForOpenDuration = 7.0
    static let sendCompletedDuration = 1.5

    /// AirDropUIOpenButtonTitle & SHOW_IN_FINDER_BUTTON_TITLE (Sharing / AirDropUI Localizable.loctable) [V].
    static func openTitle(language: String = BannerMetrics.language) -> String { language.hasPrefix("vi") ? "Mở" : "Open" }
    static func showInFinderTitle(language: String = BannerMetrics.language) -> String {
        language.hasPrefix("vi") ? "Hiển thị trong Finder" : "Show in Finder"
    }

    /// DeviceDiscoveryUI AirDropUIButtonStyle(.jindoDefault, .fillingFullSize | .hugging) on macOS (21.2.5) [V]:
    /// .font(.body) (0x222b38a24), .fillingFullSize: HStack { Spacer(); label.fixedSize(); Spacer() }.padding(10)
    /// (0x222b37b9c..0x222b37bd8), .hugging: lineLimit 1 + minimumScaleFactor 0.7 + padding (10, 16, 10, 16)
    /// (0x222b37de0, 0x222b44820), Capsule(.continuous) sRGB gray 0.302 (0x222b36c04), white label, pressed 0.8 (0x222b37050).
    static let openButtonInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
    static let openButtonFillPadding: CGFloat = 10
    static let openButtonMinScale: CGFloat = 0.7
    static let openButtonGray = 0.302
    static let openButtonPressedOpacity = 0.8
    static var openButtonFont: NSFont { .preferredFont(forTextStyle: .body) }
    /// Natural hugging button size at 1x (label rounded up to whole points plus hugging padding).
    static func openButtonSize(language: String = BannerMetrics.language) -> CGSize {
        let t = (openTitle(language: language) as NSString).size(withAttributes: [.font: openButtonFont])
        let w = ceil(t.width), h = ceil(t.height)
        return CGSize(width: w + openButtonInsets.leading + openButtonInsets.trailing,
                      height: h + openButtonInsets.top + openButtonInsets.bottom)
    }
    /// Cancel hit rect, top-left origin. Only expanded AirDropSystemApertureProgress wraps Button(action: cancel)
    /// (0x10009fe2c); compact trailing (0x1000a0164) has no Button. When LowersBelowObstructionLayout lowers the
    /// content row by shift = max(size.height - contentHeight, 0), the 38 pt ring moves down by the same shift.
    static func expandedRingFrame(in size: CGSize, contentHeight: CGFloat? = nil) -> CGRect {
        let baseHeight = contentHeight ?? size.height
        let shift = max(size.height - baseHeight, 0)
        return CGRect(x: size.width - progressInsets.trailing - expandedRingSize,
                      y: shift + (baseHeight - expandedRingSize) / 2,
                      width: expandedRingSize, height: expandedRingSize)
    }

    /// Bottom action button rects, top-left origin. In 27.3 Jindo ReadyForOpen, ViewThatFits(.horizontal) prefers
    /// .fillingFullSize spanning the inner width (size.width - 2 * readyPadding) at the bottom of VStack(16).padding(16).
    static func openButtonFrame(in size: CGSize, language: String = BannerMetrics.language) -> CGRect {
        readyButtonFrames(in: size, hasShowInFinder: false, language: language).open
    }

    static func readyButtonFrames(in size: CGSize, hasShowInFinder: Bool = true,
                                  language: String = BannerMetrics.language) -> (showInFinder: CGRect?, open: CGRect) {
        let b = openButtonSize(language: language)
        let innerW = max(size.width - 2 * readyPadding, 0)
        let y = size.height - readyPadding - b.height
        guard hasShowInFinder else {
            return (nil, CGRect(x: readyPadding, y: y, width: innerW, height: b.height))
        }
        let half = max((innerW - readyButtonSpacing) / 2, 0)
        let showRect = CGRect(x: readyPadding, y: y, width: half, height: b.height)
        let openRect = CGRect(x: readyPadding + half + readyButtonSpacing, y: y, width: half, height: b.height)
        return (showRect, openRect)
    }

    /// Heights follow the content (27.3 sets no fixed height, 21.2): measured, width fixed at 274.
    @MainActor static func expandedProgressSize(progress: AirDropProgress, subtitle: String?, obstruction: CGRect = .zero) -> CGSize {
        NSHostingView(rootView: AirDropExpandedProgress(progress: progress, subtitle: subtitle, obstruction: obstruction)).fittingSize
    }
    @MainActor static func expandedReadyForOpenSize(title: String, subtitle: String, hasShowInFinder: Bool = false) -> CGSize {
        NSHostingView(rootView: AirDropExpandedReadyForOpen(
            title: title, subtitle: subtitle,
            onShowInFinder: hasShowInFinder ? {} : nil, onOpen: {}
        )).fittingSize
    }
}

enum AirDropClickAction: Equatable { case expand, collapse, cancel, none }

/// Compact trailing has no cancel Button in 27.3 (0x1000a0164) and HIG specifies tapping compact expands;
/// only expanded AirDropSystemApertureProgress wraps Button(action: cancel) (0x10009fe2c).
func airDropClickAction(expanded: Bool, onExpandedRing: Bool, allowsExpansion: Bool, allowsCancel: Bool) -> AirDropClickAction {
    if !expanded { return allowsExpansion ? .expand : .none }
    if onExpandedRing { return allowsCancel ? .cancel : .none }
    return .collapse
}

private enum AirDropObstructionTopID: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
}
private enum AirDropObstructionBottomID: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.bottom] }
}
private extension VerticalAlignment {
    static let airDropObstructionTop = VerticalAlignment(AirDropObstructionTopID.self)
    static let airDropObstructionBottom = VerticalAlignment(AirDropObstructionBottomID.self)
}

/// LowersBelowObstructionLayout (AirDropUI 0x100047200..0x100047910): shifts the child down so its explicit
/// text-row alignment guide (firstTextBaseline - clearance, 0x100048fe0) clears obstructionMaxY.
private struct AirDropLowersBelowObstructionLayout: Layout {
    var obstructionMaxY: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let dims = subview.dimensions(in: proposal)
        let shift: CGFloat
        if obstructionMaxY > 0, let top = dims[explicit: .airDropObstructionTop] {
            shift = max(obstructionMaxY - top, 0)
        } else {
            shift = 0
        }
        let bottom = dims[explicit: .airDropObstructionBottom] ?? dims.height
        let bottomOverflow = max(bottom - dims.height, 0)
        return CGSize(width: dims.width, height: dims.height + shift + min(bottomOverflow, shift))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let dims = subview.dimensions(in: proposal)
        let shift: CGFloat
        if obstructionMaxY > 0, let top = dims[explicit: .airDropObstructionTop] {
            shift = max(obstructionMaxY - top, 0)
        } else {
            shift = 0
        }
        subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + shift), anchor: .topLeading, proposal: proposal)
    }
}

private func rgb(_ c: (Double, Double, Double), _ o: Double = 1) -> Color { Color(.sRGB, red: c.0, green: c.1, blue: c.2, opacity: o) }

/// AirDrop minimal (split primary or adjunct): the compact leading icon, no progress ring (see minimalSize) [V].
typealias AirDropMinimal = AirDropCompactLeading

struct AirDropCompactLeading: View {
    var body: some View {
        symbolImage(AirDropMetrics.symbol, pointSize: AirDropMetrics.iconSize)
            .resizable()
            .foregroundStyle(rgb(AirDropMetrics.iconRGB))
            .frame(width: AirDropMetrics.iconSize, height: AirDropMetrics.iconSize)
            .padding(.horizontal, AirDropMetrics.padding)
    }
}

/// The airdrop-progress package: track, fill (clockwise from 12 o'clock [I]) and, when done, the check. `expanded`
/// selects the zoom states (thinner ring, stop square while in flight) instead of compact.
struct AirDropRing: View {
    var progress: AirDropProgress
    var size: CGFloat = AirDropMetrics.ringSize
    var expanded = false
    private typealias M = AirDropMetrics
    var body: some View {
        let s = size, done = M.isDone(progress)
        let line = s * (expanded ? M.zoomLineRatio(done: done) : M.lineRatio(done: done))
        let fill = 1 - M.strokeStart(progress.fraction)
        ZStack {
            Circle().stroke(rgb(M.trackRGB), lineWidth: line)
            Circle().trim(from: 0, to: fill)
                .stroke(rgb(M.fillRGB(done: done)), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: s * M.diameterRatio, height: s * M.diameterRatio)
        .frame(width: s, height: s)
        .animation(M.stateSpring, value: done)
        .overlay {
            // check: strokeEnd 0 -> 1, blur -> 0, blue -> white, line 25.4 -> final on stateSpring; scale on checkSpring.
            let doneLine = expanded ? M.zoomCheckLineRatio : M.checkLineRatio
            Path { p in
                let q = M.checkPoints.map { CGPoint(x: $0.x * s, y: $0.y * s) }
                p.move(to: q[0]); p.addLine(to: q[1])
                p.addCurve(to: q[3], control1: q[1], control2: q[2])
                p.addCurve(to: q[5], control1: q[4], control2: q[5])
            }
            .trim(from: 0, to: done ? 1 : 0)
            .stroke(done ? Color(.sRGB, white: M.checkWhite) : rgb(M.checkBlueRGB),
                    style: StrokeStyle(lineWidth: s * (done ? doneLine : M.checkStartLineRatio), lineCap: .round))
            .blur(radius: done ? 0 : s * M.checkBlurRatio)
            .animation(M.stateSpring, value: done)
            .scaleEffect(done ? 1 : M.checkStartScale, anchor: M.checkAnchor)
            .animation(M.checkSpring, value: done)
            if expanded {
                RoundedRectangle(cornerRadius: s * M.stopCornerRatio, style: .continuous)
                    .fill(rgb(M.stopRGB))
                    .frame(width: s * M.stopSideRatio, height: s * M.stopSideRatio)
                    .blur(radius: done ? s * M.stopBlurRatio : 0)
                    .opacity(done ? 0 : 1)
                    .animation(M.stateSpring, value: done)
            }
        }
    }
}

/// AirDropSystemApertureProgress: ring plus the count. 27.3 wraps it in Button(action: cancel) with PlainButtonStyle
/// [V]; here the Button exists only when the owner passes onCancel. The press look (PressActionsModifier) [?].
private struct AirDropProgressIcon: View {
    var progress: AirDropProgress
    var size: CGFloat
    var expanded: Bool
    var onCancel: (() -> Void)?
    var body: some View {
        if let onCancel { Button(action: onCancel) { icon }.buttonStyle(.plain) } else { icon }
    }
    private var icon: some View {
        AirDropRing(progress: progress, size: size, expanded: expanded)
            .overlay {
                if AirDropMetrics.showsCount(progress) {
                    Text(AirDropMetrics.countText(progress.itemCount))
                        .font(.title2)
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .frame(width: size * 0.6, height: size * 0.6)
                }
            }
    }
}

/// Compact trailing AirDropSystemApertureProgress (expanded == false, 0x1000a0164): passive ring + count, no Button.
struct AirDropCompactTrailing: View {
    var progress: AirDropProgress
    var body: some View {
        AirDropProgressIcon(progress: progress, size: AirDropMetrics.ringSize, expanded: false, onCancel: nil)
            .padding(.horizontal, AirDropMetrics.padding)
    }
}

/// AirDropDescriptionView (0x1000357c4): title in the given font, `.primary`; the subtitle at 50 % [I opacity].
/// Title gets 3 pt vertical padding when there is no subtitle [I condition]; lineHeight (tight / variable) not set [?].
/// Title: environment(\.lineLimit, 1) + truncationMode(.tail) (0x100033eac, 0x100033fbc) [V]. Subtitle line limit from
/// LineConfiguration: 2 in the ProgressView, none for the ReadyForOpen sender line (21.2.3) [V].
private struct AirDropDescription: View {
    var title: String
    var titleFont: Font
    var subtitle: String?
    var subtitleFont: Font
    var subtitleLineLimit: Int?
    var clearsObstruction = false
    @ScaledMetric(relativeTo: .subheadline) private var baselineClearance = AirDropMetrics.progressObstructionClearance
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(titleFont)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)
                .modifier(ObstructionClearingTitleGuide(enabled: clearsObstruction, clearance: baselineClearance))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, subtitle == nil ? 3 : 0)
            if let subtitle {
                Text(subtitle)
                    .font(subtitleFont)
                    .lineLimit(subtitleLineLimit)
                    .foregroundStyle(.primary.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct ObstructionClearingTitleGuide: ViewModifier {
    var enabled: Bool
    var clearance: CGFloat
    func body(content: Content) -> some View {
        if enabled {
            content.alignmentGuide(.airDropObstructionTop) { $0[.firstTextBaseline] - clearance }
        } else {
            content
        }
    }
}

/// AirDropProgressView hosted in the island (21.2.1): "AirDrop" in callout bold tight, the progress line in subheadline
/// tight, the 38 pt ring in the zoom states, lowered below the camera obstruction via LowersBelowObstructionLayout.
struct AirDropExpandedProgress: View {
    var progress: AirDropProgress
    var subtitle: String?
    /// Tapping the expanded ring (stop square while in flight) cancels in 27.3 (0x10009fe2c); nil keeps it passive.
    var onCancel: (() -> Void)? = nil
    var obstruction: CGRect = .zero
    private typealias M = AirDropMetrics
    var body: some View {
        AirDropLowersBelowObstructionLayout(obstructionMaxY: obstruction.maxY) {
            HStack(alignment: .center, spacing: M.progressSpacing) {
                AirDropDescription(title: M.progressTitle, titleFont: .callout.leading(.tight).bold(),
                                   subtitle: subtitle, subtitleFont: .subheadline.leading(.tight), subtitleLineLimit: 2,
                                   clearsObstruction: true)
                AirDropProgressIcon(progress: progress, size: M.expandedRingSize, expanded: true, onCancel: onCancel)
            }
            .padding(M.progressInsets)
            .alignmentGuide(.airDropObstructionBottom) { $0[.bottom] }
            .frame(minHeight: M.progressMinHeight)
        }
        .frame(width: M.expandedWidth)
        .environment(\.colorScheme, .dark)
    }
}

/// AirDropModernReadyForOpenView, macOS liveActivitiesUI + isHostedInJindo branch (0x1000497d0..0x10004ca70):
/// VStack(.leading, 16).padding(16) -> HStack(.top, 12) { VStack(.leading, 8) { icon(32x27); description } }
/// -> ViewThatFits(.horizontal) { .fillingFullSize button row; .hugging button row }.
struct AirDropExpandedReadyForOpen: View {
    var title: String
    var subtitle: String
    var onShowInFinder: (() -> Void)? = nil
    var onOpen: () -> Void
    private typealias M = AirDropMetrics
    var body: some View {
        VStack(alignment: .leading, spacing: M.readyOuterSpacing) {
            HStack(alignment: .top, spacing: M.readySpacing) {
                VStack(alignment: .leading, spacing: M.readyContentSpacing) {
                    // The package fits the 32 x 27 frame by its height (0x10003a6a4); sits left of the 59 x 34 sensor.
                    AirDropRing(progress: AirDropProgress(fraction: 1, itemCount: 1, isFinished: true), size: M.readyIconSize.height, expanded: true)
                        .frame(width: M.readyIconSize.width, height: M.readyIconSize.height)
                    AirDropDescription(title: title, titleFont: .headline.leading(.tight), subtitle: subtitle, subtitleFont: .body.leading(.tight), subtitleLineLimit: nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let onShowInFinder {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: M.showInFinderTitle(), sizing: .fillingFullSize, action: onShowInFinder)
                        AirDropOpenButton(title: M.openTitle(), sizing: .fillingFullSize, action: onOpen)
                    }
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: M.showInFinderTitle(), sizing: .fillingScaled, action: onShowInFinder)
                        AirDropOpenButton(title: M.openTitle(), sizing: .fillingScaled, action: onOpen)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: M.openTitle(), sizing: .fillingFullSize, action: onOpen)
                    }
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: M.openTitle(), sizing: .fillingScaled, action: onOpen)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(M.readyPadding)
        .frame(width: M.expandedWidth)
        .environment(\.colorScheme, .dark)
    }
}

enum AirDropButtonSizing { case fillingFullSize, fillingScaled, hugging }

struct AirDropOpenButton: View {
    var title: String
    var sizing: AirDropButtonSizing = .hugging
    var action: () -> Void
    var body: some View { Button(title, action: action).buttonStyle(AirDropOpenButtonStyle(sizing: sizing)) }
}

/// DeviceDiscoveryUI AirDropUIButtonStyle(style: .jindoDefault, labelSizing:) on macOS (21.2.5), modifiers in
/// the 27.3 order: FontStyleModifier, LabelSizingModifier, BackgroundStyleModifier, foregroundColor, Capsule clip.
private struct AirDropOpenButtonStyle: ButtonStyle {
    var sizing: AirDropButtonSizing
    private typealias M = AirDropMetrics
    func makeBody(configuration: Configuration) -> some View {
        let o = configuration.isPressed ? M.openButtonPressedOpacity : 1
        sizedLabel(configuration.label.font(.body))
            .background(Color(.sRGB, red: M.openButtonGray, green: M.openButtonGray, blue: M.openButtonGray).opacity(o))
            .foregroundColor(Color(.sRGB, red: 1, green: 1, blue: 1).opacity(o))
            .clipShape(Capsule(style: .continuous))
    }
    @ViewBuilder private func sizedLabel<V: View>(_ label: V) -> some View {
        switch sizing {
        case .fillingFullSize:
            HStack { Spacer(); label.fixedSize(); Spacer() }
                .padding(M.openButtonFillPadding)
        case .fillingScaled:
            label
                .lineLimit(1)
                .minimumScaleFactor(M.openButtonMinScale)
                .padding(M.openButtonFillPadding)
                .frame(maxWidth: .infinity)
        case .hugging:
            label
                .lineLimit(1)
                .minimumScaleFactor(M.openButtonMinScale)
                .padding(M.openButtonInsets)
        }
    }
}
