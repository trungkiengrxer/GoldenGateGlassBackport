// MusicRecognitionMac 27.3 Shazam Live Activity backport for Intel macOS 26.5-26.7.3.
// Evidence and addresses: docs/RE-27-ISLAND-SHAZAM-AND-STATES-2026-12-06.md.
// [V] verified from 27.3 MusicRecognitionMac / ShazamKitUI / MediaCoreUI / MenuBarAgent binaries,
// [I] inferred or required 26.x bridge adaptation.
import AppKit
import Darwin
import Foundation
import ObjectiveC
import SwiftUI

enum MusicRecognitionNoMatchReason: Equatable {
    case notFound
    case noConnection
}

struct MusicRecognitionTrack: Equatable {
    var title: String
    var artist: String
    var artworkURL: URL?
    var appleMusicURL: URL?
    var webURL: URL?
    var isExplicit: Bool

    var preferredURL: URL? { appleMusicURL ?? webURL }
}

enum MusicRecognitionPhase: Equatable {
    case listening(startedAt: Date)
    case matched(MusicRecognitionTrack)
    case noMatch(reason: MusicRecognitionNoMatchReason)
}

enum MusicRecognitionListeningStage: Equatable {
    case listening      // 0 ..< 9.0 s [V]
    case workingOnIt    // 9.0 ..< 17.0 s [V]
    case stillTrying    // >= 17.0 s [V]
}

enum MusicRecognitionAction: Equatable {
    case cancel
    case retry
    case openTrack
}

struct MusicRecognitionSnapshot: Equatable {
    var sessionID: UInt64
    var phase: MusicRecognitionPhase
}

enum MusicRecognitionMetrics {
    // MenuBarAgent 27.3 BundleIdentifier.Symbol.musicRecognition (tag 6, 0x100615b40) + ElementBundlePolicy (0x1006d98f8) [V].
    static let bundleID = "com.apple.musicrecognition.mac"

    // Assets.car in MusicRecognitionMac.app 27.3 [V].
    static let shazamColor = Color(red: 0, green: 0.533333, blue: 1)                          // #0088FF [V]
    static let accessoryForeground = Color(red: 0.262745, green: 0.533333, blue: 0.996078)  // #4388FE [V]
    static let accessoryBackground = Color(red: 0.058824, green: 0.129412, blue: 0.250980)  // #0F2140 [V]

    // RecognitionLabelViewModel (ShazamKitUI 27.3): 9s (0x2a9e8be68) then +8s = 17s (0x2a9e8c0dc) [V].
    static let extendedStage1Delay: TimeInterval = 9.0
    static let extendedStage2Delay: TimeInterval = 17.0

    // MusicRecognitionActivity dismissal timers (sub_10000ad08): 15s match (0x10000b114), 10s noMatch (0x10000b0c0), 0s cancel [V].
    static let matchDismissDelay: TimeInterval = 15.0
    static let noMatchDismissDelay: TimeInterval = 10.0
    static let cancelDismissDelay: TimeInterval = 0.0

    // ListeningView bass/treble defaults (0x1000136e0, 0x10001cb34) [V].
    static let listeningBass: Double = 0.5
    static let listeningTreble: Double = 0.5

    // Minimal & Compact surfaces (.integrated) (sub_1000134ec, sub_100020db0, ShazamKitUI 0x2a9f207e8) [V].
    static let compactIconSize: CGFloat = 20
    static let compactListeningLeadingPadding: CGFloat = 0     // 0x100013824 (.integrated = 0, .menuBar = 3) [V]
    static let compactListeningTrailingPadding: CGFloat = 8    // 0x100013890 (.integrated = 8, .menuBar = 6) [V]
    static let compactArtworkLeadingPadding: CGFloat = 4       // 0x100013c0c [V]
    static let compactArtworkTrailingPadding: CGFloat = 4      // 0x100013c78 (.integrated = 4, .menuBar = 2) [V]
    static let compactArtworkCornerRadius: CGFloat = 5         // 0x100013af8 [V]
    static let compactArtworkSpringResponse: Double = 0.5      // 0x100013a0c [V]
    static let compactArtworkSpringDamping: Double = 1.0       // 0x100013a10 [V]
    static let compactWaveformSide: CGFloat = 16               // ListeningWaveformView.compactWidth 0x2a9f207e8 [V]
    static let compactWaveformVerticalPadding: CGFloat = 4     // 0x100021184 [V]
    static let compactWaveformLeadingPadding: CGFloat = 4      // 0x100021200 (.integrated = 4, .menuBar = 2) [V]
    static let compactWaveformTrailingPadding: CGFloat = 6     // 0x100021258 [V]
    static let compactMatchedTrailingPadding: CGFloat = 3      // 0x100021698 [V]
    static let compactTransitionBlurRadius: CGFloat = 10       // 0x1000138e4, 0x1000212a4 [V]

    // Expanded surface (.integrated) (sub_100018bcc, sub_10001a93c, sub_10001c4d8, ShazamKitUI, MediaCoreUI) [V].
    static let expandedMinSize = CGSize(width: 315, height: 60)
    static let expandedRadarSize: CGFloat = 72
    // ListeningView radar EdgeInsets (.integrated) 0x10003bb10 / 0x10003bb30 [V].
    static let expandedRadarInsets = EdgeInsets(top: -20, leading: -7, bottom: -17, trailing: 0)
    static let expandedArtworkSize: CGFloat = 72               // MatchedArtworkView frame 0x10001947c (includes ShazamKitUI drop-shadow padding) [V]
    static let expandedArtworkInsets = EdgeInsets(top: -2, leading: -2, bottom: -12, trailing: -21) // 0x100019520, 0x10003baf0 [V]
    // SongArtworkStyle (ShazamKitUI 27.3, 0x2a9e680b8..0x2a9e6829c): cornerRadius 12, white 0.3 stroke 0.5pt [V].
    static let expandedArtworkCornerRadius: CGFloat = 12       // 0x2a9e6829c [V]
    static let expandedArtworkStrokeOpacity: Double = 0.3      // 0x2a9e680c4 [V]
    static let expandedArtworkStrokeWidth: CGFloat = 0.5       // 0x2a9e680e8 [V]
    // Unpadded SwiftUI Image visual size inside 60pt capsule; leading 11 matches hostedSceneMetrics.expanded.layoutMargin [I].
    static let expandedArtworkVisualSize: CGFloat = 44
    static let expandedArtworkLeadingInset: CGFloat = 11       // hostedSceneMetrics.expanded.layoutMargin = 11 [V margin, I unpadded adaptation]
    static let expandedSubtitleOpacity: Double = 0.6           // TrackTitlesView 0x2a9f320c0 (0x3fe3333333333333) [V]
    static let expandedWaveformSide: CGFloat = 22              // MediaCoreUI WaveformSize.liveActivity 0x22691b434 [V]
    static let expandedWaveformTrailingPadding: CGFloat = 15   // 0x10001ce5c [V]
    static let expandedButtonSize: CGFloat = 44                // AccessoryButtonImage Font.system(size: 44, weight: .light) [V]
    static let expandedButtonTrailingInset: CGFloat = 8        // Concentric with 60pt capsule: (60 - 44) / 2 = 8 [I]
    static let expandedMatchSpacing: CGFloat = 16              // MatchResultSnippetView 0x2a9eff4b4 [V]
    static let expandedNoMatchSpacing: CGFloat = 16            // NoMatchResultSnippetView 0x2a9f017d8 [V]
    static let expandedTrackTitleSpacing: CGFloat = 5          // TrackTitlesView 0x2a9f32190 [V]
    static let expandedMatchTrailingPadding: CGFloat = 6       // 0x100019020 [V]
    static let expandedNoMatchTitlePadding: CGFloat = 20       // 0x10001b06c [V]
    static let expandedTransitionBlurRadius: CGFloat = 32      // 0x100019170, 0x10001ad58 [V]

