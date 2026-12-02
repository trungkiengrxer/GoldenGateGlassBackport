// Window-free A02 transaction regression: the executable owns a real search-field override.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>

@interface GGSearchBoundsFixture : NSSearchField @end
@implementation GGSearchBoundsFixture
- (NSRect)searchTextBounds { return NSMakeRect(1, 2, 3, 4); }
- (NSRect)searchButtonBounds { return NSMakeRect(5, 6, 7, 8); }
- (NSRect)cancelButtonBounds { return NSMakeRect(9, 10, 11, 12); }
@end

int main(void) {
    Method own = class_getInstanceMethod(GGSearchBoundsFixture.class, @selector(searchTextBounds));
    Method base = class_getInstanceMethod(NSSearchField.class, @selector(searchTextBounds));
    printf("SEARCHOVERRIDE:%s\n", method_getImplementation(own) == method_getImplementation(base) ? "base" : "own");
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        if (!strstr(_dyld_get_image_name(i), "/DesignLibrary.framework/")) continue;
        unsigned long size;
        uint8_t *text = getsegmentdata((const struct mach_header_64 *)_dyld_get_image_header(i), "__TEXT", &size);
        if (text && size > 0x84678) printf("A02:%02x\n", text[0x84678]);
    }
    return 0;
}
