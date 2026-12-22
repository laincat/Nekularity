import Foundation
import Testing
@testable import NekularityKit

/// Accepts real MediaServerClient requests but holds the first reply. The
/// remote write deliberately ignores cancellation once it has been received.
private actor ProgressEndpoint {
    struct Write: Sendable {
        let url: String
        let authorization: String
        let ticks: Int64
    }
    private struct Position: Decodable { let PlaybackPositionTicks: Int64 }
    private let entered = AsyncStream<Void>.makeStream()
    private var held: CheckedContinuation<Void, Never>?
    private let firstStatus: Int
    private(set) var received: [Write] = []
    private(set) var completed: [Int64] = []

    init(firstStatus: Int = 204) { self.firstStatus = firstStatus }

    nonisolated func client() -> MediaServerClient {
        MediaServerClient(deviceID: "fixture") { try await self.send($0) }
    }

    private func send(_ request: MediaServerClient.Request) async throws -> MediaServerClient.Response {
        guard request.method == "POST", let data = request.body,
              let auth = request.headers["X-Emby-Authorization"] else { throw URLError(.badServerResponse) }
        let ticks = try JSONDecoder().decode(Position.self, from: data).PlaybackPositionTicks
        received.append(Write(url: request.url, authorization: auth, ticks: ticks))
        let first = received.count == 1
        if first {
            await withCheckedContinuation { (reply: CheckedContinuation<Void, Never>) in
                held = reply
                entered.continuation.finish()
            }
        }
        let status = first ? firstStatus : 204
        if status == 204 { completed.append(ticks) }
        return .init(status: status)
    }

    func waitForFirst() async { for await _ in entered.stream { break } }
    func release() { held?.resume(); held = nil }
}

@MainActor
@Suite("Ordered server playback reports", .timeLimit(.minutes(1)))
struct MediaProgressReportTests {
    private let a = MediaServer(id: "A", kind: .jellyfin, name: "NAS", baseURL: "https://a.invalid", userID: "user")
    private let b = MediaServer(id: "B", kind: .emby, name: "NAS", baseURL: "https://b.invalid", userID: "user")

    private func open(_ dir: URL, tokens: MemoryMediaTokenStore) throws -> MediaServerStore {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode([a, b]).write(to: dir.appending(path: "media-servers.json"))
        try tokens.save(id: a.id, token: "VIRTUAL-A")
        try tokens.save(id: b.id, token: "VIRTUAL-B")
        return MediaServerStore(directory: dir, tokens: tokens)
    }

