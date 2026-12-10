import XCTest

/// One case, for one claim: the UIKit shell starts, draws its home screen, opens the
/// screen list, pushes a placeholder and comes back.
///
/// It exists because nothing else can check that. The app compiles fine with a
/// blank window, a missing scene delegate or a store that traps on init, and the
/// machine that writes this code cannot draw a screen. So the claim is checked the
/// way a person would check it, on a simulator — and the screenshots it keeps are
/// the evidence that came out of the run.
///
/// It is not part of the shared `UITests` target on purpose: those cases drive the
/// SwiftUI app, and they have to keep meaning exactly what they mean today.
final class ShellUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testHomeOpensTheCatalogPushesAPlaceholderAndReturns() {
        let app = XCUIApplication()
        app.launch()

        // 120 s: a cold simulator starts the app under a debugger, and a first launch
        // also creates the support directories.
        let home = app.staticTexts["uikit.home.title"]
        XCTAssertTrue(home.waitForExistence(timeout: 120), "the shell never drew its home screen")
        keep(app, named: "1-home")

        let catalogButton = app.buttons["uikit.home.catalog"]
        XCTAssertTrue(catalogButton.waitForExistence(timeout: 20), "the home screen has no screen-list entry")
        XCTAssertTrue(catalogButton.isHittable, "the screen-list entry cannot be tapped")
        catalogButton.tap()

        let table = app.tables["uikit.catalog.table"]
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the screen list did not appear")
        keep(app, named: "2-screen-list")

        // A named row rather than the first one: the list's order is a design
        // decision, and a test should not fail when it changes.
        let row = app.cells["catalog.row.browse"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the screen list has no 浏览 row")
        row.tap()

        let placeholder = app.staticTexts["uikit.placeholder.title"]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 20), "the placeholder page did not appear")
        XCTAssertEqual(placeholder.label, "浏览", "the placeholder is not the screen that was tapped")
        keep(app, named: "3-placeholder")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the back button did not return to the screen list")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(home.waitForExistence(timeout: 20), "the second back button did not return home")
        XCTAssertTrue(catalogButton.waitForExistence(timeout: 20), "home came back without its screen-list entry")
        keep(app, named: "4-home-again")
    }

    /// Keeps a screenshot in the result bundle. `keepAlways` matters: the default
    /// deletes attachments on success, which is exactly when the evidence is wanted.
    private func keep(_ app: XCUIApplication, named name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
