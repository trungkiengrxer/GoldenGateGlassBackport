# GGApp

A dylib loaded into GUI apps on Intel macOS 26.5 through 26.x (before 27) that brings macOS 27 in-app Liquid Glass behavior, rebuilt the way macOS 27 does it. Each feature checks the contracts it uses before activation. All 12 retained Intel builds (`25F71..25G450`, 26.5 through 26.7.5) have full static evidence including all 12 `Spotlight` executables and hardened `WindowAnimationCoordinator` vtable validation; runtime tests run on macOS 26.6 (`25G72`).

| Effect | How |
|---|---|
| Interactive glass buttons (Flexiglass) | Registers a `PlatformGlassInteractionDefinition` for `.appKit` so SwiftUI 26.6 expands glass entries itself; the 27 spring is integrated in-app, two `vibrantColorMatrix` glow layers (backdrop-aware); pure-GOT return-address trampolines (`FlexGlassButton.m`) gate DesignLibrary's `MacGlassButton.glass` `.regular` and `.clear` callers on `interactionState != .disabled` (with `_Glass` stack buffer size/alignment validation) |
| Traffic lights | A `MaterialProvider` stacking SDF layers like 27 `WindowControlMaterialProvider`, in a dedicated `NSHostingView` placed on `_NSThemeWidget`; targets 16 pt from 14 pt on press and stretches/drifts with drags. SwiftUI and Catalyst integrate the same spring up to each input change so a release before the first frame preserves momentum. |
| Scroll pocket | Drops the progressive blur (`variableBlur`) and picks recipes like AppKit 27.3 on both top (`edge == 0`) and bottom (`edge == 1`) pockets: sidebar -> ThinFilm over glass, `NSTableHeaderView` (`NSBannerView`) or horizontal `NSRulerView` -> forced HardPocket, toolbar title text -> ThinFilm (top only), content without a title -> ConditionalPocketRecipe(ThinFilm) (transparent when key, ThinFilm on hover/inactive), hard style -> 27 HardPocket; bottom edge flips gradient mask and places separator at the top edge |
| Toolbar press | AppKit toolbar platters grow and glow on press like 27 `NSToolbarPlatterView` (using 27.3 `max(w, h)` sizing and `small -> large` interpolation so wide platters and expanded search fields stay subtle with `BigGlow = 0`) |
| Segmented control lens | On supported `.selectOne` `NSSegmentedControl` views, the selection slides (spring 0.35 / 1.0) and lifts (0.25 / 1.0) into a clear control lens on press and drag. Programmatic changes slide without lifting. |
| Switch & slider lens | Upgrades 26.6 Aquaduck `LiftPortalView` on `NSSwitch` (`ControlClearSpec` V2) and linear `NSSlider` (`ControlSliderRecipe` V2) to 27.3 clear optics and drives `FlexInteraction(.liquidLens)` velocity stretch and drift via `GGSegmentFlex` (`ControlLens.swift`) |
| Sidebar | No floating sidebars, like AppKit 27 (`wantsFloatingAppearance`/`_hasFloatingAppearance` always NO); AppKit icons tinted with the accent color in key windows, labelColor otherwise; semibold selected row text without accent tint; SwiftUI `List(.sidebar)` icons and Catalyst sidebars like 27; optional 27 `SidebarRecipe` glass parameters (needs the GGGlass shader) |
| Simplified menu icons | AppKit 27.3 image visibility: per-item overrides (including Catalyst `_imageVisibility`/`_setImageVisibility:` aliases), inherited menu owners, popup preservation, 22 symbol / 33 action exceptions, executable-SDK compatibility and archived-image provenance; filters presentation without clearing model images or checkmarks |
| Menu glass | Context/popup menus: a faint LittleGlow spot under the pointer while pressing or dragging in the menu (the 27 `menu` pointer set, no growth), via a `-[NSMenuTrackingSession handleEvent:]` hook in place of 27 `_NSFlexiglassInteractionDriver` |
| Window corners | 27 radius: 16 pt for every titled window and sheet, 26 for alerts (26.6: 15/16/20/26 by window and toolbar style); window shape and shadow follow |
| Alert glass glow | Attaches the 27.3 5% interactive cursor `LittleGlow` (`FlexInteraction.Settings.window`, no flex/scale growth) inside `_NSAlertPanel`'s native regular `NSGlassView` (26.0 pt corners) for both modal alerts and alert sheets (`AlertGlow.swift`, keeping native WindowServer alert shadows) |
| Services rollover glass button | Installs an interactive clear `NSGlassEffectView` capsule `NSComboButton` over inline image/PDF attachments on `NSServicesRolloverView` (`ServicesRollover.swift`, `GGApp.servicesRollover`) |
| Toolbar customize glass sheet | Upgrades `NSToolbarConfigPanel` ("Customize Toolbar...") to the macOS 27.3 glass sheet surface (`ToolbarConfigGlass.swift`, `GGApp.toolbarConfigGlass`) |
| Glass tint slider | The 27 Liquid Glass slider in the Appearance pane of System Settings, and the system-wide transparency path behind it (`GGLegibility.dylib`) |
| Notification Center glass buttons | Replaces `NotificationCenterApp.NotificationButtonStyle`'s SwiftUI `ButtonStyle` witness with 27.3 Regular Liquid Glass via weak-linked `GGNotificationUI.dylib` (`NotificationButtons.{h,m,swift}`) and routes small non-subdued buttons to `GG_R_REGULAR` in `Recipe.m` |
| Fast Control Center | 27.3 BentoBox/Solarium request coordination in Control Center across all 12 retained `25F71..25G450` executables (`Legibility/Bento.m`, `BentoWindow.m`) |
| Campo Spotlight | 27.3 Campo two-platter dark glass Spotlight UI (`GGSpotlight.dylib`, `Spotlight/SpotlightEntry.m`, `SpotlightCampo.swift`) with in-window 64 pt shadow padding and Dynamic Island docking |
| Icon glass style & system icons | `GGIcon.dylib` + `ggicon27.metallib`: macOS 27.3 `glassHighlight` and `simplifiedShapeAwareGradientMask` stitchable shaders in `IconRendering`/`RenderBox` plus checked `ISAssetCatalogResource` redirection to bundled `Resources/Icons27/` (override: `/Library/GoldenGate/icons/`, generated by `tools/extract-macos27-icons.py`), loaded into `iconservicesagent` by `GGAppLoader.dylib` and into apps that already load `IconRendering`/`IconServices` |
| Client Live Activity bridges | Voice Memos recording waveform (`VoiceMemosWaveform.m`, `VoiceMemosActivity.swift`) and Screenshot recording countdown/timer/stop (`ScreenshotState.swift`, `ScreenshotActivity.swift`) publishing to `GGIsland` |

