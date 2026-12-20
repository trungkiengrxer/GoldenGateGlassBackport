// Host-side registry for client Live Activities: handles wire messages, enforces one activity per bundle
// (27.3 maximumLiveActivitiesPerApp = 1, docs/RE-27-CENTERHUD.md), clamps surfaces to hostedSceneMetrics,
// ranks activities, and queues host-to-client events. Single-threaded (main queue in production; server
// run loop in tests), no locks.
import CoreGraphics
import Foundation

struct ClientActivity: Equatable {
    let token: UInt64
    let pid: Int32
    let bundleID: String
    let activityID: String
    let kind: String
    var priority: ActivityPriority
    var surfaces: [ActivityVariant: ActivitySurface]   // already clamped
    let order: Int   // start sequence number, for stable ranking
    var showsOnLockScreen: Bool = false
    var allowsLockScreenExpansion: Bool = false
    var hidesAttachedAVModule: Bool = false
    var replacesMicrophoneActivity: Bool = false
    var interactiveRects: [ActivityVariant: [CGRect]] = [:]
    var expandedLayout: ActivityExpandedLayout = .automatic
    var isAlerting: Bool = false
    var relevanceScore: Double = 0
    var id: String { "\(token)/\(activityID)" }
}

final class ActivityRegistry {
    private struct Client {
        let pid: Int32
        let bundleID: String
        let version: Int
    }

    private let metrics: () -> HostMetrics
    var onBatch: ((() -> Void) -> Void)?           // optional coalescing wrapper around multi-callback dispatch (.start/.update)
    var onChange: (() -> Void)?                    // activities list or surfaces changed: host re-renders
    var onExpandRequest: ((String, Bool) -> Void)? // (ClientActivity.id, expand): client requested expanded/collapsed
    var notifyClient: ((UInt64) -> Void)?          // post activityClientNotification(token:)
    var watchPID: ((Int32) -> Void)?               // host starts a process-exit source for a new pid
    private(set) var activities: [ClientActivity] = []  // ranked: priority high > standard > low, then lower order first

    private var nextToken: UInt64 = 1
    private(set) var nextOrder = 0
    private var clients: [UInt64: Client] = [:]
    private var watchedPIDs: Set<Int32> = []
    // Local transport budget, not an Apple animation constant. Reserve space for up, hoverExit, mode and ended.
    private static let eventLimit = 256
    private var events: [UInt64: [ActivityEvent]] = [:]
    // Capture survives polling, but not replacement of the pressed surface.
    private(set) var pointerTarget: (id: String, variant: ActivityVariant)?
    func cancelPointer() { pointerTarget = nil }
    private var lastMode: [String: ActivityMode] = [:]
    private var pendingDismiss: [String: DispatchWorkItem] = [:]

    init(metrics: @escaping () -> HostMetrics) {
        self.metrics = metrics
    }

