import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite struct TideShelfTests {
    private func archive(_ index: Int?, total: Int?, id: String = "c1", pages: Int = 8) throws -> DownloadStore.Chapter {
        var chapter = DownloadStore.Chapter(sourceKey: "offline", comicID: "1", comicTitle: "Offline",
                                           chapterID: id, chapterTitle: "Chapter \(id)",
                                           pages: (1...pages).map { "p\($0)" }, files: [])
        if let index, let total { chapter.position = try #require(DownloadStore.ChapterPosition(index: index, total: total)) }
        return chapter
    }

    @Test func reopeningAChapterUsesCatalogPositionNotDownloadCount() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        let first = try archive(0, total: 2)
        shelf.recordDownloadedPage(first, page: 3, opened: true)
        let opened = try #require(shelf.entry(source: "offline", id: "1"))
        #expect(opened.chapterIndex == 0 && opened.unitCount == 2)
        #expect(opened.pageCount == 8 && opened.page == 3)
        #expect(abs(opened.workFraction - 0.1875) < 0.000001)
        // One work at 18.75% among eight; the other seven stay unstarted.
        #expect(ShelfProgress.average([opened.workFraction, 0, 0, 0, 0, 0, 0, 0]) == 2)
        let reopened = try #require(ShelfStore(directory: root).entry(source: "offline", id: "1"))
        #expect(reopened == opened)
        let second = try archive(1, total: 2)
        shelf.recordDownloadedPage(second, page: 3, opened: true)
        #expect(ShelfStore(directory: root).entry(source: "offline", id: "1")?.workFraction == 0.6875)
        shelf.recordDownloadedPage(second, page: 5, opened: false)
        #expect(ShelfStore(directory: root).entry(source: "offline", id: "1")?.page == 5)
    }

    @Test func legacyDownloadDoesNotInventCatalogOrOverwriteAnotherChapter() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        shelf.record(ShelfHistory(comic: ShelfComic(source: "offline", id: "1", title: "Offline"),
                                  chapter: "Chapter c1", chapterID: "c1", chapterIndex: 0,
                                  page: 3, percent: 38, unitCount: 2, pageCount: 8, time: 100))
        let known = try #require(shelf.entry(source: "offline", id: "1"))
        let unrelated = try archive(nil, total: nil, id: "c2")
        #expect(unrelated.resumePage(from: known) == nil)
        shelf.recordDownloadedPage(unrelated, page: 1, opened: true)
        #expect(shelf.entry(source: "offline", id: "1") == known)
        let same = try archive(nil, total: nil, id: "c1")
        shelf.recordDownloadedPage(same, page: 3, opened: true)
        #expect(shelf.entry(source: "offline", id: "1")?.workFraction == 0.1875)
        #expect(shelf.entry(source: "offline", id: "1")?.unitCount == 2)
        // An unknown chapter in a fresh legacy archive is not counted as began.
        let otherRoot = root.appending(path: "fresh")
        let fresh = ShelfStore(directory: otherRoot)
        fresh.recordDownloadedPage(unrelated, page: 1, opened: true)
        let legacy = try #require(ShelfStore(directory: otherRoot).entry(source: "offline", id: "1"))
        #expect(legacy.chapterPositionUnknown == true && legacy.unitCount == nil && legacy.workFraction == 0)
        let decoded = try JSONDecoder().decode(DownloadStore.Chapter.self,
                                               from: Data(#"{"sourceKey":"offline","comicID":"1","comicTitle":"Old","chapterID":"c2","chapterTitle":"Old c2","pages":["p1"],"files":[]}"#.utf8))
        #expect(decoded.position == nil)
    }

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
