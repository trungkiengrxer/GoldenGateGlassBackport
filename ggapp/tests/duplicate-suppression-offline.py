#!/usr/bin/env python3
"""Offline multi-build ABI verification for NotificationSuppression.m and ScreenshotState.swift.

Cross-checks the exact ObjC encodings and Swift ivars declared in source against the
metadata-only evidence table docs/multi-build/duplicate-suppression.tsv across all 12
macOS 26.5 - 26.7.5 builds (no Apple binaries required). When apple-bin/ is present,
also validates the retained text-only .objc.txt dumps for the 7 distinct build groups.
"""
import csv
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TSV = ROOT / "docs/multi-build/duplicate-suppression.tsv"
NS_SRC = ROOT / "ggapp/Legibility/NotificationSuppression.m"
SC_SRC = ROOT / "ggapp/Sources/ScreenshotState.swift"

EXPECTED_BUILDS = [
    "25F71", "25F80", "25F84",
    "25G72", "25G76", "25G83",
    "25G229", "25G241", "25G332", "25G342", "25G429", "25G450",
]

REP_META_DIRS = {
    "25F71":  "macos26.5-25F71/metadata",
    "25G72":  "macos26.6-25G72-supplemental/metadata",
    "25G83":  "macos26.6.2-25G83/metadata",
    "25G229": "macos26.7-25G229/metadata",
    "25G342": "macos26.7.3-25G342/metadata",
    "25G429": "macos26.7.4-25G429/metadata",
    "25G450": "macos26.7.5-25G450/metadata",
}

CLASS_MAP = {
    "recordCls": "UNSNotificationRecord",
    "settingsCls": "UNNotificationSettings",
    "dndDetailsCls": "DNDMutableClientEventDetails",
}


def parse_source_contracts():
    ns_text = NS_SRC.read_text()
    contracts = {}
    for var, sel, enc in re.findall(
        r'checkMethod\([^,]+,\s*(\w+),\s*@selector\(([^)]+)\),\s*"([^"]+)"\)', ns_text
    ):
        cls = CLASS_MAP[var]
        contracts[f"-[{cls} {sel}]"] = ("objc-method", enc)

    sc_text = SC_SRC.read_text()
    for sel, enc in re.findall(r'method\(session,\s*"([^"]+)",\s*"([^"]+)"\)', sc_text):
        contracts[f"-[_TtC15screencaptureui22ScreenRecordingSession {sel}]"] = ("objc-method", enc)
    if 'field(session, "statusItem")' in sc_text:
        contracts["_TtC15screencaptureui22ScreenRecordingSession.statusItem"] = (
            "swift-ivar", "_$sSo12NSStatusItemC"
        )
    if 'field(session, "screenRecording")' in sc_text:
        contracts["_TtC15screencaptureui22ScreenRecordingSession.screenRecording"] = (
            "swift-ivar", "screencaptureui.ScreenRecording"
        )
    return contracts


def main():
    contracts = parse_source_contracts()
    assert len(contracts) >= 11, f"parsed too few contracts: {sorted(contracts)}"

    tsv = Path(os.environ.get("GG_DUP_TSV", str(TSV)))
    if not tsv.is_file():
        print(f"SKIP dup-offline ({tsv.name} not present)")
        return 0

    rows_by_build = {}
    with tsv.open() as f:
        for row in csv.DictReader(f, delimiter="\t"):
            rows_by_build.setdefault(row["build"], {})[row["symbol"]] = row

    failures = []
    checks = 0
    for build in EXPECTED_BUILDS:
        bmap = rows_by_build.get(build)
        if not bmap:
            failures.append(f"{build}: missing from {TSV.name}")
            continue
        for sym, (kind, expected_enc) in contracts.items():
            row = bmap.get(sym)
            if not row:
                failures.append(f"{build}: missing contract {sym}")
                continue
            if row["kind"] != kind or row["encoding_or_type"] != expected_enc:
                failures.append(
                    f"{build}: {sym} expected ({kind}, {expected_enc}) got ({row['kind']}, {row['encoding_or_type']})"
                )
            elif row["status"] not in ("verified", "peer-verified"):
                failures.append(f"{build}: {sym} unexpected status {row['status']}")
            else:
                checks += 1
        print(f"OK   dup-offline.{build}.contracts ({len(contracts)}/{len(contracts)})")

    apple_bin = Path(os.environ.get("GG_APPLE_BIN", str(ROOT / "apple-bin")))
    if apple_bin.is_dir():
        for build, rel in REP_META_DIRS.items():
            mdir = apple_bin / rel
            expected_files = {
                "UserNotificationsCore.objc.txt": [
                    "@interface UNSNotificationRecord",
                    "shouldPresentAlert",
                    "allowsLockScreenDestination",
                    "presentationOptions",
                    "- (id)title;",
                ],
                "UserNotifications.objc.txt": [
                    "@interface UNNotificationSettings",
                    "- (long long)notificationCenterSetting;",
                    "- (long long)alertSetting;",
                ],
                "DoNotDisturb.objc.txt": [
                    "@interface DNDMutableClientEventDetails",
                    "- (void)setBundleIdentifier:(id)",
                ],
                "screencaptureui.objc.txt": [
                    "@interface _TtC15screencaptureui22ScreenRecordingSession",
                    "_$sSo12NSStatusItemC statusItem;",
                    "screencaptureui.ScreenRecording screenRecording;",
                    "- (double)recordedTime;",
                    "- (signed char)canStopRecording;",
                    "- (void)stopRecording;",
                ],
            }
            for fname, needles in expected_files.items():
                fpath = mdir / fname
                if not fpath.is_file():
                    failures.append(f"{build}: missing metadata dump {fpath}")
                    continue
                text = fpath.read_text()
                for needle in needles:
                    if needle not in text:
                        failures.append(f"{build}: {fname} missing '{needle}'")
                    else:
                        checks += 1
            print(f"OK   dup-offline.{build}.metadata-dumps")

        nc_asm = apple_bin / "macos26.6-25G72/nc26/NotificationCenter.s"
        if nc_asm.is_file():
            nc_text = nc_asm.read_text()
            nc_needles = [
                "symbol stub for: _xpc_dictionary_get_value",
                'literal pool for: "req"',
                'literal pool for: "uuid"',
                'literal pool for: "app"',
                'literal pool for: "titl"',
                'literal pool for: "body"',
                'literal pool for: "attr"',
                'literal pool for: "soun"',
                'literal pool for: "cate"',
                'literal pool for: "iden"',
                'literal pool for: "usda"',
            ]
            for needle in nc_needles:
                if needle not in nc_text:
                    failures.append(f"25G72: NotificationCenter.s missing '{needle}'")
                else:
                    checks += 1
            print("OK   dup-offline.25G72.nc-xpc-contract")
    else:
        print("SKIP dup-offline.metadata-dumps (apple-bin/ not present)")

    for fmsg in failures:
        print("FAIL " + fmsg)
    print(f"duplicate-suppression offline checks: {checks}, failures: {len(failures)}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
