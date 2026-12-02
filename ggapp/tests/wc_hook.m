// Window-free test of WindowControlHook's updateBezelConfiguration: swizzle (A29).
// Links GGApp.dylib as a plain CLI binary (so ggAppInit stops at inactive:nobundle), replaces AppKit's original IMP
// on NSThemeWidgetAquaduckVisualProvider with a test double returning 64-bit values before calling gg_wc_hook(), and
// verifies both the exact uint64_t return value and the hook side effects without creating any NSWindow.
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdint.h>

extern BOOL gg_wc_hook(void);

static int gFail;
static int gOrigCalls;
static int gButtonIDReads;
static uint64_t gReturnValue;
static __unsafe_unretained id gLastSelf;
static __unsafe_unretained id gLastCfg;

static void expect(BOOL ok, const char *name, NSString *got) {
    printf("%s %s%s\n", ok ? "OK " : "FAIL", name, ok ? "" : [NSString stringWithFormat:@" (got: %@)", got].UTF8String);
    if (!ok) gFail = 1;
}

static uint64_t fakeOrigUpdate(id self, SEL _cmd, id cfg) {
    gOrigCalls++;
    gLastSelf = self;
    gLastCfg = cfg;
    return gReturnValue;
}

static long long testButtonID(id self, SEL _cmd) {
    gButtonIDReads++;
    return 25;
}

int main(void) {
    @autoreleasepool {
        Class providerCls = NSClassFromString(@"NSThemeWidgetAquaduckVisualProvider");
        Class cfgCls = NSClassFromString(@"NSThemeWidgetBezelConfiguration");
        SEL sel = @selector(updateBezelConfiguration:);
        Method m = providerCls ? class_getInstanceMethod(providerCls, sel) : NULL;
        const char *enc = m ? method_getTypeEncoding(m) : NULL;
        expect(providerCls && cfgCls && m && enc && strcmp(enc, "Q24@0:8@16") == 0,
               "A29 target class and Q24@0:8@16 encoding present",
               enc ? @(enc) : @"missing");
        if (!providerCls || !cfgCls || !m) return 1;

        // Install our test double as the pre-swizzle implementation so gg_wc_hook captures it as oUpdate.
        method_setImplementation(m, (IMP)fakeOrigUpdate);
        BOOL hooked = gg_wc_hook();
        expect(hooked, "gg_wc_hook installs updateBezelConfiguration: swizzle", hooked ? @"YES" : @"NO");
        if (!hooked) return 1;

        Class testCfgCls = objc_allocateClassPair(cfgCls, "GGTestWidgetBezelCfg", 0);
        class_addMethod(testCfgCls, @selector(buttonID), (IMP)testButtonID, "q16@0:8");
        objc_registerClassPair(testCfgCls);

        id provider = [providerCls new];
        NSButton *btn = [[NSButton alloc] initWithFrame:NSZeroRect];
        ((void (*)(id, SEL, id))objc_msgSend)(provider, @selector(attachToButton:), btn);
        expect(btn.window == nil, "window-free button has no NSWindow", @"has window");

        __weak id weakCfg1 = nil;
        @autoreleasepool {
            id cfg1 = [testCfgCls new];
            weakCfg1 = cfg1;
            gReturnValue = 0x1122334455667788ULL;
            uint64_t got1 = ((uint64_t (*)(id, SEL, id))objc_msgSend)(provider, sel, cfg1);
            expect(gOrigCalls == 1 && gLastSelf == provider && gLastCfg == cfg1,
                   "hook calls original updateBezelConfiguration: with self and cfg",
                   [NSString stringWithFormat:@"calls=%d", gOrigCalls]);
            expect(got1 == 0x1122334455667788ULL,
                   "hook returns exact 64-bit uint64_t (0x1122334455667788)",
                   [NSString stringWithFormat:@"0x%llx", (unsigned long long)got1]);
            expect(gButtonIDReads == 1,
                   "hook side effect associates cfg on button and runs apply(self)",
                   [NSString stringWithFormat:@"reads=%d", gButtonIDReads]);
        }
        expect(weakCfg1 != nil, "hook retains cfg1 via associated object on button", @"nil (released)");

        __weak id weakCfg2 = nil;
        @autoreleasepool {
            id cfg2 = [testCfgCls new];
            weakCfg2 = cfg2;
            gReturnValue = 0xFEDCBA9876543210ULL;
            uint64_t got2 = ((uint64_t (*)(id, SEL, id))objc_msgSend)(provider, sel, cfg2);
            expect(got2 == 0xFEDCBA9876543210ULL,
                   "hook returns exact 64-bit uint64_t with high bit set (0xFEDCBA9876543210)",
                   [NSString stringWithFormat:@"0x%llx", (unsigned long long)got2]);
            expect(gOrigCalls == 2 && gButtonIDReads == 2,
                   "second update invokes original and apply(self) side effect",
                   [NSString stringWithFormat:@"calls=%d reads=%d", gOrigCalls, gButtonIDReads]);
        }
        expect(weakCfg1 == nil && weakCfg2 != nil,
               "second update replaces associated cfg1 and retains cfg2",
               [NSString stringWithFormat:@"cfg1=%@ cfg2=%@", weakCfg1, weakCfg2]);

        ((void (*)(id, SEL))objc_msgSend)(provider, @selector(detach));
    }
    return gFail;
}
