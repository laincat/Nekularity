# Running tests, fixtures and verification limits

English | [简体中文](TESTING.md) · [Development guide](DEVELOPMENT.en.md)

If `ZZThemeLinkTests` reports a missing host service, boot a disposable simulator and rerun the theme command below. Investigate prerequisites for skipped cases and report them separately. Run these commands from the repository root after the [first build](DEVELOPMENT.en.md).

## Select a focused regression

On Mac run `swift test --no-parallel` for all Kit tests. For a focused run use `swift test --filter 'Backup|Profile|Cookie'` with a pattern from the table. Verify the actual suites selected. Report executions, failures and skips for Swift Testing and XCTest separately.

| Kit filter | Positive and isolation checks |
|---|---|
| `SourceAPI`, `SourceLibrary`, `TransportLifecycle`, `CookieJars` | Restore an installation. Cancellation, deletion and cross-origin redirects must not expose credentials to another partition |
| `Backup`, `Profile`, `SourcePromptQueue` | Import old data and cold-start. Test declined cookies, declaration errors, failed writes, interrupted switching and duplicate callbacks independently |
| `ImageLoader`, `Download`, `Shelf`, `Novel` | Cancel one shared waiter without affecting another. Bad image bytes cannot complete a chapter. Late chapter responses cannot move the new position |
| `Media`, `VideoModels`, `PlaybackProgress` | Keep separate histories for identically named servers. Test headers, denial, removal and stale results. Failed playback must not reset progress |
| `Tide`, `Theme` | Migration, recovery, grant contention, pure preview, theme fallback and window thresholds. Check unrelated text state and call counts |
| `StandardAI`, `Magpie`, `Service`, `Bangumi` | Streams and complete replies, header rejection, cancellation and sign-out. A → B → A must reject old requests |

Give each test its own directory, keys, fake hosts and responses. Inject doubles at production boundaries and control when responses resume. Avoid resetting a shared table during parallel tests. Verify new cases actually ran.

### Adding subscriptions and installing selected sources

On Mac run `swift test --filter 'SubscriptionBatchTests|SubscriptionFeeds|SourceLibrary|TransportLifecycle'` to cover reordered replies, key collisions, digest and identity failures, failed writes, cancellation, profile changes and restart. `SourceLibrary.installSubscriptions` commits in listing order. Up to four scripts download while the previous group commits. Production downloads are capped at 4 MiB each, with at most two groups in flight or awaiting commit. This bound excludes the Core runtime, full library records, decoding and conversion buffers.

Core validates new comics and rejects occupied keys. Each group of new comics writes `plugins.json` once. On atomic save failure the library removes the latest insert and retries the remaining prefix. If removal throws, verify that the key is absent in Core before saving again. Otherwise fail the whole unsaved prefix and retry cleanup before any later write or refresh. Cancellation still requires saving or undoing every accepted insert. Updates and videos retain individual commits, snapshots and identity checks. Hold a download across a same-key, same-version change of script URL, subscription or direct installation and verify the old update leaves the new choice intact. Progress includes settled failures and only counts successes after saving.

An explicit subscription read always fetches. The add sheet keeps the latest result for the current library and inputs only, with at most four downloads of up to 4 MiB each. Leaving, switching libraries or changing an address cancels work and discards the page. After installation Core compares comic indexes in their original positions. Video matching uses the latest installed records. Earlier errors and checked entries still eligible for retry remain visible.

Run `python3 scripts/benchmark-subscriptions.py` to start a dedicated loopback HTTP/1.1 server. For comparison use a clean `ad009bc4` checkout with the same Core. Copy only that script and `Tests/NekularityKitTests/SubscriptionBenchmarkTests.swift` into the corresponding paths and run `python3 scripts/benchmark-subscriptions.py --baseline`. Run each three times and record medians. Ordinary test runs skip this case without the server port.

Each of 100 scripts includes 16 KiB of padding. Delay replies by 30 ms, with 120 ms for items 1, 49 and 93. Item 32 returns HTTP 503 and item 74 declares a wrong key. Verify 100 script requests, no credentials, 98 successes, both failures in listing order and matching cold state. Initially fetch a valid index and another that returns 503 after 250 ms. The default local comparison should make zero trailing index requests. Use the same driver on `95f2c1b` with `--refetch` for batch installation followed by two index requests. `--baseline` installs serially and refetches both indexes. All three modes should preserve the broken address error and two retryable scripts.

Record `install` (installation, saving and progress), `compare` (final comparison including any refetch) and `total` (both stages). Timings exclude compilation, initial index loading, restart and SwiftUI rendering. The table and release Core figures below measure installation alone before the index fixture was added. Measure public networks, devices and peak memory separately.

Debug loopback measurements on an M4 Mac mini with Xcode 27.3 and Core `b8c05d26` follow. Both paths made 100 requests, installed 98 entries and sent no Cookie or Authorization headers. Prefetched replies arrived out of order. Failure positions and cold start results matched.

| Installation path | Three runs in seconds | Median seconds | TCP connections | Record writes | List publications |
|---|---|---|---|---|---|
| Serial `ad009bc4` | 6.095 / 6.033 / 6.033 | 6.033 | 100 | 98 | 98 |
| Four downloads with grouped saves | 1.300 / 1.331 / 1.333 | 1.331 | 4 | 25 | 25 |

A separate check of the batch path with the additional rollback and provenance guards used release Core `0ed26a0b`. Runs took 1.334, 1.331 and 1.315 seconds. Each made 100 requests over four connections, wrote records and published the list 25 times, and restored 98 entries on cold start. Use the table above for the same-Core comparison.

### Home layout, reminders, archives and playback progress

```sh
swift test --filter 'HomeProfileLayoutTests|HomeColumnVisibilityTests|ShelfLaunchTests'
swift test --filter 'AiringPlanTests|AiringProfileTests|AiringReminderSyncTests'
swift test -c release --filter ShelfLaunchTests
swift test --filter 'ReaderPageIsolationTests|DownloadCancellationTests'
swift test --filter MediaProgressReportTests
```

