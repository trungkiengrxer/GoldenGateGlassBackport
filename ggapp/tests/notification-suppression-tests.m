// GGLegibility Notification Center duplicate suppression tests (compiled without AppKit!).
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>

extern void gg_notification_suppression_install_classes(Class recordCls, Class settingsCls, Class dndDetailsCls);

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
@property unsigned long long rawPresentationOptions;
@property BOOL rawHasSound;
@end
@implementation FakeUNSRecord
- (signed char)allowsLockScreenDestination { return _rawAllowsLockScreen ? 1 : 0; }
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
    unsigned long long opts = [r presentationOptions];
    long long nc = s ? [s notificationCenterSetting] : 0;
    long long alert = s ? [s alertSetting] : 0;
    (void)[r title];
    BOOL soundOK = !expectSound || ([r hasSound] && (!s || [s soundSetting] == 2));
    return lockScreen == 0 && opts == 0 && (!s || (nc == 1 && alert == 1)) && soundOK;
}

int main(void) {
    @autoreleasepool {
        // Real host runtime ABI check on 26.6 UserNotificationsCore & DoNotDisturb.
        dlopen("/System/Library/PrivateFrameworks/UserNotificationsCore.framework/UserNotificationsCore", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/DoNotDisturb.framework/DoNotDisturb", RTLD_NOW);
        Class realRec = objc_getClass("UNSNotificationRecord");
        Class realSet = objc_getClass("UNNotificationSettings");
        Class realDnd = objc_getClass("DNDMutableClientEventDetails");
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

        // 1. Timer & all 7 Alarm categories suppress banner+list+lockscreen while preserving sound.
        FakeUNSettings *settings = makeSettings();
        NSArray *mtCats = @[
            @"MTTimerCategory", @"MTAlarmCategory", @"MTAlarmNoSnoozeCategory", @"MTBedtimeAlarmCategory",
            @"MTWakeUpAlarmCategory", @"MTWakeUpAlarmNoSnoozeCategory",
            @"MTWakeUpAlarmNoSnoozeUncoordinatedCategory", @"MTWakeUpAlarmUncoordinatedCategory"
        ];
        for (NSString *cat in mtCats) {
            expect(isSuppressed(makeRecord(@"mt-1", cat, nil, YES), settings, YES),
                   [@"suppresses." stringByAppendingString:cat]);
        }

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
        dnd.bundleIdentifier = @"com.apple.sharingd";
        expect(isSuppressed(makeRecord(@"airdrop-open", nil, nil, NO), settings, NO),
               @"suppressesAirDropSharingdOpen");

        dnd.identifier = @"airdrop-ask";
        dnd.bundleIdentifier = @"com.apple.sharingd";
        FakeUNSRecord *ask = makeRecord(@"airdrop-ask", nil, @{@"__alwaysShowTwoActions__": @YES}, YES);
        expect([ask allowsLockScreenDestination] == 1 && [ask presentationOptions] == 24 && [settings alertSetting] == 2,
               @"preservesAirDropAcceptDeclinePrompt");

        // 4. AirDrop also recognized directly from record iconApplicationIdentifier without DND.
        FakeUNSRecord *directAD = makeRecord(@"airdrop-direct", nil, nil, NO);
        directAD.iconApplicationIdentifier = @"com.apple.share.AirDrop.send";
        expect(isSuppressed(directAD, settings, NO), @"suppressesAirDropViaIconAppID");

        // 5. No TLS state leak across notifications (including suppressed record with settings == nil followed by normal).
        (void)isSuppressed(makeRecord(@"mt-nil", @"MTTimerCategory", nil, YES), nil, YES);
        FakeUNSRecord *normal = makeRecord(@"msg-1", @"MESSAGE_CAT", nil, YES);
        expect([normal allowsLockScreenDestination] == 1 && [normal presentationOptions] == 24
               && [settings notificationCenterSetting] == 2 && [settings alertSetting] == 2,
               @"noTLSLeakToSubsequentNotification");

        // 6. Wrong selector encoding fails closed without installing hooks.
        Class badRec = objc_allocateClassPair([NSObject class], "GGWrongUNSRecord", 0);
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
    }
    return failures == 0 ? 0 : 1;
}
