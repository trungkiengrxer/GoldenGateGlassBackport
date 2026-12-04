// FaceTime call activity, not a replacement for the generic camera/microphone AV panel.
// Evidence and unresolved native behavior: docs/ISLAND-ALARM-FACETIME-2026-12-04.md.
import AppKit
import Foundation
import SwiftUI

enum FaceTimePhase: Equatable { case ringing, connecting, connected, held }
enum FaceTimeAction: Equatable { case mute, end }

struct FaceTimeSnapshot: Equatable {
    var id: String
    var name: String
    var phase: FaceTimePhase
    var video: Bool
    var muted: Bool
    var connectedAt: Date?
    func elapsed(at now: Date) -> TimeInterval { max(0, connectedAt.map { now.timeIntervalSince($0) } ?? 0) }
}

enum FaceTimeStateMapper {
    static func map(id: String, isFaceTime: Bool, active: Bool, connected: Bool, onHold: Bool,
                    outgoing: Bool, ended: Bool, video: Bool, muted: Bool,
                    connectedAt: Date?, name: String?) -> FaceTimeSnapshot? {
        guard !id.isEmpty, isFaceTime, active, !ended else { return nil }
        let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return FaceTimeSnapshot(id: id, name: cleaned.isEmpty ? "FaceTime" : cleaned,
            phase: onHold ? .held : (connected ? .connected : (outgoing ? .connecting : .ringing)),
            video: video, muted: muted, connectedAt: connectedAt?.timeIntervalSinceReferenceDate.isFinite == true ? connectedAt : nil)
    }
}

enum FaceTimeSelection {
    static func active(from calls: [FaceTimeSnapshot]) -> FaceTimeSnapshot? {
        guard Set(calls.map(\.id)).count == calls.count else { return nil }
        return calls.sorted {
            let a = rank($0.phase), b = rank($1.phase)
            return a == b ? $0.id < $1.id : a > b
        }.first
    }
    private static func rank(_ phase: FaceTimePhase) -> Int {
        switch phase { case .ringing: return 3; case .connected: return 2; case .connecting: return 1; case .held: return 0 }
    }
}

enum FaceTimeActionPolicy {
    static func allows(_ action: FaceTimeAction, expected: FaceTimeSnapshot, current: FaceTimeSnapshot, locked: Bool) -> Bool {
        guard !locked, expected.id == current.id, expected.connectedAt == current.connectedAt,
              expected.phase == current.phase else { return false }
        switch action {
        case .mute: return current.phase == .connected && expected.muted == current.muted
        case .end: return current.phase != .ringing
        }
    }
}

