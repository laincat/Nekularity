import Foundation
import Testing
@testable import NekularityKit

private extension ShelfArrivals {
    func receive(_ detail: String, for ticket: Ticket) async {
        finish(ticket, detail: detail)
        await drain()
    }
}

@MainActor
@Suite("Shelf arrivals")
struct ShelfArrivalsTests {
    private struct Watch: Codable {
        let key: String
        let id: String
        let title: String
    }

    @MainActor private final class Gate {
        private var released = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            guard !released else { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func release() {
            released = true
            for waiter in waiters { waiter.resume() }
            waiters.removeAll()
        }
    }

    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults: UserDefaults
        let profiles: ProfileStore
        let comic = ShelfComic(source: "strip", id: "1", title: "Comic")
        var sidecar: URL { profiles.activeDirectory.appending(path: "shelf.json.arrivals-v1") }

        init() {
            defaults = UserDefaults(suiteName: root.lastPathComponent)!
            profiles = ProfileStore(support: root, defaults: defaults)
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
        }

        func library() async throws -> SourceLibrary {
            let jars = CookieJars(file: nil)
            let host = CoreHost(store: try SourceStore(root: profiles.activeDirectory), cookies: jars,
                                transport: URLSessionTransport(cookies: jars, defaultUserAgent: "arrival-test"))
            let core = try CoreClient(config: CoreConfig(appVersion: SourceAPI.level, locale: "zh_CN",
                                                         defaultUserAgent: "arrival-test"), host: host)
            let library = SourceLibrary(core: core, fetch: { _ in throw URLError(.notConnectedToInternet) })
            await library.restore()
            if library.comicSources.isEmpty {
                try await library.install(script: """
                class Strip extends ComicSource {
                    name = "Strip"; key = "strip"; version = "1.0.0"
                    calls = 0
                    comic = {loadInfo: async id => ({title:id + ':' + (++this.calls), chapters: this.calls === 1
                        ? {a:"one"} : {a:"renamed", b:"two", c:"three"}})}
                }
                """, origin: "test")
            }
            await library.refresh()
            return library
        }

        func open(_ library: SourceLibrary, filename: String = "shelf.json") -> (ShelfStore, NovelShelfStore) {
            let shelf = ShelfStore(directory: profiles.activeDirectory, filename: filename)
            let novels = NovelShelfStore(directory: profiles.activeDirectory)
            shelf.activateArrivals(library: library, novels: novels, profiles: profiles) { snapshot in
                guard let data = snapshot.data else { return [] }
                return try JSONDecoder().decode([Watch].self, from: data).map { (source: $0.key, id: $0.id) }
            }
            return (shelf, novels)
        }

        // Match AppModel's two synchronous flushes and its activation only
        // after prepareSwitch commits. No arrival drain at either boundary.
        func switchTo(_ id: String, shelf: ShelfStore, novels: NovelShelfStore) async throws {
            _ = try await profiles.prepareSwitch(to: id, flush: {
                shelf.flush()
                novels.flush()
            }) { root, _ in root }
        }

        func watch(_ kept: Bool) throws {
            let rows = kept ? [Watch(key: "movie", id: "1", title: "Show")] : []
            try profiles.commitWatchlist(JSONEncoder().encode(rows), profile: profiles.activeID)
        }
    }

    private func work(_ kind: TidePageWork.Kind = .comic, source: String = "strip", server: String? = nil) -> TidePageWork {
        TidePageWork(id: "same-display-id", kind: kind, itemID: "1", title: "Renamed", sourceKey: source,
                     serverID: server, isFavorite: true, isFollowing: false)
    }

    private func status(_ shelf: ShelfStore, _ row: TidePageWork) -> ShelfArrivalStatus {
        shelf.arrivals.snapshot.status(for: row, opening: shelf.arrivals.opening)
    }

