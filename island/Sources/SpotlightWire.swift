// Shared Foundation-only wire protocol between GGSpotlight.dylib (Spotlight.app) and GGIsland.dylib (ControlCenter).
// Compiled into both dylibs so neither depends on the other's UI types or ActivityRegistry.
import Foundation

let spotlightCampoProtocolVersion = 1
let spotlightCampoPortName = "com.goldengate.island.spotlight"
let spotlightVisibilityNotificationName = "com.goldengate.spotlight.visibility"

// Darwin notifications can coalesce. Publish the desired state, not a count of toggles.
// The high word is zero for show; a hide is scoped to the invocation that began the pull.
struct SpotlightVisibilityRequest: Equatable {
    let displayID: UInt32
    let hideSession: UInt32?

    init?(displayID: UInt32, hideSession: UInt64? = nil) {
        guard displayID != 0 else { return nil }
        if let hideSession, hideSession == 0 || hideSession > UInt32.max { return nil }
        self.displayID = displayID
        self.hideSession = hideSession.map { UInt32($0) }
    }

    init?(state: UInt64) {
        let session = state >> 32
        self.init(displayID: UInt32(truncatingIfNeeded: state), hideSession: session == 0 ? nil : session)
    }

    var state: UInt64 { UInt64(hideSession ?? 0) << 32 | UInt64(displayID) }
}
let spotlightSettingsNotificationName = "com.goldengate.spotlight.settings"

enum SpotlightCampoMessage: Int32, Sendable {
    case queryGeometry = 1
    case stateUpdate = 2
}

struct SpotlightWireRect: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

enum SpotlightCampoPhase: String, Codable, Equatable, Sendable {
    case willShow
    case frameChanged
    case draggingOut
    case detached
    case draggingIn
    case redocked
    case dismissed
}

struct SpotlightQueryRequest: Codable, Equatable, Sendable {
    var version: Int = spotlightCampoProtocolVersion
    var displayID: UInt32
    var fromPull: Bool? = nil
    var hideSession: UInt32? = nil
}

struct SpotlightGeometryReply: Codable, Equatable, Sendable {
    var ok: Bool
    var displayID: UInt32
    var islandAvailable: Bool
    var sensorRect: SpotlightWireRect
    var dropRegion: SpotlightWireRect
    var showWhenIdle: Bool
    var inertRect: SpotlightWireRect? = nil
    var hasActiveLiveActivity: Bool? = nil
    var supportsTakeoverSignal: Bool? = nil
    var pullSpeed: Double? = nil
}

func spotlightReadyNotification(pid: Int32, session: UInt64) -> String {
    "com.goldengate.island.ready.\(pid).\(session)"
}

struct SpotlightStateEvent: Codable, Equatable, Sendable {
    var version: Int = spotlightCampoProtocolVersion
    var pid: Int32
    var displayID: UInt32
    var phase: SpotlightCampoPhase
    var panelFrame: SpotlightWireRect
    var cornerRadius: Double
    var dragDeltaX: Double = 0
    var dragDeltaY: Double = 0
    // Optional for mixed-version installs; sequence is monotonic across invocations of this process.
    var session: UInt64? = nil
    var sequence: UInt64? = nil
    // A drag can reacquire ownership in the same invocation. Never reuse a release channel across claims.
    var releaseID: UUID? = nil
}

func spotlightReleaseNotification(_ id: UUID) -> String {
    "com.goldengate.island.release.\(id.uuidString)"
}

struct SpotlightAckReply: Codable, Equatable, Sendable {
    var ok: Bool
    var inDropZone: Bool
    var dropRegion: SpotlightWireRect?
}

func encodeSpotlightWire<T: Encodable>(_ value: T) -> Data {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    return (try? encoder.encode(value)) ?? Data()
}

func decodeSpotlightWire<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
    try? PropertyListDecoder().decode(type, from: data)
}

enum GGSpotlightWire {
    // MacIslandMitosisStage 26C5047e: 0x2663f8d7c (rect distance), 0x2663f94b4 (proximity).
    static func proximity(content: CGRect, target: CGRect) -> CGFloat {
        guard !content.isEmpty, !target.isEmpty else { return 0 }
        let x = max(0, target.minX - content.maxX, content.minX - target.maxX)
        let y = max(0, target.minY - content.maxY, content.minY - target.maxY)
        return min(1, max(0, (30 - hypot(x, y)) / 20))
    }

    /// Exact macOS 27.3 `MenuBarAgent` (`0x1001d6758`) `campoDropRegion`:
    /// `sensorRect` outset by `top = 0`, `leading/trailing = -20`, `bottom = -120` in AppKit Y-up coordinates.
    static func dropRegion(sensorRect: CGRect) -> CGRect {
        CGRect(
            x: sensorRect.minX - 20.0,
            y: sensorRect.minY - 120.0,
            width: sensorRect.width + 40.0,
            height: sensorRect.height + 120.0
        )
    }

    /// Exact macOS 27.3 `MenuBarClient` (`0x29e1d9f70`) early drag-in pre-collapse region around `dropRegion`.
    static func preCollapseRegion(for dropRegion: CGRect) -> CGRect {
        dropRegion.insetBy(dx: -160.0, dy: -160.0)
    }
}

/// Computes the top-center magnetic drop region around an Island sensor frame (in AppKit screen coordinates).
func spotlightDropRegion(sensorRect: CGRect, displayFrame: CGRect) -> CGRect {
    _ = displayFrame
    return GGSpotlightWire.dropRegion(sensorRect: sensorRect)
}
