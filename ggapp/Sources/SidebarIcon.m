// 27 style SwiftUI sidebar icons: makes the guarded Solarium closure of SwiftUI.SidebarRow_Mac
// returns Color.primary into the result slot at %rax) jump to gg_sidebar_icon_thunk, which calls gg_sidebar_icon_color()
// (SidebarIcon.swift, color per 27 SidebarRow_Mac.calistogaIconStyle). The call operand is relocation-masked.
// The machine runs with amfi_get_out_of_my_way, so shared cache code pages are writable via VM_PROT_COPY (a private
// copy for the process).
#import <Foundation/Foundation.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <string.h>
#include <dlfcn.h>
#include <libkern/OSCacheControl.h>
#import "Checks.h"

void ggLog(NSString *fmt, ...);

// %rax: result slot (Color, 8 bytes), %rsi: SidebarRow_Mac (unused). The returned Color is already +1 like Color.primary.getter.
__asm__(
    ".text\n"
    ".globl _gg_sidebar_icon_thunk\n"
    "_gg_sidebar_icon_thunk:\n"
    "    pushq %rbp\n"
    "    movq %rsp, %rbp\n"
    "    pushq %rbx\n"
    "    pushq %r12\n"
    "    movq %rax, %rbx\n"
    "    callq _gg_sidebar_icon_color\n"
    "    movq %rax, (%rbx)\n"
    "    popq %r12\n"
    "    popq %rbx\n"
    "    popq %rbp\n"
    "    retq\n");
void gg_sidebar_icon_thunk(void);

// app.tsv A01, rows 28/217/342/437/532/627/722/817/912/1007: release + 0x620 on all 10 builds.
// Bytes 24-27 are the call rel32 operand, different on 26.5.x. Opcode E8 at index 23 is checked.
static const uint8_t kExpect[24] = {0x55, 0x48, 0x89, 0xe5, 0x53, 0x48, 0x83, 0xec, 0x18, 0x48, 0x89, 0xc3, 0x48, 0x8b,
                                    0x7e, 0x40, 0x8b, 0x76, 0x48, 0x48, 0x8d, 0x45, 0xe8, 0xe8};

BOOL gg_sidebar_icon_check(void) {
    // app.tsv A10/A11 full protocol rows 117/119; A24 VWT row 55.
    static const uint32_t serial[] = {0x11, 1}, color[] = {0, 0, 0x13, 0x11, 0x11, 0x11, 0x13, 0x13, 0x13, 0x11};
    BOOL checked = ggCheckSPI("sidebarIcon", "ColorProvider") && ggCheckSPI("sidebarIcon", "Serializable")
        && ggCheckSPI("sidebarIcon", "ProviderTag") && ggCheckSPI("sidebarIcon", "5ColorV8provider")
        && ggCheckSPI("sidebarIcon", "appearsActive") && ggCheckSPI("sidebarIcon", "backgroundProminence")
        && ggCheckVWT("sidebarIcon", "$s7SwiftUI5ColorVAAE11ProviderTagOMa", 8, 8)
        && ggCheckProtocol("sidebarIcon", "$s7SwiftUI12SerializableMp", 0, 2, serial)
        && ggCheckProtocol("sidebarIcon", "$s7SwiftUI13ColorProviderMp", 2, 10, color)
        && ggCheckRequirement("sidebarIcon", "$s7SwiftUI13ColorProviderMp", "$s7SwiftUI13ColorProviderP3tagAA0C0VAAE0D3TagOvgTq", 2);
    if (!checked) return NO;
    const char *serialRequirements[] = {"$s7SwiftUI12SerializableP9serialize2toys7Encoder_p_tKFTq",
        "$s7SwiftUI12SerializableP11deserialize4fromxs7Decoder_p_tKFZTq"};
    const char *colorRequirements[] = {"$s7SwiftUI13ColorProviderPSHTb", "$s7SwiftUI13ColorProviderPAA12SerializableTb",
        "$s7SwiftUI13ColorProviderP3tagAA0C0VAAE0D3TagOvgTq", "$s7SwiftUI13ColorProviderP7resolve2inAA0C0V8ResolvedVAA17EnvironmentValuesV_tFTq",
        "$s7SwiftUI13ColorProviderP10resolveHDR2inAA0C0VAAE08ResolvedF0VAA17EnvironmentValuesV_tFTq",
        "$s7SwiftUI13ColorProviderP5apply5color2toyAA0C0V_AA012_ShapeStyle_H0VztFTq", "$s7SwiftUI13ColorProviderP06staticC0So10CGColorRefaSgvgTq",
        "$s7SwiftUI13ColorProviderP03kitC0yXlSgvgTq", "$s7SwiftUI13ColorProviderP16colorDescriptionSSvgTq",
        "$s7SwiftUI13ColorProviderP7opacity2at11environmentSfSi_AA17EnvironmentValuesVtFTq"};
    for (uint32_t i = 0; i < 2; i++)
        if (!ggCheckRequirement("sidebarIcon", "$s7SwiftUI12SerializableMp", serialRequirements[i], i)) return NO;
    for (uint32_t i = 0; i < 10; i++)
        if (!ggCheckRequirement("sidebarIcon", "$s7SwiftUI13ColorProviderMp", colorRequirements[i], i)) return NO;
    return YES;
}

