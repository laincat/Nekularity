import Foundation
import Observation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Comic shelf catalog and confirmed writes")
struct ShelfCatalogTests {
    private func comic(_ id: String, title: String = "Book") -> ShelfComic {
        ShelfComic(source: "fixture", id: id, title: title)
    }

    @Test func sameSecondAndFullHistoryChangesInvalidateTheSnapshot() {
        let shelf = ShelfStore()
        let item = comic("0")
        shelf.record(ShelfHistory(comic: item, page: 1, time: 100))
        let initial = shelf.catalogSnapshot
        let changed = Signal()
        withObservationTracking { _ = shelf.catalogSnapshot } onChange: { changed.mark() }
        shelf.record(ShelfHistory(comic: item, page: 2, time: 100))
        #expect(changed.value && initial != shelf.catalogSnapshot)
        #expect(initial.history.first?.page == 1 && shelf.catalogSnapshot.history.first?.page == 2)
        for index in 1..<ShelfStore.historyLimit {
            shelf.record(ShelfHistory(comic: comic(String(index)), time: 100))
        }
        let full = shelf.catalogSnapshot
        shelf.record(ShelfHistory(comic: comic("next"), time: 100))
        #expect(full.history.count == 500 && shelf.catalogSnapshot.history.count == 500)
        #expect(full != shelf.catalogSnapshot && shelf.entry(source: "fixture", id: "0") == nil)
        let unchanged = shelf.catalogSnapshot
        #expect(!shelf.updateProgress(source: "missing", id: "0", page: 7))
        #expect(unchanged == shelf.catalogSnapshot)
        #expect(ShelfStore().catalogSnapshot != ShelfStore().catalogSnapshot)
    }

    private final class Signal: @unchecked Sendable {
        private let lock = NSLock()
        private var marked = false
        var value: Bool { lock.withLock { marked } }
        func mark() { lock.withLock { marked = true } }
    }

    @Test func failedFavoriteDoesNotAdvanceTheCatalogOrDropDirtyProgress() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = ShelfStore(directory: directory)
        shelf.progressSaveDelay = .seconds(60)
        let item = comic("x")
        shelf.record(ShelfHistory(comic: item, page: 1, time: 1))
        let captured = shelf.catalogSnapshot
        let pending = Signal()
        withObservationTracking { _ = shelf.hasPendingWrites } onChange: { pending.mark() }
        #expect(shelf.updateProgress(source: item.source, id: item.id, page: 2))
        #expect(pending.value && shelf.hasPendingWrites)
        let dirty = shelf.catalogSnapshot
        shelf.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try shelf.setFavorite(item, kept: true, expecting: captured) }
        #expect(shelf.catalogSnapshot == dirty && shelf.hasPendingWrites && shelf.folders.isEmpty)
        #expect(ShelfStore(directory: directory).history.first?.page == 1)
        shelf.fileWriter = nil
        let receipt = try shelf.setFavorite(item, kept: true, expecting: captured)
        #expect(receipt == shelf.catalogSnapshot && !shelf.hasPendingWrites)
        let cold = ShelfStore(directory: directory)
        #expect(cold.folders == receipt.folders && cold.history.first?.page == 2)
        #expect(throws: CoreError.self) { try cold.setFavorite(item, kept: false, expecting: receipt) }
        let writes = shelf.diskWriteCount
        #expect(try shelf.setFavorite(item, kept: true, expecting: receipt) == receipt)
        #expect(shelf.diskWriteCount == writes)
        shelf.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try shelf.setFavorite(item, kept: false, expecting: receipt) }
        #expect(shelf.catalogSnapshot == receipt)
        shelf.fileWriter = nil
        let cleared = try shelf.setFavorite(item, kept: false, expecting: receipt)
        #expect(cleared.folders.flatMap(\.items).isEmpty)
        #expect(throws: CoreError.self) { try shelf.setFavorite(item, kept: true, expecting: captured) }
    }

    @Test func expiredUndoCannotResurrectAnOlderRemovalOrRecreatedFolder() throws {
        let shelf = ShelfStore()
        let old = comic("x", title: "Old"), newer = comic("x", title: "New")
        shelf.add(old, to: "F")
        let before = shelf.catalogSnapshot
        let first = try shelf.removeFromAllFolders([old], expecting: before)
        shelf.add(newer, to: "F")
        #expect(shelf.catalogSnapshot.folders.count == before.folders.count && shelf.catalogSnapshot != before)
        #expect(throws: CoreError.self) { try shelf.removeFromAllFolders([old], expecting: before) }
        let next = try shelf.removeFromAllFolders([newer])
        #expect(throws: CoreError.self) { try shelf.restoreFavorites(first) }
        #expect(shelf.folder(named: "F")?.items.isEmpty == true)
        try shelf.restoreFavorites(next)
        try shelf.restoreFavorites(first)
        #expect(shelf.folder(named: "F")?.items == [newer])
        let last = try shelf.removeFromAllFolders([newer])
        shelf.deleteFolder("F")
        shelf.createFolder("F")
        #expect(throws: CoreError.self) { try shelf.restoreFavorites(last) }
        #expect(shelf.folder(named: "F")?.items.isEmpty == true)
    }

    @Test func unrelatedChangesDoNotInvalidateUndoAndBatchCannotReportPrematureSuccess() throws {
        let shelf = ShelfStore()
        let item = comic("x")
        shelf.add(item, to: "A")
        shelf.add(item, to: "B")
        let removed = try shelf.removeFromAllFolders([item], expecting: shelf.catalogSnapshot)
        #expect(removed.count == 2)
        shelf.add(comic("other"), to: "A")
        try shelf.restoreFavorites(removed)
        #expect(shelf.folder(named: "A")?.items == [item, comic("other")])
        #expect(shelf.folder(named: "B")?.items == [item])
        let snapshot = shelf.catalogSnapshot
        shelf.performBatch {
            #expect(throws: CoreError.self) { try shelf.setFavorite(item, kept: false, expecting: snapshot) }
        }
        #expect(shelf.catalogSnapshot == snapshot)
    }
}