    /// Returns the encoded reply, or nil for an unknown message kind or unreadable payload.
    func handle(_ message: Int32, _ data: Data) -> Data? {
        guard let kind = ActivityMessage(rawValue: message) else { return nil }
        switch kind {
        case .hello:
            guard let req = decodeActivity(HelloRequest.self, data) else { return nil }
            let m = metrics()
            guard activitySupportsProtocolVersion(req.version) else {
                return encodeActivity(HelloReply(version: activityProtocolVersion, token: 0, metrics: m))
            }
            let token = nextToken
            nextToken += 1
            clients[token] = Client(pid: req.pid, bundleID: req.bundleID, version: req.version)
            if watchedPIDs.insert(req.pid).inserted { watchPID?(req.pid) }
            return encodeActivity(HelloReply(version: req.version, token: token, metrics: m))

        case .start:
            guard let req = decodeActivity(StartRequest.self, data) else { return nil }
            guard let client = clients[req.token] else {
                return encodeActivity(ActivityReply(ok: false, error: "unknown token"))
            }
            let surfaces = clampedSurfaces(req.surfaces)
            let rects = parsedRects(req.interactiveRects, surfaces: surfaces)
            let showsLock = req.showsOnLockScreen ?? false
            let expandsLock = req.allowsLockScreenExpansion ?? false
            let hidesAV = req.hidesAttachedAVModule ?? false
            let replacesMic = req.replacesMicrophoneActivity ?? false
            let alerting = req.isAlerting ?? false
            let relevance = req.relevanceScore ?? 0
            let activityID: String
            if let idx = activities.firstIndex(where: { $0.token == req.token && $0.activityID == req.activityID }) {
                let old = activities[idx]
                if let pending = pendingDismiss.removeValue(forKey: old.id) {
                    pending.cancel()
                    discardEvents(for: old)
                    lastMode[old.id] = nil
                } else if old.surfaces != surfaces {
                    discardEvents(for: old, replacingWith: surfaces)
                }
                let updated = ClientActivity(token: req.token, pid: client.pid, bundleID: client.bundleID,
                                             activityID: req.activityID, kind: req.kind, priority: req.priority,
                                             surfaces: surfaces, order: old.order,
                                             showsOnLockScreen: showsLock, allowsLockScreenExpansion: expandsLock,
                                             hidesAttachedAVModule: hidesAV, replacesMicrophoneActivity: replacesMic,
                                             interactiveRects: rects,
                                             expandedLayout: req.expandedLayout ?? .automatic,
                                             isAlerting: alerting, relevanceScore: relevance)
                activities[idx] = updated
                activityID = updated.id
                sortActivities()
            } else {
                // A delayed .ended for a reused ID must not tear down the new registration on its first poll.
                events[req.token]?.removeAll { $0 == .ended(activityID: req.activityID) }
                // Keep outstanding terminal notifications intact if the client keeps registering without polling.
                if let queue = events[req.token], queue.count >= Self.eventLimit - 4,
                   queue.count(where: { if case .ended = $0 { return true }; return false }) >= Self.eventLimit - 4 {
                    return encodeActivity(ActivityReply(ok: false, error: "poll pending events before starting"))
                }
                // 27.3 maximumLiveActivitiesPerApp = 1 for external bundles; ClockAngel siblings (Alarms, Timer,
                // Stopwatch) coexist in the registry and are arbitrated by LimitLiveActivitiesPerAppStep (sub_10000e13c).
                if client.bundleID != TimerActivityClient.bundleID {
                    let replaced = activities.filter { $0.bundleID == client.bundleID }
                    if !replaced.isEmpty {
                        activities.removeAll { $0.bundleID == client.bundleID }
                        for old in replaced {
                            pendingDismiss.removeValue(forKey: old.id)?.cancel()
                            lastMode.removeValue(forKey: old.id)
                            discardEvents(for: old)
                            enqueue(.ended(activityID: old.activityID), for: old.token)
                        }
                    }
                }
                let order = nextOrder
                nextOrder += 1
                let created = ClientActivity(token: req.token, pid: client.pid, bundleID: client.bundleID,
                                             activityID: req.activityID, kind: req.kind, priority: req.priority,
                                             surfaces: surfaces, order: order,
                                             showsOnLockScreen: showsLock, allowsLockScreenExpansion: expandsLock,
                                             hidesAttachedAVModule: hidesAV, replacesMicrophoneActivity: replacesMic,
                                             interactiveRects: rects,
                                             expandedLayout: req.expandedLayout ?? .automatic,
                                             isAlerting: alerting, relevanceScore: relevance)
                activities.append(created)
                activityID = created.id
                sortActivities()
            }
            dispatchBatched {
                onChange?()
                if let pref = req.preferredMode, activities.contains(where: { $0.id == activityID }) {
                    onExpandRequest?(activityID, pref == .expanded)
                }
            }
            return encodeActivity(ActivityReply(ok: true, error: nil))

        case .update:
            guard let req = decodeActivity(UpdateRequest.self, data) else { return nil }
            guard let idx = activities.firstIndex(where: { $0.token == req.token && $0.activityID == req.activityID }) else {
                return encodeActivity(ActivityReply(ok: false, error: "unknown activity"))
            }
            let surfaces = clampedSurfaces(req.surfaces)
            var rects = req.interactiveRects.map { parsedRects($0, surfaces: surfaces) }
            var changed = false
            if activities[idx].surfaces != surfaces {
                let old = activities[idx]
                discardEvents(for: old, replacingWith: surfaces)
                if rects == nil {
                    // Legacy clients may omit unchanged rectangles. Only reuse them on the same context.
                    var kept: [ActivityVariant: [CGRect]] = [:]
                    for (variant, list) in old.interactiveRects {
                        guard let surface = surfaces[variant], old.surfaces[variant]?.contextID == surface.contextID else { continue }
                        let bounds = CGRect(x: 0, y: 0, width: surface.width, height: surface.height)
                        kept[variant] = list.map { $0.intersection(bounds) }.filter { !$0.isEmpty }
                    }
                    rects = kept
                }
                activities[idx].surfaces = surfaces
                changed = true
            }
            if let rects, activities[idx].interactiveRects != rects {
                activities[idx].interactiveRects = rects
                changed = true
            }
            if let layout = req.expandedLayout, activities[idx].expandedLayout != layout {
                activities[idx].expandedLayout = layout
                changed = true
            }
            if let alerting = req.isAlerting, activities[idx].isAlerting != alerting {
                activities[idx].isAlerting = alerting
                changed = true
            }
            if let relevance = req.relevanceScore, activities[idx].relevanceScore != relevance {
                activities[idx].relevanceScore = relevance
                changed = true
            }
            let updatedID = activities[idx].id
            if changed || req.preferredMode != nil {
                dispatchBatched {
                    if changed { onChange?() }
                    if let pref = req.preferredMode, activities.contains(where: { $0.id == updatedID }) {
                        onExpandRequest?(updatedID, pref == .expanded)
                    }
                }
            }
            return encodeActivity(ActivityReply(ok: true, error: nil))

        case .end:
            guard let req = decodeActivity(EndRequest.self, data) else { return nil }
            guard let idx = activities.firstIndex(where: { $0.token == req.token && $0.activityID == req.activityID }) else {
                return encodeActivity(ActivityReply(ok: false, error: "unknown activity"))
            }
            let id = activities[idx].id
            discardEvents(for: activities[idx])
            pendingDismiss.removeValue(forKey: id)?.cancel()
            if req.dismissAfter <= 0 {
                removeActivity(id: id)
            } else {
                let item = DispatchWorkItem { [weak self] in
                    self?.pendingDismiss.removeValue(forKey: id)
                    self?.removeActivity(id: id)
                }
                pendingDismiss[id] = item
                DispatchQueue.main.asyncAfter(deadline: .now() + req.dismissAfter, execute: item)
            }
            return encodeActivity(ActivityReply(ok: true, error: nil))

        case .poll:
            guard let req = decodeActivity(PollRequest.self, data) else { return nil }
            let queued = events.removeValue(forKey: req.token) ?? []
            return encodeActivity(PollReply(events: queued))
        }
    }

