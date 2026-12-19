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
#include <errno.h>
#include <string.h>
#include <sys/sysctl.h>
#import "Legibility.h"

extern int gg_patch_got(const char *imageSuffix, void *target, void *replacement);
typedef void *(*GGXpcDictGetValueFn)(void *xdict, const char *key);

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSString *> *gBundleByIdentifier;
static struct { uint8_t uuid[16]; uint32_t bit; } gSuppressedUUIDs[256];
static uint32_t gSuppressedUUIDCount = 0;
static uint32_t gSuppressedUUIDHead = 0;
static __thread uint32_t gSettingsBit = 0;
static GGXpcDictGetValueFn gOrigXpcDictGetValue = NULL;
static const char kHideAlertContentKey = 0;
// v2: timer, firing alarm, battery, outgoing AirDrop, snooze, incoming AirDrop.
// Each filtered result remains borrowed for the lifetime of the XPC message.
static const char kFilteredArrayKeys[64] = {0};

#define GG_REPLACEMENT_BIT_COUNT 6
#define GG_AMBIGUOUS_UUID_CAP 16

typedef struct {
    BOOL ambiguous;
    BOOL hasUntrackedEntry;
    uint32_t uuidCount;
    uint8_t uuids[GG_AMBIGUOUS_UUID_CAP][16];
} GGAmbiguousBitState;

static pid_t gLastHostPID = 0;
static GGAmbiguousBitState gAmbiguousState[GG_REPLACEMENT_BIT_COUNT];

