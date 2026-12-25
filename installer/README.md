# Golden Gate Glass installer

A `.pkg` that installs GGGlass (macOS 27 shaders in WindowServer), ggapp (in-app effects, `GGSpotlight.dylib` Campo Spotlight UI, and `GGNotificationUI.dylib` Notification Center glass buttons), and `GGIsland.dylib` (Dynamic Island), keeps them active across restarts and logins without modifying the system volume, and adds the management app `Golden Gate Glass.app`.

For macOS 26.5 to 26.x (before 27), Intel, SIP Filesystem Protections off, AMFI off (`amfi_get_out_of_my_way=1` or `amfi_get_out_of_my_way=0x1`). The package and management app check these requirements without a build allowlist. Components independently verify the contracts each feature needs and log why a feature is off. All 11 retained builds from 26.5 (25F71) through 26.7.4 (25G429) were checked statically (including all 11 `Spotlight` executables and hardened `WindowAnimationCoordinator` vtable validation); only 26.6 (25G72) has a local runtime test machine. Other builds are verified statically only. The `fastControlCenter` coordination patch carries verified profiles across all 11 retained builds (`25F71..25G429`), retaining all instruction checks and native animations.

## Build

```bash
ggapp/build.sh && ggglass/build.sh && island/build.sh && installer/build.sh
```
Produces `installer/build/GoldenGateGlass.pkg` (and `installer/build/Golden Gate Glass.app`, `installer/build/ggd`).

`ggapp/Resources/` (49 files in `SettingsPreview/` plus bundled `Icons27/` macOS 27.3 icon pack) is shipped in the repository and copied into `/Library/GoldenGate/app/Resources/` inside `GoldenGateGlass.pkg`. `GG_APP_RESOURCES=<folder>` can override it; if absent, the package still builds and installs cleanly.

Tests: `installer/tests/run.sh` (pure functions of ggd and the app, feature log parsing and merging, `ggd daemon --once` with fake commands, `check.sh`, `postinstall`, `uninstall.sh`; does not touch the real system). Eligibility checks read every retained 26.x SystemVersion plist in `apple-bin/`, with a matching-host fallback for the reference build. Missing `apple-bin/` prints SKIP; `GG_APPLE_BIN=<path>` selects an isolated test asset root.

## Simplified menu icons

In **Controls & Menus**, **Simplified Menu Icons** is enabled by default (`GGApp.menuIcons`). It applies the AppKit 27.3 menu-image policy independently of Interactive Menus. Turn it off to retain native 26.x visibility. Reopen affected apps after changing it; no system-interface restart is required.

The policy preserves explicit visibility requests, popup value images, informative symbol/action exceptions and checkmarks. SwiftUI 26 image requests are preserved because its label-style visibility producer has not been backported. Custom-drawn menus are outside this hook.

## What is installed where

| Path | Contents |
|---|---|
| `/Library/GoldenGate/` | `GGGlass.dylib`, `gg27.metal`, `gg27.metallib`, `ggd` (root) |
| `/Library/GoldenGate/app/` | `GGAppLoader.dylib`, `GGApp.dylib`, `GGLegibility.dylib`, `GGSpotlight.dylib` (Campo Spotlight UI, loaded by GGLegibility into Spotlight; off: `defaults write -g GGApp.spotlightCampo -bool NO`), `GGNotificationUI.dylib` (Notification Center 27.3 glass text buttons, loaded by GGLegibility into NotificationCenter; off: `defaults write -g GGApp.notificationGlassButtons -bool NO`), `GGIcon.dylib` + `ggicon27.metallib` (macOS 27.3 icon glass shaders & `Assets.car` pack redirect, loaded into `iconservicesagent` and apps with `IconRendering`/`IconServices`; off: `GGApp.iconGlassStyle` / `GGApp.iconPack27`), `GGIsland.dylib` (Dynamic Island, loaded by GGLegibility into ControlCenter at every launch; off: `defaults write -g GGApp.island -bool NO`), `Resources/` (root, not 777) |
| `/Users/Shared/GoldenGate/` | `disable` (kill-switch), GGGlass `settings.plist` |
| `/Library/LaunchDaemons/com.goldengateglass.daemon.plist` | `ggd daemon`: arms GGGlass for WindowServer, restarts WindowServer once at the login window, sets `DYLD_INSERT_LIBRARIES` for the user right at login |
| `/Library/LaunchAgents/com.goldengateglass.agent.plist` | `ggd agent`: safety net, relaunches processes that have not loaded the loader |
| `/Applications/Golden Gate Glass.app` | 5-pane management app with grouped effect switches (including Segmented Control Lens, Switch & Slider Lens, Alert Glass Glow, Services Rollover Glass Button, Toolbar Customize Glass Sheet, Simplified Menu Icons, Fast Control Center, Notification Center Glass Buttons, Mac Catalyst Sidebars), Dynamic Island & Spotlight Campo UI / Docking controls, Feature Status, Logging modes (`GGApp.logLevel`), live EN/VI switching (`GGApp.uiLanguage`), and Restart System Interfaces; Voice Memos Live Activity has no separate toggle |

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
Then open `installer/build/GoldenGateGlass.pkg`. Reopened apps get the new ggapp; use Restart System Interfaces in the management app to reload the installed system components. Changing Dynamic Island reloads four hosts (Dock, WindowManager, Control Center, and Notification Center); changing system glass reloads its five system hosts (Dock, Control Center, Notification Center, SystemUIServer, and Spotlight); changing Fast Control Center reloads Control Center; changing Notification Center Glass Buttons reloads Notification Center; changing Spotlight Campo UI reloads Spotlight. Restarting SystemUIServer also force-kills suspended `ScreenshotControls` so Control Center reconnects cleanly. The action is also available without pending settings for applying an update. Failed restarts stay pending for retry. A new GGGlass takes effect at the next Mac restart; the first install needs a restart. On a machine with the package installed, do not use `ggapp install` (it copies into `/Users/Shared/GoldenGate`, which apps no longer load from).
