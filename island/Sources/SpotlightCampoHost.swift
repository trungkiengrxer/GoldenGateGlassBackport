// Island-side Campo Spotlight IPC router & CFMessagePort host (GGIsland.dylib in ControlCenter).
// Kept separate from ActivityRegistry / ActivityServer so Live Activities remain completely isolated.
import CoreGraphics
import Foundation
import notify
import os

private let spotlightCampoLog = Logger(subsystem: "com.goldengate.island", category: "spotlight-campo")

struct SpotlightCampoHostGeometry: Equatable {
    let displayID: UInt32
    let sensorRect: CGRect
    let displayFrame: CGRect
    let showWhenIdle: Bool
    let inertRect: CGRect?
    let hasActiveLiveActivity: Bool

    init(
        displayID: UInt32,
        sensorRect: CGRect,
        displayFrame: CGRect,
        showWhenIdle: Bool,
        inertRect: CGRect? = nil,
        hasActiveLiveActivity: Bool = false
    ) {
        self.displayID = displayID
        self.sensorRect = sensorRect
        self.displayFrame = displayFrame
        self.showWhenIdle = showWhenIdle
        self.inertRect = inertRect
        self.hasActiveLiveActivity = hasActiveLiveActivity
    }
}

enum SpotlightCampoHostState: Equatable {
    case idle
    case active(frame: CGRect, cornerRadius: CGFloat)
    case draggingOut(frame: CGRect, cornerRadius: CGFloat, dragDelta: CGSize)
    case preCollapse
    case dropPreview
}

/// Pure backing-panel contract between `SpotlightCampoHostState` and `IslandPanel` (macOS 27.3 single-shell morph).
/// `SPSpotlightPanel` (level 26) owns the continuous `inertPill <-> 480x90` morph shell; `IslandPanel` (level 25)
/// keeps `alphaValue = 1.0` at exact `inertPill` during `.active` / `.draggingOut` so the camera cutout is never exposed.
struct SpotlightCampoPanelDirective: Equatable {
    let alphaValue: CGFloat
    let snapsToInert: Bool
    let forcesSensorBackingVisible: Bool
    let suppressesRimAndShadow: Bool
    let suppressesLiveContent: Bool
    let targetFrame: CGRect
    let targetCornerRadius: CGFloat
    let keyLineOpacity: Double
}

enum SpotlightCampoPanelPolicy {
    static func directive(
        for state: SpotlightCampoHostState,
        inertFrame: CGRect,
        inertCornerRadius: CGFloat,
        sensorFrame: CGRect,
        restFrame: CGRect,
        restCornerRadius: CGFloat,
        isInertZone: Bool,
        restKeyLineOpacity: Double
    ) -> SpotlightCampoPanelDirective {
        switch state {
        case .active, .draggingOut:
            return SpotlightCampoPanelDirective(
                alphaValue: 1.0,
                snapsToInert: true,
                forcesSensorBackingVisible: true,
                suppressesRimAndShadow: true,
                suppressesLiveContent: true,
                targetFrame: inertFrame,
                targetCornerRadius: inertCornerRadius,
                keyLineOpacity: 0.0
            )
        case .preCollapse:
            return SpotlightCampoPanelDirective(
                alphaValue: 1.0,
                snapsToInert: false,
                forcesSensorBackingVisible: false,
                suppressesRimAndShadow: false,
                suppressesLiveContent: false,
                targetFrame: isInertZone ? inertFrame : restFrame,
                targetCornerRadius: isInertZone ? inertCornerRadius : restCornerRadius,
                keyLineOpacity: isInertZone ? 0.35 : 1.0
            )
        case .dropPreview:
            let w = inertFrame.width + 14.0
            let h = inertFrame.height + 2.0
            let previewFrame = CGRect(
                x: sensorFrame.midX - w * 0.5,
                y: sensorFrame.maxY - h,
                width: w,
                height: h
            )
            return SpotlightCampoPanelDirective(
                alphaValue: 1.0,
                snapsToInert: false,
                forcesSensorBackingVisible: false,
                suppressesRimAndShadow: false,
                suppressesLiveContent: true,
                targetFrame: previewFrame,
                targetCornerRadius: h * 0.5,
                keyLineOpacity: 0.75
            )
        case .idle:
            return SpotlightCampoPanelDirective(
                alphaValue: 1.0,
                snapsToInert: false,
                forcesSensorBackingVisible: false,
                suppressesRimAndShadow: false,
                suppressesLiveContent: false,
                targetFrame: restFrame,
                targetCornerRadius: restCornerRadius,
                keyLineOpacity: restKeyLineOpacity
            )
        }
    }

