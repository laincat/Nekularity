import Foundation
import XCTest

/// The novel entry and the adaptation entry, through the real screens.
///
/// The novel source is `UITests/Fixtures/novel_probe.js`, seeded by CI with the
/// other fixtures (`scripts/seed-simulator.sh`); it answers from constants, so
/// nothing here touches a site. These cases require the novel_probe seed.
///
/// The adaptation case points both models at `AdaptFixtureServer`, a loopback
/// server inside this runner, with the fixed key `fixture-key`. No real AI
/// endpoint or key is involved; what a real provider answers is out of scope.
///
/// What each case proves:
/// - `testNovelBrowseSearchDetailAndRead`: 搜索 → 搜索小说 lists the source's
///   popular books, search answers with the keyword, the detail shows the
///   summary and chapters, the reader draws the chapter's paragraphs and moves
///   to the next chapter.
/// - `testAdaptPausesResumesAndRendersToDisk`: keys go in through the screen
///   (Keychain), a call cap of 1 stops the two-chunk chapter at 1/2 with a
///   checkpoint, pressing again with no cap finishes it with exactly one more
///   text call, rendering draws both panels as images, and a forced single-panel
///   render calls the image API once more. It clears what it stored.
final class ZZNovelTests: XCTestCase {
    private var app: XCUIApplication!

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

    private func screenText() -> String {
        var labels: [String] = []
        for text in app.staticTexts.allElementsBoundByIndex where !text.label.isEmpty {
            labels.append(text.label)
        }
        return labels.joined(separator: " | ")
    }

    /// Scrolls until the element exists and can be tapped: down the page
    /// first, then back up. Forms and lazy grids only create rows near the
    /// screen, so waiting for existence before scrolling would miss them.
    private func reveal(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        if target.waitForExistence(timeout: 5), target.isHittable { return }
        for _ in 0..<10 {
            if target.exists && target.isHittable { return }
            app.swipeUp()
        }
        for _ in 0..<14 {
            if target.exists && target.isHittable { return }
            app.swipeDown()
        }
        XCTAssertTrue(target.exists && target.isHittable,
                      "\(target) never became tappable; screen: \(screenText())", file: file, line: line)
    }

    private func openNovels() throws {
        let tab = sectionControl(app, "资源库")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no 资源库 section")
        tab.tap()
        let entry = element("library.novels")
        reveal(entry)
        entry.tap()
        if app.staticTexts["没有可用的小说源"].waitForExistence(timeout: 3) {
            throw BehaviorFailure("no novel source seeded: run scripts/seed-simulator.sh with novel_probe")
        }
    }

    private func chooseNovelProbe() throws {
        let picker = element("novel.sourcePicker")
        XCTAssertTrue(picker.waitForExistence(timeout: 20))
        picker.tap()
        let probe = app.buttons["Novel Probe"].firstMatch
        guard probe.waitForExistence(timeout: 10) else {
            throw BehaviorFailure("Novel Probe is missing from the seeded sources")
        }
        probe.tap()
    }

    private func openBook() throws {
        try openNovels()
        try chooseNovelProbe()
        let book = element("novel.item.n1")
        XCTAssertTrue(book.waitForExistence(timeout: 30), "Novel Probe did not list its fixture book")
        book.tap()
        XCTAssertTrue(element("novel.summary").waitForExistence(timeout: 30),
                      "the detail did not load; screen: \(screenText())")
    }

