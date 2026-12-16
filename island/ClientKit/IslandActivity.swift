// Public client API for putting custom SwiftUI Live Activities into the backported Dynamic Island.
// Compiled into client apps and GGApp alongside ActivityWire.swift, IslandClientTransport.swift and RenderSurface.swift.
import AppKit
import CoreGraphics
import Darwin
import Foundation
#if !GGAPP_NO_NSHOSTINGVIEW
import SwiftUI
#endif
import notify

/// Host geometry limits and sensor cutout dimensions reported by the island on handshake.
public struct IslandHostMetrics: Equatable, Sendable {
    public let compactMaxWidth: CGFloat
    public let compactHeight: CGFloat
    public let minimalMaxWidth: CGFloat
    public let minimalHeight: CGFloat
    public let expandedMaxWidth: CGFloat
    public let sensorSize: CGSize

    init(_ raw: HostMetrics) {
        self.compactMaxWidth = CGFloat(raw.compactMaxWidth)
        self.compactHeight = CGFloat(raw.compactHeight)
        self.minimalMaxWidth = CGFloat(raw.minimalMaxWidth)
        self.minimalHeight = CGFloat(raw.minimalHeight)
        self.expandedMaxWidth = CGFloat(raw.expandedMaxWidth)
        self.sensorSize = CGSize(width: CGFloat(raw.sensorWidth ?? 59), height: CGFloat(raw.compactHeight))
    }
}

public enum IslandActivityKit {
    /// True when the island answers hello with a supported protocol version.
    @MainActor public static var isAvailable: Bool {
        ClientSession.shared.ensureHello() != nil
    }

    /// Host surface limits and sensor dimensions, or nil when the island is unavailable.
    @MainActor public static var hostMetrics: IslandHostMetrics? {
        ClientSession.shared.ensureHello().map { IslandHostMetrics($0.1) }
    }
}

@MainActor public final class IslandActivity {
    /// Internal test override for transport port names; nil uses IslandClientTransport.defaultNames().
    static var transportNames: [String]? {
        didSet { ClientSession.shared.reset() }
    }

    /// Host compact height (sensor height) from the latest hello reply, or 34 if not connected yet.
    static var hostCompactHeight: CGFloat {
        CGFloat(ClientSession.shared.currentMetrics?.compactHeight ?? 34)
    }

    public let id: String
    public let kind: String
    public let priority: ActivityPriority
    public let showsOnLockScreen: Bool
    public let allowsLockScreenExpansion: Bool
    public let hidesAttachedAVModule: Bool
    public let replacesMicrophoneActivity: Bool
    public var preferredMode: ActivityMode
    public var expandedLayout: ActivityExpandedLayout
    /// Optional explicit interactive hit areas (top-left coordinates per variant), merged with auto-discovered controls.
    public var interactiveRects: [ActivityVariant: [CGRect]]? {
        didSet { syncInteractiveRects() }
    }
    public private(set) var mode: ActivityMode = .hidden
    public var onModeChange: ((ActivityMode) -> Void)?
    public var onTap: ((ActivityVariant, CGPoint) -> Void)?
    public var onHover: ((Bool) -> Void)?

    private var makeSurfaceContent: [ActivityVariant: (CGSize, CGFloat?) -> RenderSurface]
    private var surfaces: [ActivityVariant: RenderSurface] = [:]
    private var outgoingExpandedSurface: RenderSurface?
    private var lastSentSurfaces: [String: ActivitySurface] = [:]
    private var lastSentRects: [String: [ActivityRect]] = [:]
    private var lastSentExpandedLayout: ActivityExpandedLayout = .automatic
    private var isLive = false

