#if DEBUG && targetEnvironment(simulator)
import XCTest

final class ZZTideWidgetIsolationTests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NK_WIDGET_ISOLATION"] = "1"
        app.launch()
        addTeardownBlock { () async throws -> Void in try await Self.cleanup() }
        expect("initial count=1 shelf=60 watching=60 reloads=1", in: app)
        return app
    }

    @MainActor private func expect(_ result: String, in app: XCUIApplication) {
        let status = app.staticTexts.matching(identifier: "widget.fixture.result")
            .matching(NSPredicate(format: "label == %@", result)).element
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor private func perform(_ operation: String, expecting result: String, in app: XCUIApplication) {
        let button = app.buttons["widget.fixture." + operation]
        XCTAssertTrue(button.waitForExistence(timeout: 5) && button.isHittable && button.isEnabled)
        button.tap()
        expect(result, in: app)
    }

    @MainActor private static func cleanup() throws {
        let app = XCUIApplication()
        defer { app.terminate() }
        let button = app.buttons["widget.fixture.cleanup"]
        guard button.waitForExistence(timeout: 5), button.isHittable, button.isEnabled else {
            throw BehaviorFailure("Widget fixture cleanup unavailable")
        }
        button.tap()
        let done = app.staticTexts.matching(identifier: "widget.fixture.result")
            .matching(NSPredicate(format: "label == 'cleaned'")).element
        guard done.waitForExistence(timeout: 5) else { throw BehaviorFailure("Widget fixture cleanup failed") }
    }

    @MainActor func testInvalidWatchlistPreservesLastPublicationUntilRepairAndExplicitEmpty() {
        let app = launch()
        for invalid in ["schema", "broken", "unreadable"] {
            perform(invalid, expecting: "\(invalid) count=1 shelf=60 watching=60 reloads=1", in: app)
        }
        perform("repair", expecting: "repair count=2 shelf=30 watching=60 reloads=2", in: app)
        // An empty list changes membership, not the independent resume history.
        perform("empty", expecting: "empty count=0 shelf=0 watching=60 reloads=3", in: app)
    }

    @MainActor func testEqualPayloadSwitchRotatesGrantAndRejectsBothLateDeliveries() {
        let app = launch()
        perform("switch", expecting: "switch equal payload, late A ignored, B count=2 shelf=30 reloads=5", in: app)
    }

    @MainActor func testFailedSwitchRepublishesOriginalAndStillAcceptsChanges() {
        let app = launch()
        perform("rollback", expecting: "rollback restored count=2 shelf=30 reloads=4", in: app)
    }
}
#endif
