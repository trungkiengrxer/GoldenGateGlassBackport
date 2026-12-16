#!/usr/bin/env python3
"""Maintained offline compatibility tests on retained Apple images, without loading them.

No Apple files are modified. Expected values come from docs/multi-build/island.tsv.
Missing apple-bin is a CI SKIP; incomplete present builds are failures.
"""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import struct
import subprocess
import sys
import uuid
import xml.etree.ElementTree as ET


class Image:
    def __init__(self, path):
        self.path = path
        whole = path.read_bytes()
        if whole[:4] == b"\xca\xfe\xba\xbe":
            for index in range(struct.unpack_from(">I", whole, 4)[0]):
                cpu, _, offset, size, _ = struct.unpack_from(">IIIII", whole, 8 + index * 20)
                if cpu == 0x01000007:
                    whole = whole[offset:offset + size]
                    break
        if whole[:4] != b"\xcf\xfa\xed\xfe":
            raise AssertionError(f"not x86_64 Mach-O: {path}")
        self.data = whole
        self.segments = []
        self.sections = {}
        self.uuid = None
        self.trie = None
        self.symtab = None
        self.fixups = None
        offset = 32
        for _ in range(struct.unpack_from("<I", whole, 16)[0]):
            command, size = struct.unpack_from("<II", whole, offset)
            if command == 0x19:
                name = whole[offset + 8:offset + 24].split(b"\0")[0].decode()
                address, length, fileoff, filesize = struct.unpack_from("<QQQQ", whole, offset + 24)
                self.segments.append((name, address, length, fileoff, filesize))
                for section in range(struct.unpack_from("<I", whole, offset + 64)[0]):
                    start = offset + 72 + section * 80
                    section_name = whole[start:start + 16].split(b"\0")[0].decode()
                    section_address, section_size = struct.unpack_from("<QQ", whole, start + 32)
                    self.sections[(name, section_name)] = (section_address, section_size)
            elif command == 0x1b:
                self.uuid = str(uuid.UUID(bytes=whole[offset + 8:offset + 24])).upper()
            elif command == 2:
                self.symtab = struct.unpack_from("<IIII", whole, offset + 8)
            elif command == 0x80000033:
                self.trie = struct.unpack_from("<II", whole, offset + 8)
            elif command == 0x80000022 and self.trie is None:
                self.trie = struct.unpack_from("<II", whole, offset + 40)
            elif command == 0x80000034:
                self.fixups = struct.unpack_from("<II", whole, offset + 8)
            offset += size
        self.base = next(segment[1] for segment in self.segments if segment[0] == "__TEXT")
        self.symbols = {}
        if self.symtab:
            symoff, count, stroff, strsize = self.symtab
            for index in range(count):
                nameoff, kind, _, _, address = struct.unpack_from("<IBBHQ", whole, symoff + index * 16)
                if kind & 0x0e != 0x0e or nameoff >= strsize: continue
                end = whole.find(b"\0", stroff + nameoff, stroff + strsize)
                name = whole[stroff + nameoff:end].decode("utf8", errors="replace")
                self.symbols[name] = address
        self.named_methods = {re.sub(r"\([^)]*\)(?= )", "", name): address
                              for name, address in self.symbols.items() if name.startswith(("-[", "+["))}
        self.exports = self.exported_symbols()
        self.types = {}
        self.method_records = {}
        section = self.sections.get(("__TEXT", "__objc_methlist"))
        if section:
            start, length = section
            for address in range(start, start + length - 11, 4):
                record = self.read(address, 12)
                type_delta, imp_delta = struct.unpack_from("<ii", record, 4)
                try:
                    encoding = self.cstring(address + 4 + type_delta)
                except (AssertionError, UnicodeDecodeError):
                    continue
                if encoding and encoding[0] in "v@BcCsSiIlLqQfd^{":
                    self.types.setdefault(address + 8 + imp_delta, set()).add(encoding)
                    self.method_records[(address + 8 + imp_delta, encoding)] = address

    def exported_symbols(self):
        if not self.trie or not self.trie[1]: return {}
        start, length = self.trie
        end = start + length
        def uleb(position):
            value, shift = 0, 0
            while True:
                assert start <= position < end and shift < 64, "invalid export trie"
                byte = self.data[position]
                position += 1
                value |= (byte & 127) << shift
                if byte < 128: return value, position
                shift += 7
        result = {}
        def visit(node, prefix):
            size, position = uleb(start + node)
            children = position + size
            if size:
                flags, cursor = uleb(position)
                value, cursor = uleb(cursor)
                if flags & 8:
                    terminal = self.data.find(b"\0", cursor, end)
                    assert terminal >= cursor
                    result[prefix] = self.data[cursor:terminal].decode() or prefix
                else:
                    result[prefix] = self.base + value
            count = self.data[children]
            position = children + 1
            for _ in range(count):
                terminal = self.data.find(b"\0", position, end)
                assert terminal >= position
                edge = self.data[position:terminal].decode()
                child, position = uleb(terminal + 1)
                visit(child, prefix + edge)
        visit(0, "")
        return result

    def offset(self, address, length=1):
        for _, vmaddr, _, fileoff, filesize in self.segments:
            if vmaddr <= address and address + length <= vmaddr + filesize:
                return fileoff + address - vmaddr
        raise AssertionError(f"address outside retained segments: {self.path.name} {address:#x}")

    def read(self, address, length):
        offset = self.offset(address, length)
        value = self.data[offset:offset + length]
        assert len(value) == length
        return value

    def cstring(self, address):
        offset = self.offset(address)
        end = self.data.find(b"\0", offset, offset + 512)
        assert end != -1, "unterminated string"
        return self.data[offset:end].decode("ascii")

    def pointer(self, address):
        raw = struct.unpack("<Q", self.read(address, 8))[0]
        if raw == 0: return 0
        # Retained cache encoding corroborated by the explicit CFString chains in I07/I09 TSV rows.
        # Decode only offline, require the target to belong to this image, never use this at runtime.
        for candidate in (raw, (self.base & ~0x7ffffffff) + (raw & 0x7ffffffff),
                          self.base + (raw & 0xfffffffff)):
            try:
                self.offset(candidate)
                return candidate
            except AssertionError:
                pass
        raise AssertionError(f"unresolved retained pointer {raw:#x}")

    def methods(self, address):
        if not address: return {}
        flags, count = struct.unpack("<II", self.read(address, 8))
        stride = flags & 0xfffc
        assert stride in (12, 24) and count < 10000
        result = {}
        for index in range(count):
            entry = address + 8 + index * stride
            if flags & 0x80000000:
                name = entry + struct.unpack("<i", self.read(entry, 4))[0]
                if not flags & 0x40000000: name = self.pointer(name)
                types = entry + 4 + struct.unpack("<i", self.read(entry + 4, 4))[0]
                imp = entry + 8 + struct.unpack("<i", self.read(entry + 8, 4))[0]
            else:
                name, types, imp = self.pointer(entry), self.pointer(entry + 8), self.pointer(entry + 16)
            encoding = self.cstring(types)
            try: selector = self.cstring(name)
            except AssertionError: selector = None  # Shared selector pool is outside this retained image.
            result[selector if selector else imp] = encoding
        return result

    def control_center_classes(self):
        if hasattr(self, "cc_classes"): return self.cc_classes
        # Executable chained pointers use image-relative offsets; imported superclasses use fixup ordinals.
        section = next(value for (_, name), value in self.sections.items() if name == "__objc_classlist")
        result = {}
        for address in range(section[0], section[0] + section[1], 8):
            cls = self.pointer(address)
            ro = self.pointer(cls + 32) & ~7
            name = self.cstring(self.pointer(ro + 24))
            if name not in ("_TtC16ControlCenterApp19SystemBannerService", "_TtC16ControlCenterApp18SystemBannerWindow"): continue
            methods = self.methods(self.pointer(ro + 32))
            result[name] = cls, methods
        self.cc_classes = result
        return result

    def imported_pointer(self, address):
        assert self.fixups, "missing chained imports"
        raw = struct.unpack("<Q", self.read(address, 8))[0]
        assert raw >> 63, "expected imported superclass"
        start, _ = self.fixups
        _, _, imports, strings, count, kind, _ = struct.unpack_from("<7I", self.data, start)
        ordinal = raw & 0xffffff
        assert ordinal < count and kind == 1, "unsupported chained import"
        entry = struct.unpack_from("<I", self.data, start + imports + 4 * ordinal)[0]
        offset = start + strings + (entry >> 9)
        end = self.data.find(b"\0", offset)
        return self.data[offset:end].decode()

    def constant(self, address):
        cfstring = self.pointer(address)
        chars = self.pointer(cfstring + 16)
        length = struct.unpack("<Q", self.read(cfstring + 24, 8))[0]
        assert length < 1024, "invalid CFString length"
        return self.read(chars, length).decode("utf8")


