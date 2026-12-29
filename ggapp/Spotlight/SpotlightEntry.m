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
extern int32_t gg_spotlight_validate_window_padding(void);
extern void gg_spotlight_set_wac_padding_ready(int32_t ready);
extern int32_t gg_spotlight_window_padding_values(double *outTop, double *outLeading, double *outBottom, double *outTrailing);
extern int32_t gg_spotlight_adjust_window_padding(void *panel,
                                                  double top, double leading, double bottom, double trailing,
                                                  NSDirectionalEdgeInsets *outPadding);
extern int32_t gg_spotlight_allowed_window_padding(void *panel, NSDirectionalEdgeInsets *outPadding);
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
extern double gg_spotlight_adjust_above_filter_top_inset(double currentTop, double leading);
extern void gg_spotlight_on_configure_panel(void *panel);
extern int32_t gg_spotlight_adjust_incoming_frame(void *panel, double x, double y, double w, double h, NSRect *outRect);
extern int32_t gg_spotlight_adjust_incoming_origin(void *panel, double x, double y, NSPoint *outOrigin);
extern int32_t gg_spotlight_adjust_min_size(void *panel, double w, double h, NSSize *outSize);
extern int32_t gg_spotlight_adjust_max_size(void *panel, double w, double h, NSSize *outSize);
extern void gg_spotlight_on_frame_change(void *panel);
extern void gg_spotlight_on_content_invalidated(void *panel);
extern void gg_spotlight_on_deferred_content_invalidated(void *panel);
extern void gg_spotlight_dump_live(void);
extern void gg_spotlight_dump_trace(void);
extern void gg_spotlight_run_selftest(void);
extern int32_t gg_spotlight_docked_origin(double width, double height, void *screen, double *outX, double *outY);
extern int32_t gg_spotlight_constrain_frame(void *panel, double x, double y, double width, double height, void *screen, NSRect *outRect);
extern uint64_t gg_spotlight_will_invoke(void *panel, int32_t resetPosition, uint64_t reason);
extern void gg_spotlight_did_invoke(void *panel, uint64_t session, int32_t prepared);
extern void gg_spotlight_begin_immediate_dismiss(void);
extern void gg_spotlight_end_immediate_dismiss(void);
extern void gg_spotlight_set_target_screen(void *screen);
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
extern int32_t gg_spotlight_cursor_should_enable(void *indicator, void *origColor);
extern void gg_spotlight_cursor_sync(void *indicator, void *origColor);
extern void gg_spotlight_cursor_layout(void *indicator, void *origColor);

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
static IMP gOrigPanelSetWindowPadding;
static IMP gOrigPanelAllowedPadding;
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
static IMP gOrigAppDelegateDeactivate;
static IMP gOrigAppDelegateDismissReason;
static IMP gOrigAppDelegatePrepareForScreen;
static IMP gOrigDidInvalidateContent;
static IMP gOrigResultsPreferredSize;
static IMP gOrigBrowseAnimEnabled;
static IMP gOrigExpansionAnimEnabled;
static IMP gOrigConstWidth;
static IMP gOrigConstCollapsedHeight;
static IMP gOrigConstSeparatorHeight;
static IMP gOrigConstCornerRadius;
static IMP gOrigConstWindowPadding;
static IMP gOrigDataSourceSectionInsets;
static SEL gSelIsAboveFilterBar;
static SEL gSelInPreviewPlatter;
static IMP gOrigIndicatorColor;
static IMP gOrigIndicatorSetColor;
static IMP gOrigIndicatorUpdateFrame;
static IMP gOrigIndicatorDidMoveToWindow;

#if defined(__x86_64__)
__attribute__((visibility("hidden"))) void *gOrigPlatterWidth = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacCollapsedHeight = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacImmediateHeight = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacAnimatedHeight = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacImmediateWidth = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacAnimatedWidth = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacWindowPadding = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacHorizExpanded = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacButtonStates = NULL;
__attribute__((visibility("hidden"))) void *gOrigWacDefaultButtonStates = NULL;

static BOOL gWacWindowPaddingHooked = NO;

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
    if (!gSwiftWidthsReady) return orig;
    // Preserve expanded results heights (>96 pt) while locking collapsed pill height to 90/86 pt.
    return (orig > 0.0 && orig <= 96.0) ? gg_spotlight_const_height_collapsed() : orig;
}

