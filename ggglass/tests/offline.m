// Maintained, read-only compatibility checks against retained Apple images and AIR metadata.
#import <Foundation/Foundation.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#include "../Sources/GGGlass/SkyLightTable.h"
#include "../Sources/GGGlass/ShaderABI.h"

static int failures, checks;
static void expect(BOOL ok, NSString *label) {
    printf("%s %s\n", ok ? "OK " : "FAIL", label.UTF8String); checks++; if (!ok) failures++;
}
static NSString *readText(NSString *path) { return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]; }
static NSString *nm(NSString *path) {
    NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/nm"];
    task.arguments = @[@"-an", path]; NSPipe *pipe = [NSPipe pipe]; task.standardOutput = pipe; task.standardError = [NSFileHandle fileHandleWithNullDevice];
    if (![task launchAndReturnError:nil]) return @"";
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile]; [task waitUntilExit];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
}
static uint64_t symbol(NSString *symbols, NSString *name) {
    for (NSString *line in [symbols componentsSeparatedByString:@"\n"]) if ([line hasSuffix:[@" " stringByAppendingString:name]]) {
        unsigned long long value = 0; NSScanner *s = [NSScanner scannerWithString:line]; [s scanHexLongLong:&value]; return value;
    }
    return 0;
}
static const uint8_t *bytesAt(NSData *data, uint64_t address, size_t length) {
    const struct mach_header_64 *h = data.bytes;
    if (data.length < sizeof(*h) || h->magic != MH_MAGIC_64 || sizeof(*h) + h->sizeofcmds > data.length) return NULL;
    const struct load_command *lc = (const void *)(h + 1);
    for (unsigned i = 0; i < h->ncmds; i++) {
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *s = (const void *)lc;
            if (address >= s->vmaddr && address - s->vmaddr <= s->filesize && length <= s->filesize - (address - s->vmaddr)) {
                uint64_t offset = s->fileoff + address - s->vmaddr;
                if (offset <= data.length && length <= data.length - offset) return (const uint8_t *)data.bytes + offset;
            }
        }
        lc = (const void *)((const uint8_t *)lc + lc->cmdsize);
    }
    return NULL;
}
static BOOL method(NSData *data, uint64_t list, size_t offset, const char *encoding) {
    const uint8_t *record = bytesAt(data, list + offset, 12);
    if (!record) return NO;
    int32_t rel; memcpy(&rel, record + 4, 4);
    const uint8_t *type = bytesAt(data, list + offset + 4 + rel, strlen(encoding) + 1);
    return type && !memcmp(type, encoding, strlen(encoding) + 1);
}
static BOOL leaf(NSString *ir, NSString *name, NSUInteger offset, NSString *type) {
    NSDictionary *sizes = @{@"float":@4,@"float2":@8,@"float4":@16,@"half":@2,@"half2":@4,@"half4":@8,
                            @"uchar":@1,@"uchar2":@2,@"uchar4":@4,@"bool":@1,@"char":@1};
    NSNumber *size = sizes[type];
    NSString *token = [NSString stringWithFormat:@"i32 %lu, i32 %@, i32 0, !\"%@\", !\"%@\"", (unsigned long)offset, size, type, name];
    return size && [ir containsString:token];
}
static BOOL manifestMembers(NSString *ir, NSArray *members) {
    for (NSDictionary *m in members) {
        if (m[@"members"]) { if (!manifestMembers(ir, m[@"members"])) return NO; }
        else if (!leaf(ir, m[@"name"], [m[@"offset"] unsignedIntegerValue], m[@"type"])) return NO;
    }
    return YES;
}
static NSString *bindingLine(NSString *ir, NSString *kind, NSNumber *index, NSString *name) {
    NSString *k = [NSString stringWithFormat:@"!\"air.%@\"", kind];
    NSString *slot = [NSString stringWithFormat:@"!\"air.location_index\", i32 %@, i32 1,", index];
    NSString *arg = [NSString stringWithFormat:@"!\"air.arg_name\", !\"%@\"", name];
    for (NSString *line in [ir componentsSeparatedByString:@"\n"])
        if ([line containsString:k] && [line containsString:slot] && [line containsString:arg]) return line;
    return nil;
}
static void checkLibrary(id<MTLDevice> device, NSString *path, NSString *build) {
    if (!device) { expect(NO, @"Metal device required for retained library reflection"); return; }
    NSError *error = nil;
    id<MTLLibrary> library = [device newLibraryWithURL:[NSURL fileURLWithPath:path] error:&error];
    expect(library != nil, [NSString stringWithFormat:@"%@ retained metallib load %@", build, error.localizedDescription ?: @""]);
    if (!library) return;
    IMP original = class_getMethodImplementation(object_getClass(library), @selector(newFunctionWithName:constantValues:error:));
    IMP byName = class_getMethodImplementation(object_getClass(library), @selector(newFunctionWithName:));
    NSString *glassFailure = library ? ggCheckGlassShaders(library, original) : @"library unavailable";
    NSString *fixedFailure = library ? ggCheckHighlightShaders(library, original, byName) : @"library unavailable";
    expect(!glassFailure, [NSString stringWithFormat:@"%@ exact glass reflection G10-G25/G31 (%@)", build, glassFailure ?: @"checks passed"]);
    expect(!fixedFailure, [NSString stringWithFormat:@"%@ exact fixed reflection G26-G29 (%@)", build, fixedFailure ?: @"checks passed"]);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 3 && !strcmp(argv[1], "--library")) {
            checkLibrary(MTLCreateSystemDefaultDevice(), @(argv[2]), @"candidate");
            return failures ? 1 : 0;
        }
        NSString *repo = argc > 1 ? @(argv[1]) : @".";
        NSString *root = argc > 2 ? @(argv[2]) : [repo stringByAppendingPathComponent:@"apple-bin"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:root]) { puts("SKIP offline GLASS (apple-bin absent)"); return 0; }
        NSDictionary *abi = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[repo stringByAppendingPathComponent:@"abi/glass-abi-25G72.json"]] options:0 error:nil];
        NSArray *tsv = [readText([repo stringByAppendingPathComponent:@"docs/multi-build/glass.tsv"]) componentsSeparatedByString:@"\n"];
        id<MTLDevice> device = getenv("GG_OFFLINE_NO_DEVICE") ? nil : MTLCreateSystemDefaultDevice();
        if (!device) puts("NOTE Metal device unavailable; retained-image and AIR assertions still run");
        int builds = 0;
        for (NSString *dir in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil]) {
            if (![dir hasPrefix:@"macos26."] || [dir hasSuffix:@"-supplemental"]) continue;
            @autoreleasepool {
            builds++;
            NSString *base = [root stringByAppendingPathComponent:dir], *build = [[dir componentsSeparatedByString:@"-"] lastObject];
            NSString *skyPath = [base stringByAppendingPathComponent:@"dyld-extract/SkyLight/SkyLight"];
            if (![[NSFileManager defaultManager] fileExistsAtPath:skyPath]) skyPath = [base stringByAppendingPathComponent:@"dyld-extract/SkyLight"];
            expect(symbol(nm(skyPath),@"_SLSMainConnectionID") != 0,[build stringByAppendingString:@" SkyLight C anchor G07"]);
            NSString *supplemental = [base stringByAppendingString:@"-supplemental"];
            NSString *metal = [base stringByAppendingPathComponent:@"dyld-extract/Metal/Metal"];
            if (![[NSFileManager defaultManager] fileExistsAtPath:metal]) metal = [supplemental stringByAppendingPathComponent:@"dyld-extract/Metal/Metal"];
            NSData *image = [NSData dataWithContentsOfFile:metal options:NSDataReadingMappedIfSafe error:nil];
            NSString *symbols = nm(metal);
            uint64_t c = symbol(symbols, @"__OBJC_$_INSTANCE_METHODS__MTLLibrary");
            uint64_t p = symbol(symbols, @"__OBJC_$_PROTOCOL_INSTANCE_METHODS_MTLLibrary");
            // glass.tsv G33-G37 per build, exact class/protocol records from bounded evidence supplement.
            const struct {size_t c,p; const char *encoding;} methods[] = {
                {0xb0,0x5c,"@24@0:8@16"},{0xc8,0x74,"@40@0:8@16@24^@32"},{0xbc,0x68,"v40@0:8@16@24@?32"},
                {0xa4,0x50,"@32@0:8@16^@24"},{0x8c,0x44,"v32@0:8@16@?24"}};
            BOOL libraryOK = c && p;
            for (size_t i=0;i<5;i++) libraryOK &= method(image,c,methods[i].c,methods[i].encoding) && method(image,p,methods[i].p,methods[i].encoding);
            expect(libraryOK, [build stringByAppendingString:@" MTLLibrary class/protocol encodings G33-G37"]);
            uint64_t f = symbol(symbols,@"__OBJC_$_INSTANCE_METHODS_MTLFunctionConstantValuesInternal"),
                indexed = symbol(symbols,@"__OBJC_$_INSTANCE_METHODS_MTLIndexedConstantValue"),
                named = symbol(symbols,@"__OBJC_$_INSTANCE_METHODS_MTLNamedConstantValue");
            // glass.tsv G38 per build, all eight exact encoding records, independent of cached metadata text.
            BOOL accessors = f && indexed && named && method(image,f,0x8c,"@16@0:8") && method(image,f,0x98,"@16@0:8") &&
                method(image,indexed,0x20,"^v16@0:8") && method(image,indexed,0x2c,"Q16@0:8") && method(image,indexed,0x44,"Q16@0:8") &&
                method(image,named,0x20,"@16@0:8") && method(image,named,0x2c,"^v16@0:8") && method(image,named,0x38,"Q16@0:8");
            expect(accessors,[build stringByAppendingString:@" constantAccessors=on G38"]);
            BOOL accessorBytes = NO;
            for (NSString *row in tsv) {
                NSArray *columns = [row componentsSeparatedByString:@"\t"];
                if (columns.count != 12 || ![columns[0] isEqual:build] || ![columns[3] isEqual:@"G30:PrivateConstantAccessors"]) continue;
                NSMutableDictionary *addresses = [NSMutableDictionary dictionary];
                for (NSString *part in [columns[5] componentsSeparatedByString:@";"]) {
                    NSArray *pair = [part componentsSeparatedByString:@":"];
                    unsigned long long address = 0;
                    if (pair.count == 2 && [[NSScanner scannerWithString:pair[1]] scanHexLongLong:&address]) addresses[pair[0]] = @(address);
                }
                NSArray *patterns = [columns[8] componentsSeparatedByString:@";"];
                NSString *arrays = [[patterns.firstObject componentsSeparatedByString:@":"] lastObject];
                NSString *getters = [[patterns.lastObject componentsSeparatedByString:@":"] lastObject];
                const uint8_t *a = bytesAt(image, [addresses[@"named"] unsignedLongLongValue], 28);
                const uint8_t *n = bytesAt(image, [addresses[@"namedGetters"] unsignedLongLongValue], 30);
                const uint8_t *i = bytesAt(image, [addresses[@"indexedGetters"] unsignedLongLongValue], 30);
                accessorBytes = arrays.length == 56 && getters.length == 60 && a && n && i &&
                    ggSkyLightHex(a, arrays.UTF8String, NULL, 0) && ggSkyLightHex(n, getters.UTF8String, NULL, 0) && ggSkyLightHex(i, getters.UTF8String, NULL, 0);
            }
            expect(accessorBytes,[build stringByAppendingString:@" constant accessor 88 native bytes G30"]);
            NSString *irRoot = [base stringByAppendingPathComponent:@"QuartzCore-air-modules"];
            NSMutableDictionary *modules = [NSMutableDictionary dictionary];
            for (NSString *leafName in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:irRoot error:nil]) {
                if (![leafName.pathExtension isEqual:@"ll"]) continue;
                NSString *ir = readText([irRoot stringByAppendingPathComponent:leafName]);
                NSRange start = [ir rangeOfString:@"source_filename = \""];
                if (start.location == NSNotFound) continue;
                NSString *tail = [ir substringFromIndex:NSMaxRange(start)];
                NSString *name = [[tail componentsSeparatedByString:@"\""] firstObject];
                if (name && ir) modules[name] = ir;
            }
            // Reference four lph/fixed modules are retained in the supplemental directory.
            NSString *extra = [supplemental stringByAppendingPathComponent:@"QuartzCore-air-modules"];
            for (NSString *file in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:extra error:nil]) {
                if (![file.pathExtension isEqual:@"ll"]) continue;
                NSString *ir = readText([extra stringByAppendingPathComponent:file]); NSRange r = [ir rangeOfString:@"source_filename = \""];
                if (r.location != NSNotFound) modules[[[[ir substringFromIndex:NSMaxRange(r)] componentsSeparatedByString:@"\""] firstObject]] = ir;
            }
            BOOL glass = libraryOK;
            for (NSString *name in abi[@"reflection"]) {
                NSString *ir = modules[name]; NSDictionary *entry = abi[@"reflection"][name]; BOOL good = ir != nil;
                for (NSDictionary *binding in entry[@"fragmentBindings"]) {
                    NSString *line = bindingLine(ir, binding[@"kind"], binding[@"index"], binding[@"name"]);
                    good &= line != nil;
                    if ([binding[@"kind"] isEqual:@"buffer"]) {
                        NSString *size = [NSString stringWithFormat:@"!\"air.buffer_size\", i32 %@", binding[@"size"]];
                        good &= [line containsString:size] && [line containsString:@"!\"air.read\""] && manifestMembers(ir,binding[@"members"] ?: @[]);
                        if (![binding[@"dataType"] isEqual:@"struct"])
                            good &= [line containsString:[NSString stringWithFormat:@"!\"air.arg_type_name\", !\"%@\"", binding[@"dataType"]]];
                    } else {
                        good &= [line containsString:[NSString stringWithFormat:@"!\"texture2d<%@, sample>\"", binding[@"dataType"]]] &&
                            [line containsString:@"!\"air.sample\""];
                    }
                }
                // G31: buffer slot 28 must remain free in every background fragment.
                if ([name hasPrefix:@"glass_background_"]) {
                    for (NSString *line in [ir componentsSeparatedByString:@"\n"])
                        if ([line containsString:@"!\"air.buffer\""] && [line containsString:@"!\"air.location_index\", i32 28,"]) good = NO;
                }
                expect(good,[NSString stringWithFormat:@"%@ %@ AIR exact uniform members G10-G21/G31",build,name]); glass &= good;
            }
            for (NSString *name in @[@"sdf_filter_vert_lpf",@"sdf_filter_vert_lph",@"variable_blur_vert_lpf",@"variable_blur_vert_lph"]) {
                NSString *ir=modules[name];
                NSString *matrix = bindingLine(ir,@"buffer",@2,@"mvp_matrix"), *texmat = bindingLine(ir,@"buffer",@3,@"texmat");
                BOOL good = [matrix containsString:@"!\"air.arg_type_size\", i32 64"] && [texmat containsString:@"!\"air.arg_type_size\", i32 16"];
                NSArray *attributes = [name hasPrefix:@"sdf_"] ? @[@"position",@"sdf_uv",@"src_uv"] : @[@"position",@"texcoord0",@"texcoord1"];
                for (unsigned i=0;i<3;i++) {
                    NSString *line = bindingLine(ir,@"vertex_input",@(i),attributes[i]);
                    good &= [line containsString:i == 0 ? @"!\"float4\"" : @"!\"float2\""];
                }
                expect(good,[NSString stringWithFormat:@"%@ %@ vertex AIR G22-G25",build,name]); glass &= good;
            }
            BOOL fixed = libraryOK && accessors && accessorBytes;
            for (NSString *name in @[@"fixed_vert_lph_spc",@"fixed_vert_lph_gen",@"fixed_vert_lpf_gen"]) {
                BOOL good = modules[name] != nil && [modules[name] containsString:@"!\"mvp_matrix\""];
                expect(good,[NSString stringWithFormat:@"%@ %@ fixed vertex G26",build,name]); fixed &= good;
            }
            for (NSString *name in @[@"fixed_frag_lph_cph",@"fixed_frag_lph_cpf",@"fixed_frag_lpf_cpf"]) {
                NSString *ir=modules[name];
                BOOL good = [ir containsString:@"!\"air.buffer_size\", i32 52"] && leaf(ir,@"texture_function",33,@"uchar") &&
                    leaf(ir,@"layout",32,@"uchar") && leaf(ir,@"memoryless_index",14,@"char") &&
                    [ir containsString:@"i32 0, i32 16, i32 2, !\"CA::OGL::Metal::FragmentShaderConfig::Image\", !\"images\""] &&
                    [ir containsString:@"!\"fc_generic\", i32 0,"] && [ir containsString:@"!\"fc_texture_function\", i32 28,"];
                // G26/G29 m004/m005 use half uniforms256; m006 uses float uniforms368.
                NSString *uniform = bindingLine(ir,@"buffer",@1,@"uniforms");
                good &= [uniform containsString:[name hasPrefix:@"fixed_frag_lpf_"] ? @"!\"air.buffer_size\", i32 368" : @"!\"air.buffer_size\", i32 256"];
                for (unsigned i = 0; i < 17; i++) good &= leaf(ir, @(ggFixedConfigNames[i]), 32+i, i < 8 ? @"uchar" : @"bool");
                for (unsigned i = 0; i < 10; i++) {
                    GGShaderMember m = ggFixedImageMembers[i];
                    NSString *type = m.type == MTLDataTypeUChar4 ? @"uchar4" : m.type == MTLDataTypeUChar2 ? @"uchar2" :
                        m.type == MTLDataTypeBool ? @"bool" : m.type == MTLDataTypeChar ? @"char" : @"uchar";
                    good &= leaf(ir, @(m.name), m.offset, type);
                }
                expect(good,[NSString stringWithFormat:@"%@ %@ fixed AIR G26-G29",build,name]); fixed &= good;
            }
            NSData *design=[NSData dataWithContentsOfFile:[base stringByAppendingPathComponent:@"dyld-extract/DesignLibrary/DesignLibrary"] options:NSDataReadingMappedIfSafe error:nil];
            if (!design) design=[NSData dataWithContentsOfFile:[base stringByAppendingPathComponent:@"dyld-extract/DesignLibrary"] options:NSDataReadingMappedIfSafe error:nil];
            uint64_t designText = 0;
            if (design.length >= sizeof(struct mach_header_64)) {
                const struct mach_header_64 *h = design.bytes;
                const struct load_command *lc = (const void *)(h+1);
                if (sizeof(*h) + h->sizeofcmds <= design.length) for (unsigned i=0;i<h->ncmds;i++) {
                    if (lc->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)lc)->segname,"__TEXT"))
                        designText = ((const struct segment_command_64 *)lc)->vmaddr;
                    lc = (const void *)((const uint8_t *)lc+lc->cmdsize);
                }
            }
            BOOL recipes=NO;
            for (NSString *line in tsv) {
                NSArray *columns=[line componentsSeparatedByString:@"\t"];
                if (columns.count != 12 || ![columns[0] isEqual:build] || ![columns[3] isEqual:@"G32:NativeRecipeSignatures"]) continue;
                NSArray *blocks=[columns[8] componentsSeparatedByString:@";"]; recipes=blocks.count==14;
                for (NSString *block in blocks) {
                    NSArray *parts=[block componentsSeparatedByString:@":"]; if(parts.count!=2){recipes=NO;continue;}
                    unsigned long long offset=0; [[NSScanner scannerWithString:parts[0]] scanHexLongLong:&offset]; NSString *hex=parts[1];
                    // G32 labels retain low 24 bits of virtual addresses, not packed file offsets.
                    // Reference annotated producer at 0x7ffc0a63308f targets 0x7ffc0a6800e0.
                    uint64_t address = (designText & ~UINT64_C(0xffffff)) | offset;
                    const uint8_t *observed = designText ? bytesAt(design,address,hex.length/2) : NULL;
                    if(!observed || !ggSkyLightHex(observed,hex.UTF8String,NULL,0)) recipes=NO;
                }
            }
            expect(recipes,[build stringByAppendingString:@" native recipe coefficients G32"]);
            expect(glass && recipes,[build stringByAppendingString:@" glassShaders=on offline expectations"]);
            expect(fixed,[build stringByAppendingString:@" highlightSuppression=on offline expectations"]);
            if (device) {
                NSString *libraryPath = [base stringByAppendingPathComponent:[NSString stringWithFormat:@"bin/%@__MacOS/System/Library/Frameworks/QuartzCore.framework/Versions/A/Resources/default.metallib", build]];
                if ([build isEqual:@"25G72"]) libraryPath = [base stringByAppendingPathComponent:@"QuartzCore-default.metallib.air64"];
                checkLibrary(device, libraryPath, build);
            }
            }
        }
        expect(builds==11,@"all 11 retained builds checked");
        printf("TOTAL: %d checks, %d failures\n",checks,failures); return failures ? 1 : 0;
    }
}
