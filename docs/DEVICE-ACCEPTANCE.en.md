# Device and external service acceptance

English | [简体中文](DEVICE-ACCEPTANCE.md) · [Development guide](DEVELOPMENT.en.md)

## Establish a reproducible baseline

Sign and install the candidate per the [release guide](RELEASE.en.md). Record device class, OS, app version and build, commit, Core, player revision, installation method and group entitlements. Check Settings → Diagnostics. Record the minimum supported runtime and newer versions separately where available, with distinct iPhone and iPad results. Use test profiles, owned media and explicitly authorized accounts. Device `127.0.0.1` refers to the device itself.

Record original accessibility, audio and notification settings. Change one at a time and restore them afterwards. For each case record steps, expectation, observation, pass or fail and evidence file. Mark missing devices, permission, accounts or media as blocked with a reason. Track unrun cases separately. Preserve failures and redact accounts, tokens, private addresses, titles and device identifiers from logs and screenshots.

## Installation, data and profiles

1. Cold-start a clean install. Add a test source, read, favorite, download and save a Studio draft. Terminate and reopen. Separately upgrade a signed older build in place. Compare enabled sources, shelf, watchlist, offline images, credential ownership and drafts. Rehearse downgrade on copies only.
2. Disconnect and open a downloaded chapter. Verify visible images. Exercise damaged local comics, video import and large-library scrolling and record responsiveness and storage. Cancel a trusted backup preview, then confirm import and verify [item results](MIGRATION.en.md).
3. Queue two prompts in A, start a download or stream, switch to B and back. Check that old prompts end, stale results stay out and B has no A credentials. Also test cancellation, failed writes and recovery. Check WebView sign-in, sign-out and cookie separation for two sources on the same site.

## Audio, subtitles and Picture in Picture

Prepare a local file and a reachable stream over a minute long with audio, subtitles and no DRM. The [HLS fixture](../UITests/Fixtures/media/hls-subs.en.md) has no audio. Record actual engine, codec, network and audio route for each run.

| Action | Observation and evidence |
|---|---|
| Play for 10 seconds, stay on Home for 10, lock for 30 | Listen on speaker and headphones. Check lock-screen title, pause and resume. Compare clock and audio on return. Recording can stop at lock, so keep a redacted screenshot and listening notes |
| Enter PiP, go Home, move, pause, play and return | Check device support and record continuous frames and return position. Test native and available software decoding separately. Identify the actual VP9 or AV1 path |
| Switch Chinese and English subtitles, turn off, try AirPlay and an external display | Compare actual text, timing and removal on both displays independently of menu selection |
| Exit mid-episode and reopen. Also test failed startup, another episode and line changes | Default resume requires known duration, more than 5 seconds and less than 95%. Compare history with server progress and check reordered background and exit reports |

## Windows, touch and accessibility

- Compare portrait, both landscape directions, short windows, inverted iPad portrait and split-window resizing. Follow the [design guide](DESIGN.en.md) for rail thresholds and window controls. After dragging or tapping, verify return position.
- With VoiceOver traverse all five destinations, diagnostics, details, reader actions, download retry and player. Check names, values, state changes, heading rotor, double tap and focus after sheet dismissal. Record actual speech.
- Capture matching scenes at default, AX3 and AX5. Check primary titles and buttons, roughly 44 pt targets and reachable bottom actions. Record the same transitions with Reduce Motion off and on. Verify gestures, state and errors remain clear. Test reduced transparency and increased contrast separately.

## Widgets, Live Activities and notifications

Test signatures with and without the shared group. Add reading, watching and shelf widgets in small, medium, large and inline, circular and rectangular lock-screen families. `tide-v1.json` holds only a random token, percentages, count and creation time. It needs a matching separate grant and age under 24 hours. Keep titles off the lock screen. Resolve the latest record in the current profile. Reject expired, forged and previous-profile shortcuts. Check the app-opening fallback without the group.

With a multi-page download check lock screen and Dynamic Island where available. Test completion, failure, cancellation, relaunch, profile switch and failed switch. Loss of group access with an unexpired private marker can block switching. Downloads should still work with activities disabled. The system controls refresh and an activity gives no extra background time. Separately check notification denial, duplicate sync, stale requests after switching and actual delivery.

## Live checks with authorization

For Jellyfin and Emby separately check login, same-name browsing, artwork, playback, redirects, invalid tokens and progress reports. For live sources check enablement, challenges, decoded first page, favorites and logout. Check Bangumi and TMDB account context, dates and reminders. For standard AI test models, first delta, truncation, cancellation, relaunch and server usage. For Magpie test sign-in, refresh, quota and sign-out. Record which account, endpoint or device prerequisites were available using redacted aliases.
