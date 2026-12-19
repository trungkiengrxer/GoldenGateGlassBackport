// ClockAngel 27.3 Alarm, distinct from Timer. Evidence: docs/ISLAND-ALARM-FACETIME-2026-12-04.md.
import AppKit
import Foundation
import SwiftUI

// The daemon owns scheduling, sound and notification delivery. Never infer firing from a local deadline.
enum AlarmPhase: Equatable { case firing, snoozed }
enum AlarmAction: Equatable { case snooze, dismiss }

struct AlarmSnapshot: Equatable {
    var id: String
    var hour: UInt64
    var minute: UInt64
    var title: String
    var phase: AlarmPhase
    var allowsSnooze: Bool
    var firedDate: Date?
    var snoozeDate: Date?
    func remaining(at now: Date) -> TimeInterval { max(0, snoozeDate?.timeIntervalSince(now) ?? 0) }
}

enum AlarmStateMapper {
    static func map(id: String, hour: UInt64, minute: UInt64, title: String?, firing: Bool,
                    snoozed: Bool, allowsSnooze: Bool, firedDate: Date?, snoozeDate: Date?) -> AlarmSnapshot? {
        guard !id.isEmpty, hour < 24, minute < 60, firing || snoozed else { return nil }
        if !firing {
            guard let snoozeDate, snoozeDate.timeIntervalSinceReferenceDate.isFinite,
                  snoozeDate >= .distantPast, snoozeDate <= .distantFuture else { return nil }
        }
        let cleaned = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AlarmSnapshot(id: id, hour: hour, minute: minute, title: cleaned.isEmpty ? "Alarm" : cleaned,
            phase: firing ? .firing : .snoozed, allowsSnooze: allowsSnooze, firedDate: firedDate, snoozeDate: snoozeDate)
    }
}

enum AlarmSelection {
    static func active(from alarms: [AlarmSnapshot]) -> AlarmSnapshot? {
        guard Set(alarms.map(\.id)).count == alarms.count else { return nil }
        // One ClockAngel activity per app. A ringing alarm takes precedence over a snoozed countdown [I].
        return alarms.sorted {
            if $0.phase != $1.phase { return $0.phase == .firing }
            let a = $0.snoozeDate ?? $0.firedDate ?? .distantPast
            let b = $1.snoozeDate ?? $1.firedDate ?? .distantPast
            return a == b ? $0.id < $1.id : a < b
        }.first
    }
}

enum AlarmActionPolicy {
    // MobileTimerSupport dismissSnoozedAlarm, 0x244474550 / 0x244474658: action 6 [V].
    static func dismissAction(for alarm: AlarmSnapshot) -> UInt64? { alarm.phase == .snoozed ? 6 : nil }
    static func allows(_ action: AlarmAction, expected: AlarmSnapshot, current: AlarmSnapshot) -> Bool {
        guard expected.id == current.id, expected.phase == current.phase,
              current.firedDate?.timeIntervalSinceReferenceDate.isFinite == true,
              expected.firedDate == current.firedDate, expected.snoozeDate == current.snoozeDate else { return false }
        return action == .dismiss || (current.phase == .firing && current.allowsSnooze)
    }
}

