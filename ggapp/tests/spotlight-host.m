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
+ (NSDirectionalEdgeInsets)windowPadding;
@end

@interface _TtC17SpotlightAppMacOS20SearchViewController : NSViewController
- (void)resultsViewController:(id)rvc preferredContentSizeDidChange:(NSSize)size animated:(BOOL)animated;
@end

@implementation _TtC17SpotlightAppMacOS20SearchViewController
- (void)resultsViewController:(id)rvc preferredContentSizeDidChange:(NSSize)size animated:(BOOL)animated {
    (void)rvc; (void)size; (void)animated;
}
@end

@interface GGTestEmptyCollectionDataSource : NSObject <NSCollectionViewDataSource>
@property (nonatomic, assign) NSInteger itemCount;
@end

@implementation GGTestEmptyCollectionDataSource
- (NSInteger)numberOfSectionsInCollectionView:(NSCollectionView *)collectionView {
    (void)collectionView;
    return self.itemCount > 0 ? 1 : 0;
}
- (NSInteger)collectionView:(NSCollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    (void)collectionView; (void)section;
    return self.itemCount;
}
- (NSCollectionViewItem *)collectionView:(NSCollectionView *)collectionView itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView; (void)indexPath;
    return [[NSCollectionViewItem alloc] init];
}
@end

@interface SPSpotlightPanel : NSPanel
@property (nonatomic, assign) NSDirectionalEdgeInsets windowPadding;
@property (nonatomic, assign) NSPoint dragOffset;
@property (nonatomic, assign) BOOL dragging;
@property (nonatomic, assign) BOOL shouldCenter;
@property (nonatomic, assign) BOOL fakeKeyWindow;
@property (nonatomic, assign) BOOL fakeVisible;
@property (nonatomic, assign) BOOL isInvokingWithGesture;
@property (nonatomic, assign) int resignKeyCalls;
- (void)configureAppearanceAndBehavior;
- (NSPoint)defaultPositionOriginForWindowSize:(NSSize)size screen:(NSScreen *)screen;
- (NSDirectionalEdgeInsets)allowedPaddingForProposedPadding:(NSDirectionalEdgeInsets)proposed;
- (NSRect)unpaddedFrameWithFrame:(NSRect)frame;
- (NSRect)paddedFrameWithFrame:(NSRect)frame;
@end

@implementation SPSpotlightPanel
- (instancetype)initWithContentRect:(NSRect)contentRect styleMask:(NSWindowStyleMask)style backing:(NSBackingStoreType)backingStoreType defer:(BOOL)flag {
    self = [super initWithContentRect:contentRect styleMask:style backing:backingStoreType defer:flag];
    if (self) {
        _windowPadding = NSDirectionalEdgeInsetsMake(0, 0, 0, 0);
        _shouldCenter = YES;
    }
    return self;
}
- (void)setWindowPadding:(NSDirectionalEdgeInsets)padding {
    NSRect unpadded = [self unpaddedFrameWithFrame:self.frame];
    NSSize oldMin = self.minSize;
    NSSize oldMax = self.maxSize;
    NSSize unpaddedMin = NSMakeSize(MAX(0, oldMin.width - _windowPadding.leading - _windowPadding.trailing),
                                    MAX(0, oldMin.height - _windowPadding.top - _windowPadding.bottom));
    NSSize unpaddedMax = NSMakeSize(MAX(0, oldMax.width - _windowPadding.leading - _windowPadding.trailing),
                                    MAX(0, oldMax.height - _windowPadding.top - _windowPadding.bottom));
    _windowPadding = padding;
    self.minSize = NSMakeSize(unpaddedMin.width + padding.leading + padding.trailing,
                              unpaddedMin.height + padding.top + padding.bottom);
    self.maxSize = NSMakeSize(unpaddedMax.width + padding.leading + padding.trailing,
                              unpaddedMax.height + padding.top + padding.bottom);
    [self setFrame:[self paddedFrameWithFrame:unpadded] display:NO];
}
- (NSDirectionalEdgeInsets)allowedPaddingForProposedPadding:(NSDirectionalEdgeInsets)proposed {
    NSRect unpadded = [self unpaddedFrameWithFrame:self.frame];
    NSRect padded = NSMakeRect(unpadded.origin.x - proposed.leading,
                               unpadded.origin.y - proposed.bottom,
                               unpadded.size.width + proposed.leading + proposed.trailing,
                               unpadded.size.height + proposed.top + proposed.bottom);
    NSScreen *scr = self.screen ?: [NSScreen mainScreen];
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1440, 875);
    NSRect inter = NSIntersectionRect(padded, vf);
    CGFloat topOverflow = MAX(0.0, NSMaxY(padded) - NSMaxY(inter));
    proposed.top = MAX(0.0, proposed.top - topOverflow);
    return proposed;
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
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (_dragging) return;
    _dragging = YES;
}
- (void)mouseDragged:(NSEvent *)event { (void)event; }
- (void)mouseUp:(NSEvent *)event {
    (void)event;
    if (_dragging) _dragging = NO;
}
@end

@class _TtC17SpotlightAppMacOS20MainWindowController;

@interface SPAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, assign) int toggleCount;
@property (nonatomic, weak) _TtC17SpotlightAppMacOS20MainWindowController *activeWC;
- (void)toggleSpotlightForScreen:(NSScreen *)screen;
- (void)prepareForScreen:(NSScreen *)screen;
- (void)deactivate;
- (void)dismissSpotlightWithReason:(NSInteger)reason animated:(BOOL)animated completion:(void (^)(void))completion;
@end

@implementation SPAppDelegate
- (void)toggleSpotlightForScreen:(NSScreen *)screen { self.toggleCount += 1; }
- (void)prepareForScreen:(NSScreen *)screen { (void)screen; }
- (void)deactivate {
    [self dismissSpotlightWithReason:0x12 animated:NO completion:nil];
}
- (void)dismissSpotlightWithReason:(NSInteger)reason animated:(BOOL)animated completion:(void (^)(void))completion {
    (void)reason;
    id wc = self.activeWC;
    SEL sel = @selector(dismissSpotlightWithAnimated:completion:);
    if (wc && [wc respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL, void (^)(void)))[wc methodForSelector:sel])(wc, sel, animated, completion);
    } else if (completion) {
        completion();
    }
}
@end

