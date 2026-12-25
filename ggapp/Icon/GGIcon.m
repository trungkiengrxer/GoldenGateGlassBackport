// GGIcon.dylib: backports macOS 27.3 icon glass shaders (IconRendering/RenderBox) and
// redirects system Assets.car lookups to a user-extracted macOS 27 icon pack (IconServices/CoreUI).
// Plain Objective-C (ARC), links only Foundation + CoreGraphics; resolves all private classes dynamically.
// Zero hardcoded addresses, zero Swift struct offsets, zero build allowlists (supports macOS 26.5-26.7.4 fail-closed).
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <limits.h>
#import <stdatomic.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <unistd.h>
#import <errno.h>
#import "GGIcon.h"

extern size_t confstr(int name, char *buf, size_t len);
#ifndef _CS_DARWIN_USER_CACHE_DIR
#define _CS_DARWIN_USER_CACHE_DIR 65538
#endif

static const char *gIconState = "loaded";
static NSString *gLogDir = nil;
static NSString *gLogFile = nil;
static NSString *gGuardDir = nil;
static BOOL gIsIconAgent = NO;
static int gLogLevel = 1; // 0=errors, 1=standard, 2=verbose

// Shader state
static _Atomic(void *) gIconRenderingLib = NULL;
static id gGG27ShaderLib = nil;
static _Atomic int gShaderLibTried = 0;
static _Atomic int gShaderSwapEnabled = 0;
static IMP gOrigDefLibWithBundle = NULL;
static IMP gOrigShaderInitWithLibFn = NULL;

// Icon pack state
static NSDictionary<NSString *, NSDictionary *> *gPackEntries = nil;
static NSString *gPackRoot = nil;
static NSString *gPackHash = nil;
static _Atomic int gPackEnabled = 0;
static IMP gOrigAssetCatalogResource = NULL;
static IMP gOrigCacheSaltString = NULL;
static NSString *gCacheSaltSuffix = nil;

// Embedded fallback matching ggicon27.metal in case ggicon27.metallib / .metal is absent beside the dylib.
static NSString *const kGGIcon27MetalSource =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "[[stitchable]] half4 glassHighlight(\n"
     "    float2 position, float height, float inset, float spread, float bias_amount,\n"
     "    float curvature, float2 light_dir, half4 color, float sdfScale, float sdfZero,\n"
     "    texture2d<half, access::sample> t) {\n"
     "    constexpr sampler s(coord::pixel, address::clamp_to_edge, filter::linear);\n"
     "    half4 sample = t.sample(s, position);\n"
     "    float d_f = (sdfZero - float(sample.x)) * sdfScale - inset;\n"
     "    half d = half(d_f);\n"
     "    half2 grad = half2(1.0h) - sample.yz * 2.0h;\n"
     "    half t_dist = half(saturate(d_f / height));\n"
     "    half fw = clamp(fwidth(d), half(0.0009765625h), half(2.0h)) * half(0.6665039h);\n"
     "    half h_s = clamp((half(height) - 1.0h) * 0.5h, 0.0h, 1.0h);\n"
     "    half eff_curv = half(curvature) * (h_s * h_s * (3.0h - 2.0h * h_s));\n"
     "    half falloff = mix(1.0h, 1.0h - t_dist, eff_curv);\n"
     "    half edge_hi = half(saturate((height - d_f) / float(fw) + 0.5f));\n"
     "    half edge_lo = saturate(d / fw + 0.5h);\n"
     "    half edge = edge_lo * edge_hi;\n"
     "    half ndotl = dot(half2(light_dir), grad);\n"
     "    float dir = saturate((float(ndotl) - spread) / float(max(1.0h - half(spread), half(0.0009765625h))));\n"
     "    half v = half(dir * float(falloff));\n"
     "    half denom = max(half(1.0f + (1.0f - float(v)) * bias_amount), half(0.0009765625h));\n"
     "    half k = (edge * v) / denom;\n"
     "    return color * k;\n"
     "}\n"
     "[[stitchable]] half4 simplifiedShapeAwareGradientMask(\n"
     "    float2 position, float borderWidth, float2 lowerRange, float2 upperRange,\n"
     "    float sdfScale, float sdfZero, float4 bounds, texture2d<half, access::sample> t) {\n"
     "    constexpr sampler s(coord::pixel, address::clamp_to_edge, filter::linear);\n"
     "    half4 sample = t.sample(s, position);\n"
     "    half d = half((sdfZero - float(sample.x)) * sdfScale);\n"
     "    half t_b = half(saturate(float(d) / borderWidth));\n"
     "    half ty = half(saturate((position.y - bounds.y) / bounds.w));\n"
     "    half lo = mix(half(lowerRange.y), half(lowerRange.x), ty);\n"
     "    half hi = mix(half(upperRange.y), half(upperRange.x), ty);\n"
     "    half m = clamp(mix(hi, lo, t_b), 0.0h, 1.0h);\n"
     "    half sm = m * m * (3.0h - 2.0h * m);\n"
     "    half edge = saturate(d + 1.0h);\n"
     "    half out = mix(1.0h, sm, edge);\n"
     "    return half4(out);\n"
     "}\n";

