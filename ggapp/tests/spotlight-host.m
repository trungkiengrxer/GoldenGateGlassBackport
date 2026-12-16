// Minimal AppKit host impersonating 26.6 Spotlight.app classes with exact verified ObjC type encodings
// (including animationWindowPadding=40, NSGlassView sibling background, SearchNavigationBar, and two-platter view tree)
// so GGSpotlight.dylib can be loaded and exercised headlessly without touching the live Spotlight process.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <stdio.h>
#import <stdlib.h>

@interface SUIUtilities : NSObject
+ (BOOL)isBrowseButtonAnimationEnabled;
+ (BOOL)isExpansionAnimationEnabled;
@end

@implementation SUIUtilities
+ (BOOL)isBrowseButtonAnimationEnabled { return YES; }
+ (BOOL)isExpansionAnimationEnabled { return YES; }
@end

@interface _TtC17SpotlightAppMacOS15SearchConstants : NSObject
+ (double)heightCollapsed;
+ (double)windowCornerRadius;
+ (double)standardWindowWidth;
+ (double)separatorHeight;
@end

@interface SPSpotlightPanel : NSPanel
@property (nonatomic, assign) NSDirectionalEdgeInsets windowPadding;
@property (nonatomic, assign) NSPoint dragOffset;
@property (nonatomic, assign) BOOL shouldCenter;
@property (nonatomic, assign) BOOL fakeKeyWindow;
@property (nonatomic, assign) BOOL fakeVisible;
@property (nonatomic, assign) BOOL isInvokingWithGesture;
@property (nonatomic, assign) int resignKeyCalls;
- (void)configureAppearanceAndBehavior;
- (NSPoint)defaultPositionOriginForWindowSize:(NSSize)size screen:(NSScreen *)screen;
- (NSRect)unpaddedFrameWithFrame:(NSRect)frame;
- (NSRect)paddedFrameWithFrame:(NSRect)frame;
@end

@implementation SPSpotlightPanel
- (instancetype)initWithContentRect:(NSRect)contentRect styleMask:(NSWindowStyleMask)style backing:(NSBackingStoreType)backingStoreType defer:(BOOL)flag {
    self = [super initWithContentRect:contentRect styleMask:style backing:backingStoreType defer:flag];
    if (self) {
        _windowPadding = NSDirectionalEdgeInsetsMake(40, 40, 40, 40);
        _shouldCenter = YES;
    }
    return self;
}
- (BOOL)isKeyWindow { return _fakeKeyWindow ? YES : [super isKeyWindow]; }
- (BOOL)isVisible { return _fakeVisible ? YES : [super isVisible]; }
- (void)resignKeyWindow {
    _resignKeyCalls += 1;
    [super resignKeyWindow];
}
- (void)configureAppearanceAndBehavior {
    self.opaque = NO;
    self.backgroundColor = [NSColor clearColor];
    self.level = 23;
}
- (NSPoint)defaultPositionOriginForWindowSize:(NSSize)size screen:(NSScreen *)screen {
    return NSMakePoint(200, 500);
}
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen {
    return frameRect;
}
- (NSRect)unpaddedFrameWithFrame:(NSRect)frame {
    // Match real 26.6 SPSpotlightPanel.unpaddedSize:padding: (maxpd against standardWindowWidth & heightCollapsed).
    double minW = [_TtC17SpotlightAppMacOS15SearchConstants standardWindowWidth];
    double minH = [_TtC17SpotlightAppMacOS15SearchConstants heightCollapsed];
    return NSMakeRect(frame.origin.x + _windowPadding.leading,
                      frame.origin.y + _windowPadding.bottom,
                      MAX(minW, frame.size.width - _windowPadding.leading - _windowPadding.trailing),
                      MAX(minH, frame.size.height - _windowPadding.top - _windowPadding.bottom));
}
- (NSRect)paddedFrameWithFrame:(NSRect)frame {
    return NSMakeRect(frame.origin.x - _windowPadding.leading,
                      frame.origin.y - _windowPadding.bottom,
                      frame.size.width + _windowPadding.leading + _windowPadding.trailing,
                      frame.size.height + _windowPadding.top + _windowPadding.bottom);
}
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseDragged:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {}
@end

@interface SPAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, assign) int toggleCount;
- (void)toggleSpotlightForScreen:(NSScreen *)screen;
@end

@implementation SPAppDelegate
- (void)toggleSpotlightForScreen:(NSScreen *)screen { self.toggleCount += 1; }
@end

@implementation _TtC17SpotlightAppMacOS15SearchConstants
+ (double)heightCollapsed { return 56.0; }
+ (double)windowCornerRadius { return 28.0; }
+ (double)standardWindowWidth { return 640.0; }
+ (double)separatorHeight { return 1.0; }
@end

@interface _TtC17SpotlightAppMacOS19SearchNavigationBar : NSView
@property (nonatomic, strong) NSView *horizontalStackView;
@property (nonatomic) NSEdgeInsets layoutMargins;
@end

@implementation _TtC17SpotlightAppMacOS19SearchNavigationBar
@end

@interface GGFlippedNavStack : NSView
@end
@implementation GGFlippedNavStack
- (BOOL)isFlipped { return YES; }
@end

@interface GGTestBackdropLayer : CALayer
@end
@implementation GGTestBackdropLayer
@end

