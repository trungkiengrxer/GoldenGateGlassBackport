// GGLegibility Notification Center duplicate suppression tests (compiled without AppKit!).
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <xpc/xpc.h>
#import <notify.h>
#include <unistd.h>
#include <mach-o/dyld.h>
#import <dlfcn.h>

typedef void *(*GGXpcDictGetValueFn)(void *xdict, const char *key);
extern void gg_notification_suppression_install_classes(Class recordCls, Class settingsCls, Class dndDetailsCls);
extern void *gg_notification_suppression_filter_xpc(void *xdict, const char *key, GGXpcDictGetValueFn origFn);
extern BOOL gg_notification_suppression_install_xpc(const char *imageSuffix);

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
        NSData *plist = [NSPropertyListSerialization dataWithPropertyList:userInfo
                                                                   format:NSPropertyListBinaryFormat_v1_0
                                                                  options:0
                                                                    error:NULL];
        if (plist.length) xpc_dictionary_set_data(req, "usda", plist.bytes, plist.length);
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

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--replacement-host") == 0) {
            NSString *name = [NSString stringWithFormat:@"test.gg.replacement.%d", getppid()];
            int token = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK ||
                notify_set_state(token, ((uint64_t)getpid() << 32) | 2) != NOTIFY_STATUS_OK) return 1;
            putchar('R');
            fflush(stdout);
            (void)getchar();
            return 0; // Leave a stale alarm bit, like an abrupt ControlCenter exit.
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
            [input.fileHandleForWriting closeFile];
            [host waitUntilExit];
            expect(host.terminationStatus == 0 && !isSuppressed(makeRecord(@"stale", @"MTAlarmCategory", nil, YES), nil, YES),
                   @"deadPeerPreservesAlarm");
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
        xpc_dictionary_set_string(xpc_dictionary_get_value(badSound, "req"), "soun", "unknown");
        void *unknown = gg_notification_suppression_filter_xpc((__bridge void *)badSound, "req", rawXpcGetValue);
        expect(unknown && xpcHasAlertContent(unknown), @"xpc.unknownSoundFormatStaysNative");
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

        xpc_object_t adSend = makeXPCRecord(0x23, "_SYSTEM_CENTER_:com.apple.share.AirDrop.send", nil, "ad-send",
                                            "AirDrop", "Sent", nil, nil, NO);
        expect(gg_notification_suppression_filter_xpc((__bridge void *)adSend, "req", rawXpcGetValue) == NULL,
               @"xpc.airDropSendDropped");

        xpc_object_t adAsk = makeXPCRecord(0x24, "_SYSTEM_CENTER_:com.apple.sharingd", nil, "ad-ask",
                                           "AirDrop", "iPhone would like to share a photo",
                                           @{@"__airdrop__": @YES, @"__alwaysShowTwoActions__": @YES},
                                           "texttone:Air Drop Invitation", YES);
        void *adAskReq = gg_notification_suppression_filter_xpc((__bridge void *)adAsk, "req", rawXpcGetValue);
        expect(adAskReq != NULL && xpcHasAlertContent(adAskReq) &&
               gg_notification_suppression_filter_xpc(adAskReq, "titl", rawXpcGetValue) != NULL &&
               gg_notification_suppression_filter_xpc(adAskReq, "soun", rawXpcGetValue) != NULL,
               @"xpc.airDropAskPromptPreserved");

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
