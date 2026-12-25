// Fails if GGGlass misses a late-loaded conformer, hooks it too late, double-hooks it, or ignores its ABI.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <notify.h>
#include <assert.h>

static BOOL isHooked(Class cls, SEL selector) {
    Dl_info image = {0};
    dladdr((void *)class_getMethodImplementation(cls, selector), &image);
    return image.dli_fname && strstr(image.dli_fname, "GGGlass.dylib");
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "native")) {
            id<MTLDevice> device = MTLCreateSystemDefaultDevice();
            Class library = objc_lookUpClass("NVMTLLibrary");
            if (!library) { puts("SKIP native NVMTL library (driver absent)"); return 0; }
            assert(device && isHooked(library, @selector(newFunctionWithName:)) && "default-device driver must be hooked");
            printf("OK  native late-loaded NVMTLLibrary intercepted on %s\n", device.name.UTF8String);
            return 0;
        }
        assert(argc == 4);
        BOOL active = !strcmp(argv[3], "active");
        assert(!objc_lookUpClass("GGTestLateLibrary"));
        void *fixture = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        assert(fixture);
        Class cls = objc_lookUpClass("GGTestLateLibrary");
        assert(cls && class_conformsToProtocol(cls, @protocol(MTLLibrary)));
        BOOL (*atLoad)(void) = dlsym(fixture, "gg_test_hooked_at_load");
        // Installing from the ObjC image callback is unsafe because it holds runtimeLock. The supported boundary is
        // immediately after dlopen returns, not a shader request made inside the driver's own +load method.
        assert(atLoad && !atLoad() && "library hooks must not run inside the ObjC registration callback");
        SEL selectors[] = {@selector(newFunctionWithName:), @selector(newFunctionWithName:constantValues:error:),
            @selector(newFunctionWithName:constantValues:completionHandler:), @selector(newFunctionWithDescriptor:error:),
            @selector(newFunctionWithDescriptor:completionHandler:)};
        for (unsigned i = 0; i < sizeof selectors / sizeof *selectors; i++) assert(isHooked(cls, selectors[i]) == active);
        assert(!isHooked(objc_lookUpClass("GGTestBadLibrary"), @selector(newFunctionWithName:)));
        assert(!isHooked(objc_lookUpClass("GGTestBadLibrary"), @selector(newFunctionWithDescriptor:error:)));
        id<MTLLibrary> library = [cls new];
        assert([(id)[library newFunctionWithName:@"unrelated"] isEqual:@"unrelated"]);
        assert([(id)[library newFunctionWithName:@"constants" constantValues:[MTLFunctionConstantValues new] error:nil] isEqual:@"constants"]);
        MTLFunctionDescriptor *descriptor = [MTLFunctionDescriptor new]; descriptor.name = @"descriptor";
        assert([(id)[library newFunctionWithDescriptor:descriptor error:nil] isEqual:@"descriptor"]);
        __block unsigned calls = 0;
        [library newFunctionWithName:@"async" constantValues:[MTLFunctionConstantValues new] completionHandler:^(id<MTLFunction> fn, NSError *error) {
            assert(!error && [(id)fn isEqual:@"async"]); calls++;
        }];
        [library newFunctionWithDescriptor:descriptor completionHandler:^(id<MTLFunction> fn, NSError *error) {
            assert(!error && [(id)fn isEqual:@"descriptor"]); calls++;
        }];
        assert(calls == 2);
        id<MTLLibrary> child = [objc_lookUpClass("GGTestLateChild") new];
        assert([(id)[child newFunctionWithName:@"inherited"] isEqual:@"inherited"]);
        id<MTLLibrary> overriding = [objc_lookUpClass("GGTestLateOverride") new];
        assert([(id)[overriding newFunctionWithName:@"super"] isEqual:@"super"]);
        assert(dlopen(argv[2], RTLD_NOW | RTLD_LOCAL));
        assert(dlopen(argv[1], RTLD_NOW | RTLD_NOLOAD));
        assert(!dlopen("/nonexistent/gg-late-library.dylib", RTLD_NOW));
        assert(dlerror() && "failed dlopen must preserve the loader error");
        assert([(id)[library newFunctionWithName:@"repeat"] isEqual:@"repeat"]);
        for (unsigned i = 0; i < sizeof selectors / sizeof *selectors; i++) assert(isHooked(cls, selectors[i]) == active);
        int token; uint64_t abi = 99;
        assert(notify_register_check(getenv("GG_ABI_NAME"), &token) == NOTIFY_STATUS_OK);
        assert(notify_get_state(token, &abi) == NOTIFY_STATUS_OK && abi == 0);
        notify_cancel(token);
        printf("OK  late library %s: post-load hooks, five selectors, forwarding, inheritance, ABI rejection, repeat, loader errors and lazy activation\n", argv[3]);
    }
}
