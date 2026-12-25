// Exercise the actual Intel hook bridges without ControlCenter or on-screen windows.
#include <mach-o/dyld.h>
#include <mach-o/ldsyms.h>
static const struct mach_header_64 library = {
    .magic = MH_MAGIC_64, .cputype = CPU_TYPE_X86_64, .filetype = MH_DYLIB
};
static const struct mach_header_64 *images[] = {&library, NULL, &_mh_execute_header};
#define _dyld_image_count() (sizeof images / sizeof images[0])
#define _dyld_get_image_header(i) ((const struct mach_header *)images[i])
#import "../Legibility/Bento.m"
#undef _dyld_get_image_header
#undef _dyld_image_count
#include <assert.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

// Native ModuleWindow.isVisible is checked against AppKit in bento-window.swift.
bool gg_bento_window_visible(void *window) { return window == (void *)1; }
static void *boundModule, *boundMenu;
static unsigned bindings, queuedAppearances, releasedAppearances;
void gg_bento_begin(void *module, void *menu) {
    boundModule = module; boundMenu = menu; ++bindings;
    __asm__ volatile("" ::: "rax", "rdi", "rsi", "rdx", "rcx", "r8", "r9");
}
void *gg_bento_wrap_appearance(void *owner, void *block) {
    assert(owner == (void *)0x7777 && block == (void *)0x44);
    return (void *)0x55;
}
void gg_bento_release_appearance(void *block) {
    assert(block == (void *)0x55 && queuedAppearances == releasedAppearances + 1);
    ++releasedAppearances;
}
static void *detachedWindow, *releasedWindow;
static uintptr_t *cleaningMenu;
static unsigned cleanupOrder;
static bool nativeEndTarget;
void gg_bento_window_detach(void *window) {
    assert(cleaningMenu && cleaningMenu[11] == (uintptr_t)window);
    detachedWindow = window;
    cleanupOrder = cleanupOrder * 10 + 1;
}
__attribute__((used,noinline)) static void recordRelease(void *window) {
    assert(cleaningMenu && cleaningMenu[11] == 0);
    releasedWindow = window;
    cleanupOrder = cleanupOrder * 10 + 3;
}
__attribute__((naked)) static void finishCleanup(void) {
    __asm__("andq $0, 0x40(%rbx); movq 0x58(%rbx), %rdi; andq $0, 0x58(%rbx)\n"
            "callq _recordRelease; addq $0x40, %rsp; popq %r13; popq %rbx; popq %rbp; retq");
}
static void (*volatile cleanupEntryHook)(void) = cleanupWindow;
__attribute__((naked,noinline)) static void cleanup(uintptr_t *menu) {
    __asm__("pushq %rbp; movq %rsp, %rbp; pushq %rbx; pushq %r13; subq $0x40, %rsp\n"
            "movq %rdi, %rbx; movq 0x40(%rdi), %rax; movq %rax, -0x30(%rbp)\n"
            "jmpq *_cleanupEntryHook(%rip)");
}
static void checkCleanup(uintptr_t *menu, bool target) {
    menu[8] = 0x1234;
    menu[11] = 1;
    cleaningMenu = menu;
    nativeEndTarget = target;
    detachedWindow = releasedWindow = NULL;
    cleanupOrder = 0;
    cleanup(menu);
    assert(menu[8] == 0 && menu[11] == 0 && releasedWindow == (void *)1);
    assert(detachedWindow == (target ? (void *)1 : NULL));
    assert(cleanupOrder == (target ? 123 : 23));
}
// Exercise the real native cleanup fragment at the modal-window close boundary.
// Published resets and AppKit close notifications may run before window release.
__attribute__((swiftcall)) static void recordNativeEnd(
    __attribute__((swift_context)) uintptr_t *session) {
    assert(session == (void *)0x1234 && cleaningMenu[8] == 0x1234);
    assert(detachedWindow == (nativeEndTarget ? (void *)1 : NULL) &&
           "hosting graph must detach before native window close and state reset");
    cleanupOrder = cleanupOrder * 10 + 2;
}
static void (*volatile nativeEndEntry)(void);
__attribute__((naked,noinline)) static void nativeEnd(uintptr_t *menu) {
    __asm__("pushq %rbp; movq %rsp, %rbp; pushq %rbx; pushq %r13; subq $0x40, %rsp\n"
            "movq %rdi, %rbx; movq 0x40(%rdi), %rax; movq %rax, -0x30(%rbp)\n"
            "jmpq *_nativeEndEntry(%rip)");
}
__attribute__((naked)) static void finishNativeEnd(void) {
    __asm__("addq $0x40, %rsp; popq %r13; popq %rbx; popq %rbp; retq");
}
static volatile int presented, animated, closes;
static volatile uintptr_t received[7], coordinator;
__attribute__((naked)) static void finishPresent(void) {
    __asm__("movq %rdi, _received(%rip); movq %rsi, _received+8(%rip)\n"
            "movq %rdx, _received+16(%rip); movq %rcx, _received+24(%rip)\n"
            "movq %r8, _received+32(%rip); movl %r9d, _received+40(%rip)\n"
            "movq 16(%rbp), %rax; movq %rax, _received+48(%rip); incl _presented(%rip)\n"
            "popq %rbx; popq %r12; popq %r13; popq %r14; popq %r15; popq %rbp; retq");
}
__attribute__((naked)) static void finishClose(void) {
    __asm__("movq %r14, _coordinator(%rip); movl %ebx, _animated(%rip); incl _closes(%rip)\n"
            "popq %rax; popq %rbx; popq %r13; popq %r14; popq %rbp; retq");
}
__attribute__((swiftcall,naked,noinline)) static void replacement(int animated,
    __attribute__((swift_context)) uintptr_t *menu) {
    __asm__("pushq %rbp; movq %rsp, %rbp; leaq 1f(%rip), %rax; movq %rax, _requestReturn(%rip)\n"
            "callq _closeMenu; 1: popq %rbp; retq");
}

