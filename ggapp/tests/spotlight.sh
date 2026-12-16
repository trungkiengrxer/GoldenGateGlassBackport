#!/bin/zsh
# Permanent unit, runtime-hook, fail-closed contract, and host-Spotlight ABI tests for GGSpotlight.dylib (Option 2).
# Run after ggapp/build.sh. Uses temp prefs/logs (never touches global defaults or live Spotlight).
set -u
here=${0:A:h}; ggapp=${here:h}; bdir=${GG_BUILD:-$ggapp/build}; dylib=$bdir/GGSpotlight.dylib
t=$(mktemp -d /tmp/gg-spotlight.XXXXXX); trap 'rm -rf "$t"' EXIT
fail=0
ok() { print "OK  $1"; }
bad() { print "FAIL $1 (got: ${2:-})"; fail=1; }

# 1. Pure Swift unit tests (two-platter metrics, padded alignment, dragOffset continuity, dock machine, wire codec, contracts)
cp "$here/spotlight.swift" "$t/main.swift"
if swiftc -target x86_64-apple-macos26.0 -O -framework AppKit -framework QuartzCore -framework Foundation \
    "$ggapp/Sources/Spring.swift" "${ggapp:h}/island/Sources/SpotlightWire.swift" "${ggapp:h}/island/Sources/SpotlightCampoHost.swift" \
    "$ggapp/Spotlight/SpotlightCampo.swift" "$t/main.swift" -o "$t/spotlight-units" 2>"$t/unit.err"; then
    "$t/spotlight-units" || fail=1
else
    bad "compile spotlight unit tests" "$(cat "$t/unit.err")"
fi

# 2. Runtime host tests against built GGSpotlight.dylib
if [[ ! -f "$dylib" ]]; then
    bad "GGSpotlight.dylib exists" "missing $dylib"
    exit 1
fi

if ! clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -Wall \
    -framework AppKit -framework QuartzCore -framework Foundation \
    "$here/spotlight-host.m" -o "$t/spotlight-host" 2>"$t/host.err"; then
    bad "compile spotlight-host" "$(cat "$t/host.err")"
    exit 1
fi

prefs=$t/prefs.plist

# 2a. Normal active run (Option 2: Dark Aqua pre-invoke, zero legacy chrome, zero layer.transform, two-platter 8 pt split)
out=$(env GG_PREFS=$prefs GG_HOME=$t/h1 GG_SPOTLIGHT_TEST_HOST=1 SPOTLIGHT_SOLARIUM_HOST=1 "$t/spotlight-host" "$dylib" 2>/dev/null)
[[ "$out" == *"FLOATING_FIXTURE_ISOLATED:1"* ]] \
    && ok "runtime host: floating fixtures explicitly disable docking" || bad "floating fixture isolation" "$out"
[[ "$out" == *"STATE:installed"* && "$out" == *"INVOKED:1"* && "$out" == *"DISMISSED:1"* && "$out" == *"LEVEL_AFTER_DISMISS:23"* ]] \
    && ok "runtime host: installs hooks, forwards completions, restores level 23 on dismiss" || bad "runtime host active" "$out"
[[ "$out" == *"CONST_WIDTH:520.0"* && "$out" == *"CONST_SEP:8.0"* && "$out" == *"CONST_COLLAPSED:86.0"* ]] \
    && ok "runtime host: SearchConstants returns 27.3 Campo width (520), gap (8), collapsed height (86)" || bad "runtime host constants" "$out"
[[ "$out" == *"PRE_INVOKE_DARK:1"* && "$out" == *"DARK_AQUA:1"* && "$out" == *"LEGACY_CHROME_ABSENT:1"* && "$out" == *"IDENTITY_TRANSFORM:1"* ]] \
    && ok "runtime host: pre-arms Dark Aqua before show, omits legacy chrome, keeps identity layer.transform" || bad "runtime host pre-invoke & regression" "$out"
[[ "$out" == *"OUTER_ADAPTIVE:0"* && "$out" == *"COLLAPSED_OUTER_RADIUS:43.0"* && "$out" == *"COLLAPSED_OUTER_HIDDEN:0"* ]] \
    && ok "runtime host: collapsed bar uses native NSGlassView with adaptiveAppearance=0 and 43 pt radius" || bad "runtime host collapsed glass" "$out"
