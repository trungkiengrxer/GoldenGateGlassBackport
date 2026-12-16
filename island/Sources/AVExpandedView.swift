import AppKit
import SwiftUI

enum AVControl: Hashable {
    case application(String), openApplication, details, tab(AVTab), microphone(AVMicrophoneMode)
    case effect(String, AVVideoEffect), configuration(String, AVVideoEffect), intensity(String, AVVideoEffect)
    case stream(String), streamAction(String, AVStreamAction)
}

final class AVPanelModel: ObservableObject {
    @Published private(set) var presentation = AVPresentation()
    @Published var previewHovered = false
    @Published private(set) var expandedEffect: AVControl?
    private(set) var icons: [String: NSImage] = [:]
    var controlFrames: [AVControl: CGRect] = [:]
    private var pointer: (control: AVControl, frame: CGRect)?
    var onChange: (() -> Void)?
    var onRefresh: (() -> Void)?
    var setMicrophone = AVSystemControls.setMicrophone
    var setEffect = AVSystemControls.setEffect
    var setIntensity = AVSystemControls.setIntensity
    var streamAction = AVScreenSharingControls.perform
    var previewsEnabled = true
    var widthFloor = AVModuleMetrics.width

    func update(_ applications: [AVAppState]) {
        var next = presentation
        next.update(applications)
        guard next != presentation else { return }
        if next.selectedAppID != presentation.selectedAppID {
            cancelPointer()
            expandedEffect = nil
        }
        icons = Dictionary(uniqueKeysWithValues: applications.compactMap { app in
            if let icon = icons[app.id] { return (app.id, icon) }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) else { return nil }
            return (app.id, NSWorkspace.shared.icon(forFile: url.path))
        })
        controlFrames = [:]
        presentation = next
        onChange?()
    }
    func hit(_ point: CGPoint) -> AVControl? {
        controlFrames.first { $0.value.contains(point) }?.key
    }
    func beginPointer(at point: CGPoint) -> Bool {
        guard let control = hit(point), let frame = controlFrames[control] else { return false }
        pointer = (control, frame)
        if case .intensity = control { _ = dragPointer(to: point, ended: false) }
        else { activate(control) }
        return true
    }
    func dragPointer(to point: CGPoint, ended: Bool) -> Bool {
        guard let pointer else { return false }
        // Native refresh can rebuild measured frames while the same drag is in flight.
        if case .intensity = pointer.control, pointer.frame.width > 0 {
            changeIntensity(pointer.control, fraction: Double((point.x - pointer.frame.minX) / pointer.frame.width))
        }
        if ended { self.pointer = nil }
        return true
    }
    func cancelPointer() { pointer = nil }
    func activate(_ control: AVControl) {
        switch control {
        case .application(let id):
            if id != presentation.selectedAppID { cancelPointer(); expandedEffect = nil }
            presentation.selectApp(id)
        case .openApplication:
            if let id = presentation.selectedAppID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        case .details: presentation.toggleDetails()
        case .stream(let id): presentation.selectStream(id)
        case .streamAction(let id, let action):
            guard let stream = presentation.selectedApp?.streams.first(where: { $0.id == id }), stream.actions.contains(action) else { return }
            if streamAction(action, stream) { onRefresh?() }
            return
        case .tab(let tab): presentation.selectTab(tab)
        case .microphone(let mode):
            guard let app = presentation.selectedApp, let microphone = app.microphone,
                  microphone.modes.contains(mode), !microphone.unsupported.contains(mode) else { return }
            if setMicrophone(mode, app.id) { onRefresh?() }
            return
        case .effect(let id, let effect):
            guard let app = presentation.selectedApp,
                  let state = app.cameras.first(where: { $0.id == id })?.effects.first(where: { $0.effect == effect }), state.available else { return }
            if setEffect(effect, !state.enabled, app.id) { onRefresh?() }
            return
        case .configuration(let id, let effect):
            guard presentation.selectedApp?.cameras.first(where: { $0.id == id })?.effects.contains(where: { $0.effect == effect && $0.intensityRange != nil }) == true else { return }
            expandedEffect = expandedEffect == control ? nil : control
        case .intensity: return
        }
        controlFrames = [:]
        onChange?()
    }
    func changeIntensity(_ control: AVControl, fraction: Double) {
        guard case let .intensity(id, effect) = control, let app = presentation.selectedApp,
              let state = app.cameras.first(where: { $0.id == id })?.effects.first(where: { $0.effect == effect }),
              state.available, state.enabled, let range = state.intensityRange else { return }
        let value = range.lowerBound + min(1, max(0, fraction)) * (range.upperBound - range.lowerBound)
        if setIntensity(effect, value, app.id) { onRefresh?() }
    }
}

