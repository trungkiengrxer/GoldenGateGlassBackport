#!/bin/zsh
# Permanent regression test for 27.3 Glass Alert LittleGlow (Sources/AlertGlow.swift).
# Runs in isolated .app processes with private GG_PREFS and GG_HOME (no global defaults mutation).
set -eu
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}
[ -f "$b/GGApp.dylib" ] || { print "FAIL missing $b/GGApp.dylib (run ggapp/build.sh first)"; exit 1; }
t=$(mktemp -d /tmp/gg-alert-glow.XXXXXX)
trap 'rm -rf "$t"' EXIT

mkdir -p "$t/AlertGlow.app/Contents/MacOS"
swiftc -target x86_64-apple-macos26.0 -O -framework AppKit -framework QuartzCore \
    "$here/alert_glow.swift" -o "$t/AlertGlow.app/Contents/MacOS/alert-glow"
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation \
    -o "$t/fault.dylib" "$here/fail_interpose.c"
print '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.goldengate.tests.alertglow</string><key>CFBundleExecutable</key><string>alert-glow</string></dict></plist>' > "$t/AlertGlow.app/Contents/Info.plist"
codesign -f -s - "$t/AlertGlow.app" 2>/dev/null

for mode in on off abi; do
    print '<plist version="1.0"><dict/></plist>' > "$t/prefs.plist"
    args=(); libraries="$b/GGApp.dylib"
    if [[ $mode == off ]]; then
        defaults write "$t/prefs.plist" GGApp.alertGlow -bool NO
        args+=(ALERT_GLOW_OFF=1)
    elif [[ $mode == abi ]]; then
        args+=(ALERT_GLOW_OFF=1 GG_FAIL_ENCODING_CLASS=_NSAlertPanel GG_FAIL_ENCODING_SELECTOR=orderWindow:relativeTo:)
        libraries="$t/fault.dylib:$libraries"
    fi
    log="$t/$mode/Library/Logs/GoldenGate/ggapp.log"
    env GG_PREFS="$t/prefs.plist" GG_HOME="$t/$mode" "${args[@]}" DYLD_INSERT_LIBRARIES="$libraries" \
        "$t/AlertGlow.app/Contents/MacOS/alert-glow" || { [[ -f "$log" ]] && cat "$log"; exit 1; }
    if [[ $mode == on ]]; then
        grep -q 'feature alertGlow=on (checks passed)' "$log"
    elif [[ $mode == off ]]; then
        grep -q 'feature alertGlow=off (disabled in settings)' "$log"
    else
        grep -q 'feature alertGlow=off (' "$log"
    fi
done
print 'OK  alertGlow defaults on; settings off and ABI failures leave native behavior intact'