    static func listeningStage(elapsed: TimeInterval) -> MusicRecognitionListeningStage {
        let clamped = max(0, elapsed.isFinite ? elapsed : 0)
        if clamped >= extendedStage2Delay { return .stillTrying }
        if clamped >= extendedStage1Delay { return .workingOnIt }
        return .listening
    }

    static func dismissDelay(for phase: MusicRecognitionPhase) -> TimeInterval? {
        switch phase {
        case .listening: return nil
        case .matched: return matchDismissDelay
        case .noMatch: return noMatchDismissDelay
        }
    }

    private static var currentLanguageCode: String {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("vi") == true ? "vi" : "en"
    }

    // Strings verified verbatim from MusicRecognitionMac.app/Contents/Resources/Localizable.loctable [V].
    static func listeningTitle(for stage: MusicRecognitionListeningStage, languageCode: String = currentLanguageCode) -> String {
        let vi = languageCode.lowercased().hasPrefix("vi")
        switch stage {
        case .listening: return vi ? "Đang nghe…" : "Listening…"
        case .workingOnIt: return vi ? "Đang xử lý…" : "Working on it…"
        case .stillTrying: return vi ? "Vẫn đang thử…" : "Still trying…"
        }
    }

    static func noMatchTitle(for reason: MusicRecognitionNoMatchReason, languageCode: String = currentLanguageCode) -> String {
        let vi = languageCode.lowercased().hasPrefix("vi")
        switch reason {
        case .notFound: return vi ? "Không tìm thấy bài hát nào." : "No Song Found."
        case .noConnection: return vi ? "Thiết bị không có kết nối." : "Your device has no connection."
        }
    }

    // ObstructionAvoidance (sub_100023310): shift top by ascender - capHeight of preferred .body font [V].
    static func obstructionAdjustedRect(_ rect: CGRect, font: NSFont = .preferredFont(forTextStyle: .body)) -> CGRect {
        let delta = font.ascender - font.capHeight
        return CGRect(x: rect.minX, y: rect.minY + delta, width: rect.width, height: max(rect.height - delta, 0))
    }

    // ObstructionPaddingCalculator (sub_1000227c8): returns top padding only when centered physical obstruction overlaps textRect horizontally [V].
    static func obstructionTopPadding(textRect: CGRect, containerWidth: CGFloat, obstructionSize: CGSize,
                                      font: NSFont = .preferredFont(forTextStyle: .body)) -> CGFloat {
        guard obstructionSize.width > 0, obstructionSize.height > 0 else { return 0 }
        let adjusted = obstructionAdjustedRect(textRect, font: font)
        let obsMinX = (containerWidth - obstructionSize.width) * 0.5
        guard obsMinX < adjusted.maxX else { return 0 }
        let obsMaxX = obsMinX + obstructionSize.width
        guard adjusted.minX < obsMaxX else { return 0 }
        return max(obstructionSize.height - adjusted.minY, 0)
    }

    static func expandedSize(minimumSize: CGSize = .zero, obstruction: CGRect?) -> CGSize {
        let w = min(IslandGeometry.maximumExpandedWidth, max(minimumSize.width, expandedMinSize.width))
        let h = max(minimumSize.height, expandedMinSize.height)
        return CGSize(width: w, height: h)
    }

    /// Maps SHManagedSession spectral output bins into 6 normalized 0...1 bars for MediaCoreUI WaveformLayer [I].
    static func sixBarLevels(from spectralData: [Float]) -> [Double] {
        guard !spectralData.isEmpty else { return Array(repeating: 0, count: 6) }
        let count = spectralData.count
        return (0..<6).map { bar in
            let start = bar * count / 6
            let end = max(start + 1, (bar + 1) * count / 6)
            var peak: Double = 0
            for idx in start..<min(end, count) {
                let raw = Double(spectralData[idx])
                guard raw.isFinite else { continue }
                peak = max(peak, min(max(raw, 0), 1))
            }
            return peak
        }
    }

    static func actionFrame(for phase: MusicRecognitionPhase, in size: CGSize, isRTL: Bool = false) -> CGRect? {
        switch phase {
        case .listening, .noMatch:
            let s = expandedButtonSize
            let x = isRTL ? expandedButtonTrailingInset : size.width - expandedButtonTrailingInset - s
            let y = (size.height - s) / 2
            return CGRect(x: x, y: y, width: s, height: s)
        case let .matched(track):
            guard track.preferredURL != nil else { return nil }
            return CGRect(origin: .zero, size: size)
        }
    }

    static func action(at point: CGPoint, phase: MusicRecognitionPhase, in size: CGSize, isRTL: Bool = false) -> MusicRecognitionAction? {
        guard let frame = actionFrame(for: phase, in: size, isRTL: isRTL), frame.contains(point) else { return nil }
        switch phase {
        case .listening: return .cancel
        case .noMatch: return .retry
        case .matched: return .openTrack
        }
    }
}

