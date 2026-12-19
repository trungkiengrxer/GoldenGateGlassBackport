// Catalyst sidebars (UIKit in Mac Catalyst apps: Podcasts, Books, News, Stocks, Home) like macOS 27.
// UIKit draws the sidebar itself, not through NSSplitViewItem. Three places where 27 differs from 26.6:
//
// 1. Tab sidebar (UITabBarController, Podcasts): 27 -[_UIFloatingTabBarPlatformMetrics_GlassMac init] (0x1ac351f6c, selector
//    names resolved from objc_msgSend$ stubs) calls setSupportsFloatingSidebar:NO; 26.6 sets YES. The other setters of this
//    function already match 27 on 26.6 (setSidebarBackgroundProvider:, setPrefersTrailingSidebarButton: exist only in 27).
//    When not floating, -[_UITabOutlineView _updateSidebarStyle] (27 0x1ac98c5bc, same branch on 26.6) sets the
//    abuttedBackground (_UIViewGlass variant 10) and border 0; the content layout stays overlap in both versions
//    (-[UITabBarControllerSidebar _resolvedLayout]: Mac + Solarium -> overlap), so content runs under the sidebar glass like 27.
//
// 2. Sidebar metrics (_UISidebarPlatformMetrics, also used by Books' UISplitViewController): UIKitCore 27 removes the
//    _Floating and _Floating_Mac classes; 27 base class -init (0x1ac4e6e34) sets fallbackCornerRadius 0, platterInsets 0,
//    floatingBackground = _UIViewGlass variant 9 (flexible), abuttedBackground = variant 10. 26.6 sets both backgrounds in
//    -[_UISidebarPlatformMetrics_Floating init] (the 26.6 base class leaves them nil), _Floating_Mac adds a radius and an
//    8 pt inset. Keep the 26.6 -init, then set radius and platter insets to 0. (Replacing it with the 26.6 base class -init
//    loses the background: the sidebar becomes transparent or white.)
//
// 3. Top inset: 26.6 -[NSThemeFrame _updateContentLayoutGuideFrame] (0x7ff806e115a0) sends -[_UISidebarPartitionAdapter
//    setTopSidebarInset:] with the titlebar/toolbar inset + 8.0 when -[NSWindow _isSidebarFloating] (the UIKit adapter has
//    no allowsFloatingLayout, so it is always "floating"). AppKit 27 no longer adds 8 (0x18a42a038..0x18a42a144). In
//    Catalyst processes the window does not treat the sidebar as floating.
//
// 4. Sidebar search bar margins: 26.6 -[_TtC5UIKit44_UINavigationBarVisualProviderModernIOSSwift resolvedSearchBarMargins]
//    (0x7ff91ab7a570) checks toolbarLocation == 0 && prefersLargeTitles (0x7ff91ab7a050) and transiently returns 16 pt large-title
//    margins during Weather's initial layout (shrinking UISearchBarTextField to 216 pt until clicked, when it snaps to 228 pt).
//    UIKitCore 27.3 (0x1acefee78..0x1aceff078, helper 0x1acf0dba8) resolves automatic large-title mode to .never on Mac/sidebar
//    and returns 8.0 pt leading/trailing margins when _UISolariumEnabled() && idiom == Mac && (_semanticContext == 2 ||
//    searchBar.traitCollection._hasSplitViewControllerContextSidebarColumn).
//
// 5. Weather sidebar list clip: 26.6 Weather applies _ClipEffect (.clipped()) to its sidebar List (0x1008f9f30), wrapping
//    ListRepresentable in a SwiftUI._UIInheritedView (clipsToBounds=YES) at safeArea.top and slicing off the top 3 pt of the
//    first location card's outer selection border. 27.3 Weather removes _ClipEffect from the sidebar List (0x10091ee00..0x10091f49c).
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import "Checks.h"
BOOL ggSettingDefault(NSString *key, BOOL def);

void ggLog(NSString *fmt, ...);

typedef struct { double top, leading, bottom, trailing; } GGEdgeInsets;   // NSDirectionalEdgeInsets

