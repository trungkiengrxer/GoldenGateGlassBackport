// AirDrop compact island views from 27.3 AirDropUI (IntegratedViewGroup_V1 at 0x100089970). The progress ring is the
// airdrop-progress.ca package redrawn in SwiftUI (the package is not on 26.6 and is not copied).
// Values and addresses: docs/RE-27-BEHAVIOR.md section 21. [V] read from the binary, [I] inferred, [?] unknown.
import AppKit
import Combine
import CoreText
import SwiftUI

enum AirDropRingState: Equatable {
    case compact
    case compactSaving
    case compactDone
    case zoom
    case zoomSaving
    case zoomPress
    case zoomDone
}

enum AirDropReadyButton: Equatable {
    case showInFinder
    case open
}

enum AirDropAskButton: Equatable {
    case decline
    case accept(Int)
}

final class AirDropInteractionModel: ObservableObject {
    @Published var pressedRingIndex: Int?
    @Published var pressedReadyButton: AirDropReadyButton?
    @Published var pressedAskButton: AirDropAskButton?

    init(
        pressedRingIndex: Int? = nil,
        pressedReadyButton: AirDropReadyButton? = nil,
        pressedAskButton: AirDropAskButton? = nil
    ) {
        self.pressedRingIndex = pressedRingIndex
        self.pressedReadyButton = pressedReadyButton
        self.pressedAskButton = pressedAskButton
    }