enum AlarmMetrics {
    // ClockAngel AlarmExpandedView 0x100046468 [V], Apple official video 100s/FOOTAGE 7b [I size].
    static let expandedSize = CGSize(width: 260, height: 63)
    static let padding: CGFloat = 11
    static let spacing: CGFloat = 8       // AlarmControlsView 0x1000479f0 [V]
    static let titleFont: CGFloat = 16    // 0x100045290 [V]
    static let timeFont: CGFloat = 13     // 0x1000455ec [V]
    static let countdownFont: CGFloat = 35 // 0x1000460dc, 0x4041800000000000 [V]
    static let compactIcon: CGFloat = 20, compactSnoozedIcon: CGFloat = 17 // 0x100043854..0x100043880 [V]
    static let minimalIcon: CGFloat = 15, minimalSnoozedIcon: CGFloat = 13 // 0x1000437cc [V]
    static let expandedIcon: CGFloat = 30 // 0x100044e78 [V]
    static let compactPadding: CGFloat = 5 // 0x1000441e4 / 0x1000437c0 [V]
    static let wiggleAngleRadians: Double = 0.04363323129985824 // +/-2.5 deg (0x100040ff0) [V]
    static let wiggleAnchor = UnitPoint(x: 0.48, y: 0.13) // 0x100041034 [V]
    static let wiggleDuration: Double = 0.05 // 0x100041048 [V]
    static func dismissFrame(in size: CGSize = expandedSize, phase: AlarmPhase = .firing, isRTL: Bool = false) -> CGRect {
        let leading = (phase == .snoozed) != isRTL
        return CGRect(x: leading ? padding : size.width - padding - TimerMetrics.buttonSize,
                      y: (size.height - TimerMetrics.buttonSize) / 2,
                      width: TimerMetrics.buttonSize, height: TimerMetrics.buttonSize)
    }
    static func snoozeFrame(in size: CGSize = expandedSize, isRTL: Bool = false) -> CGRect {
        dismissFrame(in: size, isRTL: isRTL).offsetBy(dx: (isRTL ? 1 : -1) * (TimerMetrics.buttonSize + spacing), dy: 0)
    }
    static func action(at point: CGPoint, snapshot: AlarmSnapshot, isRTL: Bool = false, in size: CGSize = expandedSize) -> AlarmAction? {
        if dismissFrame(in: size, phase: snapshot.phase, isRTL: isRTL).contains(point) { return .dismiss }
        if snapshot.phase == .firing, snapshot.allowsSnooze, snoozeFrame(in: size, isRTL: isRTL).contains(point) { return .snooze }
        return nil
    }
    static func expandedSize(for snapshot: AlarmSnapshot, obstruction: CGRect?, isRTL: Bool) -> CGSize {
        guard let obstruction else { return expandedSize }
        let y = (expandedSize.height - TimerMetrics.buttonSize) / 2
        guard obstruction.maxY > y, obstruction.minY < y + TimerMetrics.buttonSize else { return expandedSize }
        let width = snapshot.phase == .firing && snapshot.allowsSnooze ? 2 * TimerMetrics.buttonSize + spacing : TimerMetrics.buttonSize
        let leading = (snapshot.phase == .snoozed) != isRTL
        // ClockAngel 0x10002c564 clears intersecting controls horizontally; 0x100020d34 grows the surface with 11 pt margins.
        // Solve that width constraint directly for our fixed-size controls instead of a measured preference feedback loop.
        let extent = leading ? -obstruction.minX : obstruction.maxX
        return CGSize(width: min(IslandGeometry.maximumExpandedWidth, max(expandedSize.width, 2 * (extent + padding + width))),
                      height: expandedSize.height)
    }
    static func time(_ snapshot: AlarmSnapshot) -> String {
        var components = DateComponents()
        components.hour = Int(snapshot.hour)
        components.minute = Int(snapshot.minute)
        let calendar = Calendar.current
        guard let date = calendar.date(from: components) else { return "" }
        return date.formatted(.dateTime.hour().minute())
    }
    static func compactTrailingText(for snapshot: AlarmSnapshot, at now: Date) -> String {
        snapshot.phase == .snoozed ? TimerMetrics.formatCountdown(snapshot.remaining(at: now)) : time(snapshot)
    }
    static func compactTrailingWidth(for text: String) -> CGFloat {
        let base = NSFont.monospacedDigitSystemFont(ofSize: timeFont, weight: .medium)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: timeFont) } ?? base
        let w = (text as NSString).size(withAttributes: [.font: font]).width
        return max(1, ceil(w) + compactPadding + 2)
    }
}

