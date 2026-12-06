# Island (M1)

A standalone test app and ControlCenter bridge that show the macOS 27.3 Dynamic Island (MenuBarAgent `CenterHUD`) on Intel macOS 26.5 to 26.x (< 27), with the 27.3 geometry, corner curve and springs. The standalone app uses one non-activating panel at the top center of the main screen, above the menu bar and below menus.

Each feature checks its named classes, method encodings, symbols, constants, resources or Swift layout before use. A failed check disables only that feature and preserves its existing fallback. Feature status is appended to `~/Library/Logs/GoldenGate/ggisland.log` (or under `GG_HOME`) as `<date> [<pid>] feature <name>=on|off (<reason>)`, with `checks passed` when on. Existing diagnostic logs remain available. Global kill-switch and preactivation exits omit feature rows.

The ten builds 25F71, 25F80, 25F84, 25G72, 25G76, 25G83, 25G229, 25G241, 25G332 and 25G342 have retained-image offline coverage; runtime API checks run on 26.6 (25G72). Other builds have static verification only. Dynamic CALayer property decoding, private lock-notification producers and daemon authorization are not established by offline checks.

| File | Role |
|---|---|
| `Sources/Metrics.swift` | 27.3 constants and pure geometry: sensor region (59 x 34 pt, 7 pt from the top), compact/minimal/expanded layouts, expanded type selection, shadows, hover scale/lean, key line, springs, the case 3 corner curve (mitosis gap) and the island path (circular corners) |
| `Sources/Island.swift` | `FluidSpring` (exact damped-oscillator solution), `IslandAnimator` (springs per shape value), `IslandPanel` (CAShapeLayer drawing, display link paused when idle, content crossfade with blur) |
| `demo/main.swift` | `IslandDemo shots` and `IslandDemo live` |
| `Bridge/OSDBridge.m` | `GGIsland.dylib`: checks all 23 `SystemBannerService` OSD encodings before installing hooks, reports each call to `gg_island_osd_sink` (default `os_log`, subsystem `com.goldengate.island`) and forwards it unchanged; independently checks window ordering and Focus observation. Kill switch: `defaults write com.goldengate.island disable -bool YES`. The island hides when idle; keep the idle pill with `defaults write -g GGIsland.showWhenIdle -bool YES` |
| `tools/cc-once.sh` | loads `GGIsland.dylib` into ControlCenter for one launch (`sudo launchctl debug`, then restart); `cc-once.sh restore` restarts it without the bridge. Nothing is installed |
| `tests/tests.swift`, `tests/run-tests.sh` | window-free tests |
| `Sources/ActivityWire.swift`, `ActivityRegistry.swift`, `ActivityServer.swift`, `LayerHostView.swift` | Island Activity API host side (CFMessagePort server, surface clamp, CALayerHost views) |
| `Sources/TimerActivity.swift` | Clock Timer Live Activity (27.3 `ClockAngel` layout/metrics, checked `MobileTimer` `MTTimerManager` observer, in-process `ActivityRegistry` client; enable rolling digit transition with `defaults write -g GGIsland.timerNumericTransition -bool YES`) |
| `Sources/AlarmActivity.swift` | Checked MobileTimer Alarm observer, distinct firing/snoozed state, occurrence-validated snooze/dismiss actions and local ClockAngel surfaces |
| `Sources/StopwatchActivity.swift` | Clock Stopwatch Live Activity (27.3 `ClockAngel` layout/metrics/`StopwatchShape`, checked `MobileTimer` `MTStopwatchManager` observer/actions across 10 retained 26.x builds, Alarm > Timer > Stopwatch slot arbitration, fail-closed lock screen) |
| `Sources/FaceTimeActivity.swift` | Checked TelephonyUtilities call observer and local InCallService surfaces; limited reconstructed expanded call card, separate from the generic AV panel |
| `Sources/Focus.swift`, `FocusControls.swift` | Compact/expanded Focus content, installed system localization resources, checked native actions and release-matched controls |
| `Sources/LockScreen.swift` | Lock screen support (27.3 `LockScreenStateObserver` state machine, lock-screen interaction/security policy, checked SkyLight space level 400 delegation) |
| `ClientKit/` | client library (`IslandActivityKit`, `IslandActivity`) apps compile to publish Live Activities |
| `demo-client/main.swift` | `IslandClientDemo.app`, standalone client activity demo |
| `build.sh` | builds `build/GGIsland.dylib`, `build/IslandDemo.app` and `build/IslandClientDemo.app` |

