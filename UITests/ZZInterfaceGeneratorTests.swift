import XCTest

/// With no configured standard AI model or key, generation must explain the
/// dependency and stay disabled instead of attempting a request.
final class ZZInterfaceGeneratorTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String) -> XCUIElement {
        for query in [app.buttons, app.staticTexts, app.textFields, app.textViews,
                      app.cells, app.otherElements] {
            let match = query.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
            if match.exists { return match }
        }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, identifier))
            .firstMatch
    }

    func testMissingModelExplainsTheDependency() throws {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()

        let settings = sectionControl(app, "设置")
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        let entry = element("settings.interface")
        for _ in 0..<12 where !(entry.exists && entry.isHittable) { app.swipeUp() }
        XCTAssertTrue(entry.exists)
        entry.tap()

        let dependency = element("interface.ai.dependency")
        XCTAssertTrue(dependency.waitForExistence(timeout: 20), "未配置模型时应说明依赖")
        let generate = app.buttons["interface.ai.generate"].firstMatch
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
        XCTAssertFalse(generate.isEnabled, "没有授权模型时不应发送请求")
    }
}