static NSString *safeString(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return nil;
    id v = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

static void recordBundleMapping(NSString *ident, NSString *bundle) {
    if (!ident.length) return;
    os_unfair_lock_lock(&gLock);
    if (!bundle.length) {
        [gBundleByIdentifier removeObjectForKey:ident];
        os_unfair_lock_unlock(&gLock);
        return;
    }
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

static BOOL recordOrCheckSuppressedUUID(const uint8_t uuid[16], uint32_t bit) {
    os_unfair_lock_lock(&gLock);
    for (uint32_t i = 0; i < gSuppressedUUIDCount; i++) {
        if (gSuppressedUUIDs[i].bit == bit && memcmp(gSuppressedUUIDs[i].uuid, uuid, 16) == 0) {
            os_unfair_lock_unlock(&gLock);
            return YES;
        }
    }
    gSuppressedUUIDs[gSuppressedUUIDHead].bit = bit;
    memcpy(gSuppressedUUIDs[gSuppressedUUIDHead].uuid, uuid, 16);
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
    return [s isEqualToString:@"com.apple.controlcenter.notifications.low-battery"];
}

static BOOL isControlCenterBundleID(NSString *value) {
    NSString *s = stripSystemCenterPrefix(value);
    return [s isEqualToString:@"com.apple.controlcenter"] ||
           [s isEqualToString:@"com.apple.controlcenter.notifications.low-battery"];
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

// The ControlCenter host publishes only currently visible replacements. The lower-level
// filter may subscribe to a separate name for an isolated host.
#import <notify.h>
#include <unistd.h>
static int replacementToken = NOTIFY_TOKEN_INVALID;
void gg_notification_subscribe_replacements(const char *name) {
    if (replacementToken == NOTIFY_TOKEN_INVALID) notify_register_check(name, &replacementToken);
}

static int bitIndexForSingleBit(uint32_t bit) {
    switch (bit) {
        case 1:  return 0;
        case 2:  return 1;
        case 4:  return 2;
        case 8:  return 3;
        case 16: return 4;
        case 32: return 5;
        default: return -1;
    }
}

static BOOL ggProcessAliveViaSysctl(pid_t pid, int *outErrno) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    struct kinfo_proc info;
    memset(&info, 0, sizeof info);
    size_t size = sizeof info;
    errno = 0;
    if (sysctl(mib, 4, &info, &size, NULL, 0) != 0) {
        if (outErrno) *outErrno = errno;
        return NO;
    }
    if (outErrno) *outErrno = 0;
    return size == sizeof info && info.kp_proc.p_pid == pid && info.kp_proc.p_stat != SZOMB;
}

// App Sandbox (application.sb) denies kill(pid, 0) to processes outside NotificationCenter's sandbox.
// Check dynamically looked-up NSRunningApplication (without linking AppKit) with sysctl verification/fallback.
static BOOL ggProcessAlive(pid_t pid) {
    if (pid <= 0) return NO;
    if (pid == getpid()) return YES;
    @autoreleasepool {
        Class runningAppCls = NSClassFromString(@"NSRunningApplication");
        SEL lookupSel = NSSelectorFromString(@"runningApplicationWithProcessIdentifier:");
        if (runningAppCls && [runningAppCls respondsToSelector:lookupSel]) {
            id app = ((id (*)(id, SEL, pid_t))objc_msgSend)(runningAppCls, lookupSel, pid);
            if (app) {
                SEL termSel = NSSelectorFromString(@"isTerminated");
                if ([app respondsToSelector:termSel] &&
                    ((BOOL (*)(id, SEL))objc_msgSend)(app, termSel)) {
                    return NO;
                }
                int sysctlErr = 0;
                if (ggProcessAliveViaSysctl(pid, &sysctlErr)) return YES;
                return sysctlErr == EPERM || sysctlErr == EACCES;
            }
        }
    }
    return ggProcessAliveViaSysctl(pid, NULL);
}

static uint32_t rawReplacementMask(void) {
    uint64_t state = 0;
    if (replacementToken == NOTIFY_TOKEN_INVALID || notify_get_state(replacementToken, &state) != NOTIFY_STATUS_OK) {
        os_unfair_lock_lock(&gLock);
        gLastHostPID = 0;
        memset(gAmbiguousState, 0, sizeof gAmbiguousState);
        os_unfair_lock_unlock(&gLock);
        return 0;
    }
    pid_t pid = (pid_t)(state >> 32);
    uint32_t mask = state & (sizeof kFilteredArrayKeys - 1);
    if (!mask || pid <= 0 || !ggProcessAlive(pid)) {
        os_unfair_lock_lock(&gLock);
        gLastHostPID = 0;
        memset(gAmbiguousState, 0, sizeof gAmbiguousState);
        os_unfair_lock_unlock(&gLock);
        return 0;
    }
    os_unfair_lock_lock(&gLock);
    if (gLastHostPID != pid) {
        gLastHostPID = pid;
        memset(gAmbiguousState, 0, sizeof gAmbiguousState);
    } else {
        for (int b = 0; b < GG_REPLACEMENT_BIT_COUNT; b++) {
            if ((mask & (1u << b)) == 0) {
                memset(&gAmbiguousState[b], 0, sizeof gAmbiguousState[b]);
            }
        }
    }
    os_unfair_lock_unlock(&gLock);
    return mask;
}

static uint32_t replacementMask(void) {
    uint32_t mask = rawReplacementMask();
    if (!mask) return 0;
    uint32_t ambiguous = 0;
    os_unfair_lock_lock(&gLock);
    for (int b = 0; b < GG_REPLACEMENT_BIT_COUNT; b++) {
        if (gAmbiguousState[b].ambiguous) ambiguous |= (1u << b);
    }
    os_unfair_lock_unlock(&gLock);
    return mask & ~ambiguous;
}

static BOOL hasReplacement(uint32_t bit) {
    return bit && (replacementMask() & bit) != 0;
}

// Returns YES when bit is unambiguously replaced by a live Island host.
// When bit is currently ambiguous, records uuid into gAmbiguousState so removing
// an earlier UUID cannot prematurely clear ambiguity while this alert remains active.
static BOOL hasUnambiguousReplacementForLiveUUID(uint32_t bit, const uint8_t uuid[16]) {
    if (!bit) return NO;
    uint32_t rawMask = rawReplacementMask();
    if ((rawMask & bit) == 0) return NO;
    int idx = bitIndexForSingleBit(bit);
    if (idx < 0) return NO;
    BOOL allowed = YES;
    os_unfair_lock_lock(&gLock);
    GGAmbiguousBitState *st = &gAmbiguousState[idx];
    if (st->ambiguous) {
        allowed = NO;
        BOOL seen = NO;
        for (uint32_t j = 0; j < st->uuidCount; j++) {
            if (memcmp(st->uuids[j], uuid, 16) == 0) { seen = YES; break; }
        }
        if (!seen) {
            if (st->uuidCount < GG_AMBIGUOUS_UUID_CAP) {
                memcpy(st->uuids[st->uuidCount++], uuid, 16);
            } else {
                st->hasUntrackedEntry = YES;
            }
        }
    }
    os_unfair_lock_unlock(&gLock);
    return allowed;
}

static uint32_t clockBit(NSString *category, NSString *bundle) {
    if (bundle.length && ![stripSystemCenterPrefix(bundle) isEqualToString:@"com.apple.clock"]) return 0;
    if ([category isEqualToString:@"AlarmSnoozeCountdown"]) return 16;
    return [category isEqualToString:@"MTTimerCategory"] ? 1 : 2;
}

static uint32_t recordReplacementBit(id record) {
    if (!record) return 0;
    NSString *category = safeString(record, @selector(categoryIdentifier));
    NSString *ident = safeString(record, @selector(identifier));
    NSString *bundle = safeString(record, @selector(defaultActionBundleIdentifier))
                    ?: safeString(record, @selector(iconApplicationIdentifier)) ?: lookupBundleMapping(ident);
    if (isMobileTimerCategory(category)) return clockBit(category, bundle);
    if (isLowBatteryBundleOrIdentifier(bundle) ||
        (isLowBatteryBundleOrIdentifier(ident) && (!bundle.length || isControlCenterBundleID(bundle)))) return 4;
    id rawInfo = [record respondsToSelector:@selector(userInfo)]
               ? ((id (*)(id, SEL))objc_msgSend)(record, @selector(userInfo)) : nil;
    if (rawInfo && ![rawInfo isKindOfClass:[NSDictionary class]]) return 0;
    NSDictionary *info = rawInfo;
    if (safeBool(info[@"__alwaysShowTwoActions__"])) return 0;
    if (bundle.length && !isAirDropBundleID(bundle)) return 0;
    if (!bundle.length) bundle = category;
    if (isAirDropSendBundleID(bundle)) return 8;
    if (safeBool(info[@"__airdrop__"])) return 32;
    return isSharingdBundleID(bundle) && [safeString(record, @selector(title)) isEqualToString:@"AirDrop"] ? 32 : 0;
}

static NSString *xpcString(void *xdict, const char *key, GGXpcDictGetValueFn origFn) {
    void *v = origFn(xdict, key);
    if (!v || xpc_get_type((__bridge xpc_object_t)v) != XPC_TYPE_STRING) return nil;
    const char *s = xpc_string_get_string_ptr((__bridge xpc_object_t)v);
    return (s && s[0]) ? @(s) : nil;
}

static BOOL xpcReadUserInfo(void *reqDict, GGXpcDictGetValueFn origFn, NSDictionary **outInfo) {
    *outInfo = nil;
    void *v = origFn(reqDict, "usda");
    if (!v) return YES;
    if (xpc_get_type((__bridge xpc_object_t)v) != XPC_TYPE_DATA) return NO;
    size_t len = xpc_data_get_length((__bridge xpc_object_t)v);
    const void *bytes = xpc_data_get_bytes_ptr((__bridge xpc_object_t)v);
    if (!bytes || len == 0 || len > 256 * 1024) return NO;
    NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:len freeWhenDone:NO];
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                          format:NULL
                                                           error:NULL];
    if (![plist isKindOfClass:[NSDictionary class]]) return NO;
    *outInfo = plist;
    return YES;
}

