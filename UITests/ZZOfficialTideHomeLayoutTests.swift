import XCTest

/// Uses the existing callback source and normal detail-screen favorite action.
/// The shared seed is unchanged and no website is contacted.
final class ZZOfficialTideHomeLayoutTests: XCTestCase {
    @MainActor func testMagazineAndFilmLocatePastFirstWindowAndKeepPosition() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let replay = ProcessInfo.processInfo.environment["NK_TIDE_DEEP_REPLAY"].flatMap { name -> String? in
            guard name.hasPrefix("tide-"), name.hasSuffix(".json"),
                  UUID(uuidString: String(name.dropFirst(5).dropLast(5))) != nil else { return nil }
            return name
        }
        app.launchEnvironment["NK_SHELF_FILE"] = replay ?? "tide-\(UUID().uuidString).json"
        app.launchArguments += ["-searchScope", "current", "-searchSource", "callback_probe"]
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_SEARCH_HISTORY_FILE"] = "privacy-\(UUID().uuidString.lowercased()).json"
        app.launch()
        defer { app.terminate() }

        let settings = sectionControl(app, "设置")
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        makeHittable(element("settings.interface", in: app), in: app).tap()
        makeHittable(element("interface.applyOfficial", in: app), in: app).tap()
        sectionControl(app, "发现").tap()
        let search = element("tide.search.entry", in: app)
        XCTAssertTrue(search.waitForExistence(timeout: 30))
        if replay == nil {
            populateShelf(in: app, search: search)
        } else {
            search.tap()
            let count = element("tide.home.search.count", in: app)
            XCTAssertTrue(count.wait(for: \.label, toEqual: "资料库匹配 27 项", timeout: 15))
            search.tap()
        }

