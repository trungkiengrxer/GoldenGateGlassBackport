// Reproduce service-probe exceptions during real GGApp dylib initialization without launching system apps.
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSUInteger serviceProbes, bundleProbes;
static BOOL applicationRunning;

@interface StartupAppState : NSObject
@end
@implementation StartupAppState
- (BOOL)isRunning { return applicationRunning; }
@end

@interface StartupServiceBundle : NSObject
@end
@implementation StartupServiceBundle
- (NSString *)bundleIdentifier { return @"com.apple.MenuStartupService"; }
@end

static BOOL probeService(id cls, SEL selector) {
    serviceProbes++;
    if (!NSApp || !applicationRunning || getenv("MENU_STARTUP_THROW"))
        [NSException raise:NSInternalInconsistencyException format:@"View-service state is not initialized"];
    return getenv("MENU_STARTUP_REGULAR") == NULL;
}

static id probeBundle(id cls, SEL selector) {
    bundleProbes++;
    return getenv("MENU_STARTUP_NIL_BUNDLE") ? nil : [StartupServiceBundle new];
}

@interface StartupProbe : NSObject
@end
@implementation StartupProbe
+ (void)load {
    // The linked ViewBridge supplies the real pre-main failure. After that boundary,
    // model service replies and exceptions without starting NSApplication or a service.
    Class service = NSClassFromString(@"NSServiceViewController");
    Method current = class_getClassMethod(service, sel_registerName("currentAppIsViewService"));
    Method bundle = class_getClassMethod(service, sel_registerName("serviceBundle"));
    if (!current || !bundle) {
        fprintf(stderr, "FAIL missing native view-service methods\n");
        _Exit(2);
    }
    method_setImplementation(current, (IMP)probeService);
    method_setImplementation(bundle, (IMP)probeBundle);
}
@end

static int failures, checks;
static void check(BOOL condition, const char *name) {
    checks++;
    printf("%s %s\n", condition ? "OK " : "FAIL", name);
    if (!condition) failures++;
}

int main(void) {
    @autoreleasepool {
        check(serviceProbes == 0 && bundleProbes == 0,
              "dylib constructor never probes uninitialized view-service state");
        check(NSApp == nil, "dylib constructor never creates NSApplication");
        check([NSMenuItem instancesRespondToSelector:sel_registerName("preferredImageVisibility")],
              "menu visibility hook stays enabled before application launch");
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Custom image" action:NULL keyEquivalent:@""];
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
        item.image = image;
        SEL applicable = sel_registerName("_applicableImage");
        id (*getImage)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        const char *override = getenv("MENU_STARTUP_OVERRIDE");
        BOOL hasOverride = override != NULL;
        BOOL explicitOn = hasOverride && strcmp(override, "1") == 0;
        check((getImage(item, applicable) != nil) == explicitOn,
              "pre-launch presentation uses safe bundle or explicit configuration");
        check(serviceProbes == 0, "pre-launch image assignment and presentation do not probe services");

        // Simulate the application's lifecycle boundary, without NSApplication initialization or windows.
        StartupAppState *state = [StartupAppState new];
        NSApp = (NSApplication *)(id)state;
        check((getImage(item, applicable) != nil) == explicitOn && serviceProbes == 0,
              "allocated but not running application still avoids the private probe");
        applicationRunning = YES;
        BOOL serviceImage = !getenv("MENU_STARTUP_THROW") && !getenv("MENU_STARTUP_REGULAR")
            && !getenv("MENU_STARTUP_NIL_BUNDLE");
        @try {
            check((getImage(item, applicable) != nil) == (hasOverride ? explicitOn : serviceImage),
                  "running application resolves service bundle with safe fallback on failure");
            NSUInteger probes = serviceProbes;
            getImage(item, applicable);
            check(serviceProbes == probes && probes == (hasOverride ? 0u : 1u),
                  "service defaults resolve once and explicit configuration skips the probe");
            check(bundleProbes == ((!hasOverride && !getenv("MENU_STARTUP_THROW")
                                    && !getenv("MENU_STARTUP_REGULAR")) ? 1u : 0u),
                  "service bundle lookup is limited to confirmed view services");
        } @catch (NSException *exception) {
            check(NO, "view-service exception must not escape menu presentation");
        }
        NSApp = nil;
        check(item.image == image, "startup recovery preserves the model image");
        printf("MENU STARTUP: %d checks, %d failures\n", checks, failures);
        return failures ? 1 : 0;
    }
}
