// Maintained, window-free tests of the actual menu image policy and installed hooks.
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <dlfcn.h>

@interface NSMenuItem (MenuIconTests)
- (NSImage *)_applicableImage;
- (void)_setActionImage:(NSImage *)image;
- (BOOL)_hasActionImage;
- (NSInteger)preferredImageVisibility;
- (void)setPreferredImageVisibility:(NSInteger)value;
- (NSInteger)_imageVisibility;
- (void)_setImageVisibility:(NSInteger)value;
@end

@interface TestMenuOwner : NSObject
@property NSInteger visibility;
@end
@implementation TestMenuOwner
- (NSInteger)defaultMenuItemImageVisibility:(NSMenuItem *)item { return self.visibility; }
@end

@interface NSMenu (MenuIconTests)
- (void)_menuItem:(NSMenuItem *)item didChangeImageFrom:(NSImage *)oldImage to:(NSImage *)newImage;
@end

@interface TestMenu : NSMenu
@property(strong) id policyOwner;
@property BOOL topLevel;
@property NSUInteger imageNotifications;
@end
@implementation TestMenu
- (id)_menuOwner { return self.policyOwner; }
- (BOOL)isMainMenu { return self.topLevel; }
- (void)_menuItem:(NSMenuItem *)item didChangeImageFrom:(NSImage *)oldImage to:(NSImage *)newImage {
    self.imageNotifications++;
    [super _menuItem:item didChangeImageFrom:oldImage to:newImage];
}
@end

// A real NSImage subclass supplies symbol metadata independently of the host SF Symbols catalog.
@interface NamedSymbol : NSImage
@property(copy) NSString *symbolName;
@end
@implementation NamedSymbol
- (BOOL)_isSymbolImage { return YES; }
- (NSString *)_symbolName { return self.symbolName; }
@end

@interface AlwaysVisibleItem : NSMenuItem
@end
@implementation AlwaysVisibleItem
- (NSInteger)preferredImageVisibility { return 1; }
@end

static int failures, checks;
static void check(BOOL value, const char *name) {
    checks++;
    printf("%s %s\n", value ? "OK " : "FAIL", name);
    if (!value) failures++;
}

static NSMenuItem *item(NSString *title, NSString *action, NSImage *image, BOOL command) {
    NSMenuItem *result = [[NSMenuItem alloc] initWithTitle:title action:NSSelectorFromString(action) keyEquivalent:@""];
    if (command) [result _setActionImage:image]; else result.image = image;
    return result;
}

