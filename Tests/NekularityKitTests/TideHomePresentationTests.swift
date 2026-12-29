import Testing
@testable import NekularityKit

struct TideHomePresentationTests {
    private func work(_ source: String, id: String = "1", title: String = "云海飞行社",
                      kind: TidePageWork.Kind = .comic, serverID: String? = nil) -> TidePageWork {
        TidePageWork(id: "\(kind.rawValue).\(serverID ?? source)/\(id)", kind: kind, itemID: id,
                     title: title, subtitle: "张秋", sourceKey: source, serverID: serverID)
    }

    @Test func searchKeepsSameNameAndServerIdentitySeparate() {
        let first = work("first")
        let second = work("second")
        let server = work("first", kind: .video, serverID: "media-instance")
        let snapshot = TideHomeSnapshot(catalog: TidePageCatalog(works: [first, second, server]),
                                       sourceNames: [.plugin(.comic, "first"): "同名来源",
                                                     .plugin(.comic, "second"): "同名来源",
                                                     .server("media-instance"): "同名来源"])
        #expect(snapshot.search("云海 张秋 同名来源", kind: nil).map(\.id) == [first.id, second.id, server.id])
        #expect(snapshot.search("云海 同名来源", kind: .comic).map(\.id) == [first.id, second.id])
        #expect(snapshot.works(matching: .init(kind: .comic, source: .init(first))) == [first])
        #expect(snapshot.works(matching: .init(source: .server("media-instance"))) == [server])
    }

    @Test func locateBeyondWindowAndRestoreIndependentPresentationScopes() {
        let rows = (0..<60).map { work("first", id: String($0)) }
        let target = work("second", kind: .novel)
        let snapshot = TideHomeSnapshot(catalog: TidePageCatalog(works: rows + [target]))
        var state = TideHomeState()
        state.filter = TideHomeFilter(kind: .comic, source: .plugin(.comic, "first"))
        let comicScope = state.filter
        state.updatePosition { $0.selected = rows[5].id; $0.scrollAnchor = rows[4].id }
        state.layout = .waterfall
        state.updatePosition { $0.scrollAnchor = rows[15].id }
        state.toggle(.search)
        let found = state.locate(target, in: snapshot)
        #expect(found)
        #expect(state.tool == .collapsed)
        #expect(state.filter == TideHomeFilter())
        #expect(state.position.selected == target.id)
        #expect(state.position.visibleLimit == 72)
        state.filter = comicScope
        #expect(state.position.scrollAnchor == rows[15].id)
        state.layout = .poster
        #expect(state.position.selected == rows[5].id)
        #expect(state.position.scrollAnchor == rows[4].id)
        #expect(state.position.visibleLimit == 24)
    }

    @Test func joinedPanelStateAndGestureCancellation() {
        var state = TideHomeState()
        state.toggle(.navigation)
        #expect(state.tool == .navigation)
        state.toggle(.search)
        #expect(state.tool == .search)
        state.toggle(.navigation)
        #expect(state.tool == .navigation)
        state.toggle(.navigation)
        #expect(state.tool == .collapsed)
        #expect(TideHomeState.horizontalStep(width: 28, height: 2, predictedWidth: 32) == nil)
        #expect(TideHomeState.horizontalStep(width: 55, height: 64, predictedWidth: 120) == nil)
        #expect(TideHomeState.horizontalStep(width: -52, height: 6, predictedWidth: -60) == 1)
        #expect(TideHomeState.horizontalStep(width: 23, height: 6, predictedWidth: 104) == -1)
        #expect(TideHomeState.horizontalStep(width: 23, height: 6, predictedWidth: -104) == nil)
    }

    @Test func boardPreservesActivityWithoutInventingWholeWorkCompletion() {
        var onlyOpened = work("first", id: "opened", kind: .novel)
        onlyOpened.updatedAt = 90
        var oneEpisode = work("first", id: "episode", kind: .video)
        oneEpisode.updatedAt = 120
        oneEpisode.progress = 1
        var caughtUp = work("first", id: "caught-up")
        caughtUp.updatedAt = 110
        caughtUp.progress = 1
        var metadataOnly = work("first", id: "metadata")
        metadataOnly.isFavorite = true
        var following = work("first", id: "following")
        following.isFollowing = true
        let order = [onlyOpened, oneEpisode, caughtUp, metadataOnly, following]
        let snapshot = TideHomeSnapshot(catalog: TidePageCatalog(works: order),
                                       measuredProgress: [oneEpisode.id, caughtUp.id])
        #expect(snapshot.boardLanes(onlyOpened) == [.active])
        #expect(snapshot.boardLanes(oneEpisode) == [.active])
        #expect(snapshot.boardLanes(caughtUp) == [.active])
        #expect(snapshot.boardLanes(metadataOnly).isEmpty)
        #expect(snapshot.boardLanes(following) == [.following])
        #expect(snapshot.progress(onlyOpened) == nil)
        #expect(snapshot.progress(metadataOnly) == nil)
        #expect(snapshot.board().lanes[.completed] == nil)
    }

