# IslandActivityKit (ClientKit)

Client library for publishing live, interactive SwiftUI or AppKit Live Activities into the macOS 26.6 Dynamic Island backport (`GGIsland.dylib` inside ControlCenter).

The client renders its four views inside its own process; `GGIsland.dylib` hosts the resulting remote `CAContext` layers with `CALayerHost` and owns the island geometry, glass/keyline, springs, split/merge transitions, and lock-screen space placement.

## Requirements

- macOS 15.0+ deployment target (`@available` safe at runtime; gracefully disables itself when `GGIsland.dylib` is not running)
- Swift 5 or Swift 6 (tested with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `MemberImportVisibility`)

## Installation

### Option 1: Swift Package Manager (local package)

Add `island/ClientKit/Package` as a local Swift package dependency:

```swift
// Package.swift
dependencies: [
    .package(path: "../GoldenGateGlassBackport/island/ClientKit/Package"),
]
```

Or in Xcode: **File -> Add Package Dependencies -> Add Local...** and select the `island/ClientKit/Package` directory, then link the `IslandActivityKit` library product.

### Option 2: Direct source drop-in

Add these four files directly to your app target:

- `island/Sources/ActivityWire.swift`
- `island/ClientKit/IslandActivity.swift`
- `island/ClientKit/IslandClientTransport.swift`
- `island/ClientKit/RenderSurface.swift`

Link frameworks: `AppKit`, `CoreGraphics`, `QuartzCore`, `Security`, `SwiftUI`.
For Mac Catalyst apps (which load iOSSupport SwiftUI without `NSHostingView`), compile with `-D GGAPP_NO_NSHOSTINGVIEW` and use the `NSView` initializer.

## Quick Start & Availability Fallback

Always check `IslandActivityKit.isAvailable` before publishing, and fall back to your app's own UI when the island is absent (for example, on machines without the backport installed):

```swift
import SwiftUI
import IslandActivityKit

@MainActor
final class MyController {
    private var activity: IslandActivity?

    func startIfAvailable() {
        guard IslandActivityKit.isAvailable else {
            // Fall back to your own notch/overlay or status window.
            return
        }

        let metrics = IslandActivityKit.hostMetrics
        let act = IslandActivity(
            kind: "status",
            priority: .standard,
            compactLeading: {
                Image(systemName: "waveform")
                    .foregroundStyle(.red)
            },
            compactTrailing: {
                Text("0:12")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
            },
            minimal: {
                Image(systemName: "waveform")
                    .frame(width: 24, height: 24)
            },
            expanded: {
                VStack(spacing: 8) {
                    Text("Live Activity")
                    Button("Action") {
                        print("Clicked inside island!")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(14)
                .frame(width: min(260, metrics?.expandedMaxWidth ?? 260), height: 108)
            }
        )
        act.onModeChange = { mode in print("mode:", mode) }
        act.onHover = { hovering in print("hover:", hovering) }
        if act.start() {
            activity = act
        }
    }

    func stop() {
        activity?.end()
        activity = nil
    }
}
```

## Layout Variants & Sensor Cutout

`GGIsland` enforces 27.3 `hostedSceneMetrics` limits on every surface (`IslandActivityKit.hostMetrics`):

| Variant | Max Width | Height Rule | Notes |
|---|---|---|---|
| `compactLeading` | `112 pt` | Fixed to sensor height (`34 pt`) | Drawn left of the sensor cutout |
| `compactTrailing` | `112 pt` | Fixed to sensor height (`34 pt`) | Drawn right of the sensor cutout |
| `minimal` | `45 pt` | Fixed to sensor height (`34 pt`) | Shown during two-activity split/mitosis |
| `expanded` | `408 pt` | Intrinsic height (up to `400 pt`) | Container shape follows 27.3 height bands |

**Sensor cutout (`sensorSize = 59 x 34 pt`):**
In `compact` mode, the `59 x 34 pt` center sensor area sits between `compactLeading` and `compactTrailing` (plus concentric pill padding). Do not assume `compactLeading` and `compactTrailing` touch each other. In `expanded` mode, the top center overlaps the `59 x 34 pt` sensor region, so leave top breathing room or avoid placing crucial controls inside the top-center `59 x 34 pt` zone if your content uses the top edge.

**Expanded container corner shape (matches 27.3 `liveActivity`):**
- Height `<= 73 pt`: `shortPill` (`cornerRadius = height / 2`)
- Height `73...91 pt`: `pill` (`cornerRadius = height / 2`)
- Height `> 91 pt`: `standard` rounded rectangle (`cornerRadius = 32 pt`)

Content updates automatically whenever your SwiftUI state (`@Observable`, `ObservableObject`, `TimelineView`) updates. Call `activity.refreshSizes()` if a view's ideal width changes dynamically (for example, `9:59` -> `10:00`).

For distinct SwiftUI screens, use `activity.replaceExpandedContent { NextScreen() }`. It publishes a new
expanded context under the same activity ID and preserves the previous context for the host's transition.
Capture outgoing data by value so model changes cannot rewrite it mid-transition. The method returns
`false` on publication failure and preserves the current surface. At most one outgoing surface is retained,
released on the next replacement or `end()`.

