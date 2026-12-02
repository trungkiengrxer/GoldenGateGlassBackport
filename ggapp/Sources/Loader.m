// GGApp loader: runs in the dylib constructor (loaded via DYLD_INSERT_LIBRARIES into GUI apps).
// Enabled only when: x86_64; the process is an .app bundle (or a UI .appex, GGApp.appex) with a bundle ID;
// global defaults have no GGApp.disable = YES; the bundle ID is not in the default list or GGApp.exclude; the crash guard
// has not excluded it. Then calls each part per global defaults key (default YES): GGApp.flex, GGApp.trafficLights,
// GGApp.pocket, GGApp.toolbarPress, GGApp.sidebar, GGApp.windowCorners, GGApp.menuGlass (GGApp.sidebarGlass default NO).
// Log: <home>/Library/Logs/GoldenGate/ggapp.log (home = $GG_HOME or NSHomeDirectory(), the container for sandboxed apps).
// Crash guard: see crashGuardTrips (counts fault signals, not early exits).
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#import "Checks.h"
#include <sys/mman.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>

static NSString *gLogDir, *gBid;
static NSDictionary *gSettings;
static const char *gState = "inactive:init";

const char *gg_state(void) { return gState; }

void ggLog(NSString *fmt, ...) {
    if (!gLogDir) return;
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"%@ %@[%d] %@\n", [NSDate date], gBid ?: @"?", getpid(), msg];
    NSString *path = [gLogDir stringByAppendingPathComponent:@"ggapp.log"];
    // Independent processes also append feature lines to this file. Never seek on a separate descriptor.
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) { NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding]; (void)write(fd, data.bytes, data.length); close(fd); }
}

void gg_log_c(const char *s) { ggLog(@"%@", @(s)); }   // %s uses the system encoding and breaks non-ASCII text

void gg_feature_log(const char *feature, BOOL on, const char *reason) {
    if (!gLogDir) return;
    NSString *line = [NSString stringWithFormat:@"%@ [%d] feature %s=%s (%s)\n", [NSDate date], getpid(),
                      feature, on ? "on" : "off", on ? "checks passed" : reason];
    NSString *path = [gLogDir stringByAppendingPathComponent:@"ggapp.log"];
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) { NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding]; (void)write(fd, data.bytes, data.length); close(fd); }
}

static BOOL checkFailed(const char *feature, NSString *reason) {
    gg_feature_log(feature, NO, reason.UTF8String);
    return NO;
}

BOOL ggCheckMethod(const char *feature, const char *cls, const char *selector, const char *encoding, BOOL classMethod) {
    Class c = NSClassFromString(@(cls));
    Method m = c ? (classMethod ? class_getClassMethod(c, sel_registerName(selector))
                               : class_getInstanceMethod(c, sel_registerName(selector))) : NULL;
    const char *actual = m ? method_getTypeEncoding(m) : NULL;
    if (actual && strcmp(actual, encoding) == 0) return YES;
    return checkFailed(feature, [NSString stringWithFormat:@"%s %s expected %s, got %s", cls, selector, encoding, actual ?: "missing"]);
}

BOOL ggCheckIvar(const char *feature, const char *cls, const char *name, const char *encoding) {
    Class c = NSClassFromString(@(cls));
    Ivar iv = c ? class_getInstanceVariable(c, name) : NULL;
    const char *actual = iv ? ivar_getTypeEncoding(iv) : NULL;
    ptrdiff_t offset = iv ? ivar_getOffset(iv) : -1;
    // Swift-realized ivars may move. Consumers use the runtime offset, never a pre-realization cell.
    if (actual && strcmp(actual, encoding) == 0 && offset >= (ptrdiff_t)sizeof(void *)
        && offset % sizeof(void *) == 0 && (size_t)offset + sizeof(void *) <= class_getInstanceSize(c)) return YES;
    return checkFailed(feature, [NSString stringWithFormat:@"%s.%s ivar type/bounds mismatch", cls, name]);
}

BOOL ggCheckSymbol(const char *feature, const char *symbol) {
    return dlsym(RTLD_DEFAULT, symbol) != NULL || checkFailed(feature, [@"missing symbol " stringByAppendingString:@(symbol)]);
}

// Build inventory is complete (app.tsv A05.all453LinkedImports.exportSet). Only consuming types are checked here.
extern const char *const gg_spi_syms[];
BOOL ggCheckSPI(const char *feature, const char *typeName) {
    for (size_t i = 0; gg_spi_syms[i]; i++)
        if (strstr(gg_spi_syms[i], typeName) && !ggCheckSymbol(feature, gg_spi_syms[i])) return NO;
    return YES;
}

