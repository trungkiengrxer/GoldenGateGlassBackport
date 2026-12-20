#!/bin/zsh
# Permanent regression test for macOS 27.3 NSScrollPocket deltas (Sources/Pocket.m):
# - (1b) NSTableHeaderView (NSBannerView) & horizontal NSRulerView forced HardPocket
# - (1a) Bottom edge (edge == 1) v8 pocket support (flipped mask, bottom frame, top separator, skip titleOver)
# - Reduce Transparency & feature-off / ABI fail-closed behavior
# Runs in isolated .app processes with private GG_PREFS and GG_HOME (no global defaults mutation).
set -eu
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}
[ -f "$b/GGApp.dylib" ] || { print "FAIL missing $b/GGApp.dylib (run ggapp/build.sh first)"; exit 1; }
t=$(mktemp -d /tmp/gg-pocket-273.XXXXXX)
trap 'rm -rf "$t"' EXIT

mkdir -p "$t/Pocket273.app/Contents/MacOS"
swiftc -target x86_64-apple-macos26.0 -O -framework AppKit -framework QuartzCore \
    "$here/pocket_273.swift" -o "$t/Pocket273.app/Contents/MacOS/pocket-273"
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation \
    -o "$t/fault.dylib" "$here/fail_interpose.c"
print '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.goldengate.tests.pocket273</string><key>CFBundleExecutable</key><string>pocket-273</string></dict></plist>' > "$t/Pocket273.app/Contents/Info.plist"
codesign -f -s - "$t/Pocket273.app" 2>/dev/null

for mode in on off abi; do
    print '<plist version="1.0"><dict/></plist>' > "$t/prefs.plist"
    args=(); libraries="$b/GGApp.dylib"
    if [[ $mode == off ]]; then
        defaults write "$t/prefs.plist" GGApp.pocket -bool NO
        args+=(POCKET_OFF=1)
    elif [[ $mode == abi ]]; then
        args+=(POCKET_OFF=1 GG_FAIL_IVAR=edge)
        libraries="$t/fault.dylib:$libraries"
    fi
    log="$t/$mode/Library/Logs/GoldenGate/ggapp.log"
    env GG_PREFS="$t/prefs.plist" GG_HOME="$t/$mode" "${args[@]}" DYLD_INSERT_LIBRARIES="$libraries" \
        "$t/Pocket273.app/Contents/MacOS/pocket-273" || { [[ -f "$log" ]] && cat "$log"; exit 1; }
    if [[ $mode == on ]]; then
        grep -q 'feature pocket=on (checks passed)' "$log"
    elif [[ $mode == off ]]; then
        grep -q 'feature pocket=off (disabled in settings)' "$log"
    else
        grep -q 'feature pocket=off (' "$log"
    fi
done
print 'OK  pocket-273: NSTableHeaderView/NSRulerView HardPocket, bottom edge v8 geometry, Reduce Transparency, off and ABI fail-closed all passed'
