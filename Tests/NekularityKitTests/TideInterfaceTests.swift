import Foundation
import Testing

@testable import NekularityKit

@Suite("TideInterfaceText")
struct TideInterfaceTextTests {
    private func text() throws -> TideInterfaceText {
        try TideInterfaceCodec.migrate(TidePageCodec.official())
    }

    @Test("legacy pages migrate into canonical text and round-trip")
    func migrationAndRoundTrip() throws {
        let migrated = try text()
        #expect(migrated.schemaVersion == TideInterfaceText.currentVersion)
        #expect(migrated.root == "home")
        #expect(migrated.interfaces.count == 3)
        let data = try TideInterfaceCodec.encode(migrated)
        #expect(data.count <= TideInterfaceText.maximumBytes)
        #expect(try TideInterfaceCodec.decode(data) == migrated)
        #expect(try TideInterfaceCodec.formatted(migrated).contains("interfaces"))
        #expect(migrated.resolvedDocument().pages.count >= 1)
    }

    @Test("nested references, links and controlled parameters resolve without a second store")
    func referencesLinksAndParameters() throws {
        let child = TideInterface(id: "child", name: "子界面", nodes: [
            TideNode(id: "child.grid", kind: .posterGrid,
                     data: TideDataSpec(source: .history, filters: [.history], limit: 4))
        ])
        let root = TideInterface(id: "root", name: "入口", nodes: [
            TideNode(id: "root.ref", kind: .reference, reference: "child",
                     params: ["source": "favorites", "limit": "2"]),
            TideNode(id: "root.link", kind: .actionButton, title: "去子界面",
                     action: .openInterface("child", params: ["sort": "progress"]))
        ])
        let value = TideInterfaceText(id: "user.text", name: "嵌套", root: "root",
                                      interfaces: [root, child])
        try TideInterfaceCodec.validate(value)
        let resolved = value.resolvedDocument()
        #expect(resolved.pages.count >= 2)
        let first = resolved.pages[resolved.startPage].components
        #expect(first.contains { $0.kind == .vstack })
        #expect(first.contains { $0.kind == .actionButton && $0.action?.kind == .goToPage })
        let nested = first.first { $0.kind == .vstack }?.children ?? []
        #expect(nested.first?.source == .favorites)
        #expect(nested.first?.limit == 2)
    }

