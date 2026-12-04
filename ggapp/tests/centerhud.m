// Exercises production geometry and scoped GOT code without injecting a system process.
#import "../Legibility/CenterHUD.m"
#include <assert.h>

void gg_legibility_feature(const char *name, BOOL on, const char *reason) {}
static CGRect nativeRect;
static int32_t nativeStatus;
static unsigned calls;
static int32_t nativeGetter(uint32_t display, CGRect *out) { calls++; *out = nativeRect; return nativeStatus; }
static int replacementPID(void) { return 777; }

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        originalLegacyRect = nativeGetter;
        CGRect output = CGRectZero;
        nativeStatus = 1001;
        nativeRect = CGRectMake(5, 6, 7, 8);
        assert(gg_centerhud_legacy_rect(CGMainDisplayID(), &output) == 1001 && CGRectEqualToRect(output, nativeRect));
        assert(calls == 1);
        nativeStatus = 0;
        nativeRect = CGRectMake(900, 0, 120, 32);
        assert(gg_centerhud_legacy_rect(CGMainDisplayID(), &output) == 0 && CGRectEqualToRect(output, nativeRect));
        nativeRect = CGRectMake(10, 20, 0, 0);
        assert(gg_centerhud_legacy_rect(CGMainDisplayID(), &output) == 0 && CGRectEqualToRect(output, nativeRect));
        nativeRect = CGRectZero;
        assert(gg_centerhud_legacy_rect(0, &output) == 0 && CGRectEqualToRect(output, CGRectZero));
        unsigned before = calls;
        assert(gg_centerhud_legacy_rect(CGMainDisplayID(), NULL) == kCGErrorIllegalArgument && calls == before);
        assert(gg_centerhud_legacy_rect(CGMainDisplayID(), &output) == 0);
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(CGMainDisplayID());
        assert(mode);
        CGRect bounds = CGDisplayBounds(CGMainDisplayID());
        if (!CGDisplayIsInMirrorSet(CGMainDisplayID()) && CGDisplayModeGetPixelWidth(mode) == CGDisplayModeGetWidth(mode)
            && CGDisplayModeGetPixelHeight(mode) == CGDisplayModeGetHeight(mode)
            && bounds.size.width == CGDisplayModeGetWidth(mode) && bounds.size.height == CGDisplayModeGetHeight(mode)) {
            assert(output.size.height == 41 && output.origin.y == 0 && fabs(output.size.width - 57.8) < 0.001);
            nativeRect = CGRectNull; // 25G72 returns CGRectNull for this host's unobstructed display.
            assert(gg_centerhud_legacy_rect(CGMainDisplayID(), &output) == 0 && output.size.height == 41);
        } else {
            assert(CGRectEqualToRect(output, CGRectZero));
        }
        CGDisplayModeRelease(mode);
        puts("OK  centerHUD.geometryPreservesNativeErrorsNotchesInvalidDisplaysAndUnsupportedScale");
        void *image = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        assert(image);
        int (*target)(void) = dlsym(image, "centerhud_target_pid");
        assert(target && target() == getpid());
        assert(gg_patch_got("/absent-image", getpid, replacementPID) == 0);
        assert(gg_patch_got("/CenterHUDGOTTarget.dylib", NULL, replacementPID) == 0);
        assert(gg_patch_got("/CenterHUDGOTTarget.dylib", getpid, replacementPID) > 0);
        assert(target() == 777 && getpid() != 777);
        assert(gg_patch_got("/CenterHUDGOTTarget.dylib", getpid, replacementPID) == 0);
        puts("OK  centerHUD.scopedGOTChangesOnlyTargetImportAndIsIdempotent");
        assert(NSClassFromString(@"NSApplication") == Nil);
        puts("OK  centerHUD.lightweightAdapterDoesNotLoadAppKit");
    }
    return 0;
}
