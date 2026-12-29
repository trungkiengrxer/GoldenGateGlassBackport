import Foundation

@main
enum ModelTests {
    static func main() {
        var failed = false
        func check(_ condition: Bool, _ name: String) {
            print(condition ? "OK  \(name)" : "FAIL \(name)")
            if !condition { failed = true }
        }

        check(machineProblem(checkExitCode: 0) == nil, "supported machine")
        check(machineProblem(checkExitCode: 1) == "This Mac is not running macOS 26.5 to 26.x (before 27).", "unsupported version explains the supported range")
        check(machineProblem(checkExitCode: 2) == "Golden Gate Glass requires an Intel Mac.", "architecture requirement message")
        check(machineProblem(checkExitCode: 3) == "System Integrity Protection (filesystem) must be disabled.", "SIP requirement message")
        check(machineProblem(checkExitCode: 4) == "AMFI must be disabled (amfi_get_out_of_my_way=1 in boot-args).", "AMFI requirement message")
        check(machineProblem(checkExitCode: 99) == "Could not check this Mac.", "unknown check code")

        let log = "2026-11-20 00:46:19 +0000 [443] enabled (tint 0.5)"
        check(glassLoaded(log: log, windowServerPID: 443), "log has an enabled line for the current PID")
        check(!glassLoaded(log: log, windowServerPID: 444), "ignores enabled lines of other PIDs")
        check(!glassLoaded(log: "2026-11-20 00:46:19 +0000 [443] enabled again after restart", windowServerPID: 443), "does not treat 'enabled again' as loaded")

        let files = [
            "user": ["a.excluded", "b.crashes", "ControlCenter.app.legibility-boots", "Dock.app.legibility-boots", "WindowManager.app.legibility-boots", "bad.legibility-boots"],
            "container": ["z.excluded", "a.excluded", "NotificationCenter.app.legibility-boots"],
        ]
        let bootCounts = [
            "user/ControlCenter.app.legibility-boots": "3\n",
            "user/Dock.app.legibility-boots": "0",
            "user/WindowManager.app.legibility-boots": "4",
            "user/bad.legibility-boots": "abc",
            "container/NotificationCenter.app.legibility-boots": "2",
        ]
        check(excludedBundleIDs(guardDirs: ["container", "user"], list: { files[$0] ?? [] }, read: { bootCounts[$0] })
              == ["ControlCenter.app", "WindowManager.app", "a", "z"],
              "merges, dedupes and sorts excluded apps and tripped legibility guards")
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".legibility-boots")
        try! Data("3".utf8).write(to: marker)
        let owner = try! FileHandle(forWritingTo: marker)
        func pendingExclusions() -> [String] {
            excludedBundleIDs(guardDirs: [marker.deletingLastPathComponent().path], list: { _ in [marker.lastPathComponent] })
        }
        check(flock(owner.fileDescriptor, LOCK_EX | LOCK_NB) == 0, "lock live launch marker")
        check(pendingExclusions().isEmpty, "third launch still alive is not an exclusion")
        try! owner.close()
        check(pendingExclusions() == [marker.deletingPathExtension().lastPathComponent], "failed third launch remains excluded")
        try! FileManager.default.removeItem(at: marker)
        check(systemInterfaceService(forExcludedName: "ControlCenter.app") == "com.apple.controlcenter", "maps ControlCenter guard to launchd agent")
        check(systemInterfaceService(forExcludedName: "WindowManager.app") == "com.apple.WindowManager.agent", "maps WindowManager guard to launchd agent")
        check(systemInterfaceService(forExcludedName: "Dock.app") == "com.apple.Dock.agent"
              && systemInterfaceService(forExcludedName: "NotificationCenter.app") == "com.apple.notificationcenterui.agent"
              && systemInterfaceService(forExcludedName: "SystemUIServer.app") == "com.apple.SystemUIServer.agent"
              && systemInterfaceService(forExcludedName: "Spotlight.app") == "com.apple.Spotlight",
              "maps remaining system UI guards to launchd agents")
        check(systemInterfaceService(forExcludedName: "iconservicesagent") == "com.apple.iconservices.iconservicesagent", "maps iconservicesagent guard to launchd agent")
        check(systemInterfaceService(forExcludedName: "com.apple.finder") == nil, "regular app exclusion has no system restart service")
        check(effects.count == 25 && Set(effects.map(\.key)).count == 25, "all 25 effects, no duplicate keys")
        check(effects.filter { !$0.defaultOn }.map(\.key) == ["sidebarGlass"], "only sidebarGlass is off by default")
        check(effects.contains { $0.key == "sidebarCatalyst" && $0.defaultOn }, "supported Mac Catalyst sidebars have a setting")
        check(!effects.contains { $0.key == "settingsMoof" }, "preview experiment override is not exposed in the app")
        check(islandEffects.count == 6 && Set(islandEffects.map(\.key)).count == 6, "all 6 Dynamic Island settings, no duplicate keys")
        check(spotlightEffects.count == 2 && Set(spotlightEffects.map(\.key)).count == 2, "all 2 Spotlight Campo settings, no duplicate keys")
        check(allEffects.count == 33 && Set(allEffects.map(\.key)).count == 33 && Set(allEffects.map(\.prefKey)).count == 33, "all 33 settings have unique keys and prefKeys")
        check(spotlightEffects.map(\.prefKey) == ["GGApp.spotlightCampo", "GGApp.spotlightDock"], "spotlight settings use exact GGApp keys")
        check(spotlightEffects.allSatisfy(\.defaultOn), "spotlight Campo and docking are enabled by default")
        check(!isSpotlightSubtoggleDisabled(key: "spotlightCampo", appOff: false, spotlightOn: false, islandOn: false), "spotlight master stays enabled when spotlight is off")
        check(isSpotlightSubtoggleDisabled(key: "spotlightDock", appOff: false, spotlightOn: false, islandOn: true), "spotlight dock sub-toggle disabled when spotlight Campo is off")
        check(isSpotlightSubtoggleDisabled(key: "spotlightDock", appOff: false, spotlightOn: true, islandOn: false), "spotlight dock sub-toggle disabled when Dynamic Island is off")
        check(!isSpotlightSubtoggleDisabled(key: "spotlightDock", appOff: false, spotlightOn: true, islandOn: true), "spotlight dock sub-toggle enabled when spotlight and island are on")
        check(systemInterfaceRestarts(key: "spotlightCampo") == ["com.apple.Spotlight"], "spotlightCampo restarts Spotlight")
        check(systemInterfaceRestarts(key: "spotlightDock").isEmpty, "spotlightDock applies live without restarting system interfaces")
        check(allEffects.allSatisfy { notifiesSpotlightSettings(key: $0.key) == ($0.key == "spotlightDock" || $0.key == "island") }, "spotlightDock and island post live spotlight settings notification")
        check(spotlightSettingsNotificationName == "com.goldengate.spotlight.settings", "matches spotlight Darwin notification name")
        check(islandEffects.map(\.prefKey) == ["GGApp.island", "GGIsland.showWhenIdle", "GGIsland.timerNumericTransition", "GGIsland.syncedLyrics", "GGIsland.lyricsBackdrop", "GGIsland.lyricsBackdropNotchMask"], "island settings use exact global defaults keys")
        check(!allEffects.contains { $0.key == "voiceMemosWaveform" }, "Voice Memos integration is not exposed as an app setting")
        check(islandEffects.filter { !$0.defaultOn }.map(\.key) == ["showWhenIdle", "timerNumericTransition", "syncedLyrics", "lyricsBackdrop"], "showWhenIdle, timerNumericTransition, syncedLyrics, and lyricsBackdrop are off by default among island settings")
        check(effects.allSatisfy { $0.prefKey == "GGApp." + $0.key }, "existing effects keep GGApp prefix")
        check(!isIslandSubtoggleDisabled(key: "island", appOff: false, islandOn: false), "island master stays enabled when island is off")
        check(isIslandSubtoggleDisabled(key: "showWhenIdle", appOff: false, islandOn: false), "island sub-toggle disabled when island is off")
        check(!isIslandSubtoggleDisabled(key: "showWhenIdle", appOff: false, islandOn: true), "island sub-toggle enabled when app and island are on")
        check(isIslandSubtoggleDisabled(key: "island", appOff: true, islandOn: true), "island master disabled when app is off")
        check(allEffects.allSatisfy { systemInterfaceRestarts(key: $0.key).contains("com.apple.controlcenter") == ["island", "systemUI", "fastControlCenter"].contains($0.key) },
              "only island, system glass, and fast Control Center settings require Control Center restart")
        check(systemInterfaceRestarts(key: "fastControlCenter") == ["com.apple.controlcenter"],
              "fastControlCenter restarts only Control Center")
        check(systemInterfaceRestarts(key: "notificationGlassButtons") == ["com.apple.notificationcenterui.agent"],
              "notificationGlassButtons restarts only Notification Center")
        check(allEffects.allSatisfy { systemInterfaceRestarts(key: $0.key).contains("com.apple.notificationcenterui.agent") == ["island", "systemUI", "notificationGlassButtons"].contains($0.key) },
              "only island, system glass, and notification glass buttons require Notification Center restart")
        check(systemInterfaceRestarts(key: "island") == ["com.apple.Dock.agent", "com.apple.WindowManager.agent", "com.apple.controlcenter", "com.apple.notificationcenterui.agent"],
              "island changes reload geometry, producer, notification and presentation hosts")
        check(systemInterfaceRestarts(key: "systemUI") == ["com.apple.Dock.agent", "com.apple.controlcenter", "com.apple.notificationcenterui.agent", "com.apple.SystemUIServer.agent", "com.apple.Spotlight"],
              "system glass changes reload every glass host without WindowManager")
        check(systemInterfaceRestarts(key: "iconGlassStyle") == ["com.apple.iconservices.iconservicesagent", "com.apple.Dock.agent", "com.apple.Finder"],
              "iconGlassStyle restarts iconservicesagent, Dock and Finder")
        check(systemInterfaceRestarts(key: "iconPack27") == ["com.apple.iconservices.iconservicesagent", "com.apple.Dock.agent", "com.apple.Finder"],
              "iconPack27 restarts iconservicesagent, Dock and Finder")
        check(Set(systemInterfaceRestarts(key: "disable")) == Set(systemInterfaceRestarts(key: "island") + systemInterfaceRestarts(key: "systemUI") + systemInterfaceRestarts(key: "iconGlassStyle")),
              "global switch reloads the union of island, glass, and icon hosts")
        var iconRestartOrder: [String] = []
        let iconRemaining = applySystemInterfaceRestarts(Set(systemInterfaceRestarts(key: "iconGlassStyle"))) { service in
            iconRestartOrder.append(service)
            return true
        }
        check(iconRemaining.isEmpty && iconRestartOrder == ["com.apple.iconservices.iconservicesagent", "com.apple.Dock.agent", "com.apple.Finder"],
              "icon restart reloads iconservicesagent before Dock and Finder")
        let expectedCachePaths = [
            "/var/folders/x/C/com.apple.iconservices/store.index",
            "/var/folders/x/C/com.apple.iconservices/__cache_info__",
            "/var/folders/x/C/com.apple.dock.iconcache",
        ]
        check(iconCachePaths(userCacheDir: "/var/folders/x/C/") == expectedCachePaths
              && iconCachePaths(userCacheDir: "/var/folders/x/C") == expectedCachePaths
              && iconCachePaths(userCacheDir: "").isEmpty,
              "iconCachePaths normalizes trailing slash and skips empty path")
        var restarted: [String] = []
        let remaining = applySystemInterfaceRestarts(Set(systemInterfaceRestarts(key: "island"))) { service in
            restarted.append(service)
            return service != "com.apple.WindowManager.agent"
        }
        check(restarted == ["com.apple.Dock.agent", "com.apple.WindowManager.agent", "com.apple.controlcenter", "com.apple.notificationcenterui.agent"],
              "apply restarts Dock before Control Center and Notification Center")
        check(remaining == ["com.apple.WindowManager.agent"], "failed restart remains pending")
        restarted.removeAll()
        let retried = applySystemInterfaceRestarts(remaining) { restarted.append($0); return true }
        check(retried.isEmpty && restarted == ["com.apple.WindowManager.agent"], "retry only restarts failed hosts and clears successful pending work")
        check(["showWhenIdle", "timerNumericTransition", "syncedLyrics", "lyricsBackdrop", "lyricsBackdropNotchMask", "sidebarCatalyst", "voiceMemosWaveform"].allSatisfy { systemInterfaceRestarts(key: $0).isEmpty },
              "live and app-specific settings do not restart system interfaces")
        check(isEffectToggleDisabled(key: "flexGlassButton", appOff: false, values: ["flex": false]), "glass button setting requires interactions")
        check(["sidebarGlass", "sidebarCatalyst"].allSatisfy { isEffectToggleDisabled(key: $0, appOff: false, values: ["sidebar": false]) },
              "sidebar subsettings require the sidebar installer")
        check(!isEffectToggleDisabled(key: "sidebarCatalyst", appOff: false, values: [:]), "unset parent uses enabled default")
        check(isEffectToggleDisabled(key: "fastControlCenter", appOff: false, values: ["systemUI": false]), "fastControlCenter requires systemUI")
        check(!isEffectToggleDisabled(key: "fastControlCenter", appOff: false, values: [:]), "fastControlCenter enabled when systemUI unset")
        check(!isEffectToggleDisabled(key: "fastControlCenter", appOff: false, values: ["systemUI": true]), "fastControlCenter enabled when systemUI on")
        check(isEffectToggleDisabled(key: "fastControlCenter", appOff: true, values: ["systemUI": true]), "fastControlCenter disabled when app is off")
        check(isEffectToggleDisabled(key: "notificationGlassButtons", appOff: false, values: ["systemUI": false, "appRecipes": true]), "notificationGlassButtons requires systemUI")
        check(isEffectToggleDisabled(key: "notificationGlassButtons", appOff: false, values: ["systemUI": true, "appRecipes": false]), "notificationGlassButtons requires appRecipes")
        check(!isEffectToggleDisabled(key: "notificationGlassButtons", appOff: false, values: [:]), "notificationGlassButtons enabled when parents unset")
        check(!isEffectToggleDisabled(key: "notificationGlassButtons", appOff: false, values: ["systemUI": true, "appRecipes": true]), "notificationGlassButtons enabled when systemUI and appRecipes on")
        check(isEffectToggleDisabled(key: "notificationGlassButtons", appOff: true, values: ["systemUI": true, "appRecipes": true]), "notificationGlassButtons disabled when app is off")
        check(isEffectToggleDisabled(key: "sidebar", appOff: true, values: [:]), "global app switch disables effects")
        check(allEffects.allSatisfy { notifiesIslandSettings(key: $0.key) == ["showWhenIdle", "timerNumericTransition", "syncedLyrics", "lyricsBackdrop", "lyricsBackdropNotchMask"].contains($0.key) }, "only live island settings post notification")
        check(islandSettingsNotificationName == "com.goldengate.island.settings", "matches island Darwin notification name")