const char *gg_icon_state(void) { return gIconState; }

static NSDictionary *ggIconPrefs(void) {
    const char *alt = getenv("GG_PREFS");
    if (alt) return [NSDictionary dictionaryWithContentsOfFile:@(alt)] ?: @{};
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    NSDictionary *dict = [[NSUserDefaults standardUserDefaults] persistentDomainForName:NSGlobalDomain];
    return dict ?: @{};
}

static BOOL ggIconBool(NSDictionary *prefs, NSString *key, BOOL def) {
    id v = prefs[key];
    return v ? [v boolValue] : def;
}

static int ggIconParseLogLevel(id raw) {
    if (![raw isKindOfClass:[NSString class]]) return 1;
    NSString *s = [(NSString *)raw lowercaseString];
    if ([s isEqualToString:@"errors"]) return 0;
    if ([s isEqualToString:@"verbose"]) return 2;
    return 1;
}

static NSString *ggIconAgentCacheDir(void) {
    char buf[PATH_MAX];
    size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, buf, sizeof buf);
    if (n == 0 || n > sizeof buf) return nil;
    return [[@(buf) stringByAppendingPathComponent:@"com.apple.iconservicesagent"]
            stringByAppendingPathComponent:@"GoldenGate"];
}

static void ggIconInitPaths(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *home = getenv("GG_HOME");
        if (home && home[0]) {
            gLogDir = [@(home) stringByAppendingPathComponent:@"Library/Logs/GoldenGate"];
            gLogFile = [gLogDir stringByAppendingPathComponent:@"ggapp.log"];
            gGuardDir = [gLogDir stringByAppendingPathComponent:@"guard"];
            [[NSFileManager defaultManager] createDirectoryAtPath:gLogDir withIntermediateDirectories:YES attributes:nil error:nil];
            return;
        }
        NSString *homeDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/GoldenGate"];
        NSString *homeLog = [homeDir stringByAppendingPathComponent:@"ggapp.log"];
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:homeDir withIntermediateDirectories:YES attributes:nil error:nil];
        int fd = open(homeLog.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) {
            close(fd);
            gLogDir = homeDir;
            gLogFile = homeLog;
            gGuardDir = [homeDir stringByAppendingPathComponent:@"guard"];
            return;
        }
        if (errno == EPERM || errno == EACCES || errno == ENOENT) {
            NSString *sandboxDir = ggIconAgentCacheDir();
            if (sandboxDir) {
                [fm createDirectoryAtPath:sandboxDir withIntermediateDirectories:YES attributes:nil error:nil];
                gLogDir = sandboxDir;
                gLogFile = [sandboxDir stringByAppendingPathComponent:@"ggicon.log"];
                gGuardDir = [sandboxDir stringByAppendingPathComponent:@"guard"];
            }
        }
    });
}

