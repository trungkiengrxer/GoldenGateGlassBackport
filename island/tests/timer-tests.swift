// Window-free unit tests for Timer (ClockAngel 27.3 layout, formatting, ring progress, MTTimer mapping,
// multi-timer selection, expanded hit-testing, and ActivityRegistry ranking with Now Playing).
import AppKit
import CoreGraphics
import Foundation
import SwiftUI

@main
struct TimerTests {
    static var passed = 0
    static var failed = 0

    static func check(_ ok: Bool, _ msg: String, file: StaticString = #file, line: UInt = #line) {
        if ok { passed += 1 } else { failed += 1; fputs("FAIL \(file):\(line): \(msg)\n", stderr) }
    }

    static func approx(_ a: Double, _ b: Double, tol: Double = 1e-4, _ msg: String, file: StaticString = #file, line: UInt = #line) {
        check(abs(a - b) <= tol, "\(msg): got \(a), expected \(b)", file: file, line: line)
    }

    static func main() {
        testFormatting()
        testProgress()
        testMTTimerMapping()
        testMultiTimerSelection()
        testExpandedMetricsAndHitTesting()
        testRankingWithNowPlaying()
        MainActor.assumeIsolated {
            testFiringRendering()
            testFiringObstruction()
        }

        print("timer-tests: \(passed) OK, \(failed) FAIL")
        if failed > 0 { exit(1) }
    }

    // 1. Countdown string formatting (Clock.app 26.6 _round 0x100025cc2 + ClockAngel 27.3 fcvtau/frinta 0x100001f98)
    static func testFormatting() {
        check(TimerMetrics.formatCountdown(0) == "0:00", "zero seconds -> 0:00")
        check(TimerMetrics.formatCountdown(-5) == "0:00", "negative seconds clamped -> 0:00")
        check(TimerMetrics.formatCountdown(0.1) == "0:00", "0.1s running rounds to 0:00")
        check(TimerMetrics.formatCountdown(0.49) == "0:00", "0.49s running rounds to 0:00")
        check(TimerMetrics.formatCountdown(0.5) == "0:01", "0.5s ties away from zero -> 0:01")
        check(TimerMetrics.formatCountdown(0.1, paused: true) == "0:01", "0.1s paused clamps >= 1s (Clock.app 0x100025cc7)")
        check(TimerMetrics.formatCountdown(0.0, paused: true) == "0:00", "0.0s paused -> 0:00")
        check(TimerMetrics.formatCountdown(4.49) == "0:04", "4.49s rounds to 0:04")
        check(TimerMetrics.formatCountdown(4.5) == "0:05", "4.5s rounds to 0:05")
        check(TimerMetrics.formatCountdown(59.0) == "0:59", "59s -> 0:59")
        check(TimerMetrics.formatCountdown(60.0) == "1:00", "60s -> 1:00")
        check(TimerMetrics.formatCountdown(299.4) == "4:59", "299.4s rounds to 4:59")
        check(TimerMetrics.formatCountdown(299.5) == "5:00", "299.5s rounds to 5:00")
        check(TimerMetrics.formatCountdown(3599.0) == "59:59", "3599s -> 59:59")
        check(TimerMetrics.formatCountdown(3599.5) == "1:00:00", "3599.5s rounds to 1:00:00")
        check(TimerMetrics.formatCountdown(3600.0) == "1:00:00", "3600s -> 1:00:00")
        check(TimerMetrics.formatCountdown(3725.4) == "1:02:05", "3725.4s rounds to 1:02:05")
        check(TimerMetrics.formatCountdown(12.0, firing: true) == "0:00", "firing always formats 0:00")
        check(TimerMetrics.compactTrailingFontSize(hasHours: false) == 13, "compact trailing <1h is 13pt")
        check(TimerMetrics.compactTrailingFontSize(hasHours: true) == 12, "compact trailing >=1h is 12pt")
        approx(TimerMetrics.tickInterval, 0.05, "tick interval 0.05s matches ClockAngel 0x100058f60")

        final class EmptyDefaults: UserDefaults {
            override func bool(forKey _: String) -> Bool { false }
        }
        check(!TimerMetrics.numericTransitionEnabled(EmptyDefaults()), "numeric transition disabled when unset")

        let suiteName = "gg.test.timer.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // A suite inherits NSGlobalDomain, including a user's existing preference when set.
        let globalDefault = UserDefaults.standard.bool(forKey: TimerMetrics.numericTransitionKey)
        check(TimerMetrics.numericTransitionEnabled(defaults) == globalDefault, "numeric transition inherits global default")
        defaults.set(true, forKey: TimerMetrics.numericTransitionKey)
        check(TimerMetrics.numericTransitionEnabled(defaults), "numeric transition can be enabled via UserDefaults")
        defaults.set(false, forKey: TimerMetrics.numericTransitionKey)
        check(!TimerMetrics.numericTransitionEnabled(defaults), "numeric transition can be disabled again via UserDefaults")
    }

