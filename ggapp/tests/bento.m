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
    assert(fd >= 0 && fstat(fd, &st) == 0 && st.st_size > 0x39b060);
    uint8_t *image = mmap(NULL, st.st_size, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
    assert(image != MAP_FAILED && !imageFailure((const void *)image));
    const size_t sites[] = {0x1445a9, 0x1457ee, 0x39ae6c, 0x39acef, 0x241f5c, 0x144c79, 0x39ae9f, 0x26f584};
    for (unsigned i = 0; i < sizeof sites / sizeof sites[0]; ++i) {
        image[sites[i]] ^= 1;
        assert(imageFailure((const void *)image));
        uint8_t openBefore[sizeof presentEntry], closeBefore[sizeof closeEntry], delayBefore[sizeof delayEntry];
        uint8_t cleanupBefore[sizeof cleanupEntry], deadlineBefore[sizeof deadlineEntry], appearanceBefore[sizeof appearanceEntry];
        memcpy(appearanceBefore, image + 0x26f584, sizeof appearanceBefore);
        memcpy(cleanupBefore, image + 0x144c79, sizeof cleanupBefore);
        memcpy(deadlineBefore, image + 0x39ae9f, sizeof deadlineBefore);
        memcpy(openBefore, image + 0x1445a9, sizeof openBefore);
        memcpy(closeBefore, image + 0x1457ee, sizeof closeBefore);
        memcpy(delayBefore, image + 0x39ae6c, sizeof delayBefore);
        images[2] = (const void *)image;
        assert(gg_bento_install());
        assert(!memcmp(openBefore, image + 0x1445a9, sizeof openBefore));
        assert(!memcmp(closeBefore, image + 0x1457ee, sizeof closeBefore));
        assert(!memcmp(delayBefore, image + 0x39ae6c, sizeof delayBefore));
        assert(!memcmp(cleanupBefore, image + 0x144c79, sizeof cleanupBefore));
        assert(!memcmp(deadlineBefore, image + 0x39ae9f, sizeof deadlineBefore));
        assert(!memcmp(appearanceBefore, image + 0x26f584, sizeof appearanceBefore));
        images[2] = &_mh_execute_header;
        image[sites[i]] ^= 1;
        assert(!imageFailure((const void *)image));
    }
    // Window allocation/init and SwiftUI state setters are not patch sites.
    uint8_t allocation[40], setter[5], nativeFade[0x600], nativeSchedule[0x147], windowRelease[15];
    memcpy(windowRelease, image + 0x144d4b, sizeof windowRelease);
    memcpy(allocation, image + 0x14468e, sizeof allocation);
    memcpy(setter, image + 0x26cac6, sizeof setter);
    memcpy(nativeFade, image + 0x241f17, sizeof nativeFade);
    memcpy(nativeSchedule, image + 0x39aeae, sizeof nativeSchedule);
    // Install into this private data mapping, not the running test image or the
    // installed ControlCenter. Native continuations are replaced only in the
    // harness, so executing the patched entries never calls unbound Apple imports.
    images[2] = (const void *)image;
    assert(!gg_bento_install());
    assert(!memcmp(allocation, image + 0x14468e, sizeof allocation));
    assert(!memcmp(setter, image + 0x26cac6, sizeof setter));
    assert(!memcmp(nativeFade, image + 0x241f17, sizeof nativeFade));
    assert(!memcmp(nativeSchedule, image + 0x39aeae, sizeof nativeSchedule));
    assert(!memcmp(windowRelease, image + 0x144d4b, sizeof windowRelease));
    uintptr_t destination;
    assert(!memcmp(image + 0x39ae6c, delayEntry, sizeof delayEntry));
    memcpy(&destination, image + 0x39ae9f + 2, sizeof destination);
    assert(destination == (uintptr_t)presentationDeadline && image[0x39ae9f + 14] == 0x90);
    uint8_t *appearancePage = (void *)trunc_page((uintptr_t)image + 0x26f590);
    assert(!mprotect(appearancePage, vm_page_size, PROT_READ | PROT_WRITE));
    patchJump(image + 0x26f590, (uintptr_t)finishAppearance, 12);
    assert(!mprotect(appearancePage, vm_page_size, PROT_READ | PROT_EXEC));
    assert(appearanceQueue == (void *)(image + 0x5bb238));
    assert(appearanceBody == (void *)(image + 0x26f590));
    appearanceQueue = (void *)nativeAppearanceQueue;
    appearanceEntryHook = (void *)(image + 0x26f584);
    assert(runAppearance() == 1 && queuedAppearances == releasedAppearances);
    appearanceEntryHook = enqueueAppearance;
    deadlineBody = finishDeadline;
    presentBody = finishPresent;
    closeBody = finishClose;
    delayedBody = finishDelayed;
    immediateBody = finishImmediate;
    cleanupBody = (void *)(image + 0x144c86);
    uintptr_t module = bentoClass, menu[12] = {0}, fade[8] = {0};
    menu[2] = (uintptr_t)fade;
    menu[8] = menu[10] = menu[11] = 1;
    menu[9] = (uintptr_t)&module;
    uint8_t *endPage = (void *)trunc_page((uintptr_t)image + 0x9b254);
    patchJump(image + 0x9b254, (uintptr_t)recordNativeEnd, 12);
    assert(!mprotect(endPage, vm_page_size, PROT_READ | PROT_EXEC));
    uint8_t *cleanupPage = (void *)trunc_page((uintptr_t)image + 0x144c86);
    assert(!mprotect(cleanupPage, vm_page_size, PROT_READ | PROT_WRITE));
    patchJump(image + 0x144c86, (uintptr_t)finishNativeEnd, 14);
    assert(!mprotect(cleanupPage, vm_page_size, PROT_READ | PROT_EXEC));
    nativeEndEntry = (void *)(image + 0x144c79);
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
    ((Present)(image + 0x1445a9))(&module, 11, 22, menu, fade, 1, 33);
    assert(presented == 1 && received[6] == 33);
    ((Close)(image + 0x1457ee))(1, menu);
    assert(animated == 1 && coordinator == (uintptr_t)menu);
    fade[7] = 1;
    animated = -1;
    ((Close)(image + 0x1457ee))(1, menu);
    assert(animated == -1);
    // Execute the original branch bytes, replacing only its test continuations.
    uint8_t *branchPage = (void *)trunc_page((uintptr_t)image + 0x39ae6c);
    size_t branchSize = round_page((uintptr_t)image + 0x39b068) - (uintptr_t)branchPage;
    assert(!mprotect(branchPage, branchSize, PROT_READ | PROT_WRITE));
    patchJump(image + 0x39ae7a, (uintptr_t)finishDelayed, 12);
    patchJump(image + 0x39b05c, (uintptr_t)finishImmediate, 12);
    assert(!mprotect(branchPage, branchSize, PROT_READ | PROT_EXEC));
    branchEntry = (void *)(image + 0x39ae6c);
    assert(choose(&module, 1) == 2 && choose(&module, 0) == 1);
    module = 3;
    assert(choose(&module, 1) == 2 && choose(&module, 0) == 1);
    branchEntry = nativePresentationBranch;
    deadlineEntryHook = (void *)(image + 0x39ae9f);
    module = bentoClass;
    assert(deadline(&module) == 0.0);
    module = solariumClass;
    assert(deadline(&module) == 0.0);
    module = 3;
    assert(deadline(&module) == 0.1 && deadline(NULL) == 0.1);
    deadlineEntryHook = presentationDeadline;
    cleanupEntryHook = (void *)(image + 0x144c79);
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
    assert(imageFailure(NULL));
    puts("OK  Bento native coordination, animation, cancellation, immediate replacement and sibling isolation");
}