@implementation _TtC17SpotlightAppMacOS15SearchConstants
+ (double)heightCollapsed { return 56.0; }
+ (double)windowCornerRadius { return 28.0; }
+ (double)standardWindowWidth { return 640.0; }
+ (double)separatorHeight { return 1.0; }
+ (NSDirectionalEdgeInsets)windowPadding { return NSDirectionalEdgeInsetsZero; }
@end

@interface _TtC17SpotlightAppMacOS19SearchNavigationBar : NSView
@property (nonatomic, strong) NSView *horizontalStackView;
@property (nonatomic) NSEdgeInsets layoutMargins;
@property (nonatomic, strong) NSMutableArray<NSView *> *arrangedStorage;
@end

@interface _TtC17SpotlightAppMacOS11SearchField : NSSearchField
@end
@implementation _TtC17SpotlightAppMacOS11SearchField
@end

@interface _TtC17SpotlightAppMacOS22DeleteHandlingTextView : NSTextView
@end
@implementation _TtC17SpotlightAppMacOS22DeleteHandlingTextView
@end

@interface _TtC17SpotlightAppMacOS22KeyboardAliasTextField : NSTextField
@end
@implementation _TtC17SpotlightAppMacOS22KeyboardAliasTextField
@end

@implementation _TtC17SpotlightAppMacOS19SearchNavigationBar
- (NSArray<NSView *> *)arrangedSubviews { return self.arrangedStorage ?: @[]; }
- (void)addArrangedSubview:(NSView *)v {
    if (!_arrangedStorage) _arrangedStorage = [NSMutableArray array];
    if (![_arrangedStorage containsObject:v]) [_arrangedStorage addObject:v];
    if (v.superview != self) [self addSubview:v];
}
- (void)removeArrangedSubview:(NSView *)v { [_arrangedStorage removeObject:v]; }
@end

@interface SPSpotlightIndexingView : NSView
@property (nonatomic, strong) NSView *horizontalStackView;
@property (nonatomic, strong) NSMutableArray<NSView *> *arrangedStorage;
@property (nonatomic) NSEdgeInsets layoutMargins;
@end

@implementation SPSpotlightIndexingView
- (BOOL)isFlipped { return YES; }
- (NSArray<NSView *> *)arrangedSubviews { return self.arrangedStorage ?: @[]; }
- (void)addArrangedSubview:(NSView *)v {
    if (!_arrangedStorage) _arrangedStorage = [NSMutableArray array];
    if (![_arrangedStorage containsObject:v]) [_arrangedStorage addObject:v];
    if (v.superview != self) [self addSubview:v];
}
- (void)removeArrangedSubview:(NSView *)v { [_arrangedStorage removeObject:v]; }
@end

@interface GGTestIndexingRowStack : NSView
@property (nonatomic) NSEdgeInsets layoutMargins;
@property (nonatomic) BOOL layoutMarginsRelativeArrangement;
@end
@implementation GGTestIndexingRowStack
- (BOOL)isFlipped { return YES; }
@end

@interface SearchUICollectionViewAttributes : NSObject
@property (nonatomic, assign) BOOL isAboveFilterBar;
@property (nonatomic, assign) BOOL inPreviewPlatter;
@end
@implementation SearchUICollectionViewAttributes
@end

@interface SearchUICollectionViewDataSource : NSObject
- (NSDirectionalEdgeInsets)sectionsInsetsForSection:(id)section sectionIndex:(NSUInteger)sectionIndex totalNumberOfSections:(NSInteger)totalNumberOfSections attributes:(SearchUICollectionViewAttributes *)attributes;
@end
@implementation SearchUICollectionViewDataSource
- (NSDirectionalEdgeInsets)sectionsInsetsForSection:(id)section sectionIndex:(NSUInteger)sectionIndex totalNumberOfSections:(NSInteger)totalNumberOfSections attributes:(SearchUICollectionViewAttributes *)attributes {
    (void)section; (void)totalNumberOfSections;
    CGFloat top = (attributes.isAboveFilterBar && sectionIndex == 0) ? 2.0 : 0.0;
    return NSDirectionalEdgeInsetsMake(top, 18.0, 8.0, 18.0);
}
@end

@interface GGFlippedNavStack : NSView
@property (nonatomic, strong) NSMutableArray<NSView *> *arrangedStorage;
@end
@implementation GGFlippedNavStack
- (BOOL)isFlipped { return YES; }
- (NSArray<NSView *> *)arrangedSubviews { return self.arrangedStorage ?: @[]; }
- (void)addArrangedSubview:(NSView *)v {
    if (!_arrangedStorage) _arrangedStorage = [NSMutableArray array];
    if (![_arrangedStorage containsObject:v]) [_arrangedStorage addObject:v];
    if (v.superview != self) [self addSubview:v];
}
- (void)insertArrangedSubview:(NSView *)v atIndex:(NSInteger)idx {
    if (!_arrangedStorage) _arrangedStorage = [NSMutableArray array];
    [_arrangedStorage removeObject:v];
    if (idx < 0) idx = 0;
    if (idx > (NSInteger)_arrangedStorage.count) idx = _arrangedStorage.count;
    [_arrangedStorage insertObject:v atIndex:idx];
    if (v.superview != self) [self addSubview:v];
}
- (void)removeArrangedSubview:(NSView *)v { [_arrangedStorage removeObject:v]; }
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
static int gLastDraggingOutSeq = 0;
static int gLastRedockedSeq = 0;
static int gLastDismissInvokeSeq = 0;
static double gLastDismissInvokeTime = 0.0;
static int gLastInvokeOrigAnimated = -1;
static int gLastDismissOrigAnimated = -1;
static int gInvokeCallCount = 0;
static void (^gOnWillShowHook)(void) = nil;

