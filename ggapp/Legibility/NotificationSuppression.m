// NotificationSuppression.m: suppresses Notification Center banners and drawer cards for items already presented
// natively on the Dynamic Island (Timer, Alarm, Low Battery, AirDrop progress/open while preserving Ask prompts),
// leaving SoundController audio playback and cancellation intact. Foundation-only (no AppKit/SwiftUI).
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import "Legibility.h"

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSString *> *gBundleByIdentifier;
static __thread BOOL gSuppressNextSettings = NO;

static NSString *safeString(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return nil;
    id v = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

static NSDictionary *safeDict(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return nil;
    id v = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    return [v isKindOfClass:[NSDictionary class]] ? v : nil;
}

static void recordBundleMapping(NSString *ident, NSString *bundle) {
    if (!ident.length || !bundle.length) return;
    os_unfair_lock_lock(&gLock);
    if (!gBundleByIdentifier) gBundleByIdentifier = [NSMutableDictionary dictionary];
    if (gBundleByIdentifier.count >= 128 && !gBundleByIdentifier[ident]) [gBundleByIdentifier removeAllObjects];
    gBundleByIdentifier[ident] = [bundle copy];
    os_unfair_lock_unlock(&gLock);
}

static NSString *lookupBundleMapping(NSString *ident) {
    if (!ident.length) return nil;
    os_unfair_lock_lock(&gLock);
    NSString *b = gBundleByIdentifier[ident];
    os_unfair_lock_unlock(&gLock);
    return b;
}

static BOOL isMobileTimerCategory(NSString *category) {
    if (!category.length) return NO;
    static NSSet<NSString *> *cats;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cats = [NSSet setWithObjects:
            @"MTTimerCategory",
            @"MTAlarmCategory",
            @"MTAlarmNoSnoozeCategory",
            @"MTBedtimeAlarmCategory",
            @"MTWakeUpAlarmCategory",
            @"MTWakeUpAlarmNoSnoozeCategory",
            @"MTWakeUpAlarmNoSnoozeUncoordinatedCategory",
            @"MTWakeUpAlarmUncoordinatedCategory",
            nil];
    });
    return [cats containsObject:category];
}

static BOOL isAirDropBundleID(NSString *bundle) {
    return [bundle isEqualToString:@"com.apple.share.AirDrop.send"] || [bundle isEqualToString:@"com.apple.sharingd"];
}

static BOOL shouldSuppressRecord(id record) {
    if (!record) return NO;
    NSString *category = safeString(record, @selector(categoryIdentifier));
    if (isMobileTimerCategory(category)) return YES;
    NSString *ident = safeString(record, @selector(identifier));
    if (ident.length && [ident hasSuffix:@".low-battery"]) return YES;
    NSString *bundle = lookupBundleMapping(ident);
    if (!isAirDropBundleID(bundle)) bundle = safeString(record, @selector(iconApplicationIdentifier));
    if (!isAirDropBundleID(bundle)) bundle = safeString(record, @selector(defaultActionBundleIdentifier));
    if (!isAirDropBundleID(bundle)) bundle = category;
    if (isAirDropBundleID(bundle)) {
        id twoActions = safeDict(record, @selector(userInfo))[@"__alwaysShowTwoActions__"];
        if ([twoActions respondsToSelector:@selector(boolValue)] && [twoActions boolValue]) return NO;
        return YES;
    }
    return NO;
}

static BOOL checkMethod(const char *feature, Class c, SEL sel, const char *enc) {
    Method m = c ? class_getInstanceMethod(c, sel) : NULL;
    const char *actual = m ? method_getTypeEncoding(m) : NULL;
    if (actual && strcmp(actual, enc) == 0) return YES;
    NSString *reason = [NSString stringWithFormat:@"%s %s expected %s, got %s",
                        c ? class_getName(c) : "missing", sel_getName(sel), enc, actual ?: "missing"];
    gg_legibility_feature(feature, NO, reason.UTF8String);
    return NO;
}

static void hookMethod(NSHashTable *hooked, Class c, SEL sel, id (^factory)(IMP orig)) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) return;
    IMP orig = method_getImplementation(m);
    IMP rep = imp_implementationWithBlock(factory(orig));
    if (!class_addMethod(c, sel, rep, method_getTypeEncoding(m))) method_setImplementation(m, rep);
    (void)hooked;
}

