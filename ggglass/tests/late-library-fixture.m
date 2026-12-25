// Synthetic late-loaded Metal driver. No device, pipeline, window or GPU work.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <dlfcn.h>

#ifdef GG_LATE_SECOND_IMAGE
@interface GGTestLaterImage : NSObject @end
@implementation GGTestLaterImage @end
#else
static BOOL hookedAtLoad;
@interface GGTestLateLibrary : NSObject <MTLLibrary> @end
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wprotocol"
@implementation GGTestLateLibrary
@dynamic label, device, functionNames, type, installName;
+ (void)load {
    Dl_info image = {0};
    dladdr((void *)class_getMethodImplementation(self, @selector(newFunctionWithName:)), &image);
    hookedAtLoad = image.dli_fname && strstr(image.dli_fname, "GGGlass.dylib");
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name { return (id)name; }
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values error:(NSError **)error {
    return (id)name;
}
- (void)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values
        completionHandler:(void (^)(id<MTLFunction>, NSError *))done { done((id)name, nil); }
- (id<MTLFunction>)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor error:(NSError **)error { return (id)descriptor.name; }
- (void)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor
        completionHandler:(void (^)(id<MTLFunction>, NSError *))done { done((id)descriptor.name, nil); }
@end
@interface GGTestLateChild : GGTestLateLibrary @end
@implementation GGTestLateChild @end
@interface GGTestLateOverride : GGTestLateLibrary @end
@implementation GGTestLateOverride
- (id<MTLFunction>)newFunctionWithName:(NSString *)name { return [super newFunctionWithName:name]; }
@end
// One bad encoding must leave the whole conformer untouched, including its valid selector.
@interface GGTestBadLibrary : NSObject <MTLLibrary> @end
#pragma clang diagnostic ignored "-Wmismatched-parameter-types"
@implementation GGTestBadLibrary
@dynamic label, device, functionNames, type, installName;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name { return (id)name; }
- (id<MTLFunction>)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor error:(id)error { return (id)descriptor.name; }
@end
#pragma clang diagnostic pop
BOOL gg_test_hooked_at_load(void) { return hookedAtLoad; }
#endif