enum AVModuleMetrics {
    // Binary-confirmed layout limits and padding; content follows its measured SwiftUI size.
    static let width: CGFloat = 285
    static let maxWidth: CGFloat = 408
    static let padding: CGFloat = 14
    static let microphoneDisc: CGFloat = 26
}

private struct AVIgnoresIdealWidth: LayoutValueKey {
    static let defaultValue = false
}

private struct AVExpandedLayout: Layout {
    var widthFloor: CGFloat
    private func width(_ subviews: Subviews) -> CGFloat {
        let padding = 2 * AVModuleMetrics.padding
        let ideal = subviews.filter { !$0[AVIgnoresIdealWidth.self] }
            .map { $0.sizeThatFits(.unspecified).width + padding }.max() ?? 0
        // 27.3 measures intrinsic content, excludes previews, and retains a width floor (0x100386b28, 0x100386dbc).
        return min(AVModuleMetrics.maxWidth, max(AVModuleMetrics.width, widthFloor, ideal)) - padding
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(subviews)
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * AVModuleMetrics.padding)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        let proposed = ProposedViewSize(width: bounds.width, height: nil)
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: proposed)
            y += subview.sizeThatFits(proposed).height + AVModuleMetrics.padding
        }
    }
}

private struct AVControlFrames: PreferenceKey {
    static let defaultValue: [AVControl: CGRect] = [:]
    static func reduce(value: inout [AVControl: CGRect], nextValue: () -> [AVControl: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private extension View {
    func avControl(_ control: AVControl, enabled: Bool = true) -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: AVControlFrames.self,
                value: enabled ? [control: geometry.frame(in: .named("avPanel"))] : [:])
        })
    }
}

