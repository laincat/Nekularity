import Foundation
import XCTest

/// The three sources that declare source API 1.17.0, read through the app on a
/// simulator with a live network.
///
/// Why this exists: the kit's `LiveSourceReadTests` already reads these through
/// `SourceLibrary` on a macOS runner, which proves Core, the source runtime and
/// the transport. It does not prove the app — the install button, the search
/// screen, the detail page, the reader — because none of that is in the kit. On
/// iOS the interface suite had only local fixtures until now, so a source that
/// installed and searched through the app had never been run at all.
///
/// What each case proves, in order, with a wall-clock time for each step:
/// install through 漫画源 → 添加 (the app's own script-URL path, pinned to a
/// commit) → search that source with its sample keyword → open the first result
/// and let the detail page load → open the reading unit → wait until the first
/// page has decoded and been laid out.
///
/// The numbers the app's Core calls returned (result count, chapter count, page
/// count, decoded pixel size and byte count) are written by the app itself to
/// `Documents/source-probe.log` under `NK_SOURCE_PROBE=1`, because a test process
/// cannot see them; `scripts/check-live-probe.py` asserts them in the workflow.
/// This file asserts what a person would see.
///
/// It is a live test, so it runs only when `NK_LIVE_SOURCES=1` — the
/// `iOS live sources` workflow sets it. Without it every case skips, which keeps
/// the ordinary interface run offline.
final class ZZLiveSourceTests: XCTestCase {
    private var app: XCUIApplication!

    /// One source, pinned. The commit is what makes a green run mean that
    /// version of the script: a source that moves under the run is not the one
    /// that was verified.
    private struct Live {
        let key: String
        let name: String
        let script: String
        /// What the source's own search answers to. `photo_deck_idol_area` reads
        /// a Blogger feed, which does not index the Japanese word the other two
        /// use, so it is searched with an English word the feed does carry.
        let keyword: String
    }

    /// `main` on 2026-11-01, the release that carries all three at the versions
    /// which declare 1.17.0: `photo_deck_geinou_nude` 0.1.4,
    /// `photo_deck_gravia` 0.1.4, `photo_deck_idol_area` 0.1.3.
    private static let commit = "d1adf1e3984cc983b1a5b2256dccf39c5f9d24fd"
    private static func raw(_ file: String) -> String {
        "https://raw.githubusercontent.com/tide23333-max/venera-photo-sources/\(commit)/scripts/\(file)"
    }

