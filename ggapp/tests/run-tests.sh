#!/bin/zsh
# Tests the GGApp.dylib loader with the tests/host.m process packaged as an .app in a temporary directory.
# Does not touch global defaults or ~/Library: GG_PREFS (plist replacing the global domain), GG_HOME points at a temporary
# directory. Run after ggapp/build.sh. Exits 1 if any case fails.
set -u
here=${0:A:h}; bdir=${GG_BUILD:-${here:h}/build}; dylib=$bdir/GGApp.dylib   # GG_BUILD: separate build directory, as in build.sh
t=$(mktemp -d /tmp/gg-loader.XXXXXX); fail=0
clang -arch x86_64 -fobjc-arc -O2 -Wall -framework Foundation $here/missioncontrol.m -o $t/missioncontrol-tests || exit 1
$t/missioncontrol-tests || exit 1
clang -arch x86_64 -O2 -Wall $here/bento.m -o $t/bento-tests || exit 1
$t/bento-tests || exit 1
# Optional retained macOS 26.5 - 26.7.5 ControlCenter images: execute patches only in private test mappings.
zsh $here/bento-offline.sh || exit 1
GG_APPLE_BIN=$t/nonexistent-apple-bin zsh $here/bento-offline.sh || exit 1
clang -arch x86_64 -fobjc-arc -O2 -Wall -c ${here:h}/Legibility/BentoWindow.m -o $t/bento-window.o || exit 1
clang -arch x86_64 -O2 -Wall -c $here/bento-window.m -o $t/bento-policy.o || exit 1
swiftc -target x86_64-apple-macos26.0 -parse-as-library -O $here/bento-window.swift $t/bento-window.o $t/bento-policy.o -o $t/bento-window || exit 1
$t/bento-window || exit 1
clang -arch x86_64 -fobjc-arc -O2 -Wall -c $here/centerhud.m -o $t/centerhud.o || exit 1
clang -arch x86_64 -O2 -dynamiclib $here/centerhud-got-target.c -o $t/CenterHUDGOTTarget.dylib || exit 1
swiftc -target x86_64-apple-macos26.0 -O -o $t/centerhud-tests -framework Foundation -framework CoreGraphics \
    ${here:h:h}/island/Sources/Metrics.swift ${here:h:h}/island/Sources/ObstructionGeometry.swift $t/centerhud.o || exit 1
$t/centerhud-tests $t/CenterHUDGOTTarget.dylib || exit 1
ok() { print "OK  $1"; }
bad() { print "FAIL $1 (got: $2)"; fail=1; }
mkapp() {   # mkapp <.app directory> <bundle id>
    mkdir -p $1/Contents/MacOS
    cp $t/host $1/Contents/MacOS/host
    cat > $1/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string><key>CFBundleExecutable</key><string>host</string>
</dict></plist>
P
    codesign -f -s - $1 2>/dev/null
}
clang -arch x86_64 -fobjc-arc -framework Foundation -o $t/host $here/host.m || exit 1
mkapp $t/Host.app vn.gg.host
mkapp $t/Excl.app vn.gg.excluded
prefs=$t/prefs.plist
defaults write $prefs GGApp.exclude -array vn.gg.excluded
run() {   # run <app binary> [VAR=value...]; prints the state
    local bin=$1; shift
    env GG_PREFS=$prefs GG_HOME=$t/home GG_FAKE_BUILD=25G72 "$@" DYLD_INSERT_LIBRARIES=$dylib $bin 2>/dev/null | sed -n 's/^GGAPP://p'
}
H=$t/Host.app/Contents/MacOS/host
s=$(run $H); [ "$s" = active ] && ok "normal run -> active" || bad "normal" "$s"
[ ! -f $t/home/Library/Logs/GoldenGate/guard/vn.gg.host.crashes ] && ok "normal exit leaves no crash history" || bad "guard after exit" "file remains"
grep -q "vn.gg.host" $t/home/Library/Logs/GoldenGate/ggapp.log 2>/dev/null && ok "log written" || bad "log" "missing"
s=$(run $H GG_FAKE_BUILD=25G71); [ "$s" = active ] && ok "build string does not gate compatible features" || bad "build-independent activation" "$s"
s=$(run $t/host); [ "$s" = inactive:nobundle ] && ok "not an .app -> no hooks" || bad "nobundle" "$s"
s=$(run $t/Excl.app/Contents/MacOS/host); [ "$s" = inactive:excluded ] && ok "app.exclude -> no hooks" || bad "excluded" "$s"
defaults write $prefs GGApp.disable -bool YES
s=$(run $H); [ "$s" = inactive:disabled ] && ok "GGApp.disable -> no hooks" || bad "disabled" "$s"
defaults write $prefs GGApp.disable -bool NO
s=$(run $H HOST_TWICE=1); [ "$s" = active ] && ok "installing hooks twice does not crash" || bad "twice" "$s"
for i in 1 2 3 4; do run $H HOST_EXIT=1 >/dev/null; done
s=$(run $H); [ "$s" = active ] && ok "4 early sudden-termination exits -> not excluded" || bad "early exit excluded" "$s"
# Swift fatalError style trap (SIGILL): the handler must record once and let the process die, not loop forever
# (SA_RESETHAND does not apply to SIGILL/SIGTRAP). Real run (no GG_GUARD_TEST), 10 s limit; deletes the host crash
# reports this case produces.
touch $t/mark
env GG_PREFS=$prefs GG_HOME=$t/home-trap GG_FAKE_BUILD=25G72 HOST_TRAP=1 DYLD_INSERT_LIBRARIES=$dylib perl -e 'alarm 10; exec @ARGV' $H >/dev/null 2>&1; rc=$?
[ $rc -eq 132 ] && [ "$(wc -c < $t/home-trap/Library/Logs/GoldenGate/guard/vn.gg.host.crashes 2>/dev/null | tr -d ' ')" = 1 ] \
    && ok "SIGILL trap: records 1 crash then dies, no hang" || bad "SIGILL trap" "exit code $rc (142 = hung until the 10 s limit), $(wc -c < $t/home-trap/Library/Logs/GoldenGate/guard/vn.gg.host.crashes 2>/dev/null) bytes"