## Build and test

```bash
island/tests/run-tests.sh
```

The standalone `python3 island/tests/multi-build-offline-test.py` checks actual extracted images and resources for every retained build. It prints `SKIP` and exits 0 when `apple-bin/` is absent, including CI.

```bash
island/build.sh
```

Window modes (they show the panel at the top of the screen but never activate the app):

```bash
island/build/IslandDemo.app/Contents/MacOS/IslandDemo shots
```

```bash
island/build/IslandDemo.app/Contents/MacOS/IslandDemo live
```

`shots` captures every state to `build/shots/island-<state>.png` and checks the opaque area against the computed shape. `live` cycles the states every 3 s for 90 s; click the island to expand or collapse it. `ISLAND_BUILD=<dir>` selects another build directory.


## Clock Alarm, FaceTime and HUD integration

Clock Alarm is separate from Timer. The checked MobileTimer manager supplies firing/snoozed state and snooze dates; the island does not schedule an alarm, play sound, deliver a notification or infer firing from a local countdown. Snooze and dismiss re-read the alarm identity and occurrence before calling the native manager. Snoozed dismissal uses the distinct native dismiss action, not disabling the user's alarm. Alarm temporarily takes the single ClockAngel registry slot, then restores the latest Timer presentation without stopping its daemon timer. This slot arbitration is a backport adaptation, not verified native multi-alarm ranking. Alarm is hidden and its actions fail closed while locked until its native lock-screen visibility policy is verified; it inherits neither Timer's display nor controls exception.

FaceTime call state comes from checked TelephonyUtilities calls and the FaceTime provider, never from camera attribution alone. Incoming calls keep the native answer/decline UI. The reconstructed background-call card has a caller/status header and control row; only mute and end have verified Intel dispatch paths. Camera, sharing and more controls remain visibly unavailable, with their functionality in the native FaceTime window. Native contact avatars, incoming/handoff/screening variants and exact presenter visibility are not reproduced. The current foreground-app visibility rule and card geometry are conservative reconstructions, not 27.3 parity. The local call client is consequential beside another expanded activity, does not hide the attached AV module or privacy dots, and is hidden on the lock screen. No call is started or answered by the observer.

Focus banners start compact and expand on a matched tap. The expanded button dispatches through checked Focus.framework methods only after revalidating the actual activity and lifetime; observer callbacks, not optimistic local state, update On/Off. Malformed observer payloads are ignored. The host mirrors semantic compact wings in RTL without moving the physical privacy indicator, and measures expanded content rather than fixing its height. Native Focus footage and live action delivery have not been verified by these checks.

Keyboard brightness and output mute reuse the slider HUD with checked native contracts. New AirPods/accessory banner work is out of scope; the existing baseline banner behavior is retained.

The maintained window-free Alarm/FaceTime suite checks state, stale actions, selector ABI, local registry integration, LTR/RTL control geometry and rendered control placement. Local clients publish interactive regions so the host captures the actual mouse-down before an alarm occurrence or call can change. The snoozed Alarm branch uses a leading dismiss control and Snooze/countdown content, distinct from firing. Alarm expanded layout receives the host's sensor/privacy obstruction and grows horizontally when its fixed-size controls need clearance; privacy-dot position and control dimensions stay unchanged. Surface-size changes invalidate the host's expanded reuse guard, and obstruction changes cancel pending clicks. The full runner also retains the keyboard-brightness/output-mute Swift and bridge suites. These checks do not prove daemon authorization, live alarm/call integration, accessibility action delivery or pixel-level parity. Alarm, FaceTime and the new HUD integration have not been installed or live-validated by this change.

## Island Activity API

Any app can publish its own interactive Live Activity into the backported island, mirroring macOS 27.3 Live Activities (client process draws its own content; `GGIsland.dylib` in ControlCenter hosts the remote `CAContext` layers via `CALayerHost` and owns the island shape, springs, split/merge, transitions, and lock-screen space).

Recording app content and actions belong to clients. The host never synthesizes a recording app's waveform, elapsed time or stop control. A client can opt into `replacesMicrophoneActivity` to replace only its own microphone attribution while leaving other apps and privacy dots visible.

