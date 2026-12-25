#ifndef GG_SHADER_ABI_H
#define GG_SHADER_ABI_H
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include "NVMTLShaderABI.h"

// glass.tsv G10-G25/G31, all ten builds, and abi/glass-abi-25G72.json.
typedef struct { const char *name; NSUInteger offset; MTLDataType type; } GGShaderMember;
static const GGShaderMember ggSDFMembers[] = {
    {"arg",0,MTLDataTypeFloat4}, {"tr",16,MTLDataTypeFloat4}, {"arg2",32,MTLDataTypeFloat4}
};
static const GGShaderMember ggGlassPrefix[] = {
    {"displacement_mat",0,MTLDataTypeFloat4}, {"inner_refraction_amount",16,MTLDataTypeFloat},
    {"inner_refraction_inv_height",20,MTLDataTypeFloat}, {"outer_refraction_amount",24,MTLDataTypeFloat},
    {"outer_refraction_inv_height",28,MTLDataTypeFloat}, {"refraction_threshold0",32,MTLDataTypeFloat},
    {"refraction_threshold1",36,MTLDataTypeFloat}, {"blur_radius",40,MTLDataTypeFloat},
    {"edge_bleed_blur_radius",44,MTLDataTypeFloat}, {"edge_bleed_amount",48,MTLDataTypeFloat},
    {"edge_bleed_inv_height",52,MTLDataTypeFloat}, {"shadow_amount",56,MTLDataTypeFloat},
    {"shadow_inv_height",60,MTLDataTypeFloat}, {"shadow_offset",64,MTLDataTypeFloat2},
    {"shadow_blur_radius",72,MTLDataTypeFloat}, {"shadow_inv_radius",76,MTLDataTypeFloat},
    {"face_cm0",80,MTLDataTypeHalf4}, {"face_cm1",88,MTLDataTypeHalf4}, {"face_cm2",96,MTLDataTypeHalf4},
    {"bleed_cm0",104,MTLDataTypeHalf4}, {"bleed_cm1",112,MTLDataTypeHalf4}, {"bleed_cm2",120,MTLDataTypeHalf4},
    {"shadow_cm0",128,MTLDataTypeHalf4}, {"shadow_cm1",136,MTLDataTypeHalf4}, {"shadow_cm2",144,MTLDataTypeHalf4},
    {"shadow_contribution",152,MTLDataTypeFloat}, {"shadow_face_opacity",156,MTLDataTypeFloat}
};
static const char *ggGlassTail[] = {
    "blur_alpha0", "blur_alpha1", "blur_alpha2", "blur_alpha3", "blur_dist0", "blur_dist1", "blur_dist2", "blur_dist3",
    "edge_bleed_dist0", "edge_bleed_dist1", "edge_bleed_opacity", "face_opacity", "bleed_darken", "shadow_dist_offset",
    "shadow_opacity", "refraction_opacity", "holding_tone_opacity", "sdr_shadow_dist0", "sdr_shadow_dist1", "clamp_limit",
    "preserve_hue", "sdr_white_value", "x86_workaround", "complex_refraction"
};
static const GGShaderMember ggForegroundMembers[] = {
    {"displacement_mat",0,MTLDataTypeFloat4}, {"refraction_amount",16,MTLDataTypeFloat},
    {"inv_refraction_height",20,MTLDataTypeFloat}, {"refraction_offset",24,MTLDataTypeFloat},
    {"aberration_amount",28,MTLDataTypeFloat}, {"inv_aberration_height",32,MTLDataTypeFloat},
    {"aberration_offset",36,MTLDataTypeFloat}, {"aberration_angle_x",40,MTLDataTypeFloat},
    {"aberration_angle_y",44,MTLDataTypeFloat}, {"edge_start",48,MTLDataTypeFloat},
    {"edge_end",52,MTLDataTypeFloat}, {"edge_opacity_start",56,MTLDataTypeFloat},
    {"edge_opacity_end",60,MTLDataTypeFloat}, {"refraction_angle_x",64,MTLDataTypeFloat},
    {"refraction_angle_y",68,MTLDataTypeFloat}
};
// glass.tsv G29, all ten builds: complete nested Image and FragmentShaderConfig member metadata.
static const GGShaderMember ggFixedImageMembers[] = {
    {"image_function",0,MTLDataTypeUChar}, {"coord_function",1,MTLDataTypeUChar}, {"filter",2,MTLDataTypeUChar},
    {"color_opcodes",4,MTLDataTypeUChar4}, {"color_opcodes_ext",8,MTLDataTypeUChar2}, {"color_inputs",10,MTLDataTypeUChar},
    {"color_opaque",11,MTLDataTypeBool}, {"plane_count",12,MTLDataTypeUChar}, {"texcoord_count",13,MTLDataTypeUChar},
    {"memoryless_index",14,MTLDataTypeChar}
};
static const char *ggFixedConfigNames[] = {"layout","texture_function","blend_function","destination_function","image_count","dest_index",
    "dest_count","noise_width","has_vertex_color","clamp_color","extended_range","unbounded_range","debug_xr",
    "has_premultiply","has_hdr_scale","has_edr_factor","has_lut_texture"};