    /// Converts a screen-space Island rect into window-local layer coordinates (`IslandPanel.render`),
    /// matching `splitShapes(for:)` (`offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY)`).
    static func windowLocalRect(fromScreen screenRect: CGRect, panelFrame: CGRect) -> CGRect {
        screenRect.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY)
    }

    /// Resolves the screen-space `displayedShape` rect without double-offsetting `inertScreenRect`.
    static func displayedScreenRect(
        campoOwnsPrimary: Bool,
        inertScreenRect: CGRect,
        localShownRect: CGRect,
        panelFrame: CGRect
    ) -> CGRect {
        if campoOwnsPrimary { return inertScreenRect }
        return localShownRect.offsetBy(dx: panelFrame.minX, dy: panelFrame.minY)
    }
}

enum SpotlightPullGestureAction: Equatable {
    case none
    case show
    case hide
}

/// Vertical pull-down (`.show`) / pull-up (`.hide`) recognizer matching macOS 27.3 `WindowManager.CampoSystemGesture`
/// (`>= 28 pt` vertical dominance, non-conflicting with horizontal Live Activity swipes or idle clicks/long-presses).
struct SpotlightPullGestureTracker {
    static let threshold: CGFloat = 28.0
    static let verticalDominanceRatio: CGFloat = 1.25

    enum Mode: Equatable {
        case show
        case hide
    }

    private var mode: Mode?
    private var startPoint: CGPoint?
    private(set) var triggered = false

    var isActive: Bool { startPoint != nil }

    private(set) var pullSpeed = 0.0
    private var lastY: CGFloat = 0
    private var lastTime: TimeInterval = 0

    mutating func begin(at point: CGPoint, mode: Mode, timestamp: TimeInterval = 0) {
        pullSpeed = 0
        lastY = point.y
        lastTime = timestamp
        self.mode = mode
        self.startPoint = point
        self.triggered = false
    }

    mutating func update(to point: CGPoint, timestamp: TimeInterval = 0) -> SpotlightPullGestureAction {
        guard !triggered, let mode, let start = startPoint else { return .none }
        let dx = abs(point.x - start.x)
        let direction: CGFloat = mode == .show ? -1 : 1
        let distance = (point.y - start.y) * direction
        let dt = timestamp - lastTime
        let speed = dt > 0 ? (point.y - lastY) * direction / dt : 0
        lastY = point.y
        lastTime = timestamp
        guard distance >= Self.threshold, distance >= dx * Self.verticalDominanceRatio else { return .none }
        pullSpeed = speed.isFinite ? max(0, speed) : 0
        triggered = true
        return mode == .show ? .show : .hide
    }

    @discardableResult
    mutating func end() -> Bool {
        let wasTriggered = triggered
        reset()
        return wasTriggered
    }

    mutating func reset() {
        pullSpeed = 0
        mode = nil
        startPoint = nil
        triggered = false
    }
}

/// Liquid mitosis neck connecting the idle Dynamic Island sensor pill to Spotlight while dragging downward to detach.
struct SpotlightMitosisNeck {
    let progress: Double
    let waistWidth: CGFloat
    let path: CGPath
}

enum SpotlightMitosisGeometry {
    static let defaultDetachThreshold: CGFloat = 48.0

