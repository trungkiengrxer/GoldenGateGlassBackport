// NotificationSuppression.m: suppresses Notification Center banners and drawer cards for items already presented
// natively on the Dynamic Island (Timer, Alarm, Low Battery, AirDrop progress/open while preserving Ask prompts),
// leaving SoundController audio playback and cancellation intact. Foundation-only (no AppKit/SwiftUI).
//
// macOS 26.6 NotificationCenter.app delivers live notifications over the ServerConnection.swift XPC pipeline
// (NotificationRecord.init(xpc:) at 0x1001e9b94 -> _messagePresentNotification at 0x1000809b6 -> hasAlertContent
// at 0x1001e3fa4 -> UI at 0x1000efcf5 + SoundController at 0x100080aa6), while UNSNotificationRecord is inactive.
// Patching NotificationCenter's exclusive _xpc_dictionary_get_value GOT import filters both live deliveries
// (hiding titl/body/attr on first sound-bearing delivery so SoundController plays and cancels normally, and dropping
// non-sound records and _messageUpdateAlert duplicates for the same UUID) and restored/delivered record arrays.
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <xpc/xpc.h>
#include <dlfcn.h>
#include <string.h>
#import "Legibility.h"

extern int gg_patch_got(const char *imageSuffix, void *target, void *replacement);
typedef void *(*GGXpcDictGetValueFn)(void *xdict, const char *key);

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSString *> *gBundleByIdentifier;
static uint8_t gSuppressedUUIDs[256][16];
static uint32_t gSuppressedUUIDCount = 0;
static uint32_t gSuppressedUUIDHead = 0;
static __thread BOOL gSuppressNextSettings = NO;
static GGXpcDictGetValueFn gOrigXpcDictGetValue = NULL;
static const char kHideAlertContentKey = 0;
static const char kFilteredArrayKey = 0;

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

static BOOL recordOrCheckSuppressedUUID(const uint8_t uuid[16]) {
    os_unfair_lock_lock(&gLock);
    for (uint32_t i = 0; i < gSuppressedUUIDCount; i++) {
        if (memcmp(gSuppressedUUIDs[i], uuid, 16) == 0) {
            os_unfair_lock_unlock(&gLock);
            return YES;
        }
    }
    memcpy(gSuppressedUUIDs[gSuppressedUUIDHead], uuid, 16);
    gSuppressedUUIDHead = (gSuppressedUUIDHead + 1) & 255;
    if (gSuppressedUUIDCount < 256) gSuppressedUUIDCount++;
    os_unfair_lock_unlock(&gLock);
    return NO;
}

static NSString *stripSystemCenterPrefix(NSString *bundle) {
    if (!bundle.length) return nil;
    NSRange r = [bundle rangeOfString:@"_system_center_:" options:NSCaseInsensitiveSearch | NSAnchoredSearch];
    return r.location == 0 ? [bundle substringFromIndex:r.length] : bundle;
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
            @"AlarmSnoozeCountdown",
            @"MTBedtimeAlarmCategory",
            @"MTWakeUpAlarmCategory",
            @"MTWakeUpAlarmNoSnoozeCategory",
            @"MTWakeUpAlarmNoSnoozeUncoordinatedCategory",
            @"MTWakeUpAlarmUncoordinatedCategory",
            nil];
    });
    return [cats containsObject:category];
}

static BOOL safeBool(id obj) {
    return [obj respondsToSelector:@selector(boolValue)] && [obj boolValue];
}

static BOOL isLowBatteryBundleOrIdentifier(NSString *value) {
    NSString *s = stripSystemCenterPrefix(value);
    return s.length && [s hasSuffix:@".low-battery"];
}

static BOOL isAirDropSendBundleID(NSString *bundle) {
    return [stripSystemCenterPrefix(bundle) isEqualToString:@"com.apple.share.AirDrop.send"];
}

static BOOL isSharingdBundleID(NSString *bundle) {
    return [stripSystemCenterPrefix(bundle) isEqualToString:@"com.apple.sharingd"];
}

static BOOL isAirDropBundleID(NSString *bundle) {
    return isAirDropSendBundleID(bundle) || isSharingdBundleID(bundle);
}

