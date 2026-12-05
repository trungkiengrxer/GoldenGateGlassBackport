// Window-free test of Catalyst sidebar hooks in SidebarUIKit.m (including primaryBackgroundStyle 1 and 2).
// Links GGApp.dylib as a plain CLI binary (so ggAppInit stops at inactive:nobundle), registers test doubles for the
// private UIKitCore Catalyst classes, calls gg_sidebar_uikit_install(), and verifies the hook behavior.
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

extern void gg_sidebar_uikit_install(void);

static int gFail;

static void expect(BOOL ok, const char *name, NSString *got) {
    printf("%s %s%s\n", ok ? "OK " : "FAIL", name, ok ? "" : [NSString stringWithFormat:@" (got: %@)", got].UTF8String);
    if (!ok) gFail = 1;
}

@interface _UIFloatingTabBarPlatformMetrics : NSObject
@property (nonatomic) BOOL supportsFloatingSidebar;
@end
@implementation _UIFloatingTabBarPlatformMetrics
- (void)setSupportsFloatingSidebar:(BOOL)v { _supportsFloatingSidebar = v; }
@end

@interface _UIFloatingTabBarPlatformMetrics_GlassMac : _UIFloatingTabBarPlatformMetrics
@end
@implementation _UIFloatingTabBarPlatformMetrics_GlassMac
- (instancetype)init {
    if ((self = [super init])) [self setSupportsFloatingSidebar:YES];
    return self;
}
@end

@interface _UISidebarPlatformMetrics : NSObject
@property (nonatomic) double fallbackCornerRadius;
@property (nonatomic) NSDirectionalEdgeInsets platterInsets;
@end
@implementation _UISidebarPlatformMetrics
- (void)setFallbackCornerRadius:(double)r { _fallbackCornerRadius = r; }
- (void)setPlatterInsets:(NSDirectionalEdgeInsets)insets { _platterInsets = insets; }
@end

@interface _UISidebarPlatformMetrics_Floating_Mac : _UISidebarPlatformMetrics
@end
@implementation _UISidebarPlatformMetrics_Floating_Mac
- (instancetype)init {
    if ((self = [super init])) {
        [self setFallbackCornerRadius:12.0];
        [self setPlatterInsets:NSDirectionalEdgeInsetsMake(8, 8, 8, 8)];
    }
    return self;
}
@end

@interface _UISplitViewControllerAdaptivePanelLayout : NSObject
@property (nonatomic) long rawStyle;
- (long)backgroundStyleForSplitViewControllerColumn:(long)column;
@end
@implementation _UISplitViewControllerAdaptivePanelLayout
- (long)backgroundStyleForSplitViewControllerColumn:(long)column {
    return _rawStyle;
}
@end

@interface _UISplitViewControllerAdaptiveImpl : NSObject
@property (nonatomic) long styleValue;
@property (nonatomic) long lastResolvedBgStyle;
- (void)_layoutColumnViewForColumn:(id)column layout:(id)layout;
- (long)primaryBackgroundStyle;
@end
@implementation _UISplitViewControllerAdaptiveImpl
- (long)primaryBackgroundStyle { return _styleValue; }
- (void)_layoutColumnViewForColumn:(id)column layout:(id)layout {
    _lastResolvedBgStyle = [layout backgroundStyleForSplitViewControllerColumn:[column longValue]];
}
@end

int main(void) {
    @autoreleasepool {
        gg_sidebar_uikit_install();

        _UIFloatingTabBarPlatformMetrics_GlassMac *tabMetrics = [_UIFloatingTabBarPlatformMetrics_GlassMac new];
        expect(tabMetrics.supportsFloatingSidebar == NO,
               "tab sidebar disables floating sidebar",
               tabMetrics.supportsFloatingSidebar ? @"YES" : @"NO");

        _UISidebarPlatformMetrics_Floating_Mac *sbMetrics = [_UISidebarPlatformMetrics_Floating_Mac new];
        NSDirectionalEdgeInsets ins = sbMetrics.platterInsets;
        expect(sbMetrics.fallbackCornerRadius == 0.0
                   && ins.top == 0 && ins.leading == 0 && ins.bottom == 0 && ins.trailing == 0,
               "floating mac metrics zeroes fallbackCornerRadius and platterInsets",
               [NSString stringWithFormat:@"r=%g insets=(%g,%g,%g,%g)",
                sbMetrics.fallbackCornerRadius, ins.top, ins.leading, ins.bottom, ins.trailing]);

        NSWindow *win = [NSWindow alloc];
        BOOL winFloating = ((BOOL (*)(id, SEL))objc_msgSend)(win, sel_registerName("_isSidebarFloating"));
        expect(winFloating == NO, "NSWindow _isSidebarFloating returns NO", winFloating ? @"YES" : @"NO");

        _UISplitViewControllerAdaptiveImpl *impl = [_UISplitViewControllerAdaptiveImpl new];
        _UISplitViewControllerAdaptivePanelLayout *layout = [_UISplitViewControllerAdaptivePanelLayout new];

        impl.styleValue = 1; // UISplitViewControllerBackgroundStyleSidebar (Books)
        layout.rawStyle = 0;
        [impl _layoutColumnViewForColumn:@0 layout:layout];
        expect(impl.lastResolvedBgStyle == 1,
               "primaryBackgroundStyle 1 (Books) column 0 raw 0 -> abutted (1)",
               @(impl.lastResolvedBgStyle).stringValue);

        impl.styleValue = 2; // private floating sidebar style (FaceTime)
        layout.rawStyle = 0;
        [impl _layoutColumnViewForColumn:@0 layout:layout];
        expect(impl.lastResolvedBgStyle == 1,
               "primaryBackgroundStyle 2 (FaceTime) column 0 raw 0 -> abutted (1)",
               @(impl.lastResolvedBgStyle).stringValue);

        impl.styleValue = 0; // UISplitViewControllerBackgroundStyleNone
        layout.rawStyle = 0;
        [impl _layoutColumnViewForColumn:@0 layout:layout];
        expect(impl.lastResolvedBgStyle == 0,
               "primaryBackgroundStyle 0 (None) column 0 raw 0 stays 0",
               @(impl.lastResolvedBgStyle).stringValue);

        impl.styleValue = 2;
        layout.rawStyle = 0;
        [impl _layoutColumnViewForColumn:@2 layout:layout];
        expect(impl.lastResolvedBgStyle == 0,
               "primaryBackgroundStyle 2 secondary column 2 raw 0 stays 0",
               @(impl.lastResolvedBgStyle).stringValue);

        impl.styleValue = 2;
        layout.rawStyle = 2;
        [impl _layoutColumnViewForColumn:@0 layout:layout];
        expect(impl.lastResolvedBgStyle == 2,
               "primaryBackgroundStyle 2 column 0 non-zero raw 2 stays 2",
               @(impl.lastResolvedBgStyle).stringValue);

        impl.styleValue = 2;
        layout.rawStyle = 0;
        long outside = [layout backgroundStyleForSplitViewControllerColumn:0];
        expect(outside == 0,
               "outside _layoutColumnViewForColumn:layout: raw 0 stays 0",
               @(outside).stringValue);
    }
    return gFail;
}
