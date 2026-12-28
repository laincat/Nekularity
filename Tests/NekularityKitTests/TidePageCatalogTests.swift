import Foundation
import Testing
@testable import NekularityKit

@Suite("Tide page catalog — snapshot counts and projection")
@MainActor
struct TidePageCatalogTests {
    @Test("Type and union filters precede sorting, paging and the existing cap")
    func workWindows() throws {
        var catalog = TidePageCatalog()
        #expect(catalog.workPage(for: .all).total == 0)
        let first = TidePageWork(id: "comic.a/0", kind: .comic, itemID: "0", title: "Item 0",
                                 sourceKey: "a", progress: 0.1, updatedAt: 1, isFavorite: true)
        catalog.works = [first, first]
        let single = catalog.workPage(for: .all, modules: [.history, .favorite, .resume])
        #expect(single.items == [first])
        #expect(single.total == 1 && single.nextOffset == nil)
        var rows = [first]
        for index in 1...30 {
            rows.append(TidePageWork(id: "comic.a/\(index)", kind: .comic, itemID: String(index),
                                     title: "Item \(index)", sourceKey: "a", progress: Double(index) / 100,
                                     updatedAt: TimeInterval(100 - index), isFavorite: index.isMultiple(of: 2)))
        }
        rows.append(TidePageWork(id: "novel.a/0", kind: .novel, itemID: "0", title: "Item 0",
                                 sourceKey: "a", progress: 0.9, updatedAt: 999, isFavorite: true))
        catalog.works = rows + [first]
        let modules: [TidePageModule] = [.history, .favorite, .resume]
        let page = catalog.workPage(for: .all, modules: modules, kind: .comic, limit: .max, sort: .progress)
        #expect(page.total == 31)
        #expect(page.items.count == 24 && page.items.first?.itemID == "30")
        let offset = try #require(page.nextOffset)
        #expect(offset == 24)
        let tail = catalog.workPage(for: .all, modules: modules, kind: .comic, offset: offset, sort: .progress)
        #expect(tail.total == 31 && tail.items.count == 7 && tail.nextOffset == nil)
        #expect(Set((page.items + tail.items).map(\.id)).count == 31)
        let countOnly = catalog.workPage(for: .favorites, kind: .comic, limit: 0)
        #expect(countOnly.items.isEmpty && countOnly.total == 16 && countOnly.nextOffset == nil)
        #expect(catalog.workPage(for: .history, offset: .max).items.isEmpty)
        #expect(catalog.workPage(for: .history, offset: -1, limit: 1).items.first?.kind == .novel)
        #expect(catalog.workPage(for: .history, kind: .comic, limit: 3, sort: .title).items.map(\.itemID) == ["0", "1", "2"])
        #expect(catalog.works(for: .all, modules: [], limit: 100).count == 24)
        #expect(catalog.works(for: .all, modules: [], limit: 0).count == 1)
        #expect(catalog.workPage(for: .all, modules: [.recommend]).total == nil)
        #expect(catalog.workPage(for: .all, modules: [.updated]).total == nil)
    }

