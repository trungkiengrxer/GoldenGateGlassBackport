#!/bin/zsh
# Window-free retained keyboard-brightness/output-mute tests. No real settings writes or host startup.
set -e
here=${0:A:h}
b=${ISLAND_BUILD:-${here:h}/build}
mkdir -p "$b"
swiftc -target x86_64-apple-macos26.0 -Onone -parse-as-library -o "$b/keyboard-mute-tests" \
    ${here:h}/Sources/*.swift(N) "$here/keyboard-mute-tests.swift"
"$b/keyboard-mute-tests"
clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -framework Foundation -framework AppKit \
    -o "$b/keyboard-mute-bridge" "$here/keyboard-mute-bridge.m" "${here:h}/Bridge/OSDBridge.m"
"$b/keyboard-mute-bridge"
