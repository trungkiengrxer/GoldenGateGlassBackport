// ControlCenter 25G72/25G429, Intel only. Verified identical patch regions and layouts.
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

static const uint8_t appearanceEntry[] = {0xe8,0xaf,0xbc,0x34,0x00,0x4c,0x8b,0x6d,0xd0,0x4c,0x89,0xff};
static const uint8_t cleanupEntry[] = {0x4c,0x8b,0x6d,0xd0,0xe8,0xd2,0x65,0xf5,0xff,0x48,0x8b,0x7b,0x40};
static const uint8_t presentEntry[] = {0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x53};
static const uint8_t closeEntry[] = {0x55,0x48,0x89,0xe5,0x41,0x56,0x41,0x55,0x53,0x50,0x4d,0x89,0xee,0x89,0xfb};
static const uint8_t delayEntry[] = {0x80,0x7d,0xd4,0x00,0x4c,0x8b,0x75,0x88,0x0f,0x84,0xe2,0x01,0x00,0x00};
static const uint8_t deadlineEntry[] = {0xf2,0x0f,0x10,0x05,0x71,0x58,0x22,0x00,0x4c,0x8b,0xb5,0xf0,0xfe,0xff,0xff};
static char detail[192];

static const char *machFailure(const char *step, kern_return_t kr) {
    snprintf(detail, sizeof detail, "%s failed: kr=%d (0x%08x), %s", step, kr, (unsigned)kr, mach_error_string(kr));
    return detail;
}

static const char *imageFailure(const struct mach_header_64 *h) {
    static const uint8_t uuid[] = {0x1a,0x9e,0x88,0x63,0x4f,0x43,0x37,0x3c,0x9b,0x31,0x33,0x87,0xd1,0x06,0xf3,0xef};
    static const uint8_t uuid2674[] = {0x69,0x77,0x11,0xd3,0xde,0x9d,0x33,0xf6,0x8d,0x7a,0x83,0x00,0x62,0xd3,0xd7,0x92};
    if (!h) return "missing main image header";
    if (h->magic != MH_MAGIC_64) return "invalid Mach-O header";
    if (h->cputype != CPU_TYPE_X86_64) return "unsupported ControlCenter architecture";
    if (h->filetype != MH_EXECUTE) return "main image is not an executable";
    const struct load_command *cmd = (const void *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++) {
        if (cmd->cmd == LC_UUID) {
            const uint8_t *base = (const void *)h;
            const uint8_t *actual = ((const struct uuid_command *)cmd)->uuid;
            if (memcmp(actual, uuid, sizeof uuid) && memcmp(actual, uuid2674, sizeof uuid2674)) {
                uuid_string_t value;
                uuid_unparse_upper(actual, value);
                snprintf(detail, sizeof detail, "ControlCenter UUID mismatch: %s", value);
                return detail;
            }
            if (memcmp(base + 0x26f584, appearanceEntry, sizeof appearanceEntry)) return "appearance enqueue signature mismatch";
            if (memcmp(base + 0x144c79, cleanupEntry, sizeof cleanupEntry)) return "cleanup close boundary signature mismatch";
            if (memcmp(base + 0x1445a9, presentEntry, sizeof presentEntry)) return "present signature mismatch";
            if (memcmp(base + 0x1457ee, closeEntry, sizeof closeEntry)) return "close signature mismatch";
            if (memcmp(base + 0x39ae6c, delayEntry, sizeof delayEntry)) return "presentation branch signature mismatch";
            if (memcmp(base + 0x39ae9f, deadlineEntry, sizeof deadlineEntry)) return "presentation deadline signature mismatch";
            if (memcmp(base + 0x39acef, "\x4d\x89\xfd\xe8\xf7\xaa\xda\xff", 8)) return "replacement caller signature mismatch";
            if (memcmp(base + 0x241f5c, "\x41\xc6\x45\x38\x01", 5)) return "fade state signature mismatch";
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
    const char *failure = imageFailure((const void *)base);
    if (failure) return failure;
    bentoClass = (uintptr_t)(base + 0x7c68b8);
    solariumClass = (uintptr_t)(base + 0x7b1240);
    requestReturn = (uintptr_t)(base + 0x39acf7);
    cleanupBody = (void *)(base + 0x144c79 + sizeof cleanupEntry);
    endModalSession = (void *)(base + 0x9b254);
    presentBody = (void *)(base + 0x1445a9 + sizeof presentEntry);
    closeBody = (void *)(base + 0x1457ee + sizeof closeEntry);
    deadlineBody = (void *)(base + 0x39ae9f + sizeof deadlineEntry);
    appearanceQueue = (void *)(base + 0x5bb238);
    appearanceBody = (void *)(base + 0x26f584 + sizeof appearanceEntry);
    // Stage and protect all five sites before a single remap. If any step fails,
    // the original executable is untouched. Only these instructions are replaced.
    mach_vm_address_t start = trunc_page((uintptr_t)base + 0x1445a9);
    mach_vm_size_t size = round_page((uintptr_t)base + 0x39ae9f + sizeof deadlineEntry) - start;
    mach_vm_address_t copy = 0;
    mach_port_t task = mach_task_self();
    kern_return_t kr = mach_vm_allocate(task, &copy, size, VM_FLAGS_ANYWHERE);
    if (kr != KERN_SUCCESS) return machFailure("mach_vm_allocate", kr);
    memcpy((void *)copy, (void *)start, size);
    patchJump((uint8_t *)copy + ((uintptr_t)base + 0x26f584 - start), (uintptr_t)enqueueAppearance, sizeof appearanceEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + 0x144c79 - start), (uintptr_t)cleanupWindow, sizeof cleanupEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + 0x1445a9 - start), (uintptr_t)present, sizeof presentEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + 0x1457ee - start), (uintptr_t)closeMenu, sizeof closeEntry);
    patchJump((uint8_t *)copy + ((uintptr_t)base + 0x39ae9f - start), (uintptr_t)presentationDeadline, sizeof deadlineEntry);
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
