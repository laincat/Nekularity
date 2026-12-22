import Foundation
import XCTest

/// The standard-protocol screen shown streaming, through the real entry and a
/// real loopback HTTP server.
///
/// The fixture is `UITests/Fixtures/standard-ai/serve.py`, started before this
/// class (a UI test target cannot launch a process on the host; CI starts it in
/// the interface-test step). It must listen on 127.0.0.1:18796. Without it the
/// cases skip and say so: an absent server is not a broken screen. What the app
/// sent is read back over HTTP (`GET /requests`), not from a host file.
///
/// What each case proves:
/// - `testStreamedAnswer`: text appears while the answer is still being
///   written (the 「正在写…」 row), the finished answer is labelled 「流式」 and
///   reads as the four pieces the fixture sent, and the app sent `stream: true`
///   exactly once.
/// - `testStreamCutoff`: a stream that stops without the protocol's completion
///   marker is reported as an error, and the half answer is not kept as a
///   finished one.
///
/// Use a disposable profile with an unconfigured OpenAI Chat form. Sources
/// and provider plugins may already be installed. Never replace existing data.
final class ZZStandardAIStreamTests: XCTestCase {
    private let port: UInt16 = 18796
    private var app: XCUIApplication!
    private var root: String { "http://127.0.0.1:\(port)/v1" }
    private enum FixtureState { case untouched, endpoint, model, saved }
    private var fixture = FixtureState.untouched

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Fixture

    private func fixtureEvents() throws -> [[String: Any]] {
        guard let url = URL(string: "http://127.0.0.1:\(port)/events"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw BehaviorFailure("fixture events unavailable")
        }
        return list
    }

    // The loopback fixture rejects an incorrect credential before streaming.
    // A masked field's value cannot prove that the intended credential arrived.
    private func checkStream(since offset: Int, terminal: String) throws {
        let events = try fixtureEvents().dropFirst(offset)
        let requests = events.filter { $0["event"] as? String == "request" }
        guard requests.count == 1, let request = requests.first, let id = request["id"] as? Int,
              request["endpoint"] as? String == "chat/completions", request["authorized"] as? Bool == true,
              request["cookie_present"] as? Bool == false else { throw BehaviorFailure("fixture request unverified") }
        let completed = events.contains { $0["event"] as? String == terminal && $0["id"] as? Int == id }
        XCTAssertTrue(completed, "missing terminal event for this fixture request")
    }

    private func requireFixture() throws {
        guard let url = URL(string: "http://127.0.0.1:\(port)/events"), (try? Data(contentsOf: url)) != nil else {
            throw XCTSkip("Runtime prerequisite [host service]: standard-AI fixture is not listening on 127.0.0.1:\(port); see UITests/Fixtures/standard-ai/README.md")
        }
    }

