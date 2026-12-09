#!/bin/zsh
# Run the installed menu hook across pre-launch, running-service and throwing-service boundaries.
set -eu
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}
t=$(mktemp -d /tmp/gg-menu-startup.XXXXXX)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/Startup.app/Contents/MacOS"
clang -arch x86_64 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror -framework AppKit \
    -F/System/Library/PrivateFrameworks -framework ViewBridge \
    "$here/menu-icons-startup.m" -o "$t/Startup.app/Contents/MacOS/startup"
print '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.goldengate.tests.menu-startup</string><key>CFBundleExecutable</key><string>startup</string></dict></plist>' > "$t/Startup.app/Contents/Info.plist"
codesign -f -s - "$t/Startup.app" 2>/dev/null
for mode in service regular throwing nil-bundle explicit-on explicit-off; do
    args=(); launchArgs=()
    case $mode in
        regular) args+=(MENU_STARTUP_REGULAR=1) ;;
        throwing) args+=(MENU_STARTUP_THROW=1) ;;
        nil-bundle) args+=(MENU_STARTUP_NIL_BUNDLE=1) ;;
        explicit-on) args+=(MENU_STARTUP_OVERRIDE=1 MENU_STARTUP_THROW=1); launchArgs+=(-NSMenuDefaultVisibleNonSymbolImages YES) ;;
        explicit-off) args+=(MENU_STARTUP_OVERRIDE=0 MENU_STARTUP_THROW=1); launchArgs+=(-NSMenuDefaultVisibleNonSymbolImages NO) ;;
    esac
    print '<plist version="1.0"><dict/></plist>' > "$t/prefs.plist"
    env GG_PREFS="$t/prefs.plist" GG_HOME="$t/$mode" GG_GUARD_TEST=1 "${args[@]}" \
        DYLD_INSERT_LIBRARIES="$b/GGApp.dylib" "$t/Startup.app/Contents/MacOS/startup" \
        -NSMenuAlwaysVisibleNonSymbolImages NO "${launchArgs[@]}" \
        > "$t/output" 2>&1 && rc=0 || rc=$?
    cat "$t/output"
    if [[ $rc != 0 ]]; then
        print "FAIL startup $mode exited $rc"
        exit 1
    fi
    grep -q 'feature menuIcons=on (checks passed)' "$t/$mode/Library/Logs/GoldenGate/ggapp.log"
done