- [Layout writes](../Tests/NekularityKitTests/HomeProfileLayoutTests.swift) check that read-only instances leave the writer intact, candidates cannot write before commit, damaged originals survive and old instances cannot reactivate after A → B → A. Check legacy templates and defaults with and without `homeBlocksV2`.
- [Column visibility](../Tests/NekularityKitTests/HomeColumnVisibilityTests.swift) uses supplied catalogs and counting closures to check staging, presentation, stale responses, retained hidden slots and deduplication of explicit additions. On the original home, check both appearance and leaving edit mode. Count existing catalog calls, matching and content requests separately. Unit tests cannot establish live network counts. Verify that hiding a column leaves data, sources, plugins, updates and notifications unchanged.
- [Reminder binding](../Tests/NekularityKitTests/AiringProfileTests.swift) and [sync](../Tests/NekularityKitTests/AiringReminderSyncTests.swift) use a notification center double. Check that launch, switching and reopening themselves make no calls. Then enable, sync and disable manually. Check denial, partial failures, empty plans and pending totals.
  - Hold a write in A, register a close, switch immediately to B and release the write. Check that only A’s [recognized reminders](MIGRATION.en.md#airing-reminders) are removed. Preserve similar prefixes, unknown and legacy IDs. B must not display A’s receipt.
  - In the same process, re-enable immediately or switch to B and back to A and re-enable before cleanup finishes its readback. Verify the order of the old write, cleanup and readback, then the new write. Simulate ineffective removal and check the residual count, retry and empty-target messages. Verify the system queue and actual delivery separately on a device.
- [Shelf launch](../Sources/NekularityKit/Shelf/ShelfLaunch.swift) reads `NK_SHELF_FILE` only in Debug. Use `search-`, `tide-`, `discover-`, `uitest-resume-`, `uitest-hls30-` or `interface-` followed by a hyphenated 36-character UUID and `.json`, for example `search-550e8400-e29b-41d4-a716-446655440000.json`. Paths and invalid names fall back to `shelf.json` in the current profile. Release ignores the variable. Use a fresh UUID per case.
- [Page isolation](../Tests/NekularityKitTests/ReaderPageIsolationTests.swift) populates the decoded cache before replacing bytes, deleting a file and downloading the same URL again. Compare image dimensions and request counts. [Download cancellation](../Tests/NekularityKitTests/DownloadCancellationTests.swift) holds a fetch across removal, clearing or retirement. Check cancellation, staging directories, unrelated tasks and late writes. Use the simulator cases below to verify visible images separately.
- [Ordered reports](../Tests/NekularityKitTests/MediaProgressReportTests.swift) use controlled responses to check a failed predecessor, rewinding, replay at zero, reopening and account changes. Exercise callbacks and local history from the server browser, media hub and Continue Watching separately. Use an authorized Jellyfin or Emby server to verify actual remote state and test switching profiles with a request pending. Loopback authentication and Kit tests cannot establish remote persistence.

## Run on a selected simulator

Use a disposable simulator. `run-swiftui.sh` uninstalls and reinstalls the app and seeds data. The theme fixture adds a test CA to that simulator’s trust store. Keep personal devices out of this procedure. Create an isolated simulator in Xcode, run the blocks in the same terminal and enter its actual UDID. Use Bash, Python 3, OpenSSL, curl and full Xcode.

```sh
xcrun simctl list devices available
printf 'Simulator UDID > '
read -r NK_UI_DEVICE
export NK_UI_DEVICE
export RUNNER_TEMP="$(mktemp -d)"
export NK_UI_DERIVED="$RUNNER_TEMP/derived"
xcrun simctl bootstatus "${NK_UI_DEVICE:?}" -b
```

Use the following build command for routine development. If you already have a resolved project lockfile and matching checkouts, you can go straight to the pinned procedure below.

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity \
  -destination "platform=iOS Simulator,id=$NK_UI_DEVICE" \
  -derivedDataPath "$NK_UI_DERIVED" build-for-testing
```

**Rerun with pinned dependencies.** Resolve once with the routine command, or restore the same resolved project lockfile and its dedicated `SourcePackages` directory after generating the project. Keep the project, lockfile, Core and build directory unchanged. Use these arrays in the same Bash session to pass the same path and all pinning flags to `build-for-testing` and every `test-without-building` invocation. Omitting them during testing can trigger another resolution. A populated cache and these flags cannot establish that the entire run was offline.

```sh
lock=Nekularity.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
packages="${NK_UI_DERIVED:?}/SourcePackages"
app="$NK_UI_DERIVED/Build/Products/Debug-iphonesimulator/Nekularity.app"
pinned=(-project Nekularity.xcodeproj -scheme Nekularity -configuration Debug
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" -derivedDataPath "$NK_UI_DERIVED"
  -clonedSourcePackagesDirPath "$packages" -onlyUsePackageVersionsFromResolvedFile
  -disableAutomaticPackageResolution -skipPackageUpdates)
pinned_ui=("${pinned[@]}" -parallel-testing-enabled NO -testLanguage zh-Hans -testRegion CN)
test -s "$lock" && test -d "$packages/checkouts" && test -s Vendor/CoreRevision.txt &&
  cp "$lock" "${RUNNER_TEMP:?}/Package.resolved" &&
  xcodebuild "${pinned[@]}" build-for-testing &&
  cmp "$RUNNER_TEMP/Package.resolved" "$lock" && cmp Vendor/CoreRevision.txt "$app/CoreRevision.txt" &&
  shasum -a 256 "$lock" "$app/Nekularity" &&
  if test -f "$app/Nekularity.debug.dylib"; then shasum -a 256 "$app/Nekularity.debug.dylib"; fi
```

Stop on any failure. After the build and each test run, compare the project lockfile byte for byte with the saved copy. Match each pin’s `identity` to its actual directory under `SourcePackages/checkouts`, including `AetherEngine`. In each checkout, verify that `git rev-parse HEAD` matches `state.revision` and `git status --porcelain` is empty. Compare `Vendor/CoreRevision.txt` with the bundled `CoreRevision.txt` and the expected Core revision, preserving any `-dirty` suffix. Record and recheck the SHA-256 digests of the lockfile and the app’s main executable. Include `Nekularity.debug.dylib` if present. Investigate missing or mismatched inputs before continuing.

**First launch on a blank device.** Run the method below alone before any other case on a new, unseeded simulator where the app has never run. The order of multiple `-only-testing` options does not guarantee execution order. The [dark appearance case](../UITests/ZZFirstLaunchAppearanceTests.swift) passes an empty string for `-appearance` to simulate no preference, which also works in an existing container. Once controls appear, check that the top-left luminance in `first-launch-no-preference` is below 0.35. If the appearance picker is found, it should still show “跟随系统” (Follow System).

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/ZZFirstLaunchAppearanceTests/testNeverChosenAppearanceIsDark
```

For theme links alone, this command uses HTTPS 18791 and HTTP 18792 to check successful installation, malformed content and cleartext rejection. It stops the servers and leaves the keychain and test root in place. Delete the disposable simulator when finished.

```sh
NK_DD="$NK_UI_DERIVED" sh scripts/theme-fixture.sh "$NK_UI_DEVICE"
```

For page and download tests, install the Debug build on the dedicated simulator and inject the [repository seed](../UITests/Fixtures/seed/README.en.md). If another seed exists the script preserves it and stops. Use a fresh simulator.

```sh
xcrun simctl install "$NK_UI_DEVICE" "$NK_UI_DERIVED/Build/Products/Debug-iphonesimulator/Nekularity.app"
sh scripts/check-seed.sh UITests/Fixtures/seed/plugins.json
sh scripts/seed-simulator.sh UITests/Fixtures/seed/plugins.json com.laincat.nekularity "$NK_UI_DEVICE"
```

The following page command is for routine development. For a pinned run, reuse the arrays above and run `xcodebuild "${pinned_ui[@]}" test-without-building` with the same full selector.

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity \
  -destination "platform=iOS Simulator,id=$NK_UI_DEVICE" \
  -derivedDataPath "$NK_UI_DERIVED" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN test-without-building \
  -only-testing:NekularityUITests/NekularityUITests/testReaderDrawsTheChaptersPage
```

**Browse, detail and reader.** Use a dedicated simulator seeded with all four sources and reserve port 18731 on the host. Append just one method below to the `-only-testing:NekularityUITests/NekularityUITests/` prefix per run. Exercise each method from two cold starts. First seed a fresh container and run that method as the first launch before any source selection. Then confirm `Callback Probe` is selected and rerun the same method on a cold launch with the container intact. Prepare a fresh first launch for each new method.

- `testDetailToolbarSurvivesWindowResizeAndReturns` opens `Probe Comic` from `Probe Shelf`. Download and Back must be tappable before and after rotation. Tapping Back must dismiss the detail and return to Browse. A run that stalls waiting for the section provides no evidence of detail rotation or return.
- `testBrowseLoadsSections` checks `Probe Comic` in the first section, then taps `Probe Second` and checks for `Probe Other`. This case does not control category callback timing. Separately verify in [Browse](../App/BrowseView.swift) that a category result for the current catalog can still take effect after switching sections without the default page replacing the chosen section. Discard callbacks superseded by a source change or a new lookup.
- `testReaderDrawsTheChaptersPage` checks that the first page image (“第 1 页”) decodes, remains visible through rotation and restoration, and reappears when reopening the chapter from the detail. Root navigation must stay hidden while reading.

[LocalImageServer](../UITests/LocalImageServer.swift) listens on 18731 in the runner. Serialize cases using this port on the same host. Run each case separately and account for previous downloads before testing. `testDownloadedChapterReadsWithNoServer` checks the page after shutdown. `testDownloadedChapterBadImageFailsThenRetries` returns corrupt bytes with HTTP 200. Expect a failure and no completed chapter. Restore a valid PNG, retry, stop the server and open the download. Verify the decoded `reader.page.1` image. Chapter titles and favorite controls cannot prove the image is visible.

**HTTP 500 in Downloads.** Use a dedicated simulator with the four sources seeded and Downloads initially empty. Run the following method alone with the pinned configuration. Leave the successful download in place and repeat only the test command on the same device and container without reinstalling or reseeding.

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/NekularityUITests/testAFailedDownloadCanBeRetriedFromTheDownloadsScreen
```

On rerun, the case cleans up only a uniquely identified previous failed or completed `Probe Comic` / `Chapter 1` row. Require a unique delete action within the target row. Stop on ambiguity and never delete an arbitrary row. The fixture returns 500 for the next `/page.png` request. Confirm the “已加入下载” alert by tapping “好”. The current failure row must show `源返回错误:image HTTP 500` with a single tappable `download.retry` and no completed chapter. After retry, expect one completed row (`1/1` or `1 页`) and no retry button. This case checks list recovery only. Verify offline decoding separately.

### Deferred columns and editing on the original home

With Core ready, use a dedicated blank iPhone simulator and the `NK_UI_DEVICE` and `RUNNER_TEMP` setup above. The [test](../UITests/ZZHomeColumnIsolationTests.swift) listens on a dynamic port at `127.0.0.1`, creates a UUID route and sets `NK_HOME_COLUMN_TEST=1`, `NK_HOME_COLUMN_PORT` and `NK_HOME_COLUMN_ROUTE`. The [Debug simulator entry](../App/NekularityApp.swift) starts an [isolated scene](../App/HomeColumnIsolationFixture.swift) that mounts the production `DiscoverView` with a temporary directory and separate defaults suite. No seed, external source or account is needed.

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/home-column" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZHomeColumnIsolationTests/testLateCatalogWaitsForPresentationAndLoadedColumnSurvivesEditing test
```

Check that the original home shows its no-source state and loopback counts are zero before installing the synthetic source. `explorePages` reads catalog metadata from the local script. The loopback server counts requests for featured content at index 0 (`/lead`), the target column at index 1 (`/strip`) and their covers (`/lead.png`, `/strip.png`) separately. `ImageLoader.reportDecodes` independently counts thumbnail decodes with matching source and URL and positive dimensions. Compare the cumulative values below with the `Home column checkpoint` attachments in `.xcresult`. Each pair lists featured first and target second.

| Checkpoint | Action and expectation | Content requests | Cover requests | Decodes |
|---|---|---|---|---|
| 1 | The local catalog has returned. Hold the first featured content response. The target remains hidden | 1/0 | 0/0 | 0/0 |
| 2 | Release the response. `Lead work` appears and the target remains hidden | 1/0 | 1/0 | 1/0 |
| 3 | Enter editing for the first time. The target column’s hide button is absent | 1/0 | 1/0 | 1/0 |
| 4 | Tap Done. Check that `Late work` is tappable below the `Late catalog` heading | 2/1 | 1/1 | 1/1 |
| 5 | Edit again. Use Add from source in the production picker, select `Column Probe`, check that `Lead catalog` precedes `Late catalog` and cancel without adding a column | 2/1 | 1/1 | 1/1 |
| 6 | Finish editing again. The target stays visible and only the featured content count increases | 3/1 | 1/1 | 1/1 |

At every `Inspect`, verify that the original `homeBlocksV2` bytes remain intact and `home-layout.json` has not been created. Check for zero unexpected requests and unknown decodes. At teardown verify `cleaned` for removal of the temporary directory and defaults domain. The runner stops the listener. These counts cover only this synthetic source and cannot establish request counts for external sources.

### Navigation and window thresholds

Use the dedicated simulator and shell variables above. Start on the original home with `discover.edit` visible. [TideLayoutTests](../Tests/NekularityKitTests/TideLayoutTests.swift) checks size boundaries. The [two UI cases](../UITests/NekularityUITests.swift) request `.large` and `.accessibilityExtraLarge` respectively at app launch.

```sh
swift test --filter TideLayoutTests
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/navigation" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/NekularityUITests/testResponsiveNavigationHasOneOwner \
  -only-testing:NekularityUITests/NekularityUITests/testResponsiveNavigationHasOneOwnerAtAccessibilitySize test
```

**Compare the launch request with app readings.** The two navigation cases and the draft case below explicitly set `NK_TIDE_WINDOW_DIAGNOSTIC=1` only on a Debug simulator. Only then does [RootView](../App/RootView.swift) append four fields to `tide.window.diagnostic`. SwiftUI supplies `dynamicType` and `reduceMotion`. UIKit supplies `uiCategory` and `systemMotion`. All four come from the app process. Require a single diagnostic element and exactly one valid value for each field. Both motion readings must agree and be either `off` or `on`.

- Both cases rotate to landscape and then portrait. In each orientation, wait for the foreground home window to settle and inspect `NK_NAV`. The `content` frame is the intersection of the home window and the visible app frame. The raw launch request appears in `requestedCategory` and determines the expected `minimumHeight`. For regular type, require `dynamicType=large` and `uiCategory=large`. For accessibility type, require `dynamicType=accessibility3` and `uiCategory=accessibilityExtraLarge`. The app lays out its views using the effective SwiftUI size.
- On Featured, in Library and back on Featured, check that a single navigation surface is active and all five destinations are tappable. On return, the case rereads the diagnostic. Size, category and motion must match the readings taken before entering Library in that orientation. Inspect the `.xcresult` text attachments `navigation-home-<orientation>`, `navigation-shelf-<orientation>` and `navigation-return-<orientation>`, with `landscape` or `portrait` as the suffix. All three reuse the same `NK_NAV` line for that orientation. The assertions check the new readings on return.
- Use measured window dimensions. At widths of at least 620 pt, the rail starts at 500 pt high for regular type and 640 pt for accessibility type. At those widths and heights of 500–639 pt, expect a rail for regular type and the system tab bar for accessibility type. Below 620 pt wide or 500 pt high, both use the system tab bar.
- Rotation covers only the sizes actually reached. Manually resize an iPad split view or short floating window. Compare both type categories at the same dimensions and record the window size, effective type and visible navigation. `testVisualComparison` uses a fixed 500 pt height threshold and cannot establish accessibility behavior in a short floating window.

**Reduce Motion and draft editing.** On the same dedicated simulator, first record the device ID, system text size and original setting under Settings → Accessibility → Motion → Reduce Motion. Keep the text size fixed. At the prompts, manually turn the system setting off and then on. Type `off` or `on` after confirming each change. Each run of the [draft case](../UITests/ZZInterfaceDeviceTests.swift) starts a fresh app process with `app.launch()`. The command labels the result bundles without changing the system setting. Restore the original setting after completion or interruption.

```sh
(
  set -eu
  results=$(mktemp -d "${RUNNER_TEMP:?}/motion.XXXXXX")
  printf 'Results > %s\n' "$results"
  for motion in off on; do
    printf 'Set Reduce Motion to %s on %s, then type %s > ' "$motion" "${NK_UI_DEVICE:?}" "$motion"
    read -r confirmed
    test "$confirmed" = "$motion" || exit 1
    xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
      -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
      -derivedDataPath "$RUNNER_TEMP/navigation" -parallel-testing-enabled NO \
      -resultBundlePath "$results/$motion.xcresult" -testLanguage zh-Hans -testRegion CN \
      -only-testing:NekularityUITests/ZZInterfaceDeviceTests/testReducedMotionStillAllowsDraftEditing test
  done
)
```

- Copy the official interface, add a text element and check for the diff heading. After cancelling, verify that the current home label reappears. It reads the diagnostic before copying and after returning. Type size, UIKit category and motion must remain unchanged. In both `off.xcresult` and `on.xcresult`, compare the `draft-edit-accessibility` text attachment with the `NK_DRAFT_EDIT` console line. The report includes `dynamicType`. The case checks `uiCategory` internally and omits it from the report.
- Check `reduceMotionBefore`, `reduceMotionAfter`, `systemMotionBefore` and `systemMotionAfter`. With the setting disabled, expect all four to be `off` and `reducedMotionCovered=false`. A pass covers only the editing regression. Count editing with Reduce Motion enabled only if the case passes with all four values `on` and `reducedMotionCovered=true`. Exclude runs with missing evidence or readings that disagree with the intended setting. The case does not assess the animation itself. Compare the same interaction visually under both settings separately.

## Source preflight and right-to-left paging

Use only dedicated disposable Debug simulators on Mac. With Core ready, run the entire block in Bash from the repository root. Enter the full identifier of an installed compatible iOS 26 or newer runtime. If needed, first set `device_type` to a compatible iPhone type from `xcrun simctl list devicetypes`. Keep default signing. Reserve 18741 for Batch and run media loopback separately. Run the two reader cases serially with exclusive use of 18757. The cases start their own servers and need no external site.

The block creates two simulators. Run [ZZSourceFixtureCheckTests](../UITests/ZZSourceFixtureCheckTests.swift) alone first on the blank device. It checks acceptance and rejection in memory without opening a profile, starting Core or executing scripts. Then use separate empty and four-source baselines. Run Batch first on each, followed by the reader cases one at a time. Seed the four-source device once before its first launch and finish with `testSeededSourcesAppear` in that same container. Within each group avoid uninstalling, resetting, reseeding or running `run-swiftui.sh`, which reinstalls the app.

```sh
(
  set -euo pipefail
  xcrun simctl list runtimes
  printf 'Installed iOS runtime identifier > '
  read -r runtime
  device_type=com.apple.CoreSimulator.SimDeviceType.iPhone-16
  work=$(mktemp -d)
  printf 'Results: %s\n' "$work"
  xcodegen generate
  xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/dd" build-for-testing
  app="$work/dd/Build/Products/Debug-iphonesimulator/Nekularity.app"
  seed=UITests/Fixtures/seed/plugins.json
  run_source_case() {
    local result="$work/$1.xcresult"
    xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
      -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$work/dd" \
      -parallel-testing-enabled NO -testLanguage zh-Hans -testRegion CN \
      -resultBundlePath "$result" "-only-testing:$2" test-without-building
    xcrun xcresulttool get test-results summary --path "$result" | python3 -c '
import json, sys
s = json.load(sys.stdin)
if (s["passedTests"], s["failedTests"], s["skippedTests"]) != (1, 0, 0):
    sys.exit("Expected exactly one passing case. Inspect the result bundle.")'
  }
  for base in empty seed; do
    device=$(xcrun simctl create "Source-$base-$(uuidgen)" "$device_type" "${runtime:?}")
    printf '%s UDID: %s\n' "$base" "$device"
    xcrun simctl bootstatus "$device" -b
    xcrun simctl install "$device" "$app"
    if [ "$base" = empty ]; then
      run_source_case self-test NekularityUITests/ZZSourceFixtureCheckTests/testOnlyKnownScriptsAndOwnedLoopbackInstallationsAreAccepted
    else
      for key in callback_probe privacy_probe video_probe novel_probe; do
        sh scripts/check-seed.sh "$seed" "UITests/Fixtures/$key.js" "$key"
      done
      sh scripts/seed-simulator.sh "$seed" com.laincat.nekularity "$device"
    fi
    run_source_case "$base-batch" NekularityUITests/NekularityUITests/testUpdateAllReportsCurrentRatherThanFailing
    run_source_case "$base-reverse" NekularityUITests/ZZReaderIsolationTests/testReversePagingKeepsChapterPixelsAndRestoresBothPositions
    run_source_case "$base-reopen" NekularityUITests/ZZReaderIsolationTests/testExitDuringLoadAndReopenSamePageBeforeOldReply
    if [ "$base" = seed ]; then
      run_source_case seed-final NekularityUITests/NekularityUITests/testSeededSourcesAppear
    fi
    xcrun simctl shutdown "$device"
  done
)
```

Each invocation has its own result bundle. Stop on failure, a skip or a missing target case. Inspect its `.xcresult` and cleanup outcome. After preserving evidence, dispose only of the devices created and recorded for this run. Never retry against an existing user library.

### Preflight and cleanup are separate checks

- [SourceFixtureSession](../UITests/SourceFixtureSession.swift) automatically supplies the mode, per-run UUID and baseline via `NK_SOURCE_FIXTURE` only for Batch, these two reader cases and their cleanup launches. It isolates shelf and search history with `NK_SHELF_FILE` and `NK_SEARCH_HISTORY_FILE`. The in-memory check sets `NK_SOURCE_FIXTURE=self-test` itself. These parameters neither seed the container nor enable preflight for other cases or regular launches.
- [App preflight](../App/SourceFixtureCheck.swift) checks the active profile’s `plugins.json` before Core restores sources. Initially accept only an empty inventory or the exact four repository fixtures, including type, origin, version, enabled state and digests recomputed from script bodies. For a nonempty inventory restore only the checked bytes through Core. Compare disk, Core records, plugin list and `SourceLibrary`. Read the label of the single visible, hittable static text `sources.fixture.inventory` at the bottom of the comics source screen. Source or operation state changes invalidate the previous receipt. Wait for `checking` to finish. Accept `empty` only for the blank baseline at initial or post-removal checks. Require `matched` for the four-source baseline and when verifying this run’s installation. Stop on `rejected`, timeout without a valid receipt, restore errors or uncertain ownership. Inspect the `Source preflight` attachment for receipt check failures. Never update, overwrite or delete unknown sources or force reseeding.
- Stop if `localbatch` already exists and leave it untouched. The tests register cleanup before tapping Install. Verify the single added row, session name and key, script contents and original rows. Require exactly one source address in details matching this run’s `origin` in full, `http://127.0.0.1:18741/source.js` for Batch or `http://127.0.0.1:18757/source.js` for reading. Recheck the list before updating or searching. Batch expects “already current” or “updated” without failure.
- Cleanup relaunches and rechecks ownership. If the original inventory is already restored, verify it and finish. Otherwise locate a unique list and row by this run’s source identifier. Check that no delete action is open. After swiping, recheck `matched` and tap only the list’s single hittable Delete button if enabled. Its center must lie in the right half of the original row and within the visible vertical overlap of the row before and after the swipe. Stop on ambiguity. Verify that the target row disappears and the original inventory returns. The final four-source UI check expects each comic fixture once and neither video nor novel fixtures on the comics screen. It cannot replace full inventory verification.

### Reader pixels and request order

[ZZReaderIsolationTests](../UITests/ZZReaderIsolationTests.swift) uses launch arguments for paged right-to-left reading and current-source search. Select the reader fixture after installation and verify that only its result appears. For the four-source baseline, restore the prior comic selection at cleanup, then relaunch to check inventory and selection. For the empty baseline, check the empty search screen after relaunch.

During installation, check that the script URL survives Return unchanged. The reader tests limit the manual `Reader installation controls` attachment to installation stage, visible form bounds, keyboard visibility, input match, control geometry and whether controls are enabled and hittable. `Reader failure` records only the stage, preflight failure flag and B/1 request count.

- `Reader chapter tap` is attached after verifying a unique visible, hittable, enabled chapter button and immediately before the tap. Check chapter direction, button and counter frames, usable viewport and tap coordinates. The tap should target the center of the button’s intersection with the reading viewport, clear of the navigation bar and page counter. This identifies the target without proving a chapter change or a request.
- `Reader chapter state` is added only when the test catches an error thrown during the `reading` stage. It records loopback counts for the fixed pages A1–A3 and B1–B3, local frames for the counter and first image, and flags for gate expiry, chapter, loading, errors, empty state, chapter controls and first-image presence. A zero B/1 count means only that the fixture had not received that request when sampled. Check tap geometry and chapter state before assigning a cause.

XCTest waits separately for the first B/1 request to arrive and for the worker handling that request to finish after release. Worker completion confirms only that the loopback response attempt ended. Manual screenshots cover only synthetic reader pages and the waiting state. XCTest captures failures independently of these limits. Review and redact `.xcresult` and attachments before sharing.

1. **Right-to-left paging.** Hold the first request for chapter B page 1. Check that old pixels disappear and no early duplicate arrives. Release it and verify paging, chapter changes and restoration of B page 3 and A page 2 after relaunch. Check chapter, counter and an image covering the viewport center, then compare actual screenshot colors at left and right sample points twice in succession.
2. **Exit and reopen during loading.** Hold the first B/1 request, leave the reader and reopen the same page. The second request must display the correct image before the old request is released. Recheck pixels and chapter positions after release. The loopback server must see exactly two B/1 requests, with no duplicate before reopening and no gate timeout. The old connection may already be cancelled, so releasing it cannot prove the app received a late reply. Run `swift test --filter ReaderPageIsolationTests` separately to verify directly that stale or closed-page results cannot publish.

Keep the separate regressions for vertical restoration `testVerticalReaderRestoresDecodedPageInViewport`, offline reading after shutdown `testDownloadedChapterReadsWithNoServer`, corrupt-image retry `testDownloadedChapterBadImageFailsThenRetries` and retry from Downloads `testAFailedDownloadCanBeRetriedFromTheDownloadsScreen`.

## Mixed collection and widget isolation checks

With Core ready on Mac, run the four Kit suites first, then regenerate the project. Use the dedicated blank iPhone simulator above and `NK_UI_DEVICE` and `RUNNER_TEMP` from the same shell. Both classes run only in Debug simulator builds and launch separate scenes. Each case creates a fresh temporary directory and a private UserDefaults suite. Use no personal data, seeds or shared test storage. Check the assertions and the `cleaned` teardown receipt in `.xcresult`.

```sh
swift test --no-parallel --filter 'ShelfCatalogTests|NovelShelfCatalogTests|WatchlistCatalogTests|TideWidgetTests'
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/collection-widget" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZTideCollectionIsolationTests \
  -only-testing:NekularityUITests/ZZTideWidgetIsolationTests test
```

- [ZZTideCollectionIsolationTests](../UITests/ZZTideCollectionIsolationTests.swift) sets `NK_COLLECTION_ISOLATION=1`. Select works sharing an ID across types in the production `TideCollection`. After removal and identical re-addition, the stale selection and its retry should be rejected without an undo receipt. Select again, remove and undo. Check each folder’s original position and metadata for the same comic.
- The [collection fixture](../App/TideCollectionIsolationFixture.swift) injects a local error only in the novel writer. After comic and watchlist removal succeeds, add a revised comic with the same ID. Unblock writes and retry only the novel. Undo should preserve the revised comic, restore the other folder’s entry and count the existing work once. If novel writes fail again during undo, retry only the novel. Each `Inspect` reads the comic and novel shelves through fresh stores and reads `video-watchlist.json` directly. Check raw bytes, the mirror, unselected works, reading progress and per-store write counts. This does not simulate system disk exhaustion or process restart.
- [ZZTideWidgetIsolationTests](../UITests/ZZTideWidgetIsolationTests.swift) sets `NK_WIDGET_ISOLATION=1`. Exercise a missing required field, malformed JSON and an unreadable watchlist. Expect a `nil` projection with no changes to snapshot, grant, expiry marker or reload count. Repair the file and verify publication resumes. Write `[]` and check empty shelf statistics with resume progress preserved. Switch profiles with identical displayed values, check token rotation and deliver the stale callback and precomputed snapshot separately. Also fail candidate construction and verify that the original snapshot and creation time return and subsequent updates can publish.
- The [widget fixture](../App/TideWidgetIsolationFixture.swift) uses SwiftUI observation and the real [projection, bridge and file writes](ARCHITECTURE.en.md#mixed-collections-and-widget-snapshots), with readback from temporary files. It counts reload requests without mounting the full production host or attaching downloads. Verify actual App Group access, extension reads, system timeline refreshes and Live Activities separately with the [device checklist](DEVICE-ACCEPTANCE.en.md).

## Run source prompts and Magpie interactions serially

With Core ready, select a dedicated blank iPhone simulator as above. Keep `NK_UI_DEVICE` and `RUNNER_TEMP` in the same shell. Both suites can share this simulator without seeded sources or real accounts. Regenerate the project and use both full class selectors. Do not use `NK_UI_ONLY`. Keep loopback port 18731 free and avoid concurrent reader cases or `LegacyBaselineTests`.

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/prompt-magpie" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZSourcePromptTests \
  -only-testing:NekularityUITests/ZZMagpieInteractionTests test
```

The [launch entry](../App/NekularityApp.swift) enables these isolated scenes only in Debug simulator builds. Each case sets its own launch variables. Inspect the test report for actual case execution and assertions in both classes.

- [ZZSourcePromptTests](../UITests/ZZSourcePromptTests.swift) sets `NK_SOURCE_PROMPT_TEST` to `queue` or `verify`. The [prompt fixture](../App/SourcePromptFixture.swift) exercises the production sheets for consecutive replies, swipe dismissal and late callbacks. The verification case serves `http://127.0.0.1:18731/login` itself. Check in the WebView that stale cookies are rejected and a fresh session can verify after rollback. The fixture suspends and resumes the prompt queue directly. Live site sign-in and the complete profile switch remain outside its scope.
- [ZZMagpieInteractionTests](../UITests/ZZMagpieInteractionTests.swift) sets `NK_MAGPIE_INTERACTION_TEST=1`. The [local provider fixture](../App/MagpieInteractionFixture.swift) passes a temporary folder to `importPackage(at:)` and loads valid packages through the real `CoreMagpie`. Use dummy in-memory credentials to check sign-in, options, sign-out, retention after a rejected package and a new runner after successful replacement. Reopening rebuilds `MagpieAccounts` in the same process, reusing in-memory credentials and reading packages and options from disk. Verify the system file picker, provider network and real accounts, Keychain recovery across launches and physical devices separately.

## Rerun Studio navigation, draft isolation and version-specific revocation

Use the `NK_UI_DEVICE` and `RUNNER_TEMP` setup above with a dedicated blank iPhone simulator. All three Debug classes launch through the normal app entry. Each case supplies its own `NK_INTERFACE_DIR` and needs no preinstalled sources. Rerun `xcodegen generate` to include the new cases and [TideStudioTestInput.swift](../UITests/TideStudioTestInput.swift), shared by draft and revocation tests, in the test target. The helper checks the visible field and canonical text after each keystroke and expects a validation error when a required field is empty. Run the full class selectors serially.

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/studio-entry" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZMineInterfaceSwitchTests \
  -only-testing:NekularityUITests/ZZTideDraftIsolationTests \
  -only-testing:NekularityUITests/ZZTideVersionRevocationTests test
```

- [ZZMineInterfaceSwitchTests](../UITests/ZZMineInterfaceSwitchTests.swift) checks both routes to Studio, button reachability at accessibility text size, returning without applying and the home screen after applying 汐页 and restoring the original. It opens Settings → Switch library and checks the name of the single selected row on the Profiles (环境) page without creating or switching libraries. Matching names alone cannot establish that all data, updates and notifications are unchanged. Verify those separately.
- [ZZTideDraftIsolationTests](../UITests/ZZTideDraftIsolationTests.swift) opens Studio from Settings → Interface → Interface Studio. The first launch seeds a saved text. Normal cold launches reuse `NK_INTERFACE_DIR` and remove `NK_INTERFACE_SEED_TEXT` before reading persisted data. Compare the complete canonical draft A after denying or applying B, relaunching and restoring the original home. Applying an older version with the same ID should retain the newer draft until Save and apply in the matching editor. Relaunch and check the added node and saved contents.
  - `testDraftSurvivesOtherTextCancellationAndInvalidSaveAndApply` saves draft A, then cancels B’s permission prompt. Clear B’s required name and try Save draft and Save and apply separately. Both should be rejected without prompting for permission. Cold-launch and check the original home, draft A and saved B, comparing canonical text byte for byte. Applying B again should still require confirmation. Cancel and verify that both grants and events are empty in Permissions and records.
  - `testInvalidLaunchAndManifestKeepSavedTextAndDraftInSameDirectory` deliberately reinjects invalid text and `NK_INTERFACE_MANIFEST_DATA` in the same isolated directory. Check invalid Base64 first, then a text with B’s ID and a missing root alongside an empty manifest. Check the launch error separately from the error after tapping Import manifest. Next remove the text seed, inject only a valid manifest, open its preview and cancel. Remove both inputs before the final cold launch. Verify that errors clear, the original home remains and the canonical texts of draft A and saved B match byte for byte.
- [ZZTideVersionRevocationTests](../UITests/ZZTideVersionRevocationTests.swift) grants access to copy B, then the old and new versions of A. In Permissions and records, match exactly one row by text ID and the visible 12-character hexadecimal digest prefix. Require a single revoke button for that capability within the row. Revoking the old version should leave the new one usable. Revoking the new version should degrade the active page. After relaunch check both revocation events and verify that applying B requires no further prompt. The UI test does not read the full digest or grant record UUID. Run `swift test --filter TideAuthorizationIsolationTests` separately to check full digest and current record ID matching, including rejection of truncated digests and stale records.

Run the separate empty-library case `testDiscoverSectionOrderAndEmptyProfile` on a different simulator from `tide-visual`. The empty-library case creates and cleans up a temporary library. The visual script reinstalls the app and rebuilds fixtures. Even on separate simulators, serialize visual, reader and login verification cases that use loopback port 18731.

### Failed revocation writes and retry

Use a dedicated disposable blank iPhone simulator with `NK_UI_DEVICE` and `RUNNER_TEMP` from above. Regenerate the project and keep Xcode’s default simulator signing. Omit `CODE_SIGNING_ALLOWED=NO`. Only Debug simulator builds enable this entry. The [case](../UITests/ZZTidePermissionPersistenceTests.swift) sets `NK_PERMISSION_PERSISTENCE=1`. The [isolated fixture](../App/TidePermissionPersistenceFixture.swift) mounts the production [Permissions and records page](../App/TideCapabilityViews.swift) directly, bypassing the production `AppModel`.

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/permission-persistence" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZTidePermissionPersistenceTests/testFailedRevokeBlocksImmediatelyAndRetryPersistsExactlyOnce test
```

1. The target and control texts each have a persistent grant for `localData`. After verifying file identity, the fixture restricts POSIX write permissions only on the temporary `authorizations/records.json` and its parent directory to block atomic replacement. Revoke the target on the production page. Check for the save error and Retry saving restrictions. Check with `claimForExecution` that the current session immediately blocks the target and still allows the control. The original file bytes and audit events should stay unchanged. A fresh store should still read the original grants from disk.
2. Retry while writes are blocked and check that the change remains pending. Restoring write access alone should not commit it. Retry again. Check that the error and retry control disappear, only the target is revoked and exactly one new revocation event matches the text, capability and content digest. `Reopen` creates a new `TideInterfaceStore` in the same process and directory, reads back grants and events and displays the permissions page again.
3. Check for the `cleaned` teardown receipt. Cleanup verifies temporary directory ownership, restores permissions only if the original file identity still matches and removes this run’s directory. Separately, `swift test --filter TideAuthorizationIsolationTests` injects a failing `writer`. The UI fixture uses no real account or external service and does not test recovery after a forced process termination.

## Run profile switching during service package writes in isolation

Run [ZZServiceProfileSwitchTests](../UITests/ZZServiceProfileSwitchTests.swift) on the disposable simulator selected above. Keep `NK_UI_DEVICE` and `RUNNER_TEMP` in the same terminal. This command builds and runs the Debug cases directly without a source seed or loopback servers.

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/service-switch" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZServiceProfileSwitchTests test
```

The [launch entry](../App/NekularityApp.swift) checks `NK_SERVICE_SWITCH_TEST` only under `DEBUG && targetEnvironment(simulator)`. Each case sets `install`, `remove` or `reject` through `XCUIApplication.launchEnvironment` automatically. The [isolated scene](../App/ServiceProfileSwitchFixture.swift) uses a temporary directory, separate defaults and the real `ProfilesView`, `ServiceStore` and `ProfileStore`. It controls write timing on a background worker and uses Core to validate and process the fixture package. Check the displayed target, exactly one switch after installation or removal, continued work after cancellation, selection of a newly created profile after cancellation, and a visible reason with the original profile retained after rejection. Verify case execution and cleanup. The scene bypasses the full production `AppModel` switch and does not exercise the system file picker or physical devices.

### Studio import size boundaries

1. **Read-only source check.** Run `python3 scripts/check-studio-import-limits.py` at the repository root. The [script](../scripts/check-studio-import-limits.py) reads only `App/TideInterfaceStudioView.swift`. It checks JSON picker routing, metadata preflight, the byte guard shared by file data and in-memory input, and the absence of a direct manifest commit during preview. It also checks that text and interface packages retain their size guards. It neither executes Swift nor opens the system picker.
2. **Kit boundary tests.** On a Mac with Core ready, run `swift test --filter TideInterfaceImportLimitTests`. The [cases](../Tests/NekularityKitTests/TideInterfaceImportLimitTests.swift) pad valid JSON with trailing spaces. Modern texts and whole packages should import without automatic application at 256 KiB plus one byte and exactly 1 MiB. One byte over 1 MiB must be rejected even when application is requested. Reopen and check that the original or applied home, draft and user texts remain intact. First-generation pages are tested separately at 256 KiB and one byte over.
3. **Manifest preview and replacement protection.** In the same suite, `manifestPreviewAtLimitAndOneByteOverPreservesExistingState` starts with an applied home and an existing draft. It calls `readManifestPackage` on a v1 manifest of exactly 256 KiB for preview. Add one space and both the preview read and import with `replaceExistingDraft: true` must fail. Check that the draft revision and original bytes of `active.json` and `draft.json` stay unchanged. Verify the home, draft, user texts and empty grant and audit records in both the original store and a new store on the same directory.
4. **System file picker.** Separately select real JSON files through Files in Studio. If metadata indicates a manifest larger than 256 KiB, check rejection before reading. Studio proceeds to read when metadata omits the size. An excessive byte count after reading must block preview. Compare the [two stage-specific messages](INTERFACE-PAGES.en.md#imports-drafts-and-crash-recovery). Neither the legacy Kit `256 KB` wording nor Debug in-memory injection establishes which picker path ran. Record unexercised branches separately.

### Studio launch restrictions

Studio [launch overrides](../Sources/NekularityKit/Interface/TideInterfaceLaunch.swift) are independent of this scene. Only Debug accepts `NK_INTERFACE_DIR`, `NK_INTERFACE_SEED_TEXT` and `NK_INTERFACE_MANIFEST_DATA`. Text and manifest inputs use Base64. A text seed requires a directory name beginning with `interface-`, at most 80 characters total, using only letters, digits, hyphens and underscores. The [store](../Sources/NekularityKit/Interface/TideInterfaceStore.swift) also checks the actual directory’s final component prefix and recovery state. After normal validation a seed writes user text without applying it. A missing or invalid directory name falls back to `Interface` and refuses seed writes. Tapping Import manifest opens the injected manifest in preview. Importing it as a draft still requires confirmation. Release ignores these overrides, including seed and manifest inputs passed directly to the launch initializer.

To rerun preview alone, replace `-only-testing:NekularityUITests/ZZServiceProfileSwitchTests` in the service package switching `xcodebuild` command with `-only-testing:NekularityUITests/ZZInterfaceCapabilityTests/testRealPreviewZeroSideEffectsAndRenderIsolation`. [This case](../UITests/ZZInterfaceCapabilityTests.swift) sets `NK_INTERFACE_TRACE_RUNS=1` itself. Only in Debug does the [renderer](../App/TidePageRenderer.swift) count script runner invocations by node ID across the process. Read the accessibility value of `interface.script.node-live`. Expect 0 throughout preview and rotation, 1 after applying, and still 1 after denying permissions for another text. The counter measures invocations only. Check actual transport requests, file changes across preview, authorization records and remaining one-time grants separately. An empty permission list or a zero script count alone cannot establish absence of those effects.

### Rerun preview isolation with live cover controls

With Core ready, run [ZZTidePreviewIsolationTests](../UITests/ZZTidePreviewIsolationTests.swift) on the dedicated iPhone simulator selected above. The [launch entry](../App/NekularityApp.swift) enables the [isolated scene](../App/TidePreviewIsolationFixture.swift) only in Debug simulator builds. The test runner listens on a dynamic port at `127.0.0.1`, generates a random route and supplies the launch parameters. The fixture installs a bundled test source and uses an in-memory media token. No external source, account or manually started server is needed.

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/preview-isolation" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZTidePreviewIsolationTests/testPreviewThenLiveTransportAndUnrelatedAuthorizationsKeepTheScrolledPage test
```

Use the same text A and temporary stores for preview first, then unmount preview and render in normal interactive mode. Check the assertions alongside the `Preview isolation and positive controls` attachment in `.xcresult`.

1. Preview shows sample works. The `probe` script count should remain 0 across rotation and redraws. The loopback server should receive zero ordinary cover, media cover or unexpected requests through the observation period after unmounting. Each `Check` compares file paths, bytes, modification times and file numbers under the temporary root, plus isolated defaults, applied text, draft, grants and audit records. A’s one-time grant should retain its ID and `usesRemaining` of 1 with no pending authorization writes or persistence errors.
2. `Live` should show the fixture comic and video and a `probe` count of 1. For each route, verify positive counts for both requests received and PNG responses successfully sent. The ordinary cover `comic.png` must omit `X-Emby-Authorization`. The media cover `Items/episode/Images/Primary?maxHeight=480` requires that header with the test token. Sending a response alone cannot establish on-screen image decoding.
3. Tap `Enter second`, swipe up to `Third page anchor` and record the center of the `trace` node. Grant access first to B with a different ID, then to A2 with A’s ID and different content. Each grant should add a separate audit event while A’s grant ID, remaining use and original event ID stay unchanged. Keep the third-page anchor and return button visible, the `trace` count at 1 and each center coordinate within 2 pt of its original value. The first-page entry should be untappable. Return home and verify cleanup.

Coverage is limited to the two cover paths through `TideInterfaceRenderer` and the snapshots above. Direct calls to private Artwork components bypassing the parent renderer, product-level per-domain networking and live site behavior require separate verification.

## Shared tests and UI evidence

Run after the preceding `build-for-testing` succeeds. Use a fresh output directory per run and keep simulator signing enabled for Keychain coverage.

```sh
bash scripts/run-swiftui.sh Nekularity com.laincat.nekularity shared-ui
result="$(head -n 1 "$RUNNER_TEMP/shared-ui/result-path")"
xcrun xcresulttool get test-results summary --path "$result"
xcrun xcresulttool get test-results tests --path "$result" > "$RUNNER_TEMP/cases.json"
python3 scripts/check-shared-ui.py "$RUNNER_TEMP/cases.json"
```

- The shared script checks four fixture sources and starts the [standard AI service](../UITests/Fixtures/standard-ai/README.en.md) on 18796 plus the theme servers. Inspect `.xcresult` and service logs. `check-shared-ui.py` checks case identities and allowed skip reasons. To target other classes use full selectors such as `-only-testing:NekularityUITests/ZZInterfaceStudioTests` and prepare the services they require.
  - The [standard AI Kit stream tests](../Tests/NekularityKitTests/StandardAIStreamDeliveryTests.swift) are top-level functions. Run `swift test --filter 'streamPiecesArriveInOrder|terminalStreamRejectsRetainedEmitter|streamStopsAtCancellationOrRetirement|aSupersededStreamIsDropped|streamAllowsUnrelatedDelegateWorkWhileMainIsBusy|cancellingAFullStreamReleasesTheDelegate|streamMainBurstHandlesReentrantReplacement'` and confirm that all seven functions execute. Exercise both `false` and `true` for `throwing` in the terminal and superseded request cases, `retire` for cancellation or retirement, and `replace` for reentrant replacement.
  - The first piece must arrive before the operation ends. Deliver each subsequent piece once in order before the terminal result. Keep the same profile active at the same revision. Invoking the retained emitter inside either terminal callback or after task completion must neither append pieces nor restore cleared partial text.
  - While the main thread is busy, unrelated work on the same serial delegate queue must proceed after a single background emission. Expect `piece` followed by `answer`.
  - Separately test cancellation with a full [per-request buffer](../Sources/NekularityKit/AI/StandardAIRequest.swift). Its current capacity of 64 pieces specifies neither a byte limit nor a performance guarantee. Further background sends may wait at capacity. After cancellation, subsequent work on the same queue must proceed. Verify a cancelled task, an idle request and no delivered pieces, result or error.
  - Emit 129 pieces synchronously on the main thread. At capacity, the oldest piece is delivered inline. Without replacement, the first 65 pieces must be visible immediately after the loop, then all 129 in order followed by `answer` at completion. If the callback for the first piece `0` starts a replacement request reentrantly, expect only `0` at loop exit and only `catalog` appended afterward. Both branches must finish idle.
  - Cancelling the request or retiring its profile must cancel the task and clear the busy state. Releasing the old operation must deliver no late pieces, result or error. After replacement, late pieces, results and errors from the old request must leave the new request intact and cannot clear its `isRunning` early. These cases simulate the request interface.

**Standard AI loopback.** Run [ZZStandardAIStreamTests](../UITests/ZZStandardAIStreamTests.swift) only on a dedicated disposable simulator with `OpenAI Chat` unconfigured. Leave the endpoint, model and key empty. Never prefill settings or use real credentials. Stop on invalid configuration, denied Keychain access, an unexpected alert or an ambiguous or missing key field in the verified form. Do not overwrite or clear existing data.

`shared-ui` starts its shared service and stops it on exit. For standalone runs, avoid overlap with the shared suite and reserve `127.0.0.1:18796`. For each method, start a fresh [dedicated service](../UITests/Fixtures/standard-ai/serve.py) from the repository root in a second terminal. Keep the default interval. Confirm that this process reports `ready` with the expected address and port. Run only the corresponding command in the original terminal used for the pinned build. Check the evidence and stop the service before starting the next run.

```sh
ai_run=$(mktemp -d) && python3 UITests/Fixtures/standard-ai/serve.py --port 18796 --log "$ai_run/ai.jsonl"
```

For normal completion, verify the writing indicator appears, the full streamed answer appears in order and the indicator disappears. This case also uses `GET /requests` to check for exactly one new request body since before app launch with `stream=true` and model `fixture-model`.

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/ZZStandardAIStreamTests/testStreamedAnswer
```

For cutoff, expect an incomplete-stream error. The writing indicator must disappear without a partial answer or a completed stream label. Both cases use `/v1`. Synthetic input triggers the cutoff.

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/ZZStandardAIStreamTests/testStreamCutoff
```

- **Direct assertions.** Both cases record the `GET /events` count immediately before sending and inspect only events after that offset. Require exactly one `request` with `endpoint=chat/completions`, `authorized=true` and `cookie_present=false`. Match `stream_complete` or `stream_cut` to that request’s integer `id`. On the shared service use the actual `id` for this request, which may differ from 1.
- **Manual checks.** Within this run’s event range in `ai.jsonl`, follow the same `id` from `request` to `streamed` with `protocol=chat`. Expect `mode=normal`, `stream_complete` and `sent=4` for completion, or `mode=cutoff`, `stream_cut` and `sent=2` without a completion marker for cutoff. Read `mode` on `streamed` and `sent` on the terminal event. Do not count a pass if the service is unavailable and the case skips, either evidence file is missing or invalid, or only stale events are present. Stop on an invalid or rejected request.
- **Cleanup and privacy.** If the case modified the form, verify after relaunch that the configuration still matches the stage reached. Clear the key only if this case saved it and the state is consistent. Verify the key is absent, reset the endpoint and model, and confirm the form is empty. Stop reusing the simulator if cleanup fails. `ai.jsonl.requests.jsonl` stores synthetic request bodies. A `rejected` event may also contain a body. Inspect both files locally in `$ai_run` for standalone runs or `$RUNNER_TEMP/shared-ui` for the shared suite. Never paste or upload bodies. Stop a standalone service with `Ctrl+C` and delete the run’s request file and event log after verification. Verify external services separately.

- [Media server loopback](#media-server-loopback) and [legacy media shelf upgrade](#legacy-media-shelf-upgrade) cover playback requests and older archives separately.
- Also check `ZZInterfaceVisualEditorTests`, `ZZInterfaceCapabilityTests`, `ZZInterfaceGeneratorTests` and `ZZInterfaceLinkageTests`. Verify focus and effects when replacing equal-count content, cancelling a prompt, revoking another revision, rotating and reopening.
- Dedicated captures are excluded. `bash scripts/run-swiftui.sh Nekularity com.laincat.nekularity tide-visual` rebuilds visual data and overrides the status bar. `testBoardDragOrderSurvivesRelaunch` verifies drag order. See [design review](DESIGN.en.md) for the full capture project and cleanup.
- `NK_UI_TESTS=1` makes `verify-ios.sh` choose an iPhone automatically. `NK_UI_SEED` selects a seed. `NK_UI_ONLY` expands method names within the `NekularityUITests` class only. It cannot select `ZZ` classes.

### Media server loopback

Use a dedicated blank iPhone simulator as above. Keep default simulator signing for Keychain access and omit `CODE_SIGNING_ALLOWED=NO`. [ZZMediaServerAuthTests](../UITests/ZZMediaServerAuthTests.swift) starts its own loopback servers with a dummy token. Reserve ports 18741–18749 exclusively on the host for the full class. The dual-server case needs both 18746 and 18747 at once. `testUpdateAllReportsCurrentRatherThanFailing` also uses 18741. Run it separately even on another simulator.

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${NK_UI_DERIVED:?}" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZMediaServerAuthTests test
```

Inspect the case assertions in `.xcresult` and loopback counts for each scenario. Keep the dummy token out of every request URL.

| Port | Acceptance criteria |
|---|---|
| 18741 | Start playback from the server browser. Check sign-in and stream `GET` requests. Artwork and all origin stream requests must carry the test token in `X-Emby-Authorization`. The server must finish sending a nonempty 206 response to at least one `GET` with `Range`. A `HEAD` probe alone is insufficient. |
| 18742 → 18743 | The origin must receive a stream `GET` with `X-Emby-Authorization`. A request must reach the redirect target. Its headers must contain neither the token nor any of the names `X-Emby-Authorization`, `X-Emby-Token`, `X-MediaBrowser-Token` or `Authorization`. Zero arrivals fail the check. |
| 18744 | All stream requests must carry the test token in `X-Emby-Authorization`. The server must finish sending a 401 response to a stream `GET`. Check that subsequent requests never fall back to a query-string token. |
| 18745 | Start playback in `MediaHubView`. Check `X-Emby-Authorization` on artwork and streams, a stream `GET`, a nonempty 206 and progress reporting after closing. Record fresh counts immediately before tapping the `RexContinueWatching` row. Relative to that baseline, resuming must add an authenticated stream `GET` and a fully sent, nonempty 206 `Range` response. Closing again must add a progress report. |
| 18746 and 18747 | Two loopback servers share a display name and item ID `item-7` but use distinct dummy credentials and starting positions. Record the single new row’s stable ID after each addition and confirm the IDs differ. Open each item by stable server ID through the server browser both initially and after a cold launch. |
| 18748 | Stream requests must carry the test token in `X-Emby-Authorization`. The loopback server should finish sending a 403 response to a stream `GET`. Check for no miscounted 401, no unknown fallback route and no credentials in retry URLs. |
| 18749 | Rewind in the server browser, close the player and check the report. Re-enter the server by stable ID to refresh the catalog, then reopen the same item. Check requested start, playback clock, nonempty 206 and authenticated report separately for both plays. |

On 18745 only exact `POST /Users/u1/Items/item-7/UserData` requests count as reports. Each must carry `X-Emby-Authorization` and a nonnegative integer value for `PlaybackPositionTicks`. Booleans are invalid. The last value sampled after the first close must strictly exceed the injected ticks and remain below the test clip’s 95% end threshold. The last value after closing resumed playback must be at least the first round’s value. Equality is allowed. The hub takes the greater of the server’s whole-second position and the eligible local position. Continue Watching uses local history. Check the requested start and changes in `video.elapsed` separately.

For 18748 alone, replace the class selector above with `-only-testing:NekularityUITests/ZZMediaServerAuthTests/test403StreamRefusalDoesNotFallbackToURLToken`. For both 18748 and 18749, check cleanup against the newly added server’s stable ID, name and address.

**18749 rewind and reopen**

1. **First play.** The catalog starts at `65_000_000` ticks (6.5 seconds). Truncating to whole seconds gives an expected `start=` of 6 seconds in `video.diagnostic`. The `video.elapsed` clock must strictly exceed 6 seconds. Check that the server finishes sending a nonempty 206 for an authenticated stream `GET` with `Range`.
2. **Rewind and close.** Tap `video.back15` and observe the clock return to 2 seconds or less. Before closing the player, obtain a second clock reading that strictly exceeds the first low reading and is at least 1 second. The test fails if it cannot obtain such a reading. After closing, check for at least one `POST /Users/u1/Items/item-7/UserData`. The first round’s final `PlaybackPositionTicks` must be at least `10_000_000` and below `40_000_000` (at least 1 second and under 4 seconds).
3. **Reload the catalog.** Return to the server list, record `itemsHits` and `itemsAuthed`, then re-enter by the same stable ID. Both counts must increase. The refreshed catalog’s `lastReturnedItemTicks` must match the first round’s final report. When the item row reappears, record counts of stream `GET` requests, nonempty 206 responses, reports and parsed tick values before tapping it.
4. **Replay and close.** Verify a new authenticated stream `GET` and a new nonempty 206. Divide the refreshed catalog ticks by `10_000_000` and truncate to whole seconds for the expected replay start. Check `start=` again. The `video.elapsed` clock must strictly exceed that expected start. The 5-second threshold applies only to shelf resume. A lower catalog position can still yield a nonzero start. After closing, the report count must increase. Exclude tick values recorded before the tap. At least one new valid value must remain, and the last must strictly exceed the expected replay start in seconds multiplied by `10_000_000`.
5. **Check both rounds and clean up.** Both `start=` comparisons allow a tolerance of 0.1 seconds. Verify `userDataTicks.count == userDataHits` after each close. Every report must yield a nonnegative integer tick value. Streams and reports must carry `X-Emby-Authorization`. Keep tokens out of URLs. Locate the unique row by the added server’s stable ID, verify its name and address, then confirm that removal drops only that ID from the set.

This case refreshes the catalog in the same process. It leaves direct reuse of an unrefreshed row, cross-profile conflicts and external server persistence untested.

**Same-name server checks**

The class selector above includes the dual-server case. To run it alone, use the dual-server method selector in the diagnostics list below. Keep the simulator and app container intact. Play A then B, let the case relaunch the app, then reopen A and B in order by their original stable IDs through the [server browser](../App/MediaServersView.swift). Check requested start, observed whole-second clock and progress reports on all four passes. Port 18745 exercises `RexContinueWatching` separately.

1. **Initial playback.** The `start=` value in `video.diagnostic` must equal the server’s injected ticks converted to whole seconds by truncation via `PlaybackProgress.seconds(fromTicks:)`. The accessibility value of `video.duration` gives current playback time rounded to the nearest second. Both servers must yield a clock reading above their respective starts. Missing the threshold by the deadline fails the assertion.
2. **Resume points.** Each server’s last initial `PlaybackPositionTicks` must strictly exceed its original injected ticks. Convert the reported ticks to seconds and round to the nearest second to derive the expected [shelf](../Sources/NekularityKit/Shelf/ShelfStore.swift) position. The two positions must differ. Each must exceed its truncated start and remain below the clip’s 95% end threshold to qualify for resume. Whole-second readings cannot replace the raw tick comparison.
3. **Cold relaunch.** `start=` must exactly match the expected resume point for that server. The whole-second clock must reach that point. Equality is allowed. Separately examine only the new `UserData` reports for each server on this pass. At least one per server must strictly exceed that server’s current `start=` converted to ticks. This checks subsecond progress without requiring the displayed clock to advance another whole second.
4. **Traffic isolation across all four passes.** Each pass must add a stream `GET`, a fully sent nonempty 206 `Range` response and a `UserData` report after closing on the selected server. Streams and reports must carry that server’s token in `X-Emby-Authorization`. Each report needs a valid nonnegative integer tick value. The other server’s stream `GET` and report counts must stay unchanged. Neither server may receive the other’s token in a URL or request header. Loopback checks receipt of reports. Verify persistence on a real server separately.

**Verify diagnostics for each launch**

The following four methods cover 18741, 18745, the 18746/18747 pair and 18749 respectively. They explicitly set `NK_VIDEO_DIAGNOSTIC=1` to request engine logging. Run them separately, replacing the class selector above with one full selector per run.

- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testLoopbackMediaServerHeaderAuthAndCleanURLs`
- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testLoopbackMediaHubAndContinueWatchingWithProgressWriteback`
- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testSameNameDualServersResumeAndWritebackIsolation`
- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testActiveRewindAndReplayPersistsAndReopensAtRewoundPosition`

The cases do not automatically inspect `Documents/engine.log`. Identify logs by simulator, method and launch time. Record file state before each launch. Before the next launch confirm new, nonempty, readable output and scan only that launch’s new content locally for credential markers. The dual-server case plays media on the initial and cold launches, then relaunches again after cleanup to inspect the list. A final scan cannot establish what the two playback launches logged. Mark any launch lacking separate evidence as inconclusive. Report read status separately from hit counts. Disabled diagnostics and missing, empty, unchanged or unreadable logs cannot count as zero hits. Never display log contents, credentials or test markers.

**Verify cleanup.** The dual-server case checks each uniquely added row’s stable ID, shared name and address before registering it for cleanup. On the normal path remove B by ID, confirm A remains, then remove A. For each target still present, verify that the ID set loses only that target. Once both IDs are absent, relaunch the app and check that neither returns in the server list. Fallback removal after an interrupted run lacks these checks. Inspect leftovers separately. Preserve results before disposing of this run’s dedicated simulator.

**Kit playback sessions and report ordering**

Run from the repository root on a Mac with Core ready.

```sh
swift test --no-parallel --filter 'MediaPlaybackSessionIsolationTests|MediaProgressReportTests'
```

- [MediaPlaybackSessionIsolationTests](../Tests/NekularityKitTests/MediaPlaybackSessionIsolationTests.swift) simulates player callbacks with in-memory tokens and a shelf in memory. A test endpoint records each request. `consumeProgress` first checks `isCurrentPlayback(_:)`. If it passes, the helper updates the shelf and then reports progress. Server A initially reports 6.5 seconds. The shelf records 7 seconds for A and has no entry for B. After removing A, replacing its token or manually retiring reports, the helper returns `nil` immediately when the stale callback fails the check. It skips the shelf write and the call to `reportProgress`. Separately call `reportProgress` directly with the stale session. Expect `.discarded` and only the original request at the endpoint.
  - A fresh session should return `.sent`. After token replacement, the shelf records 1 second for A and no entry for B. After removing A, B records 2 seconds and A stays at 7. After manual retirement and completion of pending reports, use a new store instance. A records 0 seconds and B still has no entry. Expect exactly two requests in each case. Check the destination URL, token in the authorization header and ticks for each request.
- [MediaProgressReportTests](../Tests/NekularityKitTests/MediaProgressReportTests.swift) uses an endpoint that can hold the first response. Check same-account, same-item ordering, rewind, replay at zero, continued reporting after failure, reopening and account changes. Compare received and completed requests separately. A sent write may finish after session invalidation.

Both suites call `retireProgressReports()` and `finishProgressReports()` directly. `switchProfile` in [AppModel](../App/NekularityApp.swift) follows the same sequence: after `prepareSwitch` finishes its final flush and commits, it synchronously calls `retireProgressReports()` on the old `MediaServerStore` and registers a background `finishProgressReports()` task under the original library ID; switching to another library does not wait for old requests, whereas rapidly reopening the same library ID awaits that drain task and runs `Task.checkCancellation()` before `build`; failed switches that roll back, interface switches and hiding columns never trigger retirement. [MediaProfileSwitchTests](../Tests/NekularityKitTests/MediaProfileSwitchTests.swift) (`swift test --filter MediaProfileSwitchTests`) verifies `MediaServerStore` directly in Kit alongside `ProfileStore.prepareSwitch` and `ServiceStore.prepareForSwitch` following this host sequence, including cancelled waits and failed switches, without directly running `AppModel`, launching a player or contacting an external server.

### Legacy media shelf upgrade

The [upgrade script](../scripts/check-media-shelf-upgrade.py) requires Python 3.10 or later. Its offline self-test checks synthetic shelf comparisons and device ownership rules without reading user files or launching the app or a simulator.

```sh
python3 scripts/check-media-shelf-upgrade.py --self-test
```

On Mac use the default CoreSimulator device set, full Xcode and `Debug-iphonesimulator/Nekularity.app` built above from the same revision. Copy a complete installed, compatible iOS 26 or newer runtime identifier from the list, for example `com.apple.CoreSimulator.SimRuntime.iOS-26-0`. Check compatibility with the default `com.apple.CoreSimulator.SimDeviceType.iPhone-16`. If needed, pass a compatible installed iPhone type’s full identifier via `--device-type`. The script installs and launches only on a simulator it creates itself. It accepts no existing device UDID.

```sh
xcrun simctl list runtimes
printf 'Installed iOS runtime identifier > '
read -r NK_SHELF_RUNTIME
python3 scripts/check-media-shelf-upgrade.py \
  --app "${NK_UI_DERIVED:?}/Build/Products/Debug-iphonesimulator/Nekularity.app" \
  --runtime "${NK_SHELF_RUNTIME:?}"
```

- The script seeds a synthetic library and shelf in a fresh container without real sources, servers, accounts or user archives. Through normal startup, check removal of unsafe cover references, separate identities and progress for same-name servers, and retention of unbound legacy rows and ordinary favorites. After a cold launch check unchanged contents, file number and modification time, and confirm the default `shelf.json` was never created.
- The optional immutable-file check verifies preservation on blocked writes and retry on the next launch after unlocking. Run `swift test --filter MediaArtworkPrivacyTests` separately for in-process filtering and `flush()` retry. `SKIP immutable-file=0` leaves the blocked-write case unverified. `SKIP app-log-evidence=0` means no log evidence for the launched processes. The log check looks for synthetic markers only in a limited window of app logs on the new simulator.
- Inspect the exit status and the `owned-devices-deleted=1` cleanup receipt. Record `FAIL` or a nonzero exit as failure and list skips separately. The script deletes only a device with a creation receipt and verified ownership. If `unconfirmed-create=1` appears, verify ownership before cleanup. Never delete a device by name alone.

## What the workflows cover

| Workflow | Trigger and scope |
|---|---|
| [kit-macos](../.github/workflows/kit-macos.yml) | Path-filtered pushes and PRs, schedule or manual. Builds Core and Kit and runs serial Kit tests. Live checks require manual `level_sources` |
| [app-build](../.github/workflows/app-build.yml) | Path-filtered PRs or manual. Normally builds simulator tests, captures screens and runs shared cases. `drag_base` selects drag comparison |
| [ios-live-sources](../.github/workflows/ios-live-sources.yml) | Manual public-network tests. Check install, search, details and reading with counts, dimensions and bytes from `source-probe.log` and `scripts/check-live-probe.py`. Report site failures individually |
| [ios-release](../.github/workflows/ios-release.yml) | Device package and test compilation. UI execution is optional and tag refs can publish. See the [release guide](RELEASE.en.md) |

With the default Core checkout, run `python3 scripts/fixtures/magpie-http/run.py build/core` for [Magpie loopback](../scripts/fixtures/magpie-http/README.en.md). Loopback, the [subtitle fixture](../UITests/Fixtures/media/hls-subs.en.md) and simulators cannot replace [device and authorized account checks](DEVICE-ACCEPTANCE.en.md).
