import XCTest

/// 第二阶段：应用官方《汐页》后，搜索、收藏、继续和历史与真实数据联动，
/// 离开再进入搜索仍保留关键词，回到首页可直接续读。
final class ZZInterfaceLinkageTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String) -> XCUIElement {
        for query in [app.buttons, app.staticTexts, app.textFields, app.textViews,
                      app.cells, app.images, app.otherElements] {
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
        control.tap()
    }

    private func scrollTo(_ identifier: String) -> XCUIElement {
        let target = element(identifier)
        for _ in 0..<14 {
            if target.exists, target.isHittable { return target }
            app.swipeUp()
        }
        return target
    }

    func testAppliedPageLinksSearchFavoritesContinueAndHistory() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }

        app = XCUIApplication()
        app.launchEnvironment["NK_SHELF_FILE"] = "interface-\(UUID().uuidString).json"
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()

        tapTab("设置")
        let entry = scrollTo("settings.interface")
        XCTAssertTrue(entry.exists, "设置里应有界面主题与编排入口")
        entry.tap()
        let apply = scrollTo("interface.applyOfficial")
        XCTAssertTrue(apply.exists, "工坊缺少应用《汐页》")
        apply.tap()

        tapTab("发现")
        XCTAssertTrue(element("tide.search.entry").waitForExistence(timeout: 30), "官方页缺少搜索入口")

        // Search uses the real SearchView and the seeded local source.
        element("tide.search.entry").tap()
        let field = element("search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 25), "搜索页没有输入框")
        field.tap()
        field.typeText("viewport-1")
        app.typeText("\n")
        let result = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Viewport'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "本地夹具应返回 Viewport")
        result.tap()

        // Favourite it from the real detail screen, then read one page so the
        // comic has real progress and history.
        let detailFavorite = scrollTo("detail.localFavorite")
        XCTAssertTrue(detailFavorite.exists, "详情页没有收藏入口")
        detailFavorite.tap()
        let chapter = scrollTo("detail.chapter.0")
        XCTAssertTrue(chapter.exists, "详情页没有章节")
        chapter.tap()
        let page = app.images["第 1 页"]
        XCTAssertTrue(page.waitForExistence(timeout: 40), "阅读器没有解码页图")
        app.swipeUp()

        // Return to search: the keyword must still be there.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 20), "返回后搜索页应仍在")
        let kept = (field.value as? String) ?? ""
        XCTAssertTrue(kept.contains("viewport-1"), "搜索关键词未保留：\(kept)")

        // Return to the applied home: the real favourite and continue entries are there.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let favorite = element("tide.favorite.comic.callback_probe/viewport-1")
        XCTAssertTrue(favorite.waitForExistence(timeout: 30), "首页应显示收藏的作品")
        XCTAssertEqual(favorite.label, "取消收藏")
        let continueButton = element("tide.continue.comic.callback_probe/viewport-1")
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30), "首页应提供继续入口")

        // Toggling writes through to the real shelf and the page redraws.
        favorite.tap()
        let unfavorited = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@",
                        "tide.favorite.comic.callback_probe/viewport-1", "收藏")).firstMatch
        XCTAssertTrue(unfavorited.waitForExistence(timeout: 20), "取消收藏后按钮没有更新")
        unfavorited.tap()
        let favorited = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@",
                        "tide.favorite.comic.callback_probe/viewport-1", "取消收藏")).firstMatch
        XCTAssertTrue(favorited.waitForExistence(timeout: 20), "再次收藏后按钮没有更新")

        // Leaving search and opening it again restores the last keyword.
        element("tide.search.entry").tap()
        let reopened = element("search.field")
        XCTAssertTrue(reopened.waitForExistence(timeout: 20), "再次进入搜索失败")
        let restored = (reopened.value as? String) ?? ""
        XCTAssertTrue(restored.contains("viewport-1"), "再次进入未恢复关键词：\(restored)")
        XCTAssertTrue(result.waitForExistence(timeout: 60), "再次进入应自动恢复结果")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Continue opens the saved position directly instead of a detail page.
        element("tide.continue.comic.callback_probe/viewport-1").tap()
        let resumedPage = app.images.matching(NSPredicate(format: "label CONTAINS '页'")).firstMatch
        XCTAssertTrue(resumedPage.waitForExistence(timeout: 40), "继续入口没有回到已读页")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // The applied page, favourite and progress survive a relaunch.
        app.terminate()
        app.launch()
        XCTAssertTrue(element("tide.favorite.comic.callback_probe/viewport-1").waitForExistence(timeout: 40),
                      "重启后应保留应用界面与收藏")
    }
}
