#!/bin/zsh
# Maintained regression suite for 27.3 Clock Alarm Lock Screen policy and Multi-Alarm / ClockAngel Ranking.
set -e
here=${0:A:h}
b=${ISLAND_BUILD:-${here:h}/build}
mkdir -p "$b"
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o "$b/alarm-multilock-tests" \
    ${here:h}/Sources/*.swift(N) "$here/alarm-multilock-tests.swift"
"$b/alarm-multilock-tests"
