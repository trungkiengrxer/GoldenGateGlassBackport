// macOS 27 style sidebars.
// Changes exactly the places 27 changed in AppKit, hooking by selector:
// 1. No more floating sidebars: 27 makes -[NSSplitViewItem wantsFloatingAppearance] (0x18ae9e200) and
//    -[NSSplitViewItem _hasFloatingAppearance] (0x18ae9e380) always return NO, the setter (0x18ae9e208) empty, and drops the
//    NSSplitViewItemSidebarDefaultsToFloatingAppearance key. 26.6 then builds edge glass by itself (_glassVariant 17).
// 2. Colored icons in key windows: 27 adds a windowIsActive parameter to
//    -[NSTintConfiguration _sidebarRowTintColorForSelectedRow:wantsSolarium:contentType:windowIsActive:] (0x18aa6d1b4),
//    -[NSImageCell _imageContentStyleInView:] calls it with contentType 1 and controlView.window._isKeyWindowIgnoringFocus.
//    26.6 lacks that parameter (unselected rows always labelColor): we store the controlView key state in a thread-local
//    in -[NSImageCell _vibrancyFilterForControlView:] (the only caller path, measured by backtrace) and return the 27 color.
// 3. Semibold text on selected rows: 27 -[NSTableCellView _updateFont] (0x18a4dddfc) switches the font to weight 0.3 when
//    the row is selected, and _updateSourceListAttributesInRowView: (0x18a4f6790) calls it again on every row update.
//    In 27 this branch is gated by NSTableCellViewForceStylingUpdates / apps linked against the 27 SDK [I]; here always on.
// 4. (GGApp.sidebarGlass, off by default) 27 SidebarRecipe glass parameters computed in-app like 27 does: Planar face,
//    edge bleed sat 1.5, outer refraction and shadow off; inactive same as active (27 has no inactive schema for sidebars).
//    The GGGlass shader must recognize this signature to draw kVariant 2, so it is not enabled by default yet.
// 5. Flat sidebar toolbar buttons (27.3): 27.3 -[NSToolbarView _layoutDirtyItemViewersAndTileToolbarAndRecalculateKeyViewLoop:]
//    (0x18ae16d3c..0x18ae16dac) always passes NO to setInGlassSidebar: and creates glass platters for _leadingLayout items;
//    -[NSToolbarToggleSidebarItem glassBehavior] (0x18a89491c) and -[NSToolbarToggleInspectorItem glassBehavior] (0x18b09ab2c)
//    return 1 (standalone glass platter). On 26.x, -[NSToolbarView _configurePlatterSections] (0x7ff807c21111) and
//    -[NSToolbarView layout] (0x7ff806ee7570) gate _leadingLayout platters and inGlassSidebar on [window _sidebarSitsBelowToolbar],
//    and -[NSToolbarItem glassBehavior] is objc_direct. Scoped YES on _sidebarSitsBelowToolbar inside -[NSToolbarView layout]
//    (cleared inside -[NSThemeFrame _updateContentLayoutGuideFrame]) plus -[NSToolbarItemViewer glassBehavior] matches 27.3.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import "Checks.h"

BOOL ggSwizzle(Class c, SEL s, IMP imp, IMP *orig);
BOOL ggSettingDefault(NSString *key, BOOL def);
void ggLog(NSString *fmt, ...);
void gg_sidebar_swiftui_install(void);
void gg_search_glass_install(void);
void gg_sidebar_uikit_install(void);

// ---- 1. not floating ----
static BOOL retNO(id self, SEL _cmd) { return NO; }
static void setIgnored(id self, SEL _cmd, BOOL v) {}

// ---- 2. icon color ----
static __thread int tlsKey = -1;   // key state of the window holding the image cell being colored, -1 = unknown
static IMP oVibrancy, oRowTint;

static id hVibrancy(id self, SEL _cmd, NSView *view) {
    int prev = tlsKey;
    NSWindow *w = view.window;
    tlsKey = w ? ((BOOL (*)(id, SEL))objc_msgSend)(w, sel_registerName("_isKeyWindowIgnoringFocus")) : -1;
    id r = ((id (*)(id, SEL, id))oVibrancy)(self, _cmd, view);
    tlsKey = prev;
    return r;
}

