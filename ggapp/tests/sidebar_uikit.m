// Window-free test of Catalyst sidebar hooks in SidebarUIKit.m (including primaryBackgroundStyle 1 and 2).
// Links GGApp.dylib as a plain CLI binary (so ggAppInit stops at inactive:nobundle), registers test doubles for the
// private UIKitCore Catalyst classes, calls gg_sidebar_uikit_install(), and verifies the hook behavior.
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

extern void gg_sidebar_uikit_install(void);
extern void gg_sidebar_weather_unclip_install(void);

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

// Test doubles for 27.3 sidebar search bar margins (UIKit._UINavigationBarVisualProviderModernIOSSwift).
@interface GGFakeTraitCollection : NSObject
@property (nonatomic) long semanticContext;
@property (nonatomic) BOOL hasSidebarColumn;
- (long)_semanticContext;
- (BOOL)_hasSplitViewControllerContextSidebarColumn;
@end
@implementation GGFakeTraitCollection
- (long)_semanticContext { return _semanticContext; }
- (BOOL)_hasSplitViewControllerContextSidebarColumn { return _hasSidebarColumn; }
@end

@interface GGFakeSearchBar : NSObject
@property (nonatomic, strong) GGFakeTraitCollection *traitCollection;
@end
@implementation GGFakeSearchBar
@end

@interface GGFakeSearchController : NSObject
@property (nonatomic, strong) GGFakeSearchBar *searchBar;
@end
@implementation GGFakeSearchController
@end

@interface GGFakeNavItem : NSObject
@property (nonatomic, strong) GGFakeSearchController *searchController;
@end
@implementation GGFakeNavItem
@end

@interface GGFakeNavStack : NSObject
@property (nonatomic, strong) GGFakeNavItem *topItem;
@end
@implementation GGFakeNavStack
@end

@interface GGFakeNavBar : NSObject
@property (nonatomic) long idiom;
@property (nonatomic, strong) GGFakeTraitCollection *traitCollection;
- (long)_userInterfaceIdiom;
@end
@implementation GGFakeNavBar
- (long)_userInterfaceIdiom { return _idiom; }
@end

__attribute__((objc_runtime_name("UIKit._UINavigationBarVisualProviderModernIOSSwift")))
@interface GGFakeModernNavBarVPSwift : NSObject
@property (nonatomic, strong) GGFakeNavBar *navigationBar;
@property (nonatomic, strong) GGFakeNavStack *stack;
@property (nonatomic) NSDirectionalEdgeInsets rawMargins;
- (NSDirectionalEdgeInsets)resolvedSearchBarMargins;
@end
@implementation GGFakeModernNavBarVPSwift
- (NSDirectionalEdgeInsets)resolvedSearchBarMargins { return _rawMargins; }
@end

// Test doubles for 27.3 Weather unclipped sidebar ListRepresentable (SwiftUI._UIInheritedView).
@interface GGFakeUIView : NSObject {
    NSMutableArray *_subs;
}
@property (nonatomic) BOOL clipsToBounds;
- (NSArray *)subviews;
- (void)addSubview:(id)sub;
- (void)didAddSubview:(id)sub;
@end
@implementation GGFakeUIView
- (instancetype)init {
    if ((self = [super init])) _subs = [NSMutableArray array];
    return self;
}
- (NSArray *)subviews { return [_subs copy]; }
- (void)addSubview:(id)sub {
    [_subs addObject:sub];
    [self didAddSubview:sub];
}
- (void)didAddSubview:(id)sub { (void)sub; }
@end

__attribute__((objc_runtime_name("SwiftUI._UIInheritedView")))
@interface GGFakeInheritedView : GGFakeUIView
@end
@implementation GGFakeInheritedView
@end

__attribute__((objc_runtime_name("_TtGC7SwiftUI21UIKitPlatformViewHost17ListRepresentable_")))
@interface GGFakeListRepresentableHost : GGFakeUIView
@end
@implementation GGFakeListRepresentableHost
@end

__attribute__((objc_runtime_name("GGFakeHostingScrollContainer")))
@interface GGFakeHostingScrollContainer : GGFakeUIView
@end
@implementation GGFakeHostingScrollContainer
@end

