# iPhone device acceptance checklist

[简体中文](DEVICE-ACCEPTANCE.md) | English

This page is the five-part device acceptance run that fits in one connection: background and lock-screen playback, Picture in Picture, VoiceOver, Dynamic Type, and Reduce Motion. Every item names its prerequisites, steps, expected result and evidence, and marks the device/simulator boundary. Engineering evidence and the unverified boundary live in [STATUS.en.md](STATUS.en.md) and [UNVERIFIED.en.md](UNVERIFIED.en.md); the shorter handoff table is [HANDOFF.en.md](HANDOFF.en.md).

## 0. Preparation

**Build**: install the signed stable `0.5.0` (build `35`, commit `b7a15d2`) or newer. Do not use `0.4.11` to test this round’s changes; for a newer build, re-sign the unsigned IPA from that commit’s CI run and record the commit.

**Install**: take the unsigned IPA from that commit’s CI artifacts, re-sign it with the existing signing route (AltStore/SideStore or Xcode automatic signing) and install it; then open `Settings` (设置) → `Diagnostics` (自检) and confirm the version and build. The checklist requires no change to the AltStore source.

**Device**: an iPhone on the target iOS 26. Record the device class (iPhone, no serial number), iOS version and build number; `Settings` (设置) → `Diagnostics` (自检) → “Copy report” (复制报告) gives these without tokens.

**Media**:
1. An MP4 or HLS clip over 60 seconds with audio and subtitles. Put it in the Files app or play it from a reachable URL.
2. A local MP4 for `Library` (资源库) → `Video` (视频) → `On This Device` (本机) → `Import` (导入).
3. At least one video source (streaming or a local file) to cover streaming playback and subtitles. Do not use DRM content.

**Environment**: turn off Low Power Mode; stable Wi-Fi; volume around 50%; turn off Focus so notifications do not cover the UI. Set Auto-Lock to one minute; the lock test also uses the side button.

**Reset the baseline**: `Settings → Accessibility → Display & Text Size → Larger Text` back to default; Reduce Motion off; VoiceOver off; default appearance. Reset after each item so two settings never explain each other.

**Evidence folder**: make `NK-DEVICE-<date>-<build>/` on the computer and store screenshots, recordings and logs by the IDs below. Start recordings from Control Center’s Screen Recording; enable the microphone where sound matters and say out loud what you hear.

**Verdict**: mark an item Pass only when every expected result was observed and its evidence files exist. Mark an item Blocked rather than Pass when it cannot be performed; a simulator result never replaces device sign-off.

## 1. One-pass order

| Order | Item | Approx. time | Reset afterwards |
|---|---|---|---|
| 1 | Record the baseline: install the build, open `Settings → Diagnostics` (设置 → 自检), copy the report, capture the default text size | 5 min | none |
| 2 | D. Dynamic Type | 10 min | text size back to default |
| 3 | E. Reduce Motion | 8 min | turn Reduce Motion off |
| 4 | C. VoiceOver | 15 min | turn VoiceOver off |
| 5 | A. Background and lock-screen playback | 10 min | close the player |
| 6 | B. Picture in Picture | 10 min | leave PiP, close the player |
| 7 | Wrap up: copy the Diagnostics report again, fill the result table, take the folder away | 5 min | reset everything |

Do layout and accessibility first and playback last: VoiceOver and very large text are not part of playback acceptance, so their delays or reflow cannot be mistaken for playback defects.

## A. Background and lock-screen playback

**Device only; the simulator cannot substitute.** The simulator has no real lock-screen Now Playing or audio route, and its background behaviour does not stand for a phone.

Prerequisites:
1. `Settings` (设置) → `Diagnostics` (自检) → “Capabilities” (能力) shows Background audio (后台音频) as declared.
2. Media A1 is playing and audible.
3. Note the current playback position.

Steps:
1. Play the clip, wait 10 s, confirm the picture advances and sound is audible.
2. Swipe up to the Home Screen, wait 10 s, confirm the sound continues.
3. Press the side button to lock, wait 30 s, confirm the sound continues; wake the screen and confirm the lock screen shows the playing title and a play/pause control.
4. Pause once on the lock screen, wait 3 s, then play; confirm both work.
5. Unlock and return to the app; the player is still there and further along. Close it and check `Mine → Continue Watching` shows the new position.