[[ "$out" == *"EXPANDED_OUTER_HIDDEN:1"* && "$out" == *"SPLIT_ACTIVE:1"* && "$out" == *"SPLIT_NOT_ON_PADDED_ROOT:1"* && "$out" == *"SPLIT_GAP:8.0"* && "$out" == *"SPLIT_TOP_RADIUS:43.0"* && "$out" == *"SPLIT_RES_RADIUS:28.0"* && "$out" == *"SPLIT_IDENTITY_TRANSFORM:1"* ]] \
    && ok "runtime host: expanded mode splits into two native glass platters with exact 8 pt gap inside unpadded container" || bad "runtime host two-platter split" "$out"
[[ "$out" == *"SOLARIUM_BACKDROP_HIDDEN:1"* && "$out" == *"SOLARIUM_COLLAPSED_TOP:1"* && "$out" == *"SOLARIUM_SPLIT:1"* && "$out" == *"SOLARIUM_FLIPPED_GAP:8.0"* && "$out" == *"SOLARIUM_GRADIENT_ACTIVE:1"* && "$out" == *"SOLARIUM_GRADIENT_EXACT_BOUNDS:1"* && "$out" == *"SOLARIUM_FLOATING_GRAD_CALIBRATED:1"* && "$out" == *"SOLARIUM_SPECULAR_ABOVE_GRAD:1"* && "$out" == *"SOLARIUM_SHADOWS_OK:1"* && "$out" == *"SOLARIUM_SHADOW_DETACHED:1"* && "$out" == *"SOLARIUM_SENSOR_BLEND_PRESENT:1"* && "$out" == *"SOLARIUM_SEP_HIDDEN:1"* && "$out" == *"MAXSIZE_CLAMP_PROTECTED:1"* && "$out" == *"SUI_EXP_DISABLED:1"* && "$out" == *"PANEL_SHADOW_OFF:1"* ]] \
    && ok "runtime host: Solarium path keeps panel shadow off, attaches unclipped child GGSpotlightShadowWindow (+/-64 pt, radius 18, cleaned on orderOut), fills exact Relab-calibrated floating glassGradient, places specular rim above glassGradient/navBar, hides sensorCap/sensorBlend when floating, disables debounced collapse jump, protects maxSize>=86, and splits by 8 pt" || bad "runtime host Solarium path" "$out"
[[ "$out" == *"BROWSE_ROW_INSIDE_GLASS:1"* ]] && ok "runtime host: Browse content stays inside glass after native relayout" || bad "Browse row layout" "$out"
if [[ "$out" == *"DOCK_CLOSE_NO_RESIGN_KEY_T0:"* ]]; then
    [[ "$out" == *"PINCH_WAIT:1"* && "$out" == *"PINCH_COMMIT:1"* && "$out" == *"PINCH_CANCEL:1"* ]] && ok "runtime host: Apps pinch respects takeover, isolates shadows and cancels without a second close" || bad "Apps pinch" "$out"
    [[ "$out" == *"BROWSE_WAIT_ALPHA:1"* ]] && ok "runtime host: native Apps alpha changes respect pending takeover only on the owning panel" || bad "Apps takeover alpha" "$out"
    [[ "$out" == *"NESTED_INVOKE_OWNER:1"* ]] && ok "runtime host: nested native invoke retains ownership" || bad "nested native invoke ownership" "$out"
    [[ "$out" == *"DOCK_CLOSE_NO_RESIGN_KEY_T0:1"* && "$out" == *"DOCK_CLOSE_RESULTS_ANIM_T0:1"* && "$out" == *"DOCK_CLOSE_DEFERRED_T0:1"* && "$out" == *"DOCK_CLOSE_HANDOFF_ORDER:1"* && "$out" == *"DOCK_CLOSE_SIBLING_NO_STEAL:1"* && "$out" == *"DOCK_CLOSE_REINVOKE_CANCELLED:1"* && "$out" == *"FLOAT_OPEN_NO_WHITE_FLASH:1"* && "$out" == *"FLOAT_CLOSE_NO_WHITE_GHOST:1"* ]] \
        && ok "runtime host: docked close resists hidden sibling transferOriginFrom hijack, skips frame-0 resignKey, animates results card/shadow out in parallel, sends .dismissed before next-frame deferred invoke, cancels on mid-close re-invoke; floating open/close suppress native WindowAnimationCoordinator and hide NSGlassEffectView on dismiss frame 0" || bad "runtime host docked/floating close" "$out"