/// Native call metadata and actions only. No dial/answer API, capture session or contact-store request.
final class FaceTimeBridge {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/TelephonyUtilities.framework/TelephonyUtilities", RTLD_LAZY)
    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString, symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        guard handle != nil else { return "TelephonyUtilities unavailable" }
        if let failure = ggMethodFailure(classes("TUCallCenter"), "sharedInstance", "@16@0:8", classMethod: true) { return failure }
        if let failure = ggMethodsFailure(classes("TUCallCenter"), [("currentCalls", "@16@0:8"), ("disconnectCall:", "v24@0:8@16")]) { return failure }
        if let failure = ggMethodsFailure(classes("TUCall"), callMethods) { return failure }
        if let failure = ggMethodFailure(classes("TUCallProvider"), "isFaceTimeProvider", "c16@0:8") { return failure }
        return ggStringConstantFailure(handle, ["TUCallCenterCallStatusChangedNotification", "TUCallCenterVideoCallStatusChangedNotification"], symbols: symbols)
    }
    // Intel 26.6: setMuted: returns signed char, not void or a Swift Bool.
    private static let callMethods = [
        ("uniqueProxyIdentifier", "@16@0:8"), ("provider", "@16@0:8"), ("displayName", "@16@0:8"),
        ("dateConnected", "@16@0:8"), ("dateEnded", "@16@0:8"), ("isActive", "c16@0:8"),
        ("isConnected", "c16@0:8"), ("isConnecting", "c16@0:8"), ("canAnswerCall", "c16@0:8"),
        ("isOnHold", "c16@0:8"), ("isOutgoing", "c16@0:8"), ("isVideo", "c16@0:8"),
        ("isMuted", "c16@0:8"), ("setMuted:", "c20@0:8c16")
    ]
    private let center: NSObject
    private var observers: [NSObjectProtocol] = []
    var onChange: (([FaceTimeSnapshot]) -> Void)?
    var isLocked: () -> Bool = { true }

    init?() {
        guard Self.compatibilityFailure() == nil,
              let cls = NSClassFromString("TUCallCenter") as? NSObject.Type,
              let center = cls.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue() as? NSObject else { return nil }
        self.center = center
        for name in ["TUCallCenterCallStatusChangedNotification", "TUCallCenterVideoCallStatusChangedNotification", "TUCallMutedChangedNotification"] {
            // Only use actual exported notification values, never guessed string spellings.
            guard let symbol = dlsym(Self.handle, name) else { continue }
            let value = symbol.load(as: NSString.self) as String
            observers.append(NotificationCenter.default.addObserver(forName: Notification.Name(value), object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func current() -> [(NSObject, FaceTimeSnapshot)] {
        let calls = center.value(forKey: "currentCalls") as? [NSObject] ?? []
        return calls.compactMap { call in
            guard ggMethodsFailure(type(of: call), Self.callMethods) == nil,
                  let provider = call.value(forKey: "provider") as? NSObject,
                  ggMethodFailure(type(of: provider), "isFaceTimeProvider", "c16@0:8") == nil,
                  let id = call.value(forKey: "uniqueProxyIdentifier") as? String else { return nil }
            func flag(_ name: String) -> Bool { (call.value(forKey: name) as? NSNumber)?.boolValue ?? false }
            let snapshot = FaceTimeStateMapper.map(id: id,
                isFaceTime: (provider.value(forKey: "isFaceTimeProvider") as? NSNumber)?.boolValue == true,
                active: flag("isActive") || flag("isConnecting") || flag("canAnswerCall") || flag("isOnHold"),
                connected: flag("isConnected"), onHold: flag("isOnHold"), outgoing: flag("isOutgoing"),
                ended: call.value(forKey: "dateEnded") is Date, video: flag("isVideo"), muted: flag("isMuted"),
                connectedAt: call.value(forKey: "dateConnected") as? Date, name: call.value(forKey: "displayName") as? String)
            return snapshot.map { (call, $0) }
        }
    }
    func refresh() { onChange?(current().map(\.1)) }
    func perform(_ action: FaceTimeAction, expected: FaceTimeSnapshot) -> Bool {
        // Re-resolve identity and occurrence at click time; never retain a stale TUCall across notifications.
        let matches = current().filter { $0.1.id == expected.id }
        guard matches.count == 1, let (call, snapshot) = matches.first,
              FaceTimeActionPolicy.allows(action, expected: expected, current: snapshot, locked: isLocked()) else { return false }
        switch action {
        case .mute:
            let selector = NSSelectorFromString("setMuted:")
            guard let method = class_getInstanceMethod(type(of: call), selector) else { return false }
            typealias SetMuted = @convention(c) (AnyObject, Selector, CChar) -> CChar
            let accepted = unsafeBitCast(method_getImplementation(method), to: SetMuted.self)(call, selector, snapshot.muted ? 0 : 1) != 0
            refresh()
            return accepted
        case .end:
            let selector = NSSelectorFromString("disconnectCall:")
            guard let method = class_getInstanceMethod(type(of: center), selector) else { return false }
            typealias Disconnect = @convention(c) (AnyObject, Selector, AnyObject) -> Void
            unsafeBitCast(method_getImplementation(method), to: Disconnect.self)(center, selector, call)
            refresh()
            return true
        }
    }
}

// Native CallNotificationView has an avatar/status header and a separate HUD control row [V].
// Geometry below is a footage-based reconstruction [I], not verified pixel parity or private UIKit hosting.
enum FaceTimeMetrics {
    static let expandedSize = CGSize(width: 285, height: 124)
    static let padding: CGFloat = 14
    static let avatarSize: CGFloat = 38
    static let buttonSize: CGFloat = 38
    static let titleFont: CGFloat = 14
    static let subtitleFont: CGFloat = 11
    static func buttonFrame(_ index: Int, isRTL: Bool = false) -> CGRect {
        let gap = (expandedSize.width - 2 * padding - 5 * buttonSize) / 4
        return CGRect(x: padding + CGFloat(isRTL ? 4 - index : index) * (buttonSize + gap),
                      y: expandedSize.height - padding - buttonSize, width: buttonSize, height: buttonSize)
    }
    static func action(at point: CGPoint, isRTL: Bool = false) -> FaceTimeAction? {
        if buttonFrame(1, isRTL: isRTL).contains(point) { return .mute }
        if buttonFrame(4, isRTL: isRTL).contains(point) { return .end }
        return nil
    }
    static func subtitle(_ snapshot: FaceTimeSnapshot, now: Date) -> String {
        switch snapshot.phase {
        case .ringing: return "Incoming FaceTime call"
        case .connecting: return "Connecting…"
        case .held: return "On Hold"
        case .connected:
            let service = snapshot.video ? "FaceTime Video" : "FaceTime Audio"
            guard snapshot.connectedAt != nil else { return service }
            let elapsed = snapshot.elapsed(at: now)
            guard elapsed.isFinite, elapsed < Double(Int.max) / 2 else { return service }
            return service + " - " + TimerMetrics.formatCountdown(elapsed.rounded(.down))
        }
    }
}

final class FaceTimeViewModel: ObservableObject {
    @Published var snapshot: FaceTimeSnapshot
    @Published var now = Date()
    init(_ snapshot: FaceTimeSnapshot) { self.snapshot = snapshot }
}

struct FaceTimeAvatar: View {
    // No contact-store access. Native avatar resolution remains unimplemented.
    var size: CGFloat
    var body: some View {
        Image(systemName: "person.crop.circle.fill").resizable().scaledToFit()
            .foregroundStyle(.secondary).frame(width: size, height: size)
            .accessibilityLabel("FaceTime caller")
    }
}

struct FaceTimeExpanded: View {
    @ObservedObject var model: FaceTimeViewModel
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FaceTimeAvatar(size: FaceTimeMetrics.avatarSize)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.snapshot.name).font(.system(size: FaceTimeMetrics.titleFont, weight: .medium)).lineLimit(1)
                    Text(FaceTimeMetrics.subtitle(model.snapshot, now: model.now))
                        .font(.system(size: FaceTimeMetrics.subtitleFont)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                control("video.fill", enabled: false, end: false)
                    .help("Use the native FaceTime window for camera controls")
                Spacer(minLength: 0)
                control(model.snapshot.muted ? "mic.slash.fill" : "mic.fill", enabled: model.snapshot.phase == .connected, end: false)
                    .accessibilityLabel(model.snapshot.muted ? "Unmute" : "Mute")
                Spacer(minLength: 0)
                control("rectangle.on.rectangle", enabled: false, end: false)
                    .help("Use the native FaceTime window for sharing")
                Spacer(minLength: 0)
                control("ellipsis", enabled: false, end: false)
                    .help("Additional controls remain in the native FaceTime window")
                Spacer(minLength: 0)
                control("xmark", enabled: true, end: true).accessibilityLabel("End call")
            }
        }
        .padding(FaceTimeMetrics.padding)
        .frame(width: FaceTimeMetrics.expandedSize.width, height: FaceTimeMetrics.expandedSize.height)
        .foregroundStyle(.white)
    }
    private func control(_ symbol: String, enabled: Bool, end: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium))
            .frame(width: FaceTimeMetrics.buttonSize, height: FaceTimeMetrics.buttonSize)
            .background(end ? Color.red : Color(.sRGB, white: TimerMetrics.whiteBackgroundGray, opacity: 1), in: Circle())
            .opacity(enabled ? 1 : 0.35).accessibilityAddTraits(.isButton)
            .accessibilityValue(enabled ? "" : "Unavailable in the backport")
    }
}

