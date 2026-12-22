#if DEBUG && targetEnvironment(simulator)
import XCTest

/// The fixture only supplies isolated records, competing changes, a failing
/// writer and readback. All selection commands go through TideCollection.
final class ZZTideCollectionIsolationTests: XCTestCase {
    private let targets = ["comic.probe/x", "novel.probe/x", "video.probe/x"]
    private let baseline = "A=original B=1 N=2 V=2 writes=0/0/0 failed=0"
    private let partial = "本次已移除 2 部，仍有 1 部未保存。 小说测试写入失败"

    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NK_COLLECTION_ISOLATION"] = "1"
        app.launch()
        addTeardownBlock { () async throws -> Void in try await Self.cleanup() }
        report("ready", in: app)
        return app
    }

    @MainActor private static func cleanup() throws {
        let app = XCUIApplication()
        defer { app.terminate() }
        let button = app.buttons["collection.fixture.cleanup"]
        guard button.waitForExistence(timeout: 5), button.isHittable else {
            throw BehaviorFailure("Collection fixture cleanup unavailable")
        }
        button.tap()
        let done = app.staticTexts.matching(identifier: "collection.fixture.report")
            .matching(NSPredicate(format: "label == 'cleaned'")).element
        guard done.waitForExistence(timeout: 5) else { throw BehaviorFailure("Temporary collection not cleaned") }
    }

    @MainActor private func report(_ text: String, in app: XCUIApplication) {
        let label = app.staticTexts.matching(identifier: "collection.fixture.report")
            .matching(NSPredicate(format: "label == %@", text)).element
        XCTAssertTrue(label.waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor private func control(_ action: String, _ result: String, in app: XCUIApplication) {
        let button = app.buttons["collection.fixture." + action]
        XCTAssertTrue(button.exists && button.isEnabled && button.isHittable)
        button.tap()
        report(result, in: app)
    }

    @MainActor private func inspect(_ number: Int, _ state: String, in app: XCUIApplication) {
        // A new read number prevents an unchanged label from satisfying a
        // second check without opening the files again.
        control("inspect", "\(number) \(state)", in: app)
    }

    @MainActor private func reveal(_ item: XCUIElement, in app: XCUIApplication, top: Bool = false) {
        let viewport = app.scrollViews.firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        for attempt in 0...8 {
            if item.exists, item.isHittable,
               viewport.frame.contains(CGPoint(x: item.frame.midX, y: item.frame.midY)) { return }
            guard attempt < 8 else { break }
            let down = item.exists ? item.frame.midY < viewport.frame.midY : top
            let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: down ? 0.25 : 0.70))
            let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: down ? 0.70 : 0.25))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTFail("Collection control did not enter the viewport. \(app.debugDescription)")
    }

    @MainActor private func tap(_ id: String, in app: XCUIApplication) {
        let button = app.buttons[id]
        reveal(button, in: app, top: true)
        XCTAssertTrue(button.isEnabled)
        button.tap()
    }

    @MainActor private func message(_ text: String, in app: XCUIApplication) {
        let label = app.staticTexts.matching(NSPredicate(format: "label == %@", text)).element
        XCTAssertTrue(label.waitForExistence(timeout: 10), "Missing receipt: \(text)")
        reveal(label, in: app, top: true)
    }

    @MainActor private func selectThree(_ app: XCUIApplication) {
        tap("tide.select", in: app)
        let remove = app.buttons["tide.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertFalse(remove.isEnabled)
        for id in targets {
            let pick = app.buttons["tide.pick." + id]
            reveal(pick, in: app)
            XCTAssertFalse(pick.isSelected)
            pick.tap()
            XCTAssertTrue(pick.isSelected)
        }
        reveal(remove, in: app, top: true)
        XCTAssertEqual(remove.label, "移除所选 (3)")
    }

    @MainActor private func work(_ id: String, title: String, in app: XCUIApplication) {
        let item = app.buttons["tide.work." + id]
        reveal(item, in: app)
        XCTAssertTrue(item.label.contains(title), item.label)
    }

    @MainActor func testReaddedIdenticalWorksRejectStaleSelectionAndRetry() {
        let app = launch()
        inspect(1, baseline, in: app)
        selectThree(app)
        control("readd", "readded", in: app)
        let replaced = "A=original B=1 N=2 V=2 writes=4/2/2 failed=0"
        inspect(2, replaced, in: app)
        for id in targets {
            let pick = app.buttons["tide.pick." + id]
            reveal(pick, in: app)
            XCTAssertTrue(pick.isSelected)
        }
        tap("tide.remove", in: app)
        let issue = "本次已移除 0 部，仍有 3 部未保存。 源返回错误:收藏已更新或环境已切换，请刷新后重试。、"
            + "源返回错误:小说书架已更新或环境已切换，请刷新后重试。、源返回错误:待看列表或环境已变更，请刷新后重试。"
        message(issue, in: app)
        XCTAssertFalse(app.buttons["tide.undo"].exists)
        inspect(3, replaced, in: app)
        tap("tide.retryRemoval", in: app)
        message(issue, in: app)
        XCTAssertTrue(app.buttons["tide.retryRemoval"].exists)
        XCTAssertFalse(app.buttons["tide.undo"].exists)
        inspect(4, replaced, in: app)
        work(targets[0], title: "Comic", in: app)
        work(targets[1], title: "Novel", in: app)
        work(targets[2], title: "Film", in: app)

        // Positive control: acquiring a fresh selection must remove these very
        // same records, then put both folder copies back in their old slots.
        selectThree(app)
        tap("tide.remove", in: app)
        message("已移除 3 部，涉及 2 个收藏夹", in: app)
        XCTAssertFalse(app.staticTexts[issue].exists)
        XCTAssertFalse(app.buttons["tide.retryRemoval"].exists)
        inspect(5, "A=absent B=0 N=1 V=1 writes=5/3/3 failed=0", in: app)
        tap("tide.undo", in: app)
        XCTAssertTrue(app.buttons["tide.undo"].waitForNonExistence(timeout: 5))
        inspect(6, "A=original B=1 N=2 V=2 writes=6/4/4 failed=0", in: app)
    }

    @MainActor private func retryOnlyNovel(_ app: XCUIApplication) {
        inspect(1, baseline, in: app)
        selectThree(app)
        control("block", "blocked", in: app)
        tap("tide.remove", in: app)
        message("已移除 2 部，涉及 2 个收藏夹", in: app)
        message(partial, in: app)
        XCTAssertTrue(app.buttons["tide.undo"].exists)
        inspect(2, "A=absent B=0 N=2 V=1 writes=1/0/1 failed=1", in: app)
        work(targets[1], title: "Novel", in: app)
        // Replaying the successful comic removal would now conflict with the
        // newly added comic. The original second folder remains empty for undo.
        control("new", "new comic", in: app)
        control("allow", "allowed", in: app)
        inspect(3, "A=revised B=0 N=2 V=1 writes=2/0/1 failed=1", in: app)
        tap("tide.retryRemoval", in: app)
        message("已移除 3 部，涉及 2 个收藏夹", in: app)
        XCTAssertFalse(app.buttons["tide.retryRemoval"].exists)
        XCTAssertFalse(app.staticTexts[partial].exists)
        inspect(4, "A=revised B=0 N=1 V=1 writes=2/1/1 failed=1", in: app)
        work(targets[0], title: "Revised comic", in: app)
    }

    @MainActor func testRetryOnlyFailedNovelThenUndoCountsExistingWorkOnce() {
        let app = launch()
        retryOnlyNovel(app)
        tap("tide.undo", in: app)
        message("实际新增 2 部，已存在 1 部，未保存 0 部。", in: app)
        XCTAssertFalse(app.buttons["tide.undo"].exists)
        XCTAssertFalse(app.buttons["tide.retryRemoval"].exists)
        inspect(5, "A=revised B=1 N=2 V=2 writes=3/2/2 failed=1", in: app)
        work(targets[0], title: "Revised comic", in: app)
        work(targets[1], title: "Novel", in: app)
        work(targets[2], title: "Film", in: app)
    }

    @MainActor func testUndoRetainsOnlyFailedNovelReceiptAndDoesNotReplayOtherWrites() {
        let app = launch()
        retryOnlyNovel(app)
        control("block", "blocked", in: app)
        tap("tide.undo", in: app)
        let issue = "实际新增 1 部，已存在 1 部，未保存 1 部。小说测试写入失败"
        message(issue, in: app)
        message("已移除 1 部", in: app)
        XCTAssertFalse(app.buttons["tide.retryRemoval"].exists)
        inspect(5, "A=revised B=1 N=1 V=2 writes=3/1/2 failed=2", in: app)
        control("allow", "allowed", in: app)
        tap("tide.undo", in: app)
        XCTAssertTrue(app.buttons["tide.undo"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[issue].exists)
        inspect(6, "A=revised B=1 N=2 V=2 writes=3/2/2 failed=2", in: app)
        work(targets[1], title: "Novel", in: app)
    }
}
#endif
