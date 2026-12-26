// ControlCenter 25F71-25G450 (macOS 26.5-26.7.5), Intel only. Verified patch regions and layouts.
// Backport request coordination, not the 27 view ABI.
#include <stdint.h>
#include <stdbool.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <string.h>
#include <stdio.h>
#include <uuid/uuid.h>

extern bool gg_bento_window_visible(void *);
extern void gg_bento_window_detach(void *);
extern void gg_bento_begin(void *, void *);
extern void *gg_bento_wrap_appearance(void *, void *);
extern void gg_bento_release_appearance(void *);
static void (*volatile appearanceQueue)(void), (*volatile appearanceBody)(void);
static uintptr_t bentoClass, solariumClass, requestReturn;
static void (*volatile cleanupBody)(void);
static void (*volatile endModalSession)(void);
static void (*volatile presentBody)(void), (*volatile closeBody)(void);
static void (*volatile deadlineBody)(void);
__attribute__((used)) static const double nativeDelay = 0.1;

static bool isBento(const uintptr_t *module) {
    return module && (*module == bentoClass || *module == solariumClass);
}

// 27.3 ModuleMenuExtrasPopupController: finish an existing fade when a new
// request replaces it. An ordinary close retains the native animation policy.
// Returning -1 leaves an already-dismissed session or in-flight fade alone.
__attribute__((used,noinline)) static int closePolicy(const uintptr_t *menu, int animated, uintptr_t caller) {
    if (!isBento((const void *)menu[9])) return animated;
    if (!menu[8]) return -1;
    const uint8_t *fade = (const void *)menu[2];
    bool fading = fade && (fade[0x38] & 1);
    if (caller == requestReturn) animated = !fading;
    else if ((animated & 1) && fading) return -1;
    return (animated & 1) && gg_bento_window_visible((void *)menu[11]);
}

__attribute__((naked,noinline)) static void present(uintptr_t *module, uintptr_t position,
    uintptr_t item, uintptr_t *menu, uintptr_t *fade, int flag, uintptr_t session) {
    // All three native callers borrow their arguments. Abort before allocation
    // when the asynchronous presentation belongs to a cancelled/fading session.
    __asm__("movq (%rdi), %rax; cmpq _bentoClass(%rip), %rax; je 1f\n"
            "cmpq _solariumClass(%rip), %rax; jne 2f\n"
            "1: cmpq $0, 0x40(%rcx); je 3f; cmpq $0, 0x50(%rcx); je 3f\n"
            "movq 0x10(%rcx), %rax; testb $1, 0x38(%rax); jne 3f\n"
            "pushq %rax; pushq %rdi; pushq %rsi; pushq %rdx; pushq %rcx; pushq %r8; pushq %r9\n"
            "movq %rcx, %rsi; callq _gg_bento_begin\n"
            "popq %r9; popq %r8; popq %rcx; popq %rdx; popq %rsi; popq %rdi; popq %rax\n"
            "2: pushq %rbp; movq %rsp, %rbp; pushq %r15; pushq %r14; pushq %r13; pushq %r12; pushq %rbx\n"
            "jmpq *_presentBody(%rip)\n"
            "3: retq");
}

__attribute__((swiftcall,naked,noinline)) static void closeMenu(int animated,
    __attribute__((swift_context)) uintptr_t *menu) {
    // Preserve swiftself (r13), pass the original caller before replaying the
    // complete native prologue, and leave native cleanup/completion ownership intact.
    __asm__("pushq %rdi; movq %rdi, %rsi; movq %r13, %rdi; movq 8(%rsp), %rdx\n"
            "callq _closePolicy; popq %rdi; cmpl $-1, %eax; je 1f; movl %eax, %edi\n"
            "pushq %rbp; movq %rsp, %rbp; pushq %r14; pushq %r13; pushq %rbx; pushq %rax\n"
            "movq %r13, %r14; movl %edi, %ebx; jmpq *_closeBody(%rip)\n"
            "1: retq");
}