Expected:
- Audio is continuous on the Home Screen and lock screen, with no restart.
- Lock-screen Now Playing shows the title and its pause/play controls work.
- Returning keeps state and the position is written back to Continue Watching.

Evidence:
- A recording with sound covering playback and the Home Screen, up to the lock.
- A lock-screen screenshot with the title and controls readable.
- Screenshots after unlocking and of the new position in `Mine` (我的) → `Continue Watching` (继续观看).
- A copy of the Diagnostics report. Recording may stop when the phone locks, so combine the spoken confirmation, the screenshot and the post-unlock resume.

## B. Picture in Picture

**Device only; the simulator cannot substitute.** `AVPictureInPictureController.isPictureInPictureSupported()` is `false` in the simulator, so it cannot produce a PiP verdict.

Prerequisites:
1. `Settings` (设置) → `Diagnostics` (自检) → “Capabilities” (能力) shows Picture in Picture (画中画) as supported.
2. A video with audio is playing.
3. To cover the software-decode path, prepare a VP9/AV1 source and record which source and format was used.

Steps:
1. Play the video and tap “Enter Picture in Picture” in the top-right (VoiceOver reads that label).
2. Confirm a floating window appears and keeps playing; go to the Home Screen and drag the window to a corner.
3. Pause in the window, wait 3 s, then play; confirm both work.
4. Tap the window’s “Return to app”; the player is still at the same position rather than restarting.
5. Repeat steps 1–4 with the software-decode clip and confirm it also enters PiP and continues.

Expected:
- The PiP window keeps playing while the Home Screen is used.
- Pause/play in the window works and returning continues from the same position.
- The software-decode clip (the sample-buffer PiP path) also plays and pauses.

Evidence:
- A recording covering the button, the Home Screen, dragging the window and pause/play.
- A screenshot of the PiP window and one after returning to the app.
- A copy of the Diagnostics report and the media format used.

## C. VoiceOver

**Device sign-off; the simulator is reference only.** Simulator VoiceOver can be driven with a keyboard and can show labels, but gestures, the rotor and audio output differ from a phone; it is not sign-off evidence.

Prerequisites:
1. `Settings → Accessibility → VoiceOver` (设置 → 辅助功能 → VoiceOver) on, default speaking rate, Screen Curtain off.
2. Audible volume; enable VoiceOver’s Caption Panel so spoken text also appears on screen for screenshots.

Steps:
1. Open the app and swipe right through the five tabs `Discover` (发现), `Mine` (我的), `Library` (资源库), `Settings` (设置), `Search` (搜索); each should announce its name and tab state.
2. Open `Settings` (设置) → `Diagnostics` (自检) and listen through Version (版本), Core, System (系统), Device (设备) and the Capabilities (能力) rows for Picture in Picture (画中画) and Background audio (后台音频); labels and values should be read, and Copy report (复制报告) should have a clear name.
3. Open a comic detail from `Discover` (发现) and confirm cover, title, rating, favourite (收藏), download (下载), comments (评论) and start reading all have understandable names; no control should read only “Button” (按钮).
4. Open the reader and confirm back, table of contents/settings, page number and Keep this page are announced; double-tap works and focus is not lost after scrolling.
5. Close the reader, open the video player and confirm play/pause (播放/暂停), enter PiP (进入画中画), close (关闭), and the subtitle menu read their names and current values; changing subtitles announces the new state.
6. In a detail and a settings list, use the rotor’s Headings navigation and confirm the order matches the visual order.

Expected:
- Every actionable control has a meaningful name; icon buttons are not just “Button”.
- Focus follows visual order, with no unreachable control or trap.
- State changes (downloading, failed, subtitles on/off) are announced or readable as a control value.
- Headings and adjustable controls follow platform conventions.

