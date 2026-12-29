#!/usr/bin/env python3
"""Maintained offline multi-build ABI verification for GGSpotlight.dylib.

Verifies every Spotlight.app Mach-O contract (ObjC classes/encodings, WindowAnimationCoordinator
classSize, ivar offsets, all 8 required + 1 optional Swift vtable slot targets/prologues,
GOT imports) and dyld-cache framework contracts (AppKit, QuartzCore, SkyLight, CoreGraphics,
libswiftCore) across all retained macOS 26.x Intel builds without loading Apple code.
Prints SKIP and exits 0 when apple-bin/ is absent (CI-safe).
"""
import os
import plistlib
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from offline_check import Image

REQUIRED_SPOTLIGHT_OBJC = [
    ("SPSpotlightPanel", False, "configureAppearanceAndBehavior", "v16@0:8"),
    ("SPSpotlightPanel", False, "setFrame:display:", "v52@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16c48"),
    ("SPSpotlightPanel", False, "defaultPositionOriginForWindowSize:screen:", "{CGPoint=dd}40@0:8{CGSize=dd}16@32"),
    ("SPSpotlightPanel", False, "constrainFrameRect:toScreen:", "{CGRect={CGPoint=dd}{CGSize=dd}}56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48"),
    ("SPSpotlightPanel", False, "unpaddedFrameWithFrame:", "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"),
    ("SPSpotlightPanel", False, "paddedFrameWithFrame:", "{CGRect={CGPoint=dd}{CGSize=dd}}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"),
    ("SPSpotlightPanel", False, "setDragOffset:", "v32@0:8{CGPoint=dd}16"),
    ("SPSpotlightPanel", False, "setShouldCenter:", "v20@0:8c16"),
    ("SPSpotlightPanel", False, "mouseDown:", "v24@0:8@16"),
    ("SPSpotlightPanel", False, "mouseDragged:", "v24@0:8@16"),
    ("SPSpotlightPanel", False, "mouseUp:", "v24@0:8@16"),
    ("_TtC17SpotlightAppMacOS20MainWindowController", False, "invokeSpotlightWithResetPosition:reason:animated:completion:", "v40@0:8c16Q20c28@?32"),
    ("_TtC17SpotlightAppMacOS20MainWindowController", False, "dismissSpotlightWithAnimated:completion:", "v28@0:8c16@?20"),
    ("_TtC17SpotlightAppMacOS20MainWindowController", False, "spotlightPanel", "@16@0:8"),
    ("_TtC17SpotlightAppMacOS15SearchConstants", True, "heightCollapsed", "d16@0:8"),
    ("_TtC17SpotlightAppMacOS15SearchConstants", True, "windowCornerRadius", "d16@0:8"),
    ("_TtC17SpotlightAppMacOS15SearchConstants", True, "standardWindowWidth", "d16@0:8"),
    ("_TtC17SpotlightAppMacOS15SearchConstants", True, "separatorHeight", "d16@0:8"),
]

OPTIONAL_SPOTLIGHT_OBJC = [
    ("SPSpotlightPanel", False, "windowPadding", "{NSDirectionalEdgeInsets=dddd}16@0:8"),
    ("SPSpotlightPanel", False, "setWindowPadding:", "v48@0:8{NSDirectionalEdgeInsets=dddd}16"),
    ("SPSpotlightPanel", False, "allowedPaddingForProposedPadding:", "{NSDirectionalEdgeInsets=dddd}48@0:8{NSDirectionalEdgeInsets=dddd}16"),
    ("SPSpotlightPanel", False, "setIsInvokingWithGesture:", "v20@0:8c16"),
    ("SPSpotlightPanel", False, "isInvokingWithGesture", "c16@0:8"),
    ("SPSpotlightPanel", False, "setDragging:", "v20@0:8c16"),
    ("_TtC17SpotlightAppMacOS15SearchConstants", True, "windowPadding", "{NSDirectionalEdgeInsets=dddd}16@0:8"),
    ("_TtC17SpotlightAppMacOS20MainWindowController", False, "didInvalidateContentWithMinimumSize:preferredSize:maximumSize:useStoredSizeIfNeeded:usePreferredSize:animated:", "v76@0:8{CGSize=dd}16{CGSize=dd}32{CGSize=dd}48c64c68c72"),
    ("_TtC17SpotlightAppMacOS20SearchViewController", False, "resultsViewController:preferredContentSizeDidChange:animated:", "v44@0:8@16{CGSize=dd}24c40"),
    ("SPAppDelegate", False, "toggleSpotlightForScreen:", "v24@0:8@16"),
    ("SPAppDelegate", False, "deactivate", "v16@0:8"),
    ("SPAppDelegate", False, "dismissSpotlightWithReason:animated:completion:", "v36@0:8q16c24@?28"),
    ("SPAppDelegate", False, "prepareForScreen:", "v24@0:8@16"),
]

