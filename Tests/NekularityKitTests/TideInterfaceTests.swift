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

        var future = try TideInterfaceCodec.migrate(legacy)
        future.schemaVersion = 99
        let data = try JSONEncoder().encode(future)
        #expect(throws: TidePageFailure.self) { try store.importText(data) }
        #expect(store.active?.schemaVersion == TideInterfaceText.currentVersion)
    }
}
