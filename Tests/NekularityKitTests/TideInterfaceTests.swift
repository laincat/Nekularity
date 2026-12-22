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
        #expect(throws: TideScriptSandbox.Failure.self) {
            try sandbox.run(source: "while (true) {} return 1;", authorizedBridges: [])
        }
        #expect(throws: TideScriptSandbox.Failure.self) {
            try sandbox.run(source: "throw new Error('boom');", authorizedBridges: [])
        }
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
}
