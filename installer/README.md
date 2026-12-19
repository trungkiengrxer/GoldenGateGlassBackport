# Golden Gate Glass installer

A `.pkg` that installs GGGlass (macOS 27 shaders in WindowServer) and ggapp (in-app effects), keeps them active across restarts and logins without modifying the system volume, and adds the management app `Golden Gate Glass.app`.

For macOS 26.5 to 26.x (before 27), Intel, SIP Filesystem Protections off, AMFI off (`amfi_get_out_of_my_way=0x1`). The package and management app check these requirements without a build allowlist. Components independently verify the contracts each feature needs and log why a feature is off. The ten builds from 26.5 (25F71) through 26.7.3 (25G342) were checked statically; only 26.6 (25G72) has a local runtime test machine. Other builds are verified statically only. macOS 26.7.4 (25G429) additionally has targeted SkyLight, GGApp import/provider and QuartzCore shader-reflection coverage, not a complete APP/Island matrix or local runtime verification. The fastControlCenter coordination patch accepts the verified 25G72 and 25G429 executables, retaining all instruction checks and native animations.

## Build

```bash
ggapp/build.sh && ggglass/build.sh && island/build.sh && installer/build.sh
```
Produces `installer/build/GoldenGateGlass.pkg` (and `installer/build/Golden Gate Glass.app`, `installer/build/ggd`).

`ggapp/Resources/` (Settings preview assets extracted from macOS 27) is not in the repository. Without it the package still builds and installs; only the System Settings slider preview lacks its images and strings. `GG_APP_RESOURCES=<folder>` points the build at another copy.

Tests: `installer/tests/run.sh` (pure functions of ggd and the app, feature log parsing and merging, `ggd daemon --once` with fake commands, `check.sh`, `postinstall`, `uninstall.sh`; does not touch the real system). Eligibility checks read every retained 26.x SystemVersion plist in `apple-bin/`, with a matching-host fallback for the reference build. Missing `apple-bin/` prints SKIP; `GG_APPLE_BIN=<path>` selects an isolated test asset root.

## Simplified menu icons

In **Controls & Menus**, **Simplified Menu Icons** is enabled by default (`GGApp.menuIcons`). It applies the AppKit 27.3 menu-image policy independently of Interactive Menus. Turn it off to retain native 26.x visibility. Reopen affected apps after changing it; no system-interface restart is required.

The policy preserves explicit visibility requests, popup value images, informative symbol/action exceptions and checkmarks. SwiftUI 26 image requests are preserved because its label-style visibility producer has not been backported. Custom-drawn menus are outside this hook.

## What is installed where

| Path | Contents |
|---|---|
| `/Library/GoldenGate/` | `GGGlass.dylib`, `gg27.metal`, `gg27.metallib`, `ggd` (root) |
| `/Library/GoldenGate/app/` | `GGAppLoader.dylib`, `GGApp.dylib`, `GGLegibility.dylib`, `GGIsland.dylib` (Dynamic Island, loaded by GGLegibility into ControlCenter at every launch; off: `defaults write -g GGApp.island -bool NO`), `Resources/` (root, not 777) |
| `/Users/Shared/GoldenGate/` | `disable` (kill-switch), GGGlass `settings.plist` |
| `/Library/LaunchDaemons/com.goldengateglass.daemon.plist` | `ggd daemon`: arms GGGlass for WindowServer, restarts WindowServer once at the login window, sets `DYLD_INSERT_LIBRARIES` for the user right at login |
| `/Library/LaunchAgents/com.goldengateglass.agent.plist` | `ggd agent`: safety net, relaunches processes that have not loaded the loader |
| `/Applications/Golden Gate Glass.app` | management app with Dynamic Island on/off, Always Show When Idle, Timer Rolling Digits, Mac Catalyst sidebar settings and an action to restart affected system interfaces; Voice Memos Live Activity has no separate toggle |

Logs: `/Library/Logs/GoldenGate/ggd.log` (daemon), `~/Library/Logs/GoldenGate/agent.log` (agent), `/Library/Logs/WindowServer/GoldenGate/ggglass.log` (GGGlass), `~/Library/Logs/GoldenGate/ggapp.log` (ggapp and standalone GGLegibility/system UI), `~/Library/Logs/GoldenGate/ggisland.log` (GGIsland). Sandboxed apps use `~/Library/Containers/<bundle>/Data/Library/Logs/GoldenGate/ggapp.log`. `GG_HOME` overrides the user home for tests.

Feature rows use `<date> [<pid>] feature <name>=on|off (<reason>)`, with `checks passed` for on and a concrete reason for off. The app's Features section reads a bounded tail from each log. GGGlass uses the current WindowServer PID; GGIsland uses its latest reporting PID; ggapp merges the latest report per feature across home/container logs so host-specific features remain visible. Rows are labeled last reported, not proof a host is running. Features omitted outside their host, global early exits, or lazy shader checks may have no report yet. Equal timestamps use deterministic source/line order; old rows outside the bounded tail are unavailable.

## Uninstall

The "Uninstall..." button in the app, or `sudo zsh "/Applications/Golden Gate Glass.app/Contents/Resources/uninstall.sh"`. GGGlass and the ggapp dylibs are kept until the next restart (the `com.goldengateglass.cleanup` LaunchDaemon removes them once), so no environment variable ever points to a deleted file.

## Notes for developers

The dev setup (`ggapp install` + `ggapp session-on`, dylibs in `/Users/Shared/GoldenGate`) and the installed package use loaders at different paths: with both on, apps load GGApp twice. Before installing the package: `ggapp/ggapp session-off` (or `launchctl unsetenv DYLD_INSERT_LIBRARIES`).

## Updating after each change

```bash
ggapp/build.sh && ggglass/build.sh && island/build.sh && installer/build.sh
```
Then open `installer/build/GoldenGateGlass.pkg`. Reopened apps get the new ggapp; use Restart System Interfaces in the management app to reload the installed system components. Changing Dynamic Island reloads Dock, WindowManager and Control Center; changing system glass reloads its five system hosts. The action is also available without pending settings for applying an update. Failed restarts stay pending for retry. A new GGGlass takes effect at the next Mac restart; the first install needs a restart. On a machine with the package installed, do not use `ggapp install` (it copies into `/Users/Shared/GoldenGate`, which apps no longer load from).