static NSColor *dynAlpha1(NSColor *c) { return ((NSColor *(*)(id, SEL, CGFloat))objc_msgSend)(c, sel_registerName("_colorWithDynamicAlphaComponent:"), 1.0); }

/// Solarium branch of the 27 version (selection not considered): text (contentType 0) always labelColor (26.6 tints selected
/// row text with the accent color, visible in inactive windows); images (contentType 1) in key windows -> type 0
/// controlAccentColor, 1 systemGray, 2 custom color, non-key -> labelColor. Outside Solarium, or images with unknown key
/// state: keep the 26.6 version.
static id hRowTint(id self, SEL _cmd, BOOL selected, BOOL solarium, long contentType) {
    if (solarium && contentType == 0) return dynAlpha1(NSColor.labelColor);
    if (!solarium || contentType != 1 || tlsKey < 0)
        return ((id (*)(id, SEL, BOOL, BOOL, long))oRowTint)(self, _cmd, selected, solarium, contentType);
    if (!tlsKey) return dynAlpha1(NSColor.labelColor);
    switch (((long (*)(id, SEL))objc_msgSend)(self, sel_registerName("_type"))) {
        case 0: return NSColor.controlAccentColor;
        case 1: return dynAlpha1(NSColor.systemGrayColor);
        case 2: return ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("_tintColor"));
        default: return nil;
    }
}

// ---- 3. semibold selected row text ----
static IMP oSourceListAttrs;

static void sidebarFont(NSTableCellView *cell, NSTableRowView *row) {
    if (!((BOOL (*)(id, SEL))objc_msgSend)(cell, sel_registerName("_hasSolariumAppearance"))) return;
    if (cell.rowSizeStyle < NSTableViewRowSizeStyleSmall || cell.rowSizeStyle > NSTableViewRowSizeStyleLarge) return;   // 27: standard row sizes only
    NSTextField *tf = ((NSTextField *(*)(id, SEL))objc_msgSend)(cell, sel_registerName("_textFieldForStyling")) ?: cell.textField;
    if (!tf || tf.currentEditor) return;
    ((void (*)(id, SEL))objc_msgSend)(cell, sel_registerName("_updateFont"));   // sidebar font per row size (as in 26.6)
    if (!row.isSelected || !tf.font) return;
    NSFontDescriptor *d = [tf.font.fontDescriptor fontDescriptorByAddingAttributes:@{NSFontTraitsAttribute: @{NSFontWeightTrait: @(NSFontWeightSemibold)}}];
    tf.font = [NSFont fontWithDescriptor:d size:tf.font.pointSize] ?: tf.font;
}

static void hSourceListAttrs(NSTableCellView *self, SEL _cmd, NSTableRowView *row) {
    ((void (*)(id, SEL, id))oSourceListAttrs)(self, _cmd, row);
    sidebarFont(self, row);
}

// ---- 4. 27 SidebarRecipe glass parameters ----
@interface CAFilter : NSObject
@property (readonly) NSString *type;
@end

/// Does an AppKit 26.6 sidebar/inspector glass (NSGlassEffectView _variant 16 floating, 17 edge, 18 inspector) contain layer l?
/// Returns the glass view to read the appearance from, nil otherwise.
static NSView *sidebarGlassOf(CALayer *l) {
    for (CALayer *p = l; p; p = p.superlayer) {
        if (![p.delegate isKindOfClass:[NSView class]]) continue;
        for (NSView *v = (NSView *)p.delegate; v; v = v.superview) {
            if ([v isKindOfClass:NSClassFromString(@"NSGlassEffectView")]) {
                long var = ((long (*)(id, SEL))objc_msgSend)(v, sel_registerName("_variant"));
                return var >= 16 && var <= 18 ? v : nil;
            }
        }
        return nil;
    }
    return nil;
}