static NSString *xpcSoundName(void *reqDict, GGXpcDictGetValueFn origFn) {
    void *soun = origFn(reqDict, "soun");
    if (!soun || xpc_get_type((__bridge xpc_object_t)soun) != XPC_TYPE_DICTIONARY) return nil;
    return xpcString(soun, "nam", origFn);
}

static uint32_t xpcReplacementBit(void *recordDict, void *reqDict, GGXpcDictGetValueFn origFn) {
    NSString *category = xpcString(reqDict, "cate", origFn);
    NSString *app = xpcString(recordDict, "app", origFn);
    if (isMobileTimerCategory(category)) return app.length ? clockBit(category, app) : 0;
    NSString *ident = xpcString(reqDict, "iden", origFn);
    if (isLowBatteryBundleOrIdentifier(app) ||
        (isLowBatteryBundleOrIdentifier(ident) && (!app.length || isControlCenterBundleID(app)))) return 4;

    BOOL isADSend = isAirDropSendBundleID(app);
    BOOL isSharingd = isSharingdBundleID(app);
    if (!isADSend && !isSharingd) return 0;
    NSDictionary *info = nil;
    if (!xpcReadUserInfo(reqDict, origFn, &info)) return 0;
    if (safeBool(info[@"__alwaysShowTwoActions__"])) return 0;
    if (isADSend) return 8;
    NSString *title = xpcString(reqDict, "titl", origFn);
    if (safeBool(info[@"__airdrop__"]) || [title isEqualToString:@"AirDrop"] ||
        isAirDropSoundName(xpcSoundName(reqDict, origFn))) return 32;
    return 0;
}

