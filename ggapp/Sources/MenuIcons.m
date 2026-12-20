// AppKit 27.3 menu image visibility, from 26C5047e _applicableImageWithLogging:.
// Images and state marks remain in the model. Only the shared presentation getter is filtered.
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <stdbool.h>
#import "Checks.h"

BOOL ggSwizzle(Class cls, SEL selector, IMP replacement, IMP *original);
void ggLog(NSString *format, ...);

static char visibilityKey, coderImageKey;
static IMP originalImage, originalSetImage, originalDecode, originalEncode, originalCopy;
static BOOL before2025, before2026, alwaysNonSymbol, defaultNonSymbol, defaultNonSymbolResolved;
static BOOL defaultNonSymbolImages(void);
static Class legacySwiftUIItem;

enum { ImageAutomatic = 0, ImageAlways = 1, ImageNever = 2 };

static NSInteger preferredVisibility(id item, SEL selector) {
    return [objc_getAssociatedObject(item, &visibilityKey) integerValue];
}

static NSInteger legacyImageVisibility(NSMenuItem *item, SEL selector) {
    return ((NSInteger (*)(id, SEL))objc_msgSend)(item, sel_registerName("preferredImageVisibility"));
}

static BOOL alwaysVisibleSymbol(NSMenuItem *item, NSImage *image) {
    if (!item.action) return NO;
    NSString *name = ((id (*)(id, SEL))objc_msgSend)(image, sel_registerName("_symbolName"));
    if (!name) return YES;
    static NSDictionary<NSString *, NSArray<NSString *> *> *exceptions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        exceptions = @{
            @"creditcard": @[@"_handleInsertFromCreditCardsCommand:"],
            @"emoji.face.grinning": @[@"orderFrontCharacterPalette:"],
            @"exclamationmark.bubble": @[@"_openFeedbackAssistant:"],
            @"gear": @[@"orderFrontPreferencesPanel:", @"showPreferences:", @"openSettings"],
            @"info.circle": @[@"_rvMenuItemAction", @"lookUp:"],
            @"key.dots.fill": @[@"_handleInsertFromPasswordsCommand:"],
            @"list.bullet": @[@"orderFrontListPanel:"],
            @"magnifyingglass": @[@"_searchWithGoogleFromMenu:", @"_searchInGoogle:", @"searchInGoogle:"],
            @"microphone": @[@"startDictation:"],
            @"paintpalette": @[@"orderFrontColorPanel:"],
            @"person.crop.circle": @[@"_handleInsertFromContactsCommand:"],
            @"printer": @[@"print:", @"printDocument:", @"printWindow:", @"handlePrint:", @"doPrint:", @"showPrintPanel:"],
            @"square.and.arrow.up": @[@"_performStandardShareMenuItem:", @"performShare:"],
            @"table.writing.tools": @[@"orderFrontTablePanel:"],
            @"text.aligncenter": @[@"alignCenter:"],
            @"text.alignleft": @[@"alignLeft:"],
            @"text.alignright": @[@"alignRight:"],
            @"text.justify": @[@"alignJustified:"],
            @"text.page": @[@"runPageLayout:"],
            @"textformat": @[@"orderFrontFontPanel:"],
            @"tips": @[@"showHelp:"],
            @"translate": @[@"_rvMenuItemAction"],
        };
    });
    return [exceptions[name] containsObject:NSStringFromSelector(item.action)];
}

static id effectiveOwner(NSMenu *menu) {
    for (NSMenu *current = menu; current; current = current.supermenu) {
        id owner = ((id (*)(id, SEL))objc_msgSend)(current, sel_registerName("_menuOwner"));
        if (owner) return owner;
    }
    return nil;
}

