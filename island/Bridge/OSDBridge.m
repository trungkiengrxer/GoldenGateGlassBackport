// GGIsland.dylib, M2: hooks every OSD entry point of ControlCenter 26.6 (25G72) SystemBannerService
// (_TtC16ControlCenterApp19SystemBannerService, selectors from `ipsw class-dump --arch x86_64`), reports each call to
// gg_island_osd_sink (default: os_log, subsystem com.goldengate.island, category osd) and forwards it unchanged.
// Inactive when the class is missing, when `defaults write com.goldengate.island disable -bool YES` is set, or with
// GG_ISLAND_DISABLE in the environment (tests). One missing/mismatched OSD selector disables that hook feature.
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <os/log.h>

extern void gg_island_log_feature(const char *, const char *) __attribute__((weak_import));
static void feature(NSString *name, NSString *failure) {
    if (gg_island_log_feature) gg_island_log_feature(name.UTF8String, failure.UTF8String);
}

static NSString *methodFailure(Class c, SEL selector, const char *encoding, BOOL classMethod) {
    if (!c) return @"missing class";
    Method m = classMethod ? class_getClassMethod(c, selector) : class_getInstanceMethod(c, selector);
    if (!m) return [NSString stringWithFormat:@"missing selector %s.%s", class_getName(c), sel_getName(selector)];
    if (strcmp(method_getTypeEncoding(m), encoding))
        return [NSString stringWithFormat:@"wrong encoding %s.%s", class_getName(c), sel_getName(selector)];
    return nil;
}

static NSString *osdFailure(Class c) {
    if (!c) return @"missing class SystemBannerService";
    // docs/multi-build/island.tsv 25G72 ControlCenter SystemBannerService rows 30-52, all ten builds.
    const char *selectors[] = {
        "showImage:onDisplayID:priority:msecUntilFade:", "showImage:onDisplayID:priority:msecUntilFade:withText:",
        "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:",
        "showImageAtPath:onDisplayID:priority:msecUntilFade:withText:", "fadeClassicImageOnDisplay:",
        "showFullScreenImage:onDisplayID:priority:msecToAnimate:", "showDisplayBrightness:value:max:isEnabled:",
        "showKeyboardBrightness:max:isEnabled:", "showVolume:max:isEnabled:", "showMute:max:isEnabled:",
        "showSmartRoutingConnected:", "showSmartRoutingConnectedWithUserInfo:", "showSmartRoutingConnected:batteryLevel:",
        "showSmartRoutingReverseRoute:text:completion:", "showSmartRoutingReverseRouteWithUserInfo:text:completion:",
        "showSmartRoutingLowBattery:productID:forCase:imageBundleIdentifier:imageName:batteryLevel:",
        "removeSmartRoutingForEvent:", "showListeningModeChange:address:", "showAccessoryWithType:text:batteryLevel:",
        "showAccessory:text:", "showAccessory:text:batteryLevel:", "showFocusMode:isOn:", "showLowBattery:"
    };
    const char *types[] = {
        "v36@0:8q16I24I28I32", "v44@0:8q16I24I28I32@36", "v48@0:8q16I24I28I32I36I40c44",
        "v44@0:8@16I24I28I32@36", "v20@0:8I16", "v36@0:8q16I24I28I32", "v40@0:8I16d20d28c36",
        "v36@0:8d16d24c32", "v36@0:8d16d24c32", "v36@0:8d16d24c32", "v24@0:8@16", "v24@0:8@16",
        "v32@0:8@16d24", "v40@0:8@16@24@?32", "v40@0:8@16@24@?32", "v56@0:8@16I24c28@32@40d48",
        "v24@0:8q16", "v32@0:8q16@24", "v40@0:8q16@24d32", "v32@0:8@16@24", "v40@0:8@16@24d32",
        "v28@0:8@16c24", "v24@0:8d16"
    };
    for (unsigned i = 0; i < sizeof(selectors) / sizeof(*selectors); i++) {
        NSString *failure = methodFailure(c, sel_registerName(selectors[i]), types[i], NO);
        if (failure) return failure;
    }
    return nil;
}

typedef void (*GGIslandOSDSink)(NSString *event, NSArray *args);

static os_log_t gg_log(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("com.goldengate.island", "osd"); });
    return log;
}

