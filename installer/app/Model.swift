import Foundation

struct Effect {
    let key: String
    let prefKey: String
    let title: String
    let detail: String
    let defaultOn: Bool

    init(key: String, prefKey: String? = nil, title: String, detail: String, defaultOn: Bool) {
        self.key = key
        self.prefKey = prefKey ?? ("GGApp." + key)
        self.title = title
        self.detail = detail
        self.defaultOn = defaultOn
    }
}

let effects = [
    Effect(key: "flex", title: "Interactive Glass Buttons", detail: "Let glass buttons flex when pressed.", defaultOn: true),
    Effect(key: "flexGlassButton", title: "Interactive Glass Button Styles", detail: "Apply the interaction to glass-styled buttons.", defaultOn: true),
    Effect(key: "trafficLights", title: "Window Controls", detail: "Animate the close, minimize, and zoom buttons.", defaultOn: true),
    Effect(key: "toolbarPress", title: "Toolbar Button Press", detail: "Show a highlight when you press a toolbar button.", defaultOn: true),
    Effect(key: "pocket", title: "Scroll Edge Effect", detail: "Show a glass edge where content scrolls under controls.", defaultOn: true),
    Effect(key: "sidebar", title: "Sidebar", detail: "Apply the updated glass appearance to supported sidebars.", defaultOn: true),
    Effect(key: "sidebarCatalyst", title: "Mac Catalyst Sidebars", detail: "Apply the updated sidebar appearance to supported Mac Catalyst apps.", defaultOn: true),
    Effect(key: "sidebarGlass", title: "Sidebar Glass Recipe", detail: "Use the macOS 27 glass recipe for supported sidebars.", defaultOn: false),
    Effect(key: "windowCorners", title: "Window Corners", detail: "Apply the macOS 27 corner shape to supported windows.", defaultOn: true),
    Effect(key: "menuGlass", title: "Interactive Menus", detail: "Animate glass highlights as you move through menus.", defaultOn: true),
    Effect(key: "appex", title: "App Extensions", detail: "Extend the effects to supported app extensions.", defaultOn: true),
    Effect(key: "settingsSlider", title: "Liquid Glass Slider in System Settings", detail: "Show the glass transparency slider in System Settings.", defaultOn: true),
    Effect(key: "legibility", title: "Glass Transparency in Apps", detail: "Apply the glass transparency setting to supported apps.", defaultOn: true),
    Effect(key: "systemUI", title: "Glass Transparency in Dock and Control Center", detail: "Apply the glass transparency setting to supported system interfaces.", defaultOn: true),
    Effect(key: "appRecipes", title: "Per-Glass Recipes", detail: "Use the macOS 27 appearance for supported glass surfaces.", defaultOn: true),
]

let islandEffects = [
    Effect(key: "island", title: "Dynamic Island", detail: "Show the macOS 27 Dynamic Island in Control Center.", defaultOn: true),
    Effect(key: "showWhenIdle", prefKey: "GGIsland.showWhenIdle", title: "Always Show When Idle", detail: "Keep the idle pill visible at the top of the screen when no activity is active.", defaultOn: false),
    Effect(key: "timerNumericTransition", prefKey: "GGIsland.timerNumericTransition", title: "Timer Rolling Digits", detail: "Animate countdown digits when the Clock timer ticks.", defaultOn: true),
]

var allEffects: [Effect] { effects + islandEffects }
let islandSettingsNotificationName = "com.goldengate.island.settings"
let logLevelPrefKey = "GGApp.logLevel"

enum LogLevel: String, CaseIterable {
    case errors
    case standard
    case verbose

    var title: String {
        switch self {
        case .errors: return "Errors Only"
        case .standard: return "Standard"
        case .verbose: return "Verbose"
        }
    }

    var detail: String {
        switch self {
        case .errors: return "Log only errors and crash guard events. Keeps log files minimal."
        case .standard: return "Log feature status and errors without verbose hook chatter (capped at 512 KB)."
        case .verbose: return "Log detailed hook diagnostics for troubleshooting (capped at 512 KB)."
        }
    }

    static func parse(_ raw: String?) -> LogLevel {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let level = LogLevel(rawValue: raw) else { return .standard }
        return level
    }
}