static NSImage *imageForItem(NSMenuItem *item, NSImage *image, BOOL older2025, BOOL older2026,
                            BOOL keepNonSymbol, BOOL defaultKeepNonSymbol) {
    NSInteger visibility = ((NSInteger (*)(id, SEL))objc_msgSend)(item, sel_registerName("preferredImageVisibility"));
    if (visibility == ImageNever) return nil;
    if (!image || visibility == ImageAlways
        || ((BOOL (*)(id, SEL))objc_msgSend)(item.menu, sel_registerName("isMainMenu"))) return image;
    id owner = effectiveOwner(item.menu);
    SEL ownerSelector = sel_registerName("defaultMenuItemImageVisibility:");
    if ([owner respondsToSelector:ownerSelector]) {
        NSInteger ownerVisibility = ((NSInteger (*)(id, SEL, id))objc_msgSend)(owner, ownerSelector, item);
        if (ownerVisibility == ImageNever) return nil;
        if (ownerVisibility == ImageAlways) return image;
    }
    // SwiftUI 26 has no per-item visibility producer. Preserve its image requests rather
    // than guessing labelStyle from text or private Swift value layouts. Explicit overrides still work.
    if (!legacySwiftUIItem) legacySwiftUIItem = NSClassFromString(@"_TtC7SwiftUI15SwiftUIMenuItem");
    if (legacySwiftUIItem && [item isKindOfClass:legacySwiftUIItem]
        && !objc_getAssociatedObject(item, &visibilityKey)) return image;
    BOOL symbol = ((BOOL (*)(id, SEL))objc_msgSend)(image, sel_registerName("_isSymbolImage"));
    if (symbol && alwaysVisibleSymbol(item, image)) return image;
    if (((BOOL (*)(id, SEL))objc_msgSend)(item, sel_registerName("_hasActionImage"))) return nil;
    if (older2025) return image;
    if (!symbol && (keepNonSymbol || defaultKeepNonSymbol)) return image;
    if (older2026 && item.title.length == 0 && item.attributedTitle.length == 0) return image;
    return [objc_getAssociatedObject(item, &coderImageKey) boolValue] ? image : nil;
}

// The environment arguments are cached by the presentation hook, not read per menu item.
NSImage *gg_menu_image_for_item(NSMenuItem *item, BOOL older2025, BOOL older2026,
                              BOOL keepNonSymbol, BOOL defaultKeepNonSymbol) {
    return imageForItem(item, item.image, older2025, older2026, keepNonSymbol, defaultKeepNonSymbol);
}

static NSImage *applicableImage(NSMenuItem *item, SEL selector) {
    return gg_menu_image_for_item(item, before2025, before2026, alwaysNonSymbol, defaultNonSymbolImages());
}

static void notifyImageChange(NSMenuItem *item, NSImage *oldImage, NSImage *newImage) {
    if (oldImage != newImage) {
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(item.menu,
            sel_registerName("_menuItem:didChangeImageFrom:to:"), item, oldImage, newImage);
    }
}

static void setPreferredVisibility(NSMenuItem *item, SEL selector, NSInteger value) {
    if (preferredVisibility(item, NULL) == value && objc_getAssociatedObject(item, &visibilityKey)) return;
    NSImage *oldImage = applicableImage(item, NULL);
    objc_setAssociatedObject(item, &visibilityKey, @(value), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    notifyImageChange(item, oldImage, applicableImage(item, NULL));
}

static void setLegacyImageVisibility(NSMenuItem *item, SEL selector, NSInteger value) {
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(item, sel_registerName("setPreferredImageVisibility:"), value);
}

static NSInteger popupVisibility(NSPopUpButtonCell *cell, SEL selector, NSMenuItem *item) {
    return cell.pullsDown ? ImageAutomatic : ImageAlways;
}

static void setImage(NSMenuItem *item, SEL selector, NSImage *image, NSString *name,
                     NSUInteger type, BOOL resettingSize) {
    // This setter is also called from the lazy public image getter. Read the raw image
    // here, otherwise asking for item.image while it is being generated would recurse.
    SEL rawImage = sel_registerName("_image");
    NSImage *oldRaw = ((id (*)(id, SEL))objc_msgSend)(item, rawImage);
    BOOL keepDefault = defaultNonSymbolImages();
    NSImage *oldImage = imageForItem(item, oldRaw, before2025, before2026, alwaysNonSymbol, keepDefault);
    objc_setAssociatedObject(item, &coderImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id, id, NSUInteger, BOOL))originalSetImage)(item, selector, image, name, type, resettingSize);
    NSImage *newRaw = ((id (*)(id, SEL))objc_msgSend)(item, rawImage);
    // Native AppKit already notifies raw-image replacements. Supplement only a
    // policy change on the same image (reclassification or cleared coder provenance).
    if (oldRaw == newRaw)
        notifyImageChange(item, oldImage, imageForItem(item, newRaw, before2025, before2026, alwaysNonSymbol, keepDefault));
}

