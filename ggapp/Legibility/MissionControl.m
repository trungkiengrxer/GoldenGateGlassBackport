#import <Foundation/Foundation.h>
#import "Legibility.h"
#include <dlfcn.h>
#include <notify.h>
#include <stdatomic.h>
#include <unistd.h>

extern int gg_patch_got(const char *, void *, void *);
static const char *stateName = "com.goldengate.island.expose.state";
static const char *requestName = "com.goldengate.island.expose.request";
static int stateToken = -1, requestToken = -1;
static _Atomic uint64_t latest;
static void (*originalAdvisory)(void *, uint64_t);

static void publish(void) {
    uint64_t value = (uint64_t)(uint32_t)getpid() << 32 | atomic_load(&latest);
    if (notify_set_state(stateToken, value) == NOTIFY_STATUS_OK) notify_post(stateName);
}

static void advisory(void *transaction, uint64_t value) {
    originalAdvisory(transaction, value);
    // 25G72 Dock: 0x100221a96 / 0x10022e6e9 / 0x1002231b8 / 0x10022f8d6.
    // App Expose uses the same four advisories. 5...10 are not expose state.
    if (value < 1 || value > 4) return;
    atomic_store(&latest, value);
    publish();
}

void gg_mission_control_install(const char *imageSuffix) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
        if (version.majorVersion != 26 || version.minorVersion < 5) {
            gg_legibility_feature("mission-control-policy", NO, "requires macOS 26.5 or later in macOS 26"); return;
        }
        originalAdvisory = dlsym(RTLD_DEFAULT, "SLSTransactionSetClientAdvisory");
        if (!originalAdvisory) {
            gg_legibility_feature("mission-control-policy", NO, "missing native client advisory export"); return;
        }
        if (notify_register_check(stateName, &stateToken) != NOTIFY_STATUS_OK) {
            gg_legibility_feature("mission-control-policy", NO, "cannot register expose state"); return;
        }
        if (notify_register_dispatch(requestName, &requestToken, dispatch_get_main_queue(), ^(int token) { publish(); }) != NOTIFY_STATUS_OK) {
            notify_cancel(stateToken); stateToken = -1;
            gg_legibility_feature("mission-control-policy", NO, "cannot register expose request"); return;
        }
        int patched = gg_patch_got(imageSuffix, originalAdvisory, advisory);
        if (patched <= 0) {
            notify_cancel(stateToken); notify_cancel(requestToken); stateToken = requestToken = -1;
            gg_legibility_feature("mission-control-policy", NO, "no exclusive native client advisory import"); return;
        }
        // Installed before Dock's first transaction. A new Dock starts outside Expose.
        publish();
        gg_legibility_feature("mission-control-policy", YES, "native Dock client advisories");
    });
}
