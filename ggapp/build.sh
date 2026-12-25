#!/bin/zsh
# Builds GGApp.dylib, GGAppLoader.dylib and GGLegibility.dylib (x86_64, ad-hoc signed).
# Swift uses SwiftUICore 26.6 SPI: interface = SDK interface + SPI/appendix.swiftinterface, combined into build/fake
# so this module replaces the SDK module at compile time. Links through SwiftUI (re-exports SwiftUICore), weakly:
# missing symbols become NULL instead of dyld stopping the app. Also compiles IslandActivityKit from
# island/ so the Voice Memos module drives the island through the Island Activity API. A first link pass collects the
# needed SwiftUI symbols and generates gg_spi_syms for local consumer checks and all-build ABI verification.
# Run: ggapp/build.sh
set -e
here=${0:A:h}; b=${GG_BUILD:-$here/build}   # GG_BUILD: separate build directory when several sessions work in parallel
sdk=$(xcrun --show-sdk-path)
fake=$b/fake/SwiftUICore.swiftmodule
mkdir -p $fake $b/obj
cat $sdk/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/x86_64-apple-macos.swiftinterface \
    $here/SPI/appendix.swiftinterface > $fake/x86_64-apple-macos.swiftinterface
objs=()
for m in $here/Sources/*.m(N); do
    o=$b/obj/${m:t:r}.o
    clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -c -o $o $m
    objs+=$o
done
link() {   # link <output> <extra .o files>
    local out=$1; shift
    swiftc -target x86_64-apple-macos26.0 -O -module-name GGApp -D GGAPP_NO_NSHOSTINGVIEW -emit-library -o $out \
        -I $b/fake -Xlinker -weak_framework -Xlinker SwiftUI -framework AppKit -framework QuartzCore \
        -Xlinker -install_name -Xlinker /Users/Shared/GoldenGate/GGApp.dylib \
        $here/Sources/*.swift ${here:h}/island/Sources/ActivityWire.swift ${here:h}/island/Sources/SystemActivities.swift \
        ${here:h}/island/ClientKit/*.swift $objs "$@"
}
print 'const char *const gg_spi_syms[] = {0};' > $b/obj/spisyms.c
clang -arch x86_64 -c -o $b/obj/spisyms.o $b/obj/spisyms.c
link $b/obj/pass1.dylib $b/obj/spisyms.o
{ print 'const char *const gg_spi_syms[] = {'
  nm -u $b/obj/pass1.dylib | sed 's/^ *_//' | grep 'SwiftUI' | sed 's/.*/  "&",/'
  print '  0};'; } > $b/obj/spisyms.c
clang -arch x86_64 -c -o $b/obj/spisyms.o $b/obj/spisyms.c
link $b/GGApp.dylib $b/obj/spisyms.o
clang -arch x86_64 -mmacosx-version-min=26.0 -O2 -Wall -dynamiclib -install_name /Users/Shared/GoldenGate/GGAppLoader.dylib \
    -o $b/GGAppLoader.dylib $here/Stage1/Stage1.c
# GGLegibility.dylib: 27 slider path, no AppKit/SwiftUI (can load into the Dock).
legobjs=()
for m in $here/Legibility/Legibility.m $here/Legibility/Recipe27.c $here/Legibility/Recipe.m $here/Legibility/CenterHUD.m $here/Legibility/MissionControl.m $here/Legibility/NotificationSuppression.m $here/Legibility/Bento.m $here/Legibility/BentoWindow.m; do
    o=$b/obj/leg-${m:t:r}.o
    clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -c -o $o $m
    legobjs+=$o
done
swiftc -target x86_64-apple-macos26.0 -O -emit-library -o $b/GGLegibility.dylib \
    -Xlinker -install_name -Xlinker /Users/Shared/GoldenGate/GGLegibility.dylib \
    -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -F/System/Library/PrivateFrameworks -Xlinker -weak_framework -Xlinker SkyLight \
    ${here:h}/island/Sources/Metrics.swift ${here:h}/island/Sources/ObstructionGeometry.swift $legobjs