static void gg_log_sink(NSString *event, NSArray *args) {
    os_log(gg_log(), "%{public}@ %{public}@", event, [args componentsJoinedByString:@" | "]);
}

__attribute__((visibility("default"))) GGIslandOSDSink gg_island_osd_sink = gg_log_sink;
static int hooks;
__attribute__((visibility("default"))) int gg_island_hook_count(void) { return hooks; }

/// M3: set by the Swift island host. NO = the island shows this event, skip the 26.6 presentation. NULL = forward.
typedef BOOL (*GGIslandForward)(NSString *event, NSArray *args);
__attribute__((visibility("default"))) GGIslandForward gg_island_should_forward;
/// M3: YES = drop the 26.6 SystemBannerWindow ordering (Focus banner, an internal Swift request in 26.6).
typedef BOOL (*GGIslandSuppress)(void);
__attribute__((visibility("default"))) GGIslandSuppress gg_island_suppress_banner;
__attribute__((visibility("default"))) GGIslandSuppress gg_island_suppress_low_battery;
/// 27.3 Reverse Route: delivers consumed reverse-route events together with an opaque heap-copied completion token (0 = nil).
typedef void (*GGIslandReverseRouteSink)(NSString *event, NSArray *args, uint64_t completionToken);
__attribute__((visibility("default"))) GGIslandReverseRouteSink gg_island_reverse_route_sink;

typedef void (^Done)(void);
static os_unfair_lock gg_reverse_lock = OS_UNFAIR_LOCK_INIT;
static uint64_t gg_reverse_next_token = 0;
static NSMutableDictionary<NSNumber *, Done> *gg_reverse_completions;

static uint64_t gg_store_reverse_route_completion(Done done) {
    if (!done) return 0;
    Done copied = [done copy];
    os_unfair_lock_lock(&gg_reverse_lock);
    if (!gg_reverse_completions) gg_reverse_completions = [NSMutableDictionary new];
    uint64_t token = ++gg_reverse_next_token;
    if (token == 0) token = ++gg_reverse_next_token;
    gg_reverse_completions[@(token)] = copied;
    os_unfair_lock_unlock(&gg_reverse_lock);
    return token;
}

__attribute__((visibility("default"))) BOOL gg_island_invoke_reverse_route_completion(uint64_t token) {
    if (token == 0) return NO;
    Done block = nil;
    os_unfair_lock_lock(&gg_reverse_lock);
    NSNumber *key = @(token);
    block = gg_reverse_completions[key];
    if (block) [gg_reverse_completions removeObjectForKey:key];
    os_unfair_lock_unlock(&gg_reverse_lock);
    if (!block) return NO;
    block();
    return YES;
}

__attribute__((visibility("default"))) void gg_island_discard_reverse_route_completion(uint64_t token) {
    if (token == 0) return;
    os_unfair_lock_lock(&gg_reverse_lock);
    [gg_reverse_completions removeObjectForKey:@(token)];
    os_unfair_lock_unlock(&gg_reverse_lock);
}

__attribute__((visibility("default"))) NSUInteger gg_island_pending_reverse_route_count(void) {
    os_unfair_lock_lock(&gg_reverse_lock);
    NSUInteger count = gg_reverse_completions.count;
    os_unfair_lock_unlock(&gg_reverse_lock);
    return count;
}

/// Reports the call; returns whether the original must run.
static BOOL emit(SEL sel, NSArray *args) {
    NSString *name = NSStringFromSelector(sel);
    if (gg_island_osd_sink) gg_island_osd_sink(name, args);
    return gg_island_should_forward ? gg_island_should_forward(name, args) : YES;
}

/// Overrides `sel` on `c` itself: adds a method when `c` only inherits it (never patches the superclass), otherwise
/// replaces it. Returns the implementation to call as the original.
static IMP override(Class c, SEL sel, id block) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) { os_log(gg_log(), "missing selector %{public}s, skipped", sel_getName(sel)); return NULL; }
    IMP orig = method_getImplementation(m), imp = imp_implementationWithBlock(block);
    if (!class_addMethod(c, sel, imp, method_getTypeEncoding(m))) orig = method_setImplementation(m, imp);
    return orig;
}

/// Replaces the implementation of `sel` with `block`; returns the original IMP, or NULL (and logs) if `sel` is missing.
static IMP swap(Class c, SEL sel, id block) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) { os_log(gg_log(), "missing selector %{public}s, skipped", sel_getName(sel)); return NULL; }
    hooks++;
    return method_setImplementation(m, imp_implementationWithBlock(block));
}

