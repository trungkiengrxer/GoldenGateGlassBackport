// Maintained no-window contract checks for the real NVMTL library input, not the file on disk.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include "../Sources/GGGlass/ShaderABI.h"
#include "../Sources/GGGlass/NVMTLShaderABI.h"

int main(int argc, const char **argv) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        Class driver = objc_lookUpClass("NVMTLDevice");
        if (!driver || object_getClass(device) != driver) { puts("SKIP NVMTL input ABI (driver absent)"); return 0; }
        if (argc == 3 && !strcmp(argv[1], "--fingerprints")) {
            for (NSString *dir in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(argv[2]) error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
                if (![dir hasPrefix:@"macos26."] || [dir hasSuffix:@"-supplemental"]) continue;
                @autoreleasepool {
                    NSString *build = [dir componentsSeparatedByString:@"-"].lastObject;
                    NSString *base = [@(argv[2]) stringByAppendingPathComponent:dir];
                    NSString *path = [build isEqual:@"25G72"] ? [base stringByAppendingPathComponent:@"QuartzCore-default.metallib.air64"] :
                        [base stringByAppendingPathComponent:[NSString stringWithFormat:@"bin/%@__MacOS/System/Library/Frameworks/QuartzCore.framework/Versions/A/Resources/default.metallib", build]];
                    id<MTLLibrary> input = [device newLibraryWithURL:[NSURL fileURLWithPath:path] error:nil];
                    NSString *why = nil;
                    NSString *glass = ggNVMTLFingerprint(input, NO, &why), *highlight = ggNVMTLFingerprint(input, YES, &why);
                    printf("%s glass=%s highlight=%s error=%s\n", build.UTF8String, glass.UTF8String ?: "missing", highlight.UTF8String ?: "missing", why.UTF8String ?: "none");
                    if (!glass || !highlight || ggCheckNVMTLShaders(input, NO) || ggCheckNVMTLShaders(input, YES)) return 1;
                }
            }
            return 0;
        }
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithURL:[NSURL fileURLWithPath:@"/System/Library/Frameworks/QuartzCore.framework/Versions/A/Resources/default.metallib"] error:&error];
        if (!library) { printf("FAIL native library load: %s\n", error.localizedDescription.UTF8String); return 1; }
        for (const char **name = (const char *[]){"_fns", "_airs", "_stages", NULL}; *name; name++) {
            Ivar ivar = class_getInstanceVariable(object_getClass(library), *name);
            id value = ivar ? object_getIvar(library, ivar) : nil;
            printf("input %s encoding=%s class=%s entries=%lu\n", *name, ivar ? ivar_getTypeEncoding(ivar) : "missing",
                   object_getClassName(value), (unsigned long)([value isKindOfClass:NSDictionary.class] ? [value count] : 0));
        }
        IMP constants = class_getMethodImplementation(object_getClass(library), @selector(newFunctionWithName:constantValues:error:));
        IMP byName = class_getMethodImplementation(object_getClass(library), @selector(newFunctionWithName:));
        NSString *glass = ggCheckGlassShaders(library, constants);
        NSString *highlight = ggCheckHighlightShaders(library, constants, byName);
        printf("%s NVMTL glass input ABI (%s)\n", glass ? "FAIL" : "OK ", (glass ?: @"checks passed").UTF8String);
        printf("%s NVMTL highlight input ABI (%s)\n", highlight ? "FAIL" : "OK ", (highlight ?: @"checks passed").UTF8String);
        if (glass || highlight) return 1;
        for (const char **field = (const char *[]){"_fns", "_airs", "_stages", NULL}; *field; field++) {
            Ivar ivar = class_getInstanceVariable(object_getClass(library), *field);
            NSDictionary *original = object_getIvar(library, ivar);
            NSMutableDictionary *inputs = [NSMutableDictionary dictionary];
            for (NSNumber *group in @[@NO, @YES]) for (NSString *name in ggNVMTLShaderNames(group.boolValue)) inputs[name] = original[name];
            object_setIvar(library, ivar, inputs);
            assert(!ggCheckNVMTLShaders(library, NO) && !ggCheckNVMTLShaders(library, YES));
            for (NSNumber *group in @[@NO, @YES]) {
                BOOL fixed = group.boolValue;
                NSString *name = fixed ? @"fixed_frag_lph_cpf" : @"glass_background_sdf_lpf";
                id saved = inputs[name];
                if ([saved isKindOfClass:NSData.class]) {
                    NSMutableData *changed = [saved mutableCopy]; ((uint8_t *)changed.mutableBytes)[0] ^= 1; inputs[name] = changed;
                } else inputs[name] = [saved stringByAppendingString:@"changed"];
                assert(ggCheckNVMTLShaders(library, fixed) && "changed input must be rejected");
                assert(!ggCheckNVMTLShaders(library, !fixed) && "other feature must remain valid");
                [inputs removeObjectForKey:name];
                assert(ggCheckNVMTLShaders(library, fixed) && "missing input must be rejected");
                inputs[name] = saved;
                assert(!ggCheckNVMTLShaders(library, fixed));
            }
            object_setIvar(library, ivar, @"not a dictionary");
            assert(ggCheckNVMTLShaders(library, NO) && ggCheckNVMTLShaders(library, YES));
            object_setIvar(library, ivar, original);
            printf("OK  %s: changed and missing glass/highlight inputs reject independently; invalid dictionary rejects\n", *field);
        }
        Class originalClass = object_getClass(library);
        Class unknown = objc_allocateClassPair(originalClass, "GGUnknownNVMTLLibrary", 0); assert(unknown);
        objc_registerClassPair(unknown); object_setClass(library, unknown);
        assert(ggIsNVMTLLibrary(library) && ggCheckNVMTLShaders(library, NO) && ggCheckNVMTLShaders(library, YES));
        object_setClass(library, originalClass);
        assert(!ggCheckNVMTLShaders(library, NO) && !ggCheckNVMTLShaders(library, YES));
        puts("OK  unknown driver subclass rejects; original class and inputs remain valid");
        if (argc == 2 && !strcmp(argv[1], "--replacement")) {
            assert([[library newFunctionWithName:@"glass_background_sdf_lpf"].name isEqual:@"gg27_glass_background_sdf_lpf"]);
            id<MTLLibrary> other = [device newLibraryWithURL:[NSURL fileURLWithPath:@"/System/Library/Frameworks/QuartzCore.framework/Versions/A/Resources/default.metallib"] error:nil];
            assert(other && other != library);
            for (id<MTLLibrary> input in @[other, library]) {
                Ivar ivar = class_getInstanceVariable(object_getClass(input), "_airs");
                NSDictionary *saved = object_getIvar(input, ivar);
                NSMutableDictionary *changed = [NSMutableDictionary dictionary];
                for (NSNumber *group in @[@NO, @YES]) for (NSString *name in ggNVMTLShaderNames(group.boolValue)) changed[name] = saved[name];
                changed[@"glass_background_sdf_lpf"] = [saved[@"glass_background_sdf_lpf"] stringByAppendingString:@"\n; changed input\n"];
                object_setIvar(input, ivar, changed);
                assert([[input newFunctionWithName:@"glass_background_sdf_lpf"].name isEqual:@"glass_background_sdf_lpf"] && "another library or changed dictionary cannot inherit a valid proof");
                object_setIvar(input, ivar, saved);
                assert([[input newFunctionWithName:@"glass_background_sdf_lpf"].name isEqual:@"gg27_glass_background_sdf_lpf"]);
            }
            puts("OK  replacement requires each library's own proof; changed dictionary invalidates cached proof");
        }
        return 0;
    }
}