static BOOL isAirDropSoundName(NSString *soundName) {
    return soundName.length &&
           [soundName rangeOfString:@"Air Drop" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL shouldSuppressRecord(id record) {
    if (!record) return NO;
    NSString *category = safeString(record, @selector(categoryIdentifier));
    if (isMobileTimerCategory(category)) return YES;
    NSString *ident = safeString(record, @selector(identifier));
    if (isLowBatteryBundleOrIdentifier(ident)) return YES;
    NSDictionary *info = safeDict(record, @selector(userInfo));
    BOOL twoActions = safeBool(info[@"__alwaysShowTwoActions__"]);
    if (twoActions) return NO;
    if (safeBool(info[@"__airdrop__"])) return YES;
    NSString *bundle = lookupBundleMapping(ident);
    if (isLowBatteryBundleOrIdentifier(bundle)) return YES;
    if (!isAirDropBundleID(bundle)) bundle = safeString(record, @selector(iconApplicationIdentifier));
    if (isLowBatteryBundleOrIdentifier(bundle)) return YES;
    if (!isAirDropBundleID(bundle)) bundle = safeString(record, @selector(defaultActionBundleIdentifier));
    if (!isAirDropBundleID(bundle)) bundle = category;
    if (isAirDropSendBundleID(bundle)) return YES;
    if (isSharingdBundleID(bundle)) {
        return [safeString(record, @selector(title)) isEqualToString:@"AirDrop"];
    }
    return NO;
}

static NSString *xpcString(void *xdict, const char *key, GGXpcDictGetValueFn origFn) {
    void *v = origFn(xdict, key);
    if (!v || xpc_get_type((__bridge xpc_object_t)v) != XPC_TYPE_STRING) return nil;
    const char *s = xpc_string_get_string_ptr((__bridge xpc_object_t)v);
    return (s && s[0]) ? @(s) : nil;
}

static NSDictionary *xpcUserInfo(void *reqDict, BOOL forceDecode, GGXpcDictGetValueFn origFn) {
    void *v = origFn(reqDict, "usda");
    if (!v || xpc_get_type((__bridge xpc_object_t)v) != XPC_TYPE_DATA) return nil;
    size_t len = xpc_data_get_length((__bridge xpc_object_t)v);
    const void *bytes = xpc_data_get_bytes_ptr((__bridge xpc_object_t)v);
    if (!bytes || len == 0 || len > 256 * 1024) return nil;
    if (!forceDecode &&
        !memmem(bytes, len, "__airdrop__", 11) &&
        !memmem(bytes, len, "__alwaysShowTwoActions__", 24)) {
        return nil;
    }
    NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:len freeWhenDone:NO];
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                          format:NULL
                                                           error:NULL];
    return [plist isKindOfClass:[NSDictionary class]] ? plist : nil;
}

static NSString *xpcSoundName(void *reqDict, GGXpcDictGetValueFn origFn) {
    void *soun = origFn(reqDict, "soun");
    if (!soun || xpc_get_type((__bridge xpc_object_t)soun) != XPC_TYPE_DICTIONARY) return nil;
    return xpcString(soun, "nam", origFn);
}

static BOOL shouldSuppressXPCRecord(void *recordDict, void *reqDict, GGXpcDictGetValueFn origFn) {
    NSString *category = xpcString(reqDict, "cate", origFn);
    if (isMobileTimerCategory(category)) return YES;
    NSString *app = xpcString(recordDict, "app", origFn);
    NSString *ident = xpcString(reqDict, "iden", origFn);
    if (isLowBatteryBundleOrIdentifier(app) || isLowBatteryBundleOrIdentifier(ident)) return YES;

    BOOL isADSend = isAirDropSendBundleID(app);
    BOOL isSharingd = isSharingdBundleID(app);
    NSDictionary *info = xpcUserInfo(reqDict, isADSend || isSharingd, origFn);
    if (safeBool(info[@"__alwaysShowTwoActions__"])) return NO;
    if (safeBool(info[@"__airdrop__"])) return YES;
    if (isADSend) return YES;
    if (isSharingd) {
        NSString *title = xpcString(reqDict, "titl", origFn);
        if ([title isEqualToString:@"AirDrop"]) return YES;
        return isAirDropSoundName(xpcSoundName(reqDict, origFn));
    }
    return NO;
}