def actual_image(build_root, apple_bin, name):
    roots = [build_root]
    if build_root.name == "macos26.6-25G72":
        roots.append(apple_bin / "macos26.6-25G72-supplemental")
    for root in roots:
        for candidate in (root / "dyld-extract" / name, root / "dyld-extract" / name / name):
            if candidate.is_file():
                return candidate
        if name == "ControlCenter.app":
            found = list((root / "bin").glob("**/ControlCenter.app/Contents/MacOS/ControlCenter"))
            if found:
                return found[0]
    if name == "ControlCenter.app" and build_root.name == "macos26.6-25G72" and host_reference():
        print("INFO reference ControlCenter uses matching 25G72 host executable")
        return Path("/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter")
    raise AssertionError(f"missing extracted image {build_root.name}/{name}")


def host_reference():
    path = Path("/System/Library/CoreServices/SystemVersion.plist")
    return path.exists() and plistlib.loads(path.read_bytes()).get("ProductBuildVersion") == "25G72"


def actual_resource(build_root, name):
    if name.startswith("MediaCoreUI/"):
        suffix = name.removeprefix("MediaCoreUI/")
        found = list((build_root / "bin").glob("**/MediaCoreUI.framework/**/Resources/" + suffix))
        host = Path("/System/Library/PrivateFrameworks/MediaCoreUI.framework/Versions/A/Resources") / suffix
    else:
        raise AssertionError(f"unknown host resource {name}")
    if found:
        return found[0]
    if build_root.name == "macos26.6-25G72" and host_reference():
        print(f"INFO reference resource uses matching 25G72 host: {name}")
        return host
    raise AssertionError(f"missing extracted resource {build_root.name}/{name}")


