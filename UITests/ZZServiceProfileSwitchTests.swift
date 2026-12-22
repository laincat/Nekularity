#if DEBUG && targetEnvironment(simulator)
import XCTest

final class ZZServiceProfileSwitchTests: XCTestCase {
    @MainActor private func launch(_ operation: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NK_SERVICE_SWITCH_TEST"] = operation
        app.launch()
        XCTAssertTrue(app.buttons["profile.Target"].waitForExistence(timeout: 30), app.debugDescription)
        expectStatus(app, "Original 0 0 \(operation)")
        return app
    }

    // The counters are calls from ProfilesView and committed profile builds.
    @MainActor private func expectStatus(_ app: XCUIApplication, _ label: String,
                                         identifier: String = "switch.fixture.sheet.status") {
        let status = app.staticTexts.matching(identifier: identifier)
            .matching(NSPredicate(format: "label == %@", label)).element
        XCTAssertTrue(status.waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor private func expectWait(_ app: XCUIApplication, target: String, operation: String) {
        let waiting = app.descendants(matching: .any)["profile.switch.waiting"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 10))
        XCTAssertTrue(waiting.label.contains("正在等待服务包操作完成"))
        XCTAssertEqual(app.staticTexts["profile.switch.target"].label, "目标环境：\(target)")
        let cancel = app.buttons["profile.switch.cancel"]
        XCTAssertTrue(cancel.isEnabled && cancel.isHittable)
        XCTAssertFalse(app.buttons["profile.create"].isEnabled)
        XCTAssertFalse(app.buttons["profile.Target"].isEnabled)
        expectStatus(app, "Original 1 0 \(operation)")
    }

    @MainActor private func finish(_ app: XCUIApplication, status: String) {
        XCTAssertTrue(app.buttons["profile.create"].waitForNonExistence(timeout: 15))
        expectStatus(app, status, identifier: "switch.fixture.root.status")
        app.buttons["switch.fixture.cleanup"].tap()
        XCTAssertTrue(app.staticTexts["switch.fixture.cleaned"].waitForExistence(timeout: 10))
    }

    @MainActor private func automaticSwitch(_ operation: String, result: String) {
        let app = launch(operation)
        defer { app.terminate() }
        app.buttons["profile.Target"].tap()
        expectWait(app, target: "Target", operation: operation)
        app.buttons["switch.fixture.release"].tap()
        finish(app, status: "Target 1 1 \(result)")
    }

    @MainActor func testInstallAutomaticallySwitchesOnce() {
        automaticSwitch("install", result: "installed")
    }

    @MainActor func testRemovalAutomaticallySwitchesOnce() {
        automaticSwitch("remove", result: "removed")
    }

    @MainActor private func cancel(_ app: XCUIApplication, operation: String, result: String) {
        app.buttons["profile.switch.cancel"].tap()
        XCTAssertTrue(app.buttons["profile.switch.cancel"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["profile.create"].isEnabled)
        expectStatus(app, "Original 1 0 \(operation)")
        app.buttons["switch.fixture.release"].tap()
        expectStatus(app, "Original 1 0 \(result)")
        XCTAssertFalse(app.alerts["未能切换环境"].exists)
    }

    @MainActor func testCancelLeavesRemovalRunningInOriginalProfile() {
        let app = launch("remove")
        defer { app.terminate() }
        app.buttons["profile.Target"].tap()
        expectWait(app, target: "Target", operation: "remove")
        cancel(app, operation: "remove", result: "removed")
        app.buttons["完成"].tap()
        finish(app, status: "Original 1 0 removed")
    }

    @MainActor func testNewProfileSurvivesCancellationAndCanBeSelectedAfterInstall() {
        let app = launch("install")
        defer { app.terminate() }
        app.buttons["profile.create"].tap()
        let alert = app.alerts["新环境名称"]
        let field = alert.textFields.element
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("7319")
        alert.buttons["创建"].tap()
        expectWait(app, target: "7319", operation: "install")
        cancel(app, operation: "install", result: "installed")
        let created = app.buttons["profile.7319"]
        XCTAssertTrue(created.isEnabled && created.isHittable)
        created.tap()
        finish(app, status: "7319 2 1 installed")
    }

    @MainActor func testRejectedArchiveShowsReasonAndDoesNotSwitch() {
        let app = launch("reject")
        defer { app.terminate() }
        app.buttons["profile.Target"].tap()
        expectWait(app, target: "Target", operation: "reject")
        app.buttons["switch.fixture.release"].tap()
        let failure = app.alerts["未能切换环境"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        let reason = failure.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "服务包未被接受：")).element
        XCTAssertTrue(reason.exists)
        let message = reason.label
        XCTAssertFalse(message.hasSuffix("服务包未被接受："))
        failure.buttons["好"].tap()
        expectStatus(app, "Original 1 0 rejected")
        XCTAssertEqual(app.staticTexts["switch.fixture.sheet.status"].value as? String, message)
        XCTAssertFalse(app.buttons["profile.switch.cancel"].exists)
        XCTAssertTrue(app.buttons["profile.Target"].isEnabled)
        app.buttons["完成"].tap()
        finish(app, status: "Original 1 0 rejected")
    }
}
#endif