Evidence:
- A recording with spoken audio and the Caption Panel covering the five tabs, a detail, the reader and the player.
- Screenshots where the Caption Panel shows the announced text.
- For any unlabeled control, record the screen, its position and what VoiceOver actually said.
- A copy of the Diagnostics report.

## D. Dynamic Type and large text

**Device sign-off; the simulator gives a close reference.** The same SwiftUI layout reflows in the simulator, but final text size, screen width and real taps are decided on the phone.

Prerequisites:
1. Record the current (default) text size.
2. `Settings → Accessibility → Display & Text Size → Larger Text`; use AX3 and AX5 (largest).
3. Turn Bold Text off so size is judged on its own.

Steps:
1. At the default size, capture the Discover home, Search results, comic detail, reader toolbar and settings, Mine, Settings, and the video player controls.
2. Set AX5, relaunch the app and capture the same screens; scroll to the end of lists and confirm nothing is clipped or covered.
3. At AX5 open search, detail, download and settings sheets; buttons stay tappable, the close control is reachable and body text does not need horizontal scrolling.
4. Set AX3 and repeat steps 2–3; note the size at which truncation or reflow first appears.
5. At AX5 open the reader and confirm the toolbar and page number stay readable and Keep this page is still tappable.

Expected:
- Text follows the system size with no overlap, clipping or off-screen content.
- At accessibility sizes cards and rows become single-column or vertical (the `isAccessibilitySize` branches) without pushing important content away.
- Tap targets stay at least about 44 pt; the tab bar and toolbars remain usable.
- Only secondary notes may truncate; titles, versions, states and button text stay complete.

Evidence:
- Screenshots of the same screens at default / AX3 / AX5 with the size in the filename.
- A recording of scrolling at AX5 through home, detail and settings.
- The exact screen and size where any clipping or overlap appears.

## E. Reduce Motion

**Device sign-off; the simulator gives a close reference.** The code disables major motion through `accessibilityReduceMotion`, and layout and transitions are close in the simulator, but the phone decides.

Prerequisites:
1. `Settings → Accessibility → Motion → Reduce Motion` (设置 → 辅助功能 → 动态效果 → 减弱动态效果) on.
2. Pick three actions: switch tabs, open/close a detail or sheet, and open/close the reader or player.

Steps:
1. Turn Reduce Motion on and relaunch the app.
2. Perform the three actions and watch the transitions; there should be no large slide, zoom or parallax.
3. Trigger one download and one failure-then-retry, and watch progress and state; information stays readable and motion is simplified without losing state.
4. Turn Reduce Motion off and repeat one action; confirm the difference comes from this setting.
5. Turn it on again and confirm it takes effect without reinstalling.

Expected:
- Major transitions become cross-fades or direct changes, without large movement or zoom.
- Progress, download, failure and recovery states stay clear and do not rely on motion.
- The change is repeatable with no hang or lost state.

Evidence:
- Paired recordings of the same action with Reduce Motion off and on; still screenshots are not enough.
- A list of which transitions changed and which did not, with the reason for any that did not.

## F. Result record

| Item | Result (pass/fail/blocked) | Evidence file | Note or issue link |
|---|---|---|---|
| A Background and lock-screen playback |  |  |  |
| B Picture in Picture |  |  |  |
| C VoiceOver |  |  |  |
| D Dynamic Type |  |  |  |
| E Reduce Motion |  |  |  |

Put a `RESULT.md` in the folder: date, device class, iOS version, build number, Core version, operator, five results, evidence filenames and any blocker. Take the build number from the Diagnostics report, not by hand.

## G. Failures and blockers

- Preserve the scene first: Diagnostics report, timestamped recording, relevant screenshots; do not erase app data.
- For system logs, on a Mac run `log collect --device-name "<iPhone name>" --output ~/Desktop/nk-device.logarchive`, open it in Console.app and filter `process == "Nekularity"`; never attach logs containing accounts or tokens.
- When PiP or background playback fails, also record the media format (MP4/HLS, video codec, audio track) and the network; separate software-decode defects from system PiP defects.
- Record the build and commit for every failure and link an issue; do not close a device defect because the simulator passed.