# Full signatures are corroborated by the named I02-I06/I12-I15/I19 rows and their resolved metadata.
# Numeric return/argument encodings are independent literals, not read back from production source.
METHODS = {
    "init": "@16@0:8", "sharedActivityManager": "@16@0:8", "addObserver:": "v24@0:8@16",
    "activeActivity": "@16@0:8", "activityIdentifier": "@16@0:8", "activityDisplayName": "@16@0:8",
    "activityColorName": "@16@0:8", "activitySymbolImageName": "@16@0:8",
    "orderFront:": "v24@0:8@16", "orderFrontRegardless": "v16@0:8", "makeKeyAndOrderFront:": "v24@0:8@16",
    "notificationCenter": "@16@0:8", "timers": "@16@0:8", "removeTimer:": "@24@0:8@16",
    "dismissTimerWithIdentifier:": "@24@0:8@16", "repeatTimerWithIdentifier:": "@24@0:8@16", "updateTimer:": "@24@0:8@16",
    "timerIDString": "@16@0:8", "state": "Q16@0:8", "duration": "d16@0:8", "remainingTime": "d16@0:8",
    "fireDate": "@16@0:8", "isFiring": "c16@0:8", "title": "@16@0:8", "hasDefaultTitle": "c16@0:8",
    "isCurrentTimer": "c16@0:8", "timerByUpdatingWithState:": "@24@0:8Q16", "addSuccessBlock:": "@24@0:8@?16",
    "contextId": "I16@0:8", "setContextId:": "v20@0:8I16", "allContexts": "@16@0:8", "layer": "@16@0:8",
    "rootLayer": "@16@0:8", "windowServerAware": "c16@0:8", "setWindowServerAware:": "v20@0:8c16",
    "groupName": "@16@0:8", "setGroupName:": "v24@0:8@16", "groupNamespace": "@16@0:8", "setGroupNamespace:": "v24@0:8@16",
    "packageWithContentsOfURL:type:options:error:": "@48@0:8@16@24@32^@40", "initWithLayer:": "@24@0:8@16",
    "setState:ofLayer:": "v32@0:8@16@24", "setState:ofLayer:transitionSpeed:": "v36@0:8@16@24f32",
    "stateWithName:": "@24@0:8@16", "name": "@16@0:8", "elements": "@16@0:8", "setElements:": "v24@0:8@16",
    "target": "@16@0:8", "setTarget:": "v24@0:8@16", "value": "@16@0:8", "setValue:": "v24@0:8@16",
    "keyPath": "@16@0:8", "setKeyPath:": "v24@0:8@16", "key": "@16@0:8", "setKey:": "v24@0:8@16",
    "imageWithPrivateSystemSymbolName:": "@24@0:8@16", "data": "@16@0:8", "observeDataWithBlock:": "v24@0:8@?16",
    "cameraAttributions": "@16@0:8", "microphoneAttributions": "@16@0:8", "screenCaptureAttributions": "@16@0:8",
    "systemAudioRecordingAttributions": "@16@0:8", "activityAttribution": "@16@0:8", "attributedEntity": "@16@0:8",
    "bundleIdentifier": "@16@0:8", "bundlePath": "@16@0:8",
}


# AirDropViews.swift 27.3 obstruction/ReadyForOpen SwiftUI surfaces verified across retained 26.5-26.7.3 builds.
AIRDROP_SWIFTUI_SYMBOLS = (
    "_$s7SwiftUI11AlignmentIDMp",
    "_$s7SwiftUI12ScaledMetricV12wrappedValue10relativeToACyxGx_AA4FontV9TextStyleOtcfC",
    "_$s7SwiftUI12ScaledMetricV12wrappedValuexvg",
    "_$s7SwiftUI12ViewThatFitsV2in7contentACyxGAA4AxisO3SetV_xyXEtcfC",
    "_$s7SwiftUI13LayoutSubviewV10dimensions2inAA14ViewDimensionsVAA08ProposedG4SizeV_tF",
    "_$s7SwiftUI13LayoutSubviewV5place2at6anchor8proposalySo7CGPointV_AA9UnitPointVAA16ProposedViewSizeVtF",
    "_$s7SwiftUI14ViewDimensionsV8explicit12CoreGraphics7CGFloatVSgAA17VerticalAlignmentV_tcig",
    "_$s7SwiftUI17VerticalAlignmentV17firstTextBaselineACvgZ",
    "_$s7SwiftUI4FontV7LeadingO5tightyA2EmFWC",
)


