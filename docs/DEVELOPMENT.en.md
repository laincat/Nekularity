# Development guide

English | [简体中文](DEVELOPMENT.md)

## Home Screen, Lock Screen and Dynamic Island

Regenerate the Xcode project. Provision `com.laincat.nekularity` and `com.laincat.nekularity.widgets` separately under the same team with access to `TIDE_GROUP` (default `group.com.laincat.nekularity`). When re-signing for sideloading, replace both bundle IDs and the group together. The extension ID must start with the app ID followed by a dot. Build with `TIDE_ENTITLEMENTS= TIDE_GROUP=` to omit group entitlements on both targets and offer a shortcut to open the app. Release packaging checks `PlugIns/TideWidgets.appex`. Unsigned packages do not establish device authorization.

Add the reading, watching and shelf widgets in small, medium and large sizes. Check inline, circular and rectangular Lock Screen families. Snapshots contain only percentages, a count, a timestamp and a random token. They expire after 24 hours. The Lock Screen omits titles. Taps resolve the latest records in the active profile. Switching profiles invalidates old links. The system schedules refreshes. Verify a real multi-page download on the Lock Screen and Dynamic Island, including completion, failure, cancellation, switching profiles and cold launch. Downloads still run with Live Activities disabled. No extra background execution time is requested.

## Layout

| Directory | Contents |
|---|---|
| `App/` | SwiftUI screens: sources, search, details, reader, source-driven dialogs and human verification |
| `Sources/NekularityKit/` | Everything except the screens: Core wrapper, networking, cookies, storage, image loading |
| `Tests/` | NekularityKit unit tests |
| `docs/` | Architecture and status |
| `scripts/` | Building Core, documentation checks, Swift syntax check |

## Module boundaries and dependency direction

For each new feature, identify who owns the data, who may change it and who performs external operations. Views depend on feature services, which depend on the contracts, models and adapter interfaces they use. Supply concrete implementations at the app entry point. Coordinate features through explicit operations and results. Avoid mutual references to mutable stores.

| Boundary | Responsibilities and dependency limits |
|---|---|
| VeneraCat Core | Owns cross-platform business rules, source scripts, subscriptions and parsing. Requests host capabilities through `host` interfaces and stays independent of SwiftUI and the iOS lifecycle. |
| Core adapters and platform services | `CoreClient` wraps gomobile calls. The host provides network I/O, cookie partitions, verification, playback and system storage. Keep platform types and `Mobile*` within their respective adapters. |
| Client features | The shelf, search, reader and downloads each own their operations, state and cancellation. Pass only required data, identifiers or operation interfaces across features. Isolate outstanding results when switching profiles. |
| Interface formats and transformations | Keep text, manifests, migration, validation, diffs and render model conversion pure. Return structured errors. Avoid dependencies on views, the file system or the script engine. |
| Editing and persistence | The editor owns unconfirmed input and previews. The storage service manages drafts, applied versions and history separately. Only an explicit commit or discard of the matching draft may clear it. |
| Authorization and execution | Scope access to the document identity, content and capability. Check permission immediately before the protected operation. Claim single-use grants atomically before the first suspension. Keep unsupported capabilities disabled. |
| SwiftUI and themes | Views display relevant state, handle interaction and call feature interfaces. Separate appearance from behavior. Redraws must never trigger protected operations. Revocation invalidates affected results. |

Start with logical boundaries inside existing targets. Extract a SwiftPM target when dependency enforcement, independent reuse or measured build behavior justifies it. Check access levels, concurrency isolation, XcodeGen and test dependencies first.

### Acceptance criteria

1. Identify changed interfaces, state scopes and side effects. For persistence or schema changes, load, save and restore older data and document migration and rollback.
2. Add tests for the intended behavior and isolation. In Tide, applying B must preserve draft A across a restart. Denying or cancelling B leaves the home screen and draft unchanged. Revoking B must preserve A's view identity and navigation position without rerunning A's scripts.
3. For permissions, verify UI feedback and execution counts separately. Use an offline test double to show that authorized operations work, denial or revocation results in zero sends, and concurrent attempts with a single-use grant execute at most once. State whether the product actually calls the tested path.
4. Record the tested revision, commands, devices, passes, failures and skips. Run the applicable builds and tests below. For UI changes, also verify real interactions, narrow and wide screens and accessibility. Syntax checks alone cannot establish build or interaction success.

## Building