        choose("tide.home.kind.comic", menu: "tide.home.filter.type", in: app)
        choose("tide.home.source.comic:callback_probe", menu: "tide.home.filter.source", in: app)
        locate(24, in: app)
        let more = element("tide.home.poster.more", in: app)
        XCTAssertTrue(more.waitForExistence(timeout: 10) && more.isHittable)
        let poster = element("tide.home.poster", in: app)
        let twentyFourth = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "第 24 项"), object: poster)
        XCTAssertEqual(XCTWaiter.wait(for: [twentyFourth], timeout: 10), .completed)
        poster.swipeLeft(velocity: .slow)
        let twentyFifth = NSPredicate(format: "value CONTAINS %@", "第 25 项")
        let approached = XCTNSPredicateExpectation(predicate: twentyFifth, object: poster)
        XCTAssertEqual(XCTWaiter.wait(for: [approached], timeout: 10), .completed)
        locate(27, in: app)
        poster.swipeLeft(velocity: .slow)
        let first = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "第 1 项"), object: poster)
        XCTAssertEqual(XCTWaiter.wait(for: [first], timeout: 10), .completed)
        poster.swipeRight(velocity: .slow)
        let last = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "第 27 项"), object: poster)
        XCTAssertEqual(XCTWaiter.wait(for: [last], timeout: 10), .completed)

        choose("tide.home.layout.06", in: app)
        locate(25, in: app)
        assertCardCanOpen(25, in: app)
        try attach("interaction-06-magazine-after-search", card: 25, in: app)

        choose("tide.home.layout.07", in: app)
        locate(27, in: app)
        assertCardCanOpen(27, in: app)
        locate(25, in: app)
        assertCardCanOpen(25, in: app)
        try attach("interaction-07-film-short-tail-reel", card: 25, in: app)

        choose("tide.home.layout.06", in: app)
        assertCardCanOpen(25, in: app)
        choose("tide.home.kind.novel", menu: "tide.home.filter.type", in: app)
        XCTAssertTrue(app.staticTexts["没有符合条件的作品"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("tide.home.empty.library", in: app).isHittable)
        choose("tide.home.kind.comic", menu: "tide.home.filter.type", in: app)
        assertCardCanOpen(25, in: app)

        choose("tide.home.layout.07", in: app)
        assertCardCanOpen(25, in: app)

        choose("tide.home.layout.02", in: app)
        let left = element("tide.home.deck.comic.callback_probe/viewport-27", in: app)
        let right = element("tide.home.deck.comic.callback_probe/viewport-02", in: app)
        try selectNeighbor(left, side: -1, in: app)
        let firstDeck = element("tide.home.deck.comic.callback_probe/viewport-01", in: app)
        try selectNeighbor(firstDeck, side: 1, in: app)
        try selectNeighbor(right, side: 1, in: app)
        right.tap()
        XCTAssertTrue(element("detail.localFavorite", in: app).waitForExistence(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        try waitForCenter(right)
    }

    @MainActor private func populateShelf(in app: XCUIApplication, search: XCUIElement) {
        search.tap()
        makeHittable(element("tide.home.search.sources", in: app), in: app).tap()
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 25))
        for number in 1...27 {
            let suffix = String(format: "%02d", number)
            let clear = element("search.clear", in: app)
            if clear.exists && clear.isHittable { clear.tap() }
            field.tap()
            field.typeText("viewport-\(suffix)\n")
            let result = element("search.hit.callback_probe/viewport-\(suffix)", in: app)
            XCTAssertTrue(result.waitForExistence(timeout: 30), "Missing seeded source work \(suffix)")
            result.tap()
            makeHittable(element("detail.localFavorite", in: app), in: app).tap()
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(field.waitForExistence(timeout: 15))
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func choose(_ identifier: String, menu: String = "tide.home.layout", in app: XCUIApplication) {
        let picker = element(menu, in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 10) && picker.isHittable)
        picker.tap()
        let titles = ["02": "02 立体叠片", "06": "06 杂志特刊", "07": "07 横向胶片", "comic": "漫画", "novel": "小说",
                      "comic:callback_probe": "Callback Probe"]
        let key = identifier.split(separator: ".").last.map(String.init) ?? identifier
        do { try tapTideMenuItem(identifier, label: titles[key] ?? identifier, in: app) }
        catch { XCTFail(error.localizedDescription) }
    }

    @MainActor private func locate(_ number: Int, in app: XCUIApplication) {
        element("tide.search.entry", in: app).tap()
        let field = app.textFields["tide.home.search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        if field.value as? String == "Viewport" { field.typeText("\n") }
        else { field.typeText("Viewport\n") }
        let first = element("tide.home.search.result.comic.callback_probe/viewport-01", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let list = app.scrollViews.containing(NSPredicate(format: "identifier == %@", first.identifier)).firstMatch
        let suffix = String(format: "%02d", number)
        let result = element("tide.home.search.result.comic.callback_probe/viewport-\(suffix)", in: app)
        let more = element("tide.home.search.more", in: app)
        for _ in 0..<28 where !result.isHittable {
            if more.exists, more.isHittable { more.tap() }
            else if list.exists, list.isHittable { list.swipeUp(velocity: .slow) }
            else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.77))
                    .press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.48)))
            }
        }
        XCTAssertTrue(result.isHittable, "Missing local search result \(suffix)")
        result.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    }

    @MainActor private func selectNeighbor(_ card: XCUIElement, side: Int, in app: XCUIApplication) throws {
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertEqual(card.value as? String, "邻片")
        // The neighboring card's AX frame includes its overlapped part. Use
        // the exposed strip between the central cover and the screen edge.
        let x = side < 0 ? 0.14 : 0.86
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.38)).tap()
        try waitForCenter(card)
    }

    @MainActor private func waitForCenter(_ card: XCUIElement) throws {
        let expected = NSPredicate(format: "value == %@", "居中")
        let centered = XCTNSPredicateExpectation(predicate: expected, object: card)
        if XCTWaiter.wait(for: [centered], timeout: 10) != .completed {
            throw BehaviorFailure("Deck neighbor did not become the selected center card: \(card.identifier)")
        }
    }

    @MainActor private func assertCardCanOpen(_ number: Int, in app: XCUIApplication) {
        let suffix = String(format: "%02d", number)
        let card = element("tide.home.work.comic.callback_probe/viewport-\(suffix)", in: app)
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 12),
                      "The target card \(suffix) must be visible without another scroll")
        let deadline = Date().addingTimeInterval(4)
        var visible = false
        repeat {
            let frame = card.frame
            let intersection = app.frame.intersection(frame)
            visible = intersection.width >= frame.width * 0.75 && intersection.height >= min(44, frame.height)
            if !visible { Thread.sleep(forTimeInterval: 0.15) }
        } while !visible && Date() < deadline
        XCTAssertTrue(visible, "\(suffix) must settle inside the viewport, rather than remain a partially visible edge card")
        card.tap()
        XCTAssertTrue(element("detail.localFavorite", in: app).waitForExistence(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    @MainActor private func makeHittable(_ target: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        for _ in 0..<10 where !target.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(target.isHittable)
        return target
    }

    @MainActor private func attach(_ name: String, card number: Int, in app: XCUIApplication) throws {
        let suffix = String(format: "%02d", number)
        let card = element("tide.home.work.comic.callback_probe/viewport-\(suffix)", in: app)
        let image = try tideHomeSettledScreenshot(in: app, anchor: card, name: name)
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