enum MusicRecognitionActionPolicy {
    static func allows(_ action: MusicRecognitionAction, expected: MusicRecognitionSnapshot,
                       current: MusicRecognitionSnapshot, locked: Bool) -> Bool {
        guard !locked, expected.sessionID == current.sessionID else { return false }
        switch (action, expected.phase, current.phase) {
        case (.cancel, .listening, .listening):
            return true
        case (.retry, .noMatch, .noMatch):
            return true
        case let (.openTrack, .matched(expTrack), .matched(curTrack)):
            return expTrack == curTrack && curTrack.preferredURL != nil
        default:
            return false
        }
    }
}

// MARK: - ViewModel & SwiftUI / SHListeningLayer Views

final class MusicRecognitionViewModel: ObservableObject {
    @Published var snapshot: MusicRecognitionSnapshot?
    @Published var now = Date()
    @Published var spectralBars: [Double] = Array(repeating: 0, count: 6)
    @Published var artwork: NSImage?
    @Published var obstruction: CGRect?
}

/// Hosts Apple's native ShazamKitUI SHListeningLayer (26.6 PrivateFrameworks/ShazamKitUI) without inventing animations.
private final class ShazamListeningLayerHostView: NSView {
    private var listeningLayer: CALayer?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        installNativeLayer()
    }
    required init?(coder: NSCoder) { nil }

    private func installNativeLayer() {
        _ = dlopen("/System/Library/PrivateFrameworks/ShazamKitUI.framework/ShazamKitUI", RTLD_LAZY)
        guard let cls = NSClassFromString("SHListeningLayer") as? CALayer.Type,
              ggMethodsFailure(cls, [
                ("initWithIntroAnimation:", "@20@0:8c16"),
                ("processBass:treble:", "v32@0:8d16d24"),
                ("startActiveListeningAnimation", "v16@0:8"),
                ("stopAllAnimations", "v16@0:8"),
              ]) == nil,
              let allocMethod = class_getClassMethod(cls, NSSelectorFromString("alloc")),
              let initMethod = class_getInstanceMethod(cls, NSSelectorFromString("initWithIntroAnimation:")) else { return }
        typealias AllocFn = @convention(c) (AnyClass, Selector) -> AnyObject?
        typealias InitFn = @convention(c) (AnyObject, Selector, ObjCBool) -> AnyObject?
        guard let allocated = unsafeBitCast(method_getImplementation(allocMethod), to: AllocFn.self)(cls, NSSelectorFromString("alloc")),
              let created = unsafeBitCast(method_getImplementation(initMethod), to: InitFn.self)(allocated, NSSelectorFromString("initWithIntroAnimation:"), ObjCBool(false)) as? CALayer else { return }
        created.frame = bounds
        layer?.addSublayer(created)
        listeningLayer = created
        applyBassTreble()
    }

    private func applyBassTreble() {
        guard let created = listeningLayer,
              let m = class_getInstanceMethod(type(of: created), NSSelectorFromString("processBass:treble:")) else { return }
        typealias ProcessFn = @convention(c) (AnyObject, Selector, Double, Double) -> Void
        unsafeBitCast(method_getImplementation(m), to: ProcessFn.self)(
            created, NSSelectorFromString("processBass:treble:"),
            MusicRecognitionMetrics.listeningBass, MusicRecognitionMetrics.listeningTreble
        )
    }

    func setAnimating(_ active: Bool) {
        guard isAnimating != active else { return }
        isAnimating = active
        guard let created = listeningLayer else { return }
        _ = created.perform(NSSelectorFromString(active ? "startActiveListeningAnimation" : "stopAllAnimations"))
        if active { applyBassTreble() }
    }

    override func layout() {
        super.layout()
        listeningLayer?.frame = bounds
    }

    var hasNativeLayer: Bool { listeningLayer != nil }
}

private struct ShazamListeningGlyph: NSViewRepresentable {
    var active: Bool
    var size: CGFloat

    func makeNSView(context: Context) -> ShazamListeningLayerHostView {
        let view = ShazamListeningLayerHostView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        view.setAnimating(active)
        return view
    }

    func updateNSView(_ nsView: ShazamListeningLayerHostView, context: Context) {
        nsView.setAnimating(active)
    }
}

private struct ShazamIconView: View {
    var active: Bool
    var size: CGFloat
    var useRadarLayer: Bool = false
    private static let nativeAvailable: Bool = {
        _ = dlopen("/System/Library/PrivateFrameworks/ShazamKitUI.framework/ShazamKitUI", RTLD_LAZY)
        return NSClassFromString("SHListeningLayer") != nil
    }()

    var body: some View {
        if useRadarLayer && Self.nativeAvailable {
            ShazamListeningGlyph(active: active, size: size)
                .frame(width: size, height: size)
        } else {
            // [I] 26.6 ShazamKitUI does not export CompactListeningStyleView; render crisp 20pt Shazam glyph for compact/minimal.
            Image(systemName: "shazam.logo.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(MusicRecognitionMetrics.shazamColor)
                .frame(width: size, height: size)
        }
    }
}

/// Reuses NowPlayingMetrics.waveformBars (exact 27.3 MediaCoreUI 6-bar layout) driven strictly by SHManagedSession spectral data.
private struct ShazamSixBarWaveformView: View {
    var bars: [Double]
    var side: CGFloat

    var body: some View {
        Canvas { ctx, _ in
            let rects = NowPlayingMetrics.waveformBars(side: side, values: bars, scale: 2)
            for rect in rects {
                ctx.fill(Path(roundedRect: rect, cornerRadius: rect.width / 2), with: .color(.white))
            }
        }
        .frame(width: side, height: side)
    }
}

private struct ShazamAccessoryButtonIcon: View {
    var symbolName: String

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: MusicRecognitionMetrics.expandedButtonSize, weight: .light))
            .symbolRenderingMode(.palette)
            .foregroundStyle(MusicRecognitionMetrics.accessoryForeground, MusicRecognitionMetrics.accessoryBackground)
            .frame(width: MusicRecognitionMetrics.expandedButtonSize, height: MusicRecognitionMetrics.expandedButtonSize)
    }
}

private struct MusicRecognitionCompactLeadingView: View {
    @ObservedObject var model: MusicRecognitionViewModel
    var isMinimal: Bool

