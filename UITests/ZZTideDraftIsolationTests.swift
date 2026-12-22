#if DEBUG && targetEnvironment(simulator)
import Foundation
import XCTest

/// Seed one saved text on the first launch only. All draft, permission,
/// application and restore operations go through the actual Studio controls.
final class ZZTideDraftIsolationTests: XCTestCase {
    private struct Document: Decodable {
        struct Main: Decodable {
            struct Page: Decodable {
                struct Node: Decodable {
                    let id: String
                    let kind: String
                    let text: String?
                }
                let id: String
                let nodes: [Node]
            }
            let root: String
            let interfaces: [Page]
        }
        let id: String
        let name: String
        let main: Main
    }

    private struct Draft {
        let id: String
        let name: String
        let marker: String
        let source: String
    }

    @MainActor private func launch(id: String, name: String, heading: String, requiresDecision: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let capabilities = requiresDecision
            ? #"[{"id":"draftData","kind":"data","purpose":"验证乙的本地展示"}]"# : "[]"
        let seed = """
        {"schemaVersion":3,"id":"\(id)","name":"\(name)","main":{
          "root":"home","interfaces":[{"id":"home","name":"首页","nodes":[
            {"id":"headline","kind":"header","title":"\(heading)"}
          ]}],"capabilities":\(capabilities),"scripts":[],"manifests":[]},"look":{},"network":[]}
        """
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_INTERFACE_SEED_TEXT"] = Data(seed.utf8).base64EncodedString()
        app.launch()
        return app
    }

