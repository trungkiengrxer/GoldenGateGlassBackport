#!/bin/zsh
# Permanent regression test for DesignLibrary MacGlassButton.glass GOT trampolines:
#   - enabled .glass, .glassProminent, and .glass(.clear) buttons get interactive(true)
#   - disabled .glass / .glassProminent / .glass(.clear) buttons stay interactive(false)
#   - non-MacGlassButton callers (simulating MacEngineeringSearchField / UniversalTextField) stay non-interactive
#   - fail-closed on disabled setting or missing _Glass symbols (0 GOT slots patched)
#   - offline verification across all retained 26.x DesignLibrary images
set -eu
here=${0:A:h}; b=${GG_BUILD:-${here:h}/build}; root=${here:h:h}
[ -f "$b/GGApp.dylib" ] || { print "FAIL missing $b/GGApp.dylib (run ggapp/build.sh first)"; exit 1; }
[ -d "$b/fake/SwiftUICore.swiftmodule" ] || { print "FAIL missing $b/fake/SwiftUICore.swiftmodule (run ggapp/build.sh first)"; exit 1; }

t=$(mktemp -d /tmp/gg-flex-glass-button.XXXXXX)
trap 'rm -rf "$t"' EXIT

mkdir -p "$t/FlexBtn.app/Contents/MacOS"
swiftc -target x86_64-apple-macos26.0 -O -I "$b/fake" -framework AppKit -framework SwiftUI \
    "$here/flex_glass_button.swift" -o "$t/FlexBtn.app/Contents/MacOS/flex-btn"
clang -arch x86_64 -dynamiclib -fobjc-arc -x objective-c -framework Foundation \
    -o "$t/fault.dylib" "$here/fail_interpose.c"
print '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.goldengate.tests.flexglassbutton</string><key>CFBundleExecutable</key><string>flex-btn</string></dict></plist>' > "$t/FlexBtn.app/Contents/Info.plist"
codesign -f -s - "$t/FlexBtn.app" 2>/dev/null

run_case() {
    local label=$1 mode=$2 prefs=$3 libs=$4; shift 4
    local home="$t/$label" out="$t/$label.out"
    local log="$home/Library/Logs/GoldenGate/ggapp.log"
    env GG_PREFS="$prefs" GG_HOME="$home" GG_TRACE=1 "$@" DYLD_INSERT_LIBRARIES="$libs" \
        "$t/FlexBtn.app/Contents/MacOS/flex-btn" "$mode" > "$out" 2>&1 || { cat "$out"; [[ -f "$log" ]] && cat "$log"; exit 1; }
    cat "$out"
}

print '<plist version="1.0"><dict/></plist>' > "$t/prefs-on.plist"
print '<plist version="1.0"><dict/></plist>' > "$t/prefs-off.plist"
defaults write "$t/prefs-off.plist" GGApp.flexGlassButton -bool NO

# 1. GOT slot inspection + non-MacGlassButton caller leak regression (MacEngineeringSearchField / UniversalTextField).
run_case non-button-callers non-button-callers "$t/prefs-on.plist" "$b/GGApp.dylib"
grep -q 'feature flexGlassButton=on (checks passed)' "$t/non-button-callers/Library/Logs/GoldenGate/ggapp.log"

# 2. Live SwiftUI MacGlassButton: enabled .glass, .glassProminent, .glass(.clear).
run_case enabled-regular enabled-regular "$t/prefs-on.plist" "$b/GGApp.dylib"
grep -q 'TRACE resolve .*supportsFlexInteraction' "$t/enabled-regular.out"

run_case enabled-prominent enabled-prominent "$t/prefs-on.plist" "$b/GGApp.dylib"
grep -q 'TRACE resolve .*supportsFlexInteraction' "$t/enabled-prominent.out"

run_case enabled-clear enabled-clear "$t/prefs-on.plist" "$b/GGApp.dylib"
grep -q 'TRACE resolve .*clear.*supportsFlexInteraction' "$t/enabled-clear.out"

# 3. Live SwiftUI MacGlassButton: disabled .glass, .glassProminent, .glass(.clear) must NOT bounce.
run_case disabled-all disabled-all "$t/prefs-on.plist" "$b/GGApp.dylib"
if grep -q 'TRACE resolve .*supportsFlexInteraction' "$t/disabled-all.out"; then
    print "FAIL disabled glass buttons leaked supportsFlexInteraction"
    cat "$t/disabled-all.out"
    exit 1