static void reconcileRemovedUUIDsArray(xpc_object_t arr, size_t count) {
    os_unfair_lock_lock(&gLock);
    for (size_t i = 0; i < count; i++) {
        xpc_object_t elem = xpc_array_get_value(arr, i);
        if (!elem || xpc_get_type(elem) != XPC_TYPE_DATA || xpc_data_get_length(elem) != 16) continue;
        const uint8_t *bytes = (const uint8_t *)xpc_data_get_bytes_ptr(elem);
        if (!bytes) continue;
        for (int b = 0; b < GG_REPLACEMENT_BIT_COUNT; b++) {
            GGAmbiguousBitState *st = &gAmbiguousState[b];
            if (!st->ambiguous) continue;
            for (uint32_t j = 0; j < st->uuidCount; j++) {
                if (memcmp(st->uuids[j], bytes, 16) == 0) {
                    st->uuidCount--;
                    if (j < st->uuidCount) {
                        memcpy(st->uuids[j], st->uuids[st->uuidCount], 16);
                    }
                    break;
                }
            }
            if (!st->hasUntrackedEntry && st->uuidCount <= 1) {
                memset(st, 0, sizeof *st);
            }
        }
    }
    os_unfair_lock_unlock(&gLock);
}

typedef struct {
    uint32_t distinctCount;
    BOOL hasUntrackedEntry;
    uint32_t uuidCount;
    uint8_t uuids[GG_AMBIGUOUS_UUID_CAP][16];
} GGArrayBitScan;

