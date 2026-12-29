import Foundation
import Observation
import Testing
@testable import NekularityKit

/// The companion script owns the loopback server. Ordinary test runs never open a socket.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["NK_SUBSCRIPTION_PORT"] != nil))
func subscriptionLoopbackBenchmark() async throws {
    let port = try #require(ProcessInfo.processInfo.environment["NK_SUBSCRIPTION_PORT"].flatMap(UInt16.init))
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try SourceStore(root: root)
    func library() throws -> SourceLibrary {
        let jars = CookieJars(file: nil)
        let host = CoreHost(store: store, cookies: jars, transport: URLSessionTransport(cookies: jars, defaultUserAgent: "fixture"))
        return SourceLibrary(core: try CoreClient(config: CoreConfig(appVersion: SourceAPI.level, locale: "zh_CN",
                                                                     defaultUserAgent: "fixture"), host: host))
    }
    let lib = try library()
    let base = "http://127.0.0.1:\(port)"
    let feeds = [SubscriptionFeed(lane: .main, address: "\(base)/index.json"),
                 SubscriptionFeed(lane: .extended, address: "\(base)/slow.json")]
    #if NK_SUBSCRIPTION_BASELINE || NK_SUBSCRIPTION_REFETCH
    let core = lib.core
    let loader = SubscriptionIndexLoader(fetch: SourceLibrary.plainFetch,
        compare: { text, url in try await core.compareComicIndex(text, indexURL: url.absoluteString) },
        parseVideo: { text, url in try await core.parseVideoIndex(text, indexURL: url.absoluteString) })
    let initial = await loader.load(feeds, installed: lib.sources)
    #else
    let page = try await lib.subscriptionPage(feeds)
    let initial = page.listing
    #endif
    let rows = initial.rows.filter(\.isPreselected)
    try #require(rows.count == 100 && initial.problems.count == 1)
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func record() { lock.withLock { count += 1 } }
        var total: Int { lock.withLock { count } }
    }
    let writes = Counter()
    let publications = Counter()
    var observed = -1
    func observeChanges() {
        guard observed != publications.total else { return }
        observed = publications.total
        withObservationTracking { _ = lib.sources } onChange: { publications.record() }
    }
    observeChanges()
    lib.recordsWriter = { json in
        try store.saveRecordsJSON(json)
        writes.record()
    }
    let start = ContinuousClock.now
    var failures: [String] = []
    #if NK_SUBSCRIPTION_BASELINE
    for row in rows {
        do { try await lib.install(entry: row.entry, indexURL: URL(string: row.indexURL)!) }
        catch { failures.append(row.key) }
        observeChanges()
    }
    #else
    await lib.installSubscriptions(rows) { done, failure in
        if failure != nil { failures.append(rows[done - 1].key) }
        observeChanges()
    }
    #endif
    let saved = ContinuousClock.now
    #if NK_SUBSCRIPTION_BASELINE || NK_SUBSCRIPTION_REFETCH
    let final = await loader.load(feeds, installed: lib.sources)
    #else
    let refreshed = try await lib.subscriptionPage(feeds, reusing: page)
    let final = refreshed.listing
    #endif
    let end = ContinuousClock.now
    print("subscription install=\(start.duration(to: saved)) compare=\(saved.duration(to: end)) total=\(start.duration(to: end))")
    print("writes=\(writes.total) publications=\(publications.total) installed=\(lib.sources.count) failed=\(failures)")
    #expect(final.problems == initial.problems)
    #expect(final.rows.filter { $0.status == "installed" }.count == 98)
    #expect(final.rows.filter(\.allowsPreselection).map(\.key) == failures)
    #if NK_SUBSCRIPTION_BASELINE
    #expect(writes.total == 98)
    #else
    #expect(writes.total == 25)
    #endif
    #expect(publications.total == writes.total)
    #expect(failures == ["bench_31", "bench_73"])
    #expect(lib.sources.count == 98)
    let cold = try library()
    await cold.restore()
    #expect(cold.restoreFailures.isEmpty)
    #expect(cold.sources == lib.sources)
}