fi
grep -q 'feature spotlightCampo=on (checks passed)' "$t/h1/Library/Logs/GoldenGate/ggapp.log" 2>/dev/null \
    && ok "runtime host: logs feature spotlightCampo=on" || bad "runtime host feature log" "$(cat "$t/h1/Library/Logs/GoldenGate/ggapp.log" 2>/dev/null)"

# 2b. Fail-closed on mismatched contract
out=$(env GG_PREFS=$prefs GG_HOME=$t/h2 GG_SPOTLIGHT_TEST_HOST=1 SPOTLIGHT_BREAK_CONTRACT=1 "$t/spotlight-host" "$dylib" 2>/dev/null)
[[ "$out" == *"STATE:inactive:contracts"* && "$out" == *"SPLIT_ACTIVE:0"* && "$out" == *"CONST_WIDTH:640.0"* ]] \
    && ok "runtime host: mismatched selector encoding fails closed cleanly" || bad "fail-closed contract" "$out"
grep -q 'feature spotlightCampo=off (' "$t/h2/Library/Logs/GoldenGate/ggapp.log" 2>/dev/null \
    && ok "runtime host: logs feature spotlightCampo=off on contract mismatch" || bad "fail-closed log" "$(cat "$t/h2/Library/Logs/GoldenGate/ggapp.log" 2>/dev/null)"

# Exercise the real executable-path gate with a synthetic host missing the Swift coordinator.
fixture=$t/Spotlight.app/Contents/MacOS/Spotlight
mkdir -p ${fixture:h}
cp "$t/spotlight-host" "$fixture"
out=$(env GG_PREFS=$prefs GG_HOME=$t/no-coordinator SPOTLIGHT_MISSING_COORDINATOR=1 "$fixture" "$dylib" 2>/dev/null)
[[ "$out" == *"STATE:inactive:swift-contracts"* && "$out" == *"CONST_WIDTH:640.0"* ]] \
    && ok "runtime host: missing coordinator keeps native Spotlight constants" || bad "missing coordinator" "$out"

# 2c. Disabled via GGApp.spotlightCampo = NO
defaults write "$prefs" GGApp.spotlightCampo -bool NO
out=$(env GG_PREFS=$prefs GG_HOME=$t/h3 GG_SPOTLIGHT_TEST_HOST=1 "$t/spotlight-host" "$dylib" 2>/dev/null)
[[ "$out" == *"STATE:disabled"* && "$out" == *"SPLIT_ACTIVE:0"* && "$out" == *"CONST_WIDTH:640.0"* ]] \
    && ok "runtime host: GGApp.spotlightCampo=NO disables cleanly" || bad "disabled setting" "$out"
defaults delete "$prefs" GGApp.spotlightCampo

# 2d. Non-Spotlight host refuses activation
out=$(env GG_PREFS=$prefs GG_HOME=$t/h4 "$t/spotlight-host" "$dylib" 2>/dev/null)
[[ "$out" == *"STATE:inactive:host"* && "$out" == *"SPLIT_ACTIVE:0"* ]] \
    && ok "runtime host: non-Spotlight process stays inactive" || bad "non-spotlight host" "$out"

