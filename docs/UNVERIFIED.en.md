# Still unverified boundaries

[简体中文](UNVERIFIED.md) | English

This page lists only the hardware, runtime, real-account and live-site boundaries that remain **unverified**. Behaviour already proven by CI unit tests or simulator UI tests is tracked in [STATUS.en.md](STATUS.en.md), and external device handoff steps live in [HANDOFF.en.md](HANDOFF.en.md).

## Real device and OS runtime boundaries

| Item | Existing engineering evidence | Still missing |
|---|---|---|
| Signed install and device launch | Unsigned IPA archive and simulator runs (CI `42743715195`) | Signed install on physical hardware, first launch and upgrade migration |
| Actual iOS 26 runtime | Primarily exercised on CI simulator / Xcode 27 runtimes | Verification on physical iOS 26 hardware |
| Background / lock-screen playback and PiP | Simulator loopback playback and resume; simulator reports `AVPictureInPictureController.isPictureInPictureSupported() == false`, so the PiP button never renders | Starting PiP on a real device, backgrounding/locking, and software-decode (VP9/AV1) PiP |
| Subtitles on AirPlay / external displays | In-simulator AVPlayer subtitle rendering, switching and off | Physical AirPlay and external display verification |
| Physical speaker audio | HLS fixtures have no audio track and only prove video clock advancement | Real audio-bearing media heard through device speakers/headphones |
| Download Live Activity hardware rendering | Kit state-machine tests and simulator failure-retry UI (`42545229418`) | Lock-screen / Dynamic Island presentation on hardware, background updates, denied permission and dismissal after retry |
| Notification permission and airing reminders | Kit scheduling tests and compilation | Real notification delivery after granting permission on a device |

## Live network, accounts and deferred services

| Item | Existing engineering evidence | Still missing |
|---|---|---|
| Public HTTP source compatibility | `CleartextPolicy` unit tests, `lrr.tvc-16.science` exception and loopback UI | Real feedback from user-installed public HTTP sources under default-HTTPS ATS |
| Full capability of source API level 1.17.0 | The client reports `1.17.0`. 1.17.0 adds no source interface — the runtime is byte-identical at v1.16.0 and v1.17.0 and its newest API is marked `@since 1.5.0` — and what separates the levels is recorded in VeneraCat Core's [source API levels page](https://github.com/laincat/VeneraCat-Core/blob/main/docs/SOURCE-API-LEVELS.md); the kit tests here hold the three rules of that level. The three sources that declare it, `photo_deck_geinou_nude` 0.1.4, `photo_deck_gravia` 0.1.4 and `photo_deck_idol_area` 0.1.3, were read on a macOS runner through this kit by `LiveSourceReadTests` — search, details, chapters, first image through `ImageLoader` and a decode — and separately on Nekophage desktop and nsgo-pilot, and now in the iOS app itself by `.github/workflows/ios-live-sources.yml` (run `48269172516`, commit `289f2ce`): each of the three installed from its pinned commit through the app's own 添加 → 脚本链接 path, then 25 / 30 / 20 search results, details, 120 / 9 / 83 pages, and a first page decoded at 655x1000px from 101247B, 1206x2010px from 406068B, 1207x1589px from 3629498B | The same run on a physical device; the simulator image only carries iOS 27.x runtimes, so the 26.0 deployment floor has not been run; sources that need sign-in, favorites and check-in are unverified too |
| Real Standard AI endpoints | Simulator streaming output, cancel and 401 header rejection (`ZZStandardAIStreamTests`) | Live OpenAI / Anthropic streaming, `max_tokens` truncation notice, server-side stop confirmation and credential restore after relaunch |
| Real Magpie provider accounts | Local loopback HTTP fixture and mock-credential tests | User-authorized provider sign-in, token refresh, quota behaviour and relaunch restore |
| Video sources: subscription and playback | Parsing, installing, kind isolation and installed-state for a `vcvideo/1` list are covered by kit tests; installs go through Core's `install`, which verifies `sha256` | **Playback has no interface evidence**: the player passes `play.requestHeaders` to the engine and `clock.$currentTime` is observable, but no interface case has shown time actually advancing; a source that only answers `sniff` (like `agedm`) needs the client's WebView to resolve a stream, which is unverified too |
| Media servers and external services | Model decoding, write-back logic and unit tests | Live Jellyfin / Emby / Plex server browse, playback and progress write-back; Bangumi token; TMDB key; Pixiv sign-in |
| Local file import and large-shelf device feel | Kit import / CRC / corrupt-store rescue unit tests | Physical-device `.cbz` / folder / video import and long-term large-shelf responsiveness |

## How to rerun engineering checks

On a machine with macOS, Xcode, Go and XcodeGen:

```sh
sh scripts/fetch-core.sh
sh scripts/verify-ios.sh
```

Pass `NK_UI_TESTS=1` to run the simulator UI suite as well (optionally with `NK_UI_SEED`, `NK_UI_SEED_REPLACE=1` and `NK_UI_ONLY`), or dispatch `.github/workflows/ios-release.yml` with `ui_tests` enabled. A live source's four segments (install → search → details → read) are dispatched by hand in `.github/workflows/ios-live-sources.yml`, which runs only `ZZLiveSourceTests`; the result count, page count, first-page size and byte count are recorded by the app and checked by `scripts/check-live-probe.py`, with the screenshots kept as a job artefact. Report the commit hash, pass/fail/skip counts and device boundary; never treat simulator passes as physical-device sign-off.
