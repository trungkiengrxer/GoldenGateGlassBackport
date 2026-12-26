#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <CommonCrypto/CommonDigest.h>
#include <limits.h>

// NVMTL's nested MTLStructType reflection is incomplete. Verify the exact AIR inputs it translates instead. These
// contracts depend on shader contents and the library object layout, never a GPU model, PCI ID or OS version string.
static BOOL ggIsNVMTLLibrary(id library) {
    Class cls = objc_lookUpClass("NVMTLLibrary");
    return cls && [library isKindOfClass:cls];
}
static NSDictionary *ggNVMTLDictionary(id library, const char *name) {
    Class cls = object_getClass(library);
    Ivar ivar = class_getInstanceVariable(cls, name);
    if (!ivar || strcmp(ivar_getTypeEncoding(ivar) ?: "", "@\"NSDictionary\"")) return nil;
    ptrdiff_t offset = ivar_getOffset(ivar);
    size_t size = class_getInstanceSize(cls);
    if (offset < 0 || (size_t)offset % sizeof(id) || (size_t)offset > size || sizeof(id) > size - (size_t)offset) return nil;
    id value = object_getIvar(library, ivar);
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static NSArray<NSString *> *ggNVMTLShaderNames(BOOL highlight) {
    return highlight ? @[@"fixed_frag_lph_cph", @"fixed_frag_lph_cpf", @"fixed_frag_lpf_cpf",
                         @"fixed_vert_lph_spc", @"fixed_vert_lph_gen", @"fixed_vert_lpf_gen"] :
        @[@"sdf_filter_vert_lpf", @"sdf_filter_vert_lph", @"variable_blur_vert_lpf", @"variable_blur_vert_lph",
          @"glass_background_sdf_lpf", @"glass_background_sdf_no_bleed_lpf", @"glass_background_sdf_lph",
          @"glass_background_sdf_no_bleed_lph", @"glass_background_lpf", @"glass_background_no_bleed_lpf",
          @"glass_background_lph", @"glass_background_no_bleed_lph", @"glass_foreground_lpf",
          @"glass_foreground_lph", @"glass_foreground_sdf_lpf", @"glass_foreground_sdf_lph"];
}
static void ggNVMTLHashData(CC_SHA256_CTX *hash, NSData *data) {
    uint64_t length = CFSwapInt64HostToLittle(data.length);
    CC_SHA256_Update(hash, &length, sizeof length);
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining) {
        CC_LONG chunk = (CC_LONG)MIN(remaining, (NSUInteger)UINT_MAX);
        CC_SHA256_Update(hash, bytes, chunk); bytes += chunk; remaining -= chunk;
    }
}
static NSString *ggNVMTLFingerprint(id library, BOOL highlight, NSString **failure) {
    Class cls = objc_lookUpClass("NVMTLLibrary");
    const char *image = cls ? class_getImageName(cls) : NULL;
    if (!cls || object_getClass(library) != cls || !image || !strstr(image, "/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver")) {
        if (failure) *failure = @"NVMTL library class contract";
        return nil;
    }
    NSDictionary *functions = ggNVMTLDictionary(library, "_fns"), *airs = ggNVMTLDictionary(library, "_airs"),
                 *stages = ggNVMTLDictionary(library, "_stages");
    if (!functions || !airs || !stages) {
        if (failure) *failure = @"NVMTL input dictionary contract";
        return nil;
    }
    CC_SHA256_CTX hash; CC_SHA256_Init(&hash);
    for (NSString *name in ggNVMTLShaderNames(highlight)) {
        id binary = functions[name], text = airs[name], stage = stages[name];
        NSString *expectedStage = [name containsString:@"_vert_"] ? @"vertex" : @"fragment";
        if (![binary isKindOfClass:NSData.class] || ![binary length] || ![text isKindOfClass:NSString.class] ||
            ![text length] || ![stage isEqual:expectedStage]) {
            if (failure) *failure = [@"NVMTL missing/invalid input " stringByAppendingString:name];
            return nil;
        }
        // Length framing binds names, bitcode, stage and the actual IR text. Do not reread _rawPath: the file could have
        // changed since this library was indexed. A changed translator representation safely needs a new verified profile.
        ggNVMTLHashData(&hash, [name dataUsingEncoding:NSUTF8StringEncoding]);
        ggNVMTLHashData(&hash, binary);
        ggNVMTLHashData(&hash, [stage dataUsingEncoding:NSUTF8StringEncoding]);
        ggNVMTLHashData(&hash, [text dataUsingEncoding:NSUTF8StringEncoding]);
    }
    uint8_t digest[CC_SHA256_DIGEST_LENGTH]; CC_SHA256_Final(digest, &hash);
    char hex[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    for (unsigned i = 0; i < sizeof digest; i++) snprintf(hex + i * 2, 3, "%02x", digest[i]);
    return @(hex);
}
static NSString *ggCheckNVMTLShaders(id library, BOOL highlight) {
    NSString *failure = nil;
    NSString *fingerprint = ggNVMTLFingerprint(library, highlight, &failure);
    if (!fingerprint) return failure;
    // Profiles are derived from retained QuartzCore inputs whose G10-G31 AIR layouts are checked by offline.m.
    static const struct { const char *glass, *highlight; } profiles[] = {
        // 25F71 / 25F80 / 25F84
        {"9473614437d8df2ed1828060c1f45a1d66346189fa26f7cc51bbee1ccb142275", "dddf77084bd5385e7ca5d0e3145bef79f780ef6f63fb69d01acb6ca7596fbd8a"},
        // 25G72 / 25G76
        {"0524eea1c35d8e4321f34d9f6b9d08f0ae93cc5fcb4e6c8fd9d9e271043fd5ac", "3c8f4476d47548b4abff2a60db06141927cf69ba6944a5599f5c8710e946776e"},
        // 25G83
        {"81416c0d643609cbc57e61f1018b7ac105893540c5fa13c07790a8af0ac469c8", "72bbfd3ee2432e055268738f9856914ba95696ef9c64b7e139b8c692b02ac3f0"},
        // 25G229 / 25G241
        {"3999537e7fc752367a175cb8b6aa7d20d7c9cf538baf1148088ffb72c7b42e24", "aef7c731c0502feacc86177088bb13ae3792d17af8284c8e92dc533be7110ffe"},
        // 25G332 / 25G342
        {"294418edf3a476baefa73146ed633f49689c3b2957ab9bda563ade8ec8596399", "0100e82e6ccdffd8cbc1e9f50ef7948b016a1a58ddb39b199aecf05f12d507a1"},
        // 25G429 / 25G450
        {"0185c24d8a9c3f4e2a70d3133e4699c169e248dcce4ea8f295ccb85393c2cef7", "99ea1b43b64e3219933f44c7f80e14d939e3dc0706d039f9239418e028dccd7b"}
    };
    for (unsigned i = 0; i < sizeof profiles / sizeof *profiles; i++)
        if ([fingerprint isEqual:@(highlight ? profiles[i].highlight : profiles[i].glass)]) return nil;
    return highlight ? @"NVMTL highlight input fingerprint mismatch" : @"NVMTL glass input fingerprint mismatch";
}
