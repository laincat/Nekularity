"""Prepare a simulator-only entry point without changing the shipping shell."""
from pathlib import Path


def substitute(path, anchor, replacement):
    text = Path(path).read_text(encoding="utf-8")
    if text.count(anchor) != 1:
        raise SystemExit(f"Expected exactly one {anchor!r} in {path}")
    return text.replace(anchor, replacement)


root = 'RootView(magpie: env.magpie)'
entry = substitute('App/NekularityApp.swift', root, '''Group {
                        if let screen = LegacyBaselineRoot.requestedScreen {
                            LegacyBaselineRoot(screen: screen, env: env)
                        } else {
                            RootView(magpie: env.magpie)
                        }
                    }''')
spec = substitute('project.yml', '          - Info.plist\n      - path: Vendor/CoreRevision.txt', '''          - Info.plist
          - NekularityApp.swift
      - path: build/capture/NekularityApp.swift
      - path: scripts/LegacyBaselineRoot.swift
      - path: Vendor/CoreRevision.txt''')
Path('build/capture').mkdir(parents=True, exist_ok=True)
Path('build/capture/NekularityApp.swift').write_text(entry, encoding='utf-8')
Path('build/capture/project.yml').write_text(spec, encoding='utf-8')
