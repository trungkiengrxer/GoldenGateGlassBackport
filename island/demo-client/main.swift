// Demo client for the Island Activity API: accessory app showing an animated 16-bar waveform in compact,
// 3 animated bars in minimal, and an interactive SwiftUI expanded card with a real Button counter.
// Flags: --lockscreen (enable showsOnLockScreen + allowsLockScreenExpansion), --auto-expand (start expanded).
import AppKit
import SwiftUI

@MainActor private final class DemoState: ObservableObject {
    @Published var count = 0
    @Published var hovering = false
}

private struct DemoWaveform: View {
    let bars: Int
    let barWidth: CGFloat
    let spacing: CGFloat
    let maxHeight: CGFloat

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: spacing) {
                ForEach(0..<bars, id: \.self) { i in
                    let wave = abs(sin(t * 4.0 + Double(i) * 0.45))
                    Capsule()
                        .fill(Color(.sRGB, red: 1.0, green: 0.35, blue: 0.35))
                        .frame(width: barWidth, height: max(barWidth, maxHeight * (0.2 + 0.8 * wave)))
                }
            }
            .frame(height: maxHeight)
        }
    }
}

private struct DemoElapsed: View {
    let startDate: Date

    var body: some View {
        TimelineView(.periodic(from: startDate, by: 1)) { ctx in
            let s = max(0, Int(ctx.date.timeIntervalSince(startDate)))
            Text(String(format: "%d:%02d", s / 60, s % 60))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(.sRGB, red: 1.0, green: 0.35, blue: 0.35))
                .lineLimit(1)
                .fixedSize()
        }
    }
}

private struct DemoExpanded: View {
    let startDate: Date
    let lockScreenMode: Bool
    @ObservedObject var state: DemoState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(lockScreenMode ? "Lock Screen Demo" : "Island Activity Demo")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                DemoElapsed(startDate: startDate)
            }
            DemoWaveform(bars: 16, barWidth: 4, spacing: 3, maxHeight: 24)
            HStack {
                Text("Count: \(state.count)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(state.hovering ? Color.yellow : Color.white)
                Spacer()
                Button("Tap +1") {
                    state.count += 1
                    print("button:", state.count)
                    fflush(stdout)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(width: 260, height: 108)
    }
}

MainActor.assumeIsolated {
    let args = Set(CommandLine.arguments.dropFirst())
    let lockScreen = args.contains("--lockscreen")
    let autoExpand = args.contains("--auto-expand")

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    let available = IslandActivityKit.isAvailable
    print("isAvailable:", available)
    if let m = IslandActivityKit.hostMetrics {
        print("metrics:", m)
    }
    fflush(stdout)

    let startDate = Date()
    let state = DemoState()
    let activity = IslandActivity(
        kind: lockScreen ? "demoLock" : "demo",
        priority: lockScreen ? .high : .standard,
        showsOnLockScreen: lockScreen,
        allowsLockScreenExpansion: lockScreen,
        preferredMode: autoExpand ? .expanded : .compact,
        compactLeading: {
            DemoWaveform(bars: 16, barWidth: 1.5, spacing: 1.2, maxHeight: 18)
                .padding(.leading, 4)
        },
        compactTrailing: {
            DemoElapsed(startDate: startDate)
                .padding(.trailing, 4)
        },
        minimal: {
            DemoWaveform(bars: 3, barWidth: 2, spacing: 2, maxHeight: 15)
                .frame(width: 24, height: 15)
        },
        expanded: {
            DemoExpanded(startDate: startDate, lockScreenMode: lockScreen, state: state)
        }
    )
    activity.onModeChange = { mode in
        print("mode:", mode.rawValue)
        fflush(stdout)
    }
    activity.onHover = { hovering in
        state.hovering = hovering
        print("hover:", hovering)
        fflush(stdout)
    }
    activity.onTap = { variant, point in
        print("tap:", variant.rawValue, String(format: "(%.1f, %.1f)", point.x, point.y))
        fflush(stdout)
    }

    let started = activity.start()
    print("start:", started)
    fflush(stdout)

    DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
        MainActor.assumeIsolated {
            activity.end()
            app.terminate(nil)
        }
    }

    app.run()
}
