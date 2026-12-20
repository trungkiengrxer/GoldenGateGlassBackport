// Clock Timer Live Activity (27.3 ClockAngel.app -> 26.6 ControlCenter): pure metrics/mapping/selection,
// SwiftUI views matching ClockAngel.arm64e constants, 26.6 MobileTimer (MTTimerManager) observer, and
// an in-process ActivityRegistry client so timers flow through the unified Island Activity API.
import AppKit
import CoreGraphics
import Foundation
import ObjectiveC
import SwiftUI
import os

private let timerLog = Logger(subsystem: "com.goldengate.island", category: "timer")

enum TimerPhase: Equatable {
    case running
    case paused
    case firing
}

struct TimerSnapshot: Equatable {
    let id: String
    let title: String
    let duration: Double
    let remaining: Double
    let fireDate: Date?
    let phase: TimerPhase

    func remainingTime(at now: Date) -> Double {
        switch phase {
        case .firing: return 0
        case .running: return fireDate.map { max(0, $0.timeIntervalSince(now)) } ?? max(0, remaining)
        case .paused: return max(0, remaining)
        }
    }

    func progress(at now: Date) -> Double {
        guard phase != .firing, duration > 0 else { return 0 }
        return min(max(remainingTime(at: now) / duration, 0), 1)
    }
}

enum TimerButtonAction: Equatable {
    case pause
    case resume
    case cancel
    case dismiss
    case repeatTimer
}

/// Constants from 27.3 ClockAngel.arm64e [V] and FOOTAGE-MAC-PROLED.md 7b [V].
enum TimerMetrics {
    // ElementConfiguration default (ClockAngel 0x100031dc4..0x1000320bc) [V]
    static let accentRGB: (r: Double, g: Double, b: Double) = (1.0, 149.0 / 255.0, 0.0)   // #FF9500 (0x100031ecc)
    static let accentColor = Color(.sRGB, red: accentRGB.r, green: accentRGB.g, blue: accentRGB.b, opacity: 1)
    static let accentBackgroundOpacity = 0.30                                             // 0x100031f2c
    static let whiteBackgroundGray = 0.22                                                 // 0x100031f74
    static let pausedTextOpacity = 0.50                                                   // PausedCountdownView 0x100059c60

    static let buttonSize: CGFloat = 38                                                   // 0x1000320a4
    static let buttonSpacing: CGFloat = 8                                                 // TimerControlsView 0x10003c4e8
    static let playPauseFontSize: CGFloat = 20                                            // 0x100031fe0
    static let stopFontSize: CGFloat = 18                                                 // 0x100032030
    static let repeatFontSize: CGFloat = 20                                               // 0x10003207c

    // TimerAnimationMetrics default (ClockAngel 0x10002e714..0x10002e71c) [V]
    static let ringSize: CGFloat = 18
    static let ringStrokeWidth: CGFloat = 2
    static let ringArmLength: CGFloat = 4
    static let ringPauseIconSize: CGFloat = 9
    static func ringTrackOpacity(paused: Bool) -> Double { paused ? 0.15 : 0.30 }         // 0x10002f97c, 0x10002fae0
    static func ringArcOpacity(paused: Bool) -> Double { paused ? 0.30 : 1.0 }

    // Compact & minimal surfaces (timer-compact-left.ca / timer-compressed-center.ca 22x22, 0x100038460) [V]
    static let minimalSize = CGSize(width: 22, height: 22)
    static func compactLeadingSize(sensorHeight: CGFloat) -> CGSize { CGSize(width: 22, height: sensorHeight) }
    static func compactTrailingFontSize(hasHours: Bool) -> CGFloat { hasHours ? 12 : 13 }

    // Expanded layout (ClockAngel 0x10003befc, 0x10002dc34..0x10002dce4, FOOTAGE-MAC-PROLED 7b) [V]
    static let expandedSize = CGSize(width: 260, height: 63)
    static let expandedHorizontalPadding: CGFloat = 11
    static let labelDigitsSpacing: CGFloat = 7
    static let controlsToTextGap: CGFloat = 8
    static let fontTiers: [(digits: CGFloat, label: CGFloat)] = [
        (48, 17), (38, 17), (30, 17), (24, 15), (20, 13), (17, 12),
    ]

    static let tickInterval: TimeInterval = 0.05           // ClockAngel TimelineCountdownView 0x100058f60 [V]
    static let numericTransitionDuration: Double = 0.5     // ClockAngel RunningCountdownView 0x10005910c [V]
    static let numericTransitionKey = "GGIsland.timerNumericTransition"