# 2e. GGLegibility Campo slider isolation (Campo platters stay immune to NSGlassTintAmount=0/1; default Spotlight untouched)
if [[ -f "$bdir/GGLegibility.dylib" ]]; then
    cat > "$t/campo-slider.m" << 'EOF'
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdio.h>
#import "Recipe27.h"

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Class caFilter = NSClassFromString(@"CAFilter");
        if (!caFilter) { printf("NO_CAFILTER\n"); return 0; }
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 520, 430)
                                                    styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered defer:NO];
        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 430)];
        root.wantsLayer = YES;
        win.contentView = root;

        Class bdCls = NSClassFromString(@"CABackdropLayer") ?: [CALayer class];
        NSView *topView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 90)];
        topView.identifier = @"GGSpotlightTopPlatter";
        topView.wantsLayer = YES;
        [root addSubview:topView];
        CALayer *topBd = [bdCls new];
        topBd.bounds = CGRectMake(0, 0, 480, 90);
        if ([topBd respondsToSelector:NSSelectorFromString(@"setScale:")]) [topBd setValue:@0.25 forKey:@"scale"];
        [topView.layer addSublayer:topBd];

        NSView *resView = [[NSView alloc] initWithFrame:NSMakeRect(0, 98, 480, 300)];
        resView.identifier = @"GGSpotlightResultsPlatter";
        resView.wantsLayer = YES;
        [root addSubview:resView];
        CALayer *resBd = [bdCls new];
        resBd.bounds = CGRectMake(0, 0, 480, 300);
        [resView.layer addSublayer:resBd];

        NSView *defView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 56)];
        defView.wantsLayer = YES;
        [root addSubview:defView];
        CALayer *defBd = [bdCls new];
        defBd.bounds = CGRectMake(0, 0, 640, 56);
        [defView.layer addSublayer:defBd];

        printf("KIND_TOP:%d KIND_RES:%d KIND_DEF:%d\n",
               gg_recipe_campo_kind(topBd), gg_recipe_campo_kind(resBd), gg_recipe_campo_kind(defBd));

        id fTop = [caFilter performSelector:NSSelectorFromString(@"filterWithType:") withObject:@"glassBackground"];
        id fRes = [caFilter performSelector:NSSelectorFromString(@"filterWithType:") withObject:@"glassBackground"];
        id fDef = [caFilter performSelector:NSSelectorFromString(@"filterWithType:") withObject:@"glassBackground"];
        [fDef setValue:@0.2 forKey:@"inputFaceColorMatrixBlack"];
        [fDef setValue:@0.6 forKey:@"inputFaceColorMatrixWhite"];
        [fDef setValue:@1.0 forKey:@"inputFaceColorMatrixSaturation"];
        CGColorRef blk = CGColorCreateGenericRGB(0, 0, 0, 0.4);
        [fDef setValue:(__bridge id)blk forKey:@"inputFaceColorMatrixFillColor"];
        CGColorRelease(blk);
        bool okTop = gg_recipe_apply(fTop, topBd, 0.0f);
        bool okRes = gg_recipe_apply(fRes, resBd, 0.0f);
        bool okDef = gg_recipe_apply(fDef, defBd, 0.0f);

        int r1=0, r2=0, r3=0; bool i1=0, d1=0, i2=0, d2=0, i3=0, d3=0; int32_t fl1=0, fl2=0, fl3=0; float a1=-1, a2=-1, a3=-1;
        gg_recipe_decode([[fTop valueForKey:@"inputClampPreserveHue"] intValue], &r1, &i1, &d1, &fl1, &a1);
        gg_recipe_decode([[fRes valueForKey:@"inputClampPreserveHue"] intValue], &r2, &i2, &d2, &fl2, &a2);
        gg_recipe_decode([[fDef valueForKey:@"inputClampPreserveHue"] intValue], &r3, &i3, &d3, &fl3, &a3);

        double topSat = [[fTop valueForKey:@"inputFaceColorMatrixSaturation"] doubleValue];
        double topBlur = [[fTop valueForKey:@"inputBlurRadius"] doubleValue];
        double topRefract = [[fTop valueForKey:@"inputRefractionOpacity"] doubleValue];
        double topInner = [[fTop valueForKey:@"inputInnerRefractionAmount"] doubleValue];
        double topOuter = [[fTop valueForKey:@"inputOuterRefractionAmount"] doubleValue];
        double topBleed = [[fTop valueForKey:@"inputBleedOpacity"] doubleValue];
        double topRD0 = [[fTop valueForKey:@"inputRefractionDistance0"] doubleValue];
        double topScale = [[topBd valueForKey:@"scale"] doubleValue];
        double topMargin = [topBd respondsToSelector:NSSelectorFromString(@"marginWidth")] ? [[topBd valueForKey:@"marginWidth"] doubleValue] : 0.0;
        // Verify hBackdropSetBounds and NSWindowDidResignKeyNotification skip redundant recode on applied campo==1 top pill.
        topBd.filters = @[fTop];
        [fTop setValue:@1.23 forKey:@"inputFaceColorMatrixSaturation"];
        topBd.bounds = CGRectMake(0, 0, 240, 56);
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:win];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
        int topSkipRecode = (fabs([[fTop valueForKey:@"inputFaceColorMatrixSaturation"] doubleValue] - 1.23) < 0.001) ? 1 : 0;
        double resOuter = [[fRes valueForKey:@"inputOuterRefractionAmount"] doubleValue];
        double resRefract = [[fRes valueForKey:@"inputRefractionOpacity"] doubleValue];
        printf("TOP_OK:%d TOP_R:%d TOP_A:%.2f TOP_DARK:%d TOP_SAT:%.1f TOP_BLUR:%.1f TOP_IN:%.1f TOP_OUT:%.1f TOP_REF:%.1f TOP_BLEED:%.1f TOP_RD0:%.1f TOP_SCALE:%.2f TOP_MW:%.1f TOP_SKIP_RECODE:%d\n",
               okTop, r1, a1, d1, topSat, topBlur, topInner, topOuter, topRefract, topBleed, topRD0, topScale, topMargin, topSkipRecode);
        printf("RES_OK:%d RES_R:%d RES_A:%.2f RES_DARK:%d RES_OUT_POS:%d RES_REF:%.1f\n", okRes, r2, a2, d2, resOuter > 15.0 ? 1 : 0, resRefract);
        printf("DEF_OK:%d DEF_A:%.2f\n", okDef, a3);
    }
    return 0;
}
EOF
    if clang -arch x86_64 -mmacosx-version-min=26.0 -fobjc-arc -framework AppKit -framework QuartzCore -framework Foundation \
        -I "$ggapp/Legibility" "$bdir/GGLegibility.dylib" "$t/campo-slider.m" -o "$t/campo-slider" 2>"$t/slider.err"; then
        sout=$(env GG_ABI_FAKE=2 GG_PREFS=$prefs DYLD_LIBRARY_PATH="$bdir" "$t/campo-slider" 2>/dev/null)
        [[ "$sout" == *"KIND_TOP:1 KIND_RES:2 KIND_DEF:0"* && "$sout" == *"TOP_OK:1 TOP_R:1 TOP_A:0.50 TOP_DARK:1 TOP_SAT:1.2 TOP_BLUR:2.0 TOP_IN:-60.0 TOP_OUT:44.8 TOP_REF:1.0 TOP_BLEED:0.0 TOP_RD0:-2.0 TOP_SCALE:1.00 TOP_MW:44.8 TOP_SKIP_RECODE:1"* && "$sout" == *"RES_OK:1 RES_R:0 RES_A:0.50 RES_DARK:1 RES_OUT_POS:1 RES_REF:0.6"* && "$sout" == *"DEF_OK:1 DEF_A:0.00"* ]] \
            && ok "GGLegibility: Campo top uses GG_R_CLEAR + exact 27.3 CampoGlass (in=-60, out=44.8, ref=1.0, rd0=-2, scale=1.0, marginWidth=44.8), skips redundant bounds/resignKey recode, results keeps Dark Regular refraction, default follows slider" \
            || bad "GGLegibility Campo slider isolation" "$sout"
    else
        bad "compile campo-slider test" "$(cat "$t/slider.err")"
    fi