static void applySidebarRecipe(CAFilter *f, BOOL dark) {
    // SidebarRecipe.FaceEffect (0x195f2cf7c), Planar (0x195f2c24c).
    [f setValue:@(dark ? 0.1 : 0.4) forKey:@"inputFaceColorMatrixBlack"];
    [f setValue:@(dark ? 0.5 : 1.03) forKey:@"inputFaceColorMatrixWhite"];
    [f setValue:@(dark ? 0.6 : 1.2) forKey:@"inputFaceColorMatrixSaturation"];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceExtendedSRGB);
    CGFloat fill[4] = {dark ? 0 : 1, dark ? 0 : 1, dark ? 0 : 1, dark ? 0 : 0.2};
    CGColorRef c = CGColorCreate(cs, fill);
    [f setValue:(__bridge id)c forKey:@"inputFaceColorMatrixFillColor"];
    CGColorRelease(c); CGColorSpaceRelease(cs);
    [f setValue:@(dark ? 0.1 : 0.75) forKey:@"inputBleedColorMatrixBlack"];
    [f setValue:@(dark ? 0.5 : 0.9) forKey:@"inputBleedColorMatrixWhite"];
    [f setValue:@1.5 forKey:@"inputBleedColorMatrixSaturation"];
    [f setValue:@0 forKey:@"inputRefractionOpacity"];
    [f setValue:@0 forKey:@"inputShadowOpacity"];
}

static IMP oBackdropSetFilters;   // NULL: CABackdropLayer inherits CALayer setFilters:, call the superclass at runtime

static void hBackdropSetFilters(CALayer *self, SEL _cmd, NSArray *filters) {
    for (CAFilter *f in filters) {
        if (![f isKindOfClass:NSClassFromString(@"CAFilter")] || ![f.type isEqualToString:@"glassBackground"]) continue;
        NSView *g = sidebarGlassOf(self);
        if (g) applySidebarRecipe(f, [g.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] == NSAppearanceNameDarkAqua);
    }
    // Look up the CALayer IMP at runtime, not cached: GGLegibility replaces CALayer setFilters: after us (loads later)
    // and must still be called.
    IMP up = oBackdropSetFilters ?: class_getMethodImplementation([CALayer class], _cmd);
    ((void (*)(id, SEL, id))up)(self, _cmd, filters);
}

// ---- 5. flat sidebar toolbar button glass (27.3) ----
static __thread int tlsToolbarLayout;
static IMP oToolbarLayout, oContentLayoutGuide, oSidebarSitsBelow, oViewerGlassBehavior;

static void hToolbarLayout(id self, SEL _cmd) {
    tlsToolbarLayout++;
    ((void (*)(id, SEL))oToolbarLayout)(self, _cmd);
    tlsToolbarLayout--;
}

static void hContentLayoutGuide(id self, SEL _cmd) {
    int prev = tlsToolbarLayout;
    tlsToolbarLayout = 0;
    ((void (*)(id, SEL))oContentLayoutGuide)(self, _cmd);
    tlsToolbarLayout = prev;
}

static BOOL hSidebarSitsBelow(id self, SEL _cmd) {
    if (tlsToolbarLayout > 0) return YES;
    return ((BOOL (*)(id, SEL))oSidebarSitsBelow)(self, _cmd);
}

static NSUInteger hViewerGlassBehavior(id self, SEL _cmd) {
    if (((BOOL (*)(id, SEL))objc_msgSend)(self, sel_registerName("inGlassSidebar"))) return 0;
    id it = ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("item"));
    if (it) {
        Class sb = NSClassFromString(@"NSToolbarToggleSidebarItem");
        Class insp = NSClassFromString(@"NSToolbarToggleInspectorItem");
        if ((sb && [it isKindOfClass:sb]) || (insp && [it isKindOfClass:insp])) return 1;
    }
    return ((NSUInteger (*)(id, SEL))oViewerGlassBehavior)(self, _cmd);
}

// Keep NSToolbarPlatterView in sync when a sidebar collapse/reopen changes targetFrame mid-animation:
// AppKit 26.6 animateTheOrigin:/animateTheSize: leave a running Swift spring active if called with ctx.duration == 0
// or allowsImplicitAnimation == NO, so retarget the active spring with an animated context.
@interface NSView (GGToolbarPlatterPrivate)
@property (nonatomic) NSRect targetFrame;
- (BOOL)animatingOrigin;
- (BOOL)animatingSize;
@end