void *gg_notification_suppression_filter_xpc(void *xdict, const char *key, GGXpcDictGetValueFn origFn) {
    if (!origFn) return NULL;
    void *val = origFn(xdict, key);
    if (!val || !xdict || !key) return val;

    if ((key[0] == 't' && strcmp(key, "titl") == 0) ||
        (key[0] == 'b' && strcmp(key, "body") == 0) ||
        (key[0] == 'a' && strcmp(key, "attr") == 0)) {
        if (objc_getAssociatedObject((__bridge id)xdict, &kHideAlertContentKey) != nil) return NULL;
        return val;
    }

    if (key[0] == 'r' && strcmp(key, "req") == 0 &&
        xpc_get_type((__bridge xpc_object_t)val) == XPC_TYPE_DICTIONARY) {
        if (objc_getAssociatedObject((__bridge id)val, &kHideAlertContentKey) != nil) return val;
        void *uuidVal = origFn(xdict, "uuid");
        if (!uuidVal || xpc_get_type((__bridge xpc_object_t)uuidVal) != XPC_TYPE_DATA ||
            xpc_data_get_length((__bridge xpc_object_t)uuidVal) != 16) {
            return val;
        }
        const uint8_t *uuidBytes = (const uint8_t *)xpc_data_get_bytes_ptr((__bridge xpc_object_t)uuidVal);
        if (!uuidBytes) return val;
        BOOL suppress = NO;
        @autoreleasepool {
            suppress = shouldSuppressXPCRecord(xdict, val, origFn);
        }
        if (!suppress) return val;

        BOOL hasSound = (origFn(val, "soun") != NULL);
        BOOL alreadySeen = recordOrCheckSuppressedUUID(uuidBytes);
        if (!hasSound || alreadySeen) return NULL;
        objc_setAssociatedObject((__bridge id)val, &kHideAlertContentKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return val;
    }

    if (xpc_get_type((__bridge xpc_object_t)val) == XPC_TYPE_ARRAY) {
        id cached = objc_getAssociatedObject((__bridge id)val, &kFilteredArrayKey);
        if (cached) return (__bridge void *)cached;
        xpc_object_t arr = (__bridge xpc_object_t)val;
        size_t count = xpc_array_get_count(arr);
        if (count == 0) return val;

        void *result = val;
        @autoreleasepool {
            BOOL anySuppressed = NO;
            for (size_t i = 0; i < count; i++) {
                xpc_object_t elem = xpc_array_get_value(arr, i);
                if (!elem || xpc_get_type(elem) != XPC_TYPE_DICTIONARY) continue;
                void *elemPtr = (__bridge void *)elem;
                void *reqVal = origFn(elemPtr, "req");
                if (!reqVal || xpc_get_type((__bridge xpc_object_t)reqVal) != XPC_TYPE_DICTIONARY) continue;
                if (shouldSuppressXPCRecord(elemPtr, reqVal, origFn)) {
                    anySuppressed = YES;
                    break;
                }
            }
            if (anySuppressed) {
                xpc_object_t filtered = xpc_array_create(NULL, 0);
                for (size_t i = 0; i < count; i++) {
                    xpc_object_t elem = xpc_array_get_value(arr, i);
                    if (elem && xpc_get_type(elem) == XPC_TYPE_DICTIONARY) {
                        void *elemPtr = (__bridge void *)elem;
                        void *reqVal = origFn(elemPtr, "req");
                        if (reqVal && xpc_get_type((__bridge xpc_object_t)reqVal) == XPC_TYPE_DICTIONARY &&
                            shouldSuppressXPCRecord(elemPtr, reqVal, origFn)) {
                            continue;
                        }
                    }
                    if (elem) xpc_array_append_value(filtered, elem);
                }
                objc_setAssociatedObject((__bridge id)val, &kFilteredArrayKey, (id)filtered,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                result = (__bridge void *)filtered;
            }
        }
        return result;
    }

    return val;
}

static void *ggXpcDictGetValue(void *xdict, const char *key) {
    return gg_notification_suppression_filter_xpc(xdict, key, gOrigXpcDictGetValue);
}

BOOL gg_notification_suppression_install_xpc(const char *imageSuffix) {
    const char *feat = "notification-suppression-xpc";
    void *sym = dlsym(RTLD_DEFAULT, "xpc_dictionary_get_value");
    if (!sym) {
        gg_legibility_feature(feat, NO, "missing xpc_dictionary_get_value export");
        return NO;
    }
    xpc_object_t probe = xpc_dictionary_create(NULL, NULL, 0);
    objc_setAssociatedObject((id)probe, &kHideAlertContentKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL assocOK = (objc_getAssociatedObject((id)probe, &kHideAlertContentKey) != nil);
    if (!assocOK) {
        gg_legibility_feature(feat, NO, "OS_xpc_dictionary associated object probe failed");
        return NO;
    }
    gOrigXpcDictGetValue = (GGXpcDictGetValueFn)sym;
    int patched = gg_patch_got(imageSuffix, sym, (void *)ggXpcDictGetValue);
    if (patched <= 0) {
        gg_legibility_feature(feat, NO, patched < 0 ? "shared xpc_dictionary_get_value GOT slot"
                                                    : "no xpc_dictionary_get_value GOT slot");
        return NO;
    }
    gg_legibility_feature(feat, YES, "checks passed");
    return YES;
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
    if (!checkMethod(feat, recordCls, @selector(shouldPresentAlert), "c16@0:8") ||
        !checkMethod(feat, recordCls, @selector(allowsLockScreenDestination), "c16@0:8") ||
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
        SEL presentAlertSel = @selector(shouldPresentAlert);
        hookMethod(hooked, recordCls, presentAlertSel, ^id(IMP orig) {
            signed char (*origFn)(id, SEL) = (signed char (*)(id, SEL))orig;
            return ^signed char(id self) {
                if (shouldSuppressRecord(self)) return 0;
                return origFn(self, presentAlertSel);
            };
        });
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
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gg_notification_suppression_install_xpc("/NotificationCenter.app/Contents/MacOS/NotificationCenter");
        gg_notification_suppression_install_classes(
            objc_getClass("UNSNotificationRecord"),
            objc_getClass("UNNotificationSettings"),
            objc_getClass("DNDMutableClientEventDetails"));
    });
}