sleep 2; find ~/Library/Logs/DiagnosticReports -name 'host-*' -newer $t/mark -delete 2>/dev/null
for i in 1 2 3; do run $H HOST_CRASH=1 GG_GUARD_TEST=1 >/dev/null; done
[ "$(wc -c < $t/home/Library/Logs/GoldenGate/guard/vn.gg.host.crashes 2>/dev/null | tr -d ' ')" = 3 ] && ok "handler records 3 crashes (SIGABRT)" || bad "crash count" "$(ls $t/home/Library/Logs/GoldenGate/guard/)"
s=$(run $H); [ "$s" = inactive:guard ] && ok "3 consecutive crashes -> self-excluded" || bad "guard" "$s"
[ -f $t/home/Library/Logs/GoldenGate/guard/vn.gg.host.excluded ] && ok ".excluded file exists" || bad "excluded file" "missing"
# A sandboxed app reads the real global defaults (must be active when GGApp.disable is not set on the machine).
mkdir -p $t/sb; mkapp $t/sb/SB.app vn.gg.sandbox
print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > $t/sb.ent
codesign -f -s - --entitlements $t/sb.ent $t/sb/SB.app 2>/dev/null
s=$(DYLD_INSERT_LIBRARIES=$dylib GG_FAKE_BUILD=25G72 $t/sb/SB.app/Contents/MacOS/host 2>/dev/null | sed -n 's/^GGAPP://p')
[ "$s" = active ] && ok "sandboxed app reads settings -> active" || bad "sandbox" "${s:-did not run}"
rm -rf ~/Library/Containers/vn.gg.sandbox 2>/dev/null
# Stage 1 loader (GGAppLoader.dylib, next to GGApp.dylib in build/): only apps load GGApp.dylib; the variable is removed.
loader=$bdir/GGAppLoader.dylib
wm=$t/WindowManager.app/Contents/MacOS/WindowManager
mkdir -p ${wm:h}
clang -arch x86_64 -fobjc-arc -O2 -framework Foundation -framework CoreGraphics \
    -F/System/Library/PrivateFrameworks -framework SkyLight -o $wm $here/centerhud-windowmanager.m || exit 1
native_wm=$($wm)
GG_TEST_GUARD_RESET=1 GG_PREFS=$t/wm-guard.plist GG_HOME=$t/wm-guard DYLD_INSERT_LIBRARIES=$loader $wm >$t/wm-guard.log 2>&1 &
guard_pid=$!
mkdir -p $t/wm-third/Library/Logs/GoldenGate/guard
printf 2 >$t/wm-third/Library/Logs/GoldenGate/guard/WindowManager.app.legibility-boots
GG_TEST_GUARD_RESET=3 GG_PREFS=$t/wm-third.plist GG_HOME=$t/wm-third DYLD_INSERT_LIBRARIES=$loader $wm >$t/wm-third.log 2>&1 &
third_pid=$!
wm_result=$(env GG_PREFS=$prefs GG_HOME=$t/wm-on DYLD_INSERT_LIBRARIES=$loader $wm 2>/dev/null)
[[ "$wm_result" == *"GGAPP:nodylib"* ]] && ok "WindowManager uses lightweight system loader" || bad "WindowManager loader" "$wm_result"
grep -q 'feature island-obstruction=on (checks passed)' $t/wm-on/Library/Logs/GoldenGate/ggapp.log \
    && ok "WindowManager import patched before first executable query" || bad "WindowManager early geometry import" "$wm_result"