        let syncedLyrics = islandEffects.first { $0.key == "syncedLyrics" }
        check(syncedLyrics?.prefKey == "GGIsland.syncedLyrics" && syncedLyrics?.defaultOn == false,
              "syncedLyrics uses GGIsland.syncedLyrics and defaults off")
        check(notifiesIslandSettings(key: "syncedLyrics"), "syncedLyrics notifies island settings live")
        check(systemInterfaceRestarts(key: "syncedLyrics").isEmpty, "syncedLyrics requires no system interface restart")
        check(isIslandSubtoggleDisabled(key: "syncedLyrics", appOff: false, islandOn: false), "syncedLyrics disabled when island is off")
        check(!isIslandSubtoggleDisabled(key: "syncedLyrics", appOff: false, islandOn: true), "syncedLyrics enabled when app and island are on")
        check(isIslandSubtoggleDisabled(key: "syncedLyrics", appOff: true, islandOn: true), "syncedLyrics disabled when app is off")
        check(syncedLyrics.map {
            !$0.localizedTitle(.vietnamese).isEmpty &&
            !$0.localizedDetail(.vietnamese).isEmpty &&
            $0.localizedTitle(.vietnamese) != $0.title &&
            $0.localizedDetail(.vietnamese) != $0.detail
        } == true, "syncedLyrics has non-empty Vietnamese title and detail")