## Components

| File | Role |
|---|---|
| `Stage1/Stage1.c` | `GGAppLoader.dylib`, the file `DYLD_INSERT_LIBRARIES` points at. Plain C (libSystem only): non-app processes load nothing more; removes the variable so child processes do not inherit it; apps `dlopen` `GGApp.dylib` from the same directory, the 6 system UI hosts (`Dock`, `ControlCenter`, `NotificationCenter`, `SystemUIServer`, `Spotlight`, `WindowManager`) load only `GGLegibility.dylib` |
| `Sources/Loader.m` | run conditions, kill switch, exclusions, crash guard, log, SPI symbol check, GOT patching |
| `Sources/Spring.swift` | the 27 spring (response, dampingFraction) |
| `Sources/Flex.swift`, `Sources/FlexGlassButton.m` | interactive glass buttons and pure-GOT return-address trampolines gating `MacGlassButton.glass` `.regular`/`.clear` on `interactionState != .disabled` |
| `Sources/Glow.swift` | 27 pointer parameters and the BigGlow/LittleGlow layers (path per 27 `updateGlow`), shared by Flex, ToolbarPress, MenuGlass, and AlertGlow |
| `Sources/WindowControl.swift`, `Sources/WindowControlHook.m` | traffic lights |
| `Sources/Pocket.m` | scroll pocket |
| `Sources/ToolbarPress.swift` | AppKit toolbar press |
| `Sources/SegmentedLens.swift` | Shared AppKit tracking, synchronized `CAPortalLayer` 1.10x label magnification, chromatic accent-pill guard, acceleration-driven scale and drift, and anchor-compensated native `LiftPortalEffect` slide/opacity crossfade. Releasing the pointer lowers the lens independently of the slide. |
| `Sources/SegmentedMaterial.m`, `Sources/SegmentedMaterial.swift` | Checked Intel `Configuration.control` provider and SwiftUI capsule. Applies 27.3 V2 refraction and displacement to the lens only. Missing provider support leaves the native press intact. |
| `Sources/ControlLens.swift` | In-place 27.3 V2 optics (`ControlClearSpec` for `NSSwitch`, `ControlSliderRecipe` for linear `NSSlider`) on 26.6 Aquaduck `_NSCoreHostingView<LiftPortalEffect>.layer` plus `FlexInteraction(.liquidLens)` velocity stretch/drift reusing `GGSegmentFlex`; AppKit + QuartzCore only (0 new SwiftUI SPI imports), skipping circular sliders, custom-drawn `NSSliderCell` subclasses, programmatic setters, Reduce Transparency (optics), and Reduce Motion (stretch) |
| `Sources/AlertGlow.swift` | Attaches 27.3 5% interactive cursor `LittleGlow` (`GGFlexGlow`, no flex/scale growth) inside `_NSAlertPanel`'s native regular `NSGlassView` (26.0 pt corners) for modal alerts and alert sheets, with Reduce Transparency and inactive-window guards |
| `Sources/ServicesRollover.swift` | Backports macOS 27.3 interactive clear `NSGlassEffectView` rollover button for `NSServicesRolloverView` inline image/PDF attachments |
| `Sources/ToolbarConfigGlass.swift` | Backports macOS 27.3 glass sheet surface for `NSToolbarConfigPanel` ("Customize Toolbar..."), keeping Reduce Transparency observer alive across fallback |
| `Sources/Sidebar.m` | 27 sidebar: not floating, icon/text colors per 27 `NSTintConfiguration`, semibold selected row text, flat 27.3 sidebar toolbar buttons (`_sidebarSitsBelowToolbar` / `glassBehavior`), `SidebarRecipe` glass parameters (separate key), App Store style glass search field |
| `Sources/SidebarIcon.swift`, `Sources/SidebarIcon.m` | SwiftUI sidebar icons: a `ColorProvider` picks the environment color. The guarded closure is resolved from `SensoryFeedback.release + 0x620` within loaded SwiftUI TEXT; the App Store search patch uses DesignLibrary's own TEXT + `0x84678` with an exact 19-byte guard |
| `Sources/SidebarUIKit.m` | Catalyst app sidebars like 27: non-floating tab sidebar (abutted background), 27 metrics (radius, platter insets 0, glass background kept), no extra 8 pt top inset, abutted background for split view sidebar columns (`primaryBackgroundStyle` 1 or 2), plus Weather sidebar search bar margins (8 pt) and list clip removal |
| `Sources/SettingsSlider.swift`, `Sources/SettingsSlider.m` | the 27 Liquid Glass slider in the System Settings Appearance pane: `GlassStyleRow` (26.6 pane) returns a rebuilt 27 `GlassStylePicker(.settings)`; drag = preview, release = commit through GGLegibility |
| `Sources/SettingsPreview.swift` | the slider preview like 27 `GlassStylePreviewView`: an Apple Park article scrolling under a glass toolbar, a scroll demo, the "Moof!" easter egg (Oak Ridge) and the Clarus image. Uses `Resources/SettingsPreview/` if present (see below) |
| `Sources/MenuGlass.swift` | 27 interactive menu glass |
| `Sources/MenuIcons.m` | 27.3 AppKit menu image visibility, owner policy, explicit overrides and copy/archive state |
| `Sources/WindowCorners.m` | 27 window corner radius (replaces `-[NSThemeFrame _getCachedWindowCornerRadius]`) |
| `Sources/AppexEnv.m` | injects the loader into extensions launched by a host app (System Settings panes) |
| `Sources/VoiceMemosWaveform.m`, `Sources/VoiceMemosActivity.swift` | Voice Memos Live Activity: creates `RCActivityWaveformProcessor` on 26.6 and publishes the waveform, timer and stop button to `GGIsland` through the Island Activity API (`island/ClientKit/`) |
| `Sources/VoiceMemosViews.swift` | GGApp-owned 27.3 platter metrics and reference rendering; the injected client keeps its AppKit/CALayer implementation for Mac Catalyst |
| `Sources/ScreenshotState.swift`, `Sources/ScreenshotActivity.swift` | Screenshot (`screencaptureui`) Live Activity client: reads native recording session and toolbar countdown and publishes compact/expanded surfaces and stop/cancel actions to `GGIsland` |
| `Legibility/Legibility.m` | `GGLegibility.dylib`: the 27 glass transparency path (receives type 12 coordinated notifications, tracks `NSGlassTintAmount`, injects codes into `glassBackground` filters, `GGGlassSetSystemLegibility` API). Foundation/QuartzCore/SkyLight only (0 AppKit/SwiftUI linkage); Stage 1 loads it into 6 system UI hosts (`Dock`, `ControlCenter`, `NotificationCenter`, `SystemUIServer`, `Spotlight`, `WindowManager`), where it also loads `GGIsland.dylib` (ControlCenter), `GGSpotlight.dylib` (Spotlight), and `GGNotificationUI.dylib` (NotificationCenter) and installs `CenterHUD`, `MissionControl`, `NotificationSuppression`, and `Bento` |
| `Legibility/Recipe27.c`, `Legibility/Recipe.m` | (in `GGLegibility.dylib`) in-app glass 27 recipes at the CA level plus recipe codes (`0..8`, plus Campo Spotlight platters, in-flight Control Center transition-face preservation, and `GG_R_REGULAR` routing for small non-subdued Notification Center buttons); written in `setFilters:`, rewritten when bounds, window or slider change |
| `Legibility/Bento.m`, `Legibility/BentoWindow.m` | (in `GGLegibility.dylib`) 27.3 ControlCenter BentoBox/Solarium request coordination across all 12 retained `25F71..25G450` executables (`GGApp.fastControlCenter`) |
| `Legibility/CenterHUD.m`, `Legibility/MissionControl.m` | (in `GGLegibility.dylib`) Dynamic Island obstruction geometry (`WindowManager` / `Dock`) and Mission Control presentation policy (`Dock`) |
| `Legibility/NotificationSuppression.m` | (in `GGLegibility.dylib`) Notification Center XPC duplicate banner suppression scoped to active Island replacements, with App Sandbox `NSRunningApplication`+`sysctl` liveness checks, `NSKeyedArchiver` `usda` decoding, XPC string sound handling, and AirDrop receive UUID correlation |
| `NotificationUI/NotificationButtons.h`, `NotificationButtons.m`, `NotificationButtons.swift` | `GGNotificationUI.dylib`: weak-linked SwiftUI helper loaded by `GGLegibility.dylib` strictly inside `NotificationCenter.app`; zero-`vm_protect` Swift resilient witness-table hook on `NotificationCenterApp.NotificationButtonStyle : SwiftUI.ButtonStyle` with protocol/struct/field-offset validation (`GGApp.notificationGlassButtons`), leaving 26.6 `NotificationGlassButtonStyle` ("x" close button) untouched |
| `Spotlight/SpotlightEntry.m`, `Spotlight/SpotlightCampo.swift` | `GGSpotlight.dylib`: macOS 27.3 Campo Spotlight UI shell (two-platter dark glass, in-window 64 pt shadow padding + `eventShape` pass-through, 4-finger pinch lifecycle, Dynamic Island morph/detach/redock, and fail-closed `gg_spotlight_validate_wac_vtable` validation of all 8 required + 1 optional `WindowAnimationCoordinator` vtable slots verified across all 12 `Spotlight` executables `25F71..25G450`) |
| `SPI/appendix.swiftinterface` | hand-declared SwiftUICore 26.6 SPI, appended to the SDK interface at build time |
| `build.sh` | builds the five dylibs (`GGAppLoader`, `GGApp`, `GGLegibility`, `GGSpotlight`, `GGNotificationUI`); SwiftUI and GGLegibility's SkyLight imports are weak linked, all 498 GGApp SwiftUI-related imports and 63 GGNotificationUI SwiftUI imports are captured, and consumers check their own symbols/layouts/protocols before use. The offline suite checks the exact reviewed `tests/swiftui-imports.txt` inventory, `GGNotificationUI` imports/`ButtonStyleMp`, and the 12 dynamically resolved DesignLibrary symbols for segmented controls against each retained build |
| `ggapp` | control tool |
| `tests/` | `abi.sh` (all imports on host and retained builds, type sizes), `offline.sh` (retained-image contracts; safe SKIP without apple-bin), `system-ui-offline.py` (Dock, WindowManager, Notification Center and icon framework contracts on all 12 retained builds), `run-tests.sh` (loader, hooks, failures, logs, late shader handshake, spring, glow, recipes), `cli.sh` (control tool), `app.sh <mode>` (explicit GUI capture tests) |

