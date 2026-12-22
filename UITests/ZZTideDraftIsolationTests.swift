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

    // Compare every UTF-8 byte without putting either editor document in an
    // XCTest equality failure. Reopen via the actual draft row each time.
    @MainActor private func checkPreserved(_ draft: Draft, in app: XCUIApplication) throws {
        current(app, "原首页")
        tap("interface.continueDraft", in: app)
        XCTAssertTrue(app.navigationBars["编辑界面文本"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.textFields["interface.name"].value as? String == draft.name)
        let actual = try editorSource(app)
        XCTAssertTrue(actual.utf8.elementsEqual(draft.source.utf8), "Canonical draft changed")
        closeEditor(app)
    }

    @MainActor private func savedText(_ id: String, in app: XCUIApplication) throws -> String {
        tap("interface.edit." + id, in: app)
        XCTAssertTrue(app.navigationBars["编辑界面文本"].waitForExistence(timeout: 15))
        let source = try editorSource(app)
        let document = try JSONDecoder().decode(Document.self, from: Data(source.utf8))
        XCTAssertTrue(document.id == id)
        return source
    }

    @MainActor private func cancelPrompt(_ id: String, in app: XCUIApplication) {
        tap("interface.apply." + id, in: app)
        let prompt = app.navigationBars["权限确认"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["capability.allowAlways.draftData"].waitForExistence(timeout: 10))
        tap("capability.cancel", in: app)
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 10))
        current(app, "原首页")
        let status = app.staticTexts["interface.status"]
        if status.exists {
            XCTAssertFalse(status.label.contains("已拒绝") || status.label.contains("已应用"))
        }
    }

    @MainActor private func exactMessage(_ id: String, _ expected: String, in app: XCUIApplication) {
        message(app, id: id, contains: expected)
        XCTAssertTrue(app.staticTexts[id].label == expected, "Unexpected Studio receipt")
    }

    @MainActor private func coldStudio(_ app: XCUIApplication) {
        restart(app)
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["interface.openStudio"].exists)
        studio(app)
        current(app, "原首页")
        XCTAssertFalse(app.staticTexts["interface.error"].exists)
        XCTAssertFalse(app.staticTexts["interface.status"].exists)
    }

    @MainActor func testDraftSurvivesOtherTextCancellationAndInvalidSaveAndApply() throws {
        let id = "user.cancelB"
        let app = launch(id: id, name: "乙", heading: "乙专用页眉", requiresDecision: true)
        defer { app.terminate() }
        studio(app)
        current(app, "原首页")
        XCTAssertFalse(app.buttons["interface.continueDraft"].exists)
        tap("interface.copyOfficial", in: app)
        let a = try editAndSave(app)
        XCTAssertTrue(a.id != id && a.id.hasPrefix("user."))

        cancelPrompt(id, in: app)
        try checkPreserved(a, in: app)
        var originalB: String?
        for (action, reason) in [("interface.saveDraft", "未保存草稿"), ("interface.saveApply", "未应用")] {
            let saved = try savedText(id, in: app)
            if let originalB { XCTAssertTrue(saved.utf8.elementsEqual(originalB.utf8), "Saved B changed") }
            else { originalB = saved }
            // Remove the one required character from B. The visual editor
            // keeps its last valid JSON while validation blocks both actions.
            let field = app.textFields["interface.name"]
            reveal(field, in: app)
            XCTAssertTrue(field.value as? String == "乙")
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            let validation = app.staticTexts["interface.sourceError"]
            XCTAssertTrue(validation.waitForExistence(timeout: 10))
            field.typeText("\n")
            let displayed = field.value as? String
            XCTAssertTrue(displayed == nil || displayed == "" || displayed == field.placeholderValue)
            XCTAssertTrue(validation.label == "名称需为 1–40 个字符")
            tap(action, in: app)
            XCTAssertFalse(app.navigationBars["权限确认"].exists)
            exactMessage("interface.message", "当前文本未通过校验，\(reason)（原草稿与正在使用的界面均未改变）。请修正文本或点“由编排生成”恢复。", in: app)
            XCTAssertTrue(validation.exists)
            closeEditor(app)
            try checkPreserved(a, in: app)
        }

        coldStudio(app)
        try checkPreserved(a, in: app)
        let persisted = try savedText(id, in: app)
        let prior = try XCTUnwrap(originalB)
        XCTAssertTrue(persisted.utf8.elementsEqual(prior.utf8), "Cold B changed")
        closeEditor(app)
        // Cancel only dismisses the prompt. Prove that it did not grant or
        // deny anything, including on disk, without inventing a cancel toast.
        cancelPrompt(id, in: app)
        try checkPreserved(a, in: app)
        app.navigationBars["界面主题与编排"].buttons.element(boundBy: 0).tap()
        let permissions = app.descendants(matching: .any).matching(identifier: "settings.interfacePermissions").firstMatch
        reveal(permissions, in: app)
        permissions.tap()
        XCTAssertTrue(app.navigationBars["权限与记录"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["还没有授权记录"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["还没有记录"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["permission.saveError"].exists)
    }

    @MainActor func testInvalidLaunchAndManifestKeepSavedTextAndDraftInSameDirectory() throws {
        let id = "user.launchB"
        let app = launch(id: id, name: "启动乙", heading: "原乙页眉", requiresDecision: false)
        defer { app.terminate() }
        let directory = try XCTUnwrap(app.launchEnvironment["NK_INTERFACE_DIR"])
        guard directory.hasPrefix("interface-"), directory.utf8.count == 46,
              UUID(uuidString: String(directory.dropFirst(10))) != nil else {
            return XCTFail("Expected an isolated interface UUID")
        }
        studio(app)
        current(app, "原首页")
        XCTAssertFalse(app.staticTexts["interface.error"].exists)
        let original = try savedText(id, in: app)
        closeEditor(app)
        tap("interface.copyOfficial", in: app, towardTop: true)
        let a = try editAndSave(app)
        XCTAssertNotEqual(a.id, id)

        @MainActor func reopen(seed: String?, manifest: String) {
            app.terminate()
            app.launchEnvironment["NK_INTERFACE_DIR"] = directory
            app.launchEnvironment["NK_INTERFACE_SEED_TEXT"] = seed
            app.launchEnvironment["NK_INTERFACE_MANIFEST_DATA"] = manifest
            app.launch()
            studio(app)
            current(app, "原首页")
        }
        @MainActor func checkBadInput(seedError: String, manifestError: String) throws {
            exactMessage("interface.error", seedError, in: app)
            XCTAssertFalse(app.staticTexts["interface.status"].exists)
            try checkPreserved(a, in: app)
            tap("interface.importManifest", in: app)
            exactMessage("interface.status", manifestError, in: app)
            XCTAssertFalse(app.navigationBars["清单预览"].exists)
            XCTAssertFalse(app.navigationBars["编辑界面文本"].exists)
            try checkPreserved(a, in: app)
            let saved = try savedText(id, in: app)
            XCTAssertTrue(saved.utf8.elementsEqual(original.utf8), "Invalid seed replaced B")
            closeEditor(app)
        }

        reopen(seed: "!", manifest: "!")
        try checkBadInput(seedError: "测试种子不是有效的 Base64 数据",
                          manifestError: "清单导入失败：清单测试数据不是有效的 Base64 数据")
        // Same saved ID, but a different name and an invalid root. This also
        // detects an accidental write of a partially validated replacement.
        let badRoot = """
        {"schemaVersion":3,"id":"\(id)","name":"替换乙","main":{
          "root":"missing","interfaces":[{"id":"home","name":"首页","nodes":[
            {"id":"headline","kind":"header","title":"替换页眉"}
          ]}],"capabilities":[],"scripts":[],"manifests":[]},"look":{},"network":[]}
        """
        let badManifest = #"{"schemaVersion":1,"name":"空清单","manifests":[]}"#
        reopen(seed: Data(badRoot.utf8).base64EncodedString(), manifest: Data(badManifest.utf8).base64EncodedString())
        try checkBadInput(seedError: "测试种子解码失败：入口界面 missing 不存在",
                          manifestError: "清单导入失败：清单文件里没有任何条目")

        let validManifest = """
        {"schemaVersion":1,"name":"本地清单","manifests":[
          {"id":"theme","kind":"theme","name":"本地主题","version":"1","main":"离线预览","look":"","capabilities":[]}
        ]}
        """
        reopen(seed: nil, manifest: Data(validManifest.utf8).base64EncodedString())
        XCTAssertFalse(app.staticTexts["interface.error"].exists)
        tap("interface.importManifest", in: app)
        let preview = app.navigationBars["清单预览"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["主层：离线预览"].waitForExistence(timeout: 10))
        tap("interface.manifest.cancel", in: app)
        XCTAssertTrue(preview.waitForNonExistence(timeout: 10))
        try checkPreserved(a, in: app)

        app.launchEnvironment.removeValue(forKey: "NK_INTERFACE_MANIFEST_DATA")
        XCTAssertTrue(app.launchEnvironment["NK_INTERFACE_MANIFEST_DATA"] == nil)
        coldStudio(app)
        try checkPreserved(a, in: app)
        let persisted = try savedText(id, in: app)
        XCTAssertTrue(persisted.utf8.elementsEqual(original.utf8), "Cold B changed after invalid launch")
        closeEditor(app)
    }
}
#endif