static void (*o_image)(id, SEL, long long, unsigned, unsigned, unsigned);
static void (*o_imageText)(id, SEL, long long, unsigned, unsigned, unsigned, id);
static void (*o_imageChiclets)(id, SEL, long long, unsigned, unsigned, unsigned, unsigned, unsigned, signed char);
static void (*o_imagePath)(id, SEL, id, unsigned, unsigned, unsigned, id);
static void (*o_fadeClassic)(id, SEL, unsigned);
static void (*o_fullScreen)(id, SEL, long long, unsigned, unsigned, unsigned);
static void (*o_displayBrightness)(id, SEL, unsigned, double, double, signed char);
static void (*o_keyboardBrightness)(id, SEL, double, double, signed char);
static void (*o_volume)(id, SEL, double, double, signed char);
static void (*o_mute)(id, SEL, double, double, signed char);
static void (*o_srConnected)(id, SEL, id);
static void (*o_srConnectedInfo)(id, SEL, id);
static void (*o_srConnectedBattery)(id, SEL, id, double);
static void (*o_srReverse)(id, SEL, id, id, Done);
static void (*o_srReverseInfo)(id, SEL, id, id, Done);
static void (*o_srLowBattery)(id, SEL, id, unsigned, signed char, id, id, double);
static void (*o_srLowBatteryInfo)(id, SEL, id);
static void (*o_srRemove)(id, SEL, long long);
static void (*o_listening)(id, SEL, long long, id);
static void (*o_accessoryType)(id, SEL, long long, id, double);
static void (*o_accessory)(id, SEL, id, id);
static void (*o_accessoryBattery)(id, SEL, id, id, double);
static void (*o_focus)(id, SEL, id, signed char);
static void (*o_lowBattery)(id, SEL, double);

static id orNull(id o) { return o ?: [NSNull null]; }

/// Focus: on 26.6 the Focus banner is an internal Swift request in ControlCenter (log category system-banners,
/// "focusMode(activity:isOn:)"), not showFocusMode:isOn:, so the bridge observes Focus.framework FCActivityManager
/// (sharedActivityManager, addObserver:, activeActivityDidChangeForManager:) instead. Event args: identifier, display
/// name, SF symbol, color name of the active activity, or a single NSNull when Focus turns off.
@interface GGIslandFocusObserver : NSObject
@end
@implementation GGIslandFocusObserver
- (void)activeActivityDidChangeForManager:(id)manager {
    id a = [manager valueForKey:@"activeActivity"];
    NSArray *args = a ? @[orNull([a valueForKey:@"activityIdentifier"]), orNull([a valueForKey:@"activityDisplayName"]),
                          orNull([a valueForKey:@"activitySymbolImageName"]), orNull([a valueForKey:@"activityColorName"])]
                      : @[[NSNull null]];
    emit(_cmd, args);
}
@end

static void gg_island_observe_focus(void) {
    Class m = objc_getClass("FCActivityManager");
    // island.tsv I03.+sharedActivityManager.encoding / -addObserver:.encoding / -activeActivity.encoding,
    // and I03._FCActivity.*.encoding, rows 64-70 (25G72, repeated on every build).
    NSString *failure = methodFailure(m, @selector(sharedActivityManager), "@16@0:8", YES)
        ?: methodFailure(m, @selector(addObserver:), "v24@0:8@16", NO)
        ?: methodFailure(m, @selector(activeActivity), "@16@0:8", NO);
    Class activity = objc_getClass("_FCActivity");
    for (NSString *key in @[@"activityIdentifier", @"activityDisplayName", @"activitySymbolImageName", @"activityColorName"])
        if (!failure) failure = methodFailure(activity, NSSelectorFromString(key), "@16@0:8", NO);
    feature(@"focus", failure);
    if (failure) { os_log(gg_log(), "FCActivityManager missing, Focus not observed"); return; }
    static GGIslandFocusObserver *observer;
    observer = [GGIslandFocusObserver new];
    [[m performSelector:@selector(sharedActivityManager)] performSelector:@selector(addObserver:) withObject:observer];
    os_log(gg_log(), "Focus observer registered");
}

/// Swift island host (Bootstrap.swift); weak so the bridge also works alone.
extern void gg_island_start(void) __attribute__((weak_import));

