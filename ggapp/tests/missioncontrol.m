// Production advisory forwarding and notify-state replay, without injecting a system process.
#import "../Legibility/MissionControl.m"
#include <assert.h>

static unsigned calls;
static uint64_t received;
static void nativeAdvisory(void *transaction, uint64_t value) {
    assert(transaction == (void *)42); calls++; received = value;
}
void gg_legibility_feature(const char *name, BOOL on, const char *reason) {}
int gg_patch_got(const char *suffix, void *original, void *replacement) { return 0; }

int main(void) { @autoreleasepool {
    stateName = "com.goldengate.tests.expose.state";
    assert(notify_register_check(stateName, &stateToken) == NOTIFY_STATUS_OK);
    originalAdvisory = nativeAdvisory;
    uint64_t value = 0;
    publish();
    assert(notify_get_state(stateToken, &value) == NOTIFY_STATUS_OK);
    assert(value == (uint64_t)(uint32_t)getpid() << 32);
    for (uint64_t phase = 1; phase <= 4; phase++) {
        advisory((void *)42, phase);
        assert(received == phase && calls == phase);
        assert(notify_get_state(stateToken, &value) == NOTIFY_STATUS_OK);
        assert((uint32_t)value == phase && value >> 32 == (uint32_t)getpid());
    }
    for (uint64_t phase = 5; phase <= 10; phase++) advisory((void *)42, phase);
    advisory((void *)42, UINT64_MAX);
    assert(calls == 11 && received == UINT64_MAX);
    assert(notify_get_state(stateToken, &value) == NOTIFY_STATUS_OK && (uint32_t)value == 4);
    // A consumer starting late requests a replay of the existing state, not a reset.
    publish();
    assert(notify_get_state(stateToken, &value) == NOTIFY_STATUS_OK && (uint32_t)value == 4);
    notify_cancel(stateToken);
    puts("OK  missionControl.nativeAdvisoriesForwardedUnchangedUnknownIgnoredStateReplayed");
} }
