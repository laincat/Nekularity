import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import NekularityKit

@MainActor
struct SubscriptionBatchTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func library(jars: CookieJars = CookieJars(file: nil),
                         fetch: @escaping SubscriptionIndexLoader.Fetch = { url in
                             Data(comic(url.lastPathComponent).utf8)
                         }) throws -> SourceLibrary {
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars,
                            transport: URLSessionTransport(cookies: jars, defaultUserAgent: "fixture"))
        let core = try CoreClient(config: CoreConfig(appVersion: SourceAPI.level, locale: "zh_CN",
                                                     defaultUserAgent: "fixture"), host: host)
        return SourceLibrary(core: core, fetch: fetch, cookieJars: jars)
    }

    private static nonisolated func comic(_ key: String, version: String = "1.0.0") -> String {
        """
        class BatchComic extends ComicSource {
            name = "Batch"; key = "\(key)"; version = "\(version)"
            search = { load: async () => ({ comics: [], maxPage: 1 }) }
        }
        """
    }

    private func row(_ key: String, path: String? = nil, updating: Bool = false) -> SubscriptionListing.Row {
        .init(name: key, key: key, version: updating ? "2.0.0" : "1.0.0", url: "https://batch.invalid/\(path ?? key)",
              status: updating ? "update" : "new", installedVersion: updating ? "1.0.0" : nil,
              kind: .comic, pluginType: PluginRecord.comicType, lane: .main, selfHosted: false,
              indexURL: "https://batch.invalid/index.json")
    }

    private func checkRestart(_ lib: SourceLibrary) async throws {
        #expect(try await lib.core.plugins() == lib.sources)
        let cold = try library()
        await cold.restore()
        #expect(cold.restoreFailures.isEmpty)
        #expect(cold.sources == lib.sources)
    }

    @Test func replayKeepsProblemsAndOnlyRetryAndManualReadFetchAgain() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        actor Server {
            var requests: [String] = []
            func get(_ path: String) async throws -> Data {
                requests.append(path)
                let attempt = requests.filter { $0 == path }.count
                switch path {
                case "main":
                    let key = attempt == 1 ? "comic" : "latest"
                    return Data("""
                    [{"name":"Title","key":"\(key)","version":"1.0.0","url":"https://batch.invalid/script"},
                     {"name":"Bad","key":"broken"}]
                    """.utf8)
                case "slow":
                    try await Task.sleep(for: .milliseconds(30))
                    throw URLError(.timedOut)
                case "video":
                    return Data("""
                    [{"kind":"video-js","key":"comic","url":"https://batch.invalid/video.js"},
                     {"kind":"video-js","key":"invalid"}]
                    """.utf8)
                case "script":
                    if attempt == 1 { throw URLError(.cannotConnectToHost) }
                    return Data(SubscriptionBatchTests.comic("comic").utf8)
                default: throw URLError(.badURL)
                }
            }
        }
        let server = Server()
        let lib = try library { try await server.get($0.lastPathComponent) }
        let inputs = [SubscriptionFeed(lane: .main, address: "https://batch.invalid/main"),
                      SubscriptionFeed(lane: .extended, address: "https://batch.invalid/slow"),
                      SubscriptionFeed(lane: .main, address: "https://batch.invalid/video", kind: .video)]
        let initial = try await lib.subscriptionPage(inputs)
        #expect(initial.listing.problems.map(\.position) == [0, 1, 2])
        #expect(initial.listing.rows.map(\.kind) == [.comic, .video])
        let comic = try #require(initial.listing.rows.first)
        await lib.installSubscriptions([comic]) { _, error in #expect(error != nil) }
        let failed = try await lib.subscriptionPage(inputs, reusing: initial)
        #expect(failed.listing == initial.listing)
        let retry = try #require(failed.listing.rows.first)
        #expect(retry.allowsPreselection)
        await lib.installSubscriptions([retry]) { _, error in #expect(error == nil) }
        let done = try await lib.subscriptionPage(inputs, reusing: failed)
        #expect(done.listing.rows.map(\.status) == ["installed", "conflict"])
        #expect(done.listing.problems == initial.listing.problems)
        #expect(done.listing.documents == initial.listing.documents)
        #expect(await server.requests == ["main", "slow", "video", "script", "script"])
        let fresh = try await lib.subscriptionPage(inputs)
        #expect(fresh.listing.rows.first?.key == "latest")
        #expect(await server.requests == ["main", "slow", "video", "script", "script", "main", "slow", "video"])
    }

    @Test func replayRejectsChangedAddressesAnotherLibraryAndCancelledReads() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let calls = Mutex(0)
        let lib = try library { _ in
            calls.withLock { $0 += 1 }
            return Data("[]".utf8)
        }
        let feeds = [SubscriptionFeed(lane: .main, address: "https://batch.invalid/main")]
        let page = try await lib.subscriptionPage(feeds)
        let changed = [SubscriptionFeed(lane: .main, address: "https://batch.invalid/different")]
        #expect(!lib.owns(page, for: changed))
        await #expect(throws: CancellationError.self) { try await lib.subscriptionPage(changed, reusing: page) }
        let other = try library { _ in Issue.record("unexpected cross-library fetch"); return Data() }
        #expect(!other.owns(page, for: feeds))
        await #expect(throws: CancellationError.self) { try await other.subscriptionPage(feeds, reusing: page) }
        await #expect(throws: CoreError.self) { try await lib.subscriptionPage(Array(repeating: feeds[0], count: 5)) }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await lib.subscriptionPage(feeds, reusing: page)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func slowFirstWinsAndFailuresKeepTheirOriginalPositions() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        actor Downloads {
            var active = 0
            var peak = 0
            var finished: [String] = []
            func get(_ path: String) async throws -> Data {
                active += 1
                peak = max(peak, active)
                defer { active -= 1; finished.append(path) }
                if path == "slow" {
                    let deadline = ContinuousClock.now + .seconds(2)
                    while finished.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
                    return Data(SubscriptionBatchTests.comic("same").utf8)
                }
                if path == "fast" { return Data(SubscriptionBatchTests.comic("same", version: "9.0.0").utf8) }
                if path == "invalid" { return Data([0xff]) }
                if path == "missing" { throw URLError(.timedOut) }
                return Data(SubscriptionBatchTests.comic(path).utf8)
            }
        }
        let downloads = Downloads()
        let lib = try library { try await downloads.get($0.lastPathComponent) }
        let batch = [row("same", path: "slow"), row("same", path: "fast"), row("invalid"), row("missing"),
                     row("wrong", path: "same"), row("next"), row("last")]
        var done: [Int] = [], failures: [Int] = []
        await lib.installSubscriptions(batch) { position, error in
            done.append(position)
            if error != nil { failures.append(position) }
            #expect(lib.core.host.store.loadRecordsJSON() != nil)
        }
        #expect(done == Array(1...7))
        #expect(failures == [2, 3, 4, 5])
        #expect(await downloads.finished.first != "slow")
        #expect(await downloads.peak <= 4)
        #expect(lib.sources.first { $0.key == "same" }?.version == "1.0.0")
        #expect(Set(lib.sources.map(\.key)) == ["same", "next", "last"])
        try await checkRestart(lib)
    }

    @Test func writeFaultUnwindsOnlyUncommittedInsertsAndPreservesAnExistingAccount() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try library()
        try await lib.install(script: Self.comic("existing"), origin: "fixture")
        let url = try #require(URL(string: "https://batch.invalid/"))
        let cookies = lib.core.host.cookies
        cookies.store(partition: "comic:existing", url: url, setCookieHeaders: ["sid=preserved; Path=/"])
        let store = lib.core.host.store
        lib.recordsWriter = { json in
            if json.contains("reject") { throw CocoaError(.fileWriteOutOfSpace) }
            try store.saveRecordsJSON(json)
        }
        var failures: [Int] = []
        await lib.installSubscriptions([row("a"), row("existing"), row("b"), row("reject"), row("c")]) { i, error in
            if error != nil { failures.append(i) }
        }
        #expect(failures == [2, 4])
        #expect(Set(lib.sources.map(\.key)) == ["a", "b", "c", "existing"])
        #expect(cookies.header(partition: "comic:existing", url: url) == "sid=preserved")
        #expect(cookies.header(partition: "comic:a", url: url) == nil)
        let saved = store.loadRecordsJSON()
        lib.recordsWriter = { _ in throw CocoaError(.fileWriteOutOfSpace) }
        await lib.installSubscriptions([row("d"), row("e")]) { _, error in #expect(error != nil) }
        #expect(store.loadRecordsJSON() == saved)
        try await checkRestart(lib)
    }

    @Test func failedUndoCannotLeakIntoAPrefixOrLaterSave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try library()
        try await lib.install(script: Self.comic("existing"), origin: "fixture")
        let store = lib.core.host.store
        let before = store.loadRecordsJSON()
        let writes = Mutex(0)
        lib.recordsWriter = { json in
            let attempt = writes.withLock { count in count += 1; return count }
            if attempt == 1 { throw CocoaError(.fileWriteOutOfSpace) }
            try store.saveRecordsJSON(json)
        }
        lib.undoInsert = { _ in throw CoreError("simulated bridge failure") }
        var failed: [Int] = []
        await lib.installSubscriptions([row("prefix"), row("rejected")]) { done, error in
            if error != nil { failed.append(done) }
        }
        #expect(failed == [1, 2])
        #expect(writes.withLock { $0 } == 1)
        #expect(try await lib.core.plugins().contains { $0.key == "rejected" })
        lib.recordsWriter = nil
        await lib.refresh()
        #expect(lib.sources.map(\.key) == ["existing"])
        await #expect(throws: CoreError.self) {
            try await lib.install(script: Self.comic("blocked"), origin: "fixture")
        }
        #expect(store.loadRecordsJSON() == before)
        let cold = try library()
        await cold.restore()
        #expect(cold.sources == lib.sources)
        lib.undoInsert = nil
        await lib.installSubscriptions([row("next")]) { _, error in #expect(error == nil) }
        #expect(Set(lib.sources.map(\.key)) == ["existing", "next"])
        try await checkRestart(lib)
    }

    @Test func removalThatSucceededBeforeTheBridgeThrewStillAllowsThePrefix() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try library()
        let core = lib.core
        let store = core.host.store
        lib.recordsWriter = { json in
            if json.contains("reject") { throw CocoaError(.fileWriteOutOfSpace) }
            try store.saveRecordsJSON(json)
        }
        lib.undoInsert = { key in
            try await core.remove(key: key)
            throw CoreError("lost acknowledgement")
        }
        var failures: [Int] = []
        await lib.installSubscriptions([row("first"), row("reject")]) { i, error in
            if error != nil { failures.append(i) }
        }
        #expect(failures == [2])
        #expect(lib.sources.map(\.key) == ["first"])
        try await checkRestart(lib)
    }

    @Test func updateWriteFailureRestoresOldVersionAndTheNextItemCommits() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try library { Data(Self.comic($0.lastPathComponent, version: "2.0.0").utf8) }
        try await lib.install(script: Self.comic("old"), origin: "fixture")
        let store = lib.core.host.store
        lib.recordsWriter = { json in
            if json.contains("/old") { throw CocoaError(.fileWriteOutOfSpace) }
            try store.saveRecordsJSON(json)
        }
        var failures: [Int] = []
        await lib.installSubscriptions([row("old", updating: true), row("later")]) { i, error in
            if error != nil { failures.append(i) }
        }
        #expect(failures == [1])
        #expect(lib.sources.first { $0.key == "old" }?.version == "1.0.0")
        #expect(lib.sources.contains { $0.key == "later" })
        try await checkRestart(lib)
    }

    @Test func comicUpdatesCheckTheComparedIndexAndAnySuppliedDigest() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try library { Data(Self.comic($0.lastPathComponent, version: "2.0.0").utf8) }
        let index = URL(string: "https://batch.invalid/index.json")!
        let old = Self.comic("old")
        try await lib.install(script: old, origin: "fixture")
        var update = row("old", updating: true)
        let bytes = Data(Self.comic("old", version: "2.0.0").utf8)
        update.sha256 = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        var invalid = update
        invalid.sha256 = String(repeating: "0", count: 64)
        var fresh = row("fresh")
        fresh.sha256 = invalid.sha256
        var stale = update
        stale.indexURL = "https://another.invalid/index.json"
        stale.installedVersion = "2.0.0"
        var failures: [Int] = []
        await lib.installSubscriptions([fresh, invalid, update, stale]) { i, error in
            if error != nil { failures.append(i) }
        }
        #expect(failures == [1, 2, 4])
        #expect(lib.sources.map(\.key) == ["old"])
        #expect(lib.sources.first?.version == "2.0.0")
        #expect(lib.sources.first?.indexUrl == index.absoluteString)
        try await checkRestart(lib)
    }

    @Test(arguments: ["sameIndex", "otherIndex", "direct"])
    func sameVersionReinstalledWhileDownloadingKeepsNewProvenance(_ replacement: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let lib = try library { url in
            if url.lastPathComponent == "slow" {
                started.continuation.finish()
                for await _ in resume.stream {}
                return Data(Self.comic("shared", version: "2.0.0").utf8)
            }
            return Data(Self.comic("shared").utf8)
        }
        let change = row("shared", path: "slow", updating: true)
        let index = try #require(URL(string: change.indexURL))
        let old = try #require(URL(string: "https://batch.invalid/original"))
        try await lib.install(from: old, indexURL: index)
        let task = Task {
            var failures: [Int] = []
            await lib.installSubscriptions([change]) { i, error in
                if error != nil { failures.append(i) }
            }
            return failures
        }
        defer { resume.continuation.finish(); task.cancel() }
        for await _ in started.stream {}
        let newURL = replacement == "otherIndex" ? old : URL(string: "https://batch.invalid/replacement")!
        let newIndex = replacement == "sameIndex" ? index : (replacement == "direct" ? nil : URL(string: "https://other.invalid/index.json"))
        let chosen = try await lib.install(from: newURL, indexURL: newIndex)
        let saved = lib.core.host.store.loadRecordsJSON()
        resume.continuation.finish()
        #expect(await task.value == [1])
        #expect(lib.sources == [chosen])
        #expect(lib.core.host.store.loadRecordsJSON() == saved)
        try await checkRestart(lib)
    }

    @Test(arguments: [4, 48])
    func cancellationStopsAtTheSavedPrefixAndDoesNotStartTheWholeList(_ stop: Int) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        actor Requests {
            var count = 0
            func fetch(_ key: String, stop: Int) async throws -> Data {
                count += 1
                if count > stop { try await Task.sleep(for: .seconds(2)) }
                return Data(SubscriptionBatchTests.comic(key).utf8)
            }
        }
        let requests = Requests()
        let lib = try library { try await requests.fetch($0.lastPathComponent, stop: stop) }
        let batch = (0..<100).map { row("cancel_\($0)") }
        let task = Task {
            var settled = 0
            await lib.installSubscriptions(batch) { done, error in
                #expect(error == nil)
                settled = done
                if done == stop { withUnsafeCurrentTask { $0?.cancel() } }
            }
            return settled
        }
        #expect(await task.value == stop)
        #expect(await requests.count <= stop + 4)
        #expect(Set(lib.sources.map(\.key)) == Set(batch.prefix(stop).map(\.key)))
        try await checkRestart(lib)
    }

    @Test func ownershipTransferDuringBatchKeepsOnlyReportedCommits() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cookies.json")
        let lib = try library(jars: CookieJars(file: file))
        let rows = (0..<12).map { row("owner_\($0)") }
        var progress: [Int] = []
        await lib.installSubscriptions(rows) { done, error in
            #expect(error == nil)
            progress.append(done)
            if done == 4 { _ = CookieJars(file: file) }
        }
        #expect(progress == [1, 2, 3, 4])
        #expect(Set(lib.sources.map(\.key)) == Set(rows.prefix(4).map(\.key)))
        try await checkRestart(lib)
    }

    @Test func lateDownloadCannotWriteAfterAnotherOwnerOpensTheProfile() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cookies.json")
        let jars = CookieJars(file: file)
        let stale = try library(jars: jars) { _ in
            _ = CookieJars(file: file)
            return Data(Self.comic("late").utf8)
        }
        try await stale.install(script: Self.comic("original"), origin: "fixture")
        let saved = stale.core.host.store.loadRecordsJSON()
        await stale.installSubscriptions([row("late")]) { _, _ in Issue.record("stale result") }
        #expect(stale.core.host.store.loadRecordsJSON() == saved)
        #expect(stale.sources.map(\.key) == ["original"])
        try await checkRestart(stale)
    }

    @Test func videoDigestAndIdentityCannotReplaceAnUnrelatedPlugin() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let video = """
        class BatchVideo extends VideoSource {
            name = "Clip"; key = "clip"; version = "1.0.0"
            async search(keyword, cursor) { return { items: [] } }
            async loadInfo(id) { return new VideoDetails({ title: "Clip", lines: [] }) }
            async loadPlay(itemId, lineId, epId) { return new PlayInfo({ url: "https://batch.invalid/a.m3u8" }) }
        }
        """
        let bytes = Data(video.utf8)
        let lib = try library { _ in bytes }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        func entry(_ key: String, _ sha: String) -> SubscriptionListing.Row {
            var item = row(key)
            item.kind = .video
            item.pluginType = PluginRecord.videoJSType
            item.sha256 = sha
            return item
        }
        var failures: [Int] = []
        let rows = [entry("clip", String(repeating: "0", count: 64)), entry("other", digest),
                    entry("clip", digest), entry("wrong", digest), row("clip")]
        await lib.installSubscriptions(rows) { done, error in
            if error != nil { failures.append(done) }
        }
        #expect(failures == [1, 2, 4, 5])
        #expect(lib.videoSources.map(\.key) == ["clip"])
        #expect(lib.comicSources.isEmpty)
        try await checkRestart(lib)
    }
}