static void (*o_bannerFront)(id, SEL, id);
static void (*o_bannerFrontRegardless)(id, SEL);
static void (*o_bannerMakeKeyFront)(id, SEL, id);

static BOOL gg_suppressed(void) {
    BOOL s = gg_island_suppress_banner && gg_island_suppress_banner();
    if (s) os_log(gg_log(), "26.6 SystemBannerWindow suppressed");
    return s;
}

static void gg_island_hook_banner_window(void) {
    Class w = objc_getClass("_TtC16ControlCenterApp18SystemBannerWindow");
    SEL a = @selector(orderFront:), b = @selector(orderFrontRegardless), k = @selector(makeKeyAndOrderFront:);
    // island.tsv I02.SystemBannerWindow.class-hierarchy (354), NSWindow ordering methods (54-56).
    Class panel = objc_getClass("NSPanel"), parent = w;
    while (parent && parent != panel) parent = class_getSuperclass(parent);
    NSString *failure = !w ? @"missing class SystemBannerWindow" : !panel || !parent ? @"SystemBannerWindow is not NSPanel" : nil;
    failure = failure ?: methodFailure(w, a, "v24@0:8@16", NO)
        ?: methodFailure(w, b, "v16@0:8", NO) ?: methodFailure(w, k, "v24@0:8@16", NO);
    feature(@"banner-window", failure);
    if (failure) { os_log(gg_log(), "SystemBannerWindow missing, Focus banner not suppressed"); return; }
    o_bannerFront = (void *)override(w, a, ^(id me, id sender) { if (!gg_suppressed()) o_bannerFront(me, a, sender); });
    o_bannerFrontRegardless = (void *)override(w, b, ^(id me) { if (!gg_suppressed()) o_bannerFrontRegardless(me, b); });
    o_bannerMakeKeyFront = (void *)override(w, k, ^(id me, id sender) { if (!gg_suppressed()) o_bannerMakeKeyFront(me, k, sender); });
}

static BOOL shouldSuppressUserNotification(id request) {
    SEL sel = @selector(identifier);
    if (!request || ![request respondsToSelector:sel]) return NO;
    id ident = ((id (*)(id, SEL))objc_msgSend)(request, sel);
    return [ident isKindOfClass:[NSString class]] && [ident hasSuffix:@".low-battery"];
}

__attribute__((visibility("default")))
void gg_island_hook_user_notifications_class(Class c) {
    static NSHashTable *hooked;
    if (!hooked) hooked = [NSHashTable hashTableWithOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPersonality];
    SEL sel = @selector(addNotificationRequest:withCompletionHandler:);
    NSString *failure = methodFailure(c, sel, "v32@0:8@16@?24", NO);
    if (c == objc_getClass("UNUserNotificationCenter")) feature(@"low-battery-notification", failure);
    if (failure || [hooked containsObject:c]) return;
    [hooked addObject:c];
    __block void (*orig)(id, SEL, id, void (^)(NSError *)) = NULL;
    orig = (void *)override(c, sel, ^(id me, id req, void (^done)(NSError *)) {
        if (shouldSuppressUserNotification(req) && gg_island_suppress_low_battery && gg_island_suppress_low_battery()) {
            os_log(gg_log(), "26.6 Low Battery user notification suppressed");
            if (done) done(nil);
            return;
        }
        if (orig) orig(me, sel, req, done);
    });
}

