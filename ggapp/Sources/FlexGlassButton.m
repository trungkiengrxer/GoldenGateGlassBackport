// DesignLibrary MacGlassButton.glass GOT trampoline (zero __TEXT patches).
// 27.3 (26C5047e) MacGlassButton.body passes `_Glass.interactive(interactionState != .disabled)`.
// On 26.x, DesignLibrary calls SwiftUI._Glass.regular and _Glass.clear from MacGlassButton.glass without .interactive.
// Patching only the GOT slots with a caller-gated trampoline:
//   - enables interactive(true) for enabled MacGlassButton (.regular, .glassProminent, .clear)
//   - keeps disabled MacGlassButton (interactionState == 1) non-interactive
//   - leaves non-MacGlassButton callers (MacEngineeringSearchField, UniversalTextField) non-interactive
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#import "Checks.h"

int gg_patch_got(const char *imageSuffix, void *target, void *replacement);
void ggLog(NSString *fmt, ...);

void *gg_glass_regular_orig = NULL;
void *gg_glass_clear_orig = NULL;
const void *gg_glass_regular_ret = NULL;
const void *gg_glass_clear_ret = NULL;
size_t gg_glass_state_meta_off = 0;

extern void gg_glass_regular(void);
extern void gg_glass_clear(void);

#if defined(__x86_64__)
__asm__(
    ".text\n"
    ".globl _gg_glass_regular\n"
    ".p2align 4, 0x90\n"
    "_gg_glass_regular:\n"
    "  movq (%rsp), %rcx\n"
    "  cmpq _gg_glass_regular_ret(%rip), %rcx\n"
    "  jne L_gg_glass_regular_orig\n"
    "  movq _gg_glass_state_meta_off(%rip), %rcx\n"
    "  movslq (%r15,%rcx), %rcx\n"
    "  cmpb $1, (%r13,%rcx)\n"
    "  je L_gg_glass_regular_orig\n"
    "  jmp _gg_glass_regular_interactive\n"
    "L_gg_glass_regular_orig:\n"
    "  jmpq *_gg_glass_regular_orig(%rip)\n"
    "\n"
    ".globl _gg_glass_clear\n"
    ".p2align 4, 0x90\n"
    "_gg_glass_clear:\n"
    "  movq (%rsp), %rcx\n"
    "  cmpq _gg_glass_clear_ret(%rip), %rcx\n"
    "  jne L_gg_glass_clear_orig\n"
    "  movq _gg_glass_state_meta_off(%rip), %rcx\n"
    "  movslq (%r15,%rcx), %rcx\n"
    "  cmpb $1, (%r13,%rcx)\n"
    "  je L_gg_glass_clear_orig\n"
    "  pushq %rbp\n"
    "  movq %rsp, %rbp\n"
    "  pushq %rbx\n"
    "  subq $72, %rsp\n"
    "  movq %rax, %rbx\n"
    "  movq %rsp, %rax\n"
    "  callq *_gg_glass_clear_orig(%rip)\n"
    "  movq %rbx, %rax\n"
    "  movq %rsp, %rdi\n"
    "  callq _gg_glass_consume_interactive\n"
    "  addq $72, %rsp\n"
    "  popq %rbx\n"
    "  popq %rbp\n"
    "  retq\n"
    "L_gg_glass_clear_orig:\n"
    "  jmpq *_gg_glass_clear_orig(%rip)\n"
);
#else
void gg_glass_regular(void) {}
void gg_glass_clear(void) {}
#endif

static const struct mach_header_64 *findDesignLibrary(void) {
    static const char suffix[] = "/DesignLibrary";
    const size_t suffixLen = sizeof(suffix) - 1;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        size_t len = strlen(name);
        if (len >= suffixLen && strcmp(name + len - suffixLen, suffix) == 0)
            return (const struct mach_header_64 *)_dyld_get_image_header(i);
    }
    return NULL;
}

static BOOL inBounds(const uint8_t *p, size_t n, const uint8_t *base, size_t size) {
    if (!p || !base || p < base) return NO;
    size_t off = (size_t)(p - base);
    return off <= size && n <= size - off;
}

static const char *boundedCString(const uint8_t *p, const uint8_t *base, size_t size) {
    if (!inBounds(p, 1, base, size)) return NULL;
    size_t maxLen = size - (size_t)(p - base);
    const void *nul = memchr(p, '\0', maxLen);
    return nul ? (const char *)p : NULL;
}

static const uint8_t *findUniqueBytes(const uint8_t *hay, size_t hayLen, const uint8_t *needle, size_t needleLen) {
    if (!hay || !needle || needleLen == 0 || hayLen < needleLen) return NULL;
    const uint8_t *found = NULL;
    size_t i = 0;
    while (i + needleLen <= hayLen) {
        const uint8_t *p = memchr(hay + i, needle[0], hayLen - needleLen - i + 1);
        if (!p) break;
        if (memcmp(p, needle, needleLen) == 0) {
            if (found) return NULL;
            found = p;
        }
        i = (size_t)(p - hay) + 1;
    }
    return found;
}

