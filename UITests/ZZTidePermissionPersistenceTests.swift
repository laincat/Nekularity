#if DEBUG && targetEnvironment(simulator)
import XCTest

final class ZZTidePermissionPersistenceTests: XCTestCase {
    private let failure = "权限变更未保存。本次未新增授权，相关操作在当前会话已被阻止。请重试，重新打开环境后可能仍使用旧权限。"
    private let pending = "target blocked, control allowed, disk unchanged"

    @MainActor private func report(_ expected: String, in app: XCUIApplication) {
        let status = app.staticTexts.matching(identifier: "permission.fixture.report")
            .matching(NSPredicate(format: "label == %@", expected)).element
        XCTAssertTrue(status.waitForExistence(timeout: 10), "Missing fixture check: \(expected)")
    }

    @MainActor private func tap(_ button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 10) && button.isEnabled && button.isHittable)
        button.tap()
    }

    @MainActor private func fixture(_ action: String, expecting result: String, in app: XCUIApplication) {
        tap(app.buttons["permission.fixture." + action])
        report(result, in: app)
    }

    @MainActor private func row(_ textID: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "文本 \(textID) · 内容 "))
    }

    @MainActor private func checkRows(_ app: XCUIApplication) {
        XCTAssertEqual(row("user.target", in: app).count, 0)
        let control = row("user.control", in: app)
        XCTAssertEqual(control.count, 1)
        XCTAssertTrue(control.element.staticTexts["always"].exists)
        XCTAssertEqual(control.element.buttons.matching(identifier: "permission.revoke.localData").count, 1)
    }

    @MainActor private func checkPending(_ app: XCUIApplication, read: Int) {
        let warning = app.staticTexts["permission.saveError"]
        XCTAssertTrue(warning.waitForExistence(timeout: 10) && warning.isHittable)
        XCTAssertEqual(warning.label, failure)
        let retry = app.buttons["permission.retry"]
        XCTAssertTrue(retry.exists && retry.isEnabled && retry.isHittable)
        XCTAssertEqual(retry.label, "重试保存限制")
        checkRows(app)
        XCTAssertFalse(app.staticTexts["revoked · localData"].exists)
        fixture("inspect", expecting: "\(read) " + pending, in: app)
    }

    @MainActor private func checkCommitted(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["permission.saveError"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.buttons["permission.retry"].exists)
        checkRows(app)
        let revoked = app.staticTexts.matching(NSPredicate(format: "label == 'revoked · localData'"))
        XCTAssertTrue(revoked.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(revoked.count, 1)
        XCTAssertTrue(revoked.element.isHittable)
    }

    @MainActor private static func cleanup() throws {
        let app = XCUIApplication()
        defer { app.terminate() }
        let button = app.buttons["permission.fixture.cleanup"]
        guard button.waitForExistence(timeout: 5), button.isHittable else {
            throw BehaviorFailure("Permission fixture cleanup unavailable")
        }
        button.tap()
        let done = app.staticTexts.matching(identifier: "permission.fixture.report")
            .matching(NSPredicate(format: "label == 'cleaned'")).element
        guard done.waitForExistence(timeout: 5) else { throw BehaviorFailure("Permission fixture cleanup failed") }
    }

    @MainActor func testFailedRevokeBlocksImmediatelyAndRetryPersistsExactlyOnce() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NK_PERMISSION_PERSISTENCE"] = "1"
        app.launch()
        addTeardownBlock { () async throws -> Void in try await Self.cleanup() }
        report("ready", in: app)
        XCTAssertTrue(app.navigationBars["权限与记录"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["permission.saveError"].exists)
        XCTAssertFalse(app.buttons["permission.retry"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "permission.revoke.localData").count, 2)
        XCTAssertEqual(row("user.control", in: app).count, 1)
        let target = row("user.target", in: app)
        XCTAssertEqual(target.count, 1)
        XCTAssertTrue(target.element.staticTexts["always"].exists)
        fixture("block", expecting: "blocked", in: app)
        let revoke = target.element.buttons.matching(identifier: "permission.revoke.localData")
        XCTAssertEqual(revoke.count, 1)
        tap(revoke.element)
        checkPending(app, read: 1)

        // A second real attempt while still blocked must not duplicate audit
        // entries. Restoring filesystem access alone must not commit the change.
        tap(app.buttons["permission.retry"])
        checkPending(app, read: 2)
        fixture("restore", expecting: "writable", in: app)
        checkPending(app, read: 3)
        tap(app.buttons["permission.retry"])
        checkCommitted(app)
        fixture("inspect", expecting: "4 target revoked, control allowed, audit 1", in: app)
        fixture("reopen", expecting: "reopened", in: app)
        XCTAssertTrue(app.navigationBars["权限与记录"].waitForExistence(timeout: 10))
        checkCommitted(app)
    }
}
#endif