def linked_swiftui_imports(dylib):
    if not dylib.is_file():
        return ()
    # nm -m may omit the provider for weak imports. Read the bind records instead.
    out = subprocess.check_output(["xcrun", "dyld_info", "-arch", "x86_64", "-imports", str(dylib)], text=True)
    return tuple(sorted({
        next(part for part in line.split() if part.startswith("_"))
        for line in out.splitlines()
        if "(from SwiftUI)" in line or "(from SwiftUICore)" in line
    }))


def verify_swiftui_exports(symbols, swiftui, swiftuicore):
    missing = [s for s in symbols if s not in swiftui.exports and s not in swiftuicore.exports]
    assert not missing, f"missing SwiftUI exports: {missing[:5]}"
    return len(symbols)


def verify_row(row, image, osd_encodings=None):
    address = int(row["addr_build"], 16)
    expected = row["bytes_checked"]
    prefix = expected.split(";")[0]
    checks = 0
    if re.fullmatch(r"[0-9a-fA-F]+", prefix) and len(prefix) % 2 == 0:
        value = bytes.fromhex(prefix)
        byte_address = address + (64 if row["name"] == "I19._ColorMatrix.layout" else 0)
        actual = image.read(byte_address, len(value))
        masked = set()
        if ".encoding" in row["name"] and ";types@" in expected:
            # The selector-pool rel32 points outside the image; retain type and IMP checks below.
            masked.update(range(4))
        else:
            # Phase 1 notes explicitly identify relocated selector/global loads on 25G83/25G332.
            # Mask only the four-byte operand of a matching RIP-relative mov, preserving every opcode.
            for index in range(len(value) - 2):
                if value[index:index + 3] in (b"\x48\x8b\x05", b"\x48\x8b\x35", b"\x48\x8b\x3d"):
                    masked.update(range(index + 3, index + 7))
        assert all(a == b for index, (a, b) in enumerate(zip(actual, value)) if index not in masked), f"recorded bytes differ: {actual.hex()} != {value.hex()}"
        checks += 1
    if row["name"].startswith(("-[", "+[")):
        # nm preserves category names; the runtime method remains owned by the same class and selector.
        assert image.named_methods.get(row["name"]) == address, "named method IMP changed"
        cls = row["name"][2:].split(" ", 1)[0]
        assert "_OBJC_CLASS_$_" + cls in image.symbols or "_OBJC_CLASS_$_" + cls in image.exports, f"missing class metadata {cls}"
        checks += 1
        selector = row["name"].split(" ", 1)[1].removesuffix("]")
        encoding = METHODS.get(selector)
        if encoding:
            assert encoding in image.types.get(address, set()), f"method encoding {selector}: {image.types.get(address)} != {encoding}"
            checks += 1
    if "." not in row["name"] and row["name"].startswith(("_$s", "MRMediaRemote", "DisplayServices", "IOPMSet", "SLS", "kSLS", "kMR", "MTTimerManager")):
        symbol = row["name"] if row["name"].startswith("_") else "_" + row["name"]
        # MTTimerManager state/encoding helper rows are records, not exported globals.
        if not row["name"].startswith("MTTimerManager") or "ASCII:" in expected:
            assert image.exports.get(symbol) == address, f"missing/wrong exported symbol {symbol}"
            checks += 1
    if row["name"] == "CGSessionCopyCurrentDictionary->SLSessionCopyCurrentDictionary":
        assert image.exports.get("_SLSessionCopyCurrentDictionary") == address, "session provider export changed"
        checks += 1
    if row["name"] == "I19._ColorMatrix.layout":
        assert struct.unpack("<QQI", image.read(address + 64, 20)) == (80, 80, 0x20003), "wrong ColorMatrix layout"
        metadata = image.exports.get("_$s7SwiftUI12_ColorMatrixVN")
        assert isinstance(metadata, int) and image.pointer(metadata - 8) == address, "metadata/VWT association changed"
        checks += 2
    type_bytes = re.search(r"types@0x([0-9a-f]+)=([0-9a-f]+)", expected)
    if type_bytes:
        literal = bytes.fromhex(type_bytes[2])
        assert image.read(int(type_bytes[1], 16), len(literal)) == literal, "type string changed"
        assert address + 4 + struct.unpack("<i", image.read(address + 4, 4))[0] == int(type_bytes[1], 16), "method/type association changed"
        checks += 2
    if row["name"].startswith("SystemBannerService."):
        encoding = osd_encodings[row["name"]] if osd_encodings else re.search(r"encoding ([^ ;]+)", row["note"])[1]
        classes = image.control_center_classes()
        _, methods = classes["_TtC16ControlCenterApp19SystemBannerService"]
        selector = row["name"].removeprefix("SystemBannerService.")
        assert methods.get(selector, methods.get(address)) == encoding, f"OSD encoding {selector} != {encoding}"
        checks += 1
    if row["name"] == "I02.SystemBannerWindow.class-hierarchy":
        classes = image.control_center_classes()
        cls, _ = classes["_TtC16ControlCenterApp18SystemBannerWindow"]
        assert cls == address, "banner class association changed"
        assert image.imported_pointer(cls + 8) == "_OBJC_CLASS_$_NSPanel", "banner superclass changed"
        checks += 2
    if row["name"].startswith(("kMRMediaRemote", "MTTimerManager")) and "ASCII:" in expected:
        literal = expected.split("ASCII:", 1)[1].split("\\0", 1)[0]
        assert image.constant(address) == literal, "CFString constant changed"
        checks += 1
    if row["name"].startswith(("I11.mode.", "I11.source.")) and expected.startswith("ASCII:"):
        literal = expected.removeprefix("ASCII:").split("\\0", 1)[0]
        assert image.cstring(image.pointer(address + 16)) == literal, "energy mode/source constant changed"
        checks += 1
    return checks