typedef struct { const void *metadata; uintptr_t state; } GGMetaResponse;
BOOL ggCheckVWT(const char *feature, const char *accessor, size_t size, size_t stride) {
    GGMetaResponse (*f)(uintptr_t) = dlsym(RTLD_DEFAULT, accessor);
    const void *meta = f ? f(0).metadata : NULL;
    const uint8_t *vwt = meta ? ((const uint8_t *const *)meta)[-1] : NULL;
    if (vwt && *(const size_t *)(vwt + 0x40) == size && *(const size_t *)(vwt + 0x48) == stride) return YES;
    return checkFailed(feature, [NSString stringWithFormat:@"%s VWT expected %zu/%zu", accessor, size, stride]);
}

BOOL ggCheckProtocol(const char *feature, const char *symbol, uint32_t signatures, uint32_t requirements, const uint32_t *flags) {
    const uint8_t *p = dlsym(RTLD_DEFAULT, symbol);
    if (!p || *(const uint32_t *)(p + 12) != signatures || *(const uint32_t *)(p + 16) != requirements)
        return checkFailed(feature, [NSString stringWithFormat:@"%s protocol requirement count", symbol]);
    for (uint32_t i = 0; i < requirements; i++)
        if (*(const uint32_t *)(p + 24 + signatures * 12 + i * 8) != flags[i])
            return checkFailed(feature, [NSString stringWithFormat:@"%s protocol requirement %u flags/order", symbol, i]);
    return YES;
}

BOOL ggCheckRequirement(const char *feature, const char *protocol, const char *requirement, uint32_t index) {
    const uint8_t *p = dlsym(RTLD_DEFAULT, protocol), *r = dlsym(RTLD_DEFAULT, requirement);
    if (p && r && r == p + 24 + *(const uint32_t *)(p + 12) * 12 + index * 8) return YES;
    return checkFailed(feature, [NSString stringWithFormat:@"%s requirement order", requirement]);
}

BOOL ggSettingDefault(NSString *key, BOOL def) {
    id v = gSettings[key];
    return v ? [v boolValue] : def;
}

BOOL ggSetting(NSString *key) { return ggSettingDefault(key, YES); }

BOOL gg_setting_c(const char *key) { return ggSetting(@(key)); }

/// Replaces the selector's IMP on exactly class c (adds the method to c if inherited, so the superclass is untouched).
/// NO if the class/selector is missing, or it is already our IMP (second call).
BOOL ggSwizzle(Class c, SEL s, IMP imp, IMP *orig) {
    if (!c) return NO;
    Method m = class_getInstanceMethod(c, s);
    if (!m || method_getImplementation(m) == imp) return NO;
    IMP old = method_getImplementation(m);
    if (class_addMethod(c, s, imp, method_getTypeEncoding(m))) *orig = old;
    else *orig = method_setImplementation(m, imp);
    return YES;
}

/// Calls f(image name, GOT slot) for each x86_64 stub `jmp *slot(%rip)` (FF 25 rel32) in __TEXT,__stubs of every image.
static void eachStubSlot(void (^f)(const char *image, void **slot)) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        unsigned long sz = 0;
        uint8_t *s = getsectiondata((const struct mach_header_64 *)_dyld_get_image_header(i), "__TEXT", "__stubs", &sz);
        for (unsigned long k = 0; s && k + 6 <= sz && s[k] == 0xff && s[k + 1] == 0x25; k += 6) {
            int32_t rel; memcpy(&rel, s + k + 2, 4);
            f(_dyld_get_image_name(i), (void **)(s + k + 6 + rel));
        }
    }
}

static BOOL hasSuffix(const char *s, const char *suf) {
    size_t a = strlen(s), b = strlen(suf);
    return a >= b && strcmp(s + a - b, suf) == 0;
}

/// Redirects calls to target from one image to replacement. In the shared cache an image's stubs point to coalesced GOT
/// slots outside its own __got (DesignLibrary: all 780 stubs), so slots are found through __stubs. Only patches slots no
/// other image shares (checks every loaded image). Returns the number of patched slots, -1 if a slot is shared.
/// Simplification: an image loaded later (dlopen) sharing a slot would be affected; recheck in a _dyld_register callback if seen.
int gg_patch_got(const char *imageSuffix, void *target, void *replacement) {
    if (!target || !replacement) return 0;
    NSMutableSet<NSValue *> *mine = [NSMutableSet set];
    eachStubSlot(^(const char *image, void **slot) {
        if (hasSuffix(image, imageSuffix) && *slot == target) [mine addObject:[NSValue valueWithPointer:slot]];
    });
    __block BOOL shared = NO;
    eachStubSlot(^(const char *image, void **slot) {
        if (!hasSuffix(image, imageSuffix) && [mine containsObject:[NSValue valueWithPointer:slot]]) {
            ggLog(@"GOT slot %p shared with %s, not patching", slot, image);
            shared = YES;
        }
    });
    if (shared) return -1;
    int n = 0;
    for (NSValue *v in mine) {
        void **slot = v.pointerValue;
        uintptr_t page = (uintptr_t)slot & ~(uintptr_t)(getpagesize() - 1);
        // Restore the exact previous page protection (read with mach_vm_region), do not assume read-only.
        mach_vm_address_t addr = page; mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info; mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t obj;
        if (mach_vm_region(mach_task_self(), &addr, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &cnt, &obj) != KERN_SUCCESS
            || addr > page) { ggLog(@"cannot read the page protection of GOT slot %p", slot); continue; }
        int old = (info.protection & VM_PROT_READ ? PROT_READ : 0) | (info.protection & VM_PROT_WRITE ? PROT_WRITE : 0);
        if (!(old & PROT_WRITE) && mprotect((void *)page, getpagesize(), old | PROT_WRITE)) { ggLog(@"mprotect of GOT slot failed %d", errno); continue; }
        *slot = replacement;
        if (!(old & PROT_WRITE)) mprotect((void *)page, getpagesize(), old);
        ggLog(@"patched GOT slot %p (previous page protection %d)", slot, old);
        n++;
    }
    return n;
}