INHERITED_NSWINDOW_OBJC = {
    "-[NSWindow setFrame:display:animate:]": "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16c48c52",
    "-[NSWindow setFrameOrigin:]": "v32@0:8{CGPoint=dd}16",
    "-[NSWindow setMinSize:]": "v32@0:8{CGSize=dd}16",
    "-[NSWindow setMaxSize:]": "v32@0:8{CGSize=dd}16",
    "-[NSWindow setLevel:]": "v24@0:8q16",
    "-[NSWindow setAlphaValue:]": "v24@0:8d16",
    "-[NSWindow orderOut:]": "v24@0:8@16",
    "-[NSWindow close]": "v16@0:8",
}

CURSOR_INDICATOR_OBJC = {
    "-[NSTextInsertionIndicator color]": "@16@0:8",
    "-[NSTextInsertionIndicator setColor:]": "v24@0:8@16",
    "-[NSTextInsertionIndicator updateIndicatorFrame]": "v16@0:8",
    "-[NSTextInsertionIndicator updateLayer]": "v16@0:8",
    "-[NSTextInsertionIndicator viewDidMoveToWindow]": "v16@0:8",
    "-[NSTextIndicatorOverlay observedClipView]": "@16@0:8",
}

REQUIRED_WAC_IVARS = {
    "_collapsedWindowHeight": 8,
    "_immediateWindowHeight": 16,
    "_animatedWindowHeight": 24,
    "_immediateWindowWidth": 32,
    "_animatedWindowWidth": 40,
    "_isSearchHorizontallyExpanded": 88,
    "_buttonStates": 112,
}


def find_dyld_image(build_dir, assets_root, name):
    roots = [build_dir]
    if build_dir.name == "macos26.6-25G72":
        roots.append(assets_root / "macos26.6-25G72-supplemental")
    for r in roots:
        for cand in (r / "dyld-extract" / name / name, r / "dyld-extract" / name):
            if cand.is_file():
                return cand
        matches = [p for p in (r / "dyld-extract").glob(f"**/{name}") if p.is_file()]
        if matches:
            return matches[0]
    raise AssertionError(f"missing dyld image {build_dir.name}/{name}")


def find_spotlight_binary(build_dir):
    matches = list((build_dir / "bin").glob("**/Spotlight.app/Contents/MacOS/Spotlight"))
    if matches:
        return matches[0]
    if build_dir.name == "macos26.6-25G72":
        sv = Path("/System/Library/CoreServices/SystemVersion.plist")
        if sv.is_file() and plistlib.loads(sv.read_bytes()).get("ProductBuildVersion") == "25G72":
            host = Path("/System/Library/CoreServices/Spotlight.app/Contents/MacOS/Spotlight")
            if host.is_file():
                return host
    raise AssertionError(f"missing Spotlight executable for {build_dir.name}")


