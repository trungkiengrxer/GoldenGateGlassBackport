#!/usr/bin/env python3
"""Retain I12/I13/I20 historical client assertions outside the generic island suite."""
import csv
import importlib.util
import json
import os
from pathlib import Path
import sys

REPO = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("island_offline", REPO / "island/tests/multi-build-offline-test.py")
host = importlib.util.module_from_spec(spec)
spec.loader.exec_module(host)


def is_client_row(row):
    return any(group in row["note"] for group in ("I12", "I13", "I20")) or row["name"].startswith("I20.")


def action_resource(build_root):
    found = list((build_root / "bin").glob("**/VoiceMemos.app/Contents/Resources/Metadata.appintents/extract.actionsdata"))
    if found:
        return found[0]
    if build_root.name == "macos26.6-25G72" and host.host_reference():
        return Path("/System/Applications/VoiceMemos.app/Contents/Resources/Metadata.appintents/extract.actionsdata")
    raise AssertionError(f"missing extracted action metadata {build_root.name}")


def verify_action(data):
    action = json.loads(data)["actions"]["StopRecording"]
    assert action["identifier"] == "StopRecording" and action["mangledTypeName"] == "10VoiceMemos13StopRecordingV"
    assert action["openAppWhenRun"] is False and action["authenticationPolicy"] == 0


def main():
    apple_bin = Path(os.environ.get("GG_APPLE_BIN", REPO / "apple-bin"))
    if not apple_bin.is_dir():
        print("SKIP: apple-bin/ not present (client contracts)")
        return 0
    with (REPO / "docs/multi-build/island.tsv").open() as source:
        rows = list(csv.DictReader(source, delimiter="\t"))
    # Same literal signatures as the former island test, now owned by the client regressions.
    host.METHODS.update({
        "initWithIdentifier:mangledTypeName:openAppWhenRun:parameters:": "@44@0:8@16@24c32@36",
        "initWithLinkAction:bundleIdentifier:runSource:": "@40@0:8@16@24q32",
        "setDelegate:": "v24@0:8@16", "start": "v16@0:8",
    })
    failures, total = [], 0
    builds = [root for root in sorted(apple_bin.glob("macos26.*-*")) if not root.name.endswith("-supplemental")]
    if not builds:
        failures.append("apple-bin exists but no retained builds found")
    for build_root in builds:
        build = build_root.name.rsplit("-", 1)[1]
        selected = [row for row in rows if row["build"] == build and is_client_row(row)]
        if not selected:
            failures.append(f"{build}: missing client evidence")
        images = {}
        before = len(failures)
        for row in selected:
            try:
                if row["addr_build"].startswith("0x"):
                    name = row["image"]
                    if name not in images:
                        images[name] = host.Image(host.actual_image(build_root, apple_bin, name))
                    image = images[name]
                    assert image.uuid == row["image_uuid"], "image UUID differs from evidence"
                    total += host.verify_row(row, image)
                elif row["name"].startswith("I20.VoiceMemos.StopRecording"):
                    verify_action(action_resource(build_root).read_bytes())
                    total += 1
                    try:
                        verify_action(b'{"actions":{"StopRecording":{}}}')
                        failures.append(f"{build}: changed action resource accepted")
                    except (AssertionError, KeyError):
                        total += 1
                    independent = next(item for item in rows if item["build"] == build and item["name"] == "-[CALayerHost contextId]")
                    quartz = host.Image(host.actual_image(build_root, apple_bin, "QuartzCore"))
                    total += host.verify_row(independent, quartz)
            except (AssertionError, ValueError, KeyError, OSError) as error:
                failures.append(f"{build} {row['name']}: {error}")
        print(f"{'OK  ' if len(failures) == before else 'FAIL'} clientOffline.{build}.historicalStopContracts")
    for failure in failures:
        print("FAIL " + failure)
    print(f"client offline checks: {total}, failures: {len(failures)}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