static NSString *guardPath(NSString *ext) {
    return [[gLogDir stringByAppendingPathComponent:@"guard"] stringByAppendingPathComponent:[gBid stringByAppendingPathExtension:ext]];
}

// The crash guard counts real crashes: the fault signal handler appends 1 byte to <bundleID>.crashes and then lets the
// default signal action run (the handler restores SIG_DFL and returns: the faulting instruction reruns, and the system
// crash report keeps the original state). "Early deaths" are no longer counted: apps/appex using sudden termination get
// SIGKILL on quit (measured with System Settings) and appex are often ended quickly by the system, so the old approach
// excluded wrongly. After 3 consecutive crashes with no run surviving 60 s or exiting normally, <bundleID>.excluded is created.
static char gCrashFile[PATH_MAX];
static int gGuardTest;   // GG_GUARD_TEST: the handler calls _exit(1) right after recording, so tests produce no crash report

static void onCrash(int sig) {
    // Restore SIG_DFL manually: SA_RESETHAND does not apply to SIGILL/SIGTRAP (POSIX), otherwise the rerun trap enters the
    // handler forever (seen: a Swift fatalError hung the process and the counter file grew). sigaction is handler-safe.
    struct sigaction dfl = {0};
    dfl.sa_handler = SIG_DFL;
    sigaction(sig, &dfl, NULL);
    int fd = open(gCrashFile, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) { (void)write(fd, "x", 1); close(fd); }
    if (gGuardTest) _exit(1);
}

static void clearGuard(void) { unlink(gCrashFile); }

/// YES if the app has been excluded by the crash guard (or was just excluded now).
static BOOL crashGuardTrips(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:[gLogDir stringByAppendingPathComponent:@"guard"] withIntermediateDirectories:YES attributes:nil error:nil];
    if ([fm fileExistsAtPath:guardPath(@"excluded")]) return YES;
    strlcpy(gCrashFile, guardPath(@"crashes").fileSystemRepresentation, sizeof gCrashFile);
    unsigned long long crashes = [fm attributesOfItemAtPath:guardPath(@"crashes") error:nil].fileSize;
    if (crashes >= 3) {
        [fm createFileAtPath:guardPath(@"excluded") contents:nil attributes:nil];
        clearGuard();
        ggLog(@"crash guard: %llu consecutive crashes (none survived 60 s), self-excluded (delete %@ to re-enable)",
              crashes, guardPath(@"excluded"));
        return YES;
    }
    gGuardTest = getenv("GG_GUARD_TEST") != NULL;
    struct sigaction sa = {0};
    sa.sa_handler = onCrash;
    sa.sa_flags = SA_RESETHAND | SA_NODEFER;
    for (int s = 0, sigs[] = {SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGFPE, SIGTRAP}; s < 6; s++) {
        struct sigaction old;
        // Do not override a handler the process already installed (the app's own crash reporter): skip that signal.
        if (sigaction(sigs[s], NULL, &old) == 0 && old.sa_handler == SIG_DFL) sigaction(sigs[s], &sa, NULL);
    }
    atexit(clearGuard);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ clearGuard(); });
    return NO;
}

static void callInstall(const char *feature, const char *name, BOOL enabled) {
    if (!enabled) { gg_feature_log(feature, NO, "disabled in settings"); return; }
    void (*f)(void) = dlsym(RTLD_SELF, name);
    if (f) f(); else checkFailed(feature, [NSString stringWithFormat:@"missing installer %s", name]);
}

