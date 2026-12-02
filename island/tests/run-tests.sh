#!/bin/zsh
# Window-free tests: geometry, corner curve, path, animator, spring, controller, content metrics, system controls
# (island/Sources), and the bridge in GGIsland.dylib against fake ControlCenter classes. Run: island/tests/run-tests.sh
set -e
here=${0:A:h}; b=${ISLAND_BUILD:-${here:h}/build}
mkdir -p $b
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/metrics-tests ${here:h}/Sources/*.swift(N) $here/tests.swift $here/nowplaying-tests.swift $here/contracts-tests.swift
$b/metrics-tests
# Banners have their own @main (no hook in tests.swift).
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/banner-tests ${here:h}/Sources/*.swift(N) $here/banners-tests.swift
$b/banner-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/airdrop-tests ${here:h}/Sources/*.swift(N) $here/airdrop-tests.swift
$b/airdrop-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/activities-tests ${here:h}/Sources/*.swift(N) $here/activities-tests.swift
$b/activities-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/timer-tests ${here:h}/Sources/*.swift(N) $here/timer-tests.swift
$b/timer-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/lockscreen-tests ${here:h}/Sources/*.swift(N) $here/lockscreen-tests.swift
$b/lockscreen-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/swipe-tests ${here:h}/Sources/*.swift(N) $here/swipe-tests.swift
$b/swipe-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/display-tests ${here:h}/Sources/*.swift(N) $here/display-tests.swift
$b/display-tests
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
cc=(clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -framework Foundation)
$cc -o $b/bridge-tests $here/bridge.m $b/GGIsland.dylib
$cc -DNOCLASS -o $b/bridge-noclass $here/bridge.m $b/GGIsland.dylib
$b/bridge-tests
GG_ISLAND_DISABLE=1 $b/bridge-tests
$b/bridge-noclass