def feature_for(row):
    name, note = row["name"], row["note"]
    if "I01" in note or name.startswith("SystemBannerService."): return "osd-hooks"
    if "I02" in note: return "banner-window"
    if "I03" in note: return "focus"
    if "I04" in note: return "media-status"
    if any(group in note for group in ("I05", "I06", "I07")): return "timers"
    if any(group in note for group in ("I08", "I09")): return "now-playing"
    if "I10" in note: return "display-brightness"
    if "I11" in note or name.startswith("I11."): return "energy-mode"
    if any(group in note for group in ("I15", "I16")) or name.startswith("I16."): return "now-playing-ca"
    if any(group in note for group in ("I17", "I18")): return "lock-screen"
    if "CAContext" in name or "CALayerHost" in name: return "client-layer-host"
    if "I14" in note: return "keyline-backdrop"
    if "NSImage" in name: return "private-symbols"
    if "I19" in note or name.startswith("I19."): return "now-playing-colormatrix"
    return None


def verify_resource(row, path, data=None):
    if data is None: data = path.read_bytes()
    if row["name"].startswith("I16."):
        expected = re.search(r"sha256:([0-9a-f]{64})", row["bytes_checked"])[1]
        assert hashlib.sha256(data).hexdigest() == expected, "package file hash changed"
        tree = ET.fromstring(data)
        states = {element.attrib.get("name") for element in tree.iter() if element.tag.endswith("LKState")}
        layers = {element.attrib.get("name") for element in tree.iter() if element.tag.endswith("CALayer")}
        required = {"play", "pause", "stop"} if "PlayPauseStop" in row["name"] else {"State 1", "State 2", "State 3", "State 4"}
        assert required <= states and "origin" in layers, "package state/layer missing"
        index = re.search(r"index.xml sha256[= ]([0-9a-f]{64})", row["note"])
        if index:
            assert hashlib.sha256(path.with_name("index.xml").read_bytes()).hexdigest() == index[1]
    else:
        raise AssertionError(f"unknown host resource {row['name']}")