final class AlarmViewModel: ObservableObject {
    @Published var snapshot: AlarmSnapshot
    @Published var now = Date()
    @Published var obstruction: CGRect?
    init(_ snapshot: AlarmSnapshot) { self.snapshot = snapshot }
}

struct AlarmIcon: View {
    var snapshot: AlarmSnapshot
    var size: CGFloat
    var body: some View {
        // ClockAngel AlarmIconView 0x100040774: separate FiringAlarmIconView when firing && !snoozed so @State resets across phase transitions.
        if snapshot.phase == .firing {
            FiringAlarmIcon(size: size)
        } else {
            Image(systemName: "zzz")
                .resizable().scaledToFit().fontWeight(.medium)
                .frame(width: size, height: size)
                .foregroundStyle(TimerMetrics.accentColor)
                .accessibilityLabel("Snoozed alarm")
        }
    }
}

private struct FiringAlarmIcon: View {
    var size: CGFloat
    @State private var swung = false
    var body: some View {
        Image(systemName: "alarm.fill")
            .resizable().scaledToFit().fontWeight(.medium)
            .frame(width: size, height: size)
            .foregroundStyle(TimerMetrics.accentColor)
            // ClockAngel FiringAlarmIconView 0x100040ff0..0x100041068: +/-2.5 deg around (0.48, 0.13), linear 0.05s, autoreverses [V].
            .rotationEffect(.radians(swung ? AlarmMetrics.wiggleAngleRadians : -AlarmMetrics.wiggleAngleRadians),
                            anchor: AlarmMetrics.wiggleAnchor)
            .animation(.linear(duration: AlarmMetrics.wiggleDuration).repeatForever(autoreverses: true), value: swung)
            .onAppear {
                swung = false
                DispatchQueue.main.async { swung = true }
            }
            .onDisappear { swung = false }
            .accessibilityLabel("Alarm")
    }
}

struct AlarmCompactTrailing: View {
    @ObservedObject var model: AlarmViewModel
    var body: some View {
        Text(AlarmMetrics.compactTrailingText(for: model.snapshot, at: model.now))
            .font(.system(size: AlarmMetrics.timeFont, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(TimerMetrics.accentColor)
            .lineLimit(1)
            .padding(.trailing, AlarmMetrics.compactPadding)
    }
}

struct AlarmExpanded: View {
    @ObservedObject var model: AlarmViewModel
    @Environment(\.layoutDirection) private var direction
    var body: some View {
        let snapshot = model.snapshot
        let size = AlarmMetrics.expandedSize(for: snapshot, obstruction: model.obstruction, isRTL: direction == .rightToLeft)
        HStack(spacing: AlarmMetrics.spacing) {
            if snapshot.phase == .snoozed {
                // ClockAngel 0x10004425c: controls precede Spacer and Snooze/countdown.
                alarmButton("xmark", accent: false).accessibilityLabel("Dismiss")
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Snooze").font(.system(size: AlarmMetrics.timeFont)) // 0x100045d48 [V]
                    Text(TimerMetrics.formatCountdown(snapshot.remaining(at: model.now)))
                        .font(.system(size: AlarmMetrics.countdownFont, weight: .light, design: .rounded).monospacedDigit())
                }
                .lineLimit(1).foregroundStyle(TimerMetrics.accentColor)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    AlarmIcon(snapshot: snapshot, size: AlarmMetrics.expandedIcon)
                    Text(snapshot.title).font(.system(size: AlarmMetrics.titleFont, weight: .medium)).lineLimit(1)
                    Text(AlarmMetrics.time(snapshot))
                        .font(.system(size: AlarmMetrics.timeFont, design: .rounded).monospacedDigit()).lineLimit(1)
                }
                .foregroundStyle(TimerMetrics.accentColor)
                Spacer(minLength: 0)
                if snapshot.allowsSnooze {
                    alarmButton("zzz", accent: true).accessibilityLabel("Snooze")
                }
                alarmButton("xmark", accent: false).accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, AlarmMetrics.padding)
        .frame(width: size.width, height: size.height)
    }
    private func alarmButton(_ symbol: String, accent: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: TimerMetrics.stopFontSize, weight: .medium))
            .foregroundStyle(accent ? TimerMetrics.accentColor : .white)
            .frame(width: TimerMetrics.buttonSize, height: TimerMetrics.buttonSize)
            .background(accent ? TimerMetrics.accentColor.opacity(TimerMetrics.accentBackgroundOpacity)
                        : Color(.sRGB, white: TimerMetrics.whiteBackgroundGray, opacity: 1), in: Circle())
    }
}