Needs macOS, Xcode 26, Go (the version in Core's `go.mod`) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
scripts/fetch-core.sh            # builds VeneraCatCore.xcframework into Vendor/
swift test                       # NekularityKit unit tests
xcodegen generate                # generates Nekularity.xcodeproj
open Nekularity.xcodeproj
```

The build uses Core's upstream `main` by default. A local Core checkout also works with `scripts/fetch-core.sh '../VeneraCat Core'`.

### Sharing the compiler cache across worktrees (Xcode 27+)

Use paths such as `A/Nekularity` and `B/Nekularity`. SwiftPM derives `-package-name` from the physical directory name. Different names invalidate Kit and app cache entries. Prepare the same Core version and run `xcodegen generate` in each tree. Resolve dependencies in the first tree and copy `Nekularity.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` to the same location in the others.

```sh
xcodebuild -resolvePackageDependencies -project Nekularity.xcodeproj -scheme Nekularity
scripts/xcode-cas-build.sh
NK_CONFIGURATION=Release scripts/xcode-cas-build.sh
du -sh ~/Library/Caches/Nekularity/{CAS,DerivedData}
```

The script defaults to a Debug build of Nekularity and its UI test bundle for iOS Simulator. It disables indexing and signing and skips test execution. Release is also supported. `NK_CAS_PATH` and `NK_DERIVED_DATA` accept absolute paths. The defaults share the CAS above and isolate DerivedData by worktree path. Reuse the cache only for code you trust and keep read and write access private to your account. After stopping all builds using it, delete `~/Library/Caches/Nekularity/CAS` to reclaim space. The next compilation recreates it.

## Verifying iPhone and iPad windows

Target iOS and iPadOS 26 or later. Cover iPhone 11 and newer sizes including SE 2/3, mini, Plus, Pro Max, Air and Duo, along with mini, standard, large and windowed iPads. Use available scene dimensions and Dynamic Type for layout. Device names only select test samples. Support portrait and both landscape orientations on iPhone, plus upside-down portrait on iPad. Keep system navigation in short landscape windows. Check system insets, shelf selection, reading position and playback continuity when folding, unfolding and rotating Duo.

Run `swift test --filter TideLayoutTests` for layout boundaries. Run `python3 scripts/seed-visual-comparison.py UDID` only after installing the app on a dedicated simulator. It rebuilds test data for two fixture profiles. Use `-only-testing:NekularityUITests/NekularityUITests/testVisualComparison` for home, shelf, statistics and wide rail attachments. Set `TEST_RUNNER_NK_VISUAL_ORIENTATION` to `portrait`, `landscape` or `current`. For the legacy single-book baseline pass `--single-book` and set `TEST_RUNNER_NK_VISUAL_SINGLE_BOOK=1`. Use `scripts/legacy-capture-project.py` and `scripts/run-swiftui.sh` for the 53-screen capture. The script generates a separate entry under temporary `Capture/`; the Debug configurations for both the app and UI tests in `project.yml` define `DEBUG`, which the capture project inherits. After generation CI uses `scripts/check-capture-project.py` to verify that both entries are in a Sources phase. Remove `Capture/` and regenerate the shipping project afterwards. Run `testBoardDragOrderSurvivesRelaunch` for sorting.

## macOS build scope

This repository has no macOS application target: `project.yml` generates the iOS app and iOS UI tests only. `Package.swift` declares NekularityKit for macOS as well, so its unit tests can run directly on the Mac that builds the app. `.github/workflows/kit-macos.yml` therefore builds Core’s macOS slice from source on `macos-26`, then runs `swift build` and `swift test --no-parallel`.

That is a real macOS process with a real Core runtime, but it is **not a desktop app**: no window, no interface, and no substitute for device acceptance. Use Nekophage when a desktop client is the subject.

`kit-macos.yml` compiles `Sources/` and its tests, **not `App/`**: a broken interface change would be found only by the release job or by the manual live-source job. `.github/workflows/app-build.yml` covers that gap — `xcodegen` plus `xcodebuild build` for the simulator, no simulator boot, no tests, no signing, and only when `App/**` or `project.yml` changes. It does **not** cover the interface tests: `build` does not compile `UITests/`, which still needs the live-source job.

So that a documentation edit does not wait in a macOS queue: push and PR runs are limited to changes under `Sources/`, `Tests/`, `Package.swift`, the scripts that build Core and this workflow itself. A full run also happens every day at 02:30 Asia/Shanghai (18:30 UTC), and `workflow_dispatch` can start one by hand. The scheduled run ignores `paths`, so an upstream Core change or a day with no commits still gets checked. Markdown-only changes in the root or `docs/` do not trigger it.

## Live sources on a simulator

`.github/workflows/ios-live-sources.yml` is manual only and deliberately not a push or PR gate: a site that is down on a Sunday, or a keyword that stops matching, should not decide whether a commit is good. It builds Core, the app and the interface tests (the Xcode 27 toolchain the release uses, because AetherEngine does not survive Xcode 26.6's type checker), then runs `ZZLiveSourceTests`: the three `photo_deck` sources that declare 1.17.0 are installed from their pinned commits through the app's own 添加 → 脚本链接 path, then searched, opened and read, with a first page that has to decode to a width and a height. One case per source, so a blocked site stops that source and not the run.

A UI test cannot see how many results Core returned, how many pages a chapter had, or how many bytes a page decoded from. So with `NK_SOURCE_PROBE=1` the app writes the four segments and their times to `Documents/source-probe.log` in its container, and `scripts/check-live-probe.py` turns that file into a verdict: a missing segment, no results, a chapter with no pages, or a decode with no size or bytes fails the job. The switch is always false in a release build.

## The repository

This repository is **private**: `https://github.com/laincat/Nekularity`. Core is not — it is public — so a
verification machine can clone Core but needs credentials for these sources.

## On a machine without Xcode

`scripts/check-swift.sh` only parses, so any machine can run it: `python3 scripts/check-swift.py` (no Xcode needed; it catches unclosed strings and brackets).

The Core surface can be checked here too: `scripts/check-surface-offline.sh` generates Core's ObjC header with gobind and runs the same selector list the Mac uses, in about ten seconds. It reads the **header**, not memory — a selector typed wrongly in the list used to surface only after a transfer.

To verify on another Mac, prefer fetching the Git commit directly or running `.github/workflows/ios-release.yml`. When the machine cannot clone the remote, use `scripts/make-tree-transfer.sh` to bundle and round-trip-verify the full Git tree (including `.git` and project config).
