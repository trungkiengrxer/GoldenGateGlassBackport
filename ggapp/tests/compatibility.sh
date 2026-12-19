#!/bin/zsh
# Maintained, window-free feature activation/log regression tests. Run after build.sh.
set -u
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}
t=$(mktemp -d /tmp/gg-compat.XXXXXX); fail=0
trap 'rm -rf "$t"' EXIT
ok() { print "OK  $1"; }
bad() { print "FAIL $1"; fail=1; }
clang -arch x86_64 -fobjc-arc -framework Foundation -o $t/host $here/host.m || exit 1
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation -o $t/fault.dylib $here/fail_interpose.c || exit 1
mkdir -p $t/Host.app/Contents/MacOS
cp $t/host $t/Host.app/Contents/MacOS/host
cat > $t/Host.app/Contents/Info.plist <<'PLIST'
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>vn.gg.compat</string><key>CFBundleExecutable</key><string>host</string></dict></plist>
PLIST
print '<plist version="1.0"><dict/></plist>' > $t/prefs.plist
for build in 25G72 25F71 25G342 unknown; do
    compatHome=$t/$build
    env GG_PREFS=$t/prefs.plist GG_HOME=$compatHome GG_FAKE_BUILD=$build DYLD_INSERT_LIBRARIES=$b/GGApp.dylib \
        $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
    grep -q '^GGAPP:active$' $t/out && ok "build string $build does not gate activation" || bad "build string $build gated activation"
    log=$compatHome/Library/Logs/GoldenGate/ggapp.log
    for name in flex flexGlassButton trafficLights toolbarPress pocket sidebar sidebarIcon windowCorners menuGlass menuIcons appex legibility; do
        grep -Eq "^[0-9].* \[[0-9]+\] feature $name=on \(checks passed\)$" $log 2>/dev/null \
            && ok "$build $name checked on" || bad "$build $name not on with uniform status"
    done
    grep -Eq '^[0-9].* \[[0-9]+\] feature sidebarGlass=off \(disabled in settings\)$' $log 2>/dev/null \
        && ok "$build default sidebarGlass off" || bad "$build sidebarGlass status"
    grep -Eq 'vn.gg.compat\[[0-9]+\] loaded into' $log 2>/dev/null \
        && ok "$build diagnostic prefix preserved" || bad "$build diagnostic prefix"
    grep -Eq 'feature (searchField|settingsSlider|sidebarCatalyst|voiceMemosWaveform|systemUI)=' $log 2>/dev/null \
        && bad "$build inapplicable host leaked a feature" || ok "$build host-only features omitted"
done
faultCase() {
    local label=$1 feature=$2; shift 2
    env GG_PREFS=$t/prefs.plist GG_HOME=$t/$label HOST_PATCH_STATE=1 "$@" DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib \
        $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
    local faultLog=$t/$label/Library/Logs/GoldenGate/ggapp.log
    grep -q " feature $feature=off (" $faultLog 2>/dev/null && ok "$label disables owning feature" || bad "$label owner stayed on"
    grep -q ' feature sidebar=on (checks passed)' $faultLog 2>/dev/null && ok "$label leaves unrelated sidebar on" || bad "$label disabled unrelated sidebar"
}
faultCase missing-class toolbarPress GG_FAIL_CLASS=NSToolbarPlatterView
faultCase missing-segment-material segmentedLens GG_FAIL_SYMBOL='$s13DesignLibrary21GlassMaterialProviderV13ConfigurationV7controlAEvgZ'
faultCase missing-segment-portal segmentedLens GG_FAIL_CLASS=CAPortalLayer
faultCase wrong-encoding windowCorners GG_FAIL_ENCODING_CLASS=NSThemeFrame GG_FAIL_ENCODING_SELECTOR=_getCachedWindowCornerRadius
faultCase missing-symbol flex GG_FAIL_SYMBOL='$s7SwiftUI34PlatformGlassInteractionDefinitionCMa'
grep -q ' feature flexGlassButton=off (flex checks failed)' $t/missing-symbol/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'failed flex also disables dependent glass button' || bad 'flex prerequisite ignored'
for symbol in '$s7SwiftUI6_GlassV7regularACvgZ' '$s7SwiftUI6_GlassV11interactiveyACSbF'; do
    env GG_PREFS=$t/prefs.plist GG_HOME=$t/child-$symbol HOST_GOT_STATE=1 GG_FAIL_SYMBOL=$symbol \
        DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
    childLog=$t/child-$symbol/Library/Logs/GoldenGate/ggapp.log
    grep -q ' feature flex=on (checks passed)' $childLog 2>/dev/null \
        && ok 'missing child glass symbol preserves base flex' || bad 'child symbol disabled base flex'
    grep -q ' feature flexGlassButton=off (' $childLog 2>/dev/null && grep -q '^GLASSGOT:0$' $t/out \
        && ok 'missing child glass symbol leaves GOT untouched' || bad 'child symbol changed GOT or stayed on'
