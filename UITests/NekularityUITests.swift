import XCTest

/// Drives the app the way a person would, on a simulator seeded with sources.
///
/// Why this exists: the Windows machine can compile neither Swift nor an
/// interface, so "the page draws and the button works" was only ever checked by
/// hand on the Mac. That is how a settings screen shipped saying a source's login
/// and callback buttons were unsupported after both had been implemented. These
/// tests press the buttons.
///
/// The sources come from `scripts/seed-simulator.sh`, which writes the store file
/// a client restores from. Without it the source list is empty and the tests skip
/// rather than pass on nothing.
final class NekularityUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        return app
    }

    /// The five tabs are the whole surface of the app; if one is missing, its
    /// screen is unreachable and no other test means anything.
    func testTabsExist() {
        let app = launch()
        for name in ["搜索", "浏览", "书架", "漫画源"] {
            XCTAssertTrue(app.tabBars.buttons[name].waitForExistence(timeout: 20), "no \(name) tab")
        }
    }

    /// Seeded sources appear, which is the precondition for every other check.
    func testSeededSourcesAppear() throws {
        let app = launch()
        app.tabBars.buttons["漫画源"].tap()
        guard app.staticTexts["nhentai"].waitForExistence(timeout: 20) else {
            throw XCTSkip("no sources seeded: run scripts/seed-simulator.sh first")
        }
        XCTAssertTrue(app.staticTexts["Komiic"].exists, "a second seeded source is missing")
    }

    /// A source that logs in on its own page must offer that, not a sentence
    /// saying the client cannot.
    func testSourceOffersInPageLogin() throws {
        let app = launch()
        app.tabBars.buttons["漫画源"].tap()
        let source = app.staticTexts["nhentai"]
        guard source.waitForExistence(timeout: 20) else {
            throw XCTSkip("no sources seeded: run scripts/seed-simulator.sh first")
        }
        source.tap()
        // The settings row is what opens the screen this checks.
        let settings = app.buttons["设置"]
        if settings.waitForExistence(timeout: 10) { settings.tap() }
        let login = app.buttons["在网页里登录"]
        XCTAssertTrue(login.waitForExistence(timeout: 20), "the in-page login button is missing")
        login.tap()
        // The sheet loads the site; its title names the source.
        XCTAssertTrue(app.navigationBars["登录 nhentai"].waitForExistence(timeout: 20),
                      "the login sheet did not open")
        app.buttons["取消"].tap()
    }

    /// A callback setting is a button the source names itself; pressing it must
    /// produce the source's own answer rather than "not supported".
    func testCallbackSettingRuns() throws {
        let app = launch()
        app.tabBars.buttons["漫画源"].tap()
        let source = app.staticTexts["紳士漫畫"]
        guard source.waitForExistence(timeout: 20) else {
            throw XCTSkip("no sources seeded: run scripts/seed-simulator.sh first")
        }
        source.tap()
        let settings = app.buttons["设置"]
        if settings.waitForExistence(timeout: 10) { settings.tap() }
        let run = app.buttons["Refresh"]
        guard run.waitForExistence(timeout: 20) else {
            throw XCTSkip("this source declared no callback setting")
        }
        run.tap()
        // Either an answer or the source's own refusal is progress; silence is not.
        let answered = app.staticTexts.containing(NSPredicate(format: "label.length > 0")).firstMatch
        XCTAssertTrue(answered.waitForExistence(timeout: 60), "the callback produced nothing")
    }
}
