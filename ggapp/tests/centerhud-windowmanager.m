#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <assert.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <errno.h>
#include <unistd.h>
extern int32_t SLSGetDisplayAppleThemeLegacyRect(uint32_t, CGRect *);
static CGRect firstRect;
static int32_t firstStatus;
__attribute__((constructor)) static void firstQuery(void) {
    firstStatus = SLSGetDisplayAppleThemeLegacyRect(CGMainDisplayID(), &firstRect);
}
int main(void) {
    @autoreleasepool {
        if (getenv("GG_TEST_GUARD_RESET")) {
            NSString *dir = [@(getenv("GG_HOME")) stringByAppendingPathComponent:@"Library/Logs/GoldenGate/guard"];
            NSString *marker = [dir stringByAppendingPathComponent:@"WindowManager.app.legibility-boots"];
            NSString *expected = @(getenv("GG_TEST_GUARD_RESET"));
            assert([[NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil] isEqualToString:expected]);
            if ([expected isEqualToString:@"3"]) {
                int reader = open(marker.fileSystemRepresentation, O_RDONLY | O_SHLOCK | O_NONBLOCK);
                BOOL busy = reader < 0 && errno == EWOULDBLOCK;
                if (reader >= 0) close(reader);
                printf("THIRD_LAUNCH_PENDING:%d\n", busy);
                if (!busy) return 1;
            }
            // Simulate WindowManager losing permission to replace directory entries after launch.
            assert(chmod(dir.fileSystemRepresentation, 0555) == 0);
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:62]];
            assert(chmod(dir.fileSystemRepresentation, 0700) == 0);
            NSString *count = [NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil];
            printf("GUARD_AFTER_HEALTHY_RUN:%s\n", count.UTF8String);
            return [count isEqualToString:@"0"] ? 0 : 1;
        }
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