@interface _TtC17SpotlightAppMacOS20MainWindowController : NSWindowController
@property (nonatomic, strong) SPSpotlightPanel *panelRef;
@property (nonatomic, assign) BOOL preInvokeDarkAqua;
- (SPSpotlightPanel *)spotlightPanel;
- (void)invokeSpotlightWithResetPosition:(BOOL)reset reason:(unsigned long long)reason animated:(BOOL)animated completion:(void (^)(void))completion;
- (void)dismissSpotlightWithAnimated:(BOOL)animated completion:(void (^)(void))completion;
@end

static int gEventSeq = 0;
static int gLastIslandDismissedSeq = 0;
static double gLastIslandDismissedTime = 0.0;
static int gLastDismissInvokeSeq = 0;
static double gLastDismissInvokeTime = 0.0;
static int gLastInvokeOrigAnimated = -1;
static int gLastDismissOrigAnimated = -1;

static void hostOnIslandState(const char *phase) {
    if (phase && strcmp(phase, "dismissed") == 0) {
        gLastIslandDismissedSeq = ++gEventSeq;
        gLastIslandDismissedTime = CACurrentMediaTime();
    }
}

static void hostDismissSpotlight(id self, SEL _cmd, BOOL animated, void (^completion)(void)) {
    gLastDismissInvokeSeq = ++gEventSeq;
    gLastDismissInvokeTime = CACurrentMediaTime();
    gLastDismissOrigAnimated = animated ? 1 : 0;
    if (completion) completion();
}

@implementation _TtC17SpotlightAppMacOS20MainWindowController
- (SPSpotlightPanel *)spotlightPanel { return self.panelRef; }
- (void)invokeSpotlightWithResetPosition:(BOOL)reset reason:(unsigned long long)reason animated:(BOOL)animated completion:(void (^)(void))completion {
    // Capture whether GGSpotlight already applied Dark Aqua BEFORE makeKeyAndOrderFront: runs!
    self.preInvokeDarkAqua = [self.panelRef.appearance.name isEqualToString:NSAppearanceNameDarkAqua];
    gLastInvokeOrigAnimated = animated ? 1 : 0;
    if (completion) completion();
}
@end

