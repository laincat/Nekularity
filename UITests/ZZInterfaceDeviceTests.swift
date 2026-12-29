import XCTest

/// Device and system paths that are easy to forget: the system file pickers
/// must open and cancel cleanly, and Reduce Motion must not disable editing.
final class ZZInterfaceDeviceTests: XCTestCase {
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

    private func openStudio() {
        let settings = sectionControl(app, "设置")
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        let entry = element("settings.interface")
        for _ in 0..<12 where !(entry.exists && entry.isHittable) { app.swipeUp() }
        XCTAssertTrue(entry.exists)
        entry.tap()
    }

    func testReducedMotionStillAllowsDraftEditing() throws {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        #if DEBUG && targetEnvironment(simulator)
        app.launchEnvironment["NK_TIDE_WINDOW_DIAGNOSTIC"] = "1"
        #endif
        app.launch()
        openStudio()
        #if DEBUG && targetEnvironment(simulator)
        let before = try NekularityUITests.accessibilityState(app)
        #endif
        let copy = element("interface.copyOfficial")
        for _ in 0..<12 where !(copy.exists && copy.isHittable) { app.swipeUp() }
        XCTAssertTrue(copy.exists)
        copy.tap()
        XCTAssertTrue(element("interface.visual").waitForExistence(timeout: 20))
        element("interface.visual.add").tap()
        XCTAssertTrue(app.buttons["文本"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["文本"].firstMatch.tap()
        XCTAssertTrue(element("interface.diff").exists)
        element("interface.cancel").tap()
        XCTAssertTrue(element("interface.current").waitForExistence(timeout: 20))
        #if DEBUG && targetEnvironment(simulator)
        let after = try NekularityUITests.accessibilityState(app)
        guard before.motion == after.motion, before.size == after.size, before.category == after.category else {
            throw BehaviorFailure("App accessibility changed during draft editing")
        }
        // The ordinary suite can run with either setting. Count only an
        // observed on/on pair as Reduce Motion coverage.
        let result = "NK_DRAFT_EDIT dynamicType=\(after.size) reduceMotionBefore=\(before.motion) reduceMotionAfter=\(after.motion)"
            + " systemMotionBefore=\(before.system) systemMotionAfter=\(after.system)"
            + " reducedMotionCovered=\(before.motion == "on" && after.motion == "on")"
        print(result)
        let report = XCTAttachment(string: result)
        report.name = "draft-edit-accessibility"
        report.lifetime = .keepAlways
        add(report)
        #endif
    }

    func testFlipDragBelowThresholdCancels() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        openStudio()
        let apply = element("interface.applyOfficial")
        for _ in 0..<12 where !(apply.exists && apply.isHittable) { app.swipeUp() }
        XCTAssertTrue(apply.exists)
        apply.tap()
        let discover = sectionControl(app, "发现")
        XCTAssertTrue(discover.waitForExistence(timeout: 30))
        discover.tap()
        element("tide.search.entry").tap()
        element("tide.home.search.sources").tap()
        let field = element("search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 25))
        field.tap()
        field.typeText("viewport-1")
        app.typeText("\n")
        let result = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Viewport'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60))
        result.tap()
        let chapter = element("detail.chapter.0")
        for _ in 0..<12 where !(chapter.exists && chapter.isHittable) { app.swipeUp() }
        XCTAssertTrue(chapter.exists)
        chapter.tap()
        XCTAssertTrue(app.images["第 1 页"].waitForExistence(timeout: 40))
        app.swipeUp()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let title = element("tide.home.poster")
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        let before = title.label
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.45))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertEqual(title.label, before, "未过阈值的横拖应取消")
    }

    func testLandscapeEditorKeepsDraftControls() throws {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        openStudio()
        let original = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = original }
        XCUIDevice.shared.orientation = .landscapeLeft
        let copy = element("interface.copyOfficial")
        for _ in 0..<12 where !(copy.exists && copy.isHittable) { app.swipeUp() }
        XCTAssertTrue(copy.exists)
        copy.tap()
        XCTAssertTrue(element("interface.visual").waitForExistence(timeout: 20))
        XCTAssertTrue(element("interface.diff").exists)
        element("interface.cancel").tap()
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 20))
    }

    func testFilePickersOpenAndCancel() throws {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        openStudio()

        let importButton = element("interface.import")
        for _ in 0..<12 where !(importButton.exists && importButton.isHittable) { app.swipeUp() }
        XCTAssertTrue(importButton.exists, "工坊缺少导入入口")
        importButton.tap()
        let cancelImport = app.buttons["取消"].firstMatch
        XCTAssertTrue(cancelImport.waitForExistence(timeout: 20), "导入文件选择器没有打开")
        cancelImport.tap()
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 20))

        let export = app.buttons["导出"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 20))
        export.tap()
        let cancelExport = app.buttons["取消"].firstMatch
        XCTAssertTrue(cancelExport.waitForExistence(timeout: 20), "导出文件选择器没有打开")
        cancelExport.tap()
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 20))
    }
}
