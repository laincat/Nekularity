#if DEBUG && targetEnvironment(simulator)
import XCTest

final class ZZSourceFixtureCheckTests: XCTestCase {
    @MainActor func testOnlyKnownScriptsAndOwnedLoopbackInstallationsAreAccepted() {
        let app = XCUIApplication()
        app.launchEnvironment["NK_SOURCE_FIXTURE"] = "self-test"
        app.launch()
        defer { app.terminate() }
        let check = app.staticTexts["fixtureCheck"]
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        XCTAssertEqual(check.label, "matched")
    }
}
#endif
