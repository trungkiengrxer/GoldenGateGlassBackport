// Test-only boundary: exercise the production coordination policy with real AppKit windows.
#include "../Legibility/Bento.m"
#import <Foundation/Foundation.h>
#include <Block.h>

extern void gg_bento_begin(void *, void *);
extern void *gg_bento_wrap_appearance(void *, void *);
@interface GGTestMenu : NSObject { @public uintptr_t storage[11]; }
@end
@implementation GGTestMenu
@end
void *gg_test_bento_session(void *module) {
    GGTestMenu *menu = [GGTestMenu new];
    uintptr_t *words = (void *)menu;
    words[8] = words[10] = 1;
    gg_bento_begin(module, menu);
    return menu;
}
void gg_test_bento_position(void *menu, void *position) { ((uintptr_t *)menu)[3] = (uintptr_t)position; }
void gg_test_bento_end(void *menu) { ((uintptr_t *)menu)[10] = 0; }
void gg_test_bento_release(void *menu) { [(id)menu release]; }
void gg_test_bento_enqueue(void *owner, void (*invoke)(void *), void *context) {
    void (^block)(void) = ^{ invoke(context); };
    void *wrapped = gg_bento_wrap_appearance(owner, block);
    dispatch_async(dispatch_get_main_queue(), wrapped);
    Block_release(wrapped);
}

void gg_test_bento_detach(void *window) {
    uintptr_t module = 1, menu[12] = {0};
    bentoClass = 1;
    solariumClass = 2;
    menu[9] = (uintptr_t)&module;
    menu[11] = (uintptr_t)window;
    cleanupContent(menu);
}

static void (*nativeClose)(void *);
static void *nativeCloseContext;
__attribute__((swiftcall)) static void endTestSession(
    __attribute__((swift_context)) void *session) {
    (void)session;
    nativeClose(nativeCloseContext);
}
__attribute__((naked)) static void finishTestCleanup(void) {
    __asm__("addq $0x40, %rsp; popq %r13; popq %rbx; popq %rbp; retq");
}
__attribute__((used)) static void (*volatile cleanupEntryHook)(void) = cleanupWindow;
__attribute__((naked,noinline)) static void runCleanup(uintptr_t *menu) {
    __asm__("pushq %rbp; movq %rsp, %rbp; pushq %rbx; pushq %r13; subq $0x40, %rsp\n"
            "movq %rdi, %rbx; movq 0x40(%rdi), %rax; movq %rax, -0x30(%rbp)\n"
            "jmpq *_cleanupEntryHook(%rip)");
}

void gg_test_bento_cleanup(void *window, void (*close)(void *), void *context) {
    uintptr_t module = 1, menu[12] = {0};
    bentoClass = 1;
    solariumClass = 2;
    menu[8] = 1;
    menu[9] = (uintptr_t)&module;
    menu[11] = (uintptr_t)window;
    endModalSession = (void *)endTestSession;
    cleanupBody = finishTestCleanup;
    nativeClose = close;
    nativeCloseContext = context;
    runCleanup(menu);
    nativeClose = NULL;
    nativeCloseContext = NULL;
}

int gg_test_bento_close_policy(void *window, int animated, int fading, int pending, int replacing) {
    uintptr_t module = 1, menu[12] = {0}, fade[8] = {0};
    bentoClass = 1;
    solariumClass = 2;
    requestReturn = 42;
    fade[7] = fading;
    menu[2] = (uintptr_t)fade;
    menu[8] = pending;
    menu[9] = (uintptr_t)&module;
    menu[11] = (uintptr_t)window;
    return closePolicy(menu, animated, replacing ? 42 : 0);
}
