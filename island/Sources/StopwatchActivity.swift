// Clock Stopwatch Live Activity (27.3 ClockAngel.arm64e -> 26.5-26.x ControlCenter):
// pure state/metrics/mapping/selection, SwiftUI views matching ClockAngel.arm64e constants,
// checked MobileTimer (MTStopwatchManager) observer/actions, and in-process ActivityRegistry client.
import AppKit
import CoreGraphics
import Foundation
import ObjectiveC
import SwiftUI
import os

private let stopwatchLog = Logger(subsystem: "com.goldengate.island", category: "stopwatch")

enum StopwatchPhase: Equatable {
    case running
    case paused
}

enum StopwatchAction: Equatable {
    case pause
    case lap
    case resume
    case reset
}

struct StopwatchSnapshot: Equatable {
    var id: String
    var title: String
    var phase: StopwatchPhase
    var startDate: Date?
    var offset: TimeInterval
    var previousLapsTotalInterval: TimeInterval
    var laps: [TimeInterval]

    /// 1-indexed active lap number. ClockAngel 0x100051460 shows the lap row only when lap > 1.
    var lapNumber: Int { laps.count + 1 }
    var showsLapRow: Bool { lapNumber > 1 }

    func currentLapInterval(at now: Date) -> TimeInterval {
        switch phase {
        case .running:
            let elapsed = startDate.map { max(0, now.timeIntervalSince($0)) } ?? 0
            return max(0, offset + elapsed)
        case .paused:
            return max(0, offset)
        }
    }

    func totalInterval(at now: Date) -> TimeInterval {
        max(0, previousLapsTotalInterval + currentLapInterval(at: now))
    }

    /// Fraction of a 60-second sweep [0, 1) for StopwatchArmView.
    func armElapsedPortion(at now: Date) -> Double {
        let rem = totalInterval(at: now).truncatingRemainder(dividingBy: 60.0)
        return max(0, rem) / 60.0
    }
}

/// Maps 26.x MobileTimer MTStopwatch fields (MTStopwatchState: 0=Stopped, 1=Paused, 2=Running, 3=Unknown).
enum StopwatchStateMapper {
    static let stateStopped: Int64 = 0
    static let statePaused: Int64 = 1
    static let stateRunning: Int64 = 2

    static func map(id: String, state: Int64, startDate: Date?, offset: Double,
                    previousLapsTotalInterval: Double, laps: [Double], title: String?) -> StopwatchSnapshot? {
        guard !id.isEmpty else { return nil }
        guard offset.isFinite, offset >= 0,
              previousLapsTotalInterval.isFinite, previousLapsTotalInterval >= 0,
              laps.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let phase: StopwatchPhase
        switch state {
        case stateRunning:
            guard let startDate, startDate.timeIntervalSinceReferenceDate.isFinite,
                  startDate >= .distantPast, startDate <= .distantFuture else { return nil }
            phase = .running
        case statePaused:
            phase = .paused
        default:
            return nil
        }
        let cleaned = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return StopwatchSnapshot(
            id: id,
            title: cleaned.isEmpty ? "Stopwatch" : cleaned,
            phase: phase,
            startDate: phase == .running ? startDate : nil,
            offset: offset,
            previousLapsTotalInterval: previousLapsTotalInterval,
            laps: laps
        )
    }
}

enum StopwatchSelection {
    static func active(from stopwatches: [StopwatchSnapshot]) -> StopwatchSnapshot? {
        guard !stopwatches.isEmpty, Set(stopwatches.map(\.id)).count == stopwatches.count else { return nil }
        return stopwatches.sorted { a, b in
            if a.phase != b.phase { return a.phase == .running }
            return a.id < b.id
        }.first
    }
}

/// Validates and computes MTStopwatch mutations matching 26.6 MobileTimerSupport.MTStopwatchViewModel [V].
enum StopwatchActionPolicy {
    struct Mutation: Equatable {
        let state: Int64
        let startDate: Date?
        let offset: Double
        let currentInterval: Double
        let previousLapsTotalInterval: Double
        let laps: [Double]
    }

    static func allows(_ action: StopwatchAction, expected: StopwatchSnapshot, current: StopwatchSnapshot) -> Bool {
        guard expected.id == current.id,
              expected.phase == current.phase,
              expected.laps.count == current.laps.count,
              expected.offset == current.offset,
              expected.startDate == current.startDate else { return false }
        switch action {
        case .pause, .lap: return current.phase == .running
        case .resume, .reset: return current.phase == .paused
        }
    }

    static func mutate(_ snapshot: StopwatchSnapshot, action: StopwatchAction, now: Date) -> Mutation? {
        switch (snapshot.phase, action) {
        case (.running, .pause):
            let lapElapsed = snapshot.currentLapInterval(at: now)
            return Mutation(state: StopwatchStateMapper.statePaused, startDate: nil, offset: lapElapsed,
                            currentInterval: 0, previousLapsTotalInterval: snapshot.previousLapsTotalInterval,
                            laps: snapshot.laps)
        case (.running, .lap):
            let lapElapsed = snapshot.currentLapInterval(at: now)
            return Mutation(state: StopwatchStateMapper.stateRunning, startDate: now, offset: 0,
                            currentInterval: snapshot.offset,
                            previousLapsTotalInterval: snapshot.previousLapsTotalInterval + lapElapsed,
                            laps: snapshot.laps + [lapElapsed])
        case (.paused, .resume):
            return Mutation(state: StopwatchStateMapper.stateRunning, startDate: now, offset: snapshot.offset,
                            currentInterval: 0, previousLapsTotalInterval: snapshot.previousLapsTotalInterval,
                            laps: snapshot.laps)
        case (.paused, .reset):
            return Mutation(state: StopwatchStateMapper.stateStopped, startDate: nil, offset: 0,
                            currentInterval: 0, previousLapsTotalInterval: 0, laps: [])
        default:
            return nil
        }
    }
}