## Build and test

```bash
ggapp/build.sh
```

```bash
ggapp/tests/abi.sh && ggapp/tests/run-tests.sh && ggapp/tests/cli.sh
```

Window tests (they open windows and may take focus): `ggapp/tests/app.sh <mode> [VAR=value...]`, where mode is one of `flex`, `controls`, `lights`, `pocket`, `toolbar`, `segmented`, `segmentedInbox`, `sidebar`, `corners`, `menu`, `legibility`, `recipes`, `settings`, `searchfield`, `glassflip`. For example:

```bash
ggapp/tests/app.sh recipes GG_ABI_FAKE=2
```

`app.sh` runs the test app with `DYLD_INSERT_LIBRARIES` pointing straight at `build/GGApp.dylib` and a temporary settings plist; it does not touch the system. `GG_BUILD=<dir>` selects a separate build directory for `build.sh`, the tests and `ggapp install`.

## Install

```bash
ggapp/ggapp install
```

```bash
ggapp/ggapp session-on
```

`install` copies the dylibs (and `Resources/` if present) to `/Users/Shared/GoldenGate`; `session-on` sets the session `DYLD_INSERT_LIBRARIES` so apps opened afterwards load GGApp. To remove: `ggapp session-off`, then log out. To turn off quickly without removing: `ggapp off`. `ggapp status` prints the settings, the session variable, apps excluded by the crash guard and the last log lines.

