#import <Foundation/Foundation.h>
#import "../Sources/GGGlass/EncoderHooks.h"

@interface Base : NSObject
- (NSInteger)draw:(NSInteger)value;
- (NSInteger)bind:(NSInteger)value;
@end
@implementation Base
- (NSInteger)draw:(NSInteger)value { return value + 1; }
- (NSInteger)bind:(NSInteger)value { return value + 2; }
@end
@interface Encoder : Base @end
@implementation Encoder @end
@interface Child : Encoder @end
@implementation Child @end
@interface Other : Base @end
@implementation Other
- (NSInteger)draw:(NSInteger)value { return value + 3; }
@end

static NSInteger forward(id self, SEL sel, NSInteger value) {
    IMP orig = ggEncoderOriginal(self, sel);
    assert(orig && orig != (IMP)forward);
    return 100 + ((NSInteger (*)(id, SEL, NSInteger))orig)(self, sel, value);
}

int main(void) {
    @autoreleasepool {
        SEL draw = @selector(draw:);
        IMP inherited = class_getMethodImplementation(Encoder.class, draw);
        IMP other = class_getMethodImplementation(Other.class, draw);
        assert(ggHookClass(Encoder.class, draw, (IMP)forward));
        assert(!ggHookClass(Encoder.class, draw, (IMP)forward));
        assert(!ggHookClass(Child.class, draw, (IMP)forward));
        assert(ggHookClass(Encoder.class, @selector(bind:), (IMP)forward));
        assert(ggHookClass(Other.class, draw, (IMP)forward));
        assert(ggEncoderOriginal([Child new], draw) == inherited);
        assert(ggEncoderOriginal([Other new], draw) == other);
        assert([[Base new] draw:7] == 8);
        assert([[Child new] draw:7] == 108);
        assert([[Encoder new] bind:7] == 109);
        assert([[Other new] draw:7] == 110);
        puts("OK  encoder IMP dispatch: inherited, duplicate, subclass, selector and class isolation");
    }
}
