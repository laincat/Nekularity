import Foundation
import Observation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Read-only legacy home columns")
struct HomeColumnVisibilityTests {
    private final class Change: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        func record() { lock.withLock { fired = true } }
        var observed: Bool { lock.withLock { fired } }
    }

    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let prefs: UserDefaults
        let profiles: ProfileStore
        let ref = HomeBlock.SourceRef(key: "shared", sourceName: "Private source", index: 1, title: "Private column")
        let source = PluginRecord(type: "comic", key: "shared", name: "Private source", version: "1",
                                  origin: nil, indexUrl: nil, enabled: true, attribution: nil, warnings: nil)
        var available = true
        let raw: Data
        init() throws {
            prefs = UserDefaults(suiteName: root.lastPathComponent)!
            profiles = ProfileStore(support: root, defaults: prefs)
            raw = try JSONEncoder().encode([HomeBlock(template: .downloads, enabled: false, columns: 2),
                                            HomeBlock(source: ref, columns: 1), HomeBlock(template: .history)])
            prefs.set(raw, forKey: "homeBlocksV2")
        }
        func close() {
            prefs.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
        }
        func open() -> HomeLayout {
            let home = HomeLayout(directory: profiles.activeDirectory, profiles: profiles, legacy: prefs)
            home.activate()
            return home
        }
        func request(_ home: HomeLayout) throws -> HomeLayout.CatalogRequest {
            let result = home.beginCatalog(source: source, valid: { [weak self] in self?.available == true })
            return try #require(result)
        }
        func pages(_ title: String = "Private column") -> [ExplorePage] {
            [.init(title: "First", type: "list"), .init(title: title, type: "list")]
        }
    }

    @Test func existingResultsOnlyBecomeVisibleOnPresentationAndPreserveOrder() throws {
        let f = try Fixture()
        defer { f.close() }
        let home = f.open()
        let file = f.profiles.activeDirectory.appending(path: "home-layout.json")
        #expect(home.blocks.first == HomeBlock(template: .downloads, enabled: false, columns: 2))
        #expect(home.blocks[1].kind == .template(.history))
        let request = try f.request(home)
        home.receive(f.pages(), for: request)
        #expect(home.visible.first?.kind == .template(.history))
        home.presentVerifiedColumns()
        #expect(home.blocks[1] == HomeBlock(source: f.ref, columns: 1))
        #expect(home.visible.first?.title == f.ref.title)
        let change = Change()
        withObservationTracking { _ = home.visible } onChange: { change.record() }
        home.receive(f.pages(), for: try f.request(home))
        home.presentVerifiedColumns()
        #expect(!change.observed)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        home.setEnabled(home.blocks[1], false)
        let firstID = f.profiles.activeID
        let other = try f.profiles.create(name: "Second")
        f.profiles.activate(other.id)
        let second = f.open()
        second.receive(f.pages("Different"), for: try f.request(second))
        second.presentVerifiedColumns()
        #expect(!second.blocks.contains { $0.subtitle != nil })
        second.reset()
        #expect(second.blocks.first?.kind == .template(.history))
        f.profiles.activate(firstID)
        let back = f.open()
        #expect(!back.blocks.contains { $0.subtitle != nil })
        back.receive(f.pages(), for: try f.request(back))
        back.presentVerifiedColumns()
        #expect(back.blocks[1] == HomeBlock(source: f.ref, enabled: false, columns: 1))
        #expect(f.prefs.data(forKey: "homeBlocksV2") == f.raw)
    }

    @Test func unavailableOrUnverifiedColumnsRetainSlotsAcrossEditsAndRestart() throws {
        let f = try Fixture()
        defer { f.close() }
        let home = f.open()
        home.receive(f.pages(), for: try f.request(home))
        home.presentVerifiedColumns()
        #expect(home.blocks[1].title == f.ref.title)
        f.available = false
        #expect(!home.blocks.contains { $0.subtitle != nil })
        home.setEnabled(.history, false)
        let file = f.profiles.activeDirectory.appending(path: "home-layout.json")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains(f.ref.title) && !text.contains(f.ref.sourceName) && !text.contains(f.ref.key))
        let reopened = f.open()
        f.available = true
        let old = try f.request(reopened)
        let newer = try f.request(reopened)
        reopened.receive(f.pages("Other"), for: newer)
        reopened.receive(f.pages(), for: old)
        reopened.presentVerifiedColumns()
        #expect(!reopened.blocks.contains { $0.subtitle != nil })
        reopened.setColumns(reopened.blocks[0], 1)
        let retry = f.open()
        retry.receive(f.pages(), for: try f.request(retry))
        retry.presentVerifiedColumns()
        #expect(retry.blocks[1].title == f.ref.title && retry.blocks[0].columns == 1)
        #expect(!retry.visible.contains { $0.kind == .template(.history) })
        #expect(f.prefs.data(forKey: "homeBlocksV2") == f.raw)
    }

    @Test func staleCancelledOrForeignResultsCannotRevealOrReplaceCards() async throws {
        let f = try Fixture()
        defer { f.close() }
        let first = f.open()
        let old = try f.request(first)
        let home = f.open()
        first.receive(f.pages(), for: old)
        home.receive(f.pages(), for: old)
        first.presentVerifiedColumns()
        home.presentVerifiedColumns()
        #expect(first.blocks.allSatisfy { $0.subtitle == nil } && home.blocks.allSatisfy { $0.subtitle == nil })
        let cancelled = try f.request(home)
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            home.receive(f.pages(), for: cancelled)
        }
        await task.value
        home.presentVerifiedColumns()
        #expect(home.blocks.allSatisfy { $0.subtitle == nil })
        var other = f.source
        other.name = "Another source"
        let result = home.beginCatalog(source: other, valid: { true })
        let wrong = try #require(result)
        home.receive(f.pages(), for: wrong)
        home.presentVerifiedColumns()
        #expect(home.blocks.allSatisfy { $0.subtitle == nil })
        let late = try f.request(home)
        home.receive(f.pages(), for: try f.request(home))
        home.receive(f.pages("Stale"), for: late)
        home.presentVerifiedColumns()
        #expect(home.blocks[1].title == f.ref.title)
        _ = try f.request(home) // no successful response
        home.presentVerifiedColumns()
        #expect(home.blocks[1].title == f.ref.title)
    }

    @Test func explicitlyAddedColumnWinsOverAnUnconfirmedSlotWithoutDuplication() throws {
        let f = try Fixture()
        defer { f.close() }
        let home = f.open()
        var chosen = f.ref
        chosen.title = "User choice"
        home.add(chosen)
        let saved = home.blocks
        home.receive(f.pages(), for: try f.request(home))
        home.presentVerifiedColumns()
        #expect(home.blocks == saved && home.blocks.last?.title == "User choice")
        #expect(home.blocks.filter { $0.id == HomeBlock(source: chosen).id }.count == 1)
        #expect(f.prefs.data(forKey: "homeBlocksV2") == f.raw)
    }

    @Test func verificationAndEditingCannotStartAContentFetchOrReloadAnAlreadyVisibleStrip() async throws {
        let f = try Fixture()
        defer { f.close() }
        let home = f.open()
        var fetches = 0
        let strip = HomeColumnContent()
        func show(editing: Bool) async {
            for block in home.visible {
                guard case .source(let ref) = block.kind else { continue }
                await strip.load(ref, editing: editing, valid: { f.available }) {
                    fetches += 1
                    return [Comic(id: "one", title: "One")]
                }
            }
        }
        home.presentVerifiedColumns()
        home.receive(f.pages(), for: try f.request(home))
        await show(editing: false)
        #expect(fetches == 0)
        home.presentVerifiedColumns()
        await show(editing: true)
        #expect(fetches == 0)
        await show(editing: false)
        #expect(fetches == 1 && strip.comics.first?.id == "one")
        await show(editing: true)
        home.receive(f.pages(), for: try f.request(home))
        home.presentVerifiedColumns()
        await show(editing: false)
        #expect(fetches == 1 && strip.comics.first?.id == "one")
    }

    @Test func lateStripCannotPublishAfterEditingOrReplaceANewerResponse() async throws {
        let f = try Fixture()
        defer { f.close() }
        let strip = HomeColumnContent()
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        let first = Task { @MainActor in
            await strip.load(f.ref, editing: false, valid: { true }) {
                entered.continuation.finish()
                for await _ in release.stream { break }
                return [Comic(id: "old", title: "Old")]
            }
        }
        for await _ in entered.stream { break }
        await strip.load(f.ref, editing: true, valid: { true }) { Issue.record("Loaded during edit"); return [] }
        await strip.load(f.ref, editing: false, valid: { true }) { [Comic(id: "current", title: "Current")] }
        release.continuation.finish()
        await first.value
        #expect(strip.comics.map(\.id) == ["current"] && strip.failure == nil)
    }

    @Test func failedWriteDoesNotPublishOrOverwriteTheLegacyList() throws {
        let f = try Fixture()
        defer { f.close() }
        let home = f.open()
        let original = home.blocks
        let directory = f.profiles.activeDirectory
        let path = directory.appending(path: "home-layout.json", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        home.setEnabled(.history, false)
        #expect(home.blocks == original)
        #expect(home.lastError != nil)
        #expect(f.prefs.data(forKey: "homeBlocksV2") == f.raw)
        let info = try path.resourceValues(forKeys: [.isDirectoryKey])
        #expect(info.isDirectory == true)

        // Removing the obstruction must let the same active writer retry.
        try FileManager.default.removeItem(at: path)
        home.setEnabled(.history, false)
        #expect(home.lastError == nil)
        let cold = HomeLayout(directory: directory, profiles: f.profiles, legacy: f.prefs)
        #expect(!cold.visible.contains { $0.kind == .template(.history) })
        #expect(cold.blocks == home.blocks)
        #expect(f.prefs.data(forKey: "homeBlocksV2") == f.raw)
    }
}