    // 2. Ring countdown progress fraction (0..1 clamped, running/paused/firing)
    static func testProgress() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        let running = TimerSnapshot(id: "t1", title: "Timer", duration: 60, remaining: 60,
                                    fireDate: now.addingTimeInterval(30), phase: .running)
        approx(running.remainingTime(at: now), 30.0, "running remaining uses fireDate")
        approx(running.progress(at: now), 0.5, "running half progress")

        let past = TimerSnapshot(id: "t2", title: "Timer", duration: 60, remaining: 60,
                                 fireDate: now.addingTimeInterval(-5), phase: .running)
        approx(past.remainingTime(at: now), 0.0, "past fireDate clamps to 0")
        approx(past.progress(at: now), 0.0, "past fireDate progress clamps to 0")

        let over = TimerSnapshot(id: "t3", title: "Timer", duration: 60, remaining: 90,
                                 fireDate: now.addingTimeInterval(90), phase: .running)
        approx(over.progress(at: now), 1.0, "remaining > duration clamps progress to 1")

        let paused = TimerSnapshot(id: "t4", title: "Timer", duration: 100, remaining: 25,
                                   fireDate: nil, phase: .paused)
        approx(paused.remainingTime(at: now.addingTimeInterval(50)), 25.0, "paused remaining does not drift")
        approx(paused.progress(at: now), 0.25, "paused progress = 0.25")

        let firing = TimerSnapshot(id: "t5", title: "Timer", duration: 60, remaining: 0,
                                   fireDate: nil, phase: .firing)
        approx(firing.remainingTime(at: now), 0.0, "firing remaining = 0")
        approx(firing.progress(at: now), 0.0, "firing progress = 0")