if [[ "$native_wm" == *"OBSTRUCTION:0:0.0"* && "$native_wm" == *"SYNTHETIC:yes"* ]]; then
    [[ "$wm_result" == *"OBSTRUCTION:0:41.0"* ]] && ok "WindowManager fixture receives physical envelope" || bad "WindowManager physical envelope" "$wm_result"
else
    [[ "$wm_result" == "$native_wm" ]] && ok "WindowManager preserves native or unsupported display geometry" || bad "WindowManager geometry preservation" "$wm_result"
fi
defaults write $prefs GGApp.island -bool NO
wm_result=$(env GG_PREFS=$prefs GG_HOME=$t/wm-off DYLD_INSERT_LIBRARIES=$loader $wm 2>/dev/null)
[[ "$wm_result" == "$native_wm" ]] && ok "disabled Island preserves native obstruction" || bad "disabled Island geometry" "$wm_result"
defaults delete $prefs GGApp.island
legacy_dock=$t/Dock.app/Contents/MacOS/Dock
mkdir -p ${legacy_dock:h}
cp $wm $legacy_dock
legacy_result=$(env GG_PREFS=$prefs GG_HOME=$t/dock-geometry DYLD_INSERT_LIBRARIES=$loader $legacy_dock 2>/dev/null)
if [[ "$native_wm" == *"OBSTRUCTION:0:0.0"* && "$native_wm" == *"SYNTHETIC:yes"* ]]; then
    [[ "$legacy_result" == *"OBSTRUCTION:0:41.0"* ]] && ok "legacy Dock fixture receives physical envelope" || bad "legacy Dock geometry" "$legacy_result"
else
    [[ "$legacy_result" == "$native_wm" ]] && ok "legacy Dock preserves native geometry" || bad "legacy Dock geometry preservation" "$legacy_result"
fi
grep -q 'feature island-obstruction=on (checks passed)' $t/dock-geometry/Library/Logs/GoldenGate/ggapp.log \
    && ok "legacy Dock uses same scoped geometry adapter" || bad "legacy Dock geometry import" "$legacy_result"
