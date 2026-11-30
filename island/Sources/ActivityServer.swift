// Host-side CFMessagePort transport for client Live Activities: serves ActivityRegistry requests on the
// current run loop, watches client PIDs for abnormal exit, and notifies clients via Darwin notify.
import Foundation
import notify
import os

private let activityServerLog = Logger(subsystem: "com.goldengate.island", category: "activity")

private func activityServerCallback(
    _ port: CFMessagePort?,
    _ msgid: Int32,
    _ data: CFData?,
    _ info: UnsafeMutableRawPointer?
) -> Unmanaged<CFData>? {
    guard let info, let data else { return nil }
    let server = Unmanaged<ActivityServer>.fromOpaque(info).takeUnretainedValue()
    guard let reply = server.registry.handle(msgid, data as Data) else { return nil }
    return Unmanaged.passRetained(reply as CFData)
}

final class ActivityServer {
    /// Names the island registers: the generic name + one alias per known sandboxed client app group.
    static let defaultNames: [String] = [
        activityPortName,
        activityAliasPortName(group: "group.com.apple.VoiceMemos.shared"),
    ]

    fileprivate let registry: ActivityRegistry
    private let runLoop: CFRunLoop
    private var ports: [(CFMessagePort, CFRunLoopSource)] = []
    private var pidSources: [Int32: DispatchSourceProcess] = [:]

    /// Registers a local CFMessagePort for each name on the current run loop (common modes); requests go to registry.handle.
    /// Starts a DispatchSource process-exit source (queue .main) for every pid registry.watchPID reports, dispatching
    /// registry.clientDied(pid:) onto this server's run loop (main in production, server thread in tests).
    /// Sets registry.notifyClient to notify_post(activityClientNotification(token:)).
    /// Posts activityHostReadyNotification once all ports are registered.
    init?(registry: ActivityRegistry, names: [String]) {
        self.registry = registry
        self.runLoop = CFRunLoopGetCurrent()
        var ctx = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        for name in names {
            guard let port = CFMessagePortCreateLocal(nil, name as CFString, activityServerCallback, &ctx, nil),
                  let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else {
                activityServerLog.error("failed to register CFMessagePort \(name, privacy: .public)")
                continue
            }
            CFRunLoopAddSource(runLoop, source, .commonModes)
            ports.append((port, source))
        }
        guard !ports.isEmpty else { return nil }
        registry.notifyClient = { token in
            notify_post(activityClientNotification(token: token))
        }
        registry.watchPID = { [weak self] pid in
            self?.watch(pid: pid)
        }
        notify_post(activityHostReadyNotification)
    }

    func stop() {
        for (_, src) in pidSources { src.cancel() }
        pidSources.removeAll()
        for (port, source) in ports {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            CFMessagePortInvalidate(port)
        }
        ports.removeAll()
    }

    deinit { stop() }

    private func watch(pid: Int32) {
        guard pid > 0, pidSources[pid] == nil else { return }
        let src = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        let rl = runLoop
        src.setEventHandler { [weak self] in
            // Dispatch onto the server's run loop so ActivityRegistry stays single-threaded in both
            // production (main run loop) and tests (dedicated server thread).
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                guard let self else { return }
                self.pidSources.removeValue(forKey: pid)?.cancel()
                self.registry.clientDied(pid: pid)
            }
            CFRunLoopWakeUp(rl)
        }
        pidSources[pid] = src
        src.resume()
        if kill(pid, 0) != 0 && errno == ESRCH {
            pidSources.removeValue(forKey: pid)?.cancel()
            registry.clientDied(pid: pid)
        }
    }
}
