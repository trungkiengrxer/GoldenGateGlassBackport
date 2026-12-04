#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <assert.h>
extern int32_t SLSGetDisplayAppleThemeLegacyRect(uint32_t, CGRect *);
static CGRect firstRect;
static int32_t firstStatus;
__attribute__((constructor)) static void firstQuery(void) {
    firstStatus = SLSGetDisplayAppleThemeLegacyRect(CGMainDisplayID(), &firstRect);
}
int main(void) {
    @autoreleasepool {
        CGRect next = CGRectZero;
        int32_t status = SLSGetDisplayAppleThemeLegacyRect(CGMainDisplayID(), &next);
        assert(status == firstStatus && CGRectEqualToRect(next, firstRect));
        assert(NSClassFromString(@"NSApplication") == Nil);
        printf("OBSTRUCTION:%d:%.1f\n", status, next.size.height);
        printf("RECT:%.1f,%.1f,%.1f,%.1f\n", next.origin.x, next.origin.y, next.size.width, next.size.height);
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(CGMainDisplayID());
        CGRect bounds = CGDisplayBounds(CGMainDisplayID());
        bool eligible = mode && !CGDisplayIsInMirrorSet(CGMainDisplayID())
            && CGDisplayModeGetPixelWidth(mode) == CGDisplayModeGetWidth(mode)
            && CGDisplayModeGetPixelHeight(mode) == CGDisplayModeGetHeight(mode)
            && bounds.size.width == CGDisplayModeGetWidth(mode) && bounds.size.height == CGDisplayModeGetHeight(mode);
        if (mode) CGDisplayModeRelease(mode);
        printf("SYNTHETIC:%s\n", eligible ? "yes" : "no");
        puts(dlsym(RTLD_DEFAULT, "gg_state") ? "GGAPP:loaded" : "GGAPP:nodylib");
    }
    return 0;
}
