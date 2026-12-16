// GGSpotlight.dylib: macOS 27.3 Campo Spotlight UI shell (Option 2: Two-Platter Dark Glass + Dynamic Island Morph/Mitosis).
// Loaded by GGLegibility.dylib inside Spotlight.app under GGApp.spotlightCampo; fail-closed on contract drift.
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <notify.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define GG_GOT_LOG(...) do {} while (0)
#include "../Shared/ScopedGOT.h"

extern int32_t gg_spotlight_validate_runtime(char *errBuf, size_t errCap);
extern int32_t gg_spotlight_can_toggle_delegate(void);
extern void gg_spotlight_observe_visibility(void);
extern void gg_spotlight_set_dock_enabled(int32_t enabled);
extern int32_t gg_spotlight_is_docked(void);
extern int32_t gg_spotlight_owns_panel(void *panel);
extern int32_t gg_spotlight_waiting_for_island(void *panel);
extern double gg_spotlight_const_width(void);
extern double gg_spotlight_const_height_collapsed(void);
extern double gg_spotlight_const_separator_height(void);
extern double gg_spotlight_const_corner_radius(void);
extern void gg_spotlight_on_configure_panel(void *panel);
extern int32_t gg_spotlight_adjust_incoming_frame(void *panel, double x, double y, double w, double h, NSRect *outRect);
extern int32_t gg_spotlight_adjust_incoming_origin(void *panel, double x, double y, NSPoint *outOrigin);
extern int32_t gg_spotlight_adjust_min_size(void *panel, double w, double h, NSSize *outSize);
extern int32_t gg_spotlight_adjust_max_size(void *panel, double w, double h, NSSize *outSize);
extern void gg_spotlight_on_frame_change(void *panel);
extern void gg_spotlight_on_content_invalidated(void *panel);
extern void gg_spotlight_dump_live(void);
extern void gg_spotlight_dump_trace(void);
extern void gg_spotlight_run_selftest(void);
extern int32_t gg_spotlight_docked_origin(double width, double height, void *screen, double *outX, double *outY);
extern int32_t gg_spotlight_constrain_frame(void *panel, double x, double y, double width, double height, void *screen, NSRect *outRect);
extern uint64_t gg_spotlight_will_invoke(void *panel, int32_t resetPosition);
extern void gg_spotlight_did_invoke(void *panel, uint64_t session, int32_t prepared);
typedef void (*GGSpotlightOrigOrderOutFn)(void *panel, void *sender);
typedef void (*GGSpotlightDeferredDismissFn)(void *ctx);
extern void gg_spotlight_on_dismiss(void *panel);
extern int32_t gg_spotlight_intercept_dismiss(void *panel,
                                              void *ctx,
                                              GGSpotlightDeferredDismissFn invokeFn,
                                              GGSpotlightDeferredDismissFn cancelFn);
extern void gg_spotlight_on_order_out(void *panel);
extern int32_t gg_spotlight_intercept_order_out(void *panel, void *sender, GGSpotlightOrigOrderOutFn origFn);
extern void gg_spotlight_on_mouse_down(void *panel);
extern int32_t gg_spotlight_on_mouse_dragged(void *panel);
extern void gg_spotlight_after_mouse_dragged(void *panel);
extern void gg_spotlight_on_mouse_up(void *panel);

static const char *gSpotlightState = "loaded";
const char *gg_spotlight_state(void) { return gSpotlightState; }

static NSDictionary *ggSpotlightPrefs(void) {
    const char *alt = getenv("GG_PREFS");
    if (alt) return [NSDictionary dictionaryWithContentsOfFile:@(alt)] ?: @{};
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    return [[NSUserDefaults standardUserDefaults] persistentDomainForName:NSGlobalDomain] ?: @{};
}

static BOOL ggSpotlightDockEnabledFromPrefs(NSDictionary *prefs) {
    id islandPref = prefs[@"GGApp.island"];
    id dockPref = prefs[@"GGApp.spotlightDock"];
    BOOL islandOn = islandPref ? [islandPref boolValue] : YES;
    BOOL dockOn = dockPref ? [dockPref boolValue] : YES;
    return islandOn && dockOn;
}

static BOOL ggSpotlightErrorsOnly(void) {
    id raw = ggSpotlightPrefs()[@"GGApp.logLevel"];
    return [raw isKindOfClass:[NSString class]] && [[(NSString *)raw lowercaseString] isEqualToString:@"errors"];
}