        let lyricsBackdrop = islandEffects.first { $0.key == "lyricsBackdrop" }
        check(lyricsBackdrop?.prefKey == "GGIsland.lyricsBackdrop" && lyricsBackdrop?.defaultOn == false,
              "lyricsBackdrop uses GGIsland.lyricsBackdrop and defaults off")
        check(notifiesIslandSettings(key: "lyricsBackdrop"), "lyricsBackdrop notifies island settings live")
        check(systemInterfaceRestarts(key: "lyricsBackdrop").isEmpty, "lyricsBackdrop requires no system interface restart")
        check(isIslandSubtoggleDisabled(key: "lyricsBackdrop", appOff: false, islandOn: false, syncedLyricsOn: true),
              "lyricsBackdrop disabled when island is off")
        check(isIslandSubtoggleDisabled(key: "lyricsBackdrop", appOff: false, islandOn: true, syncedLyricsOn: false),
              "lyricsBackdrop disabled when syncedLyrics is off")
        check(isIslandSubtoggleDisabled(key: "lyricsBackdrop", appOff: true, islandOn: true, syncedLyricsOn: true),
              "lyricsBackdrop disabled when app is off")
        check(!isIslandSubtoggleDisabled(key: "lyricsBackdrop", appOff: false, islandOn: true, syncedLyricsOn: true),
              "lyricsBackdrop enabled when app, island, and syncedLyrics are on")
        check(lyricsBackdrop.map {
            !$0.localizedTitle(.vietnamese).isEmpty &&
            !$0.localizedDetail(.vietnamese).isEmpty &&
            $0.localizedTitle(.vietnamese) != $0.title &&
            $0.localizedDetail(.vietnamese) != $0.detail
        } == true, "lyricsBackdrop has non-empty Vietnamese title and detail")

