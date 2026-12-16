// Real AppKit/SwiftUI boundary tests. No ControlCenter, focus changes or screen capture.
import AppKit
import SwiftUI
import Combine

private typealias Pointer = UnsafeMutableRawPointer
@_silgen_name("gg_bento_window_visible") private func visible(_ window: Pointer?) -> Bool
@_silgen_name("gg_test_bento_close_policy") private func policy(_ window: Pointer?, _ animated: Int32,
    _ fading: Int32, _ pending: Int32, _ replacing: Int32) -> Int32
private func ptr(_ object: AnyObject) -> Pointer { Unmanaged.passUnretained(object).toOpaque() }

private final class Model: ObservableObject { @Published var text = "initial" }
@_silgen_name("gg_test_bento_detach") private func detach(_ window: Pointer?)
private final class RenderProbe { var bodies = 0; weak var host: NSView? }
@_silgen_name("gg_test_bento_cleanup") private func cleanup(_ window: Pointer?,
    _ close: @convention(c) (Pointer?) -> Void, _ context: Pointer?)
private final class CloseProbe {
    let window: NSWindow
    let model: Model
    var called = false
    init(_ window: NSWindow, _ model: Model) {
        self.window = window; self.model = model
    }
}
private struct ObservedRoot: View {
    @ObservedObject var model: Model
    let probe: RenderProbe
    var body: some View {
        probe.bodies += 1
        return Text(model.text)
    }
}
private struct Root: View {
    let environment: Model
    @ObservedObject var position: Model
    @ObservedObject var module: Model
    let path: AnyKeyPath
    let flag: Bool
    var body: some View { Presentation(position: position.text, module: module.text) }
}
private struct Presentation: View {
    let position: String
    let module: String
    @State private var initialPosition: String
    init(position: String, module: String) {
        self.position = position
        self.module = module
        _initialPosition = State(initialValue: position)
    }
    var body: some View { LabelView(text: position + module + ":" + initialPosition) }
}
private struct LabelView: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSTextField { NSTextField(labelWithString: text) }
    func updateNSView(_ view: NSTextField, context: Context) { view.stringValue = text }
}
@MainActor private func label(in view: NSView) -> String? {
    if let field = view as? NSTextField { return field.stringValue }
    return view.subviews.lazy.compactMap { label(in: $0) }.first
}
private final class TestPanel: NSPanel {
    var shown = false
    var detached = false
    var frontCalls = 0
    var layoutCalls = 0
    override var isVisible: Bool { shown }
    override var isOnActiveSpace: Bool { !detached }
    override func orderFront(_ sender: Any?) { frontCalls += 1 }
    override func layoutIfNeeded() { layoutCalls += 1; super.layoutIfNeeded() }
}

