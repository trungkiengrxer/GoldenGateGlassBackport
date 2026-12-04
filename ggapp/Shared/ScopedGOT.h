// Shared by GGApp and the lightweight system loader. GG_GOT_LOG supplies the owning component's logger.
#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <sys/mman.h>
#include <unistd.h>

static void eachStubSlot(void (^f)(const char *image, void **slot)) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        unsigned long sz = 0;
        uint8_t *s = getsectiondata((const struct mach_header_64 *)_dyld_get_image_header(i), "__TEXT", "__stubs", &sz);
        for (unsigned long k = 0; s && k + 6 <= sz && s[k] == 0xff && s[k + 1] == 0x25; k += 6) {
            int32_t rel; memcpy(&rel, s + k + 2, 4);
            f(_dyld_get_image_name(i), (void **)(s + k + 6 + rel));
        }
    }
}

static BOOL hasSuffix(const char *s, const char *suf) {
    size_t a = strlen(s), b = strlen(suf);
    return a >= b && strcmp(s + a - b, suf) == 0;
}

// Only redirects the named image's x86_64 stubs. Rejects coalesced slots shared with another loaded image.
// shortcut: later-loaded images sharing a slot are not checked, add a dyld callback if this is observed.
int gg_patch_got(const char *imageSuffix, void *target, void *replacement) {
    if (!target || !replacement || !imageSuffix) return 0;
    NSMutableSet<NSValue *> *mine = [NSMutableSet set];
    eachStubSlot(^(const char *image, void **slot) {
        if (hasSuffix(image, imageSuffix) && *slot == target) [mine addObject:[NSValue valueWithPointer:slot]];
    });
    __block BOOL shared = NO;
    eachStubSlot(^(const char *image, void **slot) {
        if (!hasSuffix(image, imageSuffix) && [mine containsObject:[NSValue valueWithPointer:slot]]) {
            GG_GOT_LOG(@"GOT slot %p shared with %s, not patching", slot, image);
            shared = YES;
        }
    });
    if (shared) return -1;
    int n = 0;
    for (NSValue *v in mine) {
        void **slot = v.pointerValue;
        uintptr_t page = (uintptr_t)slot & ~(uintptr_t)(getpagesize() - 1);
        mach_vm_address_t addr = page; mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info; mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t obj = MACH_PORT_NULL;
        kern_return_t result = mach_vm_region(mach_task_self(), &addr, &size, VM_REGION_BASIC_INFO_64,
                                             (vm_region_info_t)&info, &cnt, &obj);
        if (obj != MACH_PORT_NULL && result == KERN_SUCCESS) mach_port_deallocate(mach_task_self(), obj);
        if (result != KERN_SUCCESS || addr > page) {
            GG_GOT_LOG(@"cannot read the page protection of GOT slot %p", slot); continue;
        }
        int old = (info.protection & VM_PROT_READ ? PROT_READ : 0) | (info.protection & VM_PROT_WRITE ? PROT_WRITE : 0);
        if (!(old & PROT_WRITE) && mprotect((void *)page, getpagesize(), old | PROT_WRITE)) {
            GG_GOT_LOG(@"mprotect of GOT slot failed %d", errno); continue;
        }
        *slot = replacement;
        if (!(old & PROT_WRITE)) mprotect((void *)page, getpagesize(), old);
        GG_GOT_LOG(@"patched GOT slot %p (previous page protection %d)", slot, old);
        n++;
    }
    return n;
}