/// Writes `patch` over the code at p (private copy page). Returns 1 when written correctly.
static int writeCode(uint8_t *p, const uint8_t *patch, size_t n) {
    mach_vm_address_t page = (mach_vm_address_t)p & ~(mach_vm_address_t)(vm_page_size - 1);
    mach_vm_size_t len = ((mach_vm_address_t)p + n > page + vm_page_size) ? 2 * vm_page_size : vm_page_size;
    kern_return_t kr = mach_vm_protect(mach_task_self(), page, len, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) { ggLog(@"code patch: mach_vm_protect error %d", kr); return 0; }
    memcpy(p, patch, n);
    mach_vm_protect(mach_task_self(), page, len, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(p, n);
    return memcmp(p, patch, n) == 0;
}

/// Patches the closure in the SwiftUI image (slide). Returns 1 when patched, 0 on mismatch or error (SwiftUI left untouched).
static int patchSwiftUI(const struct mach_header *mh) {
    if (!gg_sidebar_icon_check()) return 0;
    void *anchor = dlsym(RTLD_DEFAULT, "$s7SwiftUI15SensoryFeedbackV7releaseyA2C07ReleaseD0VFZ");
    Dl_info info = {0}; unsigned long size = 0;
    uint8_t *text = getsegmentdata((const struct mach_header_64 *)mh, "__TEXT", &size);
    uintptr_t base = (uintptr_t)text, a = (uintptr_t)anchor;
    if (!anchor || !dladdr(anchor, &info) || info.dli_fbase != mh || !text || size < 0x620 + 28
        || a < base || a - base > size - 0x620 - 28) {
        gg_feature_log("sidebarIcon", NO, "SensoryFeedback.release anchor/TEXT bounds"); return 0;
    }
    uint8_t *p = (uint8_t *)(a + 0x620);
    if (memcmp(p, kExpect, sizeof kExpect) != 0) {
        gg_feature_log("sidebarIcon", NO, "A01 masked byte guard mismatch"); return 0;
    }
    uint8_t patch[13] = {0x49, 0xbb, 0, 0, 0, 0, 0, 0, 0, 0, 0x41, 0xff, 0xe3};   // movabsq $thunk, %r11; jmpq *%r11
    uint64_t t = (uint64_t)&gg_sidebar_icon_thunk;
    memcpy(patch + 2, &t, 8);
    int ok = writeCode(p, patch, sizeof patch);
    ggLog(@"sidebar SwiftUI: 27 style icons %d", ok);
    gg_feature_log("sidebarIcon", ok, "A01 code write failed");
    return ok;
}

// Glass search without a pocket, like 27: the old background requires environment bit 1 AND a pocket.
// Replace the six-byte conditional jump after the pocket test with a NOP; the glass branch never reads the pocket again.
// app.tsv A02 rows 29/297/343/438/533/628/723/818/913/1008: own TEXT + 0x84678, exact 19 bytes.
static const uint8_t kPocketExpect[19] = {0x48, 0x89, 0xdf, 0x4d, 0x89, 0xfd, 0xe8, 0x4a, 0xdf, 0xff, 0xff, 0xa8, 0x01,
                                          0x0f, 0x84, 0x82, 0x00, 0x00, 0x00};

static void onDesignLibrary(const struct mach_header *mh, intptr_t slide) {
    static int done;
    Dl_info di;
    if (done || !dladdr(mh, &di) || !di.dli_fname || !strstr(di.dli_fname, "/DesignLibrary.framework/Versions/A/DesignLibrary")) return;
    done = 1;
    unsigned long size = 0;
    uint8_t *text = getsegmentdata((const struct mach_header_64 *)mh, "__TEXT", &size);
    if (!text || size < 0x84678 + 6) { gg_feature_log("searchField", NO, "A02 TEXT bounds"); return; }
    uint8_t *p = text + 0x84678;
    if (memcmp(p - 13, kPocketExpect, sizeof kPocketExpect) != 0) {
        gg_feature_log("searchField", NO, "A02 19-byte guard mismatch"); return;
    }
    extern BOOL gg_search_bounds_check(void);
    if (!gg_search_bounds_check()) return;
    static const uint8_t nop6[6] = {0x66, 0x0f, 0x1f, 0x44, 0x00, 0x00};
    int ok = writeCode(p, nop6, sizeof nop6);
    ggLog(@"search field: glass without pocket like 27 %d", ok);
    if (ok) { extern BOOL gg_search_bounds_install(void); ok = gg_search_bounds_install(); }
    gg_feature_log("searchField", ok, "search field installation failed");
}

/// Patches DesignLibrary if already loaded, or when it loads later.
void gg_search_glass_install(void) {
    static int registered;
    if (!registered) { registered = 1; _dyld_register_func_for_add_image(onDesignLibrary); }
}

static void onImage(const struct mach_header *mh, intptr_t slide) {
    static int done;
    Dl_info di;
    if (done || !dladdr(mh, &di) || !di.dli_fname || !strstr(di.dli_fname, "/SwiftUI.framework/Versions/A/SwiftUI")) return;
    done = 1;
    patchSwiftUI(mh);
}

/// Patches when SwiftUI is already loaded, or as soon as it loads later (AppKit apps that load SwiftUI late).
void gg_sidebar_swiftui_install(void) {
    static int registered;
    if (!registered) { registered = 1; _dyld_register_func_for_add_image(onImage); }
}