    static func neck(
        sensorRect: CGRect,
        spotlightTopPill: CGRect,
        dragDelta: CGSize,
        detachThreshold: CGFloat = defaultDetachThreshold
    ) -> SpotlightMitosisNeck? {
        let dist = hypot(dragDelta.width, dragDelta.height)
        guard dist > 0.5, detachThreshold > 0, dist < detachThreshold else { return nil }
        let progress = min(max(Double(dist / detachThreshold), 0.0), 1.0)
        let sensorBaseW = max(12.0, sensorRect.width * 0.86)
        let waistW = max(6.0, sensorBaseW * CGFloat(1.0 - 0.82 * progress))
        let pillBridgeW = max(waistW + 8.0, min(spotlightTopPill.width * 0.34, sensorBaseW * CGFloat(1.18 - 0.55 * progress)))

        let topY = sensorRect.midY
        let rawBotY = min(spotlightTopPill.maxY - 2.0, sensorRect.minY - max(2.0, abs(dragDelta.height) * 0.65))
        let botY = min(topY - 4.0, rawBotY)
        let midY = (topY + botY) * 0.5

        let topX = sensorRect.midX
        let botX = sensorRect.midX + dragDelta.width * 0.45
        let midX = (topX + botX) * 0.5

        let path = CGMutablePath()
        path.move(to: CGPoint(x: topX - sensorBaseW * 0.5, y: topY))
        path.addLine(to: CGPoint(x: topX + sensorBaseW * 0.5, y: topY))
        path.addQuadCurve(
            to: CGPoint(x: botX + pillBridgeW * 0.5, y: botY),
            control: CGPoint(x: midX + waistW * 0.5, y: midY)
        )
        path.addLine(to: CGPoint(x: botX - pillBridgeW * 0.5, y: botY))
        path.addQuadCurve(
            to: CGPoint(x: topX - sensorBaseW * 0.5, y: topY),
            control: CGPoint(x: midX - waistW * 0.5, y: midY)
        )
        path.closeSubpath()
        return SpotlightMitosisNeck(progress: progress, waistWidth: waistW, path: path)
    }
}

/// Pure, transport-free protocol handler and per-display Spotlight Campo state table.
final class SpotlightCampoRouter {
    private let geometryProvider: (UInt32) -> SpotlightCampoHostGeometry?
    private let onStateChange: (UInt32, SpotlightCampoHostState) -> Void
    var watchPID: ((Int32) -> Void)?

    private var states: [UInt32: SpotlightCampoHostState] = [:]
    private struct Owner: Equatable {
        let pid: Int32
        let session: UInt64?
    }
    private var owners: [UInt32: Owner] = [:]
    // Retain only the last versioned event per watched process for exact ACK replay.
    private var lastEvent: [Int32: SpotlightStateEvent] = [:]
    private var releaseTokens: [UInt32: (id: UUID, token: Int32)] = [:]

    deinit {
        for channel in releaseTokens.values where channel.token != NOTIFY_TOKEN_INVALID { notify_cancel(channel.token) }
    }

    private func observeRelease(_ id: UUID?, display: UInt32, owner: Owner) {
        if let old = releaseTokens.removeValue(forKey: display), old.token != NOTIFY_TOKEN_INVALID { notify_cancel(old.token) }
        guard let id else { return }
        var token: Int32 = NOTIFY_TOKEN_INVALID
        let status = notify_register_dispatch(spotlightReleaseNotification(id), &token, .main) { [weak self] _ in
            guard let self, self.owners[display] == owner, self.releaseTokens[display]?.id == id else { return }
            self.removeDisplay(display)
        }
        // Claim identity must survive even if the optional fallback channel is unavailable.
        releaseTokens[display] = (id, status == NOTIFY_STATUS_OK ? token : NOTIFY_TOKEN_INVALID)
    }

    fileprivate var pendingPull: (display: UInt32, session: UInt32?, speed: Double)?

    func removeDisplay(_ id: UInt32) {
        if pendingPull?.display == id { pendingPull = nil }
        if let channel = releaseTokens.removeValue(forKey: id), channel.token != NOTIFY_TOKEN_INVALID { notify_cancel(channel.token) }
        owners[id] = nil
        setState(.idle, for: id)
    }

    func hideRequest(displayID: UInt32) -> SpotlightVisibilityRequest? {
        guard let session = owners[displayID]?.session else { return nil }
        switch state(for: displayID) {
        case .active, .draggingOut: return SpotlightVisibilityRequest(displayID: displayID, hideSession: session)
        default: return nil
        }
    }

    func signalReady(displayID: UInt32) {
        guard let owner = owners[displayID], let session = owner.session,
              case .active = state(for: displayID) else { return }
        notify_post(spotlightReadyNotification(pid: owner.pid, session: session))
    }

