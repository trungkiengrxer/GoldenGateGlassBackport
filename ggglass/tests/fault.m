// Test-process faults only. No production fault switches and no system image modifications.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/loader.h>
#include "../Sources/GGGlass/SkyLightTable.h"
#include "../Sources/GGGlass/NVMTLShaderABI.h"

static BOOL fault(const char *name) { return getenv("GG_FAULT") && !strcmp(getenv("GG_FAULT"), name); }
static Class faultClass(const char *name) {
    if (fault("const_missing_class") && !strcmp(name, "MTLIndexedConstantValue")) return Nil;
    return objc_getClass(name);
}
static Method faultMethod(Class cls, SEL selector) {
    if (fault("const_missing_sel") && !strcmp(class_getName(cls), "MTLIndexedConstantValue") && !strcmp(sel_getName(selector), "index")) return NULL;
    return class_getInstanceMethod(cls, selector);
}
static const char *faultEncoding(Method method) {
    if (fault("const_bad_enc") && method == class_getInstanceMethod(objc_getClass("MTLIndexedConstantValue"), sel_registerName("index")))
        return "v16@0:8";
    return method_getTypeEncoding(method);
}
static void *faultSymbol(void *handle, const char *name) {
    if (fault("missing_anchor") && !strcmp(name, "SLSMainConnectionID")) return NULL;
    return dlsym(handle, name);
}
static int faultAddress(const void *address, Dl_info *info) {
    int result = dladdr(address, info);
    if (result && fault("unknown_uuid") && address == dlsym(RTLD_DEFAULT, "SLSMainConnectionID")) {
        const struct mach_header_64 *h = info->dli_fbase;
        static NSMutableData *view;
        view = [NSMutableData dataWithBytes:h length:sizeof(*h) + h->sizeofcmds];
        struct load_command *lc = (void *)((struct mach_header_64 *)view.mutableBytes + 1);
        for (uint32_t i = 0; i < h->ncmds; i++) {
            if (lc->cmd == LC_UUID) memset(((struct uuid_command *)lc)->uuid, 0, 16);
            lc = (void *)((uint8_t *)lc + lc->cmdsize);
        }
        info->dli_fbase = (void *)view.bytes;
    }
    return result;
}
#define INTERPOSE(replacement, original) \
    __attribute__((used, section("__DATA,__interpose"))) static const struct { const void *a, *b; } interpose_##replacement = \
        {(const void *)(unsigned long)&replacement, (const void *)(unsigned long)&original}
INTERPOSE(faultClass, objc_getClass);
INTERPOSE(faultMethod, class_getInstanceMethod);
INTERPOSE(faultEncoding, method_getTypeEncoding);
INTERPOSE(faultSymbol, dlsym);
INTERPOSE(faultAddress, dladdr);
// Observe the real image through this interposer's unredirected imports after the feature check.
__attribute__((visibility("default"))) int gg_test_mig_cell_unchanged(void) {
    Dl_info info = {0};
    const GGSkyLightProfile *profile = NULL;
    const uint8_t *text, *dc; size_t ts, ds;
    if (!dladdr(dlsym(RTLD_DEFAULT,"SLSMainConnectionID"), &info) ||
        !ggSkyLightSegments(info.dli_fbase,&profile,&text,&ts,&dc,&ds)) return -1;
    return *(const uintptr_t *)(dc+profile->cell) == (uintptr_t)(text+profile->xpost);
}
static id<MTLDevice> faultDevice(void) {
    if (getenv("GG_FAULT_DEVICE_MARKER")) {
        FILE *file = fopen(getenv("GG_FAULT_DEVICE_MARKER"), "a");
        if (file) { fputs("device\n", file); fclose(file); }
    }
    return MTLCreateSystemDefaultDevice();
}
INTERPOSE(faultDevice, MTLCreateSystemDefaultDevice);

