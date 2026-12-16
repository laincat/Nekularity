import XCTest

struct BehaviorFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// The legacy title is still the navigation bar title and the drag comparison baseline uses it as a tab.
@MainActor func sectionControl(_ app: XCUIApplication, _ title: String) -> XCUIElement {
    let label = ["发现": "精选", "我的": "足迹", "资源库": "书架"][title] ?? title
    let rail = app.buttons["tide.tab." + label].firstMatch
    if rail.exists { return rail }
    let tab = app.tabBars.buttons[label].firstMatch
    if tab.exists { return tab }
    let older = app.tabBars.buttons[title].firstMatch
    if older.exists { return older }
    return app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "tide.tab." + label, label)).firstMatch
}