    var body: some View {
        let M = MusicRecognitionMetrics.self
        Group {
            if case .matched = model.snapshot?.phase {
                Group {
                    if let image = model.artwork {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: M.compactArtworkCornerRadius, style: .continuous)
                            .fill(Color.white.opacity(0.16))
                            .overlay(
                                Image(systemName: "music.note")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.75))
                            )
                    }
                }
                .frame(width: M.compactIconSize, height: M.compactIconSize)
                .clipShape(RoundedRectangle(cornerRadius: M.compactArtworkCornerRadius, style: .continuous))
                .padding(.leading, isMinimal ? 0 : M.compactArtworkLeadingPadding)
                .padding(.trailing, isMinimal ? 0 : M.compactArtworkTrailingPadding)
                .transaction { t in
                    t.animation = .spring(response: M.compactArtworkSpringResponse, dampingFraction: M.compactArtworkSpringDamping)
                }
            } else {
                let listening: Bool = {
                    if case .listening = model.snapshot?.phase { return true }
                    return false
                }()
                ShazamIconView(active: listening, size: M.compactIconSize)
                    .padding(.leading, isMinimal ? 0 : M.compactListeningLeadingPadding)
                    .padding(.trailing, isMinimal ? 0 : M.compactListeningTrailingPadding)
            }
        }
    }
}

private struct MusicRecognitionCompactTrailingView: View {
    @ObservedObject var model: MusicRecognitionViewModel

    var body: some View {
        let M = MusicRecognitionMetrics.self
        Group {
            if case .matched = model.snapshot?.phase {
                ShazamIconView(active: false, size: M.compactIconSize)
                    .padding(.horizontal, M.compactMatchedTrailingPadding)
            } else {
                ShazamSixBarWaveformView(bars: model.spectralBars, side: M.compactWaveformSide)
                    .padding(.vertical, M.compactWaveformVerticalPadding)
                    .padding(.leading, M.compactWaveformLeadingPadding)
                    .padding(.trailing, M.compactWaveformTrailingPadding)
            }
        }
    }
}

private struct MusicRecognitionExpandedView: View {
    @ObservedObject var model: MusicRecognitionViewModel

    var body: some View {
        let M = MusicRecognitionMetrics.self
        let size = M.expandedSize(obstruction: model.obstruction)
        let topPad = topObstructionInset(in: size)
        Group {
            switch model.snapshot?.phase {
            case let .listening(startedAt):
                let stage = M.listeningStage(elapsed: model.now.timeIntervalSince(startedAt))
                HStack(alignment: .center, spacing: 0) {
                    ShazamIconView(active: true, size: M.expandedRadarSize, useRadarLayer: true)
                        .padding(M.expandedRadarInsets)
                    Text(M.listeningTitle(for: stage))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.top, topPad)
                    Spacer(minLength: 8)
                    ShazamSixBarWaveformView(bars: model.spectralBars, side: M.expandedWaveformSide)
                        .padding(.trailing, M.expandedWaveformTrailingPadding)
                    ShazamAccessoryButtonIcon(symbolName: "xmark.circle.fill")
                        .padding(.trailing, M.expandedButtonTrailingInset)
                }
                .frame(width: size.width, height: size.height, alignment: .center)

            case let .matched(track):
                // MatchResultSnippetView (0x2a9eff4b4, 0x2a9fa637e): 3-slot HStack(alignment: .center, spacing: 16)
                // [artwork, TrackTitlesView, AppAttributionView] with trailing padding 6 (0x100019020) [V].
                HStack(alignment: .center, spacing: M.expandedMatchSpacing) {
                    Group {
                        if let image = model.artwork {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: M.expandedArtworkCornerRadius, style: .continuous)
                                .fill(Color.white.opacity(0.16))
                                .overlay(
                                    Image(systemName: "music.note")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.75))
                                )
                        }
                    }
                    .frame(width: M.expandedArtworkVisualSize, height: M.expandedArtworkVisualSize)
                    .clipShape(RoundedRectangle(cornerRadius: M.expandedArtworkCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: M.expandedArtworkCornerRadius, style: .continuous)
                            .strokeBorder(Color.white.opacity(M.expandedArtworkStrokeOpacity), lineWidth: M.expandedArtworkStrokeWidth)
                    )
                    .padding(.leading, M.expandedArtworkLeadingInset)

                    VStack(alignment: .leading, spacing: M.expandedTrackTitleSpacing) {
                        HStack(spacing: 4) {
                            Text(track.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if track.isExplicit {
                                Image(systemName: "e.square.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(M.expandedSubtitleOpacity))
                            }
                        }
                        if !track.artist.isEmpty {
                            Text(track.artist)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(M.expandedSubtitleOpacity))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, topPad)

                    if track.appleMusicURL != nil {
                        // [I] Fallback badge when 27.3 _MusicKitInternal_SwiftUI.AppleMusic.Logo(.wordmark) is absent on 26.x.
                        HStack(spacing: 3) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Music")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.75))
                        .fixedSize()
                    }
                }
                .padding(.trailing, M.expandedMatchTrailingPadding + M.expandedArtworkLeadingInset)
                .frame(width: size.width, height: size.height, alignment: .center)

            case let .noMatch(reason):
                HStack(alignment: .center, spacing: M.expandedNoMatchSpacing) {
                    Text(M.noMatchTitle(for: reason))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, M.expandedNoMatchTitlePadding)
                        .padding(.top, topPad)
                    ShazamAccessoryButtonIcon(symbolName: "arrow.clockwise.circle.fill")
                        .padding(.trailing, M.expandedButtonTrailingInset)
                }
                .frame(width: size.width, height: size.height, alignment: .center)

            case nil:
                EmptyView()
            }
        }
        .frame(width: size.width, height: size.height, alignment: .center)
    }

    private func topObstructionInset(in size: CGSize) -> CGFloat {
        // On displays without a physical camera cutout (Intel .emulate), model.obstruction is nil so text stays vertically centered.
        guard let obs = model.obstruction, obs.width > 0, obs.height > 0 else { return 0 }
        let estimatedTextRect = CGRect(x: MusicRecognitionMetrics.expandedArtworkLeadingInset + MusicRecognitionMetrics.expandedArtworkVisualSize + MusicRecognitionMetrics.expandedMatchSpacing,
                                       y: (size.height - 33) / 2, width: size.width * 0.5, height: 33)
        return MusicRecognitionMetrics.obstructionTopPadding(textRect: estimatedTextRect, containerWidth: size.width, obstructionSize: obs.size)
    }
}

// MARK: - Native SHManagedSession ObjC Bridge (26.5-26.7.3)

