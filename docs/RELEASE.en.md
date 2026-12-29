# Release, signing and rollback

English | [简体中文](RELEASE.md) · [Development guide](DEVELOPMENT.en.md)

## Identify the candidate

1. Match `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` across `Nekularity` and `TideWidgets` in [project.yml](../project.yml). Increment the build number for a new public build. Record the candidate commit, actual Core revision, resolved `Package.resolved` and Xcode version. Builds following upstream branches may resolve different code.
2. Run [development checks](DEVELOPMENT.en.md) and [relevant regressions](TESTING.en.md) from a clean build directory. Record whether simulator and [device checks](DEVICE-ACCEPTANCE.en.md) actually ran. Keep logs, result bundles, skip reasons and a known-good rollback artifact.
3. Verify the bundle includes [LICENSE](../LICENSE) and [COPYING](../COPYING). The LGPL-3.0-or-later App Store / DRM exception covers the binary distribution path only. Complete corresponding source including modifications remains required. Review dependency licenses, attribution and store terms before distribution. Preserve [fixture credits](../UITests/Fixtures/media/hls-subs.en.md).

## Build and publication triggers

[ios-release.yml](../.github/workflows/ios-release.yml) runs manually or on a `v*` tag push. Select a branch for a manual candidate build. The publish step checks the `refs/tags/v` prefix, so manually selecting a version tag can also publish. The job builds Core, runs Magpie loopback, docs and Swift checks, Kit tests, an unsigned Release device build, built ATS checks and simulator test compilation. It packages and uploads `Nekularity-unsigned-ipa`.

UI tests execute only with `ui_tests` enabled. Manual `ui_only` takes comma-separated `XCUITestClass/testMethod` entries. Once release is authorized, verify the commit before creating an annotated version tag. `vX.Y.Z-beta.N` matches `v*-beta.*` and creates a prerelease with latest disabled. Other qualifying tags use regular publication. Review generated notes and add user-facing changes, compatibility and limitations. Keep tags fixed when editing notes. The app reads `CFBundleShortVersionString` from the built product: a Release `X.Y.Z-beta.N` enables the beta home default; other versions and Debug do not. The same IPA from GitHub and AltStore does not distinguish installers or index tracks. Verify a fresh library, an in-place upgrade from build 38, relaunch after restoring the original home, and a stable build separately. Confirm the built-in `official.tide` is the actual design being shipped; default-selection tests do not validate its appearance. The Kit command `swift test --filter TideBetaHomeDefaultTests` verifies policy and storage only. Check that the generated Release app does not define `DEBUG` and that the built bundle carries the expected version, then launch the actual Release beta and stable control builds to verify behavior.

## Inspect the unsigned IPA

Run at the repository root on Mac. Set `ipa` to the downloaded `Nekularity.ipa` first. Extract to a fresh temporary directory and check each exit status.

```sh
ipa="$HOME/Downloads/Nekularity.ipa"
work="$(mktemp -d)"
shasum -a 256 "$ipa"
unzip -q "$ipa" -d "$work"
app="$work/Payload/Nekularity.app"
ext="$app/PlugIns/TideWidgets.appex"
test -x "$app/Nekularity" && test -x "$ext/TideWidgets"
test -s "$app/LICENSE" && test -s "$app/COPYING"
plutil -p "$app/Info.plist"
plutil -p "$ext/Info.plist"
sh scripts/verify-ats.sh --plist-only "$app/Info.plist"
```

Compare the artifact digest, size, both versions and build numbers, minimum OS 26.0, `com.laincat.nekularity` and `com.laincat.nekularity.widgets`. Check extension point `com.apple.widgetkit-extension`, `CoreRevision.txt` against logs, `NSSupportsLiveActivities`, background audio and both `TideGroup` values. Build products cannot establish signing, group access or system behavior.

## Re-signing and rollback

Use separate provisioning profiles from the same team. Replace both identifiers together when needed, with the app ID and a dot as the extension prefix. Grant both the same `TIDE_GROUP`, defaulting to `group.com.laincat.nekularity`. Without group access build with `TIDE_ENTITLEMENTS= TIDE_GROUP=` and check fallback entry. Sign the embedded extension before the app and inspect actual entitlements on both. Preserve signing identity and container access for upgrades.

Before rollback stop new writes, preserve important files and diagnostics and review [migration limits](MIGRATION.en.md). `.venera` cannot restore an entire container. On copies verify the previous package reads the new shelf, drafts, grants and credential scopes safely. For incompatibilities preserve originals and withdraw callers before implementations. Disable affected features and release a fix if needed. Never restore tokenized URLs, shared credentials or expired grants.

The [AltStore source repository](https://github.com/laincat/AltStore) generates its own index. After publication or rollback verify stable and prerelease tracks independently against the intended version, build, minimum OS, download URL and actual digest. Compare mirrors as needed. Investigate release flags and generation logs on mismatch. Avoid manual edits to generated files and verify synchronization explicitly.