__attribute__((visibility("hidden"))) void gg_spotlight_override_window_padding(NSDirectionalEdgeInsets *inOut) {
    if (!gSwiftWidthsReady || !inOut) return;
    double top = 0, leading = 0, bottom = 0, trailing = 0;
    if (gg_spotlight_window_padding_values(&top, &leading, &bottom, &trailing)) {
        inOut->top = top;
        inOut->leading = leading;
        inOut->bottom = bottom;
        inOut->trailing = trailing;
    }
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
extern void gg_tramp_wac_window_padding(void);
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
    "  callq _gg_spotlight_override_collapsed_height\n"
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
    ".private_extern _gg_tramp_wac_window_padding\n"
    "_gg_tramp_wac_window_padding:\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  subq $0x30, %rsp\n"
    "  callq *_gOrigWacWindowPadding(%rip)\n"
    "  movsd %xmm0, -0x20(%rbp)\n"
    "  movsd %xmm1, -0x18(%rbp)\n"
    "  movsd %xmm2, -0x10(%rbp)\n"
    "  movsd %xmm3, -0x08(%rbp)\n"
    "  leaq -0x20(%rbp), %rdi\n"
    "  callq _gg_spotlight_override_window_padding\n"
    "  movsd -0x20(%rbp), %xmm0\n"
    "  movsd -0x18(%rbp), %xmm1\n"
    "  movsd -0x10(%rbp), %xmm2\n"
    "  movsd -0x08(%rbp), %xmm3\n"
    "  addq $0x30, %rsp\n"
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

static BOOL ggSpotlightImageBounds(uintptr_t *textStart, uintptr_t *textEnd, uintptr_t *dataStart, uintptr_t *dataEnd) {
    const char *suffix = "/Spotlight.app/Contents/MacOS/Spotlight";
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || !hasSuffix(name, suffix)) continue;
        const struct mach_header_64 *hdr = (const struct mach_header_64 *)_dyld_get_image_header(i);
        unsigned long textSz = 0, dataSz = 0;
        uint8_t *text = getsectiondata(hdr, "__TEXT", "__text", &textSz);
        uint8_t *data = getsectiondata(hdr, "__DATA", "__data", &dataSz);
        if (text && textSz > 0 && data && dataSz > 0) {
            *textStart = (uintptr_t)text;
            *textEnd = (uintptr_t)text + textSz;
            *dataStart = (uintptr_t)data;
            *dataEnd = (uintptr_t)data + dataSz;
            return YES;
        }
    }
    return NO;
}

static BOOL ggCheckIvarOffset(Class cls, const char *name, ptrdiff_t expected) {
    Ivar iv = class_getInstanceVariable(cls, name);
    return iv != NULL && ivar_getOffset(iv) == expected;
}

static BOOL ggFindBytes(const uint8_t *hay, size_t hayLen, const uint8_t *needle, size_t needleLen, size_t *outPos) {
    if (needleLen == 0 || hayLen < needleLen) return NO;
    for (size_t i = 0; i + needleLen <= hayLen; i++) {
        if (memcmp(hay + i, needle, needleLen) == 0) {
            if (outPos) *outPos = i;
            return YES;
        }
    }
    return NO;
}

static BOOL ggVerifyWacDoubleHelper(uintptr_t helper, uintptr_t textStart, uintptr_t textEnd) {
    if (helper < textStart || helper + 96 > textEnd) return NO;
    const uint8_t *p = (const uint8_t *)helper;
    static const uint8_t kPrologue[] = { 0x55, 0x48, 0x89, 0xe5 };
    static const uint8_t kMovRsiRbx[] = { 0x48, 0x89, 0xf3 };
    static const uint8_t kLoadOff[] = { 0x48, 0x8b, 0x1b, 0x4a, 0x8d, 0x3c, 0x2b };
    static const uint8_t kLoadDouble[] = { 0xf2, 0x41, 0x0f, 0x10, 0x44, 0x1d, 0x00 };
    if (memcmp(p, kPrologue, sizeof kPrologue) != 0) return NO;
    size_t pos1 = 0, pos2 = 0, pos3 = 0;
    return ggFindBytes(p, 24, kMovRsiRbx, sizeof kMovRsiRbx, &pos1)
        && ggFindBytes(p + pos1, 80 - pos1, kLoadOff, sizeof kLoadOff, &pos2)
        && ggFindBytes(p + pos1 + pos2, 96 - pos1 - pos2, kLoadDouble, sizeof kLoadDouble, &pos3);
}