        let lyricsBackdropNotchMask = islandEffects.first { $0.key == "lyricsBackdropNotchMask" }
        check(lyricsBackdropNotchMask?.prefKey == "GGIsland.lyricsBackdropNotchMask" && lyricsBackdropNotchMask?.defaultOn == true,
              "lyricsBackdropNotchMask uses GGIsland.lyricsBackdropNotchMask and defaults on")
        check(notifiesIslandSettings(key: "lyricsBackdropNotchMask"), "lyricsBackdropNotchMask notifies island settings live")
        check(systemInterfaceRestarts(key: "lyricsBackdropNotchMask").isEmpty, "lyricsBackdropNotchMask requires no system interface restart")
        check(isIslandSubtoggleDisabled(key: "lyricsBackdropNotchMask", appOff: false, islandOn: false, syncedLyricsOn: true, lyricsBackdropOn: true),
              "lyricsBackdropNotchMask disabled when island is off")
        check(isIslandSubtoggleDisabled(key: "lyricsBackdropNotchMask", appOff: false, islandOn: true, syncedLyricsOn: false, lyricsBackdropOn: true),
              "lyricsBackdropNotchMask disabled when syncedLyrics is off")
        check(isIslandSubtoggleDisabled(key: "lyricsBackdropNotchMask", appOff: false, islandOn: true, syncedLyricsOn: true, lyricsBackdropOn: false),
              "lyricsBackdropNotchMask disabled when lyricsBackdrop is off")
        check(isIslandSubtoggleDisabled(key: "lyricsBackdropNotchMask", appOff: true, islandOn: true, syncedLyricsOn: true, lyricsBackdropOn: true),
              "lyricsBackdropNotchMask disabled when app is off")
        check(!isIslandSubtoggleDisabled(key: "lyricsBackdropNotchMask", appOff: false, islandOn: true, syncedLyricsOn: true, lyricsBackdropOn: true),
              "lyricsBackdropNotchMask enabled when app, island, syncedLyrics, and lyricsBackdrop are on")
        check(lyricsBackdropNotchMask.map {
            !$0.localizedTitle(.vietnamese).isEmpty &&
            !$0.localizedDetail(.vietnamese).isEmpty &&
            $0.localizedTitle(.vietnamese) != $0.title &&
            $0.localizedDetail(.vietnamese) != $0.detail
        } == true, "lyricsBackdropNotchMask has non-empty Vietnamese title and detail")

        func featureLine(_ time: String = "08:00:00", pid: Int32 = 10, name: String = "flex",
                         state: String = "on (checks passed)") -> String {
            "2026-12-02 \(time) +0000 [\(pid)] feature \(name)=\(state)"
        }
        let reportedAt = ISO8601DateFormatter().date(from: "2026-12-02T08:00:00Z")!
        let active = parseFeatureStatuses(log: featureLine())
        check(featureDisplayName("pocket") == "Scroll Edge Effect", "feature names reuse effect labels")
        check(featureDisplayName("sidebarCatalyst") == "Mac Catalyst Sidebars", "Catalyst status names the supported Mac app technology")
        check(featureDisplayName("sidebarIcon") == "Sidebar Icons", "sidebar icon status has a readable name")
        check(featureDisplayName("voiceMemosWaveform") == "Voice Memos Live Activity", "recording status has a readable name without a toggle")
        check(featureDisplayName("screenRecording") == "Screen Recording Live Activity", "Screenshot status has a readable name")
        check(featureDisplayName("media-status") == "Camera, Microphone and Screen Sharing", "media status includes supported screen sharing")
        check(featureDisplayName("menu-bar-suppression") == "Menu Bar Duplicate Suppression", "menu bar suppression has a readable name")
        check(featureDisplayName("low-battery-notification") == "Low Battery Notification Suppression", "low battery suppression has a readable name")
        check(featureDisplayName("notification-suppression") == "Notification Center Suppression", "notification suppression has a readable name")
        check(featureDisplayName("notification-suppression-dnd") == "AirDrop Notification Matching", "AirDrop notification matching has a readable name")
        check(featureDisplayName("keyboard-brightness") == "Keyboard Brightness", "keyboard brightness has a readable name")
        check(featureDisplayName("clock-alarm") == "Clock Alarms", "clock alarm has a readable name")
        check(featureDisplayName("clock-stopwatch") == "Clock Stopwatch", "clock stopwatch has a readable name")
        check(featureDisplayName("music-recognition") == "Music Recognition (Shazam)", "music recognition has a readable name")
        check(featureDisplayName("spotlightCampo") == "Spotlight Campo UI", "spotlightCampo reuses effect title")
        check(featureDisplayName("spotlight-dock") == "Spotlight Dynamic Island Docking", "spotlight-dock has a readable name")
        check(featureDisplayName("spotlight-swift-hooks") == "Spotlight Layout Hooks", "spotlight-swift-hooks has a readable name")
        check(featureDisplayName("segmentedLens") == "Segmented Control Lens", "segmentedLens reuses effect title")
        check(featureDisplayName("controlLens") == "Switch & Slider Lens", "controlLens reuses effect title")
        check(featureDisplayName("alertGlow") == "Alert Glass Glow", "alertGlow reuses effect title")
        check(featureDisplayName("servicesRollover") == "Services Rollover Glass Button", "servicesRollover reuses effect title")
        check(featureDisplayName("toolbarConfigGlass") == "Toolbar Customize Glass Sheet", "toolbarConfigGlass reuses effect title")
        check(featureDisplayName("fastControlCenter") == "Fast Control Center", "fastControlCenter reuses effect title")
        check(featureDisplayName("notificationButtons") == "Notification Center Glass Buttons", "notificationButtons has a readable name")
        check(featureDisplayName("facetime-call") == "FaceTime Calls", "FaceTime call has a readable name")
        check(featureDisplayName("focus-controls") == "Focus Controls", "focus controls has a readable name")
        check(featureDisplayName("futureFeature") == "Additional Feature", "unknown features never expose internal identifiers")
        check(logLevelPrefKey == "GGApp.logLevel", "log level uses global GGApp.logLevel key")
        check(LogLevel.parse(nil) == .standard && LogLevel.parse("unknown") == .standard, "log level defaults to standard")
        check(LogLevel.parse("errors") == .errors && LogLevel.parse("VERBOSE") == .verbose, "log level parses case-insensitively")
        check(parseFeatureStatuses(log: featureLine(name: "legacy-client-stop-test", state: "off (wrong encoding LNAction.init)" )).isEmpty,
              "test-only failures are not user feature status")
        let unavailable = FeatureStatus(name: "timers", active: false, reason: "wrong encoding SomePrivateAPI", pid: 10, reportedAt: reportedAt)
        check(featureStatusDescription(unavailable) == "Not available. See logs for details.", "unavailable features use a readable explanation")
        let disabled = FeatureStatus(name: "pocket", active: false, reason: "disabled in settings", pid: 10, reportedAt: reportedAt)
        check(featureStatusDescription(disabled) == "Turned off in settings.", "disabled features are distinguished from compatibility failures")
        check(featureStatusDescription(active[0]) == "Available.", "available features use plain language")
        check(active == [FeatureStatus(name: "flex", active: true, reason: "checks passed", pid: 10, reportedAt: reportedAt)],
              "feature parser retains on reason, PID and timestamp")
        for reason in ["SkyLight UUID unknown", "disabled in settings", "expected (Q24@0:8@16), slot [0] missing", "size=8 (expected 16)"] {
            let result = parseFeatureStatuses(log: featureLine(state: "off (\(reason))"))
            check(result.count == 1 && result.first?.active == false && result.first?.reason == reason,
                  "feature parser preserves off reason: \(reason)")
        }
        for state in ["on", "off", "on ()", "off ()", "on ( )", "off ( )", "on (enabled)", "maybe (checks passed)",
                      "off (missing", "off (missing) trailing"] {
            check(parseFeatureStatuses(log: featureLine(state: state)).isEmpty, "rejects malformed feature state \(state)")
        }
        for prefix in ["", "not a date", "2026-02-30 08:00:00 +0000", "2026-12-02 25:00:00 +0000",
                       "2026-12-02 08:00:00 +0000 com.apple.Finder", "2026-12-02 08:00:00 +0000 Finder",
                       "2026-12-02 08:00:00 +0000 "] {
            check(parseFeatureStatuses(log: "\(prefix) [10] feature flex=on (checks passed)").isEmpty,
                  "rejects invalid date or legacy feature prefix: \(prefix)")
        }
        for pidText in ["abc", "0", "-1", "+10", "١٠", "2147483648", "", "1 0"] {
            check(parseFeatureStatuses(log: "2026-12-02 08:00:00 +0000 [\(pidText)] feature flex=on (checks passed)").isEmpty,
                  "rejects invalid feature PID \(pidText)")
        }
        for input in ["", " ", "00 +0000 [10] feature flex=on (checks passed)",
                      "2026-12-02 08:00:00 +0000 10 feature flex=on (checks passed)",
                      featureLine(name: ""), featureLine(name: "two names"),
                      "2026-12-02 08:00:00 +0000 [10] feature flex on (checks passed)", log] {
            check(parseFeatureStatuses(log: input).isEmpty, "ignores malformed, partial or diagnostic line: \(input)")
        }
        check(parseFeatureStatuses(log: featureLine(name: "futureFeature")).first?.name == "futureFeature",
              "unknown valid feature names remain visible")