    /// The request bodies the fixture accepted, oldest first.
    private func requestBodies() -> [[String: Any]] {
        guard let url = URL(string: "http://127.0.0.1:\(port)/requests"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: - Reaching the screen

    private func one(_ query: XCUIElementQuery, _ stage: String, timeout: TimeInterval = 10) throws -> XCUIElement {
        guard query.firstMatch.waitForExistence(timeout: timeout), query.count == 1, app.alerts.count == 0 else {
            throw BehaviorFailure(stage)
        }
        return query.element
    }

    // Wait for a stable frame across observations, including sheet transitions.
    private func settle(_ control: XCUIElement, _ stage: String, actionable: Bool) throws {
        let deadline = Date().addingTimeInterval(5)
        var previous = CGRect.null
        repeat {
            guard app.alerts.count == 0 else { throw BehaviorFailure(stage) }
            if control.exists, !actionable || (control.isEnabled && control.isHittable) {
                let frame = control.frame
                if !frame.isEmpty, frame == previous { return }
                previous = frame
            } else { previous = .null }
        } while Date() < deadline
        throw BehaviorFailure(stage)
    }

    private func tap(_ control: XCUIElement, _ stage: String) throws {
        try settle(control, stage, actionable: true)
        control.tap()
    }

    // The AI row follows Services and precedes the calendar settings. When
    // SwiftUI hasn't materialized it, only visible neighbours give a direction.
    private func settingsDirection() -> Bool? {
        let above = ["settings.profiles", "settings.reading", "settings.playbackRate", "settings.sources",
                     "settings.backup", "settings.services"]
        let below = ["settings.tmdbKey", "settings.reminders", "settings.reminders.sync", "settings.appearance",
                     "settings.importTheme", "settings.themeFromLink", "settings.interface", "settings.diagnostics"]
        let anchors = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@", (above + below) as NSArray))
        var before = false, after = false
        for anchor in anchors.allElementsBoundByIndex where anchor.isHittable {
            if above.contains(anchor.identifier) { before = true }
            if below.contains(anchor.identifier) { after = true }
        }
        return before == after ? nil : after
    }

    // A nil fallback denotes the Settings list. Wait for a stable direction
    // before moving, then recheck the target after each short drag.
    private func reveal(_ query: XCUIElementQuery, _ stage: String, towardTop: Bool? = nil) throws -> XCUIElement {
        let deadline = Date().addingTimeInterval(15)
        var previous: Bool?
        var moves = 0
        repeat {
            guard app.alerts.count == 0, query.count <= 1 else { throw BehaviorFailure(stage) }
            var direction = towardTop
            let screen = app.frame
            if query.count == 1, !query.element.frame.isEmpty {
                let target = query.element
                if target.isHittable, target.frame.intersects(screen) { return target }
                direction = target.frame.midY < screen.midY
            } else if towardTop == nil {
                direction = settingsDirection()
            }
            guard let up = direction, previous == up else { previous = direction; continue }
            guard moves < 8 else { break }
            let bottom: CGFloat = app.keyboards.count == 0 ? 0.66 : 0.53
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.30 : bottom))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? bottom : 0.30))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
            previous = nil
            moves += 1
        } while Date() < deadline
        throw BehaviorFailure(stage)
    }

    private func openStandardScreen() throws {
        let tab = sectionControl(app, "设置")
        guard tab.waitForExistence(timeout: 30) else { throw BehaviorFailure("settings section missing") }
        if !tab.isSelected { try tap(tab, "settings tab unavailable") }
        let settings = app.navigationBars["设置"]
        guard settings.waitForExistence(timeout: 10) else { throw BehaviorFailure("settings did not open") }
        try settle(settings, "settings page did not settle", actionable: false)
        let ai = try reveal(app.buttons.matching(identifier: "settings.ai"), "settings AI row unavailable")
        guard settings.exists, !app.navigationBars["AI 供应商"].exists else { throw BehaviorFailure("unexpected settings route") }
        try tap(ai, "settings AI row did not settle")
        guard app.navigationBars["AI 供应商"].waitForExistence(timeout: 20) else { throw BehaviorFailure("provider sheet missing") }

        // A NavigationLink can expose the same title on its cell, button and
        // nested text. All matching nodes must belong to one row.
        let label = "标准接口(OpenAI / Anthropic)"
        let matches = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
        guard matches.firstMatch.waitForExistence(timeout: 10) else { throw BehaviorFailure("standard row missing") }
        let direct = app.cells.matching(NSPredicate(format: "label == %@", label))
        let parents = app.cells.containing(NSPredicate(format: "label == %@", label))
        let a = direct.count, b = parents.count
        guard a <= 1, b <= 1, a + b > 0 else { throw BehaviorFailure("ambiguous standard row") }
        let row = a == 1 ? direct.element : parents.element
        let buttons = row.buttons.matching(NSPredicate(format: "label == %@", label))
        let texts = row.staticTexts.matching(NSPredicate(format: "label == %@", label))
        let actions = buttons.count, captions = texts.count
        guard actions <= 1, captions <= 1, row.buttons.count == actions,
              matches.count == a + actions + captions else { throw BehaviorFailure("unverified standard row") }
        if actions == 1, captions == 1 {
            guard buttons.element.staticTexts.matching(NSPredicate(format: "label == %@", label)).count == 1 else {
                throw BehaviorFailure("ambiguous standard action")
            }
        }
        try tap(actions == 1 ? buttons.element : (a == 1 ? row : texts.element), "standard row unavailable")
        guard app.navigationBars["标准接口"].waitForExistence(timeout: 20) else { throw BehaviorFailure("standard form missing") }
    }

    private var saveButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == '保存密钥'")) }
    private var clearButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == '清除密钥'")) }
    private var resetButtons: XCUIElementQuery { app.buttons.matching(identifier: "standardAI.resetEndpoint") }
    private var catalogButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == '读取模型目录'")) }

    private func empty(_ field: XCUIElement) -> Bool {
        guard field.exists else { return false }
        let raw = field.value
        guard let value = raw as? String else { return raw == nil }
        return value.isEmpty || value == field.placeholderValue
    }

    private func chatPicker(in container: XCUIElement) -> XCUIElementQuery {
        container.buttons.matching(NSPredicate(format:
            "label == 'OpenAI Chat' OR value == 'OpenAI Chat' OR label IN {'接口、OpenAI Chat','接口, OpenAI Chat','接口，OpenAI Chat'}"))
    }

    private func checkFields(_ state: FixtureState) throws {
        _ = try one(chatPicker(in: app), "unexpected standard protocol")
        let address = try one(app.textFields.matching(identifier: "standardAI.baseURL"), "endpoint unavailable")
        let model = try one(app.textFields.matching(identifier: "standardAI.model"), "model unavailable")
        let reset = try one(resetButtons, "reset unavailable")
        let addressMatches = state == .untouched ? empty(address) : address.value as? String == root
        let modelMatches = (state == .untouched || state == .endpoint) ? empty(model) : model.value as? String == "fixture-model"
        guard reset.isEnabled == (state != .untouched), addressMatches, modelMatches else {
            throw BehaviorFailure("unexpected standard configuration")
        }
    }

    // A failed key load can also disable Save. Inspect the error area by
    // the prompt before writing anything, without reading credentials.
    private func checkUnconfiguredKey() throws {
        let errors = app.staticTexts.matching(NSPredicate(format: "label IN %@", [
            "这个账号存的密钥不是文本", "钥匙串拒绝读取密钥", "请先修复当前环境的标准接口配置。",
            "当前环境的标准接口配置无法读取，原文件已保留。请检查后重新配置。"
        ] as NSArray))
        let save = try one(saveButtons, "save state unavailable")
        guard !save.isEnabled, clearButtons.count == 0 else { throw BehaviorFailure("existing credential state") }
        _ = try reveal(app.textFields.matching(identifier: "说点什么"), "credential status unavailable", towardTop: false)
        let catalog = try one(catalogButtons, "catalog state unavailable")
        guard errors.count == 0, clearButtons.count == 0, !catalog.isEnabled else {
            throw BehaviorFailure("credential status unverified")
        }
        _ = try reveal(app.textFields.matching(identifier: "standardAI.baseURL"), "endpoint unavailable", towardTop: true)
    }

    // The underlying settings screen can expose another SecureField. Scope
    // the query to the verified standard form before counting exact matches.
    private func storeFixtureKey() throws {
        let tables = app.tables.containing(.button, identifier: "standardAI.resetEndpoint")
            .containing(.textField, identifier: "standardAI.model")
        let grids = app.collectionViews.containing(.button, identifier: "standardAI.resetEndpoint")
            .containing(.textField, identifier: "standardAI.model")
        let t = tables.count, g = grids.count
        guard fixture == .model, app.navigationBars["标准接口"].exists, app.alerts.count == 0,
              t + g == 1 else { throw BehaviorFailure("standard-key-form-unverified") }
        let form = t == 1 ? tables.element : grids.element
        guard chatPicker(in: form).count == 1 else { throw BehaviorFailure("standard-key-protocol-unverified") }
        let keys = form.secureTextFields.matching(NSPredicate(format:
            "label == 'OpenAI API 密钥' OR placeholderValue == 'OpenAI API 密钥'"))
        let saves = form.buttons.matching(NSPredicate(format: "label == '保存密钥'"))
        // The key follows the reset control. Only scroll this form while
        // that anchor is visible. A duplicate is never resolved by scrolling.
        for _ in 0..<2 {
            let count = keys.count
            guard count <= 1 else { throw BehaviorFailure("standard-key-ambiguous") }
            if count == 1, keys.element.isHittable { break }
            guard app.alerts.count == 0, form.buttons["standardAI.resetEndpoint"].isHittable else { break }
            form.swipeUp(velocity: .slow)
        }
        guard tables.count == t, grids.count == g, app.navigationBars["标准接口"].exists,
              app.alerts.count == 0 else { throw BehaviorFailure("standard-key-form-unverified") }
        let count = keys.count
        guard count > 0 else { throw BehaviorFailure("standard-key-missing") }
        guard count == 1 else { throw BehaviorFailure("standard-key-ambiguous") }
        let key = keys.element
        guard key.identifier != "settings.tmdbKey" else { throw BehaviorFailure("standard-key-form-unverified") }
        let save = try one(saves, "standard-key-save-unverified")
        try settle(key, "standard-key-not-hittable", actionable: true)
        guard keys.count == 1, saves.count == 1, !save.isEnabled, clearButtons.count == 0 else {
            throw BehaviorFailure("standard-key-state-changed")
        }
        key.tap()
        key.typeText("fixture-key")
        guard saves.count == 1, save.isEnabled, clearButtons.count == 0 else {
            throw BehaviorFailure("fixture key input not accepted")
        }
        let visibleSave = try reveal(saves, "save unavailable after input", towardTop: false)
        try tap(visibleSave, "save unavailable after input")
        _ = try one(clearButtons, "fixture key was not stored")
        fixture = .saved
    }

    private func configure() throws {
        try checkFields(.untouched)
        try checkUnconfiguredKey()
        let address = app.textFields["standardAI.baseURL"]
        try tap(address, "endpoint not ready")
        address.typeText(root)
        guard address.value as? String == root else { throw BehaviorFailure("fixture endpoint not accepted") }
        fixture = .endpoint
        let model = app.textFields["standardAI.model"]
        try tap(model, "model not ready")
        model.typeText("fixture-model")
        guard model.value as? String == "fixture-model" else { throw BehaviorFailure("fixture model not accepted") }
        fixture = .model
        try storeFixtureKey()
    }

    private func ask(_ text: String) {
        let prompt = app.textFields["说点什么"].firstMatch
        for _ in 0..<8 where !prompt.isHittable { app.swipeUp() }
        XCTAssertTrue(prompt.waitForExistence(timeout: 10), "no prompt field")
        prompt.tap()
        prompt.typeText(text)
        let send = app.buttons["发送"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5), "no 发送 button")
        send.tap()
    }

    /// A matching endpoint alone never authorizes deleting a stored key.
    private func restore() {
        guard fixture != .untouched else { return }
        app.terminate()
        app.launch()
        do {
            try openStandardScreen()
            try checkFields(fixture)
            if fixture == .saved {
                let clear = try reveal(clearButtons, "stored fixture key missing after relaunch", towardTop: false)
                let save = try one(saveButtons, "stored key state unavailable")
                let catalog = try one(catalogButtons, "stored catalog state unavailable")
                guard save.isEnabled, catalog.isEnabled else { throw BehaviorFailure("stored key state inconsistent") }
                try tap(clear, "fixture clear not ready")
                guard clear.waitForNonExistence(timeout: 10) else { throw BehaviorFailure("fixture clear failed") }
            }
            try checkUnconfiguredKey()
            let reset = try reveal(resetButtons, "reset unavailable", towardTop: true)
            try checkFields(fixture)
            try tap(reset, "reset not ready")
            try checkFields(.untouched)
            fixture = .untouched
        } catch let failure as BehaviorFailure {
            XCTFail(failure.errorDescription ?? "fixture cleanup failed")
        } catch { XCTFail("fixture cleanup failed") }
    }

    private func staticText(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    // MARK: - Cases

    func testStreamedAnswer() throws {
        try requireFixture()
        let before = requestBodies().count
        app = XCUIApplication()
        app.launch()
        defer { restore(); app.terminate() }
        try openStandardScreen()
        try configure()
        let start = try fixtureEvents().count
        ask("说一段")

        // Mid-answer: the fixture sends a piece every 1.2 s, so the writing row
        // and the first pieces are on screen before the last one arrives.
        let writing = app.staticTexts["standardAI.streaming"].firstMatch
        XCTAssertTrue(writing.waitForExistence(timeout: 15), "no text appeared while the answer was being written")
        XCTAssertTrue(staticText(containing: "正在写").exists, "no 「正在写…」 row while streaming")
        capture("01-stream-halfway")

        // Finished: one answer, labelled as streamed, with every piece in order.
        let label = app.staticTexts["流式"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 20), "the finished answer is not labelled 流式")
        XCTAssertFalse(app.staticTexts["整包返回"].exists, "a streamed answer was labelled 整包返回")
        XCTAssertTrue(staticText(containing: "流式第一段 第二段🐾").exists, "the finished text is not the four pieces in order")
        XCTAssertFalse(writing.exists, "the writing row stayed after the answer finished")
        capture("02-stream-finished")

        let bodies = Array(requestBodies().dropFirst(before))
        XCTAssertEqual(bodies.count, 1, "the fixture saw \(bodies.count) requests for one question")
        XCTAssertTrue(bodies.first?["stream"] as? Bool == true, "the app did not ask for a stream")
        XCTAssertTrue(bodies.first?["model"] as? String == "fixture-model", "unexpected fixture model")
        try checkStream(since: start, terminal: "stream_complete")
    }

    func testStreamCutoff() throws {
        try requireFixture()
        app = XCUIApplication()
        app.launch()
        defer { restore(); app.terminate() }
        try openStandardScreen()
        try configure()
        let start = try fixtureEvents().count
        // The fixture cuts a stream when the prompt says 断流, so both cases use
        // one root and the address field is never rewritten mid-run.
        ask("断流：说一段")

        let failure = staticText(containing: "AI stream ended before completion")
        XCTAssertTrue(failure.waitForExistence(timeout: 20), "a stream cut short was not reported")
        capture("03-stream-cutoff")
        XCTAssertFalse(app.staticTexts["流式"].exists, "a cut-short stream was labelled 流式, as if complete")
        XCTAssertFalse(app.staticTexts["standardAI.streaming"].exists, "the writing row stayed after the failure")
        XCTAssertFalse(staticText(containing: "第一段").exists, "the half answer was kept as if it were finished")
        try checkStream(since: start, terminal: "stream_cut")
    }
}