    init(
        geometryProvider: @escaping (UInt32) -> SpotlightCampoHostGeometry?,
        onStateChange: @escaping (UInt32, SpotlightCampoHostState) -> Void
    ) {
        self.geometryProvider = geometryProvider
        self.onStateChange = onStateChange
    }

    func state(for displayID: UInt32) -> SpotlightCampoHostState {
        states[displayID] ?? .idle
    }

    func resetAll() {
        pendingPull = nil
        for channel in releaseTokens.values where channel.token != NOTIFY_TOKEN_INVALID { notify_cancel(channel.token) }
        releaseTokens.removeAll()
        owners.removeAll()
        lastEvent.removeAll()
        for displayID in Array(states.keys) {
            setState(.idle, for: displayID)
        }
        states.removeAll()
    }

    /// Point-in-region check aligned with macOS 27.3 `MenuBarClient` (`0x29e1d9d30` / `0x29e1d9f70`):
    /// evaluates the dragged Spotlight top-pill horizontal center (top edge or top-pill vertical center)
    /// against `region`, preventing wide floating panels from falsely capturing horizontally off-center.
    static func isFrameInRegion(_ frame: CGRect, region: CGRect) -> Bool {
        let topAnchor = CGPoint(x: frame.midX, y: frame.maxY)
        let topPillCenterY = frame.maxY - min(frame.height * 0.5, 43.0)
        let topPillCenter = CGPoint(x: frame.midX, y: topPillCenterY)
        return region.contains(topAnchor) || region.contains(topPillCenter)
    }