int main(void) {
    @autoreleasepool {
        NSImage *printer = [NSImage imageWithSystemSymbolName:@"printer" accessibilityDescription:nil];
        NSImage *ordinary = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
        NSMenuItem *print = item(@"Print", @"print:", printer, YES);
        NSMenuItem *copy = item(@"Copy", @"copy:", printer, YES);
        BOOL installed = [copy respondsToSelector:@selector(preferredImageVisibility)];
        if (getenv("MENU_ICONS_OFF")) {
            check(!installed, "disabled feature does not add visibility API");
            check(![copy respondsToSelector:@selector(_imageVisibility)]
                  && ![copy respondsToSelector:@selector(_setImageVisibility:)],
                  "disabled feature does not add Catalyst private visibility aliases");
            check(copy._applicableImage != nil, "disabled feature keeps native command images");
            check(copy.image == printer, "disabled feature preserves model image");
        } else {
            check(installed, "default-on feature installs visibility API");
            check([copy respondsToSelector:@selector(_imageVisibility)]
                  && [copy respondsToSelector:@selector(_setImageVisibility:)],
                  "default-on feature installs Catalyst private visibility aliases");
            Method aliasGet = class_getInstanceMethod(NSMenuItem.class, @selector(_imageVisibility));
            Method aliasSet = class_getInstanceMethod(NSMenuItem.class, @selector(_setImageVisibility:));
            check(aliasGet && strcmp(method_getTypeEncoding(aliasGet), "q16@0:8") == 0
                  && aliasSet && strcmp(method_getTypeEncoding(aliasSet), "v24@0:8q16") == 0,
                  "Catalyst private visibility aliases match AppKit 27.3 method encodings");
            NSImage *(*policy)(NSMenuItem *, BOOL, BOOL, BOOL, BOOL) = dlsym(RTLD_DEFAULT, "gg_menu_image_for_item");
            check(policy != NULL, "shared policy is available to the presentation hook");
            if (!installed || !policy) return 1;
            NSString *fixture = [NSString stringWithContentsOfFile:@(getenv("MENU_ICONS_FIXTURE")) encoding:NSUTF8StringEncoding error:NULL];
            check(fixture.length > 0, "binary-derived exception fixture is available");
            NSUInteger pairs = 0;
            for (NSString *line in [fixture componentsSeparatedByString:@"\n"]) {
                NSArray *fields = [line componentsSeparatedByString:@"\t"];
                if (fields.count != 2 || [fields[0] isEqualToString:@"symbol"]) continue;
                NamedSymbol *symbol = [[NamedSymbol alloc] initWithSize:NSMakeSize(16, 16)];
                symbol.symbolName = fields[0];
                for (NSString *selector in [fields[1] componentsSeparatedByString:@";"]) {
                    NSMenuItem *exception = item(@"Localized title does not matter", selector, symbol, YES);
                    check(policy(exception, NO, NO, NO, NO) == symbol, [[NSString stringWithFormat:@"exception %@ + %@", fields[0], selector] UTF8String]);
                    exception.action = @selector(copy:);
                    check(policy(exception, NO, NO, NO, NO) == nil, "same symbol with unrelated action is not exempt");
                    pairs++;
                }
            }
            check(pairs == 33, "all 33 binary-derived symbol/action exceptions were exercised");
            NamedSymbol *unnamed = [[NamedSymbol alloc] initWithSize:NSMakeSize(16, 16)];
            NSMenuItem *unnamedItem = item(@"Unnamed symbol", @"copy:", unnamed, YES);
            check(policy(unnamedItem, NO, NO, NO, NO) == unnamed, "unnamed symbol with an action is exempt");
            unnamedItem.action = NULL;
            check(policy(unnamedItem, NO, NO, NO, NO) == nil, "unnamed symbol without an action is not exempt");
            AlwaysVisibleItem *overridden = [[AlwaysVisibleItem alloc] initWithTitle:@"Override" action:@selector(copy:) keyEquivalent:@""];
            [overridden _setActionImage:printer];
            check(policy(overridden, NO, NO, NO, NO) == printer, "subclass visibility getter is respected");
            check([overridden _imageVisibility] == 1, "_imageVisibility forwards to preferredImageVisibility");
            check(print._applicableImage == printer, "Print symbol/action exception remains visible");
            check(copy._applicableImage == nil, "ordinary command image is hidden");
            check(copy.image == printer, "filter never clears public image");
            check(copy._hasActionImage, "filter never reclassifies action image");
            copy.state = NSControlStateValueOn;
            check(copy.onStateImage != nil, "checked-state image is retained");
            copy.state = NSControlStateValueMixed;
            check(copy.mixedStateImage != nil, "mixed-state image is retained");

            copy.preferredImageVisibility = 1;
            check(copy._applicableImage == printer, "explicit always precedes action filtering");
            NSMenuItem *copied = [copy copy];
            check(copied.preferredImageVisibility == 1, "copy retains explicit visibility");
            check(copied.image != nil && copied._applicableImage == copied.image,
                  "copy presents its own model image, which AppKit may copy");
            check(copied._hasActionImage && copied.action == copy.action,
                  "copy retains command image classification and action");
            print.preferredImageVisibility = 2;
            check(print._applicableImage == nil, "explicit never precedes symbol exception");
            print.preferredImageVisibility = 0;

            [copy _setImageVisibility:0];
            check(copy.preferredImageVisibility == 0 && [copy _imageVisibility] == 0
                  && copy._applicableImage == nil,
                  "_setImageVisibility:0 resets preferredImageVisibility and hides command image");
            [copy _setImageVisibility:1];
            check(copy.preferredImageVisibility == 1 && [copy _imageVisibility] == 1
                  && copy._applicableImage == printer,
                  "_setImageVisibility:1 forwards to setPreferredImageVisibility: and reveals command image");
            [print _setImageVisibility:2];
            check(print.preferredImageVisibility == 2 && [print _imageVisibility] == 2
                  && print._applicableImage == nil,
                  "_setImageVisibility:2 hides symbol-exception image");
            [print _setImageVisibility:0];
            [copy _setImageVisibility:0];

            TestMenu *menu = [[TestMenu alloc] initWithTitle:@"Test"];
            TestMenuOwner *owner = [TestMenuOwner new];
            owner.visibility = 2;
            menu.policyOwner = owner;
            [menu addItem:print];
            check(print._applicableImage == nil, "owner never precedes symbol exception");
            print.preferredImageVisibility = 1;
            check(print._applicableImage == printer, "item always precedes owner never");
            print.preferredImageVisibility = 0;
            menu.topLevel = YES;
            check(print._applicableImage == printer, "top-level menu bar precedes owner policy");
            menu.topLevel = NO;
            owner.visibility = 1;
            TestMenu *submenu = [[TestMenu alloc] initWithTitle:@"Child"];
            NSMenuItem *parent = [[NSMenuItem alloc] initWithTitle:@"Submenu" action:NULL keyEquivalent:@""];
            parent.submenu = submenu;
            [menu addItem:parent];
            [submenu addItem:copy];
            copy.preferredImageVisibility = 0;
            check(copy._applicableImage == printer, "submenu inherits the effective owner");
            copy.preferredImageVisibility = 2;
            check(copy._applicableImage == nil, "item never precedes inherited owner always");
            [submenu removeItem:copy];
            copy.preferredImageVisibility = 0;

            NSPopUpButtonCell *popup = [[NSPopUpButtonCell alloc] initTextCell:@"" pullsDown:NO];
            menu.policyOwner = popup;
            [menu removeItem:print];
            [menu addItem:copy];
            check(copy._applicableImage == printer, "value popup preserves command image");
            popup.pullsDown = YES;
            check(copy._applicableImage == nil, "pull-down menu uses automatic policy");
            [menu removeItem:copy];

            NSMenuItem *changing = item(@"Changing", @"copy:", printer, NO);
            changing.preferredImageVisibility = 1;
            [menu addItem:changing];
            menu.imageNotifications = 0;
            changing.image = ordinary;
            check(menu.imageNotifications == 1, "image replacement sends one native menu notification");
            menu.imageNotifications = 0;
            changing.preferredImageVisibility = 2;
            check(menu.imageNotifications == 1 && changing._applicableImage == nil,
                  "visibility change invalidates the menu image");
            changing.preferredImageVisibility = 2;
            check(menu.imageNotifications == 1, "unchanged visibility does not notify again");
            [changing _setImageVisibility:1];
            check(menu.imageNotifications == 2 && changing._applicableImage == ordinary,
                  "_setImageVisibility: change invalidates the menu image");
            [changing _setImageVisibility:1];
            check(menu.imageNotifications == 2, "unchanged _setImageVisibility: does not notify again");
            [menu removeItem:changing];
            NSMenuItem *reclassified = item(@"Reclassified", @"copy:", ordinary, YES);
            [menu addItem:reclassified];
            check(reclassified._applicableImage == nil, "action image is hidden before reclassification");
            menu.imageNotifications = 0;
            reclassified.image = ordinary;
            check(reclassified._applicableImage == ordinary && menu.imageNotifications == 1,
                  "same-image reclassification invalidates presentation once");
            reclassified.image = ordinary;
            check(menu.imageNotifications == 1, "unchanged model and visibility do not notify again");
            [menu removeItem:reclassified];

            NSMenuItem *plain = item(@"Document", @"copy:", ordinary, NO);
            check(policy(plain, NO, NO, NO, NO) == nil, "new SDK non-symbol has no implicit exemption");
            check(policy(plain, YES, YES, NO, NO) == ordinary, "pre-2025 SDK retains assigned images");
            check(policy(plain, NO, NO, YES, NO) == ordinary, "non-symbol always-visible configuration is honored");
            check(policy(plain, NO, NO, NO, YES) == ordinary, "Apple bundle non-symbol default is honored");
            check(policy(copy, YES, YES, YES, YES) == nil, "SDK and non-symbol defaults cannot rescue an action image");
            NSMenuItem *symbol = item(@"Custom", @"copy:", printer, NO);
            check(policy(symbol, NO, NO, YES, YES) == nil, "non-symbol preferences cannot rescue an unrelated symbol");
            symbol.title = @"";
            check(policy(symbol, NO, YES, NO, NO) == printer, "pre-2026 SDK keeps image-only items");
            check(policy(symbol, NO, NO, NO, NO) == nil, "new SDK image-only item still needs explicit visibility");
            symbol.attributedTitle = [[NSAttributedString alloc] initWithString:@"Attributed"];
            check(policy(symbol, NO, YES, NO, NO) == nil, "attributed title prevents the old image-only exemption");

            NSError *error;
            plain.preferredImageVisibility = 2;
            NSData *data = [NSKeyedArchiver archivedDataWithRootObject:plain requiringSecureCoding:NO error:&error];
            NSKeyedUnarchiver *unarchiver = data ? [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:&error] : nil;
            unarchiver.requiresSecureCoding = NO;
            NSMenuItem *decoded = [unarchiver decodeObjectForKey:NSKeyedArchiveRootObjectKey];
            [unarchiver finishDecoding];
            check(decoded != nil && decoded.preferredImageVisibility == 2, "keyed archive round-trips explicit visibility");
            decoded.preferredImageVisibility = 0;
            check(policy(decoded, NO, NO, NO, NO) != nil, "decoded model image retains coder provenance");
            NSMenuItem *decodedCopy = [decoded copy];
            check(policy(decodedCopy, NO, NO, NO, NO) != nil, "copy preserves coder provenance");
            decoded.image = ordinary;
            check(policy(decoded, NO, NO, NO, NO) == nil, "assigning image clears coder provenance");
            copy.image = printer;
            check(!copy._hasActionImage && copy.image == printer, "public setter reclassifies without clearing image");

            void (*install)(void) = dlsym(RTLD_DEFAULT, "gg_menu_icons_install");
            if (install) install();
            check(print._applicableImage == printer, "repeated installation is idempotent");
        }
        check(NSApp == nil, "tests never initialize NSApplication or open windows");
        printf("MENU ICONS: %d checks, %d failures\n", checks, failures);
        return failures ? 1 : 0;
    }
}
