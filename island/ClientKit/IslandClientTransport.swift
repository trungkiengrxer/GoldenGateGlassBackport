// Client-side CFMessagePort transport for IslandActivityKit (compiled into ClientKit and GGApp).
// Depends only on ActivityWire.swift, CoreFoundation, Foundation, Security and os.
import CoreFoundation
import Foundation
import Security
import os

private let clientTransportLog = Logger(subsystem: "com.goldengate.island", category: "client")

final class IslandClientTransport {
    private let names: [String]
    private var port: CFMessagePort?
    private var connectedName: String?

    /// Tries each name with CFMessagePortCreateRemote, keeps the first that works.
    init(names: [String]) {
        self.names = names
        reconnect()
    }

    /// Generic name first, then the alias for each app group in the process's own
    /// com.apple.security.application-groups entitlement (SecTaskCreateFromSelf + SecTaskCopyValueForEntitlement).
    static func defaultNames() -> [String] {
        var out = [activityPortName]
        if let task = SecTaskCreateFromSelf(nil),
           let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String] {
            for g in groups where !g.isEmpty {
                out.append(activityAliasPortName(group: g))
            }
        }
        return out
    }

    var isConnected: Bool {
        port.map(CFMessagePortIsValid) == true
    }

    /// Synchronous request, 1 s send and receive timeouts; reconnects once (re-looks-up the names) on failure.
    func send<T: Encodable, R: Decodable>(_ message: ActivityMessage, _ body: T, reply: R.Type) -> R? {
        let payload = encodeActivity(body) as CFData
        func attempt(_ p: CFMessagePort) -> (Int32, R?) {
            var replyData: Unmanaged<CFData>?
            let rc = CFMessagePortSendRequest(p, message.rawValue, payload, 1.0, 1.0,
                                              CFRunLoopMode.defaultMode.rawValue, &replyData)
            guard rc == kCFMessagePortSuccess else { return (rc, nil) }
            let decoded = replyData.flatMap { decodeActivity(R.self, $0.takeRetainedValue() as Data) }
            return (rc, decoded)
        }
        if let p = port, CFMessagePortIsValid(p) {
            let (rc, decoded) = attempt(p)
            if rc == kCFMessagePortSuccess { return decoded }
        }
        reconnect()
        guard let p = port, CFMessagePortIsValid(p) else { return nil }
        let (rc, decoded) = attempt(p)
        return rc == kCFMessagePortSuccess ? decoded : nil
    }

    private func reconnect() {
        if let old = port {
            CFMessagePortInvalidate(old)
            port = nil
        }
        for name in names {
            if let p = CFMessagePortCreateRemote(nil, name as CFString) {
                port = p
                if connectedName != name {
                    connectedName = name
                    clientTransportLog.notice("island transport connected via \(name, privacy: .public)")
                }
                return
            }
        }
    }

    deinit {
        if let port { CFMessagePortInvalidate(port) }
    }
}