int main(void) {
    @autoreleasepool {
        gg_sidebar_uikit_install();
        gg_sidebar_weather_unclip_install();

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

        // 27.3 Mac Catalyst Solarium sidebar search bar margins (8.0 pt leading/trailing, never 16.0).
        GGFakeModernNavBarVPSwift *vp = [GGFakeModernNavBarVPSwift new];
        GGFakeNavBar *nb = [GGFakeNavBar new];
        GGFakeTraitCollection *nbtc = [GGFakeTraitCollection new];
        GGFakeNavStack *stack = [GGFakeNavStack new];
        GGFakeNavItem *topItem = [GGFakeNavItem new];
        GGFakeSearchController *sc = [GGFakeSearchController new];
        GGFakeSearchBar *sb = [GGFakeSearchBar new];
        GGFakeTraitCollection *sbtc = [GGFakeTraitCollection new];
        nb.traitCollection = nbtc;
        sb.traitCollection = sbtc;
        sc.searchBar = sb;
        topItem.searchController = sc;
        stack.topItem = topItem;
        vp.navigationBar = nb;
        vp.stack = stack;

        // Case 1: Mac sidebar (_semanticContext == 2) with 26.6 stale 16pt large-title margins -> 8pt (preserving top/bottom).
        nb.idiom = 5;
        nbtc.semanticContext = 2;
        sbtc.hasSidebarColumn = NO;
        vp.rawMargins = NSDirectionalEdgeInsetsMake(4.0, 16.0, 2.0, 16.0);
        NSDirectionalEdgeInsets m1 = [vp resolvedSearchBarMargins];
        expect(m1.top == 4.0 && m1.leading == 8.0 && m1.bottom == 2.0 && m1.trailing == 8.0,
               "Mac sidebar (_semanticContext=2) resolves search bar margins to 8.0",
               [NSString stringWithFormat:@"(%g,%g,%g,%g)", m1.top, m1.leading, m1.bottom, m1.trailing]);

        // Case 2: Mac sidebar via searchBar trait _hasSplitViewControllerContextSidebarColumn -> 8pt.
        nbtc.semanticContext = 0;
        sbtc.hasSidebarColumn = YES;
        vp.rawMargins = NSDirectionalEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);
        NSDirectionalEdgeInsets m2 = [vp resolvedSearchBarMargins];
        expect(m2.leading == 8.0 && m2.trailing == 8.0,
               "Mac sidebar via searchBar sidebar trait resolves margins to 8.0",
               [NSString stringWithFormat:@"(%g,%g,%g,%g)", m2.top, m2.leading, m2.bottom, m2.trailing]);

        // Case 3: Mac non-sidebar preserves original margins untouched.
        nbtc.semanticContext = 0;
        sbtc.hasSidebarColumn = NO;
        vp.rawMargins = NSDirectionalEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);
        NSDirectionalEdgeInsets m3 = [vp resolvedSearchBarMargins];
        expect(m3.leading == 16.0 && m3.trailing == 16.0,
               "Mac non-sidebar preserves original search bar margins",
               [NSString stringWithFormat:@"(%g,%g,%g,%g)", m3.top, m3.leading, m3.bottom, m3.trailing]);

        // Case 4: Non-Mac (idiom 1) in sidebar preserves original margins untouched.
        nb.idiom = 1;
        nbtc.semanticContext = 2;
        sbtc.hasSidebarColumn = YES;
        vp.rawMargins = NSDirectionalEdgeInsetsMake(0.0, 10.0, 0.0, 10.0);
        NSDirectionalEdgeInsets m4 = [vp resolvedSearchBarMargins];
        expect(m4.leading == 10.0 && m4.trailing == 10.0,
               "Non-Mac sidebar preserves original search bar margins",
               [NSString stringWithFormat:@"(%g,%g,%g,%g)", m4.top, m4.leading, m4.bottom, m4.trailing]);

        // 27.3 Weather sidebar ListRepresentable unclip (removes 26.6 _ClipEffect slicing Cell 0 top border).
        GGFakeInheritedView *inhBefore = [GGFakeInheritedView new];
        inhBefore.clipsToBounds = YES;
        [inhBefore addSubview:[GGFakeListRepresentableHost new]];
        expect(inhBefore.clipsToBounds == NO,
               "Weather _UIInheritedView clears clipsToBounds when ListRepresentable is added",
               inhBefore.clipsToBounds ? @"YES" : @"NO");

        inhBefore.clipsToBounds = YES;
        expect(inhBefore.clipsToBounds == NO,
               "Weather _UIInheritedView blocks subsequent setClipsToBounds:YES when wrapping ListRepresentable",
               inhBefore.clipsToBounds ? @"YES" : @"NO");

        GGFakeInheritedView *inhOther = [GGFakeInheritedView new];
        inhOther.clipsToBounds = YES;
        [inhOther addSubview:[GGFakeHostingScrollContainer new]];
        expect(inhOther.clipsToBounds == YES,
               "Weather _UIInheritedView keeps clipsToBounds=YES for non-ListRepresentable subviews",
               inhOther.clipsToBounds ? @"YES" : @"NO");

        GGFakeUIView *plainView = [GGFakeUIView new];
        plainView.clipsToBounds = YES;
        [plainView addSubview:[GGFakeListRepresentableHost new]];
        expect(plainView.clipsToBounds == YES,
               "Non-_UIInheritedView keeps clipsToBounds=YES even with ListRepresentable subview",
               plainView.clipsToBounds ? @"YES" : @"NO");
    }
    return gFail;
}
