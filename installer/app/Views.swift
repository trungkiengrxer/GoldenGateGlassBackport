// Management app UI: 5-pane NavigationSplitView using stock SwiftUI controls and macOS 26 Liquid Glass.
// When ggapp runs, the app inherits the macOS 27 sidebar, pocket, and toolbar appearance.
import AppKit
import SwiftUI

private enum Pane: String, CaseIterable, Identifiable {
    case overview
    case dynamicIsland
    case effects
    case featureStatus
    case diagnostics

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: return "macbook"
        case .dynamicIsland: return "rectangle.topthird.inset.filled"
        case .effects: return "sparkles"
        case .featureStatus: return "checkmark.circle"
        case .diagnostics: return "stethoscope"
        }
    }

    func title(in language: UILanguage) -> String {
        switch (self, language) {
        case (.overview, .english): return "Overview"
        case (.overview, .vietnamese): return "Tổng quan"
        case (.dynamicIsland, .english): return "Dynamic Island"
        case (.dynamicIsland, .vietnamese): return "Dynamic Island"
        case (.effects, .english): return "Effects"
        case (.effects, .vietnamese): return "Hiệu ứng"
        case (.featureStatus, .english): return "Feature Status"
        case (.featureStatus, .vietnamese): return "Trạng thái tính năng"
        case (.diagnostics, .english): return "Diagnostics"
        case (.diagnostics, .vietnamese): return "Chẩn đoán"
        }
    }
}

private enum FeatureFilter: String, CaseIterable, Identifiable {
    case all
    case system
    case apps
    case island

    var id: String { rawValue }

    func title(in language: UILanguage) -> String {
        switch (self, language) {
        case (.all, .english): return "All"
        case (.all, .vietnamese): return "Tất cả"
        case (.system, .english): return "System"
        case (.system, .vietnamese): return "Hệ thống"
        case (.apps, .english): return "Apps"
        case (.apps, .vietnamese): return "Ứng dụng"
        case (.island, .english): return "Dynamic Island"
        case (.island, .vietnamese): return "Dynamic Island"
        }
    }
}

struct ContentView: View {
    @Environment(Store.self) private var store
    @State private var selection: Pane? = .overview
    @State private var featureFilter: FeatureFilter = .all

