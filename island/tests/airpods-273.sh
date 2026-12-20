#!/bin/zsh
# Permanent regression suite for macOS 27.3 AirPods & Bluetooth Accessory Banners on 26.6:
# 1. banners-tests.swift (geometry, metrics, private SF symbols, views)
# 2. airpods-273-tests.swift (payloads, timeouts, expansion, Reverse Route lifecycle, LTR/RTL, fail-closed resolvers)
# 3. OSDBridge.m ObjC harness against GGIsland.dylib (suppression/fallback + heap-copied Reverse Route completion block)
set -e
here=${0:A:h}
b=${ISLAND_BUILD:-${here:h}/build}
mkdir -p "$b"

swiftc -target x86_64-apple-macos26.0 -Onone -parse-as-library -o "$b/banner-tests" \
    ${here:h}/Sources/*.swift(N) "$here/banners-tests.swift"
"$b/banner-tests"

swiftc -target x86_64-apple-macos26.0 -Onone -parse-as-library -o "$b/airpods-273-tests" \
    ${here:h}/Sources/*.swift(N) "$here/airpods-273-tests.swift"
"$b/airpods-273-tests"

if [[ ! -f "$b/GGIsland.dylib" ]]; then
    ISLAND_BUILD="$b" zsh "${here:h}/build.sh" > /dev/null
fi

bridge_src="$b/airpods-273-bridge-test.m"
cat > "$bridge_src" <<'EOF'
#import <AppKit/AppKit.h>

typedef void (*GGIslandOSDSink)(NSString *event, NSArray *args);
typedef BOOL (*GGIslandForward)(NSString *event, NSArray *args);
typedef void (*GGIslandReverseRouteSink)(NSString *event, NSArray *args, uint64_t completionToken);
extern GGIslandOSDSink gg_island_osd_sink;
extern GGIslandForward gg_island_should_forward;
extern GGIslandReverseRouteSink gg_island_reverse_route_sink;
extern int gg_island_hook_count(void);
extern BOOL gg_island_invoke_reverse_route_completion(uint64_t token);
extern void gg_island_discard_reverse_route_completion(uint64_t token);
extern NSUInteger gg_island_pending_reverse_route_count(void);

static int failures = 0, checks = 0;
static void ok(BOOL c, const char *name) {
    checks++;
    printf("%s airpods273.bridge.%s\n", c ? "OK  " : "FAIL", name);
    if (!c) failures++;
}

static int origCalls = 0;
static NSMutableArray *sunkEvents;
static NSMutableArray *rrEvents;
static BOOL forwardFlag = NO;

static void testSink(NSString *e, NSArray *a) { [sunkEvents addObject:@[e, a]]; }
static BOOL testForward(NSString *e, NSArray *a) { (void)e; (void)a; return forwardFlag; }
static void testRRSink(NSString *e, NSArray *a, uint64_t token) { [rrEvents addObject:@[e, a, @(token)]]; }

@interface _TtC16ControlCenterApp19SystemBannerService : NSObject
- (void)showImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f;
- (void)showImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f withText:(id)t;
- (void)showImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f
   filledChiclets:(unsigned int)fc totalChiclets:(unsigned int)tc locked:(signed char)l;
- (void)showImageAtPath:(id)path onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f withText:(id)t;
- (void)fadeClassicImageOnDisplay:(unsigned int)d;
- (void)showFullScreenImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecToAnimate:(unsigned int)a;
- (void)showDisplayBrightness:(unsigned int)b value:(double)v max:(double)m isEnabled:(signed char)e;
- (void)showKeyboardBrightness:(double)b max:(double)m isEnabled:(signed char)e;
- (void)showVolume:(double)v max:(double)m isEnabled:(signed char)e;
- (void)showMute:(double)v max:(double)m isEnabled:(signed char)e;
- (void)showSmartRoutingConnected:(id)c;
- (void)showSmartRoutingConnectedWithUserInfo:(id)i;
- (void)showSmartRoutingConnected:(id)c batteryLevel:(double)l;
- (void)showSmartRoutingReverseRoute:(id)r text:(id)t completion:(void (^)(void))done;
- (void)showSmartRoutingReverseRouteWithUserInfo:(id)i text:(id)t completion:(void (^)(void))done;
- (void)showSmartRoutingLowBattery:(id)b productID:(unsigned int)pid forCase:(signed char)c imageBundleIdentifier:(id)bid
                         imageName:(id)n batteryLevel:(double)l;
- (void)showSmartRoutingLowBatteryWithUserInfo:(id)i;
- (void)removeSmartRoutingForEvent:(long long)e;
- (void)showListeningModeChange:(long long)c address:(id)a;
- (void)showAccessoryWithType:(long long)t text:(id)x batteryLevel:(double)l;
- (void)showAccessory:(id)a text:(id)x;
- (void)showAccessory:(id)a text:(id)x batteryLevel:(double)l;
- (void)showFocusMode:(id)m isOn:(signed char)on;
- (void)showLowBattery:(double)b;
@end

@implementation _TtC16ControlCenterApp19SystemBannerService
- (void)showImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f { origCalls++; }
- (void)showImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f withText:(id)t { origCalls++; }
- (void)showImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f
   filledChiclets:(unsigned int)fc totalChiclets:(unsigned int)tc locked:(signed char)l { origCalls++; }
- (void)showImageAtPath:(id)path onDisplayID:(unsigned int)d priority:(unsigned int)p msecUntilFade:(unsigned int)f withText:(id)t { origCalls++; }
- (void)fadeClassicImageOnDisplay:(unsigned int)d { origCalls++; }
- (void)showFullScreenImage:(long long)i onDisplayID:(unsigned int)d priority:(unsigned int)p msecToAnimate:(unsigned int)a { origCalls++; }
- (void)showDisplayBrightness:(unsigned int)b value:(double)v max:(double)m isEnabled:(signed char)e { origCalls++; }
- (void)showKeyboardBrightness:(double)b max:(double)m isEnabled:(signed char)e { origCalls++; }
- (void)showVolume:(double)v max:(double)m isEnabled:(signed char)e { origCalls++; }
- (void)showMute:(double)v max:(double)m isEnabled:(signed char)e { origCalls++; }
- (void)showSmartRoutingConnected:(id)c { origCalls++; }
- (void)showSmartRoutingConnectedWithUserInfo:(id)i { origCalls++; }
- (void)showSmartRoutingConnected:(id)c batteryLevel:(double)l { origCalls++; }
- (void)showSmartRoutingReverseRoute:(id)r text:(id)t completion:(void (^)(void))done { origCalls++; if (done) done(); }
- (void)showSmartRoutingReverseRouteWithUserInfo:(id)i text:(id)t completion:(void (^)(void))done { origCalls++; if (done) done(); }
- (void)showSmartRoutingLowBattery:(id)b productID:(unsigned int)pid forCase:(signed char)c imageBundleIdentifier:(id)bid
                         imageName:(id)n batteryLevel:(double)l { origCalls++; }
- (void)showSmartRoutingLowBatteryWithUserInfo:(id)i { origCalls++; }
- (void)removeSmartRoutingForEvent:(long long)e { origCalls++; }
- (void)showListeningModeChange:(long long)c address:(id)a { origCalls++; }
- (void)showAccessoryWithType:(long long)t text:(id)x batteryLevel:(double)l { origCalls++; }
- (void)showAccessory:(id)a text:(id)x { origCalls++; }
- (void)showAccessory:(id)a text:(id)x batteryLevel:(double)l { origCalls++; }
- (void)showFocusMode:(id)m isOn:(signed char)on { origCalls++; }
- (void)showLowBattery:(double)b { origCalls++; }
@end

static void triggerReverseRouteOutOfScope(id service, int *counter) {
    int magic = 7;
    void (^stackBlock)(void) = ^{ *counter += magic; };
    [service showSmartRoutingReverseRouteWithUserInfo:@{@"productID": @0x200e, @"name": @"AirPods Pro"}
                                                 text:@"Moved to iPhone"
                                           completion:stackBlock];
}

int main(void) {
    @autoreleasepool {
        sunkEvents = [NSMutableArray new];
        rrEvents = [NSMutableArray new];
        gg_island_osd_sink = testSink;
        gg_island_should_forward = testForward;
        gg_island_reverse_route_sink = testRRSink;

        ok(gg_island_hook_count() == 23, "requiredHookCount23");
        id s = [_TtC16ControlCenterApp19SystemBannerService new];

        // 1. Consumed path (forwardFlag = NO): originals MUST NOT run
        forwardFlag = NO;
        origCalls = 0;
        [s showListeningModeChange:1 address:@"aa:bb:cc:dd:ee:ff"];
        [s showSmartRoutingConnected:@"AirPods Pro"];
        [s showSmartRoutingConnectedWithUserInfo:@{@"productID": @0x200e, @"name": @"AirPods Pro"}];
        [s showSmartRoutingLowBattery:@"AirPods Pro" productID:0x200e forCase:YES
                imageBundleIdentifier:@"com.apple.BTUserNotifications" imageName:@"Banner-PID-8206-Case" batteryLevel:0.08];
        [s showSmartRoutingLowBatteryWithUserInfo:@{@"productID": @0x200e, @"name": @"AirPods Pro", @"case": @YES, @"batteryLevel": @0.08}];
        [s showAccessory:@"Magic Mouse" text:@"Connected" batteryLevel:0.2];
        [s showAccessoryWithType:1 text:@"Connected" batteryLevel:0.5];
        ok(origCalls == 0, "consumedEventsSuppressNative");

        // 2. Reverse Route consumed: completion block copied onto heap, NOT invoked on arrival, invoked ONCE on tap!
        int tapCount = 0;
        [rrEvents removeAllObjects];
        triggerReverseRouteOutOfScope(s, &tapCount);
        ok(origCalls == 0 && tapCount == 0 && rrEvents.count == 1 && gg_island_pending_reverse_route_count() == 1,
           "reverseRouteConsumedRetainsWithoutInvoking");
        uint64_t tok1 = [rrEvents[0][2] unsignedLongLongValue];
        ok(tok1 != 0 && gg_island_invoke_reverse_route_completion(tok1) && tapCount == 7,
           "reverseRouteInvokeOnceOnTap");
        ok(!gg_island_invoke_reverse_route_completion(tok1) && tapCount == 7 && gg_island_pending_reverse_route_count() == 0,
           "reverseRouteSecondInvokeIsNoOp");

        // 3. Reverse Route discard (timeout/dismiss): NEVER invokes completion and leaks zero entries
        int discardCount = 0;
        [rrEvents removeAllObjects];
        triggerReverseRouteOutOfScope(s, &discardCount);
        uint64_t tok2 = [rrEvents[0][2] unsignedLongLongValue];
        gg_island_discard_reverse_route_completion(tok2);
        ok(discardCount == 0 && !gg_island_invoke_reverse_route_completion(tok2) && gg_island_pending_reverse_route_count() == 0,
           "reverseRouteDiscardNeverInvokes");

        // 4. Reverse Route with nil completion -> token 0, pending count 0
        [rrEvents removeAllObjects];
        [s showSmartRoutingReverseRoute:@"AirPods" text:@"Moved" completion:nil];
        ok(rrEvents.count == 1 && [rrEvents[0][2] unsignedLongLongValue] == 0 && gg_island_pending_reverse_route_count() == 0,
           "reverseRouteNilCompletionTokenZero");

        // 5. Fallback path (forwardFlag = YES): native runs and receives completion block directly
        forwardFlag = YES;
        origCalls = 0;
        __block int fallbackRan = 0;
        [rrEvents removeAllObjects];
        [s showListeningModeChange:0 address:@"aa:bb"];
        [s showSmartRoutingLowBatteryWithUserInfo:@{@"productID": @0x200e, @"name": @"AirPods"}];
        [s showSmartRoutingReverseRouteWithUserInfo:@{@"productID": @0x200e, @"name": @"AirPods"}
                                               text:@"Moved"
                                         completion:^{ fallbackRan++; }];
        ok(origCalls == 3 && fallbackRan == 1 && rrEvents.count == 0 && gg_island_pending_reverse_route_count() == 0,
           "fallbackForwardsToNativeAndCompletion");

        printf("airpods273.bridge checks: %d, failures: %d\n", checks, failures);
    }
    return failures == 0 ? 0 : 1;
}
EOF

clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall \
    -framework Foundation -framework AppKit \
    -o "$b/airpods-273-bridge-test" "$bridge_src" "$b/GGIsland.dylib"
"$b/airpods-273-bridge-test"
rm -f "$bridge_src"
