// Test-only failures. No production environment flags or system methods are changed.
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <objc/runtime.h>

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
    { (const void *)checkedMethod, (const void *)class_getInstanceMethod }
};