static BOOL validateSwiftMetadata(const struct mach_header_64 *mh, size_t *outStateMetaOff, size_t *outVariantMetaOff) {
    unsigned long textSegSize = 0, typesSize = 0;
    const uint8_t *textSeg = getsegmentdata(mh, "__TEXT", &textSegSize);
    const uint8_t *types = getsectiondata(mh, "__TEXT", "__swift5_types", &typesSize);
    if (!textSeg || !types || typesSize < 4) return NO;

    int buttonHits = 0, stateEnumHits = 0;
    size_t stateMetaOff = 0, variantMetaOff = 0;

    for (size_t pos = 0; pos + 4 <= typesSize; pos += 4) {
        int32_t rel = 0;
        memcpy(&rel, types + pos, 4);
        const uint8_t *desc = types + pos + rel;
        if (!inBounds(desc, 28, textSeg, textSegSize)) continue;

        uint32_t flags = 0;
        memcpy(&flags, desc, 4);
        uint32_t kind = flags & 0x1fu;
        if (kind != 17 && kind != 18) continue;

        int32_t nameRel = 0, fieldsRel = 0;
        memcpy(&nameRel, desc + 8, 4);
        memcpy(&fieldsRel, desc + 16, 4);
        if (fieldsRel == 0) continue;

        const char *name = boundedCString(desc + 8 + nameRel, textSeg, textSegSize);
        if (!name) continue;
        BOOL isButton = (kind == 17 && strcmp(name, "MacGlassButton") == 0);
        BOOL isState = (kind == 18 && strcmp(name, "InteractionState") == 0);
        if (!isButton && !isState) continue;

        const uint8_t *fd = desc + 16 + fieldsRel;
        if (!inBounds(fd, 16, textSeg, textSegSize)) return NO;
        uint16_t recSize = 0;
        uint32_t fdCount = 0;
        memcpy(&recSize, fd + 10, 2);
        memcpy(&fdCount, fd + 12, 4);
        if (recSize < 12 || fdCount > 1024 || !inBounds(fd + 16, (size_t)fdCount * recSize, textSeg, textSegSize)) return NO;

        if (isButton) {
            uint32_t structFields = 0, offVecOff = 0;
            memcpy(&structFields, desc + 20, 4);
            memcpy(&offVecOff, desc + 24, 4);
            if (structFields != fdCount) return NO;
            int stateIdx = -1, variantIdx = -1;
            for (uint32_t i = 0; i < fdCount; i++) {
                const uint8_t *rec = fd + 16 + (size_t)i * recSize;
                int32_t fnameRel = 0;
                memcpy(&fnameRel, rec + 8, 4);
                const char *fname = boundedCString(rec + 8 + fnameRel, textSeg, textSegSize);
                if (!fname) return NO;
                if (strcmp(fname, "interactionState") == 0) stateIdx = (int)i;
                else if (strcmp(fname, "variant") == 0) variantIdx = (int)i;
            }
            if (stateIdx < 0 || variantIdx < 0) return NO;
            stateMetaOff = (size_t)offVecOff * sizeof(void *) + (size_t)stateIdx * sizeof(uint32_t);
            variantMetaOff = (size_t)offVecOff * sizeof(void *) + (size_t)variantIdx * sizeof(uint32_t);
            buttonHits++;
        } else {
            if (fdCount < 2) return NO;
            const uint8_t *rec = fd + 16 + (size_t)1 * recSize;
            int32_t cnameRel = 0;
            memcpy(&cnameRel, rec + 8, 4);
            const char *cname = boundedCString(rec + 8 + cnameRel, textSeg, textSegSize);
            if (!cname || strcmp(cname, "disabled") != 0) return NO;
            stateEnumHits++;
        }
    }

    if (buttonHits != 1 || stateEnumHits != 1) return NO;
    *outStateMetaOff = stateMetaOff;
    *outVariantMetaOff = variantMetaOff;
    return YES;
}

static BOOL verifyCallToGOT(const uint8_t *callSite, const uint8_t *stubs, size_t stubsSize, void *expectedTarget) {
    if (callSite[0] != 0xe8) return NO;
    int32_t rel = 0;
    memcpy(&rel, callSite + 1, 4);
    const uint8_t *stub = callSite + 5 + rel;
    if (!inBounds(stub, 6, stubs, stubsSize) || stub[0] != 0xff || stub[1] != 0x25) return NO;
    int32_t gotRel = 0;
    memcpy(&gotRel, stub + 2, 4);
    void *const *slot = (void *const *)(stub + 6 + gotRel);
    return *slot == expectedTarget;
}

enum {
    GGGlassStackBufSize = 72,
    GGGlassStackBufAlign = 16,
};