    /// Control for the previous call sites: a separate task per event can
    /// finish last with the older value and read a different login at close.
    @Test func independentClientCallsCanReverseAndRebind() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tokens = MemoryMediaTokenStore(), endpoint = ProgressEndpoint()
        let store = try open(dir, tokens: tokens)
        let server = a, client = endpoint.client()
        let original = try #require(store.token(for: server))
        let first = Task { try await client.reportProgress(server: server, token: original, itemID: "7", seconds: 10) }
        await endpoint.waitForFirst()
        try tokens.save(id: server.id, token: "REPLACED")
        let reread = try #require(store.token(for: server))
        try await client.reportProgress(server: server, token: reread, itemID: "7", seconds: 20)
        await endpoint.release()
        try await first.value
        let writes = await endpoint.received
        #expect(writes.last?.authorization.contains("REPLACED") == true)
        #expect(await endpoint.completed == [200_000_000, 100_000_000])
    }

    @Test(arguments: [204, 500])
    func callbacksPreserveOrderIncludingRewindAndReplayAfterFailure(_ status: Int) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try open(dir, tokens: MemoryMediaTokenStore())
        let endpoint = ProgressEndpoint(firstStatus: status)
        let playback = try store.openPlayback(server: a, itemID: "7", client: endpoint.client())
        #expect(playback.play.requestHeaders["X-Emby-Authorization"]?.contains("VIRTUAL-A") == true)
        let first = store.reportProgress(playback, seconds: 10)
        await endpoint.waitForFirst()
        let forward = store.reportProgress(playback, seconds: 25)
        let rewind = store.reportProgress(playback, seconds: 3.5)
        let replay = store.reportProgress(playback, seconds: 0)
        // A different item and a different server with the same display name
        // must both complete while item 7 on A is still blocked.
        let otherItem = try store.openPlayback(server: a, itemID: "8", client: endpoint.client())
        let otherServer = try store.openPlayback(server: b, itemID: "7", client: endpoint.client())
        #expect(await store.reportProgress(otherItem, seconds: 9).value == .sent)
        #expect(await store.reportProgress(otherServer, seconds: 8).value == .sent)
        let early = await endpoint.received
        #expect(early.map(\.url) == ["https://a.invalid/Users/user/Items/7/UserData",
                                    "https://a.invalid/Users/user/Items/8/UserData",
                                    "https://b.invalid/Users/user/Items/7/UserData"])
        #expect(early.last?.authorization.contains("VIRTUAL-B") == true)
        store.rename(a, to: "Changed")
        await endpoint.release()
        let result = await first.value
        #expect(result == (status == 204 ? .sent : .failed))
        #expect(await forward.value == .sent)
        #expect(await rewind.value == .sent)
        #expect(await replay.value == .sent)
        let writes = await endpoint.received.filter { $0.url == "https://a.invalid/Users/user/Items/7/UserData" }
        #expect(writes.map(\.ticks) == [100_000_000, 250_000_000, 35_000_000, 0])
        #expect(writes.allSatisfy { $0.authorization.contains("VIRTUAL-A") })
        #expect(store.status.isEmpty && store.failure == nil)
    }

    @Test func reopenRejectsOldCallbacksAndWaitsForTheAlreadySentWrite() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try open(dir, tokens: MemoryMediaTokenStore())
        let endpoint = ProgressEndpoint(), client = endpoint.client()
        let old = try store.openPlayback(server: a, itemID: "7", client: client)
        let first = store.reportProgress(old, seconds: 40)
        await endpoint.waitForFirst()
        let queued = store.reportProgress(old, seconds: 45)
        let fresh = try store.openPlayback(server: a, itemID: "7", client: client)
        let replay = store.reportProgress(fresh, seconds: 0)
        #expect(await store.reportProgress(old, seconds: 48).value == .discarded)
        #expect(await endpoint.received.count == 1)
        await endpoint.release()
        #expect(await first.value == .discarded)
        #expect(await queued.value == .discarded)
        #expect(await replay.value == .sent)
        #expect(await endpoint.completed == [400_000_000, 0])
    }

    @Test(arguments: ["user", "another"])
    func signingInAgainDoesNotReviveThePlayerOrBlockADifferentAccount(_ userID: String) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try open(dir, tokens: MemoryMediaTokenStore())
        let endpoint = ProgressEndpoint()
        let old = try store.openPlayback(server: a, itemID: "7", client: endpoint.client())
        let first = store.reportProgress(old, seconds: 9)
        await endpoint.waitForFirst()
        store.remove(a)
        let login = MediaServerClient(deviceID: "fixture") { request in
            if request.url.hasSuffix("/Users/AuthenticateByName") {
                let response = #"{"AccessToken":"VIRTUAL-A","User":{"Id":"\#(userID)"}}"#
                return .init(status: 200, body: Data(response.utf8))
            }
            return .init(status: 200, body: Data(#"{"Items":[]}"#.utf8))
        }
        let added = try await store.add(client: login, server: a, username: "fixture", password: "dummy")
        let fresh = try store.openPlayback(server: added, itemID: "7", client: endpoint.client())
        #expect(!store.isCurrentPlayback(old) && store.isCurrentPlayback(fresh))
        #expect(await store.reportProgress(old, seconds: 99).value == .discarded)
        let next = store.reportProgress(fresh, seconds: 2)
        if userID != a.userID {
            #expect(await next.value == .sent)
            #expect(await endpoint.completed == [20_000_000])
        }
        await endpoint.release()
        #expect(await first.value == .discarded)
        #expect(await next.value == .sent)
        let expected: [Int64] = userID == a.userID ? [90_000_000, 20_000_000] : [20_000_000, 90_000_000]
        #expect(await endpoint.completed == expected)
        let writes = await endpoint.received
        #expect(writes.last?.url == "https://a.invalid/Users/\(userID)/Items/7/UserData")
    }

    @Test func invalidOpeningAndUnrepresentablePositionsCannotDisplaceOrSend() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try open(dir, tokens: MemoryMediaTokenStore())
        let endpoint = ProgressEndpoint()
        let playback = try store.openPlayback(server: a, itemID: "7", client: endpoint.client())
        var address = a, user = a, kind = a
        address.baseURL = b.baseURL
        user.userID = "unrelated"
        kind.kind = .emby
        for wrong in [address, user, kind] {
            #expect(throws: MediaServerError.self) { try store.openPlayback(server: wrong, itemID: "7", client: endpoint.client()) }
        }
        for seconds in [-1.0, Double.nan, Double.infinity, Double.greatestFiniteMagnitude] {
            #expect(await store.reportProgress(playback, seconds: seconds).value == .failed)
        }
        #expect(await endpoint.received.isEmpty)
        #expect(store.isCurrentPlayback(playback))
    }

    @Test func changingLoginBeforeTheWorkerStartsCannotSendEvenTheFirstRequest() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tokens = MemoryMediaTokenStore()
        let store = try open(dir, tokens: tokens)
        let client = MediaServerClient(deviceID: "fixture") { _ in
            Issue.record("A stale queued request reached the transport")
            return .init(status: 204)
        }
        let opened = try store.openPlayback(server: a, itemID: "7", client: client)
        let pending = store.reportProgress(opened, seconds: 5)
        try tokens.save(id: a.id, token: "VIRTUAL-NEW")
        #expect(await pending.value == .discarded)
        let new = try store.openPlayback(server: a, itemID: "7", client: client)
        #expect(new.play.requestHeaders["X-Emby-Authorization"]?.contains("VIRTUAL-NEW") == true)
        #expect(await store.reportProgress(opened, seconds: 6).value == .discarded)
    }

    @Test(arguments: ["remove", "replace", "retire"])
    func obsoleteCredentialsAndForeignOpeningsNeverSubmit(_ action: String) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tokens = MemoryMediaTokenStore(), endpoint = ProgressEndpoint()
        let store = try open(dir, tokens: tokens)
        let other = MediaServerStore(directory: dir, tokens: tokens)
        let playback = try store.openPlayback(server: a, itemID: "7", client: endpoint.client())
        #expect(await other.reportProgress(playback, seconds: 1).value == .discarded)
        let first = store.reportProgress(playback, seconds: 10)
        await endpoint.waitForFirst()
        let pending = store.reportProgress(playback, seconds: 11)
        switch action {
        case "remove": store.remove(a)
        case "replace": try tokens.save(id: a.id, token: "REPLACED")
        default: store.retireProgressReports()
        }
        #expect(!store.isCurrentPlayback(playback))
        #expect(await store.reportProgress(playback, seconds: 12).value == .discarded)
        await endpoint.release()
        #expect(await first.value == .discarded)
        #expect(await pending.value == .discarded)
        #expect(await endpoint.received.count == 1)
        if action == "replace" {
            try tokens.save(id: a.id, token: "VIRTUAL-A")
            #expect(await store.reportProgress(playback, seconds: 13).value == .discarded)
        }
        if action == "retire" {
            await store.finishProgressReports()
            #expect(throws: CancellationError.self) { try store.openPlayback(server: a, itemID: "7", client: endpoint.client()) }
            let fresh = try other.openPlayback(server: a, itemID: "7", client: endpoint.client())
            #expect(await other.reportProgress(fresh, seconds: 0).value == .sent)
            #expect(await endpoint.completed == [100_000_000, 0])
        }
    }
}