    @Test func confirmedNewChaptersOverlapWithReadingAndCountEachWorkOnce() {
        var reading = work("first")
        reading.updatedAt = 70
        reading.isFavorite = true
        var duplicate = reading
        duplicate.id = "alternate-view.\(reading.id)"
        let sameTitleOtherSource = work("second")
        var unreadNovel = work("first", kind: .novel)
        unreadNovel.isFavorite = true
        var knownCurrent = work("first", id: "2")
        knownCurrent.isFavorite = true
        let works = [reading, duplicate, sameTitleOtherSource, unreadNovel, knownCurrent]
        let snapshot = TideHomeSnapshot(catalog: TidePageCatalog(works: works), chapterNotices: [
            TideHomeWorkIdentity(reading): .newChapters(count: 2),
            TideHomeWorkIdentity(unreadNovel): .newChapters(count: nil),
            TideHomeWorkIdentity(knownCurrent): .noNewChapters,
        ])
        let board = snapshot.board()
        #expect(snapshot.boardLanes(reading) == [.active, .updated])
        #expect(snapshot.boardLanes(unreadNovel) == [.updated])
        #expect(board.lanes[.active] == [reading])
        #expect(board.lanes[.updated] == [reading, unreadNovel])
        #expect(board.unclassified == [sameTitleOtherSource, knownCurrent])
        #expect(!board.hasUnknownChapterNotices)
        #expect(snapshot.chapterNotice(for: sameTitleOtherSource) == nil)
        #expect(snapshot.chapterNotice(for: knownCurrent) == .noNewChapters)
        #expect(snapshot.chapterNotice(for: unreadNovel) == .newChapters(count: nil))
    }

    @Test func sameCountReplacementAndNewLibraryDoNotReusePriorNotices() {
        var first = work("first", kind: .video)
        first.isFavorite = true
        var sameTitleOtherSource = work("second", kind: .video)
        sameTitleOtherSource.isFavorite = true
        let works = [first, sameTitleOtherSource]
        let catalog = TidePageCatalog(works: works)
        let before = TideHomeSnapshot(catalog: catalog, chapterNotices: [
            TideHomeWorkIdentity(first): .newChapters(count: 1),
            TideHomeWorkIdentity(sameTitleOtherSource): .noNewChapters,
        ])
        let replaced = TideHomeSnapshot(catalog: catalog, chapterNotices: [
            TideHomeWorkIdentity(first): .noNewChapters,
            TideHomeWorkIdentity(sameTitleOtherSource): .newChapters(count: 1),
        ])
        let updatedCount = TideHomeSnapshot(catalog: catalog, chapterNotices: [
            TideHomeWorkIdentity(first): .noNewChapters,
            TideHomeWorkIdentity(sameTitleOtherSource): .newChapters(count: nil),
        ])
        let reopened = TideHomeSnapshot(catalog: catalog)
        #expect(before != replaced)
        #expect(replaced != updatedCount)
        #expect(before.board().lanes[.updated] == [first])
        #expect(replaced.board().lanes[.updated] == [sameTitleOtherSource])
        #expect(!replaced.board().hasUnknownChapterNotices)
        #expect(reopened.board().lanes[.updated] == nil)
        #expect(reopened.board().hasUnknownChapterNotices)
        #expect(reopened.chapterNotice(for: first) == nil)
    }

