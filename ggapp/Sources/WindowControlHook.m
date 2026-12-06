// Attaches 27 style traffic lights (WindowControl.swift) to the 26.6 traffic light buttons. 26.6 lights go through
// NSThemeWidgetAquaduckVisualProvider -> _NSCoreHostingView<ThemeWidgetView> (child of _NSThemeWidget). After the original
// updateBezelConfiguration: and layout:, create our NSHostingView once as a child of the button, same frame, not taking
// the mouse; hide the original hosting view.
// Measured on 26.6: buttonID 25 close, 26 minimize, 27 zoom (0 before attach); _interactionState 0 normal, 1 disabled,
// 2 pressed, 4 mouse inside the light group; AppKit calls updateBezelConfiguration: again on press/release, entering/leaving
// the group, key change.
// GG_WC_SNAP=<directory>: 4 s after hooking, the app captures its own windows with traffic lights to PNG (for testing real
// apps when the shell has no screen recording permission; an app capturing its own windows needs no permission).
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "Checks.h"

BOOL ggSwizzle(Class c, SEL s, IMP imp, IMP *orig);
void ggLog(NSString *fmt, ...);
NSView *gg_wc_make(void);
void gg_wc_update(NSView *v, NSInteger buttonID, BOOL edited, BOOL obscured, NSInteger state, BOOL active, NSInteger zoomKind);
void gg_wc_drag(NSView *v, NSPoint p, NSInteger phase);

static IMP oUpdate, oLayout, oDown, oNext;
static Ivar ivButton, ivState;
static Class cButtonCfg, cWidgetCfg;
static char kView, kConfig;
static BOOL gUseCatalyst;

BOOL gg_wc_use_catalyst(void) { return gUseCatalyst; }

