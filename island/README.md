# Island (M1)

A standalone test app that shows the macOS 27.3 Dynamic Island (MenuBarAgent `CenterHUD`) on macOS 26.6 (25G72, x86_64), with the 27.3 geometry, corner curve and springs. Nothing is injected and nothing on the system is changed: it is one non-activating panel at the top center of the main screen, above the menu bar and below menus.

| File | Role |
|---|---|
| `Sources/Metrics.swift` | 27.3 constants and pure geometry: sensor region (59 x 34 pt, 7 pt from the top), compact/minimal/expanded layouts, expanded type selection, shadows, hover scale/lean, key line, springs, the case 3 corner curve (mitosis gap) and the island path (circular corners) |
| `Sources/Island.swift` | `FluidSpring` (exact damped-oscillator solution), `IslandAnimator` (springs per shape value), `IslandPanel` (CAShapeLayer drawing, display link paused when idle, content crossfade with blur) |
| `demo/main.swift` | `IslandDemo shots` and `IslandDemo live` |
| `Bridge/OSDBridge.m` | `GGIsland.dylib`: hooks the 23 OSD entry points of ControlCenter 26.6 `SystemBannerService`, reports each call to `gg_island_osd_sink` (default `os_log`, subsystem `com.goldengate.island`) and forwards it unchanged; also reports Focus changes from `FCActivityManager` (26.6 Focus banners do not go through `SystemBannerService`). Kill switch: `defaults write com.goldengate.island disable -bool YES`. The island hides when idle; keep the idle pill with `defaults write -g GGIsland.showWhenIdle -bool YES` |
| `tools/cc-once.sh` | loads `GGIsland.dylib` into ControlCenter for one launch (`sudo launchctl debug`, then restart); `cc-once.sh restore` restarts it without the bridge. Nothing is installed |
| `tests/tests.swift`, `tests/run-tests.sh` | window-free tests |
| `Sources/ActivityWire.swift`, `ActivityRegistry.swift`, `ActivityServer.swift`, `LayerHostView.swift` | Island Activity API host side (CFMessagePort server, surface clamp, CALayerHost views) |
| `Sources/TimerActivity.swift` | Clock Timer Live Activity (27.3 `ClockAngel` layout/metrics, 26.6 `MobileTimer` `MTTimerManager` observer, in-process `ActivityRegistry` client; disable rolling digit transition with `defaults write -g GGIsland.timerNumericTransition -bool NO`) |
| `Sources/LockScreen.swift` | Lock screen support (27.3 `LockScreenStateObserver` state machine, lock-screen interaction/security policy, 26.6 SkyLight space level 400 delegation) |
| `ClientKit/` | client library (`IslandActivityKit`, `IslandActivity`) apps compile to publish Live Activities |
| `demo-client/main.swift` | `IslandClientDemo.app`, standalone client activity demo |
| `build.sh` | builds `build/GGIsland.dylib`, `build/IslandDemo.app` and `build/IslandClientDemo.app` |

## Build and test

```bash
island/tests/run-tests.sh
```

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


## Island Activity API

Any app can publish its own interactive Live Activity into the backported island, mirroring macOS 27.3 Live Activities (client process draws its own content; `GGIsland.dylib` in ControlCenter hosts the remote `CAContext` layers via `CALayerHost` and owns the island shape, springs, split/merge, transitions, and lock-screen space).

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
