// Isolated AppKit animation test. Compile with Sources/*.swift and -parse-as-library.
// No player, screen capture or input injection. The panel is nonactivating and outside the desktop.
import AppKit
import SwiftUI

private struct Controls: View {
    @ObservedObject var model: NowPlayingModel
    let reduced: Bool

    var body: some View {
        HStack {
            ForEach([NowPlayingCommand.previousTrack, .nextTrack], id: \.self) { button in
                let action = model.transportAction(button)
                SkipGlyph(reduceMotion: reduced, backward: button == .previousTrack,
                          seconds: model.skipIntervals[action]!, taps: model.skipCount[action, default: 0],
                          box: NowPlayingMetrics.sideControlBox)
            }
        }
    }
}

@main enum SkipMotionTests {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let model = NowPlayingModel()
        model.update(.init(isPlaying: true, skipIntervals: [.skipBackward: 15, .skipForward: 30]))
        let size = CGSize(width: NowPlayingMetrics.expandedWidth, height: NowPlayingMetrics.expandedHeight)
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: -24000, y: -24000), size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        func rotation(_ layer: CALayer) -> Double {
            let value = (layer.presentation() ?? layer).transform.m12
            if abs(value) > 0.03 { return value }
            for child in layer.sublayers ?? [] {
                let sample = rotation(child)
                if sample != 0 { return sample }
            }
            return 0
        }
        var failed = false
        for reduced in [false, true] {
            let view = hosted(Controls(model: model, reduced: reduced), size: size)
            panel.contentView = view
            panel.orderFrontRegardless()
            spin(0.2)
            guard let layer = view.layer else { fatalError("Missing hosting layer") }
            for button in [NowPlayingCommand.previousTrack, .nextTrack, .nextTrack] {
                model.press(button)
                spin(0.05)
                _ = model.release()
                var sample = 0.0
                let start = ProcessInfo.processInfo.systemUptime
                while ProcessInfo.processInfo.systemUptime - start < 0.15 {
                    spin(1.0 / 120)
                    let value = rotation(layer)
                    if abs(value) > abs(sample) { sample = value }
                }
                spin(1.05)
                let directionOK = reduced ? sample == 0 : (button == .previousTrack ? sample < 0 : sample > 0)
                let ok = directionOK && rotation(layer) == 0
                print("\(ok ? "OK" : "FAIL") skip.\(button) reduced=\(reduced) rotation=\(sample)")
                if !ok { failed = true }
            }
        }
        panel.orderOut(nil)
        exit(failed ? 1 : 0)
    }
}