    @Test("Ties survive reversed insertion order and a replacement snapshot cannot expose old rows")
    func stableTies() throws {
        let shelf = ShelfStore()
        let novels = NovelShelfStore()
        let same = (0..<27).map { ShelfComic(source: "provider\($0)", id: "1", title: "同名") }
        func snapshot(_ comics: [ShelfComic]) -> TidePageCatalog {
            for comic in comics {
                shelf.record(ShelfHistory(comic: comic, chapter: "阅读", percent: 10, time: 10))
            }
            return TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: [])
        }
        let a = snapshot(same)
        let b = snapshot(Array(same.reversed()))
        let expected = same.map { "comic." + $0.key }.sorted()
        for sort in TideSort.allCases {
            let first = a.workPage(for: .history, offset: .min, limit: 25, sort: sort)
            let offset = try #require(first.nextOffset)
            let last = a.workPage(for: .history, offset: offset, limit: .max, sort: sort)
            #expect(first.items.count == 24 && first.total == 27)
            #expect((first.items + last.items).map(\.id) == expected)
            #expect(first == b.workPage(for: .history, limit: 24, sort: sort))
            #expect(last.nextOffset == nil && last.items.count == 3)
            let reopened = TidePageCatalog(shelf: ShelfStore().catalogSnapshot, novels: novels.catalogSnapshot, watchlist: [])
            let expired = reopened.workPage(for: .history, offset: offset, sort: sort)
            #expect(expired.items.isEmpty && expired.nextOffset == nil && expired.total == 0)
        }
        #expect(a.workPage(for: .all, limit: .min).items.isEmpty)
        #expect(a.workPage(for: .history, offset: .max, limit: .max).nextOffset == nil)
    }

    @Test("Script-grid spans consume slots before the displayed count is reported")
    func packedRows() {
        #expect(TidePageCatalog.visibleRows(spans: [2, 2, 1, 1, 1], columns: 3, rows: 2) == [0..<1, 1..<3])
        #expect(TidePageCatalog.visibleRows(spans: [0, .max, 1], columns: 2, rows: 1) == [0..<1])
        #expect(TidePageCatalog.visibleRows(spans: [1], columns: 1, rows: 0).isEmpty)
        #expect(TidePageCatalog.visibleRows(spans: [], columns: 2, rows: 2).isEmpty)
    }

    @Test("A metadata refresh is not history; the latest position can move backwards")
    func readingSnapshots() throws {
        let shelf = ShelfStore()
        let novels = NovelShelfStore()
        let comic = ShelfComic(source: "a", id: "1", title: "同名")
        _ = shelf.add(comic)
        _ = shelf.add(comic, to: "另一个收藏夹")
        _ = shelf.add(ShelfComic(source: "b", id: "1", title: "同名"))
        shelf.record(ShelfHistory(comic: comic, chapter: "首话", page: 2, unitCount: 2, pageCount: 10, time: 10))
        _ = novels.add(NovelShelfItem(source: "a", novelID: "1", title: "同名", totalChapters: 4, addedAt: 500))
        let before = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: [])
        #expect(before.workPage(for: .favorites).total == 3)
        #expect(before.workPage(for: .history).items.map(\.id) == ["comic.a/1"])
        #expect(before.workPage(for: .continueReading).items.first?.progress == 0.1)
        #expect(before.workPage(for: .history, kind: .novel).total == 0)
        #expect(before.workPage(for: .all, modules: [.following]).total == nil)
        novels.recordProgress(NovelReadingProgress(source: "a", novelID: "1", title: "同名", chapterID: "c",
                                                   chapterIndex: 1, progress: 0.5, updatedAt: 20))
        let after = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: [])
        let novel = try #require(after.workPage(for: .history).items.first)
        #expect(novel.id == "novel.a/1" && novel.updatedAt == 20 && novel.progress == 0.375)
        #expect(after.workPage(for: .continueReading).total == 2)
        #expect(after.workPage(for: .library).total == 3)
        var earlierPosition = novel
        earlierPosition.progress = 0.125
        earlierPosition.updatedAt = 21
        earlierPosition.progressLabel = "第一章"
        for pair in [[novel, earlierPosition], [earlierPosition, novel]] {
            let result = TidePageCatalog(works: pair).workPage(for: .history)
            #expect(result.items == [earlierPosition])
        }
        _ = novels.remove(source: "a", novelID: "1")
        let removed = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: [])
        #expect(removed.workPage(for: .favorites, kind: .novel).total == 0)
        #expect(removed.workPage(for: .history, kind: .novel).total == 1)
    }

    @Test("Continue watching follows the shelf, not rounded percentages or server display names")
    func videoSnapshots() throws {
        let shelf = ShelfStore()
        let novels = NovelShelfStore()
        for (id, seconds, duration) in [("start", 5, 100), ("end", 95, 100), ("unknown", 20, 0), ("1", 6, 7200)] {
            shelf.recordVideo(provider: "same", videoID: id, title: "同名", seconds: Double(seconds), duration: Double(duration))
        }
        for server in ["s2", "s1"] {
            shelf.recordVideo(provider: "same", videoID: "1", title: "同名", cover: "poster.jpg",
                              serverID: server, seconds: 10, duration: 100)
        }
        let catalog = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot,
                                      watchlist: [("same", "1", "同名", nil), ("same", "1", "同名", nil)])
        let resume = catalog.workPage(for: .continueWatching)
        #expect(resume.total == 3)
        #expect(catalog.workPage(for: .all, modules: [.resume]).items == resume.items)
        #expect(catalog.workPage(for: .favorites).items.map(\.id) == ["video.same/1"])
        #expect(catalog.workPage(for: .history).total == 6)
        #expect(Set(resume.items.compactMap(\.serverID)) == Set(["s1", "s2"]))
        #expect(resume.items.filter(\.isMediaServer).allSatisfy { !$0.isFavorite && $0.cover == nil })
        let ordinary = try #require(resume.items.first { !$0.isMediaServer })
        #expect(ordinary.progress == 6.0 / 7200.0)
        #expect(shelf.entry(source: "same", id: "1")?.videoPercent == 0)
        let broken = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: nil)
        #expect(broken.workPage(for: .all).total == nil)
        #expect(broken.workPage(for: .favorites).total == nil)
        #expect(broken.workPage(for: .favorites, kind: .comic).total == 0)
        #expect(broken.workPage(for: .history).total == 6)
        #expect(broken.workPage(for: .all, modules: [.history, .resume]).total == 6)
        #expect(broken.workPage(for: .all, modules: [.history, .favorite]).total == nil)
        #expect(broken.workPage(for: .continueWatching).total == 3)
        #expect(broken.workPage(for: .continueWatching, modules: [.favorite]).total == nil)
    }

    @Test("Stored integral clocks preserve Int.max without rounding or narrowing hours")
    func integralVideoClocks() throws {
        let shelf = ShelfStore()
        let cases: [(String, Int, Int, String?)] = [
            ("both", .max, .max, "2562047788015215:30:07 / 2562047788015215:30:07"),
            ("position", .max, 65, "2562047788015215:30:07 / 1:05"),
            ("length", 6, .max, "0:06 / 2562047788015215:30:07"),
            ("normal", 3723, 7200, "1:02:03 / 2:00:00"),
            ("negative", .min, 100, nil), ("invalid", 1, .min, nil)
        ]
        for (id, seconds, duration, _) in cases {
            var entry = ShelfHistory(provider: "source", videoID: id, title: id, seconds: seconds, duration: duration)
            entry.percent = nil
            shelf.record(entry)
        }
        let catalog = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: NovelShelfStore().catalogSnapshot, watchlist: [])
        let page = catalog.workPage(for: .history, sort: .progress)
        #expect(page.items.count == cases.count && page.total == cases.count)
        for (id, _, _, expected) in cases {
            let row = try #require(page.items.first { $0.itemID == id })
            #expect(row.progressLabel == expected)
            #expect(row.progress.isFinite && (0...1).contains(row.progress))
        }
        let ids = catalog.workPage(for: .continueWatching).items.map(\.itemID)
        #expect(Set(ids) == Set(["length", "normal"]))
    }

    @Test("Legacy percentage sorts as displayed, but cannot grant resume or override real zero")
    func legacyVideoPositions() throws {
        let shelf = ShelfStore()
        var legacy = ShelfHistory(provider: "source", videoID: "old", title: "Old", duration: 100)
        legacy.seconds = nil
        legacy.percent = 30
        shelf.record(legacy)
        let custom = TidePageWork.videoHistory(legacy, isFavorite: true, progressLabel: "旧标签")
        #expect(custom.progress == 0.3 && custom.progressLabel == "旧标签" && custom.isFavorite)
        var zero = legacy
        zero.id = "zero"
        zero.seconds = 0
        shelf.record(zero)
        var noLength = legacy
        noLength.id = "noLength"
        noLength.seconds = 12
        noLength.duration = nil
        noLength.percent = 10
        shelf.record(noLength)
        var invalid = noLength
        invalid.id = "invalid"
        invalid.percent = Int.max
        shelf.record(invalid)
        shelf.record(ShelfHistory(provider: "source", videoID: "recent", title: "New", seconds: 20, duration: 100))
        let catalog = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: NovelShelfStore().catalogSnapshot, watchlist: [])
        let rows = catalog.workPage(for: .history, sort: .progress).items
        #expect(rows.prefix(2).map(\.itemID) == ["old", "recent"])
        let old = try #require(rows.first { $0.itemID == "old" })
        #expect(old.progress == 0.3 && old.progressLabel == "30%")
        let start = try #require(rows.first { $0.itemID == "zero" })
        #expect(start.progress == 0 && start.progressLabel == "0:00 / 1:40")
        let short = try #require(rows.first { $0.itemID == "noLength" })
        #expect(short.progress == 0.1 && short.progressLabel == "10%")
        let bad = try #require(rows.first { $0.itemID == "invalid" })
        #expect(bad.progress == 0 && bad.progressLabel == nil)
        #expect(catalog.workPage(for: .continueWatching).items.map(\.itemID) == ["recent"])
        #expect(catalog.workPage(for: .all, modules: [.resume]).items.map(\.itemID) == ["recent"])
    }

    @Test("Unknown feed totals do not turn clean official pages into failed inputs")
    func availabilityAndTotals() throws {
        let shelf = ShelfStore()
        let novels = NovelShelfStore().catalogSnapshot
        let clean = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels, watchlist: [])
        let official = TidePageCodec.official().pages.flatMap(\.components)
        let cards = official.filter { [.flipDeck, .stackDeck, .posterGrid].contains($0.kind) }
        #expect(cards.count == 3)
        for card in cards {
            let page = clean.workPage(for: card.source ?? .all, modules: card.modules ?? [])
            #expect(page.items.isEmpty && !page.hasUnavailableInput)
        }
        let deck = try #require(cards.first { $0.kind == .flipDeck })
        let modules = try #require(deck.modules)
        let filters: [[TidePageModule]] = [modules, [.recommend], [.updated]]
        for filter in filters {
            let page = clean.workPage(for: .all, modules: filter)
            #expect(page.items.isEmpty && page.total == nil && !page.hasUnavailableInput)
        }
        let dates = clean.recordPage(for: .upcoming)
        #expect(dates.items.isEmpty && dates.total == nil && dates.hasUnavailableInput)
        #expect(clean.workPage(for: .upcoming).hasUnavailableInput)
        #expect(!clean.recordPage(for: .searches).hasUnavailableInput)
        #expect(!clean.recordPage(for: .all).hasUnavailableInput)
        #expect(!TidePageCatalog.previewSample.recordPage(for: .upcoming).hasUnavailableInput)
        let broken = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels, watchlist: nil)
        let empty = broken.workPage(for: .all, modules: modules)
        #expect(empty.items.isEmpty && empty.total == nil && empty.hasUnavailableInput)
        #expect(broken.workPage(for: .all, modules: [.recommend], limit: 0).hasUnavailableInput)
        #expect(!broken.workPage(for: .history).hasUnavailableInput)
        #expect(!broken.workPage(for: .all, modules: modules, kind: .novel).hasUnavailableInput)
        shelf.add(ShelfComic(source: "s", id: "one", title: "保留"))
        let partial = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels, watchlist: nil)
        let mixed = partial.workPage(for: .all, modules: modules)
        #expect(mixed.hasUnavailableInput && mixed.total == nil && mixed.items.first?.itemID == "one")
        let comics = partial.workPage(for: .favorites, kind: .comic)
        #expect(comics.total == 1 && !comics.hasUnavailableInput)
        let available = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels, watchlist: [])
        let fallback = available.workPage(for: .all, modules: [.updated])
        #expect(!fallback.hasUnavailableInput && fallback.total == nil && fallback.items == mixed.items)
    }

    @Test("Editing unrelated works preserves playback decisions without reviving removed exclusions")
    func resumeAfterEditingWorks() throws {
        let shelf = ShelfStore()
        for position in [5, 50, 95] {
            shelf.record(ShelfHistory(provider: "s", videoID: "\(position)", title: "Video", seconds: position, duration: 100))
        }
        var catalog = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: NovelShelfStore().catalogSnapshot,
                                      watchlist: [("s", "5", "Video", nil)])
        let start = try #require(catalog.works.first { $0.itemID == "5" })
        let end = try #require(catalog.works.first { $0.itemID == "95" })
        #expect(start.isFavorite)
        catalog.works.append(TidePageWork(id: "comic.s/c", kind: .comic, itemID: "c", title: "Comic", sourceKey: "s"))
        #expect(catalog.workPage(for: .continueWatching).items.map(\.itemID) == ["50"])
        catalog.works.reverse()
        #expect(catalog.workPage(for: .all, modules: [.resume]).items.map(\.itemID) == ["50"])
        let index = try #require(catalog.works.firstIndex(of: start))
        var replacement = start
        replacement.progress = 0.4
        catalog.works[index] = replacement
        #expect(Set(catalog.workPage(for: .continueWatching).items.map(\.itemID)) == Set(["5", "50"]))
        catalog.works.removeAll { $0.id == end.id }
        #expect(!catalog.workPage(for: .history).items.contains(end))
        // Reinsert via the public works API, which has only fractional progress,
        // not the old snapshot's clock. It must not inherit an orphaned verdict.
        catalog.works.append(end)
        #expect(catalog.workPage(for: .continueWatching).total == 3)
    }

    @Test("Search-bar overrides never page past six; local keywords are not search results")
    func recentSearches() {
        let store = SearchHistoryStore()
        for index in 0..<35 { store.add("query\(index)") }
        store.add("QUERY34")
        let catalog = TidePageCatalog(searchQueries: store.queries)
        #expect(catalog.searchBarPage().items.count == 3)
        #expect(catalog.searchBarPage(limit: 0).items.isEmpty)
        #expect(catalog.searchBarPage(limit: 6).items.first?.title == "QUERY34")
        for limit in [6, 7, 100, Int.max] {
            let bar = catalog.searchBarPage(limit: limit)
            #expect(bar.items.count == 6 && bar.total == 30 && bar.nextOffset == nil)
        }
        #expect(catalog.recordPage(for: .searches, limit: 100).items.count == 30)
        #expect(catalog.workPage(for: .searches).total == nil)
        #expect(catalog.workPage(for: .all).total == 0)
        #expect(catalog.searchQueries == store.queries)
    }

    @Test("A summary is not a count of one; offsets are absolute within the local snapshot")
    func recordWindows() {
        var catalog = TidePageCatalog(searchQueries: (0..<104).map { "q\($0)" }, downloadsCount: 37,
                                      localComicsCount: 0, localVideosCount: 1, enabledSources: 6)
        let page = catalog.recordPage(for: .searches, limit: 200)
        #expect(page.items.count == 100 && page.total == 104 && page.nextOffset == 100)
        let last = catalog.recordPage(for: .searches, offset: 100)
        #expect(last.items.first?.id == "search.100" && last.items.last?.title == "q103")
        #expect(last.items.count == 4 && last.nextOffset == nil)
        #expect(catalog.recordPage(for: .searches, limit: 0).nextOffset == nil)
        #expect(catalog.recordPage(for: .searches, offset: .min, limit: .max) == page)
        #expect(catalog.recordPage(for: .searches, offset: .max, limit: .max).items.isEmpty)
        #expect(catalog.recordPage(for: .downloads).items.count == 1)
        #expect(catalog.recordPage(for: .downloads).total == 37)
        #expect(catalog.recordPage(for: .downloads, offset: 1).items.isEmpty)
        #expect(catalog.recordPage(for: .localComics).total == 0)
        #expect(catalog.recordPage(for: .localVideos).total == 1)
        #expect(catalog.recordPage(for: .sources, limit: 0).total == 6)
        #expect(catalog.recordPage(for: .sources, limit: 0).items.isEmpty)
        catalog.missing = [.localComics, .searches, .sources, .shelf]
        #expect(catalog.recordPage(for: .localComics).total == nil)
        #expect(catalog.recordPage(for: .localComics).hasUnavailableInput)
        #expect(catalog.searchBarPage().hasUnavailableInput)
        #expect(catalog.records(for: .localComics).first?.detail == "暂不可用")
        #expect(catalog.recordPage(for: .sources).total == nil)
        #expect(catalog.recordPage(for: .searches).total == nil)
        #expect(catalog.recordPage(for: .searches, offset: 100).items.isEmpty)
        #expect(catalog.recordPage(for: .searches, offset: 100).nextOffset == nil)
        #expect(catalog.recordPage(for: .downloads).total == 37)
        #expect(catalog.workPage(for: .history).total == nil)
        #expect(catalog.workPage(for: .history, kind: .novel).total == 0)
    }

    @Test("A resolved secondary page does not declare or supply a live calendar source")
    func deferredCalendar() throws {
        let home = TideInterface(id: "home", name: "首页", nodes: [
            TideNode(id: "next", kind: .actionButton, title: "查看", action: .openInterface("later"))
        ])
        let later = TideInterface(id: "later", name: "下一屏", nodes: [
            TideNode(id: "dates", kind: .list, data: TideDataSpec(source: .upcoming))
        ])
        let text = TideInterfaceText(id: "user.calendar", name: "日历", main: TideMain(root: "home", interfaces: [home, later]))
        try TideInterfaceCodec.validate(text)
        #expect(TideAuthorizationStore.capabilityIDs(for: text).isEmpty)
        let document = text.resolvedDocument()
        #expect(document.startPage == 0 && document.pages.count == 2)
        let first = try #require(document.pages.first)
        let linked = try #require(document.pages.last)
        #expect(first.id == "home" && first.components.first?.source == nil)
        #expect(linked.id == "later" && linked.components.first?.source == .upcoming)

        let shelf = ShelfStore()
        shelf.add(ShelfComic(source: "local", id: "1", title: "保留"))
        let input = shelf.catalogSnapshot
        let catalog = TidePageCatalog(shelf: input, novels: NovelShelfStore().catalogSnapshot, watchlist: [])
        for offset in [0, 1, Int.max] {
            let dates = catalog.recordPage(for: .upcoming, offset: offset)
            #expect(dates.items.isEmpty && dates.total == nil && dates.nextOffset == nil)
        }
        #expect(catalog.recordPage(for: .upcoming, limit: 0).total == nil)
        #expect(catalog.records(for: .upcoming).isEmpty)
        #expect(catalog.workPage(for: .favorites).total == 1)
        #expect(shelf.catalogSnapshot == input)
        #expect(TidePageCatalog.previewSample.recordPage(for: .upcoming).total == 0)
        #expect(!TideRenderPolicy(interactive: false).allowsLiveCatalog)
    }

    @Test("Apply-time data grants do not become runtime permissions or clear the applied page")
    func dataGrantBoundaries() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let request = TideCapabilityRequest(id: "read", kind: .data, target: "upcoming", purpose: "声明用途")
        let manifest = TideManifest(id: "part", kind: .plugin, name: "清单", version: "1", main: "描述",
                                    capabilities: [TideCapabilityRequest(id: "read", kind: .data, purpose: "清单用途")])
        let home = TideInterface(id: "home", name: "首页", nodes: [
            TideNode(id: "dates", kind: .list, data: TideDataSpec(source: .upcoming))
        ])
        let main = TideMain(root: "home", interfaces: [home], capabilities: [request], manifests: [manifest])
        let text = TideInterfaceText(id: "user.grants", name: "权限", main: main, network: [
            TideNetworkGrant(id: "remote", domain: "fixture.invalid", purpose: "域名")
        ])
        let declaration = TideAuthorizationStore.manifestCapabilityID(manifestID: manifest.id, capabilityID: request.id)
        let domain = TideAuthorizationStore.networkCapabilityID(domain: "fixture.invalid")
        let applyIDs = Set([request.id, declaration])
        #expect(Set(TideAuthorizationStore.applyTimeCapabilityIDs(for: text)) == applyIDs)
        #expect(throws: TidePageFailure.self) { try store.apply(text) }
        let decisions: [String: TideAuthorizationDecision] = [request.id: .once, declaration: .once, domain: .once]
        let saved = store.authorize(text, decisions: decisions, detailPrefix: "测试")
        try #require(saved)
        try store.apply(text)
        #expect(Set(store.pendingDiagnostics(text).compactMap(\.capabilityID)) == applyIDs)
        #expect(store.authorizedDomains(for: text) == ["fixture.invalid"])
        let row = try #require(store.authorization.records(for: text).first)
        #expect(row.capabilityID == domain && row.usesRemaining == 1)
        #expect(throws: TidePageFailure.self) { try store.apply(text) }
        #expect(store.active == text)
        #expect(store.revoke(row))
        #expect(store.authorizedDomains(for: text).isEmpty)
        #expect(store.active == text)
        #expect(!store.revoke(row))
        #expect(store.pendingDiagnostics(text).count == 3)
    }

    @Test("Explicit Kit calendar fixtures only: dated cached episodes within the requested window")
    func upcomingCache() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let metadata = MetadataStore(directory: root, keys: MemoryMetadataKeyStore())
        let shelf = ShelfStore().catalogSnapshot
        let novels = NovelShelfStore().catalogSnapshot
        let unknown = TidePageCatalog(shelf: shelf, novels: novels, watchlist: [])
        #expect(unknown.recordPage(for: .upcoming).total == nil)
        let now = try #require(ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z"))
        for (id, date) in [(2, "2026-11-05"), (5, "2026-11-03"), (1, "2026-11-03"), (3, "2027-01-01")] {
            metadata.remember(SeriesInfo(source: "tmdb", id: id, name: "同名",
                                         nextEpisode: .init(airDate: date, season: 1, number: id, name: "")), saving: false)
        }
        metadata.remember(SeriesInfo(source: "tmdb", id: 4, name: "日期未知"), saving: false)
        let window = metadata.upcoming(from: now)
        let records = TidePageCatalog.calendarRecords(window)
        #expect(records == TidePageCatalog.calendarRecords(Array(window.reversed())))
        #expect(records.map(\.id) == ["tmdb/1", "tmdb/5", "tmdb/2"])
        let catalog = TidePageCatalog(shelf: shelf, novels: novels, watchlist: [], upcoming: records)
        let first = catalog.recordPage(for: .upcoming, limit: 1)
        #expect(first.items.first?.title == "2026-11-03 · 同名 · S1E1")
        #expect(first.items.first?.detail == "TMDB")
        #expect(first.total == 3 && first.nextOffset == 1)
        #expect(catalog.recordPage(for: .upcoming, offset: 2).items.first?.title == "2026-11-05 · 同名 · S1E2")
        let later = TidePageCatalog.calendarRecords(metadata.upcoming(from: now.addingTimeInterval(7 * 86_400)))
        let expired = TidePageCatalog(shelf: shelf, novels: novels, watchlist: [], upcoming: later)
        #expect(expired.recordPage(for: .upcoming, offset: 1).total == 0)
        #expect(expired.recordPage(for: .upcoming, offset: 1).items.isEmpty)
        #expect(catalog.workPage(for: .all).total == 0)
        #expect(catalog.workPage(for: .all, modules: [.following]).total == nil)
        #expect(metadata.series.count == 5)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("Equal counts never stand in for content or store identity; layout queries do not write")
    func equalCountReplacements() throws {
        let a = ShelfStore()
        let b = ShelfStore()
        let novels = NovelShelfStore()
        let comic = ShelfComic(source: "a", id: "1", title: "甲")
        a.record(ShelfHistory(comic: comic, chapter: "阅读", percent: 90, time: 50))
        b.record(ShelfHistory(comic: ShelfComic(source: "b", id: "1", title: "乙"), chapter: "阅读", percent: 80, time: 50))
        let original = TidePageCatalog(shelf: a.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: [])
        a.record(ShelfHistory(comic: comic, chapter: "阅读", percent: 10, time: 50))
        let receipt = a.catalogSnapshot
        var revised = TidePageCatalog(shelf: receipt, novels: novels.catalogSnapshot, watchlist: [])
        let other = TidePageCatalog(shelf: b.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: [])
        #expect(original != revised && revised != other)
        #expect(revised.workPage(for: .history).items.first?.progress == 0.1)
        #expect(other.workPage(for: .history).items.first?.sourceKey == "b")
        for limit in [1, 9, 24, 0, 1] {
            let page = revised.workPage(for: .all, limit: limit, sort: .progress)
            #expect(page.total == 1)
        }
        revised.searchQueries = ["甲"]
        let previous = revised.recordPage(for: .searches)
        revised.searchQueries = ["乙"]
        #expect(previous != revised.recordPage(for: .searches))
        #expect(receipt == a.catalogSnapshot)
        #expect(throws: CoreError.self) { try b.setFavorite(comic, kept: true, expecting: receipt) }
        #expect(b.catalogSnapshot.folders.isEmpty)
    }
}