static IMP oPlatterSetTargetFrame, oPlatterAnimOrigin, oPlatterAnimSize, oPlatterDecOrigin, oPlatterDecSize;

static void hPlatterAnimOrigin(NSView *self, SEL _cmd, NSPoint pt) {
    NSAnimationContext *cur = NSAnimationContext.currentContext;
    if ([self animatingOrigin] && (cur.duration <= 0 || !cur.allowsImplicitAnimation)) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.25;
            ctx.allowsImplicitAnimation = YES;
            ((void (*)(id, SEL, NSPoint))oPlatterAnimOrigin)(self, _cmd, pt);
        }];
        return;
    }
    ((void (*)(id, SEL, NSPoint))oPlatterAnimOrigin)(self, _cmd, pt);
}

static void hPlatterAnimSize(NSView *self, SEL _cmd, NSSize sz) {
    NSAnimationContext *cur = NSAnimationContext.currentContext;
    if ([self animatingSize] && (cur.duration <= 0 || !cur.allowsImplicitAnimation)) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.25;
            ctx.allowsImplicitAnimation = YES;
            ((void (*)(id, SEL, NSSize))oPlatterAnimSize)(self, _cmd, sz);
        }];
        return;
    }
    ((void (*)(id, SEL, NSSize))oPlatterAnimSize)(self, _cmd, sz);
}

static void hPlatterSetTargetFrame(NSView *self, SEL _cmd, NSRect rect) {
    ((void (*)(id, SEL, NSRect))oPlatterSetTargetFrame)(self, _cmd, rect);
    if (![self animatingOrigin] && !NSEqualPoints(self.frame.origin, rect.origin)) [self setFrameOrigin:rect.origin];
    if (![self animatingSize] && !NSEqualSizes(self.frame.size, rect.size)) [self setFrameSize:rect.size];
}

static void hPlatterDecOrigin(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))oPlatterDecOrigin)(self, _cmd);
    if (![self animatingOrigin]) {
        NSPoint dst = [self targetFrame].origin;
        if (!NSEqualPoints(self.frame.origin, dst)) [self setFrameOrigin:dst];
    }
}

static void hPlatterDecSize(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))oPlatterDecSize)(self, _cmd);
    if (![self animatingSize]) {
        NSSize dst = [self targetFrame].size;
        if (!NSEqualSizes(self.frame.size, dst)) [self setFrameSize:dst];
    }
}

static BOOL platterMethodOK(Class c, const char *selName, const char *enc) {
    Method m = class_getInstanceMethod(c, sel_registerName(selName));
    const char *t = m ? method_getTypeEncoding(m) : NULL;
    return t && strcmp(t, enc) == 0;
}

// Safari reserves the full sidebar width but aligns the button stack to the trailing edge.
static Class safariGroup;
static IMP oGlassRect;
static NSRect hGlassRect(id self, SEL cmd) {
    NSRect rect = ((NSRect (*)(id, SEL))oGlassRect)(self, cmd);
    NSToolbarItem *item = ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("item"));
    NSView *group = item.view;
    if (![group isKindOfClass:safariGroup] || !((BOOL (*)(id, SEL))objc_msgSend)(group, sel_registerName("isLocatedInSidebar"))) return rect;
    NSView *stack = group.subviews.firstObject;
    if (![stack isKindOfClass:NSStackView.class]) return rect;
    CGFloat width = stack.fittingSize.width;
    if (width > 0 && width < rect.size.width) {
        if (group.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionLeftToRight)
            rect.origin.x += rect.size.width - width;
        rect.size.width = width;
    }
    return rect;
}