// Keep 26's conditional asynchronous presentation and its native capture/
// ownership intact. Only remove Bento's 100 ms deadline offset. Bypassing the
// whole branch also bypasses the queue boundary and constructs a hosting graph
// reentrantly inside SwiftUI gesture dispatch. Sibling menus retain 100 ms.
__attribute__((naked,noinline)) static void presentationDeadline(void) {
    __asm__("pushq %rax; movq -0x48(%rbp), %rax; movq 0x10(%rax), %rax\n"
            "testq %rax, %rax; je 2f; movq (%rax), %rax\n"
            "cmpq _bentoClass(%rip), %rax; je 1f; cmpq _solariumClass(%rip), %rax; je 1f\n"
            "2: movsd _nativeDelay(%rip), %xmm0; jmp 3f\n"
            "1: xorpd %xmm0, %xmm0\n"
            "3: movq -0x110(%rbp), %r14; popq %rax; jmpq *_deadlineBody(%rip)");
}

__attribute__((used,noinline)) static void cleanupContent(const uintptr_t *menu) {
    if (isBento((const void *)menu[9])) gg_bento_window_detach((void *)menu[11]);
}

// Native fade completion has already run. Like 27's ModuleWindow.close, retire
// the hosting graph before closing the window, not at its later release. Native
// cleanup then drops the visibility assertion, whose deinit publishes hidden.
__attribute__((naked,noinline)) static void cleanupWindow(void) {
    __asm__("movq %rbx, %rdi; callq _cleanupContent\n"
            "movq -0x30(%rbp), %r13; callq *_endModalSession(%rip)\n"
            "movq 0x40(%rbx), %rdi; jmpq *_cleanupBody(%rip)");
}

// Keep the original Dispatch queue, group, QoS, flags and asynchronous boundary.
// Only the callback gains its producer menu's weak lifetime, captured NOW rather
// than looked up when it runs (the coordinator may already belong to a new menu).
__attribute__((naked,noinline)) static void enqueueAppearance(void) {
    __asm__("pushq %rdi; pushq %rsi; pushq %rdx; subq $8, %rsp\n"
            "movq -0x30(%rbp), %rdi; movq %rcx, %rsi; callq _gg_bento_wrap_appearance\n"
            "movq %rax, (%rsp); movq %rax, %rcx\n"
            "movq 24(%rsp), %rdi; movq 16(%rsp), %rsi; movq 8(%rsp), %rdx\n"
            "callq *_appearanceQueue(%rip)\n"
            "movq (%rsp), %rdi; callq _gg_bento_release_appearance; addq $32, %rsp\n"
            "movq -0x30(%rbp), %r13; movq %r15, %rdi; jmpq *_appearanceBody(%rip)");
}

typedef struct {
    uint32_t appearanceSite, cleanupSite, presentSite, closeSite;
    uint32_t delaySite, deadlineSite, replaceCallerSite, fadeStateSite;
    uint32_t expandAnimSite, easeInOutStub;
    uint32_t bentoClass, solariumClass, endModalSession, appearanceQueue;
    uint8_t appearanceEntry[12];
    uint8_t cleanupEntry[13];
    uint8_t deadlineEntry[15];
    uint8_t replaceCallerEntry[8];
    uint8_t expandAnimEntry[5];
} GGBentoLayout;

typedef struct {
    uint8_t uuid[16];
    const GGBentoLayout *layout;
} GGBentoProfile;

static const uint8_t presentEntry[] = {0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x53};
static const uint8_t closeEntry[] = {0x55,0x48,0x89,0xe5,0x41,0x56,0x41,0x55,0x53,0x50,0x4d,0x89,0xee,0x89,0xfb};
static const uint8_t delayEntry[] = {0x80,0x7d,0xd4,0x00,0x4c,0x8b,0x75,0x88,0x0f,0x84,0xe2,0x01,0x00,0x00};
static const uint8_t fadeStateEntry[] = {0x41,0xc6,0x45,0x38,0x01};