    #if !GGAPP_NO_NSHOSTINGVIEW
    public init<L: View, T: View, M: View, E: View>(
        id: String = UUID().uuidString,
        kind: String,
        priority: ActivityPriority = .standard,
        showsOnLockScreen: Bool = false,
        allowsLockScreenExpansion: Bool = false,
        preferredMode: ActivityMode = .compact,
        hidesAttachedAVModule: Bool = false,
        replacesMicrophoneActivity: Bool = false,
        expandedLayout: ActivityExpandedLayout = .automatic,
        @ViewBuilder compactLeading: () -> L,
        @ViewBuilder compactTrailing: () -> T,
        @ViewBuilder minimal: () -> M,
        @ViewBuilder expanded: () -> E
    ) {
        self.id = id
        self.kind = kind
        self.priority = priority
        self.showsOnLockScreen = showsOnLockScreen
        self.allowsLockScreenExpansion = allowsLockScreenExpansion
        self.preferredMode = preferredMode
        self.hidesAttachedAVModule = hidesAttachedAVModule
        self.replacesMicrophoneActivity = replacesMicrophoneActivity
        self.expandedLayout = expandedLayout
        let l = AnyView(compactLeading())
        let t = AnyView(compactTrailing())
        let m = AnyView(minimal())
        let e = AnyView(expanded())
        self.makeSurfaceContent = [
            .compactLeading: { RenderSurface(view: l, maxSize: $0, fixedHeight: $1) },
            .compactTrailing: { RenderSurface(view: t, maxSize: $0, fixedHeight: $1, allowsZeroWidth: true) },
            .minimal: { RenderSurface(view: m, maxSize: $0, fixedHeight: $1) },
            .expanded: { RenderSurface(view: e, maxSize: $0, fixedHeight: $1) },
        ]
    }
    #endif

    /// AppKit NSView initializer for clients that cannot load AppKit SwiftUI.NSHostingView (such as Mac Catalyst apps).
    public init(
        id: String = UUID().uuidString,
        kind: String,
        priority: ActivityPriority = .standard,
        showsOnLockScreen: Bool = false,
        allowsLockScreenExpansion: Bool = false,
        preferredMode: ActivityMode = .compact,
        hidesAttachedAVModule: Bool = false,
        replacesMicrophoneActivity: Bool = false,
        expandedLayout: ActivityExpandedLayout = .automatic,
        compactLeadingView: @escaping () -> NSView,
        compactTrailingView: @escaping () -> NSView,
        minimalView: @escaping () -> NSView,
        expandedView: @escaping () -> NSView
    ) {
        self.id = id
        self.kind = kind
        self.priority = priority
        self.showsOnLockScreen = showsOnLockScreen
        self.allowsLockScreenExpansion = allowsLockScreenExpansion
        self.preferredMode = preferredMode
        self.hidesAttachedAVModule = hidesAttachedAVModule
        self.replacesMicrophoneActivity = replacesMicrophoneActivity
        self.expandedLayout = expandedLayout
        self.makeSurfaceContent = [
            .compactLeading: { RenderSurface(contentView: compactLeadingView(), maxSize: $0, fixedHeight: $1) },
            .compactTrailing: { RenderSurface(contentView: compactTrailingView(), maxSize: $0, fixedHeight: $1, allowsZeroWidth: true) },
            .minimal: { RenderSurface(contentView: minimalView(), maxSize: $0, fixedHeight: $1) },
            .expanded: { RenderSurface(contentView: expandedView(), maxSize: $0, fixedHeight: $1) },
        ]
    }