## Interactive Controls

`CALayerHost` does not forward input events by itself, so `GGIsland` forwards pointer (`down`, `drag`, `up`, `hoverMove`, `hoverExit`) and `scroll` events (with top-left variant coordinates) over the wire, and `ClientKit` synthesizes `NSEvent`s into the corresponding off-screen variant window.

- **SwiftUI & AppKit controls:** Standard SwiftUI `Button`, `Toggle`, `Slider`, `ScrollView`, and AppKit `NSButton` / `NSSlider` work natively inside `expanded`.
- **Preventing unwanted collapse:** `RenderSurface` automatically discovers SwiftUI `KeyViewProxy` / button controls and enabled `NSControl`s and reports their top-left rects (`interactiveRects`) to the host. Clicking inside a control triggers the control **without** collapsing the expanded island; clicking empty background outside controls collapses the island cleanly.
- **Custom hit regions (`CALayer` or `.onTapGesture`):** If you draw custom controls without `Button` / `NSControl` (such as a custom `CALayer` stop button), set `activity.interactiveRects = [.expanded: [myButtonFrame]]` (top-left coordinates) and handle `activity.onTap = { variant, point in ... }`.
- **Programmatic expand/collapse:** Pass `preferredMode: .expanded` in `IslandActivity(...)` to present expanded immediately on `start()`, or call `activity.requestExpanded(true)` / `activity.requestExpanded(false)` while live.
- **Camera/mic indicator coexistence (`hidesAttachedAVModule`):** If your app uses the webcam/mic while displaying its own Live Activity (for example, face unlock), pass `hidesAttachedAVModule: true` so the redundant `.av` pill does not push your compact layout into minimal split mode. The hardware privacy indicator dot remains visible at all times.
- **Recording client ownership (`replacesMicrophoneActivity`):** Pass `replacesMicrophoneActivity: true` when your activity supplies its own recording UI. Only your bundle's microphone attribution is replaced; other apps' microphone activity, all cameras, and privacy dots remain visible. It defaults to `false` and is optional on the wire for existing clients.

## Lock Screen Support

By default, third-party activities are hidden and cannot expand while the screen is locked (`showsOnLockScreen = false`, `allowsLockScreenExpansion = false`), preserving macOS lock-screen privacy.

To opt in (following ActivityKit & 27.3 `allowsUserExpansionOnLockScreen`):

```swift
let act = IslandActivity(
    kind: "faceUnlock",
    priority: .high,
    showsOnLockScreen: true,
    allowsLockScreenExpansion: true,
    preferredMode: .expanded,
    hidesAttachedAVModule: true,
    ...
)
```

Security boundaries enforced by `LockScreenPolicy`:
- Never transmit secrets (passwords, tokens, biometrics) over `IslandActivity`—only UI surfaces and coordinates cross IPC.
- When `blackshield`, `screenOff`, or `headless`, the island stays hidden regardless of flags.
- When the global `showLiveActivities` policy is disabled, lock-screen client activities stay hidden.
- System security restrictions (`openFile`, `openApp`, screen recording stop, AirDrop ready prompt) remain blocked while locked. Client controls require lock-screen display and expansion opt-in.

## Sandboxed Apps (Alias Port Names)

Non-sandboxed apps look up `com.goldengate.island.api` directly.
App Sandbox blocks looking up arbitrary Mach global names, **except** names prefixed with one of the app's own `com.apple.security.application-groups` entries:

```
<your-app-group>.com.goldengate.island.api
```

`IslandClientTransport.defaultNames()` reads your binary's `com.apple.security.application-groups` entitlement automatically and tries every alias in order.

On the host side, `ActivityServer` registers:
1. `com.goldengate.island.api` (unsandboxed clients)
2. `group.com.goldengate.island.com.goldengate.island.api` (zero-config shared group for local/ad-hoc sandboxed apps that add `group.com.goldengate.island` to their entitlements)
3. Any app groups configured by an integrator or installer in the existing `activityAppGroups` suite key (including `/Library/Preferences/com.goldengate.island.plist` for all users), or via `defaults`. All-user aliases are merged with user aliases so a user's custom list cannot hide installed integrations:

```bash
defaults write com.goldengate.island activityAppGroups -array-add "group.com.example.myapp"
notifyutil -p com.goldengate.island.aliases.reload
```

Or via global defaults (`GGIsland.activityAppGroups`):

```bash
defaults write -g GGIsland.activityAppGroups -array-add "group.com.example.myapp"
notifyutil -p com.goldengate.island.aliases.reload
```

Posting `com.goldengate.island.aliases.reload` makes the running `ActivityServer` inside ControlCenter register the new alias port immediately without restarting ControlCenter. Alternatively, non-App-Store sandboxed apps can use the temporary entitlement `com.apple.security.temporary-exception.mach-lookup.global-name = com.goldengate.island.api`.