/// Event-driven MobileTimer observer. Sound, scheduling and notifications remain entirely daemon-owned.
final class MobileAlarmBridge {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/MobileTimer.framework/MobileTimer", RTLD_LAZY)
    private static let notifications = ["MTAlarmManagerAlarmsAdded", "MTAlarmManagerAlarmsUpdated",
        "MTAlarmManagerAlarmsRemoved", "MTAlarmManagerAlarmsChanged", "MTAlarmManagerAlarmFired",
        "MTAlarmManagerFiringAlarmChanged", "MTAlarmManagerFiringAlarmDismissed", "MTAlarmManagerStateReset"]
    private static let fields = [("alarmIDString", "@16@0:8"), ("hour", "Q16@0:8"), ("minute", "Q16@0:8"),
        ("title", "@16@0:8"), ("isFiring", "c16@0:8"), ("isSnoozed", "c16@0:8"), ("allowsSnooze", "c16@0:8"),
        ("firedDate", "@16@0:8"), ("snoozeFireDate", "@16@0:8")]
    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString, symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        guard handle != nil else { return "MobileTimer unavailable" }
        if let failure = ggMethodsFailure(classes("MTAlarmManager"), [("init", "@16@0:8"), ("notificationCenter", "@16@0:8"),
            ("alarms", "@16@0:8"), ("dismissAlarmWithIdentifier:", "@24@0:8@16"),
            ("dismissAlarmWithIdentifier:dismissAction:", "@32@0:8@16Q24"),
            ("snoozeAlarmWithIdentifier:", "@24@0:8@16")]) { return failure }
        if let failure = ggMethodsFailure(classes("MTAlarm"), fields) { return failure }
        if let failure = ggMethodsFailure(classes("NAFuture"), [("addSuccessBlock:", "@24@0:8@?16"),
            ("addFailureBlock:", "@24@0:8@?16")]) { return failure }
        return ggStringConstantFailure(handle, notifications, symbols: symbols)
    }
    private let manager: NSObject
    private let notificationCenter: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var generation: UInt64 = 0
    var onChange: (([AlarmSnapshot]) -> Void)?
    var isLocked: () -> Bool = { true }

    init?() {
        guard Self.compatibilityFailure() == nil, let cls = NSClassFromString("MTAlarmManager") as? NSObject.Type else { return nil }
        let manager = cls.init()
        guard let center = manager.value(forKey: "notificationCenter") as? NotificationCenter else { return nil }
        self.manager = manager
        notificationCenter = center
        for name in Self.notifications {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        }
    }
    deinit { observers.forEach(notificationCenter.removeObserver) }

    static func snapshot(_ alarm: NSObject) -> AlarmSnapshot? {
        guard ggMethodsFailure(type(of: alarm), fields) == nil,
              let id = alarm.value(forKey: "alarmIDString") as? String,
              let hour = alarm.value(forKey: "hour") as? NSNumber,
              let minute = alarm.value(forKey: "minute") as? NSNumber else { return nil }
        return AlarmStateMapper.map(id: id, hour: hour.uint64Value, minute: minute.uint64Value,
            title: alarm.value(forKey: "title") as? String,
            firing: (alarm.value(forKey: "isFiring") as? NSNumber)?.boolValue == true,
            snoozed: (alarm.value(forKey: "isSnoozed") as? NSNumber)?.boolValue == true,
            allowsSnooze: (alarm.value(forKey: "allowsSnooze") as? NSNumber)?.boolValue == true,
            firedDate: alarm.value(forKey: "firedDate") as? Date, snoozeDate: alarm.value(forKey: "snoozeFireDate") as? Date)
    }
    private func read(_ completion: @escaping ([NSObject]?) -> Void) {
        observe(manager.perform(NSSelectorFromString("alarms"))?.takeUnretainedValue() as? NSObject) { result in
            completion(result as? [NSObject])
        }
    }
    private func observe(_ future: NSObject?, completion: @escaping (AnyObject?) -> Void) {
        guard let future,
              ggMethodsFailure(type(of: future), [("addSuccessBlock:", "@24@0:8@?16"), ("addFailureBlock:", "@24@0:8@?16")]) == nil else {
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
        read { [weak self] alarms in
            guard let self, requested == self.generation else { return }
            // A rejected/failed query removes stale presentation; it never starts a local alarm fallback.
            self.onChange?(alarms?.compactMap(Self.snapshot) ?? [])
        }
    }
    func perform(_ action: AlarmAction, expected: AlarmSnapshot) {
        guard !isLocked() else { return }
        read { [weak self] alarms in
            guard let self, !self.isLocked(), let alarms else { return }
            let matches = alarms.compactMap(Self.snapshot).filter { $0.id == expected.id }
            guard matches.count == 1, let current = matches.first,
                  AlarmActionPolicy.allows(action, expected: expected, current: current) else { return }
            // Wait for the daemon, never predict success.
            self.observe(Self.submit(action, snapshot: current, manager: self.manager)) { [weak self] _ in self?.refresh() }
        }
    }
    static func submit(_ action: AlarmAction, snapshot: AlarmSnapshot, manager: NSObject) -> NSObject? {
        // Native actions take alarmIDString, not alarmID/NSUUID.
        if action == .dismiss, let dismissAction = AlarmActionPolicy.dismissAction(for: snapshot) {
            let name = "dismissAlarmWithIdentifier:dismissAction:"
            guard ggMethodFailure(type(of: manager), name, "@32@0:8@16Q24") == nil,
                  let method = class_getInstanceMethod(type(of: manager), NSSelectorFromString(name)) else { return nil }
            typealias Dismiss = @convention(c) (AnyObject, Selector, NSString, UInt64) -> AnyObject?
            return unsafeBitCast(method_getImplementation(method), to: Dismiss.self)(
                manager, NSSelectorFromString(name), snapshot.id as NSString, dismissAction) as? NSObject
        }
        let name = action == .snooze ? "snoozeAlarmWithIdentifier:" : "dismissAlarmWithIdentifier:"
        guard ggMethodFailure(type(of: manager), name, "@24@0:8@16") == nil else { return nil }
        return manager.perform(NSSelectorFromString(name), with: snapshot.id as NSString)?.takeUnretainedValue() as? NSObject
    }
}

