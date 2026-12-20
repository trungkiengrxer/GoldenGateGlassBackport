#!/usr/bin/env python3
"""Maintained offline APP checks against retained Mach-O images, without loading Apple code."""
import csv
import mmap
import struct
import sys
import plistlib
import hashlib
import json
import subprocess
from pathlib import Path


class Image:
    def __init__(self, path):
        self.file = path.open("rb")
        self.data = mmap.mmap(self.file.fileno(), 0, access=mmap.ACCESS_READ)
        self.slice = 0
        if self.data[:4] == b"\xca\xfe\xba\xbe":
            count = struct.unpack_from(">I", self.data, 4)[0]
            for i in range(count):
                cpu, _, offset, _, _ = struct.unpack_from(">IIIII", self.data, 8 + 20 * i)
                if cpu == 0x1000007:
                    self.slice = offset
                    break
        magic, _, _, _, count, _, _, _ = struct.unpack_from("<8I", self.data, self.slice)
        assert magic == 0xfeedfacf, path
        self.segments = {}
        self.sections = {}
        self.uuid = None
        self.trie = None
        self.symtab = None
        self.type_addresses = {}
        self.method_encodings = {}
        offset = self.slice + 32
        for _ in range(count):
            cmd, size = struct.unpack_from("<II", self.data, offset)
            if cmd == 0x19:
                name, vm, length, fileoff, filesize = struct.unpack_from("<16sQQQQ", self.data, offset + 8)
                self.segments[name.rstrip(b"\0").decode()] = (vm, length, self.slice + fileoff, filesize)
                sections = struct.unpack_from("<I", self.data, offset + 64)[0]
                for i in range(sections):
                    sec = offset + 72 + i * 80
                    section, _, address, section_size = struct.unpack_from("<16s16sQQ", self.data, sec)
                    self.sections[section.rstrip(b"\0").decode()] = address, section_size
            if cmd == 0x1b:
                self.uuid = bytes(self.data[offset + 8:offset + 24])
            if cmd == 2:
                self.symtab = struct.unpack_from("<4I", self.data, offset + 8)
            if cmd == 0x80000033:
                start, length = struct.unpack_from("<II", self.data, offset + 8)
                self.trie = self.slice + start, length
            if cmd == 0x80000022 and self.trie is None:
                start, length = struct.unpack_from("<II", self.data, offset + 40)
                self.trie = self.slice + start, length
            offset += size
        assert self.uuid and "__TEXT" in self.segments, path

    def symbols(self):
        result = self.exports()
        if self.symtab:
            start, count, strings, length = self.symtab
            for i in range(count):
                nameoff, kind, _, _, address = struct.unpack_from("<IBBHQ", self.data, self.slice + start + 16 * i)
                # Cache extraction preserves recovered local IMP symbols as N_ABS as well as N_SECT.
                if kind & 0xe not in (0x2, 0xe) or nameoff >= length:
                    continue
                begin = self.slice + strings + nameoff
                end = self.data.find(b"\0", begin, self.slice + strings + length)
                result[self.data[begin:end].decode(errors="replace")] = address
        return result

    def method_types(self, targets):
        if "__objc_methlist" not in self.sections:
            return {address: self.method_encodings[address] for address in targets if address in self.method_encodings}
        result = {}
        self.type_addresses = {}
        start, size = self.sections["__objc_methlist"]
        data = self.read(start, size)
        for i in range(0, size - 11, 4):
            types, imp = struct.unpack_from("<ii", data, i + 4)
            address = start + i + 8 + imp
            if address in targets:
                result[address] = self.string(start + i + 4 + types)
                self.type_addresses[address] = start + i + 4 + types
        return result

    def read(self, address, size):
        for vm, _, fileoff, filesize in self.segments.values():
            if vm <= address and address - vm + size <= filesize:
                offset = fileoff + address - vm
                return bytes(self.data[offset:offset + size])
        raise AssertionError(f"unmapped address {address:x}+{size}")

    def exports(self):
        if not self.trie or self.trie[1] == 0:
            return {}
        start, length = self.trie
        data = self.data

        def uleb(position):
            value, shift = 0, 0
            while True:
                assert start <= position < start + length
                byte = data[position]
                position += 1
                value |= (byte & 127) << shift
                if byte < 128:
                    return value, position
                shift += 7
                assert shift < 70

        result = {}

        def visit(node, prefix):
            terminal, position = uleb(start + node)
            children = position + terminal
            if terminal:
                flags, addresspos = uleb(position)
                address, _ = uleb(addresspos)
                result[prefix] = None if flags & 8 else self.segments["__TEXT"][0] + address
            count = data[children]
            position = children + 1
            for _ in range(count):
                end = data.find(b"\0", position, start + length)
                assert end >= position
                edge = data[position:end].decode()
                child, position = uleb(end + 1)
                visit(child, prefix + edge)

        visit(0, "")
        return result

    def pointer(self, address):
        raw = struct.unpack("<Q", self.read(address, 8))[0]
        if not raw:
            return 0
        base = self.segments["__TEXT"][0]
        if base == 0x100000000:
            return raw if raw >> 32 == 1 else base + (raw & 0xfffffffff)
        return raw if raw >> 40 == 0x7f else 0x7ff800000000 + (raw & 0xfffffffff)

    def string(self, address):
        result = bytearray()
        while True:
            value = self.read(address + len(result), 1)[0]
            if value == 0:
                return result.decode()
            result.append(value)
            assert len(result) < 4096

    def relative(self, address):
        return address + struct.unpack("<i", self.read(address, 4))[0]

    def method_list(self, address):
        result = {}
        if not address:
            return result
        flags, count = struct.unpack("<II", self.read(address, 8))
        stride = flags & 0xfffc
        assert count < 10000 and stride in (12, 24), (hex(address), hex(flags), count)
        for i in range(count):
            entry = address + 8 + i * stride
            if flags & 0x80000000:
                name = self.relative(entry)
                if not flags & 0x40000000:
                    name = self.pointer(name)
                types = self.relative(entry + 4)
            else:
                name, types = self.pointer(entry), self.pointer(entry + 8)
            try:
                selector = self.string(name)
            except (AssertionError, UnicodeDecodeError):
                # Shared-cache selector pools may live outside this extracted image. The IMP is still local.
                selector = None
            imp = self.relative(entry + 8) if flags & 0x80000000 else self.pointer(entry + 16)
            encoding = self.string(types)
            result[imp] = encoding
            self.type_addresses[imp] = types
            self.method_encodings[imp] = encoding
            if selector:
                result[selector] = encoding
        return result

    def classes(self, wanted):
        result = {}
        section = self.sections.get("__objc_classlist")
        if not section:
            return result
        for address in range(section[0], section[0] + section[1], 8):
            cls = self.pointer(address)
            ro = self.pointer(cls + 32) & ~7
            name = self.string(self.pointer(ro + 24))
            if name not in wanted:
                continue
            ivars = {}
            ivlist = self.pointer(ro + 48)
            if ivlist:
                stride, count = struct.unpack("<II", self.read(ivlist, 8))
                for i in range(count):
                    entry = ivlist + 8 + stride * i
                    ivars[self.string(self.pointer(entry + 8))] = self.string(self.pointer(entry + 16))
            result[name] = ivars
        return result

    def class_methods(self, name, meta=False):
        start, size = self.sections["__objc_classlist"]
        for entry in range(start, start + size, 8):
            cls = self.pointer(entry)
            ro = self.pointer(cls + 32) & ~7
            if self.string(self.pointer(ro + 24)) != name:
                continue
            if meta:
                cls = self.pointer(cls)
                ro = self.pointer(cls + 32) & ~7
            return self.method_list(self.pointer(ro + 32))
        return {}


