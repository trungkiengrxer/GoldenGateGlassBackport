// A late WindowServer ABI report must enable recipes in an already-loaded, window-free app.
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <notify.h>
#import "Recipe27.h"

int main(void) {
    @autoreleasepool {
        char name[100]; snprintf(name, sizeof name, "com.goldengate.tests.handshake.%d", getpid());
        setenv("GG_ABI_NAME", name, 1);
        unsetenv("GG_ABI_FAKE");
        int token;
        if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return 1;
        notify_set_state(token, 0);
        if (getenv("HANDSHAKE_FOREGROUND")) {
            setenv("GG_HOST_NC", "1", 1);
            gg_recipe_install();
            notify_set_state(token, 2);
            id filter = ((id (*)(id, SEL, id))objc_msgSend)(NSClassFromString(@"CAFilter"), sel_registerName("filterWithType:"), @"vibrantColorMatrix");
            typedef struct CAColorMatrix { float m[20]; } CAColorMatrix;
            CAColorMatrix matrix = {{0.951f, -0.501f, -0.050f, 0, 0.6f, -0.149f, 0.599f, -0.051f, 0, 0.6f, -0.149f, -0.501f, 1.049f, 0, 0.6f, 0, 0, 0, 1, 0}};
            [filter setValue:[NSValue value:&matrix withObjCType:@encode(CAColorMatrix)] forKey:@"inputColorMatrix"];
            BOOL changed = gg_recipe_foreground(filter);
            CAColorMatrix after;
            [[filter valueForKey:@"inputColorMatrix"] getValue:&after size:sizeof after];
            BOOL safe = !changed && memcmp(&matrix, &after, sizeof matrix) == 0;
            printf("%s late foreground contract failure leaves filter unchanged\n", safe ? "OK " : "FAIL");
            notify_cancel(token);
            return !safe;
        }
        CALayer *layer = [CALayer layer]; layer.bounds = CGRectMake(0, 0, 100, 40);
        Class cls = NSClassFromString(@"CAFilter");
        id filter = ((id (*)(id, SEL, id))objc_msgSend)(cls, sel_registerName("filterWithType:"), @"glassBackground");
        // The existing legibility regression uses this native Control Center face, not the identity animation frame.
        [filter setValue:@0.125 forKey:@"inputFaceColorMatrixBlack"];
        [filter setValue:@0.8 forKey:@"inputFaceColorMatrixWhite"];
        [filter setValue:@1.3 forKey:@"inputFaceColorMatrixSaturation"];
        BOOL initial = gg_recipe_apply(filter, layer, 0.5f);
        printf("%s recipes stay off before reflection\n", !initial ? "OK " : "FAIL");
        notify_set_state(token, 2);
        gg_recipe_install();
        BOOL later = gg_recipe_apply(filter, layer, 0.5f);
        printf("%s late ABI 2 enables recipes without reloading\n", later ? "OK " : "FAIL");
        notify_cancel(token);
        return initial || !later;
    }
}
