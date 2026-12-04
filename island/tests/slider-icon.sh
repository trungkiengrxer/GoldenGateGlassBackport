#!/bin/zsh
# Maintained window-free pixel regression using the real production SliderView.
set -e
here=${0:A:h}
b=${ISLAND_BUILD:-${here:h}/build}
mkdir -p "$b"
swiftc -target x86_64-apple-macos26.0 -Onone -parse-as-library -o "$b/slider-icon-tests" \
    ${here:h}/Sources/*.swift(N) "$here/slider-icon-tests.swift"
"$b/slider-icon-tests"
