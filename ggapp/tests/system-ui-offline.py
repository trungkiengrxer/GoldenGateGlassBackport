#!/usr/bin/env python3
"""Offline contracts of the system UI hosts and icon frameworks on every retained macOS 26.5 - 26.7.5 build.

Dock/WindowManager/NotificationCenter: the import stubs that gg_patch_got redirects, and Dock's expose
advisory phases (MissionControl.m). Icon rendering: the exact encodings GGIcon.m checks at run time, and the
stitchable shader signatures that ggicon27.metal must keep. Reads files only; never loads Apple code.
"""
import os
import re
import shutil
import struct
import subprocess
import sys
from collections import Counter
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from offline_check import Image  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
APPLE = Path(os.environ.get("GG_APPLE_BIN", ROOT / "apple-bin"))
BUILDS = ["26.5-25F71", "26.5.1-25F80", "26.5.2-25F84", "26.6-25G72", "26.6.1-25G76", "26.6.2-25G83",
          "26.7-25G229", "26.7.1-25G241", "26.7.2-25G332", "26.7.3-25G342", "26.7.4-25G429", "26.7.5-25G450"]
SERVICES = "System/Library/CoreServices"
IMPORTS = {
    "Dock": ["_SLSGetDisplayAppleThemeLegacyRect", "_SLSTransactionSetClientAdvisory"],
    "WindowManager": ["_SLSGetDisplayAppleThemeLegacyRect"],
    "NotificationCenter": ["_xpc_dictionary_get_value"],
}
SHADERS = ["glassHighlight", "simplifiedShapeAwareGradientMask"]
checks = 0
failures = []


def check(ok, what):
    global checks
    checks += 1
    if not ok:
        failures.append(what)
        print("FAIL", what)


def stubs(path):
    """Imported symbol -> address of its __TEXT,__stubs entry."""
    out = subprocess.run(["otool", "-arch", "x86_64", "-Iv", str(path)], capture_output=True, text=True, check=True).stdout
    result, inside = {}, False
    for line in out.splitlines():
        if line.startswith("Indirect symbols"):
            inside = "__TEXT,__stubs" in line
        elif inside and line.startswith("0x"):
            fields = line.split()
            result[fields[-1]] = int(fields[0], 16)
    return result


def advisory_phases(image, stub):
    """Constant second arguments (push imm8; pop rsi) of the direct calls to stub."""
    start, size = image.sections["__text"]
    code = image.read(start, size)
    phases, at = Counter(), code.find(b"\xe8")
    while 0 <= at <= size - 5:
        if start + at + 5 + struct.unpack_from("<i", code, at + 1)[0] == stub:
            found = re.findall(rb"\x6a(.)\x5e", code[max(0, at - 24):at], re.S)
            phases[found[-1][0] if found else None] += 1
        at = code.find(b"\xe8", at + 1)
    return phases


def source_encodings():
    """(class, selector, is class method) -> encoding, as checked by GGIcon.m."""
    text = (ROOT / "ggapp/Icon/GGIcon.m").read_text()
    found = re.findall(r'ggIconCheckMethod\(\s*"[^"]+",\s*"([^"]+)",\s*"([^"]+)",\s*"([^"]+)",\s*(YES|NO)', text)
    return {(cls, sel, meta == "YES"): enc for cls, sel, enc, meta in found}


def shader_signatures(objdump, path):
    out = subprocess.run([objdump, "-d", "--disassemble-symbols=" + ",".join(SHADERS), str(path)],
                         capture_output=True, text=True).stdout
    result = {}
    for returned, name, args in re.findall(r"^define ([^@\n]+)@(\w+)\((.*?)\) (?:local_unnamed_addr|unnamed_addr|#)", out, re.M):
        if name in SHADERS:
            types = re.sub(r"\b(noundef|nocapture|readonly|readnone)\b|%\d+|\.\d+", "", args)
            result[name] = re.sub(r"\s+", " ", returned.strip() + " (" + types + ")").replace(" ,", ",").replace(" )", ")")
    return result


def main():
    if not APPLE.is_dir():
        print("SKIP system UI offline checks (apple-bin not present)")
        return 0
    host = subprocess.run(["sw_vers", "-buildVersion"], capture_output=True, text=True).stdout.strip()
    encodings = source_encodings()
    check(len(encodings) == 6, f"GGIcon.m contracts parsed: {sorted(encodings)}")
    objdump = subprocess.run(["xcrun", "-f", "metal-objdump"], capture_output=True, text=True).stdout.strip() or shutil.which("metal-objdump")
    ours = {}
    shipped = Path(os.environ.get("GG_BUILD", ROOT / "ggapp/build")) / "ggicon27.metallib"
    if objdump and shipped.is_file():
        ours = shader_signatures(objdump, shipped)
        check(set(ours) == set(SHADERS), f"ggicon27.metallib signatures: {ours}")
    else:
        print("SKIP shader signatures (metal-objdump or ggicon27.metallib not present)")

    for name in BUILDS:
        build = name.split("-")[1]
        root = APPLE / f"macos{name}"

        def loose(relative):
            kept = root / "bin" / f"{build}__MacOS" / relative
            return Path("/") / relative if not kept.is_file() and build == host else kept

        for app, symbols in IMPORTS.items():
            path = loose(f"{SERVICES}/{app}.app/Contents/MacOS/{app}")
            if not path.is_file():
                check(False, f"{build} missing {path}")
                continue
            table = stubs(path)
            for symbol in symbols:
                check(symbol in table, f"{build} {app} has no import stub for {symbol}")
            advisory = table.get("_SLSTransactionSetClientAdvisory")
            if app == "Dock" and advisory:
                phases = advisory_phases(Image(path), advisory)
                # Mission Control and App Expose each announce entry, settled, exit and end once.
                check(all(phases[p] == 2 for p in (1, 2, 3, 4)), f"{build} Dock expose advisories {dict(phases)}")

        images = {}
        for (cls, selector, meta), encoding in encodings.items():
            framework = "RenderBox" if cls.startswith("RB") else "IconServices"
            path = root / "dyld-extract" / framework / framework
            if not path.is_file():
                check(False, f"{build} missing {path}")
                continue
            if framework not in images:
                opened = Image(path)
                images[framework] = opened, opened.symbols()
            image, symbols = images[framework]
            label = f"{'+' if meta else '-'}[{cls} {selector}]"
            actual = image.class_methods(cls, meta).get(symbols.get(label))
            check(actual == encoding, f"{build} {label}: {actual} != {encoding}")

        if ours:
            path = loose("System/Library/PrivateFrameworks/IconRendering.framework/Versions/A/Resources/default.metallib")
            theirs = shader_signatures(objdump, path) if path.is_file() else f"missing {path}"
            check(theirs == ours, f"{build} icon shader signatures {theirs} != {ours}")

    print(f"TOTAL: {checks} system UI checks, {len(BUILDS)} builds, {len(failures)} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