    /// Removes every activity and token of `pid`; fires onChange once if any activity was removed.
    func clientDied(pid: Int32) {
        watchedPIDs.remove(pid)
        let deadTokens = clients.filter { $0.value.pid == pid }.map(\.key)
        for t in deadTokens {
            clients.removeValue(forKey: t)
            events.removeValue(forKey: t)
        }
        let dead = activities.filter { $0.pid == pid }
        guard !dead.isEmpty else { return }
        activities.removeAll { $0.pid == pid }
        for a in dead {
            if pointerTarget?.id == a.id { cancelPointer() }
            pendingDismiss.removeValue(forKey: a.id)?.cancel()
            lastMode.removeValue(forKey: a.id)
        }
        onChange?()
    }

    /// Queues .mode only when it differs from the last reported mode for `id` (ClientActivity.id).
    func report(mode: ActivityMode, activityID id: String) {
        guard let a = activities.first(where: { $0.id == id }), lastMode[id] != mode else { return }
        lastMode[id] = mode
        enqueue(.mode(activityID: a.activityID, mode: mode), for: a.token)
    }

    func reportTap(activityID id: String, variant: ActivityVariant, point: CGPoint) {
        guard let a = activities.first(where: { $0.id == id }) else { return }
        enqueue(.tap(activityID: a.activityID, variant: variant, x: Double(point.x), y: Double(point.y)), for: a.token)
    }

    /// Delivers pointer lifecycle (down/drag/up/hover) only to v2+ clients so v1 PollReply decoders stay compatible.
    func reportPointer(activityID id: String, variant: ActivityVariant, phase: ActivityPointerPhase, point: CGPoint) {
        if phase == .down { cancelPointer() }
        if phase == .drag || phase == .up {
            guard pointerTarget?.id == id, pointerTarget?.variant == variant else { return }
            if phase == .up { cancelPointer() }
        }
        guard let a = activities.first(where: { $0.id == id }), (clients[a.token]?.version ?? 1) >= 2 else { return }
        enqueue(.pointer(activityID: a.activityID, variant: variant, phase: phase, x: Double(point.x), y: Double(point.y)),
                for: a.token)
    }

    /// Delivers scroll wheel deltas only to v2+ clients so v1 PollReply decoders stay compatible.
    func reportScroll(activityID id: String, variant: ActivityVariant, point: CGPoint, deltaX: Double, deltaY: Double) {
        guard let a = activities.first(where: { $0.id == id }), (clients[a.token]?.version ?? 1) >= 2 else { return }
        enqueue(.scroll(activityID: a.activityID, variant: variant, x: Double(point.x), y: Double(point.y),
                        deltaX: deltaX, deltaY: deltaY), for: a.token)
    }

