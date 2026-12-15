# Nekularity current status

[简体中文](STATUS.md) | English

This page keeps only the current build, verified behaviour and live evidence pointers. Historical release diaries (0.2.x–0.4.8), old Core pin moves and legacy segmented-transfer notes live in Git history and GitHub Releases. Still-unverified device or account boundaries live in [UNVERIFIED.en.md](UNVERIFIED.en.md), and external handoff steps live in [HANDOFF.en.md](HANDOFF.en.md).

## Current build and baseline

The novel screen can now install a `novel-js` source from its script URL when the library is empty. An install error stays in the form; a successful install opens that source’s catalog.

| Item | Current state | Evidence / notes |
|---|---|---|
| Latest public artefact | [`v0.5.1`](https://github.com/laincat/Nekularity/releases/tag/v0.5.1) / build 36 (`3a45c36`, Core `bdb3741`) | [Release CI](https://github.com/laincat/Nekularity/actions/runs/48430601052) compiled interface tests but did not run them; IPA identity, digest and catalogue evidence are in [RELEASE.en.md](RELEASE.en.md). |
| Latest full Apple CI run | `9b64e1a` (default-HTTPS ATS + `CleartextPolicy`) | CI `42743715195` **success**: Kit **509 tests / 87 suites**, simulator UI **34 PASS / 0 FAIL / 0 SKIP**, Magpie loopback fixture passed |
| Dependencies and Core tracking | Core pin removed since `e353650` (tracks upstream `main`); player engine tracks `AetherEngine` upstream `main` (FFmpegBuild 4.0.0) | The public IPA is `0.5.1`/36; later `main` changes are not in it |
| Licence | LGPL-3.0-or-later with App Store / DRM exception | See root [LICENSE](../LICENSE) and [COPYING](../COPYING) |

## Verified capability map

[Simulator loopback run](https://github.com/laincat/Nekularity/actions/runs/46370134163) verified popular novels, search, details and chapter reading, adaptation resumed after chunk 1 of 2, full storyboard rendering, single-panel redraw and local image reads. Kit (583 Swift Testing, 34 XCTest) and the app build passed; UI: 34 passed, 2 failed, 0 skipped. Both failures were in standard AI field cleanup, not the novel cases. No physical device or live AI endpoint was tested.

| Area | Verified behaviour | Evidence pointer |
|---|---|---|
| Manga mainline and isolated storage | Source install/update, paged search, details/ratings, reader decoding and offline chapter reopen, shelf, download retry isolation, backup import/export and partitioned cookies | CI `42743715195` (Kit 509/87, UI 34/0/0) |
| Network policy (ATS) | HTTPS by default (`NSAllowsArbitraryLoads=false`), `NSAllowsLocalNetworking=true`, single host exception for `lrr.tvc-16.science`; `CleartextPolicy` blocks undeclared public HTTP before socket open | Commits `51b9c3d`, `9b64e1a`; CI `42743715195` (11 new unit tests + full UI) |
| Video playback and subtitles | `AetherEngine` clock advancement, source `Referer` forwarding, AVPlayer subtitle rendering/switching/off, 30 s HLS resume near 7 s | CI `42199314431`, `42743715195` (shared fixture `UITests/Fixtures/media/hls-subs/`) |
| Standard AI streaming | OpenAI Chat / Responses and Anthropic Messages stream incrementally with cancel and immediate header-level rejection (401 does not wait for body) | Commit `b81b52d`; CI `42193319262` (`ZZStandardAIStreamTests`) and subsequent full UI runs |
| Magpie native provider packages | Folder/archive install, Keychain credential isolation, device-code/form/API-key sign-in, model catalogue, streaming chat with truncation outcome, real local HTTP loopback acceptance | `CoreMagpieTests`, `scripts/fixtures/magpie-http/run.py`, CI `42743715195` |
| Download progress (in-app only) | The downloads list and the detail page still show per-chapter page progress; the Lock Screen / Dynamic Island Live Activity was removed (decision 2026-12-10, extension and kit state machine deleted with it) | Download UI cases `testAFailedDownloadCanBeRetriedFromTheDownloadsScreen`, `testDownloadedChapterReadsWithNoServer`; this round's app-build CI |
| Themes and adaptive layout | Local HTTPS theme install and HTTP refusal, iPad wide layout and AX5 accessibility font sizing | `scripts/theme-fixture.sh`, CI `42743715195` (UI 34/0/0) |

## Evidence boundaries and next steps

- Simulator CI passes do not prove signed real-device installation, background/lock-screen playback, PiP, physical speaker output, real accounts or live third-party sites; see [UNVERIFIED.en.md](UNVERIFIED.en.md).
- Windows development machines validate only documentation hygiene (`scripts/check-docs.sh`) and Swift syntax parsing (`scripts/check-swift.py`); Swift type-checking, `swift test` and App/UI builds are authoritative on macOS / GitHub Actions.
- Current architecture decisions and roadmap live in [ROADMAP.en.md](ROADMAP.en.md).
