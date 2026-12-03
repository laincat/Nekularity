# Development guide

English | [简体中文](DEVELOPMENT.md)

## Layout

| Directory | Contents |
|---|---|
| `App/` | SwiftUI screens: sources, search, details, reader, source-driven dialogs and human verification |
| `Sources/NekularityKit/` | Everything except the screens: Core wrapper, networking, cookies, storage, image loading |
| `Tests/` | NekularityKit unit tests |
| `docs/` | Architecture and status |
| `scripts/` | Building Core, documentation checks, Swift syntax check |

## Building

Needs macOS, Xcode 26, Go (the version in Core's `go.mod`) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
scripts/fetch-core.sh            # builds VeneraCatCore.xcframework into Vendor/
swift test                       # NekularityKit unit tests
xcodegen generate                # generates Nekularity.xcodeproj
open Nekularity.xcodeproj
```

The build uses Core's upstream `main` by default. A local Core checkout also works with `scripts/fetch-core.sh '../VeneraCat Core'`.

## The repository

This repository is **private**: `https://github.com/laincat/Nekularity`. Core is not — it is public — so a
verification machine can clone Core but needs credentials for these sources.

## On a machine without Xcode

`scripts/check-swift.sh` only parses, so any machine can run it: `python3 scripts/check-swift.py` (no Xcode needed; it catches unclosed strings and brackets).

The Core surface can be checked here too: `scripts/check-surface-offline.sh` generates Core's ObjC header with gobind and runs the same selector list the Mac uses, in about ten seconds. It reads the **header**, not memory — a selector typed wrongly in the list used to surface only after a transfer.

To verify on another Mac, prefer fetching the Git commit directly or running `.github/workflows/ios-release.yml`. When the machine cannot clone the remote, use `scripts/make-tree-transfer.sh` to bundle and round-trip-verify the full Git tree (including `.git` and project config).