        let home = [featureLine("08:00:01", pid: 100, name: "systemUI"),
                    featureLine("08:00:07", pid: 101),
                    featureLine("08:00:00", pid: 100, state: "off (old report)")].joined(separator: "\n")
        let appearance = featureLine("08:00:02", pid: 200, name: "settingsSlider")
        let voice = featureLine("08:00:03", pid: 300, name: "voiceMemosWaveform", state: "off (disabled in settings)")
        let catalyst = featureLine("08:00:04", pid: 400, name: "sidebarCatalyst")
        let appStore = featureLine("08:00:05", pid: 500, name: "searchField")
        let reports = [home, appearance, voice, catalyst, appStore, ""].flatMap { parseFeatureStatuses(log: $0) }
        let merged = latestFeatureStatuses(reports)
        check(merged.map(\.name) == ["flex", "searchField", "settingsSlider", "sidebarCatalyst", "systemUI", "voiceMemosWaveform"],
              "APP merges home and container host features across interleaved PIDs")
        check(merged.first?.active == true && merged.first?.pid == 101,
              "APP uses report time rather than source order or latest PID for every feature")
        check(merged.last?.active == false && merged.last?.reason == "disabled in settings",
              "APP retains evaluated disabled feature and reason")
        check(latestFeatureStatuses(reports, pid: 100).map(\.name) == ["flex", "systemUI"],
              "GGGlass selection keeps only the current PID even if another reports later")
        check(latestFeatureStatuses(reports, pid: 100).first?.reason == "old report",
              "GGGlass never borrows another PID's newer feature status")
        check(latestFeatureStatuses(reports, pid: 0).isEmpty && latestFeatureStatuses(reports, pid: -1).isEmpty,
              "no current WindowServer PID means no feature status")
        check(latestFeatureStatuses(reports, pid: 999).isEmpty, "unreported current PID remains unknown")
        let malformedLater = parseFeatureStatuses(log: featureLine("08:00:09", pid: 101, state: "off"))
        check(latestFeatureStatuses(reports + malformedLater) == merged, "malformed later report cannot overwrite valid state")
        let equalTime = parseFeatureStatuses(log: [featureLine(), featureLine(pid: 11, state: "off (wrong bytes)")].joined(separator: "\n"))
        check(latestFeatureStatuses(equalTime).first?.reason == "wrong bytes", "equal timestamp uses later source or line order")
        check(latestReportingPID(equalTime) == 11, "latest reporting PID uses later input for equal timestamp")
        let islandReports = parseFeatureStatuses(log: [featureLine("08:00:01", pid: 40, name: "oldOnly"),
                                                       featureLine("08:00:03", pid: 41, name: "focus"),
                                                       featureLine("08:00:02", pid: 40, name: "volume")].joined(separator: "\n"))
        check(latestReportingPID(islandReports) == 41, "ISLAND selects latest reporting PID by date despite interleaving")
        let polluted = parseFeatureStatuses(log: [featureLine(pid: 40, name: "timers"),
                                                  featureLine("08:00:09", pid: 999, name: "legacy-client-stop-test", state: "off (wrong encoding)")].joined(separator: "\n"))
        check(latestReportingPID(polluted) == 40, "test processes cannot replace the real island status")
        check(latestFeatureStatuses(islandReports, pid: latestReportingPID(islandReports)).map(\.name) == ["focus"],
              "ISLAND excludes features reported only by older PID")
        check(latestFeatureStatuses([]).isEmpty && latestReportingPID([]) == nil, "missing feature reports stay unknown")

        let leapDate = ISO8601DateFormatter().date(from: "2024-02-29T12:34:56Z")!
        let leapParsed = parseFeatureStatuses(log: "2024-02-29 12:34:56 +0000 [10] feature flex=on (checks passed)")
        check(leapParsed.count == 1 && leapParsed[0].reportedAt == leapDate, "leap year timestamp matches ISO8601 UTC exactly")
        for badTimestamp in ["2026-02-29 12:34:56 +0000", "0000-01-01 00:00:00 +0000", "2026-12-02 08:00:00 +0700"] {
            check(parseFeatureStatuses(log: "\(badTimestamp) [10] feature flex=on (checks passed)").isEmpty,
                  "rejects timestamp \(badTimestamp)")
        }