static BOOL ggShaderMember(MTLStructType *s, NSString *name, NSUInteger offset, MTLDataType type) {
    MTLStructMember *m = [s memberByName:name];
    return m && m.offset == offset && m.dataType == type;
}
static BOOL ggShaderMembers(MTLStructType *s, const GGShaderMember *members, size_t count) {
    if (!s || s.members.count != count) return NO;
    for (size_t i = 0; i < count; i++)
        if (!ggShaderMember(s, @(members[i].name), members[i].offset, members[i].type)) return NO;
    return YES;
}
static BOOL ggGlassStruct(MTLStructType *s, BOOL half) {
    if (!s || s.members.count != 51) return NO;
    for (size_t i = 0; i < sizeof(ggGlassPrefix) / sizeof(*ggGlassPrefix); i++) {
        GGShaderMember m = ggGlassPrefix[i];
        if (!ggShaderMember(s, @(m.name), m.offset, m.type)) return NO;
    }
    NSUInteger offset = 160;
    for (size_t i = 0; i < sizeof(ggGlassTail) / sizeof(*ggGlassTail); i++) {
        BOOL vector = i == 12;
        MTLDataType type = vector ? (half ? MTLDataTypeHalf2 : MTLDataTypeFloat2) : (half ? MTLDataTypeHalf : MTLDataTypeFloat);
        if (!ggShaderMember(s, @(ggGlassTail[i]), offset, type)) return NO;
        offset += (half ? 2 : 4) * (vector ? 2 : 1);
    }
    return YES;
}
static MTLVertexDescriptor *ggShaderVertexDescriptor(id<MTLFunction> vertex) {
    MTLVertexDescriptor *d = [MTLVertexDescriptor vertexDescriptor];
    NSUInteger offset = 0;
    for (MTLVertexAttribute *a in vertex.vertexAttributes) {
        if (!a.active) continue;
        if (a.attributeType != MTLDataTypeFloat4 && a.attributeType != MTLDataTypeFloat2) return nil;
        d.attributes[a.attributeIndex].format = a.attributeType == MTLDataTypeFloat4 ? MTLVertexFormatFloat4 : MTLVertexFormatFloat2;
        d.attributes[a.attributeIndex].offset = offset; d.attributes[a.attributeIndex].bufferIndex = 30;
        offset += a.attributeType == MTLDataTypeFloat4 ? 16 : 8;
    }
    d.layouts[30].stride = offset ?: 4;
    return d;
}
typedef id (*GGABINewFunction)(id, SEL, NSString *, MTLFunctionConstantValues *, NSError **) __attribute__((ns_returns_retained));
typedef id (*GGABINewPSO)(id, SEL, MTLRenderPipelineDescriptor *, MTLPipelineOption, MTLAutoreleasedRenderPipelineReflection *, NSError **) __attribute__((ns_returns_retained));
static id<MTLFunction> ggABIFunction(id<MTLLibrary> library, IMP original, NSString *name, MTLFunctionConstantValues *values) {
    return ((GGABINewFunction)original)(library, @selector(newFunctionWithName:constantValues:error:), name, values, nil);
}
static MTLRenderPipelineReflection *ggShaderReflect(id<MTLLibrary> library, id<MTLFunction> vertex,
                                                  id<MTLFunction> fragment, IMP pipelineOriginal) {
    if (!vertex || !fragment) return nil;
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = vertex; d.fragmentFunction = fragment;
    d.vertexDescriptor = ggShaderVertexDescriptor(vertex);
    if (!d.vertexDescriptor) return nil;
    d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    MTLRenderPipelineReflection *reflection = nil;
    id pso = ((GGABINewPSO)pipelineOriginal)(library.device, @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:),
                                           d, MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo, &reflection, nil);
    return pso ? reflection : nil;
}
static NSString *ggCheckGlassShaders(id<MTLLibrary> library, IMP original) {
    if (ggIsNVMTLLibrary(library)) return original ? ggCheckNVMTLShaders(library, NO) : @"shader function API missing";
    IMP pipelineOriginal = class_getMethodImplementation(object_getClass(library.device), @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:));
    if (!original || !pipelineOriginal) return @"shader reflection API missing";
    NSArray *vertices = @[@"sdf_filter_vert_lpf", @"sdf_filter_vert_lph", @"variable_blur_vert_lpf", @"variable_blur_vert_lph"];
    for (NSString *name in vertices) {
        id<MTLFunction> v = ggABIFunction(library, original, name, [MTLFunctionConstantValues new]);
        if (!v) return [@"missing vertex " stringByAppendingString:name];
        unsigned mask = 0;
        for (MTLVertexAttribute *a in v.vertexAttributes) if (a.active) {
            if (a.attributeIndex > 2 || a.attributeType != (a.attributeIndex == 0 ? MTLDataTypeFloat4 : MTLDataTypeFloat2))
                return [@"vertex attributes " stringByAppendingString:name];
            mask |= 1 << a.attributeIndex;
        }
        if (mask != 7) return [@"vertex attributes " stringByAppendingString:name];
    }
    NSArray *names = @[@"glass_background_sdf_lpf", @"glass_background_sdf_no_bleed_lpf",
        @"glass_background_sdf_lph", @"glass_background_sdf_no_bleed_lph", @"glass_background_lpf",
        @"glass_background_no_bleed_lpf", @"glass_background_lph", @"glass_background_no_bleed_lph",
        @"glass_foreground_lpf", @"glass_foreground_lph", @"glass_foreground_sdf_lpf", @"glass_foreground_sdf_lph"];
    for (NSString *name in names) {
        BOOL half = [name hasSuffix:@"lph"], sdf = [name containsString:@"_sdf_"], background = [name hasPrefix:@"glass_background_"];
        NSString *vname = [NSString stringWithFormat:@"%@_vert_%@", sdf ? @"sdf_filter" : @"variable_blur", half ? @"lph" : @"lpf"];
        id<MTLFunction> vertex = ggABIFunction(library, original, vname, [MTLFunctionConstantValues new]);
        id<MTLFunction> fragment = ggABIFunction(library, original, name, [MTLFunctionConstantValues new]);
        MTLRenderPipelineReflection *r = ggShaderReflect(library, vertex, fragment, pipelineOriginal);
        if (!r) return [@"shader reflection unavailable " stringByAppendingString:name];
        unsigned buffers = 0, textures = 0, vertexBuffers = 0;
        for (id<MTLBinding> b in r.vertexBindings) {
            if (b.type != MTLBindingTypeBuffer) return [@"vertex binding kind " stringByAppendingString:name];
            id<MTLBufferBinding> buf = (id)b;
            if (b.index == 30) continue; // Descriptor-generated input, separate from Apple's uniform bindings.
            if (b.access != MTLBindingAccessReadOnly || buf.bufferAlignment != 32) return [@"vertex uniform access/alignment " stringByAppendingString:name];
            if (b.index == 2 && [b.name isEqual:@"mvp_matrix"] && buf.bufferDataType == MTLDataTypeFloat4x4 && buf.bufferDataSize == 64) vertexBuffers |= 1;
            else if (b.index == 3 && [b.name isEqual:@"texmat"] && buf.bufferDataType == MTLDataTypeFloat4 && buf.bufferDataSize == 16) vertexBuffers |= 2;
            else return [@"vertex uniform ABI " stringByAppendingString:name];
        }
        if (vertexBuffers != 3) return [@"vertex uniform bindings " stringByAppendingString:name];
        for (id<MTLBinding> b in r.fragmentBindings) {
            if (b.type == MTLBindingTypeTexture) {
                id<MTLTextureBinding> tex = (id)b;
                if (b.access != MTLBindingAccessReadOnly || ![b.name isEqual:(b.index == 3 ? @"source_texture" : @"sdf_texture")] ||
                    tex.textureType != MTLTextureType2D || tex.textureDataType != (half ? MTLDataTypeHalf : MTLDataTypeFloat) ||
                    (b.index != 3 && (sdf || b.index != 4))) return [@"texture ABI " stringByAppendingString:name];
                textures |= 1 << b.index; continue;
            }
            if (b.type != MTLBindingTypeBuffer) return [@"fragment binding kind " stringByAppendingString:name];
            id<MTLBufferBinding> buf = (id)b;
            if (b.access != MTLBindingAccessReadOnly || buf.bufferAlignment != 32) return [@"fragment buffer access/alignment " stringByAppendingString:name];
            if (b.index == 6) {
                if (![b.name isEqual:@"edr_scale"] || buf.bufferDataType != (half ? MTLDataTypeHalf : MTLDataTypeFloat) || buf.bufferDataSize != (half ? 2 : 4))
                    return [@"edr_scale ABI " stringByAppendingString:name];
                buffers |= 2; continue;
            }
            if (b.index != 1 || ![b.name isEqual:@"u"] || buf.bufferDataType != MTLDataTypeStruct ||
                buf.bufferDataSize != (background ? (half ? 224 : 272) : 80) + (sdf ? 48 : 0))
                return [@"uniform buffer ABI " stringByAppendingString:name];
            MTLStructType *s = buf.bufferStructType;
            if (sdf) {
                if (s.members.count != 2 || !ggShaderMember(s, @"sdf", 0, MTLDataTypeStruct) || !ggShaderMember(s, @"glass", 48, MTLDataTypeStruct) ||
                    !ggShaderMembers([s memberByName:@"sdf"].structType, ggSDFMembers, 3)) return [@"SDF uniform ABI " stringByAppendingString:name];
                s = [s memberByName:@"glass"].structType;
            }
            if (!(background ? ggGlassStruct(s, half) : ggShaderMembers(s, ggForegroundMembers, 15)))
                return [@"uniform members ABI " stringByAppendingString:name];
            buffers |= 1;
        }
        if (buffers != 3 || textures != (sdf ? 8 : 24)) return [@"fragment bindings ABI " stringByAppendingString:name];
    }
    return nil;
}

