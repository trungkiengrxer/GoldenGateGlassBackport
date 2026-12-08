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

    mutating func begin(at point: CGPoint, mode: Mode) {
        self.mode = mode
        self.startPoint = point
        self.triggered = false
    }

    mutating func update(to point: CGPoint) -> SpotlightPullGestureAction {
        guard !triggered, let mode, let start = startPoint else { return .none }
        let dx = abs(point.x - start.x)
        switch mode {
        case .show:
            let pullDown = start.y - point.y
            guard pullDown >= Self.threshold, pullDown >= dx * Self.verticalDominanceRatio else { return .none }
            triggered = true
            return .show
        case .hide:
            let pullUp = point.y - start.y
            guard pullUp >= Self.threshold, pullUp >= dx * Self.verticalDominanceRatio else { return .none }
            triggered = true
            return .hide
        }
    }

    @discardableResult
    mutating func end() -> Bool {
        let wasTriggered = triggered
        mode = nil
        startPoint = nil
        triggered = false
        return wasTriggered
    }

    mutating func reset() {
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
    private var clientDisplays: [Int32: Set<UInt32>] = [:]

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
        clientDisplays.removeAll()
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
            return encodeSpotlightWire(SpotlightGeometryReply(
                ok: true,
                displayID: geom.displayID,
                islandAvailable: true,
                sensorRect: SpotlightWireRect(geom.sensorRect),
                dropRegion: SpotlightWireRect(drop),
                showWhenIdle: geom.showWhenIdle,
                inertRect: geom.inertRect.map(SpotlightWireRect.init),
                hasActiveLiveActivity: geom.hasActiveLiveActivity
            ))

        case .stateUpdate:
            guard let ev = decodeSpotlightWire(SpotlightStateEvent.self, from: data),
                  ev.version == spotlightCampoProtocolVersion else {
                return encodeSpotlightWire(SpotlightAckReply(ok: false, inDropZone: false, dropRegion: nil))
            }
            let geom = geometryProvider(ev.displayID)
            let drop = geom.map { GGSpotlightWire.dropRegion(sensorRect: $0.sensorRect) }
            let targetDisplay = geom?.displayID ?? ev.displayID

            if ev.pid > 0 {
                watchPID?(ev.pid)
                clientDisplays[ev.pid, default: []].insert(targetDisplay)
            }

            let frame = ev.panelFrame.cgRect
            let inDropZone = drop.map { Self.isFrameInRegion(frame, region: $0) } ?? false
            let inPreCollapseZone = drop.map {
                Self.isFrameInRegion(frame, region: GGSpotlightWire.preCollapseRegion(for: $0))
            } ?? false

            switch ev.phase {
            case .willShow, .frameChanged, .redocked:
                setState(.active(frame: frame, cornerRadius: CGFloat(ev.cornerRadius)), for: targetDisplay)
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
                setState(.idle, for: targetDisplay)
            }

            return encodeSpotlightWire(SpotlightAckReply(
                ok: true,
                inDropZone: inDropZone,
                dropRegion: drop.map { SpotlightWireRect($0) }
            ))
        }
    }

    func clientDied(pid: Int32) {
        guard let displays = clientDisplays.removeValue(forKey: pid) else { return }
        for displayID in displays {
            setState(.idle, for: displayID)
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

    static func postSpotlightToggle() {
        notify_post(spotlightToggleNotificationName)
    }

    init?(
        portName: String = spotlightCampoPortName,
        geometryProvider: @escaping (UInt32) -> SpotlightCampoHostGeometry?,
        onStateChange: @escaping (UInt32, SpotlightCampoHostState) -> Void
    ) {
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
