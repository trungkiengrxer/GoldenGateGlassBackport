// Intel DesignLibrary exposes Configuration.control, but AppKit's _variant switch does not.
// Use resilient Swift entry points, not field offsets or 27's option bit numbers.
#import "Checks.h"
#include <dlfcn.h>

#define GLASS "$s13DesignLibrary21GlassMaterialProviderV"
#define CONFIG GLASS "13ConfigurationV"
#define OUT __attribute__((swift_indirect_result)) void *
#define SELF __attribute__((swift_context)) void *
typedef struct { const void *metadata; uintptr_t state; } MetaResponse;
typedef void __attribute__((swiftcall)) (*Getter)(OUT);
extern const void *swift_getWitnessTable(const void *, const void *, const void *const *);

// Called once, on the main thread. The two initializers take ownership of their arguments.
BOOL gg_segmented_material_supported(void) {
    const char *feature = "segmentedLens";
    if (!ggCheckSPI(feature, "NSHostingView") || !ggCheckSPI(feature, "materialEffect") ||
        !ggCheckSPI(feature, "appearsActive") || !ggCheckSPI(feature, "_ShapeSet") || !ggCheckSPI(feature, "8Material") ||
        !ggCheckVWT(feature, GLASS "Ma", 144, 144) || !ggCheckVWT(feature, CONFIG "Ma", 144, 144) ||
        !ggCheckVWT(feature, GLASS "13ContentEffectVMa", 1, 1) || !ggCheckVWT(feature, GLASS "7OptionsVMa", 8, 8)) return NO;

    return ggCheckSymbol(feature, CONFIG "7controlAEvgZ") &&
           ggCheckSymbol(feature, GLASS "13ContentEffectV5lenseAEvgZ") &&
           ggCheckSymbol(feature, GLASS "7OptionsV26excludeControlDisplacementAEvgZ") &&
           ggCheckSymbol(feature, CONFIG "7optionsAC7OptionsVvg") &&
           ggCheckSymbol(feature, CONFIG "7optionsAC7OptionsVvs") &&
           ggCheckSymbol(feature, CONFIG "13contentEffectyAeC07ContentH0VF") &&
           ggCheckSymbol(feature, GLASS "13configurationA2C13ConfigurationV_tcfC") &&
           ggCheckSymbol(feature, "$s7SwiftUI8MaterialVAAE8providerACx_tcAA0C8ProviderRzlufC") &&
           ggCheckSymbol(feature, GLASS "7SwiftUI0dE0AAMc") &&
           ggCheckMethod(feature, "CAPortalLayer", "setSourceLayer:", "v24@0:8@16", NO) &&
           ggCheckMethod(feature, "CAPortalLayer", "setHidesSourceLayer:", "v20@0:8c16", NO) &&
           ggCheckMethod(feature, "CASDFLayer", "setEffect:", "v24@0:8@16", NO) &&
           ggCheckMethod(feature, "CASDFGlassDisplacementEffect", "setHeight:", "v24@0:8d16", NO);
}

BOOL gg_segmented_material(void *result) {
    MetaResponse (*configType)(uintptr_t) = dlsym(RTLD_DEFAULT, CONFIG "Ma");
    MetaResponse (*providerType)(uintptr_t) = dlsym(RTLD_DEFAULT, GLASS "Ma");
    Getter control = dlsym(RTLD_DEFAULT, CONFIG "7controlAEvgZ");
    Getter lense = dlsym(RTLD_DEFAULT, GLASS "13ContentEffectV5lenseAEvgZ");
    Getter exclude = dlsym(RTLD_DEFAULT, GLASS "7OptionsV26excludeControlDisplacementAEvgZ");
    void __attribute__((swiftcall)) (*getOptions)(OUT, SELF) = dlsym(RTLD_DEFAULT, CONFIG "7optionsAC7OptionsVvg");
    void __attribute__((swiftcall)) (*setOptions)(void *, SELF) = dlsym(RTLD_DEFAULT, CONFIG "7optionsAC7OptionsVvs");
    void __attribute__((swiftcall)) (*content)(OUT, void *, SELF) = dlsym(RTLD_DEFAULT, CONFIG "13contentEffectyAeC07ContentH0VF");
    void __attribute__((swiftcall)) (*provider)(OUT, void *) = dlsym(RTLD_DEFAULT, GLASS "13configurationA2C13ConfigurationV_tcfC");
    void __attribute__((swiftcall)) (*material)(OUT, void *, const void *, const void *) =
        dlsym(RTLD_DEFAULT, "$s7SwiftUI8MaterialVAAE8providerACx_tcAA0C8ProviderRzlufC");
    const void *conformance = dlsym(RTLD_DEFAULT, GLASS "7SwiftUI0dE0AAMc");
    if (!configType || !providerType || !control || !lense || !exclude || !getOptions || !setOptions ||
        !content || !provider || !material || !conformance) return NO;
    const void *type = providerType(0).metadata, *config = configType(0).metadata;
    const void *witness = swift_getWitnessTable(conformance, type, NULL);
    if (!witness) return NO;
    const void *const *vwt = ((const void *const *const *)config)[-1];
    void (*destroy)(void *, const void *) = (void *)vwt[1];
    uint64_t base[18], configured[18], value[18], flags, mask;
    uint8_t effect;
    control(base);
    lense(&effect);
    content(configured, &effect, base);
    destroy(base, config);
    getOptions(&flags, configured);
    exclude(&mask);
    flags |= mask;
    setOptions(&flags, configured);
    provider(value, configured);
    material(result, value, type, witness);
    return YES;
}