    @Test func unopenedAndLegacyAreUnknown() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let preview = ShelfStore()
        preview.add(f.comic)
        #expect(status(preview, work()) == .unknown)
        #expect(ShelfArrivalSnapshot().status(for: work(), opening: UUID()) == .unknown)
        let library = try await f.library()
        let unopened = ShelfStore(directory: f.profiles.activeDirectory)
        unopened.add(f.comic)
        let first = try await library.core.details(key: "strip", comicID: "1")
        #expect(first.title == "1:1" && first.chapters.count == 1)
        #expect(status(unopened, work()) == .unknown)
        if !CoreClient.supportsShelfArrivals {
            let (shelf, _) = f.open(library)
            let second = try await library.core.details(key: "strip", comicID: "1")
            #expect(second.title == "1:2" && second.chapters.count == 3)
            #expect(status(shelf, work()) == .unknown)
        }
        #expect(!FileManager.default.fileExists(atPath: f.sidecar.path))
    }

    @Test(.enabled(if: CoreClient.supportsShelfArrivals))
    func groupingProgressRestartAndUnrelatedFiles() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let library = try await f.library()
        let (shelf, novels) = f.open(library)
        shelf.performBatch { shelf.add(f.comic, to: "A"); shelf.add(f.comic, to: "B") }
        let grantDir = f.profiles.activeDirectory.appending(path: "authorizations")
        let grants = TideAuthorizationStore(directory: grantDir)
        grants.record(textID: "page", contentHash: "hash", capabilityID: "test", decision: .once, detail: "test")
        let preference = f.root.appending(path: "airing-enabled.json")
        try Data("true".utf8).write(to: preference)
        let savedShelf = shelf.catalogSnapshot, savedNovels = novels.catalogSnapshot
        let savedWatchlist = f.profiles.watchlistSnapshot
        let savedRecords = try await library.core.recordsJSON()
        let savedGrants = grants.records
        let grantFile = grantDir.appending(path: "records.json")
        let grantBytes = try Data(contentsOf: grantFile)
        #expect(status(shelf, work()) == .unknown)
        _ = try await library.core.details(key: "strip", comicID: "1")
        await shelf.arrivals.drain()
        #expect(status(shelf, work()) == .none)
        _ = try await library.core.details(key: "strip", comicID: "1")
        await shelf.arrivals.drain()
        #expect(status(shelf, work()) == .new(count: 2))
        #expect(status(shelf, work(.novel)) == .unknown)
        #expect(status(shelf, work(source: "other")) == .unknown)
        let bytes = try Data(contentsOf: f.sidecar)
        for _ in 0..<10 { _ = shelf.arrivals.snapshot.status(for: work(), opening: UUID()) }
        #expect(try Data(contentsOf: f.sidecar) == bytes)
        #expect(try Data(contentsOf: preference) == Data("true".utf8))
        #expect(grants.records == savedGrants)
        #expect(try Data(contentsOf: grantFile) == grantBytes)
        #expect(grants.isAuthorized(textID: "page", contentHash: "hash", capabilityID: "test"))
        #expect(shelf.catalogSnapshot == savedShelf && novels.catalogSnapshot == savedNovels)
        #expect(f.profiles.watchlistSnapshot == savedWatchlist)
        let newRecords = try await library.core.recordsJSON()
        #expect(newRecords == savedRecords)
        shelf.remove(f.comic, from: "A")
        #expect(status(shelf, work()) == .new(count: 2))
        shelf.record(ShelfHistory(comic: f.comic, chapterID: "c", page: 1))
        await shelf.arrivals.drain()
        #expect(status(shelf, work()) == .new(count: 1))
        let before = shelf.arrivals.snapshot
        let coldLibrary = try await f.library()
        let (cold, _) = f.open(coldLibrary)
        await cold.arrivals.drain()
        #expect(before.status(for: work(), opening: cold.arrivals.opening) == .unknown)
        #expect(status(shelf, work()) == .unknown)
        #expect(status(cold, work()) == .new(count: 1))
        cold.record(ShelfHistory(comic: f.comic, chapterID: "b", page: 1))
        await cold.arrivals.drain()
        #expect(status(cold, work()) == .none)
    }

    @Test(.enabled(if: CoreClient.supportsShelfArrivals))
    func oldRequestsRemovalSwitchAndDamagedState() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let library = try await f.library()
        let (shelf, _) = f.open(library)
        let workID = ArrivalWork(.comic, "strip", "1")
        shelf.record(ShelfHistory(comic: f.comic, chapterID: "a", page: 1))
        #expect(shelf.arrivals.begin(workID) == nil)
        shelf.add(f.comic)
        let old = try #require(shelf.arrivals.begin(workID))
        let latest = try #require(shelf.arrivals.begin(workID))
        let first = #"{"title":"C","chapters":{"a":"one"}}"#
        let grown = #"{"title":"C","chapters":{"a":"one","b":"two"}}"#
        await shelf.arrivals.receive(first, for: latest)
        await shelf.arrivals.receive(grown, for: old)
        #expect(status(shelf, work()) == .none)
        let cancelled = try #require(shelf.arrivals.begin(workID))
        shelf.arrivals.finish(cancelled, detail: nil)
        await shelf.arrivals.receive(grown, for: cancelled)
        #expect(status(shelf, work()) == .none)
        let bad = try #require(shelf.arrivals.begin(workID))
        await shelf.arrivals.receive("{}", for: bad)
        #expect(status(shelf, work()) == .unknown)
        let removed = try #require(shelf.arrivals.begin(workID))
        shelf.remove(f.comic)
        shelf.add(f.comic)
        await shelf.arrivals.receive(grown, for: removed)
        #expect(status(shelf, work()) == .unknown)
        let fresh = try #require(shelf.arrivals.begin(workID))
        await shelf.arrivals.receive(grown, for: fresh)
        #expect(status(shelf, work()) == .none)
        let disabled = try #require(shelf.arrivals.begin(workID))
        try await library.setEnabled("strip", false)
        #expect(status(shelf, work()) == .unknown)
        try await library.setEnabled("strip", true)
        await shelf.arrivals.receive(first, for: disabled)
        #expect(status(shelf, work()) == .none)
        let abandoned = try #require(shelf.arrivals.begin(workID))
        let original = f.profiles.activeID, other = try f.profiles.create(name: "B").id
        let originalFile = f.sidecar, saved = try Data(contentsOf: originalFile)
        f.profiles.activate(other)
        let libraryB = try await f.library()
        let (otherShelf, _) = f.open(libraryB)
        otherShelf.add(f.comic)
        await shelf.arrivals.receive(first, for: abandoned)
        #expect(status(otherShelf, work()) == .unknown)
        #expect(try Data(contentsOf: originalFile) == saved)
        #expect(!FileManager.default.fileExists(atPath: f.sidecar.path))
        f.profiles.activate(original)
        let corrupt = Data("bad".utf8)
        try corrupt.write(to: f.sidecar, options: .atomic)
        let (reopened, _) = f.open(library)
        _ = try await library.core.details(key: "strip", comicID: "1")
        await reopened.arrivals.drain()
        #expect(status(reopened, work()) == .unknown)
        #expect(try Data(contentsOf: f.sidecar) == corrupt)
    }

    @Test(.enabled(if: CoreClient.supportsShelfArrivals))
    func rollbackRetainsWriterAndSuccessfulReturnRejectsOldTickets() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let library = try await f.library()
        let (a, novels) = f.open(library)
        a.add(f.comic)
        let key = ArrivalWork(.comic, "strip", "1")
        let aID = f.profiles.activeID, bID = try f.profiles.create(name: "B").id
        let originalOpening = a.arrivals.opening
        let pending = Gate()
        defer { pending.release() }
        a.arrivals.beforeReduction = { await pending.wait() }
        _ = try await library.core.details(key: "strip", comicID: "1")
        let ticket = try #require(a.arrivals.begin(key))
        do {
            let _: Bool = try await f.profiles.prepareSwitch(to: bID, flush: {
                a.flush()
                novels.flush()
            }) { _, _ in
                throw CocoaError(.fileReadCorruptFile)
            }
            Issue.record("Failed build committed")
        } catch is CocoaError {}
        a.activateArrivals(library: library, novels: novels, profiles: f.profiles) { _ in
            Issue.record("Repeated activation should not decode the watchlist")
            return []
        }
        pending.release()
        await a.arrivals.receive(#"{"title":"Comic","chapters":{"a":"1","b":"2"}}"#, for: ticket)
        #expect(a.arrivals.opening == originalOpening)
        #expect(status(a, work()) == .new(count: 1))
        let retired = try #require(a.arrivals.begin(key))
        let aFile = f.sidecar, bytes = try Data(contentsOf: aFile)
        _ = try await f.profiles.prepareSwitch(to: bID, flush: {}) { root, _ in root }
        let otherLibrary = try await f.library()
        let (b, _) = f.open(otherLibrary)
        b.add(f.comic)
        _ = try await otherLibrary.core.details(key: "strip", comicID: "1")
        await b.arrivals.drain()
        #expect(status(b, work()) == .none)
        #expect(status(a, work()) == .unknown)
        let bFile = f.sidecar, savedB = try Data(contentsOf: bFile)
        let staleB = try #require(b.arrivals.begin(key))
        _ = try await f.profiles.prepareSwitch(to: aID, flush: {}) { root, _ in root }
        let returningLibrary = try await f.library()
        let (returned, _) = f.open(returningLibrary)
        await returned.arrivals.drain()
        #expect(returned.arrivals.opening != originalOpening)
        #expect(status(returned, work()) == .new(count: 1))
        await a.arrivals.receive("{}", for: retired)
        await b.arrivals.receive("{}", for: staleB)
        a.arrivals.retire()
        a.arrivals.retire()
        a.activateArrivals(library: library, novels: novels, profiles: f.profiles) { _ in [] }
        #expect(a.arrivals.begin(key) == nil)
        #expect(returned.arrivals.begin(key) != nil)
        #expect(try Data(contentsOf: aFile) == bytes)
        #expect(try Data(contentsOf: bFile) == savedB)
    }

    @Test(.enabled(if: CoreClient.supportsShelfArrivals))
    func immediateSwitchFinishesAcceptedCatalogAndProgressButRejectsLateResponses() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let aID = f.profiles.activeID, bID = try f.profiles.create(name: "B").id
        let key = ArrivalWork(.comic, "strip", "1")
        let library = try await f.library()
        let (a, novels) = f.open(library)
        a.add(f.comic)
        let gate = Gate()
        defer { gate.release() }
        a.arrivals.beforeReduction = { await gate.wait() }
        let first = try await library.core.details(key: "strip", comicID: "1")
        // A different request is still in the source when the switch commits.
        let late = try #require(a.arrivals.begin(key))
        try await f.switchTo(bID, shelf: a, novels: novels)
        #expect(first.chapters.count == 1)
        let otherLibrary = try await f.library()
        let (b, otherNovels) = f.open(otherLibrary)
        #expect(status(a, work()) == .unknown)
        try await f.switchTo(aID, shelf: b, novels: otherNovels)
        let secondLibrary = try await f.library()
        let (second, secondNovels) = f.open(secondLibrary)
        // The first producer is still suspended when its replacement opens.
        a.arrivals.finish(late, detail: #"{"title":"Comic","chapters":{"a":"1","late":"2"}}"#)
        gate.release()
        await second.arrivals.drain()
        #expect(status(second, work()) == .none)
        #expect(status(a, work()) == .unknown)

        let progressGate = Gate()
        defer { progressGate.release() }
        second.arrivals.beforeReduction = { await progressGate.wait() }
        let grown = try #require(second.arrivals.begin(key))
        second.arrivals.finish(grown, detail: #"{"title":"Comic","chapters":{"a":"1","b":"2","c":"3"}}"#)
        second.record(ShelfHistory(comic: f.comic, chapterID: "c", page: 1))
        // The last-position file remembers only 'a'. Startup reconciliation
        // cannot manufacture the earlier read of 'c' if the queue lost it.
        second.record(ShelfHistory(comic: f.comic, chapterID: "a", page: 1))
        try await f.switchTo(bID, shelf: second, novels: secondNovels)
        let (againB, againNovels) = f.open(otherLibrary)
        try await f.switchTo(aID, shelf: againB, novels: againNovels)
        let thirdLibrary = try await f.library()
        let (third, _) = f.open(thirdLibrary)
        progressGate.release()
        await third.arrivals.drain()
        #expect(third.history.first?.chapterID == "a")
        #expect(status(third, work()) == .new(count: 1))
        third.record(ShelfHistory(comic: f.comic, chapterID: "b", page: 1))
        await third.arrivals.drain()
        #expect(status(third, work()) == .none)
        // Verify the checkpoint without startup recovery from the work history.
        third.forgetHistory(source: "strip", id: "1")
        let (cold, _) = f.open(thirdLibrary)
        await cold.arrivals.drain()
        #expect(status(cold, work()) == .none)
    }

    @Test(.enabled(if: CoreClient.supportsShelfArrivals))
    func alternateFilenameDoesNotInheritOrReplaceTheRealShelf() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let library = try await f.library()
        let (shelf, _) = f.open(library)
        shelf.add(f.comic)
        for _ in 0..<2 { _ = try await library.core.details(key: "strip", comicID: "1") }
        await shelf.arrivals.drain()
        #expect(status(shelf, work()) == .new(count: 2))
        let bytes = try Data(contentsOf: f.sidecar)
        let filename = "tide-\(UUID().uuidString).json"
        let (other, _) = f.open(library, filename: filename)
        other.add(f.comic)
        #expect(status(other, work()) == .unknown)
        _ = try await library.core.details(key: "strip", comicID: "1")
        await other.arrivals.drain()
        #expect(status(other, work()) == .none)
        #expect(try Data(contentsOf: f.sidecar) == bytes)
        let (cold, _) = f.open(library)
        await cold.arrivals.drain()
        #expect(status(cold, work()) == .new(count: 2))
    }

    @Test(.enabled(if: CoreClient.supportsShelfArrivals))
    func detailsReturnBeforeSlowFailedSidecarAndRemainReadable() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let library = try await f.library()
        let (shelf, _) = f.open(library)
        shelf.add(f.comic)
        let release = DispatchSemaphore(value: 0)
        shelf.arrivals.fileWriter = { _, _ in
            guard !Thread.isMainThread else {
                Issue.record("Sidecar write on main thread")
                throw CocoaError(.fileWriteOutOfSpace)
            }
            // If the detail waits on this optional write, the bounded wait
            // fails the test instead of hanging the whole suite.
            #expect(release.wait(timeout: .now() + 5) == .success)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let first = try await library.core.details(key: "strip", comicID: "1")
        #expect(first.title == "1:1" && first.chapters.count == 1)
        release.signal()
        await shelf.arrivals.drain()
        #expect(status(shelf, work()) == .unknown)
        #expect(!FileManager.default.fileExists(atPath: f.sidecar.path))
        #expect(shelf.lastError == nil && !shelf.hasPendingWrites)
        let second = try await library.core.details(key: "strip", comicID: "1")
        #expect(second.title == "1:2" && second.chapters.count == 3)
    }

    @Test
    func realNovelAndWatchlistDetailCallsAndProgress() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let library = try await f.library()
        try await library.installNovel(script: """
        class Book extends NovelSource {
            name = "Book"; key = "book"; version = "1.0.0"
            calls = 0
            async detail(id) {
                const chapters = ++this.calls === 1 ? [{id:"a"}] : [{id:"a"},{id:"b"}]
                if (this.calls === 3) chapters.push({title:"missing"}, {id:"bad"})
                return {id, title:id + ':' + this.calls, chapters}
            }
        }
        """, origin: "test")
        try await library.install(type: PluginRecord.videoJSType, script: """
        class Show extends VideoSource {
            name = "Show"; key = "movie"; version = "1.0.0"
            calls = 0
            video = { loadInfo: async id => {
                const episodes = ++this.calls === 1 ? [{id:"a"}] : [{id:"a"},{id:"b"}]
                if (this.calls === 3) episodes.push({id:"bad"})
                return new VideoDetails({title:id + ':' + this.calls, lines:[{id:this.calls === 3 ? "" : "x",episodes},{id:"y",episodes}]})
            } }
        }
        """, origin: "test")
        await library.refresh()
        let (shelf, novels) = f.open(library)
        novels.add(NovelShelfItem(source: "book", novelID: "1", title: "Book", totalChapters: 999))
        try f.watch(true)
        let novel = work(.novel, source: "book"), video = work(.video, source: "movie")
        if !CoreClient.supportsShelfArrivals {
            for index in 1...3 {
                let book = try await library.core.novelDetail(key: "book", id: "1")
                let show = try await library.core.videoDetails(key: "movie", id: "1")
                #expect(book.title == "1:\(index)" && show.title == book.title)
                #expect(book.chapters.count == index && show.lines.first?.episodes.count == index)
                #expect(status(shelf, novel) == .unknown && status(shelf, video) == .unknown)
            }
            #expect(!FileManager.default.fileExists(atPath: f.sidecar.path))
            return
        }
        for (index, expected) in [ShelfArrivalStatus.none, .new(count: 1)].enumerated() {
            let book = try await library.core.novelDetail(key: "book", id: "1")
            let show = try await library.core.videoDetails(key: "movie", id: "1")
            #expect(book.title == "1:\(index + 1)" && show.title == book.title)
            await shelf.arrivals.drain()
            #expect(status(shelf, novel) == expected)
            #expect(status(shelf, video) == expected)
        }
        let bookDetail = try await library.core.novelDetail(key: "book", id: "1")
        let movieDetail = try await library.core.videoDetails(key: "movie", id: "1")
        #expect(bookDetail.title == "1:3" && movieDetail.title == "1:3")
        #expect(bookDetail.chapters.count == 3 && movieDetail.lines.first?.id == "line0")
        await shelf.arrivals.drain()
        #expect(status(shelf, novel) == .new(count: nil))
        #expect(status(shelf, video) == .new(count: nil))
        let restoredBook = try await library.core.novelDetail(key: "book", id: "1")
        let restoredShow = try await library.core.videoDetails(key: "movie", id: "1")
        #expect(restoredBook.title == "1:4" && restoredShow.title == "1:4")
        await shelf.arrivals.drain()
        #expect(status(shelf, novel) == .new(count: 1))
        #expect(status(shelf, video) == .new(count: 1))
        let beforeDamage = try Data(contentsOf: f.sidecar)
        try f.profiles.commitWatchlist(Data(#"[{"key":"movie","id":"1"}]"#.utf8), profile: f.profiles.activeID)
        #expect(status(shelf, video) == .unknown)
        #expect(status(shelf, novel) == .new(count: 1))
        #expect(try Data(contentsOf: f.sidecar) == beforeDamage)
        try f.watch(true)
        await shelf.arrivals.drain()
        #expect(status(shelf, video) == .new(count: 1))
        shelf.recordVideo(provider: "movie", videoID: "1", title: "Server", episodeID: "b", serverID: "srv", seconds: 5, duration: 99)
        shelf.recordVideo(provider: "movie", videoID: "1", title: "Show", lineID: "x", episodeID: "b", seconds: 0, duration: 99)
        await shelf.arrivals.drain()
        #expect(status(shelf, work(.video, source: "movie", server: "srv")) == .unknown)
        #expect(status(shelf, video) == .new(count: 1))
        novels.recordProgress(NovelReadingProgress(source: "book", novelID: "1", title: "Book", chapterID: "b"))
        shelf.recordVideo(provider: "movie", videoID: "1", title: "Show", lineID: "y", episodeID: "b", seconds: 5, duration: 99)
        await shelf.arrivals.drain()
        #expect(status(shelf, novel) == .none)
        #expect(status(shelf, video) == .none)
        f.profiles.watchlistWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try f.watch(false) }
        #expect(status(shelf, video) == .none)
        f.profiles.watchlistWriter = nil
        try f.watch(false)
        novels.remove(source: "book", novelID: "1")
        #expect(status(shelf, video) == .unknown)
        #expect(status(shelf, novel) == .unknown)
        await shelf.arrivals.drain()
    }
}
