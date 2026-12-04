#!/bin/zsh
# Retained Focus tests use production code, no windows, real manager initialization or settings writes.
set -e
here=${0:A:h}
b=${ISLAND_BUILD:-${here:h}/build}
mkdir -p "$b"
swiftc -target x86_64-apple-macos26.0 -Onone -parse-as-library -o "$b/focus-tests" \
    ${here:h}/Sources/*.swift(N) "$here/focus-tests.swift"
"$b/focus-tests"
for suite in focus-controls focus-layout focus-rtl; do
    swiftc -target x86_64-apple-macos26.0 -Onone -parse-as-library -o "$b/$suite-tests" \
        ${here:h}/Sources/*.swift(N) "$here/$suite-tests.swift"
    "$b/$suite-tests"
done