static void ggSpotlightLogFeature(const char *feature, BOOL on, const char *reason) {
    if (ggSpotlightErrorsOnly() && (on || (reason && strstr(reason, "disabled in settings")))) return;
    const char *home = getenv("GG_HOME");
    NSString *dir = [(home ? @(home) : NSHomeDirectory()) stringByAppendingPathComponent:@"Library/Logs/GoldenGate"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [dir stringByAppendingPathComponent:@"ggapp.log"];
    const char *p = path.fileSystemRepresentation;
    struct stat st;
    if (stat(p, &st) == 0 && st.st_size >= 512 * 1024) {
        char bak[PATH_MAX];
        if (snprintf(bak, sizeof bak, "%s.1", p) < (int)sizeof bak) (void)rename(p, bak);
    }
    NSString *line = [NSString stringWithFormat:@"%@ [%d] feature %s=%s (%s)\n",
                      [NSDate date], getpid(), feature, on ? "on" : "off", on ? "checks passed" : (reason ?: "unknown")];
    int fd = open(p, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        (void)write(fd, data.bytes, data.length);
        close(fd);
    }
}

static IMP gOrigConfigurePanel;
static IMP gOrigPanelSetFrame;
static IMP gOrigPanelSetFrameAnimate;
static IMP gOrigPanelSetFrameOrigin;
static IMP gOrigPanelSetMinSize;
static IMP gOrigPanelSetMaxSize;
static IMP gOrigPanelSetLevel;
static IMP gOrigPanelSetAlpha;
static IMP gOrigPanelOrderOut;
static IMP gOrigPanelClose;
static IMP gOrigDefaultOrigin;
static IMP gOrigConstrainFrame;
static IMP gOrigSetShouldCenter;
static IMP gOrigMouseDown;
static IMP gOrigMouseDragged;
static IMP gOrigMouseUp;
static IMP gOrigInvokeSpotlight;
static IMP gOrigDismissSpotlight;
static IMP gOrigDidInvalidateContent;
static IMP gOrigBrowseAnimEnabled;
static IMP gOrigExpansionAnimEnabled;
static IMP gOrigConstWidth;
static IMP gOrigConstCollapsedHeight;
static IMP gOrigConstSeparatorHeight;
static IMP gOrigConstCornerRadius;

#if defined(__x86_64__)
__attribute__((visibility("hidden"))) void *gOrigPlatterWidth = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacCollapsedHeight = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacImmediateHeight = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacAnimatedHeight = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacImmediateWidth = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacAnimatedWidth = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacHorizExpanded = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacButtonStates = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacDefaultButtonStates = NULL;

static void *gSwiftEmptyArrayStorage = NULL;
static void *(*gSwiftBridgeObjectRetain)(void *) = NULL;
static void (*gSwiftBridgeObjectRelease)(void *) = NULL;

// A partially installed width getter must still return the native value, even if rollback fails.
static _Atomic(BOOL) gSwiftWidthsReady = NO;
__attribute__((visibility("hidden"))) double gg_spotlight_override_width(double orig) {
    if (!gSwiftWidthsReady) return orig;
    // Keep wide browse/grid modes (>650 pt) intact while clamping standard 640 pt Spotlight to 480/520 pt.
    return (orig > 0.0 && orig <= 650.0) ? gg_spotlight_const_width() : orig;
}

__attribute__((visibility("hidden"))) double gg_spotlight_override_collapsed_height(double orig) {
    // Preserve expanded results heights (>96 pt) while locking collapsed pill height to 90/86 pt.
    return (orig > 0.0 && orig <= 96.0) ? gg_spotlight_const_height_collapsed() : orig;
}

__attribute__((visibility("hidden"))) void *gg_spotlight_empty_button_states(void *origArray) {
    if (origArray && gSwiftBridgeObjectRelease) {
        gSwiftBridgeObjectRelease(origArray);
    }
    if (gSwiftBridgeObjectRetain && gSwiftEmptyArrayStorage) {
        return gSwiftBridgeObjectRetain(gSwiftEmptyArrayStorage);
    }
    return gSwiftEmptyArrayStorage;
}

static double ggStubPlatterStandardWidth(void) {
    return gg_spotlight_const_width();
}

extern void gg_tramp_platter_width(void);
extern void gg_tramp_wac_collapsed_height(void);
extern void gg_tramp_wac_immediate_height(void);
extern void gg_tramp_wac_animated_height(void);
extern void gg_tramp_wac_immediate_width(void);
extern void gg_tramp_wac_animated_width(void);
extern void gg_tramp_wac_horiz_expanded(void);
extern void gg_tramp_wac_button_states(void);
extern void gg_tramp_wac_default_button_states(void);

// x86_64 Swift ABI trampolines: %r13 (swiftself) is callee-saved in SysV C ABI,
// so calling original first preserves @Observable dependency tracking before overriding the return value.
__asm__(
    ".text\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_platter_width\n"
    "_gg_tramp_platter_width:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigPlatterWidth(%rip)\n"
    "  callq _gg_spotlight_override_width\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_collapsed_height\n"
    "_gg_tramp_wac_collapsed_height:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigWacCollapsedHeight(%rip)\n"
    "  callq _gg_spotlight_const_height_collapsed\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_immediate_height\n"
    "_gg_tramp_wac_immediate_height:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigWacImmediateHeight(%rip)\n"
    "  callq _gg_spotlight_override_collapsed_height\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_animated_height\n"
    "_gg_tramp_wac_animated_height:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigWacAnimatedHeight(%rip)\n"
    "  callq _gg_spotlight_override_collapsed_height\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_immediate_width\n"
    "_gg_tramp_wac_immediate_width:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigWacImmediateWidth(%rip)\n"
    "  callq _gg_spotlight_override_width\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_animated_width\n"
    "_gg_tramp_wac_animated_width:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigWacAnimatedWidth(%rip)\n"
    "  callq _gg_spotlight_override_width\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_horiz_expanded\n"
    "_gg_tramp_wac_horiz_expanded:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigWacHorizExpanded(%rip)\n"
    "  movl $1, %eax\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_button_states\n"
    "_gg_tramp_wac_button_states:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  callq *_gOrigWacButtonStates(%rip)\n"
    "  movq %rax, %rdi\n"
    "  callq _gg_spotlight_empty_button_states\n"
    "  popq %rbp\n"
    "  retq\n"
    ".p2align 4\n"
    ".private_extern _gg_tramp_wac_default_button_states\n"
    "_gg_tramp_wac_default_button_states:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  xorl %edi, %edi\n"
    "  callq _gg_spotlight_empty_button_states\n"
    "  popq %rbp\n"
    "  retq\n"
);

static BOOL ggSpotlightTextBounds(uintptr_t *outStart, uintptr_t *outEnd) {
    const char *suffix = "/Spotlight.app/Contents/MacOS/Spotlight";
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || !hasSuffix(name, suffix)) continue;
        const struct mach_header_64 *hdr = (const struct mach_header_64 *)_dyld_get_image_header(i);
        unsigned long sz = 0;
        uint8_t *text = getsectiondata(hdr, "__TEXT", "__text", &sz);
        if (text && sz > 0) {
            *outStart = (uintptr_t)text;
            *outEnd = (uintptr_t)text + sz;
            return YES;
        }
    }
    return NO;
}