// Reproduce the native delayed-branch frame. Both continuations verify the
// saved old-coordinator register and the balanced stack before returning.
__attribute__((naked)) static void finishImmediate(void) {
    __asm__("cmpq $77, %r14; jne 1f; movl $1, %eax; jmp 2f\n"
            "1: xorl %eax, %eax; 2: addq $0x80, %rsp; popq %r14; popq %rbx; popq %rbp; retq");
}
__attribute__((naked)) static void finishDelayed(void) {
    __asm__("cmpq $77, %r14; jne 1f; movl $2, %eax; jmp 2f\n"
            "1: xorl %eax, %eax; 2: addq $0x80, %rsp; popq %r14; popq %rbx; popq %rbp; retq");
}
static void (*volatile delayedBody)(void) = finishDelayed, (*volatile immediateBody)(void) = finishImmediate;
// Exact, unpatched native branch. Production no longer replaces this decision.
__attribute__((naked)) static void nativePresentationBranch(void) {
    __asm__("cmpb $0, -0x2c(%rbp); movq -0x78(%rbp), %r14; je 1f\n"
            "jmpq *_delayedBody(%rip); 1: jmpq *_immediateBody(%rip)");
}
static void (*volatile branchEntry)(void) = nativePresentationBranch;
static void (*volatile deadlineEntryHook)(void) = presentationDeadline;
__attribute__((naked)) static void finishDeadline(void) {
    __asm__("cmpq $77, %r14; je 2f\n"
            "1: pcmpeqd %xmm0, %xmm0\n"
            "2: addq $0x138, %rsp; popq %r14; popq %rbp; retq");
}
__attribute__((naked,noinline)) static double deadline(const uintptr_t *module) {
    __asm__("pushq %rbp; movq %rsp, %rbp; pushq %r14; subq $0x138, %rsp\n"
            "movq %rdi, -0x120(%rbp); leaq -0x130(%rbp), %rax; movq %rax, -0x48(%rbp)\n"
            "movq $77, -0x110(%rbp); movq $55, %rax; jmpq *_deadlineEntryHook(%rip)");
}
__attribute__((naked,noinline)) static int choose(const uintptr_t *module, int delayed) {
    __asm__("pushq %rbp; movq %rsp, %rbp; pushq %rbx; pushq %r14; subq $0x80, %rsp\n"
            "movq %rdi, -0x80(%rbp); leaq -0x90(%rbp), %rax; movq %rax, -0x48(%rbp)\n"
            "movb %sil, -0x2c(%rbp); movq $77, -0x78(%rbp); jmpq *_branchEntry(%rip)");
}

