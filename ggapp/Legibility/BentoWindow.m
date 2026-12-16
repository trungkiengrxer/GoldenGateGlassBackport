// Native window and appearance-session lifetime. No cached windows or input replay.
#import <Foundation/Foundation.h>
#include <objc/message.h>
#include <objc/runtime.h>

// Keep a session record after its weak menu dies, so a retired producer cannot
// fall back to unbound work. Neither the shared coordinator nor menu is retained.
@interface GGBentoAppearanceSession : NSObject
@property(nonatomic, weak) id menu;
@end
@implementation GGBentoAppearanceSession
@end
static NSMapTable *appearanceMenus;
void gg_bento_begin(void *module, void *menu) {
    if (![NSThread isMainThread]) return;
    id object = (__bridge id)module;
    Ivar field = class_getInstanceVariable(object_getClass(object), "transitionCoordinator");
    id owner = field ? object_getIvar(object, field) : nil;
    if (!owner) return;
    if (!appearanceMenus) appearanceMenus = [NSMapTable weakToStrongObjectsMapTable];
    GGBentoAppearanceSession *session = [GGBentoAppearanceSession new];
    session.menu = (__bridge id)menu;
    [appearanceMenus setObject:session forKey:owner];
}

void *gg_bento_wrap_appearance(void *owner, void *block) {
    dispatch_block_t original = (__bridge dispatch_block_t)block;
    GGBentoAppearanceSession *session = [NSThread isMainThread] ? [appearanceMenus objectForKey:(__bridge id)owner] : nil;
    if (!session) return (__bridge_retained void *)[original copy];
    id menu = session.menu;
    const uintptr_t *menuWords = (__bridge const void *)menu;
    id position = menuWords ? (__bridge id)(void *)menuWords[3] : nil;
    Ivar field = position ? class_getInstanceVariable(object_getClass(position), "windowNumber") : NULL;
    NSInteger number = 1;
    if (field) memcpy(&number, (const char *)(__bridge const void *)position + ivar_getOffset(field), sizeof number);
    // Like 27's windowNumber environment guard, reject work produced before the
    // window context exists, even if that context becomes ready before dispatch.
    bool ready = number != 0;
    dispatch_block_t guarded = ^{
        id retained = session.menu;
        const uintptr_t *words = (__bridge const void *)retained;
        // Native close clears statusItem before starting the fade; cleanup later
        // clears modalSession. Never let that session publish into its successor.
        if (ready && words && words[8] && words[10]) original();
    };
    return (__bridge_retained void *)[guarded copy];
}

void gg_bento_release_appearance(void *block) { (void)CFBridgingRelease(block); }

bool gg_bento_window_visible(void *window) {
    if (!window) return false;
    return ((BOOL (*)(id, SEL))objc_msgSend)((__bridge id)window, sel_registerName("isVisible"));
}

void gg_bento_window_detach(void *window) {
    // Called after native fade completion, before modal-window close and the
    // visibility-assertion reset. Do not leave content attached until the later
    // window release, when shared-model reset notifications have already fired.
    if (window) ((void (*)(id, SEL, id))objc_msgSend)(
        (__bridge id)window, sel_registerName("setContentView:"), nil);
}
