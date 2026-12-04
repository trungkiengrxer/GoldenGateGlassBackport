// Test-only runtime rejections. The original lock target and all unrelated APIs stay native.
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static int32_t wrongLevel(int32_t cid, uint64_t space) { return 100; }
static int32_t wrongType(int32_t cid, uint64_t space) { return 1; }
static CFArrayRef missingMembership(int32_t cid, uint32_t options, CFArrayRef windows) { return NULL; }
static void *lookup(void *handle, const char *name) {
    const char *fault = getenv("GG_TEST_HOSTING_FAULT");
    if (fault && strcmp(fault, "level") == 0 && strcmp(name, "SLSSpaceGetAbsoluteLevel") == 0) return wrongLevel;
    if (fault && strcmp(fault, "type") == 0 && strcmp(name, "SLSSpaceGetType") == 0) return wrongType;
    if (fault && strcmp(fault, "membership") == 0 && strcmp(name, "SLSCopySpacesForWindows") == 0) return missingMembership;
    return dlsym(handle, name);
}
__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } replacements[] = {
    { (const void *)lookup, (const void *)dlsym }
};
