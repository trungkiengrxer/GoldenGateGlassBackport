// Window-free constructor tests. Fake classes exist before dlopen; no system method is changed.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static void noop(id self, SEL cmd, ...) {}
static int failures;
static int observed;
static id objectResult(id self, SEL cmd) { return nil; }
static id managerResult(id self, SEL cmd) { return [objc_getClass("FCActivityManager") new]; }
static void addObserver(id self, SEL cmd, id observer) { observed++; }
static void check(BOOL ok, NSString *name) {
    printf("%s feature.bridge.%s\n", ok ? "OK  " : "FAIL", name.UTF8String);
    failures += !ok;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *mode = @(argv[2]);
        if ([mode isEqual:@"preactivation"]) {
            void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
            check(library != NULL, @"preactivationLoads");
            NSString *path = [@(getenv("GG_HOME")) stringByAppendingPathComponent:@"Library/Logs/GoldenGate/ggisland.log"];
            check(![[NSFileManager defaultManager] fileExistsAtPath:path], @"preactivationOmitsStatuses");
            return failures ? 1 : 0;
        }
        // Focus fixtures register no real observer, XPC connection or window.
        Class manager = objc_allocateClassPair(NSObject.class, "FCActivityManager", 0);
        Class activity = objc_allocateClassPair(NSObject.class, "_FCActivity", 0);
        check(manager && activity, @"focusFixturesAreLocal");
        if (!manager || !activity) return 1;
        // island.tsv I03 rows 64-70 establish all seven exact method encodings.
        class_addMethod(object_getClass(manager), @selector(sharedActivityManager), (IMP)managerResult, "@16@0:8");
        class_addMethod(manager, @selector(addObserver:), (IMP)addObserver, [mode isEqual:@"focus"] ? "v16@0:8" : "v24@0:8@16");
        class_addMethod(manager, @selector(activeActivity), (IMP)objectResult, "@16@0:8");
        for (NSString *name in @[@"activityIdentifier", @"activityDisplayName", @"activitySymbolImageName", @"activityColorName"])
            class_addMethod(activity, NSSelectorFromString(name), (IMP)objectResult, "@16@0:8");
        objc_registerClassPair(manager);
        objc_registerClassPair(activity);
        // docs/multi-build/island.tsv 25G72 ControlCenter SystemBannerService rows 30-52.
        const char *selectors[] = {
            "showImage:onDisplayID:priority:msecUntilFade:",
            "showImage:onDisplayID:priority:msecUntilFade:withText:",
            "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:",
            "showImageAtPath:onDisplayID:priority:msecUntilFade:withText:", "fadeClassicImageOnDisplay:",
            "showFullScreenImage:onDisplayID:priority:msecToAnimate:", "showDisplayBrightness:value:max:isEnabled:",
            "showKeyboardBrightness:max:isEnabled:", "showVolume:max:isEnabled:", "showMute:max:isEnabled:",
            "showSmartRoutingConnected:", "showSmartRoutingConnectedWithUserInfo:",
            "showSmartRoutingConnected:batteryLevel:", "showSmartRoutingReverseRoute:text:completion:",
            "showSmartRoutingReverseRouteWithUserInfo:text:completion:",
            "showSmartRoutingLowBattery:productID:forCase:imageBundleIdentifier:imageName:batteryLevel:",
            "removeSmartRoutingForEvent:", "showListeningModeChange:address:", "showAccessoryWithType:text:batteryLevel:",
            "showAccessory:text:", "showAccessory:text:batteryLevel:", "showFocusMode:isOn:", "showLowBattery:"
        };
        const char *types[] = {
            "v36@0:8q16I24I28I32", "v44@0:8q16I24I28I32@36", "v48@0:8q16I24I28I32I36I40c44",
            "v44@0:8@16I24I28I32@36", "v20@0:8I16", "v36@0:8q16I24I28I32", "v40@0:8I16d20d28c36",
            "v36@0:8d16d24c32", "v36@0:8d16d24c32", "v36@0:8d16d24c32", "v24@0:8@16", "v24@0:8@16",
            "v32@0:8@16d24", "v40@0:8@16@24@?32", "v40@0:8@16@24@?32", "v56@0:8@16I24c28@32@40d48",
            "v24@0:8q16", "v32@0:8q16@24", "v40@0:8q16@24d32", "v32@0:8@16@24", "v40@0:8@16@24d32",
            "v28@0:8@16c24", "v24@0:8d16"
        };
        Class service = Nil;
        if (![mode isEqual:@"class"]) {
            service = objc_allocateClassPair(NSObject.class, "_TtC16ControlCenterApp19SystemBannerService", 0);
            for (int i = 0; i < 23; i++) {
                if ([mode isEqual:@"selector"] && i == 4) continue;
                class_addMethod(service, sel_registerName(selectors[i]), (IMP)noop,
                                [mode isEqual:@"encoding"] && i == 8 ? "v16@0:8" : types[i]);
            }
            objc_registerClassPair(service);
        }
        // No NSPanel instance is created. Only its inherited ordering ABI is inspected.
        Class window = objc_allocateClassPair(NSPanel.class, "_TtC16ControlCenterApp18SystemBannerWindow", 0);
        if ([mode isEqual:@"banner"]) class_addMethod(window, @selector(orderFront:), (IMP)noop, "v16@0:8");
        objc_registerClassPair(window);
        IMP original = service ? method_getImplementation(class_getInstanceMethod(service, @selector(showVolume:max:isEnabled:))) : NULL;
        void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        int (*count)(void) = dlsym(library, "gg_island_hook_count");
        BOOL osd = ![@[@"class", @"selector", @"encoding", @"disabled"] containsObject:mode];
        check(count && count() == (osd ? 23 : 0), @"allOrNothingHooks");
        if (!osd && original) check(method_getImplementation(class_getInstanceMethod(service, @selector(showVolume:max:isEnabled:))) == original,
                                    @"failedCheckLeavesOriginal");
        NSString *path = [@(getenv("GG_HOME")) stringByAppendingPathComponent:@"Library/Logs/GoldenGate/ggisland.log"];
        NSString *contents = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
        if ([mode isEqual:@"disabled"]) check(contents.length == 0, @"killSwitchOmitsStatuses");
        else {
            NSString *expected = osd ? @"feature osd-hooks=on (checks passed)" : @"feature osd-hooks=off (";
            check([contents containsString:expected], @"statusReason");
            check([contents containsString:[mode isEqual:@"banner"] ? @"feature banner-window=off (" : @"feature banner-window=on (checks passed)"], @"bannerIsolation");
            BOOL focus = ![mode isEqual:@"focus"];
            check([contents containsString:focus ? @"feature focus=on (checks passed)" : @"feature focus=off (wrong encoding"], @"focusIsolation");
            check(observed == (focus ? 1 : 0), @"focusCheckPreventsUnsafeRegistration");
            check([contents rangeOfString:@"^\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2} [+-]\\d{4} \\[\\d+\\] feature osd-hooks=(on \\(checks passed\\)|off \\([^\\n]+\\))\\n" options:NSRegularExpressionSearch].location != NSNotFound,
                  @"datedStatus");
        }
        return failures ? 1 : 0;
    }
}