st1() { env GG_PREFS=$prefs GG_HOME=$t/home-st1 GG_FAKE_BUILD=25G72 DYLD_INSERT_LIBRARIES=$loader $1 2>/dev/null | tr '\n' ' '; }
s=$(st1 $H); [[ "$s" == *"GGAPP:active"*"ENV:removed"* ]] && ok "stage 1 loader: app -> loads GGApp, removes the variable" || bad "stage 1 app" "$s"
s=$(st1 $t/host); [[ "$s" == *"GGAPP:nodylib"*"ENV:removed"* ]] && ok "stage 1 loader: not an app -> does not load GGApp" || bad "stage 1 non-app" "$s"
# .appex: only UI extension points (System Settings panes) load; binary plist as on the real system.
mkappex() {   # mkappex <.appex directory> <bundle id> <extension point>
    mkdir -p $1/Contents/MacOS; cp $t/host $1/Contents/MacOS/host
    defaults write $1/Contents/Info.plist CFBundleIdentifier $2
    defaults write $1/Contents/Info.plist CFBundleExecutable host
    defaults write $1/Contents/Info.plist EXAppExtensionAttributes -dict EXExtensionPointIdentifier $3
    plutil -convert binary1 $1/Contents/Info.plist
    codesign -f -s - $1 2>/dev/null
}
mkappex $t/Pane.appex vn.gg.pane com.apple.Settings.extension.ui
mkappex $t/Thumb.appex vn.gg.thumb com.apple.quicklook.thumbnail.secure
s=$(st1 $t/Pane.appex/Contents/MacOS/host); [[ "$s" == *"GGAPP:active"* ]] && ok "stage 1 loader: Settings pane appex -> loads GGApp" || bad "appex pane" "$s"
s=$(st1 $t/Thumb.appex/Contents/MacOS/host); [[ "$s" == *"GGAPP:nodylib"* ]] && ok "stage 1 loader: background appex (thumbnail) -> not loaded" || bad "background appex" "$s"
defaults write $prefs GGApp.appex -bool NO
s=$(st1 $t/Pane.appex/Contents/MacOS/host); [[ "$s" == *"GGAPP:inactive:appex"* ]] && ok "GGApp.appex NO -> appex not hooked" || bad "GGApp.appex" "$s"
defaults delete $prefs GGApp.appex
# GGLegibility.dylib: regular apps load it through GGApp (GGApp.legibility, on by default);
# Dock, Control Center, Notification Center, SystemUIServer load only GGLegibility (no AppKit); GGApp.systemUI on by default.
s=$(st1 $H); [[ "$s" == *"GGAPP:active"*"LEG:installed"* ]] && ok "regular app: loads GGApp and GGLegibility" || bad "regular app legibility" "$s"
defaults write $prefs GGApp.legibility -bool NO
s=$(st1 $H); [[ "$s" == *"LEG:nolib"* ]] && ok "GGApp.legibility NO -> regular app does not load GGLegibility" || bad "GGApp.legibility" "$s"
defaults delete $prefs GGApp.legibility
mkdir -p $t/sys; mkapp $t/sys/Dock.app com.apple.dock
s=$(st1 $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" == *"GGAPP:nodylib"*"LEG:installed"*"APPKIT:no"* ]] \
    && ok "Dock, no systemUI key: installs GGLegibility by default" || bad "Dock systemUI default" "$s"
defaults write $prefs GGApp.systemUI -bool NO
s=$(st1 $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" == *"LEG:systemui:off"*"APPKIT:no"* ]] \
    && ok "Dock, systemUI NO: not installed" || bad "Dock systemUI NO" "$s"
defaults write $prefs GGApp.systemUI -bool YES
s=$(st1 $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" == *"GGAPP:nodylib"*"LEG:installed"*"APPKIT:no"* ]] \
    && ok "Dock, systemUI on: installs GGLegibility, no GGApp, no AppKit" || bad "Dock systemUI on" "$s"
# Spotlight 27 is built with NSGlassEffectView so it follows the slider; GGApp excludes com.apple.Spotlight, so it takes the systemUI path.
mkapp $t/sys/Spotlight.app com.apple.Spotlight
s=$(st1 $t/sys/Spotlight.app/Contents/MacOS/host); [[ "$s" == *"GGAPP:nodylib"*"LEG:installed"*"APPKIT:no"* ]] \
    && ok "Spotlight, systemUI on: installs GGLegibility, no GGApp" || bad "Spotlight systemUI on" "$s"
defaults write $prefs GGApp.disable -bool YES
s=$(st1 $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" == *"LEG:systemui:off"* ]] && ok "Dock, GGApp.disable: not installed" || bad "Dock disable" "$s"
defaults delete $prefs GGApp.disable
# Crash guard of the systemUI mode (not via GGApp): after 3 consecutive launches that do not live past 60 s it stops
# installing (launchd relaunches a dead Dock at once, so without a guard it would crash forever). ggapp on clears the guard directory.
rm -rf $t/home-st1/Library/Logs/GoldenGate/guard
for i in 1 2 3; do st1 $t/sys/Dock.app/Contents/MacOS/host >/dev/null; done
s=$(st1 $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" == *"LEG:systemui:guard"* ]] && ok "Dock: 3 consecutive early deaths -> guard, not installed" || bad "Dock guard" "$s"
rm -rf $t/home-st1/Library/Logs/GoldenGate/guard
s=$(st1 $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" == *"LEG:installed"* ]] && ok "Dock: clearing the guard reinstalls" || bad "Dock after clearing guard" "$s"
# Dynamic Island: in ControlCenter GGLegibility also loads GGIsland.dylib from its directory (GGApp.island, default YES,
# independent of GGApp.systemUI; same crash guard). A fake GGIsland.dylib prints a line from its constructor.
mkdir -p $t/islib && cp $loader $bdir/GGApp.dylib $bdir/GGLegibility.dylib $t/islib/
print '#include <stdio.h>\n__attribute__((constructor)) static void f(void) { printf("ISLAND:loaded\\n"); fflush(stdout); }' > $t/fakeisland.c
clang -arch x86_64 -dynamiclib -o $t/islib/GGIsland.dylib $t/fakeisland.c
mkapp $t/sys/ControlCenter.app com.apple.controlcenter
isl() { env GG_PREFS=$prefs GG_HOME=$t/home-isl GG_FAKE_BUILD=25G72 DYLD_INSERT_LIBRARIES=$t/islib/GGAppLoader.dylib $1 2>/dev/null | tr '\n' ' '; }
s=$(isl $t/sys/ControlCenter.app/Contents/MacOS/host); [[ "$s" == *"ISLAND:loaded"*"GGAPP:nodylib"* ]] && ok "ControlCenter -> loads GGIsland, no GGApp" || bad "island in ControlCenter" "$s"
grep -q 'feature fastControlCenter=off (ControlCenter UUID mismatch: ' $t/home-isl/Library/Logs/GoldenGate/ggapp.log \
    && ok "BentoBox rejects a different executable UUID" || bad "BentoBox UUID guard" "$s"
defaults write $prefs GGApp.fastControlCenter -bool NO
env GG_PREFS=$prefs GG_HOME=$t/home-bento-off GG_FAKE_BUILD=25G72 DYLD_INSERT_LIBRARIES=$t/islib/GGAppLoader.dylib \
    $t/sys/ControlCenter.app/Contents/MacOS/host >/dev/null 2>&1
grep -q 'feature fastControlCenter=off (disabled in settings)' $t/home-bento-off/Library/Logs/GoldenGate/ggapp.log \
    && ok "BentoBox independent kill switch" || bad "BentoBox preference" "$s"
defaults delete $prefs GGApp.fastControlCenter
s=$(isl $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" != *"ISLAND"* ]] && ok "Dock -> no GGIsland" || bad "island in Dock" "$s"
s=$(isl $H); [[ "$s" != *"ISLAND"* ]] && ok "regular app -> no GGIsland" || bad "island in regular app" "$s"
defaults write $prefs GGApp.systemUI -bool NO
s=$(isl $t/sys/ControlCenter.app/Contents/MacOS/host); [[ "$s" == *"ISLAND:loaded"* ]] && ok "GGApp.systemUI NO -> GGIsland still loads" || bad "island with systemUI NO" "$s"
defaults delete $prefs GGApp.systemUI; defaults write $prefs GGApp.island -bool NO
s=$(isl $t/sys/ControlCenter.app/Contents/MacOS/host); [[ "$s" != *"ISLAND"* ]] && ok "GGApp.island NO -> no GGIsland" || bad "island setting" "$s"
defaults delete $prefs GGApp.island; defaults write $prefs GGApp.disable -bool YES
s=$(isl $t/sys/ControlCenter.app/Contents/MacOS/host); [[ "$s" != *"ISLAND"* ]] && ok "GGApp.disable -> no GGIsland" || bad "island disable" "$s"
defaults delete $prefs GGApp.disable
rm -rf $t/home-isl; for i in 1 2 3; do isl $t/sys/ControlCenter.app/Contents/MacOS/host >/dev/null; done
s=$(isl $t/sys/ControlCenter.app/Contents/MacOS/host); [[ "$s" != *"ISLAND"* ]] && ok "ControlCenter: 3 early deaths -> guard, no GGIsland" || bad "island guard" "$s"
defaults delete $prefs GGApp.systemUI
mkapp $t/sys/NotificationCenter.app com.apple.notificationcenter
defaults write $prefs GGApp.island -bool NO
rm -rf $t/home-nc-off && env GG_PREFS=$prefs GG_HOME=$t/home-nc-off GG_FAKE_BUILD=25G72 DYLD_INSERT_LIBRARIES=$t/islib/GGAppLoader.dylib $t/sys/NotificationCenter.app/Contents/MacOS/host >/dev/null 2>&1 || true
grep -q 'feature notification-suppression=off (disabled in settings)' $t/home-nc-off/Library/Logs/GoldenGate/ggapp.log \
    && ok "NotificationCenter, GGApp.island NO -> notification-suppression off" || bad "NotificationCenter island off" "$(cat $t/home-nc-off/Library/Logs/GoldenGate/ggapp.log 2>/dev/null)"
defaults delete $prefs GGApp.island
# Spotlight Campo shell: in Spotlight.app GGLegibility loads GGSpotlight.dylib from its directory (GGApp.spotlightCampo,
# default YES, independent of GGApp.systemUI; same crash guard). A fake GGSpotlight.dylib prints a line from its constructor.
mkdir -p $t/splib && cp $loader $bdir/GGApp.dylib $bdir/GGLegibility.dylib $t/splib/
print '#include <stdio.h>\n__attribute__((constructor)) static void f(void) { printf("SPOTLIGHT:loaded\\n"); fflush(stdout); }' > $t/fakespotlight.c
clang -arch x86_64 -dynamiclib -o $t/splib/GGSpotlight.dylib $t/fakespotlight.c
spl() { env GG_PREFS=$prefs GG_HOME=$t/home-spl GG_FAKE_BUILD=25G72 GG_SPOTLIGHT_FORCE_LOAD=1 DYLD_INSERT_LIBRARIES=$t/splib/GGAppLoader.dylib $1 2>/dev/null | tr '\n' ' '; }
s=$(spl $t/sys/Spotlight.app/Contents/MacOS/host); [[ "$s" == *"SPOTLIGHT:loaded"*"GGAPP:nodylib"* ]] && ok "Spotlight -> loads GGSpotlight, no GGApp" || bad "spotlight in Spotlight" "$s"
s=$(spl $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" != *"SPOTLIGHT"* ]] && ok "Dock -> no GGSpotlight" || bad "spotlight in Dock" "$s"
defaults write $prefs GGApp.systemUI -bool NO
s=$(spl $t/sys/Spotlight.app/Contents/MacOS/host); [[ "$s" == *"SPOTLIGHT:loaded"* ]] && ok "GGApp.systemUI NO -> GGSpotlight still loads" || bad "spotlight with systemUI NO" "$s"
defaults delete $prefs GGApp.systemUI; defaults write $prefs GGApp.spotlightCampo -bool NO
rm -rf $t/home-spl-off
s=$(env GG_PREFS=$prefs GG_HOME=$t/home-spl-off GG_FAKE_BUILD=25G72 GG_SPOTLIGHT_FORCE_LOAD=1 DYLD_INSERT_LIBRARIES=$t/splib/GGAppLoader.dylib $t/sys/Spotlight.app/Contents/MacOS/host 2>/dev/null | tr '\n' ' ')
[[ "$s" != *"SPOTLIGHT"* ]] && ok "GGApp.spotlightCampo NO -> no GGSpotlight" || bad "spotlightCampo setting" "$s"
grep -q 'feature spotlightCampo=off (disabled in settings)' $t/home-spl-off/Library/Logs/GoldenGate/ggapp.log \
    && ok "Spotlight, GGApp.spotlightCampo NO -> logs spotlightCampo=off" || bad "spotlightCampo off log" "$(cat $t/home-spl-off/Library/Logs/GoldenGate/ggapp.log 2>/dev/null)"
defaults delete $prefs GGApp.spotlightCampo; defaults write $prefs GGApp.disable -bool YES
s=$(spl $t/sys/Spotlight.app/Contents/MacOS/host); [[ "$s" != *"SPOTLIGHT"* ]] && ok "GGApp.disable -> no GGSpotlight" || bad "spotlight disable" "$s"
defaults delete $prefs GGApp.disable
rm -rf $t/home-spl; for i in 1 2 3; do spl $t/sys/Spotlight.app/Contents/MacOS/host >/dev/null; done
s=$(spl $t/sys/Spotlight.app/Contents/MacOS/host); [[ "$s" != *"SPOTLIGHT"* ]] && ok "Spotlight: 3 early deaths -> guard, no GGSpotlight" || bad "spotlight guard" "$s"
# Notification Center glass text buttons: in NotificationCenter.app GGLegibility loads GGNotificationUI.dylib from its
# directory (gated on GGApp.systemUI, GGApp.appRecipes, GGApp.notificationGlassButtons, and the systemUI crash guard).
mkdir -p $t/nclib && cp $loader $bdir/GGApp.dylib $bdir/GGLegibility.dylib $t/nclib/
print '#include <stdio.h>\n__attribute__((constructor)) static void f(void) { printf("NOTIFUI:loaded\\n"); fflush(stdout); }' > $t/fakenotifui.c
clang -arch x86_64 -dynamiclib -o $t/nclib/GGNotificationUI.dylib $t/fakenotifui.c
ncui() { env GG_PREFS=$prefs GG_HOME=$t/home-ncui GG_FAKE_BUILD=25G72 GG_NOTIF_UI_FORCE_LOAD=1 DYLD_INSERT_LIBRARIES=$t/nclib/GGAppLoader.dylib $1 2>/dev/null | tr '\n' ' '; }
s=$(ncui $t/sys/NotificationCenter.app/Contents/MacOS/host); [[ "$s" == *"NOTIFUI:loaded"*"GGAPP:nodylib"* ]] && ok "NotificationCenter -> loads GGNotificationUI, no GGApp" || bad "notifui in NotificationCenter" "$s"
s=$(ncui $t/sys/Dock.app/Contents/MacOS/host); [[ "$s" != *"NOTIFUI"* ]] && ok "Dock -> no GGNotificationUI" || bad "notifui in Dock" "$s"
defaults write $prefs GGApp.systemUI -bool NO
rm -rf $t/home-ncui-sys
s=$(env GG_PREFS=$prefs GG_HOME=$t/home-ncui-sys GG_FAKE_BUILD=25G72 GG_NOTIF_UI_FORCE_LOAD=1 DYLD_INSERT_LIBRARIES=$t/nclib/GGAppLoader.dylib $t/sys/NotificationCenter.app/Contents/MacOS/host 2>/dev/null | tr '\n' ' ')
[[ "$s" != *"NOTIFUI"* ]] && ok "GGApp.systemUI NO -> no GGNotificationUI" || bad "notifui systemUI NO" "$s"
grep -q 'feature notificationButtons=off (systemUI disabled in settings)' $t/home-ncui-sys/Library/Logs/GoldenGate/ggapp.log \
    && ok "NotificationCenter, GGApp.systemUI NO -> logs notificationButtons=off" || bad "notifui systemUI off log" "$(cat $t/home-ncui-sys/Library/Logs/GoldenGate/ggapp.log 2>/dev/null)"
defaults delete $prefs GGApp.systemUI; defaults write $prefs GGApp.appRecipes -bool NO
rm -rf $t/home-ncui-rec
s=$(env GG_PREFS=$prefs GG_HOME=$t/home-ncui-rec GG_FAKE_BUILD=25G72 GG_NOTIF_UI_FORCE_LOAD=1 DYLD_INSERT_LIBRARIES=$t/nclib/GGAppLoader.dylib $t/sys/NotificationCenter.app/Contents/MacOS/host 2>/dev/null | tr '\n' ' ')
[[ "$s" != *"NOTIFUI"* ]] && ok "GGApp.appRecipes NO -> no GGNotificationUI" || bad "notifui appRecipes NO" "$s"
grep -q 'feature notificationButtons=off (appRecipes disabled in settings)' $t/home-ncui-rec/Library/Logs/GoldenGate/ggapp.log \
    && ok "NotificationCenter, GGApp.appRecipes NO -> logs notificationButtons=off" || bad "notifui appRecipes off log" "$(cat $t/home-ncui-rec/Library/Logs/GoldenGate/ggapp.log 2>/dev/null)"
defaults delete $prefs GGApp.appRecipes; defaults write $prefs GGApp.notificationGlassButtons -bool NO
rm -rf $t/home-ncui-off
s=$(env GG_PREFS=$prefs GG_HOME=$t/home-ncui-off GG_FAKE_BUILD=25G72 GG_NOTIF_UI_FORCE_LOAD=1 DYLD_INSERT_LIBRARIES=$t/nclib/GGAppLoader.dylib $t/sys/NotificationCenter.app/Contents/MacOS/host 2>/dev/null | tr '\n' ' ')
[[ "$s" != *"NOTIFUI"* ]] && ok "GGApp.notificationGlassButtons NO -> no GGNotificationUI" || bad "notifui toggle NO" "$s"
grep -q 'feature notificationButtons=off (disabled in settings)' $t/home-ncui-off/Library/Logs/GoldenGate/ggapp.log \
    && ok "NotificationCenter, GGApp.notificationGlassButtons NO -> logs notificationButtons=off" || bad "notifui toggle off log" "$(cat $t/home-ncui-off/Library/Logs/GoldenGate/ggapp.log 2>/dev/null)"
defaults delete $prefs GGApp.notificationGlassButtons; defaults write $prefs GGApp.disable -bool YES
s=$(ncui $t/sys/NotificationCenter.app/Contents/MacOS/host); [[ "$s" != *"NOTIFUI"* ]] && ok "GGApp.disable -> no GGNotificationUI" || bad "notifui disable" "$s"
defaults delete $prefs GGApp.disable
rm -rf $t/home-ncui; for i in 1 2 3; do ncui $t/sys/NotificationCenter.app/Contents/MacOS/host >/dev/null; done
s=$(ncui $t/sys/NotificationCenter.app/Contents/MacOS/host); [[ "$s" != *"NOTIFUI"* ]] && ok "NotificationCenter: 3 early deaths -> guard, no GGNotificationUI" || bad "notifui guard" "$s"
# The host app injects DYLD_INSERT_LIBRARIES (GGAppLoader in the same directory) into the extension launch configuration (AppexEnv.m).
s=$(env GG_PREFS=$prefs GG_HOME=$t/home-ax GG_FAKE_BUILD=25G72 HOST_APPEXENV=1 DYLD_INSERT_LIBRARIES=$dylib $H 2>/dev/null | sed -n 's/^APPEXENV://p')
L=${dylib:h:A}/GGAppLoader.dylib
[ "$s" = "$L|/x.dylib:$L|v|no duplicate" ] && ok "host app injects the loader into the extension environment (keeps other libraries, no duplicate)" || bad "appex env injection" "$s"
# Spring 27 (Sources/Spring.swift).
cp $here/spring.swift $t/main.swift
swiftc -o $t/spring $t/main.swift ${here:h}/Sources/Spring.swift 2>$t/err && $t/spring || { cat $t/err; fail=1; }
# The two 27 glow layers (Sources/Glow.swift).
mkdir -p $t/glow && cp $here/glow.swift $t/glow/main.swift
swiftc -o $t/glowtest $t/glow/main.swift ${here:h}/Sources/Spring.swift ${here:h}/Sources/Glow.swift 2>$t/err && $t/glowtest || { cat $t/err; fail=1; }
# Segmented control 27.3 sliding pill and liquidLens physics (Sources/SegmentedLens.swift).
mkdir -p $t/seglens && cp $here/segmented_lens.swift $t/seglens/main.swift
swiftc -o $t/seglenstest $t/seglens/main.swift ${here:h}/Sources/Spring.swift ${here:h}/Sources/SegmentedLens.swift 2>$t/err && $t/seglenstest || { cat $t/err; fail=1; }
# GGLegibility.dylib (27 slider path): cases in tests/legibility.m.
clang -arch x86_64 -fobjc-arc -framework Foundation -framework CoreGraphics -I ${here:h}/Legibility $bdir/GGLegibility.dylib \
    -o $t/legibility $here/legibility.m 2>$t/err \
    && env GG_PREFS=$t/leg.plist GG_HOME=$t/home-leg DYLD_LIBRARY_PATH=$bdir $t/legibility || { cat $t/err; fail=1; }
# In-app glass 27 recipe and recipe codes: tests/recipe.m.
clang -arch x86_64 -fobjc-arc -framework Foundation -I ${here:h}/Legibility $bdir/GGLegibility.dylib \
    -o $t/recipe $here/recipe.m 2>$t/err && DYLD_LIBRARY_PATH=$bdir $t/recipe || { cat $t/err; fail=1; }
# Notification Center duplicate suppression in GGLegibility.dylib (Foundation-only, no AppKit).
clang -arch x86_64 -fobjc-arc -framework Foundation -I ${here:h}/Legibility $bdir/GGLegibility.dylib \
    -o $t/nc_suppress $here/notification-suppression-tests.m 2>$t/err \
    && env GG_HOME=$t/home-nc DYLD_LIBRARY_PATH=$bdir $t/nc_suppress || { cat $t/err; fail=1; }
python3 $here/duplicate-suppression-offline.py || fail=1
GG_APPLE_BIN=$t/nonexistent-apple-bin python3 $here/duplicate-suppression-offline.py || fail=1
# Dock, WindowManager, NotificationCenter and icon framework contracts on every retained build.
GG_BUILD=$bdir python3 $here/system-ui-offline.py || fail=1
GG_APPLE_BIN=$t/nonexistent-apple-bin python3 $here/system-ui-offline.py || fail=1
# WindowControlHook updateBezelConfiguration: 64-bit return ABI and side effects: tests/wc_hook.m.
clang -arch x86_64 -fobjc-arc -framework Foundation -framework AppKit $bdir/GGApp.dylib \
    -o $t/wc_hook $here/wc_hook.m 2>$t/err && DYLD_LIBRARY_PATH=$bdir $t/wc_hook || { cat $t/err; fail=1; }
# Traffic lights 27.3 parity unit checks (Sources/WindowControl.swift): tests/wc_273.swift.
mkdir -p $t/wc273 && cp $here/wc_273.swift $t/wc273/main.swift
swiftc -target x86_64-apple-macos26.0 -O -I $bdir/fake -Xlinker -weak_framework -Xlinker SwiftUI -framework AppKit \
    -o $t/wc_273 $t/wc273/main.swift ${here:h}/Sources/WindowControl.swift ${here:h}/Sources/Spring.swift 2>$t/err && $t/wc_273 || { cat $t/err; fail=1; }
# Catalyst sidebar hooks including UISplitViewController primaryBackgroundStyle 1 (Books) and 2 (FaceTime): tests/sidebar_uikit.m.
clang -arch x86_64 -fobjc-arc -framework Foundation -framework AppKit $bdir/GGApp.dylib \
    -o $t/sidebar_uikit $here/sidebar_uikit.m 2>$t/err && DYLD_LIBRARY_PATH=$bdir $t/sidebar_uikit || { cat $t/err; fail=1; }
zsh $here/compatibility.sh || fail=1
zsh $here/menu-icons.sh || fail=1
zsh $here/voice-memos.sh || fail=1
zsh $here/spotlight.sh || fail=1
zsh $here/notification-buttons.sh || fail=1
zsh $here/control-lens.sh || fail=1
zsh $here/alert-glow.sh || fail=1
zsh $here/flex-glass-button.sh || fail=1
zsh $here/services-rollover.sh || fail=1
zsh $here/toolbar-config-glass.sh || fail=1
zsh $here/pocket-273.sh || fail=1
zsh $here/icon-tests.sh || fail=1
zsh $here/cli.sh || fail=1
clang -arch x86_64 -fobjc-arc -framework Foundation -framework QuartzCore -I ${here:h}/Legibility $bdir/GGLegibility.dylib \
    -o $t/handshake $here/handshake.m 2>$t/err && env GG_HOME=$t/handshake-home GG_PREFS=$t/handshake.plist \
    DYLD_LIBRARY_PATH=$bdir $t/handshake || { cat $t/err; fail=1; }
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation -o $t/handshake-fault.dylib $here/fail_interpose.c 2>$t/err \
    && env HANDSHAKE_FOREGROUND=1 GG_FAIL_CLASS=CABackdropLayer GG_HOME=$t/foreground-home GG_PREFS=$t/foreground.plist \
    DYLD_INSERT_LIBRARIES=$t/handshake-fault.dylib DYLD_LIBRARY_PATH=$bdir $t/handshake || { cat $t/err; fail=1; }
wait $third_pid && ok "WindowManager third launch stays pending until healthy reset" || bad "WindowManager pending guard" "$(cat $t/wm-third.log)"
wait $guard_pid && ok "WindowManager resets its healthy launch marker in a read-only directory" || bad "WindowManager guard reset" "$(cat $t/wm-guard.log)"
rm -rf $t
[ $fail -eq 0 ] && print "TOTAL: all passed" || print "TOTAL: some failed"
exit $fail