static void apply(id provider) {
    NSButton *b = object_getIvar(provider, ivButton);
    id cfg = b ? objc_getAssociatedObject(b, &kConfig) : nil;
    // Read KVC and ivars by offset only on the exact measured classes (valueForKey: with an unknown key throws).
    if (![cfg isKindOfClass:cWidgetCfg] || ![cfg isKindOfClass:cButtonCfg]) return;
    NSInteger bid = [[cfg valueForKey:@"buttonID"] integerValue];
    if (!b.window || bid < 25 || bid > 27) return;
    NSView *v = objc_getAssociatedObject(b, &kView);
    if (!v) {
        v = gg_wc_make();
        objc_setAssociatedObject(b, &kView, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [b addSubview:v];
    }
    v.frame = b.bounds;
    for (NSView *s in b.subviews)
        if (s != v && !s.hidden && [NSStringFromClass(s.class) containsString:@"_NSCoreHostingView"]) s.hidden = YES;
    NSInteger state = *(NSInteger *)((__bridge void *)cfg + ivar_getOffset(ivState));
    NSWindow *w = b.window;
    BOOL opt = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
    NSInteger zoom = (w.styleMask & NSWindowStyleMaskFullScreen) ? 2
        : (!opt && (w.styleMask & NSWindowStyleMaskResizable) && !(w.collectionBehavior & NSWindowCollectionBehaviorFullScreenNone)) ? 1 : 0;
    gg_wc_update(v, bid, [[cfg valueForKey:@"isEdited"] boolValue], [[cfg valueForKey:@"isObscured"] boolValue], state,
                 w.isKeyWindow || w.isMainWindow, zoom);
}

// Phase 1 app.tsv A29.updateBezelConfiguration.returnEncoding: Q24@0:8@16 (unsigned long long).
static uint64_t hUpdate(id self, SEL _cmd, id cfg) {
    uint64_t r = ((uint64_t (*)(id, SEL, id))oUpdate)(self, _cmd, cfg);
    NSButton *b = object_getIvar(self, ivButton);
    if (b && cfg) objc_setAssociatedObject(b, &kConfig, cfg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    apply(self);
    return r;
}

static void hLayout(id self, SEL _cmd) {
    ((void (*)(id, SEL))oLayout)(self, _cmd);
    apply(self);
}

// Drag gesture for FlexInteraction. Measured on 26.6: -[_NSThemeWidget mouseDown:] runs its own loop until mouse up,
// fetching events with -[NSWindow nextEventMatchingMask:untilDate:inMode:dequeue:]; cell tracking uses untilMouseUp NO so
// dragging off the light stops continueTracking calls, and local monitors do not see events inside this loop.
static NSView *dragButton, *dragHost;   // light currently held (main thread only, inside mouseDown:)
static void hDown(NSView *self, SEL _cmd, NSEvent *e) {
    NSView *v = ([self isKindOfClass:[NSControl class]] && !((NSControl *)self).enabled) ? nil : objc_getAssociatedObject(self, &kView);
    NSView *outerButton = dragButton, *outerHost = dragHost;
    if (v) { dragButton = self; dragHost = v; gg_wc_drag(v, [v convertPoint:e.locationInWindow fromView:nil], 0); }
    ((void (*)(id, SEL, NSEvent *))oDown)(self, _cmd, e);
    if (v) { gg_wc_drag(v, NSZeroPoint, 2); dragButton = outerButton; dragHost = outerHost; }
}
static NSEvent *hNext(NSWindow *self, SEL _cmd, NSEventMask mask, NSDate *until, NSRunLoopMode mode, BOOL dequeue) {
    NSEvent *e = ((NSEvent *(*)(id, SEL, NSEventMask, NSDate *, NSRunLoopMode, BOOL))oNext)(self, _cmd, mask, until, mode, dequeue);
    if (dragHost && e.type == NSEventTypeLeftMouseDragged && e.window == self && dragButton.window == self)
        gg_wc_drag(dragHost, [dragHost convertPoint:e.locationInWindow fromView:nil], 1);
    return e;
}

BOOL gg_wc_hook(void) {
    // app.tsv A29-A35 (177/179/181/302/304/375/376): runtime offsets, exact encodings.
    if (!ggCheckMethod("trafficLights", "NSThemeWidgetAquaduckVisualProvider", "updateBezelConfiguration:", "Q24@0:8@16", NO)
        || !ggCheckMethod("trafficLights", "NSThemeWidgetAquaduckVisualProvider", "layout", "v16@0:8", NO)
        || !ggCheckMethod("trafficLights", "_NSThemeWidget", "mouseDown:", "v24@0:8@16", NO)
        || !ggCheckMethod("trafficLights", "NSWindow", "nextEventMatchingMask:untilDate:inMode:dequeue:", "@44@0:8Q16@24@32c40", NO)
        || !ggCheckMethod("trafficLights", "NSThemeWidgetBezelConfiguration", "buttonID", "q16@0:8", NO)
        || !ggCheckMethod("trafficLights", "NSThemeWidgetBezelConfiguration", "isEdited", "c16@0:8", NO)
        || !ggCheckMethod("trafficLights", "NSThemeWidgetBezelConfiguration", "isObscured", "c16@0:8", NO)
        || !ggCheckMethod("trafficLights", "NSButtonBezelConfiguration", "interactionState", "q16@0:8", NO)
        || !ggCheckIvar("trafficLights", "NSThemeWidgetAquaduckVisualProvider", "button", "")
        || !ggCheckIvar("trafficLights", "NSButtonBezelConfiguration", "_interactionState", "q")) return NO;
    Class c = NSClassFromString(@"NSThemeWidgetAquaduckVisualProvider");
    cButtonCfg = NSClassFromString(@"NSButtonBezelConfiguration");
    cWidgetCfg = NSClassFromString(@"NSThemeWidgetBezelConfiguration");
    ivButton = c ? class_getInstanceVariable(c, "button") : NULL;
    ivState = cButtonCfg ? class_getInstanceVariable(cButtonCfg, "_interactionState") : NULL;
    if (!ivButton || !ivState || !cWidgetCfg) return NO;
    if (!ggSwizzle(c, @selector(updateBezelConfiguration:), (IMP)hUpdate, &oUpdate)) return NO;
    ggSwizzle(c, @selector(layout), (IMP)hLayout, &oLayout);
    if (ggSwizzle(NSClassFromString(@"_NSThemeWidget"), @selector(mouseDown:), (IMP)hDown, &oDown))
        ggSwizzle([NSWindow class], @selector(nextEventMatchingMask:untilDate:inMode:dequeue:), (IMP)hNext, &oNext);
    const char *snapDir = getenv("GG_WC_SNAP");
    if (snapDir) {
        NSString *dir = @(snapDir);
        // GG_WC_SNAP_DARK=1: switch this app's own NSApp.appearance to dark before capturing (system appearance untouched).
        if (getenv("GG_WC_SNAP_DARK")) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            CGImageRef (*shot)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
            for (NSWindow *w in NSApp.windows) {
                if (!shot || !w.visible || ![w standardWindowButton:NSWindowCloseButton]) continue;
                CGImageRef img = shot(CGRectNull, 8, (uint32_t)w.windowNumber, 1);
                if (!img) continue;
                NSString *p = [dir stringByAppendingFormat:@"/wc-%d-%ld.png", getpid(), (long)w.windowNumber];
                [[[[NSBitmapImageRep alloc] initWithCGImage:img] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:p atomically:YES];
                CGImageRelease(img);
                ggLog(@"traffic lights: captured %@", p);
            }
        });
    }
    return YES;
}

extern const char *const gg_spi_syms[];
static BOOL hasNSHostingView(void) {
    for (size_t i = 0; gg_spi_syms[i]; i++)
        if (strstr(gg_spi_syms[i], "NSHostingView") && !dlsym(RTLD_DEFAULT, gg_spi_syms[i])) return NO;
    return YES;
}

BOOL gg_wc_spi_check(void) {
    if (!hasNSHostingView()) {
        // Mac Catalyst binds SwiftUI to /System/iOSSupport without NSHostingView: use the QuartzCore CASDF renderer.
        gUseCatalyst = YES;
        if (!ggCheckMethod("trafficLights", "CASDFLayer", "setEffect:", "v24@0:8@16", NO)
            || !ggCheckMethod("trafficLights", "CASDFLayer", "setEffectOffset:", "v24@0:8d16", NO)
            || !ggCheckMethod("trafficLights", "CASDFElementLayer", "setMode:", "v24@0:8@16", NO)
            || !ggCheckMethod("trafficLights", "CASDFElementLayer", "setOperation:", "v24@0:8@16", NO)
            || !ggCheckMethod("trafficLights", "CASDFFillEffect", "setColor:", "v24@0:8^{CGColor=}16", NO)
            || !ggCheckMethod("trafficLights", "CASDFShadowEffect", "setColor:", "v24@0:8^{CGColor=}16", NO)
            || !ggCheckMethod("trafficLights", "CASDFShadowEffect", "setRadius:", "v24@0:8d16", NO)
            || !ggCheckMethod("trafficLights", "CASDFShadowEffect", "setOffset:", "v32@0:8{CGSize=dd}16", NO)
            || !ggCheckMethod("trafficLights", "CASDFGlassHighlightEffect", "setColor:", "v24@0:8^{CGColor=}16", NO)
            || !ggCheckMethod("trafficLights", "CASDFGlassHighlightEffect", "setAngle:", "v24@0:8d16", NO)
            || !ggCheckMethod("trafficLights", "CASDFGlassHighlightEffect", "setSpread:", "v24@0:8d16", NO)
            || !ggCheckMethod("trafficLights", "CASDFGlassHighlightEffect", "setHeight:", "v24@0:8d16", NO)
            || !ggCheckMethod("trafficLights", "CASDFGlassHighlightEffect", "setCurvature:", "v24@0:8d16", NO)
            || !ggCheckMethod("trafficLights", "CASDFGlassHighlightEffect", "setAmount:", "v24@0:8d16", NO)
            || !ggCheckMethod("trafficLights", "CASDFGlassHighlightEffect", "setGlobal:", "v20@0:8B16", NO)
            || !ggCheckMethod("trafficLights", "CAFilter", "filterWithType:", "@24@0:8@16", YES)) return NO;
        ggLog(@"traffic lights: using Catalyst QuartzCore renderer");
        return YES;
    }
    gUseCatalyst = NO;
    // app.tsv A13-A22 VWT rows 37-44 and A08/A09 full rows 113/115.
    static const uint32_t provider[] = {0, 0x11, 0x11, 0x11, 0x11, 0x11}, fill[] = {0, 0x11, 0x11, 0x11};
    const char *types[] = {"MaterialProvider", "CustomFillProvider", "8Material", "_ShapeSet", "_ColorMatrix", "materialEffect", "4Body7SwiftUI4View", "NSHostingView", NULL};
    for (size_t i = 0; types[i]; i++) if (!ggCheckSPI("trafficLights", types[i])) return NO;
    // app.tsv A08/A09 full records and exported anchors: defaulted requirements also keep their exact slots.
    const char *providerRequirements[] = {
        "$s7SwiftUI16MaterialProviderPSHTb",
        "$s7SwiftUI16MaterialProviderP13resolveLayers2inSayAA0C0VAAE5LayerVGAgAE7ContextV_tFTq",
        "$s7SwiftUI16MaterialProviderP22resolveForegroundStyle5level2inAA0C0VAAE0fG0VSgSi_AhAE7ContextVtFTq",
        "$s7SwiftUI16MaterialProviderP20resolveAdaptiveColor_2inAA0C0VAAE15ForegroundStyleVAA0G0VAAE11ResolvedHDRV_AgAE7ContextVtFTq",
        "$s7SwiftUI16MaterialProviderP21foregroundEnvironment_3foryAA0F6ValuesVz_AA0C0VtFTq",
        "$s7SwiftUI16MaterialProviderP22resolveBackgroundStyle5level2inAA0C0VAAE010ForegroundG0VSgSi_AhAE7ContextVtFTq"};
    const char *fillRequirements[] = {"$s7SwiftUI28_Material_CustomFillProviderPSQTb",
        "$s7SwiftUI28_Material_CustomFillProviderP11makeCALayerSo0H0CSgyFTq",
        "$s7SwiftUI28_Material_CustomFillProviderP13updateCALayeryySo0H0CFTq",
        "$s7SwiftUI28_Material_CustomFillProviderP4draw2in6boundsyAA15GraphicsContextVz_So6CGRectVtFTq"};
    for (uint32_t i = 0; i < 6; i++)
        if (!ggCheckRequirement("trafficLights", "$s7SwiftUI16MaterialProviderMp", providerRequirements[i], i)) return NO;
    for (uint32_t i = 0; i < 4; i++)
        if (!ggCheckRequirement("trafficLights", "$s7SwiftUI28_Material_CustomFillProviderMp", fillRequirements[i], i)) return NO;
    return ggCheckVWT("trafficLights", "$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV05GroupD0V5BlendOMa", 8, 8)
        && ggCheckVWT("trafficLights", "$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV05GroupD0VMa", 52, 56)
        && ggCheckVWT("trafficLights", "$s7SwiftUI8MaterialVAAE5LayerVMa", 49, 56)
        && ggCheckVWT("trafficLights", "$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerVMa", 16, 16)
        && ggCheckVWT("trafficLights", "$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV8ContentsO21GlassKeyFillHighlightVMa", 136, 136)
        && ggCheckVWT("trafficLights", "$s7SwiftUI8MaterialVAAE5LayerV6FilterVMa", 124, 128)
        && ggCheckVWT("trafficLights", "$s7SwiftUI9_ShapeSetVMa", 16, 16)
        && ggCheckVWT("trafficLights", "$s7SwiftUI8MaterialVMa", 17, 24)
        && ggCheckProtocol("trafficLights", "$s7SwiftUI16MaterialProviderMp", 1, 6, provider)
        && ggCheckProtocol("trafficLights", "$s7SwiftUI28_Material_CustomFillProviderMp", 1, 4, fill)
        && ggCheckRequirement("trafficLights", "$s7SwiftUI16MaterialProviderMp", "$s7SwiftUI16MaterialProviderP13resolveLayers2inSayAA0C0VAAE5LayerVGAgAE7ContextV_tFTq", 1);
}