    func handle(_ msgid: Int32, _ data: Data) -> Data? {
        guard let message = SpotlightCampoMessage(rawValue: msgid) else { return nil }
        switch message {
        case .queryGeometry:
            guard let req = decodeSpotlightWire(SpotlightQueryRequest.self, from: data),
                  req.version == spotlightCampoProtocolVersion else {
                return encodeSpotlightWire(SpotlightGeometryReply(
                    ok: false,
                    displayID: 0,
                    islandAvailable: false,
                    sensorRect: SpotlightWireRect(.zero),
                    dropRegion: SpotlightWireRect(.zero),
                    showWhenIdle: false
                ))
            }
            guard let geom = geometryProvider(req.displayID) else {
                return encodeSpotlightWire(SpotlightGeometryReply(
                    ok: true,
                    displayID: req.displayID,
                    islandAvailable: false,
                    sensorRect: SpotlightWireRect(.zero),
                    dropRegion: SpotlightWireRect(.zero),
                    showWhenIdle: false
                ))
            }
            let drop = GGSpotlightWire.dropRegion(sensorRect: geom.sensorRect)
            var speed: Double?
            if req.fromPull == true, pendingPull?.display == geom.displayID, pendingPull?.session == req.hideSession {
                speed = pendingPull?.speed
                pendingPull = nil
            }
            return encodeSpotlightWire(SpotlightGeometryReply(
                ok: true,
                displayID: geom.displayID,
                islandAvailable: true,
                sensorRect: SpotlightWireRect(geom.sensorRect),
                dropRegion: SpotlightWireRect(drop),
                showWhenIdle: geom.showWhenIdle,
                inertRect: geom.inertRect.map(SpotlightWireRect.init),
                hasActiveLiveActivity: geom.hasActiveLiveActivity,
                supportsTakeoverSignal: true,
                pullSpeed: speed
            ))

        case .stateUpdate:
            guard let ev = decodeSpotlightWire(SpotlightStateEvent.self, from: data),
                  ev.version == spotlightCampoProtocolVersion else {
                return encodeSpotlightWire(SpotlightAckReply(ok: false, inDropZone: false, dropRegion: nil))
            }
            let refused = SpotlightAckReply(ok: false, inDropZone: false, dropRegion: nil)
            guard ev.pid > 0, let geom = geometryProvider(ev.displayID) else { return encodeSpotlightWire(refused) }
            let targetDisplay = geom.displayID
            let drop: CGRect? = GGSpotlightWire.dropRegion(sensorRect: geom.sensorRect)
            let owner = Owner(pid: ev.pid, session: ev.session)
            let current = owners[targetDisplay]
            let terminal = ev.phase == .dismissed || ev.phase == .detached
            if !terminal {
                let r = ev.panelFrame
                guard r.x.isFinite, r.y.isFinite, r.width >= 0, r.height >= 0,
                      (r.x + r.width).isFinite, (r.y + r.height).isFinite,
                      ev.cornerRadius.isFinite, ev.cornerRadius >= 0,
                      ev.dragDeltaX.isFinite, ev.dragDeltaY.isFinite else { return encodeSpotlightWire(refused) }
            }
            if let seq = ev.sequence, let last = lastEvent[ev.pid], let previous = last.sequence {
                if seq <= previous {
                    return encodeSpotlightWire(SpotlightAckReply(ok: terminal && ev == last, inDropZone: false, dropRegion: nil))
                }
                if let session = ev.session, let latest = last.session {
                    guard session >= latest else { return encodeSpotlightWire(refused) }
                    // A still-open floating panel can acquire a fresh claim after changing displays.
                    if session == latest, last.phase == .dismissed, !terminal,
                       ev.releaseID == nil || ev.releaseID == last.releaseID { return encodeSpotlightWire(refused) }
                }
            }
            switch ev.phase {
            case .willShow: break
            case .redocked, .draggingIn:
                guard current == nil || current == owner else { return encodeSpotlightWire(refused) }
            case .dismissed, .detached:
                guard current == nil || current == owner else { return encodeSpotlightWire(refused) }
                if let claim = releaseTokens[targetDisplay], ev.releaseID != claim.id { return encodeSpotlightWire(refused) }
                // A timed-out acquisition can still be in flight. Record the terminal sequence even when idle.
                if current == nil, ev.sequence != nil {
                    lastEvent[ev.pid] = ev
                    watchPID?(ev.pid)
                    return encodeSpotlightWire(SpotlightAckReply(ok: true, inDropZone: false, dropRegion: nil))
                }
            case .frameChanged, .draggingOut:
                guard current == owner else { return encodeSpotlightWire(refused) }
            }
            if ev.sequence != nil { lastEvent[ev.pid] = ev }
            if !terminal && current != owner {
                owners[targetDisplay] = owner
                watchPID?(ev.pid)
                guard owners[targetDisplay] == owner else { return encodeSpotlightWire(refused) }
            }
            if !terminal && (current != owner || (ev.releaseID != nil && releaseTokens[targetDisplay]?.id != ev.releaseID)) {
                observeRelease(ev.releaseID, display: targetDisplay, owner: owner)
            }

            let frame = ev.panelFrame.cgRect
            let inDropZone = ev.session == nil
                ? (drop.map { Self.isFrameInRegion(frame, region: $0) } ?? false)
                : GGSpotlightWire.proximity(content: frame, target: geom.inertRect ?? geom.sensorRect) >= 0.5
            let inPreCollapseZone = drop.map {
                Self.isFrameInRegion(frame, region: GGSpotlightWire.preCollapseRegion(for: $0))
            } ?? false

            switch ev.phase {
            case .willShow, .frameChanged, .redocked:
                let active = SpotlightCampoHostState.active(frame: frame, cornerRadius: CGFloat(ev.cornerRadius))
                if current != owner && state(for: targetDisplay) == active {
                    // Readiness belongs to the incoming session even when both panels have identical geometry.
                    onStateChange(targetDisplay, active)
                } else {
                    setState(active, for: targetDisplay)
                }
            case .draggingOut:
                setState(.draggingOut(frame: frame, cornerRadius: CGFloat(ev.cornerRadius), dragDelta: CGSize(width: ev.dragDeltaX, height: ev.dragDeltaY)), for: targetDisplay)
            case .draggingIn:
                if inDropZone {
                    setState(.dropPreview, for: targetDisplay)
                } else if inPreCollapseZone {
                    setState(.preCollapse, for: targetDisplay)
                } else {
                    setState(.idle, for: targetDisplay)
                }
            case .detached, .dismissed:
                removeDisplay(targetDisplay)
            }

            return encodeSpotlightWire(SpotlightAckReply(
                ok: true,
                inDropZone: inDropZone,
                dropRegion: drop.map { SpotlightWireRect($0) }
            ))
        }
    }

