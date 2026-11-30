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

Any app can publish its own Live Activity into the backported island, mirroring macOS 27.3 Live Activities (client process draws its own content; `GGIsland.dylib` in ControlCenter hosts the remote `CAContext` layers via `CALayerHost` and owns the island shape, springs, split/merge, and transitions).

Add `island/Sources/ActivityWire.swift` and `island/ClientKit/*.swift` to your app target:

```swift
import SwiftUI

if IslandActivityKit.isAvailable {
    let activity = IslandActivity(
        kind: "demo",
        compactLeading: { Image(systemName: "waveform") },
        compactTrailing: { Text("0:12").monospacedDigit() },
        minimal: { Image(systemName: "waveform") },
        expanded: { Text("Live Activity").frame(width: 260, height: 80) }
    )
    activity.onTap = { variant, point in print(variant, point) }
    activity.start()
    // Content updates automatically via SwiftUI state / TimelineView.
    // Call activity.refreshSizes() if a view's ideal width changes, and activity.end() when done.
}
```

Mac Catalyst apps (which load `iOSSupport/SwiftUI` without `NSHostingView`) can compile with `-D GGAPP_NO_NSHOSTINGVIEW` and use the `NSView` initializer `IslandActivity(kind:compactLeadingView:compactTrailingView:minimalView:expandedView:)`.

**Sandbox:** non-sandboxed apps connect to `com.goldengate.island.api`. Sandboxed apps cannot look up arbitrary Mach names; they need either an app group whose alias (`<group>.com.goldengate.island.api`) the island registers in `ActivityServer.defaultNames`, or the entitlement `com.apple.security.temporary-exception.mach-lookup.global-name = com.goldengate.island.api`.

**Non-goals (v1):** interactive SwiftUI controls inside hosted layers (taps are delivered as variant + top-left point for client hit-testing), multiple displays, banner/alerting takeover for third-party clients, and cross-process identity verification.