static IMP gGlassMacInit;
static id hGlassMacInit(id self, SEL _cmd) {
    self = ((id (*)(id, SEL))gGlassMacInit)(self, _cmd);
    SEL s = sel_registerName("setSupportsFloatingSidebar:");
    if ([self respondsToSelector:s]) ((void (*)(id, SEL, BOOL))objc_msgSend)(self, s, NO);
    return self;
}

static IMP gFloatingMacInit;
static id hFloatingMacInit(id self, SEL _cmd) {
    self = ((id (*)(id, SEL))gFloatingMacInit)(self, _cmd);
    SEL r = sel_registerName("setFallbackCornerRadius:"), p = sel_registerName("setPlatterInsets:");
    if ([self respondsToSelector:r]) ((void (*)(id, SEL, double))objc_msgSend)(self, r, 0);
    if ([self respondsToSelector:p]) ((void (*)(id, SEL, GGEdgeInsets))objc_msgSend)(self, p, (GGEdgeInsets){0, 0, 0, 0});
    return self;
}

static BOOL retNO(id self, SEL _cmd) { return NO; }

/// UISplitViewController sidebar column background (Books): -[_UISplitViewControllerAdaptiveImpl _layoutColumnViewForColumn:layout:]
/// takes the background style from -[_UISplitViewControllerAdaptivePanelLayout backgroundStyleForSplitViewControllerColumn:]
/// (a table precomputed by the Swift layout engine) then backgroundForBackgroundStyle: (26.6 0x7ff91ace78e0, 27 0x1ac578aec,
/// same mapping: 1 abutted, 2 floating). Measured at runtime on Books 26.6: floating column -> 2 (floatingBackground), edge
/// column (platterInsets 0) -> 0, no background, content shows through behind the sidebar. [I] 27 gives an edge sidebar
/// column the abutted background (branch 1 only fits edge sidebars; the non-floating 27 tab sidebar also uses
/// abuttedBackground); the 27 layout engine (Swift, stripped) has not been read. Applies only to the primary column when the
/// split view sets primaryBackgroundStyle = sidebar (1) or the private floating sidebar style (2, used by FaceTime).
static IMP gLayoutColumn, gPanelBgStyle;
static __unsafe_unretained id gLayingOutImpl;   // main thread only, during _layoutColumnViewForColumn:layout:
static void hLayoutColumn(id self, SEL _cmd, id column, id layout) {
    id prev = gLayingOutImpl;
    gLayingOutImpl = self;
    ((void (*)(id, SEL, id, id))gLayoutColumn)(self, _cmd, column, layout);
    gLayingOutImpl = prev;
}
static long hPanelBgStyle(id self, SEL _cmd, long column) {
    long st = ((long (*)(id, SEL, long))gPanelBgStyle)(self, _cmd, column);
    SEL p = sel_registerName("primaryBackgroundStyle");
    if (st == 0 && column == 0 && gLayingOutImpl && [gLayingOutImpl respondsToSelector:p]) {
        long pbs = ((long (*)(id, SEL))objc_msgSend)(gLayingOutImpl, p);
        if (pbs == 1 || pbs == 2) return 1;
    }
    return st;
}

/// Replaces the IMP of -[cls sel] once; returns YES when replaced (or already our IMP).
static BOOL ggReplace(NSString *cls, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(NSClassFromString(cls), sel);
    if (!m) return NO;
    if (method_getImplementation(m) == imp) return YES;
    IMP o = method_setImplementation(m, imp);
    if (orig) *orig = o;
    return YES;
}

/// Overrides -[cls sel] only on `cls` (using class_addMethod if inherited from superclass), storing the prior IMP in *orig.
static BOOL ggOverrideOnClass(Class cls, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP cur = method_getImplementation(m);
    if (cur == imp) return YES;
    if (orig) *orig = cur;
    if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, imp);
    }
    return YES;
}

static BOOL ggSolariumEnabled(void) {
    static BOOL (*fn)(void);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ fn = (BOOL (*)(void))dlsym(RTLD_DEFAULT, "_UISolariumEnabled"); });
    return fn ? fn() : YES;
}