void gg_notification_suppression_install_classes(Class recordCls, Class settingsCls, Class dndDetailsCls) {
    static NSHashTable *hooked;
    if (!hooked) hooked = [NSHashTable hashTableWithOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPersonality];

    const char *feat = "notification-suppression";
    if (!checkMethod(feat, recordCls, @selector(allowsLockScreenDestination), "c16@0:8") ||
        !checkMethod(feat, recordCls, @selector(presentationOptions), "Q16@0:8") ||
        !checkMethod(feat, recordCls, @selector(title), "@16@0:8") ||
        !checkMethod(feat, settingsCls, @selector(notificationCenterSetting), "q16@0:8") ||
        !checkMethod(feat, settingsCls, @selector(alertSetting), "q16@0:8")) {
        return;
    }

    if (dndDetailsCls && checkMethod("notification-suppression-dnd", dndDetailsCls, @selector(setBundleIdentifier:), "v24@0:8@16") &&
        ![hooked containsObject:dndDetailsCls]) {
        [hooked addObject:dndDetailsCls];
        SEL setBundle = @selector(setBundleIdentifier:);
        hookMethod(hooked, dndDetailsCls, setBundle, ^id(IMP orig) {
            void (*origFn)(id, SEL, id) = (void (*)(id, SEL, id))orig;
            return ^(id self, id bundleID) {
                origFn(self, setBundle, bundleID);
                recordBundleMapping(safeString(self, @selector(identifier)),
                                    [bundleID isKindOfClass:[NSString class]] ? bundleID : nil);
            };
        });
    }

    if (![hooked containsObject:recordCls]) {
        [hooked addObject:recordCls];
        SEL lockSel = @selector(allowsLockScreenDestination);
        hookMethod(hooked, recordCls, lockSel, ^id(IMP orig) {
            signed char (*origFn)(id, SEL) = (signed char (*)(id, SEL))orig;
            return ^signed char(id self) {
                if (shouldSuppressRecord(self)) return 0;
                return origFn(self, lockSel);
            };
        });
        SEL presSel = @selector(presentationOptions);
        hookMethod(hooked, recordCls, presSel, ^id(IMP orig) {
            unsigned long long (*origFn)(id, SEL) = (unsigned long long (*)(id, SEL))orig;
            return ^unsigned long long(id self) {
                if (shouldSuppressRecord(self)) {
                    gSuppressNextSettings = YES;
                    return 0;
                }
                gSuppressNextSettings = NO;
                return origFn(self, presSel);
            };
        });
        SEL titleSel = @selector(title);
        hookMethod(hooked, recordCls, titleSel, ^id(IMP orig) {
            id (*origFn)(id, SEL) = (id (*)(id, SEL))orig;
            return ^id(id self) {
                // NotificationModel.init calls title unconditionally after settings check, clearing TLS even when settings == nil.
                gSuppressNextSettings = NO;
                return origFn(self, titleSel);
            };
        });
    }

    if (![hooked containsObject:settingsCls]) {
        [hooked addObject:settingsCls];
        SEL ncSel = @selector(notificationCenterSetting);
        hookMethod(hooked, settingsCls, ncSel, ^id(IMP orig) {
            long long (*origFn)(id, SEL) = (long long (*)(id, SEL))orig;
            return ^long long(id self) {
                long long r = origFn(self, ncSel);
                return gSuppressNextSettings ? 1 : r;
            };
        });
        SEL alertSel = @selector(alertSetting);
        hookMethod(hooked, settingsCls, alertSel, ^id(IMP orig) {
            long long (*origFn)(id, SEL) = (long long (*)(id, SEL))orig;
            return ^long long(id self) {
                BOOL sup = gSuppressNextSettings;
                gSuppressNextSettings = NO;
                long long r = origFn(self, alertSel);
                return sup ? 1 : r;
            };
        });
    }
    gg_legibility_feature(feat, YES, "checks passed");
}

void gg_notification_suppression_install(void) {
    gg_notification_suppression_install_classes(
        objc_getClass("UNSNotificationRecord"),
        objc_getClass("UNNotificationSettings"),
        objc_getClass("DNDMutableClientEventDetails"));
}
