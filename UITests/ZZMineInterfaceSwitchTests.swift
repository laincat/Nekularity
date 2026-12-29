#if DEBUG && targetEnvironment(simulator)
import XCTest

/// The interface directory is disposable. The real profile picker is opened
/// only to check the selected library, never to create or select another one.
final class ZZMineInterfaceSwitchTests: XCTestCase {
    @MainActor private func launch(largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func tab(_ app: XCUIApplication, _ name: String) {
        let control = sectionControl(app, name)
        let dock = app.buttons["tide.home.dock.navigation"]
        let shortcuts = ["我的": "tide.home.dock.activity", "设置": "tide.home.dock.settings", "书架": "tide.home.dock.library"]
        if !control.isHittable, dock.isHittable, let shortcut = shortcuts[name] {
            if dock.value as? String != "已展开" { dock.tap() }
            let target = app.buttons[shortcut]
            XCTAssertTrue(target.waitForExistence(timeout: 10) && target.isHittable)
            target.tap()
        } else {
            XCTAssertTrue(control.waitForExistence(timeout: 20) && control.isHittable)
            control.tap()
        }
    }

    @MainActor private func visible(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 {
            if element.exists, app.frame.intersects(element.frame), element.isHittable { return }
            app.swipeUp(velocity: .slow)
        }
        XCTFail("Expected a reachable control in the current viewport")
    }

    @MainActor private func selectedLibrary(_ app: XCUIApplication) throws -> String {
        tab(app, "设置")
        let row = app.buttons["settings.profiles"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        visible(row, in: app)
        XCTAssertTrue(row.label.contains("切换资料库"))
        row.tap()
        let sheet = app.navigationBars["环境"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["profile.create"].waitForExistence(timeout: 10))
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'profile.'"))
            .allElementsBoundByIndex.filter { $0.isSelected }
        XCTAssertEqual(selected.count, 1)
        let active = try XCTUnwrap(selected.first)
        let name = String(active.identifier.dropFirst("profile.".count))
        XCTAssertFalse(name.isEmpty)
        let done = sheet.buttons["完成"]
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(row.label.contains(name) || row.value as? String == name)
        return name
    }

    @MainActor private func openFromMine(_ app: XCUIApplication, library: String, largeText: Bool = false) {
        tab(app, "我的")
        XCTAssertTrue(app.navigationBars["足迹"].waitForExistence(timeout: 15))
        let name = app.staticTexts[library]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let link = app.buttons["mine.switchInterface"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        visible(link, in: app)
        XCTAssertEqual(link.label, "切换界面")
        XCTAssertGreaterThanOrEqual(link.frame.height, 44)
        XCTAssertGreaterThanOrEqual(link.frame.width, 44)
        XCTAssertTrue(app.frame.contains(link.frame))
        XCTAssertFalse(name.frame.intersects(link.frame))
        if largeText {
            XCTAssertGreaterThanOrEqual(link.frame.minY, name.frame.maxY)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "Mine interface action at accessibility text size"
            shot.lifetime = .keepAlways
            add(shot)
        }
        link.tap()
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["interface.applyOfficial"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["profile.create"].exists)
    }

    @MainActor private func expectHome(_ name: String, in app: XCUIApplication) {
        let current = app.descendants(matching: .any).matching(identifier: "interface.current")
            .matching(NSPredicate(format: "label CONTAINS %@ OR value == %@", name, name)).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 10))
    }

    @MainActor private func backToMine(_ app: XCUIApplication, library: String) {
        let bar = app.navigationBars["界面主题与编排"]
        let back = bar.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10) && back.isHittable)
        back.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["足迹"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[library].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["mine.switchInterface"].isHittable)
    }

    @MainActor func testMineOpensStudioAndApplyingOrRestoringKeepsTheSelectedLibrary() throws {
        let app = launch()
        defer { app.terminate() }
        let library = try selectedLibrary(app)
        openFromMine(app, library: library)
        expectHome("原首页", in: app)
        backToMine(app, library: library)
        tab(app, "发现")
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["interface.openStudio"].exists)

        openFromMine(app, library: library)
        app.buttons["interface.applyOfficial"].tap()
        expectHome("汐页", in: app)
        backToMine(app, library: library)
        tab(app, "发现")
        let layout = app.buttons["tide.home.layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 15))
        layout.tap()
        let editor = app.descendants(matching: .any).matching(identifier: "interface.openStudio").firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10) && editor.isHittable)
        editor.tap()
        let studio = app.navigationBars["界面主题与编排"]
        XCTAssertTrue(studio.waitForExistence(timeout: 15))
        studio.buttons["关闭"].tap()
        XCTAssertTrue(layout.waitForExistence(timeout: 15) && layout.isHittable)
        XCTAssertFalse(app.buttons["discover.edit"].exists)
        XCTAssertEqual(try selectedLibrary(app), library)

        openFromMine(app, library: library)
        expectHome("汐页", in: app)
        app.buttons["interface.restoreLegacy"].tap()
        expectHome("原首页", in: app)
        backToMine(app, library: library)
        tab(app, "发现")
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["interface.openStudio"].exists)
        XCTAssertEqual(try selectedLibrary(app), library)
        let settingsStudio = app.descendants(matching: .any).matching(identifier: "settings.interface").firstMatch
        visible(settingsStudio, in: app)
        settingsStudio.tap()
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 15))
        expectHome("原首页", in: app)
    }

    @MainActor func testMineSwitchIsReachableAtAccessibilitySizeAndBackDoesNotApply() throws {
        let app = launch(largeText: true)
        defer { app.terminate() }
        let library = try selectedLibrary(app)
        openFromMine(app, library: library, largeText: true)
        expectHome("原首页", in: app)
        backToMine(app, library: library)
        tab(app, "发现")
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["interface.openStudio"].exists)
    }
}
#endif