func isIslandSubtoggleDisabled(key: String, appOff: Bool, islandOn: Bool) -> Bool {
    appOff || (key != "island" && !islandOn)
}

func isEffectToggleDisabled(key: String, appOff: Bool, values: [String: Bool]) -> Bool {
    appOff || (key == "flexGlassButton" && values["flex"] == false)
        || (["sidebarGlass", "sidebarCatalyst"].contains(key) && values["sidebar"] == false)
}

func notifiesIslandSettings(key: String) -> Bool { key == "showWhenIdle" || key == "timerNumericTransition" }

func systemInterfaceRestarts(key: String) -> [String] {
    switch key {
    case "island":
        return ["com.apple.Dock.agent", "com.apple.WindowManager.agent", "com.apple.controlcenter", "com.apple.notificationcenterui.agent"]
    case "systemUI":
        return ["com.apple.Dock.agent", "com.apple.controlcenter", "com.apple.notificationcenterui.agent", "com.apple.SystemUIServer.agent", "com.apple.Spotlight"]
    case "disable":
        var seen = Set<String>()
        return (systemInterfaceRestarts(key: "island") + systemInterfaceRestarts(key: "systemUI")).filter { seen.insert($0).inserted }
    default: return []
    }
}

func applySystemInterfaceRestarts(_ pending: Set<String>, restart: (String) -> Bool) -> Set<String> {
    var remaining = pending
    for service in systemInterfaceRestarts(key: "disable") where pending.contains(service) {
        if restart(service) { remaining.remove(service) }
    }
    return remaining
}

func machineProblem(checkExitCode: Int32) -> String? {
    switch checkExitCode {
    case 0: nil
    case 1: "This Mac is not running macOS 26.5 to 26.x (before 27)."
    case 2: "Golden Gate Glass requires an Intel Mac."
    case 3: "System Integrity Protection (filesystem) must be disabled."
    case 4: "AMFI must be disabled (amfi_get_out_of_my_way=1 in boot-args)."
    default: "Could not check this Mac."
    }
}

func glassLoaded(log: String, windowServerPID: Int32) -> Bool {
    let event = "[\(windowServerPID)] enabled"
    return log.split(whereSeparator: \.isNewline).contains {
        $0.hasSuffix(event) || $0.contains(event + " (")
    }
}

struct FeatureStatus: Equatable {
    let name: String
    let active: Bool
    let reason: String
    let pid: Int32
    let reportedAt: Date
}

func featureDisplayName(_ key: String) -> String {
    if let effect = allEffects.first(where: { $0.key == key }) { return effect.title }
    switch key {
    case "sidebarCatalyst": return "Mac Catalyst Sidebars"
    case "sidebarIcon": return "Sidebar Icons"
    case "searchField": return "Search Fields"
    case "settingsMoof": return "System Settings Preview"
    case "settingsToolbarStyle": return "System Settings Toolbar"
    case "voiceMemosWaveform": return "Voice Memos Live Activity"
    case "screenRecording": return "Screen Recording Live Activity"
    case "coordinatedGlass": return "Coordinated Glass Effects"
    case "constantAccessors": return "Glass Settings"
    case "glassShaders": return "Glass Rendering"
    case "highlightSuppression": return "Glass Highlights"
    case "osd-hooks": return "Volume and Brightness Indicators"
    case "banner-window": return "Notification Banners"
    case "focus": return "Focus Notifications"
    case "focus-controls": return "Focus Controls"
    case "media-status": return "Camera, Microphone and Screen Sharing"
    case "timers": return "Clock Timers"
    case "clock-alarm": return "Clock Alarms"
    case "facetime-call": return "FaceTime Calls"
    case "now-playing": return "Media Playback"
    case "now-playing-ca": return "Media Playback Animations"
    case "now-playing-colormatrix": return "Album Artwork Colors"
    case "private-symbols": return "Dynamic Island Support"
    case "display-brightness": return "Display Brightness"
    case "keyboard-brightness": return "Keyboard Brightness"
    case "energy-mode": return "Low Power Mode"
    case "lock-screen": return "Lock Screen Support"
    case "centerhud-hosting": return "Island Desktop Hosting"
    case "island-obstruction": return "Mission Control Obstruction Geometry"
    case "mission-control-policy": return "Mission Control Presentation"
    case "keyline-backdrop": return "Dynamic Island Background"
    case "client-layer-host": return "Live Activity Display"
    case "menu-bar-suppression": return "Menu Bar Duplicate Suppression"
    case "low-battery-notification": return "Low Battery Notification Suppression"
    case "notification-suppression": return "Notification Center Suppression"
    case "notification-suppression-dnd": return "AirDrop Notification Matching"
    default: return "Additional Feature"
    }
}

