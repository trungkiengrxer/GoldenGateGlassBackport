#!/bin/zsh
# Actual NVMTL inputs, isolated ABI state, no windows or running WindowServer changes.
set -eu
here=${0:A:h}; build=${GG_BUILD:-${here:h}/build}
clang -arch x86_64 -fobjc-arc -Wall -framework Foundation -framework Metal -o "$build/nvmtl-abi-tests" "$here/nvmtl-abi.m"
"$build/nvmtl-abi-tests"
root=$(mktemp -d /tmp/gg-nvmtl-input.XXXXXX)
trap 'rm -rf "$root"' EXIT
env GG_ROOT="$root" GG_STATE="$root" GG_SOURCE="${here:h:h}/glass-harness/shaders/glass26_replica.metal" \
    GG_ABI_NAME="com.goldengate.glass.input-proof.$$" DYLD_INSERT_LIBRARIES="$build/GGGlass.dylib" \
    "$build/nvmtl-abi-tests" --replacement