def verify_wac_vtable(img, wac_addr, slot_overrides=None):
    """Mirror gg_spotlight_validate_wac_vtable() in SpotlightEntry.m directly against Mach-O bytes."""
    text_s, text_sz = img.sections["__text"]
    text_e = text_s + text_sz
    data_s, data_sz = img.sections["__data"]
    data_e = data_s + data_sz
    class_size = struct.unpack("<I", img.read(wac_addr + 0x38, 4))[0]
    if class_size < 0x310:
        return "classSize too small", False

    def read_slot(off):
        if slot_overrides and off in slot_overrides:
            return slot_overrides[off]
        return img.pointer(wac_addr + off)

    req_offs = (0x0f8, 0x128, 0x158, 0x188, 0x1b8, 0x248, 0x2e8, 0x300)
    fns = [read_slot(off) for off in req_offs]
    for fn in fns:
        if not (text_s <= fn < text_e):
            return "vtable slot outside Spotlight __text", False
    if len(set(fns)) != len(fns):
        return "duplicate vtable slot", False

    shared_helper = None
    for fn, exp_ivar in zip(fns[:5], (8, 16, 24, 32, 40)):
        if fn + 24 > text_e:
            return "vtable double thunk mismatch", False
        p = img.read(fn, 24)
        if p[:7] != b"\x55\x48\x89\xe5\x48\x8d\x3d" or p[11:14] != b"\x48\x8d\x35" or p[18:20] != b"\x5d\xe9":
            return "vtable double thunk mismatch", False
        rel_rsi, = struct.unpack_from("<i", p, 14)
        rel_jmp, = struct.unpack_from("<i", p, 20)
        ivar_cell = fn + 18 + rel_rsi
        if not (data_s <= ivar_cell and ivar_cell + 8 <= data_e):
            return "vtable double thunk mismatch", False
        if struct.unpack("<q", img.read(ivar_cell, 8))[0] != exp_ivar:
            return "vtable double thunk mismatch", False
        helper = fn + 24 + rel_jmp
        if shared_helper is None:
            if not (text_s <= helper and helper + 96 <= text_e):
                return "vtable double thunk mismatch", False
            hp = img.read(helper, 96)
            if (hp[:4] != b"\x55\x48\x89\xe5"
                or b"\x48\x89\xf3" not in hp[:24]
                or b"\x48\x8b\x1b\x4a\x8d\x3c\x2b" not in hp[:80]
                or b"\xf2\x41\x0f\x10\x44\x1d\x00" not in hp):
                return "vtable double thunk mismatch", False
            shared_helper = helper
        elif shared_helper != helper:
            return "vtable double thunk mismatch", False

    def verify_inline(fn, exp_ivar, load_seq):
        if not (text_s <= fn and fn + 112 <= text_e):
            return False
        p = img.read(fn, 112)
        if p[:9] != b"\x55\x48\x89\xe5\x53\x48\x83\xec\x18":
            return False
        ivar_pos = None
        for i in range(9, 74):
            if p[i:i+3] == b"\x48\x8b\x1d" and p[i+7:i+11] == b"\x4a\x8d\x3c\x2b":
                rel, = struct.unpack_from("<i", p, i + 3)
                cell = fn + i + 7 + rel
                if not (data_s <= cell and cell + 8 <= data_e):
                    return False
                if struct.unpack("<q", img.read(cell, 8))[0] == exp_ivar:
                    ivar_pos = i + 11
                    break
        return ivar_pos is not None and load_seq in p[ivar_pos:]

    if not verify_inline(fns[5], 88, b"\x41\x0f\xb6\x44\x1d\x00"):
        return "vtable horizExpanded getter mismatch", False
    if not verify_inline(fns[6], 112, b"\x49\x8b\x5c\x1d\x00\x48\x89\xdf\xe8"):
        return "vtable buttonStates getter mismatch", False

    fn300 = fns[7]
    if not (text_s <= fn300 and fn300 + 10 <= text_e):
        return "vtable defaultButtonStates mismatch", False
    p300 = img.read(fn300, 10)
    if p300[:6] != b"\x55\x48\x89\xe5\x5d\xe9":
        return "vtable defaultButtonStates mismatch", False
    tgt300 = fn300 + 10 + struct.unpack_from("<i", p300, 6)[0]
    if not (text_s <= tgt300 and tgt300 + 4 <= text_e) or img.read(tgt300, 4) != b"\x55\x48\x89\xe5":
        return "vtable defaultButtonStates mismatch", False

    pad_fn = read_slot(0x1e8)
    pad_seq = (b"\xf2\x41\x0f\x10\x44\x1d\x00"
               b"\xf2\x41\x0f\x10\x4c\x1d\x08"
               b"\xf2\x41\x0f\x10\x54\x1d\x10"
               b"\xf2\x41\x0f\x10\x5c\x1d\x18")
    pad_ok = verify_inline(pad_fn, 48, pad_seq)
    return None, pad_ok


