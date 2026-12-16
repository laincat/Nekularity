import Foundation
import XCTest

/// A video source, installed and played through the app.
///
/// Why this exists: the video screens had local fixture cases for the *player* —
/// the loopback clip, HLS subtitles, resume — but none for the road a person
/// takes to reach them: install a video source, search it, open a title, choose a
/// line and an episode, and watch the clock move. Every one of those steps is a
/// different piece of code, and the one that used to be missing was the line
/// switch: a client that keeps the previous line's episodes looks fine until a
/// person taps a line with fewer of them.
///
/// The source is `UITests/Fixtures/video_lines_probe.js`, served by
/// `VideoProbeServer` on loopback: `hd` has two episodes, `sd` has one, and the
/// play answer is Apple's public HLS sample. So this case needs a network but no
/// site, no account and no seeded container — the source is installed through the
/// app's own 视频订阅 path.
///
/// It is a live case (Apple's CDN), so it runs only under
/// `NK_VIDEO_LIVE=1`, which the `ios-video-playback` job sets. Without it the
/// case skips, which keeps the ordinary interface run offline: that run has its
/// own loopback player cases and does not need a CDN.
final class ZZVideoSourceTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement {
        // Type-scoped first. The subscription sheet lists three comic feeds before
        // the video one, which is a few hundred rows: asking every descendant of
        // that screen times the query out, and a timed-out query is reported as
        // "no such element" for a control that is on screen.
        // A SwiftUI Toggle in a form is a switch on some iOS versions and a button
        // on others: both vocabularies are asked before falling back.
        for query in [app.buttons, app.switches, app.textFields, app.staticTexts, app.cells, app.otherElements] {
            let match = query.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
            if match.exists { return match }
        }
        return app.buttons.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
    }

    /// Waits for an element that a lazy list has not built yet.
    ///
    /// The subscription rows are built as they come near the screen, so a plain
    /// `waitForExistence` on a row below the fold waits out its whole timeout for
    /// something that appears the moment a person scrolls.
    @discardableResult
    private func scrollTo(_ target: XCUIElement, timeout: TimeInterval = 180, attempts: Int = 14) -> Bool {
        if target.waitForExistence(timeout: 5) { return true }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            app.swipeUp(velocity: .slow)
            if target.waitForExistence(timeout: 2) { return true }
        }
        return target.exists
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func screenText() -> String {
        // A closure, not a key path: `label` is main-actor isolated.
        let labels = app.staticTexts.allElementsBoundByIndex.map { $0.label }.filter { !$0.isEmpty }
        return labels.joined(separator: " | ")
    }

    private func tab(_ name: String) {
        let inBar = app.tabBars.buttons[name].firstMatch
        let button = inBar.exists ? inBar
            : app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no \(name) section")
        button.tap()
    }

    /// Scrolls until the element exists, then until it can be tapped.
    @discardableResult
    private func reveal(_ target: XCUIElement, attempts: Int = 10) -> Bool {
        if target.waitForExistence(timeout: 10), target.isHittable { return true }
        for _ in 0..<attempts {
            if target.exists && target.isHittable { return true }
            app.swipeUp(velocity: .slow)
        }
        for _ in 0..<attempts {
            if target.exists && target.isHittable { return true }
            app.swipeDown(velocity: .slow)
        }
        return target.exists && target.isHittable
    }

    private func type(_ text: String, into field: XCUIElement) {
        for _ in 1...3 {
            field.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 5) {
                field.typeText(text)
                return
            }
        }
        XCTFail("no keyboard appeared after three taps on \(field)")
    }

    /// Puts `text` into a field that already holds an address, and proves it.
    ///
    /// The subscription fields start on the project's own addresses and are
    /// remembered across launches (`@AppStorage`), so typing appends to whatever
    /// is there. The check afterwards is the part that matters: a first run typed
    /// into this field and the app still fetched its *default* address, which
    /// reported as a DNS failure for a URL nobody typed.
    private func replace(_ field: XCUIElement, with text: String) {
        reveal(field)
        for attempt in 1...3 {
            if (field.value as? String) == text { return }
            field.tap()
            guard app.keyboards.firstMatch.waitForExistence(timeout: 5) else { continue }
            let current = field.value as? String ?? ""
            if !current.isEmpty, current != field.placeholderValue {
                // Select all then type over it: a long press puts the caret where it
                // landed, so deleting by length is not reliable at the end of a URL.
                field.press(forDuration: 1.2)
                let all = app.menuItems["全选"].exists ? app.menuItems["全选"] : app.menuItems["Select All"]
                if all.waitForExistence(timeout: 3) {
                    all.tap()
                    // Deleting the selection before typing: typing over a selection
                    // replaced only part of it once, which left the tail of the old
                    // address glued to the new one and the app fetched a URL nobody
                    // had typed.
                    field.typeText(XCUIKeyboardKey.delete.rawValue)
                } else {
                    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 4))
                }
            }
            field.typeText(text)
            if (field.value as? String) == text { return }
            print("video: attempt \(attempt) left the field reading \(String(describing: field.value))")
        }
        XCTFail("the address did not reach the field; it reads \(String(describing: field.value))")
    }

    /// The subscription's own reasons for skipping a document.
    private var indexProblems: String {
        let labels = app.staticTexts.matching(identifier: "sources.indexProblem")
            .allElementsBoundByIndex.map { $0.label }
        return labels.isEmpty ? "no document was skipped" : labels.joined(separator: " / ")
    }

    /// The 线路 picker: a menu in the detail list whose label is the section's.
    private var linePicker: XCUIElement {
        let asButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '线路'")).firstMatch
        if asButton.exists { return asButton }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH '线路'")).firstMatch
    }

    /// Waits for an element whose `value` changes, and returns the two readings.
    ///
    /// The player's duration row carries the elapsed clock in `accessibilityValue`
    /// (`PlaybackProgress.clock(model.time)`), which is the engine's own time
    /// source; the label alone is the duration and exists as soon as decoding
    /// starts, even if the picture stalls on its first frame.
    private func waitForClockToMove(_ element: XCUIElement, timeout: TimeInterval = 90) -> (String, String)? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard let first = element.value as? String, !first.isEmpty else {
                Thread.sleep(forTimeInterval: 0.5)
                continue
            }
            let settle = Date().addingTimeInterval(6)
            while Date() < settle {
                Thread.sleep(forTimeInterval: 0.5)
                if let later = element.value as? String, later != first { return (first, later) }
            }
            return nil
        }
        return nil
    }

    // MARK: - The case

    func testInstallsAVideoSourceAndPlaysAnEpisode() throws {
        try requireBehavior(.player)
        let env = ProcessInfo.processInfo.environment
        guard env["NK_VIDEO_LIVE"] == "1" || env["TEST_RUNNER_NK_VIDEO_LIVE"] == "1" else {
            throw XCTSkip("Runtime prerequisite [live video]: run the ios-video-playback job, or pass NK_VIDEO_LIVE=1")
        }

        let server = try VideoProbeServer()
        try server.start()
        addTeardownBlock { server.stop() }

        app = XCUIApplication()
        // The add screen starts on the addresses the build ships with, so a case
        // that installs from a loopback fixture must blank them first. Argument
        // domain defaults outrank the persisted ones and are not written back, so
        // this needs no seam in the app and survives a change of default address.
        // Only the three comic tracks are blanked. The video address is left as
        // the build ships it and then replaced in the field: an argument-domain
        // default outranks whatever the app writes back, so setting that one here
        // rather than typing it would be the better answer — the loopback address
        // is known before the app starts, and a URL that arrives through defaults
        // cannot be mangled by a keyboard.
        app.launchArguments += [
            "-lastIndexURL", "",
            "-lastExtendedIndexURL", "",
            "-lastModAddress", "",
            "-lastVideoIndexURL", VideoProbeServer.indexURL,
        ]
        // The diagnostic row names the route and the cue count, which is what says
        // "the engine is playing this" rather than "a spinner is drawn".
        app.launchEnvironment["NK_VIDEO_DIAGNOSTIC"] = "1"
        app.launch()

        install(server)
        search()
        checkLines()
        playSecondEpisode()
    }

    /// Installs the fixture through 设置 → 漫画源与视频源 → 添加 → 视频订阅.
    ///
    /// A video source is not installed from the 脚本链接 field: that one asks Core
    /// for a comic, and a `VideoSource` installed as a comic is a source the video
    /// screens cannot drive. The subscription is the path that carries the kind.
    private func install(_ server: VideoProbeServer) {
        tab("设置")
        let entry = element("settings.sources")
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "设置 has no sources entry")
        entry.tap()
        let add = element("sources.add")
        XCTAssertTrue(reveal(add), "漫画源与视频源 has no 添加 button")
        add.tap()

        let field = element("sources.videoURL")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "添加 has no video subscription field")
        print("video: installing from \(VideoProbeServer.indexURL)")
        // The address arrives as a default, so nothing is typed in the normal case:
        // that was the one step that ever went wrong here (a first long press on
        // the field failed to select the shipped address, and the two were glued
        // together). Typing is kept as a fallback for a build that ignores the
        // argument domain, and it is verified either way.
        if (field.value as? String) != VideoProbeServer.indexURL {
            replace(field, with: VideoProbeServer.indexURL)
        }
        XCTAssertEqual(field.value as? String, VideoProbeServer.indexURL,
                       "the field does not hold the loopback address")
        let load = element("sources.loadIndex")
        // The field's text is bound straight through, but the button's enabled
        // state is recomputed on the next body pass: reading it the instant typing
        // ends can catch the previous value and report a field that did arrive.
        let ready = Date().addingTimeInterval(10)
        while Date() < ready, !load.isEnabled { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertTrue(load.isEnabled, "读取订阅 stayed disabled: field reads "
                      + "\(String(describing: field.value)); screen: \(screenText())")
        load.tap()

        // Isolation, asserted rather than assumed: with the three comic tracks
        // blanked by the argument domain, the video address is the only one left,
        // so a request for that document is the only way this screen can have
        // anything to list. If the app had gone to a published index instead, this
        // server would have seen nothing — which is how the first runs failed.
        let deadline = Date().addingTimeInterval(120)
        var askedForIt = false
        while Date() < deadline {
            if server.summary().contains("GET /vcvideo.json 200") { askedForIt = true; break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(askedForIt, "the app never asked the loopback server for the document; \(server.summary())")

        // The row appears only when Core parsed the vcvideo document.
        let pick = element("sources.pick.video_lines_probe")
        guard scrollTo(pick) else {
            capture("video-install")
            XCTFail("the video subscription listed no video_lines_probe; \(server.summary()); screen: \(screenText()); "
                    + "switches: \(app.switches.count), buttons: \(app.buttons.count), "
                    + "identified: \(app.switches.allElementsBoundByIndex.map { $0.identifier }.filter { !$0.isEmpty }); "
                    + "skipped: \(indexProblems)")
            return
        }
        // Preselected, but a case that depends on the default failing silently is
        // worse than one that sets it. A SwiftUI Toggle in a form is exposed as a
        // button whose value is the localised state (`开启`/`关闭`) in some iOS
        // versions and `1`/`0` in others, so both are read as "already on".
        switch (pick.value as? String ?? "").lowercased() {
        case "1", "on", "true", "开启", "已开启":
            break
        default:
            pick.tap()
        }
        let installButton = element("sources.installSelected")
        XCTAssertTrue(reveal(installButton), "no install button for the selected row")
        installButton.tap()

        // The row turns into 已安装 and loses its toggle, which is the only signal
        // that says Core accepted the script rather than the address.
        let installed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: pick)
        XCTAssertEqual(XCTWaiter().wait(for: [installed], timeout: 180), .completed,
                       "the source never became installed; \(server.summary()); screen: \(screenText())")

        let done = app.buttons["完成"].firstMatch
        if done.exists { done.tap() }
        capture("video-install")
    }

    private func search() {
        // Reach the video screen from 资源库, the way a person does.
        tab("资源库")
        let video = element("library.video")
        guard video.waitForExistence(timeout: 20) else {
            capture("video-search")
            XCTFail("资源库 has no video entry")
            return
        }
        video.tap()

        // The video tab opens on 本机; the provider search, and with it the source
        // picker, is the other segment.
        let online = app.buttons["在线源"].firstMatch
        if online.waitForExistence(timeout: 10) { online.tap() }

        let picker = element("video.source")
        XCTAssertTrue(picker.waitForExistence(timeout: 30), "the video screen has no source picker")
        picker.tap()
        let probe = app.buttons["Video Lines Probe"].firstMatch
        guard probe.waitForExistence(timeout: 15) else {
            capture("video-search")
            XCTFail("the installed video source is not in the picker; screen: \(screenText())")
            return
        }
        probe.tap()

        let field = element("video.query")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the video screen has no search field")
        type("bipbop", into: field)
        element("video.search").tap()

        let result = app.cells.matching(NSPredicate(format: "label CONTAINS 'BipBop'")).firstMatch
        if !result.waitForExistence(timeout: 60) {
            let asButton = app.buttons.matching(NSPredicate(format: "label CONTAINS 'BipBop'")).firstMatch
            guard asButton.waitForExistence(timeout: 10) else {
                capture("video-search")
                XCTFail("the fixture returned no result row; screen: \(screenText())")
                return
            }
            asButton.tap()
            return
        }
        capture("video-search")
        result.tap()
    }

    /// Two lines, and a line switch that takes the other line's episode away.
    private func checkLines() {
        XCTAssertTrue(linePicker.waitForExistence(timeout: 60),
                      "the detail page listed no lines; screen: \(screenText())")
        // The first line's episodes are on screen without opening anything.
        XCTAssertTrue(element("video.episode.hd.1").waitForExistence(timeout: 30),
                      "the first line has no episode 1; screen: \(screenText())")
        XCTAssertTrue(element("video.episode.hd.2").waitForExistence(timeout: 20),
                      "the first line lists only one episode, so switching lines proves nothing")
        capture("video-detail-hd")

        // Assertion 1: two lines. The picker's menu is the list of them.
        linePicker.tap()
        let hd = app.buttons["HD 720p"].firstMatch
        let sd = app.buttons["SD 540p"].firstMatch
        let twoLines = hd.waitForExistence(timeout: 15) && sd.waitForExistence(timeout: 15)
        if !twoLines {
            capture("video-lines")
            XCTFail("the line menu does not list both lines; screen: \(screenText())")
        }

        // Switching also closes the menu, so the same tap is the setup for the
        // assertion below.
        sd.tap()

        // Assertion 2: after switching, `sd` has one episode and the second one is
        // gone. Waiting for `sd.1` first matters: the assertion that `sd.2` is
        // absent is meaningless while the list is still the old one.
        let firstOfSd = element("video.episode.sd.1")
        XCTAssertTrue(firstOfSd.waitForExistence(timeout: 30),
                      "the second line listed no episodes; screen: \(screenText())")
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element("video.episode.sd.2"))
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 20), .completed,
                       "the second line still shows episode 2, so the episode list did not follow the line switch")
        XCTAssertFalse(element("video.episode.hd.2").exists,
                       "the first line's second episode is still on screen after switching lines")
        capture("video-detail-sd")
    }

    /// Assertion 3: an episode plays, and its clock advances.
    private func playSecondEpisode() {
        // Back to the two-episode line, which is where the episode under test is.
        linePicker.tap()
        let hd = app.buttons["HD 720p"].firstMatch
        XCTAssertTrue(hd.waitForExistence(timeout: 15), "the line menu no longer lists the first line")
        hd.tap()

        let episode = element("video.episode.hd.2")
        XCTAssertTrue(reveal(episode), "the first line has no second episode to play")
        episode.tap()

        let duration = element("video.duration")
        let failure = element("video.failure")
        // 关闭 sits in the navigation bar, so it says "the player screen opened"
        // whether or not the transport bar has auto-hidden — which `video.playPause`
        // cannot say, because it hides with the controls.
        let opened = element("video.close")
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            if duration.exists || failure.exists || opened.exists { break }
            Thread.sleep(forTimeInterval: 1)
        }
        if failure.exists {
            // The honest outcome when the CDN is unreachable from the runner: the
            // URL and the format still reached the player, the stream did not.
            let format = app.staticTexts.matching(NSPredicate(format: "label == 'hls'")).firstMatch
            capture("video-player-failure")
            XCTFail("未验出流: the player refused the sample (\(failure.label)); "
                    + "player screen opened: \(opened.exists), format row hls: \(format.exists)")
            return
        }
        XCTAssertTrue(opened.waitForExistence(timeout: 30), "tapping the episode opened no player")
        XCTAssertTrue(duration.waitForExistence(timeout: 90),
                      "the player never got a duration, so no stream arrived; screen: \(screenText())")

        guard let (first, later) = waitForClockToMove(duration) else {
            capture("video-player-stalled")
            XCTFail("the clock did not advance from \(String(describing: duration.value)); "
                    + "a duration with a stalled picture is not playback")
            return
        }
        print("video: clock moved \(first) -> \(later)")
        XCTAssertNotEqual(first, later)
        capture("video-player")
    }
}