Click the camera/microphone AV icon, either alone or in a split, to open the reconstructed 27.3 AV panel: application switcher, application header, existing camera-stream preview, camera name and collapsible Video Effects/Mic Mode detail. Sensor labels appear when detail is hidden. Supported microphone modes, video-effect toggles and effect-intensity sliders call the native AVFoundation controls. Unsupported choices remain disabled. Camera previews start with detail hidden; click the preview to reveal it. The header opens the selected application.

The panel reads validated snapshots of the running ControlCenter controllers on their owning queues. Its sensor controller resolves daemon attribution such as FaceTime capture reported as `avconferenced` by raw SystemStatus. Preview endpoints must match the selected camera and its owning application or the sensor-attributed process. It never opens an AVCaptureSession and releases preview receivers on collapse, lock or removal. Raw SystemStatus privacy dots remain independent of the AV panel. Camera keeps its green `video.fill` icon alongside the privacy dot; microphone activity requires visible Mic Modes. The new controller and preview path has live validation on 26.6 (25G72), not the other retained builds. Pixel-level parity with the native 27.3 expanded panel is not established. Advanced ring-light, background picker, reactions and framing configurations are not reconstructed yet.

ScreenCaptureKit sharing also opens the AV panel. It lists the owning applications and streams, shows the existing stream through `SCPreview`, and exposes Stop Sharing and the available native picker actions. Stream actions re-read the system manager and require a unique stream ID and matching owner. Legacy sharing remains an attributed text row. A privacy dot alone does not imply that every capture app supports the same expanded controls. Preview and Stop Sharing have a live check on 26.6 using an explicitly selected test window.

Screenshot recording publishes its own client activity from GGApp: compact red dot, native countdown, elapsed recording time and expanded stop control. Its client suppresses the older host fallback while connected. Client controls use non-modal tap routing; a tracking `NSButton` must not block the notification queue that delivers pointer-up events. Countdown, clock advancement, Stop and countdown cancellation have live validation on Intel 26.6 (25G72); `ggapp/tests/voice-memos.sh` includes maintained state and rendering checks. Native picker repicking has not completed live validation.

- **Swift Package (macOS 15+, Swift 5 & 6):** add `island/ClientKit/Package` (`IslandActivityKit`)
- **Direct files:** add `island/Sources/ActivityWire.swift` and `island/ClientKit/*.swift` to your app target
- **Full integration guide:** see [ClientKit/README.md](ClientKit/README.md)

```swift
import SwiftUI
import IslandActivityKit

if IslandActivityKit.isAvailable {
    let activity = IslandActivity(
        kind: "demo",
        showsOnLockScreen: false,
        allowsLockScreenExpansion: false,
        compactLeading: { Image(systemName: "waveform") },
        compactTrailing: { Text("0:12").monospacedDigit() },
        minimal: { Image(systemName: "waveform") },
        expanded: {
            VStack(spacing: 8) {
                Text("Live Activity")
                Button("Action") { print("Pressed!") }
            }
            .frame(width: 260, height: 108)
        }
    )
    activity.onHover = { hovering in print("hover:", hovering) }
    activity.start()
}
```

Mac Catalyst apps (which load `iOSSupport/SwiftUI` without `NSHostingView`) can compile with `-D GGAPP_NO_NSHOSTINGVIEW` and use the `NSView` initializer `IslandActivity(kind:compactLeadingView:compactTrailingView:minimalView:expandedView:)`.

**Sandbox:** non-sandboxed apps connect to `com.goldengate.island.api`. Sandboxed apps can use the zero-config shared group `group.com.goldengate.island` (pre-registered as `group.com.goldengate.island.com.goldengate.island.api`), configure custom groups via `defaults write com.goldengate.island activityAppGroups -array "<group>"` (or `-g GGIsland.activityAppGroups`) followed by `notifyutil -p com.goldengate.island.aliases.reload`, or use `com.apple.security.temporary-exception.mach-lookup.global-name = com.goldengate.island.api`.

**Interactive controls & lock screen:** pointer events (`down`, `drag`, `up`, `hover`) and scroll events are forwarded to the off-screen variant window (`NSEvent` synthesis) so SwiftUI `Button`s, `Slider`s, `ScrollView`s, and AppKit `NSControl`s work natively without collapsing the expanded island when clicked; clicking empty background collapses the island. Lock-screen display and expansion are opt-in per activity (`showsOnLockScreen`, `allowsLockScreenExpansion`, both defaulting to `false`).

**Non-goals (v2):** multiple displays (handled by host display routing), banner/alerting takeover for third-party clients beyond `preferredMode: .expanded`, and cross-process identity verification.