## Settings preview resources

The Settings slider preview uses images and string tables from macOS 27 (Apple assets), shipped in `ggapp/Resources/SettingsPreview/`. Without them everything still works: images show a placeholder symbol and texts fall back to their English keys. They were extracted from a macOS 27 system (a mounted macOS 27 IPSW) as follows:

- `apple-park.heic`, `architecture.heic`, `pond.heic`, `rainbow.heic`: the images of the same names in `Assets.car` of `AppearancePreferencesFramework.framework` (load the framework bundle, `-[NSBundle imageForResource:]`, write HEIC).
- `clarus.heic`: the Clarus image of the "Moof!" easter egg, embedded in the 27 `Appearance.appex` binary.
- `Localizable.loctable`: copied from the framework's `Resources`, plus a `<language>.lproj` directory for every language in the table (NSBundle needs them to pick a language for a non-main bundle; each holds an empty `.keep` so git keeps it).

`ggapp install` copies `ggapp/Resources/` next to the installed dylibs; from the build directory the preview reads `../Resources`.

## Settings (global defaults, on by default unless noted)

| Key | Meaning |
|---|---|
| `GGApp.disable` | **off by default**: kill switch, `ggapp off`/`on` |
| `GGApp.flex` | interactive glass buttons |
| `GGApp.flexGlassButton` | makes `.glass`/`.glassProminent` buttons interactive (DesignLibrary GOT patch) |
| `GGApp.trafficLights` | traffic lights |
| `GGApp.pocket` | scroll pocket |
| `GGApp.toolbarPress` | AppKit toolbar press (interactive platter glass) |
| `GGApp.segmentedLens` | 27.3 `NSSegmentedControl` sliding selection pill and `liquidLens` drag bubble |
| `GGApp.controlLens` | 27.3 `liquidLens` clear V2 optics (`ControlClearSpec` / `ControlSliderRecipe`) and velocity stretch/drift for `NSSwitch` and linear `NSSlider` (independent of `GGApp.segmentedLens`, logs `feature controlLens=on\|off`) |
| `GGApp.sidebar` | 27 sidebar (not floating, icon/text colors, semibold selected row text) |
| `GGApp.sidebarGlass` | **off by default**: writes the 27 `SidebarRecipe` glass parameters into the sidebar filter; enable only when the GGGlass shader recognizes this signature |
| `GGApp.sidebarCatalyst` | Catalyst app sidebars (Podcasts, Books...) edge to edge from top to bottom, with a glass background, like macOS 27 |
| `GGApp.settingsSlider` | the 27 Liquid Glass slider in place of the Clear/Tinted row in the Appearance pane (only acts in the pane process, needs `GGApp.appex` and `GGApp.legibility`) |
| `GGApp.settingsMoof` | **unset by default**: like 27, the preview "Moof!" easter egg is enabled only when AKURLBag returns `enableOakRidge = true`; set on/off to force it (clear: `defaults delete -g GGApp.settingsMoof`) |
| `GGApp.windowCorners` | 27 window corner radius |
| `GGApp.alertGlow` | 27.3 5% interactive cursor `LittleGlow` inside `_NSAlertPanel`'s native regular `NSGlassView` for modal alerts and alert sheets (logs `feature alertGlow=on\|off`) |
| `GGApp.servicesRollover` | 27.3 interactive clear glass rollover button on `NSServicesRolloverView` inline image/PDF attachments (logs `feature servicesRollover=on\|off`) |
| `GGApp.toolbarConfigGlass` | 27.3 glass sheet surface for `NSToolbarConfigPanel` ("Customize Toolbar...", logs `feature toolbarConfigGlass=on\|off`) |
| `GGApp.menuGlass` | 27 interactive menu glass |
| `GGApp.menuIcons` | **on by default**: simplified menu icons using AppKit 27.3 visibility; independent of menu glass; reopen apps after changing it |
| `GGApp.appex` | brings ggapp into UI extensions launched by a host app (System Settings panes) |
| `GGApp.legibility` | the 27 glass transparency path in regular apps (loads `GGLegibility.dylib`) |
| `GGApp.appRecipes` | the app computes the glass 27 recipe for each glass and writes the real values plus a recipe code into the filter. Only effective when a GGGlass that understands the codes is running (notify state `com.goldengate.glass.abi` = 2); read at load, reopen apps after changing it |
| `GGApp.systemUI` | installs `GGLegibility.dylib` glass legibility/recipes into Dock, Control Center, Notification Center, SystemUIServer and Spotlight (Stage 1 also loads `GGLegibility.dylib` into `WindowManager`, where `GGApp.island` - not `GGApp.systemUI` - activates `island-obstruction`) |
| `GGApp.notificationGlassButtons` | With `GGApp.systemUI` and `GGApp.appRecipes`, loads `GGNotificationUI.dylib` into `NotificationCenter.app` to restyle `NotificationButtonStyle` text buttons with 27.3 Regular Liquid Glass (logs `feature notificationButtons=on\|off`; defaults to YES) |
| `GGApp.fastControlCenter` | With `GGApp.systemUI`, backport 27.3 request coordination for BentoBox/Solarium across all 12 retained Intel executables (`25F71..25G450`). Each executable UUID has verified five-site instruction signatures, native continuations and class layouts verified offline; other UUIDs fail closed. Abort cancelled presentations before allocation; do not restart an active fade; finish the old fade immediately when a replacement request arrives. Ordinary visible-window closes retain the native 26 animation and its completion. At native fade completion, detach the dismissed window's content before modal cleanup closes it and releases visibility assertions, matching the content teardown order in 27.3's ModuleWindow.close. Do not wait until the later window release, after shared-state reset notifications have already fired. Keep the native synchronous/asynchronous presentation decision and native captured callback; remove only Bento's 100 ms deadline offset on the asynchronous path. Do not bypass the queue boundary to construct a hosting graph inside gesture dispatch. Other menus retain their original deadline. Appearance work captures the producing menu's weak session at enqueue time; a dismissed or deallocated menu cannot publish its queued appearance into a successor that shares the transition coordinator. Capture the position coordinator's window number at enqueue time: work produced with a zero window context must not start an opening animation after a valid context has taken over, matching 27.3's appearance-readiness condition. Live callbacks are not coalesced, and unbound producers keep their native behavior. The session-lifetime guard is a 26 repair, not a claim that 27.3 uses the same callback check. Every opening allocates its native window and hosting view. No window cache, root rebinding, graph-phase reset, click interception/replay, parity coalescing, fixed display-readiness delay or Published-state filtering. Exact UUID and instruction checks fail closed before any patch. Defaults to YES; independent of Dynamic Island. This is a coordination backport, not the 27 SwiftUI renderer, gesture system or spring implementation. |
| Former Bento trial settings | `GGApp.bentoWindowReuse`, `GGApp.bentoCounters`, `GGApp.bentoFocus` and `GGApp.bentoTransition` are no longer read. Stored values cannot re-enable the removed experiments. The Bento timing monitor and experimental counters are removed. |
| `GGApp.island` | GGLegibility loads `GGIsland.dylib` (macOS 27 Dynamic Island, `island/`) into Control Center and also gates `screenRecording` (`screencaptureui`), `island-obstruction` (`WindowManager` / `Dock`), `notification-suppression` (`NotificationCenter`), and `spotlight-dock`; independent of `GGApp.systemUI`, same crash guard |
| `GGApp.iconGlassStyle` | **on by default**: replaces `IconRendering` `glassHighlight` and `simplifiedShapeAwareGradientMask` shaders with the macOS 27.3 versions inside `iconservicesagent` and apps using `IconRendering`/`RenderBox` (zero hardcoded addresses/offsets; checked ObjC encodings; logs `feature iconGlassStyle=on\|off`) |
| `GGApp.iconPack27` | **on by default**: redirects `ISAssetCatalogResource` lookups to `/Library/GoldenGate/icons/` if present, otherwise bundled `Resources/Icons27/` (dev: `ggapp/Resources/Icons27/`, generated via `tools/extract-macos27-icons.py --changed-only`), remapping renamed icon names (e.g. `SystemSettings` -> `Settings`) and falling back to original 26.x catalogs on nil (logs `feature iconPack27=on\|off`) |
| `GGApp.spotlightCampo` | loads `GGSpotlight.dylib` into `Spotlight.app` for the macOS 27.3 Campo two-platter dark glass UI (defaults to YES) |
| `GGApp.spotlightDock` | docks Campo Spotlight to the Dynamic Island with drag-to-detach and redocking (defaults to YES; requires `GGApp.spotlightCampo` and `GGApp.island`) |
| `GGApp.voiceMemosWaveform` | Voice Memos module: publishes the live recording waveform and stop button to `GGIsland` via the Island Activity API (Voice Memos only) |
| `GGApp.logLevel` | **string (`standard` by default)**: `errors`, `standard`, or `verbose`; shared by `GGApp`, `GGLegibility`, `GGSpotlight`, and `GGIsland` |
| `GGApp.uiLanguage` | **string (`en` by default)**: management app UI language (`en` or `vi`) |
| `GGApp.exclude` | **empty array by default**: array of bundle IDs that never load, on top of the default list (loginwindow, Dock, SecurityAgent, Control Center...) |

