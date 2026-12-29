import XCTest

/// 能力提示与授权：拒绝后降级并说明原因、先授权再撤销后的行为变化、
/// 脚本超时降级、按域联网声明被拒后的降级与审计、编辑器无效文本防误存，
/// 以及清单预览→取消无写入→确认只生成草稿→编辑器应用触发权限确认的完整链路。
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

    private func textContaining(_ substring: String) -> XCUIElement {
        let staticMatch = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", substring, substring))
            .firstMatch
        if staticMatch.exists { return staticMatch }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", substring, substring))
            .firstMatch
    }

    private func scrollTo(_ identifier: String, maxSwipes: Int = 14) -> XCUIElement {
        let target = element(identifier)
        for _ in 0..<maxSwipes {
            if target.exists && target.isHittable { return target }
            app.swipeUp()
        }
        return target
    }

    private func scrollToTop(_ identifier: String, maxSwipes: Int = 14) -> XCUIElement {
        let target = element(identifier)
        for _ in 0..<maxSwipes {
            if target.exists && target.isHittable { return target }
            app.swipeDown()
        }
        return target
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tapTab(_ title: String) {
        let control = sectionControl(app, title)
        XCTAssertTrue(control.waitForExistence(timeout: 30), "没有 \(title) 标签")
        if !control.isHittable { app.swipeDown() }
        control.tap()
    }

    private func openSettings() {
        tapTab("设置")
    }

    private func openStudio() {
        openSettings()
        let entry = scrollTo("settings.interface")
        XCTAssertTrue(entry.exists, "设置里应有界面主题与编排入口")
        entry.tap()
        XCTAssertTrue(element("interface.current").waitForExistence(timeout: 20), "界面工坊没有打开")
    }

    private func backToSettings() {
        returnToTideSettings(app)
    }

    private func openPermissionCenterFromSettings() {
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 10))
        let row = element("settings.interfacePermissions")
        if row.exists && row.frame.midY < app.frame.minY { app.swipeDown(velocity: .slow) }
        let permissions = scrollTo("settings.interfacePermissions")
        XCTAssertTrue(permissions.exists && permissions.isHittable, "设置里应有可点的权限与记录入口")
        permissions.tap()
        XCTAssertTrue(app.navigationBars["权限与记录"].waitForExistence(timeout: 20),
                      "权限与记录页没有打开")
    }

    private func seedText(_ document: String) {
        app.launchEnvironment["NK_INTERFACE_SEED_TEXT"] = Data(document.utf8).base64EncodedString()
    }

    private func seedManifest(_ document: String) {
        app.launchEnvironment["NK_INTERFACE_MANIFEST_DATA"] = Data(document.utf8).base64EncodedString()
    }

    private func launchIsolated() {
        app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
    }

    func testDeniedCapabilityShowsReasonAndDegrades() throws {
        launchIsolated()
        seedText("""
        {
          "schemaVersion": 3,
          "id": "user.denied",
          "name": "受限文本",
          "main": {
            "root": "home",
            "interfaces": [
              {
                "id": "home",
                "name": "首页",
                "nodes": [
                  { "id": "node-header", "kind": "header", "title": "受限文本" }
                ]
              }
            ],
            "capabilities": [
              { "id": "net", "kind": "network", "target": "example.com", "purpose": "读取封面信息" }
            ],
            "scripts": [],
            "manifests": []
          },
          "look": {},
          "network": []
        }
        """)
        app.launch()
        openStudio()

        XCTAssertFalse(element("interface.error").exists, "合法种子不应报解码错误")
        let applyButton = scrollTo("interface.apply.user.denied")
        XCTAssertTrue(applyButton.exists, "工坊里应能看到种子文本「受限文本」的应用按钮")
        applyButton.tap()

        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15),
                      "应用含未授权能力的文本时应弹出权限确认")
        XCTAssertTrue(textContaining("读取封面信息").waitForExistence(timeout: 10), "权限确认应说明用途")
        XCTAssertTrue(textContaining("example.com").waitForExistence(timeout: 10), "权限确认应说明域名影响")
        attachScreenshot("capability-prompt")

        let denyAll = scrollTo("capability.denyAll")
        XCTAssertTrue(denyAll.exists, "权限确认缺少全部拒绝按钮")
        denyAll.tap()

        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 15), "拒绝后应回到界面工坊")
        let currentAfterDeny = scrollToTop("interface.current")
        XCTAssertTrue(currentAfterDeny.waitForExistence(timeout: 15), "拒绝后应回到界面工坊")
        let status = scrollTo("interface.status")
        XCTAssertTrue(status.waitForExistence(timeout: 10), "拒绝后应提示拒绝原因")
        XCTAssertTrue(status.label.contains("已拒绝"), "状态应说明已拒绝：\(status.label)")

        // 打开编辑预览，确认未授权文本在渲染器中降级并展示原因。
        let editButton = scrollTo("interface.edit.user.denied")
        XCTAssertTrue(editButton.exists, "应能打开受限文本的编辑器")
        editButton.tap()
        let degraded = element("interface.degraded")
        XCTAssertTrue(degraded.waitForExistence(timeout: 15), "预览中应展示降级提示")
        attachScreenshot("after-deny-degraded")

        // 同时回归编辑器无效文本保护：输入无效文本后点存为草稿与应用均被拒绝，原首页和草稿不变。
        let source = element("interface.source")
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        source.tap()
        source.typeText("INVALID")
        XCTAssertTrue(element("interface.sourceError").waitForExistence(timeout: 10), "无效文本应报校验错误")
        let saveDraft = scrollTo("interface.saveDraft")
        saveDraft.tap()
        let msg = element("interface.message")
        XCTAssertTrue(msg.waitForExistence(timeout: 10), "无效文本保存草稿应给出明确提示")
        XCTAssertTrue(msg.label.contains("未保存草稿"), "应明确提示未保存草稿：\(msg.label)")
        let saveApply = scrollTo("interface.saveApply")
        saveApply.tap()
        XCTAssertTrue(msg.label.contains("未应用"), "应明确提示未应用：\(msg.label)")

        let closeEditor = app.buttons["关闭"].firstMatch
        XCTAssertTrue(closeEditor.waitForExistence(timeout: 10))
        closeEditor.tap()

        let currentAfterInvalid = scrollToTop("interface.current")
        XCTAssertTrue(currentAfterInvalid.label.contains("原首页"), "无效文本操作后原首页不应改变")
        XCTAssertFalse(element("interface.continueDraft").exists, "无效文本保存草稿后不应写入新草稿")

        // 回到设置 → 权限与记录，确认已记录拒绝结果与审计事件。
        backToSettings()
        openPermissionCenterFromSettings()
        XCTAssertTrue(app.staticTexts["当前授权"].exists)
        XCTAssertTrue(app.staticTexts["授权、降级与撤销记录"].exists)
        XCTAssertTrue(textContaining("denied · net").waitForExistence(timeout: 10),
                      "权限与记录应记录 denied · net 事件")
    }

    func testGrantThenRevokeChangesBehavior() throws {
        launchIsolated()
        seedText("""
        {
          "schemaVersion": 3,
          "id": "user.grant",
          "name": "授权文本",
          "main": {
            "root": "home",
            "interfaces": [
              {
                "id": "home",
                "name": "首页",
                "nodes": [
                  { "id": "node-header", "kind": "header", "title": "授权文本" }
                ]
              }
            ],
            "capabilities": [
              { "id": "net", "kind": "network", "target": "example.com", "purpose": "读取封面信息" }
            ],
            "scripts": [],
            "manifests": []
          },
          "look": {},
          "network": []
        }
        """)
        app.launch()
        openStudio()

        let applyButton = scrollTo("interface.apply.user.grant")
        XCTAssertTrue(applyButton.exists, "工坊里应能看到「授权文本」应用按钮")
        applyButton.tap()

        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        let allowAlways = element("capability.allowAlways.net")
        XCTAssertTrue(allowAlways.waitForExistence(timeout: 10), "缺少始终允许按钮")
        allowAlways.tap()

        let status = element("interface.status")
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        XCTAssertTrue(status.label.contains("已应用"), "授权后应成功应用：\(status.label)")

        // 切到发现页：已授权文本正常渲染，无降级横幅。
        tapTab("发现")
        XCTAssertTrue(element("interface.openStudio").waitForExistence(timeout: 20), "发现页应渲染已应用的声明式界面")
        XCTAssertFalse(element("interface.degraded").exists, "已授权时不应出现降级横幅")

        // 切回设置 → 权限与记录，撤销 net 授权。
        openSettings()
        backToSettings()
        openPermissionCenterFromSettings()
        let revokeButton = scrollTo("permission.revoke.net")
        XCTAssertTrue(revokeButton.exists, "权限与记录里应有 net 的撤销按钮")
        revokeButton.tap()

        XCTAssertTrue(textContaining("revoked · net").waitForExistence(timeout: 10),
                      "撤销后应记录 revoked · net 事件")

        // 切回发现页：撤销后立即出现降级提示。
        tapTab("发现")
        XCTAssertTrue(element("interface.degraded").waitForExistence(timeout: 20),
                      "撤销授权后已应用界面应立即降级并展示原因")
        attachScreenshot("after-revoke-degraded")
    }

    func testScriptTimeoutDegradesWithReason() throws {
        launchIsolated()
        seedText("""
        {
          "schemaVersion": 3,
          "id": "user.script",
          "name": "脚本文本",
          "main": {
            "root": "home",
            "interfaces": [
              {
                "id": "home",
                "name": "首页",
                "nodes": [
                  { "id": "node-header", "kind": "header", "title": "脚本文本" },
                  { "id": "node-script", "kind": "scriptValue", "script": "while (true) {} return 1;" }
                ]
              }
            ],
            "capabilities": [],
            "scripts": [],
            "manifests": []
          },
          "look": {},
          "network": []
        }
        """)
        app.launch()
        openStudio()

        // 1. 编辑预览模式（interactive == false）：脚本不执行，旋转重绘后仍不执行。
        let editButton = scrollTo("interface.edit.user.script")
        XCTAssertTrue(editButton.exists, "工坊里应能看到「脚本文本」编辑按钮")
        editButton.tap()
        let previewScript = element("interface.script.node-script")
        XCTAssertTrue(previewScript.waitForExistence(timeout: 15), "预览中应显示脚本节点占位状态")
        XCTAssertTrue(previewScript.label.contains("预览模式不运行脚本"),
                      "编辑预览不应执行脚本，实际：\(previewScript.label)")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(previewScript.waitForExistence(timeout: 10))
        XCTAssertTrue(previewScript.label.contains("预览模式不运行脚本"),
                      "横屏重绘后预览仍不应执行脚本，实际：\(previewScript.label)")
        XCUIDevice.shared.orientation = .portrait
        app.buttons["关闭"].firstMatch.tap()

        // 2. 应用后（interactive == true）：真实沙盒运行脚本并按超时降级。
        let applyButton = scrollTo("interface.apply.user.script")
        XCTAssertTrue(applyButton.exists, "工坊里应能看到「脚本文本」应用按钮")
        applyButton.tap()

        app.swipeDown()
        app.swipeDown()
        let status = element("interface.status")
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        XCTAssertTrue(status.label.contains("已应用"), "无额外能力的脚本文本应可直接应用")

        tapTab("发现")
        XCTAssertTrue(element("interface.openStudio").waitForExistence(timeout: 20))
        let scriptNode = element("interface.script.node-script")
        XCTAssertTrue(scriptNode.waitForExistence(timeout: 20), "发现页应渲染脚本节点")
        XCTAssertTrue(scriptNode.label.contains("脚本超过时间上限"),
                      "死循环脚本应降级显示超时原因，实际：\(scriptNode.label)")
    }

    func testDeniedPerDomainNetworkRefusesApplyAndDegrades() throws {
        launchIsolated()
        seedText("""
        {
          "schemaVersion": 3,
          "id": "user.netdomain",
          "name": "按域联网文本",
          "main": {
            "root": "home",
            "interfaces": [
              {
                "id": "home",
                "name": "首页",
                "nodes": [
                  { "id": "node-header", "kind": "header", "title": "按域联网文本" }
                ]
              }
            ],
            "capabilities": [],
            "scripts": [],
            "manifests": []
          },
          "look": {},
          "network": [
            { "id": "local", "domain": "127.0.0.1", "purpose": "读取本地探测接口", "paths": ["/v1/"] }
          ]
        }
        """)
        app.launch()
        openStudio()

        let applyButton = scrollTo("interface.apply.user.netdomain")
        XCTAssertTrue(applyButton.exists, "工坊里应能看到「按域联网文本」应用按钮")
        applyButton.tap()

        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        XCTAssertTrue(textContaining("127.0.0.1").waitForExistence(timeout: 10), "按域联网弹窗应写明域名")
        XCTAssertTrue(textContaining("读取本地探测接口").waitForExistence(timeout: 10), "按域联网弹窗应写明用途")

        let denyAll = scrollTo("capability.denyAll")
        XCTAssertTrue(denyAll.exists)
        denyAll.tap()

        let status = element("interface.status")
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.label.contains("已拒绝"))

        let editButton = scrollTo("interface.edit.user.netdomain")
        XCTAssertTrue(editButton.exists)
        editButton.tap()
        XCTAssertTrue(element("interface.degraded").waitForExistence(timeout: 15),
                      "按域联网被拒后预览应展示降级提示")
        app.buttons["关闭"].firstMatch.tap()

        backToSettings()
        openPermissionCenterFromSettings()
        XCTAssertTrue(textContaining("denied · network:127.0.0.1").waitForExistence(timeout: 10),
                      "权限与记录应记录按域联网拒绝事件")
    }

    func testManifestImportPreviewCancelDraftAndEditorCapabilityFlow() throws {
        launchIsolated()
        seedManifest("""
        {
          "schemaVersion": 1,
          "name": "测试清单包",
          "manifests": [
            {
              "id": "source.alpha",
              "kind": "source",
              "name": "测试源甲",
              "version": "1.0.0",
              "main": "主层：提供目录与搜索",
              "look": "次层：海雾蓝外观",
              "capabilities": [
                { "id": "net", "kind": "network", "target": "alpha.example", "purpose": "拉取源目录" }
              ]
            }
          ]
        }
        """)
        app.launch()
        openStudio()

        // 1. 打开清单预览，确认展示清单内容与所需能力。
        let importManifest = scrollTo("interface.importManifest")
        XCTAssertTrue(importManifest.exists, "工坊缺少清单导入入口")
        importManifest.tap()

        XCTAssertTrue(app.navigationBars["清单预览"].waitForExistence(timeout: 15), "应打开清单预览页")
        XCTAssertTrue(textContaining("测试清单包").waitForExistence(timeout: 10), "预览应显示清单包名称")
        XCTAssertTrue(textContaining("测试源甲").waitForExistence(timeout: 10), "预览应显示条目名称")
        XCTAssertTrue(textContaining("主层：提供目录与搜索").waitForExistence(timeout: 10), "预览应显示主层描述")
        XCTAssertTrue(textContaining("拉取源目录").waitForExistence(timeout: 10), "预览应显示所需能力用途")
        XCTAssertTrue(textContaining("alpha.example").waitForExistence(timeout: 10), "预览应显示所需能力目标域名")
        attachScreenshot("manifest-preview")

        // 2. 点击取消：不应写入草稿、不应用、不授权。
        let cancel = element("interface.manifest.cancel")
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 15), "取消后应回到界面工坊")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(element("interface.current").waitForExistence(timeout: 15))
        XCTAssertFalse(element("interface.continueDraft").exists, "取消清单预览后不应生成草稿")

        // 3. 再次打开并点击「导入为草稿」：只生成草稿，不自动应用也不自动授权。
        let importAgain = scrollTo("interface.importManifest")
        XCTAssertTrue(importAgain.exists)
        importAgain.tap()
        let confirm = element("interface.manifest.confirm")
        XCTAssertTrue(confirm.waitForExistence(timeout: 15))
        confirm.tap()

        // 导入后自动打开编辑器审查草稿；先关闭，验证未应用也未授权。
        XCTAssertTrue(element("interface.saveApply").waitForExistence(timeout: 20), "确认导入后应进入草稿编辑器")
        let closeEditor = app.buttons["关闭"].firstMatch
        XCTAssertTrue(closeEditor.waitForExistence(timeout: 10))
        closeEditor.tap()

        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(element("interface.continueDraft").waitForExistence(timeout: 15),
                      "确认导入后应生成可继续编辑的草稿")
        let current = element("interface.current")
        XCTAssertTrue(current.label.contains("原首页"), "导入草稿不应自动应用：\(current.label)")

        backToSettings()
        openPermissionCenterFromSettings()
        XCTAssertTrue(app.staticTexts["还没有授权记录"].waitForExistence(timeout: 10),
                      "导入清单草稿不应自动授予任何权限")

        // 4. 回到工坊继续草稿 → 在编辑器点击「保存并应用」→ 触发权限确认 → 允许后生效。
        backToSettings()
        let entry = scrollTo("settings.interface")
        entry.tap()
        let continueDraft = element("interface.continueDraft")
        XCTAssertTrue(continueDraft.waitForExistence(timeout: 15))
        continueDraft.tap()

        let saveApply = scrollTo("interface.saveApply")
        XCTAssertTrue(saveApply.exists)
        saveApply.tap()

        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15),
                      "编辑器内保存并应用含能力的清单草稿时应弹出权限确认")
        let allowAll = scrollTo("capability.allowAll")
        XCTAssertTrue(allowAll.exists)
        allowAll.tap()

        let editorMessage = element("interface.message")
        XCTAssertTrue(editorMessage.waitForExistence(timeout: 15), "允许后编辑器应提示应用成功")
        XCTAssertTrue(editorMessage.label.contains("已保存并应用"), "实际提示：\(editorMessage.label)")
        app.buttons["关闭"].firstMatch.tap()

        tapTab("发现")
        XCTAssertTrue(element("interface.openStudio").waitForExistence(timeout: 20),
                      "授权并应用清单草稿后发现页应切换为声明式界面")
        XCTAssertFalse(element("interface.degraded").exists, "已授权应用的清单界面不应降级")
    }

    func testMixedCapabilitiesBatchAndCancelConsistency() throws {
        launchIsolated()
        seedText("""
        {
          "schemaVersion": 3,
          "id": "user.mixed",
          "name": "双能力文本",
          "main": {
            "root": "home",
            "interfaces": [
              {
                "id": "home",
                "name": "首页",
                "nodes": [
                  { "id": "node-header", "kind": "header", "title": "双能力文本" }
                ]
              }
            ],
            "capabilities": [
              { "id": "capA", "kind": "network", "target": "a.example", "purpose": "读取封面甲" },
              { "id": "capB", "kind": "network", "target": "b.example", "purpose": "读取目录乙" }
            ],
            "scripts": [],
            "manifests": []
          },
          "look": {},
          "network": []
        }
        """)
        app.launch()
        openStudio()

        // 1. 逐项选「允许这一次」后点「取消」：不写入任何授权记录，也不应用。
        let apply1 = scrollTo("interface.apply.user.mixed")
        XCTAssertTrue(apply1.exists, "工坊里应能看到「双能力文本」应用按钮")
        apply1.tap()
        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        let allowOnceA = scrollTo("capability.allowOnce.capA")
        XCTAssertTrue(allowOnceA.exists)
        allowOnceA.tap()
        let cancelBtn = scrollTo("capability.cancel")
        XCTAssertTrue(cancelBtn.exists)
        cancelBtn.tap()

        backToSettings()
        openPermissionCenterFromSettings()
        XCTAssertTrue(app.staticTexts["还没有授权记录"].waitForExistence(timeout: 10),
                      "取消权限弹窗后不应写入任何暂存授权")

        // 2. 先选「始终允许」capA，再点「全部拒绝」：两项均被拒绝，capA 不残留允许。
        backToSettings()
        scrollTo("settings.interface").tap()
        scrollTo("interface.apply.user.mixed").tap()
        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        let allowAlwaysA = scrollTo("capability.allowAlways.capA")
        XCTAssertTrue(allowAlwaysA.exists)
        allowAlwaysA.tap()
        let denyAll = scrollTo("capability.denyAll")
        XCTAssertTrue(denyAll.exists)
        denyAll.tap()

        app.swipeDown()
        app.swipeDown()
        let status = element("interface.status")
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.label.contains("已拒绝"))

        backToSettings()
        openPermissionCenterFromSettings()
        XCTAssertTrue(textContaining("denied · capA").waitForExistence(timeout: 10), "全部拒绝应覆盖已暂存的 capA")
        XCTAssertTrue(textContaining("denied · capB").waitForExistence(timeout: 10), "全部拒绝应记录 capB")

        // 3. 先选「允许这一次」capA，再点批量允许：成功应用；capA 按单次消费不升为长期，capB 为长期允许。
        backToSettings()
        scrollTo("settings.interface").tap()
        scrollTo("interface.apply.user.mixed").tap()
        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        scrollTo("capability.allowOnce.capA").tap()
        scrollTo("capability.allowAll").tap()

        app.swipeDown()
        app.swipeDown()
        let appliedStatus = element("interface.status")
        XCTAssertTrue(appliedStatus.waitForExistence(timeout: 15))
        XCTAssertTrue(appliedStatus.label.contains("已应用"), "批量允许后应成功应用：\(appliedStatus.label)")

        backToSettings()
        openPermissionCenterFromSettings()
        XCTAssertTrue(scrollTo("permission.revoke.capB").exists, "capB 应为当前长期授权")
        XCTAssertFalse(element("permission.revoke.capA").exists, "capA 为单次授权并在应用时消耗，不应升为长期授权")
    }

    func testRealPreviewZeroSideEffectsAndRenderIsolation() throws {
        launchIsolated()
        app.launchEnvironment["NK_INTERFACE_TRACE_RUNS"] = "1"
        seedManifest("""
        {
          "schemaVersion": 1,
          "name": "隔离测试清单B",
          "manifests": [
            {
              "id": "source.isob",
              "kind": "source",
              "name": "隔离源乙",
              "version": "1.0.0",
              "main": "主层描述",
              "look": "次层描述",
              "capabilities": [
                { "id": "netB", "kind": "network", "target": "b.example", "purpose": "乙拉取目录" }
              ]
            }
          ]
        }
        """)
        seedText("""
        {
          "schemaVersion": 3,
          "id": "user.previewlive",
          "name": "预览对照文本",
          "main": {
            "root": "home",
            "interfaces": [
              {
                "id": "home",
                "name": "首页",
                "nodes": [
                  { "id": "node-header", "kind": "header", "title": "预览对照文本" },
                  { "id": "node-live", "kind": "scriptValue", "script": "return { text: 'A-live' };" },
                  { "id": "node-grid", "kind": "posterGrid", "data": { "source": "all", "filters": [], "sort": "recent", "fields": ["title"], "limit": 2 } }
                ]
              }
            ],
            "capabilities": [
              { "id": "capLive", "kind": "data", "purpose": "读取展示数据" }
            ],
            "scripts": [],
            "manifests": []
          },
          "look": {},
          "network": []
        }
        """)
        app.launch()
        openStudio()

        // 1. Real SwiftUI Preview (`interactive == false`) + rotation redraws: 0 script runs, 0 grants.
        let editBtn = scrollTo("interface.edit.user.previewlive")
        XCTAssertTrue(editBtn.exists, "工坊应显示预览对照文本的编辑按钮")
        editBtn.tap()

        let previewScript = element("interface.script.node-live")
        XCTAssertTrue(previewScript.waitForExistence(timeout: 15), "预览应显示脚本节点")
        XCTAssertTrue(previewScript.label.contains("预览模式不运行脚本"), "预览不得运行脚本")
        XCTAssertEqual(previewScript.value as? String, "0", "预览脚本真实执行计数应为 0")

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(previewScript.waitForExistence(timeout: 10))
        XCTAssertEqual(previewScript.value as? String, "0", "横屏重绘后预览脚本执行计数仍应为 0")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(previewScript.waitForExistence(timeout: 10))
        XCTAssertEqual(previewScript.value as? String, "0", "竖屏重绘后预览脚本执行计数仍应为 0")

        closeTideStudioSheet("编辑界面文本", in: app)
        XCTAssertTrue(app.navigationBars["界面主题与编排"].waitForExistence(timeout: 10))
        backToSettings()
        openPermissionCenterFromSettings()
        XCTAssertTrue(app.staticTexts["还没有授权记录"].waitForExistence(timeout: 10),
                      "预览与旋转不应产生任何授权记录")

        // 2. Positive control: apply (`interactive == true`) -> script runs exactly once (`value == "1"`).
        backToSettings()
        scrollTo("settings.interface").tap()
        scrollTo("interface.apply.user.previewlive").tap()
        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        scrollTo("capability.allowAlways.capLive").tap()

        tapTab("发现")
        XCTAssertTrue(element("interface.openStudio").waitForExistence(timeout: 20))
        let liveScript = element("interface.script.node-live")
        XCTAssertTrue(liveScript.waitForExistence(timeout: 15), "已应用页应渲染脚本节点")
        XCTAssertTrue(liveScript.label.contains("A-live"), "已应用页应运行真实脚本输出 A-live")
        XCTAssertEqual(liveScript.value as? String, "1", "已应用页脚本应恰好执行 1 次")
        XCTAssertFalse(element("interface.degraded").exists, "已授权时不应降级")

        // 3. Mutate an unrelated text B's authorization while A remains mounted:
        // process-wide counter must stay "1" (proving A was neither rebuilt nor re-executed).
        element("interface.openStudio").tap()
        XCTAssertTrue(element("interface.current").waitForExistence(timeout: 15))
        let importB = scrollTo("interface.importManifest")
        XCTAssertTrue(importB.exists)
        importB.tap()
        let confirmB = element("interface.manifest.confirm")
        XCTAssertTrue(confirmB.waitForExistence(timeout: 15))
        confirmB.tap()
        let saveApplyB = scrollTo("interface.saveApply")
        XCTAssertTrue(saveApplyB.exists)
        saveApplyB.tap()
        XCTAssertTrue(app.navigationBars["权限确认"].waitForExistence(timeout: 15))
        let denyB = scrollTo("capability.denyAll")
        XCTAssertTrue(denyB.exists)
        denyB.tap()
        // Close editor and Studio sheet, returning to mounted A.
        XCTAssertTrue(app.navigationBars["权限确认"].waitForNonExistence(timeout: 10))
        closeTideStudioSheet("编辑界面文本", in: app)
        closeTideStudioSheet("界面主题与编排", in: app)

        XCTAssertTrue(liveScript.waitForExistence(timeout: 15) && liveScript.isHittable)
        XCTAssertTrue(liveScript.label.contains("A-live"), "更改 B 权限后 A 展示结果应保持不变")
        XCTAssertEqual(liveScript.value as? String, "1", "更改 B 权限后 A 跨重建计数仍应为 1（未重建、未重跑）")

        // 4. Revoking A's own capability invalidates A and displays degraded banner.
        openSettings()
        backToSettings()
        openPermissionCenterFromSettings()
        let revokeBtn = scrollTo("permission.revoke.capLive")
        XCTAssertTrue(revokeBtn.exists)
        revokeBtn.tap()
        tapTab("发现")
        XCTAssertTrue(element("interface.degraded").waitForExistence(timeout: 20),
                      "撤销当前版本权限后已应用页应立即降级")
    }
}
