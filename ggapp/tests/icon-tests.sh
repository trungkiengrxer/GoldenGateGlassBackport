#!/bin/zsh
# Tests GGIcon.dylib, Stage 1 iconservicesagent routing, live shader swap, icon pack redirect/fallback, and extractor CLI.
set -eu
here=${0:A:h}
repo=${here:h:h}
bdir=${GG_BUILD:-${here:h}/build}
loader=$bdir/GGAppLoader.dylib
[[ -f $loader && -f $bdir/GGIcon.dylib ]] || { print "FAIL missing GGAppLoader.dylib or GGIcon.dylib (run ggapp/build.sh)"; exit 1; }

t=$(mktemp -d /tmp/gg-icon.XXXXXX)
trap 'rm -rf "$t"' EXIT
fail=0
ok() { print "OK  $1"; }
bad() { print "FAIL $1 (got: $2)"; fail=1; }

agent="$t/CoreServices/iconservicesagent"
mkdir -p "${agent:h}"
clang -arch x86_64 -fobjc-arc -O2 -Wall -framework Foundation -framework CoreGraphics \
    -F/System/Library/PrivateFrameworks -framework IconServices -o "$agent" "$here/icon-host.m"
codesign -f -s - "$agent" 2>/dev/null || true

run_agent() {
    local prefs=$1 home=$2; shift 2
    env GG_PREFS="$prefs" GG_HOME="$home" DYLD_INSERT_LIBRARIES="$loader" "$@" "$agent" 2>/dev/null
}

# 1. Stage 1 routes iconservicesagent -> GGIcon.dylib ONLY (no GGApp, no GGLegibility).
prefs="$t/prefs.plist"
defaults write "$prefs" GGApp.disable -bool NO
defaults write "$prefs" GGApp.iconGlassStyle -bool YES
defaults write "$prefs" GGApp.iconPack27 -bool YES
out=$(run_agent "$prefs" "$t/h1" GG_ICON_PACK_DIR="$t/no-pack")
[[ "$out" == *"ICON_STATE:active"* && "$out" == *"HAS_GGAPP:no"* && "$out" == *"HAS_LEG:no"* ]] \
    && ok "Stage 1 routes iconservicesagent to GGIcon only" || bad "Stage 1 routing" "$out"
log1="$t/h1/Library/Logs/GoldenGate/ggapp.log"
grep -q 'feature iconGlassStyle=on (checks passed)' "$log1" \
    && ok "iconGlassStyle reports on" || bad "iconGlassStyle log" "$(cat "$log1" 2>/dev/null)"
grep -q 'feature iconPack27=off (icon pack not installed)' "$log1" \
    && ok "missing icon pack reports off cleanly" || bad "missing pack log" "$(cat "$log1" 2>/dev/null)"

# 2. Global kill switch.
defaults write "$prefs" GGApp.disable -bool YES
out=$(run_agent "$prefs" "$t/h2")
[[ "$out" == *"ICON_STATE:inactive:disabled"* ]] && ok "GGApp.disable turns GGIcon off" || bad "GGApp.disable" "$out"

# 3. Both icon toggles off.
defaults write "$prefs" GGApp.disable -bool NO
defaults write "$prefs" GGApp.iconGlassStyle -bool NO
defaults write "$prefs" GGApp.iconPack27 -bool NO
out=$(run_agent "$prefs" "$t/h3")
[[ "$out" == *"ICON_STATE:inactive:disabled"* ]] && ok "both icon toggles off disables GGIcon" || bad "both off" "$out"
log3="$t/h3/Library/Logs/GoldenGate/ggapp.log"
grep -q 'feature iconGlassStyle=off (disabled in settings)' "$log3" && grep -q 'feature iconPack27=off (disabled in settings)' "$log3" \
    && ok "disabled icon toggles log reasons" || bad "disabled log" "$(cat "$log3" 2>/dev/null)"

