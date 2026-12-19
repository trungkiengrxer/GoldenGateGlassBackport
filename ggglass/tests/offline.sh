#!/bin/zsh
# Read-only extracted-image checks. The caller serializes compiler/runtime jobs with apple-bin/.heavy.lock.
set -eu
here=${0:A:h}; repo=${here:h:h}; apple=${GG_APPLE_BIN:-$repo/apple-bin}
build=${GG_BUILD:-${here:h}/build}; mkdir -p "$build"
clang -arch x86_64 -fobjc-arc -framework Foundation -o "$build/skylight-tests" "$here/skylight.m"
"$build/skylight-tests" --profiles-only
if [[ ! -d "$apple" ]]; then
    print 'SKIP offline GLASS (apple-bin absent)'
    exit 0
fi
clang -arch x86_64 -fobjc-arc -framework Foundation -framework Metal -o "$build/offline-tests" "$here/offline.m"
"$build/skylight-tests" "$apple"
"$build/offline-tests" "$repo" "$apple"
