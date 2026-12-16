import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite struct TideShelfTests {
    @Test func skippedUnitsAndUnstartedWorks() {
        let comic = ShelfHistory(comic: ShelfComic(source: "local", id: "c", title: "C"), chapterIndex: 2,
                                 page: 3, percent: 60, unitCount: 8, pageCount: 5)
        #expect(comic.workFraction == 0.325)
        #expect(ShelfProgress.average([comic.workFraction, 0]) == 16)
        #expect(ShelfProgress.average([]) == 0)
        #expect(ShelfProgress.fraction(index: 7, count: 8, within: 1) == 1)
        #expect(ShelfProgress.fraction(index: 4, count: nil, within: 0.35) == 0.35)
        #expect(ShelfProgress.fraction(index: 0, count: 0, within: .nan) == 0)
    }

    @Test func undoRestoresOrderAndLeavesPlaybackIntact() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        let novels = NovelShelfStore(directory: root)
        let a = ShelfComic(source: "a", id: "1", title: "A")
        let b = ShelfComic(source: "b", id: "1", title: "B")
        let n = NovelShelfItem(source: "n", novelID: "1", title: "N")
        shelf.add(a, to: "A")
        shelf.add(a, to: "B")
        shelf.add(b, to: "A")
        novels.add(n)
        novels.add(NovelShelfItem(source: "n", novelID: "2", title: "Second"))
        shelf.recordVideo(provider: "v", videoID: "1", title: "V", seconds: 30, duration: 60, episodeIndex: 3, episodeCount: 7)
        shelf.remove(a, from: "A")
        shelf.remove(a, from: "B")
        novels.remove(source: "n", novelID: "1")
        #expect(shelf.folderHolding(source: "a", id: "1") == nil)
        #expect(!novels.contains(source: "n", novelID: "1"))
        shelf.add(a, to: "A", at: 0)
        shelf.add(a, to: "B", at: 0)
        novels.add(n, at: 1)
        let loaded = ShelfStore(directory: root)
        #expect(loaded.folder(named: "A")?.items == [a, b])
        #expect(loaded.folder(named: "B")?.items == [a])
        #expect(loaded.entry(source: "v", id: "1")?.workFraction == 0.5)
        #expect(NovelShelfStore(directory: root).items.map(\.title) == ["Second", "N"])
    }
}