static uint32_t scanAndReconcileArrayAmbiguity(xpc_object_t arr, size_t count, uint32_t mask,
                                               GGXpcDictGetValueFn origFn) {
    GGArrayBitScan scan[GG_REPLACEMENT_BIT_COUNT];
    memset(scan, 0, sizeof scan);
    NSMutableSet<NSString *> *scanIdens[GG_REPLACEMENT_BIT_COUNT] = {nil};
    BOOL hasRecord = NO;

    for (size_t i = 0; i < count; i++) {
        xpc_object_t elem = xpc_array_get_value(arr, i);
        if (!elem || xpc_get_type(elem) != XPC_TYPE_DICTIONARY) continue;
        void *elemPtr = (__bridge void *)elem;
        void *req = origFn(elemPtr, "req");
        if (!req || xpc_get_type((__bridge xpc_object_t)req) != XPC_TYPE_DICTIONARY) continue;
        hasRecord = YES;

        uint32_t bit = xpcReplacementBit(elemPtr, req, origFn);
        if ((mask & bit) == 0) continue;
        int idx = bitIndexForSingleBit(bit);
        if (idx < 0) continue;

        GGArrayBitScan *s = &scan[idx];
        void *uuidVal = origFn(elemPtr, "uuid");
        const uint8_t *uuidBytes = NULL;
        if (uuidVal && xpc_get_type((__bridge xpc_object_t)uuidVal) == XPC_TYPE_DATA &&
            xpc_data_get_length((__bridge xpc_object_t)uuidVal) == 16) {
            uuidBytes = (const uint8_t *)xpc_data_get_bytes_ptr((__bridge xpc_object_t)uuidVal);
        }
        if (uuidBytes) {
            BOOL seen = NO;
            for (uint32_t j = 0; j < s->uuidCount; j++) {
                if (memcmp(s->uuids[j], uuidBytes, 16) == 0) { seen = YES; break; }
            }
            if (!seen) {
                s->distinctCount++;
                if (s->uuidCount < GG_AMBIGUOUS_UUID_CAP) {
                    memcpy(s->uuids[s->uuidCount++], uuidBytes, 16);
                } else {
                    s->hasUntrackedEntry = YES;
                }
            }
        } else {
            s->hasUntrackedEntry = YES;
            NSString *iden = xpcString(req, "iden", origFn);
            if (iden.length) {
                if (!scanIdens[idx]) scanIdens[idx] = [NSMutableSet set];
                if (![scanIdens[idx] containsObject:iden]) {
                    [scanIdens[idx] addObject:iden];
                    s->distinctCount++;
                }
            } else {
                s->distinctCount++;
            }
        }
    }

    if (!hasRecord) return 0;

    uint32_t ambiguousInArr = 0;
    os_unfair_lock_lock(&gLock);
    for (int b = 0; b < GG_REPLACEMENT_BIT_COUNT; b++) {
        if ((mask & (1u << b)) == 0) continue;
        if (scan[b].distinctCount >= 2) {
            ambiguousInArr |= (1u << b);
            gAmbiguousState[b].ambiguous = YES;
            gAmbiguousState[b].hasUntrackedEntry = scan[b].hasUntrackedEntry;
            gAmbiguousState[b].uuidCount = scan[b].uuidCount;
            if (scan[b].uuidCount > 0) {
                memcpy(gAmbiguousState[b].uuids, scan[b].uuids, scan[b].uuidCount * 16);
            }
        } else if (scan[b].distinctCount == 1) {
            memset(&gAmbiguousState[b], 0, sizeof gAmbiguousState[b]);
        }
    }
    os_unfair_lock_unlock(&gLock);
    return ambiguousInArr;
}