static void ggIconWriteLine(NSString *message) {
    ggIconInitPaths();
    if (!gLogFile) return;
    const char *p = gLogFile.fileSystemRepresentation;
    struct stat st;
    if (stat(p, &st) == 0 && st.st_size >= 512 * 1024) {
        char bak[PATH_MAX];
        if (snprintf(bak, sizeof bak, "%s.1", p) < (int)sizeof bak) (void)rename(p, bak);
    }
    NSString *line = [NSString stringWithFormat:@"%@ [%d] %@\n", [NSDate date], getpid(), message];
    int fd = open(p, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0 && (errno == EPERM || errno == EACCES)) {
        NSString *sandboxDir = ggIconAgentCacheDir();
        if (sandboxDir) {
            [[NSFileManager defaultManager] createDirectoryAtPath:sandboxDir withIntermediateDirectories:YES attributes:nil error:nil];
            gLogDir = sandboxDir;
            gLogFile = [sandboxDir stringByAppendingPathComponent:@"ggicon.log"];
            gGuardDir = [sandboxDir stringByAppendingPathComponent:@"guard"];
            fd = open(gLogFile.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
        }
    }
    if (fd >= 0) {
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        (void)write(fd, data.bytes, data.length);
        close(fd);
    }
}

static void ggIconFeatureLog(const char *feature, BOOL on, const char *reason) {
    if (gLogLevel == 0 && (on || (reason && strstr(reason, "disabled in settings")))) return;
    ggIconWriteLine([NSString stringWithFormat:@"feature %s=%s (%s)",
                     feature, on ? "on" : "off", on ? "checks passed" : (reason ?: "unknown")]);
}

static void ggIconVerboseLog(NSString *msg) {
    if (gLogLevel >= 2) ggIconWriteLine(msg);
}

static BOOL ggIconCheckMethod(const char *feature, const char *clsName, const char *selName,
                              const char *expectedEnc, BOOL isMeta, BOOL logOnFail) {
    Class cls = NSClassFromString(@(clsName));
    Method m = cls ? (isMeta ? class_getClassMethod(cls, sel_registerName(selName))
                             : class_getInstanceMethod(cls, sel_registerName(selName))) : NULL;
    const char *actual = m ? method_getTypeEncoding(m) : NULL;
    if (actual && strcmp(actual, expectedEnc) == 0) return YES;
    if (logOnFail) {
        NSString *reason = [NSString stringWithFormat:@"%s %s expected %s, got %s",
                            clsName, selName, expectedEnc, actual ?: "missing"];
        ggIconFeatureLog(feature, NO, reason.UTF8String);
    }
    return NO;
}

static BOOL ggIconAgentCrashGuardTrips(void) {
    ggIconInitPaths();
    if (!gGuardDir) return NO;
    [[NSFileManager defaultManager] createDirectoryAtPath:gGuardDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *file = [gGuardDir stringByAppendingPathComponent:@"iconservicesagent.legibility-boots"];
    int boots = [[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil] intValue];
    if (boots >= 3) return YES;
    if ([@(MAX(0, boots) + 1).stringValue writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        int marker = open(file.fileSystemRepresentation, O_WRONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
        if (marker >= 0) {
            if (boots == 2) (void)flock(marker, LOCK_EX | LOCK_NB);
            uint64_t delayNs = 60ull * NSEC_PER_SEC;
            const char *testReset = getenv("GG_TEST_GUARD_RESET");
            if (testReset && atoi(testReset) > 0) delayNs = (uint64_t)atoi(testReset) * 100ull * NSEC_PER_MSEC;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delayNs),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                struct stat st;
                if (fstat(marker, &st) == 0 && S_ISREG(st.st_mode) && st.st_uid == geteuid()
                    && st.st_nlink == 1 && st.st_size == 1) {
                    (void)pwrite(marker, "0", 1, 0);
                }
                close(marker);
            });
        }
    }
    return NO;
}

// MARK: - Feature 1: iconGlassStyle (IconRendering + RenderBox shader replacement)

static NSString *ggIconSiblingPath(NSString *filename) {
    Dl_info me;
    if (!dladdr((const void *)gg_icon_install, &me) || !me.dli_fname) return nil;
    return [[@(me.dli_fname) stringByDeletingLastPathComponent] stringByAppendingPathComponent:filename];
}

static id ggIconEnsure27ShaderLib(void) {
    int expected = 0;
    if (!atomic_compare_exchange_strong(&gShaderLibTried, &expected, 1)) {
        return gGG27ShaderLib;
    }
    Class libCls = NSClassFromString(@"RBShaderLibrary");
    if (!libCls) return nil;

    // Prefer precompiled sibling ggicon27.metallib (zero runtime compile cost, safe under sandbox).
    NSString *metallibPath = ggIconSiblingPath(@"ggicon27.metallib");
    SEL libURLSel = sel_registerName("libraryWithContentsOfURL:");
    if (metallibPath && [[NSFileManager defaultManager] fileExistsAtPath:metallibPath] &&
        class_getClassMethod(libCls, libURLSel)) {
        NSURL *url = [NSURL fileURLWithPath:metallibPath];
        id lib = ((id (*)(id, SEL, NSURL *))objc_msgSend)(libCls, libURLSel, url);
        if (lib) {
            gGG27ShaderLib = lib;
            ggIconVerboseLog(@"GGIcon: loaded ggicon27.metallib via libraryWithContentsOfURL:");
            return lib;
        }
    }

    // Fallback: compile sibling ggicon27.metal or embedded source via libraryWithSource:.
    NSString *src = kGGIcon27MetalSource;
    NSString *metalPath = ggIconSiblingPath(@"ggicon27.metal");
    if (metalPath) {
        NSString *diskSrc = [NSString stringWithContentsOfFile:metalPath encoding:NSUTF8StringEncoding error:nil];
        if (diskSrc.length > 0) src = diskSrc;
    }

    SEL libSrcSel = sel_registerName("libraryWithSource:");
    Method srcMethod = class_getClassMethod(libCls, libSrcSel);
    if (srcMethod) {
        id lib = ((id (*)(id, SEL, NSString *))objc_msgSend)(libCls, libSrcSel, src);
        if (lib) {
            gGG27ShaderLib = lib;
            ggIconVerboseLog(@"GGIcon: compiled ggicon27 shader library via libraryWithSource:");
            return lib;
        }
    }

    ggIconFeatureLog("iconGlassStyle", NO, "failed to create 27.3 shader library");
    atomic_store(&gShaderSwapEnabled, 0);
    return nil;
}

static id ggIconDefaultLibraryWithBundle(id self, SEL sel, NSBundle *bundle) {
    id res = ((id (*)(id, SEL, id))gOrigDefLibWithBundle)(self, sel, bundle);
    if (res && [bundle isKindOfClass:[NSBundle class]] &&
        [bundle.bundleIdentifier isEqualToString:@"com.apple.cocoa.IconRendering"]) {
        atomic_store(&gIconRenderingLib, (__bridge void *)res);
        ggIconVerboseLog(@"GGIcon: captured IconRendering RBShaderLibrary");
    }
    return res;
}

static id ggIconShaderInitWithLibFn(id self, SEL sel, id lib, NSString *fnName) {
    id targetLib = lib;
    if (atomic_load(&gShaderSwapEnabled) && lib && fnName &&
        (__bridge void *)lib == atomic_load(&gIconRenderingLib) &&
        ([fnName isEqualToString:@"glassHighlight"] ||
         [fnName isEqualToString:@"simplifiedShapeAwareGradientMask"])) {
        id ggLib = ggIconEnsure27ShaderLib();
        if (ggLib) {
            targetLib = ggLib;
            ggIconVerboseLog([NSString stringWithFormat:@"GGIcon: swapped shader %@", fnName]);
        }
    }
    return ((id (*)(id, SEL, id, id))gOrigShaderInitWithLibFn)(self, sel, targetLib, fnName);
}

static void ggIconInstallGlassStyle(BOOL enabled) {
    if (!enabled) {
        if (gIsIconAgent) ggIconFeatureLog("iconGlassStyle", NO, "disabled in settings");
        return;
    }
    if (!NSClassFromString(@"RBShaderLibrary") || !NSClassFromString(@"RBShader")) {
        if (!gIsIconAgent) return; // regular app without RenderBox loaded
        dlopen("/System/Library/PrivateFrameworks/RenderBox.framework/RenderBox", RTLD_LAZY);
    }
    BOOL logFail = gIsIconAgent || NSClassFromString(@"ICRFinalizedIcon") != nil;
    if (!ggIconCheckMethod("iconGlassStyle", "RBShaderLibrary", "defaultLibraryWithBundle:", "@24@0:8@16", YES, logFail) ||
        (!ggIconCheckMethod("iconGlassStyle", "RBShaderLibrary", "libraryWithContentsOfURL:", "@24@0:8@16", YES, NO) &&
         !ggIconCheckMethod("iconGlassStyle", "RBShaderLibrary", "libraryWithSource:", "@24@0:8@16", YES, logFail)) ||
        !ggIconCheckMethod("iconGlassStyle", "RBShader", "initWithLibrary:function:", "@32@0:8@16@24", NO, logFail)) {
        return;
    }

    Class libCls = NSClassFromString(@"RBShaderLibrary");
    Class shaderCls = NSClassFromString(@"RBShader");
    Method defLibM = class_getClassMethod(libCls, sel_registerName("defaultLibraryWithBundle:"));
    Method initFnM = class_getInstanceMethod(shaderCls, sel_registerName("initWithLibrary:function:"));
    gOrigDefLibWithBundle = method_setImplementation(defLibM, (IMP)ggIconDefaultLibraryWithBundle);
    gOrigShaderInitWithLibFn = method_setImplementation(initFnM, (IMP)ggIconShaderInitWithLibFn);
    atomic_store(&gShaderSwapEnabled, 1);
    ggIconFeatureLog("iconGlassStyle", YES, "checks passed");
}

// MARK: - Feature 2: iconPack27 (ISAssetCatalogResource redirection)

static BOOL ggIconLoadManifest(void) {
    NSString *root = nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    const char *envDir = getenv("GG_ICON_PACK_DIR");
    if (envDir && envDir[0]) {
        root = @(envDir);
    } else {
        NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithObject:@"/Library/GoldenGate/icons"];
        NSString *bundledInstalled = ggIconSiblingPath(@"Resources/Icons27");
        if (bundledInstalled) [candidates addObject:bundledInstalled];
        NSString *bundledDev = ggIconSiblingPath(@"../Resources/Icons27");
        if (bundledDev) [candidates addObject:[bundledDev stringByStandardizingPath]];
        for (NSString *cand in candidates) {
            if ([fm fileExistsAtPath:[cand stringByAppendingPathComponent:@"manifest.plist"]]) {
                root = cand;
                break;
            }
        }
    }
    if (!root) {
        if (gIsIconAgent) ggIconFeatureLog("iconPack27", NO, "icon pack not installed");
        return NO;
    }
    NSString *manifestPath = [root stringByAppendingPathComponent:@"manifest.plist"];
    NSDictionary *manifest = [NSDictionary dictionaryWithContentsOfFile:manifestPath];
    if (![manifest isKindOfClass:[NSDictionary class]]) {
        if (gIsIconAgent) ggIconFeatureLog("iconPack27", NO, "icon pack not installed");
        return NO;
    }
    NSNumber *ver = manifest[@"version"];
    NSDictionary *entries = manifest[@"entries"];
    if (![ver isKindOfClass:[NSNumber class]] || ver.intValue != 1 ||
        ![entries isKindOfClass:[NSDictionary class]] || entries.count == 0) {
        if (gIsIconAgent) ggIconFeatureLog("iconPack27", NO, "invalid icon pack manifest");
        return NO;
    }
    gPackRoot = root;
    gPackEntries = entries;
    NSString *hash = manifest[@"packHash"];
    gPackHash = ([hash isKindOfClass:[NSString class]] && hash.length > 0)
        ? (hash.length > 8 ? [hash substringToIndex:8] : hash)
        : @"custom";
    return YES;
}