done
faultCase wrong-ivar pocket GG_FAIL_IVAR=edge
faultCase wrong-a01 sidebarIcon GG_FAIL_BYTES=A01
grep -q '^A01:54$' $t/out && ok 'failed A01 guard leaves code unpatched' || bad 'A01 failure patched code'
faultCase wrong-a02 searchField GG_SEARCH27=1 GG_FAIL_BYTES=A02
grep -q '^A02:0f$' $t/out && ok 'failed A02 guard leaves branch unpatched' || bad 'A02 failure patched code'
grep -q '^SEARCHIMP:original$' $t/out && ok 'failed A02 guard leaves IMP untouched' || bad 'A02 failure changed IMP'
faultCase wrong-search-encoding searchField GG_SEARCH27=1 GG_FAIL_ENCODING_CLASS=NSSearchField GG_FAIL_ENCODING_SELECTOR=searchTextBounds
grep -q '^A02:0f$' $t/out && ok 'failed search ABI leaves branch unpatched' || bad 'search ABI failure patched code'
grep -q '^SEARCHIMP:original$' $t/out && ok 'failed search ABI leaves IMP untouched' || bad 'search ABI failure changed IMP'
faultCase wrong-vwt trafficLights GG_FAIL_VWT=1
faultCase wrong-protocol flex GG_FAIL_PROTOCOL=1
faultCase same-flags-anchor flex GG_FAIL_ANCHOR=1
clang -arch x86_64 -fobjc-arc -framework AppKit -o $t/search $here/search.m || exit 1
mkdir -p $t/Search.app/Contents/MacOS
cp $t/search $t/Search.app/Contents/MacOS/host
cp $t/Host.app/Contents/Info.plist $t/Search.app/Contents/Info.plist
for kind in guard encoding; do
    if [[ $kind == guard ]]; then
        env GG_PREFS=$t/prefs.plist GG_HOME=$t/search-$kind GG_SEARCH27=1 GG_FAIL_BYTES=A02 \
            DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Search.app/Contents/MacOS/host > $t/out 2>$t/err
    else
        env GG_PREFS=$t/prefs.plist GG_HOME=$t/search-$kind GG_SEARCH27=1 GG_FAIL_ENCODING_CLASS=NSSearchField GG_FAIL_ENCODING_SELECTOR=searchTextBounds \
            DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Search.app/Contents/MacOS/host > $t/out 2>$t/err
    fi
    grep -q '^SEARCHOVERRIDE:own$' $t/out && grep -q '^A02:0f$' $t/out \
        && ok "A02 $kind failure preserves real executable override and code" || bad "A02 $kind failure mutated executable override/code"
done
env GG_PREFS=$t/prefs.plist GG_HOME=$t/search-valid GG_SEARCH27=1 DYLD_INSERT_LIBRARIES=$b/GGApp.dylib \
    $t/Search.app/Contents/MacOS/host > $t/out 2>$t/err
grep -q '^SEARCHOVERRIDE:base$' $t/out && grep -q '^A02:66$' $t/out \
    && ok 'valid A02 installs code and real executable override together' || bad 'valid A02 did not install both changes'
faultCase missing-sdf toolbarPress GG_FAIL_CLASS=CASDFElementLayer
faultCase missing-menu-window menuGlass GG_FAIL_CLASS=NSPopupMenuWindow
faultCase wrong-menu-image-encoding menuIcons GG_FAIL_ENCODING_CLASS=NSImage GG_FAIL_ENCODING_SELECTOR=_symbolName
faultCase missing-glyph trafficLights GG_FAIL_GLYPH=WindowControls/CloseUnsaved
# Mac Catalyst binds SwiftUI to /System/iOSSupport without NSHostingView: Catalyst QuartzCore fallback activates trafficLights.
env GG_PREFS=$t/prefs.plist GG_HOME=$t/catalyst-wc GG_FAIL_SYMBOL='$s7SwiftUI13NSHostingViewCMn' \
    DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
grep -q ' feature trafficLights=on (checks passed)' $t/catalyst-wc/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'missing NSHostingView activates Catalyst QuartzCore trafficLights fallback' || bad 'Catalyst trafficLights fallback failed'
faultCase missing-catalyst-sdf trafficLights GG_FAIL_SYMBOL='$s7SwiftUI13NSHostingViewCMn' GG_FAIL_CLASS=CASDFLayer
env GG_PREFS=$t/prefs.plist GG_HOME=$t/masked GG_FAIL_BYTES=A01-mask \
    DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
grep -q ' feature sidebarIcon=on (checks passed)' $t/masked/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'A01 relocated call operand remains compatible' || bad 'A01 masked operand rejected'
mkdir -p $t/Appearance.appex/Contents/MacOS
cp $t/host $t/Appearance.appex/Contents/MacOS/host
cat > $t/Appearance.appex/Contents/Info.plist <<'PLIST'
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.apple.Appearance-Settings.extension</string><key>CFBundleExecutable</key><string>host</string></dict></plist>
PLIST
env GG_PREFS=$t/prefs.plist GG_HOME=$t/appearance DYLD_INSERT_LIBRARIES=$b/GGApp.dylib \
    $t/Appearance.appex/Contents/MacOS/host > $t/out 2>$t/err