        var cache = FeatureLogCache()
        var readCount = 0
        let stamp1 = FileStamp(device: 1, inode: 10, size: 100, mtimeSec: 1000, mtimeNsec: 1)
        let stamp2 = FileStamp(device: 1, inode: 10, size: 120, mtimeSec: 1000, mtimeNsec: 1)
        let stamp3 = FileStamp(device: 1, inode: 10, size: 120, mtimeSec: 1000, mtimeNsec: 2)
        let stamp4 = FileStamp(device: 1, inode: 11, size: 120, mtimeSec: 1000, mtimeNsec: 2)
        var currentStamp: FileStamp? = stamp1
        let sampleLine = featureLine("08:00:00", pid: 10, name: "flex")
        func loadCached(_ path: String) -> [FeatureStatus] {
            cache.reports(for: path, stamp: { _ in currentStamp }, read: { _ in
                readCount += 1
                return sampleLine
            })
        }
        check(loadCached("/a.log").count == 1 && readCount == 1, "cache reads and parses on first miss")
        check(loadCached("/a.log").count == 1 && readCount == 1, "cache hits with identical FileStamp without re-reading")
        currentStamp = stamp2
        check(loadCached("/a.log").count == 1 && readCount == 2, "cache re-reads when file size changes")
        currentStamp = stamp3
        check(loadCached("/a.log").count == 1 && readCount == 3, "cache re-reads when mtimeNsec changes")
        currentStamp = stamp4
        check(loadCached("/a.log").count == 1 && readCount == 4, "cache re-reads when inode changes")
        currentStamp = nil
        check(loadCached("/a.log").isEmpty && readCount == 4, "nil stamp clears cached entry and returns empty")
        currentStamp = stamp1
        check(loadCached("/a.log").count == 1 && readCount == 5, "reappearing file after nil stamp parses again")
        cache.prune(keeping: [])
        check(loadCached("/a.log").count == 1 && readCount == 6, "prune evicts removed paths")

        check(!shouldStartAutoRefresh(lastCompletedAt: nil, now: 10, cooldown: 5, inFlight: true),
              "auto refresh skipped while in flight")
        check(shouldStartAutoRefresh(lastCompletedAt: nil, now: 10, cooldown: 5, inFlight: false),
              "auto refresh starts when never completed")
        check(!shouldStartAutoRefresh(lastCompletedAt: 10, now: 14.9, cooldown: 5, inFlight: false),
              "auto refresh skipped inside cooldown window")
        check(shouldStartAutoRefresh(lastCompletedAt: 10, now: 15.0, cooldown: 5, inFlight: false),
              "auto refresh starts at cooldown boundary")

        let menuIcons = effects.first { $0.key == "menuIcons" }
        check(menuIcons?.defaultOn == true && menuIcons?.prefKey == "GGApp.menuIcons",
              "menu icon policy defaults on using an independent setting")
        check(menuIcons?.localizedTitle(.english) == "Simplified Menu Icons"
              && menuIcons?.localizedTitle(.vietnamese) == "Tinh gọn biểu tượng menu",
              "menu icon toggle and status are localized")
        check(systemInterfaceRestarts(key: "menuIcons").isEmpty,
              "menu icon toggle only requires reopening apps, not restarting system interfaces")
        check(!isEffectToggleDisabled(key: "menuIcons", appOff: false, values: ["menuGlass": false]),
              "menu icon policy remains independent of menu glass")

        let segmentedLens = effects.first { $0.key == "segmentedLens" }
        check(segmentedLens?.defaultOn == true && segmentedLens?.prefKey == "GGApp.segmentedLens",
              "segmentedLens defaults on using GGApp.segmentedLens")
        check(segmentedLens?.localizedTitle(.english) == "Segmented Control Lens"
              && segmentedLens?.localizedTitle(.vietnamese) == "Thấu kính thanh phân đoạn",
              "segmentedLens toggle is localized")
        check(systemInterfaceRestarts(key: "segmentedLens").isEmpty,
              "segmentedLens only requires reopening apps, not restarting system interfaces")

        let fastCC = effects.first { $0.key == "fastControlCenter" }
        check(fastCC?.defaultOn == true && fastCC?.prefKey == "GGApp.fastControlCenter",
              "fastControlCenter defaults on using GGApp.fastControlCenter")
        check(fastCC?.localizedTitle(.english) == "Fast Control Center"
              && fastCC?.localizedTitle(.vietnamese) == "Tối ưu Trung tâm điều khiển",
              "fastControlCenter toggle is localized")

        let controlLens = effects.first { $0.key == "controlLens" }
        check(controlLens?.defaultOn == true && controlLens?.prefKey == "GGApp.controlLens",
              "controlLens defaults on using GGApp.controlLens")
        check(controlLens?.localizedTitle(.english) == "Switch & Slider Lens"
              && controlLens?.localizedTitle(.vietnamese) == "Thấu kính công tắc & thanh trượt",
              "controlLens toggle is localized")
        check(systemInterfaceRestarts(key: "controlLens").isEmpty,
              "controlLens only requires reopening apps, not restarting system interfaces")

        let alertGlow = effects.first { $0.key == "alertGlow" }
        check(alertGlow?.defaultOn == true && alertGlow?.prefKey == "GGApp.alertGlow",
              "alertGlow defaults on using GGApp.alertGlow")
        check(alertGlow?.localizedTitle(.english) == "Alert Glass Glow"
              && alertGlow?.localizedTitle(.vietnamese) == "Ánh sáng kính hộp thoại cảnh báo",
              "alertGlow toggle is localized")
        check(systemInterfaceRestarts(key: "alertGlow").isEmpty,
              "alertGlow only requires reopening apps, not restarting system interfaces")

        let servicesRollover = effects.first { $0.key == "servicesRollover" }
        check(servicesRollover?.defaultOn == true && servicesRollover?.prefKey == "GGApp.servicesRollover",
              "servicesRollover defaults on using GGApp.servicesRollover")
        check(servicesRollover?.localizedTitle(.english) == "Services Rollover Glass Button"
              && servicesRollover?.localizedTitle(.vietnamese) == "Nút kính Dịch vụ & Chia sẻ",
              "servicesRollover toggle is localized")
        check(systemInterfaceRestarts(key: "servicesRollover").isEmpty,
              "servicesRollover only requires reopening apps, not restarting system interfaces")

