// Test host packaged as .../CoreServices/iconservicesagent for ggapp/tests/icon-tests.sh.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <stdlib.h>
#import <unistd.h>

static uint64_t fnv1a(const uint8_t *data, size_t len) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < len; i++) {
        h ^= data[i];
        h *= 1099511628211ULL;
    }
    return h;
}

int main(void) {
    @autoreleasepool {
        const char *(*stateFn)(void) = dlsym(RTLD_DEFAULT, "gg_icon_state");
        const char *state = stateFn ? stateFn() : "nodylib";
        BOOL hasApp = dlsym(RTLD_DEFAULT, "gg_install_all") != NULL;
        BOOL hasLeg = dlsym(RTLD_DEFAULT, "gg_legibility_install") != NULL;
        printf("ICON_STATE:%s\n", state);
        printf("HAS_GGAPP:%s\n", hasApp ? "yes" : "no");
        printf("HAS_LEG:%s\n", hasLeg ? "yes" : "no");

        if (getenv("ICON_SALT_TEST")) {
            Class defs = NSClassFromString(@"ISDefaults");
            id shared = defs ? ((id (*)(id, SEL))objc_msgSend)(defs, sel_registerName("sharedInstance")) : nil;
            NSString *salt = shared ? ((id (*)(id, SEL))objc_msgSend)(shared, sel_registerName("cacheSaltString")) : nil;
            printf("SALT:%s\n", salt ? salt.UTF8String : "(nil)");
        }

        if (getenv("ICON_RENDER_DUMP")) {
            dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
            dlopen("/System/Library/PrivateFrameworks/IconRendering.framework/IconRendering", RTLD_NOW);
            Class catCls = NSClassFromString(@"CUICatalog");
            id alloc = ((id (*)(id, SEL))objc_msgSend)(catCls, sel_registerName("alloc"));
            NSError *err = nil;
            NSURL *url = [NSURL fileURLWithPath:@"/System/Library/CoreServices/Finder.app/Contents/Resources/Assets.car"];
            id cat = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(alloc, sel_registerName("initWithURL:error:"), url, &err);
            SEL stackSel = sel_registerName("iconLayerStackWithName:scaleFactor:deviceIdiom:deviceSubtype:displayGamut:appearanceName:locale:");
            id st = ((id (*)(id, SEL, id, CGFloat, NSInteger, NSInteger, NSInteger, id, id))objc_msgSend)(
                cat, stackSel, @"Finder", 2.0, 5, 0, 0, @"NSAppearanceNameAqua", nil);
            id mode = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"ICRRenderingMode"), sel_registerName("color"));
            id cfg = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"ICRGlobalConfiguration"), sel_registerName("new"));
            SEL finSel = sel_registerName("finalizedIconWithSize:scale:deviceClass:appearance:renderingMode:");
            id fin = ((id (*)(id, SEL, CGSize, NSInteger, NSInteger, NSUInteger, id))objc_msgSend)(
                st, finSel, CGSizeMake(128, 128), 2, 0, 0, mode);
            CGImageRef img = ((CGImageRef (*)(id, SEL, id))objc_msgSend)(fin, sel_registerName("renderedIconWithConfiguration:"), cfg);
            if (!img) { printf("RENDER:nil\n"); return 2; }
            size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
            size_t bytes = w * h * 4;
            uint8_t *px = calloc(1, bytes);
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(px, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
            size_t nz = 0;
            for (size_t i = 3; i < bytes; i += 4) if (px[i] > 0) nz++;
            printf("RENDER:%zux%zu:NZ:%zu:HASH:%016llx\n", w, h, nz, (unsigned long long)fnv1a(px, bytes));
            const char *dumpPath = getenv("ICON_RENDER_DUMP");
            if (dumpPath && dumpPath[0]) {
                [[NSData dataWithBytes:px length:bytes] writeToFile:@(dumpPath) atomically:YES];
            }
            CGContextRelease(ctx);
            CGColorSpaceRelease(cs);
            free(px);
        }

        if (getenv("ICON_REDIRECT_TEST")) {
            dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW);
            dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
            Class resCls = NSClassFromString(@"ISAssetCatalogResource");
            SEL sel = sel_registerName("assetCatalogResourceWithURL:imageName:platform:isAppLike:error:");
            id (*fn)(id, SEL, id, id, NSUInteger, signed char, NSError **) =
                (id (*)(id, SEL, id, id, NSUInteger, signed char, NSError **))objc_msgSend;

            NSArray<NSArray<NSString *> *> *cases = @[
                @[@"finder", @"/System/Library/CoreServices/Finder.app/Contents/Resources/Assets.car", @"Finder"],
                @[@"notes", @"/System/Applications/Notes.app/Contents/Resources/Assets.car", @"AppIcon"],
                @[@"settings", @"/System/Applications/System Settings.app/Contents/Resources/Assets.car", @"SystemSettings"],
                @[@"coretypes_fallback", @"/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/Assets.car", @"AliasBadge"],
            ];
            for (NSArray<NSString *> *c in cases) {
                NSError *err = nil;
                id r = fn(resCls, sel, [NSURL fileURLWithPath:c[1]], c[2], 1, 1, &err);
                NSString *imgName = r ? [r valueForKey:@"imageName"] : nil;
                id catalog = r ? [r valueForKey:@"catalog"] : nil;
                id storageRef = catalog ? [catalog valueForKey:@"storageRef"] : nil;
                // Report non-nil + resolved imageName + storageRef so test can verify redirect & fallback.
                printf("REDIR:%s:%s:%s:%lu\n",
                       c[0].UTF8String,
                       r ? "OK" : "NIL",
                       imgName ? imgName.UTF8String : "(nil)",
                       (unsigned long)[storageRef unsignedLongLongValue]);
            }
        }

        const char *hold = getenv("ICON_HOLD_MS");
        if (hold && atoi(hold) > 0) usleep((useconds_t)atoi(hold) * 1000);
        fflush(stdout);
    }
    return 0;
}
