// Test process for the GGApp loader: runs with DYLD_INSERT_LIBRARIES=GGApp.dylib and prints the loader state.
// HOST_CRASH=1: abort() (a real crash; run with GG_GUARD_TEST so the handler exits at once without a crash report).
// HOST_EXIT=1: _exit(1) (like sudden termination: dies early but is not a crash). HOST_TWICE=1: install the hooks again.
// Built and packaged as an .app by run-tests.sh.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <objc/runtime.h>

int main(void) {
    @autoreleasepool {
        const char *(*state)(void) = dlsym(RTLD_DEFAULT, "gg_state");
        if (getenv("HOST_RUNLOOP")) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        if (getenv("HOST_PATCH_STATE")) {
            Method search = class_getInstanceMethod(NSClassFromString(@"NSSearchField"), sel_registerName("searchTextBounds"));
            Dl_info origin = {0};
            if (search && dladdr((const void *)method_getImplementation(search), &origin) && origin.dli_fname)
                printf("SEARCHIMP:%s\n", strstr(origin.dli_fname, "AppKit.framework") ? "original" : "patched");
            uint8_t *anchor = dlsym(RTLD_DEFAULT, "$s7SwiftUI15SensoryFeedbackV7releaseyA2C07ReleaseD0VFZ");
            if (anchor) printf("A01:%02x\n", anchor[0x620]);
            for (uint32_t i = 0; i < _dyld_image_count(); i++) {
                if (!strstr(_dyld_get_image_name(i), "/DesignLibrary.framework/")) continue;
                unsigned long size = 0;
                uint8_t *text = getsegmentdata((const struct mach_header_64 *)_dyld_get_image_header(i), "__TEXT", &size);
                if (text && size > 0x84678) printf("A02:%02x\n", text[0x84678]);
            }
        }
        if (getenv("HOST_GOT_STATE")) {
            void *replacement = dlsym(RTLD_DEFAULT, "gg_glass_regular");
            int patched = 0;
            for (uint32_t i = 0; i < _dyld_image_count(); i++) {
                if (!strstr(_dyld_get_image_name(i), "/DesignLibrary.framework/")) continue;
                unsigned long size;
                uint8_t *stubs = getsectiondata((const struct mach_header_64 *)_dyld_get_image_header(i), "__TEXT", "__stubs", &size);
                for (unsigned long k = 0; stubs && k + 6 <= size; k += 6) {
                    if (stubs[k] != 0xff || stubs[k + 1] != 0x25) continue;
                    int32_t delta; memcpy(&delta, stubs + k + 2, 4);
                    void *target; memcpy(&target, stubs + k + 6 + delta, sizeof target);
                    if (replacement && target == replacement) patched++;
                }
            }
            printf("GLASSGOT:%d\n", patched);
        }
        if (getenv("HOST_APPEND")) {
            void (*diagnostic)(const char *) = dlsym(RTLD_DEFAULT, "gg_log_c");
            void (*feature)(const char *, BOOL, const char *) = dlsym(RTLD_DEFAULT, "gg_feature_log");
            for (int i = 0; diagnostic && feature && i < 100; i++) {
                diagnostic("append-test diagnostic"); feature("appendTest", YES, "checks passed");
            }
        }
        if (getenv("HOST_TWICE")) {
            void (*again)(void) = dlsym(RTLD_DEFAULT, "gg_install_all");
            if (again) again();
        }
        printf("GGAPP:%s\n", state ? state() : "nodylib");
        printf("ENV:%s\n", getenv("DYLD_INSERT_LIBRARIES") ? "present" : "removed");
        const char *(*leg)(void) = dlsym(RTLD_DEFAULT, "gg_legibility_state");   // GGLegibility.dylib (27 slider path)
        printf("LEG:%s\n", leg ? leg() : "nolib");
        printf("APPKIT:%s\n", NSClassFromString(@"NSApplication") ? "yes" : "no");
        if (getenv("HOST_APPEXENV")) {   // environment the host app sends to an extension (Sources/AppexEnv.m)
            // A real _EXLaunchConfiguration cannot be built here (plain init() is forbidden, it needs an extension identity),
            // so call the merge function the hooks use directly. The hook path was verified on the real System Settings.
            NSDictionary *(*merge)(NSDictionary *) = dlsym(RTLD_DEFAULT, "gg_appex_env_merge");
            NSDictionary *a = merge ? merge(nil) : nil, *b = merge ? merge(@{@"DYLD_INSERT_LIBRARIES": @"/x.dylib", @"K": @"v"}) : nil;
            NSDictionary *c = merge ? merge(b) : nil;
            printf("APPEXENV:%s|%s|%s|%s\n", [a[@"DYLD_INSERT_LIBRARIES"] ?: @"-" UTF8String], [b[@"DYLD_INSERT_LIBRARIES"] ?: @"-" UTF8String],
                   [b[@"K"] ?: @"-" UTF8String], [c isEqual:b] ? "no duplicate" : "duplicate");
        }
        fflush(stdout);
        if (getenv("HOST_EXIT")) _exit(1);
        if (getenv("HOST_CRASH")) abort();
        if (getenv("HOST_TRAP")) __builtin_trap();   // ud2 -> SIGILL, like Swift's fatalError
    }
    return 0;
}
