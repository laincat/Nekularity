import XCTest

/// Runs on an isolated empty or repository-seeded simulator. Uses the production
/// applied home and consumes a real one-time declaration without submitting searches.
final class ZZTideDiagnosticBannerTests: XCTestCase {
    @MainActor func testConsumedPermissionLeavesSearchLibraryAndEditorReachable() throws {
        let app = XCUIApplication()
        defer { app.terminate() }
        try applyPage(in: app)
        let banner = element(app, "interface.degraded")
        let search = app.buttons["顶部检索"]
        let library = app.buttons["下方书架"]
        let editor = app.buttons["interface.openStudio"]
        try checkSeparate(banner, from: [search, library, editor])

        try tapCenter(banner, in: app)
        assertSearchAbsent(in: app, reason: "点提示不能穿透并打开搜索")
        XCTAssertFalse(element(app, "library.searchAll").exists)
        XCTAssertFalse(app.navigationBars["界面主题与编排"].exists)
        XCTAssertTrue(banner.exists)

        try tapCenter(search, in: app)
        let navigation = try assertSearchDestination(in: app)
        try returnFromSearch(navigation, in: app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        assertSearchAbsent(in: app, reason: "返回后必须关闭搜索并恢复已应用首页")
        try checkSeparate(banner, from: [search, library, editor])

        try tapCenter(library, in: app)
        let librarySearch = element(app, "library.searchAll")
        XCTAssertTrue(librarySearch.waitForExistence(timeout: 15), "书架即使为空也应显示资源库搜索入口")
        XCTAssertTrue(windowContainsCenter(of: librarySearch, in: app))
        try selectSection("发现", in: app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        try tapCenter(editor, in: app)
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "interface.current").waitForExistence(timeout: 15))
    }