static NSString *ggIconNormalizePath(NSString *path) {
    if (!path) return nil;
    return [path stringByStandardizingPath];
}

static id ggIconAssetCatalogResource(id self, SEL sel, NSURL *url, NSString *imageName,
                                     NSUInteger platform, signed char isAppLike, NSError **error) {
    if (atomic_load(&gPackEnabled) && [url isKindOfClass:[NSURL class]] && gPackEntries) {
        NSString *origPath = ggIconNormalizePath(url.path);
        NSDictionary *entry = origPath ? gPackEntries[origPath] : nil;
        if (!entry && origPath) {
            NSString *resolved = [origPath stringByResolvingSymlinksInPath];
            if (![resolved isEqualToString:origPath]) entry = gPackEntries[resolved];
        }
        if ([entry isKindOfClass:[NSDictionary class]]) {
            NSString *relCar = entry[@"car"];
            if ([relCar isKindOfClass:[NSString class]] && relCar.length > 0 &&
                ![relCar containsString:@".."] && ![relCar hasPrefix:@"/"]) {
                NSString *carPath = [gPackRoot stringByAppendingPathComponent:relCar];
                if ([[NSFileManager defaultManager] fileExistsAtPath:carPath]) {
                    NSString *mappedName = imageName;
                    NSDictionary *nameMap = entry[@"imageNameMap"];
                    if (imageName && [nameMap isKindOfClass:[NSDictionary class]]) {
                        NSString *candidate = nameMap[imageName];
                        if ([candidate isKindOfClass:[NSString class]] && candidate.length > 0) {
                            mappedName = candidate;
                        }
                    }
                    NSError *redirErr = nil;
                    NSURL *redirURL = [NSURL fileURLWithPath:carPath];
                    id res = ((id (*)(id, SEL, id, id, NSUInteger, signed char, NSError **))gOrigAssetCatalogResource)(
                        self, sel, redirURL, mappedName, platform, isAppLike, &redirErr);
                    if (res) {
                        ggIconVerboseLog([NSString stringWithFormat:@"GGIcon: redirected %@ (%@ -> %@)",
                                          origPath.lastPathComponent, imageName ?: @"nil", mappedName ?: @"nil"]);
                        return res;
                    }
                    // Fallback to original 26.x catalog on nil (e.g., partial renames inside CoreTypes.bundle).
                    ggIconVerboseLog([NSString stringWithFormat:@"GGIcon: fallback %@ (%@) err=%@",
                                      origPath, mappedName ?: @"nil", redirErr.localizedDescription ?: @"nil"]);
                }
            }
        }
    }
    return ((id (*)(id, SEL, id, id, NSUInteger, signed char, NSError **))gOrigAssetCatalogResource)(
        self, sel, url, imageName, platform, isAppLike, error);
}

