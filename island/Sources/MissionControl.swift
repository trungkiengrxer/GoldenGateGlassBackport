import AppKit
import notify

final class MissionControlObserver {
    static let stateNotification = "com.goldengate.island.expose.state"
    static let requestNotification = "com.goldengate.island.expose.request"

    // Dock 25G72's MC and App Expose paths send 1/2/3/4 for entry/settled/exit/finished.
    // Zero is our producer's startup reset. Other advisories are unrelated.
    static func decode(_ value: UInt64, dockPID: Int32?) -> Bool? {
        guard let dockPID, dockPID > 0, value >> 32 == UInt64(UInt32(dockPID)) else { return nil }
        switch UInt32(truncatingIfNeeded: value) {
        case 0, 4: return false
        case 1, 2, 3: return true
        default: return nil
        }
    }

    private var token: Int32 = -1
    private var workspaceObservers: [NSObjectProtocol] = []
    private let changed: (Bool, String?) -> Void
    private var previous: Bool?
    private var previousFailure: String?

    init(changed: @escaping (Bool, String?) -> Void) {
        self.changed = changed
        let result = notify_register_dispatch(Self.stateNotification, &token, .main) { [weak self] _ in self?.refresh() }
        guard result == NOTIFY_STATUS_OK else {
            changed(false, "cannot register Dock expose state notification"); return
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.apple.dock" else { return }
                self?.refresh()
                notify_post(Self.requestNotification)
            })
        }
        refresh()
        // Covers late consumers and coalesced notifications without a polling clock.
        notify_post(Self.requestNotification)
    }

    deinit {
        if token >= 0 { notify_cancel(token) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private func refresh() {
        var value: UInt64 = 0
        let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first(where: { !$0.isTerminated })?.processIdentifier
        let active = notify_get_state(token, &value) == NOTIFY_STATUS_OK ? Self.decode(value, dockPID: pid) : nil
        let failure = active == nil ? "native Dock expose producer unavailable" : nil
        guard active != previous || failure != previousFailure else { return }
        previous = active; previousFailure = failure
        changed(active ?? false, failure)
    }
}

/// MenuBarAgent 27.3 sub_1001d268c / 0x1000c4eb8: classification mask 0x4 restricts expansion.
enum MissionControlPolicy {
    static func effectiveMode(requested: ActivityMode, surfaces: Set<ActivityVariant>, inExpose: Bool,
                              isAV: Bool = false) -> ActivityMode {
        if requested == .hidden { return .hidden }
        if requested == .expanded && !inExpose && surfaces.contains(.expanded) { return .expanded }
        if requested == .minimal || (requested == .expanded && inExpose && isAV) {
            return surfaces.contains(.minimal) ? .minimal : .hidden
        }
        if surfaces.contains(.compactLeading) || surfaces.contains(.compactTrailing) { return .compact }
        return surfaces.contains(.minimal) ? .minimal : .hidden
    }
}
