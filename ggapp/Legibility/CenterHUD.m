#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#import "Legibility.h"
#define GG_GOT_LOG(...) NSLog(__VA_ARGS__)
#include "../Shared/ScopedGOT.h"
#undef GG_GOT_LOG

extern bool gg_centerhud_legacy_obstruction(uint32_t, double, double, bool, CGRect *);
typedef int32_t (*LegacyRect)(uint32_t, CGRect *);
static LegacyRect originalLegacyRect;

// Consumer-side geometry only. Never intercept SkyLight globally or write WindowServer aperture state.
int32_t gg_centerhud_legacy_rect(uint32_t display, CGRect *output) {
    if (!output) return kCGErrorIllegalArgument;
    int32_t status = originalLegacyRect(display, output);
    if (status || (!CGRectIsNull(*output) && !CGRectEqualToRect(*output, CGRectZero))) return status;
    if (CFPreferencesGetAppBooleanValue(CFSTR("disable"), CFSTR("com.goldengate.island"), NULL)) return status;
    if (display != CGMainDisplayID() || !CGDisplayIsActive(display) || CGDisplayIsInMirrorSet(display)) return status;
    CGRect bounds = CGDisplayBounds(display);
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
    if (!mode) return status;
    // shortcut: legacy Retina/scaled coordinate units are unverified; preserve native geometry on those displays.
    bool unscaled = CGDisplayModeGetPixelWidth(mode) == CGDisplayModeGetWidth(mode)
        && CGDisplayModeGetPixelHeight(mode) == CGDisplayModeGetHeight(mode)
        && bounds.size.width == CGDisplayModeGetWidth(mode) && bounds.size.height == CGDisplayModeGetHeight(mode);
    CGDisplayModeRelease(mode);
    CGRect obstruction;
    if (unscaled && gg_centerhud_legacy_obstruction(display, bounds.size.width, bounds.size.height, true, &obstruction)) {
        *output = obstruction;
    }
    return status;
}

void gg_centerhud_geometry_install(const char *imageSuffix) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
        if (version.majorVersion != 26 || version.minorVersion < 5) {
            gg_legibility_feature("island-obstruction", NO, "requires macOS 26.5 or later in macOS 26"); return;
        }
        originalLegacyRect = dlsym(RTLD_DEFAULT, "SLSGetDisplayAppleThemeLegacyRect");
        if (!originalLegacyRect) { gg_legibility_feature("island-obstruction", NO, "missing legacy geometry export"); return; }
        int patched = gg_patch_got(imageSuffix, originalLegacyRect, gg_centerhud_legacy_rect);
        gg_legibility_feature("island-obstruction", patched > 0,
                              patched < 0 ? "shared geometry import slot" : "no replaceable geometry import in host");
    });
}
