#if DEBUG && targetEnvironment(simulator)
import XCTest

/// The fixture supplies a local directory to the same importPackage(at:)
/// used by the picker. Sign-in, options and sign-out use the shipping views.
final class ZZMagpieInteractionTests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NK_MAGPIE_INTERACTION_TEST"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["AI 供应商"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["还没有安装任何供应商插件。"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor private func perform(_ action: String, in app: XCUIApplication, expecting receipt: String) {
        let button = app.buttons["magpie.fixture." + action]
        XCTAssertTrue(button.waitForExistence(timeout: 10) && button.isEnabled, app.debugDescription)
        button.tap()
        let result = app.staticTexts.matching(identifier: "magpie.fixture.receipt")
            .matching(NSPredicate(format: "label == %@", receipt)).element
        XCTAssertTrue(result.waitForExistence(timeout: 30), app.debugDescription)
    }

    @MainActor private func requireRow(_ app: XCUIApplication, version: String, signedIn: Bool) {
        XCTAssertTrue(app.staticTexts["版本 " + version].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "本地供应商")).count, 1)
        XCTAssertTrue(app.staticTexts[signedIn ? "已登录" : "未登录"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons[signedIn ? "退出登录" : "登录"].exists)
    }

    @MainActor private func signIn(_ app: XCUIApplication, method: String) {
        app.buttons["登录"].tap()
        let sheet = app.navigationBars["登录 本地供应商"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let button = app.buttons[method]
        XCTAssertTrue(button.waitForExistence(timeout: 15), app.debugDescription)
        button.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["已登录"].waitForExistence(timeout: 15))
    }

    @MainActor private func options(_ app: XCUIApplication, label: String, change: Bool) {
        app.buttons["开关"].tap()
        let sheet = app.navigationBars["本地供应商 开关"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let toggle = app.switches.matching(NSPredicate(format: "label == %@", label)).element
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        if change {
            XCTAssertEqual(toggle.value as? String, "1")
            toggle.tap()
        }
        let saved = app.switches.matching(NSPredicate(format: "label == %@ AND value == '0'", label)).element
        XCTAssertTrue(saved.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(saved.isEnabled)
        app.buttons["关闭"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    @MainActor private func finish(_ app: XCUIApplication) {
        app.buttons["magpie.fixture.cleanup"].tap()
        XCTAssertTrue(app.staticTexts["magpie.fixture.cleaned"].waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor func testImportSignInPersistOptionSignOutAndReopen() {
        let app = launch()
        defer { app.terminate() }
        perform("import", in: app, expecting: "import 1.0.0 out default")
        requireRow(app, version: "1.0.0", signedIn: false)
        signIn(app, method: "本地登录")
        options(app, label: "简洁回复", change: true)
        perform("reopen", in: app, expecting: "open1 1.0.0 auth1 off")
        requireRow(app, version: "1.0.0", signedIn: true)
        options(app, label: "简洁回复", change: false)
        app.buttons["退出登录"].tap()
        XCTAssertTrue(app.staticTexts["未登录"].waitForExistence(timeout: 15), app.debugDescription)
        perform("reopen", in: app, expecting: "open2 1.0.0 out off")
        requireRow(app, version: "1.0.0", signedIn: false)
        XCTAssertFalse(app.buttons["退出登录"].exists)
        finish(app)
    }

    @MainActor func testRejectedReplacementKeepsOriginalAndAcceptedReplacementUsesNewRuntime() {
        let app = launch()
        defer { app.terminate() }
        perform("import", in: app, expecting: "import 1.0.0 out default")
        requireRow(app, version: "1.0.0", signedIn: false)
        signIn(app, method: "本地登录")
        options(app, label: "简洁回复", change: true)
        perform("reject", in: app, expecting: "rejected 1.0.0 auth1 off")
        requireRow(app, version: "1.0.0", signedIn: true)
        perform("replace", in: app, expecting: "replace 2.0.0 auth1 off")
        requireRow(app, version: "2.0.0", signedIn: true)
        XCTAssertFalse(app.staticTexts["版本 1.0.0"].exists)
        options(app, label: "新版简洁回复", change: false)
        app.buttons["退出登录"].tap()
        XCTAssertTrue(app.staticTexts["未登录"].waitForExistence(timeout: 15))
        signIn(app, method: "新版登录")
        perform("reopen", in: app, expecting: "open1 2.0.0 auth2 off")
        requireRow(app, version: "2.0.0", signedIn: true)
        options(app, label: "新版简洁回复", change: false)
        finish(app)
    }
}
#endif
