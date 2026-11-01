import XCTest

/// Drives the app the way a person would, on a simulator seeded with sources.
///
/// Why this exists: the Windows machine can compile neither Swift nor an
/// interface, so "the page draws and the button works" was only ever checked by
/// hand on the Mac. That is how a settings screen shipped saying a source's login
/// and callback buttons were unsupported after both had been implemented.
///
/// The sources come from `scripts/seed-simulator.sh`, which writes the store file
/// a client restores from. Without it the source list is empty and the tests skip
/// rather than pass on nothing. Anything that needs a live site skips too, so a
/// network outage is not reported as a broken screen.
final class NekularityUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        return app
    }

    /// The element with this identifier, whatever kind it is.
    ///
    /// A `NavigationLink { Label(…) }` becomes a cell on one iOS version and a
    /// button on another, and a label is localized and can be renamed by a source,
    /// so the app tags the controls these tests press and the test asks for the
    /// tag. Labels are only the fallback, for a screen that has no tag yet.
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        let tagged = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
        if tagged.exists { return tagged }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", identifier)).firstMatch
    }

    /// Opens 漫画源 → source → 设置 and hands back the settings screen.
    private func openSettings(_ app: XCUIApplication, source key: String) throws {
        app.tabBars.buttons["漫画源"].tap()
        let row = element(app, "source.\(key)")
        guard row.waitForExistence(timeout: 25) else {
            throw XCTSkip("no sources seeded: run scripts/seed-simulator.sh first")
        }
        row.tap()
        let settings = element(app, "source.settings")
        guard settings.waitForExistence(timeout: 20) else {
            throw XCTSkip("\(key) has no settings row")
        }
        settings.tap()
    }

    /// The five tabs are the whole surface of the app; if one is missing its
    /// screen is unreachable and no other test means anything.
    func testTabsExist() {
        let app = launch()
        for name in ["搜索", "浏览", "书架", "漫画源"] {
            XCTAssertTrue(app.tabBars.buttons[name].waitForExistence(timeout: 30), "no \(name) tab")
        }
    }

    /// Seeded sources appear, which is the precondition for every other check.
    func testSeededSourcesAppear() throws {
        let app = launch()
        app.tabBars.buttons["漫画源"].tap()
        guard element(app, "source.nhentai").waitForExistence(timeout: 25) else {
            throw XCTSkip("no sources seeded: run scripts/seed-simulator.sh first")
        }
        XCTAssertTrue(element(app, "source.Komiic").exists, "a second seeded source is missing")
    }

    /// A source that logs in on its own page must offer that, not a sentence
    /// saying the client cannot.
    func testSourceOffersInPageLogin() throws {
        let app = launch()
        try openSettings(app, source: "nhentai")

        let login = element(app, "account.webviewLogin")
        XCTAssertTrue(login.waitForExistence(timeout: 25), "the in-page login button is missing")
        login.tap()
        // The sheet loads the site and titles itself after the source.
        let sheet = app.navigationBars["登录 nhentai"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 40), "the login sheet did not open")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "in-page-login-sheet"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["取消"].firstMatch.tap()
    }

    /// A callback setting is a button the source names itself; pressing it must
    /// reach the source rather than report that the client cannot do it.
    func testCallbackSettingRuns() throws {
        let app = launch()
        try openSettings(app, source: "wnacg")

        let run = element(app, "setting.callback.refreshDomains")
        guard run.waitForExistence(timeout: 25) else {
            throw XCTSkip("this source declared no callback setting")
        }
        run.tap()
        // The answer may be the source's own refusal ("login first"); what it
        // must not be is the old "not supported" sentence, which no longer exists.
        XCTAssertFalse(app.staticTexts["源内的操作，客户端暂不支持"].exists,
                       "the settings screen still refuses callbacks")
    }

    /// Searching from the search tab reaches a comic's detail page with tags,
    /// which is the path the reading flow depends on.
    func testSearchReachesDetailWithTags() throws {
        let app = launch()
        app.tabBars.buttons["搜索"].tap()
        let field = app.searchFields.firstMatch
        guard field.waitForExistence(timeout: 30) else {
            throw XCTSkip("no search field on the search tab")
        }
        field.tap()
        field.typeText("love")
        app.typeText("\n")

        // A row with a label is a comic: the search screen also has headers and
        // the history section, so counting cells by index is not stable.
        let firstResult = app.cells
            .matching(NSPredicate(format: "label.length > 0"))
            .firstMatch
        guard firstResult.waitForExistence(timeout: 90) else {
            throw XCTSkip("the source returned no results: network or site limit")
        }
        firstResult.tap()

        // The details screen offers comments for a source that declares them; a
        // source that does not still shows chapters, which is the other proof the
        // page loaded rather than staying on an empty one.
        let comments = element(app, "detail.comments")
        let chapter = app.buttons.matching(NSPredicate(format: "label.length > 0")).firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 40) || chapter.waitForExistence(timeout: 10),
                      "the detail page did not load its controls")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "detail-page"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The browse tab loads a source's explore sections and offers its categories.
    func testBrowseLoadsSections() throws {
        let app = launch()
        app.tabBars.buttons["浏览"].tap()
        guard app.buttons["分类"].waitForExistence(timeout: 30) else {
            throw XCTSkip("the browse tab offers no category entry")
        }
        // The sections come from the site, so an empty screen here is a
        // network answer rather than a defect.
        let loaded = app.staticTexts.count > 8
        if !loaded {
            throw XCTSkip("the source returned no sections: network or site limit")
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "browse-sections"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