# GGSpotlight.dylib: macOS 27.3 Campo floating Spotlight UI shell (AppKit/QuartzCore only, no SwiftUI SPI).
clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -c -o $b/obj/spotlight-entry.o $here/Spotlight/SpotlightEntry.m
swiftc -target x86_64-apple-macos26.0 -O -module-name GGSpotlight -emit-library -o $b/GGSpotlight.dylib \
    -Xlinker -install_name -Xlinker /Users/Shared/GoldenGate/GGSpotlight.dylib \
    -framework AppKit -framework QuartzCore -framework CoreGraphics -framework Foundation \
    $here/Sources/Spring.swift ${here:h}/island/Sources/SpotlightWire.swift $here/Spotlight/SpotlightCampo.swift $b/obj/spotlight-entry.o
# GGNotificationUI.dylib: macOS 27.3 Notification Center glass text buttons (weak-linked SwiftUI, loaded by GGLegibility only in NotificationCenter.app).
clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -I $here/NotificationUI -c -o $b/obj/notif-buttons.o $here/NotificationUI/NotificationButtons.m
link_notif() {
    local out=$1; shift
    swiftc -target x86_64-apple-macos26.0 -O -module-name GGNotificationUI -emit-library -o $out \
        -I $b/fake -Xlinker -weak_framework -Xlinker SwiftUI -framework Foundation \
        -Xlinker -install_name -Xlinker /Users/Shared/GoldenGate/GGNotificationUI.dylib \
        $here/NotificationUI/NotificationButtons.swift $b/obj/notif-buttons.o "$@"
}
print 'const char *const gg_notif_spi_syms[] = {0};' > $b/obj/notif-spisyms.c
clang -arch x86_64 -c -o $b/obj/notif-spisyms.o $b/obj/notif-spisyms.c
link_notif $b/obj/notif-pass1.dylib $b/obj/notif-spisyms.o
{ print 'const char *const gg_notif_spi_syms[] = {'
  nm -u $b/obj/notif-pass1.dylib | sed 's/^ *_//' | grep 'SwiftUI' | sed 's/.*/  "&",/'
  print '  0};'; } > $b/obj/notif-spisyms.c
clang -arch x86_64 -c -o $b/obj/notif-spisyms.o $b/obj/notif-spisyms.c
link_notif $b/GGNotificationUI.dylib $b/obj/notif-spisyms.o
codesign -f -s - $b/GGApp.dylib $b/GGAppLoader.dylib $b/GGLegibility.dylib $b/GGSpotlight.dylib $b/GGNotificationUI.dylib 2>/dev/null
# GGIcon.dylib + ggicon27.metallib: macOS 27.3 icon glass style & Assets.car redirect (loaded into iconservicesagent and apps with IconServices/IconRendering).
clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall -dynamiclib \
    -install_name /Users/Shared/GoldenGate/GGIcon.dylib \
    -framework Foundation -framework CoreGraphics \
    -o $b/GGIcon.dylib $here/Icon/GGIcon.m
xcrun -sdk macosx metal -mmacosx-version-min=26.0 -c -o $b/obj/ggicon27.air $here/Icon/ggicon27.metal
xcrun -sdk macosx metallib $b/obj/ggicon27.air -o $b/ggicon27.metallib
codesign -f -s - $b/GGIcon.dylib 2>/dev/null
echo "built $b/GGApp.dylib ($(grep -c '"' $b/obj/spisyms.c) SPI symbols), $b/GGAppLoader.dylib, $b/GGLegibility.dylib, $b/GGSpotlight.dylib, $b/GGNotificationUI.dylib ($(grep -c '"' $b/obj/notif-spisyms.c) SwiftUI symbols) and $b/GGIcon.dylib + ggicon27.metallib"