    func reset() {
        pressedRingIndex = nil
        pressedReadyButton = nil
        pressedAskButton = nil
    }
}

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
    /// Maps progress + presentation + press state to 27.3 airdrop-progress.ca Mica states (0x1000a128c) [V].
    static func ringState(for p: AirDropProgress, expanded: Bool, isPressed: Bool = false) -> AirDropRingState {
        if p.isSaving && !p.isFinished {
            return expanded ? .zoomSaving : .compactSaving
        }
        if isDone(p) {
            return expanded ? .zoomDone : .compactDone
        }
        if expanded && isPressed {
            return .zoomPress
        }
        return expanded ? .zoom : .compact
    }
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
    /// zoom-press (airdrop-progress.ca/main.caml) [V]: progress layer scale 2.596 -> 2.186 (opacity 0.5);
    /// stop button scale 1.05 -> 0.75 (opacity 0.357).
    static let zoomProgressBaseScale: CGFloat = 2.596
    static let zoomPressProgressScale: CGFloat = 2.186
    static let zoomPressProgressRelativeScale: CGFloat = zoomPressProgressScale / zoomProgressBaseScale
    static let zoomPressProgressOpacity: Double = 0.5
    static let zoomStopBaseScale: CGFloat = 1.05
    static let zoomPressStopScale: CGFloat = 0.75
    static let zoomPressStopRelativeScale: CGFloat = zoomPressStopScale / zoomStopBaseScale
    static let zoomPressStopOpacity: Double = 0.357
    /// Saving spinner arc fraction for compact-saving / zoom-saving [I].
    static let savingArcFraction: Double = 0.28

    // MARK: Count overlay (AirDropSystemApertureProgress body 0x10009fb88) [V]

    /// count >= 2 (0x1000a035c) with no state check, so 27.3 keeps the number over the compact-done check mark [V].
    /// 27.3 counts the transfers of the banner session (array count set at 0x10000cbfc) [I element type].
    static func showsCount(_ p: AirDropProgress) -> Bool { p.itemCount >= 2 }
    /// NSNumberFormatter (style [?]).
    static func countText(_ n: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: n), number: .none) }
    static let countFrame = ringSize * 0.6   // 0x1000a0528

    // MARK: Expanded rows (RE-27-BEHAVIOR 21.2.1 - 21.2.4)

    /// 0x1000891b8: 274 unless a single transfer failed (234) [V].
    static let expandedWidth: CGFloat = 274
    static let cancelledFailedWidth: CGFloat = 234
    /// Retention window for terminal .cancelled / .failed / .declined card before auto-dismiss [I].
    static let cancelledFailedDuration: TimeInterval = 2.5
    static let dividerHeight: CGFloat = 1
    static let dividerHorizontalPadding: CGFloat = 16

    static func terminalTitle(_ state: AirDropTerminalState, language: String = BannerMetrics.language) -> String {
        let vi = language.hasPrefix("vi")
        switch state {
        case .cancelled: return vi ? "Đã hủy" : "Cancelled"
        case .failed:    return vi ? "Thất bại" : "Failed"
        case .declined:  return vi ? "Đã từ chối" : "Declined"
        }
    }

    /// zoom (expanded, in flight): line 13.1, zoom-done 7.7, times 0.366, over 50 (main.caml) [V numbers, I conversion].
    static func zoomLineRatio(done: Bool) -> Double { (done ? 7.7 : 13.1) * 0.366036 / 50 }
    static let zoomCheckLineRatio = 26 * 0.175 * 2.405 / 3 / 50
    /// `stop button` 48 x 48, corner 13 continuous, scale 1.05, in the 150 layer scaled 1/3; colour (0.04465, 0.6083, 1.002).
    static let stopSideRatio = 48 * 1.05 / 3 / 50
    static let stopCornerRatio = 13 * 1.05 / 3 / 50
    static let stopRGB = (0.04465, 0.6083, 1.002)

    /// AirDropProgressView in the island on macOS (isHostedInJindo): HStack spacing 8 (0x100036178), padding
    /// EdgeInsets(11, 16, 11, 11) (0x1000360e8), frame(minHeight: 60) (0x100038330), ring 38 (0x100036818),
    /// wrapped in LowersBelowObstructionLayout (0x100047200..0x100047910) clearing ObstructionClearingSubtitleTop
    /// (0x1000361d8) via CTLineGetBoundsWithOptions(.useGlyphPathBounds).maxY (0x100047b8c..0x100048fe0) [V].
    static let progressInsets = EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 11)
    /// AirDropCancelledFailedView in the island on macOS (0x1000a37fc..0x1000a3808): EdgeInsets(11, 16, 11, 16) [V].
    static let cancelledFailedInsets = EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16)
    static let progressSpacing: CGFloat = 8
    static let progressMinHeight: CGFloat = 60
    static let expandedRingSize: CGFloat = 38
    static let progressTitle = "AirDrop"   // String(localized: "AIRDROP"), same in en and vi

    /// Exact glyph-path ink height above baseline for obstruction clearing (AirDropUI 0x100047b8c..0x10004808c) [V].
    /// Returns nil when CGRectIsEmpty(bounds) (e.g. empty or whitespace-only text).
    static func glyphTopOffset(text: String, font: NSFont) -> CGFloat? {
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attributed)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return CGRectIsEmpty(bounds) ? nil : bounds.maxY
    }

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
    static let readyPreviewSize: CGFloat = 70          // AirDropUI 0x10004b978..0x10004bb00 [V]
    static let readyPreviewCornerRadius: CGFloat = 11  // AirDropUI 0x10000604c..0x1000060a0 [V]
    static let readyForOpenDuration = 7.0
    static let sendCompletedDuration = 1.5

    /// AirDropUIOpenButtonTitle, SHOW_IN_FINDER_BUTTON_TITLE, AirDropUIAcceptButtonTitle & Decline (27.3 AirDropUI) [V].
    static func openTitle(language: String = BannerMetrics.language) -> String { language.hasPrefix("vi") ? "Mở" : "Open" }
    static func showInFinderTitle(language: String = BannerMetrics.language) -> String {
        language.hasPrefix("vi") ? "Hiển thị trong Finder" : "Show in Finder"
    }
    static func acceptTitle(language: String = BannerMetrics.language) -> String {
        language.hasPrefix("vi") ? "Chấp nhận" : "Accept"
    }
    static func declineTitle(language: String = BannerMetrics.language) -> String {
        language.hasPrefix("vi") ? "Từ chối" : "Decline"
    }
    static let maxAskAcceptChoices = 4

    /// DeviceDiscoveryUI AirDropUIButtonStyle(.jindoDefault, .fillingFullSize | .hugging) on macOS (21.2.5) [V]:
    /// .font(.body) (0x222b38a24), .fillingFullSize: HStack { Spacer(); label.fixedSize(); Spacer() }.padding(10)
    /// (0x222b37b9c..0x222b37bd8), .hugging: lineLimit 1 + minimumScaleFactor 0.7 + padding (10, 16, 10, 16)
    /// (0x222b37de0, 0x222b44820), Capsule(.continuous) sRGB gray 0.302 (0x222b36c04), white label, pressed 0.8 (0x222b37050).
    static let openButtonInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
    static let openButtonFillPadding: CGFloat = 10
    /// HStack { Spacer(); label.fixedSize(); Spacer() }.padding(10) adds 2*10 padding + 2*8 default HStack spacing = 36 pt.
    static let openButtonFillOverhead: CGFloat = 2 * openButtonFillPadding + 16
    static let openButtonMinScale: CGFloat = 0.7
    static let openButtonGray = 0.302
    static let openButtonPressedOpacity = 0.8
    static var openButtonFont: NSFont { .preferredFont(forTextStyle: .body) }
    static func buttonLabelSize(_ title: String) -> CGSize {
        let t = (title as NSString).size(withAttributes: [.font: openButtonFont])
        return CGSize(width: ceil(t.width), height: ceil(t.height))
    }
    /// Natural hugging button size at 1x (label rounded up to whole points plus hugging padding).
    static func buttonSize(title: String) -> CGSize {
        let t = buttonLabelSize(title)
        return CGSize(width: t.width + openButtonInsets.leading + openButtonInsets.trailing,
                      height: t.height + openButtonInsets.top + openButtonInsets.bottom)
    }
    static func openButtonSize(language: String = BannerMetrics.language) -> CGSize {
        buttonSize(title: openTitle(language: language))
    }
    /// Cancel hit rect, top-left origin. Only expanded AirDropSystemApertureProgress wraps Button(action: cancel)
    /// (0x10009fe2c); compact trailing (0x1000a0164) has no Button. When LowersBelowObstructionLayout lowers the
    /// content row by shift = max(size.height - contentHeight, 0), the 38 pt ring moves down by the same shift.
    static func expandedRingFrame(in size: CGSize, contentHeight: CGFloat? = nil,
                                  isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> CGRect {
        let baseHeight = contentHeight ?? size.height
        let shift = max(size.height - baseHeight, 0)
        let x = isRTL ? progressInsets.trailing : size.width - progressInsets.trailing - expandedRingSize
        return CGRect(x: x, y: shift + (baseHeight - expandedRingSize) / 2,
                      width: expandedRingSize, height: expandedRingSize)
    }

    /// Per-row cancel ring hit rects for multi-transfer stacked rows (0x10008a650..0x10008b640), top-left origin.
    static func expandedRingFrames(in size: CGSize, rowCount: Int, contentHeight: CGFloat? = nil,
                                   isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> [CGRect] {
        guard rowCount > 0 else { return [] }
        if rowCount == 1 {
            return [expandedRingFrame(in: size, contentHeight: contentHeight, isRTL: isRTL)]
        }
        let baseHeight = contentHeight ?? size.height
        let shift = max(size.height - baseHeight, 0)
        let totalDividerHeight = CGFloat(rowCount - 1) * dividerHeight
        let rowHeight = max((baseHeight - totalDividerHeight) / CGFloat(rowCount), 0)
        let x = isRTL ? progressInsets.trailing : size.width - progressInsets.trailing - expandedRingSize
        return (0..<rowCount).map { i in
            let rowMinY = shift + CGFloat(i) * (rowHeight + dividerHeight)
            return CGRect(x: x, y: rowMinY + (rowHeight - expandedRingSize) / 2,
                          width: expandedRingSize, height: expandedRingSize)
        }
    }

    /// Returns the row index whose cancel ring contains `point`, or nil when outside all rings.
    static func expandedRingIndex(at point: CGPoint, in size: CGSize, rowCount: Int, contentHeight: CGFloat? = nil,
                                  isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> Int? {
        expandedRingFrames(in: size, rowCount: rowCount, contentHeight: contentHeight, isRTL: isRTL)
            .firstIndex { $0.contains(point) }
    }

    /// Bottom action button rects, top-left origin. In 27.3 Jindo ReadyForOpen, ViewThatFits(.horizontal) prefers
    /// .fillingFullSize spanning the inner width (size.width - 2 * readyPadding) and falls back to .hugging when
    /// ideal filling widths overflow innerW (0x100052cc4, 0x100053438).
    static func openButtonFrame(in size: CGSize, language: String = BannerMetrics.language,
                                isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> CGRect {
        readyButtonFrames(in: size, hasShowInFinder: false, language: language, isRTL: isRTL).open
    }

    static func readyButtonFrames(in size: CGSize, hasShowInFinder: Bool = true,
                                  language: String = BannerMetrics.language,
                                  isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft),
                                  showInFinderTitle customShowTitle: String? = nil,
                                  openTitle customOpenTitle: String? = nil) -> (showInFinder: CGRect?, open: CGRect) {
        let openText = customOpenTitle ?? openTitle(language: language)
        let openLabel = buttonLabelSize(openText)
        let h = openLabel.height + openButtonInsets.top + openButtonInsets.bottom
        let innerW = max(size.width - 2 * readyPadding, 0)
        let y = size.height - readyPadding - h
        guard hasShowInFinder else {
            let fOpen = openLabel.width + openButtonFillOverhead
            let w = fOpen <= innerW ? innerW : min(openLabel.width + openButtonInsets.leading + openButtonInsets.trailing, innerW)
            var rect = CGRect(x: readyPadding, y: y, width: w, height: h)
            if isRTL { rect.origin.x = size.width - rect.maxX }
            return (nil, rect)
        }
        let showText = customShowTitle ?? showInFinderTitle(language: language)
        let showLabel = buttonLabelSize(showText)
        let available = max(innerW - readyButtonSpacing, 0)
        let fShow = showLabel.width + openButtonFillOverhead
        let fOpen = openLabel.width + openButtonFillOverhead
        let showW: CGFloat
        let openW: CGFloat
        if fShow + fOpen <= available {
            // ViewThatFits picks .fillingFullSize: HStack distributes equally unless one button's minimum exceeds half.
            let half = available / 2
            if fShow > half {
                showW = fShow
                openW = max(available - fShow, 0)
            } else if fOpen > half {
                openW = fOpen
                showW = max(available - fOpen, 0)
            } else {
                showW = half
                openW = max(available - half, 0)
            }
        } else {
            // ViewThatFits falls back to .hugging: measure real hugging button widths.
            let hShow = showLabel.width + openButtonInsets.leading + openButtonInsets.trailing
            let hOpen = openLabel.width + openButtonInsets.leading + openButtonInsets.trailing
            if hShow + hOpen <= available {
                showW = hShow
                openW = hOpen
            } else if hOpen <= available / 2 {
                openW = hOpen
                showW = max(available - openW, 0)
            } else if hShow <= available / 2 {
                showW = hShow
                openW = max(available - showW, 0)
            } else {
                let total = max(hShow + hOpen, 1)
                showW = available * (hShow / total)
                openW = max(available - showW, 0)
            }
        }
        var showRect = CGRect(x: readyPadding, y: y, width: showW, height: h)
        var openRect = CGRect(x: readyPadding + showW + readyButtonSpacing, y: y, width: openW, height: h)
        if isRTL {
            showRect.origin.x = size.width - showRect.maxX
            openRect.origin.x = size.width - openRect.maxX
        }
        return (showRect, openRect)
    }

    /// Ask Request button hit rects (Decline + primary Accept on row 0; secondary Composite choices stacked below), top-left origin.
    static func askButtonFrames(
        in size: CGSize,
        declineTitle customDeclineTitle: String? = nil,
        acceptTitles: [String],
        language: String = BannerMetrics.language,
        isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)
    ) -> (decline: CGRect, accepts: [CGRect]) {
        let declineText = customDeclineTitle ?? declineTitle(language: language)
        let visibleAccepts = acceptTitles.isEmpty
            ? [acceptTitle(language: language)]
            : Array(acceptTitles.prefix(maxAskAcceptChoices))
        let rowCount = visibleAccepts.count
        let row0 = readyButtonFrames(
            in: size,
            hasShowInFinder: true,
            language: language,
            isRTL: isRTL,
            showInFinderTitle: declineText,
            openTitle: visibleAccepts[0]
        )
        let h = row0.open.height
        let stackHeight = CGFloat(rowCount) * h + CGFloat(max(rowCount - 1, 0)) * readyButtonSpacing
        let y0 = size.height - readyPadding - stackHeight
        var declineRect = row0.showInFinder ?? CGRect(x: readyPadding, y: y0, width: 0, height: h)
        declineRect.origin.y = y0
        var primaryAcceptRect = row0.open
        primaryAcceptRect.origin.y = y0
        var acceptRects: [CGRect] = [primaryAcceptRect]
        if rowCount > 1 {
            for idx in 1..<rowCount {
                var rect = readyButtonFrames(
                    in: size,
                    hasShowInFinder: false,
                    language: language,
                    isRTL: isRTL,
                    openTitle: visibleAccepts[idx]
                ).open
                rect.origin.y = y0 + CGFloat(idx) * (h + readyButtonSpacing)
                acceptRects.append(rect)
            }
        }
        return (declineRect, acceptRects)
    }

    static func askButton(
        at point: CGPoint,
        in size: CGSize,
        declineTitle: String? = nil,
        acceptTitles: [String],
        language: String = BannerMetrics.language,
        isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)
    ) -> AirDropAskButton? {
        let frames = askButtonFrames(
            in: size,
            declineTitle: declineTitle,
            acceptTitles: acceptTitles,
            language: language,
            isRTL: isRTL
        )
        if frames.decline.contains(point) { return .decline }
        if let idx = frames.accepts.firstIndex(where: { $0.contains(point) }) { return .accept(idx) }
        return nil
    }

    /// Heights follow the content (27.3 sets no fixed height, 21.2): measured, width fixed at 274 (or 234 for single failed).
    @MainActor static func expandedProgressSize(progress: AirDropProgress, subtitle: String?, obstruction: CGRect = .zero,
                                                language: String = BannerMetrics.language) -> CGSize {
        NSHostingView(rootView: AirDropExpandedProgress(
            progress: progress, subtitle: subtitle, obstruction: obstruction, language: language
        )).fittingSize
    }
    @MainActor static func cancelledFailedSize(terminalState: AirDropTerminalState, subtitle: String? = nil,
                                               obstruction: CGRect = .zero,
                                               language: String = BannerMetrics.language) -> CGSize {
        NSHostingView(rootView: AirDropCancelledFailedView(
            terminalState: terminalState, subtitle: subtitle, obstruction: obstruction, language: language
        )).fittingSize
    }
    @MainActor static func expandedReadyForOpenSize(title: String, subtitle: String, hasShowInFinder: Bool = false,
                                                    previewImage: NSImage? = nil, isLocked: Bool = false,
                                                    language: String = BannerMetrics.language,
                                                    showInFinderTitle: String? = nil,
                                                    openTitle: String? = nil) -> CGSize {
        NSHostingView(rootView: AirDropExpandedReadyForOpen(
            title: title, subtitle: subtitle,
            previewImage: previewImage, isLocked: isLocked,
            language: language,
            showInFinderTitle: showInFinderTitle,
            openTitle: openTitle,
            onShowInFinder: hasShowInFinder ? {} : nil, onOpen: {}
        )).fittingSize
    }
    @MainActor static func askRequestSize(
        request: AirDropAskRequest,
        previewImage: NSImage? = nil,
        senderIcon: NSImage? = nil,
        isLocked: Bool = false,
        language: String = BannerMetrics.language
    ) -> CGSize {
        NSHostingView(rootView: AirDropAskRequestView(
            request: request,
            previewImage: previewImage,
            senderIcon: senderIcon,
            isLocked: isLocked,
            language: language,
            onDecline: {},
            onAccept: { _ in }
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

enum ObstructionClearingRow: Equatable {
    case title
    case subtitle

    fileprivate var alignment: VerticalAlignment {
        switch self {
        case .title: return .airDropObstructionTitleTop
        case .subtitle: return .airDropObstructionSubtitleTop
        }
    }
}

private enum AirDropObstructionTitleTopID: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
}
private enum AirDropObstructionSubtitleTopID: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
}
private enum AirDropObstructionBottomID: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.bottom] }
}
private extension VerticalAlignment {
    static let airDropObstructionTitleTop = VerticalAlignment(AirDropObstructionTitleTopID.self)
    static let airDropObstructionSubtitleTop = VerticalAlignment(AirDropObstructionSubtitleTopID.self)
    static let airDropObstructionBottom = VerticalAlignment(AirDropObstructionBottomID.self)
}