// Verify each @Observable CGFloat getter thunk:
// push rbp; mov rsp,rbp; leaq kp(%rip),%rdi; leaq ivarOff(%rip),%rsi; pop rbp; jmp sharedHelper
static BOOL ggVerifyWacDoubleThunk(uintptr_t fn, uintptr_t textStart, uintptr_t textEnd,
                                   uintptr_t dataStart, uintptr_t dataEnd,
                                   int64_t expectedIvar, uintptr_t *sharedHelper) {
    if (fn < textStart || fn + 24 > textEnd) return NO;
    const uint8_t *p = (const uint8_t *)fn;
    static const uint8_t kHead[] = { 0x55, 0x48, 0x89, 0xe5, 0x48, 0x8d, 0x3d };
    static const uint8_t kMid[]  = { 0x48, 0x8d, 0x35 };
    if (memcmp(p, kHead, sizeof kHead) != 0 || memcmp(p + 11, kMid, sizeof kMid) != 0 || p[18] != 0x5d || p[19] != 0xe9) {
        return NO;
    }
    int32_t relRsi = 0, relJmp = 0;
    memcpy(&relRsi, p + 14, 4);
    memcpy(&relJmp, p + 20, 4);
    uintptr_t ivarCell = (uintptr_t)((intptr_t)(fn + 18) + (intptr_t)relRsi);
    if (ivarCell < dataStart || ivarCell + sizeof(int64_t) > dataEnd) return NO;
    int64_t actualIvar = 0;
    memcpy(&actualIvar, (const void *)ivarCell, sizeof actualIvar);
    if (actualIvar != expectedIvar) return NO;
    uintptr_t helper = (uintptr_t)((intptr_t)(fn + 24) + (intptr_t)relJmp);
    if (*sharedHelper == 0) {
        if (!ggVerifyWacDoubleHelper(helper, textStart, textEnd)) return NO;
        *sharedHelper = helper;
    } else if (*sharedHelper != helper) {
        return NO;
    }
    return YES;
}

// Verify inline @Observable getter reading the exact ivar offset cell + expected return-type load sequence.
static BOOL ggVerifyWacInlineGetter(uintptr_t fn, uintptr_t textStart, uintptr_t textEnd,
                                    uintptr_t dataStart, uintptr_t dataEnd,
                                    int64_t expectedIvar, const uint8_t *loadSeq, size_t loadLen) {
    if (fn < textStart || fn + 112 > textEnd) return NO;
    const uint8_t *p = (const uint8_t *)fn;
    static const uint8_t kPrologue[] = { 0x55, 0x48, 0x89, 0xe5, 0x53, 0x48, 0x83, 0xec, 0x18 };
    static const uint8_t kLeaSelf[]  = { 0x4a, 0x8d, 0x3c, 0x2b };
    if (memcmp(p, kPrologue, sizeof kPrologue) != 0) return NO;
    size_t ivarPos = 0;
    BOOL foundIvar = NO;
    for (size_t i = sizeof kPrologue; i + 11 <= 84; i++) {
        if (p[i] == 0x48 && p[i + 1] == 0x8b && p[i + 2] == 0x1d && memcmp(p + i + 7, kLeaSelf, sizeof kLeaSelf) == 0) {
            int32_t rel = 0;
            memcpy(&rel, p + i + 3, 4);
            uintptr_t ivarCell = (uintptr_t)((intptr_t)(fn + i + 7) + (intptr_t)rel);
            if (ivarCell < dataStart || ivarCell + sizeof(int64_t) > dataEnd) return NO;
            int64_t actualIvar = 0;
            memcpy(&actualIvar, (const void *)ivarCell, sizeof actualIvar);
            if (actualIvar == expectedIvar) {
                ivarPos = i + 11;
                foundIvar = YES;
                break;
            }
        }
    }
    if (!foundIvar) return NO;
    return ggFindBytes(p + ivarPos, 112 - ivarPos, loadSeq, loadLen, NULL);
}

static BOOL ggVerifyWacDefaultButtonsThunk(uintptr_t fn, uintptr_t textStart, uintptr_t textEnd) {
    if (fn < textStart || fn + 10 > textEnd) return NO;
    const uint8_t *p = (const uint8_t *)fn;
    static const uint8_t kThunk[] = { 0x55, 0x48, 0x89, 0xe5, 0x5d, 0xe9 };
    static const uint8_t kFrame[] = { 0x55, 0x48, 0x89, 0xe5 };
    if (memcmp(p, kThunk, sizeof kThunk) != 0) return NO;
    int32_t rel = 0;
    memcpy(&rel, p + 6, 4);
    uintptr_t target = (uintptr_t)((intptr_t)(fn + 10) + (intptr_t)rel);
    if (target < textStart || target + sizeof kFrame > textEnd) return NO;
    return memcmp((const void *)target, kFrame, sizeof kFrame) == 0;
}

