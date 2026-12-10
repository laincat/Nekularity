import XCTest

/// One case, for one claim: the UIKit shell starts, draws its home screen, opens the
/// screen list, pushes a placeholder and comes back — and does it again with the type
/// size at an accessibility setting.
///
/// It exists because nothing else can check that. The app compiles fine with a blank
/// window, a missing scene delegate or a store that traps on init, and the machine
/// that writes this code cannot draw a screen. So the claim is checked the way a
/// person would check it, on a simulator, and the screenshots it keeps are the
/// evidence that came out of the run.
///
/// It is not part of the shared `UITests` target on purpose: those cases drive the
/// SwiftUI app, and they have to keep meaning exactly what they mean today.
final class ShellUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // XCUITest's own API is main-actor isolated, so the case is too. Annotating the
    // class instead would mean overriding `setUp()` from a different actor, which
    // does not type-check.
    @MainActor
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
        XCTAssertEqual(placeholder.label, "还没有 UIKit 实现")
        // The page must name the screen it stands in for: a placeholder that could be
        // any row would pass the tap and prove nothing about where it landed.
        let source = app.staticTexts["uikit.placeholder.source"]
        XCTAssertTrue(source.waitForExistence(timeout: 10), "the placeholder names no SwiftUI file")
        XCTAssertTrue(source.label.contains("App/BrowseView.swift"),
                      "the placeholder is not the screen that was tapped: \(source.label)")
        keep(app, named: "3-placeholder")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the back button did not return to the screen list")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(home.waitForExistence(timeout: 20), "the second back button did not return home")
        XCTAssertTrue(catalogButton.waitForExistence(timeout: 20), "home came back without its screen-list entry")
        keep(app, named: "4-home-again")

        checkAccessibilityTypeSize()
    }

    /// The other half of "design tokens": at an accessibility size the page still has
    /// to draw its title and reach its entry point. The screenshots at this size are
    /// the only place a clipped or overlapping layout shows up before a person sees
    /// it on a phone.
    @MainActor
    private func checkAccessibilityTypeSize() {
        let app = XCUIApplication()
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        XCTAssertTrue(app.staticTexts["uikit.home.title"].waitForExistence(timeout: 120),
                      "the home screen did not draw at an accessibility type size")
        // Below the fold is fine at this size — present is the claim, not hittable.
        XCTAssertTrue(app.buttons["uikit.home.catalog"].exists,
                      "the screen-list entry is gone at an accessibility type size")
        keep(app, named: "5-home-at-accessibility-type-size")
    }

    /// Keeps a screenshot in the result bundle. `keepAlways` matters: the default
    /// deletes attachments on success, which is exactly when the evidence is wanted.
    @MainActor
    private func keep(_ app: XCUIApplication, named name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