static BOOL ggCheckIvarOffset(Class cls, const char *name, ptrdiff_t expected) {
    Ivar iv = class_getInstanceVariable(cls, name);
    return iv != NULL && ivar_getOffset(iv) == expected;
}

static BOOL ggInstallSwiftHooks(void) {
    // Validate the coordinator and both dependencies before changing Spotlight behavior.
    int patchedStd = 0, patchedWidth = 0;
    void *symStd = dlsym(RTLD_DEFAULT, "$s17SpotlightUIShared21ResultPlatterBehaviorV19standardWindowWidth12CoreGraphics7CGFloatVvgZ");
    void *symWidth = dlsym(RTLD_DEFAULT, "$s17SpotlightUIShared21ResultPlatterBehaviorV5width12CoreGraphics7CGFloatVvg");
    const char *image = "/Spotlight.app/Contents/MacOS/Spotlight";
    BOOL vtablePatched = NO;
    const char *vtableReason = "ok";
    Class wacCls = NSClassFromString(@"_TtC17SpotlightAppMacOS26WindowAnimationCoordinator");
    gSwiftEmptyArrayStorage = dlsym(RTLD_DEFAULT, "_swiftEmptyArrayStorage");
    gSwiftBridgeObjectRetain = (void *(*)(void *))dlsym(RTLD_DEFAULT, "swift_bridgeObjectRetain");
    gSwiftBridgeObjectRelease = (void (*)(void *))dlsym(RTLD_DEFAULT, "swift_bridgeObjectRelease");

    uintptr_t textStart = 0, textEnd = 0;
    if (!wacCls) {
        vtableReason = "missing WindowAnimationCoordinator";
    } else if (!gSwiftEmptyArrayStorage || !gSwiftBridgeObjectRetain || !gSwiftBridgeObjectRelease) {
        vtableReason = "missing swift runtime array symbols";
    } else if (!ggSpotlightTextBounds(&textStart, &textEnd)) {
        vtableReason = "missing Spotlight __TEXT";
    } else if (!ggCheckIvarOffset(wacCls, "_collapsedWindowHeight", 8)
               || !ggCheckIvarOffset(wacCls, "_immediateWindowHeight", 16)
               || !ggCheckIvarOffset(wacCls, "_animatedWindowHeight", 24)
               || !ggCheckIvarOffset(wacCls, "_immediateWindowWidth", 32)
               || !ggCheckIvarOffset(wacCls, "_animatedWindowWidth", 40)
               || !ggCheckIvarOffset(wacCls, "_isSearchHorizontallyExpanded", 88)
               || !ggCheckIvarOffset(wacCls, "_buttonStates", 112)) {
        vtableReason = "ivar offset mismatch";
    } else {
        uintptr_t base = (uintptr_t)wacCls;
        uint32_t classSize = *(const uint32_t *)(base + 0x38);
        if (classSize < 0x310) {
            vtableReason = "classSize too small";
        } else {
            struct { size_t off; void **origOut; void *tramp; } slots[] = {
                { 0x0f8, &gOrigWacCollapsedHeight,    (void *)gg_tramp_wac_collapsed_height },
                { 0x128, &gOrigWacImmediateHeight,    (void *)gg_tramp_wac_immediate_height },
                { 0x158, &gOrigWacAnimatedHeight,     (void *)gg_tramp_wac_animated_height },
                { 0x188, &gOrigWacImmediateWidth,     (void *)gg_tramp_wac_immediate_width },
                { 0x1b8, &gOrigWacAnimatedWidth,      (void *)gg_tramp_wac_animated_width },
                { 0x248, &gOrigWacHorizExpanded,      (void *)gg_tramp_wac_horiz_expanded },
                { 0x2e8, &gOrigWacButtonStates,       (void *)gg_tramp_wac_button_states },
                { 0x300, &gOrigWacDefaultButtonStates,(void *)gg_tramp_wac_default_button_states },
            };
            BOOL allInText = YES;
            for (size_t i = 0; i < sizeof(slots) / sizeof(slots[0]); i++) {
                uintptr_t fn = *(const uintptr_t *)(base + slots[i].off);
                if (fn < textStart || fn >= textEnd) {
                    allInText = NO;
                    break;
                }
            }
            if (!allInText) {
                vtableReason = "vtable slot outside Spotlight __text";
            } else if (!symStd || !symWidth || symStd == symWidth) {
                vtableReason = "missing or ambiguous platter getters";
            } else {
                gOrigPlatterWidth = symWidth;
                patchedWidth = gg_patch_got(image, symWidth, (void *)gg_tramp_platter_width);
                if (patchedWidth > 0) {
                    patchedStd = gg_patch_got(image, symStd, (void *)ggStubPlatterStandardWidth);
                    if (patchedStd <= 0) {
                        gg_patch_got(image, (void *)gg_tramp_platter_width, symWidth);
                    }
                }
                if (patchedStd <= 0) vtableReason = "platter getters unavailable";
            }
            if (patchedStd > 0 && patchedWidth > 0) {
                for (size_t i = 0; i < sizeof(slots) / sizeof(slots[0]); i++) {
                    void **slot = (void **)(base + slots[i].off);
                    *(slots[i].origOut) = *slot;
                    *slot = slots[i].tramp;
                }
                gSwiftWidthsReady = YES;
                vtablePatched = YES;
            }
        }
    }

    char detail[160];
    snprintf(detail, sizeof detail, "gotStd=%d gotWidth=%d wac=%s(%s)",
             patchedStd, patchedWidth, vtablePatched ? "on" : "off", vtableReason);
    ggSpotlightLogFeature("spotlight-swift-hooks", vtablePatched, detail);
    return vtablePatched;
}
#endif