static IMP gResolvedSearchBarMargins;
static GGEdgeInsets hResolvedSearchBarMargins(id self, SEL _cmd) {
    GGEdgeInsets r = ((GGEdgeInsets (*)(id, SEL))gResolvedSearchBarMargins)(self, _cmd);
    if (!ggSolariumEnabled()) return r;
    SEL nbSel = sel_registerName("navigationBar");
    id nb = [self respondsToSelector:nbSel] ? ((id (*)(id, SEL))objc_msgSend)(self, nbSel) : nil;
    SEL idiomSel = sel_registerName("_userInterfaceIdiom");
    if (!nb || ![nb respondsToSelector:idiomSel]) return r;
    if (((long (*)(id, SEL))objc_msgSend)(nb, idiomSel) != 5) return r;   // UIUserInterfaceIdiomMac
    BOOL inSidebar = NO;
    SEL tcSel = sel_registerName("traitCollection");
    SEL semSel = sel_registerName("_semanticContext");
    id tc = [nb respondsToSelector:tcSel] ? ((id (*)(id, SEL))objc_msgSend)(nb, tcSel) : nil;
    if (tc && [tc respondsToSelector:semSel] && ((long (*)(id, SEL))objc_msgSend)(tc, semSel) == 2) {
        inSidebar = YES;
    } else {
        SEL stackSel = sel_registerName("stack"), topSel = sel_registerName("topItem");
        SEL scSel = sel_registerName("searchController"), sbSel = sel_registerName("searchBar");
        SEL sbColSel = sel_registerName("_hasSplitViewControllerContextSidebarColumn");
        id stack = [self respondsToSelector:stackSel] ? ((id (*)(id, SEL))objc_msgSend)(self, stackSel) : nil;
        id top = (stack && [stack respondsToSelector:topSel]) ? ((id (*)(id, SEL))objc_msgSend)(stack, topSel) : nil;
        id sc = (top && [top respondsToSelector:scSel]) ? ((id (*)(id, SEL))objc_msgSend)(top, scSel) : nil;
        id sb = (sc && [sc respondsToSelector:sbSel]) ? ((id (*)(id, SEL))objc_msgSend)(sc, sbSel) : nil;
        id sbtc = (sb && [sb respondsToSelector:tcSel]) ? ((id (*)(id, SEL))objc_msgSend)(sb, tcSel) : nil;
        if (sbtc && [sbtc respondsToSelector:sbColSel]) {
            inSidebar = ((BOOL (*)(id, SEL))objc_msgSend)(sbtc, sbColSel);
        }
    }
    if (inSidebar) {
        r.leading = 8.0;
        r.trailing = 8.0;
    }
    return r;
}

static BOOL ggHasListRepresentableSubview(id view) {
    SEL subSel = sel_registerName("subviews");
    if (![view respondsToSelector:subSel]) return NO;
    NSArray *subs = ((id (*)(id, SEL))objc_msgSend)(view, subSel);
    for (id sub in subs) {
        if ([NSStringFromClass([sub class]) containsString:@"ListRepresentable"]) return YES;
    }
    return NO;
}

static IMP gInhSetClipsToBounds, gInhDidAddSubview;
static void hInhSetClipsToBounds(id self, SEL _cmd, BOOL clip) {
    if (clip && ggHasListRepresentableSubview(self)) clip = NO;
    ((void (*)(id, SEL, BOOL))gInhSetClipsToBounds)(self, _cmd, clip);
}

static void hInhDidAddSubview(id self, SEL _cmd, id sub) {
    ((void (*)(id, SEL, id))gInhDidAddSubview)(self, _cmd, sub);
    if (sub && [NSStringFromClass([sub class]) containsString:@"ListRepresentable"]) {
        ((void (*)(id, SEL, BOOL))gInhSetClipsToBounds)(self, sel_registerName("setClipsToBounds:"), NO);
    }
}

void gg_sidebar_weather_unclip_install(void) {
    Class inh = NSClassFromString(@"SwiftUI._UIInheritedView");
    if (!inh) return;
    if (!ggCheckMethod("sidebarCatalyst", "SwiftUI._UIInheritedView", "setClipsToBounds:", "v20@0:8c16", NO)
        || !ggCheckMethod("sidebarCatalyst", "SwiftUI._UIInheritedView", "didAddSubview:", "v24@0:8@16", NO)) return;
    BOOL c1 = ggOverrideOnClass(inh, sel_registerName("setClipsToBounds:"), (IMP)hInhSetClipsToBounds, &gInhSetClipsToBounds);
    BOOL c2 = ggOverrideOnClass(inh, sel_registerName("didAddSubview:"), (IMP)hInhDidAddSubview, &gInhDidAddSubview);
    ggLog(@"Weather sidebar list unclip 27: setClipsToBounds %d, didAddSubview %d", c1, c2);
}