    /// Enables `.contentTransition(.numericText(countsDown: true))` on countdown digits (default false, matching
    /// 27.3 ClockAngel's instant tick; enable with `defaults write -g GGIsland.timerNumericTransition -bool YES`).
    static func numericTransitionEnabled(_ d: UserDefaults = .standard) -> Bool {
        d.bool(forKey: numericTransitionKey)
    }

    /// Countdown string matching Clock.app 26.6 (`_round` 0x100025cc2) and ClockAngel 27.3 (`fcvtau`/`frinta`
    /// 0x100001f98, 0x10005a3ac): nearest integer (ties away from zero), clamped >= 1 when paused with remaining > 0.
    static func formatCountdown(_ seconds: Double, firing: Bool = false, paused: Bool = false) -> String {
        if firing || !seconds.isFinite || seconds <= 0 { return "0:00" }
        let rounded = Int(seconds.rounded())
        let total = paused ? max(1, rounded) : max(0, rounded)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func compactTrailingWidth(for timeString: String) -> CGFloat {
        let size = compactTrailingFontSize(hasHours: timeString.filter { $0 == ":" }.count >= 2)
        let font = roundedMonospacedFont(size: size, weight: .medium)
        let w = (timeString as NSString).size(withAttributes: [.font: font]).width
        return ceil(w) + 2
    }

    /// Selects the largest ClockAngel font tier (0x10002dc34..0x10002dce4) whose label + 7 pt gap + digits fits.
    static func selectExpandedTier(timeString: String, label: String, in containerWidth: CGFloat = expandedSize.width) -> (digits: CGFloat, label: CGFloat) {
        let controlsWidth = buttonSize * 2 + buttonSpacing
        let maxWidth = max(1, containerWidth - expandedHorizontalPadding * 2 - controlsWidth - controlsToTextGap)
        for tier in fontTiers {
            let digitsFont = roundedMonospacedFont(size: tier.digits, weight: .light)
            let labelFont = NSFont.systemFont(ofSize: tier.label, weight: .medium)
            let dw = (timeString as NSString).size(withAttributes: [.font: digitsFont]).width
            let lw = label.isEmpty ? 0 : (label as NSString).size(withAttributes: [.font: labelFont]).width + labelDigitsSpacing
            if ceil(dw + lw) <= maxWidth { return tier }
        }
        return fontTiers.last!
    }

    static func primaryButtonFrame(in size: CGSize = expandedSize) -> CGRect {
        CGRect(x: expandedHorizontalPadding, y: (size.height - buttonSize) / 2, width: buttonSize, height: buttonSize)
    }

    static func secondaryButtonFrame(in size: CGSize = expandedSize) -> CGRect {
        CGRect(x: expandedHorizontalPadding + buttonSize + buttonSpacing, y: (size.height - buttonSize) / 2,
               width: buttonSize, height: buttonSize)
    }

    static func expandedSize(phase: TimerPhase, obstruction: CGRect?, rtl: Bool) -> CGSize {
        let top = (expandedSize.height - buttonSize) / 2
        guard let obstruction, obstruction.maxY > top, obstruction.minY < top + buttonSize else { return expandedSize }
        let left = (phase != .firing) != rtl
        let extent = left ? -obstruction.minX : obstruction.maxX
        let required = 2 * (extent + expandedHorizontalPadding + 2 * buttonSize + buttonSpacing)
        return CGSize(width: min(IslandGeometry.maximumExpandedWidth, max(expandedSize.width, required)), height: expandedSize.height)
    }

    static func controls(phase: TimerPhase, in size: CGSize = expandedSize, rtl: Bool) -> [CGRect] {
        let frames = [primaryButtonFrame(in: size), secondaryButtonFrame(in: size)]
        let shift = phase == .firing ? size.width - expandedHorizontalPadding - frames[1].maxX : 0
        return frames.map { frame in
            var rect = frame.offsetBy(dx: shift, dy: 0)
            if rtl { rect.origin.x = size.width - rect.maxX }
            return rect
        }
    }

    /// Hit-tests expanded Timer controls (top-left origin). Returns nil outside buttons so the host collapses.
    static func buttonAction(at point: CGPoint, phase: TimerPhase, in size: CGSize = expandedSize, rtl: Bool = false) -> TimerButtonAction? {
        let frames = controls(phase: phase, in: size, rtl: rtl)
        if frames[0].contains(point) {
            switch phase {
            case .running: return .pause
            case .paused: return .resume
            case .firing: return .repeatTimer
            }
        }
        if frames[1].contains(point) {
            return phase == .firing ? .dismiss : .cancel
        }
        return nil
    }

    private static func roundedMonospacedFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        if let desc = base.fontDescriptor.withDesign(.rounded), let rounded = NSFont(descriptor: desc, size: size) {
            return rounded
        }
        return base
    }
}