    /// Clears a field through the edit menu, then types. Same approach as the
    /// standard-AI cases: tapping into a filled field puts the caret wherever
    /// the finger landed, so deleting is not reliable.
    private func replace(_ field: XCUIElement, with text: String) {
        reveal(field)
        field.tap()
        let current = field.value as? String ?? ""
        if current == text { return }
        if !current.isEmpty, current != field.placeholderValue {
            field.press(forDuration: 1.1)
            let all = app.menuItems["全选"].exists ? app.menuItems["全选"] : app.menuItems["Select All"]
            if all.waitForExistence(timeout: 3) {
                all.tap()
            } else {
                type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 4), into: field)
            }
        }
        type(text, into: field)
        XCTAssertEqual(field.value as? String, text, "the text did not reach \(field)")
    }

    /// Types into a field, restoring focus first when a long press took it away.
    private func type(_ text: String, into field: XCUIElement) {
        if !app.keyboards.firstMatch.exists {
            field.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        }
        field.typeText(text)
    }

    private func storeKey(_ id: String) {
        if element(id + ".clear").exists { return }
        let field = app.secureTextFields.matching(identifier: id).firstMatch
        reveal(field)
        field.tap()
        type(AdaptFixtureServer.key, into: field)
        let save = element(id + ".save")
        reveal(save)
        XCTAssertTrue(save.isEnabled, "the save button is disabled, so the key did not reach the field")
        save.tap()
        XCTAssertTrue(element(id + ".clear").waitForExistence(timeout: 10),
                      "the key was not stored; screen: \(screenText())")
    }

    private func waitForProgress(containing text: String, timeout: TimeInterval = 60,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let progress = app.staticTexts.matching(identifier: "adapt.progress").firstMatch
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let found = expectation(for: predicate, evaluatedWith: progress)
        if XCTWaiter().wait(for: [found], timeout: timeout) != .completed {
            capture("adapt-progress-\(text)")
            let message = element("adapt.message").exists ? element("adapt.message").label : "none"
            XCTFail("progress never read “\(text)”; it reads “\(progress.label)”, message: \(message)",
                    file: file, line: line)
        }
    }

    // MARK: - Cases

    func testNovelBrowseSearchDetailAndRead() throws {
        app = XCUIApplication()
        app.launch()
        let tab = sectionControl(app, "搜索")
        XCTAssertTrue(tab.waitForExistence(timeout: 30))
        tab.tap()
        let novels = app.buttons["搜索小说"].firstMatch
        XCTAssertTrue(novels.waitForExistence(timeout: 20))
        novels.tap()
        if app.staticTexts["没有可用的小说源"].waitForExistence(timeout: 3) {
            throw BehaviorFailure("seed Novel Probe with scripts/seed-simulator.sh")
        }
        try chooseNovelProbe()

        XCTAssertTrue(element("novel.item.n1").waitForExistence(timeout: 30),
                      "the popular list did not draw; screen: \(screenText())")
        XCTAssertTrue(element("novel.item.n2").exists, "the second popular book is missing")

        let search = app.searchFields.firstMatch
        if !search.exists { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 10), "no search field")
        search.tap()
        search.typeText("雨夜\n")
        XCTAssertTrue(app.staticTexts["搜索:雨夜"].waitForExistence(timeout: 30),
                      "search did not answer with the keyword; screen: \(screenText())")
        let book = element("novel.item.n1")
        XCTAssertTrue(book.waitForExistence(timeout: 30), "the search result has no book link")
        book.tap()
        XCTAssertTrue(element("novel.summary").waitForExistence(timeout: 30),
                      "the detail did not load; screen: \(screenText())")
        XCTAssertTrue(app.staticTexts["探针简介:一座塔和一场雨。"].exists)

        let first = element("novel.chapter.ch1")
        reveal(first)
        first.tap()
        let paragraph = element("novel.paragraph.0")
        XCTAssertTrue(paragraph.waitForExistence(timeout: 30), "the chapter drew no paragraph; screen: \(screenText())")
        XCTAssertTrue(paragraph.label.hasPrefix("夜雨敲窗。"), "unexpected first paragraph: \(paragraph.label.prefix(20))")
        // The reader is a lazy stack: a 1300-character paragraph fills the screen,
        // so the next one does not exist until the reader scrolls to it.
        let second = element("novel.paragraph.1")
        for _ in 0..<6 where !second.exists { app.swipeUp() }
        XCTAssertTrue(second.exists, "the second paragraph is missing after scrolling; screen: \(screenText())")

        let next = element("novel.next")
        reveal(next)
        next.tap()
        let title = app.staticTexts.matching(identifier: "novel.chapterTitle").firstMatch
        let moved = expectation(for: NSPredicate(format: "label == %@", "第二章 塔顶"), evaluatedWith: title)
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 30), .completed,
                       "next chapter did not open; screen: \(screenText())")
        XCTAssertTrue(app.staticTexts["第二章正文:塔顶有风。"].waitForExistence(timeout: 10))
        capture("novel-reader")
    }

    func testDiscoverResumesNovelAfterReturnAndRelaunch() throws {
        app = XCUIApplication()
        // Keep the fixture's two long paragraphs independently scrollable on iPad as well.
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        try openBook()
        let chapter = element("novel.chapter.ch2")
        reveal(chapter)
        chapter.tap()
        let body = app.staticTexts["novel.paragraph.0"]
        XCTAssertTrue(body.waitForExistence(timeout: 30))
        XCTAssertEqual(body.label, "第二章正文:塔顶有风。")
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: false), "novel reading did not hide root navigation")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: true), "leaving the novel did not restore navigation")
        XCTAssertTrue(chapter.waitForExistence(timeout: 10))

        let discover = sectionControl(app, "发现")
        let row = element("rex.reading.novel.novel_probe.n1")
        XCTAssertTrue(discover.waitForExistence(timeout: 30))
        discover.tap()
        XCTAssertTrue(app.staticTexts["discover.resume"].waitForExistence(timeout: 20))
        reveal(row)
        XCTAssertTrue(row.label.contains("星塔夜雨"))
        XCTAssertTrue(row.label.contains("第二章 塔顶"))
        row.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 30))
        XCTAssertEqual(body.label, "第二章正文:塔顶有风。")
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: false), "resumed novel reading did not hide root navigation")
        capture("novel-resumed-01-reading")
        let hiddenUntil = Date().addingTimeInterval(2)
        repeat {
            let tabs = app.tabBars.firstMatch
            XCTAssertFalse(tabs.exists && tabs.isHittable, "native tab bar returned while resumed novel was open")
            XCTAssertTrue(body.label.contains("塔顶有风"))
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < hiddenUntil
        capture("novel-resumed-02-still-reading")

        let previous = element("novel.previous")
        reveal(previous)
        previous.tap()
        let first = NSPredicate(format: "label BEGINSWITH %@", "夜雨敲窗。")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: first, evaluatedWith: body)], timeout: 30), .completed)
        let second = app.staticTexts["novel.paragraph.1"]
        let scroll = app.scrollViews.firstMatch
        // A lazy stack can expose an offscreen paragraph. Its frame must cover the
        // middle of the viewport before leaving and immediately after resuming.
        func showsSecond() -> Bool {
            second.exists && second.frame.minY <= scroll.frame.midY && second.frame.maxY >= scroll.frame.midY
        }
        for _ in 0..<40 {
            if showsSecond(), second.frame.minY <= scroll.frame.minY + 24 { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(showsSecond())
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: true), "leaving resumed novel did not restore navigation")
        XCTAssertTrue(navigationSectionControl(app, "发现").isSelected)
        let savedLabel = row.label
        for text in ["星塔夜雨", "第一章 夜雨", "第 2 段", "继续阅读"] {
            XCTAssertEqual(savedLabel.components(separatedBy: text).count - 1, 1, savedLabel)
        }

        app.terminate()
        app.launch()
        XCTAssertTrue(discover.waitForExistence(timeout: 30))
        discover.tap()
        reveal(row)
        XCTAssertTrue(row.label.contains("第 2 段"))
        XCTAssertEqual(row.label, savedLabel)
        let homePosition = row.frame.midY
        capture("resume-01-home-with-progress")
        row.tap()
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline && !showsSecond() { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertTrue(showsSecond(), "the reader reopened above the saved paragraph")
        XCTAssertTrue(second.label.hasPrefix("塔灯摇曳。"))
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: false), "relaunched novel reading exposed navigation")
        capture("resume-02-saved-paragraph")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: true))
        XCTAssertTrue(navigationSectionControl(app, "发现").isSelected)
        XCTAssertTrue(row.label.contains("第 2 段"))
        XCTAssertEqual(row.frame.midY, homePosition, accuracy: 12, "return moved the continuation row")
        capture("resume-03-return-to-home")
    }

    func testAdaptPausesResumesAndRendersToDisk() throws {
        let server = try AdaptFixtureServer()
        try server.start()
        addTeardownBlock { server.stop() }

        app = XCUIApplication()
        app.launch()
        try openBook()

        let adapt = element("novel.adapt")
        reveal(adapt)
        adapt.tap()
        if element("adapt.unavailable").waitForExistence(timeout: 5) {
            capture("adapt-unavailable")
            XCTFail("the adaptation screen says the store is missing from the environment")
        }
        reveal(element("adapt.run"))
        capture("adapt-open")

        // Start clean: a previous run on this device may have left a project.
        let reset = element("adapt.reset")
        reveal(reset)
        reset.tap()

        replace(app.textFields["adapt.textBase"], with: AdaptFixtureServer.root)
        replace(app.textFields["adapt.textModel"], with: "fixture-model")
        storeKey("adapt.textKey")
        replace(app.textFields["adapt.imageBase"], with: AdaptFixtureServer.root)
        replace(app.textFields["adapt.imageModel"], with: "fixture-image")
        storeKey("adapt.imageKey")

        // A cap of one text call stops the two-chunk chapter halfway.
        replace(app.textFields["adapt.callLimit"], with: "1")
        let run = element("adapt.run")
        reveal(run)
        run.tap()
        waitForProgress(containing: "已完成 1/2")
        XCTAssertEqual(server.count("chat"), 1, "the first pass should have made exactly one text call")
        XCTAssertEqual(server.unauthorizedCount(), 0, "a request arrived without the stored key")

        // No cap: continue from the checkpoint, which costs one more call, not two.
        replace(app.textFields["adapt.callLimit"], with: "0")
        reveal(run)
        XCTAssertEqual(run.label, "继续改编")
        run.tap()
        waitForProgress(containing: "分镜 2 格,已渲染 0 格")
        XCTAssertEqual(server.count("chat"), 2, "resuming re-ran a finished chunk")

        let renderAll = element("adapt.renderAll")
        reveal(renderAll)
        renderAll.tap()
        waitForProgress(containing: "已渲染 2 格")
        XCTAssertEqual(server.count("images"), 2)
        let image = app.images.matching(identifier: "adapt.panelImage.s1-p1").firstMatch
        reveal(image)
        XCTAssertTrue(image.waitForExistence(timeout: 10), "the rendered panel did not draw; screen: \(screenText())")
        reveal(element("adapt.panelImage.s2-p2"))
        XCTAssertTrue(app.images.matching(identifier: "adapt.panelImage.s2-p2").firstMatch.exists,
                      "the second panel did not draw")
        capture("adapt-rendered")

        // Leaving and coming back reads the panels from disk, not from memory.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        reveal(adapt)
        adapt.tap()
        reveal(element("adapt.panelImage.s1-p1"))
        XCTAssertTrue(app.images.matching(identifier: "adapt.panelImage.s1-p1").firstMatch.waitForExistence(timeout: 20),
                      "the panel was not kept on disk")

        let rerender = element("adapt.panelRender.s1-p1")
        reveal(rerender)
        XCTAssertEqual(rerender.label, "重新渲染")
        rerender.tap()
        let third = expectation(for: NSPredicate { _, _ in server.count("images") == 3 }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [third], timeout: 30), .completed,
                       "a forced render did not call the image API again")

        // Clean up through the screen: project, files and both keys.
        let resetAgain = element("adapt.reset")
        reveal(resetAgain)
        resetAgain.tap()
        waitForProgress(containing: "尚未改编", timeout: 10)
        for id in ["adapt.textKey.clear", "adapt.imageKey.clear"] {
            let clear = element(id)
            if clear.exists {
                reveal(clear)
                clear.tap()
            }
        }
        XCTAssertTrue(element("adapt.textKey.save").waitForExistence(timeout: 10), "the text key was not cleared")
    }
}