/// Installs the parts per settings. Safe to call again (each part skips itself if already installed).
void gg_install_all(void) {
    callInstall("flex", "gg_flex_install", ggSetting(@"GGApp.flex"));
    if (!ggSetting(@"GGApp.flex")) gg_feature_log("flexGlassButton", NO, "flex disabled in settings");
    callInstall("trafficLights", "gg_wc_install", ggSetting(@"GGApp.trafficLights"));
    callInstall("pocket", "gg_pocket_install", ggSetting(@"GGApp.pocket"));
    callInstall("toolbarPress", "gg_toolbar_press_install", ggSetting(@"GGApp.toolbarPress"));
    // Sidebar subfeatures check independently, even when the AppKit sidebar contract fails.
    callInstall("sidebar", "gg_sidebar_install", ggSetting(@"GGApp.sidebar"));
    callInstall("windowCorners", "gg_corners_install", ggSetting(@"GGApp.windowCorners"));
    callInstall("menuGlass", "gg_menu_glass_install", ggSetting(@"GGApp.menuGlass"));
    callInstall("appex", "gg_appex_env_install", ggSetting(@"GGApp.appex"));
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Appearance-Settings.extension"])
        callInstall("settingsSlider", "gg_settings_slider_install", ggSetting(@"GGApp.settingsSlider"));
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.VoiceMemos"])
        callInstall("voiceMemosWaveform", "gg_voicememos_install", ggSetting(@"GGApp.voiceMemosWaveform"));
    if (ggSetting(@"GGApp.legibility")) {   // 27 slider path (GGLegibility.dylib in the same directory)
        Dl_info me;
        if (dladdr((const void *)gg_install_all, &me) && me.dli_fname) {
            NSString *p = [[@(me.dli_fname) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"GGLegibility.dylib"];
            void *h = dlopen(p.fileSystemRepresentation, RTLD_NOW);
            void (*f)(void) = h ? dlsym(h, "gg_legibility_install") : NULL;
            if (f) f(); else {
                const char *error = dlerror() ?: "missing gg_legibility_install";
                ggLog(@"cannot load %@: %s", p, error);
                gg_feature_log("legibility", NO, error);
                gg_feature_log("appRecipes", NO, "legibility library unavailable");
            }
        }
    } else { gg_feature_log("legibility", NO, "disabled in settings"); gg_feature_log("appRecipes", NO, "legibility disabled in settings"); }
}

static NSArray *kDefaultExclude(void) {
    return @[@"com.apple.loginwindow", @"com.apple.dock", @"com.apple.WindowServer", @"com.apple.SecurityAgent",
             @"com.apple.LocalAuthentication.UIAgent", @"com.apple.UserNotificationCenter", @"com.apple.ScreenSaver.Engine",
             @"com.apple.systemuiserver", @"com.apple.controlcenter", @"com.apple.notificationcenterui",
             @"com.apple.Spotlight", @"com.apple.WindowManager"];
}

__attribute__((constructor)) static void ggAppInit(void) {
    @autoreleasepool {
#if !defined(__x86_64__)
        gState = "inactive:arch"; return;
#endif
        NSBundle *mb = [NSBundle mainBundle];
        gBid = mb.bundleIdentifier;
        // .appex: UI panes only (the stage 1 loader already filtered by extension point); GGApp.appex turns it off separately.
        BOOL appex = [mb.bundlePath hasSuffix:@".appex"];
        if ((![mb.bundlePath hasSuffix:@".app"] && !appex) || !gBid) { gState = "inactive:nobundle"; return; }
        const char *home = getenv("GG_HOME");
        gLogDir = [(home ? @(home) : NSHomeDirectory()) stringByAppendingPathComponent:@"Library/Logs/GoldenGate"];
        [[NSFileManager defaultManager] createDirectoryAtPath:gLogDir withIntermediateDirectories:YES attributes:nil error:nil];
        // Settings and the kill switch live in global defaults (GGApp.* keys): sandboxed apps cannot read /Users/Shared
        // (EPERM, tested) but can read the global domain through cfprefsd. GG_PREFS: replacement plist file (tests).
        const char *prefs = getenv("GG_PREFS");
        gSettings = prefs ? [NSDictionary dictionaryWithContentsOfFile:@(prefs)]
                          : [[NSUserDefaults standardUserDefaults] persistentDomainForName:NSGlobalDomain];
        if ([gSettings[@"GGApp.disable"] boolValue]) { gState = "inactive:disabled"; return; }
        if (appex && !ggSetting(@"GGApp.appex")) { gState = "inactive:appex"; return; }
        NSArray *excl = [kDefaultExclude() arrayByAddingObjectsFromArray:gSettings[@"GGApp.exclude"] ?: @[]];
        if ([excl containsObject:gBid]) { gState = "inactive:excluded"; return; }
        if (crashGuardTrips()) { gState = "inactive:guard"; return; }
        gState = "active";
        ggLog(@"loaded into %@", mb.bundlePath);
        gg_install_all();
    }
}
