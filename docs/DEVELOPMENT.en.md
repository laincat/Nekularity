# Development guide

English | [简体中文](DEVELOPMENT.md)

Start with the simulator steps below. Before changing a feature, read the [repository conventions](../AGENTS.en.md) and trace the user’s path in the [user guide](APP-GUIDE.en.md).

## First run on a Mac

Use full Xcode with an installed iOS 26 or newer simulator runtime. App and release workflows select Xcode 27.2. The deployment minimum remains 26.0. Kit host tests require macOS 26 or later. Install Git, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Go compatible with [Core’s go.mod](https://github.com/laincat/VeneraCat-Core/blob/main/go.mod). The first fetch of Core, Go modules and player dependencies needs network access. Run all commands at the repository root.

```sh
xcodebuild -version
xcrun simctl list devices available
go version
xcodegen --version
sh scripts/fetch-core.sh
swift test --no-parallel
xcodegen generate
xcodebuild -resolvePackageDependencies -project Nekularity.xcodeproj -scheme Nekularity
open Nekularity.xcodeproj
```

1. Run the `Nekularity` scheme in Debug on an iPhone or iPad simulator. Install the matching runtime if no device is available. If `xcodebuild` only finds Command Line Tools, select the full toolchain under Locations in Xcode.
2. Open Settings → Diagnostics and check the version, build and Core revision. Library and Settings work in an empty profile. For a decoded page without an account, follow the reader case in the [test guide](TESTING.en.md) on a disposable simulator.
3. For a missing binary target, check `Vendor/VeneraCatCore.xcframework`. By default the script checks out `origin/main` in `build/core`, replaces the framework and writes `Vendor/CoreRevision.txt`. To reproduce a revision use `sh scripts/fetch-core.sh ../VeneraCat-Core` with that Core checkout already at the desired commit. Regenerate the project and record the actual revision including any `-dirty` suffix.

[Package.swift](../Package.swift) defines Kit and its tests. [project.yml](../project.yml) defines the app, extension and UI tests. Rerun `xcodegen generate` after changing file membership, resources, signing or build conditions. Keep `Vendor/` out of Git and make durable project changes in the spec.

## Find the code for a feature

| Task | Start here | Explain before delivery |
|---|---|---|
| Change sources, reading, downloads, library or playback | [Architecture and state ownership](ARCHITECTURE.en.md) | Which service writes and who drops late results after cancellation or profile change |
| Adapt a caller or old data | [Public API and data migration](MIGRATION.en.md) | How old values survive reading, saving, reopening and rollback |
| Integrate services, standard AI, providers or reader modules | [Extension contracts](KIT-EXTENSIONS.en.md) | Credential origin, least privilege, missing integration and failures |
| Change interface text, themes or navigation | [Protocol and Studio](INTERFACE-PAGES.en.md) · [Design rationale](DESIGN.en.md) | Preview versus application, decisions requiring confirmation and return position |
| Verify and deliver | [Tests and fixtures](TESTING.en.md) · [Device acceptance](DEVICE-ACCEPTANCE.en.md) · [Release and rollback](RELEASE.en.md) | Actual coverage, failures, skips, reproduction and reversal |

## Module boundaries and change order

1. Specify inputs, results, dependency direction, state scope and a single writer. Isolate shared state and side effects touched by an existing feature first. Define cross-client rules in Core, expose them through adapters and assemble implementations at the app entry point. Keep dependencies one-way. Avoid private file access across modules, shared mutable stores and cycles.
2. For a home filter, validate the field in Kit’s `Interface/` and derive a result from `TidePageCatalog`. Let the editor produce a diff and the renderer display it. Route favorite changes to the owning feature. Keep stores, tokens and network clients out of interface text.
3. Separate style, pure conversion, execution, authorization and persistence. Keep previews and redraws free of privileged operations. Recheck profile, source, version and request after suspension. Update only affected views. Retain the target layout unless compile-time isolation, reuse or build measurements justify a split.
4. Inject separate directories, accounts and controllable responses through test or debug entry points. Exercise production validation. Check success and failure, then unchanged profiles, drafts, navigation and request counts. Commit structural and behavioral changes separately. Document affected modules, compatibility, commands, gaps and rollback order.

## Local checks and diagnosis

```sh
sh scripts/check-docs.sh
python3 scripts/check-swift.py
git diff --check
```

Pair Chinese and English documents and link them at the top. Use Python 3.10+ for `python3 scripts/update-pair.py spec.json`. See the [script header](../scripts/update-pair.py) for both anchors. Set `pair` to the actual Chinese and English paths. The structural check covers pairs, root entries, section counts and table row counts. Check links, anchors and meaning separately.

Install the parser in a Python environment with `python3 -m pip install tree-sitter tree-sitter-swift`. Record rules-only runs when the parser is absent. With Go and Core sources, `sh scripts/check-surface-offline.sh build/core` checks ObjC selectors via gobind. Neither check covers Swift typing, scope or concurrency.

With the framework ready on Mac, run `sh scripts/verify-ios.sh`. Inspect logs in `build/verify/` for Kit tests, unsigned device build and built ATS settings. UI execution is off by default. Without XcodeGen the script fails unless `NK_TYPECHECK_ONLY=1` explicitly requests a fallback, which cannot verify app resources. Use a clean build directory after a timestamp or dependency mismatch.

The optional `sh scripts/xcode-cas-build.sh` requires Xcode 27+ and a resolved `Package.resolved`. It builds simulator test products only. For reuse across trusted worktrees keep the same leaf directory name and dependency revisions. Give `NK_CAS_PATH` and `NK_DERIVED_DATA` distinct absolute paths and isolate the latter by tree.