__attribute__((swiftcall)) static void nativeAppearanceQueue(uintptr_t group, uintptr_t qos,
    uintptr_t flags, void *block, __attribute__((swift_context)) void *queue) {
    assert(!group && qos == 11 && flags == 22 && block == (void *)0x55 && queue == (void *)33);
    ++queuedAppearances;
}
__attribute__((naked)) static void finishAppearance(void) {
    __asm__("xorl %eax, %eax; cmpq $0x7777, %r13; jne 1f; cmpq $0x44, %rdi; jne 1f\n"
            "incl %eax; 1: addq $0x40, %rsp; popq %r15; popq %r13; popq %rbp; retq");
}
__attribute__((used)) static void (*volatile appearanceEntryHook)(void) = enqueueAppearance;
__attribute__((naked,noinline)) static int runAppearance(void) {
    __asm__("pushq %rbp; movq %rsp, %rbp; pushq %r13; pushq %r15; subq $0x40, %rsp\n"
            "movq $0x7777, -0x30(%rbp); movq $0x44, %r15; movq %r15, %rcx\n"
            "xorl %edi, %edi; movq $11, %rsi; movq $22, %rdx; movq $33, %r13\n"
            "jmpq *_appearanceEntryHook(%rip)");
}
static void checkAppearance(void) {
    appearanceQueue = (void *)nativeAppearanceQueue;
    appearanceBody = finishAppearance;
    assert(runAppearance() == 1 && queuedAppearances == releasedAppearances);
}