typedef id (*OwnedDecode)(id NS_RELEASES_ARGUMENT, SEL, NSCoder *) NS_RETURNS_RETAINED;
typedef id (*OwnedCopy)(id, SEL, NSZone *) NS_RETURNS_RETAINED;
static id decodeImage(NSMenuItem * NS_RELEASES_ARGUMENT item, SEL selector, NSCoder *coder) NS_RETURNS_RETAINED;
static id copyImage(NSMenuItem *item, SEL selector, NSZone *zone) NS_RETURNS_RETAINED;

static id decodeImage(NSMenuItem * NS_RELEASES_ARGUMENT item, SEL selector, NSCoder *coder) {
    NSMenuItem *decoded = ((OwnedDecode)originalDecode)(item, selector, coder);
    if (decoded) {
        BOOL archivedImage = !coder.allowsKeyedCoding || [coder containsValueForKey:@"NSImage"]
            || [coder containsValueForKey:@"NSActionImage"] || [coder containsValueForKey:@"NSActionImageName"];
        if (archivedImage && decoded.image)
            objc_setAssociatedObject(decoded, &coderImageKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (coder.allowsKeyedCoding && [coder containsValueForKey:@"NSMenuImageVisibility"])
            objc_setAssociatedObject(decoded, &visibilityKey, @([coder decodeIntegerForKey:@"NSMenuImageVisibility"]),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return decoded;
}

static void encodeImage(NSMenuItem *item, SEL selector, NSCoder *coder) {
    ((void (*)(id, SEL, id))originalEncode)(item, selector, coder);
    NSInteger value = preferredVisibility(item, NULL);
    if (coder.allowsKeyedCoding && value != ImageAutomatic)
        [coder encodeInteger:value forKey:@"NSMenuImageVisibility"];
}

static id copyImage(NSMenuItem *item, SEL selector, NSZone *zone) {
    id copy = ((OwnedCopy)originalCopy)(item, selector, zone);
    if (copy && copy != item) {
        objc_setAssociatedObject(copy, &visibilityKey, objc_getAssociatedObject(item, &visibilityKey), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(copy, &coderImageKey, objc_getAssociatedObject(item, &coderImageKey), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return copy;
}

static BOOL configuredBool(NSString *key, BOOL fallback) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : fallback;
}

static NSString *effectiveBundleIdentifier(void) {
    Class service = NSClassFromString(@"NSServiceViewController");
    SEL isService = sel_registerName("currentAppIsViewService"), bundle = sel_registerName("serviceBundle");
    if ([service respondsToSelector:isService] && [service respondsToSelector:bundle]
        && ((BOOL (*)(id, SEL))objc_msgSend)(service, isService))
        return [((id (*)(id, SEL))objc_msgSend)(service, bundle) bundleIdentifier] ?: NSBundle.mainBundle.bundleIdentifier;
    return NSBundle.mainBundle.bundleIdentifier;
}

static BOOL defaultNonSymbolImages(void) {
    // ViewBridge asserts if queried from dyld initialization, even if its selectors exist.
    // Keep the main-bundle fallback until AppKit is running; do not create NSApplication here.
    if (!defaultNonSymbolResolved && NSApp.isRunning) {
        // Mark before the call so reentrant image updates cannot probe ViewBridge recursively.
        defaultNonSymbolResolved = YES;
        @try {
            defaultNonSymbol = [effectiveBundleIdentifier() hasPrefix:@"com.apple."];
        } @catch (NSException *exception) {
            ggLog(@"menu icons: view-service bundle unavailable; using main bundle");
        }
    }
    return defaultNonSymbol;
}

void gg_menu_icons_install(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    const char *feature = "menuIcons";
    Class cls = NSMenuItem.class;
    // 26.x contracts are checked before adding methods or changing any IMP.
    if (!ggCheckMethod(feature, "NSMenuItem", "_applicableImage", "@16@0:8", NO)
        || !ggCheckMethod(feature, "NSMenuItem", "image", "@16@0:8", NO)
        || !ggCheckMethod(feature, "NSMenuItem", "_image", "@16@0:8", NO)
        || !ggCheckMethod(feature, "NSPopUpButtonCell", "pullsDown", "c16@0:8", NO)
        || !ggCheckMethod(feature, "NSMenuItem", "_hasActionImage", "c16@0:8", NO)
        || !ggCheckMethod(feature, "NSMenuItem", "_setImage:name:imageType:resettingSize:", "v44@0:8@16@24Q32c40", NO)
        || !ggCheckMethod(feature, "NSMenuItem", "initWithCoder:", "@24@0:8@16", NO)
        || !ggCheckMethod(feature, "NSMenuItem", "encodeWithCoder:", "v24@0:8@16", NO)
        || !ggCheckMethod(feature, "NSMenuItem", "copyWithZone:", "@24@0:8^{_NSZone=}16", NO)
        || !ggCheckMethod(feature, "NSMenu", "_menuOwner", "@16@0:8", NO)
        || !ggCheckMethod(feature, "NSMenu", "isMainMenu", "c16@0:8", NO)
        || !ggCheckMethod(feature, "NSMenu", "_menuItem:didChangeImageFrom:to:", "v40@0:8@16@24@32", NO)
        || !ggCheckMethod(feature, "NSImage", "_isSymbolImage", "c16@0:8", NO)
        || !ggCheckMethod(feature, "NSImage", "_symbolName", "@16@0:8", NO)
        || !ggCheckSymbol(feature, "dyld_program_sdk_at_least")) return;
    SEL getter = sel_registerName("preferredImageVisibility"), setter = sel_registerName("setPreferredImageVisibility:");
    SEL legacyGetter = sel_registerName("_imageVisibility"), legacySetter = sel_registerName("_setImageVisibility:");
    SEL popup = sel_registerName("defaultMenuItemImageVisibility:");
    if (class_getInstanceMethod(cls, getter) || class_getInstanceMethod(cls, setter)
        || class_getInstanceMethod(NSPopUpButtonCell.class, popup)) {
        gg_feature_log(feature, NO, "visibility API already provided"); return;
    }
    typedef struct { uint32_t platform, version; } VersionSet;
    bool (*sdkAtLeast)(VersionSet) = dlsym(RTLD_DEFAULT, "dyld_program_sdk_at_least");
    before2025 = !sdkAtLeast((VersionSet){ UINT32_MAX, 2025u << 16 });
    before2026 = !sdkAtLeast((VersionSet){ UINT32_MAX, 2026u << 16 });
    alwaysNonSymbol = configuredBool(@"NSMenuAlwaysVisibleNonSymbolImages", before2026);
    id configuredDefault = [NSUserDefaults.standardUserDefaults objectForKey:@"NSMenuDefaultVisibleNonSymbolImages"];
    defaultNonSymbolResolved = [configuredDefault respondsToSelector:@selector(boolValue)];
    defaultNonSymbol = defaultNonSymbolResolved ? [configuredDefault boolValue]
        : [NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.apple."];
    legacySwiftUIItem = NSClassFromString(@"_TtC7SwiftUI15SwiftUIMenuItem");
    BOOL ok = class_addMethod(cls, getter, (IMP)preferredVisibility, "q16@0:8")
        && class_addMethod(cls, setter, (IMP)setPreferredVisibility, "v24@0:8q16")
        && (class_getInstanceMethod(cls, legacyGetter) || class_addMethod(cls, legacyGetter, (IMP)legacyImageVisibility, "q16@0:8"))
        && (class_getInstanceMethod(cls, legacySetter) || class_addMethod(cls, legacySetter, (IMP)setLegacyImageVisibility, "v24@0:8q16"))
        && class_addMethod(NSPopUpButtonCell.class, popup, (IMP)popupVisibility, "q24@0:8@16");
    if (ok) ok = ggSwizzle(cls, sel_registerName("_setImage:name:imageType:resettingSize:"), (IMP)setImage, &originalSetImage)
        && ggSwizzle(cls, @selector(initWithCoder:), (IMP)decodeImage, &originalDecode)
        && ggSwizzle(cls, @selector(encodeWithCoder:), (IMP)encodeImage, &originalEncode)
        && ggSwizzle(cls, @selector(copyWithZone:), (IMP)copyImage, &originalCopy)
        && ggSwizzle(cls, sel_registerName("_applicableImage"), (IMP)applicableImage, &originalImage);
    ggLog(@"menu icons 27.3: %d; legacy SwiftUI producer requests preserved", ok);
    gg_feature_log(feature, ok, "menu image hook installation failed");
}