static IMP ggInstallOverride(Class cls, SEL sel, IMP replacement) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NULL;
    IMP orig = method_getImplementation(m);
    const char *enc = method_getTypeEncoding(m);
    if (class_addMethod(cls, sel, replacement, enc)) return orig;
    return method_setImplementation(m, replacement);
}

static IMP ggInstallClassOverride(Class cls, SEL sel, IMP replacement) {
    Class meta = object_getClass(cls);
    if (!meta) return NULL;
    return ggInstallOverride(meta, sel, replacement);
}

static double ggConstStandardWindowWidth(id self, SEL sel) {
    return gg_spotlight_const_width();
}

static double ggConstHeightCollapsed(id self, SEL sel) {
    return gg_spotlight_const_height_collapsed();
}

static double ggConstSeparatorHeight(id self, SEL sel) {
    return gg_spotlight_const_separator_height();
}

static double ggConstWindowCornerRadius(id self, SEL sel) {
    return gg_spotlight_const_corner_radius();
}

static void ggConfigurePanel(id self, SEL sel) {
    ((void (*)(id, SEL))gOrigConfigurePanel)(self, sel);
    if ([NSThread isMainThread]) gg_spotlight_on_configure_panel((__bridge void *)self);
}

static void ggPanelSetFrame(id self, SEL sel, NSRect frame, BOOL display) {
    if ([NSThread isMainThread]) {
        NSRect adjusted = frame;
        if (gg_spotlight_adjust_incoming_frame((__bridge void *)self,
                                               frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
                                               &adjusted)) {
            frame = adjusted;
        }
    }
    ((void (*)(id, SEL, NSRect, BOOL))gOrigPanelSetFrame)(self, sel, frame, display);
    if ([NSThread isMainThread]) gg_spotlight_on_frame_change((__bridge void *)self);
}

static void ggPanelSetFrameAnimate(id self, SEL sel, NSRect frame, BOOL display, BOOL animate) {
    if ([NSThread isMainThread]) {
        NSRect adjusted = frame;
        if (gg_spotlight_adjust_incoming_frame((__bridge void *)self,
                                               frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
                                               &adjusted)) {
            frame = adjusted;
        }
    }
    ((void (*)(id, SEL, NSRect, BOOL, BOOL))gOrigPanelSetFrameAnimate)(self, sel, frame, display, animate);
    if ([NSThread isMainThread]) gg_spotlight_on_frame_change((__bridge void *)self);
}

static void ggPanelSetFrameOrigin(id self, SEL sel, NSPoint point) {
    if ([NSThread isMainThread]) {
        NSPoint adjusted = point;
        if (gg_spotlight_adjust_incoming_origin((__bridge void *)self, point.x, point.y, &adjusted)) {
            point = adjusted;
        }
    }
    ((void (*)(id, SEL, NSPoint))gOrigPanelSetFrameOrigin)(self, sel, point);
    if ([NSThread isMainThread]) gg_spotlight_on_frame_change((__bridge void *)self);
}