def main():
    repo = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser()
    parser.add_argument("--apple-bin", type=Path, default=Path(os.environ.get("GG_APPLE_BIN", repo / "apple-bin")))
    parser.add_argument("--evidence", type=Path, default=repo / "docs/multi-build/island.tsv")
    parser.add_argument("--dylib", type=Path, default=Path(os.environ.get("ISLAND_BUILD", repo / "island/build")) / "GGIsland.dylib")
    args = parser.parse_args()
    if not args.apple_bin.is_dir():
        print("SKIP: apple-bin/ not present")
        return 0
    dylib_swiftui_imports = linked_swiftui_imports(args.dylib)
    if args.dylib.is_file():
        assert dylib_swiftui_imports, "GGIsland has no detected SwiftUI imports; refusing a partial ABI check"
    required_swiftui = tuple(sorted(set(AIRDROP_SWIFTUI_SYMBOLS) | set(dylib_swiftui_imports)))
    with args.evidence.open() as source:
        rows = list(csv.DictReader(source, delimiter="\t"))
    # Reference rows 30-52 establish the 23 exact signatures. Every image is decoded independently below.
    osd_encodings = {row["name"]: re.search(r"encoding ([^ ;]+)", row["note"])[1] for row in rows
                     if row["build"] == "25G72" and row["name"].startswith("SystemBannerService.")}
    assert len(osd_encodings) == 23
    failures, total = [], 0
    builds = [root for root in sorted(args.apple_bin.glob("macos26.*-*")) if not root.name.endswith("-supplemental")]
    if not builds: failures.append("apple-bin exists but no retained builds found")
    features = {"osd-hooks", "banner-window", "focus", "media-status", "timers", "now-playing", "display-brightness",
                "energy-mode", "now-playing-ca", "lock-screen", "client-layer-host", "keyline-backdrop",
                "private-symbols", "now-playing-colormatrix"}
    for build_root in builds:
        if build_root.name.endswith("-supplemental"): continue
        build = build_root.name.rsplit("-", 1)[1]
        # Client-specific historical contracts are maintained by ggapp/tests.
        selected = [row for row in rows if row["build"] == build
                    and not any(group in row["note"] for group in ("I12", "I13", "I20"))
                    and not row["name"].startswith("I20.")]
        if not selected:
            failures.append(f"{build}: missing Phase 1 evidence")
            continue
        images, seen, off = {}, set(), set()
        for row in selected:
            feature = feature_for(row)
            try:
                if row["addr_build"].startswith("0x"):
                    name = row["image"]
                    if name not in images: images[name] = Image(actual_image(build_root, args.apple_bin, name))
                    image = images[name]
                    assert image.uuid == row["image_uuid"], "image UUID differs from evidence"
                    count = verify_row(row, image, osd_encodings)
                elif row["name"].startswith("I16."):
                    verify_resource(row, actual_resource(build_root, row["image"]))
                    count = 1
                else:
                    count = 0
                total += count
                if count and feature: seen.add(feature)
            except (AssertionError, ValueError, KeyError, OSError, ET.ParseError) as error:
                failures.append(f"{build} {row['name']}: {error}")
                if feature: off.add(feature)
        for feature in sorted(seen | off):
            print(f"{'FAIL' if feature in off else 'OK  '} offline.{build}.{feature}={'off' if feature in off else 'on'}")
        # These establish consumer export/constant coverage, not Dock producer or visual compatibility.
        try:
            skylight = images["SkyLight"]
            for symbol in ["SLSSpaceGetAbsoluteLevel", "SLSSpaceGetType", "SLSCopySpacesForWindows",
                           "SLSTransactionSetClientAdvisory"]:
                assert isinstance(skylight.exports.get("_" + symbol), int), f"missing {symbol}"
                total += 1
            level = skylight.exports["_kSLSSpaceAbsoluteLevelDefault"]
            assert struct.unpack("<i", skylight.read(level, 4))[0] == 0, "wrong default unmanaged Space level"
            total += 1
            # Complete 101-byte native serializer, including uint64 argument forwarding and opcode 0x32.
            serializer = bytes.fromhex(
                "554889e54157415653504889f34989ff4c8d7720488b472848ffc0483b4730760d"
                "be010000004c89f7e8afa9ffff498b064885c07416498b4f28488d510149895728"
                "4801c87409c60032eb0449ff47284c89f74889de4883c4085b415e415f5de9adabffff")
            assert skylight.read(skylight.exports["_SLSTransactionSetClientAdvisory"], len(serializer)) == serializer, "client advisory serializer changed"
            total += 1
            handler = skylight.symbols["__ZL31PKGTransactionSetClientAdvisoryP22_PKGTransactionContext"]
            assert skylight.read(handler + 0x74, 16) == bytes.fromhex("488d15b500000048630c8a4801d1ffe1"), "advisory dispatch changed"
            total += 1
            offsets = struct.unpack("<10i", skylight.read(handler + 0x130, 40))
            assert tuple(0x130 + offset for offset in offsets) == (0x84, 0xab, 0x84, 0xc2, 0x93, 0xd1, 0x93, 0xb8, 0x101, 0xa5), "advisory cases changed"
            total += 1
            # Cases 1/3 set animating=true, 2 sets settled=true, 4 clears both. All call the same native setter.
            for offset, literal in [(0x84, "84c00f8483000000be01000000eb35"),
                                    (0xab, "84c0746031f6ba01000000eb12"),
                                    (0xc2, "84c0744931f631d2")]:
                expected = bytes.fromhex(literal)
                assert skylight.read(handler + offset, len(expected)) == expected, "expose advisory semantics changed"
                total += 1
            assert handler + 0xcf + struct.unpack("<i", skylight.read(handler + 0xcb, 4))[0] == skylight.symbols["_WSWindowSessionSetExposeAnimating"], "wrong expose assertion setter"
            total += 1
            print(f"OK   offline.{build}.centerhud-consumer-exports-only")
            print(f"OK   offline.{build}.expose-serializer-server-contract")
        except (AssertionError, ValueError, KeyError) as error:
            failures.append(f"{build} centerhud consumer: {error}")
        if seen != features: failures.append(f"{build}: missing feature checks {sorted(features - seen)}")
        try:
            media = images["MediaRemote"]
            for symbol in ("_OBJC_CLASS_$_MRCommandInfo", "_MRMediaRemoteGetSupportedCommands",
                           "_MRMediaRemoteCommandInfoGetCommand", "_MRMediaRemoteCommandInfoGetEnabled",
                           "_MRMediaRemoteCommandInfoCopyOptions"):
                assert isinstance(media.exports.get(symbol), int), f"missing {symbol}"
                total += 1
            for name in ("kMRMediaRemoteCommandInfoPreferredIntervalsKey", "kMRMediaRemoteCommandInfoSkipInterval",
                         "kMRMediaRemoteOptionSkipInterval", "kMRMediaRemoteSupportedCommandsDidChangeNotification",
                         "kMRMediaRemoteNowPlayingInfoContentItemIdentifier", "kMRMediaRemoteNowPlayingInfoUniqueIdentifier"):
                assert media.constant(media.exports["_" + name]) == name, f"wrong skip constant {name}"
                total += 1
            print(f"OK   offline.{build}.media-skip-commands")
        except (AssertionError, ValueError, KeyError, struct.error) as error:
            failures.append(f"{build} media skip commands: {error}")
        try:
            swiftui = Image(actual_image(build_root, args.apple_bin, "SwiftUI"))
            total += verify_swiftui_exports(required_swiftui, swiftui, images["SwiftUICore"])
            # Negative check: removing a required AirDrop SwiftUI export must fail verification.
            probe = AIRDROP_SWIFTUI_SYMBOLS[3]
            saved_su = swiftui.exports.pop(probe, None)
            saved_suc = images["SwiftUICore"].exports.pop(probe, None)
            try:
                verify_swiftui_exports(AIRDROP_SWIFTUI_SYMBOLS, swiftui, images["SwiftUICore"])
                failures.append(f"{build}: missing AirDrop SwiftUI export accepted")
            except AssertionError:
                total += 1
            if saved_su is not None: swiftui.exports[probe] = saved_su
            if saved_suc is not None: images["SwiftUICore"].exports[probe] = saved_suc
            print(f"OK   offline.{build}.airdrop-swiftui-imports ({len(required_swiftui)})")
        except (AssertionError, ValueError, KeyError, OSError) as error:
            failures.append(f"{build} airdrop-swiftui-imports: {error}")
        # Verify the real CoreGraphics export is a reexport; the provider bytes are checked separately above.
        graphics = Image(actual_image(build_root, args.apple_bin, "CoreGraphics"))
        if not isinstance(graphics.exports.get("_CGSessionCopyCurrentDictionary"), str):
            failures.append(f"{build}: missing CoreGraphics session reexport")
        else:
            total += 1
        status = images["SystemStatus"]
        domain = status.exports.get("_OBJC_CLASS_$_STMediaStatusDomain")
        base = status.exports.get("_OBJC_CLASS_$_STStatusDomain")
        if not isinstance(domain, int) or not isinstance(base, int) or status.pointer(domain + 8) != base:
            failures.append(f"{build}: wrong STMediaStatusDomain superclass")
        else:
            total += 1
        # Clock Stopwatch (MobileTimer.framework): classes, methods/encodings, and 11 notification constants across 10 builds.
        try:
            mt = images["MobileTimer"]
            for cls in ("MTStopwatchManager", "MTStopwatch", "MTMutableStopwatch"):
                assert isinstance(mt.exports.get(f"_OBJC_CLASS_$_{cls}"), int), f"missing {cls}"
                total += 1
            sw_methods = (
                ("-[MTStopwatchManager init]", "@16@0:8"),
                ("-[MTStopwatchManager notificationCenter]", "@16@0:8"),
                ("-[MTStopwatchManager getStopwatches]", "@16@0:8"),
                ("-[MTStopwatchManager didPauseLapTimerForStopwatch:sender:]", "@32@0:8@16@24"),
                ("-[MTStopwatchManager didResumeLapTimerForStopwatch:sender:]", "@32@0:8@16@24"),
                ("-[MTStopwatchManager didLapLapTimerForStopwatch:sender:]", "@32@0:8@16@24"),
                ("-[MTStopwatchManager didResetLapTimerForStopwatch:sender:]", "@32@0:8@16@24"),
                ("-[MTStopwatch identifier]", "@16@0:8"),
                ("-[MTStopwatch state]", "q16@0:8"),
                ("-[MTStopwatch startDate]", "@16@0:8"),
                ("-[MTStopwatch offset]", "d16@0:8"),
                ("-[MTStopwatch currentInterval]", "d16@0:8"),
                ("-[MTStopwatch previousLapsTotalInterval]", "d16@0:8"),
                ("-[MTStopwatch laps]", "@16@0:8"),
                ("-[MTStopwatch title]", "@16@0:8"),
                ("-[MTStopwatch mutableCopyWithZone:]", "@24@0:8^{_NSZone=}16"),
                ("-[MTStopwatch setState:]", "v24@0:8q16"),
                ("-[MTStopwatch setStartDate:]", "v24@0:8@16"),
                ("-[MTStopwatch setOffset:]", "v24@0:8d16"),
                ("-[MTStopwatch setCurrentInterval:]", "v24@0:8d16"),
                ("-[MTStopwatch setPreviousLapsTotalInterval:]", "v24@0:8d16"),
                ("-[MTStopwatch setLaps:]", "v24@0:8@16"),
            )
            for mname, enc in sw_methods:
                imp = mt.named_methods.get(mname)
                assert isinstance(imp, int), f"missing method {mname}"
                assert enc in mt.types.get(imp, set()), f"method encoding {mname}: {mt.types.get(imp)} != {enc}"
                total += 1
            sw_notifs = (
                "MTStopwatchManagerStopwatchCreated", "MTStopwatchManagerStopwatchUpdated",
                "MTStopwatchManagerStopwatchDeleted", "MTStopwatchManagerStateReset",
                "MTStopwatchManagerDidStartLapTimer", "MTStopwatchManagerDidPauseLapTimer",
                "MTStopwatchManagerDidResumeLapTimer", "MTStopwatchManagerDidLapLapTimer",
                "MTStopwatchManagerDidResetLapTimer", "MTStopwatchManagerLapAdded",
                "MTStopwatchManagerDidClearAllLaps",
            )
            for sym in sw_notifs:
                addr = mt.exports.get("_" + sym)
                assert isinstance(addr, int), f"missing {sym}"
                cf = mt.pointer(addr)
                assert mt.cstring(mt.pointer(cf + 16)) == sym, f"wrong CFString literal for {sym}"
                total += 1
            print(f"OK   offline.{build}.clock-stopwatch=on")
        except (AssertionError, ValueError, KeyError) as error:
            failures.append(f"{build} clock-stopwatch: {error}")
        # A byte mutation of a real image must fail its owning check without changing an independent image.
        row = next(row for row in selected if row["name"] == "DisplayServicesGetBrightness")
        image = images["DisplayServices"]
        address = int(row["addr_build"], 16)
        original = image.data
        mutable = bytearray(original)
        mutable[image.offset(address)] ^= 0xff
        image.data = mutable
        try:
            verify_row(row, image)
            failures.append(f"{build}: corrupted actual brightness bytes accepted")
        except AssertionError:
            total += 1
        image.data = original
        independent = next(row for row in selected if row["name"] == "-[CALayerHost contextId]")
        total += verify_row(independent, images["QuartzCore"])
        # Each mutation is in memory. Required symbol/layout/encoding/resource faults leave an independent feature on.
        symbol = "_DisplayServicesGetBrightness"
        saved_export = image.exports.pop(symbol)
        try:
            verify_row(row, image)
            failures.append(f"{build}: missing brightness export accepted")
        except AssertionError: total += 1
        image.exports[symbol] = saved_export
        total += verify_row(independent, images["QuartzCore"])
        quartz = images["QuartzCore"]
        key = (int(independent["addr_build"], 16), "I16@0:8")
        record = quartz.method_records[key]
        original = quartz.data
        mutable = bytearray(original)
        types = record + 4 + struct.unpack("<i", quartz.read(record + 4, 4))[0]
        mutable[quartz.offset(types)] = ord("v")
        quartz.data = mutable
        # Read the actual mutated method type again, rather than the constructor's cached decoded value.
        try:
            assert quartz.cstring(types) == "I16@0:8", "wrong contextId encoding"
            failures.append(f"{build}: wrong context encoding accepted")
        except AssertionError: total += 1
        quartz.data = original
        total += verify_row(row, image)
        layout = next(row for row in selected if row["name"] == "I19._ColorMatrix.layout")
        swift = images["SwiftUICore"]
        original = swift.data
        mutable = bytearray(original)
        mutable[swift.offset(int(layout["addr_build"], 16) + 64)] = 64
        swift.data = mutable
        try:
            verify_row(layout, swift)
            failures.append(f"{build}: wrong layout accepted")
        except AssertionError: total += 1
        swift.data = original
        total += verify_row(independent, quartz)
        for resource in (row for row in selected if row["name"].startswith("I16.")):
            try:
                verify_resource(resource, actual_resource(build_root, resource["image"]),
                                b"<caml/>")
                failures.append(f"{build}: changed resource accepted {resource['name']}")
            except (AssertionError, KeyError): total += 1
            total += verify_row(independent, quartz)
    for failure in failures: print("FAIL " + failure)
    print("LIMIT: dynamic CALayer property decoding, private lock-notification producers, daemon authorization and other-build live behavior remain unverified")
    print(f"offline checks: {total}, failures: {len(failures)}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
