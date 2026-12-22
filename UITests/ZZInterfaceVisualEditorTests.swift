import XCTest

/// Visual operations must only rewrite the v2 draft text. This case exercises
/// add, selection, data settings, nested references, an internal link and a
/// motion switch, then cancels without changing the active page.
final class ZZInterfaceVisualEditorTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String) -> XCUIElement {
        for query in [app.buttons, app.staticTexts, app.textFields, app.textViews,
                      app.switches, app.cells, app.otherElements] {
            let match = query.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
            if match.exists { return match }
        }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, identifier))
            .firstMatch
    }

    private func sourceText() -> String {
        (element("interface.source").value as? String) ?? ""
    }

    func testVisualOperationsRewriteDraftTextOnly() throws {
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
        let copy = element("interface.copyOfficial")
        for _ in 0..<12 where !(copy.exists && copy.isHittable) { app.swipeUp() }
        XCTAssertTrue(copy.exists)
        copy.tap()

        XCTAssertTrue(element("interface.visual").waitForExistence(timeout: 20), "编辑器缺少可视化区")
        let before = sourceText()
        XCTAssertTrue(before.contains("interfaces"))

        // Add a node: the canonical text changes immediately.
        element("interface.visual.add").tap()
        let textNode = app.buttons["文本"].firstMatch
        XCTAssertTrue(textNode.waitForExistence(timeout: 10))
        textNode.tap()
        XCTAssertTrue(sourceText().contains("\"kind\""), "添加节点没有回写文本")
        let afterAdd = sourceText()
        element("interface.visual.moveUp").tap()
        XCTAssertNotEqual(sourceText(), afterAdd, "移动节点没有回写文本")
        element("interface.visual.delete").tap()
        XCTAssertNotEqual(sourceText(), afterAdd, "删除节点没有回写文本")

        // Select the history interface and change its grid source.
        element("interface.visual.interface").tap()
        let history = app.buttons.matching(NSPredicate(format: "label CONTAINS 'history'")).firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        history.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'interface.visual.node.'"))
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
        rows.element(boundBy: 1).tap()
        element("interface.visual.source").tap()
        let favorites = app.buttons["收藏"].firstMatch
        XCTAssertTrue(favorites.waitForExistence(timeout: 10))
        favorites.tap()
        XCTAssertTrue(sourceText().contains("favorites"), "数据来源没有回写文本")
        let beforeSort = sourceText()
        element("interface.visual.sort").tap()
        let progress = app.buttons["进度"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        progress.tap()
        XCTAssertNotEqual(sourceText(), beforeSort, "排序没有回写文本")
        let beforeField = sourceText()
        element("interface.visual.field.title").tap()
        XCTAssertNotEqual(sourceText(), beforeField, "字段设置没有回写文本")

        // Add a nested reference and an internal link.
        element("interface.visual.add").tap()
        let reference = app.buttons["嵌套界面"].firstMatch
        XCTAssertTrue(reference.waitForExistence(timeout: 10))
        reference.tap()
        XCTAssertTrue(sourceText().contains("reference"), "嵌套引用没有回写文本")
        element("interface.visual.params.add").tap()
        let sourceParam = app.buttons["source"].firstMatch
        XCTAssertTrue(sourceParam.waitForExistence(timeout: 10))
        sourceParam.tap()
        XCTAssertTrue(sourceText().contains("params"), "引用参数没有回写文本")
        element("interface.visual.add").tap()
        let action = app.buttons["动作按钮"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        action.tap()
        element("interface.visual.action").tap()
        let openInterface = app.buttons["openInterface"].firstMatch
        XCTAssertTrue(openInterface.waitForExistence(timeout: 10))
        openInterface.tap()
        XCTAssertTrue(sourceText().contains("openInterface"), "内部链接没有回写文本")
        let beforePresentation = sourceText()
        element("interface.visual.detail").tap()
        let immersive = app.buttons["沉浸"].firstMatch
        XCTAssertTrue(immersive.waitForExistence(timeout: 10))
        immersive.tap()
        XCTAssertNotEqual(sourceText(), beforePresentation, "展示提示没有回写文本")

        // A motion switch is a real text change, not a decorative control.
        let press = element("interface.visual.motion.press")
        XCTAssertTrue(press.exists, "动效开关不存在")
        press.tap()
        XCTAssertTrue(sourceText().contains("\"press\""), "动效开关没有回写文本")
        XCTAssertTrue(element("interface.diff").exists)
        XCTAssertTrue(element("interface.affected").exists)

        // Cancel leaves the active page untouched.
        element("interface.cancel").tap()
        XCTAssertTrue(element("interface.current").waitForExistence(timeout: 20))
        XCTAssertFalse(element("interface.openStudio").exists, "取消可视化草稿不应应用界面")
    }
}
