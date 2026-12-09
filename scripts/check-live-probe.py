#!/usr/bin/env python3
"""Checks the app's own record of a live-source run.

    python3 scripts/check-live-probe.py PROBE_LOG KEY [KEY ...]

A UI test can see a result card and a drawn page; it cannot see that Core
answered with 18 results, that the chapter listed 24 pages, or that the first
page decoded at 1200x1800 from 214 KB. The app writes those numbers to
`Documents/source-probe.log` when the tests launch it with `NK_SOURCE_PROBE=1`
(see `App/SourceProbe.swift`), and this is what turns that file into a verdict.

For every key it requires, in this order:

    step=install      the script installed through 漫画源 → 添加
    step=search       results > 0
    step=detail       the page loaded (chapters may be 0: a comic without a
                      chapter list is one reading unit)
    step=chapter      pages > 0
    step=decode       kind=page, px > 0 and bytes > 0

Anything missing, or with a zero where a count has to be positive, fails the
run with the lines it did find. Times are printed whatever the verdict, because
"which step is slow" is the other thing this file is for.
"""

import re
import sys

STEPS = ("install", "search", "detail", "chapter", "decode")


def parse(path):
    """{line number: (source, step, fields)} in file order."""
    rows = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for number, line in enumerate(f, 1):
            line = line.strip()
            if not line.startswith("step="):
                continue
            fields = dict(re.findall(r"(\w+)=([^\s]+)", line))
            rows.append((number, line, fields))
    return rows


def number(fields, name):
    value = fields.get(name, "")
    digits = re.sub(r"[^0-9]", "", value.split("x")[0])
    return int(digits) if digits else None


def reporting(text, fields):
    """`-failed` rows are the reason a step is missing; they are not a step."""
    step = text.split("=", 1)[1].split()[0]
    return step


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    path, keys = argv[1], argv[2:]
    try:
        rows = parse(path)
    except FileNotFoundError:
        print(f"check-live-probe: no such file: {path}", file=sys.stderr)
        print("  the app writes it only when launched with NK_SOURCE_PROBE=1", file=sys.stderr)
        return 2

    problems = []
    for key in keys:
        mine = [(n, line, f) for n, line, f in rows if f.get("source") == key]
        print(f"== {key}")
        if not mine:
            problems.append(f"{key}: the probe recorded nothing for this source")
            print("   (no lines)")
            continue
        for number_, line, fields in mine:
            mark = ""
            step = reporting(line, fields)
            if step == "search" and not (number(fields, "results") or 0) > 0:
                mark = "  <- no results"
                problems.append(f"{key}: search returned no results")
            if step == "chapter" and not (number(fields, "pages") or 0) > 0:
                mark = "  <- no pages"
                problems.append(f"{key}: the chapter listed no pages")
            if step == "decode":
                if fields.get("kind") != "page":
                    # A cover proves the network, not that a chapter's pages
                    # arrived; it is printed and not counted.
                    mark = "  (cover)"
                else:
                    width, height = fields.get("px", "0x0").split("x")
                    if not (int(width) > 0 and int(height) > 0):
                        mark = "  <- did not decode to a size"
                        problems.append(f"{key}: a page decoded to {fields.get('px')}")
                    if not (number(fields, "bytes") or 0) > 0:
                        mark = "  <- no bytes"
                        problems.append(f"{key}: a page decoded from no bytes")
            print(f"   {step:<9} {line}{mark}")

        seen = {reporting(line, f) for _, line, f in mine}
        for step in STEPS:
            if step in seen:
                continue
            # A comic without a chapter list still reads; `chapter` covers both.
            problems.append(f"{key}: the probe has no {step} step")
        if not any(reporting(line, f) == "decode" and f.get("kind") == "page" for _, line, f in mine):
            problems.append(f"{key}: no chapter page decoded")

    if problems:
        sys.stdout.flush()
        print("\ncheck-live-probe: failed", file=sys.stderr)
        for problem in problems:
            print(f"  {problem}", file=sys.stderr)
        return 1
    print(f"\ncheck-live-probe: {len(keys)} sources read end to end")
    sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