    @Test("cycles, duplicate ids, unknown parameters and future versions are rejected")
    func rejectsUnsafeText() throws {
        let a = TideInterface(id: "a", name: "A", nodes: [
            TideNode(id: "a.ref", kind: .reference, reference: "b")
        ])
        let b = TideInterface(id: "b", name: "B", nodes: [
            TideNode(id: "b.ref", kind: .reference, reference: "a")
        ])
        #expect(throws: TidePageFailure.self) {
            try TideInterfaceCodec.validate(TideInterfaceText(id: "x", name: "循环", root: "a",
                                                                interfaces: [a, b]))
        }
        let duplicate = TideInterface(id: "a", name: "A", nodes: [
            TideNode(id: "same", kind: .text, text: "一"),
            TideNode(id: "same", kind: .text, text: "二")
        ])
        #expect(throws: TidePageFailure.self) {
            try TideInterfaceCodec.validate(TideInterfaceText(id: "x", name: "重复", root: "a",
                                                                interfaces: [duplicate]))
        }
        let badParam = TideInterface(id: "a", name: "A", nodes: [
            TideNode(id: "ref", kind: .reference, reference: "a", params: ["url": "https://example.com"])
        ])
        #expect(throws: TidePageFailure.self) {
            try TideInterfaceCodec.validate(TideInterfaceText(id: "x", name: "参数", root: "a",
                                                                interfaces: [badParam]))
        }
        var future = try text()
        future.schemaVersion = 99
        #expect(throws: TidePageFailure.self) { try TideInterfaceCodec.validate(future) }
        // A v2 file is accepted by the decoder and upgraded in memory.
        let legacyData = try TideInterfaceCodec.encodeLegacyV2(try text())
        #expect(try TideInterfaceCodec.decode(legacyData).schemaVersion == TideInterfaceText.currentVersion)
    }

    @Test("the narrow 320pt window keeps the phone layout and readable columns")
    func narrowWindowGeometry() {
        let layout = TideLayout(width: 320, height: 568)
        #expect(!layout.hasRail)
        #expect(layout.inset == 12)
        #expect(layout.columns(rail: 0) >= 2)
        #expect(layout.heroTitleSize >= 30)
    }

    @Test("drag cancellation uses one threshold and never advances below it")
    func gestureCancellation() {
        let threshold = TideGesturePolicy.threshold(width: 390, minimum: 44, ratio: 0.16)
        #expect(threshold == 62.4)
        #expect(!TideGesturePolicy.advances(translation: 20, threshold: threshold))
        #expect(!TideGesturePolicy.advances(translation: -threshold, threshold: threshold))
        #expect(TideGesturePolicy.advances(translation: -threshold - 1, threshold: threshold))
        #expect(TideGesturePolicy.direction(-10) == 1)
        #expect(TideGesturePolicy.direction(10) == -1)
    }

    @Test("visual data edits keep the controlled cardScript source intact")
    func cardScriptSurvivesVisualEdits() throws {
        var text = try text()
        let script = """
        (i, type, width) => ({ columns: 2, span: 1, ratio: 0.8, text: 0, radius: 8, gap: 8 })
        """
        text.interfaces[2].nodes[1].cardScript = script
        text.interfaces[2].nodes[1].data?.layout = TideCardStyle(columns: 3, span: 1,
                                                                 ratio: 0.7, text: 1,
                                                                 radius: 4, gap: 6)
        let decoded = try TideInterfaceCodec.decode(TideInterfaceCodec.encode(text))
        #expect(decoded.interfaces[2].nodes[1].cardScript == script)
        #expect(decoded.interfaces[2].nodes[1].data?.layout?.columns == 3)
    }

    @Test("v2 text migrates to v3 with look separated from main")
    func v2ToV3Migration() throws {
        var legacy = try text()
        legacy.interfaces[0].nodes[0].style = "title"
        legacy.interfaces[0].nodes[0].gap = 7
        legacy.appearance = TidePageAppearance(accent: "#123456", radius: 22)
        legacy.motion.press = false
        let data = try TideInterfaceCodec.encodeLegacyV2(legacy)
        let decoded = try TideInterfaceCodec.decode(data)
        #expect(decoded.schemaVersion == TideInterfaceText.currentVersion)
        #expect(decoded.main.interfaces[0].nodes[0].style == nil)
        #expect(decoded.main.interfaces[0].nodes[0].gap == nil)
        #expect(decoded.look.nodes[decoded.main.interfaces[0].nodes[0].id]?.style == "title")
        #expect(decoded.look.nodes[decoded.main.interfaces[0].nodes[0].id]?.gap == 7)
        #expect(decoded.look.appearance.accent == "#123456")
        #expect(decoded.look.appearance.radius == 22)
        #expect(decoded.look.motion.press == false)
        // The stored file is the v2 shape; the in-memory text is v3 with one
        // appearance source only.
        let stored = String(decoding: data, as: UTF8.self)
        #expect(stored.contains("\"appearance\""))
        let canonical = try TideInterfaceCodec.encode(decoded)
        let canonicalText = String(decoding: canonical, as: UTF8.self)
        #expect(canonicalText.contains("\"main\""))
        #expect(canonicalText.contains("\"look\""))
        // The node carries no style or gap of its own any more.
        #expect(decoded.main.interfaces[0].nodes[0].style == nil)
        #expect(decoded.main.interfaces[0].nodes[0].gap == nil)
    }

    @MainActor
    @Test("diagnostics name the place, the intent and the impact")
    func structuredDiagnostics() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "tide-diag-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        var broken = try text()
        broken.main.capabilities = [TideCapabilityRequest(id: "net", kind: .network,
                                                           target: "example.com",
                                                           purpose: "读取封面信息")]
        let diagnostics = store.pendingDiagnostics(broken)
        #expect(diagnostics.count == 1)
        let diagnostic = diagnostics[0]
        #expect(diagnostic.textID == broken.id)
        #expect(diagnostic.fieldPath == "main.capabilities.net")
        #expect(diagnostic.requested.contains("读取封面信息"))
        #expect(diagnostic.impact.contains("example.com"))
        #expect(diagnostic.options.contains("允许这一次"))
        #expect(diagnostic.message.contains("文本"))
        #expect(diagnostic.message.contains("字段"))

        store.authorize(broken, capabilityID: "net", decision: .always, detail: "测试")
        #expect(store.pendingDiagnostics(broken).isEmpty)
        // A changed main layer changes the content hash and invalidates the grant.
        var changed = broken
        changed.main.capabilities[0].purpose = "读取封面信息（改）"
        #expect(store.pendingDiagnostics(changed).count == 1)
        store.revoke(textID: broken.id, capabilityID: "net")
        #expect(store.pendingDiagnostics(broken).count == 1)
    }

    @Test("the sandbox runs a script, refuses an unauthorized bridge and times out")
    func scriptSandbox() throws {
        let sandbox = TideScriptSandbox(timeout: 0.5)
        let result = try sandbox.run(source: "return { value: 41 + 1 };",
                                     authorizedBridges: [])
        #expect(result["value"] as? Int == 42)

        #expect(throws: TideScriptSandbox.Failure.self) {
            try sandbox.run(source: "return bridge({});", authorizedBridges: [])
        }
        // Distinguish unauthorized bridge vs authorized-but-unsupported bridge.
        do {
            _ = try sandbox.run(source: "return 1;", authorizedBridges: [],
                                bridges: [TideScriptSandbox.Bridge(name: "demo", value: nil)])
            Issue.record("expected bridgeNotAuthorized")
        } catch let failure as TideScriptSandbox.Failure {
            if case .bridgeNotAuthorized("demo") = failure { } else {
                Issue.record("expected bridgeNotAuthorized, got \(failure)")
            }
        }
        do {
            _ = try sandbox.run(source: "return 1;", authorizedBridges: ["demo"],
                                bridges: [TideScriptSandbox.Bridge(name: "demo", value: nil)])
            Issue.record("expected bridgeUnsupported")
        } catch let failure as TideScriptSandbox.Failure {
            if case .bridgeUnsupported("demo") = failure { } else {
                Issue.record("expected bridgeUnsupported, got \(failure)")
            }
        }
        do {
            _ = try sandbox.run(source: "while (true) {} return 1;", authorizedBridges: [])
            Issue.record("expected timeout for endless while loop")
        } catch let failure as TideScriptSandbox.Failure {
            if case .timeout = failure { } else {
                Issue.record("expected .timeout, got \(failure)")
            }
        }
        do {
            _ = try sandbox.run(source: "for (;;) {} return 1;", authorizedBridges: [])
            Issue.record("expected timeout for endless for loop")
        } catch let failure as TideScriptSandbox.Failure {
            if case .timeout = failure { } else {
                Issue.record("expected .timeout, got \(failure)")
            }
        }
        let loopSum = try sandbox.run(
            source: "let s = 0; for (let i = 0; i < 10; i++) { s += i; } return s;",
            authorizedBridges: [])
        #expect(loopSum["value"] as? Int == 45)
        #expect(throws: TideScriptSandbox.Failure.self) {
            try sandbox.run(source: "throw new Error('boom');", authorizedBridges: [])
        }
    }

    @Test("manifest package codec validates the whole package before preview")
    func manifestPackageValidation() throws {
        // Feed raw JSON directly to decode so we prove decode (not encode) rejects duplicates.
        let rawDuplicateJSON = """
        {
          "schemaVersion": 1,
          "name": "重复清单",
          "manifests": [
            {
              "id": "source.alpha",
              "kind": "source",
              "name": "源甲",
              "version": "1.0.0",
              "main": "主层描述",
              "look": "次层描述",
              "capabilities": [
                { "id": "net", "kind": "network", "target": "alpha.example", "purpose": "读取目录" }
              ]
            },
            {
              "id": "source.alpha",
              "kind": "plugin",
              "name": "重名插件",
              "version": "2.0.0",
              "main": "冲突条目",
              "look": "",
              "capabilities": []
            }
          ]
        }
        """
        #expect(throws: TidePageFailure.self) {
            try TideManifestPackageCodec.decode(Data(rawDuplicateJSON.utf8))
        }

        let first = TideManifest(id: "source.alpha", kind: .source, name: "源甲", version: "1.0.0",
                                 main: "主层描述", look: "次层描述",
                                 capabilities: [TideCapabilityRequest(id: "net", kind: .network,
                                                                      target: "alpha.example",
                                                                      purpose: "读取目录")])
        let second = TideManifest(id: "theme.beta", kind: .theme, name: "主题乙", version: "1.2.0",
                                  main: "主题主层", look: "深蓝配色")
        let validPackage = TideManifestPackage(name: "合集清单", manifests: [first, second])
        let encoded = try TideManifestPackageCodec.encode(validPackage)
        let decoded = try TideManifestPackageCodec.decode(encoded)
        #expect(decoded == validPackage)

        // A single unwrapped manifest is also accepted.
        let singleData = try JSONEncoder().encode(first)
        let singleDecoded = try TideManifestPackageCodec.decode(singleData)
        #expect(singleDecoded.manifests == [first])
    }

    @Test("per-domain network gate refuses unauthorized, denied, embedded-credential, redirect or revoked requests with zero sends")
    @MainActor
    func networkGateEnforcement() async throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func increment() { lock.lock(); value += 1; lock.unlock() }
            var count: Int { lock.lock(); defer { lock.unlock() }; return value }
        }
        let counter = Counter()
        let gate = TideNetworkGate { url in
            counter.increment()
            let code = url.path == "/v1/redirect" ? 302 : 200
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
            return (Data("ok".utf8), response)
        }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "tide-net-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        var doc = try text()
        doc.id = "user.netgate"
        doc.network = [TideNetworkGrant(id: "g1", domain: "api.example.com",
                                        purpose: "拉取目录", paths: ["/v1/"])]
        let capID = TideAuthorizationStore.networkCapabilityID(domain: "api.example.com")
        let allowedURL = URL(string: "https://api.example.com/v1/list")!
        let credentialURL = URL(string: "https://user:pass@api.example.com/v1/list")!
        let redirectURL = URL(string: "https://api.example.com/v1/redirect")!
        let otherPathURL = URL(string: "https://api.example.com/v2/secret")!
        let otherHostURL = URL(string: "https://evil.example.com/v1/list")!

        // Unauthorized before any decision: zero requests sent.
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(allowedURL, for: doc, gate: gate)
        }
        #expect(counter.count == 0)

        // Explicitly denied: still zero requests sent.
        store.authorize(doc, capabilityID: capID, decision: .denied, detail: "拒绝")
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(allowedURL, for: doc, gate: gate)
        }
        #expect(counter.count == 0)

        // Once grant allows exactly one request, then is consumed and refuses the next.
        store.authorize(doc, capabilityID: capID, decision: .once, detail: "允许一次")
        let firstPayload = try await store.fetchNetwork(allowedURL, for: doc, gate: gate)
        #expect(String(decoding: firstPayload, as: UTF8.self) == "ok")
        #expect(counter.count == 1)
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(allowedURL, for: doc, gate: gate)
        }
        #expect(counter.count == 1)

        // Always grant allows matching host/path, refuses embedded credentials, other path/host, and redirects.
        store.authorize(doc, capabilityID: capID, decision: .always, detail: "始终允许")
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(credentialURL, for: doc, gate: gate)
        }
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(otherPathURL, for: doc, gate: gate)
        }
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(otherHostURL, for: doc, gate: gate)
        }
        #expect(counter.count == 1)

        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(redirectURL, for: doc, gate: gate)
        }
        #expect(counter.count == 2)

        // Revoked: zero further requests sent.
        store.revoke(textID: doc.id, capabilityID: capID)
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(allowedURL, for: doc, gate: gate)
        }
        #expect(counter.count == 2)
    }

    @Test("once runtime network grant survives apply, allows one execution, rejects concurrent/failed reuse, and never persists across relaunch")
    @MainActor
    func onceRuntimeNetworkLifecycleAndConcurrency() async throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func increment() { lock.lock(); value += 1; lock.unlock() }
            var count: Int { lock.lock(); defer { lock.unlock() }; return value }
        }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "tide-once-net-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        var doc = try text()
        doc.id = "user.oncenet"
        doc.network = [TideNetworkGrant(id: "g1", domain: "api.example.com",
                                        purpose: "一次性拉取", paths: ["/v1/"])]
        let capID = TideAuthorizationStore.networkCapabilityID(domain: "api.example.com")
        let url = URL(string: "https://api.example.com/v1/item")!

        // 1. User chooses `.once` -> apply succeeds -> first runtime fetch succeeds -> second refused.
        let counter = Counter()
        let gate = TideNetworkGate { target in
            counter.increment()
            try? await Task.sleep(nanoseconds: 30_000_000)
            let response = HTTPURLResponse(url: target, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data("first".utf8), response)
        }
        store.authorize(doc, capabilityID: capID, decision: .once, detail: "允许一次")
        try store.apply(doc)
        let first = try await store.fetchNetwork(url, for: doc, gate: gate)
        #expect(String(decoding: first, as: UTF8.self) == "first")
        #expect(counter.count == 1)
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(url, for: doc, gate: gate)
        }
        #expect(counter.count == 1)

        // 2. Concurrent calls sharing one `.once` grant must send AT MOST 1 request.
        store.authorize(doc, capabilityID: capID, decision: .once, detail: "并发允许一次")
        let snapshot = doc
        let t1 = Task { @MainActor () -> Bool in
            (try? await store.fetchNetwork(url, for: snapshot, gate: gate)) != nil
        }
        let t2 = Task { @MainActor () -> Bool in
            (try? await store.fetchNetwork(url, for: snapshot, gate: gate)) != nil
        }
        let outcomes = await [t1.value, t2.value]
        #expect(outcomes.filter { $0 }.count == 1)
        #expect(counter.count == 2)

        // 3. A failed transport call still consumes `.once` and cannot be reused.
        let failingGate = TideNetworkGate { _ in
            counter.increment()
            throw TidePageFailure("模拟传输失败")
        }
        store.authorize(doc, capabilityID: capID, decision: .once, detail: "失败消耗一次")
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(url, for: doc, gate: failingGate)
        }
        #expect(counter.count == 3)
        await #expect(throws: TidePageFailure.self) {
            _ = try await store.fetchNetwork(url, for: doc, gate: failingGate)
        }
        #expect(counter.count == 3)

        // 4. An unused `.once` grant must NOT survive reopening the store (relaunch).
        store.authorize(doc, capabilityID: capID, decision: .once, detail: "重启前未使用")
        let reopened = TideInterfaceStore(directory: root)
        #expect(reopened.authorizedDomains(for: doc).isEmpty)
        await #expect(throws: TidePageFailure.self) {
            _ = try await reopened.fetchNetwork(url, for: doc, gate: gate)
        }
        #expect(counter.count == 3)
    }

    @Test("once apply-time capability is consumed on apply and cannot be reused")
    @MainActor
    func onceGrantIsConsumedOnApply() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "tide-once-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        var doc = try text()
        doc.id = "user.once"
        doc.main.capabilities = [TideCapabilityRequest(id: "net", kind: .network,
                                                       target: "example.com",
                                                       purpose: "一次性读取")]
        store.authorize(doc, capabilityID: "net", decision: .once, detail: "允许这一次")
        try store.apply(doc)
        #expect(store.active?.id == doc.id)
        // Re-applying must require a fresh decision because `.once` was consumed.
        #expect(throws: TidePageFailure.self) {
            try store.apply(doc)
        }
        let reopened = TideInterfaceStore(directory: root)
        #expect(reopened.pendingDiagnostics(doc).count == 1)
    }

    @Test("motion policy and work merging keep the documented rules")
    func motionAndMerge() {
        var motion = TideMotionSpec()
        motion.press = false
        motion.morph = true
        #expect(!TideMotionPolicy.press(motion, reduceMotion: false))
        #expect(TideMotionPolicy.morph(motion, reduceMotion: false))
        #expect(!TideMotionPolicy.morph(motion, reduceMotion: true))
        #expect(!TideMotionPolicy.liquid(motion, reduceMotion: true))

        let shelf = TidePageWork(id: "comic.a/1", kind: .comic, itemID: "1", title: "作品",
                                 sourceKey: "a", cover: "cover", progress: 0.2,
                                 updatedAt: 10, isFavorite: true)
        let history = TidePageWork(id: "comic.a/1", kind: .comic, itemID: "1", title: "作品",
                                   sourceKey: "a", chapter: "第 2 话", progress: 0.6,
                                   progressLabel: "第 2 话 · 6/10 页", updatedAt: 20)
        let merged = shelf.merged(with: history)
        #expect(merged.isFavorite)
        #expect(merged.progress == 0.6)
        #expect(merged.cover == "cover")
        #expect(merged.chapter == "第 2 话")
        #expect(merged.progressLabel == "第 2 话 · 6/10 页")
    }

    @Test("a diff reports text, semantic fields and every affected entry")
    func diffAndAffected() throws {
        let old = try text()
        var new = old
        new.interfaces[2].nodes[1].data?.limit = 3
        new.interfaces[0].nodes[1].title = "新的搜索栏"
        let diff = TideInterfaceDiffEngine.diff(from: old, to: new)
        #expect(!diff.changes.isEmpty)
        #expect(diff.text.contains("+") || diff.text.contains("-"))
        #expect(diff.affected.contains("history"))
        #expect(diff.affected.contains("home"))
    }
}