static void ggPanelSetMinSize(id self, SEL sel, NSSize size) {
    if ([NSThread isMainThread]) {
        NSSize adjusted = size;
        if (gg_spotlight_adjust_min_size((__bridge void *)self, size.width, size.height, &adjusted)) {
            size = adjusted;
        }
    }
    ((void (*)(id, SEL, NSSize))gOrigPanelSetMinSize)(self, sel, size);
}

static void ggPanelSetMaxSize(id self, SEL sel, NSSize size) {
    if ([NSThread isMainThread]) {
        NSSize adjusted = size;
        if (gg_spotlight_adjust_max_size((__bridge void *)self, size.width, size.height, &adjusted)) {
            size = adjusted;
        }
    }
    ((void (*)(id, SEL, NSSize))gOrigPanelSetMaxSize)(self, sel, size);
}

extern void gg_spotlight_apps_gesture(void *panel, int32_t active);
static IMP gOrigPanelGesture;
static void ggPanelGesture(id self, SEL sel, BOOL active) {
    ((void (*)(id, SEL, BOOL))gOrigPanelGesture)(self, sel, active);
    if ([NSThread isMainThread]) gg_spotlight_apps_gesture((__bridge void *)self, active);
}

static void ggPanelSetAlpha(id self, SEL sel, CGFloat alpha) {
    if (alpha > 0 && [NSThread isMainThread] && gg_spotlight_waiting_for_island((__bridge void *)self)) {
        alpha = 0;
    }
    ((void (*)(id, SEL, CGFloat))gOrigPanelSetAlpha)(self, sel, alpha);
}

static void ggPanelSetLevel(id self, SEL sel, NSWindowLevel level) {
    if ([NSThread isMainThread] && gg_spotlight_owns_panel((__bridge void *)self) && level < (NSStatusWindowLevel + 1)) {
        level = NSStatusWindowLevel + 1;
    }
    ((void (*)(id, SEL, NSWindowLevel))gOrigPanelSetLevel)(self, sel, level);
}

static void ggInvokeOrigOrderOut(void *panelPtr, void *senderPtr) {
    id panel = (__bridge id)panelPtr;
    id sender = (__bridge id)senderPtr;
    if (gOrigPanelOrderOut && panel) {
        ((void (*)(id, SEL, id))gOrigPanelOrderOut)(panel, @selector(orderOut:), sender);
    }
}

static void ggPanelOrderOut(id self, SEL sel, id sender) {
    if ([NSThread isMainThread]) {
        if (gg_spotlight_intercept_order_out((__bridge void *)self, (__bridge void *)sender, ggInvokeOrigOrderOut)) {
            return;
        }
    }
    ((void (*)(id, SEL, id))gOrigPanelOrderOut)(self, sel, sender);
}

static void ggPanelClose(id self, SEL sel) {
    if ([NSThread isMainThread]) gg_spotlight_on_order_out((__bridge void *)self);
    ((void (*)(id, SEL))gOrigPanelClose)(self, sel);
}

static void ggPanelSetShouldCenter(id self, SEL sel, BOOL shouldCenter) {
    if ([NSThread isMainThread] && gg_spotlight_owns_panel((__bridge void *)self)) shouldCenter = NO;
    ((void (*)(id, SEL, BOOL))gOrigSetShouldCenter)(self, sel, shouldCenter);
}

static NSPoint ggPanelDefaultOrigin(id self, SEL sel, NSSize windowSize, id screen) {
    if ([NSThread isMainThread]) {
        double x = 0, y = 0;
        if (gg_spotlight_docked_origin(windowSize.width, windowSize.height, (__bridge void *)screen, &x, &y)) {
            return NSMakePoint(x, y);
        }
    }
    return ((NSPoint (*)(id, SEL, NSSize, id))gOrigDefaultOrigin)(self, sel, windowSize, screen);
}

static NSRect ggPanelConstrainFrame(id self, SEL sel, NSRect frameRect, id screen) {
    if ([NSThread isMainThread]) {
        NSRect out = NSZeroRect;
        if (gg_spotlight_constrain_frame((__bridge void *)self,
                                         frameRect.origin.x, frameRect.origin.y, frameRect.size.width, frameRect.size.height,
                                         (__bridge void *)screen, &out)) {
            return out;
        }
    }
    return ((NSRect (*)(id, SEL, NSRect, id))gOrigConstrainFrame)(self, sel, frameRect, screen);
}

static void ggPanelMouseDown(id self, SEL sel, NSEvent *event) {
    if ([NSThread isMainThread]) gg_spotlight_on_mouse_down((__bridge void *)self);
    ((void (*)(id, SEL, NSEvent *))gOrigMouseDown)(self, sel, event);
}

static void ggPanelMouseDragged(id self, SEL sel, NSEvent *event) {
    if ([NSThread isMainThread] && gg_spotlight_on_mouse_dragged((__bridge void *)self)) return;
    ((void (*)(id, SEL, NSEvent *))gOrigMouseDragged)(self, sel, event);
    if ([NSThread isMainThread]) gg_spotlight_after_mouse_dragged((__bridge void *)self);
}

