# GoldenGateGlassBackport

Backports the Liquid Glass of macOS 27 (Golden Gate) to macOS Tahoe 26.5 and later 26.x releases (before 27) on Intel x86_64 Macs.

## Read this first

- **Risky by design.** This project runs unsigned code inside WindowServer and inside your apps, on a system with SIP and AMFI off. A bug can crash WindowServer, log you out, or leave you unable to log in. Use it on a machine you can recover, keep a backup, and do not use it on a machine you depend on.
- **Supported systems:** macOS **26.5 to 26.x (before 27)**, Intel Mac (x86_64), System Integrity Protection with **Filesystem Protections disabled**, AMFI disabled (`amfi_get_out_of_my_way=1` in `boot-args`). The installer and management app check these requirements. Each component checks the private contracts used by each feature; a failed check disables that feature and logs the reason. Apple Silicon and macOS 27 are not supported.
- **Unsigned package.** `GoldenGateGlass.pkg` is not signed or notarized, so macOS blocks it on first open (see [Install](#install)).
- **Emergency off switch:** create `/Users/Shared/GoldenGate/disable` and restart; WindowServer then starts without GGGlass. If you cannot log in, create that file from Recovery (on the Data volume) or over SSH. GGGlass also creates it by itself when WindowServer crashes repeatedly right after loading it, and ggapp stops loading into any app that keeps crashing.
- **Not from Apple.** This is an independent project, not affiliated with, endorsed by, or supported by Apple Inc.

## Features

Compatibility was checked statically against extracted Apple binaries from all 11 retained Intel builds: 26.5 (25F71), 26.5.1 (25F80), 26.5.2 (25F84), 26.6 (25G72), 26.6.1 (25G76), 26.6.2 (25G83), 26.7 (25G229), 26.7.1 (25G241), 26.7.2 (25G332), 26.7.3 (25G342), and 26.7.4 (25G429), including all 11 `Spotlight` executables and hardened `WindowAnimationCoordinator` vtable validation (`gg_spotlight_validate_wac_vtable`). Only 26.6 (25G72) has a local runtime test machine; the other 10 builds are verified statically only. Later 26.x updates can enable features whose checks still pass. The optional `ToolbarControlGroupStyle` export is absent on 26.5.x; the existing toolbar-style fallback remains available. The `fastControlCenter` coordination patch supports both 25G72 and 25G429 after verification of the same five patch sites, eight instruction signatures, class layouts and native continuations; other executable UUIDs still fail closed.

### Glass rendering in WindowServer (GGGlass)

When its shader contracts match, GGGlass replaces the QuartzCore 26.x glass shaders inside WindowServer with a port of the macOS 27 shaders (refraction, blur, highlights, shadows, light/dark and active/inactive variants). Shader reflection is checked lazily before replacement. SkyLight patch sites use a 6-row table keyed by SkyLight LC_UUID, segment-relative offsets, and rel32-masked guards; an unknown UUID disables the dependent feature. The shaders are precompiled and cached by the Metal driver after the first boot, so there is no runtime compile cost.

### In-app behavior (ggapp)

ggapp is loaded into GUI apps and brings over the macOS 27 behavior that lives in AppKit and SwiftUI:

| Feature | What changes |
|---|---|
| Interactive glass buttons | glass buttons flex and glow when pressed, including SwiftUI `.glass` button styles |
| Window controls | macOS 27 close, minimize and zoom buttons, including a QuartzCore Catalyst fallback (`GGWCCatalystHost`) |
| Toolbar button press | toolbar buttons get the 27 glass press highlight (with 27.3 `max(w, h)` sizing and `small -> large` interpolation) |
| Segmented control lens | `.selectOne` `NSSegmentedControl` selection pills slide smoothly and lift into a clear 27.3 `ControlClearSpec` lens with masked 1.10x label magnification (`GGApp.segmentedLens`) |
| Switch & slider lens | `NSSwitch` and linear `NSSlider` (AppKit and SwiftUI) upgrade their press-lifted Aquaduck capsule to macOS 27.3 V2 clear glass (`ControlClearSpec` / `ControlSliderRecipe`) with `FlexInteraction(.liquidLens)` velocity stretch and drift (`GGApp.controlLens`) |
| Scroll edge effect | the 27 scroll pocket under toolbars and titlebars (ThinFilm, Conditional and Hard styles chosen like 27) |
| Sidebar | not floating, 27 icon and text colors, semibold selected row, flat sidebar toolbar buttons, glass search field; Catalyst apps (FaceTime, Podcasts, Books, Weather) edge to edge like 27 |
| Interactive menus | glass highlight follows the pointer in menus |
| Simplified menu icons | macOS 27.3 AppKit menu image visibility filtering with 22 symbol / 33 action exceptions, independent of interactive menus (`GGApp.menuIcons`) |
| Window corners | macOS 27 window corner radius |
| Alert glass glow | macOS 27.3 5% interactive pointer `LittleGlow` on modal and sheet glass alert panels (`_NSAlertPanel`, `GGApp.alertGlow`; 26.6 already renders both as 26 pt Liquid Glass upgraded to 27 `RegularRecipe`) |
| Glass transparency slider | the macOS 27 Liquid Glass slider in System Settings > Appearance, localized across 43 languages with the 27 preview; apps, Dock, Control Center, Notification Center, and default Spotlight (`GGApp.spotlightCampo=NO`) follow it (Campo Spotlight keeps fixed 27.3 dark glass) |
| Per-glass recipes | each glass surface gets the macOS 27 recipe (regular, clear, sidebar, menu, Dock, Control Center, widgets, notifications) |
| Notification Center glass buttons (`GGNotificationUI.dylib`) | Notification Center text buttons ("Clear", "Show Less", "Clear All Notifications") render with macOS 27.3 Regular Liquid Glass via a checked Swift witness-table hook (`GGApp.notificationGlassButtons`) |
| Fast Control Center | 27.3 BentoBox/Solarium request coordination in Control Center on verified `25G72` and `25G429` executables (`GGApp.fastControlCenter`) |
| Campo Spotlight (`GGSpotlight.dylib`) | macOS 27.3 Campo two-platter dark glass Spotlight UI with in-window 64 pt shadow padding and optional Dynamic Island docking (`GGApp.spotlightCampo`, `GGApp.spotlightDock`) |

### Dynamic Island (island)

`GGIsland.dylib` runs inside Control Center across single and multi-display setups, with Mission Control obstruction geometry, Lock Screen hosting, and press/hold/swipe gestures matching macOS 27.3:

- **System HUDs and banners:** volume, mute, display brightness, keyboard brightness, Focus mode (with interactive Focus picker), Low Power Mode, battery/charging, and AirPods/Bluetooth accessories.
- **Live Activities:** Now Playing (artwork color extraction and scrubber), Music Recognition / Shazam (`MusicRecognitionMac` listening/match/retry flow), Clock timers, alarms, and stopwatch, FaceTime calls and FaceTime Links ("Waiting for Others", incoming answer/decline, active controls), incoming and Share Sheet outgoing AirDrop transfers, Voice Memos waveform, Screen Recording countdown/stop (`screencaptureui` plus Control Center `SIGINT` stop and `CHSControlService` reload), camera/microphone/ScreenCaptureKit sharing controls, and Campo Spotlight Dynamic Island docking (`SpotlightCampoHost`).
- **Duplicate UI suppression:** replaces Control Center OSD banners, suppresses redundant Notification Center XPC banners (keeping sounds and interactive prompts), and transiently hides duplicate Control Center Menu Bar items.
- **Activity API:** client apps can present compact, minimal, and expanded activities via the **Island Activity API** documented in [island/README.md](island/README.md).

### Management app (Golden Gate Glass)

A 5-pane native SwiftUI app in Applications (**Overview**, **Dynamic Island**, **Effects**, **Feature Status**, **Diagnostics**) shows whether this Mac meets the requirements, whether the background helpers run, whether WindowServer loaded GGGlass and whether the current session has the app effects. Its **Feature Status** pane filters and groups each feature's last reported on/off status, including reports from sandboxed apps and standalone system UI hosts; hovering a row shows its technical reason and process ID. It provides grouped switches for user-configurable app and system effects (including **Segmented Control Lens**, **Switch & Slider Lens**, **Alert Glass Glow**, **Simplified Menu Icons**, **Fast Control Center**, **Notification Center Glass Buttons**, and **Mac Catalyst Sidebars**), **Dynamic Island** and **Spotlight** controls (Dynamic Island on/off, **Always Show When Idle**, **Timer Rolling Digits** off by default, **Spotlight Campo UI**, and **Dock Spotlight to Dynamic Island**), live English / Vietnamese UI switching, **Logging** modes (`Errors Only`, `Standard`, `Verbose`), **Excluded after crashes** recovery with "Allow Again", inline **Restart System Interfaces** prompts, log access, global on/off toggles, and an uninstaller. Voice Memos Live Activity has no separate toggle.

## Install

Download `GoldenGateGlass.pkg` from Releases, or [build it](#build-from-source). Because it is unsigned, either right-click the package and choose Open, or remove the quarantine flag first:

```bash
xattr -d com.apple.quarantine GoldenGateGlass.pkg
```

Restart after the first install. Updates install over the old version without a restart: reopen apps to get the new in-app effects; WindowServer changes apply at the next restart.

The package installs everything outside the system volume (`/Library/GoldenGate`, a LaunchDaemon and a LaunchAgent, the app). See [installer/README.md](installer/README.md) for the exact files and log locations.

## Use

- **Glass transparency:** System Settings > Appearance > Liquid Glass slider, as on macOS 27.
- **Effects:** open Golden Gate Glass and flip the switches; changes apply to apps opened afterwards.
- **Turn off app effects:** "Turn Everything Off" in the app, or `defaults write -g GGApp.disable -bool true`, then reopen apps.
- **Turn off WindowServer glass:** create `/Users/Shared/GoldenGate/disable` and restart.
- **Uninstall:** "Uninstall..." in the app, or `sudo zsh "/Applications/Golden Gate Glass.app/Contents/Resources/uninstall.sh"`, then restart. Remaining files are removed at that restart.

## Known limitations

- The scroll edge effect covers the top edge only; table headers are not yet forced to the Hard style, and its opacity does not follow the transparency slider yet.
- Some macOS 27 surfaces do not exist in 26.6 and are not recreated: `NSToolbarConfigPanel` glass sheets (modal and sheet `NSAlert` panels already render as Liquid Glass on 26.6 and get 27.3 5% `LittleGlow` via `GGApp.alertGlow`, keeping WindowServer's native alert shadows; general app sheets are not glass windows on 27.3), inline image-attachment Services/Markup rollover glass buttons (`NSServicesRolloverView`), non-Spotlight Campo interactive backgrounds (`_NSCampoTextFormattingBackgroundView` / Siri AI; Spotlight's Campo UI is backported via `GGSpotlight.dylib`), and the touchscreen-only magnified stoplight glass pill (`NSStoplightZoomUIController`).
- Switch and slider `liquidLens` targets standard Aquaduck `NSSwitch` and linear `NSSlider` controls (circular sliders do not have `liquidLens` on 27.3, and custom-drawn `NSSliderCell` subclasses stay native); segmented control lensing targets AppKit `.selectOne` controls.

## Build from source

Requires Xcode 26 (swiftc, clang, actool and the Metal compiler; on Xcode 26 install the Metal toolchain with `xcodebuild -downloadComponent MetalToolchain`).

```bash
ggapp/build.sh && ggglass/build.sh && island/build.sh && installer/build.sh
```

The package is written to `installer/build/GoldenGateGlass.pkg`.

GitHub Actions builds the same package (`.github/workflows/build.yml`): every push and pull request builds it and runs the tests that do not depend on the host system, and pushing a tag `v*` publishes the package as a GitHub Release.

## Tests

```bash
installer/tests/run.sh
```

```bash
ggglass/tests/run-tests.sh
```

```bash
ggapp/tests/run-tests.sh
```

```bash
island/tests/run-tests.sh
```

The installer tests use a fake `launchctl` and temporary folders; they do not touch the running system. They also check eligibility from retained offline SystemVersion plists when available. Component offline checks are `ggglass/tests/offline.sh`, `ggapp/tests/offline.sh`, and `python3 island/tests/multi-build-offline-test.py`; they print SKIP and exit successfully when `apple-bin/` is absent, including in CI. Runtime suites are verified on the local macOS 26.6 25G72 machine; `ggapp/tests/app.sh` opens windows and `glass-harness/` needs a GPU (see [glass-harness/README.md](glass-harness/README.md)).

## Layout

| Folder | Contents |
|---|---|
| `ggapp/` | In-app effects: `GGAppLoader.dylib` (the file `DYLD_INSERT_LIBRARIES` points to), `GGApp.dylib`, `GGLegibility.dylib`, `GGSpotlight.dylib`, `GGNotificationUI.dylib`, the `ggapp` dev tool, tests |
| `ggglass/` | `GGGlass.dylib` for WindowServer, the `ggglass` dev tool, tests |
| `island/` | `GGIsland.dylib` for Control Center, the Island Activity API, tests |
| `installer/` | `ggd` helper (LaunchDaemon and LaunchAgent), the Golden Gate Glass app, package scripts, uninstaller, tests |
| `glass-harness/` | The macOS 27 glass shader port (`shaders/glass26_replica.metal`) and offline tools to render and compare glass states |
| `abi/` | Glass ABI description of build 25G72 used by the harness |
| `measurements/` | Reference glass states measured on 25G72 |

## Apple assets

No Apple binaries are included. The System Settings slider preview uses a few images and a string table from macOS 27 (`ggapp/Resources/SettingsPreview/`, see [ggapp/README.md](ggapp/README.md) for how they were extracted), and the app icon uses the macOS 26 Tahoe wallpaper. They remain the property of Apple Inc. macOS, Liquid Glass, and related names are trademarks of Apple Inc.