// macOS 26.5-26.5.2 (25F71, 25F80, 25F84).
static const GGBentoLayout layout265 = {
    .appearanceSite = 0x26f5a4, .cleanupSite = 0x144c99, .presentSite = 0x1445c9, .closeSite = 0x14580e,
    .delaySite = 0x39aeac, .deadlineSite = 0x39aedf, .replaceCallerSite = 0x39ad2f, .fadeStateSite = 0x241f7c,
    .expandAnimSite = 0x26de3c, .easeInOutStub = 0x5bace4,
    .bentoClass = 0x7c68c8, .solariumClass = 0x7b1250, .endModalSession = 0x9b254, .appearanceQueue = 0x5bb3c8,
    .appearanceEntry = {0xe8,0x1f,0xbe,0x34,0x00,0x4c,0x8b,0x6d,0xd0,0x4c,0x89,0xff},
    .cleanupEntry = {0x4c,0x8b,0x6d,0xd0,0xe8,0xb2,0x65,0xf5,0xff,0x48,0x8b,0x7b,0x40},
    .deadlineEntry = {0xf2,0x0f,0x10,0x05,0xd1,0x59,0x22,0x00,0x4c,0x8b,0xb5,0xf0,0xfe,0xff,0xff},
    .replaceCallerEntry = {0x4d,0x89,0xfd,0xe8,0xd7,0xaa,0xda,0xff},
    .expandAnimEntry = {0xe8,0x8b,0xce,0x34,0x00},
};

// macOS 26.6-26.7.5 (25G72, 25G76, 25G83, 25G229, 25G241, 25G332, 25G342, 25G429, 25G450).
static const GGBentoLayout layout266 = {
    .appearanceSite = 0x26f584, .cleanupSite = 0x144c79, .presentSite = 0x1445a9, .closeSite = 0x1457ee,
    .delaySite = 0x39ae6c, .deadlineSite = 0x39ae9f, .replaceCallerSite = 0x39acef, .fadeStateSite = 0x241f5c,
    .expandAnimSite = 0x26de1c, .easeInOutStub = 0x5bab54,
    .bentoClass = 0x7c68b8, .solariumClass = 0x7b1240, .endModalSession = 0x9b254, .appearanceQueue = 0x5bb238,
    .appearanceEntry = {0xe8,0xaf,0xbc,0x34,0x00,0x4c,0x8b,0x6d,0xd0,0x4c,0x89,0xff},
    .cleanupEntry = {0x4c,0x8b,0x6d,0xd0,0xe8,0xd2,0x65,0xf5,0xff,0x48,0x8b,0x7b,0x40},
    .deadlineEntry = {0xf2,0x0f,0x10,0x05,0x71,0x58,0x22,0x00,0x4c,0x8b,0xb5,0xf0,0xfe,0xff,0xff},
    .replaceCallerEntry = {0x4d,0x89,0xfd,0xe8,0xf7,0xaa,0xda,0xff},
    .expandAnimEntry = {0xe8,0x1b,0xcd,0x34,0x00},
};

