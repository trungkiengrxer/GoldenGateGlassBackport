// State and actions of the management app (machine checks, GGApp.* keys, kill-switch, guard, uninstall).
// The pure parts (effect list, log parsing, machine check codes) live in Model.swift, which is tested.
import AppKit
import Observation
import notify

@Observable @MainActor
final class Store {
    static let sharedDir = "/Users/Shared/GoldenGate"
    static let disableFile = sharedDir + "/disable"
    static let glassLog = "/Library/Logs/WindowServer/GoldenGate/ggglass.log"
    static let bootsFile = "/Library/Logs/WindowServer/GoldenGate/boots.plist"
    static let loader = "/Library/GoldenGate/app/GGAppLoader.dylib"
    static let home = ProcessInfo.processInfo.environment["GG_HOME"] ?? NSHomeDirectory()
    static let logsDir = home + "/Library/Logs/GoldenGate"
    static let userCacheDir: String? = {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_CACHE_DIR, &buf, buf.count)
        guard n > 0, n <= buf.count else { return nil }
        let path = String(cString: buf)
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }()
    static let iconAgentLogDir: String? = userCacheDir.map { $0 + "/com.apple.iconservicesagent/GoldenGate" }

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

    func refresh() {
        language = UILanguage.parse(UserDefaults.standard.string(forKey: UILanguage.prefKey))
        let check = Bundle.main.path(forResource: "check", ofType: "sh") ?? ""
        problemCode = run("/bin/zsh", [check]).status
        daemonRunning = run("/bin/launchctl", ["print", "system/com.goldengateglass.daemon"]).status == 0
        agentRunning = run("/bin/launchctl", ["print", "gui/\(getuid())/com.goldengateglass.agent"]).status == 0
        let ws = Int32(run("/usr/bin/pgrep", ["-x", "WindowServer"]).out.split(separator: "\n").first ?? "") ?? 0
        let glassTail = tail(Self.glassLog, bytes: 256 * 1024)
        glassActive = ws > 0 && glassLoaded(log: glassTail, windowServerPID: ws)
        glassFeatures = latestFeatureStatuses(parseFeatureStatuses(log: glassTail), pid: ws)
        let dirs = Array(Set(logDirs())).sorted()
        var appReports = dirs.flatMap { parseFeatureStatuses(log: tail($0 + "/ggapp.log", bytes: 256 * 1024)) }
        if let iconDir = Self.iconAgentLogDir {
            appReports += parseFeatureStatuses(log: tail(iconDir + "/ggicon.log", bytes: 256 * 1024))
        }
        appFeatures = latestFeatureStatuses(appReports)
        let islandReports = parseFeatureStatuses(log: tail(Self.logsDir + "/ggisland.log", bytes: 256 * 1024))
        islandFeatures = latestFeatureStatuses(islandReports, pid: latestReportingPID(islandReports))
        sessionOn = run("/bin/launchctl", ["getenv", "DYLD_INSERT_LIBRARIES"]).out.contains(Self.loader)
        glassOff = FileManager.default.fileExists(atPath: Self.disableFile)
        appOff = pref("GGApp.disable") ?? false
        values = Dictionary(uniqueKeysWithValues: allEffects.map { ($0.key, pref($0.prefKey) ?? $0.defaultOn) })
        logLevel = LogLevel.parse(stringPref(logLevelPrefKey))
        excluded = excludedBundleIDs(
            guardDirs: dirs.map { $0 + "/guard" },
            list: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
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
            return run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(service)"]).status == 0
        }
        if requested.contains("com.apple.SystemUIServer.agent") {
            // RunningBoard suspends ScreenshotControls.appex and defers SIGTERM; force-kill so Control Center reconnects.
            _ = run("/usr/bin/killall", ["-9", "ScreenshotControls"])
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
        if let service = systemInterfaceService(forExcludedName: bundleID) {
            if run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(service)"]).status == 0 {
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

    private func logDirs() -> [String] {
        let containers = Self.home + "/Library/Containers"
        let inContainers = ((try? FileManager.default.contentsOfDirectory(atPath: containers)) ?? [])
            .map { "\(containers)/\($0)/Data/Library/Logs/GoldenGate" }
        return [Self.logsDir] + inContainers
    }

    private func guardDirs() -> [String] {
        logDirs().map { $0 + "/guard" } + (Self.iconAgentLogDir.map { [$0 + "/guard"] } ?? [])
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

    private func tail(_ path: String, bytes: Int) -> String {
        guard let h = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? h.close() }
        let end = h.seekToEndOfFile()
        h.seek(toFileOffset: end > UInt64(bytes) ? end - UInt64(bytes) : 0)
        return String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
    }

    @discardableResult
    private func run(_ tool: String, _ args: [String]) -> (status: Int32, out: String) {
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