/// In-process client using the existing generic registry, like TimerActivityClient. No extra windows or IPC.
final class AlarmActivityClient {
    static let bundleID = TimerActivityClient.bundleID
    private static let rawID = "clock-alarm"
    private let registry: ActivityRegistry
    private let bridge: MobileAlarmBridge?
    private let sensorHeight: CGFloat
    private var token: UInt64 = 0
    private var active = false
    private var mode: ActivityMode = .hidden
    private var timer: Timer?
    private var lastTrailingWidth: CGFloat = 0
    private var pressed: (AlarmAction, AlarmSnapshot)?
    private let model: AlarmViewModel
    private let leading: NSHostingView<AnyView>
    private let trailing: NSHostingView<AlarmCompactTrailing>
    private let minimal: NSHostingView<AnyView>
    private let expanded: NSHostingView<AlarmExpanded>
    var onPresenceChange: ((Bool) -> Void)?
    var onAutoExpand: ((String) -> Void)?
    var isLocked: () -> Bool = { true }
    var activityID: String? { active ? "\(token)/\(Self.rawID)" : nil }
    var activePhase: AlarmPhase? { active ? model.snapshot.phase : nil }

    init(registry: ActivityRegistry, sensorHeight: CGFloat, connectBridge: Bool = true) {
        self.registry = registry
        self.sensorHeight = sensorHeight
        let initial = AlarmSnapshot(id: "", hour: 0, minute: 0, title: "Alarm", phase: .firing,
            allowsSnooze: false, firedDate: nil, snoozeDate: nil)
        let model = AlarmViewModel(initial)
        self.model = model
        leading = NSHostingView(rootView: AnyView(EmptyView()))
        minimal = NSHostingView(rootView: AnyView(EmptyView()))
        trailing = NSHostingView(rootView: AlarmCompactTrailing(model: model))
        expanded = NSHostingView(rootView: AlarmExpanded(model: model))
        expanded.frame.size = AlarmMetrics.expandedSize
        bridge = connectBridge ? MobileAlarmBridge() : nil
        if let reply = registry.handle(ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: Self.bundleID))),
           let hello = decodeActivity(HelloReply.self, reply) { token = hello.token }
        bridge?.isLocked = { [weak self] in self?.isLocked() ?? true }
        bridge?.onChange = { [weak self] alarms in self?.apply(AlarmSelection.active(from: alarms)) }
    }
    deinit { timer?.invalidate() }
    func refresh() { bridge?.refresh() }
    func updateExpandedGeometry(_ geometry: IslandGeometry) {
        let obstruction = geometry.clientObstruction
        guard model.obstruction != obstruction else { return }
        pressed = nil
        model.obstruction = obstruction
        if active { apply(model.snapshot) }
    }
    func view(for variant: ActivityVariant) -> NSView? { active ? viewForSurface(variant) : nil }
    func setMode(_ mode: ActivityMode) { self.mode = mode; updateTicking() }
    func cancelPointer() { pressed = nil }
    func handlePointer(at point: CGPoint, phase: IslandPanel.DragPhase) -> Bool {
        if phase == .began {
            guard active, let action = AlarmMetrics.action(at: point, snapshot: model.snapshot, isRTL: expanded.userInterfaceLayoutDirection == .rightToLeft, in: expanded.frame.size) else { return false }
            pressed = isLocked() ? nil : (action, model.snapshot)
            return true
        }
        guard let (action, expected) = pressed else { return false }
        if phase == .ended {
            pressed = nil
            if !isLocked(), AlarmMetrics.action(at: point, snapshot: model.snapshot, isRTL: expanded.userInterfaceLayoutDirection == .rightToLeft, in: expanded.frame.size) == action {
                bridge?.perform(action, expected: expected)
            }
        }
        return true
    }
    // The bridge and maintained tests use the same state path, never a fake daemon or scheduled firing.
    func apply(_ snapshot: AlarmSnapshot?) {
        guard token > 0 else { return }
        if snapshot != model.snapshot { pressed = nil }
        guard let snapshot else {
            if active {
                active = false
                _ = registry.handle(ActivityMessage.end.rawValue,
                    encodeActivity(EndRequest(token: token, activityID: Self.rawID, dismissAfter: 0)))
                updateTicking()
                onPresenceChange?(false)
            }
            return
        }
        let newAlarm = !active || snapshot.id != model.snapshot.id || snapshot.firedDate != model.snapshot.firedDate
        let firing = snapshot.phase == .firing && (!active || model.snapshot.phase != .firing || newAlarm)
        if !active { onPresenceChange?(true) }
        let now = Date()
        model.snapshot = snapshot
        model.now = now
        leading.rootView = AnyView(AlarmIcon(snapshot: snapshot,
            size: snapshot.phase == .firing ? AlarmMetrics.compactIcon : AlarmMetrics.compactSnoozedIcon)
            .padding(.leading, AlarmMetrics.compactPadding))
        minimal.rootView = AnyView(AlarmIcon(snapshot: snapshot,
            size: snapshot.phase == .firing ? AlarmMetrics.minimalIcon : AlarmMetrics.minimalSnoozedIcon)
            .padding(.horizontal, AlarmMetrics.compactPadding))
        leading.frame.size = CGSize(width: AlarmMetrics.compactIcon + AlarmMetrics.compactPadding, height: sensorHeight)
        minimal.frame.size = CGSize(width: AlarmMetrics.minimalIcon + 2 * AlarmMetrics.compactPadding, height: 22)
        let trailingWidth = AlarmMetrics.compactTrailingWidth(for: AlarmMetrics.compactTrailingText(for: snapshot, at: now))
        lastTrailingWidth = trailingWidth
        trailing.frame.size = CGSize(width: trailingWidth, height: sensorHeight)
        expanded.frame.size = AlarmMetrics.expandedSize(for: snapshot, obstruction: model.obstruction,
                                                       isRTL: expanded.userInterfaceLayoutDirection == .rightToLeft)
        let surfaces = self.surfaces()
        let isRTL = expanded.userInterfaceLayoutDirection == .rightToLeft
        var controls = [AlarmMetrics.dismissFrame(in: expanded.frame.size, phase: snapshot.phase, isRTL: isRTL)]
        if snapshot.phase == .firing && snapshot.allowsSnooze {
            controls.append(AlarmMetrics.snoozeFrame(in: expanded.frame.size, isRTL: isRTL))
        }
        // Capture the actual mouse-down, not a synthesized tap at mouse-up after state may have changed.
        let rects = controls.map { ActivityRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
        // The host enforces one ClockAngel activity; relinquish Timer first, then claim this slot.
        active = true
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(StartRequest(token: token,
            activityID: Self.rawID, kind: "alarm", priority: .high, surfaces: surfaces,
            showsOnLockScreen: false, allowsLockScreenExpansion: false,
            interactiveRects: [ActivityVariant.expanded.rawValue: rects])))
        updateTicking()
        if firing, !isLocked(), let id = activityID { onAutoExpand?(id) }
    }
    private func surfaces() -> [String: ActivitySurface] {
        Dictionary(uniqueKeysWithValues: [ActivityVariant.compactLeading, .compactTrailing, .minimal, .expanded].map {
            let view = self.viewForSurface($0)
            return ($0.rawValue, ActivitySurface(contextID: 0, width: view.frame.width, height: view.frame.height))
        })
    }
    private func viewForSurface(_ variant: ActivityVariant) -> NSView {
        switch variant { case .compactLeading: return leading; case .compactTrailing: return trailing
        case .minimal: return minimal; case .expanded: return expanded }
    }
    func tick(now: Date = Date()) {
        guard active, model.snapshot.phase == .snoozed else { updateTicking(); return }
        model.now = now
        let width = AlarmMetrics.compactTrailingWidth(for: AlarmMetrics.compactTrailingText(for: model.snapshot, at: now))
        if width != lastTrailingWidth {
            lastTrailingWidth = width
            trailing.frame.size = CGSize(width: width, height: sensorHeight)
            _ = registry.handle(ActivityMessage.update.rawValue,
                encodeActivity(UpdateRequest(token: token, activityID: Self.rawID, surfaces: surfaces())))
        }
    }
    private func updateTicking() {
        let needsTick = active && mode != .hidden && model.snapshot.phase == .snoozed
        if needsTick && timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: TimerMetrics.tickInterval, repeats: true) { [weak self] _ in self?.tick() }
        } else if !needsTick { timer?.invalidate(); timer = nil }
    }
}