fi
print "OK  disabled .glass / .glassProminent / .glass(.clear) buttons have no supportsFlexInteraction"

# 4. Non-button SwiftUI glass + TextField stay non-interactive.
run_case non-button-ui non-button-ui "$t/prefs-on.plist" "$b/GGApp.dylib"

# 5. Disabled setting and missing-symbol fail-closed checks (both GOT slots remain untouched).
run_case setting-off got-off "$t/prefs-off.plist" "$b/GGApp.dylib"
grep -q 'feature flexGlassButton=off (disabled in settings)' "$t/setting-off/Library/Logs/GoldenGate/ggapp.log"
run_case setting-off-ui off-regular "$t/prefs-off.plist" "$b/GGApp.dylib"

for sym in '$s7SwiftUI6_GlassV5clearACvgZ' '$s7SwiftUI6_GlassV7regularACvgZ' '$s7SwiftUI6_GlassV11interactiveyACSbF'; do
    lbl="fault-${sym//[^a-zA-Z0-9]/_}"
    run_case "$lbl" got-off "$t/prefs-on.plist" "$t/fault.dylib:$b/GGApp.dylib" GG_FAIL_SYMBOL="$sym"
    grep -q 'feature flexGlassButton=off (' "$t/$lbl/Library/Logs/GoldenGate/ggapp.log"
    grep -q 'feature flex=on (checks passed)' "$t/$lbl/Library/Logs/GoldenGate/ggapp.log"
done

# 6. Offline verification across all retained 26.x DesignLibrary binaries.
assets=${GG_APPLE_BIN:-$root/apple-bin}
if [[ ! -d "$assets" ]]; then
    print "SKIP offline DesignLibrary check (apple-bin not present)"
else
    python3 - "$assets" <<'PY'
import glob, os, struct, sys

assets = sys.argv[1]
paths = []
for d in sorted(glob.glob(os.path.join(assets, "macos26.*", "dyld-extract", "DesignLibrary"))):
    p = os.path.join(d, "DesignLibrary") if os.path.isdir(d) else d
    if os.path.isfile(p):
        paths.append(p)

if not paths:
    print("SKIP offline DesignLibrary check (no macos26.* DesignLibrary images found)")
    sys.exit(0)

sig_variant = bytes.fromhex("49634738410fb644050085c0741083f8017516488b45c8")
sig_state = bytes.fromhex("4863433041807c0500010f95c0")
reg_mov = bytes.fromhex("488b45c8")

def parse_macho(path):
    data = open(path, "rb").read()
    magic, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IIIIIIII", data, 0)
    assert magic == 0xfeedfacf, f"bad Mach-O magic {hex(magic)}"
    off = 32
    sections = {}
    segs = []
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == 0x19:
            vmaddr, vmsize, fileoff, filesize, _, _, nsects, _ = struct.unpack_from("<QQQQIIII", data, off + 24)
            segs.append((vmaddr, vmsize, fileoff))
            soff = off + 72
            for _ in range(nsects):
                sect = data[soff:soff+16].split(b"\0", 1)[0].decode()
                seg = data[soff+16:soff+32].split(b"\0", 1)[0].decode()
                addr, size, foff = struct.unpack_from("<QQI", data, soff + 32)
                sections[(seg, sect)] = (addr, size, foff)
                soff += 80
        off += cmdsize
    def v2f(va):
        for a, sz, fo in segs:
            if a <= va < a + sz:
                return fo + (va - a)
        return None
    return data, sections, v2f

def read_cstr(data, foff):
    end = data.find(b"\0", foff)
    return data[foff:end].decode("utf-8", errors="replace")

def find_all(buf, needle):
    hits = []
    i = 0
    while True:
        i = buf.find(needle, i)
        if i < 0:
            break
        hits.append(i)
        i += 1
    return hits

