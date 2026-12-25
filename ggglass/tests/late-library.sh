#!/bin/zsh
# No-window regression for driver bundles loaded after GGGlass initialization.
set -eu
here=${0:A:h}; build=${GG_BUILD:-${here:h}/build}
mkdir -p "$build"
clang -arch x86_64 -fobjc-arc -Wall -framework Foundation -framework Metal \
    -o "$build/late-library-tests" "$here/late-library.m"
clang -arch x86_64 -dynamiclib -fobjc-arc -Wall -framework Foundation -framework Metal \
    -o "$build/late-library-fixture.dylib" "$here/late-library-fixture.m"
clang -arch x86_64 -dynamiclib -fobjc-arc -Wall -DGG_LATE_SECOND_IMAGE -framework Foundation -framework Metal \
    -o "$build/late-library-second.dylib" "$here/late-library-fixture.m"
root=$(mktemp -d /tmp/gg-late-library.XXXXXX)
trap 'rm -rf "$root"' EXIT
for mode in active disabled kill; do
    mkdir "$root/$mode"
    case $mode in
        disabled) defaults write "$root/$mode/settings" enabled -bool false ;;
        kill) touch "$root/$mode/disable" ;;
    esac
    env GG_ROOT="$root/$mode" GG_STATE="$root/$mode" GG_ABI_NAME="com.goldengate.glass.late-library.$$.$mode" \
        DYLD_INSERT_LIBRARIES="$build/GGGlass.dylib" \
        "$build/late-library-tests" "$build/late-library-fixture.dylib" "$build/late-library-second.dylib" "$mode"
    if grep -Eq 'loaded metallib|compiling |feature glassShaders=on' "$root/$mode/ggglass.log"; then
        print -u2 'FAIL late library lookup triggered shader compilation or activation'; exit 1
    fi
done
mkdir "$root/native"
env GG_ROOT="$root/native" GG_STATE="$root/native" GG_ABI_NAME="com.goldengate.glass.late-native.$$" \
    DYLD_INSERT_LIBRARIES="$build/GGGlass.dylib" "$build/late-library-tests" native
