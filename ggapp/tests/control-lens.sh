#!/bin/zsh
# Permanent regression test runner for macOS 27.3 NSSwitch & NSSlider liquidLens (Sources/ControlLens.swift).
# Run: zsh ggapp/tests/control-lens.sh
set -eu
here=${0:A:h}
root=${here:h}
b=${GG_BUILD:-$root/build}
tmp=$(mktemp -d /tmp/gg-control-lens.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

# 1. Verify GGApp.dylib exports gg_control_lens_install when built
if [ -f "$b/GGApp.dylib" ]; then
    nm -gU "$b/GGApp.dylib" | grep -q '_gg_control_lens_install' \
        && echo "OK  GGApp.dylib exports _gg_control_lens_install" \
        || { echo "FAIL GGApp.dylib missing _gg_control_lens_install"; exit 1; }
fi

# 2. Compile and run ControlLens unit + live headless 26.6 AppKit regression suite
swiftc -target x86_64-apple-macos26.0 -parse-as-library -framework AppKit -framework QuartzCore \
    "$root/Sources/Spring.swift" \
    "$root/Sources/SegmentedLens.swift" \
    "$root/Sources/ControlLens.swift" \
    "$here/control_lens.swift" \
    -o "$tmp/control_lens"
"$tmp/control_lens"
