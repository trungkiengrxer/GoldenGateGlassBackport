#!/bin/zsh
# Permanent regression test for GGNotificationUI.dylib (macOS 27.3 Notification Center glass text buttons).
# Run after ggapp/build.sh. Exits 1 if any case fails.
set -u
here=${0:A:h}; bdir=${GG_BUILD:-${here:h}/build}; fail=0
tmp=$(mktemp -d /tmp/gg-notif-buttons.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

[[ -f $bdir/GGNotificationUI.dylib ]] || { print "FAIL missing $bdir/GGNotificationUI.dylib"; exit 1; }
[[ -f $bdir/GGLegibility.dylib ]] || { print "FAIL missing $bdir/GGLegibility.dylib"; exit 1; }

# Verify GGLegibility.dylib has zero AppKit / SwiftUI linkage.
leg_ui=$(otool -L $bdir/GGLegibility.dylib | grep -E 'AppKit|SwiftUI' || true)
if [[ -z $leg_ui ]]; then
    print "OK  GGLegibility.dylib has 0 AppKit/SwiftUI linkage"
else
    print "FAIL GGLegibility.dylib linked UI frameworks: $leg_ui"
    fail=1
fi

swiftc -target x86_64-apple-macos26.0 -O -parse-as-library -module-name NotificationButtonsTest \
    -import-objc-header ${here:h}/NotificationUI/NotificationButtons.h \
    -framework AppKit -framework SwiftUI -framework Foundation \
    $bdir/GGNotificationUI.dylib $here/notification-buttons.swift \
    -o $tmp/notification-buttons-test 2>$tmp/err || { cat $tmp/err; exit 1; }

assets=${GG_APPLE_BIN:-${here:h:h}/apple-bin}
nc_bin="$assets/macos26.6-25G72/nc26/NotificationCenter.x86_64"
if [[ -f $nc_bin ]]; then
    typeset -a images=()
    for image in $assets/macos26.*/bin/*__MacOS/System/Library/CoreServices/NotificationCenter.app/Contents/MacOS/NotificationCenter(N); do
        build=${${image#*/bin/}%%__MacOS*}
        xcrun lipo $image -thin x86_64 -output $tmp/NotificationCenter-$build && images+=($tmp/NotificationCenter-$build) || fail=1
    done
    env GG_NOTIF_UI_NO_AUTO=1 DYLD_LIBRARY_PATH=$bdir $tmp/notification-buttons-test "$nc_bin" $images || fail=1
else
    env GG_NOTIF_UI_NO_AUTO=1 DYLD_LIBRARY_PATH=$bdir $tmp/notification-buttons-test || fail=1
fi

exit $fail