// Deduplicated x86_64 LC_UUID profiles covering all 12 verified ControlCenter builds.
static const GGBentoProfile profiles[] = {
    // 25F71, 25F80, 25F84 (48BFAEA3-5117-38BF-A1E1-CAD309608034)
    {{0x48,0xbf,0xae,0xa3,0x51,0x17,0x38,0xbf,0xa1,0xe1,0xca,0xd3,0x09,0x60,0x80,0x34}, &layout265},
    // 25G72, 25G76 (1A9E8863-4F43-373C-9B31-3387D106F3EF)
    {{0x1a,0x9e,0x88,0x63,0x4f,0x43,0x37,0x3c,0x9b,0x31,0x33,0x87,0xd1,0x06,0xf3,0xef}, &layout266},
    // 25G83 (3111DA9B-A125-3782-AFAB-08982008FFA0)
    {{0x31,0x11,0xda,0x9b,0xa1,0x25,0x37,0x82,0xaf,0xab,0x08,0x98,0x20,0x08,0xff,0xa0}, &layout266},
    // 25G229, 25G241 (77C442BB-69DD-3C2D-B76F-DBF475AF4320)
    {{0x77,0xc4,0x42,0xbb,0x69,0xdd,0x3c,0x2d,0xb7,0x6f,0xdb,0xf4,0x75,0xaf,0x43,0x20}, &layout266},
    // 25G332, 25G342 (755D00D7-E286-327B-B2C8-8F0BBBB7CE3D)
    {{0x75,0x5d,0x00,0xd7,0xe2,0x86,0x32,0x7b,0xb2,0xc8,0x8f,0x0b,0xbb,0xb7,0xce,0x3d}, &layout266},
    // 25G429, 25G450 (697711D3-DE9D-33F6-8D7A-830062D3D792)
    {{0x69,0x77,0x11,0xd3,0xde,0x9d,0x33,0xf6,0x8d,0x7a,0x83,0x00,0x62,0xd3,0xd7,0x92}, &layout266},
};
static char detail[192];

static const char *machFailure(const char *step, kern_return_t kr) {
    snprintf(detail, sizeof detail, "%s failed: kr=%d (0x%08x), %s", step, kr, (unsigned)kr, mach_error_string(kr));
    return detail;
}

static const char *imageMatch(const struct mach_header_64 *h, const GGBentoLayout **matched) {
    if (!h) return "missing main image header";
    if (h->magic != MH_MAGIC_64) return "invalid Mach-O header";
    if (h->cputype != CPU_TYPE_X86_64) return "unsupported ControlCenter architecture";
    if (h->filetype != MH_EXECUTE) return "main image is not an executable";
    const struct load_command *cmd = (const void *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++) {
        if (cmd->cmd == LC_UUID) {
            const uint8_t *base = (const void *)h;
            const uint8_t *actual = ((const struct uuid_command *)cmd)->uuid;
            const GGBentoLayout *layout = NULL;
            for (size_t p = 0; p < sizeof profiles / sizeof profiles[0]; ++p) {
                if (memcmp(actual, profiles[p].uuid, sizeof profiles[p].uuid) == 0) {
                    layout = profiles[p].layout;
                    break;
                }
            }
            if (!layout) {
                uuid_string_t value;
                uuid_unparse_upper(actual, value);
                snprintf(detail, sizeof detail, "ControlCenter UUID mismatch: %s", value);
                return detail;
            }
            if (memcmp(base + layout->appearanceSite, layout->appearanceEntry, sizeof layout->appearanceEntry))
                return "appearance enqueue signature mismatch";
            if (memcmp(base + layout->cleanupSite, layout->cleanupEntry, sizeof layout->cleanupEntry))
                return "cleanup close boundary signature mismatch";
            if (memcmp(base + layout->presentSite, presentEntry, sizeof presentEntry))
                return "present signature mismatch";
            if (memcmp(base + layout->closeSite, closeEntry, sizeof closeEntry))
                return "close signature mismatch";
            if (memcmp(base + layout->delaySite, delayEntry, sizeof delayEntry))
                return "presentation branch signature mismatch";
            if (memcmp(base + layout->deadlineSite, layout->deadlineEntry, sizeof layout->deadlineEntry))
                return "presentation deadline signature mismatch";
            if (memcmp(base + layout->replaceCallerSite, layout->replaceCallerEntry, sizeof layout->replaceCallerEntry))
                return "replacement caller signature mismatch";
            if (memcmp(base + layout->fadeStateSite, fadeStateEntry, sizeof fadeStateEntry))
                return "fade state signature mismatch";
            if (memcmp(base + layout->expandAnimSite, layout->expandAnimEntry, sizeof layout->expandAnimEntry))
                return "expand animation signature mismatch";
            if (matched) *matched = layout;
            return NULL;
        }
        cmd = (const void *)((const uint8_t *)cmd + cmd->cmdsize);
    }
    return "ControlCenter missing UUID";
}