@MainActor private func makePanel() -> TestPanel {
    TestPanel(contentRect: NSRect(x: 100, y: 100, width: 320, height: 300),
              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
}

@MainActor private func checkWindowPolicy() {
    precondition(!visible(nil) && policy(nil, 1, 0, 1, 0) == 0)
    let panel = makePanel()
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = .stationary
    let frame = panel.frame
    let layouts = panel.layoutCalls
    precondition(!visible(ptr(panel)))
    precondition(policy(ptr(panel), 1, 0, 1, 0) == 0)
    panel.shown = true
    precondition(visible(ptr(panel)))
    precondition(policy(ptr(panel), 1, 0, 1, 0) == 1, "ordinary close lost animation")
    precondition(policy(ptr(panel), 0, 0, 1, 0) == 0, "native cancellation became animated")
    precondition(policy(ptr(panel), 1, 1, 1, 0) == -1, "restarted an in-flight fade")
    precondition(policy(ptr(panel), 1, 1, 1, 1) == 0, "replacement did not finish old fade")
    precondition(policy(ptr(panel), 0, 0, 1, 1) == 1, "fresh replacement skipped animation")
    precondition(policy(ptr(panel), 1, 0, 0, 0) == -1, "completed session was closed twice")
    // Space, alpha and release-on-close changes must not cause cache rebinding,
    // forced layout, ordering, collection-behavior changes or delayed event replay.
    for detached in [false, true] {
        for alpha in [0.0, 0.5, 1.0] {
            for released in [false, true] {
                panel.detached = detached
                panel.alphaValue = alpha
                panel.isReleasedWhenClosed = released
                precondition(policy(ptr(panel), 1, 0, 1, 0) == 1)
                precondition(panel.frame == frame && panel.alphaValue == alpha)
                precondition(panel.collectionBehavior == .stationary && panel.isReleasedWhenClosed == released)
            }
        }
    }
    precondition(panel.frontCalls == 0 && panel.layoutCalls == layouts)
    panel.isReleasedWhenClosed = false
    panel.shown = false
    panel.close()
    print("OK  native window animation policy, replacement, session and Space isolation")
}

private final class WeakModel {
    weak var value: Model?
    init(_ value: Model?) { self.value = value }
}

@MainActor private func checkFreshContent() -> WeakModel {
    let environment = Model(), module = Model()
    var oldPosition: Model? = Model()
    let previous = WeakModel(oldPosition)
    var oldHost: NSHostingView<Root>? = NSHostingView(rootView: Root(environment: environment,
        position: oldPosition!, module: module, path: \Model.text, flag: false))
    var oldPanel: TestPanel? = makePanel()
    oldPanel!.isReleasedWhenClosed = false
    oldPanel!.contentView = oldHost
    oldPanel!.layoutIfNeeded()
    precondition(label(in: oldHost!) == "initialinitial:initial")
    let next = Model()
    next.text = "fresh"
    // Native allocation remains unpatched (also checked in bento.m against the
    // real executable). Each new host owns its own presentation @State.
    let host = NSHostingView(rootView: Root(environment: environment, position: next,
        module: module, path: \Model.text, flag: false))
    let panel = makePanel()
    panel.isReleasedWhenClosed = false
    panel.contentView = host
    panel.layoutIfNeeded()
    precondition(host !== oldHost && panel !== oldPanel)
    precondition(label(in: host) == "freshinitial:fresh", "previous presentation state leaked")
    precondition(host.rootView.position === next && host.rootView.module === module)
    precondition(host.rootView.environment === environment && host.rootView.path == \Model.text)
    oldPosition!.text = "stale-callback"
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    panel.layoutIfNeeded()
    precondition(label(in: host) == "freshinitial:fresh", "old callback changed new content")
    oldPanel!.contentView = nil
    oldPanel!.close()
    oldHost = nil
    oldPanel = nil
    oldPosition = nil
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    next.text = "ready"
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    panel.layoutIfNeeded()
    precondition(label(in: host) == "readyinitial:fresh")
    precondition(panel.frontCalls == 0 && !panel.isKeyWindow && !panel.ignoresMouseEvents)
    panel.contentView = NSView()
    precondition(policy(ptr(panel), 1, 0, 1, 0) == 0)
    panel.close()
    return previous
}

// AppKit can retain a closed window past native cleanup. Its hosting graph must
// stop observing shared models immediately, not when that window finally dies.
@MainActor private func checkClosedGraph() {
    let model = Model(), old = RenderProbe(), current = RenderProbe()
    let previous = makePanel(), next = makePanel()
    previous.isReleasedWhenClosed = false
    next.isReleasedWhenClosed = false
    autoreleasepool {
        previous.contentView = NSHostingView(rootView: ObservedRoot(model: model, probe: old))
        old.host = previous.contentView
        previous.layoutIfNeeded()
        next.contentView = NSHostingView(rootView: ObservedRoot(model: model, probe: current))
        current.host = next.contentView
        next.layoutIfNeeded()
    }
    previous.close()
    // Characterize the actual failure before exercising the cleanup boundary.
    let before = old.bodies
    for i in 1...4 {
        model.text = "before-cleanup-\(i)"
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    precondition(old.bodies > before && old.host != nil, "closed-host reproduction did not render")
    // Queue the same shared-model writes before cleanup, just as the native
    // appearance/navigation producers do. Do not cancel or filter these writes.
    for i in 1...8 {
        DispatchQueue.main.async { model.text = "queued-before-cleanup-\(i)" }
    }
    let close = CloseProbe(previous, model)
    autoreleasepool {
        cleanup(ptr(previous), { context in
            MainActor.assumeIsolated {
                let probe = Unmanaged<CloseProbe>.fromOpaque(context!).takeUnretainedValue()
                precondition(probe.window.contentView == nil,
                             "hosting graph remained attached at native window close")
                probe.window.close()
                // Native visibility-assertion deinit publishes hidden synchronously
                // after modal-window close. It must not reach the retired graph.
                probe.model.text = "synchronous-close-reset"
                probe.called = true
            }
        }, ptr(close))
    }
    precondition(close.called, "native close continuation was skipped")
    let retired = old.bodies, active = current.bodies
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    for _ in 1...4 {
        model.text = "identical-published-value"
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    precondition(old.bodies == retired, "closed hosting graph still renders queued updates")
    precondition(old.host == nil, "closed hosting graph was retained with its window")
    precondition(current.bodies > active && current.host != nil, "cleanup detached the new presentation")
    precondition(previous.frontCalls == 0 && next.frontCalls == 0)
    detach(nil)
    autoreleasepool { detach(ptr(previous)); detach(ptr(next)) }
    next.close()
    print("OK  closed hosting graph stops observing while the next presentation remains live")
}

@_silgen_name("gg_test_bento_session") private func nativeSession(_ module: Pointer) -> Pointer
private final class NativeModuleFixture {
    let transitionCoordinator: Model
    init(_ model: Model) { transitionCoordinator = model }
}
@MainActor private func session(_ owner: Pointer) -> Pointer {
    let model = Unmanaged<Model>.fromOpaque(owner).takeUnretainedValue()
    let module = NativeModuleFixture(model)
    return withExtendedLifetime(module) { nativeSession(ptr(module)) }
}
@_silgen_name("gg_test_bento_end") private func end(_ menu: Pointer)
@_silgen_name("gg_test_bento_release") private func release(_ menu: Pointer)
@_silgen_name("gg_test_bento_enqueue") private func enqueue(_ owner: Pointer,
    _ invoke: @convention(c) (Pointer) -> Void, _ context: Pointer)
private final class AppearanceWrite {
    let model: Model
    let text: String
    var count = 0
    init(_ model: Model, _ text: String) { self.model = model; self.text = text }
}
@MainActor private func schedule(_ model: Model, _ write: AppearanceWrite) {
    enqueue(ptr(model), { context in
        MainActor.assumeIsolated {
            let write = Unmanaged<AppearanceWrite>.fromOpaque(context).takeUnretainedValue()
            write.count += 1
            write.model.text = write.text
        }
    }, ptr(write))
}

// Removing the production enqueue guard lets an old menu's native animation
// overwrite the shared model after a newer menu has taken ownership.
@MainActor private func checkAppearanceOwnership() {
    let model = Model(), probe = RenderProbe(), panel = makePanel()
    panel.isReleasedWhenClosed = false
    panel.contentView = NSHostingView(rootView: ObservedRoot(model: model, probe: probe))
    panel.layoutIfNeeded()
    let old = session(ptr(model))
    let stale = AppearanceWrite(model, "old-collapsed")
    for _ in 0..<8 { schedule(model, stale) }
    end(old)
    let current = session(ptr(model))
    let position = NativePositionFixture()
    position.windowNumber = -1 // Native readiness tests nonzero, not positivity.
    bindPosition(current, ptr(position))
    let live = AppearanceWrite(model, "current-collapsed")
    // The stale callbacks were already enqueued. Rebinding must not make them
    // consult the new menu and revive them; each callback owns its old session.
    for _ in 0..<8 { schedule(model, live) }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    precondition(stale.count == 0, "dismissed appearance wrote into the new hosting graph")
    precondition(live.count == 8, "live native appearance callbacks were coalesced")
    precondition(model.text == "current-collapsed")
    end(current)
    release(old)
    release(current)
    // A deallocated menu must not be retained by the binding or by queued work.
    autoreleasepool {
        let abandoned = session(ptr(model))
        schedule(model, stale)
        release(abandoned)
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    precondition(stale.count == 0, "queued appearance retained a dead session")
    // A closed graph may be evaluated again before it is retired. Its dead weak
    // menu must not be mistaken for a producer that was never bound at all.
    schedule(model, stale)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    precondition(stale.count == 0, "dead producer fell back to unguarded native work")
    // Producers outside these menu sessions retain their native behavior.
    let other = Model()
    schedule(other, live)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    precondition(live.count == 9, "unbound appearance callback was suppressed")
    let weakOwner = WeakModel(nil)
    autoreleasepool {
        let transient = Model()
        weakOwner.value = transient
        let menu = session(ptr(transient))
        release(menu)
    }
    precondition(weakOwner.value == nil, "appearance binding retained its shared coordinator")
    withExtendedLifetime((stale, live, position)) {}
    precondition(panel.frontCalls == 0 && !panel.isVisible && !panel.isKeyWindow)
    detach(ptr(panel))
    panel.close()
    print("OK  appearance callbacks keep their original session and leave live work unfiltered")
}

@_silgen_name("gg_test_bento_position") private func bindPosition(_ menu: Pointer, _ position: Pointer)
private final class NativePositionFixture: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    var windowNumber = 0 {
        willSet { if newValue != windowNumber { objectWillChange.send() } }
    }
}
private struct WindowContextKey: EnvironmentKey { static let defaultValue = 0 }
private extension EnvironmentValues {
    var testWindowNumber: Int {
        get { self[WindowContextKey.self] }
        set { self[WindowContextKey.self] = newValue }
    }
}
private final class ContextProbe {
    var produced: [Int] = []
}
private struct ContextContent: View {
    @Environment(\.testWindowNumber) var number
    @ObservedObject var model: Model
    let before: AppearanceWrite
    let ready: AppearanceWrite
    let probe: ContextProbe
    var body: some View {
        if model.text == "initial" {
            probe.produced.append(number)
            schedule(model, number == 0 ? before : ready)
        }
        return Text(model.text).opacity(model.text == "initial" ? 0 : 1)
            .frame(width: 320, height: 240)
    }
}
private struct ContextRoot: View {
    @ObservedObject var position: NativePositionFixture
    let content: ContextContent
    var body: some View {
        content.environment(\.testWindowNumber, position.windowNumber)
    }
}

// Native 26 constructs/constraints the host before MenuPositionCoordinator.window
// publishes its windowNumber. Work produced with the default context must not
// start another opening animation after the real context has taken over.
@MainActor private func checkInitialWindowContext() {
    let model = Model(), position = NativePositionFixture(), probe = ContextProbe()
    let before = AppearanceWrite(model, "collapsed"), ready = AppearanceWrite(model, "collapsed")
    let menu = session(ptr(model))
    let panel = makePanel()
    panel.isReleasedWhenClosed = false
    bindPosition(menu, ptr(position))
    let host = NSHostingView(rootView: ContextRoot(position: position,
        content: ContextContent(model: model, before: before, ready: ready, probe: probe)))
    panel.contentView = host
    panel.updateConstraintsIfNeeded()
    precondition(probe.produced == [0], "off-window native initialization was not reproduced")
    var notifications = 0
    let subscription = position.objectWillChange.sink { notifications += 1 }
    position.windowNumber = panel.windowNumber
    panel.layoutIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    withExtendedLifetime(subscription) { precondition(notifications == 1) }
    precondition(probe.produced == [0, panel.windowNumber], "unexpected window context invalidation")
    precondition(before.count == 0, "off-window appearance started a redundant opening animation")
    precondition(ready.count == 1 && model.text == "collapsed", "ready appearance did not reveal the content")
    precondition(panel.frame.size == CGSize(width: 320, height: 240))
    precondition(!panel.isVisible && !panel.isKeyWindow && panel.frontCalls == 0)
    end(menu)
    release(menu)
    detach(ptr(panel))
    panel.close()
    withExtendedLifetime((position, before, ready)) {}
    print("OK  initial window context defers appearance until the native hosting graph is ready")
}

@main struct WindowTest {
    @MainActor static func main() {
        _ = NSApplication.shared
        autoreleasepool { checkWindowPolicy() }
        autoreleasepool { checkAppearanceOwnership() }
        autoreleasepool { checkInitialWindowContext() }
        autoreleasepool { checkClosedGraph() }
        let previous = autoreleasepool { checkFreshContent() }
        precondition(previous.value == nil, "dismissed presentation retained")
        print("OK  fresh hosting state, asynchronous data and old-position lifetime")
    }
}
