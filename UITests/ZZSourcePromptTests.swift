#if DEBUG && targetEnvironment(simulator)
import XCTest

final class ZZSourcePromptTests: XCTestCase {
    @MainActor private func launch(_ mode: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NK_SOURCE_PROMPT_TEST"] = mode
        app.launch()
        return app
    }

    @MainActor private func assertReceipt(_ app: XCUIApplication, _ expected: String) {
        let result = app.staticTexts["prompt.fixture.receipt"]
        XCTAssertTrue(result.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(result.label, expected)
        XCTAssertFalse(app.navigationBars["人机验证"].exists)
        XCTAssertFalse(app.navigationBars["下一步"].exists)
    }

    @MainActor func testConsecutiveSheetsAndSwipeCompleteEachRequestOnce() {
        let app = launch("queue")
        defer { app.terminate() }
        XCTAssertTrue(app.navigationBars["选择章节"].waitForExistence(timeout: 15))
        app.buttons["第二章"].tap()
        let text = app.navigationBars["填写备注"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.textFields["输入"].exists)
        // Drag the real presentation surface, not its cancel button.
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(app.navigationBars["下一步"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(text.exists)
        app.buttons["继续阅读"].tap()
        assertReceipt(app, "choice=1,follow=0,text=nil")
    }

    @MainActor func testVerificationInvalidationRejectsLateCookieAndRollbackAcceptsFreshSession() throws {
        let server = try LegacyBaselineHTTP(port: LocalImageServer.fixturePort)
        defer { server.stop() }
        let app = launch("verify")
        defer { app.terminate() }
        XCTAssertTrue(app.navigationBars["人机验证"].waitForExistence(timeout: 15))
        let expire = app.webViews.buttons["Expire fixture session"]
        XCTAssertTrue(expire.waitForExistence(timeout: 20), app.debugDescription)
        expire.tap()
        XCTAssertTrue(app.navigationBars["下一步"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.navigationBars["不应显示"].exists)
        app.buttons["继续阅读"].tap()
        let fresh = app.webViews.buttons["Complete fresh verification"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 20), app.debugDescription)
        fresh.tap()
        assertReceipt(app, "blocked=nil,follow=0,fresh=accepted,old=nil,queued=nil,stale=rejected")
    }
}
#endif