fi

# 3. Verify real host /System/Library/CoreServices/Spotlight.app x86_64 binary still matches our exact contracts
if [[ -f /System/Library/CoreServices/Spotlight.app/Contents/MacOS/Spotlight ]]; then
    meta=$(otool -oV -arch x86_64 /System/Library/CoreServices/Spotlight.app/Contents/MacOS/Spotlight 2>/dev/null)
    if print -r -- "$meta" | grep -q "SPSpotlightPanel" \
        && print -r -- "$meta" | grep -q "_TtC17SpotlightAppMacOS20MainWindowController" \
        && print -r -- "$meta" | grep -q "_TtC17SpotlightAppMacOS15SearchConstants" \
        && print -r -- "$meta" | grep -q "unpaddedFrameWithFrame:" \
        && print -r -- "$meta" | grep -q "paddedFrameWithFrame:" \
        && print -r -- "$meta" | grep -q "setDragOffset:" \
        && print -r -- "$meta" | grep -q "setShouldCenter:" \
        && print -r -- "$meta" | grep -q "standardWindowWidth" \
        && print -r -- "$meta" | grep -q "separatorHeight" \
        && print -r -- "$meta" | grep -q "defaultPositionOriginForWindowSize:screen:" \
        && print -r -- "$meta" | grep -q "constrainFrameRect:toScreen:" \
        && print -r -- "$meta" | grep -q "toggleSpotlightForScreen:" \
        && print -r -- "$meta" | grep -q "invokeSpotlightWithResetPosition:reason:animated:completion:" \
        && print -r -- "$meta" | grep -q "dismissSpotlightWithAnimated:completion:"; then
        ok "host Spotlight.app x86_64 binary matches all Option 2 contract classes and selectors"
    else
        bad "host Spotlight.app x86_64 binary contract check" "missing expected symbols"
    fi
fi

[[ $fail == 0 ]] && print "TOTAL: all passed" || print "TOTAL: some failed"
exit $fail