# 4. Crash guard (3 launches tripped).
mkdir -p "$t/h4/Library/Logs/GoldenGate/guard"
printf 3 > "$t/h4/Library/Logs/GoldenGate/guard/iconservicesagent.legibility-boots"
defaults write "$prefs" GGApp.iconGlassStyle -bool YES
defaults write "$prefs" GGApp.iconPack27 -bool YES
out=$(run_agent "$prefs" "$t/h4" GG_ICON_PACK_DIR="$t/no-pack")
[[ "$out" == *"ICON_STATE:inactive:guard"* ]] && ok "3 failed boots trips iconservicesagent guard" || bad "guard" "$out"

# 5. Live cache salt isolation.
out=$(run_agent "$prefs" "$t/h5" GG_ICON_PACK_DIR="$t/no-pack" ICON_SALT_TEST=1)
[[ "$out" == *"SALT::ggicon27:g1:p0:none"* ]] && ok "cacheSaltString appends ggicon27 state" || bad "cacheSaltString" "$out"

# 6. Live IconRendering shader swap (glassHighlight + simplifiedShapeAwareGradientMask) via ggicon27.metallib.
defaults write "$prefs" GGApp.iconGlassStyle -bool NO
defaults write "$prefs" GGApp.iconPack27 -bool NO
out_off=$(run_agent "$prefs" "$t/h6a" ICON_RENDER_DUMP="$t/px26.bin")
defaults write "$prefs" GGApp.iconGlassStyle -bool YES
out_on=$(run_agent "$prefs" "$t/h6b" ICON_RENDER_DUMP="$t/px27.bin")
if [[ "$out_off" == *"RENDER:256x256:"* && "$out_on" == *"RENDER:256x256:"* ]]; then
    diff_out=$(python3 -c '
import sys
a = open(sys.argv[1], "rb").read()
b = open(sys.argv[2], "rb").read()
nz = sum(1 for i in range(3, len(b), 4) if b[i] > 0)
dp = sum(1 for i in range(0, len(a), 4) if a[i:i+4] != b[i:i+4])
mx = max((abs(x - y) for x, y in zip(a, b)), default=0)
print(f"{nz}:{dp}:{mx}")
' "$t/px26.bin" "$t/px27.bin")
    nz=${diff_out%%:*}; rest=${diff_out#*:}; dp=${rest%%:*}; mx=${rest#*:}
    [[ $nz -gt 10000 && $dp -gt 0 ]] \
        && ok "live IconRendering shader swap changes pixels (nz=$nz diff=$dp max=$mx)" \
        || bad "shader swap pixel diff" "$diff_out"
else
    bad "live render output" "off=$out_off on=$out_on"
fi

# 7. Icon pack extraction + redirect + imageNameMap + fallback test.
dmg27="${GG_APPLE_BIN:-$repo/apple-bin}/macos27.3-26C5047e/141-95570-035.dmg"
pack="$t/pack27"
if [[ -f "$dmg27" ]]; then
    python3 "$repo/tools/extract-macos27-icons.py" --source "$dmg27" --output "$pack" \
        --only "/System/Library/CoreServices/Finder.app" \
        --only "/System/Applications/Notes.app" \
        --only "/System/Applications/System Settings.app" \
        --only "/System/Library/CoreServices/CoreTypes.bundle" >/dev/null
    ok "extract-macos27-icons.py extracted 4 bundles from 27.3 DMG"
else
    # CI fallback: synthetic fixture pack reusing host catalogs with SystemSettings -> Finder mapping probe.
    mkdir -p "$pack/cars"
    cp /System/Library/CoreServices/Finder.app/Contents/Resources/Assets.car "$pack/cars/finder.car"
    cp /System/Applications/Notes.app/Contents/Resources/Assets.car "$pack/cars/notes.car"
    cp /System/Applications/System\ Settings.app/Contents/Resources/Assets.car "$pack/cars/settings.car"
    cp /System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/Assets.car "$pack/cars/coretypes.car"
    python3 -c '
import plistlib, sys
manifest = {
    "version": 1,
    "sourceVersion": "synthetic-ci",
    "packHash": "deadbeef12345678",
    "entryCount": 4,
    "entries": {
        "/System/Library/CoreServices/Finder.app/Contents/Resources/Assets.car": {"car": "cars/finder.car"},
        "/System/Applications/Notes.app/Contents/Resources/Assets.car": {"car": "cars/notes.car"},
        "/System/Applications/System Settings.app/Contents/Resources/Assets.car": {
            "car": "cars/settings.car",
            "imageNameMap": {"SystemSettings": "SystemSettings"},
        },
        "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/Assets.car": {"car": "cars/coretypes.car"},
    },
}
plistlib.dump(manifest, open(sys.argv[1], "wb"), sort_keys=True)
' "$pack/manifest.plist"
    ok "synthetic icon pack created (no 27.3 DMG present)"
fi

defaults write "$prefs" GGApp.iconGlassStyle -bool YES
defaults write "$prefs" GGApp.iconPack27 -bool YES
out_redir=$(run_agent "$prefs" "$t/h7" GG_ICON_PACK_DIR="$pack" ICON_REDIRECT_TEST=1)
log7="$t/h7/Library/Logs/GoldenGate/ggapp.log"
grep -q 'feature iconPack27=on (checks passed)' "$log7" \
    && ok "iconPack27 reports on with valid manifest" || bad "iconPack27 log" "$(cat "$log7" 2>/dev/null)"
[[ "$out_redir" == *"REDIR:finder:OK:Finder:"* && "$out_redir" == *"REDIR:notes:OK:AppIcon:"* && "$out_redir" == *"REDIR:settings:OK:"* && "$out_redir" == *"REDIR:coretypes_fallback:OK:AliasBadge:"* ]] \
    && ok "ISAssetCatalogResource redirects Finder/Notes/Settings and keeps CoreTypes AliasBadge" \
    || bad "redirect output" "$out_redir"
if [[ -f "$dmg27" ]]; then
    [[ "$out_redir" == *"REDIR:settings:OK:Settings:"* ]] \
        && ok "System Settings imageNameMap remaps SystemSettings -> Settings" \
        || bad "System Settings remap" "$out_redir"
fi

# 8. Check no-fallback-crash when redirected .car lacks requested imageName.
python3 -c '
import plistlib, sys
p = sys.argv[1]
m = plistlib.load(open(p, "rb"))
m["entries"]["/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/Assets.car"]["car"] = "cars/notes.car"
plistlib.dump(m, open(p, "wb"), sort_keys=True)
' "$pack/manifest.plist"
out_fb=$(run_agent "$prefs" "$t/h8" GG_ICON_PACK_DIR="$pack" ICON_REDIRECT_TEST=1)
[[ "$out_fb" == *"REDIR:coretypes_fallback:OK:AliasBadge:"* ]] \
    && ok "redirected catalog missing imageName falls back to original 26.x catalog" \
    || bad "fallback test" "$out_fb"

# 9. Auto-discovery of bundled ggapp/Resources/Icons27 when GG_ICON_PACK_DIR is unset.
if [[ -f "$repo/ggapp/Resources/Icons27/manifest.plist" ]]; then
    out_auto=$(env -u GG_ICON_PACK_DIR GG_PREFS="$prefs" GG_HOME="$t/h9" DYLD_INSERT_LIBRARIES="$loader" ICON_REDIRECT_TEST=1 "$agent" 2>/dev/null)
    log9="$t/h9/Library/Logs/GoldenGate/ggapp.log"
    grep -q 'feature iconPack27=on (checks passed)' "$log9" && [[ "$out_auto" == *"REDIR:finder:OK:Finder:"* && "$out_auto" == *"REDIR:settings:OK:Settings:"* ]] \
        && ok "auto-discovers bundled Resources/Icons27 when GG_ICON_PACK_DIR is unset" \
        || bad "bundled Icons27 auto-discovery" "$out_auto | $(cat "$log9" 2>/dev/null)"
fi

[[ $fail -eq 0 ]] && print "TOTAL: all icon tests passed" || print "TOTAL: some icon tests failed"
exit $fail
