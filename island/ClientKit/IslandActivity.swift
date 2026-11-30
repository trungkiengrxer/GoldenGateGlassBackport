// Public client API for putting custom SwiftUI Live Activities into the backported Dynamic Island.
// Compiled into client apps and GGApp alongside ActivityWire.swift, IslandClientTransport.swift and RenderSurface.swift.
import AppKit
import Foundation
#if !GGAPP_NO_NSHOSTINGVIEW
import SwiftUI
#endif
import notify

public enum IslandActivityKit {
    /// True when the island answers hello with activityProtocolVersion.
    @MainActor public static var isAvailable: Bool {
        ClientSession.shared.ensureHello() != nil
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
    public private(set) var mode: ActivityMode = .hidden
    public var onModeChange: ((ActivityMode) -> Void)?
    public var onTap: ((ActivityVariant, CGPoint) -> Void)?

    private let makeSurfaceContent: [ActivityVariant: (CGSize, CGFloat?) -> RenderSurface]
    private var surfaces: [ActivityVariant: RenderSurface] = [:]
    private var lastSentSurfaces: [String: ActivitySurface] = [:]
    private var isLive = false

    #if !GGAPP_NO_NSHOSTINGVIEW
    public init<L: View, T: View, M: View, E: View>(
        id: String = UUID().uuidString,
        kind: String,
        priority: ActivityPriority = .standard,
        @ViewBuilder compactLeading: () -> L,
        @ViewBuilder compactTrailing: () -> T,
        @ViewBuilder minimal: () -> M,
        @ViewBuilder expanded: () -> E
    ) {
        self.id = id
        self.kind = kind
        self.priority = priority
        let l = AnyView(compactLeading())
        let t = AnyView(compactTrailing())
        let m = AnyView(minimal())
        let e = AnyView(expanded())
        self.makeSurfaceContent = [
            .compactLeading: { RenderSurface(view: l, maxSize: $0, fixedHeight: $1) },
            .compactTrailing: { RenderSurface(view: t, maxSize: $0, fixedHeight: $1) },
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
        compactLeadingView: @escaping () -> NSView,
        compactTrailingView: @escaping () -> NSView,
        minimalView: @escaping () -> NSView,
        expandedView: @escaping () -> NSView
    ) {
        self.id = id
        self.kind = kind
        self.priority = priority
        self.makeSurfaceContent = [
            .compactLeading: { RenderSurface(contentView: compactLeadingView(), maxSize: $0, fixedHeight: $1) },
            .compactTrailing: { RenderSurface(contentView: compactTrailingView(), maxSize: $0, fixedHeight: $1) },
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
        let req = StartRequest(token: token, activityID: id, kind: kind, priority: priority, surfaces: payload)
        guard let rep = ClientSession.shared.send(.start, req, reply: ActivityReply.self), rep.ok else {
            closeSurfaces()
            return false
        }
        lastSentSurfaces = payload
        isLive = true
        ClientSession.shared.register(self)
        return true
    }

    /// Re-measures every surface and sends update when any size or context id changed.
    public func refreshSizes() {
        guard isLive, let token = ClientSession.shared.currentToken else { return }
        guard let payload = collectSurfaces(waitForContexts: false), payload != lastSentSurfaces else { return }
        let req = UpdateRequest(token: token, activityID: id, surfaces: payload)
        if let rep = ClientSession.shared.send(.update, req, reply: ActivityReply.self), rep.ok {
            lastSentSurfaces = payload
        }
    }

    public func end(dismissAfter: TimeInterval = 0) {
        ClientSession.shared.unregister(id: id)
        if isLive, let token = ClientSession.shared.currentToken {
            _ = ClientSession.shared.send(.end, EndRequest(token: token, activityID: id, dismissAfter: dismissAfter),
                                          reply: ActivityReply.self)
        }
        isLive = false
        lastSentSurfaces = [:]
        closeSurfaces()
    }

    fileprivate func reRegister(token: UInt64, metrics: HostMetrics) {
        guard isLive else { return }
        if surfaces.count != ActivityVariant.allCases.count {
            createSurfaces(metrics: metrics)
        }
        guard let payload = collectSurfaces(waitForContexts: true) else { return }
        let req = StartRequest(token: token, activityID: id, kind: kind, priority: priority, surfaces: payload)
        if let rep = ClientSession.shared.send(.start, req, reply: ActivityReply.self), rep.ok {
            lastSentSurfaces = payload
        }
    }

    fileprivate func handleMode(_ newMode: ActivityMode) {
        mode = newMode
        onModeChange?(newMode)
    }

    fileprivate func handleEndedByHost() {
        isLive = false
        lastSentSurfaces = [:]
        closeSurfaces()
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
            surfaces[variant] = factory(maxSize, fixedHeight)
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
        for (_, s) in surfaces { s.close() }
        surfaces.removeAll()
    }
}

/// Process-wide client session: shares one hello token, polls host events on Darwin notify, and re-registers live
/// activities when the island restarts (activityHostReadyNotification).
@MainActor private final class ClientSession {
    static let shared = ClientSession()

    private struct WeakActivity { weak var value: IslandActivity? }

    private var transport: IslandClientTransport?
    private var token: UInt64 = 0
    private var metrics: HostMetrics?
    private var clientNotifyToken: Int32 = NOTIFY_TOKEN_INVALID
    private var hostReadyToken: Int32 = NOTIFY_TOKEN_INVALID
    private var liveActivities: [String: WeakActivity] = [:]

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
        let req = HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: bundleID)
        guard let rep = t.send(.hello, req, reply: HelloReply.self),
              rep.version == activityProtocolVersion, rep.token != 0 else {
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

    func register(_ activity: IslandActivity) {
        liveActivities[activity.id] = WeakActivity(value: activity)
    }

    func unregister(id: String) {
        liveActivities.removeValue(forKey: id)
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
        guard token != 0, let rep = transport?.send(.poll, PollRequest(token: token), reply: PollReply.self) else { return }
        for event in rep.events {
            switch event {
            case let .mode(activityID, mode):
                liveActivities[activityID]?.value?.handleMode(mode)
            case let .tap(activityID, variant, x, y):
                liveActivities[activityID]?.value?.onTap?(variant, CGPoint(x: x, y: y))
            case let .ended(activityID):
                liveActivities.removeValue(forKey: activityID)?.value?.handleEndedByHost()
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
