import Foundation
import Testing
@testable import NekularityKit

private final class TideFetchCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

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
        let second = try archive(1, total: 2, id: "c2")
        #expect(second.resumePage(from: opened) == nil, "Second chapter must not reuse c1's page")
        #expect(shelf.downloadedPage(for: second) == nil)
        shelf.recordDownloadedPage(second, page: 3, opened: true)
        #expect(ShelfStore(directory: root).entry(source: "offline", id: "1")?.workFraction == 0.6875)
        shelf.recordDownloadedPage(second, page: 5, opened: false)
        #expect(shelf.entry(source: "offline", id: "1")?.page == 5)
        #expect(ShelfStore(directory: root).entry(source: "offline", id: "1")?.page == 3)
        shelf.flush()
        let cold = try #require(ShelfStore(directory: root).entry(source: "offline", id: "1"))
        #expect(cold.chapterID == "c2" && cold.page == 5 && abs(cold.workFraction - 0.8125) < 0.000001)
        #expect(cold.chapterIndex == 1 && cold.unitCount == 2 && cold.pageCount == 8)
    }

    @Test func sameSecondReadingOrderSurvivesChapterSwitchAndRestart() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        let first = try archive(0, total: 2)
        let second = try archive(1, total: 2, id: "c2")
        shelf.recordDownloadedPage(first, page: 3, opened: true)
        var online = try #require(shelf.entry(source: "offline", id: "1"))
        online.page = 6
        shelf.record(online)
        #expect(shelf.downloadedPage(for: first) == 6)
        shelf.recordDownloadedPage(first, page: 6, opened: true)
        shelf.recordDownloadedPage(first, page: 2, opened: false)
        shelf.flush()
        let cold = ShelfStore(directory: root)
        let saved = try #require(cold.entry(source: "offline", id: "1"))
        #expect(saved.resumeChapter(in: [.init(id: "c1", title: "Chapter c1")]) == 0 && saved.page == 2)
        #expect(cold.updateProgress(source: "offline", id: "1", page: 1))
        cold.recordDownloadedPage(second, page: 4, opened: true)
        cold.flush()
        let reopened = ShelfStore(directory: root)
        #expect(reopened.downloadedPage(for: first) == 1)
        #expect(reopened.downloadedPage(for: second) == 4)
    }

    @Test func crossChapterPagesSurviveFirstOnlineReadShortArchiveAndHistoryDeletion() throws {
        for offlineFirst in [true, false] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let shelf = ShelfStore(directory: root)
            let first = try archive(0, total: 2)
            let second = try archive(1, total: 2, id: "c2")
            let book = ShelfComic(source: "offline", id: "1", title: "Book")
            if offlineFirst { shelf.recordDownloadedPage(first, page: 6, opened: true) }
            else {
                shelf.record(ShelfHistory(comic: book, chapter: "Old title", chapterID: "c1", page: 1, unitCount: 2, pageCount: 8))
                #expect(shelf.updateProgress(source: "offline", id: "1", page: 6))
            }
            shelf.recordDownloadedPage(second, page: 4, opened: true)
            let cold = ShelfStore(directory: root)
            let wanted = try #require(cold.chapterPage(source: "offline", comicID: "1", chapterID: "c1"))
            #expect(wanted == 6 && cold.downloadedPage(for: first) == 6)
            cold.record(ShelfHistory(comic: book, chapter: "New title", chapterID: "c1", page: wanted, unitCount: 2, pageCount: 8))
            let short = try archive(0, total: 2, pages: 3)
            cold.recordDownloadedPage(short, page: 3, opened: true)
            cold.flush()
            #expect(ShelfStore(directory: root).downloadedPage(for: first) == 6)
            cold.recordDownloadedPage(first, page: 1, opened: false)
            cold.flush()
            #expect(cold.downloadedPage(for: first) == 1 && cold.downloadedPage(for: second) == 4)
            cold.forgetHistory(source: "offline", id: "1")
            let cleared = ShelfStore(directory: root)
            #expect(cleared.downloadedPage(for: first) == nil && cleared.downloadedPage(for: second) == nil)
            #expect(ShelfHistory(comic: book, chapter: "阅读", page: 3, unitCount: 0, pageCount: 8).workFraction == 0.375)
            cold.recordVideo(provider: "v", videoID: "movie", title: "Movie", seconds: 30, duration: 60)
            #expect(cold.entry(source: "v", id: "movie")?.workFraction == 0.5)
        }
    }

    @Test func onlineShortResponseClampsOnlyTheViewport() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        let first = try archive(0, total: 2)
        shelf.recordDownloadedPage(first, page: 6, opened: true)
        let saved = try #require(shelf.entry(source: "offline", id: "1"))
        let short = shelf.readingStart(source: "offline", comicID: "1", chapterID: "c1", matching: saved, count: 3)
        #expect(short.truncated && short.displayed == 3)
        shelf.flush()
        let cold = ShelfStore(directory: root)
        #expect(cold.entry(source: "offline", id: "1") == saved)
        #expect(cold.chapterPage(source: "offline", comicID: "1", chapterID: "c1") == 6)
        let full = cold.readingStart(source: "offline", comicID: "1", chapterID: "c1", matching: saved, count: 8)
        #expect(full.displayed == 6 && !full.truncated && saved.workFraction == 0.375)
        #expect(cold.updateProgress(source: "offline", id: "1", page: 1, percent: 13))
        cold.flush()
        #expect(ShelfStore(directory: root).downloadedPage(for: first) == 1)
    }

    @Test func freshCatalogUpdatesStaleArchiveWithoutDowngradingOnlineProgress() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        shelf.record(ShelfHistory(comic: ShelfComic(source: "offline", id: "1", title: "Offline"),
                                  chapter: "Chapter c1", chapterID: "c1", chapterIndex: 1,
                                  page: 3, percent: 38, unitCount: 3, pageCount: 8,
                                  catalogUpdatedAt: 200, time: 200))
        let stale = try archive(0, total: 2, id: "c1")
        shelf.recordDownloadedPage(stale, page: 3, opened: true)
        let kept = try #require(ShelfStore(directory: root).entry(source: "offline", id: "1"))
        #expect(kept.chapterIndex == 1 && kept.unitCount == 3 && abs(kept.workFraction - 0.4583333333) < 0.000001)
        var reordered = try archive(0, total: 3, id: "c1")
        reordered.positionUpdatedAt = 100
        shelf.recordDownloadedPage(reordered, page: 3, opened: true)
        #expect(shelf.entry(source: "offline", id: "1")?.chapterIndex == 1)
        reordered.positionUpdatedAt = 300
        shelf.recordDownloadedPage(reordered, page: 3, opened: true)
        #expect(shelf.entry(source: "offline", id: "1")?.chapterIndex == 0)
        #expect(shelf.entry(source: "offline", id: "1")?.catalogUpdatedAt == 300)
        #expect(ShelfStore(directory: root).entry(source: "offline", id: "1")?.unitCount == 3)
    }

    @Test func protectedLegacyArchiveKeepsItsOwnPageAcrossRestart() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        shelf.record(ShelfHistory(comic: ShelfComic(source: "offline", id: "1", title: "Offline"),
                                  chapter: "Chapter c1", chapterID: "c1", chapterIndex: 1,
                                  page: 2, percent: 25, unitCount: 3, pageCount: 8, time: 100))
        let legacy = try archive(nil, total: nil, id: "c2")
        shelf.recordDownloadedPage(legacy, page: 1, opened: true)
        shelf.recordDownloadedPage(legacy, page: 5, opened: false)
        shelf.flush()
        let cold = ShelfStore(directory: root)
        #expect(cold.entry(source: "offline", id: "1")?.chapterIndex == 1)
        #expect(cold.entry(source: "offline", id: "1")?.page == 2)
        #expect(cold.downloadedPage(for: legacy) == 5)
        #expect(cold.entry(source: "offline", id: "1")?.workFraction == (1 + 0.25) / 3)
    }

    @Test func realBackupImportedIndexResumesOfflineAndOnline() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        let imported = ShelfHistory(comic: ShelfComic(source: "offline", id: "1", title: "Offline"),
                                    chapter: nil, chapterID: nil, chapterIndex: 0, page: 6, time: 100)
        shelf.record(imported)
        let first = try archive(0, total: 2)
        #expect(first.resumePage(from: imported) == 6)
        shelf.recordDownloadedPage(first, page: 6, opened: true)
        shelf.flush()
        let cold = try #require(ShelfStore(directory: root).entry(source: "offline", id: "1"))
        #expect(cold.chapterIndex == 0 && cold.unitCount == 2 && cold.page == 6 && cold.pageCount == 8)
        let online: [ComicDetails.Chapter] = [.init(id: "c1", title: "Chapter c1", group: nil),
                                             .init(id: "c2", title: "Chapter c2", group: nil)]
        #expect(cold.resumeChapter(in: online) == 0 && cold.page == 6)
        #expect(abs(cold.workFraction - 0.375) < 0.000001)
        // Ambiguous/no-catalog evidence must not be paired by a title guess.
        let backup = ShelfHistory(comic: imported.comic, chapterIndex: 0, page: 6)
        #expect(try archive(1, total: 2, id: "c2").resumePage(from: backup) == nil)
        #expect(try archive(nil, total: nil, id: "c1").resumePage(from: backup) == nil)
        let conflict = ShelfHistory(comic: imported.comic, chapter: "Chapter c2", chapterID: "c1",
                                    chapterIndex: 0, page: 6, unitCount: 2)
        #expect(try archive(0, total: 2, id: "c2").resumePage(from: conflict) == nil)
        #expect(ShelfHistory(comic: imported.comic, chapterIndex: 0, page: 6).workFraction == 0)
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

    @Test func completeDownloadReusesFilesAndBackfillsMissingPosition() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        let first = DownloadStore.Request(sourceKey: "offline", comicID: "1", comicTitle: "Offline",
                                         chapterID: "c1", chapterTitle: "Chapter c1", pages: ["p1", "p2"],
                                         position: try #require(DownloadStore.ChapterPosition(index: 0, total: 2)))
        let fetched = TideFetchCount()
        store.download(first) { _ in
            fetched.increment()
            return Data("same-page".utf8)
        }
        var wrote: DownloadStore.Chapter?
        for _ in 0..<200 {
            wrote = store.chapter(sourceKey: "offline", comicID: "1", chapterID: "c1")
            if let wrote, store.isComplete(wrote) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let complete = try #require(wrote)
        #expect(fetched.count == 2 && store.isComplete(complete) && complete.position?.index == 0)
        let pageBefore = store.firstPageData(of: complete)
        let manifest = root.appending(path: "manifest.json")
        var rows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [[String: Any]])
        rows[0].removeValue(forKey: "position"); rows[0].removeValue(forKey: "positionUpdatedAt")
        try JSONSerialization.data(withJSONObject: rows).write(to: manifest, options: .atomic)
        let reloaded = DownloadStore(root: root)
        let legacy = try #require(reloaded.chapter(sourceKey: "offline", comicID: "1", chapterID: "c1"))
        #expect(legacy.position == nil && reloaded.isComplete(legacy))
        let refreshed = DownloadStore.Request(sourceKey: "offline", comicID: "1", comicTitle: "Offline",
                                             chapterID: "c1", chapterTitle: "Chapter c1", pages: ["other-url"],
                                             position: try #require(DownloadStore.ChapterPosition(index: 1, total: 3)))
        let refetched = TideFetchCount()
        reloaded.download(refreshed) { _ in
            refetched.increment()
            return Data("must-not-download".utf8)
        }
        let updated = try #require(reloaded.chapter(sourceKey: "offline", comicID: "1", chapterID: "c1"))
        #expect(refetched.count == 0 && updated.position?.index == 1 && updated.position?.total == 3)
        #expect(updated.pages == legacy.pages && updated.files == legacy.files && updated.positionUpdatedAt != nil)
        #expect(reloaded.firstPageData(of: updated) == pageBefore)
        let afterRestart = try #require(DownloadStore(root: root).chapter(sourceKey: "offline", comicID: "1", chapterID: "c1"))
        #expect(afterRestart.position?.index == 1 && afterRestart.position?.total == 3)
        #expect(afterRestart.files == legacy.files)
        let changed = try #require(DownloadStore.ChapterPosition(index: 2, total: 3))
        let stamp = try #require(updated.positionUpdatedAt)
        #expect(!reloaded.updateCatalogPosition(sourceKey: "offline", comicID: "1", chapterID: "c1",
                                                position: changed, updatedAt: stamp - 1))
        reloaded.manifestWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(!reloaded.updateCatalogPosition(sourceKey: "offline", comicID: "1", chapterID: "c1",
                                                position: changed, updatedAt: stamp + 1))
        #expect(reloaded.chapters[updated.id] == updated)
        #expect(DownloadStore(root: root).chapters[updated.id] == updated)
        // A missing stored page is not complete and must not be reported ready.
        try FileManager.default.removeItem(at: root.appending(path: legacy.files[0]))
        #expect(!reloaded.isComplete(updated))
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
