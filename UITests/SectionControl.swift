import XCTest

/// Poll the rendered chrome, including its hide/show transition. A hidden rail
/// may leave the tree entirely while a native tab bar remains non-hittable.
func waitForSectionChrome(_ app: XCUIApplication, _ title: String, visible: Bool,
                          timeout: TimeInterval = 12) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        let control = sectionControl(app, title)
        if visible, control.exists, control.isHittable { return true }
        if !visible, !control.exists || !control.isHittable { return true }
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < deadline
    return false
}

/// Library tiles below the shelf enter the accessibility tree only as the grid scrolls.
/// Keep querying the action's identifier, even when the initial snapshot has no tile.
func libraryAction(_ app: XCUIApplication, _ id: String, returningUp: Bool = false) throws -> XCUIElement {
    let viewport = app.scrollViews.firstMatch
    guard viewport.waitForExistence(timeout: 20) else { throw BehaviorFailure("Missing library scroll view") }
    let actions = [
        app.buttons.matching(NSPredicate(format: "identifier == %@", id)).firstMatch,
        app.cells.matching(NSPredicate(format: "identifier == %@", id)).firstMatch,
    ]
    var towardTop = returningUp
    for attempt in 0...16 {
        let visible = viewport.frame.intersection(app.frame)
        for action in actions where action.exists {
            let frame = action.frame
            if frame.intersects(visible), action.isEnabled, action.isHittable { return action }
            // An already materialized tile can be above the viewport after undo.
            if !frame.isEmpty { towardTop = frame.midY < visible.midY }
        }
        if attempt == 16 { break }
        // Move less than a viewport so a short row cannot disappear between checks.
        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardTop ? 0.27 : 0.72))
        let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardTop ? 0.72 : 0.27))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    throw BehaviorFailure("No enabled, hittable library action \(id) after scrolling.\n\(viewport.debugDescription)")
}

/// Accept native bottom or side tabs, the wide rail, and the pre-Tide drag baseline.
func sectionControl(_ app: XCUIApplication, _ title: String) -> XCUIElement {
    let label = ["发现": "精选", "我的": "足迹", "资源库": "书架"][title] ?? title
    let rail = app.buttons["tide.tab." + label].firstMatch
    if rail.exists { return rail }
    let tab = app.tabBars.buttons[label].firstMatch
    if tab.exists { return tab }
    let older = app.tabBars.buttons[title].firstMatch
    if older.exists { return older }
    return app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@ OR label == %@", "tide.tab." + label, label, title)).firstMatch
}