void gg_sidebar_uikit_install(void) {
    if (!NSClassFromString(@"_UISidebarPlatformMetrics")) return;   // not a Catalyst process
    if (!ggSettingDefault(@"GGApp.sidebarCatalyst", YES)) { gg_feature_log("sidebarCatalyst", NO, "disabled in settings"); return; }
    // app.tsv A50-A55, rows 22/24/26/218/220/222/224/226/340.
    if (!ggCheckMethod("sidebarCatalyst", "_UIFloatingTabBarPlatformMetrics_GlassMac", "init", "@16@0:8", NO)
        || !ggCheckMethod("sidebarCatalyst", "_UIFloatingTabBarPlatformMetrics", "setSupportsFloatingSidebar:", "v20@0:8c16", NO)
        || !ggCheckMethod("sidebarCatalyst", "_UISidebarPlatformMetrics_Floating_Mac", "init", "@16@0:8", NO)
        || !ggCheckMethod("sidebarCatalyst", "_UISidebarPlatformMetrics", "setFallbackCornerRadius:", "v24@0:8d16", NO)
        || !ggCheckMethod("sidebarCatalyst", "_UISidebarPlatformMetrics", "setPlatterInsets:", "v48@0:8{NSDirectionalEdgeInsets=dddd}16", NO)
        || !ggCheckMethod("sidebarCatalyst", "NSWindow", "_isSidebarFloating", "c16@0:8", NO)
        || !ggCheckMethod("sidebarCatalyst", "_UISplitViewControllerAdaptiveImpl", "_layoutColumnViewForColumn:layout:", "v32@0:8@16@24", NO)
        || !ggCheckMethod("sidebarCatalyst", "_UISplitViewControllerAdaptiveImpl", "primaryBackgroundStyle", "q16@0:8", NO)
        || !ggCheckMethod("sidebarCatalyst", "_UISplitViewControllerAdaptivePanelLayout", "backgroundStyleForSplitViewControllerColumn:", "q24@0:8q16", NO)) return;
    BOOL tab = ggReplace(@"_UIFloatingTabBarPlatformMetrics_GlassMac", @selector(init), (IMP)hGlassMacInit, &gGlassMacInit);
    BOOL metrics = ggReplace(@"_UISidebarPlatformMetrics_Floating_Mac", @selector(init), (IMP)hFloatingMacInit, &gFloatingMacInit);
    BOOL top = ggReplace(@"NSWindow", sel_registerName("_isSidebarFloating"), (IMP)retNO, NULL);
    BOOL split = ggReplace(@"_UISplitViewControllerAdaptiveImpl", sel_registerName("_layoutColumnViewForColumn:layout:"), (IMP)hLayoutColumn, &gLayoutColumn)
              && ggReplace(@"_UISplitViewControllerAdaptivePanelLayout", sel_registerName("backgroundStyleForSplitViewControllerColumn:"), (IMP)hPanelBgStyle, &gPanelBgStyle);
    BOOL search = NO;
    if (NSClassFromString(@"UIKit._UINavigationBarVisualProviderModernIOSSwift")
        && ggCheckMethod("sidebarCatalyst", "UIKit._UINavigationBarVisualProviderModernIOSSwift", "resolvedSearchBarMargins", "{NSDirectionalEdgeInsets=dddd}16@0:8", NO)) {
        search = ggReplace(@"UIKit._UINavigationBarVisualProviderModernIOSSwift", sel_registerName("resolvedSearchBarMargins"),
                           (IMP)hResolvedSearchBarMargins, &gResolvedSearchBarMargins);
    }
    if ([[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.weather"]) {
        gg_sidebar_weather_unclip_install();
    }
    ggLog(@"Catalyst sidebar 27: non-floating tab sidebar %d, metrics %d, top inset without +8 %d, split view column background %d, search margins %d",
          tab, metrics, top, split, search);
    gg_feature_log("sidebarCatalyst", tab && metrics && top && split, "Catalyst swizzle failed");
}
