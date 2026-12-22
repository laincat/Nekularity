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
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        if expected.contains("fresh=accepted") {
            XCTAssertEqual(result.value as? String, "returned=true,cookie=true,renewed=true,current=true")
        }
        XCTAssertEqual(result.label, expected)
        XCTAssertTrue(app.navigationBars["人机验证"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["下一步"].waitForNonExistence(timeout: 10))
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
        let receipt = app.staticTexts["prompt.fixture.receipt"]
        XCTAssertTrue(app.navigationBars["下一步"].waitForExistence(timeout: 10),
                      receipt.exists ? (receipt.value as? String ?? "No queue diagnostics") : "No completed queue receipt")
        XCTAssertFalse(text.exists)
        XCTAssertTrue(app.buttons["继续阅读"].isHittable)
        app.buttons["继续阅读"].tap()
        assertReceipt(app, "choice=1,follow=0,text=nil")
        XCTAssertEqual(receipt.value as? String, "queued=true,oldIgnored=true,taskCancelled=false,accepting=true")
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
        XCTAssertTrue(fresh.waitForExistence(timeout: 20), app.staticTexts["prompt.fixture.receipt"].exists
                      ? (app.staticTexts["prompt.fixture.receipt"].value as? String ?? "No verification result")
                      : "No fresh verification page")
        XCTAssertTrue(fresh.isHittable)
        fresh.tap()
        assertReceipt(app, "blocked=nil,follow=0,fresh=accepted,old=nil,queued=nil,stale=rejected")
    }
}
#endif
