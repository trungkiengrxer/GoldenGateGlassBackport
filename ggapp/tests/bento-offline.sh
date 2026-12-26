#!/bin/zsh
# Offline multi-build Bento verification: exercises exact UUID matching, all 8 instruction
# signatures, 5 private-mapped patch sites, native continuations, and unknown-UUID fail-closed
# rejection across all 12 Intel macOS 26.5 - 26.7.5 ControlCenter executables.
# CI-safe: prints SKIP and exits 0 when apple-bin/ is absent.
set -eu
here=${0:A:h}
assets=${GG_APPLE_BIN:-${here:h:h}/apple-bin}
if [[ ! -d $assets ]]; then
    print 'SKIP Bento offline checks (apple-bin not present)'
    exit 0
fi

tmp=$(mktemp -d /tmp/gg-bento-offline.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

clang -arch x86_64 -O2 -Wall "$here/bento.m" -o "$tmp/bento-tests"

typeset -a specs=(
    "25F71:macos26.5-25F71"
    "25F80:macos26.5.1-25F80"
    "25F84:macos26.5.2-25F84"
    "25G72:macos26.6-25G72"
    "25G76:macos26.6.1-25G76"
    "25G83:macos26.6.2-25G83"
    "25G229:macos26.7-25G229"
    "25G241:macos26.7.1-25G241"
    "25G332:macos26.7.2-25G332"
    "25G342:macos26.7.3-25G342"
    "25G429:macos26.7.4-25G429"
    "25G450:macos26.7.5-25G450"
)

host_build=$(sw_vers -buildVersion 2>/dev/null || true)
host_cc="/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"
checked=0
missing=0

for spec in "${specs[@]}"; do
    build=${spec%%:*}
    dir=${spec#*:}
    image=""
    for candidate in \
        "$assets/$dir/bin/${build}__MacOS/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter" \
        "$assets/pending/$dir/bin/${build}__MacOS/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"; do
        if [[ -f $candidate ]]; then
            image=$candidate
            break
        fi
    done
    if [[ -z $image && $build == "$host_build" && -f $host_cc ]]; then
        image=$host_cc
    fi
    if [[ -z $image ]]; then
        print "FAIL missing ControlCenter binary for $build under $assets/$dir"
        missing=$((missing + 1))
        continue
    fi
    thin="$tmp/cc-$build"
    xcrun lipo "$image" -thin x86_64 -output "$thin"
    "$tmp/bento-tests" "$thin"
    checked=$((checked + 1))
done

if (( missing > 0 )); then
    print "FAIL Bento offline checks ($missing missing build(s), $checked verified)"
    exit 1
fi

print "OK  Bento offline multi-build checks ($checked/${#specs[@]} builds verified)"