for name in settingsToolbarStyle settingsMoof; do
    grep -q " feature $name=on (checks passed)" $t/appearance/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
        && ok "Appearance checks $name" || bad "Appearance omitted $name"
done
env GG_PREFS=$t/prefs.plist GG_HOME=$t/optional-style GG_FAIL_SYMBOL='$s7SwiftUI24ToolbarControlGroupStyleVMa' \
    DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Appearance.appex/Contents/MacOS/host > $t/out 2>$t/err
grep -q ' feature settingsToolbarStyle=off (' $t/optional-style/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'missing optional toolbar style reports fallback' || bad 'optional style missing status'
grep -q ' feature settingsMoof=on (checks passed)' $t/optional-style/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'optional style failure leaves Moof available' || bad 'optional style disabled Moof'
env GG_PREFS=$t/prefs.plist GG_HOME=$t/sidebar-failure GG_FAIL_ENCODING_CLASS=NSImageCell GG_FAIL_ENCODING_SELECTOR=_vibrancyFilterForControlView: \
    DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
grep -q ' feature sidebarGlass=off (disabled in settings)' $t/sidebar-failure/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'sidebar failure still evaluates independent sidebarGlass' || bad 'sidebar failure omitted sidebarGlass'
for i in 1 2 3 4; do
    env GG_PREFS=$t/prefs.plist GG_HOME=$t/append HOST_APPEND=1 DYLD_INSERT_LIBRARIES=$b/GGApp.dylib \
        $t/Host.app/Contents/MacOS/host > $t/append-$i.out 2>/dev/null &
done
wait
appendLog=$t/append/Library/Logs/GoldenGate/ggapp.log
[[ $(grep -c 'append-test diagnostic$' $appendLog) == 400 && $(grep -c ' feature appendTest=on (checks passed)$' $appendLog) == 400 ]] \
    && ok 'concurrent diagnostic and feature append preserves every row' || bad 'concurrent append lost rows'
mkdir -p $t/Dock.app/Contents/MacOS
cp $t/host $t/Dock.app/Contents/MacOS/host
cat > $t/Dock.app/Contents/Info.plist <<'PLIST'
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.apple.dock</string><key>CFBundleExecutable</key><string>host</string></dict></plist>
PLIST
env GG_PREFS=$t/prefs.plist GG_HOME=$t/system HOST_RUNLOOP=1 DYLD_INSERT_LIBRARIES=$b/GGAppLoader.dylib \
    $t/Dock.app/Contents/MacOS/host > $t/out 2>$t/err
grep -Eq '^[0-9].* \[[0-9]+\] feature systemUI=on \(checks passed\)$' $t/system/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'standalone systemUI status uses ggapp.log' || bad 'standalone status missing'
[[ ! -e $t/system/Library/Logs/GoldenGate/gglegibility.log ]] && ok 'one APP status log' || bad 'separate GGLegibility status log'
defaults write $t/prefs.plist GGApp.disable -bool YES
env GG_PREFS=$t/prefs.plist GG_HOME=$t/disabled DYLD_INSERT_LIBRARIES=$b/GGApp.dylib \
    $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
grep -q '^GGAPP:inactive:disabled$' $t/out && ok 'global disable stays inactive' || bad 'global disable'
grep -q ' feature ' $t/disabled/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && bad 'global disable emitted feature rows' || ok 'global disable omits feature rows'
defaults delete $t/prefs.plist GGApp.disable
# Log level modes: standard omits verbose hook chatter, verbose includes it, errors logs only failures.
grep -q 'traffic lights: hooked' $t/25G72/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && bad 'standard log level leaked verbose hook chatter' || ok 'standard log level omits verbose hook chatter'
defaults write $t/prefs.plist GGApp.logLevel -string verbose
env GG_PREFS=$t/prefs.plist GG_HOME=$t/verbose DYLD_INSERT_LIBRARIES=$b/GGApp.dylib \
    $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
grep -q 'traffic lights: hooked' $t/verbose/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'verbose log level records hook diagnostics' || bad 'verbose log level missing hook diagnostics'
defaults write $t/prefs.plist GGApp.logLevel -string errors
env GG_PREFS=$t/prefs.plist GG_HOME=$t/errors-ok DYLD_INSERT_LIBRARIES=$b/GGApp.dylib \
    $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
[[ ! -s $t/errors-ok/Library/Logs/GoldenGate/ggapp.log ]] \
    && ok 'errors log level stays silent on healthy launch' || bad 'errors log level logged healthy launch'
env GG_PREFS=$t/prefs.plist GG_HOME=$t/errors-fail GG_FAIL_CLASS=NSToolbarPlatterView \
    DYLD_INSERT_LIBRARIES=$t/fault.dylib:$b/GGApp.dylib $t/Host.app/Contents/MacOS/host > $t/out 2>$t/err
grep -q ' feature toolbarPress=off (' $t/errors-fail/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ! grep -q '=on ' $t/errors-fail/Library/Logs/GoldenGate/ggapp.log 2>/dev/null \
    && ok 'errors log level records failures without ok rows' || bad 'errors log level failure filtering'
exit $fail