for p in paths:
    build = os.path.relpath(p, assets).split(os.sep)[0]
    data, secs, v2f = parse_macho(p)

    # Validate __swift5_types + __swift5_fieldmd for MacGlassButton and InteractionState.
    ty_addr, ty_size, ty_foff = secs[("__TEXT", "__swift5_types")]
    btn_hits = 0
    state_hits = 0
    for pos in range(0, ty_size, 4):
        rel = struct.unpack_from("<i", data, ty_foff + pos)[0]
        d_va = ty_addr + pos + rel
        d_f = v2f(d_va)
        if d_f is None:
            continue
        flags, _, name_rel, _, fields_rel = struct.unpack_from("<Iiiii", data, d_f)
        kind = flags & 0x1f
        if kind not in (17, 18) or fields_rel == 0:
            continue
        name = read_cstr(data, v2f(d_va + 8 + name_rel))
        if kind == 17 and name == "MacGlassButton":
            num_fields, off_vec = struct.unpack_from("<II", data, d_f + 20)
            fd_va = d_va + 16 + fields_rel
            fd_f = v2f(fd_va)
            _, _, _, rec_size, fd_n = struct.unpack_from("<iiHHI", data, fd_f)
            assert num_fields == fd_n
            fnames = []
            for i in range(fd_n):
                rva = fd_va + 16 + i * rec_size
                rf = fd_f + 16 + i * rec_size
                _, _, fn_rel = struct.unpack_from("<iii", data, rf)
                fnames.append(read_cstr(data, v2f(rva + 8 + fn_rel)))
            assert off_vec * 8 + fnames.index("interactionState") * 4 == 0x30
            assert off_vec * 8 + fnames.index("variant") * 4 == 0x38
            btn_hits += 1
        elif kind == 18 and name == "InteractionState":
            fd_va = d_va + 16 + fields_rel
            fd_f = v2f(fd_va)
            _, _, _, rec_size, fd_n = struct.unpack_from("<iiHHI", data, fd_f)
            assert fd_n >= 2
            rva = fd_va + 16 + rec_size
            rf = fd_f + 16 + rec_size
            _, _, fn_rel = struct.unpack_from("<iii", data, rf)
            assert read_cstr(data, v2f(rva + 8 + fn_rel)) == "disabled"
            state_hits += 1
    assert btn_hits == 1 and state_hits == 1, f"{build}: btn={btn_hits} state={state_hits}"

    # Validate __text signatures and call -> __stubs -> GOT chain.
    t_addr, t_size, t_foff = secs[("__TEXT", "__text")]
    st_addr, st_size, st_foff = secs[("__TEXT", "__stubs")]
    text = data[t_foff:t_foff + t_size]
    v_hits = find_all(text, sig_variant)
    s_hits = find_all(text, sig_state)
    assert len(v_hits) == 1 and len(s_hits) == 1, f"{build}: v={len(v_hits)} s={len(s_hits)}"
    v_off = v_hits[0]
    v_va = t_addr + v_off
    tail = text[v_off:v_off + 0x27]
    assert len(tail) == 0x27
    assert tail[0x17] == 0xe8 and tail[0x1c] == 0xeb and tail[0x1e:0x22] == reg_mov and tail[0x22] == 0xe8

    clear_ret = v_va + 0x1c
    clear_stub = clear_ret + struct.unpack_from("<i", tail, 0x18)[0]
    assert st_addr <= clear_stub <= st_addr + st_size - 6
    s1 = data[st_foff + (clear_stub - st_addr):st_foff + (clear_stub - st_addr) + 6]
    assert s1[:2] == b"\xff\x25"
    clear_got = clear_stub + 6 + struct.unpack_from("<i", s1, 2)[0]

    reg_ret = v_va + 0x27
    reg_stub = reg_ret + struct.unpack_from("<i", tail, 0x23)[0]
    assert st_addr <= reg_stub <= st_addr + st_size - 6
    s2 = data[st_foff + (reg_stub - st_addr):st_foff + (reg_stub - st_addr) + 6]
    assert s2[:2] == b"\xff\x25"
    reg_got = reg_stub + 6 + struct.unpack_from("<i", s2, 2)[0]
    assert clear_got != reg_got

    print(f"OK  {build:22s} clear_ret=+0x1c({hex(clear_ret)})->got={hex(clear_got)} reg_ret=+0x27({hex(reg_ret)})->got={hex(reg_got)} meta=+0x30/+0x38")

print(f"OK  {len(paths)}/{len(paths)} retained DesignLibrary builds validated")
PY
fi

print "TOTAL: all passed"
