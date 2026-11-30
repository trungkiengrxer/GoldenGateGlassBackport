// Wire protocol shared by the Island Activity API host (GGIsland.dylib) and every client (ClientKit, GGApp).
// Compiled into both host and clients, so it depends only on Foundation.
// Host size clamps follow 27.3 hostedSceneMetrics (docs/RE-27-CENTERHUD.md line 46):
// compact max content width 112 per side, minimal max 45, expanded max 408 (supplied at runtime by the host).
import Foundation

let activityProtocolVersion = 1
let activityPortName = "com.goldengate.island.api"
let activityHostReadyNotification = "com.goldengate.island.host.ready"

func activityClientNotification(token: UInt64) -> String { "com.goldengate.island.client.\(token)" }

/// Port names a sandboxed app may look up: "<group>." + activityPortName for each of its app groups.
func activityAliasPortName(group: String) -> String { "\(group).\(activityPortName)" }

enum ActivityMessage: Int32 {
    case hello = 1, start = 2, update = 3, end = 4, poll = 5
}

public enum ActivityVariant: String, Codable, CaseIterable {
    case compactLeading, compactTrailing, minimal, expanded
}

public enum ActivityPriority: String, Codable {
    case low, standard, high
}

public enum ActivityMode: String, Codable {
    case hidden, compact, minimal, expanded
}

struct ActivitySurface: Codable, Equatable {
    var contextID: UInt32
    var width: Double
    var height: Double
}

struct HostMetrics: Codable, Equatable {
    var compactMaxWidth: Double
    var compactHeight: Double
    var minimalMaxWidth: Double
    var minimalHeight: Double
    var expandedMaxWidth: Double
}

struct HelloRequest: Codable, Equatable {
    var version: Int
    var pid: Int32
    var bundleID: String
}

struct HelloReply: Codable, Equatable {
    var version: Int
    var token: UInt64
    var metrics: HostMetrics
}

struct StartRequest: Codable, Equatable {
    var token: UInt64
    var activityID: String
    var kind: String
    var priority: ActivityPriority
    var surfaces: [String: ActivitySurface]   // key = ActivityVariant.rawValue
}

struct UpdateRequest: Codable, Equatable {
    var token: UInt64
    var activityID: String
    var surfaces: [String: ActivitySurface]
}

struct EndRequest: Codable, Equatable {
    var token: UInt64
    var activityID: String
    var dismissAfter: Double
}

struct PollRequest: Codable, Equatable {
    var token: UInt64
}

struct PollReply: Codable, Equatable {
    var events: [ActivityEvent]
}

struct ActivityReply: Codable, Equatable {
    var ok: Bool
    var error: String?
}

enum ActivityEvent: Codable, Equatable {
    case mode(activityID: String, mode: ActivityMode)
    case tap(activityID: String, variant: ActivityVariant, x: Double, y: Double)   // variant coordinates, origin top-left
    case ended(activityID: String)
}

func encodeActivity<T: Encodable>(_ value: T) -> Data {
    let e = PropertyListEncoder()
    e.outputFormat = .binary
    return (try? e.encode(value)) ?? Data()
}

func decodeActivity<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
    try? PropertyListDecoder().decode(type, from: data)
}

/// hostedSceneMetrics clamp (RE-27-CENTERHUD line 46): compact width <= compactMaxWidth, height = compactHeight;
/// minimal width <= minimalMaxWidth, height = minimalHeight; expanded width <= expandedMaxWidth, height kept;
/// every width and height at least 1.
func clampSurface(_ s: ActivitySurface, variant: ActivityVariant, metrics: HostMetrics) -> ActivitySurface {
    let w = s.width.isFinite ? s.width : 1
    let h = s.height.isFinite ? s.height : 1
    switch variant {
    case .compactLeading, .compactTrailing:
        return ActivitySurface(contextID: s.contextID,
                               width: min(max(w, 1), max(metrics.compactMaxWidth, 1)),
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