    @MainActor @Test func boardChapterCoverageUsesMergedShelfMembership() throws {
        let shelf = ShelfStore()
        let novels = NovelShelfStore()
        let savedComic = ShelfComic(source: "comics", id: "kept", title: "同名")
        _ = shelf.add(savedComic)
        _ = shelf.add(savedComic, to: "另一个收藏夹")
        shelf.record(ShelfHistory(comic: savedComic, chapter: "第 1 话", percent: 20, time: 30))
        let historyComic = ShelfComic(source: "comics", id: "history", title: "同名")
        shelf.record(ShelfHistory(comic: historyComic, chapter: "第 1 话", percent: 40, time: 31))
        _ = novels.add(NovelShelfItem(source: "novels", novelID: "kept", title: "同名"))
        novels.recordProgress(NovelReadingProgress(source: "novels", novelID: "kept", title: "同名",
                                                   chapterID: "1", progress: 0.3, updatedAt: 32))
        shelf.record(ShelfHistory(provider: "videos", videoID: "kept", title: "同名", seconds: 5, duration: 20))
        shelf.record(ShelfHistory(provider: "videos", videoID: "kept", title: "同名",
                                  serverID: "server", seconds: 5, duration: 20))
        let clean = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot,
                                   watchlist: [("videos", "kept", "同名", nil)])
        let members = clean.works.filter(\.isFavorite)
        #expect(Set(members.map(\.id)) == ["comic.comics/kept", "novel.novels/kept", "video.videos/kept"])
        #expect(clean.works.filter { !$0.isFavorite }.count == 2)
        #expect(clean.works.contains { $0.isMediaServer && !$0.isFavorite })
        let comic = try #require(members.first { $0.kind == .comic })
        let novel = try #require(members.first { $0.kind == .novel })
        let video = try #require(members.first { $0.kind == .video })
        let comicKey = TideHomeWorkIdentity(comic)
        let novelKey = TideHomeWorkIdentity(novel)
        let videoKey = TideHomeWorkIdentity(video)
        let current: [TideHomeWorkIdentity: TideHomeChapterNotice] = [
            comicKey: .noNewChapters, novelKey: .noNewChapters, videoKey: .noNewChapters,
        ]
        let noNew = TideHomeSnapshot(catalog: clean, chapterNotices: current).board()
        #expect(!noNew.hasUnknownChapterNotices && noNew.lanes[.updated] == nil)

        var notices = current
        notices[comicKey] = .newChapters(count: 2)
        let confirmed = TideHomeSnapshot(catalog: clean, chapterNotices: notices).board()
        #expect(!confirmed.hasUnknownChapterNotices)
        #expect(confirmed.lanes[.updated] == [comic])
        #expect(confirmed.lanes[.active]?.contains(comic) == true)
        var conflicting = current
        for history in clean.works where !history.isFavorite {
            conflicting[TideHomeWorkIdentity(history)] = .newChapters(count: 9)
        }
        let membershipWins = TideHomeSnapshot(catalog: clean, chapterNotices: conflicting).board()
        #expect(!membershipWins.hasUnknownChapterNotices && membershipWins.lanes[.updated] == nil)

        var partial = current
        partial.removeValue(forKey: novelKey)
        let unknownShelfMember = TideHomeSnapshot(catalog: clean, chapterNotices: partial)
        #expect(unknownShelfMember.board().hasUnknownChapterNotices)
        #expect(unknownShelfMember.board().lanes[.updated] == nil)
        #expect(!unknownShelfMember.board(matching: .init(kind: .comic)).hasUnknownChapterNotices)