/// Constants from 27.3 ClockAngel.arm64e [V] and FOOTAGE-MAC-PROLED.md 7b [I height 63].
enum StopwatchMetrics {
    // StopwatchElementProvider minWidth 260 / minHeight 60 (0x1000201dc..218); actual 63 matches Timer/Alarm [I].
    static let expandedSize = CGSize(width: 260, height: 63)
    static let expandedHorizontalPadding: CGFloat = 11          // StopwatchExpandedView 0x100051998 [V]
    static let buttonSize: CGFloat = TimerMetrics.buttonSize    // ElementConfiguration 38 (0x1000320a4) [V]
    static let buttonSpacing: CGFloat = 8                       // StopwatchControlsView 0x10004e8fc [V]
    static let controlsToTextGap: CGFloat = 8

    static let compactPadding: CGFloat = 5                      // 0x1000506b8, 0x1000507b4, 0x100050a34 [V]
    static let compactIconSize: CGFloat = 15                    // StopwatchCompactLeadingView 0x100050790 [V]
    static let compactObstructedIconSize: CGFloat = 13          // StopwatchCompactLeadingView 0x100050794 [V]
    static let minimalIconSize: CGFloat = 15                    // StopwatchMinimalView [I]
    static let compactBigFontSize: CGFloat = 13                 // StopwatchCompactTrailingView 0x1000509a0 [V]
    static let compactObstructedBigFontSize: CGFloat = 12       // StopwatchCompactTrailingView 0x1000509a4 [V]
    static let hourThresholdSeconds: Double = 3600              // StopwatchCompressedTrailingView 0x1000261e8 [V]

    static let expandedCountupFontSize: CGFloat = 23            // StopwatchExpandedView 0x1000515bc [V]
    static let expandedLapFontSize: CGFloat = 11                // MacStopwatchUIConfig 0x10004e970 [V]
    static let expandedLapSpacing: CGFloat = 6                  // MacStopwatchUIConfig 0x10004ea78 [V]
    static let expandedLapLabelOpacity: Double = 0.50           // StopwatchCustomTrailingViewLap 0x100025e04 [V]
    static let pausedCircleOpacity: Double = 0.30               // StopwatchPausedAnimationView 0x1000312a0 [V]

    // StopwatchShape.path(in:) 0x10003491c..54 [V]
    static let shapeRadiusRatio: CGFloat = 0.82                 // 0x3fea3d70a3d70a3d
    static let shapeTopStemRatio: CGFloat = 0.20                // -0.2 (0xbfc999999999999a)
    static let shapeClickerRatio: CGFloat = 0.15                // 0.15 (0x3fc3333333333333)
    static let glyphStrokeWidth: CGFloat = 1.8                  // [I]
    static let tickInterval: TimeInterval = 0.05                // 20 Hz updates while running [I]

