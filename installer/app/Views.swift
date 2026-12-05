// Management app UI: Status, Effects, Excluded after crashes, log and uninstall buttons. Uses the stock SwiftUI
// controls and Liquid Glass of macOS 26; when ggapp runs, the app itself gets the 27 look.
import SwiftUI

struct ContentView: View {
    @Environment(Store.self) private var store

    var body: some View {
        Form {
            Section("Status") {
                StatusRow(ok: store.problem == nil, title: "This Mac",
                          detail: store.problem ?? "Compatible with this Mac and macOS version")
                StatusRow(ok: store.daemonRunning && store.agentRunning, title: "Background helpers",
                          detail: store.daemonRunning && store.agentRunning ? "Running" : "Not running. Reinstall or restart your Mac.")
                StatusRow(ok: store.glassActive, title: "System Glass Effects",
                          detail: store.glassActive ? "Active" : "Not active. Restart your Mac.")
                StatusRow(ok: store.sessionOn, title: "This session",
                          detail: store.sessionOn ? "App effects on" : "App effects off. Log out and back in.")
                HStack {
                    if store.everythingOff {
                        Button("Turn On") { store.turnOn() }.buttonStyle(.glassProminent)
                    } else {
                        Button("Turn Everything Off") { store.turnOff() }.buttonStyle(.glass)
                    }
                    if store.glassChanged {
                        Text("Takes effect after you restart your Mac.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                ForEach(islandEffects, id: \.key) { effect in
                    Toggle(isOn: Binding(get: { store.values[effect.key] ?? effect.defaultOn },
                                         set: { store.set(effect.key, $0) })) {
                        Text(effect.title)
                        Text(effect.detail)
                    }
                    .disabled(isIslandSubtoggleDisabled(key: effect.key, appOff: store.appOff, islandOn: store.islandEnabled))
                }
            } header: {
                Text("Dynamic Island")
            } footer: {
                Text("Includes camera and microphone controls, screen sharing and Screenshot recording. Always Show When Idle and Timer Rolling Digits apply immediately.").foregroundStyle(.secondary)
            }
            Section("Apply System Changes") {
                    Text("Dock, Mission Control, Notification Center and the affected menu bar interfaces will briefly close and reopen.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Restart System Interfaces") { store.restartSystemInterfaces() }.buttonStyle(.glass)
                    if let failure = store.restartFailure {
                        Text(failure).font(.callout).foregroundStyle(.orange)
                    }
            }
            Section {
                ForEach(effects, id: \.key) { effect in
                    Toggle(isOn: Binding(get: { store.values[effect.key] ?? effect.defaultOn },
                                         set: { store.set(effect.key, $0) })) {
                        Text(effect.title)
                        Text(effect.detail)
                    }
                    .disabled(isEffectToggleDisabled(key: effect.key, appOff: store.appOff, values: store.values))
                }
            } header: {
                Text("Effects")
            } footer: {
                Text("Reopen apps to apply effect changes. System interface changes also need the restart action above.").foregroundStyle(.secondary)
            }
            Section("Excluded after crashes") {
                if store.excluded.isEmpty {
                    Text("No apps are excluded.").foregroundStyle(.secondary)
                }
                ForEach(store.excluded, id: \.self) { id in
                    HStack {
                        Text(id)
                        Spacer()
                        Button("Allow Again") { store.allowAgain(id) }.buttonStyle(.glass)
                    }
                }
            }
            Section {
                if store.logLevel == .errors {
                    Text("Logging is set to Errors Only. Normal feature checks are not written to logs.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if store.glassFeatures.isEmpty && store.appFeatures.isEmpty && store.islandFeatures.isEmpty {
                    Text("No feature status logged yet.").foregroundStyle(.secondary)
                }
                ForEach([("System", store.glassFeatures), ("Apps", store.appFeatures), ("Dynamic Island", store.islandFeatures)], id: \.0) { group in
                    if !group.1.isEmpty {
                        Text(group.0).font(.headline)
                    }
                    ForEach(group.1, id: \.name) { feature in
                        StatusRow(ok: feature.active,
                                  title: featureDisplayName(feature.name),
                                  detail: "\(featureStatusDescription(feature)) Last checked \(feature.reportedAt.formatted()).")
                        .help("\(feature.reason)\nProcess ID: \(feature.pid)")
                    }
                }
            } header: {
                Text("Feature Status")
            } footer: {
                Text("Results are from the last check. Open Logs for technical details.").foregroundStyle(.secondary)
            }
            Section("Diagnostics") {
                Picker("Logging", selection: Binding(get: { store.logLevel }, set: { store.setLogLevel($0) })) {
                    ForEach(LogLevel.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                Text(store.logLevel.detail).font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Open Logs") { store.openLogs() }.buttonStyle(.glass)
                    Spacer()
                    Button("Uninstall…", role: .destructive) { store.uninstall() }.buttonStyle(.glass)
                }
            }
        }
        .formStyle(.grouped)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in store.refresh() }
    }
}

struct StatusRow: View {
    let ok: Bool
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "circle.fill").font(.caption).foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
