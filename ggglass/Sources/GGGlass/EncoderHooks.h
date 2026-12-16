#pragma once
#import <objc/runtime.h>
#import <os/lock.h>
#include <stdatomic.h>

// Three one-shot installers register at most 22 device/encoder methods combined.
// Entries are immutable once published, including while diagnostics are installed.
typedef struct {
    Class cls;
    SEL sel;
    IMP original;
} GGEncoderHook;
static GGEncoderHook gEncoderHooks[32];
static _Atomic unsigned gEncoderCount;

static inline IMP ggEncoderOriginal(__unsafe_unretained id obj, SEL sel) {
    unsigned n = atomic_load_explicit(&gEncoderCount, memory_order_acquire);
    for (Class c = object_getClass(obj); c; c = class_getSuperclass(c)) {
        for (unsigned i = 0; i < n; ++i) {
            const GGEncoderHook *h = &gEncoderHooks[i];
            if (h->sel == sel && h->cls == c) return h->original;
        }
    }
    return NULL;
}

static BOOL ggHookClass(Class c, SEL sel, IMP hook) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) return NO;
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&lock);
    unsigned n = atomic_load_explicit(&gEncoderCount, memory_order_relaxed);
    BOOL install = n < sizeof gEncoderHooks / sizeof gEncoderHooks[0];
    for (unsigned i = 0; i < n; ++i) {
        if (gEncoderHooks[i].cls == c && gEncoderHooks[i].sel == sel) install = NO;
    }
    IMP original = method_getImplementation(m);
    // A subclass may already inherit our hook. Never save it as its own original.
    if (original == hook) install = NO;
    if (install) {
        gEncoderHooks[n] = (GGEncoderHook){c, sel, original};
        atomic_store_explicit(&gEncoderCount, n + 1, memory_order_release);
        // Override inherited methods locally, leaving the superclass untouched.
        if (!class_addMethod(c, sel, hook, method_getTypeEncoding(m))) method_setImplementation(m, hook);
    }
    os_unfair_lock_unlock(&lock);
    return install;
}
