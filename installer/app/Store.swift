// State and actions of the management app (machine checks, GGApp.* keys, kill-switch, guard, uninstall).
// The pure parts (effect list, log parsing, machine check codes) live in Model.swift, which is tested.
import AppKit
import Darwin
import Observation
import notify

private struct GlassLogCacheEntry: Sendable {
    let stamp: FileStamp
    let tail: String
    let reports: [FeatureStatus]
}

private struct RefreshSnapshot: Sendable {
    let problemCode: Int32?
    let daemonRunning: Bool
    let agentRunning: Bool
    let glassActive: Bool
    let glassFeatures: [FeatureStatus]
    let appFeatures: [FeatureStatus]
    let islandFeatures: [FeatureStatus]
    let sessionOn: Bool
    let excluded: [String]
    let featureLogCache: FeatureLogCache
    let glassLogCache: GlassLogCacheEntry?
}

@Observable @MainActor
final class Store {
    nonisolated static let sharedDir = "/Users/Shared/GoldenGate"
    nonisolated static let disableFile = sharedDir + "/disable"
    nonisolated static let glassLog = "/Library/Logs/WindowServer/GoldenGate/ggglass.log"
    nonisolated static let bootsFile = "/Library/Logs/WindowServer/GoldenGate/boots.plist"
    nonisolated static let loader = "/Library/GoldenGate/app/GGAppLoader.dylib"
    nonisolated static let home = ProcessInfo.processInfo.environment["GG_HOME"] ?? NSHomeDirectory()
    nonisolated static let logsDir = home + "/Library/Logs/GoldenGate"
    nonisolated static let userCacheDir: String? = {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_CACHE_DIR, &buf, buf.count)
        guard n > 0, n <= buf.count else { return nil }
        let path = String(cString: buf)
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }()
    nonisolated static let iconAgentLogDir: String? = userCacheDir.map { $0 + "/com.apple.iconservicesagent/GoldenGate" }
    private static let focusRefreshCooldown: TimeInterval = 5.0

    var language: UILanguage = UILanguage.parse(UserDefaults.standard.string(forKey: UILanguage.prefKey))
    private var problemCode: Int32?
    var problem: String? { problemCode.flatMap { machineProblem(checkExitCode: $0, language: language) } }
    var daemonRunning = false
    var agentRunning = false
    var glassActive = false    // the current WindowServer has loaded GGGlass
    var glassFeatures: [FeatureStatus] = []
    var appFeatures: [FeatureStatus] = []
    var islandFeatures: [FeatureStatus] = []
    var sessionOn = false
    var glassOff = false
    var appOff = false
    var values: [String: Bool] = [:]
    var logLevel: LogLevel = .standard
    var excluded: [String] = []
    var glassChanged = false   // GGGlass kill-switch changed during this app run: WindowServer restart needed
    var pendingSystemRestarts: Set<String> = []
    var pendingSystemRestartKeys: [String] = []
    var pendingAppEffectKeys: [String] = []
    private var hasRestartFailure = false
    private var isRefreshing = false
    private var pendingRefreshIncludeMachineCheck: Bool?
    private var lastRefreshCompletedAt: TimeInterval?
    private var featureLogCache = FeatureLogCache()
    private var glassLogCache: GlassLogCacheEntry?
    var restartFailure: String? {
        guard hasRestartFailure else { return nil }
        return language == .vietnamese
            ? "Không thể khởi động lại một số giao diện hệ thống. Hãy thử lại, hoặc đăng xuất rồi đăng nhập lại."
            : "Some system interfaces could not restart. Try again, or log out and back in."
    }

    var everythingOff: Bool { glassOff && appOff }
    var islandEnabled: Bool { values["island"] ?? true }
    var syncedLyricsEnabled: Bool { values["syncedLyrics"] ?? false }
    var lyricsBackdropEnabled: Bool { values["lyricsBackdrop"] ?? false }
    var spotlightCampoEnabled: Bool { values["spotlightCampo"] ?? true }

    func setLanguage(_ newLanguage: UILanguage) {
        language = newLanguage
        UserDefaults.standard.set(newLanguage.rawValue, forKey: UILanguage.prefKey)
    }

    func dismissAppRestartReminder() {
        pendingAppEffectKeys.removeAll()
    }

    private func syncFastState() {
        language = UILanguage.parse(UserDefaults.standard.string(forKey: UILanguage.prefKey))
        glassOff = FileManager.default.fileExists(atPath: Self.disableFile)
        appOff = pref("GGApp.disable") ?? false
        values = Dictionary(uniqueKeysWithValues: allEffects.map { ($0.key, pref($0.prefKey) ?? $0.defaultOn) })
        logLevel = LogLevel.parse(stringPref(logLevelPrefKey))
    }

    func refreshOnWindowFocus() {
        refresh(force: false, includeMachineCheck: false)
    }

    func refresh(force: Bool = true, includeMachineCheck: Bool = false) {
        syncFastState()
        let runCheck = includeMachineCheck || problemCode == nil
        if !force {
            let now = ProcessInfo.processInfo.systemUptime
            guard shouldStartAutoRefresh(
                lastCompletedAt: lastRefreshCompletedAt,
                now: now,
                cooldown: Self.focusRefreshCooldown,
                inFlight: isRefreshing
            ) else { return }
        }
        if isRefreshing {
            pendingRefreshIncludeMachineCheck = (pendingRefreshIncludeMachineCheck ?? false) || runCheck
            return
        }

        isRefreshing = true
        let checkPath = runCheck ? (Bundle.main.path(forResource: "check", ofType: "sh") ?? "") : nil
        let existingProblemCode = problemCode
        let uid = getuid()
        let currentFeatureCache = featureLogCache
        let currentGlassCache = glassLogCache

        Task { [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                await Self.collectSystemSnapshot(
                    checkPath: checkPath,
                    existingProblemCode: existingProblemCode,
                    uid: uid,
                    featureLogCache: currentFeatureCache,
                    glassLogCache: currentGlassCache
                )
            }.value
            guard let self else { return }
            self.problemCode = snapshot.problemCode
            self.daemonRunning = snapshot.daemonRunning
            self.agentRunning = snapshot.agentRunning
            self.glassActive = snapshot.glassActive
            self.glassFeatures = snapshot.glassFeatures
            self.appFeatures = snapshot.appFeatures
            self.islandFeatures = snapshot.islandFeatures
            self.sessionOn = snapshot.sessionOn
            self.excluded = snapshot.excluded
            self.featureLogCache = snapshot.featureLogCache
            self.glassLogCache = snapshot.glassLogCache
            self.lastRefreshCompletedAt = ProcessInfo.processInfo.systemUptime
            self.isRefreshing = false
            if let nextCheck = self.pendingRefreshIncludeMachineCheck {
                self.pendingRefreshIncludeMachineCheck = nil
                self.refresh(force: true, includeMachineCheck: nextCheck)
            }
        }
    }

    private nonisolated static func collectSystemSnapshot(
        checkPath: String?,
        existingProblemCode: Int32?,
        uid: uid_t,
        featureLogCache initialFeatureCache: FeatureLogCache,
        glassLogCache existingGlassCache: GlassLogCacheEntry?
    ) async -> RefreshSnapshot {
        async let daemonTask = Task.detached(priority: .userInitiated) {
            Self.run("/bin/launchctl", ["print", "system/com.goldengateglass.daemon"]).status == 0
        }.value
        async let agentTask = Task.detached(priority: .userInitiated) {
            Self.run("/bin/launchctl", ["print", "gui/\(uid)/com.goldengateglass.agent"]).status == 0
        }.value
        async let sessionTask = Task.detached(priority: .userInitiated) {
            Self.run("/bin/launchctl", ["getenv", "DYLD_INSERT_LIBRARIES"]).out.contains(Self.loader)
        }.value
        async let checkTask: Int32? = {
            guard let checkPath else { return existingProblemCode }
            return await Task.detached(priority: .userInitiated) {
                Self.run("/bin/zsh", [checkPath]).status
            }.value
        }()

        let ws = Self.windowServerPID()
        let glassEntry: GlassLogCacheEntry?
        let glassActive: Bool
        let glassFeatures: [FeatureStatus]
        if let stamp = Self.fileStamp(Self.glassLog) {
            let entry: GlassLogCacheEntry
            if let existing = existingGlassCache, existing.stamp == stamp {
                entry = existing
            } else {
                let content = Self.tail(Self.glassLog, bytes: 256 * 1024)
                entry = GlassLogCacheEntry(stamp: stamp, tail: content, reports: parseFeatureStatuses(log: content))
            }
            glassEntry = entry
            glassActive = ws > 0 && glassLoaded(log: entry.tail, windowServerPID: ws)
            glassFeatures = latestFeatureStatuses(entry.reports, pid: ws)
        } else {
            glassEntry = nil
            glassActive = false
            glassFeatures = []
        }

        let dirs = Self.existingLogDirs()
        var cache = initialFeatureCache
        var activeLogPaths: Set<String> = [Self.logsDir + "/ggisland.log"]
        var appReports: [FeatureStatus] = []
        for dir in dirs {
            let appLog = dir + "/ggapp.log"
            activeLogPaths.insert(appLog)
            appReports += cache.reports(for: appLog, stamp: Self.fileStamp, read: { Self.tail($0, bytes: 256 * 1024) })
        }
        if let iconDir = Self.iconAgentLogDir {
            let iconLog = iconDir + "/ggicon.log"
            activeLogPaths.insert(iconLog)
            appReports += cache.reports(for: iconLog, stamp: Self.fileStamp, read: { Self.tail($0, bytes: 256 * 1024) })
        }
        let appFeatures = latestFeatureStatuses(appReports)

        let islandReports = cache.reports(
            for: Self.logsDir + "/ggisland.log",
            stamp: Self.fileStamp,
            read: { Self.tail($0, bytes: 256 * 1024) }
        )
        let islandFeatures = latestFeatureStatuses(islandReports, pid: latestReportingPID(islandReports))
        cache.prune(keeping: activeLogPaths)

        let excluded = excludedBundleIDs(
            guardDirs: dirs.map { $0 + "/guard" },
            list: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
        )

        let (problemCode, daemonRunning, agentRunning, sessionOn) = await (checkTask, daemonTask, agentTask, sessionTask)
        return RefreshSnapshot(
            problemCode: problemCode,
            daemonRunning: daemonRunning,
            agentRunning: agentRunning,
            glassActive: glassActive,
            glassFeatures: glassFeatures,
            appFeatures: appFeatures,
            islandFeatures: islandFeatures,
            sessionOn: sessionOn,
            excluded: excluded,
            featureLogCache: cache,
            glassLogCache: glassEntry
        )
    }

    func set(_ key: String, _ on: Bool) {
        let prefKey = allEffects.first(where: { $0.key == key })?.prefKey ?? ("GGApp." + key)
        setPref(prefKey, on)
        values[key] = on
        let restarts = systemInterfaceRestarts(key: key)
        if !restarts.isEmpty {
            pendingSystemRestarts.formUnion(restarts)
            if !pendingSystemRestartKeys.contains(key) {
                pendingSystemRestartKeys.append(key)
            }
        } else if !notifiesIslandSettings(key: key) && !notifiesSpotlightSettings(key: key) {
            if !pendingAppEffectKeys.contains(key) {
                pendingAppEffectKeys.append(key)
            }
        }
        if notifiesIslandSettings(key: key) { notify_post(islandSettingsNotificationName) }
        if notifiesSpotlightSettings(key: key) { notify_post(spotlightSettingsNotificationName) }
    }

    func setLogLevel(_ level: LogLevel) {
        setStringPref(logLevelPrefKey, level.rawValue)
        logLevel = level
    }

    func restartSystemInterfaces() {
        let requested = pendingSystemRestarts.isEmpty ? Set(systemInterfaceRestarts(key: "disable")) : pendingSystemRestarts
        let refreshIcons = requested.contains("com.apple.iconservices.iconservicesagent")
        if refreshIcons {
            notify_post("com.apple.iconservicesd.clearCache.immediately")
            if let cacheDir = Self.userCacheDir {
                for path in iconCachePaths(userCacheDir: cacheDir) {
                    try? FileManager.default.removeItem(atPath: path)
                }
            }
        }
        pendingSystemRestarts = applySystemInterfaceRestarts(requested) { service in
            if service == "com.apple.Dock.agent", refreshIcons, let cacheDir = Self.userCacheDir {
                try? FileManager.default.removeItem(atPath: cacheDir + "/com.apple.dock.iconcache")
            }
            return Self.run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(service)"]).status == 0
        }
        if requested.contains("com.apple.SystemUIServer.agent") {
            // RunningBoard suspends ScreenshotControls.appex and defers SIGTERM; force-kill so Control Center reconnects.
            _ = Self.run("/usr/bin/killall", ["-9", "ScreenshotControls"])
        }
        hasRestartFailure = !pendingSystemRestarts.isEmpty
        if pendingSystemRestarts.isEmpty {
            pendingSystemRestartKeys.removeAll()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
    }

    func turnOff() {
        FileManager.default.createFile(atPath: Self.disableFile, contents: nil)
        setPref("GGApp.disable", true)
        pendingSystemRestarts.formUnion(systemInterfaceRestarts(key: "disable"))
        if !pendingSystemRestartKeys.contains("disable") {
            pendingSystemRestartKeys.append("disable")
        }
        glassChanged = true
        refresh()
    }

    /// Like `ggglass on` + `ggapp on`: remove the kill-switch and the crash guard history of GGGlass and of apps.
    func turnOn() {
        for f in [Self.disableFile, Self.bootsFile, Self.logsDir + "/guard"] + guardDirs() {
            try? FileManager.default.removeItem(atPath: f)
        }
        setPref("GGApp.disable", nil)
        pendingSystemRestarts.formUnion(systemInterfaceRestarts(key: "disable"))
        if !pendingSystemRestartKeys.contains("disable") {
            pendingSystemRestartKeys.append("disable")
        }
        glassChanged = true
        refresh()
    }

    func allowAgain(_ bundleID: String) {
        for dir in guardDirs() {
            for ext in ["excluded", "crashes", "legibility-boots"] {
                try? FileManager.default.removeItem(atPath: "\(dir)/\(bundleID).\(ext)")
            }
        }
        excluded.removeAll { $0 == bundleID }
        if let service = systemInterfaceService(forExcludedName: bundleID) {
            if Self.run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(service)"]).status == 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
            } else {
                pendingSystemRestarts.insert(service)
                hasRestartFailure = true
            }
        }
        refresh()
    }

    func openLogs() { NSWorkspace.shared.open(URL(fileURLWithPath: Self.logsDir)) }

    func uninstall() {
        let vi = language == .vietnamese
        let alert = NSAlert()
        alert.messageText = vi ? "Gỡ cài đặt Golden Gate Glass?" : "Uninstall Golden Gate Glass?"
        alert.informativeText = vi
            ? "Thao tác này sẽ xóa các trình chạy nền và ứng dụng này. Các tệp còn lại sẽ được xóa ở lần khởi động lại máy Mac tiếp theo."
            : "This removes the background helpers and this app. Remaining files are removed the next time you restart your Mac."
        alert.addButton(withTitle: vi ? "Gỡ cài đặt" : "Uninstall")
        alert.addButton(withTitle: vi ? "Hủy" : "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn, let script = Bundle.main.path(forResource: "uninstall", ofType: "sh") else { return }
        var error: NSDictionary?
        let source = "do shell script \"/bin/zsh \" & quoted form of \"\(script)\" with administrator privileges"
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        let done = NSAlert()
        if let error {
            done.messageText = vi ? "Không thể hoàn tất gỡ cài đặt" : "Uninstall did not finish"
            done.informativeText = error[NSAppleScript.errorMessage] as? String ?? (vi ? "Lỗi không xác định." : "Unknown error.")
        } else {
            done.messageText = vi ? "Khởi động lại máy Mac để hoàn tất gỡ cài đặt." : "Restart your Mac to finish uninstalling."
        }
        done.runModal()
        if error == nil { NSApp.terminate(nil) }
    }

    // MARK: - Helpers

    nonisolated private static func logDirs() -> [String] {
        let containers = Self.home + "/Library/Containers"
        let inContainers = ((try? FileManager.default.contentsOfDirectory(atPath: containers)) ?? [])
            .map { "\(containers)/\($0)/Data/Library/Logs/GoldenGate" }
        return [Self.logsDir] + inContainers
    }

    nonisolated private static func existingLogDirs() -> [String] {
        Array(Set(logDirs())).sorted().filter { path in
            var st = stat()
            return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
        }
    }

    private func guardDirs() -> [String] {
        Self.logDirs().map { $0 + "/guard" } + (Self.iconAgentLogDir.map { [$0 + "/guard"] } ?? [])
    }

    /// Key in the current user's global domain (like `defaults write -g`).
    private func pref(_ key: String) -> Bool? {
        CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool
    }

    private func setPref(_ key: String, _ value: Bool?) {
        CFPreferencesSetValue(key as CFString, value as CFPropertyList?, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private func stringPref(_ key: String) -> String? {
        CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
    }

    private func setStringPref(_ key: String, _ value: String?) {
        CFPreferencesSetValue(key as CFString, value as CFPropertyList?, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    nonisolated private static func fileStamp(_ path: String) -> FileStamp? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return FileStamp(
            device: UInt64(bitPattern: Int64(st.st_dev)),
            inode: st.st_ino,
            size: st.st_size,
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec
        )
    }

    nonisolated private static func windowServerPID() -> Int32 {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return 0 }
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 3, &procs, &size, nil, 0) == 0 else { return 0 }
        for p in procs.prefix(size / MemoryLayout<kinfo_proc>.stride) {
            let comm = withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if comm == "WindowServer" {
                return p.kp_proc.p_pid
            }
        }
        return 0
    }

    nonisolated private static func tail(_ path: String, bytes: Int) -> String {
        guard let h = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? h.close() }
        let end = h.seekToEndOfFile()
        h.seek(toFileOffset: end > UInt64(bytes) ? end - UInt64(bytes) : 0)
        return String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
    }

    @discardableResult
    nonisolated private static func run(_ tool: String, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (127, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