static BOOL installToolbarPlatterSync(void) {
    safariGroup = NSClassFromString(@"CombinedSidebarTabGroupToolbarButton");
    Class viewer = NSClassFromString(@"NSToolbarItemViewer");
    if (safariGroup && platterMethodOK(safariGroup, "isLocatedInSidebar", "c16@0:8")
        && platterMethodOK(viewer, "glassBackedViewRectInSelf", "{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8"))
        ggSwizzle(viewer, sel_registerName("glassBackedViewRectInSelf"), (IMP)hGlassRect, &oGlassRect);

    // Check directly so compatibility.sh fault GG_FAIL_CLASS=NSToolbarPlatterView still leaves sidebar=on.
    Class platter = NSClassFromString(@"NSToolbarPlatterView");
    if (!platter
        || !platterMethodOK(platter, "setTargetFrame:", "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16")
        || !platterMethodOK(platter, "targetFrame", "{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8")
        || !platterMethodOK(platter, "animateTheOrigin:", "v32@0:8{CGPoint=dd}16")
        || !platterMethodOK(platter, "animateTheSize:", "v32@0:8{CGSize=dd}16")
        || !platterMethodOK(platter, "animatingOrigin", "c16@0:8")
        || !platterMethodOK(platter, "animatingSize", "c16@0:8")
        || !platterMethodOK(platter, "decrementOriginAnimationCount", "v16@0:8")
        || !platterMethodOK(platter, "decrementSizeAnimationCount", "v16@0:8")) {
        return NO;
    }
    return ggSwizzle(platter, sel_registerName("setTargetFrame:"), (IMP)hPlatterSetTargetFrame, &oPlatterSetTargetFrame)
        && ggSwizzle(platter, sel_registerName("animateTheOrigin:"), (IMP)hPlatterAnimOrigin, &oPlatterAnimOrigin)
        && ggSwizzle(platter, sel_registerName("animateTheSize:"), (IMP)hPlatterAnimSize, &oPlatterAnimSize)
        && ggSwizzle(platter, sel_registerName("decrementOriginAnimationCount"), (IMP)hPlatterDecOrigin, &oPlatterDecOrigin)
        && ggSwizzle(platter, sel_registerName("decrementSizeAnimationCount"), (IMP)hPlatterDecSize, &oPlatterDecSize);
}

/// Glass search field like App Store 27. App Store 26.6 has its own NSSearchField subclass that only overrides
/// searchTextBounds; the Aquaduck provider (26.6 0x7ff8071dbde1, 27 0x18b649ea8) calls
/// _NSSubclassOverridesAnyOfTheseSelectors with [searchButtonBounds, searchTextBounds, cancelButtonBounds] (27 adds drawRect:),
/// and on an override draws the field with a context, without glass. App Store 27 drops this subclass (the 27 binary no
/// longer has searchTextBounds), so the field is a plain NSSearchField with glass. Same as App Store 27: subclasses in the
/// executable get these getters' IMPs reset to the NSSearchField IMPs. App Store only (the only 26.6 system app with the
/// override, checked across /System/Applications); other apps on 27 still behave like 26.6.
/// GG_SEARCH27=1: applies to the test app (tests/app.sh searchfield).
/// The App Store sidebar has no scroll view so the field has no pocket; 26.6 needs a pocket to pick glass, 27 does not:
/// gg_search_glass_install (SidebarIcon.m) patches that condition in DesignLibrary.
static BOOL searchChecks(void) {
    // app.tsv A48, rows 207-213/389: all three rectangle-returning selectors use this ABI.
    return ggCheckMethod("searchField", "NSSearchField", "searchTextBounds", "{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8", NO)
        && ggCheckMethod("searchField", "NSSearchField", "searchButtonBounds", "{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8", NO)
        && ggCheckMethod("searchField", "NSSearchField", "cancelButtonBounds", "{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8", NO);
}

BOOL gg_search_bounds_check(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.AppStore"] && !getenv("GG_SEARCH27")) return NO;
    if (!searchChecks()) return NO;
    const char *exe = NULL;
    for (uint32_t i = 0; i < _dyld_image_count() && !exe; i++)
        if (((const struct mach_header *)_dyld_get_image_header(i))->filetype == MH_EXECUTE) exe = _dyld_get_image_name(i);
    if (!exe) return NO;
    Class base = NSClassFromString(@"NSSearchField");
    SEL sels[] = {sel_registerName("searchTextBounds"), sel_registerName("searchButtonBounds"), sel_registerName("cancelButtonBounds")};
    unsigned n = 0;
    const char **names = objc_copyClassNamesForImage(exe, &n);
    // Validate every override before changing any IMP.
    for (unsigned i = 0; i < n; i++) {
        Class c = objc_getClass(names[i]);
        if (!c || c == base || ![c isSubclassOfClass:base]) continue;
        for (int k = 0; k < 3; k++) {
            Method m = class_getInstanceMethod(c, sels[k]);
            if (!m || strcmp(method_getTypeEncoding(m), "{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8")) {
                free(names); gg_feature_log("searchField", NO, "search subclass rectangle ABI mismatch"); return NO;
            }
        }
    }
    free(names);
    return YES;
}