static NSString *ggCheckFixedBindings(MTLRenderPipelineReflection *r, NSUInteger uniformSize) {
    if (!r) return @"fixed shader reflection unavailable";
    // G26/G29: fc_generic=YES with other constants at defaults leaves config_buffer and uniforms only.
    if (r.fragmentBindings.count != 2) return @"fixed unexpected fragment bindings";
    unsigned bindings = 0;
    for (id<MTLBinding> b in r.fragmentBindings) {
        if (b.type != MTLBindingTypeBuffer || b.access != MTLBindingAccessReadOnly) return @"fixed binding kind/access ABI";
        id<MTLBufferBinding> buf = (id)b;
        if (b.index == 1) {
            if (![b.name isEqual:@"uniforms"] || buf.bufferDataType != MTLDataTypeStruct || buf.bufferDataSize != uniformSize)
                return @"fixed uniforms binding ABI";
            bindings |= 2; continue;
        }
        if (b.index != 0 || buf.bufferDataType != MTLDataTypeStruct) return @"fixed unexpected fragment binding";
        MTLStructType *s = buf.bufferStructType;
        MTLStructMember *images = [s memberByName:@"images"], *texture = [s memberByName:@"texture_function"];
        // G29 AIR type alignment is 4; G39 reference Metal binding alignment is 32.
        if (![b.name isEqual:@"config_buffer"] || b.access != MTLBindingAccessReadOnly || buf.bufferAlignment != 32 ||
            buf.bufferDataSize != 52 || !images || images.offset != 0 || images.dataType != MTLDataTypeArray || images.arrayType.arrayLength != 2 ||
            !texture || texture.offset != 33 || texture.dataType != MTLDataTypeUChar)
            return [NSString stringWithFormat:@"fixed FragmentShaderConfig ABI (name %@ access %lu alignment %lu size %lu images %lu/%lu/%lu texture %lu/%lu)",
                b.name, (unsigned long)b.access, (unsigned long)buf.bufferAlignment, (unsigned long)buf.bufferDataSize,
                (unsigned long)images.offset, (unsigned long)images.dataType, (unsigned long)images.arrayType.arrayLength,
                (unsigned long)texture.offset, (unsigned long)texture.dataType];
        if (images.arrayType.stride != 16 || images.arrayType.elementType != MTLDataTypeStruct || s.members.count != 18)
            return @"fixed FragmentShaderConfig members ABI";
        if (!ggShaderMembers(images.arrayType.elementStructType, ggFixedImageMembers, 10)) return @"fixed Image members ABI";
        for (unsigned i = 0; i < 17; i++) if (!ggShaderMember(s, @(ggFixedConfigNames[i]), 32 + i, i < 8 ? MTLDataTypeUChar : MTLDataTypeBool))
            return @"fixed FragmentShaderConfig members ABI";
        bindings |= 1;
    }
    return bindings == 3 ? nil : @"fixed FragmentShaderConfig or uniforms missing";
}