    /// Sends hello (once per process, shared token), creates the four RenderSurfaces with the host metrics, waits
    /// until every surface has a context id (up to 1 s on the main run loop), and sends start. False if island absent.
    @discardableResult public func start() -> Bool {
        guard let (token, metrics) = ClientSession.shared.ensureHello() else { return false }
        createSurfaces(metrics: metrics)
        guard let payload = collectSurfaces(waitForContexts: true) else {
            closeSurfaces()
            return false
        }
        let rects = collectInteractiveRects()
        let req = StartRequest(
            token: token, activityID: id, kind: kind, priority: priority, surfaces: payload,
            showsOnLockScreen: showsOnLockScreen ? true : nil,
            allowsLockScreenExpansion: allowsLockScreenExpansion ? true : nil,
            preferredMode: preferredMode != .compact ? preferredMode : nil,
            hidesAttachedAVModule: hidesAttachedAVModule ? true : nil,
            replacesMicrophoneActivity: replacesMicrophoneActivity ? true : nil,
            interactiveRects: rects.isEmpty ? nil : rects,
            expandedLayout: expandedLayout
        )
        guard let rep = ClientSession.shared.send(.start, req, reply: ActivityReply.self), rep.ok else {
            closeSurfaces()
            return false
        }
        lastSentSurfaces = payload
        lastSentRects = rects
        lastSentExpandedLayout = expandedLayout
        isLive = true
        ClientSession.shared.register(self)
        return true
    }

    /// Re-measures every surface and sends update when any size, context id, or interactive control layout changed.
    public func refreshSizes() {
        guard isLive, let token = ClientSession.shared.currentToken else { return }
        guard let payload = collectSurfaces(waitForContexts: false) else { return }
        let rects = collectInteractiveRects()
        guard payload != lastSentSurfaces || rects != lastSentRects || expandedLayout != lastSentExpandedLayout else { return }
        let req = UpdateRequest(token: token, activityID: id, surfaces: payload,
                                interactiveRects: payload != lastSentSurfaces || rects != lastSentRects ? rects : nil,
                                expandedLayout: expandedLayout)
        if let rep = ClientSession.shared.send(.update, req, reply: ActivityReply.self), rep.ok {
            lastSentSurfaces = payload
            lastSentRects = rects
            lastSentExpandedLayout = expandedLayout
        }
    }

    #if !GGAPP_NO_NSHOSTINGVIEW
    /// Replaces expanded content atomically, keeping the outgoing context alive for the host's content transition.
    @discardableResult public func replaceExpandedContent<V: View>(@ViewBuilder _ content: () -> V) -> Bool {
        let root = AnyView(content())
        let factory: (CGSize, CGFloat?) -> RenderSurface = { RenderSurface(view: root, maxSize: $0, fixedHeight: $1) }
        guard isLive else {
            makeSurfaceContent[.expanded] = factory
            return true
        }
        guard let token = ClientSession.shared.currentToken, let metrics = ClientSession.shared.currentMetrics else { return false }
        let next = factory(CGSize(width: metrics.expandedMaxWidth, height: 400), nil)
        let previous = surfaces[.expanded]
        previous?.onLayoutChange = nil
        surfaces[.expanded] = next
        let payload = collectSurfaces(waitForContexts: true)
        let rects = collectInteractiveRects()
        let reply = payload.flatMap {
            ClientSession.shared.send(.update, UpdateRequest(token: token, activityID: id, surfaces: $0,
                                                            interactiveRects: rects, expandedLayout: expandedLayout),
                                      reply: ActivityReply.self)
        }
        guard let payload, reply?.ok == true else {
            surfaces[.expanded] = previous
            previous?.onLayoutChange = { [weak self] in self?.syncInteractiveRects() }
            next.close()
            return false
        }
        // The host keeps one outgoing item. Acknowledging the next replacement releases the older one.
        outgoingExpandedSurface?.close()
        outgoingExpandedSurface = previous
        next.onLayoutChange = { [weak self] in self?.syncInteractiveRects() }
        makeSurfaceContent[.expanded] = factory
        lastSentSurfaces = payload
        lastSentRects = rects
        lastSentExpandedLayout = expandedLayout
        return true
    }
    #endif

    /// Requests the island to expand or collapse this activity (gated by LockScreenPolicy when locked).
    public func requestExpanded(_ expanded: Bool) {
        let next: ActivityMode = expanded ? .expanded : .compact
        preferredMode = next
        guard isLive, let token = ClientSession.shared.currentToken,
              let payload = collectSurfaces(waitForContexts: false) else { return }
        let rects = collectInteractiveRects()
        let req = UpdateRequest(token: token, activityID: id, surfaces: payload,
                                preferredMode: next,
                                interactiveRects: payload != lastSentSurfaces || rects != lastSentRects ? rects : nil,
                                expandedLayout: expandedLayout)
        if let rep = ClientSession.shared.send(.update, req, reply: ActivityReply.self), rep.ok {
            lastSentSurfaces = payload
            lastSentRects = rects
            lastSentExpandedLayout = expandedLayout
        }
    }