/// LowersBelowObstructionLayout (AirDropUI 0x100047200..0x100047910): shifts the child down so its explicit
/// text-row alignment guide (ObstructionClearingTitleTop or ObstructionClearingSubtitleTop,
/// firstTextBaseline - glyphBounds.maxY at 0x100048fe0) clears obstructionMaxY.
private struct AirDropLowersBelowObstructionLayout: Layout {
    var obstructionMaxY: CGFloat
    var clearingRow: ObstructionClearingRow
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let dims = subview.dimensions(in: proposal)
        let shift = verticalShift(for: dims)
        let bottom = dims[explicit: .airDropObstructionBottom] ?? dims.height
        let bottomOverflow = max(bottom - dims.height, 0)
        return CGSize(width: dims.width, height: dims.height + shift + min(bottomOverflow, shift))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let dims = subview.dimensions(in: proposal)
        let shift = verticalShift(for: dims)
        subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + shift), anchor: .topLeading, proposal: proposal)
    }
    private func verticalShift(for dims: ViewDimensions) -> CGFloat {
        guard obstructionMaxY > 0, let top = dims[explicit: clearingRow.alignment] else { return 0 }
        return max(obstructionMaxY - top, 0)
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

/// The airdrop-progress package: track, fill (clockwise from 12 o'clock [I]), saving spinner, and when done, the check.
/// `expanded` selects the zoom states (thinner ring, stop square while in flight, zoom-press when pressed) instead of compact.
struct AirDropRing: View {
    var progress: AirDropProgress
    var size: CGFloat = AirDropMetrics.ringSize
    var expanded = false
    var isPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var savingRotation: Double = 0
    private typealias M = AirDropMetrics
    var body: some View {
        let s = size
        let state = M.ringState(for: progress, expanded: expanded, isPressed: isPressed)
        let done = (state == .compactDone || state == .zoomDone)
        let saving = (state == .compactSaving || state == .zoomSaving)
        let pressed = (state == .zoomPress)
        let line = s * (expanded ? M.zoomLineRatio(done: done) : M.lineRatio(done: done))
        let fill = saving ? M.savingArcFraction : (1 - M.strokeStart(progress.fraction))
        ZStack {
            Circle().stroke(rgb(M.trackRGB), lineWidth: line)
            Circle().trim(from: 0, to: fill)
                .stroke(rgb(M.fillRGB(done: done)), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                .rotationEffect(.degrees(saving ? (savingRotation - 90) : -90))
        }
        .frame(width: s * M.diameterRatio, height: s * M.diameterRatio)
        .scaleEffect(pressed ? M.zoomPressProgressRelativeScale : 1)
        .opacity(pressed ? M.zoomPressProgressOpacity : 1)
        .frame(width: s, height: s)
        .animation(M.stateSpring, value: state)
        .onAppear { startSavingSpinIfNeeded(saving: saving) }
        .onChange(of: saving) { _, isSaving in startSavingSpinIfNeeded(saving: isSaving) }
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
                    .scaleEffect(pressed ? M.zoomPressStopRelativeScale : 1)
                    .blur(radius: done ? s * M.stopBlurRatio : 0)
                    .opacity((done || saving) ? 0 : (pressed ? M.zoomPressStopOpacity : 1))
                    .animation(M.stateSpring, value: state)
            }
        }
    }

    private func startSavingSpinIfNeeded(saving: Bool) {
        guard saving, !reduceMotion else {
            savingRotation = 0
            return
        }
        savingRotation = 0
        withAnimation(.linear(duration: 1.0).repeatForever(autoreverses: false)) {
            savingRotation = 360
        }
    }
}