BOOL gg_search_bounds_install(void) {
    if (!gg_search_bounds_check()) return NO;
    const char *exe = NULL;
    for (uint32_t i = 0; i < _dyld_image_count() && !exe; i++)
        if (_dyld_get_image_header(i)->filetype == MH_EXECUTE) exe = _dyld_get_image_name(i);
    Class base = NSClassFromString(@"NSSearchField");
    SEL sels[] = {sel_registerName("searchTextBounds"), sel_registerName("searchButtonBounds"), sel_registerName("cancelButtonBounds")};
    unsigned n = 0;
    const char **names = objc_copyClassNamesForImage(exe, &n);
    for (unsigned i = 0; i < n; i++) {
        Class c = objc_getClass(names[i]);
        if (!c || c == base || ![c isSubclassOfClass:base]) continue;
        unsigned mc = 0;
        Method *ms = class_copyMethodList(c, &mc);   // only methods declared in this class itself
        for (unsigned j = 0; j < mc; j++)
            for (int k = 0; k < 3; k++)
                if (method_getName(ms[j]) == sels[k]) {
                    method_setImplementation(ms[j], method_getImplementation(class_getInstanceMethod(base, sels[k])));
                }
        free(ms);
    }
    free(names);
    return YES;
}

static BOOL sidebarChecks(void) {
    // app.tsv A41-A47, rows 58/60-63/65/310: complete AppKit sidebar contracts.
    return ggCheckMethod("sidebar", "NSSplitViewItem", "wantsFloatingAppearance", "c16@0:8", NO)
        && ggCheckMethod("sidebar", "NSSplitViewItem", "_hasFloatingAppearance", "c16@0:8", NO)
        && ggCheckMethod("sidebar", "NSSplitViewItem", "setWantsFloatingAppearance:", "v20@0:8c16", NO)
        && ggCheckMethod("sidebar", "NSImageCell", "_vibrancyFilterForControlView:", "@24@0:8@16", NO)
        && ggCheckMethod("sidebar", "NSTintConfiguration", "_sidebarRowTintColorForSelectedRow:wantsSolarium:contentType:", "@32@0:8c16c20q24", NO)
        && ggCheckMethod("sidebar", "NSTintConfiguration", "_type", "q16@0:8", NO)
        && ggCheckMethod("sidebar", "NSTintConfiguration", "_tintColor", "@16@0:8", NO)
        && ggCheckMethod("sidebar", "NSTableCellView", "_updateSourceListAttributesInRowView:", "v24@0:8@16", NO)
        && ggCheckMethod("sidebar", "NSTableCellView", "_hasSolariumAppearance", "c16@0:8", NO)
        && ggCheckMethod("sidebar", "NSTableCellView", "_textFieldForStyling", "@16@0:8", NO)
        && ggCheckMethod("sidebar", "NSTableCellView", "_updateFont", "v16@0:8", NO)
        && ggCheckMethod("sidebar", "NSWindow", "_isKeyWindowIgnoringFocus", "c16@0:8", NO)
        && ggCheckMethod("sidebar", "NSColor", "_colorWithDynamicAlphaComponent:", "@24@0:8d16", NO)
        && ggCheckMethod("sidebar", "NSToolbarView", "layout", "v16@0:8", NO)
        && ggCheckMethod("sidebar", "NSThemeFrame", "_updateContentLayoutGuideFrame", "v16@0:8", NO)
        && ggCheckMethod("sidebar", "NSWindow", "_sidebarSitsBelowToolbar", "c16@0:8", NO)
        && ggCheckMethod("sidebar", "NSToolbarItemViewer", "glassBehavior", "Q16@0:8", NO)
        && ggCheckMethod("sidebar", "NSToolbarItemViewer", "inGlassSidebar", "c16@0:8", NO)
        && ggCheckMethod("sidebar", "NSToolbarItemViewer", "item", "@16@0:8", NO);
}