    public func end(dismissAfter: TimeInterval = 0) {
        let session = ClientSession.shared
        guard session.owns(self) else { handleEndedByHost(); return }
        let delay = dismissAfter.isFinite ? max(0, dismissAfter) : 0
        if isLive, let token = session.currentToken {
            let reply = ClientSession.shared.send(.end, EndRequest(token: token, activityID: id, dismissAfter: delay),
                                                  reply: ActivityReply.self)
            if delay > 0, reply?.ok == true {
                // Retain only the retiring contexts. A restart may already own a new set at expiry.
                let retiring = Array(surfaces.values)
                surfaces.removeAll()
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    for surface in retiring { surface.close() }
                }
            }
        }
        session.unregister(self)
    }

    fileprivate func reRegister(token: UInt64, metrics: HostMetrics) {
        guard isLive else { return }
        if surfaces.count != ActivityVariant.allCases.count {
            createSurfaces(metrics: metrics)
        }
        guard let payload = collectSurfaces(waitForContexts: true) else { return }
        let rects = collectInteractiveRects()
        let req = StartRequest(
            token: token, activityID: id, kind: kind, priority: priority, surfaces: payload,
            showsOnLockScreen: showsOnLockScreen ? true : nil,
            allowsLockScreenExpansion: allowsLockScreenExpansion ? true : nil,
            preferredMode: preferredMode != .compact ? preferredMode : nil,
            hidesAttachedAVModule: hidesAttachedAVModule ? true : nil,
            replacesMicrophoneActivity: replacesMicrophoneActivity ? true : nil,
            interactiveRects: rects.isEmpty ? nil : rects,
            expandedLayout: expandedLayout
        )
        if let rep = ClientSession.shared.send(.start, req, reply: ActivityReply.self), rep.ok {
            lastSentSurfaces = payload
            lastSentRects = rects
            lastSentExpandedLayout = expandedLayout
        }
    }

    fileprivate func handleMode(_ newMode: ActivityMode) {
        mode = newMode
        onModeChange?(newMode)
    }

    fileprivate func handlePointer(variant: ActivityVariant, phase: ActivityPointerPhase, point: CGPoint) {
        surfaces[variant]?.sendPointer(phase: phase, point: point)
        if phase == .up {
            DispatchQueue.main.async { [weak self] in self?.syncInteractiveRects() }
        }
    }

    fileprivate func handleScroll(variant: ActivityVariant, point: CGPoint, deltaX: Double, deltaY: Double) {
        surfaces[variant]?.sendScroll(point: point, deltaX: CGFloat(deltaX), deltaY: CGFloat(deltaY))
    }

    fileprivate func handleEndedByHost() {
        isLive = false
        lastSentSurfaces = [:]
        lastSentRects = [:]
        closeSurfaces()
    }

    private func syncInteractiveRects() {
        guard isLive else { return }
        let rects = collectInteractiveRects()
        guard rects != lastSentRects, let token = ClientSession.shared.currentToken else { return }
        let payload = collectSurfaces(waitForContexts: false) ?? lastSentSurfaces
        let req = UpdateRequest(token: token, activityID: id, surfaces: payload, interactiveRects: rects)
        if let rep = ClientSession.shared.send(.update, req, reply: ActivityReply.self), rep.ok {
            lastSentSurfaces = payload
            lastSentRects = rects
        }
    }

    private func collectInteractiveRects() -> [String: [ActivityRect]] {
        var out: [String: [ActivityRect]] = [:]
        for variant in ActivityVariant.allCases {
            var list = surfaces[variant]?.interactiveRects() ?? []
            if let extra = interactiveRects?[variant] {
                for r in extra {
                    list.append(ActivityRect(x: Double(r.minX), y: Double(r.minY),
                                             width: Double(r.width), height: Double(r.height)))
                }
            }
            if !list.isEmpty { out[variant.rawValue] = list }
        }
        return out
    }

    private func createSurfaces(metrics: HostMetrics) {
        closeSurfaces()
        for variant in ActivityVariant.allCases {
            guard let factory = makeSurfaceContent[variant] else { continue }
            let (maxSize, fixedHeight): (CGSize, CGFloat?) = {
                switch variant {
                case .compactLeading, .compactTrailing:
                    return (CGSize(width: metrics.compactMaxWidth, height: metrics.compactHeight), CGFloat(metrics.compactHeight))
                case .minimal:
                    return (CGSize(width: metrics.minimalMaxWidth, height: metrics.minimalHeight), CGFloat(metrics.minimalHeight))
                case .expanded:
                    return (CGSize(width: metrics.expandedMaxWidth, height: 400), nil)
                }
            }()
            let surface = factory(maxSize, fixedHeight)
            surface.onLayoutChange = { [weak self] in self?.syncInteractiveRects() }
            surfaces[variant] = surface
        }
    }

    private func collectSurfaces(waitForContexts: Bool) -> [String: ActivitySurface]? {
        if waitForContexts {
            let deadline = Date().addingTimeInterval(1.0)
            while Date() < deadline {
                if ActivityVariant.allCases.allSatisfy({ (surfaces[$0]?.contextID() ?? 0) != 0 }) { break }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
        }
        var out: [String: ActivitySurface] = [:]
        for variant in ActivityVariant.allCases {
            guard let s = surfaces[variant] else { return nil }
            let cid = s.contextID()
            guard cid != 0 else { return nil }
            let size = s.measure()
            out[variant.rawValue] = ActivitySurface(contextID: cid, width: Double(size.width), height: Double(size.height))
        }
        return out
    }

    private func closeSurfaces() {
        outgoingExpandedSurface?.close()
        outgoingExpandedSurface = nil
        for (_, s) in surfaces { s.close() }
        surfaces.removeAll()
    }
}