// Fail-closed validator for all 8 required (+1 optional) WindowAnimationCoordinator Swift vtable slots.
// Exported for offline/unit verification; returns NULL when valid or a concise failure reason otherwise.
const char *gg_spotlight_validate_wac_vtable(const uint8_t *wacBase, uint32_t classSize,
                                             uintptr_t textStart, uintptr_t textEnd,
                                             uintptr_t dataStart, uintptr_t dataEnd,
                                             int32_t *outPadValid) {
    if (outPadValid) *outPadValid = 0;
    if (!wacBase || classSize < 0x310) return "classSize too small";
    const size_t reqOffsets[8] = { 0x0f8, 0x128, 0x158, 0x188, 0x1b8, 0x248, 0x2e8, 0x300 };
    uintptr_t fns[8];
    for (size_t i = 0; i < 8; i++) {
        memcpy(&fns[i], wacBase + reqOffsets[i], sizeof(uintptr_t));
        if (fns[i] < textStart || fns[i] >= textEnd) return "vtable slot outside Spotlight __text";
        for (size_t j = 0; j < i; j++) {
            if (fns[i] == fns[j]) return "duplicate vtable slot";
        }
    }
    const int64_t dblIvars[5] = { 8, 16, 24, 32, 40 };
    uintptr_t sharedHelper = 0;
    for (size_t i = 0; i < 5; i++) {
        if (!ggVerifyWacDoubleThunk(fns[i], textStart, textEnd, dataStart, dataEnd, dblIvars[i], &sharedHelper)) {
            return "vtable double thunk mismatch";
        }
    }
    static const uint8_t kBoolLoad[] = { 0x41, 0x0f, 0xb6, 0x44, 0x1d, 0x00 }; // movzbl (%r13,%rbx), %eax
    if (!ggVerifyWacInlineGetter(fns[5], textStart, textEnd, dataStart, dataEnd, 88, kBoolLoad, sizeof kBoolLoad)) {
        return "vtable horizExpanded getter mismatch";
    }
    static const uint8_t kArrLoad[] = { 0x49, 0x8b, 0x5c, 0x1d, 0x00, 0x48, 0x89, 0xdf, 0xe8 }; // movq (%r13,%rbx),%rbx; movq %rbx,%rdi; callq
    if (!ggVerifyWacInlineGetter(fns[6], textStart, textEnd, dataStart, dataEnd, 112, kArrLoad, sizeof kArrLoad)) {
        return "vtable buttonStates getter mismatch";
    }
    if (!ggVerifyWacDefaultButtonsThunk(fns[7], textStart, textEnd)) {
        return "vtable defaultButtonStates mismatch";
    }
    if (outPadValid) {
        uintptr_t padFn = 0;
        memcpy(&padFn, wacBase + 0x1e8, sizeof(uintptr_t));
        static const uint8_t kPadLoad[] = {
            0xf2, 0x41, 0x0f, 0x10, 0x44, 0x1d, 0x00, // movsd (%r13,%rbx), %xmm0
            0xf2, 0x41, 0x0f, 0x10, 0x4c, 0x1d, 0x08, // movsd 0x8(%r13,%rbx), %xmm1
            0xf2, 0x41, 0x0f, 0x10, 0x54, 0x1d, 0x10, // movsd 0x10(%r13,%rbx), %xmm2
            0xf2, 0x41, 0x0f, 0x10, 0x5c, 0x1d, 0x18, // movsd 0x18(%r13,%rbx), %xmm3
        };
        if (ggVerifyWacInlineGetter(padFn, textStart, textEnd, dataStart, dataEnd, 48, kPadLoad, sizeof kPadLoad)) {
            *outPadValid = 1;
        }
    }
    return NULL;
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

    uintptr_t textStart = 0, textEnd = 0, dataStart = 0, dataEnd = 0;
    if (!wacCls) {
        vtableReason = "missing WindowAnimationCoordinator";
    } else if (!gSwiftEmptyArrayStorage || !gSwiftBridgeObjectRetain || !gSwiftBridgeObjectRelease) {
        vtableReason = "missing swift runtime array symbols";
    } else if (!ggSpotlightImageBounds(&textStart, &textEnd, &dataStart, &dataEnd)) {
        vtableReason = "missing Spotlight __TEXT/__DATA";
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
        int32_t padSlotValid = 0;
        const char *vtableErr = gg_spotlight_validate_wac_vtable((const uint8_t *)base, classSize,
                                                                 textStart, textEnd, dataStart, dataEnd,
                                                                 &padSlotValid);
        if (vtableErr) {
            vtableReason = vtableErr;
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
            if (!symStd || !symWidth || symStd == symWidth) {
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
                gWacWindowPaddingHooked = NO;
                if (padSlotValid && ggCheckIvarOffset(wacCls, "_windowPadding", 48)) {
                    void **padSlot = (void **)(base + 0x1e8);
                    gOrigWacWindowPadding = *padSlot;
                    *padSlot = (void *)gg_tramp_wac_window_padding;
                    gWacWindowPaddingHooked = YES;
                }
                gSwiftWidthsReady = YES;
                vtablePatched = YES;
            }
        }
    }

    char detail[192];
    snprintf(detail, sizeof detail, "gotStd=%d gotWidth=%d wac=%s(%s) wacPad=%s",
             patchedStd, patchedWidth, vtablePatched ? "on" : "off", vtableReason,
             gWacWindowPaddingHooked ? "on" : "off");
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

static NSDirectionalEdgeInsets ggConstWindowPadding(id self, SEL sel) {
    if ([NSThread isMainThread]) {
        double top = 0, leading = 0, bottom = 0, trailing = 0;
        if (gg_spotlight_window_padding_values(&top, &leading, &bottom, &trailing)) {
            return NSDirectionalEdgeInsetsMake(top, leading, bottom, trailing);
        }
    }
    if (gOrigConstWindowPadding) {
        return ((NSDirectionalEdgeInsets (*)(id, SEL))gOrigConstWindowPadding)(self, sel);
    }
    return NSDirectionalEdgeInsetsZero;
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

static void ggPanelSetWindowPadding(id self, SEL sel, NSDirectionalEdgeInsets padding) {
    if ([NSThread isMainThread]) {
        NSDirectionalEdgeInsets adjusted = padding;
        if (gg_spotlight_adjust_window_padding((__bridge void *)self,
                                               padding.top, padding.leading, padding.bottom, padding.trailing,
                                               &adjusted)) {
            padding = adjusted;
        }
    }
    ((void (*)(id, SEL, NSDirectionalEdgeInsets))gOrigPanelSetWindowPadding)(self, sel, padding);
}

static NSDirectionalEdgeInsets ggPanelAllowedPadding(id self, SEL sel, NSDirectionalEdgeInsets proposed) {
    if ([NSThread isMainThread]) {
        NSDirectionalEdgeInsets allowed = proposed;
        if (gg_spotlight_allowed_window_padding((__bridge void *)self, &allowed)) {
            return allowed;
        }
    }
    return ((NSDirectionalEdgeInsets (*)(id, SEL, NSDirectionalEdgeInsets))gOrigPanelAllowedPadding)(self, sel, proposed);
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
    uint64_t session = [NSThread isMainThread] ? gg_spotlight_will_invoke((__bridge void *)panel, reset ? 1 : 0, (uint64_t)reason) : 0;
    if ([NSThread isMainThread] && session == 0) {
        if (completion) completion();
        return;
    }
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

static void ggAppDelegateDeactivate(id self, SEL sel) {
    BOOL main = [NSThread isMainThread];
    if (main) gg_spotlight_begin_immediate_dismiss();
    ((void (*)(id, SEL))gOrigAppDelegateDeactivate)(self, sel);
    if (main) gg_spotlight_end_immediate_dismiss();
}

static void ggAppDelegateDismissReason(id self, SEL sel, NSInteger reason, BOOL animated, void (^completion)(void)) {
    BOOL immediate = [NSThread isMainThread] && (reason == 0x12);
    if (immediate) gg_spotlight_begin_immediate_dismiss();
    ((void (*)(id, SEL, NSInteger, BOOL, void (^)(void)))gOrigAppDelegateDismissReason)(self, sel, reason, animated, completion);
    if (immediate) gg_spotlight_end_immediate_dismiss();
}

static void ggAppDelegatePrepareForScreen(id self, SEL sel, id screen) {
    if ([NSThread isMainThread]) gg_spotlight_set_target_screen((__bridge void *)screen);
    ((void (*)(id, SEL, id))gOrigAppDelegatePrepareForScreen)(self, sel, screen);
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
            __weak id weakPanel = panel;
            dispatch_async(dispatch_get_main_queue(), ^{
                id strongPanel = weakPanel;
                if (strongPanel) gg_spotlight_on_deferred_content_invalidated((__bridge void *)strongPanel);
            });
        }
    }
}

static void ggResultsPreferredContentSizeDidChange(id self, SEL sel, id resultsVC, NSSize preferredSize, BOOL animated) {
    ((void (*)(id, SEL, id, NSSize, BOOL))gOrigResultsPreferredSize)(self, sel, resultsVC, preferredSize, animated);
    if ([NSThread isMainThread]) {
        NSWindow *panel = nil;
        if ([self isKindOfClass:[NSViewController class]]) {
            panel = ((NSViewController *)self).viewIfLoaded.window;
        }
        if (!panel && [resultsVC isKindOfClass:[NSViewController class]]) {
            panel = ((NSViewController *)resultsVC).viewIfLoaded.window;
        }
        if (panel) {
            gg_spotlight_on_content_invalidated((__bridge void *)panel);
            __weak NSWindow *weakPanel = panel;
            dispatch_async(dispatch_get_main_queue(), ^{
                NSWindow *strongPanel = weakPanel;
                if (strongPanel) gg_spotlight_on_deferred_content_invalidated((__bridge void *)strongPanel);
            });
        }
    }
}

static BOOL ggSUIAnimDisabled(id self, SEL sel) {
    (void)self; (void)sel;
    return NO;
}

static NSDirectionalEdgeInsets ggDataSourceSectionInsets(id self, SEL sel, id section, NSUInteger sectionIndex, NSInteger totalNumberOfSections, id attributes) {
    NSDirectionalEdgeInsets insets = ((NSDirectionalEdgeInsets (*)(id, SEL, id, NSUInteger, NSInteger, id))gOrigDataSourceSectionInsets)(self, sel, section, sectionIndex, totalNumberOfSections, attributes);
    if ([NSThread isMainThread] && sectionIndex == 0 && attributes != nil && gSelIsAboveFilterBar != NULL
        && [attributes respondsToSelector:gSelIsAboveFilterBar]) {
        if (gSelInPreviewPlatter != NULL && [attributes respondsToSelector:gSelInPreviewPlatter]
            && ((BOOL (*)(id, SEL))objc_msgSend)(attributes, gSelInPreviewPlatter)) {
            return insets;
        }
        BOOL isAbove = ((BOOL (*)(id, SEL))objc_msgSend)(attributes, gSelIsAboveFilterBar);
        if (isAbove) {
            insets.top = gg_spotlight_adjust_above_filter_top_inset(insets.top, insets.leading);
        }
    }
    return insets;
}

static NSColor *ggIndicatorOrigColor(id self) {
    return gOrigIndicatorColor ? ((NSColor *(*)(id, SEL))gOrigIndicatorColor)(self, @selector(color)) : nil;
}

static NSColor *ggIndicatorColor(id self, SEL sel) {
    NSColor *orig = ((NSColor *(*)(id, SEL))gOrigIndicatorColor)(self, sel);
    if ([NSThread isMainThread] && gg_spotlight_cursor_should_enable((__bridge void *)self, (__bridge void *)orig)) {
        return [NSColor whiteColor];
    }
    return orig;
}

static void ggIndicatorSetColor(id self, SEL sel, NSColor *color) {
    ((void (*)(id, SEL, NSColor *))gOrigIndicatorSetColor)(self, sel, color);
    if ([NSThread isMainThread]) {
        NSColor *orig = ggIndicatorOrigColor(self);
        gg_spotlight_cursor_sync((__bridge void *)self, (__bridge void *)orig);
    }
}

static void ggIndicatorUpdateFrame(id self, SEL sel) {
    ((void (*)(id, SEL))gOrigIndicatorUpdateFrame)(self, sel);
    if ([NSThread isMainThread]) {
        NSColor *orig = ggIndicatorOrigColor(self);
        gg_spotlight_cursor_layout((__bridge void *)self, (__bridge void *)orig);
    }
}

static void ggIndicatorDidMoveToWindow(id self, SEL sel) {
    ((void (*)(id, SEL))gOrigIndicatorDidMoveToWindow)(self, sel);
    if ([NSThread isMainThread]) {
        NSColor *orig = ggIndicatorOrigColor(self);
        gg_spotlight_cursor_sync((__bridge void *)self, (__bridge void *)orig);
    }
}

static BOOL ggInstallCursorIntelligenceHooks(const char **reasonOut) {
    Class indCls = NSClassFromString(@"NSTextInsertionIndicator");
    if (!indCls) { *reasonOut = "missing NSTextInsertionIndicator"; return NO; }
    if (class_getInstanceMethod(indCls, sel_registerName("setShowIntelligenceMode:")) != NULL) {
        *reasonOut = "native showIntelligenceMode present";
        return NO;
    }
    Class filterCls = NSClassFromString(@"CAFilter");
    SEL filterSel = sel_registerName("filterWithType:");
    if (!filterCls || ![filterCls respondsToSelector:filterSel]) {
        *reasonOut = "missing CAFilter";
        return NO;
    }
    id fBlur = ((id (*)(id, SEL, id))objc_msgSend)(filterCls, filterSel, @"gaussianBlur");
    id fPlusL = ((id (*)(id, SEL, id))objc_msgSend)(filterCls, filterSel, @"plusL");
    id fPlusLIA = ((id (*)(id, SEL, id))objc_msgSend)(filterCls, filterSel, @"plusLIgnoreAlpha");
    if (!fBlur || !fPlusL || !fPlusLIA) {
        *reasonOut = "missing QuartzCore glow filters";
        return NO;
    }
    SEL sColor = sel_registerName("color");
    SEL sSetColor = sel_registerName("setColor:");
    SEL sUpdateFrame = sel_registerName("updateIndicatorFrame");
    SEL sMoved = sel_registerName("viewDidMoveToWindow");
    Method mColor = class_getInstanceMethod(indCls, sColor);
    Method mSetColor = class_getInstanceMethod(indCls, sSetColor);
    Method mUpdateFrame = class_getInstanceMethod(indCls, sUpdateFrame);
    Method mMoved = class_getInstanceMethod(indCls, sMoved);
    const char *eColor = mColor ? method_getTypeEncoding(mColor) : NULL;
    const char *eSetColor = mSetColor ? method_getTypeEncoding(mSetColor) : NULL;
    const char *eUpdateFrame = mUpdateFrame ? method_getTypeEncoding(mUpdateFrame) : NULL;
    const char *eMoved = mMoved ? method_getTypeEncoding(mMoved) : NULL;
    if (!eColor || strcmp(eColor, "@16@0:8") != 0
        || !eSetColor || strcmp(eSetColor, "v24@0:8@16") != 0
        || !eUpdateFrame || strcmp(eUpdateFrame, "v16@0:8") != 0
        || !eMoved || strcmp(eMoved, "v16@0:8") != 0) {
        *reasonOut = "encoding mismatch";
        return NO;
    }
    gOrigIndicatorColor = ggInstallOverride(indCls, sColor, (IMP)ggIndicatorColor);
    gOrigIndicatorSetColor = ggInstallOverride(indCls, sSetColor, (IMP)ggIndicatorSetColor);
    gOrigIndicatorUpdateFrame = ggInstallOverride(indCls, sUpdateFrame, (IMP)ggIndicatorUpdateFrame);
    gOrigIndicatorDidMoveToWindow = ggInstallOverride(indCls, sMoved, (IMP)ggIndicatorDidMoveToWindow);
    *reasonOut = "ok";
    return YES;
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
        BOOL wacPaddingReady = isRealSpotlight ? gWacWindowPaddingHooked : (getenv("SPOTLIGHT_DISABLE_IN_WINDOW_PADDING") == NULL);
#else
        (void)isRealSpotlight;
        BOOL wacPaddingReady = NO;
#endif
        gg_spotlight_set_wac_padding_ready(wacPaddingReady ? 1 : 0);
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
        if (gg_spotlight_validate_window_padding()) {
            gOrigPanelSetWindowPadding = ggInstallOverride(panelCls, sel_registerName("setWindowPadding:"), (IMP)ggPanelSetWindowPadding);
            gOrigPanelAllowedPadding = ggInstallOverride(panelCls, sel_registerName("allowedPaddingForProposedPadding:"), (IMP)ggPanelAllowedPadding);
            SEL constPadSel = sel_registerName("windowPadding");
            Method constPadM = class_getClassMethod(constCls, constPadSel);
            if (constPadM && method_getTypeEncoding(constPadM)
                && strcmp(method_getTypeEncoding(constPadM), "{NSDirectionalEdgeInsets=dddd}16@0:8") == 0) {
                gOrigConstWindowPadding = ggInstallClassOverride(constCls, constPadSel, (IMP)ggConstWindowPadding);
            }
        }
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

        Class delegateCls = NSClassFromString(@"SPAppDelegate");
        if (delegateCls) {
            SEL deactSel = sel_registerName("deactivate");
            Method deactM = class_getInstanceMethod(delegateCls, deactSel);
            if (deactM && method_getTypeEncoding(deactM) && strcmp(method_getTypeEncoding(deactM), "v16@0:8") == 0) {
                gOrigAppDelegateDeactivate = ggInstallOverride(delegateCls, deactSel, (IMP)ggAppDelegateDeactivate);
            }
            SEL dismReasonSel = sel_registerName("dismissSpotlightWithReason:animated:completion:");
            Method dismReasonM = class_getInstanceMethod(delegateCls, dismReasonSel);
            if (dismReasonM && method_getTypeEncoding(dismReasonM) && strcmp(method_getTypeEncoding(dismReasonM), "v36@0:8q16c24@?28") == 0) {
                gOrigAppDelegateDismissReason = ggInstallOverride(delegateCls, dismReasonSel, (IMP)ggAppDelegateDismissReason);
            }
            SEL prepScreenSel = sel_registerName("prepareForScreen:");
            Method prepScreenM = class_getInstanceMethod(delegateCls, prepScreenSel);
            if (prepScreenM && method_getTypeEncoding(prepScreenM) && strcmp(method_getTypeEncoding(prepScreenM), "v24@0:8@16") == 0) {
                gOrigAppDelegatePrepareForScreen = ggInstallOverride(delegateCls, prepScreenSel, (IMP)ggAppDelegatePrepareForScreen);
            }
        }

        SEL invSel = sel_registerName("didInvalidateContentWithMinimumSize:preferredSize:maximumSize:useStoredSizeIfNeeded:usePreferredSize:animated:");
        Method invM = class_getInstanceMethod(wcCls, invSel);
        if (invM && method_getTypeEncoding(invM) && strcmp(method_getTypeEncoding(invM), "v76@0:8{CGSize=dd}16{CGSize=dd}32{CGSize=dd}48c64c68c72") == 0) {
            gOrigDidInvalidateContent = ggInstallOverride(wcCls, invSel, (IMP)ggDidInvalidateContent);
        }

        Class svcCls = NSClassFromString(@"_TtC17SpotlightAppMacOS20SearchViewController");
        if (svcCls) {
            SEL rvcSel = sel_registerName("resultsViewController:preferredContentSizeDidChange:animated:");
            Method rvcM = class_getInstanceMethod(svcCls, rvcSel);
            if (rvcM && method_getTypeEncoding(rvcM)
                && strcmp(method_getTypeEncoding(rvcM), "v44@0:8@16{CGSize=dd}24c40") == 0) {
                gOrigResultsPreferredSize = ggInstallOverride(svcCls, rvcSel, (IMP)ggResultsPreferredContentSizeDidChange);
            }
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

        Class dsCls = NSClassFromString(@"SearchUICollectionViewDataSource");
        Class attrCls = NSClassFromString(@"SearchUICollectionViewAttributes");
        BOOL secInsetsHooked = NO;
        const char *secInsetsReason = "missing class";
        if (dsCls && attrCls) {
            SEL insSel = sel_registerName("sectionsInsetsForSection:sectionIndex:totalNumberOfSections:attributes:");
            SEL aboveSel = sel_registerName("isAboveFilterBar");
            SEL previewSel = sel_registerName("inPreviewPlatter");
            Method insM = class_getInstanceMethod(dsCls, insSel);
            Method aboveM = class_getInstanceMethod(attrCls, aboveSel);
            Method previewM = class_getInstanceMethod(attrCls, previewSel);
            const char *insEnc = insM ? method_getTypeEncoding(insM) : NULL;
            const char *aboveEnc = aboveM ? method_getTypeEncoding(aboveM) : NULL;
            const char *previewEnc = previewM ? method_getTypeEncoding(previewM) : NULL;
            if (insEnc && strstr(insEnc, "dddd") != NULL && aboveEnc && aboveEnc[0] == 'c') {
                gSelIsAboveFilterBar = aboveSel;
                gSelInPreviewPlatter = (previewEnc && previewEnc[0] == 'c') ? previewSel : NULL;
                gOrigDataSourceSectionInsets = ggInstallOverride(dsCls, insSel, (IMP)ggDataSourceSectionInsets);
                secInsetsHooked = (gOrigDataSourceSectionInsets != NULL);
                secInsetsReason = secInsetsHooked ? "ok" : "install failed";
            } else {
                secInsetsReason = "encoding mismatch";
            }
        }
        ggSpotlightLogFeature("spotlight-searchui-insets", secInsetsHooked, secInsetsReason);

        const char *cursorIntelReason = "unknown";
        BOOL cursorIntelHooked = ggInstallCursorIntelligenceHooks(&cursorIntelReason);
        ggSpotlightLogFeature("spotlight-cursor-intelligence", cursorIntelHooked, cursorIntelReason);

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