final class ShazamSessionBridge {
    private static let requiredMethods: [(String, String)] = [
        ("matchAmbientAudioSnippet", "v16@0:8"),
        ("matchWithCallback:", "v24@0:8@?16"),
        ("singleMatchWithCompletionHandler:", "v24@0:8@?16"),
        ("prepareMatchWithPreparedCallback:withCompletionHandler:", "v32@0:8@?16@?24"),
        ("didCalculateSpectralData:", "v24@0:8@16"),
        ("session:didFindMatch:", "v32@0:8@16@24"),
        ("session:didNotFindMatchForSignature:error:", "v40@0:8@16@24@32"),
        ("cancel", "v16@0:8"),
        ("stopMatchingAmbientAudioSnippet", "v16@0:8"),
        ("isMatching", "c16@0:8"),
        ("sendNotifications", "c16@0:8"),
        ("setSendNotifications:", "v20@0:8c16"),
    ]

    private final class HookState {
        weak var bridge: ShazamSessionBridge?
        var origSetSendNotifications: IMP?
        var origMatchAmbient: IMP?
        var origMatchWithCallback: IMP?
        var origSingleMatch: IMP?
        var origPrepareMatch: IMP?
        var origDidCalculateSpectral: IMP?
        var origDidFindMatch: IMP?
        var origDidNotFindMatch: IMP?
        var origCancel: IMP?
        var origStopAmbient: IMP?
    }

    private static let lock = NSLock()
    private static var installedStates: [ObjectIdentifier: HookState] = [:]

    private let targetClass: AnyClass
    private let hookState: HookState
    private var suppressNotifications: Bool
    private weak var lastSession: NSObject?
    private var listeningSessionID: ObjectIdentifier?
    private var attemptGeneration: UInt64 = 0
    private var activeAttemptGeneration: UInt64?
    private var pendingResultGeneration: UInt64?

    var onStart: ((NSObject) -> Void)?
    var onSpectral: (([Double]) -> Void)?
    var onMatch: ((MusicRecognitionTrack) -> Void)?
    var onNoMatch: ((MusicRecognitionNoMatchReason) -> Void)?
    var onCancel: (() -> Void)?

    static func compatibilityFailure(for cls: AnyClass? = nil) -> String? {
        let resolved: AnyClass?
        if let cls {
            resolved = cls
        } else {
            _ = dlopen("/System/Library/Frameworks/ShazamKit.framework/ShazamKit", RTLD_LAZY)
            resolved = NSClassFromString("SHManagedSession")
        }
        guard let target = resolved else { return "missing class SHManagedSession" }
        return ggMethodsFailure(target, requiredMethods)
    }

    init?(targetClass: AnyClass? = nil, suppressNotifications: Bool = true) {
        let resolved: AnyClass?
        if let targetClass {
            resolved = targetClass
        } else {
            _ = dlopen("/System/Library/Frameworks/ShazamKit.framework/ShazamKit", RTLD_LAZY)
            resolved = NSClassFromString("SHManagedSession")
        }
        if let failure = Self.compatibilityFailure(for: resolved) {
            if targetClass == nil { ggFeatureLog("music-recognition", failure) }
            return nil
        }
        guard let cls = resolved else { return nil }
        self.targetClass = cls
        self.suppressNotifications = suppressNotifications
        self.hookState = Self.ensureHooked(cls)
        Self.lock.lock()
        self.hookState.bridge = self
        Self.lock.unlock()
        if targetClass == nil { ggFeatureLog("music-recognition", nil) }
    }

    deinit {
        Self.lock.lock()
        if hookState.bridge === self { hookState.bridge = nil }
        Self.lock.unlock()
    }

    func setSuppressNotifications(_ suppress: Bool) {
        Self.lock.lock()
        suppressNotifications = suppress
        Self.lock.unlock()
    }

    private func shouldSuppressNotifications() -> Bool {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return suppressNotifications
    }