bool gg_flex_glass_button_install(size_t glassSize, size_t glassAlignment) {
    static bool installed;
    if (installed) return true;

    const char *feature = "flexGlassButton";
    if (glassSize == 0 || glassSize > GGGlassStackBufSize
        || glassAlignment == 0 || glassAlignment > GGGlassStackBufAlign
        || (glassAlignment & (glassAlignment - 1)) != 0) {
        gg_feature_log(feature, NO, "_Glass stack buffer size/alignment exceeded");
        return false;
    }
    if (!ggCheckSPI(feature, "_GlassV7regular")
        || !ggCheckSPI(feature, "_GlassV11interactive")
        || !ggCheckSymbol(feature, "$s7SwiftUI6_GlassV5clearACvgZ")) {
        return false;
    }

    void *origRegular = dlsym(RTLD_DEFAULT, "$s7SwiftUI6_GlassV7regularACvgZ");
    void *origClear = dlsym(RTLD_DEFAULT, "$s7SwiftUI6_GlassV5clearACvgZ");
    if (!origRegular || !origClear) {
        gg_feature_log(feature, NO, "missing _Glass getter symbol");
        return false;
    }

    const struct mach_header_64 *mh = findDesignLibrary();
    if (!mh) {
        gg_feature_log(feature, NO, "DesignLibrary image not loaded");
        return false;
    }

    size_t stateMetaOff = 0, variantMetaOff = 0;
    if (!validateSwiftMetadata(mh, &stateMetaOff, &variantMetaOff)
        || stateMetaOff != 0x30 || variantMetaOff != 0x38) {
        gg_feature_log(feature, NO, "MacGlassButton Swift field metadata mismatch");
        return false;
    }

    unsigned long textSize = 0, stubsSize = 0;
    const uint8_t *text = getsectiondata(mh, "__TEXT", "__text", &textSize);
    const uint8_t *stubs = getsectiondata(mh, "__TEXT", "__stubs", &stubsSize);
    if (!text || !stubs) {
        gg_feature_log(feature, NO, "DesignLibrary __text/__stubs unavailable");
        return false;
    }

    // MacGlassButton.glass variant switch: movslq 0x38(%r15), %rax; movzbl (%r13,%rax), %eax;
    // testl %eax,%eax; je +0x10; cmpl $1,%eax; jne +0x16; movq -0x38(%rbp), %rax
    static const uint8_t kVariantSig[23] = {
        0x49, 0x63, 0x47, 0x38, 0x41, 0x0f, 0xb6, 0x44, 0x05, 0x00, 0x85, 0xc0,
        0x74, 0x10, 0x83, 0xf8, 0x01, 0x75, 0x16, 0x48, 0x8b, 0x45, 0xc8
    };
    // MacGlassButton interactionState != .disabled: movslq 0x30(%rbx), %rax; cmpb $1, (%r13,%rax); setne %al
    static const uint8_t kStateSig[13] = {
        0x48, 0x63, 0x43, 0x30, 0x41, 0x80, 0x7c, 0x05, 0x00, 0x01, 0x0f, 0x95, 0xc0
    };
    static const uint8_t kRegularMov[4] = {0x48, 0x8b, 0x45, 0xc8};

    const uint8_t *variantHit = findUniqueBytes(text, textSize, kVariantSig, sizeof(kVariantSig));
    const uint8_t *stateHit = findUniqueBytes(text, textSize, kStateSig, sizeof(kStateSig));
    if (!variantHit || !stateHit) {
        gg_feature_log(feature, NO, "MacGlassButton signature mismatch");
        return false;
    }
    if (!inBounds(variantHit, 0x27, text, textSize)
        || variantHit[0x1c] != 0xeb
        || memcmp(variantHit + 0x1e, kRegularMov, sizeof(kRegularMov)) != 0
        || !verifyCallToGOT(variantHit + 0x17, stubs, stubsSize, origClear)
        || !verifyCallToGOT(variantHit + 0x22, stubs, stubsSize, origRegular)) {
        gg_feature_log(feature, NO, "MacGlassButton call/GOT layout mismatch");
        return false;
    }

    gg_glass_regular_orig = origRegular;
    gg_glass_clear_orig = origClear;
    gg_glass_regular_ret = variantHit + 0x27;
    gg_glass_clear_ret = variantHit + 0x1c;
    gg_glass_state_meta_off = stateMetaOff;
    atomic_thread_fence(memory_order_release);

    int nReg = gg_patch_got("/DesignLibrary", origRegular, (void *)gg_glass_regular);
    if (nReg != 1) {
        if (nReg > 0) gg_patch_got("/DesignLibrary", (void *)gg_glass_regular, origRegular);
        gg_feature_log(feature, NO, "failed to patch _Glass.regular GOT slot");
        return false;
    }
    int nClr = gg_patch_got("/DesignLibrary", origClear, (void *)gg_glass_clear);
    if (nClr != 1) {
        gg_patch_got("/DesignLibrary", (void *)gg_glass_regular, origRegular);
        if (nClr > 0) gg_patch_got("/DesignLibrary", (void *)gg_glass_clear, origClear);
        gg_feature_log(feature, NO, "failed to patch _Glass.clear GOT slot");
        return false;
    }

    installed = true;
    ggLog(@"flex: patched DesignLibrary GOT slots for _Glass.regular (%d) and _Glass.clear (%d)", nReg, nClr);
    gg_feature_log(feature, YES, "checks passed");
    return true;
}