        let zeroDur = TimerSnapshot(id: "t6", title: "Timer", duration: 0, remaining: 0,
                                    fireDate: nil, phase: .paused)
        approx(zeroDur.progress(at: now), 0.0, "zero duration avoids NaN")
    }

    // 3. MTTimer raw state -> TimerSnapshot mapping (26.6 MTTimerState: 1=Stopped, 2=Paused, 3=Running)
    static func testMTTimerMapping() {
        let fire = Date(timeIntervalSinceReferenceDate: 2000)
        let stopped = TimerStateMapper.map(id: "s1", state: 1, duration: 60, remaining: 60,
                                           fireDate: nil, isFiring: false, title: nil, hasDefaultTitle: true)
        check(stopped == nil, "stopped timer (state=1) maps to nil")

        let unknown = TimerStateMapper.map(id: "u1", state: 0, duration: 60, remaining: 60,
                                           fireDate: nil, isFiring: false, title: nil, hasDefaultTitle: true)
        check(unknown == nil, "unknown timer (state=0) maps to nil")

        let running = TimerStateMapper.map(id: "r1", state: 3, duration: 300, remaining: 250,
                                           fireDate: fire, isFiring: false, title: "CURRENT_TIMER", hasDefaultTitle: true)
        check(running?.phase == .running, "state=3 -> .running")
        check(running?.title == "Timer", "hasDefaultTitle=true normalizes to Timer")

        let custom = TimerStateMapper.map(id: "p1", state: 2, duration: 600, remaining: 120,
                                          fireDate: nil, isFiring: false, title: "Pasta", hasDefaultTitle: false)
        check(custom?.phase == .paused, "state=2 -> .paused")
        check(custom?.title == "Pasta", "custom title preserved")

        let firing = TimerStateMapper.map(id: "f1", state: 1, duration: 10, remaining: 0,
                                          fireDate: nil, isFiring: true, title: "", hasDefaultTitle: false)
        check(firing?.phase == .firing, "isFiring=true overrides stopped state")
        check(firing?.title == "Timer", "empty title falls back to Timer")
    }

    // 4. Multi-timer selection: firing > soonest running > smallest paused
    static func testMultiTimerSelection() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        let pLong = TimerSnapshot(id: "pLong", title: "Tea", duration: 300, remaining: 200, fireDate: nil, phase: .paused)
        let pShort = TimerSnapshot(id: "pShort", title: "Egg", duration: 180, remaining: 50, fireDate: nil, phase: .paused)
        let rLong = TimerSnapshot(id: "rLong", title: "Cake", duration: 600, remaining: 500, fireDate: now.addingTimeInterval(500), phase: .running)
        let rSoon = TimerSnapshot(id: "rSoon", title: "Pasta", duration: 300, remaining: 90, fireDate: now.addingTimeInterval(90), phase: .running)
        let firing = TimerSnapshot(id: "fire", title: "Done", duration: 60, remaining: 0, fireDate: nil, phase: .firing)

        check(TimerSelection.active(from: [], now: now) == nil, "empty list -> nil")
        check(TimerSelection.active(from: [pLong, pShort], now: now)?.id == "pShort", "paused picks smallest remaining")
        check(TimerSelection.active(from: [pShort, rLong, rSoon], now: now)?.id == "rSoon", "running beats paused and picks soonest")
        check(TimerSelection.active(from: [rSoon, firing, pShort], now: now)?.id == "fire", "firing beats running and paused")
    }

    // 5. ClockAngel 27.3 metrics, font tier selection, and expanded button hit-testing
    static func testExpandedMetricsAndHitTesting() {
        check(TimerMetrics.expandedSize == CGSize(width: 260, height: 63), "expanded size 260x63 [V 7b]")
        check(TimerMetrics.buttonSize == 38, "button diameter 38pt [V 0x1000320a4]")
        check(TimerMetrics.buttonSpacing == 8, "button spacing 8pt [V 0x10003c4e8]")
        check(TimerMetrics.expandedHorizontalPadding == 11, "horizontal padding 11pt [V 0x10003befc]")
        check(TimerMetrics.ringSize == 18 && TimerMetrics.ringStrokeWidth == 2 && TimerMetrics.ringArmLength == 4 && TimerMetrics.ringPauseIconSize == 9,
              "TimerAnimationMetrics (18, 2, 4, 9) [V 0x10002e714]")
        approx(TimerMetrics.accentBackgroundOpacity, 0.30, "accent bg opacity 0.30 [V 0x100031f2c]")
        approx(TimerMetrics.whiteBackgroundGray, 0.22, "white bg gray 0.22 [V 0x100031f74]")
        approx(TimerMetrics.pausedTextOpacity, 0.50, "paused text opacity 0.50 [V 0x100059c60]")

        // Font ladder: "Timer" + "4:59" in 260x63 picks 38pt digits + 17pt label (matches 7b 27.6pt cap height)
        let tierShort = TimerMetrics.selectExpandedTier(timeString: "4:59", label: "Timer")
        check(tierShort.digits == 38 && tierShort.label == 17, "M:SS + Timer picks (38, 17), got \(tierShort)")
        // Long H:MM:SS + long custom label steps down cleanly
        let tierLong = TimerMetrics.selectExpandedTier(timeString: "12:34:56", label: "Sourdough Bread")
        check(tierLong.digits <= 24, "long H:MM:SS + long title steps down, got \(tierLong)")

        // Hit-testing in 260x63 (top-left origin):
        // Primary button: x=11..49, y=12.5..50.5; Secondary button: x=57..95, y=12.5..50.5
        let pCenter = CGPoint(x: 30, y: 31.5)
        let sCenter = CGPoint(x: 76, y: 31.5)
        let outside = CGPoint(x: 180, y: 31.5)
        let gapPoint = CGPoint(x: 53, y: 31.5)

        check(TimerMetrics.buttonAction(at: pCenter, phase: .running) == .pause, "primary running -> pause")
        check(TimerMetrics.buttonAction(at: sCenter, phase: .running) == .cancel, "secondary running -> cancel")
        check(TimerMetrics.buttonAction(at: pCenter, phase: .paused) == .resume, "primary paused -> resume")
        check(TimerMetrics.buttonAction(at: sCenter, phase: .paused) == .cancel, "secondary paused -> cancel")
        // Apple Developer 111467, 80 s: label leading, Repeat and Dismiss trailing.
        check(TimerMetrics.buttonAction(at: CGPoint(x: 184, y: 31.5), phase: .firing) == .repeatTimer, "primary firing -> repeatTimer")
        check(TimerMetrics.buttonAction(at: CGPoint(x: 230, y: 31.5), phase: .firing) == .dismiss, "secondary firing -> dismiss")
        check(TimerMetrics.buttonAction(at: pCenter, phase: .firing) == nil &&
              TimerMetrics.buttonAction(at: sCenter, phase: .firing) == nil, "firing label is not actionable")
        check(TimerMetrics.buttonAction(at: sCenter, phase: .firing, rtl: true) == .repeatTimer, "RTL firing mirrors repeat")
        check(TimerMetrics.buttonAction(at: pCenter, phase: .firing, rtl: true) == .dismiss, "RTL firing mirrors dismiss")
        check(TimerMetrics.buttonAction(at: outside, phase: .running) == nil, "outside buttons -> nil (collapse)")
        check(TimerMetrics.buttonAction(at: gapPoint, phase: .running) == nil, "8pt gap between buttons -> nil")
    }

    @MainActor static func testFiringObstruction() {
        var geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 520, height: 160), scale: 2)
        geometry.privacyIndicatorDiameter = 7
        let registry = ActivityRegistry { HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45,
            minimalHeight: 34, expandedMaxWidth: 408, sensorWidth: 59) }
        let client = TimerActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        client.setDebugTimer(duration: 60, remaining: 0, phase: .firing)
        let first = registry.activities[0]
        let initial = first.interactiveRects[.expanded]![0]
        let down = CGPoint(x: initial.midX, y: initial.midY)
        check(client.handlePointer(at: down, phase: .began), "firing press starts on Repeat")
        client.updateExpandedGeometry(geometry)
        let size = client.view(for: .expanded)!.frame.size
        check(!client.handlePointer(at: down, phase: .ended), "moving controls invalidates the old press")
        check(size.width == 276, "dot widens Timer without resizing buttons")
        let mask = geometry.clientObstruction.offsetBy(dx: size.width / 2, dy: 0)
        let buttons = registry.activities[0].interactiveRects[.expanded]!
        check(buttons.allSatisfy { !$0.intersects(mask) }, "firing buttons clear camera and privacy dot")
        check(registry.activities[0].id == first.id && registry.activities[0].surfaces[.expanded]?.width == size.width,
              "updated firing size retains identity and matches published surface")
    }

    @MainActor static func testFiringRendering() {
        let snapshot = TimerSnapshot(id: "sample", title: "Ready!", duration: 60, remaining: 0, fireDate: nil, phase: .firing)
        let model = TimerViewModel(snapshot: snapshot, now: Date())
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let rtl = direction == .rightToLeft
            let renderer = ImageRenderer(content: TimerExpandedView(model: model)
                .environment(\.layoutDirection, direction).background(Color.black))
            renderer.scale = 1
            guard let image = renderer.cgImage, image.width == 260, image.height == 63 else {
                check(false, "firing surface must render at 260x63")
                continue
            }
            let bitmap = NSBitmapImageRep(cgImage: image)
            // The 21 pt firing title must not reuse the smaller running caption or occupy the leading padding.
            let titleInk = (0..<150).filter { x in
                (15..<48).contains { y in
                    (bitmap.colorAt(x: rtl ? 259 - x : x, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.3
                }
            }
            check((titleInk.first ?? 0) >= 16 && (titleInk.last ?? 0) >= 73,
                  "firing title has 11+5 leading inset and full-size type, rtl=\(rtl)")
            // Sample the button fills away from both glyphs and the title baseline.
            let repeatColor = bitmap.colorAt(x: rtl ? 76 : 184, y: 18)?.usingColorSpace(.sRGB)
            let dismissColor = bitmap.colorAt(x: rtl ? 30 : 230, y: 18)?.usingColorSpace(.sRGB)
            check((repeatColor?.redComponent ?? 0) > 0.2 && (repeatColor?.blueComponent ?? 1) < 0.1,
                  "rendered repeat fill aligns with hit frame, rtl=\(rtl)")
            check((dismissColor?.blueComponent ?? 0) > 0.15, "rendered dismiss fill aligns with hit frame, rtl=\(rtl)")
            if let path = ProcessInfo.processInfo.environment["GG_TIMER_RENDER_DIR"] {
                let file = URL(fileURLWithPath: path).appendingPathComponent(rtl ? "timer-rtl.png" : "timer-ltr.png")
                try? bitmap.representation(using: .png, properties: [:])?.write(to: file)
            }
        }
    }

    // 6. Ranking & split/swallow behavior with Now Playing (RE-27-BEHAVIOR 22.25)
    static func testRankingWithNowPlaying() {
        let timerEl = PassiveElement.client("1/timer-1")
        let elements: [PassiveElement] = [timerEl, .nowPlaying]
        let incomingMusic = orderedPassiveElements(airDrop: false, media: [], highClients: [],
                                                   standardClients: ["1/timer-1"], hasNowPlaying: true,
                                                   clientOrder: ["1/timer-1": 0], playbackOrder: 1)
        check(incomingMusic == [.nowPlaying, timerEl], "ProLED 700.500s: newly arrived playback leads existing passive timer")
        let incomingTimer = orderedPassiveElements(airDrop: false, media: [], highClients: [],
                                                   standardClients: ["1/timer-1"], hasNowPlaying: true,
                                                   clientOrder: ["1/timer-1": 1], playbackOrder: 0)
        check(incomingTimer == [timerEl, .nowPlaying], "timer arriving after playback wins the passive tie")
        // Beside Now Playing expanded, Timer is swallowed (adjunctBesideExpanded == false)
        check(adjunctBesideExpanded(expanded: .nowPlaying, elements: elements) == nil,
              "Timer swallowed beside Now Playing expanded (RE 22.25)")
        // Beside Timer expanded, Now Playing is swallowed too
        check(adjunctBesideExpanded(expanded: timerEl, elements: elements) == nil,
              "Now Playing swallowed beside Timer expanded")
        // When both compact (not expanded), splitPair puts both in split pill (mitosis!)
        let pair = splitPair(elements, hasMinimal: { _ in true })
        check(pair?.0 == timerEl && pair?.1 == .nowPlaying, "Timer + Now Playing form split pair")
    }
}