static NSView *findViewByIdentifier(NSView *root, NSString *ident) {
    if (!root) return nil;
    if ([root.identifier isEqualToString:ident]) return root;
    for (NSView *sub in root.subviews) {
        NSView *found = findViewByIdentifier(sub, ident);
        if (found) return found;
    }
    return nil;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        const char *dismissEnc = getenv("SPOTLIGHT_BREAK_CONTRACT") ? "v16@0:8" : "v28@0:8c16@?20";
        class_addMethod([_TtC17SpotlightAppMacOS20MainWindowController class],
                        @selector(dismissSpotlightWithAnimated:completion:),
                        (IMP)hostDismissSpotlight, dismissEnc);
        const char *dylibPath = argc > 1 ? argv[1] : NULL;
        if (!dylibPath) { fprintf(stderr, "usage: spotlight-host <GGSpotlight.dylib>\n"); return 2; }
        void *h = dlopen(dylibPath, RTLD_NOW);
        if (!h) { fprintf(stderr, "dlopen failed: %s\n", dlerror()); return 3; }

        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];

        const char *(*stateFn)(void) = dlsym(h, "gg_spotlight_state");
        const char *state = stateFn ? stateFn() : "missing";
        printf("STATE:%s\n", state);
        if (getenv("SPOTLIGHT_MISSING_COORDINATOR")) {
            printf("CONST_WIDTH:%.1f\n", [_TtC17SpotlightAppMacOS15SearchConstants standardWindowWidth]);
            return 0;
        }

        // Floating fixtures must not discover or send state to the user's live Island.
        void (*setDockEnabled)(int) = dlsym(h, "gg_spotlight_set_dock_enabled");
        int (*isDocked)(void) = dlsym(h, "gg_spotlight_is_docked");
        typedef void (*SetTestIslandFn)(int32_t, double, double, double, double, void (*)(const char *));
        SetTestIslandFn setTestIsland = (SetTestIslandFn)dlsym(h, "gg_spotlight_set_test_island");
        if (setTestIsland) setTestIsland(0, 0, 0, 0, 0, NULL);
        if (setDockEnabled) setDockEnabled(0);
        printf("FLOATING_FIXTURE_ISOLATED:%d\n", setTestIsland && setDockEnabled && isDocked && !isDocked());

        // Verify SearchConstants overrides when installed (width=520 floating, separatorHeight=8.0, collapsedHeight=86.0)
        printf("CONST_WIDTH:%.1f\n", [_TtC17SpotlightAppMacOS15SearchConstants standardWindowWidth]);
        printf("CONST_SEP:%.1f\n", [_TtC17SpotlightAppMacOS15SearchConstants separatorHeight]);
        printf("CONST_COLLAPSED:%.1f\n", [_TtC17SpotlightAppMacOS15SearchConstants heightCollapsed]);

        // Build realistic 26.6 Spotlight view tree with 40 pt animationWindowPadding around unpadded 520x86 rect.
        SPSpotlightPanel *panel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 500, 600, 166)
                                                                      styleMask:NSWindowStyleMaskBorderless
                                                                        backing:NSBackingStoreBuffered
                                                                          defer:NO];
        NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 166)];
        content.wantsLayer = YES;
        panel.contentView = content;

        // Unpadded host container inset by 40 pt on all sides (matching 26.6 animationWindowPadding)
        NSView *unpaddedHost = [[NSView alloc] initWithFrame:NSMakeRect(40, 40, 520, 86)];
        unpaddedHost.wantsLayer = YES;
        [content addSubview:unpaddedHost];

        // Sibling native NSGlassView (empty subviews, just like 26.6 SwiftUI MainWindowVisualEffectView)
        Class glassCls = NSClassFromString(@"NSGlassView") ?: NSClassFromString(@"NSGlassEffectView");
        NSView *outerGlass = glassCls ? [[glassCls alloc] initWithFrame:unpaddedHost.bounds] : [[NSView alloc] initWithFrame:unpaddedHost.bounds];
        if ([outerGlass respondsToSelector:@selector(setCornerRadius:)]) {
            [outerGlass setValue:@28.0 forKey:@"cornerRadius"];
        }
        if ([outerGlass respondsToSelector:@selector(set_adaptiveAppearance:)]) {
            [outerGlass setValue:@1 forKey:@"_adaptiveAppearance"];
        }
        [unpaddedHost addSubview:outerGlass];

        // Navigation container holding SearchNavigationBar + separatorView + contentContainerView
        NSView *navContainer = [[NSView alloc] initWithFrame:unpaddedHost.bounds];
        navContainer.wantsLayer = YES;
        [unpaddedHost addSubview:navContainer];

        _TtC17SpotlightAppMacOS19SearchNavigationBar *navBar = [[_TtC17SpotlightAppMacOS19SearchNavigationBar alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
        NSView *hstack = [[NSView alloc] initWithFrame:NSMakeRect(16, 15, 488, 56)];
        navBar.horizontalStackView = hstack;
        [navBar addSubview:hstack];
        [navContainer addSubview:navBar];

        NSView *separator = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 8)];
        separator.hidden = YES;
        [navContainer addSubview:separator];

        NSView *resultsContainer = [[NSView alloc] initWithFrame:NSZeroRect];
        resultsContainer.hidden = YES;
        [navContainer addSubview:resultsContainer];

        [panel configureAppearanceAndBehavior];

        _TtC17SpotlightAppMacOS20MainWindowController *wc = [[_TtC17SpotlightAppMacOS20MainWindowController alloc] initWithWindow:panel];
        wc.panelRef = panel;

        __block int invoked = 0;
        [wc invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:^{ invoked = 1; }];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];

        BOOL legacyChromeGone = (findViewByIdentifier(panel.contentView, @"GGSpotlightCampoChrome") == nil);
        BOOL identityTransform = CATransform3DIsIdentity(panel.contentView.layer.transform);
        BOOL isDarkAqua = [panel.appearance.name isEqualToString:NSAppearanceNameDarkAqua];
        NSNumber *adaptiveVal = [outerGlass respondsToSelector:@selector(_adaptiveAppearance)] ? [outerGlass valueForKey:@"_adaptiveAppearance"] : @(-1);
        double collapsedOuterRadius = [outerGlass respondsToSelector:@selector(cornerRadius)] ? [[outerGlass valueForKey:@"cornerRadius"] doubleValue] : -1.0;

        printf("INVOKED:%d\n", invoked);
        printf("PRE_INVOKE_DARK:%d\n", wc.preInvokeDarkAqua ? 1 : 0);
        printf("DARK_AQUA:%d\n", isDarkAqua ? 1 : 0);
        printf("LEGACY_CHROME_ABSENT:%d\n", legacyChromeGone ? 1 : 0);
        printf("IDENTITY_TRANSFORM:%d\n", identityTransform ? 1 : 0);
        printf("OUTER_ADAPTIVE:%d\n", adaptiveVal.intValue);
        printf("COLLAPSED_OUTER_RADIUS:%.1f\n", collapsedOuterRadius);
        printf("COLLAPSED_OUTER_HIDDEN:%d\n", outerGlass.hidden ? 1 : 0);

        // Expand panel to unpadded 520x430 (padded 600x510): top navBar 86 pt, 8 pt gap, results 336 pt
        unpaddedHost.frame = NSMakeRect(40, 40, 520, 430);
        outerGlass.frame = unpaddedHost.bounds;
        navContainer.frame = unpaddedHost.bounds;
        navBar.frame = NSMakeRect(0, 344, 520, 86);
        separator.frame = NSMakeRect(0, 336, 520, 8);
        separator.hidden = NO;
        resultsContainer.frame = NSMakeRect(0, 0, 520, 336);
        resultsContainer.hidden = NO;
        [panel setFrame:NSMakeRect(200, 200, 600, 510) display:NO];

        NSView *topPlatter = findViewByIdentifier(panel.contentView, @"GGSpotlightTopPlatter");
        NSView *resultsPlatter = findViewByIdentifier(panel.contentView, @"GGSpotlightResultsPlatter");
        BOOL splitActive = (topPlatter != nil && !topPlatter.hidden && resultsPlatter != nil && !resultsPlatter.hidden);
        double platterGap = splitActive ? (NSMinY(topPlatter.frame) - NSMaxY(resultsPlatter.frame)) : -1.0;
        BOOL topNotInContentBounds = (topPlatter != nil && topPlatter.superview != panel.contentView);
        double topRadius = (topPlatter && [topPlatter respondsToSelector:@selector(cornerRadius)]) ? [[topPlatter valueForKey:@"cornerRadius"] doubleValue] : -1.0;
        double resRadius = (resultsPlatter && [resultsPlatter respondsToSelector:@selector(cornerRadius)]) ? [[resultsPlatter valueForKey:@"cornerRadius"] doubleValue] : -1.0;

        printf("EXPANDED_OUTER_HIDDEN:%d\n", outerGlass.hidden ? 1 : 0);
        printf("SPLIT_ACTIVE:%d\n", splitActive ? 1 : 0);
        printf("SPLIT_NOT_ON_PADDED_ROOT:%d\n", topNotInContentBounds ? 1 : 0);
        printf("SPLIT_GAP:%.1f\n", platterGap);
        printf("SPLIT_TOP_RADIUS:%.1f\n", topRadius);
        printf("SPLIT_RES_RADIUS:%.1f\n", resRadius);
        printf("SPLIT_IDENTITY_TRANSFORM:%d\n", CATransform3DIsIdentity(panel.contentView.layer.transform) ? 1 : 0);

        __block int dismissed = 0;
        [wc dismissSpotlightWithAnimated:YES completion:^{ dismissed = 1; }];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        printf("DISMISSED:%d\n", dismissed);
        printf("LEVEL_AFTER_DISMISS:%ld\n", (long)panel.level);

        // Solarium simulation (no outer NSGlassView; SwiftUI CABackdropLayer + flipped NUIContainerStackView):
        if (getenv("SPOTLIGHT_SOLARIUM_HOST")) {
            SPSpotlightPanel *spPanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 500, 600, 166)
                                                                            styleMask:NSWindowStyleMaskBorderless
                                                                              backing:NSBackingStoreBuffered
                                                                                defer:NO];
            NSView *spContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 166)];
            spContent.wantsLayer = YES;
            spPanel.contentView = spContent;

            // Simulated SwiftUI 1-block CABackdropLayer outside navHost
            Class bdCls = NSClassFromString(@"CABackdropLayer") ?: [GGTestBackdropLayer class];
            CALayer *swiftGlassLayer = [bdCls layer];
            swiftGlassLayer.frame = NSMakeRect(40, 40, 520, 86);
            [spContent.layer addSublayer:swiftGlassLayer];

            GGFlippedNavStack *flippedHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(40, 40, 520, 86)];
            flippedHost.wantsLayer = YES;
            [spContent addSubview:flippedHost];

            _TtC17SpotlightAppMacOS19SearchNavigationBar *fNav = [[_TtC17SpotlightAppMacOS19SearchNavigationBar alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
            [flippedHost addSubview:fNav];

            NSView *fSep = [[NSView alloc] initWithFrame:NSMakeRect(0, 86, 520, 8)];
            fSep.hidden = YES;
            [flippedHost addSubview:fSep];

            NSView *fRes = [[NSView alloc] initWithFrame:NSZeroRect];
            fRes.hidden = YES;
            [flippedHost addSubview:fRes];

            [spPanel configureAppearanceAndBehavior];
            NSView *solTopCollapsed = findViewByIdentifier(spContent, @"GGSpotlightTopPlatter");
            printf("SOLARIUM_BACKDROP_HIDDEN:%d\n", swiftGlassLayer.hidden ? 1 : 0);
            printf("SOLARIUM_COLLAPSED_TOP:%d\n", (solTopCollapsed != nil && !solTopCollapsed.hidden) ? 1 : 0);

            // Expand in flipped Y-down coordinates: navBar 0..86, sep 86..94, results 94..430
            flippedHost.frame = NSMakeRect(40, 40, 520, 430);
            fNav.frame = NSMakeRect(0, 0, 520, 86);
            fSep.frame = NSMakeRect(0, 86, 520, 8);
            fSep.hidden = NO;
            fRes.frame = NSMakeRect(0, 94, 520, 336);
            fRes.hidden = NO;
            [spPanel setFrame:NSMakeRect(200, 200, 600, 510) display:NO];

            NSView *solTop = findViewByIdentifier(spContent, @"GGSpotlightTopPlatter");
            NSView *solRes = findViewByIdentifier(spContent, @"GGSpotlightResultsPlatter");
            NSView *solGrad = findViewByIdentifier(spContent, @"GGSpotlightTopGlassGradient");
            NSView *solRim = findViewByIdentifier(spContent, @"GGSpotlightSpecularRim");
            NSView *solBlend = findViewByIdentifier(spContent, @"GGSpotlightSensorBlend");
            NSView *solSensorCap = findViewByIdentifier(spContent, @"GGSpotlightSensorCap");
            NSWindow *shadowWin = nil;
            for (NSWindow *child in spPanel.childWindows) {
                if ([child.identifier isEqualToString:@"GGSpotlightShadowWindow"]) {
                    shadowWin = child;
                    break;
                }
            }
            NSView *solTopShadow = shadowWin ? findViewByIdentifier(shadowWin.contentView, @"GGSpotlightTopShadow") : nil;
            NSView *solResShadow = shadowWin ? findViewByIdentifier(shadowWin.contentView, @"GGSpotlightResultsShadow") : nil;
            BOOL solSplit = (solTop != nil && !solTop.hidden && solRes != nil && !solRes.hidden);
            double solGap = solSplit ? (NSMinY(solRes.frame) - NSMaxY(solTop.frame)) : -1.0;
            // Verify setMaxSize:(unpadded 520x56 => padded 600x136) cannot clip the 86 pt floating pill:
            [spPanel setMaxSize:NSMakeSize(600, 136)];
            BOOL maxSizeProtected = (spPanel.maxSize.height >= 165.5);
            // Glass gradient fills exact top platter bounds (no 1.5 pt inset workaround).
            BOOL gradExactBounds = (solGrad != nil && solTop != nil
                                    && fabs(NSMinX(solGrad.frame) - NSMinX(solTop.frame)) < 0.1
                                    && fabs(NSMinY(solGrad.frame) - NSMinY(solTop.frame)) < 0.1
                                    && fabs(NSWidth(solGrad.frame) - NSWidth(solTop.frame)) < 0.1
                                    && fabs(NSHeight(solGrad.frame) - NSHeight(solTop.frame)) < 0.1);
            // Dedicated specular rim sits ABOVE glassGradient and SearchNavigationBar in host.subviews z-order.
            NSArray<NSView *> *hostSubs = flippedHost.subviews;
            NSUInteger idxGrad = solGrad ? [hostSubs indexOfObject:solGrad] : NSNotFound;
            NSUInteger idxNav = [hostSubs indexOfObject:fNav];
            NSUInteger idxRim = solRim ? [hostSubs indexOfObject:solRim] : NSNotFound;
            BOOL specularAboveGrad = (solRim != nil && !solRim.hidden
                                      && idxRim != NSNotFound && idxGrad != NSNotFound && idxNav != NSNotFound
                                      && idxRim > idxGrad && idxRim > idxNav);
            CALayer *topShadLayer = solTopShadow.layer.sublayers.firstObject;
            CALayer *resShadLayer = solResShadow.layer.sublayers.firstObject;
            NSRect expectedShadowWinFrame = NSInsetRect(spPanel.frame, -64.0, -64.0);
            BOOL shadowsOk = (shadowWin != nil && shadowWin.ignoresMouseEvents && !shadowWin.hasShadow
                              && NSEqualRects(shadowWin.frame, expectedShadowWinFrame)
                              && findViewByIdentifier(spContent, @"GGSpotlightTopShadow") == nil
                              && findViewByIdentifier(spContent, @"GGSpotlightResultsShadow") == nil
                              && solTopShadow != nil && !solTopShadow.hidden
                              && solResShadow != nil && !solResShadow.hidden
                              && topShadLayer != nil && resShadLayer != nil
                              && topShadLayer.shadowPath != NULL && resShadLayer.shadowPath != NULL
                              && fabs(topShadLayer.shadowOpacity - 0.25f) < 0.01f
                              && fabs(topShadLayer.shadowRadius - 18.0) < 0.1
                              && fabs(topShadLayer.shadowOffset.height - (-8.0)) < 0.1
                              && !solTopShadow.layer.masksToBounds && !topShadLayer.masksToBounds);
            CALayer *gradSub = solGrad.layer.sublayers.firstObject;
            BOOL floatingGradCalibrated = (gradSub != nil
                                           && fabs(gradSub.opacity - 0.90f) < 0.02f
                                           && fabs(gradSub.frame.size.height - round(86.0 * 1.05)) < 1.0);
            BOOL sensorBlendPresent = (solBlend != nil && solBlend.hidden && (solSensorCap == nil || solSensorCap.hidden));
            // NUI lays the navigation bar out at the full grid width again after the panel hook.
            fNav.horizontalStackView = [[NSView alloc] initWithFrame:NSZeroRect];
            [fNav addSubview:fNav.horizontalStackView];
            BOOL fits = YES;
            for (NSNumber *w in @[@844, @844, @520]) {
                CGFloat width = w.doubleValue;
                flippedHost.frame = NSMakeRect(40, 40, width, 430);
                fNav.frame = NSMakeRect(0, 0, width, 86);
                fRes.frame = NSMakeRect(0, 94, width, 336);
                [spPanel setFrame:NSMakeRect(200, 200, width + 80, 510) display:NO];
                fNav.frame = NSMakeRect(0, 0, width, 86);
                NSEdgeInsets m = fNav.layoutMargins;
                fNav.horizontalStackView.frame = NSMakeRect(m.left, m.top, width - m.left - m.right, 57);
                NSRect row = [fNav convertRect:fNav.horizontalStackView.frame toView:flippedHost];
                fits &= fabs(NSMinX(row) - NSMinX(solTop.frame)) < 0.01 && fabs(NSWidth(row) - 520) < 0.01
                     && fabs(NSWidth(solRes.frame) - width) < 0.01;
            }
            printf("BROWSE_ROW_INSIDE_GLASS:%d\n", fits);
            BOOL expDisabled = ![SUIUtilities isExpansionAnimationEnabled];
            [spPanel orderOut:nil];
            BOOL shadowDetached = (spPanel.childWindows.count == 0);
            printf("SOLARIUM_SPLIT:%d\n", solSplit ? 1 : 0);
            printf("SOLARIUM_FLIPPED_GAP:%.1f\n", solGap);
            printf("SOLARIUM_GRADIENT_ACTIVE:%d\n", (solGrad != nil && !solGrad.hidden) ? 1 : 0);
            printf("SOLARIUM_GRADIENT_EXACT_BOUNDS:%d\n", gradExactBounds ? 1 : 0);
            printf("SOLARIUM_FLOATING_GRAD_CALIBRATED:%d\n", floatingGradCalibrated ? 1 : 0);
            printf("SOLARIUM_SPECULAR_ABOVE_GRAD:%d\n", specularAboveGrad ? 1 : 0);
            printf("SOLARIUM_SHADOWS_OK:%d\n", shadowsOk ? 1 : 0);
            printf("SOLARIUM_SHADOW_DETACHED:%d\n", shadowDetached ? 1 : 0);
            printf("SOLARIUM_SENSOR_BLEND_PRESENT:%d\n", sensorBlendPresent ? 1 : 0);
            printf("SOLARIUM_SEP_HIDDEN:%d\n", fSep.hidden ? 1 : 0);
            printf("MAXSIZE_CLAMP_PROTECTED:%d\n", maxSizeProtected ? 1 : 0);
            printf("SUI_EXP_DISABLED:%d\n", expDisabled ? 1 : 0);
            printf("PANEL_SHADOW_OFF:%d\n", spPanel.hasShadow ? 0 : 1);

            // Round 11 docked close regression checks through compiled GGSpotlight.dylib hooks:
            if (setTestIsland && ![[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion]) {
                setTestIsland(1, 726.5, 941.0, 59.0, 32.0, hostOnIslandState);
                if (setDockEnabled) setDockEnabled(1);

                SPSpotlightPanel *dockPanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(476, 843, 560, 170)
                                                                                  styleMask:NSWindowStyleMaskBorderless
                                                                                    backing:NSBackingStoreBuffered
                                                                                      defer:NO];
                dockPanel.fakeVisible = YES;
                dockPanel.fakeKeyWindow = YES;
                NSView *dockContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 560, 170)];
                dockContent.wantsLayer = YES;
                dockPanel.contentView = dockContent;

                GGFlippedNavStack *dockHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(40, 40, 480, 90)];
                dockHost.wantsLayer = YES;
                [dockContent addSubview:dockHost];

                _TtC17SpotlightAppMacOS19SearchNavigationBar *dockNav = [[_TtC17SpotlightAppMacOS19SearchNavigationBar alloc] initWithFrame:NSMakeRect(0, 0, 480, 90)];
                dockNav.wantsLayer = YES;
                [dockHost addSubview:dockNav];

                NSView *dockRes = [[NSView alloc] initWithFrame:NSZeroRect];
                dockRes.wantsLayer = YES;
                dockRes.hidden = YES;
                [dockHost addSubview:dockRes];

                [dockPanel configureAppearanceAndBehavior];
                _TtC17SpotlightAppMacOS20MainWindowController *dockWC = [[_TtC17SpotlightAppMacOS20MainWindowController alloc] initWithWindow:dockPanel];
                dockWC.panelRef = dockPanel;

                [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];

                // Expand results card in docked mode (unpadded 480x398 => padded 560x478)
                dockContent.frame = NSMakeRect(0, 0, 560, 478);
                dockHost.frame = NSMakeRect(40, 40, 480, 398);
                dockNav.frame = NSMakeRect(0, 0, 480, 90);
                dockRes.frame = NSMakeRect(0, 98, 480, 300);
                dockRes.hidden = NO;
                [dockPanel setFrame:NSMakeRect(476, 535, 560, 478) display:NO];

                NSWindow *dockShadowWin = nil;
                for (NSWindow *child in dockPanel.childWindows) {
                    if ([child.identifier isEqualToString:@"GGSpotlightShadowWindow"]) {
                        dockShadowWin = child;
                        break;
                    }
                }
                NSView *dockResPlatter = findViewByIdentifier(dockContent, @"GGSpotlightResultsPlatter");
                NSView *dockResShadow = dockShadowWin ? findViewByIdentifier(dockShadowWin.contentView, @"GGSpotlightResultsShadow") : nil;

                gLastIslandDismissedSeq = 0;
                gLastIslandDismissedTime = 0.0;
                gLastDismissInvokeSeq = 0;
                gLastDismissInvokeTime = 0.0;
                dockPanel.resignKeyCalls = 0;

                __block int dockDismissed = 0;
                [dockWC dismissSpotlightWithAnimated:YES completion:^{ dockDismissed += 1; }];

                BOOL noResignKeyT0 = (dockPanel.resignKeyCalls == 0 && dockPanel.ignoresMouseEvents);
                BOOL resultsAnimT0 = (dockResPlatter != nil && !dockResPlatter.hidden
                                      && [dockResPlatter.layer animationForKey:@"ggAccessoryOpacity"] != nil
                                      && [dockResPlatter.layer animationForKey:@"ggAccessoryTransform"] != nil
                                      && [dockResPlatter.layer animationForKey:@"ggAccessoryBlur"] != nil
                                      && dockResShadow != nil && !dockResShadow.hidden
                                      && [dockResShadow.layer animationForKey:@"ggAccessoryOpacity"] != nil
                                      && [dockResShadow.layer animationForKey:@"ggAccessoryTransform"] != nil
                                      && !dockRes.hidden
                                      && [dockRes.layer animationForKey:@"ggAccessoryOpacity"] != nil
                                      && [dockRes.layer animationForKey:@"ggAccessoryTransform"] != nil
                                      && [dockRes.layer animationForKey:@"ggAccessoryBlur"] != nil);
                BOOL deferredT0 = (dockDismissed == 0);

                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.60]];
                BOOL handoffOrder = (dockDismissed == 1
                                     && gLastIslandDismissedSeq > 0
                                     && gLastDismissInvokeSeq > gLastIslandDismissedSeq
                                     && (gLastDismissInvokeTime - gLastIslandDismissedTime) >= 0.010
                                     && dockPanel.childWindows.count == 0
                                     && dockPanel.level == 23
                                     && !dockPanel.ignoresMouseEvents
                                     && dockPanel.resignKeyCalls == 0);
                if (!handoffOrder) {
                    printf("DOCK_CLOSE_HANDOFF_DEBUG: dismissed=%d islSeq=%d invSeq=%d dt=%.4f children=%lu level=%ld ignMouse=%d resign=%d\n",
                           dockDismissed, gLastIslandDismissedSeq, gLastDismissInvokeSeq,
                           gLastDismissInvokeTime - gLastIslandDismissedTime,
                           (unsigned long)dockPanel.childWindows.count, (long)dockPanel.level,
                           dockPanel.ignoresMouseEvents ? 1 : 0, dockPanel.resignKeyCalls);
                }

                // Sibling appBrowsePanel transferOriginFrom: hijack regression (real 26.6 SPAppDelegate calls
                // [appBrowsePanel setFrame:display:] 5 us before dismissing the visible docked mainPanel).
                [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
                dockContent.frame = NSMakeRect(0, 0, 560, 170);
                dockHost.frame = NSMakeRect(40, 40, 480, 90);
                dockNav.frame = NSMakeRect(0, 0, 480, 90);
                dockRes.frame = NSZeroRect;
                dockRes.hidden = YES;
                [dockPanel setFrame:NSMakeRect(476, 843, 560, 170) display:NO];

                SPSpotlightPanel *browsePanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 400, 924, 560)
                                                                                    styleMask:NSWindowStyleMaskBorderless
                                                                                      backing:NSBackingStoreBuffered
                                                                                        defer:NO];
                browsePanel.fakeVisible = NO;
                NSView *browseContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 924, 560)];
                browseContent.wantsLayer = YES;
                browsePanel.contentView = browseContent;
                GGFlippedNavStack *browseHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(40, 40, 844, 480)];
                browseHost.wantsLayer = YES;
                [browseContent addSubview:browseHost];
                _TtC17SpotlightAppMacOS19SearchNavigationBar *browseNav = [[_TtC17SpotlightAppMacOS19SearchNavigationBar alloc] initWithFrame:NSMakeRect(0, 0, 844, 90)];
                browseNav.wantsLayer = YES;
                [browseHost addSubview:browseNav];
                // Simulate [appBrowsePanel transferOriginFrom:dockPanel] right before dismiss
                [browsePanel setFrame:NSMakeRect(294, 453, 924, 560) display:YES];

                BOOL siblingDidNotStealShadow = (dockPanel.childWindows.count == 1 && browsePanel.childWindows.count == 0);
                NSView *dockMorphBacking = findViewByIdentifier(dockContent, @"GGSpotlightMorphBacking");
                NSView *dockTopPlatter = findViewByIdentifier(dockContent, @"GGSpotlightTopPlatter");
                __block int siblingDismissed = 0;
                [dockWC dismissSpotlightWithAnimated:YES completion:^{ siblingDismissed += 1; }];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
                CGFloat midW = dockMorphBacking ? dockMorphBacking.frame.size.width : (dockTopPlatter ? dockTopPlatter.frame.size.width : 480.0);
                BOOL siblingOwnPanelShrank = (midW > 58.0 && midW < 450.0);
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.42]];
                BOOL siblingDismissFinished = (siblingDismissed == 1 && dockPanel.childWindows.count == 0);

                // Mid-close re-invoke cancels deferred dismiss cleanly without ever firing gOrigDismissSpotlight
                [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                __block int reinvokeDismissed = 0;
                [dockWC dismissSpotlightWithAnimated:YES completion:^{ reinvokeDismissed += 1; }];
                [dockWC invokeSpotlightWithResetPosition:NO reason:1 animated:YES completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.50]];
                BOOL reinvokeCancelled = (reinvokeDismissed == 0);

                // The outer native invoke returns last, after its completion opens a different panel.
                int32_t (*ownsPanel)(void *) = dlsym(h, "gg_spotlight_owns_panel");
                _TtC17SpotlightAppMacOS20MainWindowController *browseWC = [[_TtC17SpotlightAppMacOS20MainWindowController alloc] initWithWindow:browsePanel];
                browseWC.panelRef = browsePanel;
                [browseWC invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:^{
                    [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:nil];
                }];
                printf("NESTED_INVOKE_OWNER:%d\n", ownsPanel && ownsPanel((__bridge void *)dockPanel) && !ownsPanel((__bridge void *)browsePanel));

                dockPanel.fakeVisible = NO;
                [dockPanel orderOut:nil];
                setTestIsland(2, 726.5, 941.0, 59.0, 32.0, hostOnIslandState);
                browsePanel.fakeVisible = YES;
                [browseWC invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:nil];
                BOOL holding = browsePanel.alphaValue == 0;
                browsePanel.alphaValue = 1;
                dockPanel.alphaValue = 0.7;
                BOOL isolated = browsePanel.alphaValue == 0 && fabs(dockPanel.alphaValue - 0.7) < 0.01;
                [browseWC dismissSpotlightWithAnimated:NO completion:nil];
                printf("BROWSE_WAIT_ALPHA:%d\n", holding && isolated && browsePanel.alphaValue == 0);

                // SPAppDelegate.prepare sets the gesture flag AFTER the synchronous invoke.
                [browseWC invokeSpotlightWithResetPosition:NO reason:22 animated:NO completion:nil];
                browsePanel.isInvokingWithGesture = YES;
                BOOL pinchHeld = browsePanel.alphaValue == 0;
                [browseWC dismissSpotlightWithAnimated:NO completion:nil];
                browsePanel.isInvokingWithGesture = NO;
                printf("PINCH_WAIT:%d\n", pinchHeld && browsePanel.alphaValue == 0);
                setTestIsland(1, 726.5, 941.0, 59.0, 32.0, hostOnIslandState);
                dockPanel.fakeVisible = YES;
                [dockWC invokeSpotlightWithResetPosition:NO reason:22 animated:NO completion:nil];
                dockPanel.isInvokingWithGesture = YES;
                browsePanel.isInvokingWithGesture = NO;
                NSView *pinchShadow = nil;
                for (NSWindow *child in dockPanel.childWindows)
                    if ([child.identifier isEqualToString:@"GGSpotlightShadowWindow"])
                        pinchShadow = findViewByIdentifier(child.contentView, @"GGSpotlightTopShadow");
                BOOL tracking = pinchShadow.hidden && dockPanel.isInvokingWithGesture;
                dockPanel.isInvokingWithGesture = NO;
                printf("PINCH_COMMIT:%d\n", tracking && !pinchShadow.hidden && !dockPanel.isInvokingWithGesture);
                [dockWC invokeSpotlightWithResetPosition:NO reason:22 animated:NO completion:nil];
                dockPanel.isInvokingWithGesture = YES;
                __block int canceled = 0;
                int beforeCancel = gEventSeq;
                [dockWC dismissSpotlightWithAnimated:NO completion:^{ canceled++; }];
                dockPanel.isInvokingWithGesture = NO;
                printf("PINCH_CANCEL:%d\n", canceled == 1 && gLastIslandDismissedSeq == beforeCancel + 1 && gLastDismissInvokeSeq == beforeCancel + 2);
                dockPanel.fakeVisible = NO;
                [dockPanel orderOut:nil];
                browsePanel.fakeVisible = NO;
                [browsePanel orderOut:nil];
                if (setDockEnabled) setDockEnabled(0);
                setTestIsland(0, 0, 0, 0, 0, NULL);

                // Floating close white-pill regression: floating invoke & dismiss suppress Spotlight.app's native
                // WindowAnimationCoordinator (animated:NO), hide NSGlassEffectView on frame 0 of dismiss so WindowServer
                // CASDFLayer cannot linger pale white for 0.88 s, fade dark layers in ~0.14 s, and restore cleanly.
                SPSpotlightPanel *floatPanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(300, 500, 600, 166)
                                                                                   styleMask:NSWindowStyleMaskBorderless
                                                                                     backing:NSBackingStoreBuffered
                                                                                       defer:NO];
                floatPanel.fakeVisible = YES;
                floatPanel.fakeKeyWindow = YES;
                NSView *floatContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 166)];
                floatContent.wantsLayer = YES;
                floatPanel.contentView = floatContent;
                GGFlippedNavStack *floatHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(40, 40, 520, 86)];
                floatHost.wantsLayer = YES;
                [floatContent addSubview:floatHost];
                _TtC17SpotlightAppMacOS19SearchNavigationBar *floatNav = [[_TtC17SpotlightAppMacOS19SearchNavigationBar alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
                floatNav.wantsLayer = YES;
                [floatHost addSubview:floatNav];
                _TtC17SpotlightAppMacOS20MainWindowController *floatWC = [[_TtC17SpotlightAppMacOS20MainWindowController alloc] initWithWindow:floatPanel];
                floatWC.panelRef = floatPanel;

                gLastInvokeOrigAnimated = -1;
                gLastDismissOrigAnimated = -1;
                [floatWC invokeSpotlightWithResetPosition:YES reason:1 animated:YES completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                BOOL floatInvokeNoNativeAnim = (gLastInvokeOrigAnimated == 0);
                NSView *floatTopPlatter = findViewByIdentifier(floatContent, @"GGSpotlightTopPlatter");
                NSView *floatGrad = findViewByIdentifier(floatContent, @"GGSpotlightTopGlassGradient");
                BOOL floatOpenDarkReady = (floatTopPlatter != nil && !floatTopPlatter.hidden && floatGrad != nil && !floatGrad.hidden);

                __block int floatDismissed = 0;
                [floatWC dismissSpotlightWithAnimated:YES completion:^{ floatDismissed += 1; }];
                BOOL floatDismissGlassHiddenT0 = (floatDismissed == 0
                                                  && floatTopPlatter != nil && floatTopPlatter.hidden
                                                  && floatGrad != nil && [floatGrad.layer animationForKey:@"ggFloatingCloseFade"] != nil);
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.22]];
                BOOL floatDismissSettled = (floatDismissed == 1
                                            && gLastDismissOrigAnimated == 0
                                            && floatPanel.childWindows.count == 0
                                            && !floatPanel.ignoresMouseEvents
                                            && floatTopPlatter != nil && !floatTopPlatter.hidden);
                floatPanel.fakeVisible = NO;
                [floatPanel orderOut:nil];

                printf("DOCK_CLOSE_NO_RESIGN_KEY_T0:%d\n", noResignKeyT0 ? 1 : 0);
                printf("DOCK_CLOSE_RESULTS_ANIM_T0:%d\n", resultsAnimT0 ? 1 : 0);
                printf("DOCK_CLOSE_DEFERRED_T0:%d\n", deferredT0 ? 1 : 0);
                printf("DOCK_CLOSE_HANDOFF_ORDER:%d\n", handoffOrder ? 1 : 0);
                printf("DOCK_CLOSE_SIBLING_NO_STEAL:%d\n", (siblingDidNotStealShadow && siblingOwnPanelShrank && siblingDismissFinished) ? 1 : 0);
                printf("DOCK_CLOSE_REINVOKE_CANCELLED:%d\n", reinvokeCancelled ? 1 : 0);
                printf("FLOAT_OPEN_NO_WHITE_FLASH:%d\n", (floatInvokeNoNativeAnim && floatOpenDarkReady) ? 1 : 0);
                printf("FLOAT_CLOSE_NO_WHITE_GHOST:%d\n", (floatDismissGlassHiddenT0 && floatDismissSettled) ? 1 : 0);
            }
        }
        fflush(stdout);
    }
    return 0;
}