/// Maps 26.6 MobileTimer MTTimer fields (MTTimerState: 0=Unknown, 1=Stopped, 2=Paused, 3=Running) to TimerSnapshot.
enum TimerStateMapper {
    static let stateStopped: UInt64 = 1
    static let statePaused: UInt64 = 2
    static let stateRunning: UInt64 = 3

    static func map(id: String, state: UInt64, duration: Double, remaining: Double,
                    fireDate: Date?, isFiring: Bool, title: String?, hasDefaultTitle: Bool) -> TimerSnapshot? {
        let phase: TimerPhase
        if isFiring {
            phase = .firing
        } else if state == stateRunning {
            phase = .running
        } else if state == statePaused {
            phase = .paused
        } else {
            return nil
        }
        let cleaned = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = (hasDefaultTitle || cleaned.isEmpty) ? "Timer" : cleaned
        return TimerSnapshot(id: id, title: label, duration: max(0, duration),
                             remaining: max(0, remaining), fireDate: phase == .running ? fireDate : nil, phase: phase)
    }
}

/// Multi-timer ranking: firing alert > soonest running timer > smallest remaining paused timer.
enum TimerSelection {
    static func active(from timers: [TimerSnapshot], now: Date) -> TimerSnapshot? {
        guard !timers.isEmpty else { return nil }
        let sorted = timers.sorted { a, b in
            let ra = rank(a.phase), rb = rank(b.phase)
            if ra != rb { return ra > rb }
            let ta = a.remainingTime(at: now), tb = b.remainingTime(at: now)
            if ta != tb { return ta < tb }
            return a.id < b.id
        }
        return sorted.first
    }

    private static func rank(_ p: TimerPhase) -> Int {
        switch p {
        case .firing: return 2
        case .running: return 1
        case .paused: return 0
        }
    }
}

// MARK: - SwiftUI Views (27.3 ClockAngel layout)

final class TimerViewModel: ObservableObject {
    @Published var expandedSize = TimerMetrics.expandedSize
    @Published var snapshot: TimerSnapshot
    @Published var now: Date

    init(snapshot: TimerSnapshot, now: Date = Date()) {
        self.snapshot = snapshot
        self.now = now
    }
}

struct TimerCountdownRing: View {
    var progress: Double
    var phase: TimerPhase

