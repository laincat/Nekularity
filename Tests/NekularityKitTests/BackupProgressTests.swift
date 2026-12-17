import Foundation
import Testing
@testable import NekularityKit

/// A backup import that takes minutes has to say what it is doing.
///
/// The importer used to be silent until the last row was written, which made a
/// long restore indistinguishable from a stuck one. The callback is the only
/// thing the screen has to draw a step from, so it has to name the source it is
/// installing and then the merge stages that follow.
@MainActor
@Suite("Backup import progress")
struct BackupProgressTests {
    private let script = """
    class Mini extends ComicSource {
        name = "Mini"; key = "mini"; version = "1.0.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
    }
    """

    private func library(_ root: URL) throws -> SourceLibrary {
        let jars = CookieJars(file: nil)
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-test/1")
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN",
                                                     defaultUserAgent: "nk-test/1"), host: host)
        return SourceLibrary(core: core, fetch: { _ in Data() }, cookieJars: jars)
    }

    @Test func importedCopiesInTwoFoldersCanBeRemovedAndRestoredTogether() async throws {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try library(root)
        let shelf = ShelfStore(directory: root)
        let plan = try OrderedJSONDecoder.decode(BackupPlan.self, from: #"""
        {"folders":[
          {"name":"A","items":[{"id":"other","sourceKey":"mini","name":"Before"},
             {"id":"x","sourceKey":"mini","name":"A copy","author":"Author A","cover":"a.jpg"}]},
          {"name":"B","items":[{"id":"x","sourceKey":"mini","name":"B copy","author":"Author B","cover":"b.jpg"},
             {"id":"other","sourceKey":"mini","name":"After"}]}
        ]}
        """#)
        let result = await BackupImporter().apply(plan, library: lib, shelf: shelf, searches: SearchHistoryStore())
        #expect(result.favouritesAdded == 4)
        let original = shelf.folders
        let comic = ShelfComic(source: "mini", id: "x", title: "Newest metadata")
        let removed = try shelf.removeFromAllFolders([comic])
        #expect(removed.map(\.folder) == ["A", "B"])
        #expect(ShelfStore(directory: root).folders.map { $0.items.map(\.title) } == [["Before"], ["After"]])
        try shelf.restoreFavorites(removed)
        #expect(ShelfStore(directory: root).folders == original)
    }

    @Test func backupIndexPageSurvivesOfflineOpenFlushRestartAndOnlineResume() async throws {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lib = try library(root)
        let shelf = ShelfStore(directory: root.appending(path: "Shelf"))
        let plan = try OrderedJSONDecoder.decode(BackupPlan.self, from: #"""
        {"history":[{"sourceKey":"mini","id":"1","title":"Offline","time":1000,"ep":0,"page":6}]}
        """#)
        _ = await BackupImporter().apply(plan, library: lib, shelf: shelf, searches: SearchHistoryStore())
        let imported = try #require(shelf.entry(source: "mini", id: "1"))
        #expect(imported.chapterID == nil && imported.chapter == nil && imported.page == 6)
        var archive = DownloadStore.Chapter(sourceKey: "mini", comicID: "1", comicTitle: "Offline",
                                            chapterID: "ch0", chapterTitle: "First",
                                            pages: (1...8).map { "p\($0)" }, files: [])
        archive.position = try #require(DownloadStore.ChapterPosition(index: 0, total: 2))
        #expect(archive.resumePage(from: imported) == 6)
        shelf.recordDownloadedPage(archive, page: 6, opened: true)
        shelf.flush()
        let cold = try #require(ShelfStore(directory: root.appending(path: "Shelf")).entry(source: "mini", id: "1"))
        #expect(cold.chapterID == "ch0" && cold.chapterIndex == 0 && cold.unitCount == 2)
        #expect(cold.page == 6 && cold.pageCount == 8)
        let online: [ComicDetails.Chapter] = [.init(id: "ch0", title: "First", group: nil),
                                             .init(id: "ch1", title: "Second", group: nil)]
        #expect(cold.resumeChapter(in: online) == 0 && cold.page == 6)
        #expect(abs(cold.workFraction - 0.375) < 0.000001)
    }

    @Test func importedLinksNeverReturnInRestartedHistoryOrExport() async throws {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lib = try library(root)
        let store = SearchHistoryStore(directory: root)
        var plan = BackupPlan()
        plan.searchHistory = ["nas:8080/p?tag=nk-privacy-synthetic", "reader@nas:8080/p?tag=nk-privacy-synthetic",
                              "nk-owned。example/p?tag=nk-privacy-synthetic", "Dr.STONE", "海贼王", "https://nk-owned.example/x?token=secret",
                              "reader@nk-owned.example/p?tag=nk-privacy-synthetic",
                              "nk-owned.example/a b?tag=nk-privacy-synthetic", "nk.xn--fiqs8s/p?q=a b",
                              "nk-owned.example./x?tag=secret", "[::1]:18731/p?token=secret", "localhost:18731/p"]
        let imported = await BackupImporter().apply(plan, library: lib, shelf: ShelfStore(directory: root.appending(path: "Shelf")), searches: store)
        #expect(imported.searchesAdded == 2)
        #expect(store.queries == ["Dr.STONE", "海贼王"])
        let restarted = SearchHistoryStore(directory: root)
        #expect(restarted.queries == ["Dr.STONE", "海贼王"])
        let archive = try await lib.core.exportBackup(searchHistory: restarted.queries.reversed())
        let file = root.appending(path: "export.venera")
        try archive.write(to: file)
        let unwind = root.appending(path: "unwind", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unwind, withIntermediateDirectories: true)
        let readPlan = try await lib.core.readBackup(path: file.path, tempDir: unwind.path, knownKeys: [])
        #expect(readPlan.searchHistory == ["海贼王", "Dr.STONE"]) // Core preserves the exported oldest-first order.
        let target = root.appending(path: "empty")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let restore = try await lib.core.planBackup(path: file.path, tempDir: target.path, knownKeys: [])
        let empty = SearchHistoryStore(directory: target)
        let result = await BackupImporter().apply(restore, library: lib, shelf: ShelfStore(directory: target), searches: empty)
        #expect(result.searchesAdded == 2)
        #expect(restore.searchHistory == ["海贼王", "Dr.STONE"])
        #expect(SearchHistoryStore(directory: target).queries == ["海贼王", "Dr.STONE"])
    }

    @Test func theImportNamesTheSourceItIsInstalling() async throws {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let lib = try library(root)
        var plan = BackupPlan()
        plan.sources = [BackupSource(key: "mini", script: script, data: nil)]
        plan.history = [BackupHistory(sourceKey: "mini", id: "c1", title: "作品",
                                      subtitle: nil, cover: nil, time: 0, ep: 0, page: 1)]
        var stages: [String] = []

        let result = await BackupImporter().apply(
            plan, library: lib, shelf: ShelfStore(directory: root),
            searches: SearchHistoryStore(directory: root),
            progress: { stages.append($0) })

        #expect(result.sourcesInstalled == 1)
        #expect(result.historyAdded == 1)
        #expect(stages.contains { $0.contains("mini") }, "the source being installed was never named: \(stages)")
        #expect(stages.contains { $0.contains("阅读历史") }, "the merge stage was never announced: \(stages)")
    }
}