func featureStatusDescription(_ feature: FeatureStatus) -> String {
    if feature.active { return "Available." }
    if feature.reason.contains("disabled in settings") { return "Turned off in settings." }
    return "Not available. See logs for details."
}

func parseFeatureStatuses(log: String) -> [FeatureStatus] {
    let dates = DateFormatter()
    dates.locale = Locale(identifier: "en_US_POSIX")
    dates.calendar = Calendar(identifier: .gregorian)
    dates.timeZone = TimeZone(secondsFromGMT: 0)
    dates.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    dates.isLenient = false
    return log.split(whereSeparator: \.isNewline).compactMap { line in
        guard let marker = line.range(of: "] feature "),
              let pidStart = line[..<marker.lowerBound].range(of: " [", options: .backwards) else { return nil }
        let dateText = String(line[..<pidStart.lowerBound])
        let pidText = line[pidStart.upperBound..<marker.lowerBound]
        guard let date = dates.date(from: dateText), dates.string(from: date) == dateText,
              !pidText.isEmpty, pidText.utf8.allSatisfy({ (48...57).contains($0) }),
              let pid = Int32(pidText), pid > 0 else { return nil }
        let parts = line[marker.upperBound...].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains(where: \.isWhitespace) else { return nil }
        // Older test runs wrote this fixture into the user's log; it is not a shipped feature.
        guard parts[0] != "legacy-client-stop-test" else { return nil }
        let active: Bool
        let reason: String
        if parts[1] == "on (checks passed)" {
            active = true
            reason = "checks passed"
        } else if parts[1].hasPrefix("off ("), parts[1].hasSuffix(")") {
            active = false
            reason = String(parts[1].dropFirst(5).dropLast())
            guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        } else {
            return nil
        }
        return FeatureStatus(name: String(parts[0]), active: active, reason: reason, pid: pid, reportedAt: date)
    }
}

func latestFeatureStatuses(_ reports: [FeatureStatus], pid: Int32? = nil) -> [FeatureStatus] {
    if let pid, pid <= 0 { return [] }
    var latest: [String: FeatureStatus] = [:]
    for report in reports where pid == nil || report.pid == pid {
        if let previous = latest[report.name], previous.reportedAt > report.reportedAt { continue }
        latest[report.name] = report
    }
    return latest.values.sorted { $0.name < $1.name }
}

func latestReportingPID(_ reports: [FeatureStatus]) -> Int32? {
    var latest: FeatureStatus?
    for report in reports {
        if let previous = latest, previous.reportedAt > report.reportedAt { continue }
        latest = report
    }
    return latest?.pid
}

func excludedBundleIDs(guardDirs: [String], list: (String) -> [String], read: (String) -> String? = { _ in nil }) -> [String] {
    let excludedSuffix = ".excluded"
    let bootsSuffix = ".legibility-boots"
    var ids: Set<String> = []
    for dir in guardDirs {
        for name in list(dir) {
            if name.hasSuffix(excludedSuffix), name.count > excludedSuffix.count {
                ids.insert(String(name.dropLast(excludedSuffix.count)))
            } else if name.hasSuffix(bootsSuffix), name.count > bootsSuffix.count,
                      let raw = read("\(dir)/\(name)")?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let boots = Int(raw), boots >= 3 {
                ids.insert(String(name.dropLast(bootsSuffix.count)))
            }
        }
    }
    return ids.sorted()
}

func systemInterfaceService(forExcludedName name: String) -> String? {
    switch name {
    case "Dock.app": return "com.apple.Dock.agent"
    case "ControlCenter.app": return "com.apple.controlcenter"
    case "NotificationCenter.app": return "com.apple.notificationcenterui.agent"
    case "SystemUIServer.app": return "com.apple.SystemUIServer.agent"
    case "Spotlight.app": return "com.apple.Spotlight"
    case "WindowManager.app": return "com.apple.WindowManager.agent"
    default: return nil
    }
}
