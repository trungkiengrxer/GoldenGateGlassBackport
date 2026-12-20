#!/bin/zsh
# Permanent regression test for 27.3 NSServicesRolloverView glass rollover button (Sources/ServicesRollover.swift).
# Runs in isolated .app processes with private GG_PREFS and GG_HOME, plus 11-build AppKit ABI checks when available.
set -eu
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}
[ -f "$b/GGApp.dylib" ] || { print "FAIL missing $b/GGApp.dylib (run ggapp/build.sh first)"; exit 1; }
t=$(mktemp -d /tmp/gg-services-rollover.XXXXXX)
trap 'rm -rf "$t"' EXIT

mkdir -p "$t/ServicesRollover.app/Contents/MacOS"
swiftc -target x86_64-apple-macos26.0 -O -framework AppKit -framework QuartzCore \
    "$here/services_rollover.swift" -o "$t/ServicesRollover.app/Contents/MacOS/services-rollover"
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation \
    -o "$t/fault.dylib" "$here/fail_interpose.c"
print '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.goldengate.tests.servicesrollover</string><key>CFBundleExecutable</key><string>services-rollover</string></dict></plist>' > "$t/ServicesRollover.app/Contents/Info.plist"
codesign -f -s - "$t/ServicesRollover.app" 2>/dev/null

for mode in on off abi; do
    print '<plist version="1.0"><dict/></plist>' > "$t/prefs.plist"
    args=(); libraries="$b/GGApp.dylib"
    if [[ $mode == off ]]; then
        defaults write "$t/prefs.plist" GGApp.servicesRollover -bool NO
        args+=(SERVICES_ROLLOVER_OFF=1)
    elif [[ $mode == abi ]]; then
        args+=(SERVICES_ROLLOVER_OFF=1 GG_FAIL_ENCODING_CLASS=NSServicesRolloverView GG_FAIL_ENCODING_SELECTOR=initWithDelegate:style:)
        libraries="$t/fault.dylib:$libraries"
    fi
    log="$t/$mode/Library/Logs/GoldenGate/ggapp.log"
    env GG_PREFS="$t/prefs.plist" GG_HOME="$t/$mode" "${args[@]}" DYLD_INSERT_LIBRARIES="$libraries" \
        "$t/ServicesRollover.app/Contents/MacOS/services-rollover" || { [[ -f "$log" ]] && cat "$log"; exit 1; }
    if [[ $mode == on ]]; then
        grep -q 'feature servicesRollover=on (checks passed)' "$log"
    elif [[ $mode == off ]]; then
        grep -q 'feature servicesRollover=off (disabled in settings)' "$log"
    else
        grep -q 'feature servicesRollover=off (' "$log"
    fi
done
print 'OK  servicesRollover defaults on; settings off and ABI failures leave native behavior intact'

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
    "-[NSServicesRolloverView initWithDelegate:style:]": "@32@0:8@16q24",
    "-[NSServicesRolloverView mouseEntered:]": "v24@0:8@16",
    "-[NSServicesRolloverView mouseExited:]": "v24@0:8@16",
    "-[NSServicesRolloverView hitTest:]": "@32@0:8{CGPoint=dd}16",
    "-[NSServicesRolloverView delegate]": "@16@0:8",
    "-[NSRolloveringImageTextAttachmentCell pickerForRolloverCalloutView:]": "@24@0:8@16",
    "+[NSComboButton comboButtonWithImage:menu:target:action:]": "@48@0:8@16@24@32:40",
    "-[NSComboButton setStyle:]": "v24@0:8q16",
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
print(f"OK  servicesRollover 26.x AppKit contract verified on {len(builds)}/{len(builds)} retained builds")
EOF
else
    print "SKIP retained 26.x AppKit build matrix check ($apple_bin not found)"
fi