__attribute__((constructor)) static void gg_island_install(void) {
    Class c = objc_getClass("_TtC16ControlCenterApp19SystemBannerService");
    if (!c && !objc_getClass("_TtC16ControlCenterApp18SystemBannerWindow") &&
        ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.controlcenter"]) return;
    if (getenv("GG_ISLAND_DISABLE") || CFPreferencesGetAppBooleanValue(CFSTR("disable"), CFSTR("com.goldengate.island"), NULL)) {
        os_log(gg_log(), "disabled by kill switch");
        return;
    }
    NSString *failure = osdFailure(c);
    feature(@"osd-hooks", failure);
    if (!failure) {
    SEL s;
    s = @selector(showImage:onDisplayID:priority:msecUntilFade:);
    o_image = (void *)swap(c, s, ^(id me, long long i, unsigned d, unsigned p, unsigned f) {
        emit(s, @[@(i), @(d), @(p), @(f)]); o_image(me, s, i, d, p, f); });
    SEL sImageText = @selector(showImage:onDisplayID:priority:msecUntilFade:withText:);
    o_imageText = (void *)swap(c, sImageText, ^(id me, long long i, unsigned d, unsigned p, unsigned f, id t) {
        emit(sImageText, @[@(i), @(d), @(p), @(f), orNull(t)]); o_imageText(me, sImageText, i, d, p, f, t); });
    SEL sChiclets = @selector(showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:);
    o_imageChiclets = (void *)swap(c, sChiclets, ^(id me, long long i, unsigned d, unsigned p, unsigned f, unsigned fc, unsigned tc, signed char l) {
        if (emit(sChiclets, @[@(i), @(d), @(p), @(f), @(fc), @(tc), @(l)])) o_imageChiclets(me, sChiclets, i, d, p, f, fc, tc, l); });
    SEL sPath = @selector(showImageAtPath:onDisplayID:priority:msecUntilFade:withText:);
    o_imagePath = (void *)swap(c, sPath, ^(id me, id path, unsigned d, unsigned p, unsigned f, id t) {
        emit(sPath, @[orNull(path), @(d), @(p), @(f), orNull(t)]); o_imagePath(me, sPath, path, d, p, f, t); });
    SEL sFade = @selector(fadeClassicImageOnDisplay:);
    o_fadeClassic = (void *)swap(c, sFade, ^(id me, unsigned d) { emit(sFade, @[@(d)]); o_fadeClassic(me, sFade, d); });
    SEL sFull = @selector(showFullScreenImage:onDisplayID:priority:msecToAnimate:);
    o_fullScreen = (void *)swap(c, sFull, ^(id me, long long i, unsigned d, unsigned p, unsigned a) {
        emit(sFull, @[@(i), @(d), @(p), @(a)]); o_fullScreen(me, sFull, i, d, p, a); });
    SEL sDisp = @selector(showDisplayBrightness:value:max:isEnabled:);
    o_displayBrightness = (void *)swap(c, sDisp, ^(id me, unsigned b, double v, double m, signed char e) {
        if (emit(sDisp, @[@(b), @(v), @(m), @(e)])) o_displayBrightness(me, sDisp, b, v, m, e); });
    SEL sKbd = @selector(showKeyboardBrightness:max:isEnabled:);
    o_keyboardBrightness = (void *)swap(c, sKbd, ^(id me, double b, double m, signed char e) {
        if (emit(sKbd, @[@(b), @(m), @(e)])) o_keyboardBrightness(me, sKbd, b, m, e); });
    SEL sVol = @selector(showVolume:max:isEnabled:);
    o_volume = (void *)swap(c, sVol, ^(id me, double v, double m, signed char e) {
        if (emit(sVol, @[@(v), @(m), @(e)])) o_volume(me, sVol, v, m, e); });
    SEL sMute = @selector(showMute:max:isEnabled:);
    o_mute = (void *)swap(c, sMute, ^(id me, double v, double m, signed char e) {
        if (emit(sMute, @[@(v), @(m), @(e)])) o_mute(me, sMute, v, m, e); });
    SEL sSr = @selector(showSmartRoutingConnected:);
    o_srConnected = (void *)swap(c, sSr, ^(id me, id x) {
        if (emit(sSr, @[orNull(x)])) o_srConnected(me, sSr, x); });
    SEL sSrInfo = @selector(showSmartRoutingConnectedWithUserInfo:);
    o_srConnectedInfo = (void *)swap(c, sSrInfo, ^(id me, id x) {
        if (emit(sSrInfo, @[orNull(x)])) o_srConnectedInfo(me, sSrInfo, x); });
    SEL sSrBat = @selector(showSmartRoutingConnected:batteryLevel:);
    o_srConnectedBattery = (void *)swap(c, sSrBat, ^(id me, id x, double l) {
        if (emit(sSrBat, @[orNull(x), @(l)])) o_srConnectedBattery(me, sSrBat, x, l); });
    SEL sRev = @selector(showSmartRoutingReverseRoute:text:completion:);
    o_srReverse = (void *)swap(c, sRev, ^(id me, id r, id t, Done done) {
        NSArray *args = @[orNull(r), orNull(t)];
        if (emit(sRev, args)) {
            o_srReverse(me, sRev, r, t, done);
            return;
        }
        uint64_t token = gg_store_reverse_route_completion(done);
        if (gg_island_reverse_route_sink) {
            gg_island_reverse_route_sink(NSStringFromSelector(sRev), args, token);
        } else if (token != 0) {
            gg_island_discard_reverse_route_completion(token);
        }
    });
    SEL sRevInfo = @selector(showSmartRoutingReverseRouteWithUserInfo:text:completion:);
    o_srReverseInfo = (void *)swap(c, sRevInfo, ^(id me, id i, id t, Done done) {
        NSArray *args = @[orNull(i), orNull(t)];
        if (emit(sRevInfo, args)) {
            o_srReverseInfo(me, sRevInfo, i, t, done);
            return;
        }
        uint64_t token = gg_store_reverse_route_completion(done);
        if (gg_island_reverse_route_sink) {
            gg_island_reverse_route_sink(NSStringFromSelector(sRevInfo), args, token);
        } else if (token != 0) {
            gg_island_discard_reverse_route_completion(token);
        }
    });
    SEL sLow = @selector(showSmartRoutingLowBattery:productID:forCase:imageBundleIdentifier:imageName:batteryLevel:);
    o_srLowBattery = (void *)swap(c, sLow, ^(id me, id b, unsigned pid, signed char cs, id bid, id n, double l) {
        if (emit(sLow, @[orNull(b), @(pid), @(cs), orNull(bid), orNull(n), @(l)]))
            o_srLowBattery(me, sLow, b, pid, cs, bid, n, l); });
    // Optional 27.3 selector: absent on 26.6 ControlCenter; hook only when present with matching encoding.
    SEL sLowInfo = @selector(showSmartRoutingLowBatteryWithUserInfo:);
    if (!methodFailure(c, sLowInfo, "v24@0:8@16", NO)) {
        o_srLowBatteryInfo = (void *)override(c, sLowInfo, ^(id me, id i) {
            if (emit(sLowInfo, @[orNull(i)])) o_srLowBatteryInfo(me, sLowInfo, i); });
    }
    SEL sRemove = @selector(removeSmartRoutingForEvent:);
    o_srRemove = (void *)swap(c, sRemove, ^(id me, long long e) { emit(sRemove, @[@(e)]); o_srRemove(me, sRemove, e); });
    SEL sListen = @selector(showListeningModeChange:address:);
    o_listening = (void *)swap(c, sListen, ^(id me, long long m, id a) {
        if (emit(sListen, @[@(m), orNull(a)])) o_listening(me, sListen, m, a); });
    SEL sAccType = @selector(showAccessoryWithType:text:batteryLevel:);
    o_accessoryType = (void *)swap(c, sAccType, ^(id me, long long t, id x, double l) {
        if (emit(sAccType, @[@(t), orNull(x), @(l)])) o_accessoryType(me, sAccType, t, x, l); });
    SEL sAcc = @selector(showAccessory:text:);
    o_accessory = (void *)swap(c, sAcc, ^(id me, id a, id x) {
        if (emit(sAcc, @[orNull(a), orNull(x)])) o_accessory(me, sAcc, a, x); });
    SEL sAccBat = @selector(showAccessory:text:batteryLevel:);
    o_accessoryBattery = (void *)swap(c, sAccBat, ^(id me, id a, id x, double l) {
        if (emit(sAccBat, @[orNull(a), orNull(x), @(l)])) o_accessoryBattery(me, sAccBat, a, x, l); });
    SEL sFocus = @selector(showFocusMode:isOn:);
    o_focus = (void *)swap(c, sFocus, ^(id me, id m, signed char on) { emit(sFocus, @[orNull(m), @(on)]); o_focus(me, sFocus, m, on); });
    SEL sLowBat = @selector(showLowBattery:);
    o_lowBattery = (void *)swap(c, sLowBat, ^(id me, double b) { emit(sLowBat, @[@(b)]); o_lowBattery(me, sLowBat, b); });
    os_log(gg_log(), "hooks installed: %d", hooks);
    }
    gg_island_hook_banner_window();
    gg_island_hook_user_notifications_class(objc_getClass("UNUserNotificationCenter"));
    dispatch_async(dispatch_get_main_queue(), ^{   // after ControlCenter finishes launching
        gg_island_observe_focus();
        if (gg_island_start) gg_island_start();
    });
}
