#!/bin/zsh
set -u
here=${0:A:h}; check=${here:h}/pkg/check.sh
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export GG_PRODUCT_VERSION=26.6 GG_ARCH=x86_64 CSRUTIL=$tmp/csrutil NVRAM=$tmp/nvram
export SIP_STATUS='System Integrity Protection status: disabled.'
export BOOT_ARGS='amfi_get_out_of_my_way=1'
cat > "$CSRUTIL" <<'SH'
#!/bin/zsh
[[ $1 == status ]] || exit 1
print -r -- "$SIP_STATUS"
SH
cat > "$NVRAM" <<'SH'
#!/bin/zsh
[[ $1 == boot-args ]] || exit 1
printf 'boot-args\t%s\n' "$BOOT_ARGS"
SH
chmod +x "$CSRUTIL" "$NVRAM" || exit 1
fail=0
report() {
    local actual=$1; shift
    if [[ $actual == $1 ]]; then
        print "OK  $2"
    else
        print "FAIL $2 (exit code $actual, expected $1)"
        fail=1
    fi
}
expect() {
    /bin/zsh "$check"
    report $? "$1" "$2"
}
expectPlist() {
    env -u GG_PRODUCT_VERSION GG_SYSTEM_VERSION_PLIST="$1" /bin/zsh "$check"
    report $? "$2" "$3"
}
expect 0 'machine meets every requirement'
GG_PRODUCT_VERSION=26.4 expect 1 'version below 26.5'
GG_PRODUCT_VERSION=26.4 GG_ARCH=arm64 expect 1 'version checked before architecture'
GG_ARCH=arm64 expect 2 'not Intel'
SIP_STATUS='System Integrity Protection status: enabled.' expect 3 'SIP enabled'
custom=$'System Integrity Protection status: unknown (Custom Configuration).\n\nConfiguration:'
SIP_STATUS="$custom"$'\n\tFilesystem Protections: enabled' expect 3 'custom SIP still protects the filesystem'
SIP_STATUS="$custom" expect 3 'filesystem protection state unknown'
SIP_STATUS="$custom"$'\n\tFilesystem Protections: disabled' expect 0 'custom SIP with filesystem protection off'
BOOT_ARGS='-v' expect 4 'AMFI flag missing'
BOOT_ARGS='not_amfi_get_out_of_my_way=1 amfi_get_out_of_my_way=0x10' expect 4 'does not accept a wrong AMFI prefix or value'
BOOT_ARGS='-igfxblt igfxonln=1 -noDC9 shikigva=80 unfairgva=7 revpatch=sbvmm ipc_control_port_options=0 -amfipassbeta brcmfx-country=#a -btlfxboardid -btlfxallowanyaddr -btlfxchipsetdetection io80211.awdl=1 igfxrpsc=1 gfxrst=4 amfi_get_out_of_my_way=0x1 amfi=0x80 vm_compressor=2' expect 0 'boot-args sample from the target machine'

for version in 26.5 26.5.1 26.5.2 26.6 26.6.1 26.6.2 26.7 26.7.1 26.7.2 26.7.3 26.7.4 26.7.5 26.8 26.10 26.10.1; do
    GG_PRODUCT_VERSION=$version expect 0 "accepts ProductVersion $version"
done
for version in 26.4.9 26.0 25.9 27.0 27.1 27.3 '' abc 26. 26.5. 26.05 26.5a 26.5.1.2 $'26.5\n27.0'; do
    GG_PRODUCT_VERSION=$version expect 1 "rejects invalid or unsupported ProductVersion ${(qqq)version}"
done
GG_OSVERSION=unknown expect 0 'unknown build does not override a supported ProductVersion'
/usr/bin/plutil -create xml1 "$tmp/version.plist"
/usr/bin/plutil -insert ProductVersion -string 26.10.1 "$tmp/version.plist"
expectPlist "$tmp/version.plist" 0 'reads supported version from SystemVersion.plist'
expectPlist "$tmp/missing.plist" 1 'missing SystemVersion.plist fails closed'
print -r -- 'not a plist' > "$tmp/corrupt.plist"
expectPlist "$tmp/corrupt.plist" 1 'corrupt SystemVersion.plist fails closed'
/usr/bin/plutil -remove ProductVersion "$tmp/version.plist"
expectPlist "$tmp/version.plist" 1 'missing ProductVersion fails closed'

# Acquisition identity: docs/multi-build/acq-uuids.tsv groups these retained builds.
# ProductVersion/build identity comes from each retained OTA plist, never a runtime build gate.
assets=${GG_APPLE_BIN:-${here:h:h}/apple-bin}
if [[ ! -d $assets ]]; then
    print 'SKIP offline SystemVersion.plist check (apple-bin not present)'
else
    builds=("$assets"/macos26.*-*(N/))
    for dir in $builds; do
        [[ $dir != *-supplemental ]] || continue
        build=${dir##*-}
        version=${${dir:t}#macos}; version=${version%-*}
        plists=("$dir"/bin/*__MacOS/System/Library/CoreServices/SystemVersion.plist(N))
        if [[ ${#plists} == 0 && $build == 25G72 ]]; then
            reference=/System/Library/CoreServices/SystemVersion.plist
            if [[ $(/usr/bin/plutil -extract ProductBuildVersion raw -o - "$reference") == $build ]]; then
                plists=("$reference")
            fi
        fi
        if [[ ${#plists} != 1 ]]; then
            print "FAIL offline $build: no unique matching SystemVersion.plist (reference host may not match)"
            fail=1
            continue
        fi
        actualVersion=$(/usr/bin/plutil -extract ProductVersion raw -o - "$plists[1]" 2>/dev/null)
        actualBuild=$(/usr/bin/plutil -extract ProductBuildVersion raw -o - "$plists[1]" 2>/dev/null)
        if [[ $actualVersion != $version || $actualBuild != $build ]]; then
            print "FAIL offline $build: plist identity $actualVersion/$actualBuild does not match $version/$build"
            fail=1
            continue
        fi
        expectPlist "$plists[1]" 0 "offline $build ($version) eligibility"
    done
fi
exit $fail
