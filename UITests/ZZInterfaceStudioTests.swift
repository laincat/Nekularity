import XCTest

/// 设置 → 界面: copy the official 《汐页》, edit its source, save and apply,
/// confirm the applied page survives a relaunch, then restore the original home.
final class ZZInterfaceStudioTests: XCTestCase {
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

    private func tapTab(_ title: String) {
        let control = sectionControl(app, title)
        XCTAssertTrue(control.waitForExistence(timeout: 30), "没有 \(title) 标签")
        if !control.isHittable {
            app.swipeDown()
        }
        control.tap()
    }

    private func scrollTo(_ identifier: String) -> XCUIElement {
        let target = element(identifier)
        for _ in 0..<12 {
            if target.exists, target.isHittable { return target }
            app.swipeUp()
        }
        return target
    }

    func testCopyApplyPersistsAndRestoresLegacyHome() throws {
        app = XCUIApplication()
        // Each case owns its interface directory, so an applied page can never
        // leak into another case or the released default home.
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()

        let legacyEdit = element("discover.edit")
        XCTAssertTrue(legacyEdit.waitForExistence(timeout: 40), "首次启动应保持原首页")

        tapTab("设置")
        let entry = scrollTo("settings.interface")
        XCTAssertTrue(entry.exists, "设置里应有界面主题与编排入口")
        entry.tap()

        XCTAssertTrue(element("interface.current").waitForExistence(timeout: 20), "界面工坊没有打开")
        let copy = scrollTo("interface.copyOfficial")
        XCTAssertTrue(copy.exists, "官方《汐页》应可复制")
        copy.tap()

        XCTAssertTrue(element("interface.saveApply").waitForExistence(timeout: 20), "复制后应进入编辑器")
        XCTAssertTrue(element("interface.name").exists, "编辑器应有名称字段")

        // The canonical text is always visible; invalid text keeps the last
        // valid preview and shows an error, and restoring it recovers.
        let source = element("interface.source")
        XCTAssertTrue(source.waitForExistence(timeout: 10), "文本编辑器未出现")
        XCTAssertTrue(element("interface.diff").exists, "编辑器缺少差异对比")
        source.tap()
        source.typeText("x")
        XCTAssertTrue(element("interface.sourceError").waitForExistence(timeout: 10), "无效文本应显示错误")
        let regenerate = app.buttons["由编排生成"].firstMatch
        XCTAssertTrue(regenerate.waitForExistence(timeout: 10), "缺少恢复有效文本按钮")
        regenerate.tap()
        XCTAssertFalse(element("interface.sourceError").exists, "恢复有效文本后错误应消失")
        XCTAssertTrue(element("interface.affected").exists, "编辑器缺少受影响界面")

        let draft = element("interface.saveDraft")
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        draft.tap()
        XCTAssertTrue(element("interface.message").waitForExistence(timeout: 10), "存为草稿应显示结果")
        XCTAssertFalse(element("interface.openStudio").exists, "草稿不应影响正在使用的界面")

        let save = element("interface.saveApply")
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        let message = element("interface.message")
        XCTAssertTrue(message.waitForExistence(timeout: 20), "另存并应用后应显示结果")
        XCTAssertTrue(message.label.contains("已保存并应用"), "实际提示：\(message.label)")

        let closeEditor = app.buttons["关闭"].firstMatch
        XCTAssertTrue(closeEditor.waitForExistence(timeout: 10), "编辑器缺少关闭按钮")
        closeEditor.tap()

        tapTab("发现")
        XCTAssertTrue(element("interface.openStudio").waitForExistence(timeout: 20), "应用后首页应显示声明式界面")
        XCTAssertFalse(element("discover.edit").exists, "应用后不应仍在原首页")

        // Relaunch: the applied user page must still be active.
        app.terminate()
        app.launch()
        XCTAssertTrue(element("interface.openStudio").waitForExistence(timeout: 40), "重启后应保留已应用界面")

        // One-click recovery returns to the released legacy home.
        element("interface.openStudio").tap()
        let restore = scrollTo("interface.restoreLegacy")
        XCTAssertTrue(restore.exists, "界面工坊缺少恢复原首页")
        restore.tap()
        let closeStudio = app.buttons["关闭"].firstMatch
        if closeStudio.waitForExistence(timeout: 10) { closeStudio.tap() }
        XCTAssertTrue(element("discover.edit").waitForExistence(timeout: 20), "恢复后应回到原首页")
    }
}