        let failedWatchlist = TidePageCatalog(shelf: shelf.catalogSnapshot, novels: novels.catalogSnapshot, watchlist: nil)
        let unavailable = TideHomeSnapshot(catalog: failedWatchlist, chapterNotices: current)
        #expect(unavailable.board().hasUnknownChapterNotices)
        #expect(unavailable.board().lanes[.updated] == nil)
        #expect(!unavailable.board(matching: .init(kind: .comic)).hasUnknownChapterNotices)
        let confirmedVideo = TideHomeSnapshot(catalog: failedWatchlist, chapterNotices: [videoKey: .newChapters(count: 1)])
        #expect(confirmedVideo.board().hasUnknownChapterNotices)
        #expect(confirmedVideo.board().lanes[.updated]?.map(\.id) == [video.id])
        #expect(!confirmedVideo.board(matching: .init(source: .server("server"))).hasUnknownChapterNotices)
        #expect(TideHomeSnapshot(catalog: clean).board().hasUnknownChapterNotices)
        #expect(TideHomeSnapshot(catalog: TidePageCatalog()).board().hasUnknownChapterNotices)
        #expect(!TideHomeSnapshot(catalog: TidePageCatalog(), chapterNotices: [:]).board().hasUnknownChapterNotices)
    }

    @Test func indexPresentationUsesGlobalProgressAndStableAlphabeticWindows() {
        var a90 = work("b", title: "Alpha")
        a90.progress = 0.9
        var b80 = work("first", title: "Beta")
        b80.progress = 0.8
        var a70 = work("a", title: "Alpha")
        a70.progress = 0.7
        let unknown = work("first", id: "unknown", title: "24 Frames")
        let middle = (0..<26).map { work("z", id: String($0), title: "Été \($0)") }
        let distant = work("first", id: "distant", title: "雪线以北")
        let works = [a90, b80, a70, unknown] + middle + [distant]
        let snapshot = TideHomeSnapshot(catalog: TidePageCatalog(works: works), measuredProgress: [a90.id, b80.id, a70.id])
        let progress = snapshot.indexRows(matching: .init(), byProgress: true)
        #expect(Array(progress.prefix(3).map(\.id)) == [a90.id, b80.id, a70.id])
        #expect(TideHomeSnapshot.indexTarget(initial: "A", in: progress) == a90.id)
        let alphabetic = snapshot.indexRows(matching: .init(), byProgress: false)
        #expect(alphabetic.filter { $0.initial == "A" }.map(\.id) == [a70.id, a90.id])
        #expect(alphabetic.first?.initial == "#")
        #expect(TideHomeSnapshot.indexTarget(initial: "X", in: alphabetic) == distant.id)
        #expect(!alphabetic.prefix(24).contains { $0.id == distant.id })
        #expect(alphabetic.prefix(48).last?.id == distant.id)
        #expect(TideHomeSnapshot.indexTarget(initial: "Z", in: alphabetic) == nil)
        #expect(alphabetic.indices.dropFirst().allSatisfy { alphabetic[$0 - 1].initial <= alphabetic[$0].initial })
    }

    @Test func deckNeighborsUseCircularDistanceOnlyWhenFiveCardsFit() {
        for count in [1, 2, 4, 5, 27] {
            for center in 0..<count {
                let offsets = TideHomeState.deckOffsets(center: center, count: count)
                let cards = offsets.compactMap { TideHomeState.wrappedIndex($0, from: center, count: count) }
                #expect(Set(cards).count == cards.count)
                #expect(cards.contains(center))
                if count >= 5 { #expect(offsets == [-2, -1, 0, 1, 2]) }
            }
        }
        #expect(TideHomeState.deckOffsets(center: 0, count: 1) == [0])
        #expect(TideHomeState.deckOffsets(center: 0, count: 2) == [0, 1])
        #expect(TideHomeState.deckOffsets(center: 0, count: 4) == [0, 1, 2])
        let firstFive = TideHomeState.deckOffsets(center: 0, count: 5).compactMap {
            TideHomeState.wrappedIndex($0, from: 0, count: 5)
        }
        #expect(firstFive == [3, 4, 0, 1, 2])
    }

    @Test func posterAndDeckCycleSelectAcrossTheWindowAndWrapAtTheTrueEnds() {
        let works = (1...27).map { work("source", id: String($0)) }
        let snapshot = TideHomeSnapshot(catalog: TidePageCatalog(works: works))
        var state = TideHomeState()
        for layout in [TideHomeLayout.poster, .deck] {
            state.layout = layout
            let located = state.locate(works[23], in: snapshot)
            #expect(located)
            #expect(state.position.visibleLimit == 24)
            state.updatePosition { $0.cycle(1, in: works) }
            #expect(state.position.selected == works[24].id)
            #expect(state.position.visibleLimit == 48)
            state.updatePosition { $0.select(at: 26, in: works) }
            state.updatePosition { $0.cycle(1, in: works) }
            #expect(state.position.selected == works[0].id)
            state.updatePosition { $0.cycle(-1, in: works) }
            #expect(state.position.selected == works[26].id)
            state.layout = .album
            #expect(state.position.selected == nil)
            state.layout = layout
            #expect(state.position.selected == works[26].id)
        }
    }

    @Test func ringWrapsWithoutDuplicatingAnEmptyWindow() {
        #expect(TideHomeState.wrappedIndex(-1, from: 0, count: 4) == 3)
        #expect(TideHomeState.wrappedIndex(2, from: 3, count: 4) == 1)
        #expect(TideHomeState.wrappedIndex(1, from: 0, count: 0) == nil)
    }

    @Test func failedInputAndUnknownProgressRemainUnknown() {
        var first = work("first")
        first.progress = 0.75
        let second = work("second", kind: .video)
        var catalog = TidePageCatalog(works: [first, second])
        catalog.missing = [.watchlist, .following]
        let snapshot = TideHomeSnapshot(catalog: catalog, measuredProgress: [second.id])
        #expect(snapshot.hasUnavailableInput(.init()))
        #expect(!snapshot.hasUnavailableInput(.init(kind: .comic)))
        #expect(snapshot.hasUnavailableInput(.init(kind: .comic, collection: .following)))
        #expect(snapshot.progress(first) == nil)
        #expect(snapshot.progress(second) == 0)
    }
}
