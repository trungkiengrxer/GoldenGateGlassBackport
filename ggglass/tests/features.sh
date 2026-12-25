#!/bin/zsh
# Maintained no-window feature contract checks. Build host/GGGlass first.
set -eu
here=${0:A:h}; build=${GG_BUILD:-${here:h}/build}
root=$(mktemp -d /tmp/gg-glass-features.XXXXXX)
trap '[[ $fail -eq 0 ]] && rm -rf "$root"' EXIT
fail=0
runhost() {
    rm -f "$root/boots.plist" "$root/ggglass.log" "$root/settings.plist" "$root/disable"
    defaults write "$root/settings" coordinatedGlass -bool true
    env GG_ROOT="$root" GG_STATE="$root" GG_SOURCE="${here:h:h}/glass-harness/shaders/glass26_replica.metal" \
        GG_ABI_NAME="com.goldengate.glass.features.$$" DYLD_INSERT_LIBRARIES="$build/GGGlass.dylib" \
        "$@" "$build/host" >"$root/output" 2>&1
}
checklog() {
    if grep -Fq "$2" "$root/ggglass.log"; then print "OK  $1"
    else print "FAIL $1: missing $2"; fail=1; fi
}
runhost GG_FAKE_BUILD=25A100
if grep -q '^unknownfixed=nil$' "$root/output"; then print 'OK  unknown fixed prefix keeps Apple lookup'
else print 'FAIL unknown fixed prefix was replaced'; fail=1; fi
if grep -q 'sdf=gg27_glass_background_sdf_lpf pipeline=ok' "$root/output"; then
    print 'OK  build string does not disable matching contracts'
else print 'FAIL build string disabled matching contracts'; fail=1; fi
for feature in coordinatedGlass constantAccessors glassShaders highlightSuppression; do
    checklog "$feature status" "feature $feature=on (checks passed)"
    count=$(grep -c "feature $feature=" "$root/ggglass.log")
    if [[ $count == 1 ]]; then print "OK  $feature status emitted once"
    else print "FAIL $feature emitted $count status rows"; fail=1; fi
done
if grep '] feature ' "$root/ggglass.log" | grep -Ev '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} \+0000 \[[0-9]+\] feature [A-Za-z]+=(on|off) \([^)]+\)$'; then
    print 'FAIL feature row date/PID/reason contract'; fail=1
else print 'OK  feature row UTC date/PID/reason contract'; fi
# Successful shader status must follow the first request, never constructor activation.
runhost GG_TRACE=1
request=$(grep -n 'requested glass_' "$root/ggglass.log" | head -1 | cut -d: -f1)
validated=$(grep -n 'feature glassShaders=on (checks passed)' "$root/ggglass.log" | head -1 | cut -d: -f1)
if [[ -n "$request" && -n "$validated" && $validated -gt $request ]]; then
    print 'OK  shader status follows lazy reflection'
else print 'FAIL shader status precedes lazy reflection or is absent'; fail=1; fi
if [[ -f "$build/fault.dylib" ]]; then
    for faultcase in missing_anchor unknown_uuid wrong_bytes const_missing_class const_missing_sel const_bad_enc glass_abi fixed_abi fixed_member fixed_nested_member fixed_extra_binding lph_cpf_variant_member lpf_cpf_variant_member; do
        if [[ $faultcase == wrong_bytes ]]; then runhost GG_MIG_EXPECT_CGX=deadbeef
        else runhost GG_FAULT="$faultcase" DYLD_INSERT_LIBRARIES="$build/fault.dylib:$build/GGGlass.dylib"; fi
        glass=on; highlight=on; accessors=on; coordinated=on
        case $faultcase in
            missing_anchor|unknown_uuid|wrong_bytes) coordinated=off ;;
            const_*) accessors=off; highlight=off ;;
            glass_abi) glass=off ;;
            fixed_abi|fixed_member|fixed_nested_member|fixed_extra_binding|*_variant_member) highlight=off ;;
        esac
        checklog "$faultcase glass isolation" "feature glassShaders=$glass ("
        checklog "$faultcase highlight isolation" "feature highlightSuppression=$highlight ("
        checklog "$faultcase accessor isolation" "feature constantAccessors=$accessors ("
        checklog "$faultcase coordinated isolation" "feature coordinatedGlass=$coordinated ("
        if [[ $faultcase == *_variant_member ]]; then
            variant=${faultcase%_variant_member}
            if grep -q "source-fingerprint-fault=fixed_frag_$variant" "$root/output" &&
                grep -q 'feature highlightSuppression=off (NVMTL highlight input fingerprint mismatch)' "$root/ggglass.log"; then
                print "OK  $faultcase rejected the exact NVMTL variant input"
            elif grep -q "variant-reflection-fault=fixed_frag_$variant" "$root/output" &&
                grep -q 'feature highlightSuppression=off (fixed FragmentShaderConfig members ABI)' "$root/ggglass.log"; then
                print "OK  $faultcase reached exact member reflection"
            else print "FAIL $faultcase variant ABI was not checked"; fail=1; fi
        fi
        if [[ $glass == off ]]; then
            grep -q 'sdf=glass_background_sdf_lpf pipeline=ok' "$root/output" || { print "FAIL $faultcase Apple glass fallback"; fail=1; }
        fi
        if [[ $highlight == off ]]; then
            grep -q 'kf=fixed_frag_lph_cph' "$root/output" || { print "FAIL $faultcase Apple highlight fallback"; fail=1; }
            if grep -q 'skip 26.6 highlight draw' "$root/ggglass.log"; then print "FAIL $faultcase still skips generic draw"; fail=1; fi
        fi
        if [[ $coordinated == off && $faultcase != wrong_bytes ]]; then
            if grep -q 'fault-mig-cell=unchanged' "$root/output"; then print "OK  $faultcase leaves MIG cell unchanged"
            else print "FAIL $faultcase changed MIG cell"; fail=1; fi
        fi
    done
else print 'FAIL missing maintained fault.dylib'; fail=1; fi
runhost GG_HOST_FIXED_FIRST=1
checklog 'fixed-first independent glass' 'feature glassShaders=on (checks passed)'
checklog 'fixed-first independent highlight' 'feature highlightSuppression=on (checks passed)'
runhost GG_HOST_NO_REQUEST=1 GG_FAULT_DEVICE_MARKER="$root/device" DYLD_INSERT_LIBRARIES="$build/fault.dylib:$build/GGGlass.dylib"
if [[ ! -f "$root/device" ]] && ! grep -q 'feature glassShaders=on\|feature highlightSuppression=on' "$root/ggglass.log"; then
    print 'OK  load creates no Metal device and claims no shader success'
else print 'FAIL eager Metal device or shader success at load'; fail=1; fi
for mode in disabled kill preactivation; do
    rm -f "$root/boots.plist" "$root/settings.plist" "$root/ggglass.log" "$root/disable"
    case $mode in
        disabled) defaults write "$root/settings" enabled -bool false ;;
        kill) touch "$root/disable" ;;
        preactivation) mkdir "$root/boots.plist" ;;
    esac
    env GG_ROOT="$root" GG_STATE="$root" GG_HOST_NO_REQUEST=1 DYLD_INSERT_LIBRARIES="$build/GGGlass.dylib" "$build/host" >/dev/null 2>&1
    if grep -q '] feature ' "$root/ggglass.log"; then print "FAIL $mode emitted feature rows"; fail=1
    else print "OK  $mode omits feature rows"; fi
    [[ $mode != preactivation ]] || rmdir "$root/boots.plist"
done
print "Feature test log: $root/ggglass.log (temporary)"
exit $fail