static void hostOnIslandState(const char *phase) {
    if (phase && strcmp(phase, "willShow") == 0 && gOnWillShowHook) {
        void (^hook)(void) = gOnWillShowHook;
        gOnWillShowHook = nil;
        hook();
    }
    if (phase && strcmp(phase, "draggingOut") == 0) {
        gLastDraggingOutSeq = ++gEventSeq;
    }
    if (phase && strcmp(phase, "redocked") == 0) {
        gLastRedockedSeq = ++gEventSeq;
    }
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
    gInvokeCallCount += 1;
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

        // Build realistic 26.6 Spotlight view tree with native 64 pt in-window shadow padding around unpadded 520x86 rect.
        SPSpotlightPanel *panel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 500, 520, 86)
                                                                      styleMask:NSWindowStyleMaskBorderless
                                                                        backing:NSBackingStoreBuffered
                                                                          defer:NO];
        NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
        content.wantsLayer = YES;
        panel.contentView = content;

        // Unpadded host container (inset by panel.windowPadding after configureAppearanceAndBehavior)
        NSView *unpaddedHost = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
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
        NSDirectionalEdgeInsets panelPad = panel.windowPadding;
        unpaddedHost.frame = NSMakeRect(panelPad.leading, panelPad.bottom, 520, 86);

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

        // Expand panel to unpadded 520x430 (padded by panel.windowPadding): top navBar 86 pt, 8 pt gap, results 336 pt
        panelPad = panel.windowPadding;
        unpaddedHost.frame = NSMakeRect(panelPad.leading, panelPad.bottom, 520, 430);
        outerGlass.frame = unpaddedHost.bounds;
        navContainer.frame = unpaddedHost.bounds;
        navBar.frame = NSMakeRect(0, 344, 520, 86);
        separator.frame = NSMakeRect(0, 336, 520, 8);
        separator.hidden = NO;
        resultsContainer.frame = NSMakeRect(0, 0, 520, 336);
        resultsContainer.hidden = NO;
        [panel setFrame:[panel paddedFrameWithFrame:NSMakeRect(200, 200, 520, 430)] display:NO];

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
            SPSpotlightPanel *spPanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 500, 520, 86)
                                                                            styleMask:NSWindowStyleMaskBorderless
                                                                              backing:NSBackingStoreBuffered
                                                                                defer:NO];
            NSView *spContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
            spContent.wantsLayer = YES;
            spPanel.contentView = spContent;

            // Simulated SwiftUI 1-block CABackdropLayer outside navHost
            Class bdCls = NSClassFromString(@"CABackdropLayer") ?: [GGTestBackdropLayer class];
            CALayer *swiftGlassLayer = [bdCls layer];
            swiftGlassLayer.frame = NSMakeRect(64, 64, 520, 86);
            [spContent.layer addSublayer:swiftGlassLayer];

            GGFlippedNavStack *flippedHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(64, 64, 520, 86)];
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
            NSDirectionalEdgeInsets spPad = spPanel.windowPadding;
            BOOL floatingPad64 = (fabs(spPad.top - 64.0) < 0.1
                                  && fabs(spPad.leading - 64.0) < 0.1
                                  && fabs(spPad.bottom - 64.0) < 0.1
                                  && fabs(spPad.trailing - 64.0) < 0.1);
            flippedHost.frame = NSMakeRect(spPad.leading, spPad.bottom, 520, 86);
            [spPanel setFrame:[spPanel paddedFrameWithFrame:NSMakeRect(200, 500, 520, 86)] display:NO];
            NSView *solTopCollapsed = findViewByIdentifier(spContent, @"GGSpotlightTopPlatter");
            printf("SOLARIUM_BACKDROP_HIDDEN:%d\n", swiftGlassLayer.hidden ? 1 : 0);
            printf("SOLARIUM_COLLAPSED_TOP:%d\n", (solTopCollapsed != nil && !solTopCollapsed.hidden) ? 1 : 0);

            // Empty NSCollectionView gating + SearchViewController preferredContentSizeDidChange hook:
            // Mount an empty NSCollectionView inside fRes; resultsPlatter/resultsShadow MUST stay hidden until items arrive.
            NSCollectionView *emptyCV = [[NSCollectionView alloc] initWithFrame:NSMakeRect(0, 0, 520, 336)];
            emptyCV.collectionViewLayout = [[NSCollectionViewFlowLayout alloc] init];
            GGTestEmptyCollectionDataSource *cvDS = [[GGTestEmptyCollectionDataSource alloc] init];
            cvDS.itemCount = 0;
            emptyCV.dataSource = cvDS;
            [emptyCV reloadData];
            [fRes addSubview:emptyCV];
            _TtC17SpotlightAppMacOS20SearchViewController *svc = [[_TtC17SpotlightAppMacOS20SearchViewController alloc] init];
            svc.view = fRes;

            // Expand in flipped Y-down coordinates: navBar 0..86, sep 86..94, results 94..430
            flippedHost.frame = NSMakeRect(spPad.leading, spPad.bottom, 520, 430);
            fNav.frame = NSMakeRect(0, 0, 520, 86);
            fSep.frame = NSMakeRect(0, 86, 520, 8);
            fSep.hidden = NO;
            fRes.frame = NSMakeRect(0, 94, 520, 336);
            fRes.hidden = NO;
            [spPanel setFrame:[spPanel paddedFrameWithFrame:NSMakeRect(200, 200, 520, 430)] display:NO];

            NSView *gatedResPlatter = findViewByIdentifier(spContent, @"GGSpotlightResultsPlatter");
            NSView *gatedResShadow = findViewByIdentifier(spContent, @"GGSpotlightResultsShadow");
            BOOL emptyCollectionGated = ((gatedResPlatter == nil || gatedResPlatter.hidden)
                                         && (gatedResShadow == nil || gatedResShadow.hidden));

            // Now populate items and invoke SearchViewController's preferredContentSizeDidChange hook:
            cvDS.itemCount = 6;
            [emptyCV reloadData];
            [svc resultsViewController:nil preferredContentSizeDidChange:NSMakeSize(520, 336) animated:YES];
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
            [emptyCV removeFromSuperview];

            NSView *solTop = findViewByIdentifier(spContent, @"GGSpotlightTopPlatter");
            NSView *solRes = findViewByIdentifier(spContent, @"GGSpotlightResultsPlatter");
            NSView *solGrad = findViewByIdentifier(spContent, @"GGSpotlightTopGlassGradient");
            NSView *solRim = findViewByIdentifier(spContent, @"GGSpotlightSpecularRim");
            NSView *solBlend = findViewByIdentifier(spContent, @"GGSpotlightSensorBlend");
            NSView *solSensorCap = findViewByIdentifier(spContent, @"GGSpotlightSensorCap");
            NSView *solTopShadow = findViewByIdentifier(spContent, @"GGSpotlightTopShadow");
            NSView *solResShadow = findViewByIdentifier(spContent, @"GGSpotlightResultsShadow");
            BOOL solSplit = (solTop != nil && !solTop.hidden && solRes != nil && !solRes.hidden);
            double solGap = solSplit ? (NSMinY(solRes.frame) - NSMaxY(solTop.frame)) : -1.0;
            // Verify setMaxSize:(unpadded 520x56 => padded 648x184) cannot clip the 86 pt floating pill (padded 214):
            [spPanel setMaxSize:NSMakeSize(520 + spPad.leading + spPad.trailing, 56 + spPad.top + spPad.bottom)];
            BOOL maxSizeProtected = (spPanel.maxSize.height >= (86.0 + spPad.top + spPad.bottom - 0.5));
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
            // Option A1: ZERO child windows; in-window shadows directly inside spContent strictly BELOW flippedHost!
            NSArray<NSView *> *contentSubs = spContent.subviews;
            NSUInteger idxHostInContent = [contentSubs indexOfObject:flippedHost];
            NSUInteger idxTopShadInContent = solTopShadow ? [contentSubs indexOfObject:solTopShadow] : NSNotFound;
            NSUInteger idxResShadInContent = solResShadow ? [contentSubs indexOfObject:solResShadow] : NSNotFound;
            CALayer *topShadLayer = solTopShadow.layer.sublayers.firstObject;
            CALayer *resShadLayer = solResShadow.layer.sublayers.firstObject;
            BOOL shadowsOk = (floatingPad64
                              && emptyCollectionGated
                              && spPanel.childWindows.count == 0
                              && solTopShadow != nil && !solTopShadow.hidden
                              && solResShadow != nil && !solResShadow.hidden
                              && idxHostInContent != NSNotFound
                              && idxTopShadInContent != NSNotFound && idxTopShadInContent < idxHostInContent
                              && idxResShadInContent != NSNotFound && idxResShadInContent < idxHostInContent
                              && NSMinX(solTopShadow.frame) >= -0.5
                              && NSMaxX(solTopShadow.frame) <= NSWidth(spContent.bounds) + 0.5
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
                flippedHost.frame = NSMakeRect(spPad.leading, spPad.bottom, width, 430);
                fNav.frame = NSMakeRect(0, 0, width, 86);
                fRes.frame = NSMakeRect(0, 94, width, 336);
                [spPanel setFrame:[spPanel paddedFrameWithFrame:NSMakeRect(200, 200, width, 430)] display:NO];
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
            BOOL shadowDetached = (spPanel.childWindows.count == 0 && solTopShadow.hidden && solResShadow.hidden);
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

                SPSpotlightPanel *dockPanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(516, 851, 480, 90)
                                                                                  styleMask:NSWindowStyleMaskBorderless
                                                                                    backing:NSBackingStoreBuffered
                                                                                      defer:NO];
                dockPanel.fakeVisible = YES;
                dockPanel.fakeKeyWindow = YES;
                NSView *dockContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 90)];
                dockContent.wantsLayer = YES;
                dockPanel.contentView = dockContent;

                GGFlippedNavStack *dockHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(64, 64, 480, 90)];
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

                // Verify asymmetric docked padding: (top: 0, leading: 64, bottom: 64, trailing: 64)
                NSDirectionalEdgeInsets dockPad = dockPanel.windowPadding;
                BOOL dockedPadAsym = (fabs(dockPad.top - 0.0) < 0.1
                                      && fabs(dockPad.leading - 64.0) < 0.1
                                      && fabs(dockPad.bottom - 64.0) < 0.1
                                      && fabs(dockPad.trailing - 64.0) < 0.1);

                // Expand results card in docked mode (unpadded 480x398 => padded 608x462 with top=0)
                dockContent.frame = NSMakeRect(0, 0, 480 + 128, 398 + 64);
                dockHost.frame = NSMakeRect(64, 64, 480, 398);
                dockNav.frame = NSMakeRect(0, 0, 480, 90);
                dockRes.frame = NSMakeRect(0, 98, 480, 300);
                dockRes.hidden = NO;
                [dockPanel setFrame:[dockPanel paddedFrameWithFrame:NSMakeRect(516, 543, 480, 398)] display:NO];

                NSView *dockResPlatter = findViewByIdentifier(dockContent, @"GGSpotlightResultsPlatter");
                NSView *dockResShadow = findViewByIdentifier(dockContent, @"GGSpotlightResultsShadow");

                gLastIslandDismissedSeq = 0;
                gLastIslandDismissedTime = 0.0;
                gLastDismissInvokeSeq = 0;
                gLastDismissInvokeTime = 0.0;
                dockPanel.resignKeyCalls = 0;

                __block int dockDismissed = 0;
                [dockWC dismissSpotlightWithAnimated:YES completion:^{ dockDismissed += 1; }];

                BOOL noResignKeyT0 = (dockPanel.resignKeyCalls == 0 && dockPanel.ignoresMouseEvents && dockedPadAsym);
                BOOL resultsAnimT0 = (dockPanel.childWindows.count == 0
                                      && dockResPlatter != nil && !dockResPlatter.hidden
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
                dockContent.frame = NSMakeRect(0, 0, 480 + 128, 90 + 64);
                dockHost.frame = NSMakeRect(64, 64, 480, 90);
                dockNav.frame = NSMakeRect(0, 0, 480, 90);
                dockRes.frame = NSZeroRect;
                dockRes.hidden = YES;
                [dockPanel setFrame:[dockPanel paddedFrameWithFrame:NSMakeRect(516, 851, 480, 90)] display:NO];

                SPSpotlightPanel *browsePanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 400, 844, 480)
                                                                                    styleMask:NSWindowStyleMaskBorderless
                                                                                      backing:NSBackingStoreBuffered
                                                                                        defer:NO];
                browsePanel.fakeVisible = NO;
                NSView *browseContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 844, 480)];
                browseContent.wantsLayer = YES;
                browsePanel.contentView = browseContent;
                GGFlippedNavStack *browseHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(0, 0, 844, 480)];
                browseHost.wantsLayer = YES;
                [browseContent addSubview:browseHost];
                _TtC17SpotlightAppMacOS19SearchNavigationBar *browseNav = [[_TtC17SpotlightAppMacOS19SearchNavigationBar alloc] initWithFrame:NSMakeRect(0, 0, 844, 90)];
                browseNav.wantsLayer = YES;
                [browseHost addSubview:browseNav];
                // Simulate [appBrowsePanel transferOriginFrom:dockPanel] right before dismiss
                [browsePanel setFrame:NSMakeRect(294, 453, 844, 480) display:YES];

                NSView *dockOwnTopShadow = findViewByIdentifier(dockContent, @"GGSpotlightTopShadow");
                BOOL siblingDidNotStealShadow = (dockPanel.childWindows.count == 0
                                                 && browsePanel.childWindows.count == 0
                                                 && dockOwnTopShadow != nil && !dockOwnTopShadow.hidden
                                                 && findViewByIdentifier(browseContent, @"GGSpotlightTopShadow") == nil);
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
                BOOL nestedOwnerOk = (ownsPanel && ownsPanel((__bridge void *)dockPanel) && !ownsPanel((__bridge void *)browsePanel));

                // AUD-P0-05(b): Reentrant dismiss during sendState(.willShow) aborts before gOrigInvokeSpotlight
                // so no orphaned panel is opened with isPanelActive == false.
                dockPanel.fakeVisible = NO;
                [dockPanel close];
                int invokesBeforeAbort = gInvokeCallCount;
                __block int abortedCompletionRan = 0;
                gOnWillShowHook = ^{
                    [dockWC dismissSpotlightWithAnimated:NO completion:nil];
                };
                [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:NO completion:^{
                    abortedCompletionRan += 1;
                }];
                BOOL abortSkipsOrigInvoke = (gInvokeCallCount == invokesBeforeAbort
                                             && abortedCompletionRan == 1
                                             && ownsPanel && !ownsPanel((__bridge void *)dockPanel));
                printf("NESTED_INVOKE_OWNER:%d\n", nestedOwnerOk && abortSkipsOrigInvoke);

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
                // Option A1: in-window shadow stays VISIBLE during appsGesture == .tracking (reason 0x16 + isInvokingWithGesture:YES)
                // so Dock scales & fades SPSpotlightPanel + shadows together seamlessly with ZERO separate child window!
                NSView *pinchShadow = findViewByIdentifier(dockContent, @"GGSpotlightTopShadow");
                BOOL frame0ShadowVisible = (dockPanel.childWindows.count == 0 && pinchShadow != nil && !pinchShadow.hidden);
                dockPanel.isInvokingWithGesture = YES;
                browsePanel.isInvokingWithGesture = NO;
                BOOL tracking = frame0ShadowVisible && !pinchShadow.hidden && dockPanel.isInvokingWithGesture;
                dockPanel.isInvokingWithGesture = NO;
                printf("PINCH_COMMIT:%d\n", tracking && !pinchShadow.hidden && !dockPanel.isInvokingWithGesture);
                [dockWC invokeSpotlightWithResetPosition:NO reason:22 animated:NO completion:nil];
                dockPanel.isInvokingWithGesture = YES;
                __block int canceled = 0;
                int beforeCancel = gEventSeq;
                [dockWC dismissSpotlightWithAnimated:NO completion:^{ canceled++; }];
                dockPanel.isInvokingWithGesture = NO;
                BOOL pinchCancelImmediate = (canceled == 1 && gLastIslandDismissedSeq == beforeCancel + 1 && gLastDismissInvokeSeq == beforeCancel + 2);

                // AUD-P0-02(a): Reverse 4-finger spread calls SPAppDelegate deactivate -> dismissSpotlightWithReason:0x12
                // without setIsInvokingWithGesture:YES; must bypass 340 ms close morph and release Island + shadows immediately.
                SPAppDelegate *appDel = [[SPAppDelegate alloc] init];
                appDel.activeWC = dockWC;
                [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:NO completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                int beforeDeactivate = gEventSeq;
                [appDel deactivate];
                BOOL deactivateImmediate = (gLastIslandDismissedSeq == beforeDeactivate + 1
                                            && gLastDismissInvokeSeq == beforeDeactivate + 2
                                            && dockPanel.childWindows.count == 0);

                [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:NO completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                __block int reason18Done = 0;
                int beforeReason18 = gEventSeq;
                [appDel dismissSpotlightWithReason:0x12 animated:NO completion:^{ reason18Done++; }];
                BOOL reason18Immediate = (reason18Done == 1
                                          && gLastIslandDismissedSeq == beforeReason18 + 1
                                          && gLastDismissInvokeSeq == beforeReason18 + 2
                                          && dockPanel.childWindows.count == 0);

                // Non-0x12 reason (e.g. Escape = 1) still defers into normal docked close morph.
                [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:NO completion:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                __block int reason1Done = 0;
                [appDel dismissSpotlightWithReason:1 animated:YES completion:^{ reason1Done++; }];
                BOOL reason1Deferred = (reason1Done == 0);
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.55]];
                BOOL reason1Settled = (reason1Deferred && reason1Done == 1 && dockPanel.childWindows.count == 0);

                printf("PINCH_CANCEL:%d\n", pinchCancelImmediate && deactivateImmediate && reason18Immediate && reason1Settled);

                // Rubberband close-neck & local leftMouseUp regressions through compiled GGSpotlight.dylib hooks:
                int32_t (*isDraggingFn)(void) = dlsym(h, "gg_spotlight_is_dragging");
                void (*setTestMouseFn)(int32_t, double, double) = dlsym(h, "gg_spotlight_set_test_mouse");
                BOOL dockCloseNeckCleared = NO;
                BOOL localMouseUpSnapBack = NO;
                if (isDraggingFn && setTestMouseFn) {
                    // (a) Rubberband drag (< 48 pt -> .draggingOut) followed by dismiss WITHOUT mouseUp:
                    // MUST clear isDragging + panel.dragging and send .redocked on frame 0 BEFORE close morph settles.
                    [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:NO completion:nil];
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                    NSRect dockedBeforeDrag = [dockPanel unpaddedFrameWithFrame:dockPanel.frame];
                    gLastDraggingOutSeq = 0;
                    gLastRedockedSeq = 0;
                    gLastIslandDismissedSeq = 0;
                    NSEvent *downEv = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                                         location:NSMakePoint(100, 100)
                                                    modifierFlags:0 timestamp:0 windowNumber:0
                                                          context:nil eventNumber:1 clickCount:1 pressure:1];
                    NSEvent *dragEv = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
                                                         location:NSMakePoint(100, 80)
                                                    modifierFlags:0 timestamp:0 windowNumber:0
                                                          context:nil eventNumber:2 clickCount:1 pressure:1];
                    setTestMouseFn(1, 756.0, 920.0);
                    [dockPanel mouseDown:downEv];
                    setTestMouseFn(1, 756.0, 900.0);
                    [dockPanel mouseDragged:dragEv];
                    int dragOutSeq = gLastDraggingOutSeq;
                    BOOL wasDraggingBeforeClose = (isDraggingFn() == 1 && dockPanel.dragging && dragOutSeq > 0);
                    __block int rbDismissed = 0;
                    [dockWC dismissSpotlightWithAnimated:YES completion:^{ rbDismissed += 1; }];
                    int redockSeqT0 = gLastRedockedSeq;
                    int dismissedSeqT0 = gLastIslandDismissedSeq;
                    BOOL clearedAtT0 = (isDraggingFn() == 0 && !dockPanel.dragging
                                        && redockSeqT0 > dragOutSeq && dismissedSeqT0 == 0
                                        && fabs([dockPanel unpaddedFrameWithFrame:dockPanel.frame].origin.y - dockedBeforeDrag.origin.y) < 1.0);
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.55]];
                    dockCloseNeckCleared = (wasDraggingBeforeClose && clearedAtT0
                                            && rbDismissed == 1 && gLastIslandDismissedSeq > redockSeqT0);

                    // (b) Rubberband drag followed by local leftMouseUp bypassing -[SPSpotlightPanel mouseUp:]:
                    // MUST snap back cleanly, clear isDragging + panel.dragging, and send .redocked.
                    [dockWC invokeSpotlightWithResetPosition:YES reason:1 animated:NO completion:nil];
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                    NSRect dockedBeforeLocalUp = [dockPanel unpaddedFrameWithFrame:dockPanel.frame];
                    gLastDraggingOutSeq = 0;
                    gLastRedockedSeq = 0;
                    setTestMouseFn(1, 756.0, 920.0);
                    [dockPanel mouseDown:downEv];
                    setTestMouseFn(1, 756.0, 896.0);
                    [dockPanel mouseDragged:dragEv];
                    int localDragOutSeq = gLastDraggingOutSeq;
                    NSEvent *upEv = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
                                                       location:NSMakePoint(100, 100)
                                                  modifierFlags:0
                                                      timestamp:0
                                                   windowNumber:0
                                                        context:nil
                                                    eventNumber:1
                                                     clickCount:1
                                                       pressure:0];
                    [NSApp sendEvent:upEv];
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                    localMouseUpSnapBack = (localDragOutSeq > 0
                                            && gLastRedockedSeq > localDragOutSeq
                                            && isDraggingFn() == 0
                                            && !dockPanel.dragging
                                            && fabs([dockPanel unpaddedFrameWithFrame:dockPanel.frame].origin.y - dockedBeforeLocalUp.origin.y) < 1.0);
                    [dockWC dismissSpotlightWithAnimated:NO completion:nil];
                    setTestMouseFn(0, 0.0, 0.0);
                }
                printf("DOCK_CLOSE_NECK_CLEARED:%d\n", dockCloseNeckCleared ? 1 : 0);
                printf("LOCAL_MOUSEUP_SNAPBACK:%d\n", localMouseUpSnapBack ? 1 : 0);
                handoffOrder = handoffOrder && dockCloseNeckCleared && localMouseUpSnapBack;

                dockPanel.fakeVisible = NO;
                [dockPanel orderOut:nil];
                browsePanel.fakeVisible = NO;
                [browsePanel orderOut:nil];
                if (setDockEnabled) setDockEnabled(0);
                setTestIsland(0, 0, 0, 0, 0, NULL);

                // Floating close white-pill regression: floating invoke & dismiss suppress Spotlight.app's native
                // WindowAnimationCoordinator (animated:NO), hide NSGlassEffectView on frame 0 of dismiss so WindowServer
                // CASDFLayer cannot linger pale white for 0.88 s, fade dark layers in ~0.14 s, and restore cleanly.
                SPSpotlightPanel *floatPanel = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(300, 500, 520, 86)
                                                                                   styleMask:NSWindowStyleMaskBorderless
                                                                                     backing:NSBackingStoreBuffered
                                                                                       defer:NO];
                floatPanel.fakeVisible = YES;
                floatPanel.fakeKeyWindow = YES;
                NSView *floatContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
                floatContent.wantsLayer = YES;
                floatPanel.contentView = floatContent;
                GGFlippedNavStack *floatHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(64, 64, 520, 86)];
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
                NSDirectionalEdgeInsets floatPad = floatPanel.windowPadding;
                // Position floating panel 12 pt below visibleFrame.maxY and verify allowedPaddingForProposedPadding:(64,64,64,64)
                // returns top == 64 (does NOT fall through to native visibleFrame top-clamping when proposed == desired).
                NSScreen *fScr = floatPanel.screen ?: [NSScreen mainScreen];
                NSRect fVF = fScr ? fScr.visibleFrame : NSMakeRect(0, 0, 1440, 875);
                [floatPanel setFrame:[floatPanel paddedFrameWithFrame:NSMakeRect(300, NSMaxY(fVF) - 12.0 - 86.0, 520, 86)] display:NO];
                NSDirectionalEdgeInsets allowedNearTop = [floatPanel allowedPaddingForProposedPadding:NSDirectionalEdgeInsetsMake(64, 64, 64, 64)];
                BOOL floatPadOk = (fabs(floatPad.top - 64.0) < 0.1
                                   && fabs(floatPad.leading - 64.0) < 0.1
                                   && fabs(floatPad.bottom - 64.0) < 0.1
                                   && fabs(floatPad.trailing - 64.0) < 0.1
                                   && fabs(allowedNearTop.top - 64.0) < 0.1
                                   && floatPanel.childWindows.count == 0);
                BOOL floatInvokeNoNativeAnim = (gLastInvokeOrigAnimated == 0 && floatPadOk);
                NSView *floatTopPlatter = findViewByIdentifier(floatContent, @"GGSpotlightTopPlatter");
                NSView *floatGrad = findViewByIdentifier(floatContent, @"GGSpotlightTopGlassGradient");
                BOOL floatOpenDarkReady = (floatTopPlatter != nil && !floatTopPlatter.hidden && floatGrad != nil && !floatGrad.hidden);

                __block int floatDismissed = 0;
                [floatWC dismissSpotlightWithAnimated:YES completion:^{ floatDismissed += 1; }];
                BOOL floatDismissGlassHiddenT0 = (floatDismissed == 0
                                                  && floatTopPlatter != nil && floatTopPlatter.hidden
                                                  && floatGrad != nil && [floatGrad.layer animationForKey:@"ggFloatingCloseFade"] != nil);
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.22]];
                // Post-dismiss async invalidation race check: trigger preferredContentSizeDidChange right before orderOut,
                // run loop so queued dispatch_async fires after dismiss, and verify topShadow stays hidden!
                _TtC17SpotlightAppMacOS20SearchViewController *floatSVC = [[_TtC17SpotlightAppMacOS20SearchViewController alloc] init];
                floatSVC.view = floatHost;
                [floatSVC resultsViewController:nil preferredContentSizeDidChange:NSMakeSize(520, 86) animated:NO];
                floatPanel.fakeVisible = NO;
                [floatPanel orderOut:nil];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
                NSView *floatTopShadowAfterDismiss = findViewByIdentifier(floatContent, @"GGSpotlightTopShadow");
                BOOL floatDismissSettled = (floatDismissed == 1
                                            && gLastDismissOrigAnimated == 0
                                            && floatPanel.childWindows.count == 0
                                            && !floatPanel.ignoresMouseEvents
                                            && (floatTopShadowAfterDismiss == nil || floatTopShadowAfterDismiss.hidden)
                                            && floatTopPlatter != nil && !floatTopPlatter.hidden);

                // Runtime check for SearchUICollectionViewDataSource above-filter-bar top inset hook (2026-12-26)
                SearchUICollectionViewDataSource *ds = [[SearchUICollectionViewDataSource alloc] init];
                SearchUICollectionViewAttributes *aboveAttr = [[SearchUICollectionViewAttributes alloc] init];
                aboveAttr.isAboveFilterBar = YES;
                SearchUICollectionViewAttributes *previewAttr = [[SearchUICollectionViewAttributes alloc] init];
                previewAttr.isAboveFilterBar = YES;
                previewAttr.inPreviewPlatter = YES;
                SearchUICollectionViewAttributes *belowAttr = [[SearchUICollectionViewAttributes alloc] init];
                belowAttr.isAboveFilterBar = NO;
                NSDirectionalEdgeInsets insAbove0 = [ds sectionsInsetsForSection:nil sectionIndex:0 totalNumberOfSections:2 attributes:aboveAttr];
                NSDirectionalEdgeInsets insPreview0 = [ds sectionsInsetsForSection:nil sectionIndex:0 totalNumberOfSections:2 attributes:previewAttr];
                NSDirectionalEdgeInsets insBelow0 = [ds sectionsInsetsForSection:nil sectionIndex:0 totalNumberOfSections:2 attributes:belowAttr];
                NSDirectionalEdgeInsets insAbove1 = [ds sectionsInsetsForSection:nil sectionIndex:1 totalNumberOfSections:2 attributes:aboveAttr];
                BOOL secInsetsOk = (fabs(insAbove0.top - 16.0) < 0.01
                                    && fabs(insAbove0.leading - 18.0) < 0.01
                                    && fabs(insPreview0.top - 2.0) < 0.01
                                    && fabs(insBelow0.top - 0.0) < 0.01
                                    && fabs(insAbove1.top - 0.0) < 0.01);
                printf("CALC_ABOVE_FILTER_INSET_OK:%d\n", secInsetsOk ? 1 : 0);

                // Runtime check for SPSpotlightIndexingView relocation into split results platter (2026-12-26)
                GGFlippedNavStack *idxHost = [[GGFlippedNavStack alloc] initWithFrame:NSMakeRect(64, 64, 480, 420)];
                idxHost.wantsLayer = YES;
                NSView *idxRoot = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 608, 548)];
                idxRoot.wantsLayer = YES;
                [idxRoot addSubview:idxHost];
                NSWindow *idxWin = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 200, 608, 548)
                                                                       styleMask:NSWindowStyleMaskBorderless
                                                                         backing:NSBackingStoreBuffered defer:NO];
                idxWin.contentView = idxRoot;
                _TtC17SpotlightAppMacOS19SearchNavigationBar *idxNav = [[_TtC17SpotlightAppMacOS19SearchNavigationBar alloc] initWithFrame:NSMakeRect(0, 0, 480, 90)];
                [idxHost addArrangedSubview:idxNav];
                SPSpotlightIndexingView *idxBar = [[SPSpotlightIndexingView alloc] initWithFrame:NSMakeRect(0, 90, 480, 44)];
                NSView *idxSep = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 1)];
                GGTestIndexingRowStack *idxRow = [[GGTestIndexingRowStack alloc] initWithFrame:NSMakeRect(0, 1, 480, 43)];
                idxBar.horizontalStackView = idxRow;
                [idxBar addArrangedSubview:idxSep];
                [idxBar addArrangedSubview:idxRow];
                [idxNav addArrangedSubview:idxBar];
                NSView *idxResults = [[NSView alloc] initWithFrame:NSMakeRect(0, 142, 480, 278)];
                idxResults.wantsLayer = YES;
                [idxHost addArrangedSubview:idxResults];
                [(SPSpotlightPanel *)idxWin configureAppearanceAndBehavior];
                NSArray<NSView *> *idxArr = [idxHost arrangedSubviews];
                BOOL idxMoved = (idxBar.superview == idxHost
                                 && [idxNav arrangedSubviews].count == 0
                                 && idxArr.count >= 3 && idxArr[1] == idxBar && idxArr[2] == idxResults
                                 && idxBar.arrangedSubviews.count == 2
                                 && idxBar.arrangedSubviews[0] == idxRow
                                 && idxBar.arrangedSubviews[1] == idxSep
                                 && idxRow.layoutMarginsRelativeArrangement
                                 && fabs(idxRow.layoutMargins.top - 18.0) < 0.01
                                 && fabs(idxRow.layoutMargins.bottom - 14.0) < 0.01);
                printf("INDEXING_RELOCATED_OK:%d\n", idxMoved ? 1 : 0);

                printf("DOCK_CLOSE_NO_RESIGN_KEY_T0:%d\n", noResignKeyT0 ? 1 : 0);
                printf("DOCK_CLOSE_RESULTS_ANIM_T0:%d\n", resultsAnimT0 ? 1 : 0);
                printf("DOCK_CLOSE_DEFERRED_T0:%d\n", deferredT0 ? 1 : 0);
                printf("DOCK_CLOSE_HANDOFF_ORDER:%d\n", handoffOrder ? 1 : 0);
                printf("DOCK_CLOSE_SIBLING_NO_STEAL:%d\n", (siblingDidNotStealShadow && siblingOwnPanelShrank && siblingDismissFinished) ? 1 : 0);
                printf("DOCK_CLOSE_REINVOKE_CANCELLED:%d\n", reinvokeCancelled ? 1 : 0);
                printf("FLOAT_OPEN_NO_WHITE_FLASH:%d\n", (floatInvokeNoNativeAnim && floatOpenDarkReady) ? 1 : 0);
                printf("FLOAT_CLOSE_NO_WHITE_GHOST:%d\n", (floatDismissGlassHiddenT0 && floatDismissSettled) ? 1 : 0);

                // Runtime check for 27.3 _NSTextCursorIntelligenceEffect parity on NSTextInsertionIndicator
                SPSpotlightPanel *curWin = [[SPSpotlightPanel alloc] initWithContentRect:NSMakeRect(200, 400, 520, 86)
                                                                               styleMask:NSWindowStyleMaskBorderless
                                                                                 backing:NSBackingStoreBuffered defer:NO];
                NSView *curRoot = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 86)];
                curRoot.wantsLayer = YES;
                curWin.contentView = curRoot;
                _TtC17SpotlightAppMacOS11SearchField *curSF = [[_TtC17SpotlightAppMacOS11SearchField alloc] initWithFrame:NSMakeRect(20, 20, 440, 32)];
                curSF.wantsLayer = YES;
                _TtC17SpotlightAppMacOS22DeleteHandlingTextView *curTV = [[_TtC17SpotlightAppMacOS22DeleteHandlingTextView alloc] initWithFrame:NSMakeRect(0, 0, 440, 32)];
                curTV.wantsLayer = YES;
                [curSF addSubview:curTV];
                [curRoot addSubview:curSF];
                NSTextInsertionIndicator *curInd = [[NSTextInsertionIndicator alloc] initWithFrame:NSMakeRect(0, 0, 10, 24)];
                curInd.color = [NSColor labelColor];
                [curTV addSubview:curInd];
                [curInd setFrame:NSMakeRect(0, 0, 10, 24)];
                CALayer *indLayer = nil;
                for (CALayer *s in curInd.layer.sublayers) {
                    if ([s.name isEqualToString:@"indicator"]) { indLayer = s; break; }
                }
                BOOL curColorWhite = [curInd.color isEqual:[NSColor whiteColor]];
                BOOL curSublayersOk = (indLayer != nil && indLayer.sublayers.count == 2);
                CALayer *curGlow = curSublayersOk ? indLayer.sublayers[0] : nil;
                CALayer *curGradCont = curSublayersOk ? indLayer.sublayers[1] : nil;
                CALayer *curGrad = (curGradCont.sublayers.count == 1) ? curGradCont.sublayers[0] : nil;
                BOOL curGeom24 = (curSublayersOk && curGrad != nil
                                  && fabs(curGlow.opacity - 0.5f) < 0.01f
                                  && fabs(curGradCont.opacity - 0.4f) < 0.01f
                                  && fabs(curGlow.bounds.size.width - 4.0) < 0.05
                                  && fabs(curGlow.bounds.size.height - 24.0) < 0.05
                                  && fabs(curGradCont.bounds.size.width - 8.0) < 0.05
                                  && fabs(curGradCont.bounds.size.height - 24.0 * 1.13) < 0.05
                                  && fabs(curGrad.bounds.size.height - 24.0 * 1.31) < 0.05);
                [curInd setFrame:NSMakeRect(0, 0, 10, 30)];
                BOOL curGeom30 = (curSublayersOk && curGrad != nil
                                  && fabs(curGlow.bounds.size.height - 30.0) < 0.05
                                  && fabs(curGradCont.bounds.size.height - 30.0 * 1.13) < 0.05
                                  && fabs(curGrad.bounds.size.height - 30.0 * 1.31) < 0.05);
                curInd.color = [NSColor clearColor];
                BOOL curHiddenOff = ([curInd.color isEqual:[NSColor clearColor]] && indLayer.sublayers.count == 0);
                curInd.color = [NSColor labelColor];
                BOOL curRestoredOn = ([curInd.color isEqual:[NSColor whiteColor]] && indLayer.sublayers.count == 2);

                // Unrelated text field inside SPSpotlightPanel must NOT get cursor intelligence glow
                _TtC17SpotlightAppMacOS22KeyboardAliasTextField *aliasTF = [[_TtC17SpotlightAppMacOS22KeyboardAliasTextField alloc] initWithFrame:NSMakeRect(20, 56, 120, 20)];
                aliasTF.wantsLayer = YES;
                [curRoot addSubview:aliasTF];
                NSTextInsertionIndicator *aliasInd = [[NSTextInsertionIndicator alloc] initWithFrame:NSMakeRect(0, 0, 10, 18)];
                aliasInd.color = [NSColor systemRedColor];
                [aliasTF addSubview:aliasInd];
                [aliasInd setFrame:NSMakeRect(0, 0, 10, 18)];
                CALayer *aliasIndLayer = nil;
                for (CALayer *s in aliasInd.layer.sublayers) {
                    if ([s.name isEqualToString:@"indicator"]) { aliasIndLayer = s; break; }
                }
                BOOL aliasUntouched = ([aliasInd.color isEqual:[NSColor systemRedColor]] && aliasIndLayer != nil && aliasIndLayer.sublayers.count == 0);
                printf("CURSOR_INTEL_OK:%d\n", (curColorWhite && curGeom24 && curGeom30 && curHiddenOff && curRestoredOn && aliasUntouched) ? 1 : 0);
            }
        }
        fflush(stdout);
    }
    return 0;
}