def main():
    repo = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2]
    assets = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(os.environ.get("GG_APPLE_BIN", str(repo / "apple-bin")))
    if not assets.is_dir():
        print("SKIP offline Spotlight checks (apple-bin not present)")
        return 0

    builds = sorted(p for p in assets.glob("macos26.*-*") if not p.name.endswith("-supplemental"))
    if not builds:
        print("FAIL apple-bin exists but no macos26.* build directories found")
        return 1

    total = 0
    failures = []
    for bdir in builds:
        bid = bdir.name.rsplit("-", 1)[1]
        try:
            sp_path = find_spotlight_binary(bdir)
            sp = Image(sp_path)

            # 1. ObjC classes & methods defined in Spotlight executable
            wanted = {c for c, _, _, _ in REQUIRED_SPOTLIGHT_OBJC + OPTIONAL_SPOTLIGHT_OBJC} | {"_TtC17SpotlightAppMacOS26WindowAnimationCoordinator"}
            cls_methods = {}
            wac_addr = None
            sec = sp.sections["__objc_classlist"]
            for a in range(sec[0], sec[0] + sec[1], 8):
                c = sp.pointer(a)
                ro = sp.pointer(c + 32) & ~7
                nm = sp.string(sp.pointer(ro + 24))
                if nm == "_TtC17SpotlightAppMacOS26WindowAnimationCoordinator":
                    wac_addr = c
                if nm in wanted:
                    inst = sp.method_list(sp.pointer(ro + 32))
                    meta = sp.pointer(c)
                    mro = sp.pointer(meta + 32) & ~7
                    clsm = sp.method_list(sp.pointer(mro + 32))
                    cls_methods[nm] = (inst, clsm)

            for cls, is_cls, sel, exp in REQUIRED_SPOTLIGHT_OBJC:
                got = cls_methods.get(cls, ({}, {}))[1 if is_cls else 0].get(sel)
                assert got == exp, f"{bid}: {cls} {'+' if is_cls else '-'}{sel} expected {exp}, got {got}"
                total += 1
            for cls, is_cls, sel, exp in OPTIONAL_SPOTLIGHT_OBJC:
                got = cls_methods.get(cls, ({}, {}))[1 if is_cls else 0].get(sel)
                assert got == exp, f"{bid}: optional {cls} {'+' if is_cls else '-'}{sel} expected {exp}, got {got}"
                total += 1

            # 2. WindowAnimationCoordinator ivars & classSize
            assert wac_addr is not None, f"{bid}: missing WindowAnimationCoordinator"
            ro = sp.pointer(wac_addr + 32) & ~7
            ivlist = sp.pointer(ro + 48)
            stride, cnt = struct.unpack("<II", sp.read(ivlist, 8))
            ivars = {}
            for i in range(cnt):
                e = ivlist + 8 + i * stride
                ivars[sp.string(sp.pointer(e + 8))] = struct.unpack("<I", sp.read(sp.pointer(e), 4))[0]
            for name, exp_off in REQUIRED_WAC_IVARS.items():
                assert ivars.get(name) == exp_off, f"{bid}: ivar {name} expected {exp_off}, got {ivars.get(name)}"
                total += 1
            assert ivars.get("_windowPadding") == 48, f"{bid}: optional ivar _windowPadding expected 48, got {ivars.get('_windowPadding')}"
            total += 1

            # 3. Hardened vtable verification (all 8 required + 1 optional) + negative shift/mutation checks
            err, pad_ok = verify_wac_vtable(sp, wac_addr)
            assert err is None and pad_ok, f"{bid}: WAC vtable failed: err={err} pad_ok={pad_ok}"
            total += 9
            # Negative: swapped +0x0f8/+0x128 must fail closed
            e_swap, _ = verify_wac_vtable(sp, wac_addr, {0x0f8: sp.pointer(wac_addr + 0x128), 0x128: sp.pointer(wac_addr + 0x0f8)})
            assert e_swap == "vtable double thunk mismatch", f"{bid}: swapped double slots accepted ({e_swap})"
            # Negative: shifted +0x248 pointing to +0x2e8 or +0x1e8 must fail closed
            e_h, _ = verify_wac_vtable(sp, wac_addr, {0x248: sp.pointer(wac_addr + 0x1e8)})
            assert e_h == "vtable horizExpanded getter mismatch", f"{bid}: shifted horizExpanded accepted ({e_h})"
            # Negative: corrupted +0x300 pointing to non-thunk getter must fail closed
            e_d, _ = verify_wac_vtable(sp, wac_addr, {0x300: sp.pointer(wac_addr + 0x1e8)})
            assert e_d == "vtable defaultButtonStates mismatch", f"{bid}: corrupted defaultButtonStates accepted ({e_d})"
            # Negative: shifted optional +0x1e8 degrades pad_ok cleanly without failing required checks
            e_p, p_ok = verify_wac_vtable(sp, wac_addr, {0x1e8: sp.pointer(wac_addr + 0x248)})
            assert e_p is None and not p_ok, f"{bid}: corrupted optional pad did not degrade cleanly ({e_p}, {p_ok})"
            total += 4

            # 4. Spotlight GOT imports for SpotlightUIShared ResultPlatterBehavior getters
            # Read undefined symbol names from symtab string table directly
            assert sp.symtab is not None, f"{bid}: missing symtab"
            _, _, stroff, strsize = sp.symtab
            strtab = sp.data[sp.slice + stroff:sp.slice + stroff + strsize]
            for need_sym in (
                b"_$s17SpotlightUIShared21ResultPlatterBehaviorV19standardWindowWidth12CoreGraphics7CGFloatVvgZ\x00",
                b"_$s17SpotlightUIShared21ResultPlatterBehaviorV5width12CoreGraphics7CGFloatVvg\x00",
            ):
                assert need_sym in strtab, f"{bid}: missing SpotlightUIShared import {need_sym}"
                total += 1

            # 5. Dyld-cache framework contracts (SkyLight, CoreGraphics, libswiftCore, AppKit, QuartzCore)
            sl = Image(find_dyld_image(bdir, assets, "SkyLight"))
            sl_exp = sl.exports()
            assert "_SLSMainConnectionID" in sl_exp and "_SLSSetWindowEventShape" in sl_exp, f"{bid}: missing SkyLight event-shape exports"
            cg = Image(find_dyld_image(bdir, assets, "CoreGraphics"))
            cg_exp = cg.exports()
            assert "_CGSNewRegionWithRectList" in cg_exp and "_CGSReleaseRegion" in cg_exp, f"{bid}: missing CoreGraphics region exports"
            sc = Image(find_dyld_image(bdir, assets, "libswiftCore.dylib"))
            sc_exp = sc.exports()
            assert all(s in sc_exp for s in ("__swiftEmptyArrayStorage", "_swift_bridgeObjectRetain", "_swift_bridgeObjectRelease")), f"{bid}: missing libswiftCore array symbols"
            ak = Image(find_dyld_image(bdir, assets, "AppKit"))
            ak_syms = ak.symbols()
            assert "_OBJC_CLASS_$_NSGlassEffectView" in ak_syms and "_OBJC_CLASS_$_NSGlassView" in ak_syms, f"{bid}: missing AppKit glass classes"
            nw_targets = {ak_syms[k]: k for k in INHERITED_NSWINDOW_OBJC}
            nw_types = ak.method_types(set(nw_targets))
            for addr, mname in nw_targets.items():
                assert nw_types.get(addr) == INHERITED_NSWINDOW_OBJC[mname], f"{bid}: {mname} encoding mismatch"
            assert "_OBJC_CLASS_$_NSTextInsertionIndicator" in ak_syms, f"{bid}: missing NSTextInsertionIndicator"
            ci_targets = {ak_syms[k]: k for k in CURSOR_INDICATOR_OBJC}
            ci_types = ak.method_types(set(ci_targets))
            for addr, mname in ci_targets.items():
                assert ci_types.get(addr) == CURSOR_INDICATOR_OBJC[mname], f"{bid}: {mname} encoding mismatch (got {ci_types.get(addr)})"
            qc = Image(find_dyld_image(bdir, assets, "QuartzCore"))
            qc_syms = qc.symbols()
            assert all(c in qc_syms for c in ("_OBJC_CLASS_$_CAFilter", "_OBJC_CLASS_$_CABackdropLayer", "_OBJC_CLASS_$_CASDFLayer")), f"{bid}: missing QuartzCore classes"
            qc_m = {qc_syms[k]: k for k in ("+[CAFilter filterWithType:]", "-[CAFilter name]", "-[CAFilter type]")}
            qc_t = qc.method_types(set(qc_m))
            assert qc_t.get(qc_syms["+[CAFilter filterWithType:]"]) == "@24@0:8@16"
            assert qc_t.get(qc_syms["-[CAFilter name]"]) == "@16@0:8"
            assert qc_t.get(qc_syms["-[CAFilter type]"]) == "@16@0:8"
            qc_exp = qc.exports()
            for fsym in ("_kCAFilterGaussianBlur", "_kCAFilterPlusL", "_kCAFilterPlusLIgnoreAlpha"):
                assert fsym in qc_exp, f"{bid}: missing QuartzCore filter export {fsym}"
            total += 32

            print(f"OK   spotlight-offline.{bid} uuid={sp.uuid.hex().upper()} (ObjC+WAC-vtable+GOT+dyld PASS)")
        except Exception as exc:
            failures.append(f"{bid}: {exc}")
            print(f"FAIL spotlight-offline.{bid}: {exc}")

    print(f"spotlight offline checks: {total} across {len(builds)} builds, failures: {len(failures)}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
