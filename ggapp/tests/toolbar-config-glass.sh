#!/bin/zsh
# Permanent regression test for 27.3 NSToolbarConfigPanel glass sheet (Sources/ToolbarConfigGlass.swift).
# Runs in isolated .app processes with private GG_PREFS and GG_HOME, plus 11-build AppKit ABI checks when available.
set -eu
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}
[ -f "$b/GGApp.dylib" ] || { print "FAIL missing $b/GGApp.dylib (run ggapp/build.sh first)"; exit 1; }
t=$(mktemp -d /tmp/gg-toolbar-config-glass.XXXXXX)
trap 'rm -rf "$t"' EXIT

mkdir -p "$t/ToolbarConfigGlass.app/Contents/MacOS"
swiftc -target x86_64-apple-macos26.0 -O -framework AppKit -framework QuartzCore \
    "$here/toolbar_config_glass.swift" -o "$t/ToolbarConfigGlass.app/Contents/MacOS/toolbar-config-glass"
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation \
    -o "$t/fault.dylib" "$here/fail_interpose.c"
print '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.goldengate.tests.toolbarconfigglass</string><key>CFBundleExecutable</key><string>toolbar-config-glass</string></dict></plist>' > "$t/ToolbarConfigGlass.app/Contents/Info.plist"
codesign -f -s - "$t/ToolbarConfigGlass.app" 2>/dev/null

for mode in on off abi; do
    print '<plist version="1.0"><dict/></plist>' > "$t/prefs.plist"
    args=(); libraries="$b/GGApp.dylib"
    if [[ $mode == off ]]; then
        defaults write "$t/prefs.plist" GGApp.toolbarConfigGlass -bool NO
        args+=(TOOLBAR_CONFIG_GLASS_OFF=1)
    elif [[ $mode == abi ]]; then
        args+=(TOOLBAR_CONFIG_GLASS_OFF=1 GG_FAIL_ENCODING_CLASS=NSToolbarConfigPanel GG_FAIL_ENCODING_SELECTOR=orderWindow:relativeTo:)
        libraries="$t/fault.dylib:$libraries"
    fi
    log="$t/$mode/Library/Logs/GoldenGate/ggapp.log"
    env GG_PREFS="$t/prefs.plist" GG_HOME="$t/$mode" "${args[@]}" DYLD_INSERT_LIBRARIES="$libraries" \
        "$t/ToolbarConfigGlass.app/Contents/MacOS/toolbar-config-glass" || { [[ -f "$log" ]] && cat "$log"; exit 1; }
    if [[ $mode == on ]]; then
        grep -q 'feature toolbarConfigGlass=on (checks passed)' "$log"
    elif [[ $mode == off ]]; then
        grep -q 'feature toolbarConfigGlass=off (disabled in settings)' "$log"
    else
        grep -q 'feature toolbarConfigGlass=off (' "$log"
    fi
done
print 'OK  toolbarConfigGlass defaults on; settings off and ABI failures leave native behavior intact'

apple_bin="${GG_APPLE_BIN:-${here:h:h}/apple-bin}"
if [[ -d "$apple_bin" ]]; then
    python3 - "$here" "$apple_bin" << 'EOF'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from offline_check import Image

apple_bin = Path(sys.argv[2])
def find_appkit(d):
    p = d / "dyld-extract/AppKit"
    if p.is_file(): return p
    if p.is_dir():
        for f in p.rglob("AppKit"):
            if f.is_file(): return f
    return None

expected = {
    "-[NSToolbarConfigPanel loadData]": "v16@0:8",
    "-[NSWindow orderWindow:relativeTo:]": "v32@0:8q16q24",
    "-[NSWindow orderOut:]": "v24@0:8@16",
    "-[NSWindow close]": "v16@0:8",
}

builds = [(d.name, p) for d in sorted(apple_bin.glob("macos26.*")) if (p := find_appkit(d))]
assert builds, f"no retained 26.x AppKit builds in {apple_bin}"
for name, p in builds:
    img = Image(p)
    syms = img.symbols()
    addrs = {syms[k]: k for k in expected if k in syms and syms[k] is not None}
    mtypes = img.method_types(set(addrs.keys()))
    for k, want in expected.items():
        got = mtypes.get(syms.get(k))
        assert got == want, f"{name}: {k} expected {want}, got {got}"
print(f"OK  toolbarConfigGlass 26.x AppKit contract verified on {len(builds)}/{len(builds)} retained builds")
EOF
else
    print "SKIP retained 26.x AppKit build matrix check ($apple_bin not found)"
fi
