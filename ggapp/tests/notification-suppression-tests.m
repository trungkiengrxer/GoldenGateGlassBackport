// GGLegibility Notification Center duplicate suppression tests (compiled without AppKit!).
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <xpc/xpc.h>
#import <notify.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#include <mach-o/dyld.h>
#import <dlfcn.h>

typedef void *(*GGXpcDictGetValueFn)(void *xdict, const char *key);
extern void gg_notification_suppression_install_classes(Class recordCls, Class settingsCls, Class dndDetailsCls);
extern void *gg_notification_suppression_filter_xpc(void *xdict, const char *key, GGXpcDictGetValueFn origFn);
extern BOOL gg_notification_suppression_install_xpc(const char *imageSuffix);
extern void gg_notification_subscribe_airdrop_rx(const char *prefix);
extern uint64_t gg_notification_airdrop_transfer_tag(const char *transferID);

static int failures;
static void expect(BOOL ok, NSString *name) {
    printf("%s nc-suppress.%s\n", ok ? "OK  " : "FAIL", name.UTF8String);
    if (!ok) failures++;
}

@interface FakeUNSRecord : NSObject
@property (copy) NSString *identifier;
@property (copy) NSString *categoryIdentifier;
@property (copy) NSString *iconApplicationIdentifier;
@property (copy) NSString *defaultActionBundleIdentifier;
@property (copy) NSDictionary *userInfo;
@property (copy) NSString *title;
@property BOOL rawAllowsLockScreen;
@property BOOL rawShouldPresentAlert;
@property unsigned long long rawPresentationOptions;
@property BOOL rawHasSound;
@end
@implementation FakeUNSRecord
- (signed char)allowsLockScreenDestination { return _rawAllowsLockScreen ? 1 : 0; }
- (signed char)shouldPresentAlert { return _rawShouldPresentAlert ? 1 : 0; }
- (unsigned long long)presentationOptions { return _rawPresentationOptions; }
- (signed char)hasSound { return _rawHasSound ? 1 : 0; }
@end

@interface FakeUNSettings : NSObject
@property long long rawNCSetting;
@property long long rawAlertSetting;
@property long long rawSoundSetting;
@end
@implementation FakeUNSettings
- (long long)notificationCenterSetting { return _rawNCSetting; }
- (long long)alertSetting { return _rawAlertSetting; }
- (long long)soundSetting { return _rawSoundSetting; }
@end

@interface FakeDNDDetails : NSObject
@property (copy) NSString *identifier;
@property (copy) NSString *bundleIdentifier;
@end
@implementation FakeDNDDetails
@end

static FakeUNSRecord *makeRecord(NSString *ident, NSString *cat, NSDictionary *info, BOOL sound) {
    FakeUNSRecord *r = [FakeUNSRecord new];
    r.identifier = ident; r.categoryIdentifier = cat; r.userInfo = info;
    r.title = @"Title";
    r.rawAllowsLockScreen = YES;
    r.rawShouldPresentAlert = YES;
    r.rawPresentationOptions = 24;   // Banner (16) | List (8)
    r.rawHasSound = sound;
    return r;
}

static FakeUNSettings *makeSettings(void) {
    FakeUNSettings *s = [FakeUNSettings new];
    s.rawNCSetting = 2; s.rawAlertSetting = 2; s.rawSoundSetting = 2;
    return s;
}

static BOOL isSuppressed(FakeUNSRecord *r, FakeUNSettings *s, BOOL expectSound) {
    signed char lockScreen = [r allowsLockScreenDestination];
    signed char presentAlert = [r shouldPresentAlert];
    unsigned long long opts = [r presentationOptions];
    long long nc = s ? [s notificationCenterSetting] : 0;
    long long alert = s ? [s alertSetting] : 0;
    (void)[r title];
    BOOL soundOK = !expectSound || ([r hasSound] && (!s || [s soundSetting] == 2));
    return lockScreen == 0 && presentAlert == 0 && opts == 0 && (!s || (nc == 1 && alert == 1)) && soundOK;
}

static void *rawXpcGetValue(void *xdict, const char *key) {
    return (__bridge void *)xpc_dictionary_get_value((__bridge xpc_object_t)xdict, key);
}

typedef struct {
    BOOL armed;
    BOOL fired;
    int triggerOnReqCall;
    int reqCallCount;
    BOOL mutateNotifyToken;
    int notifyToken;
    uint64_t nextNotifyState;
    int metaToken;
    uint64_t nextMetaState;
    int slot0Token;
    uint64_t nextSlot0State;
    int slot1Token;
    uint64_t nextSlot1State;
} GGArrayMutationHook;

static GGArrayMutationHook gArrayMutationHook;

static void *mutatingArrayOrigFn(void *xdict, const char *key) {
    if (gArrayMutationHook.armed && !gArrayMutationHook.fired && key && strcmp(key, "req") == 0) {
        gArrayMutationHook.reqCallCount++;
        if (gArrayMutationHook.reqCallCount == gArrayMutationHook.triggerOnReqCall) {
            gArrayMutationHook.fired = YES;
            if (gArrayMutationHook.mutateNotifyToken && gArrayMutationHook.notifyToken != NOTIFY_TOKEN_INVALID) {
                notify_set_state(gArrayMutationHook.notifyToken, gArrayMutationHook.nextNotifyState);
            }
            if (gArrayMutationHook.slot0Token != NOTIFY_TOKEN_INVALID) {
                notify_set_state(gArrayMutationHook.slot0Token, gArrayMutationHook.nextSlot0State);
            }
            if (gArrayMutationHook.slot1Token != NOTIFY_TOKEN_INVALID) {
                notify_set_state(gArrayMutationHook.slot1Token, gArrayMutationHook.nextSlot1State);
            }
            if (gArrayMutationHook.metaToken != NOTIFY_TOKEN_INVALID) {
                notify_set_state(gArrayMutationHook.metaToken, gArrayMutationHook.nextMetaState);
            }
        }
    }
    return rawXpcGetValue(xdict, key);
}

static xpc_object_t makeXPCRecord(uint8_t uuidTag, const char *app, const char *cate, const char *iden,
                                  const char *title, const char *body, NSDictionary *userInfo,
                                  const char *soundName, BOOL includeSoundDict) {
    xpc_object_t rec = xpc_dictionary_create(NULL, NULL, 0);
    uint8_t uuid[16];
    memset(uuid, uuidTag, sizeof uuid);
    xpc_dictionary_set_data(rec, "uuid", uuid, sizeof uuid);
    if (app) xpc_dictionary_set_string(rec, "app", app);

    xpc_object_t req = xpc_dictionary_create(NULL, NULL, 0);
    if (cate) xpc_dictionary_set_string(req, "cate", cate);
    if (iden) xpc_dictionary_set_string(req, "iden", iden);
    if (title) xpc_dictionary_set_string(req, "titl", title);
    if (body) xpc_dictionary_set_string(req, "body", body);
    const uint8_t attrBytes[4] = {1, 2, 3, 4};
    xpc_dictionary_set_data(req, "attr", attrBytes, sizeof attrBytes);
    if (userInfo) {
        NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:userInfo
                                                 requiringSecureCoding:YES
                                                                 error:NULL];
        if (archived.length) xpc_dictionary_set_data(req, "usda", archived.bytes, archived.length);
    }
    if (includeSoundDict || soundName) {
        xpc_object_t soun = xpc_dictionary_create(NULL, NULL, 0);
        if (soundName) xpc_dictionary_set_string(soun, "nam", soundName);
        else xpc_dictionary_set_uint64(soun, "alt", 13);
        xpc_dictionary_set_value(req, "soun", soun);
    }
    xpc_dictionary_set_value(rec, "req", req);
    return rec;
}

static BOOL xpcHasAlertContent(void *reqPtr) {
    return gg_notification_suppression_filter_xpc(reqPtr, "titl", rawXpcGetValue) != NULL ||
           gg_notification_suppression_filter_xpc(reqPtr, "body", rawXpcGetValue) != NULL ||
           gg_notification_suppression_filter_xpc(reqPtr, "attr", rawXpcGetValue) != NULL;
}

static NSString *loadedLegibilityPath(void) {
    Dl_info info;
    memset(&info, 0, sizeof info);
    if (dladdr((const void *)gg_notification_suppression_filter_xpc, &info) && info.dli_fname) {
        return @(info.dli_fname).stringByResolvingSymlinksInPath;
    }
    return nil;
}