    func clientDied(pid: Int32) {
        lastEvent[pid] = nil
        for (displayID, owner) in owners where owner.pid == pid {
            removeDisplay(displayID)
        }
    }

    private func setState(_ next: SpotlightCampoHostState, for displayID: UInt32) {
        let prev = states[displayID] ?? .idle
        if next == .idle {
            states.removeValue(forKey: displayID)
        } else {
            states[displayID] = next
        }
        guard prev != next else { return }
        onStateChange(displayID, next)
    }
}

private func spotlightCampoServerCallback(
    _ port: CFMessagePort?,
    _ msgid: Int32,
    _ data: CFData?,
    _ info: UnsafeMutableRawPointer?
) -> Unmanaged<CFData>? {
    guard let info, let data else { return nil }
    let host = Unmanaged<SpotlightCampoHost>.fromOpaque(info).takeUnretainedValue()
    guard let reply = host.router.handle(msgid, data as Data) else { return nil }
    return Unmanaged.passRetained(reply as CFData)
}

/// CFMessagePort + PID-exit watchdog wrapper around SpotlightCampoRouter.
final class SpotlightCampoHost {
    let router: SpotlightCampoRouter
    private let runLoop: CFRunLoop
    private var port: CFMessagePort?
    private var source: CFRunLoopSource?
    private var pidSources: [Int32: DispatchSourceProcess] = [:]

    private var visibilityToken: Int32 = NOTIFY_TOKEN_INVALID
    private let visibilityName: String

    func requestVisibility(_ request: SpotlightVisibilityRequest, pullSpeed: Double = 0) {
        if request.hideSession != nil, router.hideRequest(displayID: request.displayID) != request { return }
        if visibilityToken == NOTIFY_TOKEN_INVALID {
            guard notify_register_check(visibilityName, &visibilityToken) == NOTIFY_STATUS_OK else { return }
        }
        guard notify_set_state(visibilityToken, request.state) == NOTIFY_STATUS_OK else { return }
        router.pendingPull = pullSpeed.isFinite && pullSpeed > 0 ? (request.displayID, request.hideSession, pullSpeed) : nil
        if notify_post(visibilityName) != NOTIFY_STATUS_OK { router.pendingPull = nil }
    }

    init?(
        portName: String = spotlightCampoPortName,
        visibilityName: String = spotlightVisibilityNotificationName,
        geometryProvider: @escaping (UInt32) -> SpotlightCampoHostGeometry?,
        onStateChange: @escaping (UInt32, SpotlightCampoHostState) -> Void
    ) {
        self.visibilityName = visibilityName
        self.router = SpotlightCampoRouter(geometryProvider: geometryProvider, onStateChange: onStateChange)
        self.runLoop = CFRunLoopGetCurrent()

        var ctx = CFMessagePortContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        guard let port = CFMessagePortCreateLocal(nil, portName as CFString, spotlightCampoServerCallback, &ctx, nil),
              let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else {
            spotlightCampoLog.error("failed to register CFMessagePort \(portName, privacy: .public)")
            return nil
        }
        CFRunLoopAddSource(runLoop, source, .commonModes)
        self.port = port
        self.source = source
        self.router.watchPID = { [weak self] pid in
            self?.watch(pid: pid)
        }
    }

    deinit { stop() }

    func stop() {
        if visibilityToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(visibilityToken)
            visibilityToken = NOTIFY_TOKEN_INVALID
        }
        for (_, src) in pidSources { src.cancel() }
        pidSources.removeAll()
        router.resetAll()
        if let source {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            self.source = nil
        }
        if let port {
            CFMessagePortInvalidate(port)
            self.port = nil
        }
    }

    private func watch(pid: Int32) {
        guard pid > 0, pidSources[pid] == nil else { return }
        let src = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        let rl = runLoop
        src.setEventHandler { [weak self] in
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                guard let self else { return }
                self.pidSources.removeValue(forKey: pid)?.cancel()
                self.router.clientDied(pid: pid)
            }
            CFRunLoopWakeUp(rl)
        }
        pidSources[pid] = src
        src.resume()
        if kill(pid, 0) != 0 && errno == ESRCH {
            pidSources.removeValue(forKey: pid)?.cancel()
            router.clientDied(pid: pid)
        }
    }
}