static BOOL installSidebarGlass(void) {
    if (!ggSettingDefault(@"GGApp.sidebarGlass", NO)) {
        gg_feature_log("sidebarGlass", NO, "disabled in settings");
        return NO;
    }
    // app.tsv A49/A60/A65, rows 312/322/330: no realized ivar offset is consumed.
    if (!ggCheckMethod("sidebarGlass", "CABackdropLayer", "setFilters:", "v24@0:8@16", NO)
        || !ggCheckMethod("sidebarGlass", "CAFilter", "type", "@16@0:8", NO)
        || !ggCheckMethod("sidebarGlass", "NSGlassEffectView", "_variant", "q16@0:8", NO)) return NO;
    Class bl = NSClassFromString(@"CABackdropLayer");
    Method m = class_getInstanceMethod(bl, @selector(setFilters:));
    BOOL inherited = method_getImplementation(m) == class_getMethodImplementation([CALayer class], @selector(setFilters:));
    BOOL installed = inherited ? class_addMethod(bl, @selector(setFilters:), (IMP)hBackdropSetFilters, method_getTypeEncoding(m))
                              : ggSwizzle(bl, @selector(setFilters:), (IMP)hBackdropSetFilters, &oBackdropSetFilters);
    gg_feature_log("sidebarGlass", installed, "backdrop swizzle failed");
    return installed;
}

void gg_sidebar_install(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    gg_sidebar_swiftui_install();
    gg_sidebar_uikit_install();
    if ([NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.AppStore"] || getenv("GG_SEARCH27")) {
        if (searchChecks()) gg_search_glass_install();
    }
    BOOL d = installSidebarGlass();
    if (!sidebarChecks()) return;
    Class item = NSClassFromString(@"NSSplitViewItem");
    IMP o;
    BOOL a = ggSwizzle(item, sel_registerName("wantsFloatingAppearance"), (IMP)retNO, &o)
          && ggSwizzle(item, sel_registerName("_hasFloatingAppearance"), (IMP)retNO, &o)
          && ggSwizzle(item, sel_registerName("setWantsFloatingAppearance:"), (IMP)setIgnored, &o);
    BOOL b = ggSwizzle(NSClassFromString(@"NSImageCell"), sel_registerName("_vibrancyFilterForControlView:"), (IMP)hVibrancy, &oVibrancy)
          && ggSwizzle(NSClassFromString(@"NSTintConfiguration"), sel_registerName("_sidebarRowTintColorForSelectedRow:wantsSolarium:contentType:"), (IMP)hRowTint, &oRowTint);
    BOOL c = ggSwizzle(NSClassFromString(@"NSTableCellView"), sel_registerName("_updateSourceListAttributesInRowView:"), (IMP)hSourceListAttrs, &oSourceListAttrs);
    BOOL e = ggSwizzle(NSClassFromString(@"NSToolbarView"), @selector(layout), (IMP)hToolbarLayout, &oToolbarLayout)
          && ggSwizzle(NSClassFromString(@"NSThemeFrame"), sel_registerName("_updateContentLayoutGuideFrame"), (IMP)hContentLayoutGuide, &oContentLayoutGuide)
          && ggSwizzle([NSWindow class], sel_registerName("_sidebarSitsBelowToolbar"), (IMP)hSidebarSitsBelow, &oSidebarSitsBelow)
          && ggSwizzle(NSClassFromString(@"NSToolbarItemViewer"), sel_registerName("glassBehavior"), (IMP)hViewerGlassBehavior, &oViewerGlassBehavior);
    BOOL f = e && installToolbarPlatterSync();
    ggLog(@"sidebar: not floating %d, icon color %d, semibold text %d, SidebarRecipe glass %d, toolbar glass %d, platter sync %d", a, b, c, d, e, f);
    gg_feature_log("sidebar", a && b && c && e, "sidebar swizzle failed");
}
