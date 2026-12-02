import Foundation

struct Effect {
    let key: String
    let title: String
    let detail: String
    let defaultOn: Bool
}

let effects = [
    Effect(key: "flex", title: "Interactive Glass Buttons", detail: "Let glass buttons flex when pressed.", defaultOn: true),
    Effect(key: "flexGlassButton", title: "Interactive Glass Button Styles", detail: "Apply the interaction to glass-styled buttons.", defaultOn: true),
    Effect(key: "trafficLights", title: "Window Controls", detail: "Animate the close, minimize, and zoom buttons.", defaultOn: true),
    Effect(key: "toolbarPress", title: "Toolbar Button Press", detail: "Show a highlight when you press a toolbar button.", defaultOn: true),
    Effect(key: "pocket", title: "Scroll Edge Effect", detail: "Show a glass edge where content scrolls under controls.", defaultOn: true),
    Effect(key: "sidebar", title: "Sidebar", detail: "Apply the updated glass appearance to supported sidebars.", defaultOn: true),
    Effect(key: "sidebarGlass", title: "Sidebar Glass Recipe", detail: "Use the macOS 27 glass recipe for supported sidebars.", defaultOn: false),
    Effect(key: "windowCorners", title: "Window Corners", detail: "Apply the macOS 27 corner shape to supported windows.", defaultOn: true),
    Effect(key: "menuGlass", title: "Interactive Menus", detail: "Animate glass highlights as you move through menus.", defaultOn: true),
    Effect(key: "appex", title: "App Extensions", detail: "Extend the effects to supported app extensions.", defaultOn: true),
    Effect(key: "settingsSlider", title: "Liquid Glass Slider in System Settings", detail: "Show the glass transparency slider in System Settings.", defaultOn: true),
    Effect(key: "legibility", title: "Glass Transparency in Apps", detail: "Apply the glass transparency setting to supported apps.", defaultOn: true),
    Effect(key: "systemUI", title: "Glass Transparency in Dock and Control Center", detail: "Apply the glass transparency setting to supported system interfaces.", defaultOn: true),
    Effect(key: "appRecipes", title: "Per-Glass Recipes", detail: "Use the macOS 27 appearance for supported glass surfaces.", defaultOn: true),
]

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

func excludedBundleIDs(guardDirs: [String], list: (String) -> [String]) -> [String] {
    let suffix = ".excluded"
    return Set(guardDirs.flatMap(list).compactMap { name in
        name.hasSuffix(suffix) && name.count > suffix.count ? String(name.dropLast(suffix.count)) : nil
    }).sorted()
}