static void ggPanelMouseUp(id self, SEL sel, NSEvent *event) {
    ((void (*)(id, SEL, NSEvent *))gOrigMouseUp)(self, sel, event);
    if ([NSThread isMainThread]) gg_spotlight_on_mouse_up((__bridge void *)self);
}

static id ggFetchSpotlightPanel(id controller) {
    SEL sel = sel_registerName("spotlightPanel");
    if (![controller respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(controller, sel);
}

static void ggInvokeSpotlight(id self, SEL sel, BOOL reset, unsigned long long reason, BOOL animated, void (^completion)(void)) {
    id panel = [NSThread isMainThread] ? ggFetchSpotlightPanel(self) : nil;
    // Arm Dark Aqua, dock state, padded origin, and Island morph BEFORE [panel makeKeyAndOrderFront:nil] runs!
    uint64_t session = [NSThread isMainThread] ? gg_spotlight_will_invoke((__bridge void *)panel, reset ? 1 : 0) : 0;
    BOOL origAnimated = animated;
    if ([NSThread isMainThread]) {
        // Suppress Spotlight.app's native alphaValue 0->1 + contentBlurRadius fade in BOTH docked and floating
        // modes: docked renders our 59x32->480x90 morph at alpha 1.0, and floating avoids macOS 26.6 WindowServer
        // flashing NSGlassEffectView's CASDFLayer pale white before dark glassGradient fades in.
        origAnimated = NO;
    }
    ((void (*)(id, SEL, BOOL, unsigned long long, BOOL, void (^)(void)))gOrigInvokeSpotlight)(self, sel, reset, reason, origAnimated, completion);
    if ([NSThread isMainThread]) {
        id activePanel = panel ?: ggFetchSpotlightPanel(self);
        if (activePanel) gg_spotlight_did_invoke((__bridge void *)activePanel, session, panel != nil);
    }
}

typedef void (^GGDeferredDismissBlock)(void);

static void ggRunDeferredDismiss(void *ctx) {
    if (!ctx) return;
    GGDeferredDismissBlock block = (__bridge_transfer GGDeferredDismissBlock)ctx;
    block();
}

static void ggCancelDeferredDismiss(void *ctx) {
    if (!ctx) return;
    GGDeferredDismissBlock block = (__bridge_transfer GGDeferredDismissBlock)ctx;
    (void)block;
}

static void ggDismissSpotlight(id self, SEL sel, BOOL animated, void (^completion)(void)) {
    if ([NSThread isMainThread]) {
        id panel = ggFetchSpotlightPanel(self);
        if (panel) {
            void (^copiedCompletion)(void) = [completion copy];
            GGDeferredDismissBlock deferred = ^{
                ((void (*)(id, SEL, BOOL, void (^)(void)))gOrigDismissSpotlight)(self, sel, NO, copiedCompletion);
            };
            void *ctx = (__bridge_retained void *)[deferred copy];
            if (gg_spotlight_intercept_dismiss((__bridge void *)panel, ctx, ggRunDeferredDismiss, ggCancelDeferredDismiss)) {
                return;
            }
            ggCancelDeferredDismiss(ctx);
            // Always pass animated:NO so Spotlight.app's WindowAnimationCoordinator never lingers a white
            // NSGlassEffectView CASDFLayer ghost for ~0.88 s while waiting on contentBlurRadius to settle.
            ((void (*)(id, SEL, BOOL, void (^)(void)))gOrigDismissSpotlight)(self, sel, NO, completion);
            return;
        }
    }
    ((void (*)(id, SEL, BOOL, void (^)(void)))gOrigDismissSpotlight)(self, sel, animated, completion);
}

static void ggDidInvalidateContent(id self, SEL sel, NSSize minSize, NSSize prefSize, NSSize maxSize, BOOL useStored, BOOL usePref, BOOL animated) {
    ((void (*)(id, SEL, NSSize, NSSize, NSSize, BOOL, BOOL, BOOL))gOrigDidInvalidateContent)(
        self, sel, minSize, prefSize, maxSize, useStored, usePref, animated);
    if ([NSThread isMainThread]) {
        id panel = ggFetchSpotlightPanel(self);
        if (panel) {
            gg_spotlight_on_content_invalidated((__bridge void *)panel);
            dispatch_async(dispatch_get_main_queue(), ^{
                gg_spotlight_on_content_invalidated((__bridge void *)panel);
            });
        }
    }
}

static BOOL ggSUIAnimDisabled(id self, SEL sel) {
    (void)self; (void)sel;
    return NO;
}

static void ggRegisterNotifications(void) {
    static int toggleToken = 0;
    if (gg_spotlight_can_toggle_delegate()) {
        gg_spotlight_observe_visibility();
        // Compatibility with a ControlCenter process still using the previous protocol.
        notify_register_dispatch("com.goldengate.spotlight.toggle", &toggleToken, dispatch_get_main_queue(), ^(int token) {
            id delegate = [NSApp delegate];
            SEL sel = sel_registerName("toggleSpotlightForScreen:");
            if (delegate && [delegate respondsToSelector:sel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(delegate, sel, [NSScreen mainScreen]);
            }
        });
    }
    static int settingsToken = 0;
    notify_register_dispatch("com.goldengate.spotlight.settings", &settingsToken, dispatch_get_main_queue(), ^(int token) {
        BOOL dockOn = ggSpotlightDockEnabledFromPrefs(ggSpotlightPrefs());
        gg_spotlight_set_dock_enabled(dockOn ? 1 : 0);
        ggSpotlightLogFeature("spotlight-dock", dockOn, dockOn ? "checks passed" : "disabled in settings");
    });
    static int dumpToken = 0;
    notify_register_dispatch("com.goldengate.spotlight.dump", &dumpToken, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        gg_spotlight_dump_live();
    });
    static int traceToken = 0;
    notify_register_dispatch("com.goldengate.spotlight.trace", &traceToken, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        gg_spotlight_dump_trace();
    });
    static int selfTestToken = 0;
    notify_register_dispatch("com.goldengate.spotlight.selftest", &selfTestToken, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        gg_spotlight_run_selftest();
    });
}

