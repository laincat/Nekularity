import XCTest

/// Native navigation can put Back in a side toolbar rather than in the
/// current navigation bar. Never tap an unrelated app-wide button.
func returnToTideSettings(_ app: XCUIApplication) {
    let settings = app.navigationBars["设置"]
    let studio = app.navigationBars["界面主题与编排"]
    let permissions = app.navigationBars["权限与记录"]
    if settings.exists && !studio.exists && !permissions.exists { return }
    let source = studio.exists ? studio : permissions
    guard source.waitForExistence(timeout: 5) else {
        XCTFail("未定位到设置、界面工坊或权限页的导航栏")
        return
    }
    let back = app.buttons.matching(NSPredicate(format: "identifier == %@", "BackButton"))
        .allElementsBoundByIndex.filter { tideNavigationButtonIsVisible($0, in: app) }
    let candidates = back.isEmpty
        ? source.buttons.allElementsBoundByIndex.filter { tideNavigationButtonIsVisible($0, in: app) }
        : back
    guard candidates.count == 1, let button = candidates.first else {
        XCTFail("应只有一个可点的设置返回键（\(source.identifier)；找到 \(candidates.count) 个）")
        return
    }
    button.tap()
    XCTAssertTrue(source.waitForNonExistence(timeout: 10), "必须退出原设置子页")
    XCTAssertTrue(settings.waitForExistence(timeout: 10), "必须返回设置根页")
}

/// A long form can collapse its navigation controls. Reveal the original
/// Close button on the current sheet; never replace it with Cancel.
func closeTideStudioSheet(_ title: String, in app: XCUIApplication) {
    let bar = app.navigationBars[title]
    guard bar.waitForExistence(timeout: 10) else {
        XCTFail("找不到待关闭的「\(title)」")
        return
    }
    let close = bar.buttons.matching(NSPredicate(format: "label == %@", "关闭"))
    for attempt in 0...8 {
        let buttons = close.allElementsBoundByIndex.filter { tideNavigationButtonIsVisible($0, in: app) }
        if buttons.count == 1, let button = buttons.first {
            button.tap()
            XCTAssertTrue(bar.waitForNonExistence(timeout: 10), "必须真正关闭「\(title)」")
            return
        }
        guard buttons.isEmpty, attempt < 8, bar.exists else { break }
        // Pull down in the outer form gutter, away from the nested source editor.
        let window = app.frame
        let x = bar.frame.minX + 14 - window.minX
        let y = max(bar.frame.maxY - window.minY + 45, window.height * 0.17)
        let bottom = window.height * 0.74
        guard x > 0, x < window.width, y >= 0, y < bottom else { break }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: x, dy: y)).press(
            forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: bottom)),
            withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    XCTFail("滚回顶部后仍无唯一可点的「\(title)」关闭按钮")
}

private func tideNavigationButtonIsVisible(_ button: XCUIElement, in app: XCUIApplication) -> Bool {
    guard button.exists, button.isHittable else { return false }
    let frame = button.frame
    return !frame.isEmpty && app.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
}