struct AVModuleExpanded: View {
    @ObservedObject var model: AVPanelModel
    var obstructionHeight: CGFloat
    var body: some View {
        AVExpandedLayout(widthFloor: model.widthFloor) {
            if model.presentation.applications.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.presentation.applications) { app in
                            Button(app.name) { model.activate(.application(app.id)) }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(model.presentation.selectedAppID == app.id ? Color.white.opacity(0.18) : .clear, in: Capsule())
                                .avControl(.application(app.id))
                        }
                    }
                }
                .frame(height: 30)
                .layoutValue(key: AVIgnoresIdealWidth.self, value: true)
            }
            if let app = model.presentation.selectedApp {
                Button { model.activate(.openApplication) } label: { HStack(spacing: 8) {
                    Group {
                        if let icon = model.icons[app.id] { Image(nsImage: icon).resizable() }
                        else { Image(systemName: "app.fill").resizable() }
                    }
                    .scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true)
                    Text(app.name).font(.headline).lineLimit(1)
                    Spacer(minLength: 0)
                } }
                .buttonStyle(.plain).avControl(.openApplication)
                if let stream = model.presentation.selectedStream {
                    VStack(spacing: 8) {
                        if model.previewsEnabled {
                            AVScreenPreviewView(stream: stream)
                                .aspectRatio(stream.aspectRatio, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityLabel("\(stream.content.title) sharing preview")
                        }
                        HStack {
                            Text(stream.content.title).font(.caption).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            if app.streams.count > 1 {
                                ForEach(Array(app.streams.enumerated()), id: \.element.id) { index, item in
                                    Button("\(index + 1)") { model.activate(.stream(item.id)) }
                                        .buttonStyle(.plain).padding(6)
                                        .background(item.id == stream.id ? Color.white.opacity(0.18) : .clear, in: Capsule())
                                        .avControl(.stream(item.id))
                                        .accessibilityLabel("Shared stream \(index + 1)")
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            ForEach([AVStreamAction.change, .addWindows, .stop], id: \.self) { action in
                                if stream.actions.contains(action) {
                                    Button(action.title) { model.activate(.streamAction(stream.id, action)) }
                                        .buttonStyle(.bordered).tint(action == .stop ? .red : .indigo)
                                        .avControl(.streamAction(stream.id, action))
                                }
                            }
                        }
                        if !stream.items.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(stream.items.enumerated()), id: \.offset) { _, title in
                                    Text(title).font(.caption).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                    .layoutValue(key: AVIgnoresIdealWidth.self, value: true)
                } else if app.isSharingViaLegacyAPI {
                    Label("Sharing Screen", systemImage: "rectangle.inset.filled.and.cursorarrow")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let camera = app.cameras.first {
                    VStack(alignment: .leading, spacing: 8) {
                        if model.previewsEnabled {
                            AVPreviewView(camera: camera, bundleID: app.id)
                                .aspectRatio(camera.aspectRatio, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityLabel("\(camera.name) camera preview")
                                .overlay(alignment: .bottomTrailing) {
                                    if !app.tabs.isEmpty {
                                        Button { model.activate(.details) } label: {
                                            Image(systemName: model.presentation.detailsVisible ? "chevron.up" : "chevron.down")
                                                .frame(width: 26, height: 26)
                                        }
                                        .buttonStyle(.glass).buttonBorderShape(.circle)
                                        .padding(8).opacity(model.previewHovered ? 1 : 0)
                                        .accessibilityLabel(model.presentation.detailsVisible ? "Hide controls" : "Show controls")
                                    }
                                }
                                .avControl(.details, enabled: !app.tabs.isEmpty)
                        }
                        HStack {
                            Text(camera.name).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .layoutValue(key: AVIgnoresIdealWidth.self, value: true)
                }
                if model.presentation.detailsVisible {
                    if app.tabs.count > 1 {
                        HStack(spacing: 4) {
                            tabButton("Video Effects", .videoEffects)
                            tabButton("Mic Mode", .microphone)
                        }
                    }
                    if model.presentation.selectedTab == .microphone, let mic = app.microphone {
                        VStack(spacing: 6) {
                            ForEach(mic.modes, id: \.self) { mode in
                                toggle(title: mode.title, symbol: mode.symbol, isOn: mic.selected == mode,
                                       color: .orange, available: !mic.unsupported.contains(mode), control: .microphone(mode))
                            }
                        }
                    } else if model.presentation.selectedTab == .videoEffects {
                        ForEach(app.cameras) { camera in
                            ForEach(camera.effects, id: \.effect) { state in
                                VStack(spacing: 8) {
                                    HStack(spacing: 4) {
                                        toggle(title: state.effect.title, symbol: state.effect.symbol, isOn: state.enabled,
                                               color: .green, available: state.available, control: .effect(camera.id, state.effect))
                                        if state.intensityRange != nil {
                                            Button { model.activate(.configuration(camera.id, state.effect)) } label: {
                                                Image(systemName: "chevron.down").frame(width: 26, height: 26)
                                                    .rotationEffect(.degrees(model.expandedEffect == .configuration(camera.id, state.effect) ? 180 : 0))
                                            }
                                            .buttonStyle(.plain).avControl(.configuration(camera.id, state.effect))
                                            .accessibilityLabel("\(state.effect.title) settings")
                                        }
                                    }
                                    if model.expandedEffect == .configuration(camera.id, state.effect),
                                       let range = state.intensityRange, let current = state.intensity {
                                        Slider(value: Binding(get: { current }, set: { value in
                                            model.changeIntensity(.intensity(camera.id, state.effect),
                                                fraction: (value - range.lowerBound) / (range.upperBound - range.lowerBound))
                                        }), in: range)
                                        .disabled(!state.available || !state.enabled)
                                        .avControl(.intensity(camera.id, state.effect), enabled: state.available && state.enabled)
                                        .accessibilityLabel("\(state.effect.title) intensity")
                                    }
                                }
                            }
                        }
                    }
                }
                if !model.presentation.detailsVisible || app.tabs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        if !app.cameras.isEmpty { Label { Text("Camera") } icon: { Image(systemName: "video.fill").foregroundStyle(.green) } }
                        if app.usesMicrophone { Label { Text("Microphone") } icon: { Image(systemName: "mic.fill").foregroundStyle(.orange) } }
                    }
                    .font(.caption)
                }
            } else {
                Text("Camera and microphone controls unavailable").foregroundStyle(.secondary)
            }
        }
        .font(.body).foregroundStyle(.white)
        .padding(.horizontal, AVModuleMetrics.padding)
        .padding(.top, max(0, obstructionHeight) + AVModuleMetrics.padding)
        .padding(.bottom, AVModuleMetrics.padding)
        .coordinateSpace(name: "avPanel")
        .onPreferenceChange(AVControlFrames.self) { model.controlFrames = $0 }
        .environment(\.colorScheme, .dark)
    }
    private func tabButton(_ title: String, _ tab: AVTab) -> some View {
        Button { model.activate(.tab(tab)) } label: {
            Text(title).font(.caption.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(model.presentation.selectedTab == tab ? Color.white.opacity(0.18) : .clear, in: Capsule())
        }
        .buttonStyle(.plain).avControl(.tab(tab))
    }
    private func toggle(title: String, symbol: String, isOn: Bool, color: Color, available: Bool, control: AVControl) -> some View {
        Button { model.activate(control) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: AVModuleMetrics.microphoneDisc, height: AVModuleMetrics.microphoneDisc)
                    .foregroundStyle(isOn ? .black : .white)
                    .background(isOn ? color : Color.white.opacity(0.18), in: Circle())
                Text(title)
                Spacer(minLength: 0)
            }
            .opacity(available ? 1 : 0.4)
        }
        .buttonStyle(.plain).disabled(!available).avControl(control, enabled: available)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}
