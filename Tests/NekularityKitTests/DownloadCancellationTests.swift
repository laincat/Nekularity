import Foundation
import Testing
@testable import NekularityKit

/// The worker observes cancellation but deliberately returns bytes only
/// after release, like a transport already completing its last callback.
private final class DownloadFetchGate: @unchecked Sendable {
    private let entered = AsyncStream<Void>.makeStream()
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var cancelled = false

    var sawCancellation: Bool { lock.withLock { cancelled } }

    func hold() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (reply: CheckedContinuation<Void, Never>) in
                lock.withLock { continuation = reply }
                entered.continuation.finish()
            }
        } onCancel: {
            self.lock.withLock { self.cancelled = true }
        }
    }

    func waitForStart() async {
        for await _ in entered.stream { break }
    }

    func release() {
        let reply = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        reply?.resume()
    }
}

@MainActor
@Suite("Download cancellation and staging lifetime", .timeLimit(.minutes(1)))
struct DownloadCancellationTests {
    private func job(_ chapter: String) -> DownloadStore.Request {
        .init(sourceKey: "probe", comicID: "book", comicTitle: "Book", chapterID: chapter,
              chapterTitle: chapter, pages: ["first", "held"])
    }

    private func drain(_ store: DownloadStore) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while store.running != 0 && ContinuousClock.now < deadline { await Task.yield() }
        try #require(store.running == 0)
    }

    @Test(arguments: ["remove", "clear", "retire"])
    func cancellationReachesFetchAndCleansTheUnpublishedFolderBeforeLateReturn(_ action: String) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let gate = DownloadFetchGate()
        defer { gate.release(); try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let request = job("A")
        var events: [TideDownloadStatus] = []
        store.onActivity = { _, _, _, event in events.append(event) }
        store.download(request) { key in
            if key.url == "held" { await gate.hold() }
            return Data([1])
        }
        await gate.waitForStart()
        let book = dir.appending(path: "probe/" + DownloadStore.Chapter.digest("book"))
        let folder = try #require(FileManager.default.contentsOfDirectory(at: book, includingPropertiesForKeys: nil).first)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "0.img").path))
        switch action {
        case "remove": store.remove(sourceKey: "probe", comicID: "book", chapterID: "A")
        case "clear": store.removeAll()
        default: store.retire()
        }
        #expect(gate.sawCancellation)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(store.progress.isEmpty && store.active.isEmpty && store.failures.isEmpty)
        #expect(events == [.running, .running, .cancelled])
        let newer = action == "retire" ? DownloadStore(root: dir) : store
        let committed = AsyncStream<Void>.makeStream()
        newer.onActivity = { _, _, _, event in if event == .complete { committed.continuation.finish() } }
        newer.download(request) { _ in Data([2]) }
        for await _ in committed.stream { break }
        let manifest = dir.appending(path: "manifest.json")
        let saved = try Data(contentsOf: manifest)
        gate.release()
        try await drain(store)
        try await drain(newer)
        #expect(try Data(contentsOf: manifest) == saved)
        let cold = DownloadStore(root: dir)
        let chapter = try #require(cold.chapters[request.id])
        #expect(cold.firstPageData(of: chapter) == Data([2]) && cold.failures.isEmpty)
        #expect(events == [.running, .running, .cancelled])
    }

    @Test(arguments: [false, true])
    func retiringFromTerminalActivityNeverRepopulatesProgress(_ failure: Bool) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let request = job("terminal")
        var events: [TideDownloadStatus] = []
        store.onActivity = { [weak store] _, _, _, event in
            events.append(event)
            if event == .complete || event == .failed { store?.retire() }
        }
        store.download(request) { _ in
            if failure { throw URLError(.notConnectedToInternet) }
            return Data([1])
        }
        try await drain(store)
        let expected: [TideDownloadStatus] = failure ? [.running, .failed] : [.running, .running, .complete]
        #expect(events == expected)
        #expect(store.active.isEmpty && store.progress.isEmpty)
        let cold = DownloadStore(root: dir)
        #expect((cold.failures[request.id] != nil) == failure)
        #expect((cold.chapters[request.id] == nil) == failure)
        if let chapter = store.chapters[request.id] {
            #expect(await store.verifyArchive(chapter) == false)
            #expect(cold.isComplete(chapter))
        }
    }

    @Test func retirementStopsTheRealPageTransportBeforeTheServerAnswers() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = try AnswerServer()
        let port = try server.start()
        let body = ImageIntegrityTests().png()
        server.configure(body, hold: true)
        defer { server.release(body); server.stop() }
        let cookies = CookieJars(file: nil)
        let transport = URLSessionTransport(cookies: cookies, defaultUserAgent: "fixture", timeout: 30)
        let host = CoreHost(store: try SourceStore(root: dir), cookies: cookies, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "fixture"), host: host)
        let store = DownloadStore(root: dir.appending(path: "Downloads"))
        let loader = ImageLoader.forDownloads(core: core, downloads: store)
        var request = job("real")
        request.pages = ["http://127.0.0.1:\(port)/image"]
        store.download(request) { try await loader.raw($0) }
        let deadline = ContinuousClock.now + .seconds(5)
        while server.requests == 0 && ContinuousClock.now < deadline { await Task.yield() }
        try #require(server.requests == 1)
        store.retire()
        try await drain(store)
        #expect(store.chapters.isEmpty && store.failures.isEmpty && store.active.isEmpty)
        #expect(store.progress.isEmpty && store.fallbackFetch == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "Downloads/manifest.json").path))
    }

    @Test func removingOneJobDoesNotCancelTheOtherOrItsQueuedSuccessor() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let one = DownloadFetchGate(), two = DownloadFetchGate()
        defer { one.release(); two.release(); try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let first = job("A"), second = job("B"), third = job("C")
        store.download(first) { key in
            if key.url == "held" { await one.hold() }
            return Data([1])
        }
        store.download(second) { key in
            if key.url == "held" { await two.hold() }
            return Data([2])
        }
        await one.waitForStart()
        await two.waitForStart()
        store.download(third) { _ in Data([3]) }
        store.remove(sourceKey: "probe", comicID: "book", chapterID: "A")
        #expect(one.sawCancellation && !two.sawCancellation)
        #expect(store.active[second.id] != nil && store.active[third.id] == nil)
        one.release()
        two.release()
        try await drain(store)
        #expect(Set(store.chapters.keys) == Set([second.id, third.id]))
        #expect(store.failures.isEmpty && store.progress[first.id] == nil)
    }
}