    private func currentSession() -> NSObject? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return lastSession
    }

    func cancelActiveSession() {
        guard let session = currentSession() else { return }
        _ = session.perform(NSSelectorFromString("cancel"))
    }

    func retryActiveSession() {
        guard let session = currentSession(),
              let method = class_getInstanceMethod(type(of: session), NSSelectorFromString("singleMatchWithCompletionHandler:")) else { return }
        typealias SingleMatchFn = @convention(c) (AnyObject, Selector, @escaping (AnyObject?, NSError?) -> Void) -> Void
        let noop: (AnyObject?, NSError?) -> Void = { _, _ in }
        unsafeBitCast(method_getImplementation(method), to: SingleMatchFn.self)(
            session, NSSelectorFromString("singleMatchWithCompletionHandler:"), noop
        )
    }

    private func deliverOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func handleStart(_ session: NSObject) {
        if shouldSuppressNotifications(), let orig = hookState.origSetSendNotifications {
            typealias SetNotifFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
            unsafeBitCast(orig, to: SetNotifFn.self)(session, NSSelectorFromString("setSendNotifications:"), ObjCBool(false))
        }
        let ownerID = ObjectIdentifier(session)
        Self.lock.lock()
        if lastSession === session && listeningSessionID == ownerID && activeAttemptGeneration != nil {
            Self.lock.unlock()
            return
        }
        attemptGeneration &+= 1
        let generation = attemptGeneration
        lastSession = session
        listeningSessionID = ownerID
        activeAttemptGeneration = generation
        pendingResultGeneration = nil
        Self.lock.unlock()
        deliverOnMain { [weak self] in
            guard let self else { return }
            Self.lock.lock()
            let valid = self.lastSession === session && self.attemptGeneration == generation
            Self.lock.unlock()
            guard valid else { return }
            self.onStart?(session)
        }
    }

    // The delegate receiver is the managed session. The callback argument can be
    // a child SHSession, so compare both receiver identity and per-attempt generation.
    private func deliver(_ owner: AnyObject, terminal: Bool, _ body: @escaping (ShazamSessionBridge) -> Void) {
        let ownerID = ObjectIdentifier(owner)
        Self.lock.lock()
        guard lastSession === owner, listeningSessionID == ownerID, let generation = activeAttemptGeneration else {
            Self.lock.unlock()
            return
        }
        if terminal { pendingResultGeneration = generation }
        Self.lock.unlock()
        deliverOnMain { [weak self] in
            guard let self else { return }
            Self.lock.lock()
            let valid = self.lastSession === owner
                && self.listeningSessionID == ownerID
                && self.activeAttemptGeneration == generation
            if valid && terminal {
                self.listeningSessionID = nil
                self.activeAttemptGeneration = nil
                self.pendingResultGeneration = nil
            }
            Self.lock.unlock()
            guard valid else { return }
            body(self)
        }
    }

    private func handleSpectral(_ data: AnyObject?, owner: AnyObject) {
        guard let array = data as? [NSNumber] else { return }
        let bars = MusicRecognitionMetrics.sixBarLevels(from: array.map(\.floatValue))
        deliver(owner, terminal: false) { $0.onSpectral?(bars) }
    }

    private func handleMatch(_ match: AnyObject?, owner: AnyObject) {
        guard let matchObj = match as? NSObject,
              let items = matchObj.value(forKey: "mediaItems") as? [NSObject],
              let first = items.first,
              let track = Self.extractTrack(from: first) else {
            deliver(owner, terminal: true) { $0.onNoMatch?(.notFound) }
            return
        }
        deliver(owner, terminal: true) { $0.onMatch?(track) }
    }

    private func handleNoMatch(_ error: NSError?, owner: AnyObject) {
        let reason: MusicRecognitionNoMatchReason = Self.isInternetConnectionError(error) ? .noConnection : .notFound
        deliver(owner, terminal: true) { $0.onNoMatch?(reason) }
    }

    private func handleCancel(_ session: NSObject) {
        let ownerID = ObjectIdentifier(session)
        Self.lock.lock()
        guard lastSession === session, listeningSessionID == ownerID, let generation = activeAttemptGeneration else {
            Self.lock.unlock()
            return
        }
        if !Thread.isMainThread && pendingResultGeneration == generation {
            // ShazamKit cleanup cancel() right after an off-main match/noMatch: let FIFO main delivery decide.
            Self.lock.unlock()
            deliver(session, terminal: true) { $0.onCancel?() }
            return
        }
        listeningSessionID = nil
        activeAttemptGeneration = nil
        pendingResultGeneration = nil
        attemptGeneration &+= 1
        let cancelGeneration = attemptGeneration
        Self.lock.unlock()
        deliverOnMain { [weak self] in
            guard let self else { return }
            Self.lock.lock()
            let valid = self.lastSession === session && self.attemptGeneration == cancelGeneration
            Self.lock.unlock()
            guard valid else { return }
            self.onCancel?()
        }
    }

    static func extractTrack(from mediaItem: NSObject) -> MusicRecognitionTrack? {
        let title = (mediaItem.value(forKey: "title") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        let artistRaw = (mediaItem.value(forKey: "artist") as? String)
            ?? (mediaItem.value(forKey: "subtitle") as? String) ?? ""
        let artist = artistRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        let artworkURL = mediaItem.value(forKey: "artworkURL") as? URL
        let appleMusicURL = mediaItem.value(forKey: "appleMusicURL") as? URL
        let webURL = mediaItem.value(forKey: "webURL") as? URL
        let explicit = (mediaItem.value(forKey: "explicitContent") as? NSNumber)?.boolValue == true
        return MusicRecognitionTrack(
            title: title, artist: artist, artworkURL: artworkURL,
            appleMusicURL: appleMusicURL, webURL: webURL, isExplicit: explicit
        )
    }

    static func isInternetConnectionError(_ error: NSError?) -> Bool {
        guard let error else { return false }
        let sel = NSSelectorFromString("sh_containsInternetConnectionError")
        if let method = class_getInstanceMethod(type(of: error), sel),
           let enc = method_getTypeEncoding(method).map({ String(cString: $0) }),
           enc == "c16@0:8" || enc == "B16@0:8" {
            typealias BoolFn = @convention(c) (AnyObject, Selector) -> Bool
            return unsafeBitCast(method_getImplementation(method), to: BoolFn.self)(error, sel)
        }
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorNotConnectedToInternet
    }

    private static func ensureHooked(_ cls: AnyClass) -> HookState {
        lock.lock()
        defer { lock.unlock() }
        let key = ObjectIdentifier(cls)
        if let existing = installedStates[key] { return existing }
        let state = HookState()
        installedStates[key] = state

        // 1. setSendNotifications:
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("setSendNotifications:")) {
            let orig = method_getImplementation(m)
            state.origSetSendNotifications = orig
            let block: @convention(block) (AnyObject, ObjCBool) -> Void = { obj, val in
                let effective: ObjCBool
                if let b = state.bridge, b.shouldSuppressNotifications() {
                    effective = ObjCBool(false)
                } else {
                    effective = val
                }
                typealias Fn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("setSendNotifications:"), effective)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 2. matchAmbientAudioSnippet
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("matchAmbientAudioSnippet")) {
            let orig = method_getImplementation(m)
            state.origMatchAmbient = orig
            let block: @convention(block) (AnyObject) -> Void = { obj in
                if let s = obj as? NSObject { state.bridge?.handleStart(s) }
                typealias Fn = @convention(c) (AnyObject, Selector) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("matchAmbientAudioSnippet"))
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 3. matchWithCallback:
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("matchWithCallback:")) {
            let orig = method_getImplementation(m)
            state.origMatchWithCallback = orig
            let block: @convention(block) (AnyObject, AnyObject?) -> Void = { obj, cb in
                if let s = obj as? NSObject { state.bridge?.handleStart(s) }
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("matchWithCallback:"), cb)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 4. singleMatchWithCompletionHandler:
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("singleMatchWithCompletionHandler:")) {
            let orig = method_getImplementation(m)
            state.origSingleMatch = orig
            let block: @convention(block) (AnyObject, AnyObject?) -> Void = { obj, cb in
                if let s = obj as? NSObject { state.bridge?.handleStart(s) }
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("singleMatchWithCompletionHandler:"), cb)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 5. prepareMatchWithPreparedCallback:withCompletionHandler:
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("prepareMatchWithPreparedCallback:withCompletionHandler:")) {
            let orig = method_getImplementation(m)
            state.origPrepareMatch = orig
            let block: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> Void = { obj, prep, comp in
                if let s = obj as? NSObject { state.bridge?.handleStart(s) }
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("prepareMatchWithPreparedCallback:withCompletionHandler:"), prep, comp)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 6. didCalculateSpectralData:
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("didCalculateSpectralData:")) {
            let orig = method_getImplementation(m)
            state.origDidCalculateSpectral = orig
            let block: @convention(block) (AnyObject, AnyObject?) -> Void = { obj, data in
                state.bridge?.handleSpectral(data, owner: obj)
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("didCalculateSpectralData:"), data)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 7. session:didFindMatch:
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("session:didFindMatch:")) {
            let orig = method_getImplementation(m)
            state.origDidFindMatch = orig
            let block: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> Void = { obj, session, match in
                state.bridge?.handleMatch(match, owner: obj)
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("session:didFindMatch:"), session, match)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 8. session:didNotFindMatchForSignature:error:
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("session:didNotFindMatchForSignature:error:")) {
            let orig = method_getImplementation(m)
            state.origDidNotFindMatch = orig
            let block: @convention(block) (AnyObject, AnyObject?, AnyObject?, NSError?) -> Void = { obj, session, sig, err in
                state.bridge?.handleNoMatch(err, owner: obj)
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject?, NSError?) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("session:didNotFindMatchForSignature:error:"), session, sig, err)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 9. cancel
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("cancel")) {
            let orig = method_getImplementation(m)
            state.origCancel = orig
            let block: @convention(block) (AnyObject) -> Void = { obj in
                if let s = obj as? NSObject { state.bridge?.handleCancel(s) }
                typealias Fn = @convention(c) (AnyObject, Selector) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("cancel"))
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        // 10. stopMatchingAmbientAudioSnippet
        if let m = class_getInstanceMethod(cls, NSSelectorFromString("stopMatchingAmbientAudioSnippet")) {
            let orig = method_getImplementation(m)
            state.origStopAmbient = orig
            let block: @convention(block) (AnyObject) -> Void = { obj in
                if let s = obj as? NSObject { state.bridge?.handleCancel(s) }
                typealias Fn = @convention(c) (AnyObject, Selector) -> Void
                unsafeBitCast(orig, to: Fn.self)(obj, NSSelectorFromString("stopMatchingAmbientAudioSnippet"))
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }

        return state
    }
}