    @MainActor private func restart(_ app: XCUIApplication) {
        let directory = app.launchEnvironment["NK_INTERFACE_DIR"]
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "NK_INTERFACE_SEED_TEXT")
        XCTAssertNil(app.launchEnvironment["NK_INTERFACE_SEED_TEXT"])
        XCTAssertNotNil(directory)
        XCTAssertEqual(app.launchEnvironment["NK_INTERFACE_DIR"], directory)
        app.launch()
    }

    @MainActor private func reveal(_ control: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) {
        // Drag the outer editor margin. A drag in the middle of the long
        // canonical TextEditor can scroll its contents instead of the form.
        for _ in 0..<16 {
            if control.exists, control.frame.intersects(app.frame), control.isHittable { return }
            let editor = app.navigationBars["编辑界面文本"]
            if editor.exists {
                let bar = editor.frame
                let x = bar.minX + 10 - app.frame.minX
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let upper = bar.maxY + 36 - app.frame.minY
                let lower = app.frame.height * 0.73
                let start = origin.withOffset(CGVector(dx: x, dy: towardTop ? upper : lower))
                let end = origin.withOffset(CGVector(dx: x, dy: towardTop ? lower : upper))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            } else if towardTop { app.swipeDown(velocity: .slow) }
            else { app.swipeUp(velocity: .slow) }
        }
        XCTFail("Required Studio control was not tappable after scrolling")
    }

    @MainActor private func tap(_ id: String, in app: XCUIApplication, towardTop: Bool = false) {
        let button = app.buttons[id]
        reveal(button, in: app, towardTop: towardTop)
        XCTAssertTrue(button.isEnabled)
        button.tap()
    }

    @MainActor private func studio(_ app: XCUIApplication) {
        let settings = sectionControl(app, "设置")
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        let entry = app.descendants(matching: .any).matching(identifier: "settings.interface").firstMatch
        reveal(entry, in: app)
        entry.tap()
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 15))
    }

    @MainActor private func current(_ app: XCUIApplication, _ name: String) {
        let row = app.descendants(matching: .any).matching(identifier: "interface.current")
            .matching(NSPredicate(format: "label CONTAINS %@ OR value == %@", name, name)).firstMatch
        reveal(row, in: app, towardTop: true)
        XCTAssertTrue(row.label.contains(name) || row.value as? String == name)
    }

    @MainActor private func message(_ app: XCUIApplication, id: String, contains text: String) {
        let value = app.staticTexts.matching(identifier: id).matching(NSPredicate(format: "label CONTAINS %@", text)).element
        reveal(value, in: app, towardTop: true)
        XCTAssertTrue(value.label.contains(text))
    }

    @MainActor private func editorSource(_ app: XCUIApplication) throws -> String {
        let field = app.textViews["interface.source"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        let source = try XCTUnwrap(field.value as? String)
        XCTAssertFalse(source.isEmpty)
        XCTAssertFalse(app.staticTexts["interface.sourceError"].exists)
        return source
    }

    @MainActor private func closeEditor(_ app: XCUIApplication) {
        let bar = app.navigationBars["编辑界面文本"]
        let close = bar.buttons["关闭"]
        XCTAssertTrue(close.waitForExistence(timeout: 10) && close.isHittable)
        close.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 10))
    }

    @MainActor private func editAndSave(_ app: XCUIApplication) throws -> Draft {
        XCTAssertTrue(app.navigationBars["编辑界面文本"].waitForExistence(timeout: 15))
        let original = try JSONDecoder().decode(Document.self, from: Data(editorSource(app).utf8))
        let originalPage = try XCTUnwrap(original.main.interfaces.first { $0.id == original.main.root })
        // A unique title and a new visual node distinguish an edited draft
        // from both its original and any other document with the same ID.
        let name = String(Int.random(in: 100_000_000...499_999_999))
        let marker = String(Int.random(in: 500_000_000...999_999_999))
        let field = app.textFields["interface.name"]
        reveal(field, in: app)
        try TideStudioTestInput(field, in: app).replace(original.name, with: name) { data in
            let document = try JSONDecoder().decode(Document.self, from: data)
            return document.id == original.id ? document.name : nil
        }
        XCTAssertEqual(field.value as? String, name)
        tap("interface.visual.add", in: app)
        let textNode = app.buttons["文本"].firstMatch
        XCTAssertTrue(textNode.waitForExistence(timeout: 10) && textNode.isHittable)
        textNode.tap()
        let body = app.textFields.matching(NSPredicate(format: "placeholderValue == '文本' OR label == '文本'")).element
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        reveal(body, in: app)
        let inserted = try JSONDecoder().decode(Document.self, from: Data(editorSource(app).utf8))
        let root = try XCTUnwrap(inserted.main.interfaces.first { $0.id == originalPage.id })
        let node = try XCTUnwrap(root.nodes.last)
        XCTAssertEqual(node.kind, "text")
        XCTAssertFalse(originalPage.nodes.contains { $0.id == node.id })
        try TideStudioTestInput(body, in: app).replace("文本", with: marker) { data in
            let document = try JSONDecoder().decode(Document.self, from: data)
            guard document.id == original.id, document.name == name else { return nil }
            let page = document.main.interfaces.first { $0.id == originalPage.id }
            return page?.nodes.first { $0.id == node.id }?.text
        }
        let source = try editorSource(app)
        let updated = try JSONDecoder().decode(Document.self, from: Data(source.utf8))
        let page = try XCTUnwrap(updated.main.interfaces.first { $0.id == updated.main.root })
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.name, name)
        XCTAssertEqual(page.nodes.count, originalPage.nodes.count + 1)
        let added = try XCTUnwrap(page.nodes.last)
        XCTAssertEqual(added.id, node.id)
        XCTAssertEqual(added.kind, "text")
        XCTAssertEqual(added.text, marker)
        XCTAssertFalse(originalPage.nodes.contains { $0.id == added.id })
        tap("interface.saveDraft", in: app)
        message(app, id: "interface.message", contains: "已存为草稿，正在使用的界面未改变")
        closeEditor(app)
        current(app, "原首页")
        return Draft(id: updated.id, name: name, marker: marker, source: source)
    }

    @MainActor private func resume(_ draft: Draft, in app: XCUIApplication) throws {
        tap("interface.continueDraft", in: app)
        XCTAssertTrue(app.navigationBars["编辑界面文本"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.textFields["interface.name"].value as? String, draft.name)
        let actual = try editorSource(app)
        XCTAssertEqual(actual, draft.source, "The editor must restore the complete canonical draft")
    }

    @MainActor private func rendered(_ app: XCUIApplication, heading: String) {
        XCTAssertTrue(app.buttons["interface.openStudio"].waitForExistence(timeout: 30))
        let header = app.staticTexts[heading]
        XCTAssertTrue(header.waitForExistence(timeout: 10) && header.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["interface.degraded"].exists)
        XCTAssertFalse(app.buttons["discover.edit"].exists)
    }

    @MainActor func testDraftSurvivesOtherTextDenialApplicationRelaunchAndLegacyRestore() throws {
        let id = "user.isolationB", name = "乙版首页", heading = "乙版专用页眉"
        let app = launch(id: id, name: name, heading: heading, requiresDecision: true)
        defer { app.terminate() }
        studio(app)
        current(app, "原首页")
        XCTAssertFalse(app.buttons["interface.continueDraft"].exists)
        tap("interface.copyOfficial", in: app)
        let a = try editAndSave(app)
        XCTAssertTrue(a.id.hasPrefix("user.") && a.id != id)

        tap("interface.apply." + id, in: app)
        let prompt = app.navigationBars["权限确认"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 15))
        tap("capability.deny.draftData", in: app)
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 15))
        current(app, "原首页")
        message(app, id: "interface.status", contains: "已拒绝本次请求的全部能力")
        try resume(a, in: app)
        closeEditor(app)

        tap("interface.apply." + id, in: app)
        XCTAssertTrue(prompt.waitForExistence(timeout: 15))
        tap("capability.allowAlways.draftData", in: app)
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 15))
        current(app, name)
        message(app, id: "interface.status", contains: "已应用「\(name)」")
        try resume(a, in: app)
        closeEditor(app)
        restart(app)
        rendered(app, heading: heading)
        studio(app)
        current(app, name)
        try resume(a, in: app)
        closeEditor(app)
        tap("interface.restoreLegacy", in: app)
        current(app, "原首页")
        message(app, id: "interface.status", contains: "已恢复原首页")
        restart(app)
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["interface.openStudio"].exists)
        studio(app)
        current(app, "原首页")
        try resume(a, in: app)
        closeEditor(app)
    }

    @MainActor func testSameIDSavedVersionLeavesNewDraftUntilMatchingEditorCommit() throws {
        let id = "user.sameVersion", name = "保存的旧版", heading = "同号正文"
        let app = launch(id: id, name: name, heading: heading, requiresDecision: false)
        defer { app.terminate() }
        studio(app)
        current(app, "原首页")
        tap("interface.edit." + id, in: app)
        let draft = try editAndSave(app)
        XCTAssertEqual(draft.id, id)
        XCTAssertNotEqual(draft.name, name)
        tap("interface.apply." + id, in: app)
        current(app, name)
        message(app, id: "interface.status", contains: "已应用「\(name)」")
        restart(app)
        rendered(app, heading: heading)
        XCTAssertFalse(app.staticTexts[draft.marker].exists)
        studio(app)
        current(app, name)
        try resume(draft, in: app)
        tap("interface.saveApply", in: app)
        message(app, id: "interface.message", contains: "已保存并应用「\(draft.name)」")
        closeEditor(app)
        current(app, draft.name)
        XCTAssertFalse(app.buttons["interface.continueDraft"].exists)
        restart(app)
        rendered(app, heading: heading)
        let appliedBody = app.staticTexts[draft.marker]
        XCTAssertTrue(appliedBody.waitForExistence(timeout: 10) && appliedBody.isHittable)
        studio(app)
        current(app, draft.name)
        XCTAssertFalse(app.buttons["interface.continueDraft"].exists)
        tap("interface.edit." + id, in: app)
        let saved = try editorSource(app)
        XCTAssertEqual(saved, draft.source)
        closeEditor(app)
    }
}
#endif