void *gg_notification_suppression_filter_xpc(void *xdict, const char *key, GGXpcDictGetValueFn origFn) {
    if (!origFn) return NULL;
    void *val = origFn(xdict, key);
    if (!val || !xdict || !key) return val;

    if ((key[0] == 't' && strcmp(key, "titl") == 0) ||
        (key[0] == 'b' && strcmp(key, "body") == 0) ||
        (key[0] == 'a' && strcmp(key, "attr") == 0)) {
        NSNumber *bit = objc_getAssociatedObject((__bridge id)xdict, &kHideAlertContentKey);
        if (bit && hasReplacement(bit.unsignedIntValue)) return NULL;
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
        uint32_t bit;
        @autoreleasepool {
            bit = xpcReplacementBit(xdict, val, origFn);
        }
        if (!hasUnambiguousReplacementForLiveUUID(bit, uuidBytes)) return val;

        void *sound = origFn(val, "soun");
        if (!sound) return NULL; // A silent update must not consume the first audible delivery.
        if (xpc_get_type((__bridge xpc_object_t)sound) != XPC_TYPE_DICTIONARY) return val;
        if (recordOrCheckSuppressedUUID(uuidBytes, bit)) return NULL;
        objc_setAssociatedObject((__bridge id)val, &kHideAlertContentKey, @(bit), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return val;
    }

    if (xpc_get_type((__bridge xpc_object_t)val) == XPC_TYPE_ARRAY) {
        xpc_object_t arr = (__bridge xpc_object_t)val;
        size_t count = xpc_array_get_count(arr);
        if (count == 0) return val;
        uint32_t mask = rawReplacementMask();
        if (!mask) return val;
        if (strcmp(key, "uuids") == 0) {
            reconcileRemovedUUIDsArray(arr, count);
            return val;
        }
        const void *cacheKey = &kFilteredArrayKeys[mask];
        id cached = objc_getAssociatedObject((id)arr, cacheKey);
        if (cached) return (__bridge void *)cached;

        @autoreleasepool {
            uint32_t ambiguousInArr = scanAndReconcileArrayAmbiguity(arr, count, mask, origFn);
            uint32_t filterMask = mask & ~ambiguousInArr;
            if (!filterMask) return val;

            xpc_object_t filtered = nil;
            for (size_t i = 0; i < count; i++) {
                xpc_object_t elem = xpc_array_get_value(arr, i);
                void *elemPtr = (__bridge void *)elem;
                void *req = elem && xpc_get_type(elem) == XPC_TYPE_DICTIONARY ? origFn(elemPtr, "req") : NULL;
                if (req && xpc_get_type((__bridge xpc_object_t)req) == XPC_TYPE_DICTIONARY &&
                    (filterMask & xpcReplacementBit(elemPtr, req, origFn))) {
                    if (!filtered) {
                        filtered = xpc_array_create(NULL, 0);
                        for (size_t j = 0; j < i; j++) xpc_array_append_value(filtered, xpc_array_get_value(arr, j));
                    }
                } else if (filtered && elem) {
                    xpc_array_append_value(filtered, elem);
                }
            }
            if (!filtered) return val;
            // Concurrent readers must not replace a borrowed result another thread is using.
            @synchronized ((id)arr) {
                cached = objc_getAssociatedObject((id)arr, cacheKey);
                if (cached) return (__bridge void *)cached;
                objc_setAssociatedObject((id)arr, cacheKey, (id)filtered, OBJC_ASSOCIATION_RETAIN);
                return (__bridge void *)filtered;
            }
        }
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
                if (hasReplacement(recordReplacementBit(self))) return 0;
                return origFn(self, presentAlertSel);
            };
        });
        SEL lockSel = @selector(allowsLockScreenDestination);
        hookMethod(hooked, recordCls, lockSel, ^id(IMP orig) {
            signed char (*origFn)(id, SEL) = (signed char (*)(id, SEL))orig;
            return ^signed char(id self) {
                if (hasReplacement(recordReplacementBit(self))) return 0;
                return origFn(self, lockSel);
            };
        });
        SEL presSel = @selector(presentationOptions);
        hookMethod(hooked, recordCls, presSel, ^id(IMP orig) {
            unsigned long long (*origFn)(id, SEL) = (unsigned long long (*)(id, SEL))orig;
            return ^unsigned long long(id self) {
                uint32_t bit = recordReplacementBit(self);
                gSettingsBit = hasReplacement(bit) ? bit : 0;
                if (gSettingsBit) return 0;
                return origFn(self, presSel);
            };
        });
        SEL titleSel = @selector(title);
        hookMethod(hooked, recordCls, titleSel, ^id(IMP orig) {
            id (*origFn)(id, SEL) = (id (*)(id, SEL))orig;
            return ^id(id self) {
                // NotificationModel.init calls title unconditionally after settings check, clearing TLS even when settings == nil.
                gSettingsBit = 0;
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
                if (!hasReplacement(gSettingsBit)) gSettingsBit = 0;
                return gSettingsBit ? 1 : r;
            };
        });
        SEL alertSel = @selector(alertSetting);
        hookMethod(hooked, settingsCls, alertSel, ^id(IMP orig) {
            long long (*origFn)(id, SEL) = (long long (*)(id, SEL))orig;
            return ^long long(id self) {
                uint32_t bit = gSettingsBit;
                gSettingsBit = 0;
                long long r = origFn(self, alertSel);
                return hasReplacement(bit) ? 1 : r;
            };
        });
    }
    gg_legibility_feature(feat, YES, "checks passed");
}

void gg_notification_suppression_install(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gg_notification_subscribe_replacements("com.goldengate.island.presented.v2");
        gg_notification_suppression_install_xpc("/NotificationCenter.app/Contents/MacOS/NotificationCenter");
        gg_notification_suppression_install_classes(
            objc_getClass("UNSNotificationRecord"),
            objc_getClass("UNNotificationSettings"),
            objc_getClass("DNDMutableClientEventDetails"));
    });
}
