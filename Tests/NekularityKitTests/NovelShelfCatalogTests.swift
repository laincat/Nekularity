import Foundation
import Observation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Novel catalog and confirmed selections")
struct NovelShelfCatalogTests {
    private func book(_ id: String, title: String = "Novel") -> NovelShelfItem {
        NovelShelfItem(source: "fixture", novelID: id, title: title, addedAt: 10, updatedAt: 10)
    }

    private func position(_ id: String, paragraph: Int = 0) -> NovelReadingProgress {
        NovelReadingProgress(source: "fixture", novelID: id, title: "Novel", chapterID: "chapter",
                             paragraphIndex: paragraph, progress: Double(paragraph) / 100, updatedAt: 12)
    }

    private final class Signal: @unchecked Sendable {
        private let lock = NSLock()
        private var marked = false
        var value: Bool { lock.withLock { marked } }
        func mark() { lock.withLock { marked = true } }
    }

    @Test func sameSecondMetadataAndProgressAtCapacityChangeTheReadModel() throws {
        let store = NovelShelfStore()
        store.add(book("0"))
        let initial = store.catalogSnapshot
        let change = Signal()
        withObservationTracking { _ = store.catalogSnapshot } onChange: { change.mark() }
        store.add(book("0", title: "Other"))
        #expect(change.value)
        #expect(initial != store.catalogSnapshot && initial.items.first?.title == "Novel")
        store.recordProgress(position("0"))
        let start = store.catalogSnapshot
        store.recordProgress(position("0", paragraph: 2))
        #expect(start != store.catalogSnapshot && start.progress.first?.paragraphIndex == 0)
        for i in 1..<NovelShelfStore.progressLimit { store.recordProgress(position(String(i))) }
        let full = store.catalogSnapshot
        store.recordProgress(position("next"))
        #expect(full.progress.count == 500 && store.catalogSnapshot.progress.count == 500)
        #expect(store.catalogSnapshot != full && store.readingProgress(source: "fixture", novelID: "0") == nil)
        #expect(store.catalogSnapshot.items.first?.title == "Other")
        #expect(throws: CoreError.self) { try store.setFavorite(book("0"), kept: false, expecting: initial) }
    }

    @Test func staleOrFailedCommandDoesNotPublishAndProgressIsCommittedOnRetry() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NovelShelfStore(directory: root)
        let original = store.catalogSnapshot
        store.recordProgress(position("a"))
        store.progressSaveDelay = .seconds(60)
        store.updateProgress(source: "fixture", novelID: "a", paragraphIndex: 5)
        let dirty = store.catalogSnapshot
        store.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.setFavorite(book("a"), kept: true, expecting: original) }
        #expect(store.catalogSnapshot == dirty && store.hasPendingWrites)
        #expect(NovelShelfStore(directory: root).items.isEmpty)
        store.fileWriter = nil
        let saved = try store.setFavorite(book("a"), kept: true, expecting: original)
        #expect(!store.hasPendingWrites && saved.items == [book("a")])
        let cold = NovelShelfStore(directory: root)
        #expect(cold.items == saved.items && cold.progress.first?.paragraphIndex == 5)
        #expect(throws: CoreError.self) { try cold.setFavorite(book("a"), kept: false, expecting: saved) }
        store.fileWriter = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(throws: CocoaError.self) { try store.setFavorite(book("a"), kept: false, expecting: saved) }
        #expect(store.catalogSnapshot == saved && !store.hasPendingWrites)
        store.fileWriter = nil
        let removed = try store.setFavorite(book("a"), kept: false, expecting: saved)
        #expect(removed.items.isEmpty && removed.progress == saved.progress)
        #expect(throws: CoreError.self) { try store.setFavorite(book("a"), kept: true, expecting: original) }
    }

    @Test func confirmedUndoPreservesNewerAdditionsAndRejectsExpiredOrForeignReceipts() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NovelShelfStore(directory: root)
        let a = book("a"), b = book("b"), c = book("c"), fresh = book("a", title: "Newer")
        try store.replaceSelection(with: [a, b, c])
        let selection = store.catalogSnapshot
        let receipt = try store.removeSelection([a, b], expecting: selection)
        #expect(receipt.removed == [a, b] && store.items == [c])
        #expect(throws: CoreError.self) { try NovelShelfStore().restoreSelection(receipt) }
        #expect(throws: CoreError.self) { try store.removeSelection([c], expecting: selection) }
        store.add(fresh)
        store.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.restoreSelection(receipt) }
        #expect(store.items == [fresh, c])
        store.fileWriter = nil
        let restored = try store.restoreSelection(receipt)
        #expect(restored.items == [fresh, b, c])
        let latest = try store.removeSelection([fresh], expecting: restored)
        #expect(throws: CoreError.self) { try store.restoreSelection(receipt) }
        #expect(NovelShelfStore(directory: root).items == [b, c])
        try store.restoreSelection(latest)
        #expect(store.items == [fresh, b, c])
    }

    @Test func aDirtyIdenticalFavoriteStillNeedsAConfirmedWrite() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NovelShelfStore(directory: root)
        let a = book("a")
        store.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        store.add(a)
        let snapshot = store.catalogSnapshot
        let pending = Signal()
        withObservationTracking { _ = store.hasPendingWrites } onChange: { pending.mark() }
        #expect(store.hasPendingWrites)
        #expect(throws: CocoaError.self) { try store.setFavorite(a, kept: true, expecting: snapshot) }
        #expect(store.hasPendingWrites && NovelShelfStore(directory: root).items.isEmpty)
        store.fileWriter = nil
        #expect(try store.setFavorite(a, kept: true, expecting: snapshot) == snapshot)
        #expect(pending.value && !store.hasPendingWrites && NovelShelfStore(directory: root).items == [a])
    }
}
