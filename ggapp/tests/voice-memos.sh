#!/bin/zsh
# Window-free maintained client and historical stop regressions. Never starts an XPC workflow.
set -eu
here=${0:A:h}; root=${here:h:h}
b=${GG_CLIENT_TEST_BUILD:-${GG_BUILD:-$root/ggapp/build}/client-tests}
mkdir -p $b
export GG_HOME="$b/test-home"
mkdir -p "$GG_HOME"
clang -arch x86_64 -fobjc-arc -framework Foundation -o $b/voice-memos-bridge $here/voice-memos-bridge.m
$b/voice-memos-bridge
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/screen-recording-tests \
    $root/ggapp/Sources/ScreenshotState.swift $here/screen-recording-tests.swift
$b/screen-recording-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -o $b/screen-recording-render-tests \
    $root/island/Sources/ActivityWire.swift $root/island/Sources/SystemActivities.swift $root/island/ClientKit/*.swift \
    $root/ggapp/Sources/ScreenshotState.swift $root/ggapp/Sources/ScreenshotActivity.swift $here/screen-recording-render-tests.swift
$b/screen-recording-render-tests
swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -Xlinker -export_dynamic \
    -Xlinker -weak_framework -Xlinker SwiftUI -o $b/voice-memos-tests \
    $root/island/Sources/*.swift $root/island/ClientKit/*.swift $root/ggapp/Sources/VoiceMemosViews.swift \
    $here/legacy-voice-memos-stop.swift $here/voice-memos-contracts.swift $here/voice-memos-tests.swift
$b/voice-memos-tests
clang -arch x86_64 -dynamiclib -framework Foundation -Wl,-weak_framework,SwiftUI \
    -o $b/voice-memos-fault.dylib $here/voice-memos-fault.c
GG_TEST_VOICE_FAULT=1 DYLD_INSERT_LIBRARIES=$b/voice-memos-fault.dylib $b/voice-memos-tests
python3 $here/voice-memos-offline.py