static NSString *ggCheckHighlightShaders(id<MTLLibrary> library, IMP original, IMP byName) {
    // glass.tsv G26-G29: exact named vertices/fragment constants and generic layouts for each variant.
    if (!original || !byName) return @"fixed shader function API unavailable";
    if (ggIsNVMTLLibrary(library)) return ggCheckNVMTLShaders(library, YES);
    for (NSString *name in @[@"fixed_frag_lph_cph", @"fixed_frag_lph_cpf", @"fixed_frag_lpf_cpf",
                            @"fixed_vert_lph_spc", @"fixed_vert_lph_gen", @"fixed_vert_lpf_gen"]) {
        typedef id (*NewName)(id, SEL, NSString *) __attribute__((ns_returns_retained));
        id<MTLFunction> f = ((NewName)byName)(library, @selector(newFunctionWithName:), name);
        if (!f) return [@"missing fixed function " stringByAppendingString:name];
        if ([name hasPrefix:@"fixed_frag_"]) {
            MTLFunctionConstant *generic = f.functionConstantsDictionary[@"fc_generic"], *texture = f.functionConstantsDictionary[@"fc_texture_function"];
            if (!generic || generic.index != 0 || generic.type != MTLDataTypeBool || !texture || texture.index != 28 || texture.type != MTLDataTypeUChar)
                return [@"fixed function constants ABI " stringByAppendingString:name];
        }
    }
    IMP pipeline = class_getMethodImplementation(object_getClass(library.device), @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:));
    for (NSString *name in @[@"fixed_frag_lph_cph", @"fixed_frag_lph_cpf", @"fixed_frag_lpf_cpf"]) {
        BOOL floatVertex = [name isEqual:@"fixed_frag_lpf_cpf"];
        MTLFunctionConstantValues *values = [MTLFunctionConstantValues new]; BOOL generic = YES;
        [values setConstantValue:&generic type:MTLDataTypeBool atIndex:0];
        id<MTLFunction> vertex = ggABIFunction(library, original, floatVertex ? @"fixed_vert_lpf_gen" : @"fixed_vert_lph_gen", values);
        id<MTLFunction> fragment = ggABIFunction(library, original, name, values);
        MTLRenderPipelineReflection *r = pipeline ? ggShaderReflect(library, vertex, fragment, pipeline) : nil;
        // G26/G29 m004/m005: half uniform256; m006: float uniform368, with matching stage varying types.
        NSString *failure = ggCheckFixedBindings(r, floatVertex ? 368 : 256);
        if (failure) return failure;
    }
    return nil;
}
#endif