Set a key with `ggapp set <key> on|off` (for the keys the tool lists) or `defaults write -g GGApp.<key> -bool YES|NO`. Changes apply to apps opened afterwards.

Log: `~/Library/Logs/GoldenGate/ggapp.log` (rotates at 512 KB); sandboxed apps write to `~/Library/Containers/<bundle>/Data/Library/Logs/GoldenGate/`. Crash guard: regular apps clear their counter on normal exit (`atexit`) or after surviving 60 s, and after 3 consecutive crashes create `guard/<bundleID>.excluded` (`ggapp on` clears it); system UI processes use `guard/<AppName>.legibility-boots` with a 60 s `pwrite("0")` reset and an advisory `flock` on a live 3rd launch.

Standalone GGLegibility uses the same `ggapp.log`. Feature status lines are `<date> [<pid>] feature <name>=on|off (<reason>)`; success says `checks passed`. Host-specific features report only in their host. Disabled evaluated features report why they are off. Recipes wait for GGGlass shader ABI 2 and can activate after lazy shader validation completes. Other builds have static verification only; rendered behavior still requires live verification on those systems.

Voice Memos owns its recording UI and stop action in GGApp. Its client opts into generic `replacesMicrophoneActivity` handling so other apps' microphone indicators remain visible. The package configures `group.com.apple.VoiceMemos.shared` in the existing all-user island `activityAppGroups` preference; the island contains no built-in app alias. Without this client, recording receives only the normal microphone AV indicator and privacy dot. `tests/voice-memos.sh` preserves the moved geometry, pixel, ABI, malformed-resource and isolated-fault assertions. The historical WorkflowKit implementation exists only as a test fixture and is never shipped.