static void ggSpotlightInstall(BOOL dockEnabled, BOOL isRealSpotlight) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        char err[256] = {0};
        if (!gg_spotlight_validate_runtime(err, sizeof err)) {
            gSpotlightState = "inactive:contracts";
            ggSpotlightLogFeature("spotlightCampo", NO, err[0] ? err : "contract validation failed");
            return;
        }
#if defined(__x86_64__)
        if (isRealSpotlight && !ggInstallSwiftHooks()) {
            gSpotlightState = "inactive:swift-contracts";
            ggSpotlightLogFeature("spotlightCampo", NO, "Swift contract unavailable");
            ggSpotlightLogFeature("spotlight-dock", NO, "Swift contract unavailable");
            return;
        }
#else
        (void)isRealSpotlight;
#endif
        gg_spotlight_set_dock_enabled(dockEnabled ? 1 : 0);

        Class panelCls = NSClassFromString(@"SPSpotlightPanel");
        Class wcCls = NSClassFromString(@"_TtC17SpotlightAppMacOS20MainWindowController");
        Class constCls = NSClassFromString(@"_TtC17SpotlightAppMacOS15SearchConstants");

        gOrigConfigurePanel = ggInstallOverride(panelCls, sel_registerName("configureAppearanceAndBehavior"), (IMP)ggConfigurePanel);
        gOrigPanelSetFrame = ggInstallOverride(panelCls, sel_registerName("setFrame:display:"), (IMP)ggPanelSetFrame);
        gOrigPanelSetFrameAnimate = ggInstallOverride(panelCls, sel_registerName("setFrame:display:animate:"), (IMP)ggPanelSetFrameAnimate);
        gOrigPanelSetFrameOrigin = ggInstallOverride(panelCls, sel_registerName("setFrameOrigin:"), (IMP)ggPanelSetFrameOrigin);
        gOrigPanelSetMinSize = ggInstallOverride(panelCls, sel_registerName("setMinSize:"), (IMP)ggPanelSetMinSize);
        gOrigPanelSetMaxSize = ggInstallOverride(panelCls, sel_registerName("setMaxSize:"), (IMP)ggPanelSetMaxSize);
        gOrigPanelSetLevel = ggInstallOverride(panelCls, sel_registerName("setLevel:"), (IMP)ggPanelSetLevel);
        gOrigPanelSetAlpha = ggInstallOverride(panelCls, @selector(setAlphaValue:), (IMP)ggPanelSetAlpha);
        SEL gesture = sel_registerName("setIsInvokingWithGesture:");
        Method setter = class_getInstanceMethod(panelCls, gesture);
        Method getter = class_getInstanceMethod(panelCls, sel_registerName("isInvokingWithGesture"));
        if (setter && getter && method_getTypeEncoding(setter) && method_getTypeEncoding(getter) &&
            strcmp(method_getTypeEncoding(setter), "v20@0:8c16") == 0 && strcmp(method_getTypeEncoding(getter), "c16@0:8") == 0) {
            gOrigPanelGesture = ggInstallOverride(panelCls, gesture, (IMP)ggPanelGesture);
        }
        gOrigPanelOrderOut = ggInstallOverride(panelCls, sel_registerName("orderOut:"), (IMP)ggPanelOrderOut);
        gOrigPanelClose = ggInstallOverride(panelCls, sel_registerName("close"), (IMP)ggPanelClose);
        gOrigSetShouldCenter = ggInstallOverride(panelCls, sel_registerName("setShouldCenter:"), (IMP)ggPanelSetShouldCenter);
        gOrigDefaultOrigin = ggInstallOverride(panelCls, sel_registerName("defaultPositionOriginForWindowSize:screen:"), (IMP)ggPanelDefaultOrigin);
        gOrigConstrainFrame = ggInstallOverride(panelCls, sel_registerName("constrainFrameRect:toScreen:"), (IMP)ggPanelConstrainFrame);
        gOrigMouseDown = ggInstallOverride(panelCls, sel_registerName("mouseDown:"), (IMP)ggPanelMouseDown);
        gOrigMouseDragged = ggInstallOverride(panelCls, sel_registerName("mouseDragged:"), (IMP)ggPanelMouseDragged);
        gOrigMouseUp = ggInstallOverride(panelCls, sel_registerName("mouseUp:"), (IMP)ggPanelMouseUp);
        gOrigInvokeSpotlight = ggInstallOverride(wcCls, sel_registerName("invokeSpotlightWithResetPosition:reason:animated:completion:"), (IMP)ggInvokeSpotlight);
        gOrigDismissSpotlight = ggInstallOverride(wcCls, sel_registerName("dismissSpotlightWithAnimated:completion:"), (IMP)ggDismissSpotlight);

        SEL invSel = sel_registerName("didInvalidateContentWithMinimumSize:preferredSize:maximumSize:useStoredSizeIfNeeded:usePreferredSize:animated:");
        Method invM = class_getInstanceMethod(wcCls, invSel);
        if (invM && method_getTypeEncoding(invM) && strcmp(method_getTypeEncoding(invM), "v76@0:8{CGSize=dd}16{CGSize=dd}32{CGSize=dd}48c64c68c72") == 0) {
            gOrigDidInvalidateContent = ggInstallOverride(wcCls, invSel, (IMP)ggDidInvalidateContent);
        }

        Class suiUtilCls = NSClassFromString(@"SUIUtilities");
        if (suiUtilCls) {
            SEL browseSel = sel_registerName("isBrowseButtonAnimationEnabled");
            Method browseM = class_getClassMethod(suiUtilCls, browseSel);
            if (browseM && method_getTypeEncoding(browseM) && strcmp(method_getTypeEncoding(browseM), "c16@0:8") == 0) {
                gOrigBrowseAnimEnabled = ggInstallClassOverride(suiUtilCls, browseSel, (IMP)ggSUIAnimDisabled);
                (void)gOrigBrowseAnimEnabled;
            }
            // Disabling SwiftUI's debounced expansion animation makes MainWindowController take its atomic
            // non-debounced resize branch (0x10002f350..0x10002f675), eliminating the ~180 pt mid-collapse vertical plunge.
            SEL expSel = sel_registerName("isExpansionAnimationEnabled");
            Method expM = class_getClassMethod(suiUtilCls, expSel);
            if (expM && method_getTypeEncoding(expM) && strcmp(method_getTypeEncoding(expM), "c16@0:8") == 0) {
                gOrigExpansionAnimEnabled = ggInstallClassOverride(suiUtilCls, expSel, (IMP)ggSUIAnimDisabled);
                (void)gOrigExpansionAnimEnabled;
            }
        }

        gOrigConstWidth = ggInstallClassOverride(constCls, sel_registerName("standardWindowWidth"), (IMP)ggConstStandardWindowWidth);
        gOrigConstCollapsedHeight = ggInstallClassOverride(constCls, sel_registerName("heightCollapsed"), (IMP)ggConstHeightCollapsed);
        gOrigConstSeparatorHeight = ggInstallClassOverride(constCls, sel_registerName("separatorHeight"), (IMP)ggConstSeparatorHeight);
        gOrigConstCornerRadius = ggInstallClassOverride(constCls, sel_registerName("windowCornerRadius"), (IMP)ggConstWindowCornerRadius);
        (void)gOrigConstWidth; (void)gOrigConstCollapsedHeight; (void)gOrigConstSeparatorHeight; (void)gOrigConstCornerRadius;

        ggRegisterNotifications();

        gSpotlightState = "installed";
        ggSpotlightLogFeature("spotlightCampo", YES, "checks passed");
        ggSpotlightLogFeature("spotlight-dock", dockEnabled, dockEnabled ? "checks passed" : "disabled in settings");
    });
}