static void ggIconInstallPack(BOOL enabled) {
    if (!enabled) {
        if (gIsIconAgent) ggIconFeatureLog("iconPack27", NO, "disabled in settings");
        return;
    }
    if (!ggIconLoadManifest()) return;
    if (!NSClassFromString(@"ISAssetCatalogResource")) {
        if (!gIsIconAgent) return;
        dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY);
    }
    BOOL logFail = gIsIconAgent || NSClassFromString(@"ISAssetCatalogResource") != nil;
    if (!ggIconCheckMethod("iconPack27", "ISAssetCatalogResource",
                           "assetCatalogResourceWithURL:imageName:platform:isAppLike:error:",
                           "@52@0:8@16@24Q32c40^@44", YES, logFail)) {
        return;
    }
    Class cls = NSClassFromString(@"ISAssetCatalogResource");
    Method m = class_getClassMethod(cls, sel_registerName("assetCatalogResourceWithURL:imageName:platform:isAppLike:error:"));
    gOrigAssetCatalogResource = method_setImplementation(m, (IMP)ggIconAssetCatalogResource);
    atomic_store(&gPackEnabled, 1);
    ggIconFeatureLog("iconPack27", YES, "checks passed");
}

// MARK: - Cache salt isolation (ISDefaults.cacheSaltString)