Screenshot also publishes a recording activity while `GGApp.island` is enabled. `ScreenshotState.swift` reads the process's native recording session and active toolbar countdown, and `ScreenshotActivity.swift` sends its AppKit surfaces through the existing authenticated Island Activity API. Its stop control calls the current native session; countdown cancellation resolves the native Touch Bar cancel item or the active toolbar's unique accessibility Cancel button. Unsupported native schemas produce no client activity. State, action validation and non-modal rendering regressions are maintained in `tests/screen-recording-tests.swift` and `tests/screen-recording-render-tests.swift`.

## Known limitations

- Menu icons: SwiftUI 26 has no 27.3 per-item label-style visibility producer, so its image requests are preserved unless explicitly overridden. This is not full SwiftUI 27.3 parity. Custom-drawn menus and remote/Carbon/Catalyst consumers have not been verified. View-service bundle defaults are resolved only after NSApplication is running, with a main-bundle fallback on failure; explicit preferences skip the private probe. `tests/menu-icons.sh` checks the AppKit policy, copy/archive, owner precedence, default-on/off setting and `menu-icons-startup.sh` regressions without windows.

- A failed contract disables its feature and any required dependents. Unknown build strings and image UUIDs alone do not disable APP. The optional toolbar style is unavailable on 26.5.x and uses its existing fallback.
- Disabled `.glass` / `.glassProminent` / `.glass(.clear)` buttons no longer bounce when pressed (`FlexGlassButton.m` pure-GOT return-address trampolines gate `.interactive(...)` on `interactionState != .disabled`, leaving `MacEngineeringSearchField` and `UniversalTextField` non-interactive).
- Traffic lights: the highlight is built from `glassHighlight_v2` because `CASDFKeyFillHighlightEffect` draws nothing on 26.6; standard 14x14 glyphs (`Close`, `CloseUnsaved`, `Minimize`, `Zoom`) are bit-identical to 27.3; the 27.3 Increased Contrast color/white-glyph branch and 0.75 pt perceptual Oklab border are implemented in both `GGWindowControl` and `GGWCCatalystHost` (the border is gated on `accessibilityDisplayShouldIncreaseContrast` because macOS 26.6 lacks 27.3's separate `accessibilityDisplayShouldShowBorders` / `_AXInterfaceGetButtonShapesEnabled` API).
- Pocket: top (`edge == 0`) and bottom (`edge == 1`) edges are supported, and `NSTableHeaderView` (`NSBannerView`) plus horizontal `NSRulerView` force `HardPocket`. Left/right pocket creators are `[NOT ON 27.3]` in `NSScrollView` (internal v8 geometry only), and scroll pocket opacity following `NSGlassTintAmount` is `[NOT ON 27.3]`. The QuartzCore 27 blur-fill is rebuilt with three backdrops and uses our own captureOnly backdrop under the content.
- `liquidLens` controls and unported 27 surfaces: `ControlLens.swift` covers AppKit and SwiftUI `NSSwitch` and linear Aquaduck `NSSlider` controls (circular sliders do not have `liquidLens` on 27.3, and custom-drawn `NSSliderCell` subclasses stay native). SwiftUI `.pickerStyle(.segmented)` instantiates `NSSegmentedControl` (covered by `SegmentedLens.swift`); Mac Catalyst `UISegmentedControl` Liquid Lens is already native across all 12 retained 26.x `UIKitCore` builds (`allowFreeSelectionSliding` is still `NO` on 27.3). Modal and sheet `NSAlert` panels already render as 26 pt Liquid Glass on 26.6 (upgraded by `Recipe.m` and given 27.3 5% `LittleGlow` by `AlertGlow.swift`, keeping WindowServer's native alert shadows rather than 27.3's `_NSGlassEffectWindow` child-window host). `NSServicesRolloverView` and `NSToolbarConfigPanel` are backported via `GGApp.servicesRollover` and `GGApp.toolbarConfigGlass`. Non-Spotlight Campo interactive backgrounds (`_NSCampoTextFormattingBackgroundView` / Siri AI; Spotlight's Campo UI is backported separately via `GGSpotlight.dylib`) and the touchscreen-only magnified stoplight glass pill (`NSStoplightZoomUIController`) are not recreated on 26.6.
- Segmented control lens: inset shared tracks remain visible during press and drag, chromatic accent-selected pills (such as Calendar Inbox New/Replied) slide without untinted clear glass so white-on-accent text keeps full contrast, and per-segment `CAPortalLayer` masks plus anchor-compensated native `LiftPortalEffect` crossfades keep moving label edges and selection-pill handoffs aligned across width changes and synchronous tab reloads.
- Toolbar: mouse press only (local monitor + the button tracking loop); the platter scales as a whole layer (27 reshapes the glass, a sub-pixel difference).
- The glow turns off with Reduce Transparency (27 uses Reduce Highlighting Effects, absent on 26.6); no touch (Sidecar) input, drag stretching is ignored (under 0.1% with a mouse).