/// Process-wide client session: shares one hello token, polls host events on Darwin notify, and re-registers live
/// activities when the island restarts (activityHostReadyNotification).
@MainActor private final class ClientSession {
    static let shared = ClientSession()

    private final class WeakActivity {
        weak var value: IslandActivity?
        init(value: IslandActivity) { self.value = value }
    }

    private var transport: IslandClientTransport?
    private var token: UInt64 = 0
    private var metrics: HostMetrics?
    private var clientNotifyToken: Int32 = NOTIFY_TOKEN_INVALID
    private var hostReadyToken: Int32 = NOTIFY_TOKEN_INVALID
    private var liveActivities: [String: WeakActivity] = [:]
    private var hoveredActivities: Set<String> = []

    var currentToken: UInt64? { token != 0 ? token : nil }
    var currentMetrics: HostMetrics? { metrics }

    private init() {
        notify_register_dispatch(activityHostReadyNotification, &hostReadyToken, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hostDidRestart() }
        }
    }

    func reset() {
        cancelClientNotify()
        transport = nil
        token = 0
        metrics = nil
        hoveredActivities.removeAll()
    }

    func ensureHello() -> (UInt64, HostMetrics)? {
        if token != 0, let m = metrics, transport?.isConnected == true {
            return (token, m)
        }
        let names = IslandActivity.transportNames ?? IslandClientTransport.defaultNames()
        let t = IslandClientTransport(names: names)
        guard t.isConnected else {
            transport = nil
            token = 0
            metrics = nil
            return nil
        }
        let bundleID = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        var rep = t.send(.hello, HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: bundleID),
                         reply: HelloReply.self)
        // Fall back to v1 if talking to an older v1 host.
        if let r = rep, r.token == 0, r.version >= 1, r.version < activityProtocolVersion {
            rep = t.send(.hello, HelloRequest(version: r.version, pid: getpid(), bundleID: bundleID),
                         reply: HelloReply.self)
        }
        guard let rep, activitySupportsProtocolVersion(rep.version), rep.token != 0 else {
            transport = nil
            token = 0
            metrics = nil
            return nil
        }
        transport = t
        token = rep.token
        metrics = rep.metrics
        registerClientNotify(token: rep.token)
        return (rep.token, rep.metrics)
    }

    func send<T: Encodable, R: Decodable>(_ message: ActivityMessage, _ body: T, reply: R.Type) -> R? {
        transport?.send(message, body, reply: reply)
    }

    func owns(_ activity: IslandActivity) -> Bool {
        liveActivities[activity.id]?.value === activity
    }

    func register(_ activity: IslandActivity) {
        let previous = liveActivities.updateValue(WeakActivity(value: activity), forKey: activity.id)?.value
        if let previous, previous !== activity { retire(previous) }
    }

    func unregister(_ activity: IslandActivity) {
        guard owns(activity) else { return }
        liveActivities.removeValue(forKey: activity.id)
        retire(activity)
    }

    private func retire(_ activity: IslandActivity) {
        let hovered = hoveredActivities.remove(activity.id) != nil
        activity.handleEndedByHost()
        // A hover callback may start a replacement. Never remove by ID after invoking it.
        if hovered { activity.onHover?(false) }
    }

    private func registerClientNotify(token: UInt64) {
        cancelClientNotify()
        var t: Int32 = NOTIFY_TOKEN_INVALID
        let status = notify_register_dispatch(activityClientNotification(token: token), &t, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        if status == NOTIFY_STATUS_OK { clientNotifyToken = t }
    }

    private func cancelClientNotify() {
        if clientNotifyToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(clientNotifyToken)
            clientNotifyToken = NOTIFY_TOKEN_INVALID
        }
    }

    private func poll() {
        // Callbacks can synchronously restart even the same object. Bind this batch to its original registrations.
        let registrations = liveActivities
        guard token != 0, let transport, let rep = transport.send(.poll, PollRequest(token: token), reply: PollReply.self) else { return }
        func owner(_ id: String) -> IslandActivity? {
            guard transport === self.transport, let entry = registrations[id], entry === liveActivities[id] else { return nil }
            return entry.value
        }
        for event in rep.events {
            switch event {
            case let .mode(activityID, mode):
                guard let act = owner(activityID) else { continue }
                if mode == .hidden, hoveredActivities.remove(activityID) != nil { act.onHover?(false) }
                owner(activityID)?.handleMode(mode)
            case let .tap(activityID, variant, x, y):
                owner(activityID)?.onTap?(variant, CGPoint(x: x, y: y))
            case let .pointer(activityID, variant, phase, x, y):
                guard let act = owner(activityID) else { continue }
                if phase == .hoverMove, hoveredActivities.insert(activityID).inserted {
                    act.onHover?(true)
                } else if phase == .hoverExit, hoveredActivities.remove(activityID) != nil {
                    act.onHover?(false)
                }
                owner(activityID)?.handlePointer(variant: variant, phase: phase, point: CGPoint(x: x, y: y))
            case let .scroll(activityID, variant, x, y, deltaX, deltaY):
                owner(activityID)?.handleScroll(variant: variant, point: CGPoint(x: x, y: y), deltaX: deltaX, deltaY: deltaY)
            case let .ended(activityID):
                if let activity = owner(activityID) { unregister(activity) }
            }
        }
    }

    private func hostDidRestart() {
        liveActivities = liveActivities.filter { $0.value.value != nil }
        reset()
        guard !liveActivities.isEmpty, let (newToken, newMetrics) = ensureHello() else { return }
        for (_, box) in liveActivities {
            box.value?.reRegister(token: newToken, metrics: newMetrics)
        }
    }
}
