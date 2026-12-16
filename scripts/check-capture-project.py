#!/usr/bin/env python3
"""Validate generated capture sources and Debug compiler conditions before build.
Usage: python3 scripts/check-capture-project.py Nekularity.xcodeproj/project.pbxproj
"""

from pathlib import Path
import re
import sys

ENTRY = "BaselineApp.swift"
ROOT = "CaptureBaselineRoot.swift"
SHIPPING = "NekularityApp.swift"


def target_setting(text, target, configuration, setting):
    target_match = re.search(
        rf'buildConfigurationList = (\w+) /\* Build configuration list for PBXNativeTarget "{re.escape(target)}" \*/;', text)
    if not target_match:
        return None
    list_id = target_match.group(1)
    config_list = re.search(
        rf'\b{list_id} /\* Build configuration list for PBXNativeTarget "{re.escape(target)}" \*/ = \{{.*?buildConfigurations = \((.*?)\);', text, re.S)
    if not config_list:
        return None
    for config_id, name in re.findall(r'(\w+) /\* ([^*]+) \*/', config_list.group(1)):
        if name.strip() != configuration:
            continue
        block = re.search(
            rf'\b{config_id} /\* {re.escape(configuration)} \*/ = \{{\s*isa = XCBuildConfiguration;.*?name = {re.escape(configuration)};\s*\}};', text, re.S)
        if not block:
            return None
        value = re.search(rf'\b{re.escape(setting)} = (?:"([^"]*)"|([^;]*));', block.group(0))
        return None if not value else (value.group(1) if value.group(1) is not None else value.group(2)).strip()
    return None


def check_debug(text, problems):
    for target in ("Nekularity", "NekularityUITests"):
        debug = target_setting(text, target, "Debug", "SWIFT_ACTIVE_COMPILATION_CONDITIONS") or ""
        if not re.search(r'(?<![\w])DEBUG(?![\w])', debug):
            problems.append(f"{target} Debug SWIFT_ACTIVE_COMPILATION_CONDITIONS lacks DEBUG (found {debug!r})")
        release = target_setting(text, target, "Release", "SWIFT_ACTIVE_COMPILATION_CONDITIONS") or ""
        if re.search(r'(?<![\w])DEBUG(?![\w])', release):
            problems.append(f"{target} Release unexpectedly defines DEBUG ({release!r})")


def compiled_sources(text):
    # A file reference alone does not compile a symbol: require both the build
    # file declaration and membership in the actual Sources build phase.
    declared = set(re.findall(r'/\* ([\w.+-]+\.swift) in Sources \*/ = \{\s*isa = PBXBuildFile;', text))
    phases = re.findall(r'isa = PBXSourcesBuildPhase;.*?files = \((.*?)\);', text, re.S)
    in_phases = set()
    for phase in phases:
        in_phases |= set(re.findall(r'/\* ([\w.+-]+\.swift) in Sources \*/', phase))
    return declared & in_phases, declared, in_phases


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: check-capture-project.py Nekularity.xcodeproj/project.pbxproj")
    path = Path(sys.argv[1])
    if not path.is_file():
        raise SystemExit(f"Missing generated project: {path}")
    text = path.read_text(encoding="utf-8")
    compiled, declared, in_phases = compiled_sources(text)
    problems = []
    for required in (ENTRY, ROOT):
        if required not in compiled:
            problems.append(f"{required} missing from PBXSourcesBuildPhase (declared={sorted(declared)}, phases={sorted(in_phases)})")
    if SHIPPING in in_phases:
        problems.append("shipping NekularityApp.swift is still compiled beside BaselineApp.swift")
    check_debug(text, problems)
    if problems:
        for problem in problems:
            print(f"capture project: {problem}", file=sys.stderr)
        return 1
    print("capture project: both generated sources are in Sources phases; shipping entry excluded; App and UI tests Debug define DEBUG")
    return 0


if __name__ == "__main__":
    sys.exit(main())