    @MainActor func testLongDiagnosticScrollsSeparatelyAtAccessibilitySize() throws {
        let app = XCUIApplication()
        defer { app.terminate() }
        try applyPage(in: app, longMessage: true)
        let banner = element(app, "interface.degraded")
        let search = app.buttons["顶部检索"]
        let editor = app.buttons["interface.openStudio"]
        try checkSeparate(banner, from: [search, editor])

        let scroll = app.scrollViews["interface.degraded"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 10), "长诊断应有独立的滚动区")
        XCTAssertEqual(scroll.label, banner.label, "滚动区本身应提供完整诊断，而非另找子文本")
        XCTAssertTrue(scroll.label.contains(String(repeating: "显示本机阅读记录和作品位置。", count: 10)),
                      "滚动区的无障碍说明不能截断用途")
        let searchFrame = search.frame
        scroll.swipeUp(velocity: .slow)
        assertSearchAbsent(in: app, reason: "滚动提示不应激活画布")
        XCTAssertEqual(search.frame, searchFrame, "滚动提示不应推动画布")
        try tapCenter(search, in: app)
        _ = try assertSearchDestination(in: app)
    }

    @MainActor private func applyPage(in app: XCUIApplication, longMessage: Bool = false) throws {
        continueAfterFailure = false
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        if longMessage {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        }
        let purpose = longMessage ? String(repeating: "显示本机阅读记录和作品位置。", count: 10) : "显示本机阅读记录"
        let seed = """
        {
          "schemaVersion": 3, "id": "user.banner", "name": "权限横幅回归",
          "main": {
            "root": "home",
            "interfaces": [{ "id": "home", "name": "首页", "nodes": [
              { "id": "search", "kind": "actionButton", "title": "顶部检索", "action": { "kind": "openSearch" } },
              { "id": "library", "kind": "actionButton", "title": "下方书架", "action": { "kind": "openLibrary" } }
            ] }],
            "capabilities": [{ "id": "banner", "kind": "data", "purpose": "\(purpose)" }],
            "scripts": [], "manifests": []
          },
          "look": {}, "network": []
        }
        """
        app.launchEnvironment["NK_INTERFACE_SEED_TEXT"] = Data(seed.utf8).base64EncodedString()
        app.launch()

        try selectSection("设置", in: app)
        try revealAndTap("settings.interface", in: app)
        XCTAssertTrue(element(app, "interface.current").waitForExistence(timeout: 15))
        try revealAndTap("interface.apply.user.banner", in: app)
        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        try revealAndTap("capability.allowOnce.banner", in: app)
        XCTAssertTrue(app.navigationBars["权限确认"].waitForNonExistence(timeout: 15))
        try selectSection("发现", in: app)
    }

    @MainActor private func emptySearchText(in app: XCUIApplication) -> XCUIElement {
        // ContentUnavailableView may expose the title and description in one AX label.
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "没有可用的漫画源")).firstMatch
    }

    @MainActor private func assertSearchDestination(in app: XCUIApplication) throws -> XCUIElement {
        let bars = app.navigationBars.matching(identifier: "搜索")
        let navigation = bars.firstMatch
        XCTAssertTrue(navigation.waitForExistence(timeout: 15), "搜索按钮应真正打开标题为「搜索」的目的页")
        XCTAssertEqual(bars.count, 1, "只能有一个搜索导航标题")
        XCTAssertTrue(windowContainsCenter(of: navigation, in: app))
        let marker = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label CONTAINS %@", "search.field", "没有可用的漫画源"))
        XCTAssertTrue(marker.firstMatch.waitForExistence(timeout: 15), "搜索页必须呈现明确的有源或空源状态")
        let fields = app.textFields.matching(identifier: "search.field")
        let empty = emptySearchText(in: app)
        if fields.firstMatch.exists {
            XCTAssertEqual(fields.count, 1, "已播种的搜索页只能有一个搜索字段")
            XCTAssertTrue(windowContainsCenter(of: fields.firstMatch, in: app))
            XCTAssertFalse(empty.exists, "有源和空源结果应互斥")
            try assertCallbackProbe(in: app, navigation: navigation)
            print("TIDE_BANNER_SEARCH=seeded:Callback Probe")
            return navigation
        }

        let viewport = app.scrollViews.firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 15), "空源结果应在搜索内容的滚动区内")
        for _ in 0..<6 {
            if empty.exists && windowContainsCenter(of: empty, in: app) { break }
            // Start in the search content, not over the side toolbar or tab bar.
            let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.74))
            let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.38))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(empty.exists, "空白模拟器应展示没有漫画源的专属空态")
        XCTAssertTrue(windowContainsCenter(of: empty, in: app), "空态必须滚动到可见位置")
        XCTAssertFalse(element(app, "search.field").exists, "空源漫画搜索不得显示字段")
        print("TIDE_BANNER_SEARCH=empty:no-comic-source")
        return navigation
    }

    @MainActor private func assertCallbackProbe(in app: XCUIApplication, navigation: XCUIElement) throws {
        let pickers = app.buttons.matching(identifier: "search.source")
        let picker = pickers.firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "有源结果必须显示漫画源选择器")
        XCTAssertEqual(pickers.count, 1)
        XCTAssertTrue(picker.isHittable && windowContainsCenter(of: picker, in: app))
        let fixture = "Callback Probe"
        let selection = picker.value as? String
        if selection == fixture || picker.label.contains(fixture) { return }

        // Inspect the menu without changing the remembered source or querying it.
        let pickerLabel = picker.label
        try tapCenter(picker, in: app)
        let rows = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", fixture, "search.source"))
        let row = rows.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "选择器菜单必须包含预置的 Callback Probe")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(row.isHittable && windowContainsCenter(of: row, in: app))
        let title = navigation.staticTexts["搜索"]
        let dismiss = CGPoint(x: title.frame.midX, y: title.frame.midY)
        XCTAssertFalse(row.frame.contains(dismiss), "不能通过点击源选项关闭菜单")
        try tapCenter(title, in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        XCTAssertTrue(picker.exists)
        XCTAssertEqual(picker.value as? String, selection)
        XCTAssertEqual(picker.label, pickerLabel)
        XCTAssertTrue(navigation.exists)
    }

    @MainActor private func assertSearchAbsent(in app: XCUIApplication, reason: String) {
        XCTAssertFalse(app.navigationBars["搜索"].exists, reason)
        XCTAssertFalse(emptySearchText(in: app).exists, reason)
        XCTAssertFalse(element(app, "search.field").exists, reason)
    }

    @MainActor private func returnFromSearch(_ navigation: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(navigation.exists)
        XCTAssertEqual(app.navigationBars.matching(identifier: "搜索").count, 1)
        // The system may put BackButton in a side toolbar, outside this bar.
        let matches = app.buttons.matching(NSPredicate(format: "identifier == %@", "BackButton"))
            .allElementsBoundByIndex.filter { $0.isHittable && windowContainsCenter(of: $0, in: app) }
        if !matches.isEmpty {
            XCTAssertEqual(matches.count, 1, "当前窗口只应有一个可点的 BackButton")
            try tapCenter(XCTUnwrap(matches.first), in: app)
        } else {
            let controls = navigation.buttons.allElementsBoundByIndex.filter {
                $0.identifier != "search.source" && !$0.label.hasPrefix("漫画源") &&
                    $0.isHittable && windowContainsCenter(of: $0, in: app)
            }
            XCTAssertEqual(controls.count, 1, "搜索导航栏应有唯一可点的非 Picker 返回按钮")
            try tapCenter(XCTUnwrap(controls.first), in: app)
        }
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 10))
        XCTAssertTrue(emptySearchText(in: app).waitForNonExistence(timeout: 10))
        XCTAssertTrue(element(app, "search.field").waitForNonExistence(timeout: 10))
    }

    @MainActor private func windowContainsCenter(of element: XCUIElement, in app: XCUIApplication) -> Bool {
        let frame = element.frame
        return !frame.isEmpty && app.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func revealAndTap(_ id: String, in app: XCUIApplication) throws {
        let target = element(app, id)
        var hasLocatedRow = false
        var hadFrame = false
        var direction: CGFloat = 1 // swipe up to reveal later rows
        for _ in 0..<20 {
            let window = app.frame
            let interior = window.insetBy(dx: 8, dy: 8)
            let chrome = preparationChrome(in: app, window: window)
            let frame = target.exists ? target.frame : .null
            let hasFrame = !frame.isNull && !frame.isEmpty
            let center = CGPoint(x: frame.midX, y: frame.midY)
            if hasFrame {
                hasLocatedRow = true
                direction = center.y < window.midY ? -1 : 1
            } else if hadFrame {
                direction = -direction // reverse once when the row slips out of view
            }
            hadFrame = hasFrame

            // A partially exposed row can be AX-hittable while the floating tab bar owns its center.
            if hasFrame, interior.contains(center), !chrome.contains(where: { $0.contains(center) }), target.isHittable {
                Thread.sleep(forTimeInterval: 0.15)
                let settled = target.exists ? target.frame : .null
                let point = CGPoint(x: settled.midX, y: settled.midY)
                if !settled.isNull, !settled.isEmpty, app.frame == window, interior.contains(point),
                   abs(point.x - center.x) <= 2, abs(point.y - center.y) <= 2, target.isHittable,
                   !preparationChrome(in: app, window: window).contains(where: { $0.contains(point) }) {
                    app.coordinate(withNormalizedOffset: .zero)
                        .withOffset(CGVector(dx: point.x - window.minX, dy: point.y - window.minY)).tap()
                    return
                }
                continue
            }

            // A List need not expose its own AX container. Pick a content drag whose entire
            // path misses the exposed bars and rail, with a shorter adjustment near a known row.
            let distances: [CGFloat] = hasLocatedRow ? [0.065] : [0.19, 0.065]
            let lanes: [CGFloat] = [0.5, 0.62, 0.38, 0.74, 0.26]
            var dragged = false
            for distance in distances where !dragged {
                for lane in lanes {
                    let path = CGRect(x: window.minX + lane * window.width - 1,
                                      y: window.midY - distance * window.height,
                                      width: 2, height: 2 * distance * window.height)
                    guard interior.contains(path), !chrome.contains(where: { $0.intersects(path) }) else { continue }
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: lane, dy: 0.5 + direction * distance))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: lane, dy: 0.5 - direction * distance))
                    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                    dragged = true
                    break
                }
            }
            guard dragged else { throw BehaviorFailure("No content drag to reveal \(id), window=\(window), chrome=\(chrome)") }
        }
        let detail = target.exists ? "frame=\(target.frame) hittable=\(target.isHittable)" : "not in accessibility tree"
        let window = app.frame
        throw BehaviorFailure("Could not reveal \(id): \(detail), window=\(window), chrome=\(preparationChrome(in: app, window: window))")
    }

    @MainActor private func preparationChrome(in app: XCUIApplication, window: CGRect) -> [CGRect] {
        func chromeFrame(_ element: XCUIElement) -> CGRect? {
            let frame = element.frame.intersection(window)
            // Ignore broad AX wrappers covering the main content, not a bar's visible bounds.
            let content = window.insetBy(dx: window.width / 4, dy: window.height / 4)
            return frame.isEmpty || frame.isNull || frame.contains(content) ? nil : frame
        }

        let bars = app.statusBars.allElementsBoundByIndex + app.navigationBars.allElementsBoundByIndex +
            app.toolbars.allElementsBoundByIndex
        var frames = bars.compactMap(chromeFrame)
        for bar in app.tabBars.allElementsBoundByIndex {
            var visible = bar.isHittable ? (chromeFrame(bar) ?? .null) : .null
            for item in bar.buttons.allElementsBoundByIndex where item.isHittable {
                if let frame = chromeFrame(item) { visible = visible.union(frame) }
            }
            if !visible.isNull { frames.append(visible) }
        }
        let rail = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tide.tab.")).allElementsBoundByIndex
        let railBounds = rail.filter { $0.isHittable }.compactMap(chromeFrame).reduce(CGRect.null) { $0.union($1) }
        if !railBounds.isNull { frames.append(railBounds) }
        // A little clearance also keeps the tap off translucent bar edges.
        return frames.map { $0.insetBy(dx: -8, dy: -8) }
    }

    @MainActor private func selectSection(_ title: String, in app: XCUIApplication) throws {
        try tapCenter(sectionControl(app, title), in: app)
    }

    @MainActor private func checkSeparate(_ banner: XCUIElement, from controls: [XCUIElement]) throws {
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "应用消耗单次许可后仍应保留诊断")
        XCTAssertTrue(banner.label.contains("user.banner"), "诊断元素本身应带有文本标识")
        XCTAssertTrue(banner.label.contains("main.capabilities.banner"), "诊断元素本身应带有能力字段")
        XCTAssertFalse(banner.frame.isEmpty)
        for control in controls {
            XCTAssertTrue(control.waitForExistence(timeout: 10))
            XCTAssertFalse(control.frame.isEmpty)
            XCTAssertFalse(banner.frame.intersects(control.frame), "诊断不得覆盖 \(control.label)")
        }
    }

    /// Use the actual coordinate rather than AX activation: the old button
    /// could report hittable with its center under the diagnostic overlay.
    @MainActor private func tapCenter(_ element: XCUIElement, in app: XCUIApplication) throws {
        guard element.waitForExistence(timeout: 15) else { throw BehaviorFailure("Missing tap target") }
        let frame = element.frame
        let window = app.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard !frame.isEmpty, window.contains(point) else {
            throw BehaviorFailure("Tap target \(element.identifier) not in window: frame=\(frame), window=\(window)")
        }
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - window.minX, dy: point.y - window.minY)).tap()
    }
}