        let toolbarConfigGlass = effects.first { $0.key == "toolbarConfigGlass" }
        check(toolbarConfigGlass?.defaultOn == true && toolbarConfigGlass?.prefKey == "GGApp.toolbarConfigGlass",
              "toolbarConfigGlass defaults on using GGApp.toolbarConfigGlass")
        check(toolbarConfigGlass?.localizedTitle(.english) == "Toolbar Customize Glass Sheet"
              && toolbarConfigGlass?.localizedTitle(.vietnamese) == "Bảng tùy chỉnh thanh công cụ kính",
              "toolbarConfigGlass toggle is localized")
        check(systemInterfaceRestarts(key: "toolbarConfigGlass").isEmpty,
              "toolbarConfigGlass only requires reopening apps, not restarting system interfaces")

        let notifButtons = effects.first { $0.key == "notificationGlassButtons" }
        check(notifButtons?.defaultOn == true && notifButtons?.prefKey == "GGApp.notificationGlassButtons",
              "notificationGlassButtons defaults on using GGApp.notificationGlassButtons")
        check(notifButtons?.localizedTitle(.english) == "Notification Center Glass Buttons"
              && notifButtons?.localizedTitle(.vietnamese) == "Nút kính Trung tâm thông báo",
              "notificationGlassButtons toggle is localized")

        // Effect groups form a complete partition.
        check(EffectGroup.allCases.count == 4, "effects are organized into 4 groups")
        check(EffectGroup.controlsAndMenus.groupedEffects.map(\.key) == ["flex", "flexGlassButton", "trafficLights", "toolbarPress", "segmentedLens", "controlLens", "menuGlass", "menuIcons"],
              "Controls & Menus group matches exact keys")
        check(EffectGroup.windowsAndSidebars.groupedEffects.map(\.key) == ["sidebar", "sidebarCatalyst", "sidebarGlass", "windowCorners", "alertGlow", "servicesRollover", "toolbarConfigGlass", "pocket"],
              "Windows & Sidebars group matches exact keys")
        check(EffectGroup.transparencyAndRecipes.groupedEffects.map(\.key) == ["legibility", "systemUI", "fastControlCenter", "appRecipes", "notificationGlassButtons", "iconGlassStyle", "iconPack27", "settingsSlider"],
              "Transparency & Recipes group matches exact keys")
        check(EffectGroup.extensions.groupedEffects.map(\.key) == ["appex"],
              "Extensions group matches exact keys")
        let groupedKeys = EffectGroup.allCases.flatMap(\.groupedEffects).map(\.key)
        check(groupedKeys.count == effects.count && Set(groupedKeys) == Set(effects.map(\.key)),
              "effect groups form a complete partition of all 25 effects")
        check(EffectGroup.allCases.allSatisfy { !$0.title(in: .english).isEmpty && !$0.title(in: .vietnamese).isEmpty && $0.title(in: .english) != $0.title(in: .vietnamese) },
              "all effect group headers are localized in EN and VI")

        // EN/VI localization completeness and fallback
        check(UILanguage.prefKey == "GGApp.uiLanguage", "UI language uses GGApp.uiLanguage defaults key")
        check(UILanguage.parse(nil) == .english && UILanguage.parse("unknown") == .english && UILanguage.parse("en") == .english,
              "UI language defaults and falls back to English")
        check(UILanguage.parse("vi") == .vietnamese && UILanguage.parse(" VI \n") == .vietnamese,
              "UI language parses Vietnamese case-insensitively")
        check(allEffects.allSatisfy {
            $0.localizedTitle(.english) == $0.title &&
            $0.localizedDetail(.english) == $0.detail &&
            !$0.localizedTitle(.vietnamese).isEmpty &&
            !$0.localizedDetail(.vietnamese).isEmpty &&
            $0.localizedDetail(.vietnamese) != $0.detail
        }, "all 33 effects have complete EN and VI localization")
        let customEffect = Effect(key: "customUnknown", title: "Custom Title", detail: "Custom Detail", defaultOn: false)
        check(customEffect.localizedTitle(.vietnamese) == "Custom Title" && customEffect.localizedDetail(.vietnamese) == "Custom Detail",
              "unknown effect falls back to base title and detail")
        check(LogLevel.allCases.allSatisfy {
            !$0.title(in: .vietnamese).isEmpty && !$0.detail(in: .vietnamese).isEmpty &&
            $0.title(in: .vietnamese) != $0.title && $0.detail(in: .vietnamese) != $0.detail
        }, "all log levels have complete EN and VI localization")
        check(machineProblem(checkExitCode: 0, language: .vietnamese) == nil, "supported machine returns nil in Vietnamese")
        check([Int32(1), 2, 3, 4, 99].allSatisfy { code in
            guard let en = machineProblem(checkExitCode: code, language: .english),
                  let vi = machineProblem(checkExitCode: code, language: .vietnamese) else { return false }
            return !vi.isEmpty && vi != en
        }, "all machine problems have distinct Vietnamese translations")
        let nonEffectFeatureKeys = [
            "sidebarIcon", "searchField", "settingsMoof", "settingsToolbarStyle", "voiceMemosWaveform", "screenRecording",
            "coordinatedGlass", "constantAccessors", "glassShaders", "highlightSuppression", "osd-hooks", "banner-window",
            "focus", "focus-controls", "media-status", "timers", "clock-alarm", "clock-stopwatch", "facetime-call", "music-recognition", "now-playing",
            "now-playing-ca", "now-playing-colormatrix", "private-symbols", "display-brightness", "keyboard-brightness",
            "energy-mode", "lock-screen", "centerhud-hosting", "island-obstruction", "mission-control-policy",
            "keyline-backdrop", "client-layer-host", "menu-bar-suppression", "low-battery-notification",
            "notification-suppression", "notification-suppression-dnd", "spotlight-dock", "spotlight-swift-hooks",
            "notificationButtons",
        ]
        check(nonEffectFeatureKeys.allSatisfy { key in
            let en = featureDisplayName(key, language: .english)
            let vi = featureDisplayName(key, language: .vietnamese)
            return !vi.isEmpty && vi != en
        }, "all known feature display names have Vietnamese translations")
        check(featureDisplayName("futureFeature", language: .vietnamese) == "Tính năng bổ sung",
              "unknown feature fallback is localized in Vietnamese")
        check([active[0], disabled, unavailable].allSatisfy { status in
            let en = featureStatusDescription(status, language: .english)
            let vi = featureStatusDescription(status, language: .vietnamese)
            return !vi.isEmpty && vi != en
        }, "all feature status descriptions have Vietnamese translations")