def patch_guard(image, address, expected, masked=0):
    return image.read(address, len(expected))[:len(expected) - masked or None] == expected[:len(expected) - masked or None]


def resource(build, suffix):
    matches = list((build / "bin").glob("**/" + suffix))
    if not matches and build.name == "macos26.6-25G72":
        version = Path("/System/Library/CoreServices/SystemVersion.plist")
        assert plistlib.loads(version.read_bytes())["ProductBuildVersion"] == "25G72", "reference host identity changed"
        host = Path("/System") / suffix
        assert host.is_file(), host
        return host
    assert len(matches) == 1, (build.name, suffix, matches)
    return matches[0]


def checked_imports(manifest):
    # Reviewed 453 symbols + 41 SystemActivities + 4 segmented material imports.
    baseline = Path(__file__).with_name("swiftui-imports.txt").read_text().splitlines()
    assert len(baseline) == 498 and baseline == sorted(set(baseline)), "invalid reviewed SwiftUI import baseline"
    expected = set(baseline)
    need = set()
    for line in manifest.read_text().splitlines():
        if '"$' in line:
            need.add("_" + line.split('"')[1])
    assert need == expected, (f"SwiftUI import baseline mismatch: expected {len(expected)} imports, found {len(need)}; "
                              f"missing={sorted(expected - need)}; unexpected={sorted(need - expected)}")
    return need