/// Local call surfaces. Incoming calls remain entirely native; no duplicate ringtone or answer/decline UI.
final class FaceTimeActivityClient {
    static let bundleID = "com.apple.InCallService"
    private static let rawID = "facetime-call"
    private let registry: ActivityRegistry
    private let bridge: FaceTimeBridge?
    private var token: UInt64 = 0
    private var active = false
    private var mode: ActivityMode = .hidden
    private let model: FaceTimeViewModel
    private let leading: NSHostingView<FaceTimeAvatar>
    private let trailing: NSHostingView<AnyView>
    private let minimal: NSHostingView<FaceTimeAvatar>
    private let expanded: NSHostingView<FaceTimeExpanded>
    var isLocked: () -> Bool = { true }
    var activityID: String? { active ? "\(token)/\(Self.rawID)" : nil }
    private var pressed: (FaceTimeAction, FaceTimeSnapshot)?

    init(registry: ActivityRegistry, sensorHeight: CGFloat, connectBridge: Bool = true) {
        self.registry = registry
        let model = FaceTimeViewModel(FaceTimeSnapshot(id: "", name: "FaceTime", phase: .connecting,
            video: false, muted: false, connectedAt: nil))
        self.model = model
        leading = NSHostingView(rootView: FaceTimeAvatar(size: 22))
        leading.frame.size = CGSize(width: 27, height: sensorHeight)
        trailing = NSHostingView(rootView: AnyView(EmptyView()))
        trailing.frame.size = CGSize(width: 1, height: sensorHeight)
        minimal = NSHostingView(rootView: FaceTimeAvatar(size: 22))
        minimal.frame.size = CGSize(width: 30, height: 22)
        expanded = NSHostingView(rootView: FaceTimeExpanded(model: model))
        expanded.frame.size = FaceTimeMetrics.expandedSize
        bridge = connectBridge ? FaceTimeBridge() : nil
        if let reply = registry.handle(ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: Self.bundleID))),
           let hello = decodeActivity(HelloReply.self, reply) { token = hello.token }
        bridge?.isLocked = { [weak self] in self?.isLocked() ?? true }
        bridge?.onChange = { [weak self] calls in
            let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            self?.apply(FaceTimeSelection.active(from: calls),
                appIsFrontmost: frontmost == "com.apple.FaceTime" || frontmost == "com.apple.InCallService")
        }
    }
    func refresh() { bridge?.refresh() }
    func setMode(_ mode: ActivityMode) { self.mode = mode }
    func view(for variant: ActivityVariant) -> NSView? { active ? surface(variant) : nil }
    func apply(_ snapshot: FaceTimeSnapshot?, appIsFrontmost: Bool = false) {
        guard token > 0 else { return }
        // Conservative visibility adaptation [I]. Native presenter visibility assertions are not yet reproduced.
        guard let snapshot, snapshot.phase != .ringing, !appIsFrontmost else {
            pressed = nil
            if active {
                active = false
                _ = registry.handle(ActivityMessage.end.rawValue,
                    encodeActivity(EndRequest(token: token, activityID: Self.rawID, dismissAfter: 0)))
            }
            return
        }
        let changed = !active || model.snapshot != snapshot
        if changed { model.snapshot = snapshot }
        if changed || mode == .expanded { model.now = Date() }
        guard changed else { return }
        pressed = nil
        // Native CompactTrailingContent.none is valid; do not invent a compact elapsed timer.
        let surfaces = Dictionary(uniqueKeysWithValues: [ActivityVariant.compactLeading, .compactTrailing, .minimal, .expanded].map {
            let view = surface($0)
            return ($0.rawValue, ActivitySurface(contextID: 0, width: view.frame.width, height: view.frame.height))
        })
        let isRTL = expanded.userInterfaceLayoutDirection == .rightToLeft
        let controls = (snapshot.phase == .connected ? [1, 4] : [4]).map { FaceTimeMetrics.buttonFrame($0, isRTL: isRTL) }
        // The host must deliver mouse-down before call state can change, rather than synthesize a release-time tap.
        let rects = controls.map { ActivityRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
        active = true
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(StartRequest(token: token,
            activityID: Self.rawID, kind: "facetime-call", priority: .high, surfaces: surfaces,
            showsOnLockScreen: false, allowsLockScreenExpansion: false, hidesAttachedAVModule: false,
            interactiveRects: [ActivityVariant.expanded.rawValue: rects])))
    }
    func cancelPointer() { pressed = nil }
    func handlePointer(at point: CGPoint, phase: IslandPanel.DragPhase) -> Bool {
        if phase == .began {
            guard active, let action = FaceTimeMetrics.action(at: point, isRTL: expanded.userInterfaceLayoutDirection == .rightToLeft) else { return false }
            pressed = isLocked() ? nil : (action, model.snapshot)
            return true
        }
        guard let (action, expected) = pressed else { return false }
        if phase == .ended {
            pressed = nil
            if FaceTimeMetrics.action(at: point, isRTL: expanded.userInterfaceLayoutDirection == .rightToLeft) == action, !isLocked() { _ = bridge?.perform(action, expected: expected) }
        }
        return true
    }
    private func surface(_ variant: ActivityVariant) -> NSView {
        switch variant { case .compactLeading: return leading; case .compactTrailing: return trailing
        case .minimal: return minimal; case .expanded: return expanded }
    }
}