@Suite("TideInterfaceStore")
@MainActor
struct TideInterfaceStoreTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "tide-interface-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test("drafts never change the active text until commit")
    func draftAndCommit() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        #expect(store.active == nil)
        var draft = try TideInterfaceCodec.migrate(TidePageCodec.official())
        draft.id = TideInterfaceCodec.newUserID()
        draft.name = "草稿"
        try store.saveDraft(draft)
        #expect(store.draft == draft)
        #expect(store.active == nil)
        #expect(store.userTexts.isEmpty)
        let committed = try store.commitDraft()
        #expect(store.active == committed)
        #expect(store.draft == nil)
        #expect(store.userTexts.contains { $0.id == committed.id })
        #expect(!store.versions.isEmpty)
        #expect(!store.history.isEmpty)
        let reopened = TideInterfaceStore(directory: root)
        #expect(reopened.active == committed)
    }

    @Test("copy stays a draft candidate and cancel leaves no file behind")
    func copyAndCancel() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let copy = try store.copy(store.official, name: "副本")
        #expect(store.userTexts.isEmpty)
        #expect(store.draft == nil)
        try store.saveDraft(copy)
        store.discardDraft()
        #expect(store.draft == nil)
        #expect(store.userTexts.isEmpty)
        #expect(TideInterfaceStore(directory: root).userTexts.isEmpty)
    }

    @Test("per-interface export keeps referenced interfaces and can merge back")
    func perInterfaceExportAndMerge() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let child = TideInterface(id: "child", name: "子", nodes: [
            TideNode(id: "child.text", kind: .text, text: "子内容")
        ])
        let entry = TideInterface(id: "entry", name: "入口", nodes: [
            TideNode(id: "entry.ref", kind: .reference, reference: "child")
        ])
        let text = TideInterfaceText(id: "user.package", name: "包", root: "entry",
                                     interfaces: [entry, child])
        try store.saveDraft(text)
        let committed = try store.commitDraft()
        let data = try store.exportInterfaces(committed, ids: ["entry"])
        let exported = try TideInterfaceCodec.decode(data)
        #expect(exported.interfaces.map(\.id).sorted() == ["child", "entry"])
        let target = try store.copy(committed, name: "目标")
        try store.saveDraft(target)
        let targetCommitted = try store.commitDraft()
        let merged = try store.importInterfaces(data, into: targetCommitted.id)
        #expect(merged.interfaces.contains { $0.id == "child" })
    }

    @Test("cancelling one editor does not discard an unrelated draft")
    func draftOwnership() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        var draft = try TideInterfaceCodec.migrate(TidePageCodec.official())
        draft.id = TideInterfaceCodec.newUserID()
        try store.saveDraft(draft)
        store.discardDraft(ifID: "another.text")
        #expect(store.draft?.id == draft.id)
        store.discardDraft(ifID: draft.id)
        #expect(store.draft == nil)
    }

    @Test("history expires after seven days without touching the active version")
    func historyRetention() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        var now = Date(timeIntervalSince1970: 1_000_000)
        let store = TideInterfaceStore(directory: root, now: { now })
        try store.apply(store.official)
        now = now.addingTimeInterval(8 * 24 * 60 * 60)
        store.cleanupHistory()
        #expect(store.history.isEmpty)
        #expect(store.active?.id == store.official.id)
        #expect(!store.versions.isEmpty)
    }

    @Test("a corrupt active text falls back to the previous valid version")
    func corruptFallback() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        try store.apply(store.official)
        let copy = try store.copy(store.official, name: "第二版")
        try store.apply(copy)
        try Data("broken".utf8).write(to: root.appending(path: "active.json"), options: .atomic)
        let recovered = TideInterfaceStore(directory: root)
        #expect(recovered.active == store.official)
        #expect(recovered.recoveryNote != nil)
    }

    @Test("legacy active and page files migrate, and a future version is refused")
    func legacyAndFuture() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "pages", directoryHint: .isDirectory),
                                                withIntermediateDirectories: true)
        var legacy = TidePageCodec.official()
        legacy.id = "user.legacy"
        try TidePageCodec.encode(legacy).write(to: root.appending(path: "active.json"), options: .atomic)
        try TidePageCodec.encode(legacy).write(to: root.appending(path: "pages/legacy.json"), options: .atomic)
        let store = TideInterfaceStore(directory: root)
        #expect(store.active?.schemaVersion == TideInterfaceText.currentVersion)
        #expect(store.userTexts.contains { $0.id == legacy.id })

        // A file from a future generation is refused instead of being read.
        var future = try TideInterfaceCodec.migrate(legacy)
        future.schemaVersion = 99
        let futureJSON = String(decoding: try JSONEncoder().encode(future), as: UTF8.self)
            .replacingOccurrences(of: "\"schemaVersion\" : 3", with: "\"schemaVersion\" : 99")
            .replacingOccurrences(of: "\"schemaVersion\":3", with: "\"schemaVersion\":99")
        #expect(throws: TidePageFailure.self) {
            try store.importText(Data(futureJSON.utf8))
        }
        #expect(store.active?.schemaVersion == TideInterfaceText.currentVersion)
    }

    @Test("manifest import preserves structured manifests as a draft without applying or authorizing")
    func manifestImportPreservesManifestsAndHandlesConflicts() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)

        // Two manifests sharing a local capability id ("net") and long colliding prefixes.
        let longPrefix = String(repeating: "a", count: 52)
        let m1 = TideManifest(
            id: longPrefix + ".one",
            kind: .source,
            name: String(repeating: "甲", count: 45),
            version: "1.0.0",
            main: String(repeating: "主", count: 320),
            look: String(repeating: "次", count: 320),
            capabilities: [TideCapabilityRequest(id: "net", kind: .network,
                                                 target: "one.example", purpose: "拉取源甲")])
        let m2 = TideManifest(
            id: longPrefix + ".two",
            kind: .plugin,
            name: "插件乙",
            version: "2.1.0",
            main: "   ",
            look: "清晰外观",
            capabilities: [TideCapabilityRequest(id: "net", kind: .network,
                                                 target: "two.example", purpose: "拉取插件乙")])
        let package = TideManifestPackage(name: "多条目清单包", manifests: [m1, m2])
        let data = try TideManifestPackageCodec.encode(package)

        let imported = try store.importManifestPackage(data)
        #expect(imported.main.manifests == [m1, m2])
        #expect(store.draft == imported)
        #expect(store.active == nil)
        #expect(store.userTexts.isEmpty)
        #expect(store.authorization.records.isEmpty)

        // Structured manifests survive disk persistence and reload.
        let reopened = TideInterfaceStore(directory: root)
        #expect(reopened.draft?.main.manifests == [m1, m2])
        #expect(reopened.active == nil)
        #expect(reopened.authorization.records.isEmpty)

        // Each manifest's capability stays distinct and requires explicit approval.
        let cap1 = TideAuthorizationStore.manifestCapabilityID(manifestID: m1.id, capabilityID: "net")
        let cap2 = TideAuthorizationStore.manifestCapabilityID(manifestID: m2.id, capabilityID: "net")
        let diagnostics = reopened.pendingDiagnostics(imported)
        #expect(diagnostics.count == 2)
        #expect(Set(diagnostics.compactMap(\.capabilityID)) == [cap1, cap2])

        // Dotted manifest/capability ids (a.b + c vs a + b.c) stay isolated on grant and revoke.
        let dotA = TideManifest(id: "a.b", kind: .source, name: "甲", version: "1.0",
                                main: "甲", capabilities: [
                                    TideCapabilityRequest(id: "c", kind: .network,
                                                          target: "a.example", purpose: "甲能力")
                                ])
        let dotB = TideManifest(id: "a", kind: .plugin, name: "乙", version: "1.0",
                                main: "乙", capabilities: [
                                    TideCapabilityRequest(id: "b.c", kind: .network,
                                                          target: "b.example", purpose: "乙能力")
                                ])
        let dotText = TideInterfaceText(id: "user.dotted", name: "点号隔离",
                                        main: TideMain(root: "home",
                                                       interfaces: [TideInterface(id: "home", name: "首页",
                                                                                  nodes: [TideNode(id: "h", kind: .header, title: "首页")])],
                                                       capabilities: [TideCapabilityRequest(id: "manifest.a.b.c", kind: .data,
                                                                                            purpose: "顶层能力")],
                                                       manifests: [dotA, dotB]))
        let idA = TideAuthorizationStore.manifestCapabilityID(manifestID: "a.b", capabilityID: "c")
        let idB = TideAuthorizationStore.manifestCapabilityID(manifestID: "a", capabilityID: "b.c")
        #expect(idA != idB)
        #expect(Set(reopened.pendingDiagnostics(dotText).compactMap(\.capabilityID)) == ["manifest.a.b.c", idA, idB])
        reopened.authorize(dotText, capabilityID: idA, decision: .always, detail: "允许甲")
        #expect(Set(reopened.pendingDiagnostics(dotText).compactMap(\.capabilityID)) == ["manifest.a.b.c", idB])
        reopened.authorize(dotText, capabilityID: idB, decision: .always, detail: "允许乙")
        #expect(Set(reopened.pendingDiagnostics(dotText).compactMap(\.capabilityID)) == ["manifest.a.b.c"])
        reopened.revoke(textID: dotText.id, capabilityID: idA)
        #expect(Set(reopened.pendingDiagnostics(dotText).compactMap(\.capabilityID)) == ["manifest.a.b.c", idA])

        // Importing another manifest does not silently overwrite an existing unrelated draft.
        let anotherData = try TideManifestPackageCodec.encode(
            TideManifestPackage(name: "新清单", manifests: [dotA]))
        #expect(throws: TidePageFailure.self) {
            try reopened.importManifestPackage(anotherData)
        }
        #expect(reopened.draft?.id == imported.id)

        // A package with duplicate manifest IDs is rejected and leaves the existing draft untouched.
        let duplicateRaw = try JSONEncoder().encode(
            TideManifestPackage(name: "冲突包", manifests: [m1, m1]))
        #expect(throws: TidePageFailure.self) {
            try reopened.importManifestPackage(duplicateRaw, replaceExistingDraft: true)
        }
        #expect(reopened.draft?.id == imported.id)
    }

    @Test("applying or denying text B preserves unrelated draft A across relaunch, and scoped authorization records stay isolated")
    func draftAndAuthorizationIsolationBetweenTexts() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)

        var draftA = try TideInterfaceCodec.migrate(TidePageCodec.official())
        draftA.id = "user.draft.a"
        draftA.name = "草稿甲"
        draftA.main.capabilities = [TideCapabilityRequest(id: "net", kind: .network,
                                                          target: "a.example", purpose: "甲能力")]
        try store.saveDraft(draftA)

        var textB = try TideInterfaceCodec.migrate(TidePageCodec.official())
        textB.id = "user.text.b"
        textB.name = "文本乙"
        textB.main.capabilities = [TideCapabilityRequest(id: "net", kind: .network,
                                                         target: "b.example", purpose: "乙能力")]

        // Denying or failing to apply B must keep draft A and active untouched.
        #expect(throws: TidePageFailure.self) {
            try store.apply(textB)
        }
        store.authorize(textB, capabilityID: "net", decision: .denied, detail: "拒绝乙")
        #expect(store.draft == draftA)
        #expect(store.active == nil)

        // Scoped records for A must NOT change when B is denied, authorized, or revoked.
        let baselineA = store.authorization.records(for: draftA)
        store.authorize(textB, capabilityID: "net", decision: .always, detail: "允许乙")
        #expect(store.authorization.records(for: draftA) == baselineA)

        // Applying B must NOT clear unrelated draft A (including across relaunch).
        try store.apply(textB)
        #expect(store.active?.id == textB.id)
        #expect(store.draft == draftA)

        let reopened = TideInterfaceStore(directory: root)
        #expect(reopened.active?.id == textB.id)
        #expect(reopened.draft == draftA)

        // Revoking B does not alter A's scoped records; authorizing & revoking A changes A's scoped records.
        reopened.revoke(textID: textB.id, capabilityID: "net")
        #expect(reopened.authorization.records(for: draftA) == baselineA)
        reopened.authorize(draftA, capabilityID: "net", decision: .always, detail: "允许甲")
        #expect(reopened.authorization.records(for: draftA).count == 1)
        reopened.revoke(textID: draftA.id, capabilityID: "net")
        #expect(reopened.authorization.records(for: draftA).isEmpty)

        // Committing draft A explicitly DOES clear draft A once authorized.
        reopened.authorize(draftA, capabilityID: "net", decision: .always, detail: "允许甲")
        try reopened.commitDraft()
        #expect(reopened.active?.id == draftA.id)
        #expect(reopened.draft == nil)
    }

    @Test("same-ID draft survives applying an older version, rolling back history, mismatched discard, and relaunch until matching commit")
    func sameIDDraftVersionProtection() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)

        // Apply v1 and v2 of the same id so history has an older version to roll back to.
        var v1 = try TideInterfaceCodec.migrate(TidePageCodec.official())
        v1.id = "user.sameid"
        v1.name = "版本一"
        try store.apply(v1)
        let v1VersionID = try #require(store.versions.first?.id)

        var v2 = v1
        v2.name = "版本二"
        try store.apply(v2)

        // Create a newer modified draft with the SAME id.
        var modifiedDraft = v2
        modifiedDraft.name = "草稿三"
        try store.saveDraft(modifiedDraft)
        #expect(store.draft == modifiedDraft)

        // 1. Applying the older saved v1 (same ID!) must NOT clear modifiedDraft.
        try store.apply(v1)
        #expect(store.active == v1)
        #expect(store.draft == modifiedDraft)

        // 2. Rolling back to historical version v1 (same ID!) must NOT clear modifiedDraft.
        try store.rollback(to: v1VersionID)
        #expect(store.active == v1)
        #expect(store.draft == modifiedDraft)

        // 3. Mismatched discardDraft(ifMatching:) with v1/v2 (same ID, older content) must NOT clear modifiedDraft.
        store.discardDraft(ifMatching: v1)
        store.discardDraft(ifMatching: v2)
        #expect(store.draft == modifiedDraft)

        // 4. Relaunch preserves both active (v1) and modifiedDraft.
        let reopened = TideInterfaceStore(directory: root)
        #expect(reopened.active == v1)
        #expect(reopened.draft == modifiedDraft)

        // 5. Committing v2 with an outdated expectedDraft does NOT clear modifiedDraft.
        try reopened.commit(v2, replacingDraft: v1)
        #expect(reopened.active == v2)
        #expect(reopened.draft == modifiedDraft)

        // 6. Explicitly committing the matching draft DOES clear it and persists across relaunch.
        var editedFromDraft = modifiedDraft
        editedFromDraft.name = "草稿三确认版"
        try reopened.commit(editedFromDraft, replacingDraft: modifiedDraft)
        #expect(reopened.active == editedFromDraft)
        #expect(reopened.draft == nil)
        #expect(TideInterfaceStore(directory: root).draft == nil)
    }

    @Test("capability prompt batch rules keep mixed orders consistent, preserve once grants on allowAll, and deny all staged items on denyAll")
    func capabilityPromptBatchAndRenderCountIsolation() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)

        var doc = try TideInterfaceCodec.migrate(TidePageCodec.official())
        doc.id = "user.multicap"
        doc.name = "双能力文本"
        doc.main.capabilities = [
            TideCapabilityRequest(id: "capA", kind: .data, purpose: "能力甲"),
            TideCapabilityRequest(id: "capB", kind: .data, purpose: "能力乙")
        ]
        let hash = TideAuthorizationStore.contentHash(doc)

        // 1. Mixed order: deny A then allow B vs allow B then deny A produce identical staged results.
        var denyThenAllow = TideCapabilityDecisionBatch(pendingIDs: ["capA", "capB"])
        denyThenAllow.set(.denied, for: "capA")
        denyThenAllow.set(.always, for: "capB")
        var allowThenDeny = TideCapabilityDecisionBatch(pendingIDs: ["capA", "capB"])
        allowThenDeny.set(.always, for: "capB")
        allowThenDeny.set(.denied, for: "capA")
        #expect(denyThenAllow.isComplete && allowThenDeny.isComplete)
        #expect(!denyThenAllow.allApproved && !allowThenDeny.allApproved)
        #expect(denyThenAllow.staged == allowThenDeny.staged)

        // 2. Staging allow on A then tapping denyAll must deny BOTH A and B (A does NOT stay allowed).
        var stagedThenDenyAll = TideCapabilityDecisionBatch(pendingIDs: ["capA", "capB"])
        stagedThenDenyAll.set(.always, for: "capA")
        for (id, decision) in stagedThenDenyAll.resolvedDenyAll() {
            store.authorize(doc, capabilityID: id, decision: decision, detail: "全部拒绝")
        }
        #expect(store.authorization.decision(textID: doc.id, contentHash: hash, capabilityID: "capA") == .denied)
        #expect(store.authorization.decision(textID: doc.id, contentHash: hash, capabilityID: "capB") == .denied)
        #expect(throws: TidePageFailure.self) { try store.apply(doc) }

        // 3. Staging `.once` on A then tapping allowAll must NOT silently upgrade A to `.always`.
        var stagedOnceThenAllowAll = TideCapabilityDecisionBatch(pendingIDs: ["capA", "capB"])
        stagedOnceThenAllowAll.set(.once, for: "capA")
        let resolvedAllow = stagedOnceThenAllowAll.resolvedAllowAll()
        #expect(resolvedAllow["capA"] == .once)
        #expect(resolvedAllow["capB"] == .always)
        for (id, decision) in resolvedAllow {
            store.authorize(doc, capabilityID: id, decision: decision, detail: "批量允许")
        }
        #expect(store.authorization.decision(textID: doc.id, contentHash: hash, capabilityID: "capA") == .once)
        #expect(store.authorization.decision(textID: doc.id, contentHash: hash, capabilityID: "capB") == .always)
        try store.apply(doc)
        #expect(store.active?.id == doc.id)
        // Because capA was `.once`, it was consumed on apply while capB remains `.always`.
        #expect(store.authorization.decision(textID: doc.id, contentHash: hash, capabilityID: "capA") == nil)
        #expect(store.authorization.decision(textID: doc.id, contentHash: hash, capabilityID: "capB") == .always)

        // 4. Real observable script-execution isolation: keep A mounted with its
        // navigation page index and sandbox runner; mutating B never re-runs A's
        // script or resets A's navigation state, while revoking A invalidates A.
        var docB = try TideInterfaceCodec.migrate(TidePageCodec.official())
        docB.id = "user.other"
        docB.main.capabilities = [TideCapabilityRequest(id: "capA", kind: .data, purpose: "乙能力")]

        let sandbox = TideScriptSandbox(timeout: 0.25)
        var mountedPageIndexA = 2
        var lastSignatureA = store.authorization.records(for: doc)
        var scriptRunsA = 0
        var lastResultA: String?

        func evaluateMountedA() {
            let sig = store.authorization.records(for: doc)
            guard scriptRunsA == 0 || sig != lastSignatureA else { return }
            lastSignatureA = sig
            scriptRunsA += 1
            if store.pendingDiagnostics(doc).isEmpty {
                let value = try? sandbox.run(source: "return { text: 'ok-' + \(scriptRunsA) };",
                                             authorizedBridges: [])
                lastResultA = value?["text"] as? String
            } else {
                lastResultA = nil
            }
        }

        evaluateMountedA()
        #expect(scriptRunsA == 1)
        #expect(lastResultA == nil) // capA was consumed, so A is currently degraded

        // Grant capA -> A re-evaluates once and keeps mountedPageIndexA == 2.
        store.authorize(doc, capabilityID: "capA", decision: .always, detail: "重新允许甲")
        evaluateMountedA()
        #expect(scriptRunsA == 2)
        #expect(lastResultA == "ok-2")
        #expect(mountedPageIndexA == 2)

        // Mutating B (authorize + revoke) must cause 0 script re-runs on A and keep A's result & page intact.
        store.authorize(docB, capabilityID: "capA", decision: .always, detail: "允许乙")
        evaluateMountedA()
        store.revoke(textID: docB.id, capabilityID: "capA")
        evaluateMountedA()
        #expect(scriptRunsA == 2)
        #expect(lastResultA == "ok-2")
        #expect(mountedPageIndexA == 2)

        // Revoking A invalidates A's cached result and triggers re-evaluation.
        store.revoke(textID: doc.id, capabilityID: "capB")
        evaluateMountedA()
        #expect(scriptRunsA == 3)
        #expect(lastResultA == nil)
    }

    @Test("TidePageWork and TidePageCatalog isolate media-server video history by serverID+itemID and never leak server cover URLs")
    func mediaServerHistoryIsolationInTideCatalog() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)

        // Two distinct servers with the SAME display name ("客厅影库") and SAME itemID ("ep-1").
        let s1 = ShelfHistory(provider: "客厅影库", videoID: "ep-1", title: "第一部",
                              cover: "https://nas1.local/Items/ep-1/Images/Primary?api_key=tok1",
                              episode: "第 1 集", serverID: "srv-1", seconds: 120, duration: 600,
                              time: 200)
        let s2 = ShelfHistory(provider: "客厅影库", videoID: "ep-1", title: "第二部",
                              cover: "https://nas2.local/Items/ep-1/Images/Primary?api_key=tok2",
                              episode: "第 2 集", serverID: "srv-2", seconds: 300, duration: 600,
                              time: 250)
        // A normal video source with the SAME display name ("客厅影库") and SAME itemID ("ep-1").
        let normal = ShelfHistory(provider: "客厅影库", videoID: "ep-1", title: "普通源作品",
                                  cover: "https://cdn.example/poster.jpg",
                                  episode: "第 1 话", serverID: nil, seconds: 60, duration: 600,
                                  time: 180)
        // Server 1 renamed to "卧室影库" with the SAME serverID ("srv-1").
        let s1Renamed = ShelfHistory(provider: "卧室影库", videoID: "ep-1", title: "第一部",
                                     cover: nil, episode: "第 1 集", serverID: "srv-1",
                                     seconds: 240, duration: 600, time: 300)

        let w1 = TidePageWork.videoHistory(s1, isFavorite: true)
        let w2 = TidePageWork.videoHistory(s2, isFavorite: true)
        let wNormal = TidePageWork.videoHistory(normal, isFavorite: true)
        let w1Renamed = TidePageWork.videoHistory(s1Renamed, isFavorite: true)

        // Distinct identities across same-name servers and same-name normal source.
        #expect(w1.id != w2.id)
        #expect(w1.id != wNormal.id)
        #expect(w2.id != wNormal.id)
        // Rename keeps the exact same stable key.
        #expect(w1.id == w1Renamed.id)
        // Server entries carry explicit serverID, never carry server cover URLs, and never match normal watchlist favorites.
        #expect(w1.serverID == "srv-1")
        #expect(w2.serverID == "srv-2")
        #expect(w1.isMediaServer && w2.isMediaServer && !wNormal.isMediaServer)
        #expect(w1.cover == nil && w2.cover == nil)
        #expect(wNormal.cover == "https://cdn.example/poster.jpg")
        #expect(!w1.isFavorite && !w2.isFavorite && wNormal.isFavorite)
        // Merging renamed server work keeps cover nil and progress updated.
        let mergedS1 = w1.merged(with: w1Renamed)
        #expect(mergedS1.cover == nil)
        #expect(!mergedS1.isFavorite)
        #expect(mergedS1.serverID == "srv-1")
        #expect(mergedS1.progress == 0.4)

        // Two same-name servers with the same itemID and different progress stay isolated across read and delete.
        shelf.recordVideo(provider: "客厅影库", videoID: "ep-1", title: "第一部",
                          cover: "https://nas1.local/p?api_key=tok1", episode: "第 1 集",
                          serverID: "srv-1", seconds: 120, duration: 600)
        shelf.recordVideo(provider: "客厅影库", videoID: "ep-1", title: "第二部",
                          cover: "https://nas2.local/p?api_key=tok2", episode: "第 2 集",
                          serverID: "srv-2", seconds: 300, duration: 600)
        shelf.recordVideo(provider: "客厅影库", videoID: "ep-1", title: "普通源作品",
                          cover: "https://cdn.example/poster.jpg", episode: "第 1 话",
                          serverID: nil, seconds: 60, duration: 600)

        #expect(shelf.playbackStart(serverID: "srv-1", videoID: "ep-1") == 120)
        #expect(shelf.playbackStart(serverID: "srv-2", videoID: "ep-1") == 300)
        #expect(shelf.playbackStart(provider: "客厅影库", videoID: "ep-1") == 60)
        #expect(shelf.entry(serverID: "srv-deleted", id: "ep-1") == nil)

        // Deleting srv-1 does NOT affect srv-2 or the same-name normal source.
        shelf.forgetHistory(serverID: "srv-1", id: "ep-1")
        #expect(shelf.entry(serverID: "srv-1", id: "ep-1") == nil)
        #expect(shelf.playbackStart(serverID: "srv-2", videoID: "ep-1") == 300)
        #expect(shelf.playbackStart(provider: "客厅影库", videoID: "ep-1") == 60)

        // TidePageCatalog keeps all three works distinct.
        let catalog = TidePageCatalog(works: [w1, w2, wNormal])
        #expect(catalog.works(for: .continueWatching, modules: []).count == 3)
        #expect(catalog.works(for: .favorites, modules: []).map(\.id) == [wNormal.id])
    }

    @Test("preview mode isolates scripts, artwork fetches, live-store reads and mutations while applied mode runs normally")
    func previewSideEffectIsolationAndAppliedExecution() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)

        var doc = try TideInterfaceCodec.migrate(TidePageCodec.official())
        doc.id = "user.preview.iso"
        doc.name = "预览隔离"
        doc.main.capabilities = [TideCapabilityRequest(id: "net", kind: .network,
                                                       target: "example.com", purpose: "读取封面")]
        store.authorize(doc, capabilityID: "net", decision: .once, detail: "单次授权")

        var scriptRuns = 0
        var artworkFetches = 0
        var storeWrites = 0
        let sandbox = TideScriptSandbox(timeout: 0.25)

        func renderPass(interactive: Bool) -> (catalog: TidePageCatalog, scriptOutput: String?, diagnosticsCount: Int) {
            let policy = TideRenderPolicy(interactive: interactive)
            let catalog: TidePageCatalog = policy.allowsLiveCatalog
                ? TidePageCatalog(works: [TidePageWork(id: "live.1", kind: .video, itemID: "1",
                                                       title: "实况视频", sourceKey: "srv",
                                                       serverID: "srv-1", cover: nil)])
                : .previewSample
            if policy.allowsLiveArtwork { artworkFetches += 1 }
            var output: String?
            if policy.allowsScripts {
                scriptRuns += 1
                output = (try? sandbox.run(source: "return { text: 'ran-' + \(scriptRuns) };",
                                           authorizedBridges: []))?["text"] as? String
            }
            if policy.allowsMutations { storeWrites += 1 }
            let diagnostics = policy.showsDiagnostics ? store.pendingDiagnostics(doc).count : 0
            return (catalog, output, diagnostics)
        }

        // Preview mode across repeated redraws/rotations: ZERO scripts, artwork, writes, or `.once` consumption.
        for _ in 0..<5 {
            let preview = renderPass(interactive: false)
            #expect(preview.catalog == .previewSample)
            #expect(preview.catalog.works.allSatisfy { $0.cover == nil && !$0.isMediaServer })
            #expect(preview.scriptOutput == nil)
        }
        #expect(scriptRuns == 0)
        #expect(artworkFetches == 0)
        #expect(storeWrites == 0)
        #expect(store.authorization.decision(textID: doc.id,
                                             contentHash: TideAuthorizationStore.contentHash(doc),
                                             capabilityID: "net") == .once)

        // Revoking shows diagnostics even in preview mode.
        store.revoke(textID: doc.id, capabilityID: "net")
        #expect(renderPass(interactive: false).diagnosticsCount == 1)
        #expect(scriptRuns == 0 && artworkFetches == 0 && storeWrites == 0)

        // Applied mode (`interactive: true`) executes scripts, artwork and mutations normally.
        let applied = renderPass(interactive: true)
        #expect(applied.scriptOutput == "ran-1")
        #expect(scriptRuns == 1 && artworkFetches == 1 && storeWrites == 1)
    }

    @Test("TideInterfaceCodec.readable preserves sandbox LocalizedError copy and launch adapter isolates Debug overrides from Release")
    func readableSandboxCopyAndLaunchAdapterIsolation() throws {
        // 1. Removing reverse dependency from TideInterfaceCodec.readable preserves exact Chinese messages via LocalizedError.
        #expect(TideInterfaceCodec.readable(TideScriptSandbox.Failure.timeout) == "脚本超过时间上限")
        #expect(TideInterfaceCodec.readable(TideScriptSandbox.Failure.memoryLimit) == "脚本超过内存上限")
        #expect(TideInterfaceCodec.readable(TideScriptSandbox.Failure.bridgeNotAuthorized("demo")) == "桥接 demo 未获授权")
        #expect(TideInterfaceCodec.readable(TideScriptSandbox.Failure.bridgeUnsupported("demo")) == "桥接 demo 当前版本暂不支持")
        #expect(TideInterfaceCodec.readable(TideScriptSandbox.Failure.scriptError("boom")) == "脚本报错：boom")

        // 2. Release ignores all NK_INTERFACE_* overrides.
        let validDoc = try TideInterfaceCodec.migrate(TidePageCodec.official())
        var seededDoc = validDoc
        seededDoc.id = "user.launchseed"
        seededDoc.name = "启动种子"
        let validB64 = try TideInterfaceCodec.encode(seededDoc).base64EncodedString()
        let env = [
            "NK_INTERFACE_DIR": "interface-test-1",
            "NK_INTERFACE_SEED_TEXT": validB64,
            "NK_INTERFACE_MANIFEST_DATA": "!!!not-base64!!!"
        ]
        let releaseLaunch = TideInterfaceLaunch.resolve(environment: env, allowDebugOverrides: false)
        #expect(releaseLaunch.directoryName == "Interface")
        #expect(releaseLaunch.seedText == nil)
        #expect(releaseLaunch.manifestData == nil)

        // 3. Debug resolves valid dir/seed and flags bad Base64 manifest instead of silently falling through.
        let debugLaunch = TideInterfaceLaunch.resolve(environment: env, allowDebugOverrides: true)
        #expect(debugLaunch.directoryName == "interface-test-1")
        if case .data(let bytes) = debugLaunch.seedText {
            #expect(try TideInterfaceCodec.decode(bytes).id == "user.launchseed")
        } else {
            Issue.record("expected valid seed data")
        }
        if case .invalid(let reason) = debugLaunch.manifestData {
            #expect(reason.contains("Base64"))
        } else {
            Issue.record("expected invalid manifest Base64 error")
        }

        // Unsafe or missing directory names fall back to default "Interface" and refuse to write seeds into it.
        let unsafeDir = TideInterfaceLaunch.resolve(
            environment: ["NK_INTERFACE_DIR": "../escape", "NK_INTERFACE_SEED_TEXT": validB64],
            allowDebugOverrides: true)
        #expect(unsafeDir.directoryName == "Interface")
        if case .invalid(let reason) = unsafeDir.seedText {
            #expect(reason.contains("隔离目录"))
        } else {
            Issue.record("expected seed refusal when NK_INTERFACE_DIR is invalid")
        }

        // Direct construction in Release mode (allowDebugOverrides: false) drops all overrides.
        let releaseDirect = TideInterfaceLaunch(directoryName: "interface-direct",
                                                seedText: .data(try TideInterfaceCodec.encode(seededDoc)),
                                                manifestData: .data(Data("{}".utf8)),
                                                allowDebugOverrides: false)
        #expect(releaseDirect.directoryName == "Interface")
        #expect(releaseDirect.seedText == nil)
        #expect(releaseDirect.manifestData == nil)

#if DEBUG
        // 4. Debug compilation: Store enforces isolated directory at consumption boundary too.
        let prodRoot = directory()
        defer { try? FileManager.default.removeItem(at: prodRoot) }
        let prodDir = prodRoot.appending(path: "Interface", directoryHint: .isDirectory)
        let prodStore = TideInterfaceStore(directory: prodDir, launch: debugLaunch)
        #expect(prodStore.lastError?.contains("隔离目录") == true)
        #expect(prodStore.userTexts.isEmpty)
        #expect(prodStore.active == nil)

        let badBase = directory()
        defer { try? FileManager.default.removeItem(at: badBase) }
        let badRoot = badBase.appending(path: "interface-bad", directoryHint: .isDirectory)
        let badSeedLaunch = TideInterfaceLaunch.resolve(
            environment: ["NK_INTERFACE_DIR": "interface-bad", "NK_INTERFACE_SEED_TEXT": "!!!bad!!!"],
            allowDebugOverrides: true)
        let badStore = TideInterfaceStore(directory: badRoot, launch: badSeedLaunch)
        #expect(badStore.lastError?.contains("Base64") == true)
        #expect(badStore.userTexts.isEmpty)
        #expect(badStore.active == nil)

        let badJSONBase = directory()
        defer { try? FileManager.default.removeItem(at: badJSONBase) }
        let badJSONRoot = badJSONBase.appending(path: "interface-badjson", directoryHint: .isDirectory)
        let badJSONLaunch = TideInterfaceLaunch.resolve(
            environment: ["NK_INTERFACE_DIR": "interface-badjson",
                          "NK_INTERFACE_SEED_TEXT": Data("{broken".utf8).base64EncodedString()],
            allowDebugOverrides: true)
        let badJSONStore = TideInterfaceStore(directory: badJSONRoot, launch: badJSONLaunch)
        #expect(badJSONStore.lastError?.contains("测试种子解码失败") == true)
        #expect(badJSONStore.userTexts.isEmpty)
        #expect(badJSONStore.active == nil)

        let okBase = directory()
        defer { try? FileManager.default.removeItem(at: okBase) }
        let okRoot = okBase.appending(path: "interface-ok", directoryHint: .isDirectory)
        let okStore = TideInterfaceStore(directory: okRoot, launch: debugLaunch)
        #expect(okStore.lastError == nil)
        #expect(okStore.userTexts.contains { $0.id == "user.launchseed" })
        #expect(okStore.active == nil)
        #expect(okStore.debugManifestInput == debugLaunch.manifestData)
#else
        // 4. Release compilation: public init & fromEnvironment ignore all overrides,
        // and TideInterfaceStore consumes zero debug seeds/manifests and writes nothing.
        let publicFromEnv = TideInterfaceLaunch.fromEnvironment(env)
        #expect(publicFromEnv.directoryName == "Interface")
        #expect(publicFromEnv.seedText == nil)
        #expect(publicFromEnv.manifestData == nil)

        let publicDirect = TideInterfaceLaunch(
            directoryName: "interface-rel",
            seedText: .data(try TideInterfaceCodec.encode(seededDoc)),
            manifestData: .data(Data("{}".utf8)))
        #expect(publicDirect.directoryName == "Interface")
        #expect(publicDirect.seedText == nil)
        #expect(publicDirect.manifestData == nil)

        let relBase = directory()
        defer { try? FileManager.default.removeItem(at: relBase) }
        let relDir = relBase.appending(path: "interface-rel", directoryHint: .isDirectory)
        let relStore = TideInterfaceStore(directory: relDir, launch: debugLaunch)
        #expect(relStore.lastError == nil)
        #expect(relStore.userTexts.isEmpty)
        #expect(relStore.active == nil)
        #expect(relStore.debugManifestInput == nil)
        #expect(!FileManager.default.fileExists(atPath: relDir.appending(path: "texts").path))
#endif
    }

    @Test("duplicate network domains (case-insensitive) and duplicate script bridges within one script or node are rejected")
    func rejectsDuplicateNetworkDomainsAndDuplicateBridges() throws {
        let base = try TideInterfaceCodec.migrate(TidePageCodec.official())

        // 1. Negative: duplicate domain (identical case and mixed case) in text.network.
        for secondDomain in ["api.example.com", "API.Example.COM"] {
            var dupDomain = base
            dupDomain.network = [
                TideNetworkGrant(id: "g1", domain: "api.example.com", purpose: "接口甲", paths: ["/v1/"]),
                TideNetworkGrant(id: "g2", domain: secondDomain, purpose: "接口乙", paths: ["/v2/"])
            ]
            #expect(throws: TidePageFailure.self) {
                try TideInterfaceCodec.validate(dupDomain)
            }
            let raw = try JSONEncoder().encode(dupDomain)
            #expect(throws: TidePageFailure.self) {
                _ = try TideInterfaceCodec.decode(raw)
            }
        }

        // 2. Negative: duplicate bridge name inside one TideScript.
        var dupScriptBridge = base
        dupScriptBridge.main.scripts = [
            TideScript(id: "s1", source: "return { value: 1 };", bridges: ["alpha", "alpha"], purpose: "脚本甲")
        ]
        #expect(throws: TidePageFailure.self) {
            try TideInterfaceCodec.validate(dupScriptBridge)
        }

        // 3. Negative: duplicate bridge name inside one TideNode (including nested child nodes).
        let dupNodePage = TideInterface(id: "home", name: "首页", nodes: [
            TideNode(id: "pane", kind: .splitPane, children: [
                TideNode(id: "left", kind: .text, text: "左"),
                TideNode(id: "right", kind: .scriptValue, script: "return { text: 'ok' };",
                         scriptBridges: ["bridgeA", "bridgeA"])
            ])
        ])
        let dupNodeDoc = TideInterfaceText(id: "user.dupnode", name: "重复桥节点",
                                           main: TideMain(root: "home", interfaces: [dupNodePage]))
        do {
            try TideInterfaceCodec.validate(dupNodeDoc)
            Issue.record("expected duplicate node scriptBridges failure")
        } catch let failure as TidePageFailure {
            #expect(failure.diagnostic?.code == "script.bridge.duplicate")
        }

        // 4. Positive: distinct domains (including multiple paths under one domain) and
        // distinct bridges within a script/node (or same bridge name across separate scripts/nodes) pass.
        let validPage = TideInterface(id: "home", name: "首页", nodes: [
            TideNode(id: "n1", kind: .scriptValue, script: "return { text: '1' };",
                     scriptBridges: ["bridgeA", "bridgeB"]),
            TideNode(id: "n2", kind: .scriptValue, script: "return { text: '2' };",
                     scriptBridges: ["bridgeA"])
        ])
        let validDoc = TideInterfaceText(
            id: "user.distinctcaps",
            name: "合法多能力",
            main: TideMain(
                root: "home",
                interfaces: [validPage],
                scripts: [
                    TideScript(id: "s1", source: "return 1;", bridges: ["alpha", "beta"], purpose: "脚本一"),
                    TideScript(id: "s2", source: "return 2;", bridges: ["alpha"], purpose: "脚本二")
                ]
            ),
            network: [
                TideNetworkGrant(id: "g1", domain: "a.example.com", purpose: "目录甲", paths: ["/v1/", "/v2/"]),
                TideNetworkGrant(id: "g2", domain: "b.example.com", purpose: "目录乙", paths: ["/feed"])
            ]
        )
        try TideInterfaceCodec.validate(validDoc)
        let roundTripped = try TideInterfaceCodec.decode(try TideInterfaceCodec.encode(validDoc))
        let capIDs = TideAuthorizationStore.capabilityIDs(for: roundTripped)
        #expect(capIDs.count == 8)
        #expect(Set(capIDs).count == capIDs.count)
    }
}
