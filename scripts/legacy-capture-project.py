#!/usr/bin/env python3
"""Prepare a simulator-only screenshot shell under Capture/.

The generated files use new basenames, live in one dedicated source directory,
and are compiled with a temporary project. The shipping project and App entry
are never rewritten. Remove Capture/ and restore the generated project after use.
"""

from pathlib import Path
import sys


def substitute(path, anchor, replacement):
    text = Path(path).read_text(encoding="utf-8")
    if text.count(anchor) != 1:
        raise SystemExit(f"Expected exactly one {anchor!r} in {path}")
    return text.replace(anchor, replacement)


ROOT = Path.cwd()
CAPTURE = ROOT / "Capture"
GENERATED_ENTRY = "BaselineApp.swift"
GENERATED_ROOT = "CaptureBaselineRoot.swift"

# Keep the shipping App entry untouched. The temporary target excludes it by
# basename and compiles BaselineApp.swift instead, so an exclude can never also
# remove the generated entry.
spec = substitute("project.yml", "          - Widgets/**\n      - path: Vendor/CoreRevision.txt", '''          - Widgets/**
          - NekularityApp.swift
      - path: Capture
      - path: Vendor/CoreRevision.txt''')
entry = substitute("App/NekularityApp.swift", 'RootView(magpie: env.magpie)', '''Group {
                        if let screen = LegacyBaselineRoot.requestedScreen {
                            LegacyBaselineRoot(screen: screen, env: env)
                        } else {
                            RootView(magpie: env.magpie)
                        }
                    }''')
source = Path("scripts/LegacyBaselineRoot.swift").read_text(encoding="utf-8")
lines = source.splitlines(keepends=True)
if len(lines) < 3 or lines[0].strip() != "#if DEBUG" or lines[-1].strip() != "#endif":
    raise SystemExit("LegacyBaselineRoot.swift must wrap its simulator shell in #if DEBUG ... #endif")
# Preserve the DEBUG guard so the capture build proves that the Debug setting
# actually reaches both the screenshot shell and its tests.
root_support = source

CAPTURE.mkdir(parents=True, exist_ok=True)
(CAPTURE / GENERATED_ENTRY).write_bytes(entry.encode("utf-8"))
(CAPTURE / GENERATED_ROOT).write_bytes(root_support.encode("utf-8"))
(ROOT / "build/capture").mkdir(parents=True, exist_ok=True)
(ROOT / "build/capture/project.yml").write_bytes(spec.encode("utf-8"))


def validate_prepared():
    """Checks possible on every OS before XcodeGen is available."""
    assert "- path: Capture\n" in spec
    assert "- Widgets/**" in spec and "- target: TideWidgets" in spec
    assert "- path: build/capture/" not in spec
    assert "- path: scripts/LegacyBaselineRoot.swift" not in spec
    for name in (GENERATED_ENTRY, GENERATED_ROOT):
        assert (CAPTURE / name).is_file(), name
    assert "struct LegacyBaselineRoot: View" in root_support
    assert root_support.startswith("#if DEBUG\n") and root_support.rstrip().endswith("#endif")
    assert spec.count('SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) DEBUG"') == 2
    assert "Release:\n          SWIFT_ACTIVE_COMPILATION_CONDITIONS" not in spec
    assert "LegacyBaselineRoot(screen: screen, env: env)" in entry
    assert "if let screen = LegacyBaselineRoot.requestedScreen" in entry
    assert entry != Path("App/NekularityApp.swift").read_text(encoding="utf-8")
    assert "NekularityApp.swift" in spec.split("excludes:", 1)[1].split("- path: Capture", 1)[0]
    print(f"Capture project prepared: {CAPTURE.name}/{GENERATED_ENTRY}, {CAPTURE.name}/{GENERATED_ROOT}")


validate_prepared()
if "--check" in sys.argv:
    print("Prepared capture sources and spec are self-consistent.")