    private let sources = [
        Live(key: "photo_deck_geinou_nude", name: "Geinou Nude", script: ZZLiveSourceTests.raw("geinou_nude.js"),
             keyword: "写真"),
        Live(key: "photo_deck_gravia", name: "Gravia", script: ZZLiveSourceTests.raw("gravia.js"),
             keyword: "写真"),
        Live(key: "photo_deck_idol_area", name: "IDOL AREA", script: ZZLiveSourceTests.raw("idol_area.js"),
             keyword: "FLASH"),
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Every label on screen, for a failure that has to say what it saw.
    private func screenText() -> String {
        // A closure, not a key path: `label` is main-actor isolated, and a key
        // path to it does not compile under strict concurrency.
        let labels = app.staticTexts.allElementsBoundByIndex.map { $0.label }.filter { !$0.isEmpty }
        return labels.joined(separator: " | ")
    }

    /// What the app said when a step failed, which is Core's own wording.
    private func appSaid() -> String {
        let alert = app.alerts.firstMatch
        if alert.exists {
            let lines = alert.staticTexts.allElementsBoundByIndex.map { $0.label }
            return "app said: " + lines.joined(separator: " ")
        }
        let panel = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '失败' OR label CONTAINS '错误'")).firstMatch
        if panel.exists { return "screen said: \(panel.label)" }
        return "screen: \(screenText())"
    }

    private func tab(_ name: String) {
        let inBar = app.tabBars.buttons[name].firstMatch
        let button = inBar.exists ? inBar
            : app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no \(name) section")
        button.tap()
    }

    private func openSources() {
        tab("设置")
        let entry = element("settings.sources")
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "设置 has no sources entry")
        entry.tap()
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

    /// Types into a field, retrying when the runner reports no keyboard focus.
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

    /// Records one step's time so the run reports where it spent its minutes.
    private func step(_ name: String, _ source: Live, since start: Date) {
        let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
        print("live: \(source.key) \(name) \(ms)ms")
    }

    /// The result grid's cards.
    ///
    /// The screen has two scroll views — the search filters' chip row and the
    /// results — so asking every scroll view would count a filter menu as a
    /// result. The grid carries its own identifier; the fallback is the last
    /// scroll view, which is the grid when the tag is missing.
    private func resultCards() -> XCUIElementQuery {
        let tagged = app.scrollViews.matching(identifier: "search.results").firstMatch
        if tagged.exists { return tagged.buttons }
        let views = app.scrollViews.allElementsBoundByIndex
        return views.last?.buttons ?? app.buttons
    }

    /// Picks this source in the search screen's toolbar picker.
    private func chooseSource(_ source: Live) {
        let one = app.buttons["当前源"]
        if one.waitForExistence(timeout: 5), one.isSelected == false { one.tap() }
        let picker = app.navigationBars.buttons
            .matching(NSPredicate(format: "label BEGINSWITH '漫画源'")).firstMatch
        guard picker.waitForExistence(timeout: 20) else {
            XCTFail("the search screen has no source picker")
            return
        }
        picker.tap()
        let target = app.buttons[source.name].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 15), "\(source.name) is not in the picker")
        target.tap()
        let switched = app.navigationBars.buttons
            .matching(NSPredicate(format: "label CONTAINS '\(source.name)'")).firstMatch
        XCTAssertTrue(switched.waitForExistence(timeout: 20), "the picker did not switch to \(source.name)")
    }

    // MARK: - The four segments

    /// Installs the script through 漫画源 → 添加 → 脚本链接, which is the app's
    /// own path: the store, Core's install call and the list row are all the
    /// ones a person uses. Nothing is seeded into the container.
    private func install(_ source: Live) {
        let started = Date()
        openSources()
        let add = element("sources.add")
        XCTAssertTrue(reveal(add), "漫画源 has no 添加 button")
        add.tap()

        let field = element("sources.scriptURL")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "添加漫画源 has no script link field")
        type(source.script, into: field)
        let button = element("sources.installScript")
        XCTAssertTrue(button.isEnabled, "the install button stayed disabled: the URL did not reach the field")
        button.tap()

        // The sheet only leaves after Core installed the script, so the row is
        // the proof — a live download is slower than any fixed timeout, hence 4
        // minutes; the failure path below is what reports a blocked site.
        let row = element("source.\(source.key)")
        guard row.waitForExistence(timeout: 240) else {
            capture("install-\(source.key)")
            XCTFail("\(source.key) never appeared in 漫画源; \(appSaid())")
            return
        }
        XCTAssertTrue(row.label.contains(source.key), "the row for \(source.key) reads \(row.label)")
        step("install", source, since: started)
        capture("install-\(source.key)")
    }

    /// Searches the source and opens the first result's detail page.
    private func search(_ source: Live) {
        let started = Date()
        tab("搜索")
        chooseSource(source)
        let field = element("search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 25), "the search screen has no field")
        field.tap()
        field.typeText(source.keyword)
        app.typeText("\n")

        // A live site answers in a second or not at all; the deadline is what
        // separates "still loading" from "did not answer".
        let deadline = Date().addingTimeInterval(180)
        var cards = 0
        while Date() < deadline {
            cards = resultCards().count
            if cards > 0 { break }
            if element("search.error").exists || element("search.partial").exists
                || element("search.empty").exists { break }
            Thread.sleep(forTimeInterval: 1)
        }
        guard cards > 0 else {
            capture("search-\(source.key)")
            XCTFail("\(source.key) returned no result card for 「\(source.keyword)」; \(appSaid())")
            return
        }
        print("live: \(source.key) search cards on screen: \(cards)")
        step("search", source, since: started)
        capture("search-\(source.key)")

        let startedDetail = Date()
        resultCards().firstMatch.tap()
        // The detail page draws either its reading action (a source with no
        // chapter list) or chapter rows; waiting for the skeleton to go away
        // would wait on a spinner that is not always drawn.
        let start = element("detail.start")
        let firstChapter = element("detail.chapter.0")
        let deadlineDetail = Date().addingTimeInterval(120)
        while Date() < deadlineDetail {
            if start.exists || firstChapter.exists { break }
            Thread.sleep(forTimeInterval: 1)
        }
        guard start.exists || firstChapter.exists else {
            capture("detail-\(source.key)")
            XCTFail("\(source.key) reached no detail page; \(appSaid())")
            return
        }
        step("detail", source, since: startedDetail)
        capture("detail-\(source.key)")

        let startedChapter = Date()
        // These three sources have no chapter list — one comic is one reading
        // unit read through a nil episode id — so the first chapter row is used
        // when a source does list chapters, and the reading action otherwise.
        let entry = firstChapter.exists ? firstChapter : start
        XCTAssertTrue(reveal(entry), "\(source.key) offered neither a chapter nor a reading action")
        entry.tap()

        // The reader reserves a slot per page while it loads, so the pages text
        // appearing is not the page arriving: `reader.page.1` is only drawn once
        // an image decoded, and its frame is the laid-out result.
        let page = app.images.matching(identifier: "reader.page.1").firstMatch
        let deadlineReader = Date().addingTimeInterval(240)
        while Date() < deadlineReader {
            if page.exists { break }
            if element("reader.offline").exists { break }
            Thread.sleep(forTimeInterval: 1)
        }
        guard page.waitForExistence(timeout: 10) else {
            capture("reader-\(source.key)")
            XCTFail("\(source.key) did not decode the first page; \(appSaid())")
            return
        }
        XCTAssertGreaterThan(page.frame.width, 0, "the decoded page has no width")
        XCTAssertGreaterThan(page.frame.height, 0, "the decoded page has no height")

        // "第 1 / N 页": N is what the source's chapter answered with.
        let counter = element("reader.pages")
        XCTAssertTrue(counter.waitForExistence(timeout: 30), "the reader drew no page counter")
        let pages = Self.pageCount(counter.label)
        XCTAssertNotNil(pages, "the reader counter reads \(counter.label)")
        guard let pages else { return }
        XCTAssertGreaterThan(pages, 0, "the reader reports an empty chapter")
        print("live: \(source.key) chapter pages: \(pages), first page \(Int(page.frame.width))x\(Int(page.frame.height))pt")
        step("reader", source, since: startedChapter)
        capture("reader-\(source.key)")
    }

    /// `第 1 / 12 页` → 12.
    private static func pageCount(_ label: String) -> Int? {
        let parts = label.split(separator: "/")
        guard parts.count == 2 else { return nil }
        let digits = parts[1].filter(\.isNumber)
        return Int(digits)
    }

    private func read(_ source: Live) {
        app = XCUIApplication()
        app.launchEnvironment["NK_SOURCE_PROBE"] = "1"
        app.launch()
        install(source)
        search(source)
    }

    // MARK: - Cases

    /// One case per source: a case that fails at its failing step stops there,
    /// and the other two sources still report instead of the run ending at the
    /// first site that is blocked.
    func testGeinouNudeReadsThroughTheApp() throws {
        try requireBehavior(.reader)
        try requireLive()
        read(sources[0])
    }

    func testGraviaReadsThroughTheApp() throws {
        try requireBehavior(.reader)
        try requireLive()
        read(sources[1])
    }

    func testIdolAreaReadsThroughTheApp() throws {
        try requireBehavior(.reader)
        try requireLive()
        read(sources[2])
    }

    private func requireLive() throws {
        // `xcodebuild` hands the test runner only the variables it is told to
        // pass on, under a `TEST_RUNNER_` prefix which it strips; a runner that
        // passes them through unchanged keeps the plain name.
        let env = ProcessInfo.processInfo.environment
        guard env["NK_LIVE_SOURCES"] == "1"
                || env["TEST_RUNNER_NK_LIVE_SOURCES"] == "1" else {
            throw XCTSkip("Runtime prerequisite [live network]: run the iOS live sources workflow, or pass NK_LIVE_SOURCES=1")
        }
    }
}
