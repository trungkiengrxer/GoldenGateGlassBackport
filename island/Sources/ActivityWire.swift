// Wire protocol shared by the Island Activity API host (GGIsland.dylib) and every client (ClientKit, GGApp).
// Compiled into both host and clients, so it depends only on Foundation.
// Host size clamps follow 27.3 hostedSceneMetrics (docs/RE-27-CENTERHUD.md line 46):
// compact max content width 112 per side, minimal max 45, expanded max 408 (supplied at runtime by the host).
import Foundation

let activityProtocolVersion = 2
let activityPortName = "com.goldengate.island.api"
let activitySharedAppGroup = "group.com.goldengate.island"
let activityHostReadyNotification = "com.goldengate.island.host.ready"
let activityAliasesReloadNotification = "com.goldengate.island.aliases.reload"

func activitySupportsProtocolVersion(_ version: Int) -> Bool {
    version >= 1 && version <= activityProtocolVersion
}

func activityClientNotification(token: UInt64) -> String { "com.goldengate.island.client.\(token)" }

/// Port names a sandboxed app may look up: "<group>." + activityPortName for each of its app groups.
func activityAliasPortName(group: String) -> String { "\(group).\(activityPortName)" }

/// Normalizes and deduplicates configured app group IDs into alias port names, preserving order.
func activityAliasPortNames(groups: [String]) -> [String] {
    var seen: Set<String> = []
    var out: [String] = []
    for raw in groups {
        let g = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !g.isEmpty else { continue }
        let name = g.hasSuffix(".\(activityPortName)") ? g : activityAliasPortName(group: g)
        if seen.insert(name).inserted { out.append(name) }
    }
    return out
}

enum ActivityMessage: Int32, Sendable {
    case hello = 1, start = 2, update = 3, end = 4, poll = 5
}

public enum ActivityVariant: String, Codable, CaseIterable, Sendable {
    case compactLeading, compactTrailing, minimal, expanded
}

public enum ActivityPriority: String, Codable, Sendable {
    case low, standard, high
}

public enum ActivityMode: String, Codable, Sendable {
    case hidden, compact, minimal, expanded
}

public enum ActivityExpandedLayout: String, Codable, Equatable, Sendable {
    case automatic, square
}

public enum ActivityPointerPhase: String, Codable, Equatable, Sendable {
    case down, drag, up, hoverMove, hoverExit
}

public struct ActivityRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

struct ActivitySurface: Codable, Equatable, Sendable {
    var contextID: UInt32
    var width: Double
    var height: Double
}

struct HostMetrics: Codable, Equatable, Sendable {
    var compactMaxWidth: Double
    var compactHeight: Double
    var minimalMaxWidth: Double
    var minimalHeight: Double
    var expandedMaxWidth: Double
    var sensorWidth: Double? = nil
}

struct HelloRequest: Codable, Equatable, Sendable {
    var version: Int
    var pid: Int32
    var bundleID: String
}

struct HelloReply: Codable, Equatable, Sendable {
    var version: Int
    var token: UInt64
    var metrics: HostMetrics
}

struct StartRequest: Codable, Equatable, Sendable {
    var token: UInt64
    var activityID: String
    var kind: String
    var priority: ActivityPriority
    var surfaces: [String: ActivitySurface]   // key = ActivityVariant.rawValue
    var showsOnLockScreen: Bool? = nil
    var allowsLockScreenExpansion: Bool? = nil
    var preferredMode: ActivityMode? = nil
    var hidesAttachedAVModule: Bool? = nil
    var replacesMicrophoneActivity: Bool? = nil
    var interactiveRects: [String: [ActivityRect]]? = nil
    var expandedLayout: ActivityExpandedLayout? = nil
    var isAlerting: Bool? = nil
    var relevanceScore: Double? = nil
}

struct UpdateRequest: Codable, Equatable, Sendable {
    var token: UInt64
    var activityID: String
    var surfaces: [String: ActivitySurface]
    var preferredMode: ActivityMode? = nil
    var interactiveRects: [String: [ActivityRect]]? = nil
    var expandedLayout: ActivityExpandedLayout? = nil
    var isAlerting: Bool? = nil
    var relevanceScore: Double? = nil
}

struct EndRequest: Codable, Equatable, Sendable {
    var token: UInt64
    var activityID: String
    var dismissAfter: Double
}

struct PollRequest: Codable, Equatable, Sendable {
    var token: UInt64
}

struct PollReply: Codable, Equatable, Sendable {
    var events: [ActivityEvent]
}

struct ActivityReply: Codable, Equatable, Sendable {
    var ok: Bool
    var error: String?
}

enum ActivityEvent: Codable, Equatable, Sendable {
    case mode(activityID: String, mode: ActivityMode)
    case tap(activityID: String, variant: ActivityVariant, x: Double, y: Double)   // variant coordinates, origin top-left
    case ended(activityID: String)
    case pointer(activityID: String, variant: ActivityVariant, phase: ActivityPointerPhase, x: Double, y: Double)
    case scroll(activityID: String, variant: ActivityVariant, x: Double, y: Double, deltaX: Double, deltaY: Double)
}

func encodeActivity<T: Encodable>(_ value: T) -> Data {
    let e = PropertyListEncoder()
    e.outputFormat = .binary
    return (try? e.encode(value)) ?? Data()
}

func decodeActivity<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
    try? PropertyListDecoder().decode(type, from: data)
}

/// hostedSceneMetrics clamp (RE-27-CENTERHUD line 46): compact width <= compactMaxWidth (compactTrailing allows 0 when empty),
/// height = compactHeight; minimal width <= minimalMaxWidth, height = minimalHeight; expanded width <= expandedMaxWidth,
/// height kept; every other width and height at least 1.
func clampSurface(_ s: ActivitySurface, variant: ActivityVariant, metrics: HostMetrics) -> ActivitySurface {
    let w = s.width.isFinite ? s.width : 1
    let h = s.height.isFinite ? s.height : 1
    switch variant {
    case .compactLeading:
        return ActivitySurface(contextID: s.contextID,
                               width: min(max(w, 1), max(metrics.compactMaxWidth, 1)),
                               height: max(metrics.compactHeight, 1))
    case .compactTrailing:
        return ActivitySurface(contextID: s.contextID,
                               width: w <= 0 ? 0 : min(max(w, 1), max(metrics.compactMaxWidth, 1)),
                               height: max(metrics.compactHeight, 1))
    case .minimal:
        return ActivitySurface(contextID: s.contextID,
                               width: min(max(w, 1), max(metrics.minimalMaxWidth, 1)),
                               height: max(metrics.minimalHeight, 1))
    case .expanded:
        return ActivitySurface(contextID: s.contextID,
                               width: min(max(w, 1), max(metrics.expandedMaxWidth, 1)),
                               height: max(h, 1))
    }
}
