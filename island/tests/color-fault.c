// Test-only failures. No production environment flags or system methods are changed.
#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <objc/runtime.h>

static void *lookup(void *handle, const char *name) {
    const char *fault = getenv("GG_TEST_COLOR_FAULT");
    if (fault && strstr(name, "$s7SwiftUI") && (strstr(name, "_ColorMatrix") || strstr(name, "_colorMatrix"))) {
        if (strcmp(fault, "symbol") == 0) return NULL;
        if (strcmp(name, "$s7SwiftUI12_ColorMatrixVN") == 0) {
            // island.tsv I19._ColorMatrix.layout: corrupt only the expected 80-byte size to 64.
            static uintptr_t witness[12] = { [8] = 64, [9] = 80, [10] = 0x20003 };
            static uintptr_t metadata[2];
            metadata[0] = (uintptr_t)witness;
            return &metadata[1];
        }
    }
    return dlsym(handle, name);
}

extern void colorMatrix(void) __asm__("_$s7SwiftUI4ViewPAAE12_colorMatrixyQrAA06_ColorE0VF");
extern void colorMatrixInit(void) __asm__("_$s7SwiftUI12_ColorMatrixVACycfC");
static void unexpectedColorMatrix(void) {
    fputs("FAIL feature.artworkCalledDisabledSPI\n", stderr);
    abort();
}

static void unusedMethod(void) {}
static Method checkedMethod(Class cls, SEL selector) {
    if (getenv("GG_TEST_VOICE_FAULT") && cls && strcmp(class_getName(cls), "LNAction") == 0 &&
        strcmp(sel_getName(selector), "initWithIdentifier:mangledTypeName:openAppWhenRun:parameters:") == 0) {
        static Method wrong;
        if (!wrong) {
            Class fixture = objc_allocateClassPair(objc_getClass("NSObject"), "GGIslandWrongActionMethod", 0);
            class_addMethod(fixture, sel_registerName("wrongAction"), (IMP)unusedMethod, "v16@0:8");
            objc_registerClassPair(fixture);
            wrong = class_getInstanceMethod(fixture, sel_registerName("wrongAction"));
        }
        return wrong;
    }
    return class_getInstanceMethod(cls, selector);
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } replacements[] = {
    { (const void *)lookup, (const void *)dlsym },
    { (const void *)checkedMethod, (const void *)class_getInstanceMethod },
    { (const void *)unexpectedColorMatrix, (const void *)colorMatrix },
    { (const void *)unexpectedColorMatrix, (const void *)colorMatrixInit }
};
