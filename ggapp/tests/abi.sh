#!/bin/zsh
# ABI test: all SwiftUI-related imports on the host and each retained build, weak linking and SPI type sizes.
# Run after ggapp/build.sh. Exits 1 if any case fails; missing retained inputs safely SKIP.
set -u
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}; fail=0   # GG_BUILD as in build.sh
tmp=$(mktemp -d /tmp/gg-abi.XXXXXX)
[ -f $b/GGApp.dylib ] || { print "FAIL missing $b/GGApp.dylib"; exit 1; }
[ -f $b/GGNotificationUI.dylib ] || { print "FAIL missing $b/GGNotificationUI.dylib"; exit 1; }
for f in SwiftUICore SwiftUI; do dyld_info -exports /System/Library/Frameworks/$f.framework/Versions/A/$f | awk '{print $2}'; done | sort -u > $tmp/exp
nm -u $b/GGApp.dylib | sed 's/^ *//' | grep 'SwiftUI' | sort -u > $tmp/need
missing=$(comm -23 $tmp/need $tmp/exp)
[ -z "$missing" ] && print "OK  all $(wc -l < $tmp/need | tr -d ' ') SwiftUI symbols are in the host exports" || { print "FAIL missing symbols:"; print -r -- "$missing"; fail=1; }
nm -u $b/GGNotificationUI.dylib | sed 's/^ *//' | grep 'SwiftUI' | sort -u > $tmp/notif_need
notif_missing=$(comm -23 $tmp/notif_need $tmp/exp)
[ -z "$notif_missing" ] && print "OK  GGNotificationUI: all $(wc -l < $tmp/notif_need | tr -d ' ') SwiftUI symbols are in the host exports" || { print "FAIL GGNotificationUI missing symbols:"; print -r -- "$notif_missing"; fail=1; }
leg_ui=$(otool -L $b/GGLegibility.dylib | grep -E 'AppKit|SwiftUI' || true)
[[ -z $leg_ui ]] && print "OK  GGLegibility has 0 AppKit/SwiftUI linkage" || { print "FAIL GGLegibility linked UI frameworks: $leg_ui"; fail=1; }
for dylib in GGApp GGLegibility GGNotificationUI; do
    strong=$(nm -u -m $b/$dylib.dylib | grep -E 'SwiftUI|SLS' | grep -v 'weak external' || true)
    [[ -z $strong ]] && print "OK  $dylib private imports cannot prevent loading" || { print "FAIL strong private imports: $strong"; fail=1; }
done
swiftc -target x86_64-apple-macos26.0 -I $b/fake -Xlinker -framework -Xlinker SwiftUI -o $tmp/vwt $here/vwt.swift 2>$tmp/err || { print "FAIL build vwt"; cat $tmp/err; fail=1; }
[ -x $tmp/vwt ] && { $tmp/vwt || fail=1; }
zsh $here/offline.sh --imports-only || fail=1
rm -rf $tmp
[ $fail -eq 0 ] && print "TOTAL: all passed" || print "TOTAL: some failed"
exit $fail