static NSString *ggIconCacheSaltString(id self, SEL sel) {
    NSString *orig = ((id (*)(id, SEL))gOrigCacheSaltString)(self, sel);
    if (!gCacheSaltSuffix) return orig;
    if (orig.length == 0) return gCacheSaltSuffix;
    return [orig stringByAppendingString:gCacheSaltSuffix];
}

static void ggIconInstallCacheSalt(BOOL glassOn, BOOL packOn) {
    if (!glassOn && !packOn) return;
    // Only salt iconservicesagent / processes with checked ISDefaults to isolate GGIcon variants.
    if (!ggIconCheckMethod("iconCacheSalt", "ISDefaults", "cacheSaltString", "@16@0:8", NO, NO)) return;
    gCacheSaltSuffix = [NSString stringWithFormat:@":ggicon27:g%d:p%d:%@",
                        glassOn ? 1 : 0, packOn ? 1 : 0, packOn ? (gPackHash ?: @"none") : @"none"];
    Class cls = NSClassFromString(@"ISDefaults");
    Method m = class_getInstanceMethod(cls, sel_registerName("cacheSaltString"));
    gOrigCacheSaltString = method_setImplementation(m, (IMP)ggIconCacheSaltString);
}

// MARK: - Public entry & constructor

void gg_icon_install(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @autoreleasepool {
#if !defined(__x86_64__)
            gIconState = "inactive:arch";
            return;
#endif
            NSDictionary *prefs = ggIconPrefs();
            gLogLevel = ggIconParseLogLevel(prefs[@"GGApp.logLevel"]);
            if ([prefs[@"GGApp.disable"] boolValue]) {
                gIconState = "inactive:disabled";
                return;
            }
            BOOL glassEnabled = ggIconBool(prefs, @"GGApp.iconGlassStyle", YES);
            BOOL packEnabled = ggIconBool(prefs, @"GGApp.iconPack27", YES);

            ggIconInstallGlassStyle(glassEnabled);
            ggIconInstallPack(packEnabled);

            BOOL glassActive = atomic_load(&gShaderSwapEnabled) != 0;
            BOOL packActive = atomic_load(&gPackEnabled) != 0;
            // Only apply cache salt in iconservicesagent (unless opted in via GG_ICON_SALT=1 for tests)
            // so unsalted Dock/Finder clients do not disagree on store salt when GGIcon is off in a host.
            if (gIsIconAgent || getenv("GG_ICON_SALT")) {
                ggIconInstallCacheSalt(glassActive, packActive);
            }
            gIconState = (glassActive || packActive) ? "active" : "inactive:features";
        }
    });
}

