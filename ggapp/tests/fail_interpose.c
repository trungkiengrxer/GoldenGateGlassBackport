// Test-only faults at runtime lookup boundaries. No fault controls are compiled into GGApp.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <string.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach-o/getsect.h>
#include <mach-o/dyld.h>

static Class missingClass(NSString *name) {
    if (getenv("GG_FAIL_CLASS") && [name isEqualToString:@(getenv("GG_FAIL_CLASS"))]) return Nil;
    return NSClassFromString(name);
}

static const char *wrongEncoding(Method method) {
    const char *cls = getenv("GG_FAIL_ENCODING_CLASS"), *selector = getenv("GG_FAIL_ENCODING_SELECTOR");
    if (cls && selector && method == class_getInstanceMethod(objc_getClass(cls), sel_registerName(selector))) return "v16@0:8";
    return method_getTypeEncoding(method);
}

typedef struct { const void *metadata; uintptr_t state; } TestMetaResponse;
static TestMetaResponse wrongLayout(uintptr_t request) {
    static uintptr_t metadata[8], witness[16];
    TestMetaResponse (*original)(uintptr_t) = dlsym(RTLD_DEFAULT, "$s7SwiftUI8MaterialVAAE5LayerVMa");
    TestMetaResponse result = original(request);
    memcpy(metadata + 1, result.metadata, 7 * sizeof(uintptr_t));
    memcpy(witness, ((const void *const *)result.metadata)[-1], sizeof witness);
    witness[8] = 999;
    metadata[0] = (uintptr_t)witness;
    return (TestMetaResponse){metadata + 1, 0};
}

static void *missingSymbol(void *handle, const char *name) {
    const char *target = getenv("GG_FAIL_SYMBOL");
    if (target && strcmp(name, target) == 0) return NULL;
    if (getenv("GG_FAIL_ANCHOR") && strcmp(name, "$s7SwiftUI19CoreInteractionViewP07coreAddD0yyyXlFTq") == 0)
        return dlsym(handle, "$s7SwiftUI19CoreInteractionViewP010coreRemoveD0yyyXlFTq");
    if (getenv("GG_FAIL_VWT") && strcmp(name, "$s7SwiftUI8MaterialVAAE5LayerVMa") == 0) return (void *)wrongLayout;
    if (getenv("GG_FAIL_PROTOCOL") && strcmp(name, "$s7SwiftUI19CoreInteractionViewMp") == 0) {
        static uint32_t descriptor[32];
        memcpy(descriptor, dlsym(handle, name), sizeof descriptor);
        // app.tsv A06: first two requirements are associated conformance and associated type, flags 8 then 7.
        descriptor[12] = 7; descriptor[14] = 8;
        return descriptor;
    }
    // RTLD_SELF is relative to the caller image. Keep GGApp installer lookups in GGApp's namespace.
    if (handle == RTLD_SELF && strncmp(name, "gg_", 3) == 0) return dlsym(RTLD_DEFAULT, name);
    return dlsym(handle, name);
}

static const char *wrongIvarType(Ivar ivar) {
    if (getenv("GG_FAIL_IVAR") && strcmp(ivar_getName(ivar), getenv("GG_FAIL_IVAR")) == 0) return "c";
    return ivar_getTypeEncoding(ivar);
}

static id (*originalImage)(id, SEL, id);
static id missingGlyph(id bundle, SEL selector, NSString *name) {
    return [name isEqualToString:@(getenv("GG_FAIL_GLYPH"))] ? nil : originalImage(bundle, selector, name);
}

__attribute__((constructor)) static void breakGuard(void) {
    if (getenv("GG_FAIL_GLYPH")) {
        Method method = class_getInstanceMethod(objc_getClass("NSBundle"), sel_registerName("imageForResource:"));
        if (method) originalImage = (void *)method_setImplementation(method, (IMP)missingGlyph);
    }
    const char *kind = getenv("GG_FAIL_BYTES");
    if (!kind) return;
    uint8_t *p = NULL;
    if (strcmp(kind, "A01") == 0 || strcmp(kind, "A01-mask") == 0) {
        p = dlsym(RTLD_DEFAULT, "$s7SwiftUI15SensoryFeedbackV7releaseyA2C07ReleaseD0VFZ");
        if (p) p += 0x620 + (strcmp(kind, "A01-mask") == 0 ? 24 : 0);
    } else {
        for (uint32_t i = 0; i < _dyld_image_count(); i++) {
            if (!strstr(_dyld_get_image_name(i), "/DesignLibrary.framework/")) continue;
            unsigned long size = 0;
            p = getsegmentdata((const struct mach_header_64 *)_dyld_get_image_header(i), "__TEXT", &size);
            if (p && size > 0x84678 + 6) p += 0x84678 - 13; else p = NULL;
            break;
        }
    }
    if (p) {
        mach_vm_address_t page = (uintptr_t)p & ~(uintptr_t)(vm_page_size - 1);
        if (mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) == KERN_SUCCESS) {
            *p ^= 1;
            mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
        }
    }
}

__attribute__((used, section("__DATA,__interpose"))) static struct { const void *replacement, *original; } pairs[] = {
    {(const void *)missingClass, (const void *)NSClassFromString},
    {(const void *)wrongEncoding, (const void *)method_getTypeEncoding},
    {(const void *)missingSymbol, (const void *)dlsym}
    ,{(const void *)wrongIvarType, (const void *)ivar_getTypeEncoding}
};