static void patchJump(uint8_t *site, uintptr_t target, size_t length) {
    const uint8_t jump[] = {0x48,0xb8,0,0,0,0,0,0,0,0,0xff,0xe0};
    memset(site, 0x90, length);
    memcpy(site, jump, sizeof jump);
    memcpy(site + 2, &target, sizeof target);
}

const char *gg_bento_install(void) {
    // An inserted library can precede the executable during constructor execution.
    uint8_t *base = NULL;
    for (uint32_t i = 0, count = _dyld_image_count(); i < count; ++i) {
        const struct mach_header *header = _dyld_get_image_header(i);
        if (header && header->filetype == MH_EXECUTE) { base = (uint8_t *)header; break; }
    }
    const GGBentoLayout *layout = NULL;
    const char *failure = imageMatch((const void *)base, &layout);
    if (failure) return failure;
    bentoClass = (uintptr_t)(base + layout->bentoClass);
    solariumClass = (uintptr_t)(base + layout->solariumClass);
    requestReturn = (uintptr_t)(base + layout->replaceCallerSite + sizeof layout->replaceCallerEntry);
    cleanupBody = (void *)(base + layout->cleanupSite + sizeof layout->cleanupEntry);
    endModalSession = (void *)(base + layout->endModalSession);
    presentBody = (void *)(base + layout->presentSite + sizeof presentEntry);
    closeBody = (void *)(base + layout->closeSite + sizeof closeEntry);
    deadlineBody = (void *)(base + layout->deadlineSite + sizeof layout->deadlineEntry);
    appearanceQueue = (void *)(base + layout->appearanceQueue);
    appearanceBody = (void *)(base + layout->appearanceSite + sizeof layout->appearanceEntry);
    // Stage and protect all six sites (5 jumps + 1 animation call redirect) before
    // a single remap. If any step fails, the original executable is untouched.
    mach_vm_address_t start = trunc_page((uintptr_t)base + layout->presentSite);
    mach_vm_size_t size = round_page((uintptr_t)base + layout->deadlineSite + sizeof layout->deadlineEntry) - start;
    mach_vm_address_t copy = 0;
    mach_port_t task = mach_task_self();
    kern_return_t kr = mach_vm_allocate(task, &copy, size, VM_FLAGS_ANYWHERE);
    if (kr != KERN_SUCCESS) return machFailure("mach_vm_allocate", kr);
    memcpy((void *)copy, (void *)start, size);
    patchJump((uint8_t *)copy + ((uintptr_t)base + layout->appearanceSite - start), (uintptr_t)enqueueAppearance, sizeof layout->appearanceEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + layout->cleanupSite - start), (uintptr_t)cleanupWindow, sizeof layout->cleanupEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + layout->presentSite - start), (uintptr_t)present, sizeof presentEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + layout->closeSite - start), (uintptr_t)closeMenu, sizeof closeEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + layout->deadlineSite - start), (uintptr_t)presentationDeadline, sizeof layout->deadlineEntry);
    // macOS 27.3 _BentoTransitionCoordinator uses easeInOut(duration: 0.33) with the same %xmm0 input and 0.33 deadline.
    int32_t easeRel = (int32_t)(layout->easeInOutStub - (layout->expandAnimSite + 5));
    uint8_t *expandSite = (uint8_t *)copy + ((uintptr_t)base + layout->expandAnimSite - start);
    expandSite[0] = 0xe8;
    memcpy(expandSite + 1, &easeRel, sizeof easeRel);
    vm_prot_t current, maximum;
    kr = mach_vm_protect(task, copy, size, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    if (kr != KERN_SUCCESS) failure = machFailure("mach_vm_protect", kr);
    else {
        kr = mach_vm_remap(task, &start, size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, task, copy, FALSE,
                           &current, &maximum, VM_INHERIT_COPY);
        if (kr != KERN_SUCCESS) failure = machFailure("mach_vm_remap", kr);
    }
    mach_vm_deallocate(task, copy, size);
    return failure;
}