    var body: some View {
        let activePane = selection ?? .overview
        let s = L10n(language: store.language)
        let featureGroups = filteredFeatureGroups(s: s)
        let featureTotal = featureGroups.reduce(0) { $0 + $1.items.count }
        let featureActive = featureGroups.reduce(0) { $0 + $1.items.filter(\.active).count }

        NavigationSplitView {
            List(selection: $selection) {
                ForEach(Pane.allCases) { pane in
                    let label = Label(pane.title(in: store.language), systemImage: pane.symbol)
                    if pane == .diagnostics && !store.excluded.isEmpty {
                        label.badge(store.excluded.count).tag(pane)
                    } else {
                        label.tag(pane)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 185, ideal: 210, max: 250)
        } detail: {
            detailContent(for: activePane, featureGroups: featureGroups, s: s)
                .navigationTitle(activePane.title(in: store.language))
                .navigationSubtitle(activePane == .featureStatus ? s.activeCountSummary(active: featureActive, total: featureTotal) : "")
                .toolbar {
                    if activePane == .featureStatus {
                        ToolbarItem(placement: .principal) {
                            Picker(s.filter, selection: $featureFilter) {
                                ForEach(FeatureFilter.allCases) { filter in
                                    Text(filter.title(in: store.language)).tag(filter)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }

                    if !store.pendingSystemRestarts.isEmpty {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                store.restartSystemInterfaces()
                            } label: {
                                Label(
                                    s.restartShort(count: store.pendingSystemRestarts.count),
                                    systemImage: "arrow.triangle.2.circlepath"
                                )
                                .labelStyle(.titleAndIcon)
                            }
                            .tint(.accentColor)
                            .help(s.restartToolbarHelp)
                        }

                        ToolbarSpacer(.fixed, placement: .primaryAction)
                    }

                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            store.refresh(force: true, includeMachineCheck: true)
                        } label: {
                            Label(s.refresh, systemImage: "arrow.clockwise")
                        }
                        .keyboardShortcut("r", modifiers: .command)
                        .help(s.refresh)
                    }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard let window = notification.object as? NSWindow, window.canBecomeMain else { return }
            store.refreshOnWindowFocus()
        }
    }

    @ViewBuilder
    private func detailContent(for pane: Pane, featureGroups: [(title: String, items: [FeatureStatus])], s: L10n) -> some View {
        Form {
            reminderBanners(s: s)

            switch pane {
            case .overview:
                overviewSections(s: s)
            case .dynamicIsland:
                dynamicIslandSections(s: s)
            case .effects:
                effectsSections(s: s)
            case .featureStatus:
                featureStatusSections(groups: featureGroups, s: s)
            case .diagnostics:
                diagnosticsSections(s: s)
            }
        }
        .formStyle(.grouped)
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    @ViewBuilder
    private func reminderBanners(s: L10n) -> some View {
        if !store.pendingSystemRestarts.isEmpty || store.restartFailure != nil {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.restartBannerTitle)
                            .font(.headline)
                        Text(s.restartBannerDetail(
                            changedKeys: store.pendingSystemRestartKeys,
                            services: store.pendingSystemRestarts
                        ))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        if let failure = store.restartFailure {
                            Text(failure)
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 12)
                    Button(s.restartNow) {
                        store.restartSystemInterfaces()
                    }
                    .buttonStyle(.glassProminent)
                }
                .padding(.vertical, 2)
                .listRowBackground(Color.orange.opacity(0.08))
            }
        }

        if !store.pendingAppEffectKeys.isEmpty {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(s.appReopenBannerDetail(keys: store.pendingAppEffectKeys))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button {
                        store.dismissAppRestartReminder()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(s.dismiss)
                }
            }
        }
    }

    @ViewBuilder
    private func overviewSections(s: L10n) -> some View {
        let enabledCount = allEffects.filter { store.values[$0.key] ?? $0.defaultOn }.count
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String

        Section {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Golden Gate Glass")
                        .font(.headline)
                    Text(s.overviewHeaderSubtitle(
                        version: version,
                        everythingOff: store.everythingOff,
                        enabledCount: enabledCount,
                        totalCount: allEffects.count,
                        excludedCount: store.excluded.count
                    ))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        }

        Section(s.status) {
            StatusRow(
                ok: store.problem == nil,
                title: s.thisMac,
                detail: store.problem ?? s.compatibleMac
            )
            StatusRow(
                ok: store.daemonRunning && store.agentRunning,
                title: s.backgroundHelpers,
                detail: (store.daemonRunning && store.agentRunning) ? s.running : s.notRunning
            )
            StatusRow(
                ok: store.glassActive,
                title: s.systemGlassEffects,
                detail: store.glassActive ? s.active : s.notActive
            )
            StatusRow(
                ok: store.sessionOn,
                title: s.thisSession,
                detail: store.sessionOn ? s.appEffectsOn : s.appEffectsOff
            )
            HStack {
                if store.everythingOff {
                    Button(s.turnOn) { store.turnOn() }.buttonStyle(.glassProminent)
                } else {
                    Button(s.turnEverythingOff) { store.turnOff() }.buttonStyle(.glass)
                }
                Spacer()
                Button(s.restartSystemInterfaces) {
                    store.restartSystemInterfaces()
                }
                .buttonStyle(.glass)
            }
            if store.glassChanged {
                Text(s.takesEffectAfterRestart)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }

        Section {
            Picker(s.languageLabel, selection: Binding(
                get: { store.language },
                set: { store.setLanguage($0) }
            )) {
                ForEach(UILanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
        }
    }

    @ViewBuilder
    private func dynamicIslandSections(s: L10n) -> some View {
        if store.appOff {
            Section {
                Text(s.globalOffNotice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }

        Section {
            ForEach(islandEffects, id: \.key) { effect in
                Toggle(isOn: binding(for: effect)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(effect.localizedTitle(store.language))
                        Text(effect.localizedDetail(store.language))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text(systemInterfaceRestarts(key: effect.key).isEmpty ? s.appliesImmediately : s.needsSystemRestartNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(isIslandSubtoggleDisabled(
                    key: effect.key,
                    appOff: store.appOff,
                    islandOn: store.islandEnabled,
                    syncedLyricsOn: store.syncedLyricsEnabled,
                    lyricsBackdropOn: store.lyricsBackdropEnabled
                ))
            }
        } header: {
            Text(s.dynamicIsland)
        } footer: {
            Text(s.dynamicIslandFooter)
                .foregroundStyle(.secondary)
        }

        Section {
            ForEach(spotlightEffects, id: \.key) { effect in
                Toggle(isOn: binding(for: effect)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(effect.localizedTitle(store.language))
                        Text(effect.localizedDetail(store.language))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text(systemInterfaceRestarts(key: effect.key).isEmpty ? s.appliesImmediately : s.needsSystemRestartNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(isSpotlightSubtoggleDisabled(
                    key: effect.key,
                    appOff: store.appOff,
                    spotlightOn: store.spotlightCampoEnabled,
                    islandOn: store.islandEnabled
                ))
            }
        } header: {
            Text(s.spotlight)
        } footer: {
            Text(s.spotlightFooter)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func effectsSections(s: L10n) -> some View {
        if store.appOff {
            Section {
                Text(s.globalOffNotice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }

        ForEach(EffectGroup.allCases) { group in
            Section {
                ForEach(group.groupedEffects, id: \.key) { effect in
                    Toggle(isOn: binding(for: effect)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(effect.localizedTitle(store.language))
                            Text(effect.localizedDetail(store.language))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            if !systemInterfaceRestarts(key: effect.key).isEmpty {
                                Text(s.needsSystemRestartNote)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(isEffectToggleDisabled(key: effect.key, appOff: store.appOff, values: store.values))
                }
            } header: {
                Text(group.title(in: store.language))
            } footer: {
                if group == .extensions {
                    Text(s.effectsFooter)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func featureStatusSections(groups: [(title: String, items: [FeatureStatus])], s: L10n) -> some View {
        let total = groups.reduce(0) { $0 + $1.items.count }

        if store.logLevel == .errors {
            Section {
                Text(s.errorsOnlyNotice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }

        if total == 0 {
            Section {
                Text(s.noFeatureStatus)
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(groups, id: \.title) { group in
                if !group.items.isEmpty {
                    let groupActive = group.items.filter(\.active).count
                    Section {
                        ForEach(group.items, id: \.name) { feature in
                            StatusRow(
                                ok: feature.active,
                                title: featureDisplayName(feature.name, language: store.language),
                                detail: "\(featureStatusDescription(feature, language: store.language)) \(s.lastChecked(feature.reportedAt))"
                            )
                            .help("\(feature.reason)\n\(s.processID): \(feature.pid)")
                        }
                    } header: {
                        Text("\(group.title) (\(groupActive)/\(group.items.count))")
                    }
                }
            }

            Section {
                EmptyView()
            } footer: {
                Text(s.featureStatusFooter)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func diagnosticsSections(s: L10n) -> some View {
        Section(s.excludedAfterCrashes) {
            if store.excluded.isEmpty {
                Text(s.noAppsExcluded)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.excluded, id: \.self) { id in
                HStack {
                    Text(id)
                    Spacer()
                    Button(s.allowAgain) { store.allowAgain(id) }
                        .buttonStyle(.glass)
                }
            }
        }

        Section(s.diagnostics) {
            Picker(s.logging, selection: Binding(get: { store.logLevel }, set: { store.setLogLevel($0) })) {
                ForEach(LogLevel.allCases, id: \.self) { level in
                    Text(level.title(in: store.language)).tag(level)
                }
            }
            Text(store.logLevel.detail(in: store.language))
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button(s.openLogs) { store.openLogs() }
                    .buttonStyle(.glass)
                Spacer()
                Button(s.uninstall, role: .destructive) { store.uninstall() }
                    .buttonStyle(.glass)
            }
        }
    }

    private func binding(for effect: Effect) -> Binding<Bool> {
        Binding(
            get: { store.values[effect.key] ?? effect.defaultOn },
            set: { store.set(effect.key, $0) }
        )
    }

    private func filteredFeatureGroups(s: L10n) -> [(title: String, items: [FeatureStatus])] {
        switch featureFilter {
        case .all:
            return [
                (FeatureFilter.system.title(in: store.language), store.glassFeatures),
                (FeatureFilter.apps.title(in: store.language), store.appFeatures),
                (FeatureFilter.island.title(in: store.language), store.islandFeatures),
            ]
        case .system:
            return [(FeatureFilter.system.title(in: store.language), store.glassFeatures)]
        case .apps:
            return [(FeatureFilter.apps.title(in: store.language), store.appFeatures)]
        case .island:
            return [(FeatureFilter.island.title(in: store.language), store.islandFeatures)]
        }
    }
}

struct StatusRow: View {
    let ok: Bool
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.body)
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct L10n {
    let language: UILanguage
    private var vi: Bool { language == .vietnamese }

    var restartSystemInterfaces: String { vi ? "Khởi động lại giao diện hệ thống" : "Restart System Interfaces" }
    func restartShort(count: Int) -> String {
        vi ? "Khởi động lại (\(count))" : "Restart (\(count))"
    }
    var restartNow: String { vi ? "Khởi động lại ngay" : "Restart Now" }
    var restartToolbarHelp: String {
        vi ? "Khởi động lại Dock, Control Center, Notification Center và các tiến trình giao diện hệ thống liên quan"
           : "Restart Dock, Control Center, Notification Center, and related system interface processes"
    }
    var refresh: String { vi ? "Làm mới" : "Refresh" }
    var languageLabel: String { vi ? "Ngôn ngữ" : "Language" }
    var switchLanguage: String { vi ? "Chuyển ngôn ngữ giao diện" : "Switch interface language" }
    var dismiss: String { vi ? "Ẩn thông báo" : "Dismiss" }

    var restartBannerTitle: String {
        vi ? "Cần khởi động lại giao diện hệ thống" : "Restart System Interfaces Required"
    }

    func restartBannerDetail(changedKeys: [String], services: Set<String>) -> String {
        let changedNames = changedKeys.map { key -> String in
            if key == "disable" {
                return vi ? "Công tắc tổng" : "Global switch"
            }
            return allEffects.first(where: { $0.key == key })?.localizedTitle(language) ?? key
        }
        let orderedServices = systemInterfaceRestarts(key: "disable").filter { services.contains($0) }
        let serviceNames = orderedServices.map { systemInterfaceDisplayName($0, language: language) }
        let fallbackInterfaces = vi
            ? "Dock, Trung tâm điều khiển, Trung tâm thông báo hoặc SystemUIServer"
            : "Dock, Control Center, Notification Center, or SystemUIServer"
        let interfacesText = serviceNames.isEmpty ? fallbackInterfaces : serviceNames.joined(separator: ", ")

        if changedNames.isEmpty {
            return vi
                ? "Hãy khởi động lại \(interfacesText) để áp dụng các thay đổi vừa thực hiện."
                : "Restart \(interfacesText) to apply pending system interface changes."
        }
        let changedText = changedNames.joined(separator: ", ")
        return vi
            ? "Đã thay đổi: \(changedText). Cần khởi động lại \(interfacesText) để áp dụng."
            : "Changed: \(changedText). Restart \(interfacesText) to apply."
    }

    func appReopenBannerDetail(keys: [String]) -> String {
        let names = keys.compactMap { key in
            allEffects.first(where: { $0.key == key })?.localizedTitle(language)
        }
        if names.isEmpty {
            return vi
                ? "Hãy mở lại các ứng dụng bị ảnh hưởng để áp dụng các thay đổi hiệu ứng."
                : "Reopen affected apps to apply your effect changes."
        }
        let list = names.joined(separator: ", ")
        return vi
            ? "Hãy mở lại các ứng dụng bị ảnh hưởng để áp dụng thay đổi cho: \(list)."
            : "Reopen affected apps to apply changes to: \(list)."
    }

    func overviewHeaderSubtitle(
        version: String?,
        everythingOff: Bool,
        enabledCount: Int,
        totalCount: Int,
        excludedCount: Int
    ) -> String {
        let versionPart: String? = version.flatMap { v in
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return vi ? "Phiên bản \(trimmed)" : "Version \(trimmed)"
        }
        let statePart: String
        if everythingOff {
            statePart = vi ? "Tất cả hiệu ứng đang tắt" : "All effects turned off"
        } else if excludedCount > 0 {
            statePart = vi
                ? "Đang bật \(enabledCount)/\(totalCount) hiệu ứng, \(excludedCount) bị loại trừ"
                : "\(enabledCount) of \(totalCount) effects on, \(excludedCount) excluded"
        } else {
            statePart = vi
                ? "Đang bật \(enabledCount)/\(totalCount) hiệu ứng"
                : "\(enabledCount) of \(totalCount) effects enabled"
        }
        if let versionPart {
            return "\(versionPart) - \(statePart)"
        }
        return statePart
    }

    var status: String { vi ? "Trạng thái" : "Status" }
    var thisMac: String { vi ? "Máy Mac này" : "This Mac" }
    var compatibleMac: String {
        vi ? "Tương thích với máy Mac và phiên bản macOS này" : "Compatible with this Mac and macOS version"
    }
    var backgroundHelpers: String { vi ? "Trình chạy nền" : "Background helpers" }
    var running: String { vi ? "Đang chạy" : "Running" }
    var notRunning: String {
        vi ? "Không chạy. Hãy cài đặt lại hoặc khởi động lại máy Mac." : "Not running. Reinstall or restart your Mac."
    }
    var systemGlassEffects: String { vi ? "Hiệu ứng kính hệ thống" : "System Glass Effects" }
    var active: String { vi ? "Đang hoạt động" : "Active" }
    var notActive: String { vi ? "Chưa hoạt động. Hãy khởi động lại máy Mac." : "Not active. Restart your Mac." }
    var thisSession: String { vi ? "Phiên làm việc này" : "This session" }
    var appEffectsOn: String { vi ? "Hiệu ứng ứng dụng đang bật" : "App effects on" }
    var appEffectsOff: String {
        vi ? "Hiệu ứng ứng dụng đang tắt. Hãy đăng xuất rồi đăng nhập lại." : "App effects off. Log out and back in."
    }
    var turnOn: String { vi ? "Bật tất cả" : "Turn On" }
    var turnEverythingOff: String { vi ? "Tắt tất cả" : "Turn Everything Off" }
    var takesEffectAfterRestart: String {
        vi ? "Có hiệu lực sau khi bạn khởi động lại máy Mac." : "Takes effect after you restart your Mac."
    }

    var globalOffNotice: String {
        vi ? "Hiệu ứng ứng dụng đang tắt toàn cục ở mục Tổng quan." : "App effects are currently turned off in Overview."
    }

    var dynamicIsland: String { "Dynamic Island" }
    var appliesImmediately: String { vi ? "Áp dụng ngay lập tức" : "Applies immediately" }
    var needsSystemRestartNote: String {
        vi ? "Cần Khởi động lại giao diện hệ thống" : "Requires Restart System Interfaces"
    }
    var dynamicIslandFooter: String {
        vi
            ? "Bao gồm Phát phương tiện, Nhận dạng nhạc (Shazam), AirDrop, cuộc gọi FaceTime, hẹn giờ, báo thức và bấm giờ Đồng hồ, điều khiển camera và micro, chia sẻ màn hình và quay Ảnh màn hình. Luôn hiển thị khi rảnh, Số đếm ngược cuộn, Lời bài hát đồng bộ, Nền màu theo ảnh bìa lời bài hát và Che đen vùng đỉnh nền lời bài hát áp dụng ngay lập tức; bật hoặc tắt Dynamic Island cần Khởi động lại giao diện hệ thống."
            : "Includes Now Playing, Music Recognition (Shazam), AirDrop, FaceTime calls, Clock timers, alarms and stopwatch, camera and microphone controls, screen sharing, and Screenshot recording. Always Show When Idle, Timer Rolling Digits, Synced Lyrics, Lyrics Colorful Backdrop, and Mask Top Area of Lyrics Backdrop apply immediately; toggling Dynamic Island requires Restart System Interfaces."
    }

    var spotlight: String { "Spotlight" }
    var spotlightFooter: String {
        vi
            ? "Giữ nguyên toàn bộ tính năng tìm kiếm của macOS 26. Khi tắt Dynamic Island hoặc tắt gắn đảo, Spotlight vẫn bật giao diện mới ở vị trí mặc định."
            : "Keeps native macOS 26 Spotlight search intact. When Dynamic Island or docking is off, Spotlight keeps the new UI at its default floating position."
    }

    var effectsFooter: String {
        vi
            ? "Mở lại ứng dụng để áp dụng các thay đổi hiệu ứng. Thay đổi giao diện hệ thống (độ trong suốt Dock/Trung tâm điều khiển, Tối ưu Trung tâm điều khiển và Nút kính Trung tâm thông báo) cũng cần Khởi động lại giao diện hệ thống."
            : "Reopen apps to apply effect changes. System interface changes (Dock and Control Center transparency, Fast Control Center, and Notification Center Glass Buttons) also require Restart System Interfaces."
    }

    var filter: String { vi ? "Bộ lọc" : "Filter" }
    func activeCountSummary(active: Int, total: Int) -> String {
        vi ? "\(active) / \(total) đang hoạt động" : "\(active) / \(total) active"
    }
    var errorsOnlyNotice: String {
        vi
            ? "Mức nhật ký đang đặt là Chỉ lỗi. Các kiểm tra tính năng thông thường sẽ không được ghi vào nhật ký."
            : "Logging is set to Errors Only. Normal feature checks are not written to logs."
    }
    var noFeatureStatus: String {
        vi ? "Chưa có trạng thái tính năng nào được ghi nhật ký." : "No feature status logged yet."
    }
    var processID: String { vi ? "ID tiến trình" : "Process ID" }
    func lastChecked(_ date: Date) -> String {
        let formatted = date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened)
                .locale(Locale(identifier: language.localeIdentifier))
        )
        return vi ? "Kiểm tra lần cuối \(formatted)." : "Last checked \(formatted)."
    }
    var featureStatusFooter: String {
        vi
            ? "Kết quả từ lần kiểm tra gần nhất. Mở nhật ký để xem chi tiết kỹ thuật."
            : "Results are from the last check. Open Logs for technical details."
    }

    var excludedAfterCrashes: String { vi ? "Bị loại trừ sau khi sập ứng dụng" : "Excluded after crashes" }
    var noAppsExcluded: String { vi ? "Không có ứng dụng nào bị loại trừ." : "No apps are excluded." }
    var allowAgain: String { vi ? "Cho phép lại" : "Allow Again" }
    var diagnostics: String { vi ? "Chẩn đoán" : "Diagnostics" }
    var logging: String { vi ? "Nhật ký" : "Logging" }
    var openLogs: String { vi ? "Mở nhật ký" : "Open Logs" }
    var uninstall: String { vi ? "Gỡ cài đặt…" : "Uninstall…" }
}
