// clang -fobjc-arc -framework AppKit tests/safari_sidebar.m -o build/safari_sidebar && build/safari_sidebar build/GGApp.dylib
// Uses Safari's own control without launching the browser or showing a window.
#import <AppKit/AppKit.h>
#import <dlfcn.h>

@interface NSView (SafariSidebar)
- (instancetype)initWithSidebarVisibility:(BOOL)visible privateBrowsing:(BOOL)privateBrowsing;
- (void)setLocatedInSidebar:(BOOL)located;
- (void)setTabGroupPickerButtonHidden:(BOOL)hidden;
- (void)setNewTabGroupButtonHidden:(BOOL)hidden;
@end

@interface SidebarDelegate : NSObject <NSToolbarDelegate>
@property NSView *group;
@end
@implementation SidebarDelegate
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"group", NSToolbarFlexibleSpaceItemIdentifier]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarDefaultItemIdentifiers:toolbar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    if (![identifier isEqual:@"group"]) return nil;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = self.group;
    item.bordered = YES;
    return item;
}
@end

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    if (argc < 2 || !dlopen("/System/Library/PrivateFrameworks/Safari.framework/Versions/A/Safari", RTLD_LAZY)) return 2;
    void *app = dlopen(argv[1], RTLD_LAZY);
    void (*install)(void) = app ? dlsym(app, "gg_sidebar_install") : NULL;
    if (!install) return 2;
    install();
    SidebarDelegate *delegate = [SidebarDelegate new];
    NSView *group = [[NSClassFromString(@"CombinedSidebarTabGroupToolbarButton") alloc] initWithSidebarVisibility:YES privateBrowsing:NO];
    if (!group) return 2;
    [group setLocatedInSidebar:YES];
    [group setTabGroupPickerButtonHidden:YES];
    [group setNewTabGroupButtonHidden:NO];
    group.translatesAutoresizingMaskIntoConstraints = NO;
    [group.widthAnchor constraintEqualToConstant:140].active = YES;
    [group.heightAnchor constraintEqualToConstant:36].active = YES;
    delegate.group = group;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,600,300) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    NSToolbar *tb = [[NSToolbar alloc] initWithIdentifier:@"test"];
    tb.delegate = delegate;
    tb.displayMode = NSToolbarDisplayModeIconOnly;
    w.toolbarStyle = NSWindowToolbarStyleUnified;
    w.toolbar = tb;
    [w.contentView.superview layoutSubtreeIfNeeded];
    NSView *platter = [group.superview valueForKey:@"associatedPlatter"];
    NSView *root = w.contentView.superview;
    if (argc > 2) {
        NSBitmapImageRep *image = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
        [root cacheDisplayInRect:root.bounds toBitmapImageRep:image];
        if (![[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[2]) atomically:YES]) return 2;
    }
    NSRect buttons = NSZeroRect;
    for (NSView *v in group.subviews.firstObject.subviews)
        if (!v.hidden && [v isKindOfClass:NSButton.class]) buttons = NSUnionRect(buttons, [v convertRect:v.bounds toView:root]);
    NSRect glass = [platter convertRect:platter.bounds toView:root];
    NSLog(@"buttons %@ platter %@", NSStringFromRect(buttons), NSStringFromRect(glass));
    if (NSIsEmptyRect(buttons) || NSWidth(buttons) >= NSWidth(group.bounds) || !NSEqualRects(glass, buttons)) return 1;

    // Outside the sidebar, AppKit must still use the full custom view.
    [group setLocatedInSidebar:NO];
    NSRect normal = [[group.superview valueForKey:@"glassBackedViewRectInSelf"] rectValue];
    return !NSEqualRects(normal, group.frame);
}}
