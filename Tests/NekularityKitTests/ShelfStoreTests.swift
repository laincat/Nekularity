import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite struct ShelfStoreTests {
    func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID().uuidString)")
    }

    func comic(_ id: String, title: String = "标题") -> ShelfComic {
        ShelfComic(source: "copy_manga", id: id, title: title, author: "作者", cover: "https://x/1.jpg")
    }

    @Test func resumeFollowsChapterIdentityAcrossCatalogChanges() {
        let chapters = [ComicDetails.Chapter(id: "new", title: "新增"),
                        ComicDetails.Chapter(id: "saved", title: "原章")]
        var saved = ShelfHistory(comic: comic("1"), chapter: "原章", chapterIndex: 0, page: 3)
        #expect(saved.resumeChapter(in: chapters) == 1)
        #expect(saved.resumeChapter(in: chapters + [.init(id: "duplicate", title: "原章")]) == nil)
        saved.chapterID = "saved"
        #expect(saved.resumeChapter(in: [.init(id: "saved", title: "已改名")]) == 0)
        #expect(saved.resumeChapter(in: [.init(id: "different", title: "原章")]) == nil)
        #expect(saved.resumeChapter(in: []) == nil)
        #expect(ShelfHistory(comic: comic("single"), chapter: "阅读").resumeChapter(in: []) == 0)
    }

    @Test func oneEntryPerComicNewestFirst() {
        let store = ShelfStore(directory: directory())
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 1 话", chapterIndex: 0, time: 10))
        store.record(ShelfHistory(comic: comic("2"), chapter: "第 1 话", chapterIndex: 0, time: 20))
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 9 话", chapterIndex: 8, time: 30))

        let history = store.recentHistory()
        #expect(history.count == 2)
        #expect(history.first?.id == "1")
        #expect(history.first?.chapter == "第 9 话")
        #expect(history.last?.id == "2")
    }

    @Test func historyNeedsIdentity() {
        let store = ShelfStore(directory: directory())
        store.record(ShelfHistory(comic: ShelfComic(source: "", id: "", title: "x")))
        #expect(store.recentHistory().isEmpty)
        #expect(store.lastError != nil)
    }

    @Test func progressKeepsTheEntryInPlace() {
        let store = ShelfStore(directory: directory())
        store.record(ShelfHistory(comic: comic("old"), time: 10))
        store.record(ShelfHistory(comic: comic("new"), time: 20))

        #expect(store.updateProgress(source: "copy_manga", id: "old", chapter: "第 5 话",
                                    chapterIndex: 4, page: 12, percent: 37))
        let history = store.recentHistory()
        #expect(history.first?.id == "new")
        #expect(history.last?.chapter == "第 5 话")
        #expect(history.last?.percent == 37)
        #expect(history.last?.page == 12)

        // Out of range values are clamped, and an unknown comic is not added.
        store.updateProgress(source: "copy_manga", id: "old", page: -3, percent: 250)
        #expect(store.recentHistory().last?.percent == 100)
        #expect(!store.updateProgress(source: "copy_manga", id: "absent"))
        #expect(store.recentHistory().count == 2)
    }

    @Test func importDoesNotLoseANewerLocalPosition() {
        let store = ShelfStore(directory: directory())
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 3 话", time: 50))
        #expect(!store.merge(ShelfHistory(comic: comic("1"), chapter: "第 1 话", time: 10)))
        #expect(store.recentHistory().first?.chapter == "第 3 话")
        #expect(store.merge(ShelfHistory(comic: comic("1"), chapter: "第 9 话", time: 90)))
        #expect(store.recentHistory().first?.chapter == "第 9 话")
    }

    @Test func foldersHoldOneCopyOfAComic() {
        let store = ShelfStore(directory: directory())
        #expect(store.add(comic("1")))
        #expect(!store.add(comic("1")))
        #expect(store.folderHolding(source: "copy_manga", id: "1") == ShelfStore.defaultFolder)
        #expect(store.counts.favourites == 1)

        store.remove(comic("1"))
        #expect(store.folderHolding(source: "copy_manga", id: "1") == nil)
    }

    @Test func foldersCanBeCreatedRenamedAndDeleted() {
        let store = ShelfStore(directory: directory())
        store.createFolder("  稍后读 ")
        store.createFolder("稍后读")
        #expect(store.folders.map(\.name) == ["稍后读"])

        store.add(comic("1"), to: "稍后读")
        store.renameFolder("稍后读", to: "以后看")
        #expect(store.folderHolding(source: "copy_manga", id: "1") == "以后看")
        #expect(store.folderNames().contains("收藏"))

        store.deleteFolder("以后看")
        #expect(store.folderHolding(source: "copy_manga", id: "1") == nil)
    }

    @Test func movingTakesTheComicOutOfItsFolder() {
        let store = ShelfStore(directory: directory())
        store.add(comic("1"), to: "甲")
        #expect(store.move(comic("1"), to: "乙"))
        #expect(store.folderHolding(source: "copy_manga", id: "1") == "乙")
        #expect(store.folder(named: "甲")?.items.isEmpty == true)
        #expect(!store.move(comic("1"), to: "乙"))
    }

    @Test func shelfSurvivesReopening() {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 2 话", chapterIndex: 1, time: 7))
        store.add(comic("2"))

        let again = ShelfStore(directory: dir)
        #expect(again.recentHistory().first?.chapter == "第 2 话")
        #expect(again.counts.favourites == 1)
        #expect(again.lastError == nil)
    }

    @Test func brokenFileIsReportedNotOverwritten() throws {
        let dir = directory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: dir.appending(path: "shelf.json"))
        let store = ShelfStore(directory: dir)
        #expect(store.recentHistory().isEmpty)
        #expect(store.lastError != nil)
        // The file is still there, untouched by opening it.
        #expect(try Data(contentsOf: dir.appending(path: "shelf.json")) == Data("{".utf8))
    }

    @Test func entryFindsOneComicPosition() {
        let store = ShelfStore(directory: directory())
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 2 话", chapterIndex: 1, page: 7, percent: 33, time: 10))
        store.record(ShelfHistory(comic: comic("2"), chapter: "第 1 话", chapterIndex: 0, time: 20))
        #expect(store.entry(source: "copy_manga", id: "1")?.page == 7)
        #expect(store.entry(source: "copy_manga", id: "2")?.chapterIndex == 0)
        #expect(store.entry(source: "copy_manga", id: "3") == nil)
        // Another source with the same id is another comic.
        #expect(store.entry(source: "manga_dex", id: "1") == nil)
    }

    @Test func progressKeepsTheEntryPlace() {
        let store = ShelfStore(directory: directory())
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 1 话", chapterIndex: 0, time: 10))
        store.record(ShelfHistory(comic: comic("2"), chapter: "第 1 话", chapterIndex: 0, time: 20))
        #expect(store.updateProgress(source: "copy_manga", id: "1", page: 4, percent: 12))
        #expect(store.recentHistory().first?.id == "2")
        #expect(store.entry(source: "copy_manga", id: "1")?.page == 4)
        #expect(store.entry(source: "copy_manga", id: "1")?.percent == 12)
        // An unknown comic is not added by a scroll.
        #expect(!store.updateProgress(source: "copy_manga", id: "9", page: 2, percent: 5))
        #expect(store.entry(source: "copy_manga", id: "9") == nil)
    }

    @Test func resumePageOnlyForTheSameChapter() {
        let store = ShelfStore(directory: directory())
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 3 话", chapterIndex: 2, page: 7, time: 10))

        #expect(store.resumePage(source: "copy_manga", id: "1", chapterIndex: 2, pageCount: 20) == 7)
        // Another chapter starts at the top.
        #expect(store.resumePage(source: "copy_manga", id: "1", chapterIndex: 1, pageCount: 20) == nil)
        // A page past the end is not a position this chapter has.
        #expect(store.resumePage(source: "copy_manga", id: "1", chapterIndex: 2, pageCount: 5) == nil)
        // Page one is the top already.
        store.record(ShelfHistory(comic: comic("2"), chapter: "第 1 话", chapterIndex: 0, page: 1, time: 20))
        #expect(store.resumePage(source: "copy_manga", id: "2", chapterIndex: 0, pageCount: 10) == nil)
        // Unknown comics and empty chapters have nowhere to go.
        #expect(store.resumePage(source: "copy_manga", id: "9", chapterIndex: 0, pageCount: 10) == nil)
        #expect(store.resumePage(source: "copy_manga", id: "1", chapterIndex: 2, pageCount: 0) == nil)
    }

    func page(_ url: String, page: Int = 3, time: Int = 10) -> KeptPage {
        KeptPage(source: "copy_manga", comicID: "1", comicTitle: "标题",
                 chapterID: "ch-1", chapterIndex: 2, chapterName: "第03话",
                 page: page, url: url, time: time)
    }

    @Test func keptPagesAreOnePerAddressNewestFirst() {
        let store = ShelfStore(directory: directory())
        #expect(store.keepPage(page("https://x/a.jpg", time: 10)))
        #expect(store.keepPage(page("https://x/b.jpg", time: 20)))
        // Keeping the same address again moves it, it does not duplicate it.
        #expect(!store.keepPage(page("https://x/a.jpg", time: 30)))

        let kept = store.keptPages()
        #expect(kept.count == 2)
        #expect(kept.first?.url == "https://x/a.jpg")
        #expect(store.isKept(source: "copy_manga", comicID: "1", url: "https://x/b.jpg"))
        #expect(!store.isKept(source: "copy_manga", comicID: "2", url: "https://x/b.jpg"))
    }

    @Test func keptPageNeedsIdentity() {
        let store = ShelfStore(directory: directory())
        #expect(!store.keepPage(KeptPage(source: "", comicID: "1", comicTitle: "x",
                                         chapterID: "c", chapterIndex: 0, page: 1, url: "u")))
        #expect(store.keptPages().isEmpty)
        #expect(store.lastError != nil)
    }

    @Test func keptPagesUseTheDesktopKeyNames() throws {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        store.keepPage(page("https://x/a.jpg"))
        let text = try String(contentsOf: dir.appending(path: "shelf.json"), encoding: .utf8)
        #expect(text.contains("\"comicId\""))
        #expect(text.contains("\"chapterId\""))
        #expect(text.contains("\"pictures\""))

        // The desktop client reads the same keys back.
        let reopened = ShelfStore(directory: dir)
        #expect(reopened.keptPages().first?.comicID == "1")
        #expect(reopened.keptPages().first?.chapterName == "第03话")
        #expect(reopened.keptPages().first?.page == 3)
        #expect(reopened.keptPages().first?.time == 10)
    }

    @Test func anEmptyShelfOmitsPictures() throws {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        store.record(ShelfHistory(comic: comic("1"), time: 10))
        let text = try String(contentsOf: dir.appending(path: "shelf.json"), encoding: .utf8)
        #expect(!text.contains("pictures"))
    }

    @Test func importDoesNotPushAnOlderKeptPage() {
        let store = ShelfStore(directory: directory())
        store.keepPage(page("https://x/a.jpg", time: 50))
        #expect(!store.merge(page("https://x/a.jpg", time: 10)))
        #expect(store.keptPages().first?.time == 50)
        #expect(store.merge(page("https://x/b.jpg", time: 60)))
        #expect(store.keptPages().count == 2)
    }

    /// Taking one comic off the history leaves the others, and the change
    /// survives reopening: the desktop has the same rule, tested the same way.
    @Test func forgettingOneHistoryEntryKeepsTheOthers() {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 1 话", chapterIndex: 0, time: 10))
        store.record(ShelfHistory(comic: comic("2"), chapter: "第 1 话", chapterIndex: 0, time: 20))

        store.forgetHistory(source: "copy_manga", id: "1")

        #expect(store.history.count == 1)
        #expect(store.history.first?.id == "2")
        #expect(ShelfStore(directory: dir).history.count == 1)
    }

    /// A forgotten kept page is gone from the file too, not only from memory.
    @Test func forgettingAPagePersists() {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        let kept = page("https://x/a.jpg", time: 10)
        store.merge(kept)
        #expect(store.keptPages().count == 1)

        store.forgetPage(kept)

        #expect(store.keptPages().isEmpty)
        #expect(ShelfStore(directory: dir).keptPages().isEmpty)
    }

    @Test func unchangedProgressSkipsDiskWriteAndRapidFlipsCoalesceOnFlush() throws {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        store.progressSaveDelay = .seconds(60)
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 1 话", chapterIndex: 0, page: 1, percent: 10, time: 100))
        let writesAfterRecord = store.diskWriteCount
        #expect(writesAfterRecord == 1)

        // Identical progress values do not mark dirty or write.
        #expect(store.updateProgress(source: "copy_manga", id: "1", chapter: "第 1 话", chapterIndex: 0, page: 1, percent: 10))
        store.flush()
        #expect(store.diskWriteCount == writesAfterRecord)

        // Rapid page turns stay in memory until flush, then persist the latest position once.
        for page in 2...15 {
            #expect(store.updateProgress(source: "copy_manga", id: "1", page: page, percent: min(100, page * 5)))
        }
        #expect(store.diskWriteCount == writesAfterRecord)
        #expect(store.entry(source: "copy_manga", id: "1")?.page == 15)

        store.flush()
        #expect(store.diskWriteCount == writesAfterRecord + 1)

        let reopened = ShelfStore(directory: dir)
        #expect(reopened.entry(source: "copy_manga", id: "1")?.page == 15)
        #expect(reopened.entry(source: "copy_manga", id: "1")?.percent == 75)
    }

    @Test func everySelectionRestoresOriginalOrder() throws {
        var checked = 0
        for size in 1...12 {
            let store = ShelfStore()
            let original = (0..<size).map { comic(String($0)) }
            for item in original { store.add(item) }
            for mask in 0..<(1 << size) {
                let selected = original.indices.filter { mask & (1 << $0) != 0 }.map { original[$0] }
                let receipt = try store.removeFromAllFolders(selected)
                try store.restoreFavorites(receipt)
                guard store.folders.first?.items == original else {
                    Issue.record("Undo order mismatch at size \(size), mask \(mask)")
                    return
                }
                checked += 1
            }
        }
        #expect(checked == 8190)
    }

    @Test func newerUndoFailureBlocksOlderMetadataUntilRetry() throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = ShelfStore(directory: dir)
        let old = ShelfComic(source: "s", id: "x", title: "Old")
        let fresh = ShelfComic(source: "s", id: "x", title: "Fresh")
        shelf.add(old)
        let earlier = try shelf.removeFromAllFolders([old])
        shelf.add(fresh)
        let later = try shelf.removeFromAllFolders([fresh])
        for turn in 0..<3 {
            var order = ShelfUndo.RetryOrder()
            shelf.fileWriter = nil
            if turn < 2 { shelf.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) } }
            let error = order.attempt(.comics) { try shelf.restoreFavorites(later) }
            var reachedOlder = false
            _ = order.attempt(.comics) { reachedOlder = true; try shelf.restoreFavorites(earlier) }
            var reachedVideo = false
            _ = order.attempt(.videos) { reachedVideo = true }
            #expect(reachedVideo && reachedOlder == (turn == 2))
            #expect((error == nil) == (turn == 2))
            #expect(ShelfStore(directory: dir).folders.first?.items == (turn == 2 ? [fresh] : []))
        }
    }

    @Test func identicalDirtyNovelSelectionNeedsAConfirmedWrite() throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let novels = NovelShelfStore(directory: dir)
        let novel = NovelShelfItem(source: "s", novelID: "n", title: "New N")
        novels.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        novels.add(novel)
        #expect(novels.hasPendingWrites)
        #expect(throws: CocoaError.self) { try novels.replaceSelection(with: [novel]) }
        #expect(novels.hasPendingWrites && NovelShelfStore(directory: dir).items.isEmpty)
        novels.fileWriter = nil
        try novels.replaceSelection(with: [novel])
        #expect(!novels.hasPendingWrites && NovelShelfStore(directory: dir).items == [novel])
    }

    @Test func novelSelectionFailureAndRetryPreserveNewerFrontAddition() throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let novels = NovelShelfStore(directory: dir)
        let original = ["X", "Y", "Z"].map { NovelShelfItem(source: "s", novelID: $0, title: $0) }
        try novels.replaceSelection(with: original)
        novels.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try novels.replaceSelection(with: [original[2]]) }
        #expect(novels.items == original && NovelShelfStore(directory: dir).items == original)
        novels.fileWriter = nil
        let newer = NovelShelfItem(source: "s", novelID: "X", title: "New X")
        try novels.replaceSelection(with: [newer, original[2]])
        let restored = ShelfUndo.restore(original: original.map(\.key), removed: Array(original.prefix(2)),
                                         current: novels.items, additionsAtFront: true, key: { $0.key })
        #expect(restored == [newer, original[1], original[2]])
        novels.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try novels.replaceSelection(with: restored) }
        #expect(novels.items == [newer, original[2]])
        novels.fileWriter = nil
        try novels.replaceSelection(with: restored)
        #expect(NovelShelfStore(directory: dir).items == restored)
    }

    @Test func moveUsesExactSourceFolderAndKeepsBothCopiesOnConflict() throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ShelfStore(directory: dir)
        let a = ShelfComic(source: "s", id: "1", title: "A", author: "author A")
        let b = ShelfComic(source: "s", id: "1", title: "B", author: "author B")
        store.add(a, to: "A")
        store.add(b, to: "B")
        store.createFolder("C")
        let before = store.folders
        let writes = store.diskWriteCount
        #expect(!store.move(b, from: "B", to: "A"))
        #expect(store.folders == before && store.diskWriteCount == writes)
        #expect(store.lastError != nil && !store.hasPendingWrites)
        var attempts = 0
        store.fileWriter = { _, _ in attempts += 1; throw CocoaError(.fileWriteOutOfSpace) }
        #expect(!store.move(b, from: "B", to: "C"))
        #expect(attempts == 1 && store.folders == before)
        #expect(ShelfStore(directory: dir).folders == before)
        store.fileWriter = nil
        #expect(store.move(a, from: "B", to: "C"))
        #expect(store.diskWriteCount == writes + 1)
        let cold = ShelfStore(directory: dir)
        #expect(cold.folder(named: "A")?.items == [a])
        #expect(cold.folder(named: "B")?.items.isEmpty == true)
        #expect(cold.folder(named: "C")?.items == [b])
    }

    @Test func moveCommitsOnceAndTailUndoKeepsOrder() throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ShelfStore(directory: dir)
        let original = [comic("X"), comic("Y"), comic("Z")]
        store.performBatch { for item in original { store.add(item, to: "A") } }
        #expect(store.diskWriteCount == 1)
        let tail = try store.removeFromAllFolders(Array(original.dropFirst()))
        try store.restoreFavorites(tail)
        #expect(store.folder(named: "A")?.items == original)
        let other = ShelfStore(directory: dir.appending(path: "other"))
        other.createFolder("A")
        #expect(throws: CoreError.self) { try other.restoreFavorites(tail) }
        var calls = 0
        store.fileWriter = { _, _ in calls += 1; throw CocoaError(.fileWriteOutOfSpace) }
        #expect(!store.move(original[1], to: "B"))
        #expect(calls == 1 && store.folder(named: "A")?.items == original)
        #expect(ShelfStore(directory: dir).folders == store.folders)
        store.fileWriter = nil
        let before = store.diskWriteCount
        #expect(store.move(original[1], to: "B"))
        #expect(store.diskWriteCount == before + 1)
        #expect(ShelfStore(directory: dir).folder(named: "B")?.items == [original[1]])
    }

    @Test func performBatchWritesOnceAndPreservesNewerEntries() {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        store.record(ShelfHistory(comic: comic("keep"), chapter: "本地新进度", chapterIndex: 5, page: 9, time: 500))
        let baseline = store.diskWriteCount

        store.performBatch {
            #expect(!store.merge(ShelfHistory(comic: comic("keep"), chapter: "旧备份", chapterIndex: 1, page: 2, time: 100)))
            for i in 1...25 {
                #expect(store.merge(ShelfHistory(comic: comic("b\(i)"), chapter: "第 \(i) 话", chapterIndex: i, time: 200 + i)))
                #expect(store.add(comic("b\(i)"), to: "导入"))
            }
        }

        #expect(store.diskWriteCount == baseline + 1)
        let reopened = ShelfStore(directory: dir)
        #expect(reopened.entry(source: "copy_manga", id: "keep")?.chapter == "本地新进度")
        #expect(reopened.counts.history == 26)
        #expect(reopened.counts.favourites == 25)
    }

    @Test func multiFolderRemovalAndUndoKeepImportedMetadataAndOrder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "favorites-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Old desktop/backup format: the same identity can have distinct copies.
        let data = Data(#"""
        {"history":[],"folders":[
          {"name":"A","items":[{"source":"probe","id":"other","title":"Before"},
             {"source":"probe","id":"x","title":"A copy","author":"Author A","cover":"a.jpg"}]},
          {"name":"B","items":[{"source":"probe","id":"x","title":"B copy","author":"Author B","cover":"b.jpg"},
             {"source":"other","id":"x","title":"Other source"}]}
        ]}
        """#.utf8)
        try data.write(to: root.appending(path: "shelf.json"))
        let store = ShelfStore(directory: root)
        let original = store.folders
        let comic = ShelfComic(source: "probe", id: "x", title: "Live metadata")
        let removed = try store.removeFromAllFolders([comic, comic])
        #expect(removed.map(\.folder) == ["A", "B"])
        #expect(store.diskWriteCount == 1)
        #expect(store.folder(named: "A")?.items.map(\.title) == ["Before"])
        #expect(store.folder(named: "B")?.items.map(\.title) == ["Other source"])
        #expect(ShelfStore(directory: root).folders == store.folders)
        #expect(try store.removeFromAllFolders([comic]).isEmpty)
        #expect(store.diskWriteCount == 1)

        try store.restoreFavorites(removed)
        #expect(store.diskWriteCount == 2)
        #expect(store.folders == original)
        #expect(ShelfStore(directory: root).folders == original)
        try store.restoreFavorites(removed)
        #expect(store.diskWriteCount == 2)
        store.remove(comic, from: "B")
        #expect(store.folder(named: "A")?.items == original[0].items)
        #expect(store.folder(named: "B")?.items.map(\.title) == ["Other source"])
    }

    @Test func failedMultiFolderWritesKeepTheOriginalDataAndAllowRetry() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "favorites-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root)
        let comic = ShelfComic(source: "probe", id: "x", title: "Saved")
        store.add(comic, to: "A")
        store.add(comic, to: "B")
        let original = store.folders
        store.fileWriter = { _, _ in throw CocoaError(.fileWriteUnknown) }
        #expect(throws: CocoaError.self) { try store.removeFromAllFolders([comic]) }
        #expect(store.folders == original)
        #expect(ShelfStore(directory: root).folders == original)
        store.fileWriter = nil
        let removed = try store.removeFromAllFolders([comic])
        let withoutComic = store.folders
        store.fileWriter = { _, _ in throw CocoaError(.fileWriteUnknown) }
        #expect(throws: CocoaError.self) { try store.restoreFavorites(removed) }
        #expect(store.folders == withoutComic)
        #expect(ShelfStore(directory: root).folders == withoutComic)
        store.fileWriter = nil
        try store.restoreFavorites(removed)
        #expect(ShelfStore(directory: root).folders == original)
    }

    @Test func failedWriteKeepsDirtyStateAndRetriesOnNextFlush() throws {
        let dir = directory()
        let store = ShelfStore(directory: dir)
        store.progressSaveDelay = .seconds(60)
        store.record(ShelfHistory(comic: comic("1"), chapter: "第 1 话", chapterIndex: 0, page: 1, time: 10))
        let baseline = store.diskWriteCount

        var shouldFail = true
        store.fileWriter = { data, url in
            if shouldFail { throw CoreError("disk full") }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }

        #expect(store.updateProgress(source: "copy_manga", id: "1", page: 8, percent: 40))
        store.flush()
        #expect(store.lastError != nil)
        #expect(store.diskWriteCount == baseline)

        shouldFail = false
        store.flush()
        #expect(store.lastError == nil)
        #expect(store.diskWriteCount == baseline + 1)

        let reopened = ShelfStore(directory: dir)
        #expect(reopened.entry(source: "copy_manga", id: "1")?.page == 8)
    }
}

@Suite("Watching counts as history")
@MainActor
struct VideoHistoryTests {
    private func store() throws -> ShelfStore {
        let root = FileManager.default.temporaryDirectory.appending(path: "shelf-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ShelfStore(directory: root)
    }

    @Test("a video lands in the same history list a chapter does")
    func recordsVideo() throws {
        let shelf = try store()
        shelf.recordVideo(provider: "probe", videoID: "1", title: "示例剧", episode: "第 1 集",
                          seconds: 60, duration: 240)
        let entry = try #require(shelf.history.first)
        #expect(entry.isVideo)
        #expect(entry.chapter == "第 1 集")
        #expect(entry.seconds == 60)
        // A quarter in: the same 0–100 the reader's progress bar uses.
        #expect(entry.videoPercent == 25)
        #expect(shelf.recentHistory().count == 1)
    }

    @Test("watching the same episode again moves it to the top instead of duplicating it")
    func replacesRatherThanAppends() throws {
        let shelf = try store()
        shelf.recordVideo(provider: "probe", videoID: "1", title: "示例剧", seconds: 10, duration: 100)
        shelf.recordVideo(provider: "probe", videoID: "2", title: "另一部", seconds: 5, duration: 100)
        shelf.recordVideo(provider: "probe", videoID: "1", title: "示例剧", seconds: 90, duration: 100)
        #expect(shelf.history.count == 2)
        #expect(shelf.history.first?.id == "1")
        #expect(shelf.history.first?.videoPercent == 90)
    }

    @Test("an unknown length leaves the percentage unknown rather than inventing one")
    func unknownDuration() throws {
        let shelf = try store()
        shelf.recordVideo(provider: "probe", videoID: "1", title: "示例剧", seconds: 30, duration: 0)
        #expect(shelf.history.first?.videoPercent == nil)
    }
}

@Suite("Resuming a video")
@MainActor
struct VideoResumeTests {
    private func store() throws -> ShelfStore {
        let root = FileManager.default.temporaryDirectory.appending(path: "shelf-resume-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ShelfStore(directory: root)
    }

    @Test("a reopened shelf resumes only the recorded line and episode")
    func episodeIdentitySurvivesReload() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let shelf = ShelfStore(directory: directory)
        shelf.recordVideo(provider: "p", videoID: "show", title: "Show", lineID: "line1", episodeID: "ep2",
                          seconds: 42, duration: 100)
        shelf.recordVideo(provider: "p", videoID: "legacy", title: "Legacy", episode: "Episode 2",
                          seconds: 42, duration: 100)
        let loaded = ShelfStore(directory: directory)
        #expect(loaded.playbackStart(provider: "p", videoID: "show", lineID: "line1", episodeID: "ep2") == 42)
        #expect(loaded.playbackStart(provider: "p", videoID: "show", lineID: "line2", episodeID: "ep2") == nil)
        #expect(loaded.playbackStart(provider: "p", videoID: "show", lineID: "line1", episodeID: "ep1") == nil)
        #expect(loaded.entry(source: "p", id: "legacy")?.resumeSeconds == 42)
        #expect(loaded.playbackStart(provider: "p", videoID: "legacy", lineID: "line1", episodeID: "ep2") == nil)
    }

    @Test("a watched position is offered, a finished one is not")
    func resumes() throws {
        let shelf = try store()
        shelf.recordVideo(provider: "p", videoID: "a", title: "甲", seconds: 120, duration: 600)
        shelf.recordVideo(provider: "p", videoID: "b", title: "乙", seconds: 595, duration: 600)
        shelf.recordVideo(provider: "p", videoID: "c", title: "丙", seconds: 2, duration: 600)
        #expect(shelf.playbackStart(provider: "p", videoID: "a") == 120)
        // Two minutes before the credits is not a favour.
        #expect(shelf.playbackStart(provider: "p", videoID: "b") == nil)
        // Two seconds in is not a position worth keeping.
        #expect(shelf.playbackStart(provider: "p", videoID: "c") == nil)
        #expect(shelf.playbackStart(provider: "p", videoID: "missing") == nil)
        // A length nobody recorded cannot be told apart from "nearly finished",
        // so it is not offered as a position.
        shelf.recordVideo(provider: "p", videoID: "d", title: "丁", seconds: 120, duration: 0)
        #expect(shelf.playbackStart(provider: "p", videoID: "d") == nil)
    }

    @Test func undoKeepsNewerMetadataAndOriginalRelativeOrder() throws {
        let shelf = try store()
        let x = ShelfComic(source: "s", id: "1", title: "X")
        let y = ShelfComic(source: "s", id: "2", title: "Y")
        let z = ShelfComic(source: "s", id: "3", title: "Z")
        shelf.add(x); shelf.add(y); shelf.add(z)
        let removed = try shelf.removeFromAllFolders([x, y])
        let newer = ShelfComic(source: "s", id: "1", title: "X new")
        #expect(shelf.add(newer))
        try shelf.restoreFavorites(removed)
        #expect(shelf.folders[0].items.map(\.title) == ["Y", "Z", "X new"])
        shelf.deleteFolder(ShelfStore.defaultFolder)
        #expect(throws: CoreError.self) { try shelf.restoreFavorites(removed) }
        #expect(shelf.folders.isEmpty, "Undo must not recreate a deleted folder")
    }

    @Test func failedFirstAddRollsBackSoRetryAddsInsteadOfRemoving() throws {
        let shelf = try store()
        let comic = ShelfComic(source: "s", id: "1", title: "X")
        shelf.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(!shelf.add(comic))
        #expect(shelf.folders.isEmpty && shelf.lastError != nil)
        shelf.fileWriter = nil
        #expect(shelf.add(comic))
        #expect(!shelf.add(comic))
        #expect(shelf.folders[0].items == [comic])
    }
}
