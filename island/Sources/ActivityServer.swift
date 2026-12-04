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
    static let appGroupsDefaultsKey = "activityAppGroups"
    static let globalAppGroupsDefaultsKey = "GGIsland.activityAppGroups"
    static var systemAppGroups: [String] {
        CFPreferencesCopyValue(appGroupsDefaultsKey as CFString, "com.goldengate.island" as CFString,
                               kCFPreferencesAnyUser, kCFPreferencesAnyHost) as? [String] ?? []
    }

    /// Names the island registers: generic name + shared sandbox group + configured app groups.
    static var defaultNames: [String] { defaultNames() }

    static func defaultNames(
        suiteDefaults: UserDefaults? = UserDefaults(suiteName: "com.goldengate.island"),
        globalDefaults: UserDefaults = .standard,
        systemAppGroups: [String] = ActivityServer.systemAppGroups
    ) -> [String] {
        let base = [
            activityPortName,
            activityAliasPortName(group: activitySharedAppGroup),
        ]
        let extra = (suiteDefaults?.stringArray(forKey: appGroupsDefaultsKey) ?? [])
            + (globalDefaults.stringArray(forKey: globalAppGroupsDefaultsKey) ?? [])
            + systemAppGroups
        var seen: Set<String> = []
        var out: [String] = []
        for name in base + activityAliasPortNames(groups: extra) where seen.insert(name).inserted {
            out.append(name)
        }
        return out
    }

    fileprivate let registry: ActivityRegistry
    private let runLoop: CFRunLoop
    private var ports: [(CFMessagePort, CFRunLoopSource)] = []
    private var registeredNames: Set<String> = []
    private var pidSources: [Int32: DispatchSourceProcess] = [:]
    private var aliasReloadToken: Int32 = NOTIFY_TOKEN_INVALID

    /// Registers a local CFMessagePort for each name on the current run loop (common modes); requests go to registry.handle.
    /// Starts a DispatchSource process-exit source (queue .main) for every pid registry.watchPID reports, dispatching
    /// registry.clientDied(pid:) onto this server's run loop (main in production, server thread in tests).
    /// Sets registry.notifyClient to notify_post(activityClientNotification(token:)).
    /// Posts activityHostReadyNotification once all ports are registered.
    init?(registry: ActivityRegistry, names: [String]) {
        self.registry = registry
        self.runLoop = CFRunLoopGetCurrent()
        for name in names {
            _ = registerPort(name: name)
        }
        guard !ports.isEmpty else { return nil }
        registry.notifyClient = { token in
            notify_post(activityClientNotification(token: token))
        }
        registry.watchPID = { [weak self] pid in
            self?.watch(pid: pid)
        }
        let rl = runLoop
        var tok: Int32 = NOTIFY_TOKEN_INVALID
        if notify_register_dispatch(activityAliasesReloadNotification, &tok, .main, { [weak self] _ in
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                self?.reloadConfiguredAliases()
            }
            CFRunLoopWakeUp(rl)
        }) == NOTIFY_STATUS_OK {
            aliasReloadToken = tok
        }
        notify_post(activityHostReadyNotification)
    }

    @discardableResult
    func registerPort(name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if registeredNames.contains(trimmed) { return true }
        var ctx = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        guard let port = CFMessagePortCreateLocal(nil, trimmed as CFString, activityServerCallback, &ctx, nil),
              let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else {
            activityServerLog.error("failed to register CFMessagePort \(trimmed, privacy: .public)")
            return false
        }
        CFRunLoopAddSource(runLoop, source, .commonModes)
        ports.append((port, source))
        registeredNames.insert(trimmed)
        return true
    }

    @discardableResult
    func registerAlias(group: String) -> Bool {
        let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let name = trimmed.hasSuffix(".\(activityPortName)") ? trimmed : activityAliasPortName(group: trimmed)
        return registerPort(name: name)
    }

    private func reloadConfiguredAliases() {
        for name in Self.defaultNames() {
            _ = registerPort(name: name)
        }
    }

    func stop() {
        if aliasReloadToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(aliasReloadToken)
            aliasReloadToken = NOTIFY_TOKEN_INVALID
        }
        for (_, src) in pidSources { src.cancel() }
        pidSources.removeAll()
        for (port, source) in ports {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            CFMessagePortInvalidate(port)
        }
        ports.removeAll()
        registeredNames.removeAll()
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