static int runSandboxChildProbe(BOOL expectAlive, const char *notifyName, const char *rxPrefix,
                                pid_t peerPID, const char *expectedDylib) {
    NSString *actualDylib = loadedLegibilityPath();
    NSString *wantedDylib = @(expectedDylib).stringByResolvingSymlinksInPath;
    if (!actualDylib.length || ![actualDylib isEqualToString:wantedDylib]) {
        fprintf(stderr, "sandbox probe loaded wrong dylib: actual=%s expected=%s\n",
                actualDylib.UTF8String ?: "(null)", wantedDylib.UTF8String ?: "(null)");
        return 10;
    }
    if (expectAlive) {
        // Prove the App Sandbox signal rule is actively blocking kill(pid, 0) on the outside-sandbox peer.
        errno = 0;
        if (kill(peerPID, 0) == 0 || errno != EPERM) {
            fprintf(stderr, "sandbox probe expected EPERM from kill(%d, 0), got errno=%d\n", peerPID, errno);
            return 11;
        }
    }
    extern void gg_notification_subscribe_replacements(const char *name);
    gg_notification_suppression_install_classes([FakeUNSRecord class], [FakeUNSettings class], [FakeDNDDetails class]);
    gg_notification_subscribe_replacements(notifyName);
    gg_notification_subscribe_airdrop_rx(rxPrefix);

    BOOL unsSuppressed = isSuppressed(makeRecord(@"sb-uns", @"MTAlarmCategory", nil, YES), nil, YES);
    xpc_object_t rec = makeXPCRecord(0xA1, "com.apple.clock", "MTAlarmCategory", "sb-xpc",
                                     "Clock", "Alarm", nil, nil, YES);
    void *req = gg_notification_suppression_filter_xpc((__bridge void *)rec, "req", rawXpcGetValue);
    BOOL xpcSuppressed = (req != NULL && !xpcHasAlertContent(req) &&
                          gg_notification_suppression_filter_xpc(req, "soun", rawXpcGetValue) != NULL);

    // Verify additional Darwin notification slots (rx.meta + rx.0..3) work via notify_get_state inside sandbox.
    xpc_object_t adMatch = makeXPCRecord(0xA2, "_system_center_:com.apple.sharingd", nil,
                                         "550E8400-E29B-41D4-A716-446655440000",
                                         "AirDrop Complete", "Received a photo",
                                         @{@"__airdrop__": @YES}, nil, NO);
    xpc_object_t adOther = makeXPCRecord(0xA3, "_system_center_:com.apple.sharingd", nil,
                                         "A1B2C3D4-E5F6-4789-ABCD-0123456789AB",
                                         "AirDrop Complete", "Received another photo",
                                         @{@"__airdrop__": @YES}, nil, NO);
    void *adMatchReq = gg_notification_suppression_filter_xpc((__bridge void *)adMatch, "req", rawXpcGetValue);
    void *adOtherReq = gg_notification_suppression_filter_xpc((__bridge void *)adOther, "req", rawXpcGetValue);
    xpc_object_t adAskMatch = makeXPCRecord(0xF5, "_system_center_:com.apple.sharingd", nil,
                                            "550E8400-E29B-41D4-A716-446655440000",
                                            "AirDrop", "iPhone would like to share a photo",
                                            @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                            "texttone:Air Drop Invitation", YES);
    xpc_object_t adAskOther = makeXPCRecord(0xF6, "_system_center_:com.apple.sharingd", nil,
                                            "A1B2C3D4-E5F6-4789-ABCD-0123456789AB",
                                            "AirDrop", "Other iPhone would like to share a photo",
                                            @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                            "texttone:Air Drop Invitation", YES);
    void *adAskMatchReq = gg_notification_suppression_filter_xpc((__bridge void *)adAskMatch, "req", rawXpcGetValue);
    void *adAskOtherReq = gg_notification_suppression_filter_xpc((__bridge void *)adAskOther, "req", rawXpcGetValue);
    if (expectAlive) {
        if (!unsSuppressed || !xpcSuppressed) {
            fprintf(stderr, "sandbox probe (Foundation-only) failed to suppress live peer %d: uns=%d xpc=%d\n",
                    peerPID, unsSuppressed, xpcSuppressed);
            return 12;
        }
        if (adMatchReq != NULL || adOtherReq == NULL || !xpcHasAlertContent(adOtherReq)) {
            fprintf(stderr, "sandbox probe AirDrop rx correlation failed for live peer %d: match=%p other=%p\n",
                    peerPID, adMatchReq, adOtherReq);
            return 18;
        }
        if (adAskMatchReq == NULL || xpcHasAlertContent(adAskMatchReq) ||
            gg_notification_suppression_filter_xpc(adAskMatchReq, "soun", rawXpcGetValue) == NULL ||
            adAskOtherReq == NULL || !xpcHasAlertContent(adAskOtherReq)) {
            fprintf(stderr, "sandbox probe AirDrop Ask correlation failed for live peer %d: askMatch=%p askOther=%p\n",
                    peerPID, adAskMatchReq, adAskOtherReq);
            return 20;
        }
    } else {
        if (unsSuppressed || !(req != NULL && xpcHasAlertContent(req))) {
            fprintf(stderr, "sandbox probe (Foundation-only) falsely suppressed dead peer %d: uns=%d xpc=%d\n",
                    peerPID, unsSuppressed, xpcSuppressed);
            return 13;
        }
        if (adMatchReq == NULL || !xpcHasAlertContent(adMatchReq)) {
            fprintf(stderr, "sandbox probe falsely suppressed AirDrop rx for dead peer %d\n", peerPID);
            return 19;
        }
        if (adAskMatchReq == NULL || !xpcHasAlertContent(adAskMatchReq)) {
            fprintf(stderr, "sandbox probe falsely suppressed AirDrop Ask for dead peer %d\n", peerPID);
            return 21;
        }
    }

    // Exercise the dynamic NSRunningApplication branch inside the sandbox without linking AppKit.
    void *appkit = dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", RTLD_LAZY);
    Class runningAppCls = NSClassFromString(@"NSRunningApplication");
    if (!appkit || !runningAppCls) {
        fprintf(stderr, "sandbox probe could not dlopen AppKit\n");
        return 14;
    }
    BOOL unsAfterAppKit = isSuppressed(makeRecord(@"sb-uns-ak", @"MTAlarmCategory", nil, YES), nil, YES);
    if (unsAfterAppKit != expectAlive) {
        fprintf(stderr, "sandbox probe (with AppKit) mismatch for peer %d: got=%d expected=%d\n",
                peerPID, unsAfterAppKit, expectAlive);
        return 15;
    }
    if (expectAlive) {
        // Also verify a live outside-sandbox GUI process visible to NSRunningApplication when present.
        SEL byBundleSel = NSSelectorFromString(@"runningApplicationsWithBundleIdentifier:");
        SEL pidSel = NSSelectorFromString(@"processIdentifier");
        if ([runningAppCls respondsToSelector:byBundleSel]) {
            NSArray *bundles = @[@"com.apple.controlcenter", @"com.apple.finder", @"com.apple.dock"];
            pid_t guiPID = 0;
            for (NSString *bid in bundles) {
                NSArray *apps = ((id (*)(id, SEL, id))objc_msgSend)(runningAppCls, byBundleSel, bid);
                for (id app in apps) {
                    if ([app respondsToSelector:pidSel]) {
                        pid_t p = ((pid_t (*)(id, SEL))objc_msgSend)(app, pidSel);
                        if (p > 0 && p != getpid()) { guiPID = p; break; }
                    }
                }
                if (guiPID > 0) break;
            }
            if (guiPID > 0) {
                errno = 0;
                if (kill(guiPID, 0) == 0 || errno != EPERM) {
                    fprintf(stderr, "sandbox probe expected EPERM for GUI pid %d, got errno=%d\n", guiPID, errno);
                    return 16;
                }
                int tok = NOTIFY_TOKEN_INVALID;
                if (notify_register_check(notifyName, &tok) == NOTIFY_STATUS_OK) {
                    notify_set_state(tok, ((uint64_t)guiPID << 32) | 2);
                    BOOL guiSuppressed = isSuppressed(makeRecord(@"sb-gui", @"MTAlarmCategory", nil, YES), nil, YES);
                    notify_set_state(tok, ((uint64_t)peerPID << 32) | 2);
                    notify_cancel(tok);
                    if (!guiSuppressed) {
                        fprintf(stderr, "sandbox probe failed to suppress live GUI pid %d\n", guiPID);
                        return 17;
                    }
                }
            }
        }
    }
    return 0;
}

