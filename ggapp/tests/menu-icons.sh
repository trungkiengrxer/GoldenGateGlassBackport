#!/bin/zsh
# Actual hook and preference tests in fresh, window-free processes with isolated settings/logs.
set -eu
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}
t=$(mktemp -d /tmp/gg-menu-icons.XXXXXX)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/Menu.app/Contents/MacOS"
clang -arch x86_64 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework AppKit \
    "$here/menu-icons.m" -o "$t/Menu.app/Contents/MacOS/menu-icons"
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation \
    -o "$t/fault.dylib" "$here/fail_interpose.c"
print '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.goldengate.tests.menu</string><key>CFBundleExecutable</key><string>menu-icons</string></dict></plist>' > "$t/Menu.app/Contents/Info.plist"
codesign -f -s - "$t/Menu.app" 2>/dev/null
for mode in on off abi; do
    print '<plist version="1.0"><dict/></plist>' > "$t/prefs.plist"
    args=(); libraries="$b/GGApp.dylib"
    if [[ $mode == off ]]; then
        defaults write "$t/prefs.plist" GGApp.menuIcons -bool NO
        args+=(MENU_ICONS_OFF=1)
    elif [[ $mode == abi ]]; then
        args+=(MENU_ICONS_OFF=1 GG_FAIL_ENCODING_CLASS=NSImage GG_FAIL_ENCODING_SELECTOR=_symbolName)
        libraries="$t/fault.dylib:$libraries"
    fi
    log="$t/$mode/Library/Logs/GoldenGate/ggapp.log"
    env MENU_ICONS_FIXTURE="$here/menu-icons-exceptions.tsv" GG_PREFS="$t/prefs.plist" GG_HOME="$t/$mode" "${args[@]}" DYLD_INSERT_LIBRARIES="$libraries" \
        "$t/Menu.app/Contents/MacOS/menu-icons" -NSMenuEnableActionImages YES \
        -NSMenuAlwaysVisibleNonSymbolImages YES -NSMenuDefaultVisibleNonSymbolImages NO || { cat "$log"; exit 1; }
    if [[ $mode == on ]]; then
        grep -q 'feature menuIcons=on (checks passed)' "$log"
    elif [[ $mode == off ]]; then
        grep -q 'feature menuIcons=off (disabled in settings)' "$log"
    else
        grep -q 'feature menuIcons=off (' "$log"
    fi
done
print 'OK  menu icon setting defaults on; settings and ABI failures leave native behavior intact'
zsh "$here/menu-icons-startup.sh"
