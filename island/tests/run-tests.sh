#!/bin/zsh
# Window-free tests: geometry, corner curve, path, animator, spring, controller, content metrics, system controls
# (island/Sources), and the bridge in GGIsland.dylib against fake ControlCenter classes. Run: island/tests/run-tests.sh
set -e
here=${0:A:h}; b=${ISLAND_BUILD:-${here:h}/build}
mkdir -p $b
zsh $here/generic-host.sh
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/av-native-tests ${here:h}/Sources/*.swift(N) $here/av-native-tests.swift
$b/av-native-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/microphone-client-tests ${here:h}/Sources/*.swift(N) $here/microphone-client-tests.swift
$b/microphone-client-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/metrics-tests ${here:h}/Sources/*.swift(N) $here/tests.swift $here/nowplaying-tests.swift $here/contracts-tests.swift
$b/metrics-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/lyrics-tests ${here:h}/Sources/*.swift(N) $here/lyrics-tests.swift
$b/lyrics-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/keyline-tests ${here:h}/Sources/*.swift(N) $here/keyline-tests.swift
$b/keyline-tests
# Banners have their own @main (no hook in tests.swift).
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/banner-tests ${here:h}/Sources/*.swift(N) $here/banners-tests.swift
$b/banner-tests
ISLAND_BUILD=$b zsh "$here/keyboard-mute.sh"
ISLAND_BUILD=$b zsh "$here/slider-icon.sh"
ISLAND_BUILD=$b zsh "$here/focus.sh"
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/osd-hud-tests ${here:h}/Sources/*.swift(N) $here/osd-hud-tests.swift
$b/osd-hud-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/transition-cursor-tests ${here:h}/Sources/*.swift(N) $here/transition-cursor-tests.swift
$b/transition-cursor-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/rankkey-tests ${here:h}/Sources/*.swift(N) $here/rankkey-tests.swift
$b/rankkey-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/screenrec-stop-tests ${here:h}/Sources/*.swift(N) $here/screenrec-stop-tests.swift
$b/screenrec-stop-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/airdrop-tests ${here:h}/Sources/*.swift(N) $here/airdrop-tests.swift
$b/airdrop-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/activities-tests ${here:h}/Sources/*.swift(N) $here/activities-tests.swift
$b/activities-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/timer-tests ${here:h}/Sources/*.swift(N) $here/timer-tests.swift
$b/timer-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/alarm-facetime-tests ${here:h}/Sources/*.swift(N) $here/alarm-facetime-tests.swift
$b/alarm-facetime-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/alarm-obstruction-tests ${here:h}/Sources/*.swift(N) $here/alarm-obstruction-tests.swift
$b/alarm-obstruction-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/stopwatch-tests ${here:h}/Sources/*.swift(N) $here/stopwatch-tests.swift
$b/stopwatch-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/music-recognition-tests ${here:h}/Sources/*.swift(N) $here/music-recognition-tests.swift
$b/music-recognition-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/lockscreen-tests ${here:h}/Sources/*.swift(N) $here/lockscreen-tests.swift
$b/lockscreen-tests
clang -arch x86_64 -dynamiclib -framework CoreFoundation -o $b/hosting-fault.dylib $here/hosting-fault.c
for fault in level type membership; do
    GG_TEST_HOSTING_FAULT=$fault DYLD_INSERT_LIBRARIES=$b/hosting-fault.dylib $b/lockscreen-tests
done
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/swipe-tests ${here:h}/Sources/*.swift(N) $here/swipe-tests.swift
$b/swipe-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/audit-lifecycle-tests ${here:h}/Sources/*.swift(N) $here/audit-lifecycle-tests.swift
$b/audit-lifecycle-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/audit-views-tests ${here:h}/Sources/*.swift(N) $here/audit-views-tests.swift
$b/audit-views-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/hard-scenarios-tests ${here:h}/Sources/*.swift(N) $here/hard-scenarios-tests.swift
$b/hard-scenarios-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/display-tests ${here:h}/Sources/*.swift(N) $here/display-tests.swift
$b/display-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/missioncontrol-tests ${here:h}/Sources/*.swift(N) $here/missioncontrol-tests.swift
$b/missioncontrol-tests
mkdir -p $b/spotlight-campo && cp $here/spotlight-campo-tests.swift $b/spotlight-campo/main.swift
swiftc -target x86_64-apple-macos26.0 -O -framework Foundation -framework CoreGraphics -o $b/spotlight-campo-tests ${here:h}/Sources/SpotlightWire.swift ${here:h}/Sources/SpotlightCampoHost.swift $b/spotlight-campo/main.swift
$b/spotlight-campo-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/activity-tests ${here:h}/Sources/*.swift(N) ${here:h}/ClientKit/*.swift(N) $here/activity-tests.swift
print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.ggisland.client</string></dict></plist>' > $b/activity-sandbox-Info.plist
print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.application-groups</key><array><string>group.test.ggisland</string></array></dict></plist>' > $b/activity-sandbox.ent
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/activity-sandbox-client ${here:h}/Sources/ActivityWire.swift ${here:h}/ClientKit/IslandClientTransport.swift $here/activity-sandbox-client.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker $b/activity-sandbox-Info.plist
codesign -f -s - --entitlements $b/activity-sandbox.ent $b/activity-sandbox-client 2>/dev/null
print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.thirdparty.island</string></dict></plist>' > $b/activity-sandbox-tp-Info.plist
print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.application-groups</key><array><string>group.test.thirdparty.island</string></array></dict></plist>' > $b/activity-sandbox-tp.ent
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/activity-sandbox-thirdparty ${here:h}/Sources/ActivityWire.swift ${here:h}/ClientKit/IslandClientTransport.swift $here/activity-sandbox-client.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker $b/activity-sandbox-tp-Info.plist
codesign -f -s - --entitlements $b/activity-sandbox-tp.ent $b/activity-sandbox-thirdparty 2>/dev/null
$b/activity-tests
rm -rf ~/Library/Containers/test.ggisland.client ~/Library/Containers/test.thirdparty.island 2>/dev/null || true
ISLAND_BUILD=$b ${here:h}/build.sh > /dev/null
imports=$(nm -m -u $b/GGIsland.dylib)
for symbol in '_$s7SwiftUI4ViewPAAE12_colorMatrixyQrAA06_ColorE0VF' '_$s7SwiftUI4ViewPAAE12_colorMatrixyQrAA06_ColorE0VFQOMQ'; do
    if ! print -r -- "$imports" | grep -F "$symbol" | grep -q 'weak external'; then
        print "FAIL feature.strongOrMissingColorMatrixImport $symbol"
        exit 1
    fi
done
print 'OK   feature.colorMatrixImportsWeak'
if print -r -- "$imports" | grep -q '_CGSessionCopyCurrentDictionary'; then
    print 'FAIL feature.strongSessionImport'
    exit 1
fi
print 'OK   feature.sessionResolvedByName'
cc=(clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -framework Foundation -framework AppKit)
$cc -o $b/bridge-tests $here/bridge.m $b/GGIsland.dylib
$cc -DNOCLASS -o $b/bridge-noclass $here/bridge.m $b/GGIsland.dylib
$b/bridge-tests
GG_ISLAND_DISABLE=1 $b/bridge-tests
$b/bridge-noclass
# Maintained feature contracts: real APIs without windows, isolated test-only faults and constructor fixtures.
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -Xlinker -export_dynamic \
    -Xlinker -weak_framework -Xlinker SwiftUI -o $b/feature-tests \
    ${here:h}/Sources/*.swift(N) ${here:h}/ClientKit/*.swift(N) $here/feature-tests.swift
$b/feature-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -Xlinker -export_dynamic \
    -Xlinker -weak_framework -Xlinker SwiftUI -o $b/duplicate-suppression-tests \
    ${here:h}/Sources/*.swift(N) ${here:h}/ClientKit/*.swift(N) $here/duplicate-suppression-tests.swift
$b/duplicate-suppression-tests
clang -arch x86_64 -dynamiclib -framework Foundation -Wl,-weak_framework,SwiftUI \
    -o $b/feature-fault.dylib $here/color-fault.c
for fault in symbol layout; do
    GG_TEST_COLOR_FAULT=$fault DYLD_INSERT_LIBRARIES=$b/feature-fault.dylib $b/feature-tests
done
$cc -framework AppKit -o $b/bridge-contracts $here/bridge-contracts.m
for mode in happy class selector encoding banner focus disabled preactivation; do
    test_home=$(mktemp -d /tmp/gg-island-bridge.XXXXXX)
    if [[ $mode == disabled ]]; then
        GG_HOME=$test_home GG_ISLAND_DISABLE=1 $b/bridge-contracts $b/GGIsland.dylib $mode
    else
        GG_HOME=$test_home $b/bridge-contracts $b/GGIsland.dylib $mode
    fi
    rm -r $test_home
done
python3 $here/multi-build-offline-test.py
GG_APPLE_BIN=$b/nonexistent-apple-bin python3 $here/multi-build-offline-test.py
# Client regressions moved out of the generic host retain their assertions and suite coverage.
GG_CLIENT_TEST_BUILD=$b/client-tests zsh ${here:h:h}/ggapp/tests/voice-memos.sh