static int launchSandboxedProbe(NSString *exePath, NSString *mode, NSString *notifyName, NSString *rxPrefix,
                                pid_t peerPID, NSString *expectedDylib) {
    NSTask *sb = [NSTask new];
    sb.executableURL = [NSURL fileURLWithPath:@"/usr/bin/sandbox-exec"];
    sb.arguments = @[
        @"-p", @"(version 1)(allow default)(deny signal)(allow signal (target same-sandbox))",
        exePath, mode, notifyName, rxPrefix, [NSString stringWithFormat:@"%d", peerPID], expectedDylib ?: @""
    ];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    if (expectedDylib.length && !env[@"DYLD_LIBRARY_PATH"]) {
        env[@"DYLD_LIBRARY_PATH"] = expectedDylib.stringByDeletingLastPathComponent;
    }
    sb.environment = env;
    if (![sb launchAndReturnError:NULL]) return -1;
    [sb waitUntilExit];
    return sb.terminationStatus;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--replacement-host") == 0) {
            NSString *name = [NSString stringWithFormat:@"test.gg.replacement.%d", getppid()];
            NSString *rxMetaName = [NSString stringWithFormat:@"test.gg.airdrop.rx.%d.meta", getppid()];
            NSString *rxSlot0Name = [NSString stringWithFormat:@"test.gg.airdrop.rx.%d.0", getppid()];
            int token = NOTIFY_TOKEN_INVALID, metaTok = NOTIFY_TOKEN_INVALID, slot0Tok = NOTIFY_TOKEN_INVALID;
            uint64_t hostOwner = (uint64_t)(uint32_t)getpid() << 32;
            uint64_t tag1 = gg_notification_airdrop_transfer_tag("550E8400-E29B-41D4-A716-446655440000");
            if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK ||
                notify_register_check(rxMetaName.UTF8String, &metaTok) != NOTIFY_STATUS_OK ||
                notify_register_check(rxSlot0Name.UTF8String, &slot0Tok) != NOTIFY_STATUS_OK ||
                notify_set_state(slot0Tok, tag1) != NOTIFY_STATUS_OK ||
                notify_set_state(metaTok, hostOwner | 1) != NOTIFY_STATUS_OK ||
                notify_set_state(token, hostOwner | 2 | 32) != NOTIFY_STATUS_OK) return 1;
            putchar('R');
            fflush(stdout);
            (void)getchar();
            return 0; // Leave a stale alarm+airdrop bit, like an abrupt ControlCenter exit.
        }
        if (argc == 6 && (strcmp(argv[1], "--sandbox-check-live") == 0 ||
                          strcmp(argv[1], "--sandbox-check-dead") == 0)) {
            BOOL expectAlive = strcmp(argv[1], "--sandbox-check-live") == 0;
            return runSandboxChildProbe(expectAlive, argv[2], argv[3], (pid_t)atoi(argv[4]), argv[5]);
        }
        // Real host runtime ABI check on 26.6 UserNotificationsCore & DoNotDisturb.
        dlopen("/System/Library/PrivateFrameworks/UserNotificationsCore.framework/UserNotificationsCore", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/DoNotDisturb.framework/DoNotDisturb", RTLD_NOW);
        Class realRec = objc_getClass("UNSNotificationRecord");
        Class realSet = objc_getClass("UNNotificationSettings");
        Class realDnd = objc_getClass("DNDMutableClientEventDetails");
        expect(realRec && strcmp(method_getTypeEncoding(class_getInstanceMethod(realRec, @selector(shouldPresentAlert))), "c16@0:8") == 0,
               @"abiRecordShouldPresentAlert");
        expect(realRec && strcmp(method_getTypeEncoding(class_getInstanceMethod(realRec, @selector(allowsLockScreenDestination))), "c16@0:8") == 0,
               @"abiRecordLockScreen");
        expect(realRec && strcmp(method_getTypeEncoding(class_getInstanceMethod(realRec, @selector(presentationOptions))), "Q16@0:8") == 0,
               @"abiRecordPresentationOptions");
        expect(realSet && strcmp(method_getTypeEncoding(class_getInstanceMethod(realSet, @selector(notificationCenterSetting))), "q16@0:8") == 0,
               @"abiSettingsNC");
        expect(realSet && strcmp(method_getTypeEncoding(class_getInstanceMethod(realSet, @selector(alertSetting))), "q16@0:8") == 0,
               @"abiSettingsAlert");
        expect(realDnd && strcmp(method_getTypeEncoding(class_getInstanceMethod(realDnd, @selector(setBundleIdentifier:))), "v24@0:8@16") == 0,
               @"abiDNDBundle");

        gg_notification_suppression_install_classes([FakeUNSRecord class], [FakeUNSettings class], [FakeDNDDetails class]);
        extern void gg_notification_subscribe_replacements(const char *name);
        expect(!isSuppressed(makeRecord(@"missing", @"MTAlarmCategory", nil, YES), nil, YES), @"absentHostPreservesAlarm");
        NSString *name = [NSString stringWithFormat:@"test.gg.replacement.%d", getpid()];
        NSString *rxPrefix = [NSString stringWithFormat:@"test.gg.airdrop.rx.%d", getpid()];
        int token = NOTIFY_TOKEN_INVALID;
        notify_register_check(name.UTF8String, &token);
        gg_notification_subscribe_replacements(name.UTF8String);
        NSTask *host = [NSTask new];
        host.executableURL = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments.firstObject];
        host.arguments = @[@"--replacement-host"];
        NSPipe *input = [NSPipe pipe], *ready = [NSPipe pipe];
        host.standardInput = input;
        host.standardOutput = ready;
        if ([host launchAndReturnError:NULL]) {
            NSData *signal = [ready.fileHandleForReading readDataOfLength:1];
            expect(signal.length == 1 && isSuppressed(makeRecord(@"live", @"MTAlarmCategory", nil, YES), nil, YES),
                   @"livePeerReplacesAlarm");
            NSString *exePath = NSProcessInfo.processInfo.arguments.firstObject;
            NSString *dylibPath = loadedLegibilityPath();
            pid_t hostPID = host.processIdentifier;
            expect(signal.length == 1 &&
                   launchSandboxedProbe(exePath, @"--sandbox-check-live", name, rxPrefix, hostPID, dylibPath) == 0,
                   @"sandbox.livePeerOutsideSandboxSuppressesAlarm");
            [input.fileHandleForWriting closeFile];
            [host waitUntilExit];
            expect(host.terminationStatus == 0 && !isSuppressed(makeRecord(@"stale", @"MTAlarmCategory", nil, YES), nil, YES),
                   @"deadPeerPreservesAlarm");
            expect(host.terminationStatus == 0 &&
                   launchSandboxedProbe(exePath, @"--sandbox-check-dead", name, rxPrefix, hostPID, dylibPath) == 0,
                   @"sandbox.deadPeerPreservesAlarm");
        } else {
            expect(NO, @"launchReplacementHost");
        }
        uint64_t owner = (uint64_t)getpid() << 32;
        notify_set_state(token, owner | 1);
        expect(!isSuppressed(makeRecord(@"timer-only", @"MTAlarmCategory", nil, YES), nil, YES), @"timerDoesNotReplaceAlarm");
        notify_set_state(token, owner | 2);
        expect([makeRecord(@"snooze", @"AlarmSnoozeCountdown", nil, NO) shouldPresentAlert] == 1,
               @"firingAlarmCannotReplaceSnoozeCountdown");
        notify_set_state(token, owner | 16);
        expect([makeRecord(@"snooze", @"AlarmSnoozeCountdown", nil, NO) shouldPresentAlert] == 0 &&
               [makeRecord(@"alarm", @"MTAlarmCategory", nil, YES) shouldPresentAlert] == 1,
               @"snoozeOnlyReplacesCountdown");
        notify_set_state(token, owner | 63);
        // 1. Timer & all 7 Alarm categories suppress banner+list+lockscreen while preserving sound.
        FakeUNSettings *settings = makeSettings();
        NSArray *mtCats = @[
            @"MTTimerCategory", @"MTAlarmCategory", @"MTAlarmNoSnoozeCategory", @"AlarmSnoozeCountdown",
            @"MTBedtimeAlarmCategory", @"MTWakeUpAlarmCategory", @"MTWakeUpAlarmNoSnoozeCategory",
            @"MTWakeUpAlarmNoSnoozeUncoordinatedCategory", @"MTWakeUpAlarmUncoordinatedCategory"
        ];
        for (NSString *cat in mtCats) {
            expect(isSuppressed(makeRecord(@"mt-1", cat, nil, YES), settings, YES),
                   [@"suppresses." stringByAppendingString:cat]);
        }
        expect(isSuppressed(makeRecord(@"mt-nil-settings", @"MTAlarmCategory", nil, YES), nil, YES),
               @"suppressesAlarmWhenSettingsNil");

        // 2. Low battery suppresses UI.
        expect(isSuppressed(makeRecord(@"com.apple.controlcenter.notifications.low-battery", nil, nil, NO), settings, NO),
               @"suppressesLowBattery");

        // 3. AirDrop via DND bundle identifier mapping: progress/open suppressed, Accept/Decline preserved.
        FakeDNDDetails *dnd = [FakeDNDDetails new];
        dnd.identifier = @"airdrop-prog";
        dnd.bundleIdentifier = @"com.apple.share.AirDrop.send";
        expect(isSuppressed(makeRecord(@"airdrop-prog", nil, nil, NO), settings, NO),
               @"suppressesAirDropProgressViaDND");

        dnd.identifier = @"airdrop-open";
        dnd.bundleIdentifier = @"_system_center_:com.apple.sharingd";
        FakeUNSRecord *adCompleted = makeRecord(@"airdrop-open", nil, nil, NO);
        adCompleted.title = @"AirDrop";
        expect(isSuppressed(adCompleted, settings, NO),
               @"suppressesAirDropSystemCenterCompleted");

        FakeUNSRecord *adMarker = makeRecord(@"airdrop-marker", nil, @{@"__airdrop__": @YES}, NO);
        adMarker.title = @"AirDrop";
        expect(isSuppressed(adMarker, nil, NO), @"suppressesAirDropByMarkerWithoutDND");

        FakeUNSRecord *wifiSharing = makeRecord(@"wifi-share", nil, nil, NO);
        wifiSharing.iconApplicationIdentifier = @"_system_center_:com.apple.sharingd";
        wifiSharing.title = @"Wi-Fi Sharing";
        expect([wifiSharing shouldPresentAlert] == 1 && [wifiSharing allowsLockScreenDestination] == 1
               && [wifiSharing presentationOptions] == 24,
               @"preservesNonAirDropSharingdNotifications");

        dnd.identifier = @"airdrop-ask";
        dnd.bundleIdentifier = @"_system_center_:com.apple.sharingd";
        FakeUNSRecord *ask = makeRecord(@"airdrop-ask", nil, @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES}, YES);
        ask.title = @"AirDrop";
        expect([ask shouldPresentAlert] == 1 && [ask allowsLockScreenDestination] == 1
               && [ask presentationOptions] == 24 && [settings alertSetting] == 2,
               @"preservesAirDropAcceptDeclinePrompt");

        // 4. AirDrop also recognized directly from record iconApplicationIdentifier without DND.
        FakeUNSRecord *directAD = makeRecord(@"airdrop-direct", nil, nil, NO);
        directAD.iconApplicationIdentifier = @"com.apple.share.AirDrop.send";
        expect(isSuppressed(directAD, settings, NO), @"suppressesAirDropViaIconAppID");

        // 5. No TLS state leak across notifications (including suppressed record with settings == nil followed by normal).
        (void)isSuppressed(makeRecord(@"mt-nil", @"MTTimerCategory", nil, YES), nil, YES);
        FakeUNSRecord *normal = makeRecord(@"msg-1", @"MESSAGE_CAT", nil, YES);
        expect([normal shouldPresentAlert] == 1 && [normal allowsLockScreenDestination] == 1
               && [normal presentationOptions] == 24
               && [settings notificationCenterSetting] == 2 && [settings alertSetting] == 2,
               @"noTLSLeakToSubsequentNotification");

        FakeUNSRecord *unrelated = makeRecord(@"org.example.low-battery", nil, nil, NO);
        expect([unrelated shouldPresentAlert] == 1, @"unrelatedBatterySuffixStaysNative");
        FakeUNSRecord *foreignTimer = makeRecord(@"foreign-timer", @"MTTimerCategory", nil, NO);
        foreignTimer.defaultActionBundleIdentifier = @"org.example.other";
        expect([foreignTimer shouldPresentAlert] == 1, @"otherAppTimerCategoryStaysNative");
        dnd.identifier = @"airdrop-prog";
        dnd.bundleIdentifier = nil;
        expect([makeRecord(@"airdrop-prog", nil, nil, NO) shouldPresentAlert] == 1, @"clearedBundleCannotSuppressNextRecord");
        FakeUNSRecord *pending = makeRecord(@"pending", @"MTTimerCategory", nil, YES);
        (void)[pending presentationOptions];
        notify_set_state(token, owner | 2);
        expect([settings notificationCenterSetting] == 2 && [settings alertSetting] == 2, @"releasedTimerCannotOverrideSettings");
        (void)[pending title];
        notify_set_state(token, owner | 63);

        // 6. Wrong selector encoding fails closed without installing hooks.
        Class badRec = objc_allocateClassPair([NSObject class], "GGWrongUNSRecord", 0);
        class_addMethod(badRec, @selector(shouldPresentAlert),
                        imp_implementationWithBlock(^signed char(id self) { return 1; }), "c16@0:8");
        class_addMethod(badRec, @selector(allowsLockScreenDestination),
                        imp_implementationWithBlock(^signed char(id self) { return 1; }), "c16@0:8");
        class_addMethod(badRec, @selector(presentationOptions),
                        imp_implementationWithBlock(^unsigned long long(id self) { return 24; }), "c16@0:8");
        class_addMethod(badRec, @selector(title),
                        imp_implementationWithBlock(^id(id self) { return @"T"; }), "@16@0:8");
        objc_registerClassPair(badRec);
        gg_notification_suppression_install_classes(badRec, [FakeUNSettings class], nil);
        id badObj = [badRec new];
        expect(((signed char (*)(id, SEL))objc_msgSend)(badObj, @selector(allowsLockScreenDestination)) == 1,
               @"wrongEncodingFailsClosed");

        // 7. Uppercase _SYSTEM_CENTER_: prefix also handled on UNSNotificationRecord path.
        FakeUNSRecord *upperAD = makeRecord(@"airdrop-upper", nil, nil, NO);
        upperAD.iconApplicationIdentifier = @"_SYSTEM_CENTER_:com.apple.sharingd";
        upperAD.title = @"AirDrop";
        expect(isSuppressed(upperAD, settings, NO), @"suppressesUppercaseSystemCenterPrefix");

        // 8. Real macOS 26.6 XPC runtime contract checks.
        expect(dlsym(RTLD_DEFAULT, "xpc_dictionary_get_value") != NULL, @"xpc.abiExportPresent");
        expect(!gg_notification_suppression_install_xpc("/NoSuchNotificationCenterBinary"),
               @"xpc.installFailsClosedWhenMissingImage");

        // 9. XPC ServerConnection pipeline: Clock Alarm with sound hides alert content on 1st delivery,
        //    preserves sound, stays idempotent on same dict, and drops _messageUpdateAlert duplicate UUID.
        xpc_object_t alarm1 = makeXPCRecord(0x11, "com.apple.clock", "MTAlarmCategory", "alarm-1",
                                            "Clock", "Alarm", nil, nil, YES);
        void *alarmReq1 = gg_notification_suppression_filter_xpc((__bridge void *)alarm1, "req", rawXpcGetValue);
        void *alarmReq1Again = gg_notification_suppression_filter_xpc((__bridge void *)alarm1, "req", rawXpcGetValue);
        expect(alarmReq1 != NULL && alarmReq1Again == alarmReq1 && !xpcHasAlertContent(alarmReq1) &&
               gg_notification_suppression_filter_xpc(alarmReq1, "soun", rawXpcGetValue) != NULL,
               @"xpc.alarmPresentHidesUIKeepsSound");

        xpc_object_t alarm1Update = makeXPCRecord(0x11, "com.apple.clock", "MTAlarmCategory", "alarm-1",
                                                  "Clock", "Alarm", nil, nil, YES);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)alarm1Update, "req", rawXpcGetValue) == NULL,
               @"xpc.alarmUpdateDuplicateUUIDDropped");

        xpc_object_t alarm2 = makeXPCRecord(0x12, "com.apple.clock", "MTAlarmCategory", "alarm-2",
                                            "Clock", "Alarm", nil, nil, YES);
        void *alarmReq2 = gg_notification_suppression_filter_xpc((__bridge void *)alarm2, "req", rawXpcGetValue);
        expect(alarmReq2 != NULL && !xpcHasAlertContent(alarmReq2) &&
               gg_notification_suppression_filter_xpc(alarmReq2, "soun", rawXpcGetValue) != NULL,
               @"xpc.alarmFreshUUIDPlaysSound");

        xpc_object_t silent = makeXPCRecord(0x51, "com.apple.clock", "MTAlarmCategory", "late", "Clock", "Alarm", nil, nil, NO);
        xpc_object_t audible = makeXPCRecord(0x51, "com.apple.clock", "MTAlarmCategory", "late", "Clock", "Alarm", nil, nil, YES);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)silent, "req", rawXpcGetValue) == NULL,
               @"xpc.silentUpdateStillHidden");
        void *late = gg_notification_suppression_filter_xpc((__bridge void *)audible, "req", rawXpcGetValue);
        expect(late && !xpcHasAlertContent(late) && rawXpcGetValue(late, "soun"), @"xpc.silentUpdateCannotConsumeFirstSound");
        xpc_object_t foreign = makeXPCRecord(0x52, "org.example.other", "MTTimerCategory", "other", "Other", "Other", nil, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)foreign, "req", rawXpcGetValue) != NULL,
               @"xpc.timerCategoryFromOtherAppStaysNative");
        xpc_object_t foreignAD = makeXPCRecord(0x53, "org.example.other", nil, "other", "Other", "Other", @{@"__airdrop__": @YES}, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)foreignAD, "req", rawXpcGetValue) != NULL,
               @"xpc.airdropMarkerFromOtherAppStaysNative");

        xpc_object_t badSound = makeXPCRecord(0x54, "com.apple.clock", "MTTimerCategory", "invalid", "Clock", "Timer", nil, nil, NO);
        xpc_dictionary_set_uint64(xpc_dictionary_get_value(badSound, "req"), "soun", 1234);
        void *unknown = gg_notification_suppression_filter_xpc((__bridge void *)badSound, "req", rawXpcGetValue);
        expect(unknown && xpcHasAlertContent(unknown), @"xpc.unknownSoundFormatStaysNative");

        xpc_object_t strSound = makeXPCRecord(0x55, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-str-soun",
                                              "Incoming Transfer", "Receiving...", nil, nil, NO);
        xpc_dictionary_set_string(xpc_dictionary_get_value(strSound, "req"), "soun", "texttone:Air Drop Invitation");
        void *strSoundReq = gg_notification_suppression_filter_xpc((__bridge void *)strSound, "req", rawXpcGetValue);
        expect(strSoundReq != NULL && !xpcHasAlertContent(strSoundReq) &&
               gg_notification_suppression_filter_xpc(strSoundReq, "soun", rawXpcGetValue) != NULL,
               @"xpc.stringSoundHidesUIKeepsSound");
        xpc_object_t sameUUID = makeXPCRecord(0x11, "com.apple.clock", "MTTimerCategory", "timer", "Clock", "Timer", nil, nil, YES);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)sameUUID, "req", rawXpcGetValue) != NULL,
               @"xpc.alarmCannotConsumeTimerSound");

        // 10. XPC Clock Timer with sound.
        xpc_object_t timer1 = makeXPCRecord(0x13, "com.apple.clock", "MTTimerCategory", "timer-1",
                                            "Clock", "Timer", nil, nil, YES);
        void *timerReq1 = gg_notification_suppression_filter_xpc((__bridge void *)timer1, "req", rawXpcGetValue);
        expect(timerReq1 != NULL && !xpcHasAlertContent(timerReq1) &&
               gg_notification_suppression_filter_xpc(timerReq1, "soun", rawXpcGetValue) != NULL,
               @"xpc.timerHidesUIKeepsSound");

        // 11. XPC Low Battery matched via app bundle ID (live 26.6 shape) AND via req.iden.
        xpc_object_t lowBatApp = makeXPCRecord(0x14, "com.apple.controlcenter.notifications.low-battery", nil, "bat-1",
                                               "Low Battery", "10% remaining", nil, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)lowBatApp, "req", rawXpcGetValue) == NULL,
               @"xpc.lowBatteryByAppDropped");
        xpc_object_t lowBatIden = makeXPCRecord(0x15, "com.apple.controlcenter", nil,
                                                "com.apple.controlcenter.notifications.low-battery",
                                                "Low Battery", "10% remaining", nil, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)lowBatIden, "req", rawXpcGetValue) == NULL,
               @"xpc.lowBatteryByIdenDropped");

        // 12. XPC AirDrop: Receiving (with sound), Completed (no sound), Send, Ask prompt, and non-AirDrop sharingd.
        xpc_object_t adRecv = makeXPCRecord(0x21, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-recv",
                                            "AirDrop", "Receiving...", nil, "texttone:Air Drop Invitation", YES);
        void *adRecvReq = gg_notification_suppression_filter_xpc((__bridge void *)adRecv, "req", rawXpcGetValue);
        expect(adRecvReq != NULL && !xpcHasAlertContent(adRecvReq) &&
               gg_notification_suppression_filter_xpc(adRecvReq, "soun", rawXpcGetValue) != NULL,
               @"xpc.airDropReceivingHidesUIKeepsSound");

        xpc_object_t adRecvUpd = makeXPCRecord(0x21, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-recv",
                                               "AirDrop", "Receiving...", nil, "texttone:Air Drop Invitation", YES);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)adRecvUpd, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropReceivingUpdateDropped");

        xpc_object_t adDone = makeXPCRecord(0x22, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-done",
                                            "AirDrop", "Open", nil, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)adDone, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropCompletedDropped");

        // Real macOS 26.6 "AirDrop Complete" (waitingForOpenResponse): title is "AirDrop Complete",
        // soun is absent, and usda is NSKeyedArchiver(@{@"__airdrop__": @YES, @"__actionsMenuTitle__": @"Accept"}).
        xpc_object_t adComplete = makeXPCRecord(0x27, "_system_center_:com.apple.sharingd", nil, "ad-complete",
                                                "AirDrop Complete", "Received a photo",
                                                @{@"__airdrop__": @YES, @"__actionsMenuTitle__": @"Accept"},
                                                nil, NO);
        notify_set_state(token, owner | 32);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)adComplete, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropCompleteSuppressedWhenReceiveActive");
        notify_set_state(token, owner | 8);
        void *adCompleteSendOnlyReq = gg_notification_suppression_filter_xpc((__bridge void *)adComplete, "req", rawXpcGetValue);
        expect(adCompleteSendOnlyReq != NULL && xpcHasAlertContent(adCompleteSendOnlyReq),
               @"xpc.airDropCompletePreservedWhenReceiveInactive");
        notify_set_state(token, owner | 63);

        xpc_object_t adSend = makeXPCRecord(0x23, "_SYSTEM_CENTER_:com.apple.share.AirDrop.send", nil, "ad-send",
                                            "AirDrop", "Sent", nil, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)adSend, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropSendDropped");

        notify_set_state(token, owner | 32);
        xpc_object_t adAsk = makeXPCRecord(0x24, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-ask",
                                           "AirDrop", "iPhone would like to share a photo",
                                           @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                           "texttone:Air Drop Invitation", YES);
        void *adAskReq = gg_notification_suppression_filter_xpc((__bridge void *)adAsk, "req", rawXpcGetValue);
        expect(adAskReq != NULL && xpcHasAlertContent(adAskReq) &&
               gg_notification_suppression_filter_xpc(adAskReq, "titl", rawXpcGetValue) != NULL &&
               gg_notification_suppression_filter_xpc(adAskReq, "soun", rawXpcGetValue) != NULL,
               @"xpc.airDropAskPromptPreserved");
        notify_set_state(token, owner | 63);

        xpc_object_t wifiShare = makeXPCRecord(0x25, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "wifi-1",
                                               "Wi-Fi Sharing", "Share password?", nil, nil, NO);
        void *wifiReq = gg_notification_suppression_filter_xpc((__bridge void *)wifiShare, "req", rawXpcGetValue);
        expect(wifiReq != NULL && xpcHasAlertContent(wifiReq), @"xpc.nonAirDropSharingdPreserved");

        xpc_object_t mailRec = makeXPCRecord(0x26, "com.apple.mail", "MAIL_CAT", "mail-1",
                                             "Mail", "New message", nil, nil, YES);
        void *mailReq = gg_notification_suppression_filter_xpc((__bridge void *)mailRec, "req", rawXpcGetValue);
        expect(mailReq != NULL && xpcHasAlertContent(mailReq), @"xpc.normalAppPreserved");

        // 13. XPC _messageRestoreAlerts / _messageDeliveredChanged array filters suppressed entries
        //     without aborting remaining records in the batch.
        xpc_object_t restoreMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t restoreArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(restoreArr, makeXPCRecord(0x31, "com.apple.clock", "MTAlarmCategory", "r-alarm",
                                                         "Clock", "Alarm", nil, nil, YES));
        xpc_array_append_value(restoreArr, mailRec);
        xpc_array_append_value(restoreArr, lowBatApp);
        xpc_array_append_value(restoreArr, adDone);
        xpc_array_append_value(restoreArr, adAsk);
        xpc_dictionary_set_value(restoreMsg, "n", restoreArr);
        void *filteredPtr = gg_notification_suppression_filter_xpc((__bridge void *)restoreMsg, "n", rawXpcGetValue);
        void *filteredPtr2 = gg_notification_suppression_filter_xpc((__bridge void *)restoreMsg, "n", rawXpcGetValue);
        xpc_object_t filteredArr = (__bridge xpc_object_t)filteredPtr;
        expect(filteredPtr != NULL && filteredPtr == filteredPtr2 &&
               xpc_get_type(filteredArr) == XPC_TYPE_ARRAY && xpc_array_get_count(filteredArr) == 2,
               @"xpc.restoreArrayFiltersSuppressedKeepsValid");

        notify_set_state(token, owner | 8);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)adDone, "req", rawXpcGetValue) != NULL &&
               gg_notification_suppression_filter_xpc((__bridge void *)adSend, "req", rawXpcGetValue) == NULL,
               @"xpc.sendCannotHideIncomingFile");
        notify_set_state(token, owner | 32);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)adSend, "req", rawXpcGetValue) != NULL &&
               gg_notification_suppression_filter_xpc((__bridge void *)adDone, "req", rawXpcGetValue) == NULL,
               @"xpc.receiveCannotHideSend");
        xpc_object_t onlyReceive = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc((__bridge void *)restoreMsg, "n", rawXpcGetValue);
        expect(onlyReceive && xpc_array_get_count(onlyReceive) == 4 && xpc_array_get_value(onlyReceive, 3) == adAsk,
               @"xpc.receiveOnlyRestoreKeepsAskAndClock");

        // The same restore message can be read again after the island relinquishes some or all alerts.
        notify_set_state(token, owner | 2);
        xpc_object_t onlyAlarm = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc((__bridge void *)restoreMsg, "n", rawXpcGetValue);
        expect(onlyAlarm && xpc_array_get_count(onlyAlarm) == 4 && xpc_array_get_value(onlyAlarm, 1) == lowBatApp,
               @"xpc.restoreArrayRechecksReplacementMask");
        notify_set_state(token, 0);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)restoreMsg, "n", rawXpcGetValue) == (__bridge void *)restoreArr,
               @"xpc.restoreArrayReturnsOriginalWithoutHost");
        expect(xpcHasAlertContent(timerReq1), @"xpc.cachedSoundRequestRestoresAlertWithoutHost");
        notify_set_state(token, owner | 63);

        // Unrelated array (e.g. _messageRemoveDisplayed "uuids") is returned untouched.
        xpc_object_t removeMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t uuidsArr = xpc_array_create(NULL, 0);
        uint8_t u[16] = {0x11};
        xpc_array_append_value(uuidsArr, xpc_data_create(u, sizeof u));
        xpc_dictionary_set_value(removeMsg, "uuids", uuidsArr);
        void *uuidsOut = gg_notification_suppression_filter_xpc((__bridge void *)removeMsg, "uuids", rawXpcGetValue);
        expect(uuidsOut == (__bridge void *)uuidsArr, @"xpc.removeDisplayedUUIDsUntouched");

        // 13b. Multi-alert fail-open correlation (AUD-P1-05): concurrent alerts of the same kind
        //      cannot be uniquely correlated across the 6-bit mask and must preserve native UI.
        xpc_object_t multiAlarmMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t multiAlarmArr = xpc_array_create(NULL, 0);
        xpc_object_t multiAlarmA = makeXPCRecord(0x61, "com.apple.clock", "MTAlarmCategory", "alarm-a",
                                                 "Clock", "Alarm A", nil, nil, YES);
        xpc_object_t multiAlarmB = makeXPCRecord(0x62, "com.apple.clock", "MTAlarmCategory", "alarm-b",
                                                 "Clock", "Alarm B", nil, nil, YES);
        xpc_array_append_value(multiAlarmArr, multiAlarmA);
        xpc_array_append_value(multiAlarmArr, multiAlarmB);
        xpc_array_append_value(multiAlarmArr, lowBatApp);
        xpc_array_append_value(multiAlarmArr, mailRec);
        xpc_dictionary_set_value(multiAlarmMsg, "n", multiAlarmArr);
        xpc_object_t multiAlarmOut = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc((__bridge void *)multiAlarmMsg, "n", rawXpcGetValue);
        expect(multiAlarmOut != NULL && xpc_get_type(multiAlarmOut) == XPC_TYPE_ARRAY &&
               xpc_array_get_count(multiAlarmOut) == 3 &&
               xpc_array_get_value(multiAlarmOut, 0) == multiAlarmA &&
               xpc_array_get_value(multiAlarmOut, 1) == multiAlarmB &&
               xpc_array_get_value(multiAlarmOut, 2) == mailRec,
               @"xpc.multiAlarmRestoreArrayFailsOpen");

        // While bit 2 (firing alarm) is ambiguous, live XPC and UNS alarm alerts fail open,
        // while unambiguous bits (e.g. timer bit 1, low battery bit 4) stay suppressed.
        xpc_object_t liveAmbAlarm = makeXPCRecord(0x61, "com.apple.clock", "MTAlarmCategory", "alarm-a",
                                                  "Clock", "Alarm A", nil, nil, YES);
        void *liveAmbReq = gg_notification_suppression_filter_xpc((__bridge void *)liveAmbAlarm, "req", rawXpcGetValue);
        xpc_object_t silentAmbAlarm = makeXPCRecord(0x62, "com.apple.clock", "MTAlarmCategory", "alarm-b",
                                                    "Clock", "Alarm B", nil, nil, NO);
        void *silentAmbReq = gg_notification_suppression_filter_xpc((__bridge void *)silentAmbAlarm, "req", rawXpcGetValue);
        FakeUNSRecord *unsAmbAlarm = makeRecord(@"uns-amb-alarm", @"MTAlarmCategory", nil, YES);
        xpc_object_t liveUnambTimer = makeXPCRecord(0x66, "com.apple.clock", "MTTimerCategory", "timer-ok",
                                                    "Clock", "Timer", nil, nil, YES);
        void *liveUnambTimerReq = gg_notification_suppression_filter_xpc((__bridge void *)liveUnambTimer, "req", rawXpcGetValue);
        expect(liveAmbReq != NULL && xpcHasAlertContent(liveAmbReq) &&
               silentAmbReq != NULL && [unsAmbAlarm shouldPresentAlert] == 1 &&
               liveUnambTimerReq != NULL && !xpcHasAlertContent(liveUnambTimerReq),
               @"xpc.multiAlarmAmbiguityFailsOpenLiveAndUNS");

        // An unrelated per-app array (e.g. Mail) must not clear Clock's active multi-alarm ambiguity.
        xpc_object_t mailOnlyMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t mailOnlyArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(mailOnlyArr, mailRec);
        xpc_dictionary_set_value(mailOnlyMsg, "n", mailOnlyArr);
        (void)gg_notification_suppression_filter_xpc((__bridge void *)mailOnlyMsg, "n", rawXpcGetValue);
        xpc_object_t stillAmbAlarm = makeXPCRecord(0x62, "com.apple.clock", "MTAlarmCategory", "alarm-b",
                                                   "Clock", "Alarm B", nil, nil, YES);
        void *stillAmbReq = gg_notification_suppression_filter_xpc((__bridge void *)stillAmbAlarm, "req", rawXpcGetValue);
        expect(stillAmbReq != NULL && xpcHasAlertContent(stillAmbReq),
               @"xpc.unrelatedAppArrayDoesNotClearMultiAlarmAmbiguity");

        // Removing one concurrent alarm UUID (after only deduped {0x61, 0x62} were seen) resolves bit 2 ambiguity.
        xpc_object_t removeOneMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t removeOneArr = xpc_array_create(NULL, 0);
        uint8_t u61[16];
        memset(u61, 0x61, sizeof u61);
        xpc_array_append_value(removeOneArr, xpc_data_create(u61, sizeof u61));
        xpc_dictionary_set_value(removeOneMsg, "uuids", removeOneArr);
        void *removeOneOut = gg_notification_suppression_filter_xpc((__bridge void *)removeOneMsg, "uuids", rawXpcGetValue);
        xpc_object_t postResolveAlarm = makeXPCRecord(0x67, "com.apple.clock", "MTAlarmCategory", "alarm-after",
                                                      "Clock", "Alarm After", nil, nil, YES);
        void *postResolveReq = gg_notification_suppression_filter_xpc((__bridge void *)postResolveAlarm, "req", rawXpcGetValue);
        expect(removeOneOut == (__bridge void *)removeOneArr &&
               postResolveReq != NULL && !xpcHasAlertContent(postResolveReq),
               @"xpc.multiAlarmResolvesOnRemoveDisplayedUUID");

        // A 3rd live alarm arriving during active ambiguity must be tracked so removing 1 of the original 2
        // does not prematurely clear ambiguity while 2 alarms remain concurrent.
        xpc_object_t triAlarmMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t triAlarmArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(triAlarmArr, makeXPCRecord(0x6A, "com.apple.clock", "MTAlarmCategory", "tri-a",
                                                          "Clock", "Tri A", nil, nil, YES));
        xpc_array_append_value(triAlarmArr, makeXPCRecord(0x6B, "com.apple.clock", "MTAlarmCategory", "tri-b",
                                                          "Clock", "Tri B", nil, nil, YES));
        xpc_dictionary_set_value(triAlarmMsg, "n", triAlarmArr);
        (void)gg_notification_suppression_filter_xpc((__bridge void *)triAlarmMsg, "n", rawXpcGetValue);
        xpc_object_t triLiveC = makeXPCRecord(0x6C, "com.apple.clock", "MTAlarmCategory", "tri-c",
                                              "Clock", "Tri C", nil, nil, YES);
        void *triLiveCReq = gg_notification_suppression_filter_xpc((__bridge void *)triLiveC, "req", rawXpcGetValue);
        // Remove {0x6A}: {0x6B, 0x6C} are still concurrent -> must stay ambiguous!
        xpc_object_t rmAMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t rmAArr = xpc_array_create(NULL, 0);
        uint8_t u6A[16];
        memset(u6A, 0x6A, sizeof u6A);
        xpc_array_append_value(rmAArr, xpc_data_create(u6A, sizeof u6A));
        xpc_dictionary_set_value(rmAMsg, "uuids", rmAArr);
        (void)gg_notification_suppression_filter_xpc((__bridge void *)rmAMsg, "uuids", rawXpcGetValue);
        xpc_object_t triCheckB = makeXPCRecord(0x6B, "com.apple.clock", "MTAlarmCategory", "tri-b",
                                               "Clock", "Tri B", nil, nil, YES);
        void *triCheckBReq = gg_notification_suppression_filter_xpc((__bridge void *)triCheckB, "req", rawXpcGetValue);
        BOOL stayedAmbiguousAfterFirstRemove = (triLiveCReq != NULL && xpcHasAlertContent(triLiveCReq) &&
                                                triCheckBReq != NULL && xpcHasAlertContent(triCheckBReq) &&
                                                [makeRecord(@"tri-uns", @"MTAlarmCategory", nil, YES) shouldPresentAlert] == 1);
        // Remove {0x6B}: only {0x6C} remains -> ambiguity resolves and suppression resumes.
        xpc_object_t rmBMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t rmBArr = xpc_array_create(NULL, 0);
        uint8_t u6B[16];
        memset(u6B, 0x6B, sizeof u6B);
        xpc_array_append_value(rmBArr, xpc_data_create(u6B, sizeof u6B));
        xpc_dictionary_set_value(rmBMsg, "uuids", rmBArr);
        (void)gg_notification_suppression_filter_xpc((__bridge void *)rmBMsg, "uuids", rawXpcGetValue);
        xpc_object_t triPostResolve = makeXPCRecord(0x6D, "com.apple.clock", "MTAlarmCategory", "tri-after",
                                                    "Clock", "Tri After", nil, nil, YES);
        void *triPostReq = gg_notification_suppression_filter_xpc((__bridge void *)triPostResolve, "req", rawXpcGetValue);
        expect(stayedAmbiguousAfterFirstRemove && triPostReq != NULL && !xpcHasAlertContent(triPostReq),
               @"xpc.thirdLiveAlertDuringAmbiguityPreventsPrematureClear");

        // Two concurrent timers in an array fail open; a subsequent single-timer snapshot restores suppression.
        xpc_object_t multiTimerMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t multiTimerArr = xpc_array_create(NULL, 0);
        xpc_object_t t1 = makeXPCRecord(0x71, "com.apple.clock", "MTTimerCategory", "timer-a", "Clock", "Timer A", nil, nil, YES);
        xpc_object_t t2 = makeXPCRecord(0x72, "com.apple.clock", "MTTimerCategory", "timer-b", "Clock", "Timer B", nil, nil, YES);
        xpc_array_append_value(multiTimerArr, t1);
        xpc_array_append_value(multiTimerArr, t2);
        xpc_dictionary_set_value(multiTimerMsg, "n", multiTimerArr);
        void *multiTimerOut = gg_notification_suppression_filter_xpc((__bridge void *)multiTimerMsg, "n", rawXpcGetValue);
        xpc_object_t singleTimerMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t singleTimerArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(singleTimerArr, t2);
        xpc_array_append_value(singleTimerArr, mailRec);
        xpc_dictionary_set_value(singleTimerMsg, "n", singleTimerArr);
        xpc_object_t singleTimerOut = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc((__bridge void *)singleTimerMsg, "n", rawXpcGetValue);
        expect(multiTimerOut == (__bridge void *)multiTimerArr &&
               singleTimerOut != NULL && xpc_array_get_count(singleTimerOut) == 1 &&
               xpc_array_get_value(singleTimerOut, 0) == mailRec,
               @"xpc.multiTimerFailsOpenAndResolvesOnSingleSnapshot");

        // Concurrent AirDrop notifications of the same direction fail open in array, while Ask prompt stays intact.
        xpc_object_t multiADMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t multiADArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(multiADArr, makeXPCRecord(0x81, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-r1",
                                                         "AirDrop", "Receiving 1", nil, "texttone:Air Drop Invitation", YES));
        xpc_array_append_value(multiADArr, makeXPCRecord(0x82, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-r2",
                                                         "AirDrop", "Open 2", nil, nil, NO));
        xpc_array_append_value(multiADArr, makeXPCRecord(0x83, "_SYSTEM_CENTER_:com.apple.share.AirDrop.send", nil, "ad-s1",
                                                         "AirDrop", "Sent 1", nil, nil, NO));
        xpc_array_append_value(multiADArr, makeXPCRecord(0x84, "_SYSTEM_CENTER_:com.apple.share.AirDrop.send", nil, "ad-s2",
                                                         "AirDrop", "Sent 2", nil, nil, NO));
        xpc_array_append_value(multiADArr, adAsk);
        xpc_dictionary_set_value(multiADMsg, "n", multiADArr);
        void *multiADOut = gg_notification_suppression_filter_xpc((__bridge void *)multiADMsg, "n", rawXpcGetValue);
        expect(multiADOut == (__bridge void *)multiADArr, @"xpc.multiAirDropRestoreArrayFailsOpen");

        // Dropping the replacement mask clears multi-alert ambiguity cleanly.
        notify_set_state(token, 0);
        (void)gg_notification_suppression_filter_xpc((__bridge void *)multiADMsg, "n", rawXpcGetValue);
        notify_set_state(token, owner | 63);

        // Two entries with the exact same UUID in an array represent one alert (unambiguous).
        xpc_object_t dupUUIDMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t dupUUIDArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(dupUUIDArr, makeXPCRecord(0x91, "com.apple.clock", "MTAlarmCategory", "same", "Clock", "Alarm", nil, nil, YES));
        xpc_array_append_value(dupUUIDArr, makeXPCRecord(0x91, "com.apple.clock", "MTAlarmCategory", "same", "Clock", "Alarm", nil, nil, YES));
        xpc_array_append_value(dupUUIDArr, mailRec);
        xpc_dictionary_set_value(dupUUIDMsg, "n", dupUUIDArr);
        xpc_object_t dupUUIDOut = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc((__bridge void *)dupUUIDMsg, "n", rawXpcGetValue);
        expect(dupUUIDOut != NULL && xpc_array_get_count(dupUUIDOut) == 1 && xpc_array_get_value(dupUUIDOut, 0) == mailRec,
               @"xpc.sameUUIDDuplicateInArrayStillUnambiguous");

        // Different alarm categories sharing bit 2 concurrently in an array fail open.
        xpc_object_t mixedAlarmMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t mixedAlarmArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(mixedAlarmArr, makeXPCRecord(0x92, "com.apple.clock", "MTAlarmCategory", "a-norm", "Clock", "Alarm", nil, nil, YES));
        xpc_array_append_value(mixedAlarmArr, makeXPCRecord(0x93, "com.apple.clock", "MTWakeUpAlarmCategory", "a-wake", "Clock", "Wake Up", nil, nil, YES));
        xpc_dictionary_set_value(mixedAlarmMsg, "n", mixedAlarmArr);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)mixedAlarmMsg, "n", rawXpcGetValue) == (__bridge void *)mixedAlarmArr,
               @"xpc.mixedAlarmCategoriesInArrayFailsOpen");
        notify_set_state(token, 0);
        (void)gg_notification_suppression_filter_xpc((__bridge void *)mixedAlarmMsg, "n", rawXpcGetValue);
        notify_set_state(token, owner | 63);

        // Corrupt/unparseable AirDrop userInfo fails open (never risks dropping an Accept/Decline Ask prompt).
        xpc_object_t corruptAD = makeXPCRecord(0x94, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-corrupt",
                                               "AirDrop", "Incoming", nil, "texttone:Air Drop Invitation", YES);
        const uint8_t garbage[8] = {0xde, 0xad, 0xbe, 0xef, 0x01, 0x02, 0x03, 0x04};
        xpc_dictionary_set_data(xpc_dictionary_get_value(corruptAD, "req"), "usda", garbage, sizeof garbage);
        void *corruptADReq = gg_notification_suppression_filter_xpc((__bridge void *)corruptAD, "req", rawXpcGetValue);
        expect(corruptADReq != NULL && xpcHasAlertContent(corruptADReq), @"xpc.corruptAirDropUserInfoFailsOpen");

        // Non-allowlisted NSKeyedArchiver payload (e.g. NSURL) and corrupt $archiver plist fail open without
        // falling back to NSPropertyListSerialization.
        xpc_object_t disallowedAD = makeXPCRecord(0x96, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-disallowed",
                                                  "AirDrop", "Incoming", nil, "texttone:Air Drop Invitation", YES);
        NSData *disallowedData = [NSKeyedArchiver archivedDataWithRootObject:@{
            @"__airdrop__": @YES,
            @"url": [NSURL URLWithString:@"https://example.com"]
        } requiringSecureCoding:YES error:NULL];
        xpc_dictionary_set_data(xpc_dictionary_get_value(disallowedAD, "req"), "usda",
                                disallowedData.bytes, disallowedData.length);
        void *disallowedReq = gg_notification_suppression_filter_xpc((__bridge void *)disallowedAD, "req", rawXpcGetValue);
        expect(disallowedData.length > 0 && disallowedReq != NULL && xpcHasAlertContent(disallowedReq),
               @"xpc.disallowedClassKeyedArchiveFailsOpen");

        xpc_object_t corruptArchiveAD = makeXPCRecord(0x97, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-bad-arch",
                                                      "AirDrop", "Incoming", nil, "texttone:Air Drop Invitation", YES);
        NSData *badArchPlist = [NSPropertyListSerialization dataWithPropertyList:@{
            @"$archiver": @"NSKeyedArchiver",
            @"$version": @100000,
            @"$top": @{}
        } format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        xpc_dictionary_set_data(xpc_dictionary_get_value(corruptArchiveAD, "req"), "usda",
                                badArchPlist.bytes, badArchPlist.length);
        void *corruptArchiveReq = gg_notification_suppression_filter_xpc((__bridge void *)corruptArchiveAD, "req", rawXpcGetValue);
        expect(badArchPlist.length > 0 && corruptArchiveReq != NULL && xpcHasAlertContent(corruptArchiveReq),
               @"xpc.corruptKeyedArchivePlistFailsOpen");

        // Plain binary plist userInfo without $archiver still decodes via fallback.
        xpc_object_t plainPlistAD = makeXPCRecord(0x98, "_system_center_:com.apple.sharingd", nil, "ad-plain-plist",
                                                  "AirDrop Complete", "Received a photo", nil, nil, NO);
        NSData *plainPlist = [NSPropertyListSerialization dataWithPropertyList:@{@"__airdrop__": @YES}
                                                                        format:NSPropertyListBinaryFormat_v1_0
                                                                       options:0
                                                                         error:NULL];
        xpc_dictionary_set_data(xpc_dictionary_get_value(plainPlistAD, "req"), "usda",
                                plainPlist.bytes, plainPlist.length);
        expect(plainPlist.length > 0 &&
               gg_notification_suppression_filter_xpc((__bridge void *)plainPlistAD, "req", rawXpcGetValue) == NULL,
               @"xpc.plainPlistFallbackDecodesAirDropComplete");

        // Foreign app spoofing the low-battery identifier stays native on both XPC and UNS paths.
        xpc_object_t foreignBat = makeXPCRecord(0x95, "org.example.other", nil,
                                                "com.apple.controlcenter.notifications.low-battery",
                                                "Other", "Battery", nil, nil, NO);
        FakeUNSRecord *foreignBatUNS = makeRecord(@"com.apple.controlcenter.notifications.low-battery", nil, nil, NO);
        foreignBatUNS.defaultActionBundleIdentifier = @"org.example.other";
        expect(gg_notification_suppression_filter_xpc((__bridge void *)foreignBat, "req", rawXpcGetValue) != NULL &&
               [foreignBatUNS shouldPresentAlert] == 1,
               @"foreignAppLowBatteryIdentifierFailsOpen");

        // 13c. Per-transfer AirDrop receive UUID correlation (req["iden"] <-> rx.{meta,0..3}).
        const char *rxUUID1 = "550E8400-E29B-41D4-A716-446655440000";
        const char *rxUUID1Lower = "550e8400-e29b-41d4-a716-446655440000";
        const char *rxUUID1Padded = "  550e8400-e29b-41d4-a716-446655440000 \n";
        const char *rxUUID2 = "A1B2C3D4-E5F6-4789-ABCD-0123456789AB";
        const char *rxUUID3 = "11111111-2222-3333-4444-555555555555";
        uint64_t rxTag1 = gg_notification_airdrop_transfer_tag(rxUUID1);
        uint64_t rxTag2 = gg_notification_airdrop_transfer_tag(rxUUID2);
        uint64_t rxTag3 = gg_notification_airdrop_transfer_tag(rxUUID3);
        expect(rxTag1 == 0xe7749b474b09f528ULL &&
               gg_notification_airdrop_transfer_tag(rxUUID1Lower) == rxTag1 &&
               gg_notification_airdrop_transfer_tag(rxUUID1Padded) == rxTag1 &&
               rxTag2 == 0xe31240513502ae69ULL &&
               rxTag3 == 0x5ff56bf05c1d58f9ULL &&
               gg_notification_airdrop_transfer_tag("") == 0ULL &&
               gg_notification_airdrop_transfer_tag("   \t\n ") == 0ULL,
               @"xpc.airDropRxTagMatchesSwiftVectors");

        int rxMetaTok = NOTIFY_TOKEN_INVALID;
        int rxSlotToks[4] = { NOTIFY_TOKEN_INVALID, NOTIFY_TOKEN_INVALID, NOTIFY_TOKEN_INVALID, NOTIFY_TOKEN_INVALID };
        notify_register_check([rxPrefix stringByAppendingString:@".meta"].UTF8String, &rxMetaTok);
        for (int i = 0; i < 4; i++) {
            NSString *sn = [NSString stringWithFormat:@"%@.%d", rxPrefix, i];
            notify_register_check(sn.UTF8String, &rxSlotToks[i]);
            notify_set_state(rxSlotToks[i], 0);
        }
        notify_set_state(rxMetaTok, 0);
        gg_notification_subscribe_airdrop_rx(rxPrefix.UTF8String);
        notify_set_state(token, owner | 32);

        // Old ControlCenter fallback: rx.meta == 0 (ownerPID != currentCCPID) keeps legacy bit-32 suppression.
        xpc_object_t legacyAD = makeXPCRecord(0xB0, "_system_center_:com.apple.sharingd", nil, rxUUID2,
                                              "AirDrop Complete", "Legacy fallback",
                                              @{@"__airdrop__": @YES}, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)legacyAD, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropRxLegacyFallbackWhenMetaZero");

        // Publish slot 0 = rxUUID1 for alive ownerPID: matching UUID suppressed, different UUID preserved!
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxMetaTok, owner | 1);

        xpc_object_t corrMatchSilent = makeXPCRecord(0xB1, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                                     "AirDrop Complete", "Received photo 1",
                                                     @{@"__airdrop__": @YES}, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)corrMatchSilent, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropRxMatchingUUIDSuppressed");

        xpc_object_t corrMatchSound = makeXPCRecord(0xB2, "_SYSTEM_CENTER_:com.apple.sharingd", nil, rxUUID1,
                                                    "AirDrop", "Receiving 1...",
                                                    @{@"__airdrop__": @YES}, "texttone:Air Drop Invitation", YES);
        void *corrSoundReq = gg_notification_suppression_filter_xpc((__bridge void *)corrMatchSound, "req", rawXpcGetValue);
        expect(corrSoundReq != NULL && !xpcHasAlertContent(corrSoundReq) &&
               gg_notification_suppression_filter_xpc(corrSoundReq, "soun", rawXpcGetValue) != NULL,
               @"xpc.airDropRxMatchingUUIDSoundHidesUIKeepsSound");

        // Different req["iden"] UUID (2nd transfer not on island) -> PRESERVED even as sole notification!
        xpc_object_t corrOther = makeXPCRecord(0xB3, "_system_center_:com.apple.sharingd", nil, rxUUID2,
                                               "AirDrop Complete", "Received photo 2",
                                               @{@"__airdrop__": @YES}, nil, NO);
        void *corrOtherReq = gg_notification_suppression_filter_xpc((__bridge void *)corrOther, "req", rawXpcGetValue);
        expect(corrOtherReq != NULL && xpcHasAlertContent(corrOtherReq),
               @"xpc.airDropRxDifferentUUIDPreserved");

        // Lowercase req["iden"] matches uppercase tag in slot 0.
        xpc_object_t corrLower = makeXPCRecord(0xB4, "_system_center_:com.apple.sharingd", nil, rxUUID1Lower,
                                               "AirDrop Complete", "Lowercase UUID",
                                               @{@"__airdrop__": @YES}, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)corrLower, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropRxLowercaseUUIDMatches");

        // Missing/empty req["iden"] fails open under authoritative correlation.
        xpc_object_t corrNoIden = makeXPCRecord(0xB5, "_system_center_:com.apple.sharingd", nil, nil,
                                                "AirDrop Complete", "No iden",
                                                @{@"__airdrop__": @YES}, nil, NO);
        void *corrNoIdenReq = gg_notification_suppression_filter_xpc((__bridge void *)corrNoIden, "req", rawXpcGetValue);
        expect(corrNoIdenReq != NULL && xpcHasAlertContent(corrNoIdenReq),
               @"xpc.airDropRxMissingIdenFailsOpen");

        // Ask prompt (__alwaysShowTwoActions__ == YES): suppressed ONLY on exact authoritative AirDropReceiveCorrelation match + live PID!
        xpc_object_t corrAsk = makeXPCRecord(0xB6, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                             "AirDrop", "iPhone would like to share a photo",
                                             @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                             "texttone:Air Drop Invitation", YES);
        void *corrAskReq = gg_notification_suppression_filter_xpc((__bridge void *)corrAsk, "req", rawXpcGetValue);
        expect(corrAskReq != NULL && !xpcHasAlertContent(corrAskReq) &&
               gg_notification_suppression_filter_xpc(corrAskReq, "soun", rawXpcGetValue) != NULL,
               @"xpc.airDropRxAskMatchingUUIDSuppressedWithSoundIntact");

        // Silent Ask prompt matching slot 0 -> dropped; lowercase UUID also matches.
        xpc_object_t corrAskSilent = makeXPCRecord(0xD0, "_system_center_:com.apple.sharingd", nil, rxUUID1Lower,
                                                   "AirDrop", "iPhone would like to share a photo",
                                                   @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                                   nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)corrAskSilent, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropRxAskSilentMatchingUUIDDropped");

        // Ask prompt with UNMATCHED UUID (rxUUID2 not in slots) -> PRESERVED (fail open)!
        xpc_object_t corrAskMismatch = makeXPCRecord(0xD1, "_system_center_:com.apple.sharingd", nil, rxUUID2,
                                                     "AirDrop", "Other iPhone would like to share a photo",
                                                     @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                                     "texttone:Air Drop Invitation", YES);
        void *corrAskMismatchReq = gg_notification_suppression_filter_xpc((__bridge void *)corrAskMismatch, "req", rawXpcGetValue);
        expect(corrAskMismatchReq != NULL && xpcHasAlertContent(corrAskMismatchReq) &&
               gg_notification_suppression_filter_xpc(corrAskMismatchReq, "soun", rawXpcGetValue) != NULL,
               @"xpc.airDropRxAskMismatchUUIDPreserved");

        // Non-AirDrop two-action notifications (Mail, or non-AirDrop sharingd Wi-Fi Sharing) NEVER suppressed even with matching iden!
        xpc_object_t mailTwoAct = makeXPCRecord(0xD2, "com.apple.mail", nil, rxUUID1,
                                                "Mail", "Confirm action",
                                                @{@"__alwaysShowTwoActions__": @YES}, nil, NO);
        void *mailTwoActReq = gg_notification_suppression_filter_xpc((__bridge void *)mailTwoAct, "req", rawXpcGetValue);
        expect(mailTwoActReq != NULL && xpcHasAlertContent(mailTwoActReq),
               @"xpc.nonAirDropTwoActionPreservedEvenIfIdenMatchesSlot");

        xpc_object_t wifiTwoAct = makeXPCRecord(0xD3, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                                "Wi-Fi Sharing", "Share Wi-Fi password?",
                                                @{@"__alwaysShowTwoActions__": @YES}, nil, NO);
        void *wifiTwoActReq = gg_notification_suppression_filter_xpc((__bridge void *)wifiTwoAct, "req", rawXpcGetValue);
        expect(wifiTwoActReq != NULL && xpcHasAlertContent(wifiTwoActReq),
               @"xpc.sharingdNonAirDropTwoActionPreserved");

        // UNSNotificationRecord path: AirDrop Ask suppressed ONLY when exact slot matches; preserved on mismatch.
        dnd.identifier = @(rxUUID1);
        dnd.bundleIdentifier = @"_system_center_:com.apple.sharingd";
        FakeUNSRecord *unsAskMatch = makeRecord(@(rxUUID1), nil, @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES}, YES);
        unsAskMatch.title = @"AirDrop";
        expect(isSuppressed(unsAskMatch, settings, NO), @"uns.airDropAskMatchingUUIDSuppressed");
        FakeUNSRecord *unsAskMismatch = makeRecord(@(rxUUID2), nil, @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES}, YES);
        unsAskMismatch.iconApplicationIdentifier = @"_system_center_:com.apple.sharingd";
        unsAskMismatch.title = @"AirDrop";
        expect([unsAskMismatch shouldPresentAlert] == 1 && [unsAskMismatch allowsLockScreenDestination] == 1,
               @"uns.airDropAskMismatchUUIDPreserved");

        // Audible Ask whose rx.meta drops to 0 (legacy) before "titl" read must FAIL OPEN (not hide title).
        xpc_object_t corrAskMidDrop = makeXPCRecord(0xD4, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                                    "AirDrop", "Mid-drop Ask",
                                                    @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                                    "texttone:Air Drop Invitation", YES);
        void *corrAskMidDropReq = gg_notification_suppression_filter_xpc((__bridge void *)corrAskMidDrop, "req", rawXpcGetValue);
        notify_set_state(rxMetaTok, 0);
        expect(corrAskMidDropReq != NULL && xpcHasAlertContent(corrAskMidDropReq),
               @"xpc.airDropRxAskFailsOpenIfMetaDropsToLegacyMidDelivery");
        // Restore authoritative slot 0 = rxUUID1 for subsequent tests.
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxMetaTok, owner | 1);

        // Concurrent 2nd transfer matching slot 1 -> SUPPRESSED (both live and in restore array with slot 0 + unmatched 3rd).
        notify_set_state(rxSlotToks[1], rxTag2);
        notify_set_state(rxMetaTok, owner | 2);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)corrOther, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropRxConcurrentSlot1Suppressed");

        xpc_object_t corrUnmatched3 = makeXPCRecord(0xB7, "_system_center_:com.apple.sharingd", nil, rxUUID3,
                                                    "AirDrop Complete", "Unmatched 3rd",
                                                    @{@"__airdrop__": @YES}, nil, NO);
        xpc_object_t corrArrMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t corrArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(corrArr, corrMatchSilent);
        xpc_array_append_value(corrArr, corrOther);
        xpc_array_append_value(corrArr, corrUnmatched3);
        xpc_dictionary_set_value(corrArrMsg, "n", corrArr);
        xpc_object_t corrArrOut = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc((__bridge void *)corrArrMsg, "n", rawXpcGetValue);
        expect(corrArrOut != NULL && xpc_array_get_count(corrArrOut) == 1 &&
               xpc_array_get_value(corrArrOut, 0) == corrUnmatched3,
               @"xpc.airDropRxRestoreArraySuppressesOnlyMatchedSlots");

        // Changing slots while presented.v2 stays at bit 32 invalidates restore array cache cleanly.
        notify_set_state(rxSlotToks[0], rxTag3);
        notify_set_state(rxSlotToks[1], 0);
        notify_set_state(rxMetaTok, owner | 1);
        xpc_object_t corrArrOut2 = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc((__bridge void *)corrArrMsg, "n", rawXpcGetValue);
        expect(corrArrOut2 != NULL && xpc_array_get_count(corrArrOut2) == 2 &&
               xpc_array_get_value(corrArrOut2, 0) == corrMatchSilent &&
               xpc_array_get_value(corrArrOut2, 1) == corrOther,
               @"xpc.airDropRxRestoreArrayCacheTracksSlotChanges");

        // Single-snapshot array filtering (TOCTOU regression): mutating rx slots mid-array-scan must not
        // produce torn filter decisions or poison GGFilteredArrayCache for the initial snapshot.
        notify_set_state(token, owner | 32);
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxSlotToks[1], 0);
        notify_set_state(rxMetaTok, owner | 1);
        xpc_object_t toctouMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t toctouArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(toctouArr, corrMatchSilent);
        xpc_array_append_value(toctouArr, corrOther);
        xpc_array_append_value(toctouArr, corrUnmatched3);
        xpc_dictionary_set_value(toctouMsg, "n", toctouArr);
        memset(&gArrayMutationHook, 0, sizeof gArrayMutationHook);
        gArrayMutationHook.armed = YES;
        gArrayMutationHook.triggerOnReqCall = 2; // Fire mid-scan before filter loop runs.
        gArrayMutationHook.metaToken = rxMetaTok;
        gArrayMutationHook.nextMetaState = owner | 1;
        gArrayMutationHook.slot0Token = rxSlotToks[0];
        gArrayMutationHook.nextSlot0State = rxTag2;
        gArrayMutationHook.slot1Token = rxSlotToks[1];
        gArrayMutationHook.nextSlot1State = 0;
        xpc_object_t toctouOut1 = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc(
            (__bridge void *)toctouMsg, "n", mutatingArrayOrigFn);
        gArrayMutationHook.armed = NO;
        // Now state is rxTag2: subsequent call must miss the rxTag1 cache and filter corrOther instead.
        xpc_object_t toctouOut2 = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc(
            (__bridge void *)toctouMsg, "n", rawXpcGetValue);
        // Restore rxTag1: cache hit must still return the unpoisoned [corrOther, corrUnmatched3] result.
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxMetaTok, owner | 1);
        xpc_object_t toctouOut1Cached = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc(
            (__bridge void *)toctouMsg, "n", rawXpcGetValue);
        expect(gArrayMutationHook.fired &&
               toctouOut1 != NULL && xpc_array_get_count(toctouOut1) == 2 &&
               xpc_array_get_value(toctouOut1, 0) == corrOther &&
               xpc_array_get_value(toctouOut1, 1) == corrUnmatched3 &&
               toctouOut2 != NULL && xpc_array_get_count(toctouOut2) == 2 &&
               xpc_array_get_value(toctouOut2, 0) == corrMatchSilent &&
               xpc_array_get_value(toctouOut2, 1) == corrUnmatched3 &&
               toctouOut1Cached == toctouOut1,
               @"xpc.airDropRxArraySingleSnapshotPreventsMidScanTOCTOU");

        // Mid-scan transition from Legacy (ambiguous 2 AirDrops) to Authoritative (rxTag1) must complete
        // the in-flight call consistently under the initial Legacy snapshot (preserving both), then filter
        // authoritatively on the next call.
        notify_set_state(token, owner | 32);
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxMetaTok, 0);
        xpc_object_t toctouModeMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t toctouModeArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(toctouModeArr, corrMatchSilent);
        xpc_array_append_value(toctouModeArr, corrOther);
        xpc_dictionary_set_value(toctouModeMsg, "n", toctouModeArr);
        memset(&gArrayMutationHook, 0, sizeof gArrayMutationHook);
        gArrayMutationHook.armed = YES;
        gArrayMutationHook.triggerOnReqCall = 2;
        gArrayMutationHook.metaToken = rxMetaTok;
        gArrayMutationHook.nextMetaState = owner | 1;
        gArrayMutationHook.slot0Token = rxSlotToks[0];
        gArrayMutationHook.nextSlot0State = rxTag1;
        gArrayMutationHook.slot1Token = NOTIFY_TOKEN_INVALID;
        void *toctouModeOut1 = gg_notification_suppression_filter_xpc(
            (__bridge void *)toctouModeMsg, "n", mutatingArrayOrigFn);
        gArrayMutationHook.armed = NO;
        xpc_object_t toctouModeOut2 = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc(
            (__bridge void *)toctouModeMsg, "n", rawXpcGetValue);
        expect(gArrayMutationHook.fired &&
               toctouModeOut1 == (__bridge void *)toctouModeArr &&
               toctouModeOut2 != NULL && xpc_array_get_count(toctouModeOut2) == 1 &&
               xpc_array_get_value(toctouModeOut2, 0) == corrOther,
               @"xpc.airDropRxArraySingleSnapshotPreventsModeFlipTOCTOU");

        // Mid-scan host replacement drop (token -> 0) must still finish the in-flight array under its
        // captured snapshot, while the next call observes token == 0 and returns the original array.
        notify_set_state(token, owner | 32);
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxMetaTok, owner | 1);
        xpc_object_t toctouDropMsg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_object_t toctouDropArr = xpc_array_create(NULL, 0);
        xpc_array_append_value(toctouDropArr, corrMatchSilent);
        xpc_array_append_value(toctouDropArr, corrOther);
        xpc_dictionary_set_value(toctouDropMsg, "n", toctouDropArr);
        memset(&gArrayMutationHook, 0, sizeof gArrayMutationHook);
        gArrayMutationHook.armed = YES;
        gArrayMutationHook.triggerOnReqCall = 2;
        gArrayMutationHook.mutateNotifyToken = YES;
        gArrayMutationHook.notifyToken = token;
        gArrayMutationHook.nextNotifyState = 0;
        gArrayMutationHook.metaToken = NOTIFY_TOKEN_INVALID;
        gArrayMutationHook.slot0Token = NOTIFY_TOKEN_INVALID;
        gArrayMutationHook.slot1Token = NOTIFY_TOKEN_INVALID;
        xpc_object_t toctouDropOut1 = (__bridge xpc_object_t)gg_notification_suppression_filter_xpc(
            (__bridge void *)toctouDropMsg, "n", mutatingArrayOrigFn);
        gArrayMutationHook.armed = NO;
        void *toctouDropOut2 = gg_notification_suppression_filter_xpc(
            (__bridge void *)toctouDropMsg, "n", rawXpcGetValue);
        expect(gArrayMutationHook.fired &&
               toctouDropOut1 != NULL && xpc_array_get_count(toctouDropOut1) == 1 &&
               xpc_array_get_value(toctouDropOut1, 0) == corrOther &&
               toctouDropOut2 == (__bridge void *)toctouDropArr,
               @"xpc.airDropRxArraySingleSnapshotPreventsHostDropTOCTOU");
        notify_set_state(token, owner | 32);

        // overflow == 1 -> FAILS OPEN (preserved even if slot 0 still holds a matching tag, including Ask).
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxMetaTok, owner | 0x10000ULL);
        void *corrOverflowReq = gg_notification_suppression_filter_xpc((__bridge void *)corrMatchSilent, "req", rawXpcGetValue);
        expect(corrOverflowReq != NULL && xpcHasAlertContent(corrOverflowReq),
               @"xpc.airDropRxOverflowFailsOpen");
        xpc_object_t corrAskOverflow = makeXPCRecord(0xD5, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                                     "AirDrop", "Ask overflow",
                                                     @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                                     "texttone:Air Drop Invitation", YES);
        void *corrAskOverflowReq = gg_notification_suppression_filter_xpc((__bridge void *)corrAskOverflow, "req", rawXpcGetValue);
        expect(corrAskOverflowReq != NULL && xpcHasAlertContent(corrAskOverflowReq),
               @"xpc.airDropRxAskOverflowFailsOpen");

        // Explicit count == 0 from same ownerPID -> PRESERVED (0 presented receive UUIDs, including Ask).
        notify_set_state(rxMetaTok, owner | 0);
        void *corrZeroCountReq = gg_notification_suppression_filter_xpc((__bridge void *)corrMatchSilent, "req", rawXpcGetValue);
        expect(corrZeroCountReq != NULL && xpcHasAlertContent(corrZeroCountReq),
               @"xpc.airDropRxOwnerZeroCountPreserves");
        xpc_object_t corrAskZero = makeXPCRecord(0xD6, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                                 "AirDrop", "Ask zero count",
                                                 @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                                 "texttone:Air Drop Invitation", YES);
        void *corrAskZeroReq = gg_notification_suppression_filter_xpc((__bridge void *)corrAskZero, "req", rawXpcGetValue);
        expect(corrAskZeroReq != NULL && xpcHasAlertContent(corrAskZeroReq),
               @"xpc.airDropRxAskZeroCountPreserves");

        // Dead ownerPID in presented.v2 + rx.meta -> PRESERVED; mismatched rx.meta PID -> non-Ask falls back to legacy, Ask STILL PRESERVED!
        uint64_t deadOwner = ((uint64_t)99999999ULL) << 32;
        notify_set_state(rxSlotToks[0], rxTag1);
        notify_set_state(rxMetaTok, deadOwner | 1);
        notify_set_state(token, deadOwner | 32);
        void *corrDeadReq = gg_notification_suppression_filter_xpc((__bridge void *)corrMatchSilent, "req", rawXpcGetValue);
        expect(corrDeadReq != NULL && xpcHasAlertContent(corrDeadReq),
               @"xpc.airDropRxDeadOwnerPreserves");
        xpc_object_t corrAskDead = makeXPCRecord(0xD7, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                                 "AirDrop", "Ask dead PID",
                                                 @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                                 "texttone:Air Drop Invitation", YES);
        void *corrAskDeadReq = gg_notification_suppression_filter_xpc((__bridge void *)corrAskDead, "req", rawXpcGetValue);
        expect(corrAskDeadReq != NULL && xpcHasAlertContent(corrAskDeadReq),
               @"xpc.airDropRxAskDeadOwnerPreserves");

        notify_set_state(token, owner | 32);
        // rx.meta still has deadOwner != owner -> legacy bit-32 fallback suppresses non-Ask, but Ask NEVER uses legacy fallback!
        expect(gg_notification_suppression_filter_xpc((__bridge void *)corrMatchSilent, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropRxMismatchedMetaPIDFallsBackToLegacy");
        xpc_object_t corrAskLegacy = makeXPCRecord(0xD8, "_system_center_:com.apple.sharingd", nil, rxUUID1,
                                                   "AirDrop", "Ask mismatched meta PID",
                                                   @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                                   "texttone:Air Drop Invitation", YES);
        void *corrAskLegacyReq = gg_notification_suppression_filter_xpc((__bridge void *)corrAskLegacy, "req", rawXpcGetValue);
        expect(corrAskLegacyReq != NULL && xpcHasAlertContent(corrAskLegacyReq),
               @"xpc.airDropRxAskNeverUsesLegacyFallback");

        // Clean up rx correlation test tokens and restore full replacement mask for live GOT test.
        notify_set_state(rxMetaTok, 0);
        for (int i = 0; i < 4; i++) {
            notify_set_state(rxSlotToks[i], 0);
            if (rxSlotToks[i] != NOTIFY_TOKEN_INVALID) notify_cancel(rxSlotToks[i]);
        }
        if (rxMetaTok != NOTIFY_TOKEN_INVALID) notify_cancel(rxMetaTok);
        gg_notification_subscribe_airdrop_rx(NULL);
        notify_set_state(token, owner | 63);

        // 14. End-to-end live GOT patch verification on this test executable's own _xpc_dictionary_get_value stub.
        char exePath[PATH_MAX];
        uint32_t exeSize = sizeof exePath;
        BOOL gotExe = (_NSGetExecutablePath(exePath, &exeSize) == 0);
        NSString *exeSuffix = gotExe ? [@"/" stringByAppendingString:@(exePath).lastPathComponent] : nil;
        BOOL gotPatched = exeSuffix && gg_notification_suppression_install_xpc(exeSuffix.UTF8String);
        expect(gotPatched, @"xpc.liveGotPatchInstallsOnHost");
        if (gotPatched) {
            xpc_object_t liveAlarm = makeXPCRecord(0x41, "com.apple.clock", "MTAlarmCategory", "live-alarm",
                                                   "Clock", "Alarm", nil, nil, YES);
            xpc_object_t liveReq = xpc_dictionary_get_value(liveAlarm, "req");
            expect(liveReq != NULL &&
                   xpc_dictionary_get_value(liveReq, "titl") == NULL &&
                   xpc_dictionary_get_value(liveReq, "body") == NULL &&
                   xpc_dictionary_get_value(liveReq, "attr") == NULL &&
                   xpc_dictionary_get_value(liveReq, "soun") != NULL,
                   @"xpc.liveGotAlarmSuppressedWithSoundIntact");

            xpc_object_t liveLowBat = makeXPCRecord(0x42, "com.apple.controlcenter.notifications.low-battery",
                                                    nil, "live-bat", "Low Battery", "10%", nil, nil, NO);
            expect(xpc_dictionary_get_value(liveLowBat, "req") == NULL, @"xpc.liveGotLowBatteryDropped");

            xpc_object_t liveMail = makeXPCRecord(0x43, "com.apple.mail", "MAIL_CAT", "live-mail",
                                                  "Mail", "Hello", nil, nil, YES);
            xpc_object_t liveMailReq = xpc_dictionary_get_value(liveMail, "req");
            expect(liveMailReq != NULL && xpc_dictionary_get_value(liveMailReq, "titl") != NULL,
                   @"xpc.liveGotNormalAppPreserved");
        }
    }
    return failures == 0 ? 0 : 1;
}
