import CryptoKit
import Foundation
import Testing
@testable import NekularityKit

/// The write path with no Core and no network: the store takes the page fetch
/// as a function, so failure, retry and deletion are deterministic here.
@MainActor
@Suite("Download writes, failures and retries")
struct DownloadWritePathTests {
    private let id = DownloadStore.identifier(sourceKey: "probe", comicID: "comic", chapterID: "ch1")

    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "download-write-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func request(_ pages: [String], chapterID: String = "ch1") -> DownloadStore.Request {
        .init(sourceKey: "probe", comicID: "comic", comicTitle: "Comic",
              chapterID: chapterID, chapterTitle: "Chapter \(chapterID.dropFirst(2))", pages: pages)
    }

    /// The store completes writes in a Task, so tests wait for the record
    /// rather than sleeping for a guessed duration.
    private func waitFor(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    @Test func damagedArchiveSurvivesFailedReplacementsAndRestart() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = (1...8).map { "page-\($0)" }
        let job = request(pages)
        store.download(job) { Data($0.url.utf8) }
        try #require(await waitFor { store.chapters[id] != nil })
        let old = try #require(store.chapters[id])
        let manifest = dir.appending(path: "manifest.json")
        let original = try Data(contentsOf: manifest)
        try FileManager.default.removeItem(at: dir.appending(path: old.files[7]))
        func preserved(_ arch: DownloadStore) throws {
            #expect(try Data(contentsOf: manifest) == original)
            #expect(arch.chapters[id] == old)
            #expect(!arch.isDownloaded(sourceKey: "probe", comicID: "comic", chapterID: "ch1"))
            for (url, file) in zip(pages, old.files).prefix(7) {
                let key = ImageLoader.Key(source: "probe", url: url, comicID: "comic", chapterID: "ch1", isThumbnail: false)
                let data = try Data(contentsOf: dir.appending(path: file))
                #expect(SHA256.hash(data: data) == SHA256.hash(data: Data(url.utf8)))
                #expect(arch.bytes(for: key) == data)
            }
        }
        let replacement: DownloadStore.Fetch = { Data(("new-" + $0.url).utf8) }
        do {
            _ = try await store.enqueue(job, pages: { throw URLError(.notConnectedToInternet) }, fetch: replacement)
            Issue.record("List failure was swallowed")
        } catch is URLError {}
        try preserved(store)
        let empty = try await store.enqueue(job, pages: { [] }, fetch: replacement)
        #expect(!empty)
        try preserved(DownloadStore(root: dir))
        store.download(job) { key in
            if key.url == "page-4" { throw CancellationError() }
            return try await replacement(key)
        }
        try #require(await waitFor { store.progress[id]?.failure != nil })
        try preserved(store)
        try preserved(DownloadStore(root: dir))
        store.manifestWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        store.download(job, fetch: replacement)
        try #require(await waitFor { store.progress[id]?.failure != nil })
        try preserved(store)
        let cold = DownloadStore(root: dir)
        try preserved(cold)
        cold.fallbackFetch = replacement
        cold.retry(id)
        try #require(await waitFor { cold.chapters[id]?.revision != old.revision && cold.active[id] == nil })
        let final = DownloadStore(root: dir)
        let chapter = try #require(final.chapters[id])
        #expect(final.isComplete(chapter) && chapter.files.count == 8 && final.failures[id] == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: old.folder).path))
        for (url, file) in zip(pages, chapter.files) {
            #expect(try Data(contentsOf: dir.appending(path: file)) == Data(("new-" + url).utf8))
        }
    }

    @Test func retiredStoreCannotRecreateDeletedProfileOrOverwriteItsReplacement() async throws {
        for reopen in [false, true] {
            let base = try root()
            defer { try? FileManager.default.removeItem(at: base) }
            let prefs = try #require(UserDefaults(suiteName: UUID().uuidString))
            let profiles = ProfileStore(support: base, defaults: prefs)
            let a = profiles.activeID
            let b = try profiles.create(name: "B")
            let dir = profiles.activeDirectory.appending(path: "Downloads")
            let old = DownloadStore(root: dir)
            let job = request(["page"])
            old.download(request(["saved"], chapterID: "saved")) { _ in Data("saved".utf8) }
            try #require(await waitFor { old.running == 0 })
            old.download(request(["retry"], chapterID: "retry")) { _ in throw URLError(.timedOut) }
            try #require(await waitFor { old.running == 0 })
            let lists = AsyncStream<Void>.makeStream()
            let images = AsyncStream<Void>.makeStream()
            let errors = AsyncStream<Void>.makeStream()
            let started = Fetches()
            let unexpected = Fetches()
            let forbidden: DownloadStore.Fetch = { _ in _ = unexpected.next(); return Data([1]) }
            let pending = Task { @MainActor in
                try await old.enqueue(job, pages: {
                    _ = started.next()
                    for await _ in lists.stream { break }
                    return ["late"]
                }, fetch: forbidden)
            }
            try #require(await waitFor { started.value == 1 })
            old.download(job) { _ in
                _ = started.next()
                for await _ in images.stream { break }
                return Data("old".utf8)
            }
            old.download(request(["failed"], chapterID: "fail")) { _ in
                _ = started.next()
                for await _ in errors.stream { break }
                throw URLError(.timedOut)
            }
            old.download(request(["queued"], chapterID: "queued"), fetch: forbidden)
            try #require(await waitFor { started.value == 3 })
            old.retire()
            profiles.activate(b.id)
            if reopen {
                profiles.activate(a)
                let fresh = DownloadStore(root: dir)
                fresh.download(job) { _ in Data("fresh".utf8) }
                try #require(await waitFor { fresh.running == 0 })
            } else { try profiles.remove(a) }
            lists.continuation.finish()
            do { _ = try await pending.value; Issue.record("Retired page list accepted") }
            catch is CancellationError {}
            images.continuation.finish()
            errors.continuation.finish()
            try #require(await waitFor { old.running == 0 })
            old.retry(DownloadStore.identifier(sourceKey: "probe", comicID: "comic", chapterID: "retry"))
            old.removeAll()
            old.download(job, fetch: forbidden)
            #expect(old.active.isEmpty && unexpected.value == 0)
            if reopen {
                let cold = DownloadStore(root: dir)
                let latest = try #require(cold.chapters[id])
                #expect(cold.firstPageData(of: latest) == Data("fresh".utf8))
                #expect(cold.chapters.count == 2 && cold.failures.count == 1)
                #expect(cold.failures[DownloadStore.identifier(sourceKey: "probe", comicID: "comic", chapterID: "retry")] != nil)
            } else {
                #expect(!FileManager.default.fileExists(atPath: profiles.directory(for: a).path))
                #expect(ProfileStore(support: base, defaults: prefs).activeID == b.id)
            }
        }
    }

    @Test func deletingOneFutureChapterLeavesCurrentAndLaterListsRunning() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let gate = AsyncStream<Void>.makeStream()
        let calls = Fetches()
        let jobs = ["B", "A", "C"].map { request([], chapterID: $0) }
        let batch = Task { @MainActor in
            await store.forEachInBatch(jobs, id: { $0.id }) { job in
                _ = try? await store.enqueue(job, pages: {
                    if calls.next() == 1 { for await _ in gate.stream { break } }
                    return [job.chapterID]
                }, fetch: { Data($0.url.utf8) })
            }
        }
        try #require(await waitFor { calls.value == 1 })
        store.remove(sourceKey: "probe", comicID: "comic", chapterID: "A")
        gate.continuation.finish()
        await batch.value
        try #require(await waitFor { store.running == 0 })
        let cold = DownloadStore(root: dir)
        #expect(calls.value == 2 && Set(cold.chapters.keys) == [jobs[0].id, jobs[2].id])
        store.failureWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        store.download(request(["bad"])) { _ in throw URLError(.badServerResponse) }
        try #require(await waitFor { store.running == 0 })
        #expect(store.failure != nil && store.failures[id] != nil)
    }

    @Test func clearingDuringPageListStopsEntireBatch() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let lists = AsyncStream<Void>.makeStream()
        let started = Fetches()
        let jobs = (1...4).map { request([], chapterID: "ch\($0)") }
        let batch = Task { @MainActor in
            await store.forEachInBatch(jobs, id: { $0.id }) { job in
                _ = try? await store.enqueue(job, pages: {
                    _ = started.next()
                    for await _ in lists.stream { break }
                    return ["page"]
                }, fetch: { _ in Data([1]) })
            }
        }
        try #require(await waitFor { started.value == 1 })
        store.removeAll()
        lists.continuation.finish()
        await batch.value
        #expect(started.value == 1 && store.running == 0)
        #expect(DownloadStore(root: dir).chapters.isEmpty)
    }

    @Test func obsoleteFailureCannotClearNewAttempt() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let first = AsyncStream<Void>.makeStream()
        let second = AsyncStream<Void>.makeStream()
        let started = Fetches()
        let job = request(["page"])
        store.download(job) { _ in
            _ = started.next()
            for await _ in first.stream { break }
            throw URLError(.cancelled)
        }
        try #require(await waitFor { started.value == 1 })
        store.remove(sourceKey: "probe", comicID: "comic", chapterID: "ch1")
        store.download(job) { _ in
            _ = started.next()
            for await _ in second.stream { break }
            return Data("new".utf8)
        }
        try #require(await waitFor { started.value == 2 })
        // The queued third request starts only after the old callback has exited.
        store.download(request(["other"], chapterID: "ch2")) { _ in Data("other".utf8) }
        first.continuation.finish()
        try #require(await waitFor { store.chapters[DownloadStore.identifier(sourceKey: "probe", comicID: "comic", chapterID: "ch2")] != nil })
        #expect(store.active[id] != nil && store.failures[id] == nil)
        second.continuation.finish()
        try #require(await waitFor { store.chapters[id] != nil })
        let cold = DownloadStore(root: dir)
        let saved = try #require(cold.chapters[id])
        #expect(cold.firstPageData(of: saved) == Data("new".utf8))
    }

    @Test func activityEndsOnlyAfterManifestCommitAndTracksFailureAndCancellation() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        var events: [TideDownloadStatus] = []
        var pages: [Int] = []
        store.onActivity = { _, done, _, status in events.append(status); pages.append(done) }
        let job = request(["one", "two"])
        store.manifestWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        store.download(job) { Data($0.url.utf8) }
        try #require(await waitFor { store.running == 0 })
        #expect(events == [.running, .running, .failed])
        store.manifestWriter = nil
        events.removeAll(); pages.removeAll()
        store.retry(id)
        try #require(await waitFor { store.running == 0 })
        #expect(events == [.running, .running, .complete] && pages == [0, 1, 2])
        store.download(request(["other"], chapterID: "ch2")) { _ in Data([1]) }
        store.retire()
        try #require(await waitFor { store.running == 0 })
        #expect(events.last == .cancelled)
    }

    @Test func arbitraryPipeCharactersCannotCollideTwoDownloads() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let a = DownloadStore.Request(sourceKey: "s", comicID: "book|part", comicTitle: "A", chapterID: "end", chapterTitle: "A", pages: ["a"])
        let b = DownloadStore.Request(sourceKey: "s", comicID: "book", comicTitle: "B", chapterID: "part|end", chapterTitle: "B", pages: ["b"])
        #expect(a.id != b.id)
        store.download(a) { _ in Data("alpha".utf8) }
        store.download(b) { _ in Data("beta".utf8) }
        try #require(await waitFor { store.running == 0 })
        #expect(store.chapters[a.id]?.pages == ["a"] && store.chapters[b.id]?.pages == ["b"])
        store.remove(sourceKey: a.sourceKey, comicID: a.comicID, chapterID: a.chapterID)
        #expect(store.chapters[a.id] == nil && store.chapters[b.id] != nil)
        let failed = DownloadStore.Request(sourceKey: "s", comicID: "book", comicTitle: "C", chapterID: "retry", chapterTitle: "C", pages: ["c"])
        store.download(failed) { _ in throw URLError(.timedOut) }
        try #require(await waitFor { store.running == 0 })
        let cold = DownloadStore(root: dir)
        #expect(cold.chapters[b.id] != nil && cold.failures[failed.id] != nil)
        cold.fallbackFetch = { _ in Data("retry".utf8) }
        cold.retry(failed.id)
        try #require(await waitFor { cold.running == 0 })
        #expect(DownloadStore(root: dir).chapters.count == 2)
    }

    @Test func pagesAreWrittenAndIndexed() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg", "https://fixture.invalid/2.jpg"]

        store.download(request(pages)) { key in Data(key.url.utf8) }

        #expect(await waitFor { store.progress[id]?.done == 2 })
        #expect(store.chapters[id]?.files.count == 2)
        #expect(store.totalBytes > 0)
        let second = ImageLoader.Key(source: "probe", url: pages[1], comicID: "comic",
                                     chapterID: "ch1", isThumbnail: false)
        #expect(store.bytes(for: second) == Data(pages[1].utf8))
        // The manifest is on disk, so a later launch sees the chapter.
        let reopened = DownloadStore(root: dir)
        #expect(reopened.bytes(for: second) == Data(pages[1].utf8))
    }

    @Test func aFailedAttemptCanBeRetried() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]

        store.download(request(pages)) { _ in throw CoreError("upstream failed") }
        #expect(await waitFor { store.progress[id]?.failure != nil })
        #expect(store.chapters[id] == nil)
        #expect(store.isDownloaded(sourceKey: "probe", comicID: "comic", chapterID: "ch1") == false)

        // A failed attempt used to leave its progress record forever, and the
        // chapter could never be asked for again.
        store.download(request(pages)) { key in Data(key.url.utf8) }
        #expect(await waitFor { store.chapters[id] != nil })
        #expect(store.progress[id]?.failure == nil)
        #expect(store.chapters[id]?.files.count == 1)
    }

    @Test func removingADownloadAllowsItAgain() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]

        store.download(request(pages)) { key in Data(key.url.utf8) }
        #expect(await waitFor { store.chapters[id] != nil })
        store.remove(sourceKey: "probe", comicID: "comic", chapterID: "ch1")
        #expect(store.progress[id] == nil)
        #expect(store.chapters[id] == nil)

        // The old progress record used to block this second download.
        store.download(request(pages)) { key in Data(key.url.utf8) }
        #expect(await waitFor { store.chapters[id] != nil })
    }

    @Test func twoComicsWritingInParallelKeepTheirOwnPages() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let a = DownloadStore.Request(sourceKey: "probe", comicID: "comic-a", comicTitle: "A",
                                      chapterID: "ch1", chapterTitle: "Chapter 1",
                                      pages: ["https://fixture.invalid/shared.jpg"])
        let b = DownloadStore.Request(sourceKey: "probe", comicID: "comic-b", comicTitle: "B",
                                      chapterID: "ch1", chapterTitle: "Chapter 1",
                                      pages: ["https://fixture.invalid/shared.jpg"])

        store.download(a) { key in
            try await Task.sleep(nanoseconds: 20_000_000)
            return Data("a".utf8)
        }
        store.download(b) { _ in Data("b".utf8) }

        #expect(await waitFor { store.chapters.count == 2 })
        let pageA = ImageLoader.Key(source: "probe", url: "https://fixture.invalid/shared.jpg",
                                    comicID: "comic-a", chapterID: "ch1", isThumbnail: false)
        let pageB = ImageLoader.Key(source: "probe", url: "https://fixture.invalid/shared.jpg",
                                    comicID: "comic-b", chapterID: "ch1", isThumbnail: false)
        #expect(store.bytes(for: pageA) == Data("a".utf8))
        #expect(store.bytes(for: pageB) == Data("b".utf8))
    }

    @Test func removingWhileWritingDoesNotResurrectTheChapter() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]

        // A fetch that is still in flight when the chapter is removed.
        store.download(request(pages)) { key in
            try await Task.sleep(nanoseconds: 150_000_000)
            return Data(key.url.utf8)
        }
        #expect(await waitFor { store.active[id] != nil })
        store.remove(sourceKey: "probe", comicID: "comic", chapterID: "ch1")

        // Let the write finish after the removal; it must not add the chapter
        // back, and it must not report a failure the user did not cause.
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(store.chapters[id] == nil)
        #expect(store.progress[id] == nil)
        #expect(store.active[id] == nil)
        let page = ImageLoader.Key(source: "probe", url: pages[0], comicID: "comic",
                                   chapterID: "ch1", isThumbnail: false)
        #expect(store.bytes(for: page) == nil)
        #expect(DownloadStore(root: dir).chapters[id] == nil)
    }

    @Test func clearingStorageStopsPendingAndQueuedDownloads() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]

        // Four chapters: two run in parallel and two wait in the queue.
        var ids: [String] = []
        var requests: [DownloadStore.Request] = []
        for number in 1...4 {
            let request = request(pages, chapterID: "ch\(number)")
            ids.append(DownloadStore.identifier(sourceKey: "probe", comicID: "comic", chapterID: "ch\(number)"))
            requests.append(request)
            store.download(request) { key in
                try await Task.sleep(nanoseconds: 150_000_000)
                return Data(key.url.utf8)
            }
        }
        #expect(await waitFor { store.active.count == 2 })

        // Clearing storage must cover chapters that have no record yet, or the
        // running pair writes itself back and the queued pair starts after.
        store.removeAll()
        #expect(store.active.isEmpty)

        try? await Task.sleep(nanoseconds: 500_000_000)
        for id in ids {
            #expect(store.chapters[id] == nil)
            #expect(store.progress[id] == nil)
        }
        #expect(DownloadStore(root: dir).chapters.isEmpty)
    }

    /// Counts fetches so "asked again" is a number rather than a timing guess.
    private final class Fetches: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int {
            lock.lock(); defer { lock.unlock() }
            count += 1
            return count
        }
        var value: Int {
            lock.lock(); defer { lock.unlock() }
            return count
        }
    }

    @Test func aDownloadedChapterIsNotFetchedAgain() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg", "https://fixture.invalid/2.jpg"]
        let fetches = Fetches()

        store.download(request(pages)) { key in
            _ = fetches.next()
            return Data(key.url.utf8)
        }
        #expect(await waitFor { store.chapters[id] != nil })
        #expect(fetches.value == pages.count)

        // The same session must not refetch it.
        store.download(request(pages)) { key in
            _ = fetches.next()
            return Data(key.url.utf8)
        }
        // Neither must a fresh store, which only knows the chapter from the
        // manifest: `progress` is not persisted, so it cannot be the guard.
        DownloadStore(root: dir).download(request(pages)) { key in
            _ = fetches.next()
            return Data(key.url.utf8)
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(fetches.value == pages.count)
    }

    @Test func aPartialChapterFolderIsRemovedWhenTheStoreOpens() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]
        store.download(request(pages)) { Data($0.url.utf8) }
        #expect(await waitFor { store.chapters[id] != nil })

        // What an interrupted write leaves: pages on disk, no manifest record.
        let orphan = dir.appending(path: "probe/\(DownloadStore.Chapter.digest("other"))/\(DownloadStore.Chapter.digest("chX"))")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data("half a page".utf8).write(to: orphan.appending(path: "0.img"))

        let reopened = DownloadStore(root: dir)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        // The finished chapter is not swept with it.
        let page = ImageLoader.Key(source: "probe", url: pages[0], comicID: "comic",
                                   chapterID: "ch1", isThumbnail: false)
        #expect(reopened.bytes(for: page) != nil)
    }

    @Test func aChapterWhoseFolderIsGoneIsNoLongerDownloaded() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]
        store.download(request(pages)) { Data($0.url.utf8) }
        #expect(await waitFor { store.chapters[id] != nil })

        // Something outside the app removed the folder; the manifest still says
        // the chapter is downloaded.
        try FileManager.default.removeItem(at: dir.appending(path: "probe"))
        let reopened = DownloadStore(root: dir)
        #expect(reopened.chapters[id] == nil)
        #expect(!reopened.isDownloaded(sourceKey: "probe", comicID: "comic", chapterID: "ch1"))
        let page = ImageLoader.Key(source: "probe", url: pages[0], comicID: "comic",
                                   chapterID: "ch1", isThumbnail: false)
        #expect(reopened.bytes(for: page) == nil)

        // And it can be downloaded again, which is what the user will do.
        reopened.download(request(pages)) { Data($0.url.utf8) }
        #expect(await waitFor { reopened.chapters[id] != nil })
    }

    /// Fails the first attempt only, so a retry can succeed.
    private final class FirstAttempt: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func take() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if used { return false }
            used = true
            return true
        }
    }

    @Test func aFailedDownloadIsKeptAndCanBeRetried() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]
        let first = FirstAttempt()

        store.download(request(pages)) { key in
            if first.take() { throw URLError(.notConnectedToInternet) }
            return Data(key.url.utf8)
        }
        // A failure the screen cannot name is a chapter that silently never
        // arrives, so the attempt is kept with its message and fetcher.
        #expect(await waitFor { store.failures[id] != nil })
        #expect(store.chapters[id] == nil)
        #expect(store.progress[id]?.failure != nil)
        #expect(store.failures[id]?.request.chapterID == "ch1")

        store.retry(id)
        #expect(await waitFor { store.chapters[id] != nil })
        #expect(store.failures[id] == nil)
    }

    @Test func removingAFailedDownloadForgetsIt() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]

        store.download(request(pages)) { _ in throw URLError(.notConnectedToInternet) }
        #expect(await waitFor { store.failures[id] != nil })
        store.remove(sourceKey: "probe", comicID: "comic", chapterID: "ch1")
        #expect(store.failures[id] == nil)
        #expect(store.progress[id] == nil)
    }

    /// Closing the app is not a decision to stop caring about a chapter that
    /// failed: the request and the reason are written down, and the next launch
    /// shows the same entry.
    @Test func aFailureOutlivesTheLaunchThatSawIt() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pages = ["https://fixture.invalid/1.jpg"]

        let first = DownloadStore(root: dir)
        first.download(request(pages)) { _ in throw CoreError("upstream failed") }
        #expect(await waitFor { first.failures[id] != nil })
        let message = first.failures[id]?.message

        let second = DownloadStore(root: dir)
        #expect(second.failures[id]?.message == message)
        #expect(second.failures[id]?.request.pages == pages)

        // A restored failure has no fetcher of its own, so retrying uses the one
        // the app installs after building its loader.
        second.fallbackFetch = { key in Data(key.url.utf8) }
        second.retry(id)
        #expect(await waitFor { second.chapters[id] != nil })
        #expect(second.failures[id] == nil)

        let third = DownloadStore(root: dir)
        #expect(third.failures[id] == nil)
    }

    @Test func removingAFailedChapterAlsoClearsTheStoredFailure() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = DownloadStore(root: dir)

        first.download(request(["https://fixture.invalid/1.jpg"])) { _ in throw CoreError("upstream failed") }
        #expect(await waitFor { first.failures[id] != nil })
        first.remove(sourceKey: "probe", comicID: "comic", chapterID: "ch1")

        let second = DownloadStore(root: dir)
        #expect(second.failures.isEmpty)
    }

    @Test func aStaleFailureCanBeDismissedWithoutLosingTheLibrary() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pages = ["https://fixture.invalid/1.jpg"]

        let store = DownloadStore(root: dir)
        store.download(request(pages, chapterID: "ch1")) { key in Data(key.url.utf8) }
        #expect(await waitFor { store.chapters[id] != nil })
        store.download(request(pages, chapterID: "ch2")) { _ in throw CoreError("upstream failed") }
        let failed = DownloadStore.identifier(sourceKey: "probe", comicID: "comic", chapterID: "ch2")
        #expect(await waitFor { store.failures[failed] != nil })

        store.discardFailure(failed)
        #expect(store.failures[failed] == nil)
        #expect(store.chapters[id] != nil, "dismissing a failure must not touch downloads")

        let reopened = DownloadStore(root: dir)
        #expect(reopened.failures[failed] == nil)
        #expect(reopened.chapters[id] != nil)
    }
    @Test func archivedHealthIsCachedOffMainAndInvalidatedWhenReplaced() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = ["https://fixture.invalid/1.jpg"]
        store.download(request(pages)) { Data($0.url.utf8) }
        try #require(await waitFor { store.running == 0 })
        let first = try #require(store.chapters[id])
        #expect(store.displayComplete(first))
        #expect(await store.verifyArchive(first))
        #expect(store.displayComplete(first))
        try Data("broken".utf8).write(to: dir.appending(path: first.files[0]))
        #expect(await store.verifyArchive(first) == false)
        #expect(!store.displayComplete(first))
        store.remove(sourceKey: "probe", comicID: "comic", chapterID: "ch1")
        store.download(request(pages)) { _ in Data("fresh".utf8) }
        try #require(await waitFor { store.running == 0 })
        let second = try #require(store.chapters[id])
        #expect(second.revision != first.revision)
        #expect(await store.verifyArchive(second))
        #expect(store.displayComplete(second))
    }
}