// MARK: - In-Process Activity Client

final class MusicRecognitionActivityClient {
    static let bundleID = MusicRecognitionMetrics.bundleID
    private static let rawID = "music-recognition"

    private let registry: ActivityRegistry
    private let bridge: ShazamSessionBridge?
    private var sensorHeight: CGFloat
    private var token: UInt64 = 0
    private var active = false
    private var mode: ActivityMode = .hidden
    private var nextSessionID: UInt64 = 0
    private var dismissTimer: Timer?
    private var stageTimer: Timer?
    private var artworkTask: URLSessionDataTask?
    private var artworkURL: URL?
    private var pressed: (MusicRecognitionAction, MusicRecognitionSnapshot)?

    private let model = MusicRecognitionViewModel()
    private let leading: NSHostingView<MusicRecognitionCompactLeadingView>
    private let trailing: NSHostingView<MusicRecognitionCompactTrailingView>
    private let minimal: NSHostingView<MusicRecognitionCompactLeadingView>
    private let expanded: NSHostingView<MusicRecognitionExpandedView>

    var onAutoExpand: ((String) -> Void)?
    var isLocked: () -> Bool = { true }
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var activityID: String? { active ? "\(token)/\(Self.rawID)" : nil }

    init(registry: ActivityRegistry, sensorHeight: CGFloat, connectBridge: Bool = true, suppressNotifications: Bool = true) {
        self.registry = registry
        self.sensorHeight = sensorHeight
        leading = NSHostingView(rootView: MusicRecognitionCompactLeadingView(model: model, isMinimal: false))
        minimal = NSHostingView(rootView: MusicRecognitionCompactLeadingView(model: model, isMinimal: true))
        trailing = NSHostingView(rootView: MusicRecognitionCompactTrailingView(model: model))
        expanded = NSHostingView(rootView: MusicRecognitionExpandedView(model: model))
        expanded.frame.size = MusicRecognitionMetrics.expandedMinSize

        bridge = connectBridge ? ShazamSessionBridge(suppressNotifications: suppressNotifications) : nil
        if let reply = registry.handle(ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: Self.bundleID))),
           let hello = decodeActivity(HelloReply.self, reply) {
            token = hello.token
        }

        bridge?.onStart = { [weak self] _ in
            guard let self else { return }
            self.nextSessionID &+= 1
            self.model.spectralBars = Array(repeating: 0, count: 6)
            self.clearArtwork()
            self.apply(MusicRecognitionSnapshot(sessionID: self.nextSessionID, phase: .listening(startedAt: Date())))
        }
        bridge?.onSpectral = { [weak self] bars in
            guard let self, case .listening = self.model.snapshot?.phase else { return }
            self.model.spectralBars = bars
        }
        bridge?.onMatch = { [weak self] track in
            guard let self else { return }
            let sid = self.model.snapshot?.sessionID ?? { self.nextSessionID &+= 1; return self.nextSessionID }()
            self.loadArtwork(track.artworkURL)
            self.apply(MusicRecognitionSnapshot(sessionID: sid, phase: .matched(track)))
        }
        bridge?.onNoMatch = { [weak self] reason in
            guard let self else { return }
            let sid = self.model.snapshot?.sessionID ?? { self.nextSessionID &+= 1; return self.nextSessionID }()
            self.clearArtwork()
            self.apply(MusicRecognitionSnapshot(sessionID: sid, phase: .noMatch(reason: reason)))
        }
        bridge?.onCancel = { [weak self] in
            self?.apply(nil)
        }
    }

    deinit {
        dismissTimer?.invalidate()
        stageTimer?.invalidate()
        artworkTask?.cancel()
    }

    func updateExpandedGeometry(_ geometry: IslandGeometry, hasHardwareAperture: Bool = false) {
        // Only apply physical camera obstruction avoidance when a hardware camera aperture is present (27.3 AvoidsObstruction) [V/I].
        let obstruction: CGRect? = hasHardwareAperture ? geometry.clientObstruction : nil
        let nextSensorHeight = geometry.sensor.height
        guard model.obstruction != obstruction || abs(sensorHeight - nextSensorHeight) > 0.01 else { return }
        sensorHeight = nextSensorHeight
        pressed = nil
        model.obstruction = obstruction
        if active, let snapshot = model.snapshot { apply(snapshot) }
    }

    func view(for variant: ActivityVariant) -> NSView? { active ? viewForSurface(variant) : nil }
    func setMode(_ mode: ActivityMode) {
        self.mode = mode
        updateStageTimer()
    }
    func cancelPointer() { pressed = nil }

    func handlePointer(at point: CGPoint, phase: IslandPanel.DragPhase) -> Bool {
        guard active, let snapshot = model.snapshot else { return false }
        let isRTL = expanded.userInterfaceLayoutDirection == .rightToLeft
        if phase == .began {
            guard let action = MusicRecognitionMetrics.action(at: point, phase: snapshot.phase, in: expanded.frame.size, isRTL: isRTL) else {
                return false
            }
            pressed = MusicRecognitionActionPolicy.allows(action, expected: snapshot, current: snapshot, locked: isLocked())
                ? (action, snapshot) : nil
            return true
        }
        guard let (action, expected) = pressed else { return false }
        if phase == .ended {
            pressed = nil
            guard MusicRecognitionMetrics.action(at: point, phase: snapshot.phase, in: expanded.frame.size, isRTL: isRTL) == action,
                  MusicRecognitionActionPolicy.allows(action, expected: expected, current: snapshot, locked: isLocked()) else {
                return true
            }
            perform(action, snapshot: snapshot)
        }
        return true
    }

    private func perform(_ action: MusicRecognitionAction, snapshot: MusicRecognitionSnapshot) {
        switch action {
        case .cancel:
            if let bridge {
                bridge.cancelActiveSession()
            } else {
                apply(nil)
            }
        case .retry:
            bridge?.retryActiveSession()
        case .openTrack:
            if case let .matched(track) = snapshot.phase, let url = track.preferredURL {
                openURL(url)
            }
        }
    }

    func apply(_ snapshot: MusicRecognitionSnapshot?) {
        guard token > 0 else { return }
        if snapshot != model.snapshot { pressed = nil }
        dismissTimer?.invalidate()
        dismissTimer = nil

        guard let snapshot else {
            stageTimer?.invalidate()
            stageTimer = nil
            clearArtwork()
            model.snapshot = nil
            if active {
                active = false
                _ = registry.handle(ActivityMessage.end.rawValue,
                    encodeActivity(EndRequest(token: token, activityID: Self.rawID, dismissAfter: MusicRecognitionMetrics.cancelDismissDelay)))
            }
            return
        }

        let previousPhase = model.snapshot?.phase
        model.snapshot = snapshot
        model.now = Date()

        let M = MusicRecognitionMetrics.self
        let isMatched: Bool = { if case .matched = snapshot.phase { return true }; return false }()
        let leadingWidth = isMatched
            ? M.compactIconSize + M.compactArtworkLeadingPadding + M.compactArtworkTrailingPadding
            : M.compactIconSize + M.compactListeningLeadingPadding + M.compactListeningTrailingPadding
        let trailingWidth = isMatched
            ? M.compactIconSize + 2 * M.compactMatchedTrailingPadding
            : M.compactWaveformSide + M.compactWaveformLeadingPadding + M.compactWaveformTrailingPadding

        leading.frame.size = CGSize(width: leadingWidth, height: sensorHeight)
        minimal.frame.size = CGSize(width: M.compactIconSize, height: 22)
        trailing.frame.size = CGSize(width: trailingWidth, height: sensorHeight)
        expanded.frame.size = M.expandedSize(obstruction: model.obstruction)

        let surfaces = Dictionary(uniqueKeysWithValues: [ActivityVariant.compactLeading, .compactTrailing, .minimal, .expanded].map {
            let v = self.viewForSurface($0)
            return ($0.rawValue, ActivitySurface(contextID: 0, width: v.frame.width, height: v.frame.height))
        })
        let isRTL = expanded.userInterfaceLayoutDirection == .rightToLeft
        let controls: [ActivityRect] = M.actionFrame(for: snapshot.phase, in: expanded.frame.size, isRTL: isRTL)
            .map { [ActivityRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height)] } ?? []

        active = true
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(StartRequest(
            token: token, activityID: Self.rawID, kind: "musicRecognition", priority: .standard,
            surfaces: surfaces, showsOnLockScreen: false, allowsLockScreenExpansion: false,
            interactiveRects: [ActivityVariant.expanded.rawValue: controls]
        )))

        updateStageTimer()
        scheduleDismissIfNeeded(for: snapshot)

        // AlertConfiguration on Match / NoMatch triggers expansion when unlocked (27.3 sub_100024de4) [V].
        let becameResult: Bool
        switch snapshot.phase {
        case .matched, .noMatch:
            becameResult = (previousPhase != snapshot.phase)
        case .listening:
            becameResult = false
        }
        if becameResult, !isLocked(), let id = activityID {
            onAutoExpand?(id)
        }
    }

    private func scheduleDismissIfNeeded(for snapshot: MusicRecognitionSnapshot) {
        guard let delay = MusicRecognitionMetrics.dismissDelay(for: snapshot.phase) else { return }
        let expectedSession = snapshot.sessionID
        let expectedPhase = snapshot.phase
        dismissTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, let current = self.model.snapshot,
                  current.sessionID == expectedSession, current.phase == expectedPhase else { return }
            self.apply(nil)
        }
    }

    private func updateStageTimer() {
        stageTimer?.invalidate()
        stageTimer = nil
        guard active, case let .listening(startedAt) = model.snapshot?.phase else { return }
        let elapsed = max(0, Date().timeIntervalSince(startedAt))
        let nextDelay: TimeInterval?
        if elapsed < MusicRecognitionMetrics.extendedStage1Delay {
            nextDelay = MusicRecognitionMetrics.extendedStage1Delay - elapsed
        } else if elapsed < MusicRecognitionMetrics.extendedStage2Delay {
            nextDelay = MusicRecognitionMetrics.extendedStage2Delay - elapsed
        } else {
            nextDelay = nil
        }
        guard let delay = nextDelay else { return }
        stageTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, delay), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.model.now = Date()
            self.updateStageTimer()
        }
    }

    private func loadArtwork(_ url: URL?) {
        guard url != artworkURL else { return }
        artworkTask?.cancel()
        artworkTask = nil
        artworkURL = url
        model.artwork = nil
        guard let url else { return }
        let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.artworkURL == url else { return }
                self.model.artwork = image
            }
        }
        artworkTask = task
        task.resume()
    }

    private func clearArtwork() {
        artworkTask?.cancel()
        artworkTask = nil
        artworkURL = nil
        model.artwork = nil
    }

    private func viewForSurface(_ variant: ActivityVariant) -> NSView {
        switch variant {
        case .compactLeading: return leading
        case .compactTrailing: return trailing
        case .minimal: return minimal
        case .expanded: return expanded
        }
    }
}