/// AirDropSystemApertureProgress: ring plus the count. 27.3 wraps it in Button(action: cancel) with PlainButtonStyle
/// [V]; here the Button exists only when the owner passes onCancel.
private struct AirDropProgressIcon: View {
    var progress: AirDropProgress
    var size: CGFloat
    var expanded: Bool
    var isPressed: Bool = false
    var onCancel: (() -> Void)?
    var body: some View {
        if let onCancel { Button(action: onCancel) { icon }.buttonStyle(.plain) } else { icon }
    }
    private var icon: some View {
        AirDropRing(progress: progress, size: size, expanded: expanded, isPressed: isPressed)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(titleFont)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)
                .modifier(ObstructionClearingTextRowModifier(enabled: clearsObstruction, row: .title, text: title, font: titleFont))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, subtitle == nil ? 3 : 0)
            if let subtitle {
                Text(subtitle)
                    .font(subtitleFont)
                    .lineLimit(subtitleLineLimit)
                    .foregroundStyle(.primary.opacity(0.5))
                    .modifier(ObstructionClearingTextRowModifier(enabled: clearsObstruction, row: .subtitle, text: subtitle, font: subtitleFont))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// ObstructionClearingTextRowModifier (AirDropUI 0x100047b8c..0x100048fe0): resolves CTFont, measures
/// CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).maxY, and publishes firstTextBaseline - maxY.
private struct ObstructionClearingTextRowModifier: ViewModifier {
    var enabled: Bool
    var row: ObstructionClearingRow
    var text: String
    var font: Font
    @Environment(\.fontResolutionContext) private var fontResolutionContext

    func body(content: Content) -> some View {
        if enabled,
           let offset = AirDropMetrics.glyphTopOffset(text: text, font: font.resolve(in: fontResolutionContext).ctFont as NSFont) {
            content.alignmentGuide(row.alignment) { $0[.firstTextBaseline] - offset }
        } else {
            content
        }
    }
}

/// AirDropProgressView hosted in the island (21.2.1): "AirDrop" in callout bold tight, the progress line in subheadline
/// tight, the 38 pt ring in the zoom states, lowered below the camera obstruction via LowersBelowObstructionLayout.
/// Concurrent transfers render stacked rows separated by Divider().padding(.horizontal, 16) (0x10008a650..0x10008b640).
struct AirDropExpandedProgress: View {
    var progress: AirDropProgress
    var subtitle: String?
    /// Tapping the expanded ring (stop square while in flight) cancels in 27.3 (0x10009fe2c); nil keeps it passive.
    var onCancel: (() -> Void)? = nil
    var onCancelIndex: ((Int) -> Void)? = nil
    var obstruction: CGRect = .zero
    var language: String = BannerMetrics.language
    @ObservedObject private var interaction: AirDropInteractionModel
    private typealias M = AirDropMetrics

    init(
        progress: AirDropProgress,
        subtitle: String?,
        onCancel: (() -> Void)? = nil,
        onCancelIndex: ((Int) -> Void)? = nil,
        obstruction: CGRect = .zero,
        language: String = BannerMetrics.language,
        interaction: AirDropInteractionModel = AirDropInteractionModel()
    ) {
        self.progress = progress
        self.subtitle = subtitle
        self.onCancel = onCancel
        self.onCancelIndex = onCancelIndex
        self.obstruction = obstruction
        self.language = language
        self._interaction = ObservedObject(wrappedValue: interaction)
    }

    var body: some View {
        AirDropLowersBelowObstructionLayout(obstructionMaxY: obstruction.maxY, clearingRow: .subtitle) {
            if progress.transfers.count > 1 {
                VStack(alignment: .center, spacing: 0) {
                    ForEach(Array(progress.transfers.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Divider().padding(.horizontal, M.dividerHorizontalPadding)
                        }
                        transferRow(
                            progress: AirDropProgress(
                                fraction: row.fraction,
                                itemCount: 1,
                                isFinished: row.isFinished,
                                direction: row.direction,
                                peerName: row.peerName,
                                statusDescription: row.statusDescription,
                                terminalState: row.terminalState,
                                isSaving: row.isSaving
                            ),
                            subtitle: row.terminalState.map { M.terminalTitle($0, language: language) }
                                ?? airDropProgressSubtitle(
                                    direction: row.direction,
                                    peerName: row.peerName,
                                    statusDescription: row.statusDescription,
                                    language: language
                                ),
                            index: index,
                            clearsObstruction: index == 0,
                            cancelAction: onCancelIndex.map { fn in { fn(index) } } ?? onCancel
                        )
                    }
                }
                .alignmentGuide(.airDropObstructionBottom) { $0[.bottom] }
            } else {
                transferRow(
                    progress: progress,
                    subtitle: subtitle,
                    index: 0,
                    clearsObstruction: true,
                    cancelAction: onCancelIndex.map { fn in { fn(0) } } ?? onCancel
                )
                .alignmentGuide(.airDropObstructionBottom) { $0[.bottom] }
            }
        }
        .frame(width: M.expandedWidth)
        .environment(\.colorScheme, .dark)
    }

    private func transferRow(
        progress: AirDropProgress,
        subtitle: String?,
        index: Int,
        clearsObstruction: Bool,
        cancelAction: (() -> Void)?
    ) -> some View {
        HStack(alignment: .center, spacing: M.progressSpacing) {
            AirDropDescription(
                title: M.progressTitle,
                titleFont: .callout.leading(.tight).bold(),
                subtitle: subtitle,
                subtitleFont: .subheadline.leading(.tight),
                subtitleLineLimit: 2,
                clearsObstruction: clearsObstruction
            )
            AirDropProgressIcon(
                progress: progress,
                size: M.expandedRingSize,
                expanded: true,
                isPressed: interaction.pressedRingIndex == index,
                onCancel: cancelAction
            )
        }
        .padding(M.progressInsets)
        .frame(minHeight: M.progressMinHeight)
    }
}

/// AirDropCancelledFailedView hosted in the island (AirDropUI 0x1000a3620, width 234 via 0x1000891b8):
/// HStack(spacing: 8), padding (11, 16, 11, 16) (0x1000a37fc..0x1000a3808), minHeight 60, lowered below camera
/// obstruction via ObstructionClearingTitleTop (0x1000a3834).
struct AirDropCancelledFailedView: View {
    var terminalState: AirDropTerminalState
    var subtitle: String? = nil
    var obstruction: CGRect = .zero
    var language: String = BannerMetrics.language
    private typealias M = AirDropMetrics

    var body: some View {
        AirDropLowersBelowObstructionLayout(obstructionMaxY: obstruction.maxY, clearingRow: .title) {
            HStack(alignment: .center, spacing: M.progressSpacing) {
                AirDropDescription(
                    title: M.progressTitle,
                    titleFont: .callout.leading(.tight).bold(),
                    subtitle: resolvedSubtitle,
                    subtitleFont: .subheadline.leading(.tight),
                    subtitleLineLimit: 2,
                    clearsObstruction: true
                )
                symbolImage(M.symbol, pointSize: M.iconSize)
                    .resizable()
                    .foregroundStyle(Color.white.opacity(0.45))
                    .frame(width: M.iconSize, height: M.iconSize)
                    .frame(width: M.expandedRingSize, height: M.expandedRingSize)
            }
            .padding(M.cancelledFailedInsets)
            .alignmentGuide(.airDropObstructionBottom) { $0[.bottom] }
            .frame(minHeight: M.progressMinHeight)
        }
        .frame(width: M.cancelledFailedWidth)
        .environment(\.colorScheme, .dark)
    }

    private var resolvedSubtitle: String {
        let trimmed = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? M.terminalTitle(terminalState, language: language) : trimmed
    }
}

/// AirDropModernReadyForOpenView, macOS liveActivitiesUI + isHostedInJindo branch (0x1000497d0..0x10004ca70):
/// VStack(.leading, 16).padding(16) -> HStack(.top, 12) { VStack(.leading, 8) { icon(32x27); description }; preview(70x70)? }
/// -> ViewThatFits(.horizontal) { .fillingFullSize button row; .hugging button row }.
struct AirDropExpandedReadyForOpen: View {
    var title: String
    var subtitle: String
    var previewImage: NSImage? = nil
    var isLocked: Bool = false
    var language: String = BannerMetrics.language
    var showInFinderTitle: String? = nil
    var openTitle: String? = nil
    var onShowInFinder: (() -> Void)? = nil
    var onOpen: () -> Void
    @ObservedObject private var interaction: AirDropInteractionModel
    private typealias M = AirDropMetrics

    init(
        title: String,
        subtitle: String,
        previewImage: NSImage? = nil,
        isLocked: Bool = false,
        language: String = BannerMetrics.language,
        showInFinderTitle: String? = nil,
        openTitle: String? = nil,
        interaction: AirDropInteractionModel = AirDropInteractionModel(),
        onShowInFinder: (() -> Void)? = nil,
        onOpen: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.previewImage = previewImage
        self.isLocked = isLocked
        self.language = language
        self.showInFinderTitle = showInFinderTitle
        self.openTitle = openTitle
        self._interaction = ObservedObject(wrappedValue: interaction)
        self.onShowInFinder = onShowInFinder
        self.onOpen = onOpen
    }

    var body: some View {
        let showTitle = showInFinderTitle ?? M.showInFinderTitle(language: language)
        let openText = openTitle ?? M.openTitle(language: language)
        let showPressed = interaction.pressedReadyButton == .showInFinder
        let openPressed = interaction.pressedReadyButton == .open
        VStack(alignment: .leading, spacing: M.readyOuterSpacing) {
            HStack(alignment: .top, spacing: M.readySpacing) {
                VStack(alignment: .leading, spacing: M.readyContentSpacing) {
                    // The package fits the 32 x 27 frame by its height (0x10003a6a4); sits left of the 59 x 34 sensor.
                    AirDropRing(progress: AirDropProgress(fraction: 1, itemCount: 1, isFinished: true), size: M.readyIconSize.height, expanded: true)
                        .frame(width: M.readyIconSize.width, height: M.readyIconSize.height)
                    AirDropDescription(title: title, titleFont: .headline.leading(.tight), subtitle: subtitle, subtitleFont: .body.leading(.tight), subtitleLineLimit: nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !isLocked, let previewImage {
                    Image(nsImage: previewImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: M.readyPreviewSize, height: M.readyPreviewSize)
                        .clipShape(RoundedRectangle(cornerRadius: M.readyPreviewCornerRadius, style: .continuous))
                }
            }
            if let onShowInFinder {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: showTitle, sizing: .fillingFullSize, isExternallyPressed: showPressed, action: onShowInFinder)
                        AirDropOpenButton(title: openText, sizing: .fillingFullSize, isExternallyPressed: openPressed, action: onOpen)
                    }
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: showTitle, sizing: .hugging, isExternallyPressed: showPressed, action: onShowInFinder)
                        AirDropOpenButton(title: openText, sizing: .hugging, isExternallyPressed: openPressed, action: onOpen)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: openText, sizing: .fillingFullSize, isExternallyPressed: openPressed, action: onOpen)
                    }
                    HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                        AirDropOpenButton(title: openText, sizing: .hugging, isExternallyPressed: openPressed, action: onOpen)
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

typealias AirDropReadyView = AirDropExpandedReadyForOpen

/// AirDropAskRequestView hosted in Dynamic Island (27.3 AirDropUI.arm64e 0x10008536c):
/// AirDropSystemApertureIcon + AirDropDescriptionView + AirDropIncomingPreviewImage/senderIcon +
/// full-width Decline (.jindoDefault) and Accept (.jindoAccept) action row (plus stacked Composite choices).
/// Never displays Accept/Decline controls or preview images when `isLocked == true`.
struct AirDropAskRequestView: View {
    var request: AirDropAskRequest
    var previewImage: NSImage? = nil
    var senderIcon: NSImage? = nil
    var isLocked: Bool = false
    var language: String = BannerMetrics.language
    var onDecline: () -> Void
    var onAccept: (Int) -> Void
    @ObservedObject private var interaction: AirDropInteractionModel
    private typealias M = AirDropMetrics

    init(
        request: AirDropAskRequest,
        previewImage: NSImage? = nil,
        senderIcon: NSImage? = nil,
        isLocked: Bool = false,
        language: String = BannerMetrics.language,
        interaction: AirDropInteractionModel = AirDropInteractionModel(),
        onDecline: @escaping () -> Void,
        onAccept: @escaping (Int) -> Void
    ) {
        self.request = request
        self.previewImage = previewImage
        self.senderIcon = senderIcon
        self.isLocked = isLocked
        self.language = language
        self._interaction = ObservedObject(wrappedValue: interaction)
        self.onDecline = onDecline
        self.onAccept = onAccept
    }

    var body: some View {
        let visibleAccepts = Array(request.acceptActions.prefix(M.maxAskAcceptChoices))
        let declineText = request.declineAction.title.isEmpty ? M.declineTitle(language: language) : request.declineAction.title
        let primaryAcceptText = visibleAccepts.first?.title ?? M.acceptTitle(language: language)
        let promptText = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let declinePressed = interaction.pressedAskButton == .decline
        let primaryAcceptPressed = interaction.pressedAskButton == .accept(0)

        VStack(alignment: .leading, spacing: M.readyOuterSpacing) {
            HStack(alignment: .top, spacing: M.readySpacing) {
                VStack(alignment: .leading, spacing: M.readyContentSpacing) {
                    symbolImage(M.symbol, pointSize: M.readyIconSize.height)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(rgb(M.iconRGB))
                        .frame(width: M.readyIconSize.width, height: M.readyIconSize.height, alignment: .leading)
                    AirDropDescription(
                        title: request.title,
                        titleFont: .headline.leading(.tight),
                        subtitle: promptText.isEmpty ? nil : promptText,
                        subtitleFont: .body.leading(.tight),
                        subtitleLineLimit: 3
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !isLocked {
                    if let previewImage {
                        Image(nsImage: previewImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: M.readyPreviewSize, height: M.readyPreviewSize)
                            .clipShape(RoundedRectangle(cornerRadius: M.readyPreviewCornerRadius, style: .continuous))
                    } else if let senderIcon {
                        Image(nsImage: senderIcon)
                            .resizable()
                            .scaledToFill()
                            .frame(width: M.readyPreviewSize, height: M.readyPreviewSize)
                            .clipShape(Circle())
                    }
                }
            }
            if !isLocked {
                VStack(alignment: .leading, spacing: M.readyButtonSpacing) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                            AirDropOpenButton(
                                title: declineText,
                                sizing: .fillingFullSize,
                                variant: .jindoDefault,
                                isExternallyPressed: declinePressed,
                                action: onDecline
                            )
                            AirDropOpenButton(
                                title: primaryAcceptText,
                                sizing: .fillingFullSize,
                                variant: .jindoAccept,
                                isExternallyPressed: primaryAcceptPressed,
                                action: { onAccept(0) }
                            )
                        }
                        HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                            AirDropOpenButton(
                                title: declineText,
                                sizing: .hugging,
                                variant: .jindoDefault,
                                isExternallyPressed: declinePressed,
                                action: onDecline
                            )
                            AirDropOpenButton(
                                title: primaryAcceptText,
                                sizing: .hugging,
                                variant: .jindoAccept,
                                isExternallyPressed: primaryAcceptPressed,
                                action: { onAccept(0) }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if visibleAccepts.count > 1 {
                        ForEach(1..<visibleAccepts.count, id: \.self) { idx in
                            let choiceTitle = visibleAccepts[idx].title
                            let choicePressed = interaction.pressedAskButton == .accept(idx)
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                                    AirDropOpenButton(
                                        title: choiceTitle,
                                        sizing: .fillingFullSize,
                                        variant: .jindoDefault,
                                        isExternallyPressed: choicePressed,
                                        action: { onAccept(idx) }
                                    )
                                }
                                HStack(alignment: .center, spacing: M.readyButtonSpacing) {
                                    AirDropOpenButton(
                                        title: choiceTitle,
                                        sizing: .hugging,
                                        variant: .jindoDefault,
                                        isExternallyPressed: choicePressed,
                                        action: { onAccept(idx) }
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(M.readyPadding)
        .frame(width: M.expandedWidth)
        .environment(\.colorScheme, .dark)
    }
}

enum AirDropButtonSizing { case fillingFullSize, hugging }
enum AirDropButtonVariant { case jindoDefault, jindoAccept }

struct AirDropOpenButton: View {
    var title: String
    var sizing: AirDropButtonSizing = .hugging
    var variant: AirDropButtonVariant = .jindoDefault
    var isExternallyPressed: Bool = false
    var action: () -> Void
    var body: some View {
        Button(title, action: action)
            .buttonStyle(AirDropOpenButtonStyle(sizing: sizing, variant: variant, isExternallyPressed: isExternallyPressed))
    }
}

/// DeviceDiscoveryUI AirDropUIButtonStyle(style: .jindoDefault | .jindoAccept, labelSizing:) on macOS (21.2.5),
/// modifiers in the 27.3 order: FontStyleModifier, LabelSizingModifier, BackgroundStyleModifier, foregroundColor, Capsule clip.
private struct AirDropOpenButtonStyle: ButtonStyle {
    var sizing: AirDropButtonSizing
    var variant: AirDropButtonVariant = .jindoDefault
    var isExternallyPressed: Bool = false
    private typealias M = AirDropMetrics
    func makeBody(configuration: Configuration) -> some View {
        let o = (configuration.isPressed || isExternallyPressed) ? M.openButtonPressedOpacity : 1
        let bg: Color = switch variant {
        case .jindoDefault:
            Color(.sRGB, red: M.openButtonGray, green: M.openButtonGray, blue: M.openButtonGray).opacity(o)
        case .jindoAccept:
            rgb(M.iconRGB, o)
        }
        sizedLabel(configuration.label.font(.body))
            .background(bg)
            .foregroundColor(Color(.sRGB, red: 1, green: 1, blue: 1).opacity(o))
            .clipShape(Capsule(style: .continuous))
    }
    @ViewBuilder private func sizedLabel<V: View>(_ label: V) -> some View {
        switch sizing {
        case .fillingFullSize:
            HStack { Spacer(); label.fixedSize(); Spacer() }
                .padding(M.openButtonFillPadding)
        case .hugging:
            label
                .lineLimit(1)
                .minimumScaleFactor(M.openButtonMinScale)
                .padding(M.openButtonInsets)
        }
    }
}
