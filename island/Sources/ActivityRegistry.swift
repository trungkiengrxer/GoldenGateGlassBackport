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
    var id: String { "\(token)/\(activityID)" }
}

final class ActivityRegistry {
    private struct Client {
        let pid: Int32
        let bundleID: String
        let version: Int
    }

    private let metrics: () -> HostMetrics
    var onChange: (() -> Void)?                    // activities list or surfaces changed: host re-renders
    var onExpandRequest: ((String, Bool) -> Void)? // (ClientActivity.id, expand): client requested expanded/collapsed
    var notifyClient: ((UInt64) -> Void)?          // post activityClientNotification(token:)
    var watchPID: ((Int32) -> Void)?               // host starts a process-exit source for a new pid
    private(set) var activities: [ClientActivity] = []  // ranked: priority high > standard > low, then lower order first

    private var nextToken: UInt64 = 1
    private var nextOrder = 0
    private var clients: [UInt64: Client] = [:]
    private var watchedPIDs: Set<Int32> = []
    private var events: [UInt64: [ActivityEvent]] = [:]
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
            let activityID: String
            if let idx = activities.firstIndex(where: { $0.token == req.token && $0.activityID == req.activityID }) {
                let old = activities[idx]
                pendingDismiss.removeValue(forKey: old.id)?.cancel()
                let updated = ClientActivity(token: req.token, pid: client.pid, bundleID: client.bundleID,
                                             activityID: req.activityID, kind: req.kind, priority: req.priority,
                                             surfaces: surfaces, order: old.order,
                                             showsOnLockScreen: showsLock, allowsLockScreenExpansion: expandsLock,
                                             hidesAttachedAVModule: hidesAV, replacesMicrophoneActivity: replacesMic,
                                             interactiveRects: rects,
                                             expandedLayout: req.expandedLayout ?? .automatic)
                activities[idx] = updated
                activityID = updated.id
                sortActivities()
                onChange?()
            } else {
                // 27.3 maximumLiveActivitiesPerApp = 1: replace any existing activity from the same bundle.
                let replaced = activities.filter { $0.bundleID == client.bundleID }
                if !replaced.isEmpty {
                    activities.removeAll { $0.bundleID == client.bundleID }
                    for old in replaced {
                        pendingDismiss.removeValue(forKey: old.id)?.cancel()
                        lastMode.removeValue(forKey: old.id)
                        enqueue(.ended(activityID: old.activityID), for: old.token)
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
                                             expandedLayout: req.expandedLayout ?? .automatic)
                activities.append(created)
                activityID = created.id
                sortActivities()
                onChange?()
            }
            if let pref = req.preferredMode {
                onExpandRequest?(activityID, pref == .expanded)
            }
            return encodeActivity(ActivityReply(ok: true, error: nil))

        case .update:
            guard let req = decodeActivity(UpdateRequest.self, data) else { return nil }
            guard let idx = activities.firstIndex(where: { $0.token == req.token && $0.activityID == req.activityID }) else {
                return encodeActivity(ActivityReply(ok: false, error: "unknown activity"))
            }
            let surfaces = clampedSurfaces(req.surfaces)
            let rects = req.interactiveRects.map { parsedRects($0, surfaces: surfaces) }
            var changed = false
            if activities[idx].surfaces != surfaces {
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
            if changed { onChange?() }
            if let pref = req.preferredMode {
                onExpandRequest?(activities[idx].id, pref == .expanded)
            }
            return encodeActivity(ActivityReply(ok: true, error: nil))

        case .end:
            guard let req = decodeActivity(EndRequest.self, data) else { return nil }
            guard let idx = activities.firstIndex(where: { $0.token == req.token && $0.activityID == req.activityID }) else {
                return encodeActivity(ActivityReply(ok: false, error: "unknown activity"))
            }
            let id = activities[idx].id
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

    private func enqueue(_ event: ActivityEvent, for token: UInt64) {
        events[token, default: []].append(event)
        notifyClient?(token)
    }

    private func removeActivity(id: String) {
        guard let idx = activities.firstIndex(where: { $0.id == id }) else { return }
        activities.remove(at: idx)
        lastMode.removeValue(forKey: id)
        onChange?()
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