    private func clampedSurfaces(_ raw: [String: ActivitySurface]) -> [ActivityVariant: ActivitySurface] {
        let m = metrics()
        var out: [ActivityVariant: ActivitySurface] = [:]
        for (k, s) in raw {
            guard let v = ActivityVariant(rawValue: k) else { continue }
            out[v] = clampSurface(s, variant: v, metrics: m)
        }
        return out
    }

    private func parsedRects(_ raw: [String: [ActivityRect]]?,
                             surfaces: [ActivityVariant: ActivitySurface]) -> [ActivityVariant: [CGRect]] {
        guard let raw else { return [:] }
        var out: [ActivityVariant: [CGRect]] = [:]
        for (k, list) in raw {
            guard let v = ActivityVariant(rawValue: k) else { continue }
            let bounds = surfaces[v].map { CGRect(x: 0, y: 0, width: $0.width, height: $0.height) }
            let rects: [CGRect] = list.compactMap { r in
                guard r.width.isFinite, r.height.isFinite, r.x.isFinite, r.y.isFinite,
                      r.width > 0, r.height > 0 else { return nil }
                let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
                return bounds.map { rect.intersection($0) } ?? rect
            }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
            out[v] = rects
        }
        return out
    }

    private func discardEvents(for old: ClientActivity, replacingWith next: [ActivityVariant: ActivitySurface]? = nil) {
        if let target = pointerTarget, target.id == old.id,
           next == nil || next?[target.variant]?.contextID != old.surfaces[target.variant]?.contextID {
            cancelPointer()
        }
        events[old.token]?.removeAll { event in
            switch event {
            case let .mode(id, _), let .ended(id): return next == nil && id == old.activityID
            case let .tap(id, v, _, _), let .pointer(id, v, _, _, _), let .scroll(id, v, _, _, _, _):
                return id == old.activityID && (next == nil || next?[v]?.contextID != old.surfaces[v]?.contextID)
            }
        }
    }

    var isLocalActivity: ((String) -> Bool)?

    private func enqueue(_ event: ActivityEvent, for token: UInt64) {
        let id: String
        switch event {
        case let .mode(raw, _), let .tap(raw, _, _, _), let .ended(raw),
             let .pointer(raw, _, _, _, _), let .scroll(raw, _, _, _, _, _): id = raw
        }
        let key = "\(token)/\(id)"
        guard pendingDismiss[key] == nil, isLocalActivity?(key) != true else { return }
        if case let .pointer(_, variant, phase, _, _) = event, phase == .hoverMove || phase == .drag,
           let last = events[token]?.indices.last,
           case .pointer(id, variant, phase, _, _)? = events[token]?[last] {
            events[token]?[last] = event
            return
        }
        if (events[token]?.count ?? 0) >= Self.eventLimit - 4 {
            // Never discard an accepted down or its up. Under pressure shed motion samples before discrete input.
            events[token]?.removeAll { queued in
                switch queued {
                case .scroll, .pointer(_, _, .drag, _, _), .pointer(_, _, .hoverMove, _, _): return true
                case .mode:
                    if case .mode = event { return true }
                    return false
                default: return false
                }
            }
            if (events[token]?.count ?? 0) >= Self.eventLimit - 4 {
                switch event {
                case .mode, .ended: break
                case .pointer(_, _, .up, _, _), .pointer(_, _, .hoverExit, _, _):
                    guard (events[token]?.count ?? 0) < Self.eventLimit - 1 else { return }
                default: return
                }
            }
        }
        if case let .pointer(_, variant, .down, _, _) = event { pointerTarget = (key, variant) }
        events[token, default: []].append(event)
        notifyClient?(token)
    }

    private func removeActivity(id: String) {
        guard let idx = activities.firstIndex(where: { $0.id == id }) else { return }
        activities.remove(at: idx)
        lastMode.removeValue(forKey: id)
        onChange?()
    }

    private func dispatchBatched(_ body: () -> Void) {
        if let onBatch { onBatch(body) } else { body() }
    }

    private func sortActivities() {
        activities.sort { a, b in
            let pa = Self.rank(a.priority), pb = Self.rank(b.priority)
            return pa != pb ? pa > pb : a.order < b.order
        }
    }

    private static func rank(_ p: ActivityPriority) -> Int {
        switch p {
        case .high: return 2
        case .standard: return 1
        case .low: return 0
        }
    }
}
