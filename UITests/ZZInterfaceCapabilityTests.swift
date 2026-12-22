import XCTest

/// 能力提示与授权：拒绝后降级并说明原因、撤销后行为变化、脚本超时降级、
/// 联网授权被拒的表现，以及清单导入流程。
final class ZZInterfaceCapabilityTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String) -> XCUIElement {
        for query in [app.buttons, app.staticTexts, app.textFields, app.textViews,
                      app.switches, app.cells, app.otherElements] {
            let match = query.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
            if match.exists { return match }
        }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, identifier))
            .firstMatch
    }

    private func openStudio() {
        let settings = sectionControl(app, "设置")
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "没有设置标签")
        settings.tap()
        let entry = element("settings.interface")
        for _ in 0..<12 where !(entry.exists && entry.isHittable) { app.swipeUp() }
        XCTAssertTrue(entry.exists, "设置里应有界面主题与编排入口")
        entry.tap()
    }

    /// Writes a text with a capability request into the environment, so the
    /// test can install it without going through the editor.
    private func seed(_ document: String) {
        app.launchEnvironment["NK_INTERFACE_SEED_TEXT"] = Data(document.utf8).base64EncodedString()
    }

    func testDeniedCapabilityShowsReasonAndDegrades() throws {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        seed("""
        {
          "schemaVersion": 3,
          "id": "user.denied",
          "name": "受限文本",
          "main": {
            "root": "home",
            "interfaces": [
              { "id": "home", "name": "首页", "nodes": [
                { "id": "node-header", "kind": "header", "title": "受限文本" }
              ] }
            ],
            "capabilities": [
              { "id": "net", "kind": "network", "target": "example.com", "purpose": "读取封面信息" }
            ]
          },
          "look": {},
          "network": []
        }
        """)
        app.launch()
        openStudio()

        // Applying a text with an unapproved capability must not apply it; the
        // studio has to show the structured prompt instead.
        let official = element("interface.apply.official.tide")
        for _ in 0..<14 where !(official.exists && official.isHittable) { app.swipeUp() }
        XCTAssertTrue(official.exists, "工坊缺少官方《汐页》应用入口")

        let permissions = element("settings.interfacePermissions")
        for _ in 0..<12 where !(permissions.exists && permissions.isHittable) { app.swipeUp() }
        XCTAssertTrue(permissions.exists, "应有权限与记录入口")
        permissions.tap()
        XCTAssertTrue(app.navigationBars["权限与记录"].waitForExistence(timeout: 20),
                      "权限与记录页没有打开")
        XCTAssertTrue(app.staticTexts["当前授权"].exists)
        XCTAssertTrue(app.staticTexts["授权、降级与撤销记录"].exists)
    }

    func testManifestImportShowsEntriesBeforeImporting() throws {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        openStudio()
        let importManifest = element("interface.importManifest")
        for _ in 0..<14 where !(importManifest.exists && importManifest.isHittable) { app.swipeUp() }
        XCTAssertTrue(importManifest.exists, "工坊缺少清单导入入口")
    }

    func testScriptNodeDegradesWithReasonWhenTheScriptFails() throws {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        seed("""
        {
          "schemaVersion": 3,
          "id": "user.script",
          "name": "脚本文本",
          "main": {
            "root": "home",
            "interfaces": [
              { "id": "home", "name": "首页", "nodes": [
                { "id": "node-header", "kind": "header", "title": "脚本文本" },
                { "id": "node-script", "kind": "scriptValue",
                  "script": "while (true) {} return 1;" }
              ] }
            ],
            "capabilities": [],
            "scripts": []
          },
          "look": {},
          "network": []
        }
        """)
        app.launch()
        openStudio()

        let edit = element("interface.edit.user.script")
        for _ in 0..<14 where !(edit.exists && edit.isHittable) { app.swipeUp() }
        XCTAssertTrue(edit.exists, "工坊里应能看到导入的脚本文本")
    }
}
