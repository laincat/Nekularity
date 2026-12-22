#if DEBUG && targetEnvironment(simulator)
import Foundation
import XCTest

/// Only the initial saved A is seeded. Studio creates B and changes A. Capture
/// the version actually shown after each grant, without computing a test hash.
final class ZZTideVersionRevocationTests: XCTestCase {
    private let textID = "user.revisionA"
    private let capability = "versionData"
    private let oldTitle = "初版页眉"
    private let newTitle = "730281"

    private struct EditorText: Decodable {
        struct Main: Decodable {
            struct Page: Decodable {
                struct Node: Decodable {
                    let id: String
                    let title: String
                }
                let nodes: [Node]
            }
            struct Capability: Decodable { let id: String }
            let interfaces: [Page]
            let capabilities: [Capability]
        }
        let id: String
        let name: String
        let main: Main
    }

    private struct Grant: Hashable {
        let text: String
        let version: String
        var label: String { "文本 \(text) · 内容 \(version)" }
    }

    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let seed = """
        {"schemaVersion":3,"id":"\(textID)","name":"授权甲","main":{
          "root":"home","interfaces":[{"id":"home","name":"首页","nodes":[
            {"id":"heading","kind":"header","title":"\(oldTitle)"}
          ]}],"capabilities":[{"id":"\(capability)","kind":"data","purpose":"读取本地展示数据"}],
          "scripts":[],"manifests":[]},"look":{},"network":[]}
        """
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_INTERFACE_SEED_TEXT"] = Data(seed.utf8).base64EncodedString()
        app.launch()
        app.launchEnvironment.removeValue(forKey: "NK_INTERFACE_SEED_TEXT")
        return app
    }

    @MainActor private func tab(_ app: XCUIApplication, _ title: String) {
        let target = sectionControl(app, title)
        XCTAssertTrue(target.waitForExistence(timeout: 25) && target.isHittable)
        target.tap()
    }

    @MainActor private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<14 {
            if element.exists, element.frame.intersects(app.frame), element.isHittable { return }
            let bar = app.navigationBars["编辑界面文本"]
            if bar.exists && !app.navigationBars["权限确认"].exists {
                // Scroll outside the nested source editor.
                let x = bar.frame.minX + 10 - app.frame.minX
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.73))
                let end = origin.withOffset(CGVector(dx: x, dy: bar.frame.maxY - app.frame.minY + 36))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            } else { app.swipeUp(velocity: .slow) }
        }
        XCTFail("Expected a tappable Studio or settings control")
    }

    @MainActor private func settingsPage(_ app: XCUIApplication, permissions: Bool) {
        let wanted = permissions ? "权限与记录" : "界面主题与编排"
        if !app.navigationBars[wanted].exists && !app.navigationBars[permissions ? "界面主题与编排" : "权限与记录"].exists {
            tab(app, "设置")
        }
        if app.navigationBars[wanted].exists { return }
        let previous = app.navigationBars[permissions ? "界面主题与编排" : "权限与记录"]
        if previous.exists {
            previous.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(previous.waitForNonExistence(timeout: 10))
        }
        let id = permissions ? "settings.interfacePermissions" : "settings.interface"
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        if row.exists && row.frame.minY < app.frame.minY { app.swipeDown(velocity: .slow) }
        reach(row, in: app)
        row.tap()
        XCTAssertTrue(app.navigationBars[wanted].waitForExistence(timeout: 15))
    }

    @MainActor private func grant(_ app: XCUIApplication) {
        let sheet = app.navigationBars["权限确认"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        let allow = app.buttons["capability.allowAlways." + capability]
        reach(allow, in: app)
        allow.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 15))
    }

    @MainActor private func editAndApply(_ app: XCUIApplication, copying: Bool) throws -> EditorText {
        settingsPage(app, permissions: false)
        let edit = app.buttons["interface.edit." + textID]
        reach(edit, in: app)
        if copying {
            let source = app.cells.containing(.button, identifier: "interface.edit." + textID).element
            let copy = source.buttons["复制"]
            XCTAssertTrue(copy.isHittable)
            copy.tap()
        } else { edit.tap() }
        let editor = app.navigationBars["编辑界面文本"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        if !copying {
            let field = app.textFields.matching(NSPredicate(format: "placeholderValue == '标题' OR label == '标题'")).element
            reach(field, in: app)
            try TideStudioTestInput(field, in: app).replace(oldTitle, with: newTitle) { data in
                let document = try JSONDecoder().decode(EditorText.self, from: data)
                guard document.id == textID else { return nil }
                return document.main.interfaces.first?.nodes.first { $0.id == "heading" }?.title
            }
        }
        let source = app.textViews["interface.source"]
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        let json = try XCTUnwrap(source.value as? String)
        let actual = try JSONDecoder().decode(EditorText.self, from: Data(json.utf8))
        XCTAssertEqual(actual.id == textID, !copying)
        XCTAssertEqual(actual.main.capabilities.map(\.id), [capability])
        XCTAssertEqual(actual.main.interfaces.first?.nodes.first?.id, "heading")
        XCTAssertEqual(actual.main.interfaces.first?.nodes.first?.title, copying ? oldTitle : newTitle)
        let commit = app.buttons["interface.saveApply"]
        reach(commit, in: app)
        commit.tap()
        grant(app)
        let saved = app.staticTexts.matching(identifier: "interface.message").matching(
            NSPredicate(format: "label == %@", "已保存并应用「\(actual.name)」")).element
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        editor.buttons["关闭"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        return actual
    }

    /// Resolve the capability only inside a cell containing this exact visible
    /// version. An ambiguous row or duplicate capability button fails the test.
    @MainActor private func revokeButton(_ target: Grant, in app: XCUIApplication) -> XCUIElement {
        let rows = app.cells.containing(NSPredicate(format: "label == %@", target.label))
        XCTAssertEqual(rows.count, 1)
        let row = rows.element
        XCTAssertTrue(row.staticTexts["always"].exists)
        let buttons = row.buttons.matching(identifier: "permission.revoke." + capability)
        XCTAssertEqual(buttons.count, 1)
        return buttons.element
    }

    @MainActor private func grants(_ app: XCUIApplication, count: Int) throws -> Set<Grant> {
        settingsPage(app, permissions: true)
        let badges = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '文本 ' AND label CONTAINS ' · 内容 '"))
        let deadline = Date().addingTimeInterval(10)
        while badges.count != count && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(badges.count, count)
        var result = Set<Grant>()
        for badge in badges.allElementsBoundByIndex {
            let fields = String(badge.label.dropFirst("文本 ".count)).components(separatedBy: " · 内容 ")
            guard fields.count == 2, !fields[0].isEmpty, fields[1].count == 12,
                  fields[1].allSatisfy({ $0.isHexDigit }) else { throw CocoaError(.fileReadCorruptFile) }
            let row = Grant(text: fields[0], version: fields[1])
            XCTAssertTrue(result.insert(row).inserted)
            XCTAssertTrue(revokeButton(row, in: app).exists)
        }
        XCTAssertEqual(result.count, count)
        XCTAssertEqual(app.buttons.matching(identifier: "permission.revoke." + capability).count, count)
        XCTAssertFalse(app.staticTexts["permission.saveError"].exists)
        return result
    }

    @MainActor private func revoke(_ target: Grant, in app: XCUIApplication) {
        let button = revokeButton(target, in: app)
        reach(button, in: app)
        XCTAssertTrue(button.isEnabled)
        button.tap()
        let removed = app.staticTexts.matching(NSPredicate(format: "label == %@", target.label)).element
        XCTAssertTrue(removed.waitForNonExistence(timeout: 10))
        let audit = "用户在设置中撤销（内容 \(target.version)）"
        XCTAssertTrue(app.staticTexts[audit].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["permission.saveError"].exists)
    }

    @MainActor private func currentHome(_ app: XCUIApplication, degraded: Bool) {
        tab(app, "发现")
        XCTAssertTrue(app.buttons["interface.openStudio"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts[newTitle].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts[oldTitle].exists)
        let warning = app.descendants(matching: .any).matching(identifier: "interface.degraded").firstMatch
        if degraded {
            XCTAssertTrue(warning.waitForExistence(timeout: 10))
            XCTAssertTrue(warning.label.contains(textID) && warning.label.contains(capability))
        } else {
            XCTAssertFalse(warning.exists)
            XCTAssertTrue(app.staticTexts[newTitle].isHittable)
        }
    }

    /// Applying a user text leaves the List on its row. The receipt and the
    /// active home both live in the first section, which may be unloaded.
    @MainActor private func verifyRetainedApplication(_ copy: EditorText, in app: XCUIApplication) {
        let prompt = app.navigationBars["权限确认"]
        let error = app.staticTexts["interface.error"]
        let status = app.staticTexts["interface.status"]
        let rows = app.descendants(matching: .any).matching(identifier: "interface.current")
        let current = rows.firstMatch
        let maxSwipes = 6
        for swipes in 0...maxSwipes {
            // Never scroll a permission sheet away or grant the capability again.
            guard !prompt.exists else { return XCTFail("副本已有持久授权，应用时却再次要求权限确认") }
            if error.exists { return XCTFail("应用副本时报错：\(error.label)") }
            if current.exists, current.frame.intersects(app.frame), current.isHittable { break }
            guard swipes < maxSwipes else {
                let receipt = status.exists ? status.label : "未见回执"
                return XCTFail("下滑 \(swipes) 次仍未回到可见的当前首页行（\(receipt)）")
            }
            app.swipeDown(velocity: .slow)
        }

        let hasStatus = status.waitForExistence(timeout: 10)
        XCTAssertFalse(prompt.exists, "应用副本时再次要求权限确认")
        if error.exists { return XCTFail("应用副本时报错：\(error.label)") }
        XCTAssertTrue(hasStatus, "已回到列表顶部但没有应用回执，当前首页为 \(current.label)")
        XCTAssertEqual(status.label, "已应用「\(copy.name)」")
        let selected = rows.matching(NSPredicate(format: "label CONTAINS %@ OR value == %@", copy.name, copy.name)).firstMatch
        XCTAssertTrue(selected.exists && selected.isHittable,
                      "回执显示已应用副本，当前首页却为 \(current.label) / \(String(describing: current.value))")
    }

    @MainActor func testRevokeOneDisplayedVersionKeepsTheOtherTextAcrossRelaunch() throws {
        let app = launch()
        defer { app.terminate() }
        let directory = try XCTUnwrap(app.launchEnvironment["NK_INTERFACE_DIR"])
        // Grant B first so revoking the first matching capability would
        // destroy the very control that must survive both revocations.
        let copy = try editAndApply(app, copying: true)
        let initial = try grants(app, count: 1)
        let other = try XCTUnwrap(initial.first { $0.text == copy.id })
        settingsPage(app, permissions: false)
        let apply = app.buttons["interface.apply." + textID]
        reach(apply, in: app)
        apply.tap()
        grant(app)
        tab(app, "发现")
        XCTAssertTrue(app.staticTexts[oldTitle].waitForExistence(timeout: 15))
        let pair = try grants(app, count: 2)
        let old = try XCTUnwrap(pair.first { $0.text == textID })
        XCTAssertEqual(pair, [old, other])
        let edited = try editAndApply(app, copying: false)
        XCTAssertEqual(edited.id, textID)
        currentHome(app, degraded: false)
        let all = try grants(app, count: 3)
        let current = try XCTUnwrap(all.first { $0.text == textID && $0.version != old.version })
        XCTAssertEqual(all, [old, other, current])

        revoke(old, in: app)
        XCTAssertEqual(try grants(app, count: 2), [other, current])
        currentHome(app, degraded: false)
        XCTAssertEqual(try grants(app, count: 2), [other, current])
        revoke(current, in: app)
        currentHome(app, degraded: true)
        XCTAssertEqual(try grants(app, count: 1), [other])

        app.terminate()
        XCTAssertNil(app.launchEnvironment["NK_INTERFACE_SEED_TEXT"])
        XCTAssertEqual(app.launchEnvironment["NK_INTERFACE_DIR"], directory)
        app.launch()
        currentHome(app, degraded: true)
        XCTAssertEqual(try grants(app, count: 1), [other])
        for grant in [old, current] {
            XCTAssertTrue(app.staticTexts["用户在设置中撤销（内容 \(grant.version)）"].exists)
        }
        // The retained grant must still authorize a real application of B.
        settingsPage(app, permissions: false)
        let applyOther = app.buttons["interface.apply." + copy.id]
        reach(applyOther, in: app)
        applyOther.tap()
        verifyRetainedApplication(copy, in: app)
        XCTAssertFalse(app.navigationBars["权限确认"].exists)
        tab(app, "发现")
        XCTAssertTrue(app.buttons["interface.openStudio"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts[oldTitle].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts[oldTitle].isHittable)
        XCTAssertFalse(app.staticTexts[newTitle].exists)
        XCTAssertFalse(app.descendants(matching: .any)["interface.degraded"].exists)
    }
}
#endif