@interface GGReflectionFault : NSProxy
@property(nonatomic, strong) id target;
@property(nonatomic, copy) NSString *kind;
+ (id)wrap:(id)target kind:(NSString *)kind;
@end
@implementation GGReflectionFault
+ (id)wrap:(id)target kind:(NSString *)kind {
    GGReflectionFault *proxy = [GGReflectionFault alloc]; proxy.target = target; proxy.kind = kind; return proxy;
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector { return [_target methodSignatureForSelector:selector]; }
- (void)forwardInvocation:(NSInvocation *)invocation { [invocation invokeWithTarget:_target]; }
- (NSArray *)fragmentBindings {
    NSMutableArray *bindings = [NSMutableArray array];
    for (id<MTLBinding> b in [_target fragmentBindings]) {
        if (![_kind isEqual:@"fixed_extra_binding"] && b.type == MTLBindingTypeBuffer && b.index == ([_kind isEqual:@"glass_abi"] ? 1 : 0))
            [bindings addObject:[GGReflectionFault wrap:b kind:_kind]];
        else [bindings addObject:b];
        if ([_kind isEqual:@"fixed_extra_binding"] && b.type == MTLBindingTypeBuffer && b.index == 0)
            [bindings addObject:[GGReflectionFault wrap:b kind:_kind]];
    }
    return bindings;
}
- (NSUInteger)index { return [_target index] + ([_kind isEqual:@"fixed_extra_binding"] ? 8 : 0); }
- (NSUInteger)bufferDataSize { return [_target bufferDataSize] + (([_kind isEqual:@"fixed_member"] || [_kind isEqual:@"fixed_nested_member"] || [_kind hasSuffix:@"_variant_member"]) ? 0 : 1); }
- (MTLStructType *)bufferStructType { return [GGReflectionFault wrap:[_target bufferStructType] kind:_kind]; }
- (MTLStructMember *)memberByName:(NSString *)name {
    id member = [_target memberByName:name];
    BOOL wrap = (([_kind isEqual:@"fixed_member"] || [_kind hasSuffix:@"_variant_member"]) && [name isEqual:@"layout"]) ||
        ([_kind isEqual:@"fixed_nested_member"] && ([name isEqual:@"images"] || [name isEqual:@"color_opcodes"]));
    return wrap ? [GGReflectionFault wrap:member kind:_kind] : member;
}
- (MTLArrayType *)arrayType { return [GGReflectionFault wrap:[_target arrayType] kind:_kind]; }
- (MTLStructType *)elementStructType { return [GGReflectionFault wrap:[_target elementStructType] kind:_kind]; }
- (NSUInteger)offset { return [_target offset] + (([_kind isEqual:@"fixed_nested_member"] && [[_target name] isEqual:@"images"]) ? 0 : 1); }
@end

typedef id (*NewPSO)(id, SEL, MTLRenderPipelineDescriptor *, MTLPipelineOption, MTLAutoreleasedRenderPipelineReflection *, NSError **) __attribute__((ns_returns_retained));
static NewPSO originalPSO;
static id faultPSO(id self, SEL sel, MTLRenderPipelineDescriptor *descriptor, MTLPipelineOption options,
                   MTLAutoreleasedRenderPipelineReflection *reflection, NSError **error) __attribute__((ns_returns_retained));
static id faultPSO(id self, SEL sel, MTLRenderPipelineDescriptor *descriptor, MTLPipelineOption options,
                   MTLAutoreleasedRenderPipelineReflection *reflection, NSError **error) {
    id result = originalPSO(self, sel, descriptor, options, reflection, error);
    NSString *kind = @(getenv("GG_FAULT") ?: "");
    BOOL applies = [kind isEqual:@"glass_abi"] ? [descriptor.fragmentFunction.name hasPrefix:@"glass_"] :
        ([kind isEqual:@"fixed_abi"] || [kind isEqual:@"fixed_member"] || [kind isEqual:@"fixed_nested_member"] || [kind isEqual:@"fixed_extra_binding"]) && [descriptor.fragmentFunction.name hasPrefix:@"fixed_frag_"];
    if ([kind isEqual:@"lph_cpf_variant_member"]) applies = [descriptor.fragmentFunction.name isEqual:@"fixed_frag_lph_cpf"];
    if ([kind isEqual:@"lpf_cpf_variant_member"]) applies = [descriptor.fragmentFunction.name isEqual:@"fixed_frag_lpf_cpf"];
    if (result && reflection && *reflection && applies) {
        if ([kind hasSuffix:@"_variant_member"]) printf("variant-reflection-fault=%s\n",descriptor.fragmentFunction.name.UTF8String);
        if ([kind isEqual:@"fixed_extra_binding"]) for (id<MTLBinding> b in (*reflection).fragmentBindings) {
            printf("fixed-binding name=%s kind=%lu index=%lu access=%lu", b.name.UTF8String, (unsigned long)b.type, (unsigned long)b.index, (unsigned long)b.access);
            if (b.type == MTLBindingTypeBuffer) printf(" type=%lu size=%lu alignment=%lu", (unsigned long)[(id<MTLBufferBinding>)b bufferDataType], (unsigned long)[(id<MTLBufferBinding>)b bufferDataSize], (unsigned long)[(id<MTLBufferBinding>)b bufferAlignment]);
            puts("");
        }
        *reflection = [GGReflectionFault wrap:*reflection kind:kind];
    }
    return result;
}
// Called by host after device creation and before its first function request.
__attribute__((visibility("default"))) void gg_install_reflection_fault(id<MTLDevice> device) {
    if (!fault("glass_abi") && !fault("fixed_abi") && !fault("fixed_member") && !fault("fixed_nested_member") && !fault("fixed_extra_binding") &&
        !fault("lph_cpf_variant_member") && !fault("lpf_cpf_variant_member")) return;
    if (object_getClass(device) == objc_lookUpClass("NVMTLDevice")) return; // Its ABI backend verifies library inputs, not incomplete reflection.
    Method method = class_getInstanceMethod(object_getClass(device), @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:));
    originalPSO = (NewPSO)method_setImplementation(method, (IMP)faultPSO);
}

// Preserve every feature-isolation fault on NVMTL by changing the proof's real input instead of forging metadata the
// driver cannot supply. A valid IR comment changes the fingerprint without breaking Apple's original shader fallback.
__attribute__((visibility("default"))) void gg_install_library_fault(id<MTLLibrary> library) {
    if (!ggIsNVMTLLibrary(library)) return;
    NSString *name = nil;
    if (fault("glass_abi")) name = @"glass_background_sdf_lpf";
    if (fault("fixed_abi") || fault("fixed_member") || fault("fixed_nested_member") || fault("fixed_extra_binding")) name = @"fixed_frag_lph_cph";
    if (fault("lph_cpf_variant_member")) name = @"fixed_frag_lph_cpf";
    if (fault("lpf_cpf_variant_member")) name = @"fixed_frag_lpf_cpf";
    if (!name) return;
    NSDictionary *original = ggNVMTLDictionary(library, "_airs");
    NSCAssert(original[name], @"missing fault input");
    NSMutableDictionary *inputs = [NSMutableDictionary dictionary];
    for (NSNumber *group in @[@NO, @YES]) for (NSString *key in ggNVMTLShaderNames(group.boolValue)) inputs[key] = original[key];
    inputs[name] = [original[name] stringByAppendingString:@"\n; GG ABI test input fault\n"];
    object_setIvar(library, class_getInstanceVariable(object_getClass(library), "_airs"), inputs);
    printf("source-fingerprint-fault=%s\n", name.UTF8String);
}