    /// Compact trailing string (showsMilliseconds = false at 0x100050a50, 1h switch at 0x1000261e8). Floors seconds.
    static func formatCompact(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(floor(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return Double(total) >= hourThresholdSeconds
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    /// Expanded total & lap countup string. Floors centiseconds under 1 hour; drops centiseconds at >= 1 hour.
    static func formatExpanded(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00.00" }
        if seconds >= hourThresholdSeconds {
            let total = Int(floor(seconds))
            let h = total / 3600, m = (total % 3600) / 60, s = total % 60
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        let centis = Int(floor(seconds * 100.0 + 1e-9))
        let m = centis / 6000
        let s = (centis / 100) % 60
        let cs = centis % 100
        return String(format: "%02d:%02d.%02d", m, s, cs)
    }

    private static func roundedMonospacedFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    static func compactTrailingWidth(for timeString: String, obstructed: Bool = false) -> CGFloat {
        let size = obstructed ? compactObstructedBigFontSize : compactBigFontSize
        let font = roundedMonospacedFont(size: size, weight: .medium)
        return ceil((timeString as NSString).size(withAttributes: [.font: font]).width) + compactPadding + 2
    }

    static func expandedTrailingWidth(for snapshot: StopwatchSnapshot?, at now: Date = Date()) -> CGFloat {
        let totalFont = roundedMonospacedFont(size: expandedCountupFontSize, weight: .light)
        let totalText = snapshot.map { formatExpanded($0.totalInterval(at: now)) } ?? "00:00.00"
        let totalW = ceil((totalText as NSString).size(withAttributes: [.font: totalFont]).width)
        guard let snap = snapshot, snap.showsLapRow else { return totalW }
        let lapFont = roundedMonospacedFont(size: expandedLapFontSize, weight: .light)
        let lapLabelW = ceil(("LAP \(snap.lapNumber)" as NSString).size(withAttributes: [.font: lapFont]).width)
        let lapTimeW = ceil((formatExpanded(snap.currentLapInterval(at: now)) as NSString)
            .size(withAttributes: [.font: lapFont]).width)
        return max(totalW, lapLabelW + expandedLapSpacing + lapTimeW)
    }

    static func primaryButtonFrame(in size: CGSize = expandedSize, isRTL: Bool = false) -> CGRect {
        let x = isRTL ? size.width - expandedHorizontalPadding - buttonSize : expandedHorizontalPadding
        return CGRect(x: x, y: (size.height - buttonSize) / 2, width: buttonSize, height: buttonSize)
    }

    static func secondaryButtonFrame(in size: CGSize = expandedSize, isRTL: Bool = false) -> CGRect {
        let step = buttonSize + buttonSpacing
        return primaryButtonFrame(in: size, isRTL: isRTL).offsetBy(dx: isRTL ? -step : step, dy: 0)
    }

    static func expandedSize(for snapshot: StopwatchSnapshot? = nil, at now: Date = Date(),
                             obstruction: CGRect?, isRTL: Bool) -> CGSize {
        guard let obstruction else { return expandedSize }
        let contentMargin: CGFloat = 10
        guard obstruction.maxY > contentMargin, obstruction.minY < expandedSize.height - contentMargin else {
            return expandedSize
        }
        let controlsWidth = 2 * buttonSize + buttonSpacing
        let textWidth = expandedTrailingWidth(for: snapshot, at: now)
        let controlsExtent = isRTL ? obstruction.maxX : -obstruction.minX
        let textExtent = isRTL ? -obstruction.minX : obstruction.maxX
        let controlsRequired = 2 * (controlsExtent + expandedHorizontalPadding + controlsWidth)
        let textRequired = 2 * (textExtent + expandedHorizontalPadding + textWidth + PrivacyIndicatorMetrics.padding)
        return CGSize(
            width: min(IslandGeometry.maximumExpandedWidth,
                       ceil(max(expandedSize.width, max(controlsRequired, textRequired)))),
            height: expandedSize.height
        )
    }

    static func action(at point: CGPoint, phase: StopwatchPhase, isRTL: Bool = false,
                       in size: CGSize = expandedSize) -> StopwatchAction? {
        if primaryButtonFrame(in: size, isRTL: isRTL).contains(point) {
            return phase == .running ? .pause : .resume
        }
        if secondaryButtonFrame(in: size, isRTL: isRTL).contains(point) {
            return phase == .running ? .lap : .reset
        }
        return nil
    }
}

// MARK: - SwiftUI Views (27.3 ClockAngel layout)

final class StopwatchViewModel: ObservableObject {
    @Published var snapshot: StopwatchSnapshot
    @Published var now: Date
    @Published var obstruction: CGRect?

    init(_ snapshot: StopwatchSnapshot, now: Date = Date()) {
        self.snapshot = snapshot
        self.now = now
    }
}

/// Exact vector geometry from ClockAngel.StopwatchShape.path(in:) (0x100034888) [V].
struct StopwatchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let midX = rect.midX, midY = rect.midY
        let r = min(rect.width, rect.height) * 0.5 * StopwatchMetrics.shapeRadiusRatio
        let topStem = r * StopwatchMetrics.shapeTopStemRatio
        let clicker = r * StopwatchMetrics.shapeClickerRatio
        let diag = CGFloat(Double.squareRoot(2.0)() / 2.0)

        var p = Path()
        p.addEllipse(in: CGRect(x: midX - r, y: midY - r, width: r * 2, height: r * 2))
        // Top crown stem
        p.move(to: CGPoint(x: midX, y: midY - r))
        p.addLine(to: CGPoint(x: midX, y: midY - r - topStem))
        // Top-right 45-degree clicker
        p.move(to: CGPoint(x: midX + r * diag, y: midY - r * diag))
        p.addLine(to: CGPoint(x: midX + (r + clicker) * diag, y: midY - (r + clicker) * diag))
        return p
    }
}

struct StopwatchGlyphView: View {
    var elapsedPortion: Double
    var phase: StopwatchPhase
    var size: CGFloat

    var body: some View {
        let accent = TimerMetrics.accentColor
        let armLen = max(2, size * 0.28)
        ZStack {
            StopwatchShape()
                .stroke(accent.opacity(phase == .paused ? StopwatchMetrics.pausedCircleOpacity : 1.0),
                        style: StrokeStyle(lineWidth: StopwatchMetrics.glyphStrokeWidth, lineCap: .round))
                .frame(width: size, height: size)
            if phase == .running {
                Capsule()
                    .fill(accent)
                    .frame(width: StopwatchMetrics.glyphStrokeWidth, height: armLen)
                    .offset(y: -(armLen / 2))
                    .rotationEffect(.degrees(elapsedPortion * 360.0))
            } else {
                Image(systemName: "pause.fill")
                    .font(.system(size: max(6, size * 0.45), weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
    }
}

struct StopwatchCompactLeadingView: View {
    @ObservedObject var model: StopwatchViewModel
    var sensorHeight: CGFloat

    var body: some View {
        StopwatchGlyphView(
            elapsedPortion: model.snapshot.armElapsedPortion(at: model.now),
            phase: model.snapshot.phase,
            size: StopwatchMetrics.compactIconSize
        )
        .padding(.leading, StopwatchMetrics.compactPadding)
        .frame(height: sensorHeight)
    }
}

struct StopwatchCompactTrailingView: View {
    @ObservedObject var model: StopwatchViewModel
    var sensorHeight: CGFloat

    var body: some View {
        let text = StopwatchMetrics.formatCompact(model.snapshot.totalInterval(at: model.now))
        Text(text)
            .font(.system(size: StopwatchMetrics.compactBigFontSize, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(TimerMetrics.accentColor)
            .lineLimit(1)
            .padding(.trailing, StopwatchMetrics.compactPadding)
            .frame(height: sensorHeight)
    }
}

struct StopwatchMinimalView: View {
    @ObservedObject var model: StopwatchViewModel

    var body: some View {
        StopwatchGlyphView(
            elapsedPortion: model.snapshot.armElapsedPortion(at: model.now),
            phase: model.snapshot.phase,
            size: StopwatchMetrics.minimalIconSize
        )
        .padding(.horizontal, StopwatchMetrics.compactPadding)
        .frame(height: 22)
    }
}

struct StopwatchExpandedView: View {
    @ObservedObject var model: StopwatchViewModel
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let s = model.snapshot
        let size = StopwatchMetrics.expandedSize(for: s, at: model.now, obstruction: model.obstruction,
                                                 isRTL: direction == .rightToLeft)
        let isRunning = s.phase == .running
        let primarySymbol = isRunning ? "pause.fill" : "play.fill"
        let secondarySymbol = isRunning ? "arrow.trianglehead.clockwise" : "xmark"
        let primaryLabel = isRunning ? "Pause" : "Resume"
        let secondaryLabel = isRunning ? "Lap" : "Cancel"

        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .center, spacing: StopwatchMetrics.buttonSpacing) {
                stopwatchButton(primarySymbol, fontSize: TimerMetrics.playPauseFontSize, accent: true)
                    .accessibilityLabel(primaryLabel)
                stopwatchButton(secondarySymbol, fontSize: TimerMetrics.stopFontSize, accent: false)
                    .accessibilityLabel(secondaryLabel)
            }

            Spacer(minLength: StopwatchMetrics.controlsToTextGap)

            VStack(alignment: .trailing, spacing: 0) {
                if s.showsLapRow {
                    HStack(alignment: .center, spacing: StopwatchMetrics.expandedLapSpacing) {
                        Text("LAP \(s.lapNumber)")
                            .font(.system(size: StopwatchMetrics.expandedLapFontSize, weight: .light, design: .rounded).monospacedDigit())
                            .foregroundStyle(TimerMetrics.accentColor.opacity(StopwatchMetrics.expandedLapLabelOpacity))
                        Text(StopwatchMetrics.formatExpanded(s.currentLapInterval(at: model.now)))
                            .font(.system(size: StopwatchMetrics.expandedLapFontSize, weight: .light, design: .rounded).monospacedDigit())
                            .foregroundStyle(TimerMetrics.accentColor)
                    }
                    .lineLimit(1)
                }
                Text(StopwatchMetrics.formatExpanded(s.totalInterval(at: model.now)))
                    .font(.system(size: StopwatchMetrics.expandedCountupFontSize, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(TimerMetrics.accentColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, StopwatchMetrics.expandedHorizontalPadding)
        .frame(width: size.width, height: size.height)
    }

    private func stopwatchButton(_ symbol: String, fontSize: CGFloat, accent: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(accent ? TimerMetrics.accentColor : Color.white)
            .frame(width: StopwatchMetrics.buttonSize, height: StopwatchMetrics.buttonSize)
            .background(
                accent ? TimerMetrics.accentColor.opacity(TimerMetrics.accentBackgroundOpacity)
                       : Color(.sRGB, white: TimerMetrics.whiteBackgroundGray, opacity: 1),
                in: Circle()
            )
    }
}

// MARK: - 26.5-26.x MobileTimer (MTStopwatchManager) Bridge

/// Conforms structurally to MobileTimer's MTSource protocol expected by MTStopwatchManager `sender:`.
@objc private final class StopwatchSource: NSObject {
    @objc func sourceIdentifier() -> NSString { StopwatchActivityClient.bundleID as NSString }
}

/// Event-driven observer/controller for macOS 26.5-26.x MobileTimer (MTStopwatchManager).
/// Uses MobileTimer.framework directly (present on all 10 retained 26.x builds) without requiring MobileTimerSupport.
final class MobileStopwatchBridge {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/MobileTimer.framework/MobileTimer", RTLD_LAZY)
    private static let source = StopwatchSource()
    static let notificationNames = [
        "MTStopwatchManagerStopwatchCreated",
        "MTStopwatchManagerStopwatchUpdated",
        "MTStopwatchManagerStopwatchDeleted",
        "MTStopwatchManagerStateReset",
        "MTStopwatchManagerDidStartLapTimer",
        "MTStopwatchManagerDidPauseLapTimer",
        "MTStopwatchManagerDidResumeLapTimer",
        "MTStopwatchManagerDidLapLapTimer",
        "MTStopwatchManagerDidResetLapTimer",
        "MTStopwatchManagerLapAdded",
        "MTStopwatchManagerDidClearAllLaps",
    ]
    private static let stopwatchFields = [
        ("identifier", "@16@0:8"),
        ("state", "q16@0:8"),
        ("startDate", "@16@0:8"),
        ("offset", "d16@0:8"),
        ("currentInterval", "d16@0:8"),
        ("previousLapsTotalInterval", "d16@0:8"),
        ("laps", "@16@0:8"),
        ("title", "@16@0:8"),
        ("mutableCopyWithZone:", "@24@0:8^{_NSZone=}16"),
    ]
    private static let stopwatchSetters = [
        ("setState:", "v24@0:8q16"),
        ("setStartDate:", "v24@0:8@16"),
        ("setOffset:", "v24@0:8d16"),
        ("setCurrentInterval:", "v24@0:8d16"),
        ("setPreviousLapsTotalInterval:", "v24@0:8d16"),
        ("setLaps:", "v24@0:8@16"),
    ]
    private static let managerMethods = [
        ("init", "@16@0:8"),
        ("notificationCenter", "@16@0:8"),
        ("getStopwatches", "@16@0:8"),
        ("didPauseLapTimerForStopwatch:sender:", "@32@0:8@16@24"),
        ("didResumeLapTimerForStopwatch:sender:", "@32@0:8@16@24"),
        ("didLapLapTimerForStopwatch:sender:", "@32@0:8@16@24"),
        ("didResetLapTimerForStopwatch:sender:", "@32@0:8@16@24"),
    ]

    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString,
                                     symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        guard handle != nil else { return "MobileTimer unavailable" }
        if let failure = ggMethodsFailure(classes("MTStopwatchManager"), managerMethods) { return failure }
        if let failure = ggMethodsFailure(classes("MTStopwatch"), stopwatchFields + stopwatchSetters) { return failure }
        if classes("MTMutableStopwatch") == nil { return "missing class MTMutableStopwatch" }
        if let failure = ggMethodsFailure(classes("NAFuture"), [
            ("addSuccessBlock:", "@24@0:8@?16"),
            ("addFailureBlock:", "@24@0:8@?16"),
        ]) { return failure }
        return ggStringConstantFailure(handle, notificationNames, symbols: symbols)
    }

    private let manager: NSObject
    private let notificationCenter: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var generation: UInt64 = 0
    var onChange: (([StopwatchSnapshot]) -> Void)?
    var isLocked: () -> Bool = { true }

    init?() {
        guard Self.compatibilityFailure() == nil,
              let cls = NSClassFromString("MTStopwatchManager") as? NSObject.Type else { return nil }
        let mgr = cls.init()
        guard let center = mgr.value(forKey: "notificationCenter") as? NotificationCenter else { return nil }
        self.manager = mgr
        self.notificationCenter = center
        for name in Self.notificationNames {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    deinit {
        observers.forEach(notificationCenter.removeObserver)
    }

    static func snapshot(_ obj: NSObject) -> StopwatchSnapshot? {
        guard ggMethodsFailure(type(of: obj), [
            ("identifier", "@16@0:8"), ("state", "q16@0:8"), ("startDate", "@16@0:8"),
            ("offset", "d16@0:8"), ("previousLapsTotalInterval", "d16@0:8"),
            ("laps", "@16@0:8"), ("title", "@16@0:8"),
        ]) == nil,
        let id = obj.value(forKey: "identifier") as? String,
        let state = obj.value(forKey: "state") as? NSNumber,
        let offset = obj.value(forKey: "offset") as? NSNumber,
        let prev = obj.value(forKey: "previousLapsTotalInterval") as? NSNumber else { return nil }
        let rawLaps = (obj.value(forKey: "laps") as? [NSNumber])?.map(\.doubleValue) ?? []
        return StopwatchStateMapper.map(
            id: id,
            state: state.int64Value,
            startDate: obj.value(forKey: "startDate") as? Date,
            offset: offset.doubleValue,
            previousLapsTotalInterval: prev.doubleValue,
            laps: rawLaps,
            title: obj.value(forKey: "title") as? String
        )
    }

    private func read(_ completion: @escaping ([NSObject]?) -> Void) {
        observe(manager.perform(NSSelectorFromString("getStopwatches"))?.takeUnretainedValue() as? NSObject) { result in
            completion(result as? [NSObject])
        }
    }

    private func observe(_ future: NSObject?, completion: @escaping (AnyObject?) -> Void) {
        guard let future,
              ggMethodsFailure(type(of: future), [
                  ("addSuccessBlock:", "@24@0:8@?16"),
                  ("addFailureBlock:", "@24@0:8@?16"),
              ]) == nil else {
            completion(nil)
            return
        }
        let success: @convention(block) (AnyObject?) -> Void = { result in DispatchQueue.main.async { completion(result) } }
        let failure: @convention(block) (AnyObject?) -> Void = { _ in DispatchQueue.main.async { completion(nil) } }
        _ = future.perform(NSSelectorFromString("addSuccessBlock:"), with: success)
        _ = future.perform(NSSelectorFromString("addFailureBlock:"), with: failure)
    }

    func refresh() {
        generation &+= 1
        let requested = generation
        read { [weak self] list in
            guard let self, requested == self.generation else { return }
            self.onChange?(list?.compactMap(Self.snapshot) ?? [])
        }
    }

    func perform(_ action: StopwatchAction, expected: StopwatchSnapshot) {
        guard !isLocked() else { return }
        read { [weak self] list in
            guard let self, !self.isLocked(), let list else { return }
            let pairs = list.compactMap { obj -> (NSObject, StopwatchSnapshot)? in
                guard let snap = Self.snapshot(obj), snap.id == expected.id else { return nil }
                return (obj, snap)
            }
            guard pairs.count == 1, let (rawObj, current) = pairs.first,
                  StopwatchActionPolicy.allows(action, expected: expected, current: current) else { return }
            let future = Self.submit(action, stopwatch: rawObj, snapshot: current, manager: self.manager, now: Date())
            self.observe(future) { [weak self] _ in self?.refresh() }
        }
    }

    static func submit(_ action: StopwatchAction, stopwatch: NSObject, snapshot: StopwatchSnapshot,
                       manager: NSObject, now: Date) -> NSObject? {
        guard let mutation = StopwatchActionPolicy.mutate(snapshot, action: action, now: now) else { return nil }
        let selectorName: String
        switch action {
        case .pause: selectorName = "didPauseLapTimerForStopwatch:sender:"
        case .resume: selectorName = "didResumeLapTimerForStopwatch:sender:"
        case .lap: selectorName = "didLapLapTimerForStopwatch:sender:"
        case .reset: selectorName = "didResetLapTimerForStopwatch:sender:"
        }
        let copySel = NSSelectorFromString("mutableCopyWithZone:")
        let copyEncodingOK = ggMethodFailure(type(of: stopwatch), "mutableCopyWithZone:", "@24@0:8^{_NSZone=}16") == nil
            || ggMethodFailure(type(of: stopwatch), "mutableCopyWithZone:", "@24@0:8^v16") == nil
        guard ggMethodFailure(type(of: manager), selectorName, "@32@0:8@16@24") == nil,
              copyEncodingOK,
              let copyMethod = class_getInstanceMethod(type(of: stopwatch), copySel) else { return nil }
        // Real MTStopwatch implements mutableCopyWithZone: without declaring NSMutableCopying conformance.
        typealias MutableCopyFn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer?) -> Unmanaged<AnyObject>?
        guard let copy = unsafeBitCast(method_getImplementation(copyMethod), to: MutableCopyFn.self)(
            stopwatch, copySel, nil
        )?.takeRetainedValue() as? NSObject,
              ggMethodsFailure(type(of: copy), stopwatchSetters) == nil else { return nil }

        // Apply checked ObjC setter IMPs directly (avoids KVC/key-path assumptions).
        func setInt64(_ selName: String, _ v: Int64) {
            let sel = NSSelectorFromString(selName)
            guard let m = class_getInstanceMethod(type(of: copy), sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, Int64) -> Void
            unsafeBitCast(method_getImplementation(m), to: Fn.self)(copy, sel, v)
        }
        func setDouble(_ selName: String, _ v: Double) {
            let sel = NSSelectorFromString(selName)
            guard let m = class_getInstanceMethod(type(of: copy), sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, Double) -> Void
            unsafeBitCast(method_getImplementation(m), to: Fn.self)(copy, sel, v)
        }
        func setObj(_ selName: String, _ v: AnyObject?) {
            let sel = NSSelectorFromString(selName)
            guard let m = class_getInstanceMethod(type(of: copy), sel) else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
            unsafeBitCast(method_getImplementation(m), to: Fn.self)(copy, sel, v)
        }

        setInt64("setState:", mutation.state)
        setObj("setStartDate:", mutation.startDate as NSDate?)
        setDouble("setOffset:", mutation.offset)
        setDouble("setCurrentInterval:", mutation.currentInterval)
        setDouble("setPreviousLapsTotalInterval:", mutation.previousLapsTotalInterval)
        setObj("setLaps:", mutation.laps.map { NSNumber(value: $0) } as NSArray)

        let sel = NSSelectorFromString(selectorName)
        guard let method = class_getInstanceMethod(type(of: manager), sel) else { return nil }
        typealias DispatchFn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject?) -> AnyObject?
        return unsafeBitCast(method_getImplementation(method), to: DispatchFn.self)(
            manager, sel, copy, source
        ) as? NSObject
    }
}

// MARK: - In-Process Activity API Client

/// Publishes the active Clock stopwatch through IslandHost's ActivityRegistry (`com.apple.ClockAngel`, kind `"stopwatch"`).
/// Shares the single ClockAngel slot with Alarm > Timer > Stopwatch arbitration.
final class StopwatchActivityClient {
    static let bundleID = TimerActivityClient.bundleID
    private static let rawID = "clock-stopwatch"

    private let registry: ActivityRegistry
    private let sensorHeight: CGFloat
    private let bridge: MobileStopwatchBridge?
    private var token: UInt64 = 0
    private var active = false
    private var mode: ActivityMode = .hidden
    private var tickTimer: Timer?
    private var lastTrailingWidth: CGFloat = 0
    private var suppressed = false
    private var latestSnapshot: StopwatchSnapshot?
    private var debugOverride: StopwatchSnapshot?
    private var pressed: (StopwatchAction, StopwatchSnapshot)?

    private let viewModel: StopwatchViewModel
    private let leadingView: NSHostingView<StopwatchCompactLeadingView>
    private let trailingView: NSHostingView<StopwatchCompactTrailingView>
    private let minimalView: NSHostingView<StopwatchMinimalView>
    private let expandedView: NSHostingView<StopwatchExpandedView>

    var isLocked: () -> Bool = { true }
    var activityID: String? { active ? "\(token)/\(Self.rawID)" : nil }
    var currentSnapshot: StopwatchSnapshot? { active ? viewModel.snapshot : nil }

    init(registry: ActivityRegistry, sensorHeight: CGFloat, connectBridge: Bool = true) {
        self.registry = registry
        self.sensorHeight = sensorHeight
        let initial = StopwatchSnapshot(id: "", title: "Stopwatch", phase: .paused, startDate: nil,
                                        offset: 0, previousLapsTotalInterval: 0, laps: [])
        let vm = StopwatchViewModel(initial)
        self.viewModel = vm

        let lv = NSHostingView(rootView: StopwatchCompactLeadingView(model: vm, sensorHeight: sensorHeight))
        lv.frame = CGRect(x: 0, y: 0, width: StopwatchMetrics.compactIconSize + StopwatchMetrics.compactPadding, height: sensorHeight)
        self.leadingView = lv

        let tv = NSHostingView(rootView: StopwatchCompactTrailingView(model: vm, sensorHeight: sensorHeight))
        tv.frame = CGRect(x: 0, y: 0, width: 38, height: sensorHeight)
        self.trailingView = tv

        let mv = NSHostingView(rootView: StopwatchMinimalView(model: vm))
        mv.frame = CGRect(x: 0, y: 0, width: StopwatchMetrics.minimalIconSize + 2 * StopwatchMetrics.compactPadding, height: 22)
        self.minimalView = mv

        let ev = NSHostingView(rootView: StopwatchExpandedView(model: vm))
        ev.frame = CGRect(origin: .zero, size: StopwatchMetrics.expandedSize)
        self.expandedView = ev

        self.bridge = connectBridge ? MobileStopwatchBridge() : nil
        if let reply = registry.handle(ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: Self.bundleID))),
           let hello = decodeActivity(HelloReply.self, reply) {
            token = hello.token
        }
        if connectBridge, bridge == nil {
            stopwatchLog.error("MobileTimer MTStopwatchManager unavailable: live Stopwatch disabled")
        }
        bridge?.isLocked = { [weak self] in self?.isLocked() ?? true }
        bridge?.onChange = { [weak self] list in
            guard let self, self.debugOverride == nil else { return }
            self.apply(StopwatchSelection.active(from: list))
        }
    }

    deinit {
        tickTimer?.invalidate()
    }

    func refresh() { bridge?.refresh() }

    func updateExpandedGeometry(_ geometry: IslandGeometry) {
        let obstruction = geometry.clientObstruction
        guard viewModel.obstruction != obstruction else { return }
        pressed = nil
        viewModel.obstruction = obstruction
        if active { publish(viewModel.snapshot) }
    }

    func view(for variant: ActivityVariant) -> NSView? {
        guard active else { return nil }
        switch variant {
        case .compactLeading: return leadingView
        case .compactTrailing: return trailingView
        case .minimal: return minimalView
        case .expanded: return expandedView
        }
    }

    func setMode(_ newMode: ActivityMode) {
        guard newMode != mode else { return }
        mode = newMode
        updateTicking()
    }

    func cancelPointer() { pressed = nil }

    func handlePointer(at point: CGPoint, phase: IslandPanel.DragPhase) -> Bool {
        let isRTL = expandedView.userInterfaceLayoutDirection == .rightToLeft
        if phase == .began {
            guard active, let action = StopwatchMetrics.action(at: point, phase: viewModel.snapshot.phase,
                                                               isRTL: isRTL, in: expandedView.frame.size) else { return false }
            pressed = isLocked() ? nil : (action, viewModel.snapshot)
            return true
        }
        guard let (action, expected) = pressed else { return false }
        if phase == .ended {
            pressed = nil
            if !isLocked(),
               StopwatchMetrics.action(at: point, phase: viewModel.snapshot.phase,
                                       isRTL: isRTL, in: expandedView.frame.size) == action {
                if debugOverride != nil {
                    applyDebugAction(action)
                } else {
                    bridge?.perform(action, expected: expected)
                }
            }
        }
        return true
    }

    /// Alarm and Timer take precedence over Stopwatch in the single ClockAngel slot.
    func setSuppressed(_ isSuppressed: Bool) {
        guard suppressed != isSuppressed else { return }
        suppressed = isSuppressed
        publish(suppressed ? nil : latestSnapshot)
    }

    func apply(_ snapshot: StopwatchSnapshot?) {
        latestSnapshot = snapshot
        publish(suppressed ? nil : snapshot)
    }

    /// Debug harness injection (live screenshots/verification without opening Clock.app).
    func setDebugStopwatch(elapsed: Double, laps: [Double] = [], phase: StopwatchPhase = .running) {
        let now = Date()
        let prev = laps.reduce(0, +)
        let currentLap = max(0, elapsed - prev)
        let snap = StopwatchSnapshot(
            id: "debug-stopwatch",
            title: "Stopwatch",
            phase: phase,
            startDate: phase == .running ? now : nil,
            offset: currentLap,
            previousLapsTotalInterval: prev,
            laps: laps
        )
        debugOverride = snap
        apply(snap)
    }

    func clearDebugStopwatch() {
        debugOverride = nil
        apply(nil)
        bridge?.refresh()
    }

    private func applyDebugAction(_ action: StopwatchAction) {
        guard let cur = debugOverride,
              let mutation = StopwatchActionPolicy.mutate(cur, action: action, now: Date()) else { return }
        if mutation.state == StopwatchStateMapper.stateStopped {
            clearDebugStopwatch()
            return
        }
        let next = StopwatchSnapshot(
            id: cur.id, title: cur.title,
            phase: mutation.state == StopwatchStateMapper.stateRunning ? .running : .paused,
            startDate: mutation.startDate, offset: mutation.offset,
            previousLapsTotalInterval: mutation.previousLapsTotalInterval,
            laps: mutation.laps
        )
        debugOverride = next
        apply(next)
    }

    private func publish(_ snapshot: StopwatchSnapshot?) {
        guard token > 0 else { return }
        if snapshot != viewModel.snapshot { pressed = nil }
        guard let snap = snapshot else {
            if active {
                active = false
                updateTicking()
                _ = registry.handle(ActivityMessage.end.rawValue,
                    encodeActivity(EndRequest(token: token, activityID: Self.rawID, dismissAfter: 0)))
            }
            return
        }
        let now = Date()
        viewModel.snapshot = snap
        viewModel.now = now

        let timeStr = StopwatchMetrics.formatCompact(snap.totalInterval(at: now))
        let trailingW = StopwatchMetrics.compactTrailingWidth(for: timeStr)
        trailingView.frame.size = CGSize(width: trailingW, height: sensorHeight)
        lastTrailingWidth = trailingW

        let isRTL = expandedView.userInterfaceLayoutDirection == .rightToLeft
        expandedView.frame.size = StopwatchMetrics.expandedSize(for: snap, at: now,
                                                                obstruction: viewModel.obstruction, isRTL: isRTL)

        let surfaces = buildSurfaces(trailingWidth: trailingW)
        let controls = [
            StopwatchMetrics.primaryButtonFrame(in: expandedView.frame.size, isRTL: isRTL),
            StopwatchMetrics.secondaryButtonFrame(in: expandedView.frame.size, isRTL: isRTL),
        ]
        let rects = controls.map { ActivityRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }

        if !active {
            active = true
            let req = StartRequest(
                token: token, activityID: Self.rawID, kind: "stopwatch",
                priority: .standard, surfaces: surfaces,
                showsOnLockScreen: false, allowsLockScreenExpansion: false,
                interactiveRects: [ActivityVariant.expanded.rawValue: rects]
            )
            _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(req))
        } else {
            let req = UpdateRequest(
                token: token, activityID: Self.rawID, surfaces: surfaces,
                interactiveRects: [ActivityVariant.expanded.rawValue: rects]
            )
            _ = registry.handle(ActivityMessage.update.rawValue, encodeActivity(req))
        }
        updateTicking()
    }

    private func buildSurfaces(trailingWidth: CGFloat) -> [String: ActivitySurface] {
        [
            ActivityVariant.compactLeading.rawValue: ActivitySurface(
                contextID: 0, width: Double(leadingView.frame.width), height: Double(leadingView.frame.height)),
            ActivityVariant.compactTrailing.rawValue: ActivitySurface(
                contextID: 0, width: Double(trailingWidth), height: Double(sensorHeight)),
            ActivityVariant.minimal.rawValue: ActivitySurface(
                contextID: 0, width: Double(minimalView.frame.width), height: Double(minimalView.frame.height)),
            ActivityVariant.expanded.rawValue: ActivitySurface(
                contextID: 0, width: Double(expandedView.frame.width), height: Double(expandedView.frame.height)),
        ]
    }

    private func updateTicking() {
        let needsTick = active && mode != .hidden && viewModel.snapshot.phase == .running
        if needsTick && tickTimer == nil {
            tickTimer = Timer.scheduledTimer(withTimeInterval: StopwatchMetrics.tickInterval, repeats: true) { [weak self] _ in
                self?.tick()
            }
        } else if !needsTick, let t = tickTimer {
            t.invalidate()
            tickTimer = nil
        }
    }

    private func tick() {
        guard active, viewModel.snapshot.phase == .running else { updateTicking(); return }
        let now = Date()
        viewModel.now = now
        let timeStr = StopwatchMetrics.formatCompact(viewModel.snapshot.totalInterval(at: now))
        let w = StopwatchMetrics.compactTrailingWidth(for: timeStr)
        let isRTL = expandedView.userInterfaceLayoutDirection == .rightToLeft
        let newExpandedSize = StopwatchMetrics.expandedSize(for: viewModel.snapshot, at: now,
                                                            obstruction: viewModel.obstruction, isRTL: isRTL)
        let compactChanged = abs(w - lastTrailingWidth) >= 2
        let expandedChanged = newExpandedSize != expandedView.frame.size
        if compactChanged || expandedChanged {
            if compactChanged {
                lastTrailingWidth = w
                trailingView.frame.size = CGSize(width: w, height: sensorHeight)
            }
            if expandedChanged {
                expandedView.frame.size = newExpandedSize
            }
            let controls = [
                StopwatchMetrics.primaryButtonFrame(in: expandedView.frame.size, isRTL: isRTL),
                StopwatchMetrics.secondaryButtonFrame(in: expandedView.frame.size, isRTL: isRTL),
            ]
            let rects = controls.map { ActivityRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
            _ = registry.handle(ActivityMessage.update.rawValue, encodeActivity(
                UpdateRequest(token: token, activityID: Self.rawID,
                              surfaces: buildSurfaces(trailingWidth: lastTrailingWidth),
                              interactiveRects: [ActivityVariant.expanded.rawValue: rects])))
        }
    }
}