__attribute__((constructor)) static void ggIconInit(void) {
    @autoreleasepool {
#if !defined(__x86_64__)
        gIconState = "inactive:arch";
        return;
#endif
        char exe[PATH_MAX];
        uint32_t n = sizeof exe;
        if (_NSGetExecutablePath(exe, &n) != 0) return;
        BOOL isAgent = strstr(exe, "/CoreServices/iconservicesagent") != NULL || getenv("GG_ICON_FORCE_HOST") != NULL;
        if (!isAgent) {
            gIconState = "inactive:host";
            return;
        }
        gIsIconAgent = YES;
        NSDictionary *prefs = ggIconPrefs();
        gLogLevel = ggIconParseLogLevel(prefs[@"GGApp.logLevel"]);
        if ([prefs[@"GGApp.disable"] boolValue]) {
            gIconState = "inactive:disabled";
            return;
        }
        BOOL glassEnabled = ggIconBool(prefs, @"GGApp.iconGlassStyle", YES);
        BOOL packEnabled = ggIconBool(prefs, @"GGApp.iconPack27", YES);
        if (!glassEnabled && !packEnabled) {
            ggIconFeatureLog("iconGlassStyle", NO, "disabled in settings");
            ggIconFeatureLog("iconPack27", NO, "disabled in settings");
            gIconState = "inactive:disabled";
            return;
        }
        if (ggIconAgentCrashGuardTrips()) {
            gIconState = "inactive:guard";
            return;
        }
        gg_icon_install();
    }
}