def main():
    root = Path(sys.argv[1])
    assets = Path(sys.argv[2]) if len(sys.argv) > 2 else root / "apple-bin"
    if not assets.is_dir():
        print("SKIP offline APP checks (apple-bin not present)")
        return
    rows = []
    if "--imports-only" not in sys.argv:
        with (root / "docs/multi-build/app.tsv").open() as handle:
            rows = list(csv.reader(handle, delimiter="\t"))[1:]
    manifest = root / "ggapp/build/obj/spisyms.c"
    if len(sys.argv) > 3:
        manifest = Path(sys.argv[3])
    need = checked_imports(manifest)
    notif_manifest = manifest.with_name("notif-spisyms.c")
    notif_need = set()
    if notif_manifest.is_file():
        for line in notif_manifest.read_text().splitlines():
            if '"$' in line:
                notif_need.add("_" + line.split('"')[1])
    builds = sorted(p for p in assets.glob("macos26.*-*") if not p.name.endswith("-supplemental"))
    assert builds, "apple-bin exists but no retained build folders"
    total = 0
    for build in builds:
        buildid = build.name.rsplit("-", 1)[1]
        images = {}
        names = ("SwiftUI", "SwiftUICore", "DesignLibrary") if "--imports-only" in sys.argv else ("SwiftUI", "SwiftUICore", "DesignLibrary", "AppKit", "QuartzCore", "UIKitCore", "ExtensionFoundation", "RunningBoardServices", "AuthKit", "HIServices", "SkyLight", "libswiftCore.dylib")
        for name in names:
            matches = [p for p in (build / "dyld-extract").glob(f"{name}/{name}") if p.is_file()]
            if not matches:
                matches = [p for p in (build / "dyld-extract").glob(f"**/{name}") if p.is_file()]
            if not matches and buildid == "25G72":
                matches = [p for p in (assets / (build.name + "-supplemental") / "dyld-extract").glob(f"**/{name}") if p.is_file()]
            assert len(matches) == 1, (buildid, name, matches)
            images[name] = Image(matches[0])
        exports = images["SwiftUI"].exports() | images["SwiftUICore"].exports()
        assert need <= exports.keys(), (buildid, sorted(need - exports.keys())[:5])
        if notif_need:
            assert notif_need <= exports.keys(), (buildid, "GGNotificationUI", sorted(notif_need - exports.keys())[:5])
            # SwiftUI.ButtonStyle protocol descriptor contract used by GGNotificationUI.dylib.
            sw = images["SwiftUI"]
            bs_mp = exports["_$s7SwiftUI11ButtonStyleMp"]
            assert struct.unpack("<II", sw.read(bs_mp + 12, 8)) == (1, 3), (buildid, "ButtonStyleMp count")
            bs_flags = [struct.unpack("<I", sw.read(bs_mp + 24 + 12 + i * 8, 4))[0] for i in range(3)]
            assert bs_flags == [8, 7, 0x11], (buildid, "ButtonStyleMp flags", bs_flags)
            for idx, req in enumerate((
                "_$s7SwiftUI11ButtonStyleP4BodyAC_AA4ViewTn",
                "_$s4Body7SwiftUI11ButtonStylePTl",
                "_$s7SwiftUI11ButtonStyleP8makeBody13configuration0F0QzAA0cD13ConfigurationV_tFTq",
            )):
                assert exports[req] == bs_mp + 36 + idx * 8, (buildid, "ButtonStyleMp anchor", req)
        # SegmentedMaterial.m resolves these resilient entry points at runtime.
        control = {"_$s13DesignLibrary21GlassMaterialProviderV" + suffix for suffix in (
            "Ma", "13ConfigurationVMa", "13ContentEffectVMa", "7OptionsVMa",
            "13ConfigurationV7controlAEvgZ", "13ContentEffectV5lenseAEvgZ",
            "7OptionsV26excludeControlDisplacementAEvgZ", "13ConfigurationV7optionsAC7OptionsVvg",
            "13ConfigurationV7optionsAC7OptionsVvs", "13ConfigurationV13contentEffectyAeC07ContentH0VF",
            "13configurationA2C13ConfigurationV_tcfC", "7SwiftUI0dE0AAMc")}
        missing = control - images["DesignLibrary"].exports().keys()
        assert not missing, (buildid, "segmented control provider", sorted(missing))
        if "--imports-only" in sys.argv:
            suffix = f" + {len(notif_need)} GGNotificationUI imports & ButtonStyleMp" if notif_need else ""
            print(f"OK  {buildid} all {len(need)} SwiftUI-related imports{suffix} exported")
            total += 1
            continue
        ownrows = [row for row in rows if row[0] == buildid]
        images["Appearance"] = Image(resource(build, "Library/ExtensionKit/Extensions/Appearance.appex/Contents/MacOS/Appearance"))
        images["VoiceMemos"] = Image(resource(build, "Applications/VoiceMemos.app/Contents/MacOS/VoiceMemos"))
        images["libswiftCore"] = images["libswiftCore.dylib"]
        images["iOSSupport/UIKitCore"] = images["UIKitCore"]
        # Every bounded byte/metadata record is checked against this build's actual file, never just its UUID.
        for row in ownrows:
            if row[1] not in images or row[5] == "-" or row[8] == "-" or int(row[5], 16) < 0x100000000:
                continue
            expected = bytes.fromhex(row[8])
            if row[3] == "A11.ColorProvider.protocol.full":
                # Original app.tsv row 120 lost one 00 in transcription; authorized correctedBytes keeps all 128B.
                corrected = next((other for other in ownrows if other[3] == row[3] + ".correctedBytes"), None)
                if corrected:
                    assert len(expected) == 127 and len(bytes.fromhex(corrected[8])) == 128
                    expected = bytes.fromhex(corrected[8])
            assert images[row[1]].uuid.hex() == row[2].replace("-", "").lower(), (buildid, row[3], "LC_UUID identity")
            address = int(row[5], 16) - (13 if row[3] == "A02.MacEngineeringSearchField.pocketJe" else 0)
            if row[3] == "A04.MacEngineeringSearchField.ViewConformance" and expected == bytes.fromhex("4889df4d89fde84adfffffa8010f8482000000"):
                # These grouped Phase 1 rows record conformance placement plus the separately named A02 guard bytes.
                # Validate both objects, rather than treating a code signature as conformance data.
                design = images["DesignLibrary"]
                if struct.unpack("<II", design.read(address + 12, 8)) == (0x30000, 6):
                    descriptor = design.relative(address + 4)
                    assert design.string(design.relative(descriptor + 8)) == "MacEngineeringSearchField", (buildid, "A04 type identity")
                else:
                    # --swift-assoc reports an associated-type record, not the protocol conformance descriptor.
                    # app.tsv 25F71 A04's actual 16-byte header establishes count1/recordSize8 for Body.
                    assert struct.unpack("<II", design.read(address + 8, 8)) == (1, 8), (buildid, "A04 associated-type header")
                    metadata_path = build / "metadata/DesignLibrary.Search.ass.txt"
                    if not metadata_path.exists():
                        candidates = [p for p in assets.glob("macos26.*/metadata/DesignLibrary.Search.ass.txt")
                                      if any(other[0] == p.parent.parent.name.rsplit("-", 1)[1] and other[1] == "DesignLibrary"
                                             and other[2] == row[2] and other[5] == row[5] for other in rows)]
                        assert candidates, (buildid, "A04 retained association evidence")
                        metadata_path = candidates[0]
                    metadata = metadata_path.read_text()
                    assert f"// {address:#x}" in metadata and "extension DesignLibrary.MacEngineeringSearchField: _$s7SwiftUI4ViewP" in metadata
                address = int(next(other[5] for other in ownrows if other[3] == "A02.MacEngineeringSearchField.pocketJe"), 16) - 13
            actual = images[row[1]].read(address, len(expected))
            assert actual == expected, (buildid, row[3], hex(address), "TSV bytes", expected.hex(), actual.hex())
            total += 1
        core = images["SwiftUICore"]
        # app.tsv A13-A17 complete descriptor rows 2-15, and grouped field equality on the other builds.
        for symbol, name in (("_$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV05GroupD0V5BlendOMn", "A13.GroupLayer.Blend.enumFields"),
                             ("_$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV05GroupD0VMn", "A14.GroupLayer.fields"),
                             ("_$s7SwiftUI8MaterialVAAE5LayerVMn", "A15.Material.Layer.fields"),
                             ("_$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerVMn", "A16.SDFLayer.fields"),
                             ("_$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV8ContentsO21GlassKeyFillHighlightVMn", "A17.GlassKeyFillHighlight.fields")):
            expected = bytes.fromhex(next(row[8] for row in rows if row[0] == "25G72" and row[3] == name))
            descriptor = exports[symbol]
            assert core.read(core.relative(descriptor + 16), len(expected)) == expected, (buildid, name)
            total += 1
        for symbol, name in (("_$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV05GroupD0VN", "A14.GroupLayer.fieldOffsets"),
                             ("_$s7SwiftUI8MaterialVAAE5LayerV8SDFLayerV8ContentsO21GlassKeyFillHighlightVN", "A17.GlassKeyFillHighlight.fieldOffsets")):
            expected = bytes.fromhex(next(row[8] for row in rows if row[0] == "25G72" and row[3] == name))
            assert core.read(exports[symbol] + 16, len(expected)) == expected, (buildid, name)
            total += 1
        # app.tsv A20/A23 named fields from retained SwiftUICore.extra.swift.txt, before any opaque use.
        for symbol, fields in (("_$s7SwiftUI9_ShapeSetVMn", ["elements", "smoothness"]),
                               ("_$s7SwiftUI6_GlassVMn", ["variant", "interaction", "tintColor", "options", "contentEffect"]),
                               ("_$s7SwiftUI24PlatformSystemDefinitionVMn", ["base"])):
            field_descriptor = core.relative(exports[symbol] + 16)
            stride, count = struct.unpack("<HI", core.read(field_descriptor + 10, 6))
            actual = [core.string(core.relative(field_descriptor + 16 + stride * i + 8)) for i in range(count)]
            assert actual == fields, (buildid, symbol, actual)
            total += 1
        appkit_classes = images["AppKit"].classes({"NSScrollPocket", "NSButtonBezelConfiguration", "NSThemeWidgetAquaduckVisualProvider"})
        assert "NSScrollPocket" in appkit_classes, (buildid, "AppKit classes")
        # app.tsv A33/A34/A38/A39 and the retained resolved AppKit class records: discovered offsets, exact types.
        for cls, ivar, encoding in (("NSScrollPocket", "edge", "q"), ("NSScrollPocket", "style", "q"),
                                    ("NSButtonBezelConfiguration", "_interactionState", "q"),
                                    ("NSThemeWidgetAquaduckVisualProvider", "button", "")):
            assert appkit_classes[cls][ivar] == encoding, (buildid, cls, ivar, appkit_classes[cls])
            total += 1
        # Named IMPs and declarations are Phase 1 A29-A94 rows. Check actual relative method-record type bytes.
        contracts = {
            "AppKit": """trafficLights|NSThemeWidgetAquaduckVisualProvider|updateBezelConfiguration:|Q24@0:8@16
trafficLights|NSThemeWidgetAquaduckVisualProvider|layout|v16@0:8
trafficLights|NSControl|mouseDown:|v24@0:8@16
trafficLights|NSWindow|nextEventMatchingMask:untilDate:inMode:dequeue:|@44@0:8Q16@24@32c40
trafficLights|NSThemeWidgetBezelConfiguration|buttonID|q16@0:8
trafficLights|NSThemeWidgetBezelConfiguration|isEdited|c16@0:8
trafficLights|NSThemeWidgetBezelConfiguration|isObscured|c16@0:8
trafficLights|NSButtonBezelConfiguration|interactionState|q16@0:8
pocket|NSScrollPocket|layout|v16@0:8
sidebar|NSSplitViewItem|wantsFloatingAppearance|c16@0:8
sidebar|NSSplitViewItem|_hasFloatingAppearance|c16@0:8
sidebar|NSSplitViewItem|setWantsFloatingAppearance:|v20@0:8c16
sidebar|NSImageCell|_vibrancyFilterForControlView:|@24@0:8@16
sidebar|NSTintConfiguration|_sidebarRowTintColorForSelectedRow:wantsSolarium:contentType:|@32@0:8c16c20q24
sidebar|NSTintConfiguration|_type|q16@0:8
sidebar|NSTintConfiguration|_tintColor|@16@0:8
sidebar|NSTableCellView|_updateSourceListAttributesInRowView:|v24@0:8@16
sidebar|NSView|_hasSolariumAppearance|c16@0:8
sidebar|NSTableCellView|_textFieldForStyling|@16@0:8
sidebar|NSTableCellView|_updateFont|v16@0:8
sidebar|NSWindow|_isKeyWindowIgnoringFocus|c16@0:8
sidebar|NSColor|_colorWithDynamicAlphaComponent:|@24@0:8d16
sidebarGlass|NSGlassEffectView|_variant|q16@0:8
sidebarCatalyst|NSWindow|_isSidebarFloating|c16@0:8
menuGlass|NSMenuTrackingSession|handleEvent:|c24@0:8@16
menuGlass|NSGlassEffectView|cornerRadius|d16@0:8
menuIcons|NSMenuItem|_applicableImage|@16@0:8
menuIcons|NSMenuItem|image|@16@0:8
menuIcons|NSMenuItem|_image|@16@0:8
menuIcons|NSMenuItem|_hasActionImage|c16@0:8
menuIcons|NSMenuItem|_setImage:name:imageType:resettingSize:|v44@0:8@16@24Q32c40
menuIcons|NSMenuItem|initWithCoder:|@24@0:8@16
menuIcons|NSMenuItem|encodeWithCoder:|v24@0:8@16
menuIcons|NSMenuItem|copyWithZone:|@24@0:8^{_NSZone=}16
menuIcons|NSMenu|_menuOwner|@16@0:8
menuIcons|NSMenu|isMainMenu|c16@0:8
menuIcons|NSMenu|_menuItem:didChangeImageFrom:to:|v40@0:8@16@24@32
menuIcons|NSImage|_isSymbolImage|c16@0:8
menuIcons|NSImage|_symbolName|@16@0:8
menuIcons|NSPopUpButtonCell|pullsDown|c16@0:8
toolbarPress|NSToolbarPlatterView|containedItems|@16@0:8
toolbarPress|NSToolbarItem|_itemViewer|@16@0:8
legibility|+NSCGSWindow|entangleUpdateOnFenceRight:|v20@0:8{_mach_right_send=I}16
appRecipes|NSWindow|_hasActiveAppearance|c16@0:8
windowCorners|NSThemeFrame|_getCachedWindowCornerRadius|d16@0:8
windowCorners|NSThemeFrame|_convolutionOverride|d16@0:8
windowCorners|NSThemeFrame|_effectiveStyleMask|Q16@0:8
windowCorners|NSWindow|_isAlertWindow|c16@0:8
searchField|NSSearchField|searchTextBounds|{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8
searchField|NSSearchField|searchButtonBounds|{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8
searchField|NSSearchField|cancelButtonBounds|{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8""",
            "QuartzCore": """pocket|+CAFilter|filterWithType:|@24@0:8@16
pocket|+NSValue|valueWithCAColorMatrix:|@96@0:8{CAColorMatrix=ffffffffffffffffffff}16
sidebarGlass|CALayer|setFilters:|v24@0:8@16
legibility|CAFilter|type|@16@0:8
legibility|CAFilter|name|@16@0:8
legibility|+CAContext|allContexts|@16@0:8
legibility|+CAFenceHandle|newFenceFromDefaultServer|@16@0:8
legibility|CAFenceHandle|copyPort|I16@0:8
legibility|CAFenceHandle|invalidate|v16@0:8
appRecipes|CALayer|setBounds:|v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16
appRecipes|CABackdropLayer|setScale:|v24@0:8d16
appRecipes|CABackdropLayer|scale|d16@0:8
appRecipes|CABackdropLayer|marginWidth|d16@0:8
appRecipes|CABackdropLayer|captureOnly|c16@0:8
appRecipes|CABackdropLayer|groupName|@16@0:8
toolbarPress|CAPresentationModifier|initWithKeyPath:initialValue:additive:|@36@0:8@16@24c32
toolbarPress|CAPresentationModifier|setValue:|v24@0:8@16
toolbarPress|CALayer|addPresentationModifier:|v24@0:8@16
trafficLights|CASDFLayer|setEffect:|v24@0:8@16
trafficLights|CASDFLayer|setEffectOffset:|v24@0:8d16
trafficLights|CASDFElementLayer|setMode:|v24@0:8@16
trafficLights|CASDFElementLayer|setOperation:|v24@0:8@16
trafficLights|CASDFFillEffect|setColor:|v24@0:8^{CGColor=}16
trafficLights|CASDFShadowEffect|setColor:|v24@0:8^{CGColor=}16
trafficLights|CASDFShadowEffect|setRadius:|v24@0:8d16
trafficLights|CASDFShadowEffect|setOffset:|v32@0:8{CGSize=dd}16
trafficLights|CASDFGlassHighlightEffect|setColor:|v24@0:8^{CGColor=}16
trafficLights|CASDFGlassHighlightEffect|setAngle:|v24@0:8d16
trafficLights|CASDFGlassHighlightEffect|setSpread:|v24@0:8d16
trafficLights|CASDFGlassHighlightEffect|setHeight:|v24@0:8d16
trafficLights|CASDFGlassHighlightEffect|setCurvature:|v24@0:8d16
trafficLights|CASDFGlassHighlightEffect|setAmount:|v24@0:8d16
trafficLights|CASDFGlassHighlightEffect|setGlobal:|v20@0:8B16""",
            "ExtensionFoundation": """appex|_EXLaunchConfiguration|additionalEnvironmentVariables|@16@0:8
appex|_EXHostConfiguration|additionalEnvironmentVariables|@16@0:8
appex|_EXLaunchConfiguration|encodeWithCoder:|v24@0:8@16
appex|_EXLaunchConfiguration|setAdditionalEnvironmentVariables:|v24@0:8@16""",
            "RunningBoardServices": """appex|RBSLaunchContext|setEnvironment:|v24@0:8@16
appex|RBSLaunchContext|_setAdditionalEnvironment:|v24@0:8@16""",
            "AuthKit": """settingsMoof|+AKURLBag|sharedBag|@16@0:8
settingsMoof|AKURLBag|configurationValueForKey:fromCache:completion:|v36@0:8@16c24@?28""",
            "SwiftUI": """settingsSlider|_TtC7SwiftUI17HostingScrollView|wantsForwardedScrollEventsForAxis:|c24@0:8q16
settingsSlider|_TtC7SwiftUI17HostingScrollView|scrollWheel:|v24@0:8@16""",
            "VoiceMemos": """voiceMemosWaveform|VMAudioRecorderImp|activityWaveformProcessor|@16@0:8
voiceMemosWaveform|VMAudioRecorderImp|setActivityWaveformProcessor:|v24@0:8@16
voiceMemosWaveform|VMAudioRecorderImp|monitorRecordingTime:duration:|c32@0:8o^d16o^d24
voiceMemosWaveform|VMAudioRecorderImp|stopRecording|c16@0:8
voiceMemosWaveform|RCActivityWaveformProcessor|prepareToProcessWithFormat:audioTime:punchInTime:|v40@0:8@16@24d32
voiceMemosWaveform|RCActivityWaveformProcessor|availableRangeEnd|d16@0:8
voiceMemosWaveform|RCActivityWaveformProcessor|recordingStartTime|d16@0:8
voiceMemosWaveform|RCActivityWaveformProcessor|punchInTime|d16@0:8
voiceMemosWaveform|RCActivityWaveformDataProvider|initWithWaveformProcessor:|@24@0:8@16
voiceMemosWaveform|RCActivityWaveformDataProvider|amplitudeForSliceWithTimeRange:fullTimeRangeSampled:|d40@0:8{?=dd}16*32""",
            "UIKitCore": """sidebarCatalyst|_UIFloatingTabBarPlatformMetrics_GlassMac|init|@16@0:8
sidebarCatalyst|_UIFloatingTabBarPlatformMetrics|setSupportsFloatingSidebar:|v20@0:8c16
sidebarCatalyst|_UISidebarPlatformMetrics_Floating_Mac|init|@16@0:8
sidebarCatalyst|_UISidebarPlatformMetrics|setFallbackCornerRadius:|v24@0:8d16
sidebarCatalyst|_UISidebarPlatformMetrics|setPlatterInsets:|v48@0:8{NSDirectionalEdgeInsets=dddd}16
sidebarCatalyst|_UISplitViewControllerAdaptiveImpl|_layoutColumnViewForColumn:layout:|v32@0:8@16@24
sidebarCatalyst|_UISplitViewControllerAdaptiveImpl|primaryBackgroundStyle|q16@0:8
sidebarCatalyst|_UISplitViewControllerAdaptivePanelLayout|backgroundStyleForSplitViewControllerColumn:|q24@0:8q16"""}
        feature_checks = {}
        for image_name, lines in contracts.items():
            image = images[image_name]
            symbols = image.symbols()
            checks = []
            for line in lines.splitlines():
                feature, cls, selector, expected = line.split("|")
                sign = "+" if cls.startswith("+") else "-"
                cls = cls.lstrip("+")
                if "__objc_methlist" not in image.sections:
                    image.class_methods(cls, sign == "+")
                candidates = {address for symbol, address in symbols.items()
                              if symbol.startswith(sign + "[" + cls + " ") and symbol.endswith(" " + selector + "]")
                              or symbol.startswith(sign + "[" + cls + "(") and symbol.endswith(" " + selector + "]")}
                if not candidates:
                    # Swift ObjC thunks need not have an ObjC-named nlist entry. Verify the owning class list itself.
                    methods = image.class_methods(cls, sign == "+")
                    row_class = "HostingScrollView" if cls == "_TtC7SwiftUI17HostingScrollView" else cls
                    anchors = {int(row[5], 16) for row in ownrows if row[1].endswith(image_name)
                               and (("[" + cls + " " + selector + "]") in row[3] or (row_class + "." + selector) in row[3])
                               and row[5] != "-"}
                    candidates = {address for address in anchors if methods.get(address) == expected}
                assert len(candidates) == 1, (buildid, image_name, cls, selector, candidates,
                                              image.class_methods(cls, sign == "+") if not candidates else {})
                checks.append((feature, selector, candidates.pop(), expected))
            types = image.method_types({check[2] for check in checks})
            for feature, selector, address, expected in checks:
                assert types.get(address) == expected, (buildid, image_name, feature, selector, types.get(address), expected)
                if buildid == "25G72":
                    print(f"EVIDENCE {image_name} {selector} type={image.type_addresses[address]:#x} bytes={(expected.encode() + bytes(1)).hex()}")
                feature_checks[feature] = feature_checks.get(feature, 0) + 1
                total += 1
        for feature, count in sorted(feature_checks.items()):
            print(f"OK  {buildid} {feature} {count} actual ObjC contracts on")
        for image_name, required in (("SkyLight", ("SLSMainConnectionID", "SLSCoordinatedLocalNotificationCenter", "SLSRegisterNotifyProc", "SLSCopyCoordinatedDistributedNotificationFencePort", "SLSPostCoordinatedDistributedNotificationFenced")),
                                     ("HIServices", ("_AXInterfaceSetReduceTransparencyEnabled",))):
            available = images[image_name].exports()
            assert all("_" + symbol in available for symbol in required), (buildid, image_name, "C exports")
            total += len(required)
        # app.tsv A81 direct descriptor / six resilient witnesses, A95 six PDF renditions.
        appearance = plistlib.loads(resource(build, "Library/ExtensionKit/Extensions/Appearance.appex/Contents/Info.plist").read_bytes())
        assert appearance["CFBundleIdentifier"] == "com.apple.Appearance-Settings.extension"
        assert appearance["EXAppExtensionAttributes"]["EXExtensionPointIdentifier"] == "com.apple.Settings.extension.ui"
        catalog = resource(build, "Library/PrivateFrameworks/DesignLibrary.framework/Versions/A/Resources/Assets.car")
        assetrow = next(row for row in ownrows if row[3] == "A95.DesignLibrary.Assets.car.WindowControls")
        assert hashlib.sha256(catalog.read_bytes()).hexdigest().startswith(assetrow[8]), (buildid, "A95 hash")
        info = json.loads(subprocess.check_output(["/usr/bin/assetutil", "--info", str(catalog)]))
        names = {entry.get("Name") for entry in info}
        assert all("WindowControls/" + name in names for name in ("Close", "CloseUnsaved", "Minimize", "Zoom", "FullScreenEnter", "FullScreenExit")), (buildid, "A95 assets")
        print(f"OK  {buildid} settingsSlider Appearance identity/conformance and trafficLights 6 glyph assets on")
        total += 8
        # app.tsv A06-A12/A27 full records: signature counts and every requirement flag/order.
        protocols = [
            ("A06", "_$s7SwiftUI19CoreInteractionViewMp", 2, [8, 7, 2, 19, 20, 22, 17, 17, 17]),
            ("A07", "_$s7SwiftUI28CoreInteractionRepresentableMp", 2, [8, 7, 1, 17, 17]),
            ("A08", "_$s7SwiftUI16MaterialProviderMp", 1, [0, 17, 17, 17, 17, 17]),
            ("A09", "_$s7SwiftUI28_Material_CustomFillProviderMp", 1, [0, 17, 17, 17]),
            ("A10", "_$s7SwiftUI12SerializableMp", 0, [17, 1]),
            ("A11", "_$s7SwiftUI13ColorProviderMp", 2, [0, 0, 19, 17, 17, 17, 19, 19, 19, 17]),
            ("A27", "_$s7SwiftUI4ViewMp", 1, [8, 7, 1, 1, 1, 19])]
        # app.tsv A06-A11/A27 full records plus each exported Tq/Tn/Tl/Tb anchor: exact semantic slot order.
        requirement_names = {
            "A06": ["$s7SwiftUI19CoreInteractionViewP7ContentAC_AA0cD13RepresentableTn", "$s7Content7SwiftUI19CoreInteractionViewPTl",
                    "$s7SwiftUI19CoreInteractionViewP16coreInteractionsxAA0cd13RepresentableG5ProxyV_tcfCTq",
                    "$s7SwiftUI19CoreInteractionViewP16coreInteractionsAA0cd13RepresentableG5ProxyVvgTq",
                    "$s7SwiftUI19CoreInteractionViewP16coreInteractionsAA0cd13RepresentableG5ProxyVvsTq",
                    "$s7SwiftUI19CoreInteractionViewP16coreInteractionsAA0cd13RepresentableG5ProxyVvMTq",
                    "$s7SwiftUI19CoreInteractionViewP07coreAddD0yyyXlFTq", "$s7SwiftUI19CoreInteractionViewP010coreRemoveD0yyyXlFTq",
                    "$s7SwiftUI19CoreInteractionViewP34coreSetParentGestureContainerProxyyyAA0cdehijK0VFTq"],
            "A07": ["$s7SwiftUI28CoreInteractionRepresentableP0D4ViewAC_AA0cdF0Tn", "$s15InteractionView7SwiftUI04CoreA13RepresentablePTl",
                    "$s7SwiftUI28CoreInteractionRepresentableP13appendFeature2toyAA0cdeG11BufferProxyVz_tFZTq",
                    "$s7SwiftUI28CoreInteractionRepresentableP18appendInteractions2toyAA0cdeG5ProxyVz_tFTq",
                    "$s7SwiftUI28CoreInteractionRepresentableP06updateD0_3tagyyXl_SitFTq"],
            "A08": ["$s7SwiftUI16MaterialProviderPSHTb", "$s7SwiftUI16MaterialProviderP13resolveLayers2inSayAA0C0VAAE5LayerVGAgAE7ContextV_tFTq",
                    "$s7SwiftUI16MaterialProviderP22resolveForegroundStyle5level2inAA0C0VAAE0fG0VSgSi_AhAE7ContextVtFTq",
                    "$s7SwiftUI16MaterialProviderP20resolveAdaptiveColor_2inAA0C0VAAE15ForegroundStyleVAA0G0VAAE11ResolvedHDRV_AgAE7ContextVtFTq",
                    "$s7SwiftUI16MaterialProviderP21foregroundEnvironment_3foryAA0F6ValuesVz_AA0C0VtFTq",
                    "$s7SwiftUI16MaterialProviderP22resolveBackgroundStyle5level2inAA0C0VAAE010ForegroundG0VSgSi_AhAE7ContextVtFTq"],
            "A09": ["$s7SwiftUI28_Material_CustomFillProviderPSQTb", "$s7SwiftUI28_Material_CustomFillProviderP11makeCALayerSo0H0CSgyFTq",
                    "$s7SwiftUI28_Material_CustomFillProviderP13updateCALayeryySo0H0CFTq", "$s7SwiftUI28_Material_CustomFillProviderP4draw2in6boundsyAA15GraphicsContextVz_So6CGRectVtFTq"],
            "A10": ["$s7SwiftUI12SerializableP9serialize2toys7Encoder_p_tKFTq", "$s7SwiftUI12SerializableP11deserialize4fromxs7Decoder_p_tKFZTq"],
            "A11": ["$s7SwiftUI13ColorProviderPSHTb", "$s7SwiftUI13ColorProviderPAA12SerializableTb", "$s7SwiftUI13ColorProviderP3tagAA0C0VAAE0D3TagOvgTq",
                    "$s7SwiftUI13ColorProviderP7resolve2inAA0C0V8ResolvedVAA17EnvironmentValuesV_tFTq", "$s7SwiftUI13ColorProviderP10resolveHDR2inAA0C0VAAE08ResolvedF0VAA17EnvironmentValuesV_tFTq",
                    "$s7SwiftUI13ColorProviderP5apply5color2toyAA0C0V_AA012_ShapeStyle_H0VztFTq", "$s7SwiftUI13ColorProviderP06staticC0So10CGColorRefaSgvgTq",
                    "$s7SwiftUI13ColorProviderP03kitC0yXlSgvgTq", "$s7SwiftUI13ColorProviderP16colorDescriptionSSvgTq", "$s7SwiftUI13ColorProviderP7opacity2at11environmentSfSi_AA17EnvironmentValuesVtFTq"],
            "A27": ["$s7SwiftUI4ViewP4BodyAC_AaBTn", "$s4Body7SwiftUI4ViewPTl", "$s7SwiftUI4ViewP05_makeC04view6inputsAA01_C7OutputsVAA11_GraphValueVyxG_AA01_C6InputsVtFZTq",
                    "$s7SwiftUI4ViewP05_makeC4List4view6inputsAA01_cE7OutputsVAA11_GraphValueVyxG_AA01_cE6InputsVtFZTq",
                    "$s7SwiftUI4ViewP14_viewListCount6inputsSiSgAA01_ceF6InputsV_tFZTq", "$s7SwiftUI4ViewP4body4BodyQzvgTq"]}
        for unit, symbol, signatures, flags in protocols:
            address = exports[symbol]
            assert struct.unpack("<II", core.read(address + 12, 8)) == (signatures, len(flags)), (buildid, unit)
            actual = [struct.unpack("<I", core.read(address + 24 + signatures * 12 + i * 8, 4))[0] for i in range(len(flags))]
            assert actual == flags, (buildid, unit, actual)
            for index, requirement in enumerate(requirement_names[unit]):
                assert exports["_" + requirement] == address + 24 + signatures * 12 + index * 8, (buildid, unit, requirement, "anchor order")
            print(f"OK  {buildid} {unit} protocol count/order on")
            total += 1
        descriptor = exports["_$s7SwiftUI34PlatformGlassInteractionDefinitionCMn"]
        assert struct.unpack("<II", core.read(descriptor + 44, 8)) == (10, 4), (buildid, "A12")
        total += 1
        # app.tsv A23/A24 scalar rows, including grouped all-seven rows on the nine other builds.
        for symbol, size, stride in (("_$s7SwiftUI24PlatformSystemDefinitionVN", 1, 1),
                                     ("_$s7SwiftUI29PlatformGlassInteractionProxyVN", 24, 24),
                                     ("_$s7SwiftUI31PlatformGlassInteractionContextVN", 200, 200),
                                     ("_$s7SwiftUI45CoreInteractionRepresentableInteractionsProxyVN", 8, 8),
                                     ("_$s7SwiftUI46CoreInteractionRepresentableFeatureBufferProxyVN", 16, 16),
                                     ("_$s7SwiftUI46CoreInteractionViewParentGestureContainerProxyVN", 32, 32),
                                     ("_$s7SwiftUI6_GlassVN", 41, 48),
                                     ("_$s7SwiftUI5ColorVAAE11ProviderTagON", 8, 8)):
            metadata = exports[symbol]
            witness = core.pointer(metadata - 8)
            assert struct.unpack("<QQ", core.read(witness + 0x40, 16)) == (size, stride), (buildid, symbol)
            total += 1
        # Every standalone/grouped scalar VWT row is checked at its recorded image-relative mapped address.
        for row in ownrows:
            if "VWT" not in row[3] or row[1] not in {"SwiftUICore", "SwiftUI"} or row[5] == "-":
                continue
            if "SystemColorType.tag+" in row[3]:
                continue
            expected = bytes.fromhex(row[8])
            assert images[row[1]].read(int(row[5], 16), 16) == expected[:16], (buildid, row[3])
            total += 1
        for unit, image in (("A01.SidebarRow_Mac.closure", "SwiftUI"), ("A02.MacEngineeringSearchField.pocketJe", "DesignLibrary")):
            row = next(row for row in ownrows if row[3] == unit)
            address = int(row[5], 16)
            expected = bytes.fromhex(row[8])
            if image == "SwiftUI":
                # app.tsv A01 all 10 rows: first 24 bytes including E8; rel32 operand is masked.
                expected = expected[:28]
                assert address == exports["_$s7SwiftUI15SensoryFeedbackV7releaseyA2C07ReleaseD0VFZ"] + 0x620
                assert patch_guard(images[image], address, expected, 4), (buildid, unit)
                assert not patch_guard(images[image], address, b"\0" + expected[1:], 4)
            else:
                # app.tsv A02 all 10 rows: exact 19-byte guard starts 13 bytes before TEXT+0x84678.
                assert address - images[image].segments["__TEXT"][0] == 0x84678
                assert patch_guard(images[image], address - 13, expected), (buildid, unit)
                assert not patch_guard(images[image], address - 13, b"\0" + expected[1:])
            uuid = images[image].uuid
            images[image].uuid = bytes(16)
            assert patch_guard(images[image], address if image == "SwiftUI" else address - 13, expected, 4 if image == "SwiftUI" else 0)
            images[image].uuid = uuid
            print(f"OK  {buildid} {unit} on, wrong bytes off, UUID independent")
            total += 1
        # app.tsv A28 rows 56/144/369/464/559/654/749/844/939/1034.
        style = "_$s7SwiftUI24ToolbarControlGroupStyleVMa" in exports
        assert style == (buildid not in {"25F71", "25F80", "25F84"}), (buildid, "A28")
        print(f"OK  {buildid} {len(need)} imports; A28 {'on' if style else 'off (missing optional export)'}")
        print(f"OK  {buildid} flex/flexGlassButton/sidebarIcon Swift layout, field order and protocol contracts on")
        total += 2
    print(f"TOTAL: {total} offline APP checks passed across {len(builds)} builds")


if __name__ == "__main__":
    main()