// Real executable read as data only: all signatures must pass before any patch.
static void checkImage(const char *path) {
    int fd = open(path, O_RDONLY);
    struct stat st;
    assert(fd >= 0 && fstat(fd, &st) == 0 && st.st_size > 0x39b100);
    uint8_t *image = mmap(NULL, st.st_size, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
    const GGBentoLayout *layout = NULL;
    assert(image != MAP_FAILED && !imageMatch((const void *)image, &layout) && layout != NULL);
    // Flip a bit in LC_UUID and confirm fail-closed rejection with zero patching.
    const struct mach_header_64 *hdr = (const void *)image;
    struct load_command *cmd = (void *)(hdr + 1);
    uint8_t *uuidBytes = NULL;
    for (uint32_t i = 0; i < hdr->ncmds; ++i) {
        if (cmd->cmd == LC_UUID) { uuidBytes = ((struct uuid_command *)cmd)->uuid; break; }
        cmd = (void *)((uint8_t *)cmd + cmd->cmdsize);
    }
    assert(uuidBytes != NULL);
    uuidBytes[0] ^= 0xff;
    const char *uuidErr = imageMatch((const void *)image, NULL);
    assert(uuidErr && strstr(uuidErr, "ControlCenter UUID mismatch: "));
    images[2] = (const void *)image;
    assert(gg_bento_install() != NULL);
    assert(!memcmp(image + layout->presentSite, presentEntry, sizeof presentEntry));
    assert(!memcmp(image + layout->closeSite, closeEntry, sizeof closeEntry));
    assert(!memcmp(image + layout->cleanupSite, layout->cleanupEntry, sizeof layout->cleanupEntry));
    assert(!memcmp(image + layout->deadlineSite, layout->deadlineEntry, sizeof layout->deadlineEntry));
    assert(!memcmp(image + layout->appearanceSite, layout->appearanceEntry, sizeof layout->appearanceEntry));
    assert(!memcmp(image + layout->expandAnimSite, layout->expandAnimEntry, sizeof layout->expandAnimEntry));
    images[2] = &_mh_execute_header;
    uuidBytes[0] ^= 0xff;
    assert(!imageMatch((const void *)image, NULL));

    const size_t sites[] = {
        layout->presentSite, layout->closeSite, layout->delaySite, layout->replaceCallerSite,
        layout->fadeStateSite, layout->cleanupSite, layout->deadlineSite, layout->appearanceSite,
        layout->expandAnimSite
    };
    for (unsigned i = 0; i < sizeof sites / sizeof sites[0]; ++i) {
        image[sites[i]] ^= 1;
        assert(imageMatch((const void *)image, NULL));
        uint8_t openBefore[sizeof presentEntry], closeBefore[sizeof closeEntry], delayBefore[sizeof delayEntry];
        uint8_t cleanupBefore[sizeof layout->cleanupEntry], deadlineBefore[sizeof layout->deadlineEntry], appearanceBefore[sizeof layout->appearanceEntry];
        uint8_t expandAnimBefore[sizeof layout->expandAnimEntry];
        memcpy(appearanceBefore, image + layout->appearanceSite, sizeof appearanceBefore);
        memcpy(cleanupBefore, image + layout->cleanupSite, sizeof cleanupBefore);
        memcpy(deadlineBefore, image + layout->deadlineSite, sizeof deadlineBefore);
        memcpy(openBefore, image + layout->presentSite, sizeof openBefore);
        memcpy(closeBefore, image + layout->closeSite, sizeof closeBefore);
        memcpy(delayBefore, image + layout->delaySite, sizeof delayBefore);
        memcpy(expandAnimBefore, image + layout->expandAnimSite, sizeof expandAnimBefore);
        images[2] = (const void *)image;
        assert(gg_bento_install());
        assert(!memcmp(openBefore, image + layout->presentSite, sizeof openBefore));
        assert(!memcmp(closeBefore, image + layout->closeSite, sizeof closeBefore));
        assert(!memcmp(delayBefore, image + layout->delaySite, sizeof delayBefore));
        assert(!memcmp(cleanupBefore, image + layout->cleanupSite, sizeof cleanupBefore));
        assert(!memcmp(deadlineBefore, image + layout->deadlineSite, sizeof deadlineBefore));
        assert(!memcmp(appearanceBefore, image + layout->appearanceSite, sizeof appearanceBefore));
        assert(!memcmp(expandAnimBefore, image + layout->expandAnimSite, sizeof expandAnimBefore));
        images[2] = &_mh_execute_header;
        image[sites[i]] ^= 1;
        assert(!imageMatch((const void *)image, NULL));
    }
    // Window allocation/init and SwiftUI state setters are not patch sites.
    const size_t windowReleaseSite = layout->cleanupSite + 0xd2;
    const size_t allocationSite = layout->presentSite + 0xe5;
    const size_t setterSite = layout->appearanceSite - 0x2abe;
    const size_t nativeFadeSite = layout->fadeStateSite - 0x45;
    const size_t nativeScheduleSite = layout->deadlineSite + sizeof layout->deadlineEntry;
    uint8_t allocation[40], setter[5], nativeFade[0x600], nativeSchedule[0x147], windowRelease[15];
    memcpy(windowRelease, image + windowReleaseSite, sizeof windowRelease);
    memcpy(allocation, image + allocationSite, sizeof allocation);
    memcpy(setter, image + setterSite, sizeof setter);
    memcpy(nativeFade, image + nativeFadeSite, sizeof nativeFade);
    memcpy(nativeSchedule, image + nativeScheduleSite, sizeof nativeSchedule);
    // Install into this private data mapping, not the running test image or the
    // installed ControlCenter. Native continuations are replaced only in the
    // harness, so executing the patched entries never calls unbound Apple imports.
    images[2] = (const void *)image;
    assert(!gg_bento_install());
    assert(!memcmp(allocation, image + allocationSite, sizeof allocation));
    assert(!memcmp(setter, image + setterSite, sizeof setter));
    assert(!memcmp(nativeFade, image + nativeFadeSite, sizeof nativeFade));
    assert(!memcmp(nativeSchedule, image + nativeScheduleSite, sizeof nativeSchedule));
    assert(!memcmp(windowRelease, image + windowReleaseSite, sizeof windowRelease));
    assert(bentoClass == (uintptr_t)(image + layout->bentoClass));
    assert(solariumClass == (uintptr_t)(image + layout->solariumClass));
    assert(requestReturn == (uintptr_t)(image + layout->replaceCallerSite + sizeof layout->replaceCallerEntry));
    assert(endModalSession == (void *)(image + layout->endModalSession));
    assert(presentBody == (void *)(image + layout->presentSite + sizeof presentEntry));
    assert(closeBody == (void *)(image + layout->closeSite + sizeof closeEntry));
    assert(deadlineBody == (void *)(image + layout->deadlineSite + sizeof layout->deadlineEntry));
    assert(cleanupBody == (void *)(image + layout->cleanupSite + sizeof layout->cleanupEntry));
    uintptr_t destination;
    assert(!memcmp(image + layout->delaySite, delayEntry, sizeof delayEntry));
    memcpy(&destination, image + layout->deadlineSite + 2, sizeof destination);
    assert(destination == (uintptr_t)presentationDeadline && image[layout->deadlineSite + 14] == 0x90);
    int32_t actualEaseRel = 0;
    memcpy(&actualEaseRel, image + layout->expandAnimSite + 1, sizeof actualEaseRel);
    assert(image[layout->expandAnimSite] == 0xe8 && actualEaseRel == (int32_t)(layout->easeInOutStub - (layout->expandAnimSite + 5)));
    const size_t appearanceCont = layout->appearanceSite + sizeof layout->appearanceEntry;
    uint8_t *appearancePage = (void *)trunc_page((uintptr_t)image + appearanceCont);
    assert(!mprotect(appearancePage, vm_page_size, PROT_READ | PROT_WRITE));
    patchJump(image + appearanceCont, (uintptr_t)finishAppearance, 12);
    assert(!mprotect(appearancePage, vm_page_size, PROT_READ | PROT_EXEC));
    assert(appearanceQueue == (void *)(image + layout->appearanceQueue));
    assert(appearanceBody == (void *)(image + appearanceCont));
    appearanceQueue = (void *)nativeAppearanceQueue;
    appearanceEntryHook = (void *)(image + layout->appearanceSite);
    assert(runAppearance() == 1 && queuedAppearances == releasedAppearances);
    appearanceEntryHook = enqueueAppearance;
    deadlineBody = finishDeadline;
    presentBody = finishPresent;
    closeBody = finishClose;
    delayedBody = finishDelayed;
    immediateBody = finishImmediate;
    const size_t cleanupCont = layout->cleanupSite + sizeof layout->cleanupEntry;
    cleanupBody = (void *)(image + cleanupCont);
    uintptr_t module = bentoClass, menu[12] = {0}, fade[8] = {0};
    menu[2] = (uintptr_t)fade;
    menu[8] = menu[10] = menu[11] = 1;
    menu[9] = (uintptr_t)&module;
    uint8_t *endPage = (void *)trunc_page((uintptr_t)image + layout->endModalSession);
    patchJump(image + layout->endModalSession, (uintptr_t)recordNativeEnd, 12);
    assert(!mprotect(endPage, vm_page_size, PROT_READ | PROT_EXEC));
    uint8_t *cleanupPage = (void *)trunc_page((uintptr_t)image + cleanupCont);
    assert(!mprotect(cleanupPage, vm_page_size, PROT_READ | PROT_WRITE));
    patchJump(image + cleanupCont, (uintptr_t)finishNativeEnd, 14);
    assert(!mprotect(cleanupPage, vm_page_size, PROT_READ | PROT_EXEC));
    nativeEndEntry = (void *)(image + layout->cleanupSite);
    for (unsigned i = 0; i < 3; ++i) {
        module = i == 0 ? bentoClass : i == 1 ? solariumClass : 3;
        nativeEndTarget = i != 2;
        menu[8] = 0x1234;
        cleaningMenu = menu;
        detachedWindow = NULL;
        cleanupOrder = 0;
        nativeEnd(menu);
        assert(cleanupOrder == (nativeEndTarget ? 12 : 2));
    }
    module = bentoClass;
    menu[8] = 1;
    cleanupBody = finishCleanup;
    typedef void (*Present)(uintptr_t *, uintptr_t, uintptr_t, uintptr_t *, uintptr_t *, int, uintptr_t);
    typedef void __attribute__((swiftcall)) (*Close)(int, __attribute__((swift_context)) uintptr_t *);
    presented = 0;
    ((Present)(image + layout->presentSite))(&module, 11, 22, menu, fade, 1, 33);
    assert(presented == 1 && received[6] == 33);
    ((Close)(image + layout->closeSite))(1, menu);
    assert(animated == 1 && coordinator == (uintptr_t)menu);
    fade[7] = 1;
    animated = -1;
    ((Close)(image + layout->closeSite))(1, menu);
    assert(animated == -1);
    // Execute the original branch bytes, replacing only its test continuations.
    const size_t delayedCont = layout->delaySite + 0xe;
    const size_t immediateCont = layout->delaySite + 0x1f0;
    uint8_t *branchPage = (void *)trunc_page((uintptr_t)image + layout->delaySite);
    size_t branchSize = round_page((uintptr_t)image + immediateCont + 12) - (uintptr_t)branchPage;
    assert(!mprotect(branchPage, branchSize, PROT_READ | PROT_WRITE));
    patchJump(image + delayedCont, (uintptr_t)finishDelayed, 12);
    patchJump(image + immediateCont, (uintptr_t)finishImmediate, 12);
    assert(!mprotect(branchPage, branchSize, PROT_READ | PROT_EXEC));
    branchEntry = (void *)(image + layout->delaySite);
    assert(choose(&module, 1) == 2 && choose(&module, 0) == 1);
    module = 3;
    assert(choose(&module, 1) == 2 && choose(&module, 0) == 1);
    branchEntry = nativePresentationBranch;
    deadlineEntryHook = (void *)(image + layout->deadlineSite);
    module = bentoClass;
    assert(deadline(&module) == 0.0);
    module = solariumClass;
    assert(deadline(&module) == 0.0);
    module = 3;
    assert(deadline(&module) == 0.1 && deadline(NULL) == 0.1);
    deadlineEntryHook = presentationDeadline;
    cleanupEntryHook = (void *)(image + layout->cleanupSite);
    module = bentoClass;
    checkCleanup(menu, true);
    module = solariumClass;
    checkCleanup(menu, true);
    module = 3;
    checkCleanup(menu, false);
    cleanupEntryHook = cleanupWindow;
    images[2] = &_mh_execute_header;
    munmap(image, st.st_size);
    close(fd);
}

int main(int argc, char **argv) {
    for (int i = 1; i < argc; ++i) {
        checkImage(argv[i]);
        printf("OK  Bento private native image %s\n", argv[i]);
    }
    checkAppearance();
    uintptr_t module, menu[12] = {0}, fade[8] = {0};
    menu[2] = (uintptr_t)fade;
    menu[9] = (uintptr_t)&module;
    presentBody = finishPresent;
    closeBody = finishClose;
    immediateBody = finishImmediate;
    delayedBody = finishDelayed;
    cleanupBody = finishCleanup;
    endModalSession = (void *)recordNativeEnd;
    bentoClass = 1;
    solariumClass = 2;
    deadlineBody = finishDeadline;
    for (module = 1; module <= 3; ++module) {
        const bool target = module != 3;
        checkCleanup(menu, target);
        menu[8] = menu[10] = menu[11] = 1;
        fade[7] = 0;
        presented = 0;
        unsigned previousBindings = bindings;
        present(&module, 11, 22, menu, fade, 1, 33);
        assert(presented == 1);
        assert(bindings == previousBindings + target);
        if (target) assert(boundModule == &module && boundMenu == menu);
        assert(received[0] == (uintptr_t)&module && received[1] == 11 && received[2] == 22);
        assert(received[3] == (uintptr_t)menu && received[4] == (uintptr_t)fade);
        assert(received[5] == 1 && received[6] == 33);
        detachedWindow = NULL;
        closeMenu(1, menu);
        assert(coordinator == (uintptr_t)menu && animated == 1);
        assert(!detachedWindow); // Never tear down content when a fade merely starts.
        closeMenu(0, menu);
        assert(animated == 0);
        fade[7] = 1;
        animated = -1;
        closeMenu(1, menu);
        assert(animated == (target ? -1 : 1)); // Never restart a target fade.
        replacement(1, menu);
        assert(animated == (target ? 0 : 1)); // New request finishes the old fade.
        fade[7] = 0;
        replacement(0, menu);
        assert(animated == (target ? 1 : 0)); // A fresh target close keeps animation.
        menu[11] = 0;
        closeMenu(1, menu);
        assert(animated == (target ? 0 : 1)); // No window to animate.
        menu[11] = 2;
        closeMenu(1, menu);
        assert(animated == (target ? 0 : 1)); // An invisible window must not delay cleanup.
        menu[11] = 1;
        menu[8] = 0;
        animated = -1;
        closeMenu(0, menu);
        assert(animated == (target ? -1 : 0)); // A completed session stays completed.
        present(&module, 0, 0, menu, fade, 0, 0);
        menu[8] = 1;
        menu[10] = 0;
        present(&module, 0, 0, menu, fade, 0, 0);
        menu[10] = 1;
        fade[7] = 1;
        present(&module, 0, 0, menu, fade, 0, 0);
        assert(presented == (target ? 1 : 4));
        assert(choose(&module, 1) == 2); // Preserve the native asynchronous boundary, including Bento.
        assert(choose(&module, 0) == 1);
        assert(deadline(&module) == (target ? 0.0 : 0.1));
    }
    assert(choose(NULL, 1) == 2 && choose(NULL, 0) == 1);
    menu[9] = 0;
    assert(closePolicy(menu, 1, 0) == 1); // Unknown modules stay entirely native.
    menu[9] = (uintptr_t)&module;
    module = 1;
    menu[8] = menu[10] = menu[11] = 1;
    // Every request is delivered, with no parity coalescing or scheduled replay.
    int before = closes;
    for (int i = 0; i < 101; ++i) {
        fade[7] = i & 1;
        replacement(1, menu);
        assert(animated == ((i & 1) ? 0 : 1));
    }
    assert(closes == before + 101);
    // A stale callback must not open after cleanup, even if the old window exists.
    menu[8] = 0;
    fade[7] = 0;
    presented = 0;
    present(&module, 11, 22, menu, fade, 1, 33);
    assert(!presented);
    const char *reason = gg_bento_install(); // Never patch the test executable.
    assert(reason && strstr(reason, "ControlCenter UUID mismatch: "));
    images[2] = NULL;
    assert(!strcmp(gg_bento_install(), "missing main image header"));
    images[0] = &_mh_execute_header;
    assert(strstr(gg_bento_install(), "ControlCenter UUID mismatch: "));
    assert(strstr(machFailure("mach_vm_protect", KERN_PROTECTION_FAILURE), "kr=2"));
    assert(imageMatch(NULL, NULL));
    puts("OK  Bento native coordination, animation, cancellation, immediate replacement and sibling isolation");
}