    var body: some View {
        let m = TimerMetrics.self
        let paused = phase == .paused
        let clamped = min(max(progress, 0), 1)
        ZStack {
            Circle()
                .stroke(m.accentColor.opacity(m.ringTrackOpacity(paused: paused)), lineWidth: m.ringStrokeWidth)
            if phase != .firing {
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(m.accentColor.opacity(m.ringArcOpacity(paused: paused)),
                            style: StrokeStyle(lineWidth: m.ringStrokeWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if phase == .running {
                Capsule()
                    .fill(m.accentColor)
                    .frame(width: m.ringStrokeWidth, height: m.ringArmLength)
                    .offset(y: -(m.ringArmLength / 2))
            } else if phase == .paused {
                Image(systemName: "pause.fill")
                    .font(.system(size: m.ringPauseIconSize, weight: .semibold))
                    .foregroundStyle(m.accentColor)
            } else {
                Image(systemName: "alarm.fill")
                    .font(.system(size: m.ringPauseIconSize + 1, weight: .semibold))
                    .foregroundStyle(m.accentColor)
            }
        }
        .frame(width: m.ringSize, height: m.ringSize)
    }
}

struct TimerCompactLeadingView: View {
    @ObservedObject var model: TimerViewModel
    var sensorHeight: CGFloat

    var body: some View {
        TimerCountdownRing(progress: model.snapshot.progress(at: model.now), phase: model.snapshot.phase)
            .frame(width: TimerMetrics.compactLeadingSize(sensorHeight: sensorHeight).width, height: sensorHeight)
    }
}

private extension View {
    @ViewBuilder
    func timerNumericTransition(value: String) -> some View {
        if TimerMetrics.numericTransitionEnabled() {
            self
                .contentTransition(.numericText(countsDown: true))
                .animation(.easeInOut(duration: TimerMetrics.numericTransitionDuration), value: value)
        } else {
            self
        }
    }
}

struct TimerCompactTrailingView: View {
    @ObservedObject var model: TimerViewModel
    var sensorHeight: CGFloat

    var body: some View {
        let s = model.snapshot
        let text = TimerMetrics.formatCountdown(s.remainingTime(at: model.now),
                                                firing: s.phase == .firing,
                                                paused: s.phase == .paused)
        let hasHours = text.filter { $0 == ":" }.count >= 2
        Text(text)
            .font(.system(size: TimerMetrics.compactTrailingFontSize(hasHours: hasHours), weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(s.phase == .firing ? Color.red : TimerMetrics.accentColor.opacity(s.phase == .paused ? TimerMetrics.pausedTextOpacity : 1))
            .lineLimit(1)
            .timerNumericTransition(value: text)
            .frame(height: sensorHeight)
    }
}

struct TimerMinimalView: View {
    @ObservedObject var model: TimerViewModel

    var body: some View {
        TimerCountdownRing(progress: model.snapshot.progress(at: model.now), phase: model.snapshot.phase)
            .frame(width: TimerMetrics.minimalSize.width, height: TimerMetrics.minimalSize.height)
    }
}

struct TimerExpandedView: View {
    @ObservedObject var model: TimerViewModel

    var body: some View {
        let m = TimerMetrics.self
        let s = model.snapshot
        let timeStr = m.formatCountdown(s.remainingTime(at: model.now),
                                        firing: s.phase == .firing,
                                        paused: s.phase == .paused)
        let tier = m.selectExpandedTier(timeString: timeStr, label: s.title, in: model.expandedSize.width)
        let primarySymbol: String = s.phase == .running ? "pause.fill" : (s.phase == .paused ? "play.fill" : "arrow.clockwise")
        let primaryFontSize = s.phase == .firing ? m.repeatFontSize : m.playPauseFontSize

        HStack(alignment: .center, spacing: 0) {
            if s.phase == .firing {
                // ClockAngel 0x10003a390/0x10003aaf4 -> 0x10003a570, weight 0x10003a788, inset 0x10003a858.
                ViewThatFits(in: .horizontal) {
                    Text(s.title).font(.system(size: 21, weight: .regular)).fixedSize()
                    Text(s.title).font(.system(size: 18, weight: .regular)).lineLimit(1)
                }
                .padding(.leading, 5)
                .foregroundStyle(m.accentColor)
                Spacer(minLength: m.controlsToTextGap)
            }
            HStack(alignment: .center, spacing: m.buttonSpacing) {
                ZStack {
                    Circle().fill(m.accentColor.opacity(m.accentBackgroundOpacity))
                    Image(systemName: primarySymbol)
                        .font(.system(size: primaryFontSize, weight: .medium))
                        .foregroundStyle(m.accentColor)
                        .offset(x: s.phase == .paused ? 1 : 0)
                }
                .frame(width: m.buttonSize, height: m.buttonSize)

                ZStack {
                    Circle().fill(Color(.sRGB, white: m.whiteBackgroundGray, opacity: 1))
                    Image(systemName: "xmark")
                        .font(.system(size: m.stopFontSize, weight: .medium))
                        .foregroundStyle(Color.white)
                }
                .frame(width: m.buttonSize, height: m.buttonSize)
            }

            if s.phase != .firing {
                Spacer(minLength: m.controlsToTextGap)
                HStack(alignment: .firstTextBaseline, spacing: m.labelDigitsSpacing) {
                    Text(s.title)
                        .font(.system(size: tier.label, weight: .medium))
                        .foregroundStyle(m.accentColor)
                        .lineLimit(1)
                    Text(timeStr)
                        .font(.system(size: tier.digits, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(m.accentColor.opacity(s.phase == .paused ? m.pausedTextOpacity : 1))
                        .lineLimit(1)
                        .timerNumericTransition(value: timeStr)
                }
            }
        }
        .padding(.horizontal, m.expandedHorizontalPadding)
        .frame(width: model.expandedSize.width, height: model.expandedSize.height)
    }
}

// MARK: - 26.6 MobileTimer (MTTimerManager) Bridge

/// Event-driven observer of macOS 26.6 MobileTimer (MTTimerManager). Works inside ControlCenter (which holds
/// com.apple.private.mobiletimerd) even when Clock.app is closed; zero polling.
final class MobileTimerBridge {
    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString, symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        let handle = dlopen("/System/Library/PrivateFrameworks/MobileTimer.framework/MobileTimer", RTLD_LAZY)
        guard handle != nil else { return "MobileTimer unavailable" }
        // island.tsv I05/I06 named methods rows 152-184; NAFuture.addSuccessBlock: row 212.
        if let failure = ggMethodsFailure(classes("MTTimerManager"), [
            ("init", "@16@0:8"), ("notificationCenter", "@16@0:8"), ("timers", "@16@0:8"),
            ("removeTimer:", "@24@0:8@16"), ("dismissTimerWithIdentifier:", "@24@0:8@16"),
            ("repeatTimerWithIdentifier:", "@24@0:8@16"), ("updateTimer:", "@24@0:8@16")
        ]) { return failure }
        if let failure = ggMethodsFailure(classes("MTTimer"), [
            ("timerIDString", "@16@0:8"), ("state", "Q16@0:8"), ("duration", "d16@0:8"),
            ("remainingTime", "d16@0:8"), ("fireDate", "@16@0:8"), ("isFiring", "c16@0:8"),
            ("title", "@16@0:8"), ("hasDefaultTitle", "c16@0:8"), ("isCurrentTimer", "c16@0:8"),
            ("timerByUpdatingWithState:", "@24@0:8Q16")
        ]) { return failure }
        if let failure = ggMethodFailure(classes("NAFuture"), "addSuccessBlock:", "@24@0:8@?16") { return failure }
        // island.tsv I07 MTTimerManager* CFString rows 196-210 (literal equals symbol spelling).
        return ggStringConstantFailure(handle, notificationNames.map(\.rawValue), symbols: symbols)
    }
    private static let notificationNames: [Notification.Name] = [
        "MTTimerManagerTimersAdded",
        "MTTimerManagerTimersUpdated",
        "MTTimerManagerTimersRemoved",
        "MTTimerManagerTimerFired",
        "MTTimerManagerFiringTimerChanged",
        "MTTimerManagerFiringTimerDismissed",
        "MTTimerManagerStateReset",
        "MTTimerManagerNextTimerChanged",
    ].map { Notification.Name($0) }

    private let manager: NSObject
    private var observers: [NSObjectProtocol] = []
    private var rawTimers: [String: NSObject] = [:]
    var onChange: (([TimerSnapshot]) -> Void)?

    init?() {
        guard Self.compatibilityFailure() == nil,
              let cls = NSClassFromString("MTTimerManager") as? NSObject.Type else {
            return nil
        }
        let mgr = cls.init()
        self.manager = mgr
        let nc = (mgr.value(forKey: "notificationCenter") as? NotificationCenter) ?? NotificationCenter.default
        for name in Self.notificationNames {
            let tok = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            }
            observers.append(tok)
        }
        refresh()
    }

    deinit {
        let nc = (manager.value(forKey: "notificationCenter") as? NotificationCenter) ?? NotificationCenter.default
        for tok in observers { nc.removeObserver(tok) }
    }

    private var refreshGeneration: UInt64 = 0

    func refresh() {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        guard let future = manager.perform(NSSelectorFromString("timers"))?.takeUnretainedValue() as? NSObject else { return }
        let successSel = NSSelectorFromString("addSuccessBlock:")
        guard future.responds(to: successSel) else { return }
        let block: @convention(block) (AnyObject?) -> Void = { [weak self] result in
            guard let list = result as? [NSObject] else { return }
            DispatchQueue.main.async {
                guard let self, self.refreshGeneration == generation else { return }
                self.apply(list)
            }
        }
        _ = future.perform(successSel, with: block)
    }

    private func apply(_ list: [NSObject]) {
        var raw: [String: NSObject] = [:]
        var snapshots: [TimerSnapshot] = []
        for obj in list {
            guard let id = obj.value(forKey: "timerIDString") as? String else { continue }
            raw[id] = obj
            let state = (obj.value(forKey: "state") as? NSNumber)?.uint64Value ?? 0
            let duration = (obj.value(forKey: "duration") as? NSNumber)?.doubleValue ?? 0
            let remaining = (obj.value(forKey: "remainingTime") as? NSNumber)?.doubleValue ?? 0
            let fireDate = obj.value(forKey: "fireDate") as? Date
            let isFiring = (obj.value(forKey: "firing") as? NSNumber)?.boolValue ?? false
            let title = obj.value(forKey: "title") as? String
            let hasDefaultTitle = (obj.value(forKey: "hasDefaultTitle") as? NSNumber)?.boolValue ?? true
            if let snap = TimerStateMapper.map(id: id, state: state, duration: duration, remaining: remaining,
                                               fireDate: fireDate, isFiring: isFiring, title: title, hasDefaultTitle: hasDefaultTitle) {
                snapshots.append(snap)
            }
        }
        rawTimers = raw
        onChange?(snapshots)
    }

    func perform(_ action: TimerButtonAction, id: String) {
        switch action {
        case .pause:
            updateState(id: id, state: TimerStateMapper.statePaused)
        case .resume:
            updateState(id: id, state: TimerStateMapper.stateRunning)
        case .cancel:
            guard let obj = rawTimers[id] else { return }
            let isCurrent = (obj.value(forKey: "isCurrentTimer") as? NSNumber)?.boolValue ?? true
            if isCurrent {
                updateState(id: id, state: TimerStateMapper.stateStopped)
            } else {
                _ = manager.perform(NSSelectorFromString("removeTimer:"), with: obj)
            }
        case .dismiss:
            _ = manager.perform(NSSelectorFromString("dismissTimerWithIdentifier:"), with: id as NSString)
        case .repeatTimer:
            _ = manager.perform(NSSelectorFromString("repeatTimerWithIdentifier:"), with: id as NSString)
        }
    }

    private func updateState(id: String, state: UInt64) {
        guard let obj = rawTimers[id] else { return }
        typealias UpdateStateFn = @convention(c) (AnyObject, Selector, UInt64) -> Unmanaged<AnyObject>?
        let sel = NSSelectorFromString("timerByUpdatingWithState:")
        guard let imp = class_getMethodImplementation(type(of: obj), sel) else { return }
        let fn = unsafeBitCast(imp, to: UpdateStateFn.self)
        guard let updated = fn(obj, sel, state)?.takeUnretainedValue() as? NSObject else { return }
        _ = manager.perform(NSSelectorFromString("updateTimer:"), with: updated)
    }
}

// MARK: - In-Process Activity API Client

/// Publishes the active Clock timer through IslandHost's ActivityRegistry (`com.apple.ClockAngel`, kind `"timer"`).
/// Uses local hosted views in IslandHost (no extra off-screen windows or same-thread CFMessagePort deadlock).
final class TimerActivityClient {
    static let bundleID = "com.apple.ClockAngel"
    static let rawActivityID = "clock-timer"

    private let registry: ActivityRegistry
    private let sensorHeight: CGFloat
    private let bridge: MobileTimerBridge?
    private var token: UInt64 = 0
    private var active = false
    private var mode: ActivityMode = .hidden
    private var tickTimer: Timer?
    private var lastTrailingWidth: CGFloat = 0
    private var lastPhase: TimerPhase?
    var isFiring: Bool { active && lastPhase == .firing }
    private var debugOverride: TimerSnapshot?
    private var suppressedByAlarm = false
    private var latestSnapshot: TimerSnapshot?

    private let viewModel: TimerViewModel
    private let leadingView: NSHostingView<TimerCompactLeadingView>
    private let trailingView: NSHostingView<TimerCompactTrailingView>
    private let minimalView: NSHostingView<TimerMinimalView>
    private let expandedView: NSHostingView<TimerExpandedView>

    var onAutoExpand: ((String) -> Void)?
    var onPresenceChange: ((Bool) -> Void)?

    var activityID: String? { token > 0 ? "\(token)/\(Self.rawActivityID)" : nil }

    init(registry: ActivityRegistry, sensorHeight: CGFloat, connectBridge: Bool = true) {
        self.registry = registry
        self.sensorHeight = sensorHeight
        let initial = TimerSnapshot(id: "", title: "Timer", duration: 60, remaining: 60, fireDate: nil, phase: .paused)
        let vm = TimerViewModel(snapshot: initial)
        self.viewModel = vm

        let lv = NSHostingView(rootView: TimerCompactLeadingView(model: vm, sensorHeight: sensorHeight))
        lv.frame = CGRect(origin: .zero, size: TimerMetrics.compactLeadingSize(sensorHeight: sensorHeight))
        self.leadingView = lv

        let tv = NSHostingView(rootView: TimerCompactTrailingView(model: vm, sensorHeight: sensorHeight))
        tv.frame = CGRect(origin: .zero, size: CGSize(width: 36, height: sensorHeight))
        self.trailingView = tv

        let mv = NSHostingView(rootView: TimerMinimalView(model: vm))
        mv.frame = CGRect(origin: .zero, size: TimerMetrics.minimalSize)
        self.minimalView = mv

        let ev = NSHostingView(rootView: TimerExpandedView(model: vm))
        ev.frame = CGRect(origin: .zero, size: TimerMetrics.expandedSize)
        self.expandedView = ev

        self.bridge = connectBridge ? MobileTimerBridge() : nil
        registerHello()
        if connectBridge, bridge == nil {
            timerLog.error("MobileTimer unavailable: live Clock timers disabled")
        }
        bridge?.onChange = { [weak self] list in
            guard let self, self.debugOverride == nil else { return }
            self.apply(TimerSelection.active(from: list, now: Date()))
        }
    }

    deinit {
        tickTimer?.invalidate()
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

    private var obstruction: CGRect?
    func updateExpandedGeometry(_ geometry: IslandGeometry) {
        guard obstruction != geometry.clientObstruction else { return }
        obstruction = geometry.clientObstruction
        cancelPointer()
        if active { publish(latestSnapshot) }
    }

    private var pressed: (id: String, phase: TimerPhase, action: TimerButtonAction)?
    func cancelPointer() { pressed = nil }

    func handlePointer(at point: CGPoint, phase: IslandPanel.DragPhase) -> Bool {
        guard active else { pressed = nil; return false }
        let snap = viewModel.snapshot
        let action = TimerMetrics.buttonAction(at: point, phase: snap.phase, in: viewModel.expandedSize,
                                               rtl: expandedView.userInterfaceLayoutDirection == .rightToLeft)
        switch phase {
        case .began:
            pressed = action.map { (snap.id, snap.phase, $0) }
            return pressed != nil
        case .changed: return pressed != nil
        case .ended: break
        }
        guard let target = pressed else { return false }
        pressed = nil
        guard target.id == snap.id, target.phase == snap.phase, let action, action == target.action else { return true }
        if debugOverride != nil {
            applyDebugAction(action)
        } else {
            bridge?.perform(action, id: snap.id)
        }
        return true
    }

    /// Debug harness injection (for live ControlCenter screenshots without opening Clock.app).
    func setDebugTimer(duration: Double, remaining: Double, phase: TimerPhase, title: String = "Timer") {
        let now = Date()
        let fire = phase == .running ? now.addingTimeInterval(remaining) : nil
        let snap = TimerSnapshot(id: "debug-timer", title: title, duration: duration,
                                 remaining: remaining, fireDate: fire, phase: phase)
        debugOverride = snap
        apply(snap)
    }

    func clearDebugTimer() {
        debugOverride = nil
        apply(nil)
        bridge?.refresh()
    }

    private func applyDebugAction(_ action: TimerButtonAction) {
        guard let cur = debugOverride else { return }
        let now = Date()
        switch action {
        case .pause:
            let rem = cur.remainingTime(at: now)
            setDebugTimer(duration: cur.duration, remaining: rem, phase: .paused, title: cur.title)
        case .resume:
            setDebugTimer(duration: cur.duration, remaining: cur.remaining, phase: .running, title: cur.title)
        case .repeatTimer:
            setDebugTimer(duration: cur.duration, remaining: cur.duration, phase: .running, title: cur.title)
        case .cancel, .dismiss:
            clearDebugTimer()
        }
    }

    private func registerHello() {
        let req = HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: Self.bundleID)
        let data = encodeActivity(req)
        guard let replyData = registry.handle(ActivityMessage.hello.rawValue, data),
              let reply = decodeActivity(HelloReply.self, replyData),
              reply.token > 0 else {
            timerLog.error("failed to register TimerActivityClient with ActivityRegistry")
            return
        }
        token = reply.token
    }

    /// ClockAngel has one registry slot. An alarm temporarily takes it without stopping the actual timer.
    func setSuppressedByAlarm(_ suppressed: Bool) {
        guard suppressedByAlarm != suppressed else { return }
        suppressedByAlarm = suppressed
        publish(suppressed ? nil : latestSnapshot)
    }

    private func apply(_ snapshot: TimerSnapshot?) {
        latestSnapshot = snapshot
        publish(suppressedByAlarm ? nil : snapshot)
    }

    private func publish(_ snapshot: TimerSnapshot?) {
        guard token > 0 else { return }
        guard let snap = snapshot else {
            if active {
                active = false
                lastPhase = nil
                updateTicking()
                _ = registry.handle(ActivityMessage.end.rawValue,
                                    encodeActivity(EndRequest(token: token, activityID: Self.rawActivityID, dismissAfter: 0)))
                onPresenceChange?(false)
            }
            return
        }
        let now = Date()
        let becameActive = !active
        if becameActive { onPresenceChange?(true) }
        let becameFiring = snap.phase == .firing && (lastPhase != .firing || viewModel.snapshot.id != snap.id)
        let priorityChanged = (lastPhase == .firing) != (snap.phase == .firing)
        if lastPhase != snap.phase || viewModel.snapshot.id != snap.id { pressed = nil }
        lastPhase = snap.phase
        viewModel.snapshot = snap
        viewModel.now = now

        let timeStr = TimerMetrics.formatCountdown(snap.remainingTime(at: now),
                                                   firing: snap.phase == .firing,
                                                   paused: snap.phase == .paused)
        let trailingW = TimerMetrics.compactTrailingWidth(for: timeStr)
        trailingView.frame.size = CGSize(width: trailingW, height: sensorHeight)
        lastTrailingWidth = trailingW

        let rtl = expandedView.userInterfaceLayoutDirection == .rightToLeft
        let size = TimerMetrics.expandedSize(phase: snap.phase, obstruction: obstruction, rtl: rtl)
        let resized = viewModel.expandedSize != size
        if resized {
            viewModel.expandedSize = size
            expandedView.frame.size = size
        }
        let surfaces = buildSurfaces(trailingWidth: trailingW)
        let isAlerting = snap.phase == .firing
        let relevance = ClockAngelRelevance.score(for: snap, now: now)
        let priority: ActivityPriority = isAlerting ? .high : .standard
        if !active || priorityChanged || resized {
            active = true
            let controls = TimerMetrics.controls(phase: snap.phase, in: size, rtl: rtl)
                .map { ActivityRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
            let req = StartRequest(token: token, activityID: Self.rawActivityID, kind: "timer",
                                   priority: priority, surfaces: surfaces,
                                   interactiveRects: [ActivityVariant.expanded.rawValue: controls],
                                   isAlerting: isAlerting, relevanceScore: relevance)
            _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(req))
        } else {
            let req = UpdateRequest(token: token, activityID: Self.rawActivityID, surfaces: surfaces,
                                    isAlerting: isAlerting, relevanceScore: relevance)
            _ = registry.handle(ActivityMessage.update.rawValue, encodeActivity(req))
        }
        updateTicking()
        if becameFiring, let id = activityID {
            onAutoExpand?(id)
        }
    }

    private func buildSurfaces(trailingWidth: CGFloat) -> [String: ActivitySurface] {
        let lead = TimerMetrics.compactLeadingSize(sensorHeight: sensorHeight)
        return [
            ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: 0, width: Double(lead.width), height: Double(lead.height)),
            ActivityVariant.compactTrailing.rawValue: ActivitySurface(contextID: 0, width: Double(trailingWidth), height: Double(sensorHeight)),
            ActivityVariant.minimal.rawValue: ActivitySurface(contextID: 0, width: Double(TimerMetrics.minimalSize.width), height: Double(TimerMetrics.minimalSize.height)),
            ActivityVariant.expanded.rawValue: ActivitySurface(contextID: 0, width: viewModel.expandedSize.width, height: viewModel.expandedSize.height),
        ]
    }

    private func updateTicking() {
        let needsTick = active && mode != .hidden && viewModel.snapshot.phase == .running
        if needsTick && tickTimer == nil {
            tickTimer = Timer.scheduledTimer(withTimeInterval: TimerMetrics.tickInterval, repeats: true) { [weak self] _ in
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
        let timeStr = TimerMetrics.formatCountdown(viewModel.snapshot.remainingTime(at: now), firing: false)
        let w = TimerMetrics.compactTrailingWidth(for: timeStr)
        if abs(w - lastTrailingWidth) >= 2 {
            lastTrailingWidth = w
            trailingView.frame.size = CGSize(width: w, height: sensorHeight)
            _ = registry.handle(ActivityMessage.update.rawValue,
                                encodeActivity(UpdateRequest(token: token, activityID: Self.rawActivityID, surfaces: buildSurfaces(trailingWidth: w))))
        }
    }
}
