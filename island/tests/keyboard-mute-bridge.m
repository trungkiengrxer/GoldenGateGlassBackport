// Keep every baseline bridge assertion and verify keyboard/mute native forwarding without a Swift host.
#define main ExistingBridgeMain
#import "bridge.m"
#undef main

void gg_island_start(void) {}
void gg_island_log_feature(const char *name, const char *failure) {}

int main(void) {
    if (ExistingBridgeMain()) return 1;
    @autoreleasepool {
        id service = [_TtC16ControlCenterApp19SystemBannerService new];
        [originals removeAllObjects]; [events removeAllObjects];
        gg_island_should_forward = forwardNothing;
        [service showKeyboardBrightness:0.5 max:1 isEnabled:YES];
        [service showMute:0 max:1 isEnabled:YES];
        expect(originals.count == 0 && events.count == 2, @"keyboardMute.noDuplicateNativeHUD");
        gg_island_should_forward = NULL;
        [service showKeyboardBrightness:0.5 max:1 isEnabled:YES];
        [service showMute:0 max:1 isEnabled:YES];
        expect(originals.count == 2 && events.count == 4, @"keyboardMute.noConsumerKeepsNativeHUD");
    }
    return failures == 0 ? 0 : 1;
}