        // ggd (installer/ggd/Logic.swift)
        check(envTarget(consoleUser: "alice", uid: 501) == 501, "variable set for user 501")
        check(envTarget(consoleUser: "anna", uid: 502) == 502, "variable set for a user other than 501")
        check(envTarget(consoleUser: "_windowserver", uid: 88) == nil, "no variable for _windowserver")
        check(envTarget(consoleUser: "root", uid: 0) == nil, "no variable for root (login window)")
        check(envTarget(consoleUser: "", uid: nil) == nil, "no console user")
        check(envTarget(consoleUser: "daemonish", uid: 300) == nil, "uid below 501")

        check(mergedInsertLibraries(current: nil, loader: "/L") == "/L", "merge: no variable yet")
        check(mergedInsertLibraries(current: "", loader: "/L") == "/L", "merge: empty variable")
        check(mergedInsertLibraries(current: "/L", loader: "/L") == "/L", "merge: no duplicate")
        check(mergedInsertLibraries(current: "/x/a.dylib", loader: "/L") == "/x/a.dylib:/L", "merge: keeps other dylibs")
        check(mergedInsertLibraries(current: "/L:/x/a.dylib", loader: "/L") == "/x/a.dylib:/L", "merge: moves loader to the end")

        check(restartAtBoot(windowServerRunning: true, glassAllowed: true, consoleUser: "root"), "restart WindowServer at the login window")
        check(!restartAtBoot(windowServerRunning: true, glassAllowed: true, consoleUser: "alice"), "no restart when someone is logged in")
        check(!restartAtBoot(windowServerRunning: false, glassAllowed: true, consoleUser: "root"), "no restart when WindowServer is not running")
        check(!restartAtBoot(windowServerRunning: true, glassAllowed: false, consoleUser: "root"), "no restart when GGGlass is not allowed")

        let p = Paths(glassDir: "/g", appDir: "/a", sharedDir: "/s")
        let all: Set = ["/g/GGGlass.dylib", "/a/GGAppLoader.dylib", "/a/GGApp.dylib"]
        check(glassAllowed(p) { all.contains($0) }, "GGGlass allowed with the dylib and no disable")
        check(!glassAllowed(p) { all.union(["/s/disable"]).contains($0) }, "disable present: not armed")
        check(!glassAllowed(p) { $0 == "/s/x" }, "GGGlass.dylib missing: not armed")
        check(appAllowed(p) { all.contains($0) }, "ggapp allowed with both loader and GGApp.dylib")
        check(!appAllowed(p) { $0 == "/a/GGAppLoader.dylib" }, "GGApp.dylib missing: variable not set")
        let env = Paths.fromEnvironment(["GG_GLASS_DIR": "/g", "GG_APP_DIR": "/a", "GG_ROOT": "/s"])
        check(env.glassDylib == "/g/GGGlass.dylib" && env.loader == "/a/GGAppLoader.dylib" && env.disable == "/s/disable", "paths read from env")
        let def = Paths.fromEnvironment([:])
        check(def.glassDylib == "/Library/GoldenGate/GGGlass.dylib" && def.loader == "/Library/GoldenGate/app/GGAppLoader.dylib"
              && def.disable == "/Users/Shared/GoldenGate/disable", "default paths")

        func entry(_ pid: Int32, _ path: String, _ type: String, _ ago: String) -> String {
            """
              \(pid)) "\((path as NSString).lastPathComponent)" ASN:0x0-0x\(pid):
                bundleID="x.\(pid)"
                bundle path="\(path)"
                executable path="\(path)/Contents/MacOS/x"
                pid = \(pid) type="\(type)" flavor=3 Version="1" fileType="APPL" creator="????" Arch=x86_64
                checkin time = 2026/11/20 07:46:35 ( \(ago) ago )
            """
        }
        let sample = [
            entry(10, "/Applications/Raycast.app", "UIElement", "12.5 seconds"),
            entry(11, "/Applications/Bandwidth+.app", "UIElement", "3.1 seconds"),
            entry(12, "/Users/u/Applications/My App.app", "Foreground", "40 seconds"),
            entry(13, "/System/Applications/Mail.app", "Foreground", "5 seconds"),
            entry(14, "/Applications/Example.app/Contents/Frameworks/Example Helper.app", "UIElement", "5 seconds"),
            entry(15, "/System/Library/CoreServices/Finder.app", "Foreground", "5 seconds"),
            entry(16, "/Applications/Old.app", "Foreground", "2 minutes, 3.0 seconds"),
            entry(17, "/Applications/Bg.app", "BackgroundOnly", "5 seconds"),
            """
              18) "universalaccessd" ASN:0x0-0x9009:
                bundleID=[ NULL ]
                bundle path="/usr/sbin/universalaccessd"
                pid = 18 !signalled type="BackgroundOnly" flavor=3 Version=[ NULL ]  fileType="????" creator="????" Arch=x86_64
                checkin time = 2026/11/20 07:46:35 ( 3.9 seconds ago )
            """,
        ].joined(separator: "\n")
        check(loginItems(lsappinfo: sample) == [
            LoginItem(pid: 10, path: "/Applications/Raycast.app"),
            LoginItem(pid: 11, path: "/Applications/Bandwidth+.app"),
            LoginItem(pid: 12, path: "/Users/u/Applications/My App.app"),
            LoginItem(pid: 13, path: "/System/Applications/Mail.app"),
        ], "login item filter: top-level UI apps, recently launched, outside /System/Library")
        check(systemUIProcesses == ["Dock", "ControlCenter", "NotificationCenter", "SystemUIServer", "Spotlight", "Finder", "iconservicesagent"], "system process list")
        check(hasLoader(lsofOutput: "p12\nn/x/GGAppLoader.dylib\n", loader: "/x/GGAppLoader.dylib"), "lsof has loader")
        check(!hasLoader(lsofOutput: "p12\nn/y/other.dylib\n", loader: "/x/GGAppLoader.dylib"), "lsof without loader")
        if failed { exit(1) }
    }
}