__attribute__((constructor)) static void ggSpotlightInit(void) {
    @autoreleasepool {
        char exe[PATH_MAX];
        uint32_t n = sizeof exe;
        BOOL isSpotlight = (_NSGetExecutablePath(exe, &n) == 0 && strstr(exe, "/Spotlight.app/Contents/MacOS/") != NULL);
        BOOL isTestHost = (getenv("GG_SPOTLIGHT_TEST_HOST") != NULL);
        if (!isSpotlight && !isTestHost) {
            gSpotlightState = "inactive:host";
            return;
        }
        NSDictionary *prefs = ggSpotlightPrefs();
        BOOL globalDisabled = [prefs[@"GGApp.disable"] boolValue] || getenv("GG_SPOTLIGHT_DISABLE") != NULL;
        id pref = prefs[@"GGApp.spotlightCampo"];
        BOOL enabled = !globalDisabled && (pref ? [pref boolValue] : YES);
        if (!enabled) {
            gSpotlightState = "disabled";
            ggSpotlightLogFeature("spotlightCampo", NO, "disabled in settings");
            return;
        }
        BOOL dockEnabled = ggSpotlightDockEnabledFromPrefs(prefs);
        dispatch_async(dispatch_get_main_queue(), ^{
            ggSpotlightInstall(dockEnabled, isSpotlight);
        });
    }
}
