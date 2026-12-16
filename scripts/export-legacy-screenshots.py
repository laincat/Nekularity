#!/usr/bin/env python3
"""Validate xcresulttool's attachment export and name each PNG by screen ID."""

import argparse
import csv
import json
from pathlib import Path
import re
import shutil


CATALOG = Path(__file__).resolve().parents[1] / "UIKit/ScreenCatalog.swift"
# XCTest inserts an index and UUID before the final extension. For dotted
# screen IDs the last component becomes that extension (e.g. bangumi_0_UUID.detail).
XCTEST_SUFFIX = re.compile(r"_\d+_[0-9a-fA-F-]{36}(?=\.[^.]+$)")
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def export(attachments, output):
    screens = dict(re.findall(r'\.init\(id: "([^"]+)"[^\n]*\n[^\n]*source: "([^"]+)"',
                              CATALOG.read_text(encoding="utf-8")))
    if len(screens) != 53:
        raise SystemExit(f"Expected 53 catalog screens, found {len(screens)}")

    manifest = json.loads((attachments / "manifest.json").read_text(encoding="utf-8"))
    screenshots = {}
    for test in manifest:
        for attachment in test["attachments"]:
            name = attachment.get("suggestedHumanReadableName", "")
            if not name.startswith("baseline-"):
                continue
            screen = XCTEST_SUFFIX.sub("", name[len("baseline-"):]).removesuffix(".png")
            if screen not in screens or screen in screenshots:
                raise SystemExit(f"Unexpected or duplicate screen attachment: {name}")
            image = attachments / attachment["exportedFileName"]
            with image.open("rb") as data:
                if data.read(len(PNG_SIGNATURE)) != PNG_SIGNATURE:
                    raise SystemExit(f"Attachment is not a PNG: {name}")
            screenshots[screen] = (image, test["testIdentifier"])

    missing = screens.keys() - screenshots.keys()
    if missing:
        raise SystemExit(f"Missing {len(missing)} baseline screens: {', '.join(sorted(missing))}")

    output.mkdir(parents=True, exist_ok=False)
    with (output / "screens.tsv").open("w", encoding="utf-8", newline="") as manifest_file:
        writer = csv.writer(manifest_file, delimiter="\t", lineterminator="\n")
        writer.writerow(("Screen", "SwiftUI source", "Screenshot", "XCTest"))
        for screen, source in screens.items():
            image, test = screenshots[screen]
            name = f"{screen}.png"
            shutil.copyfile(image, output / name)
            writer.writerow((screen, f"App/{source}", name, test))
    print(f"Verified {len(screenshots)} SwiftUI screenshots against {CATALOG.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("attachments", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    export(args.attachments, args.output)
