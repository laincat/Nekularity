import Foundation
import Testing
@testable import NekularityKit

/// Verifies the consumer-level media playback session isolation contract in Kit
/// (mirroring MediaServersView, MediaHubView, and RexContinueWatching without
/// touching product files; this is a Kit-layer consumer simulation, not real UI).
@MainActor
@Suite("Media playback session and shelf isolation", .timeLimit(.minutes(1)))
struct MediaPlaybackSessionIsolationTests {
    private let serverA = MediaServer(id: "srv-a", kind: .jellyfin, name: "NAS", baseURL: "https://a.invalid", userID: "u1")
    private let serverB = MediaServer(id: "srv-b", kind: .emby, name: "NAS", baseURL: "https://b.invalid", userID: "u1")

    private actor RecordingEndpoint {
        struct Call: Sendable { let url: String; let auth: String; let ticks: Int64 }
        private struct Body: Decodable { let PlaybackPositionTicks: Int64 }
        private(set) var calls: [Call] = []

        nonisolated func client() -> MediaServerClient {
            MediaServerClient(deviceID: "iso-fixture") { try await self.send($0) }
        }

        private func send(_ req: MediaServerClient.Request) async throws -> MediaServerClient.Response {
            guard req.method == "POST", let body = req.body,
                  let auth = req.headers["X-Emby-Authorization"] else {
                throw URLError(.badServerResponse)
            }
            let ticks = try JSONDecoder().decode(Body.self, from: body).PlaybackPositionTicks
            calls.append(Call(url: req.url, auth: auth, ticks: ticks))
            return .init(status: 204)
        }
    }

    private func makeStores(_ dir: URL, tokens: MemoryMediaTokenStore) throws -> (MediaServerStore, ShelfStore) {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode([serverA, serverB]).write(to: dir.appending(path: "media-servers.json"))
        try tokens.save(id: serverA.id, token: "TOK-A")
        try tokens.save(id: serverB.id, token: "TOK-B")
        let servers = MediaServerStore(directory: dir, tokens: tokens)
        let shelf = ShelfStore()
        return (servers, shelf)
    }

    /// Mirrors the exact App consumer callback in MediaServersView, MediaHubView,
    /// and RexContinueWatching:
    /// `guard servers.isCurrentPlayback(playback) else { return }` — rejected
    /// callbacks do NOT write ShelfStore and do NOT invoke `reportProgress`.
    @discardableResult
    private func consumeProgress(servers: MediaServerStore, shelf: ShelfStore,
                                 server: MediaServer, itemID: String,
                                 playback: MediaServerStore.Playback, seconds: Double) async -> MediaServerStore.ProgressResult? {
        guard servers.isCurrentPlayback(playback) else { return nil }
        shelf.recordVideo(provider: server.name, videoID: itemID,
                          title: "探测片", episode: "第 1 集",
                          serverID: server.id,
                          seconds: seconds, duration: 10.0)
        return await servers.reportProgress(playback, seconds: seconds).value
    }

    @Test(arguments: ["remove", "replace", "retire"])
    func invalidatedSessionWritesNeitherServerNorShelfWhileFreshSessionSucceeds(_ reason: String) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tokens = MemoryMediaTokenStore()
        let (servers, shelf) = try makeStores(dir, tokens: tokens)
        let endpoint = RecordingEndpoint()

        let old = try servers.openPlayback(server: serverA, itemID: "item-7", client: endpoint.client())
        #expect(await consumeProgress(servers: servers, shelf: shelf, server: serverA, itemID: "item-7", playback: old, seconds: 6.5) == .sent)
        #expect(shelf.entry(serverID: serverA.id, id: "item-7")?.seconds == 7)
        #expect(shelf.entry(serverID: serverB.id, id: "item-7") == nil)

        // Invalidate the old playback session.
        switch reason {
        case "remove": servers.remove(serverA)
        case "replace": try tokens.save(id: serverA.id, token: "TOK-A-NEW")
        default: servers.retireProgressReports()
        }

        // 1. Consumer guard rejects immediately without touching ShelfStore or calling reportProgress.
        let consumerResult = await consumeProgress(servers: servers, shelf: shelf, server: serverA, itemID: "item-7", playback: old, seconds: 9.0)
        #expect(consumerResult == nil)
        #expect(!servers.isCurrentPlayback(old))
        #expect(shelf.entry(serverID: serverA.id, id: "item-7")?.seconds == 7)
        #expect(shelf.entry(serverID: serverB.id, id: "item-7") == nil)
        // 2. Direct MediaServerStore.reportProgress on the invalidated handle independently returns .discarded.
        #expect(await servers.reportProgress(old, seconds: 9.0).value == .discarded)
        #expect(await endpoint.calls.count == 1)

        // Positive control: a fresh session writes cleanly to the exact target server and ShelfStore.
        if reason == "replace" {
            let freshA = try servers.openPlayback(server: serverA, itemID: "item-7", client: endpoint.client())
            #expect(await consumeProgress(servers: servers, shelf: shelf, server: serverA, itemID: "item-7", playback: freshA, seconds: 1.0) == .sent)
            #expect(shelf.entry(serverID: serverA.id, id: "item-7")?.seconds == 1)
            #expect(shelf.entry(serverID: serverB.id, id: "item-7") == nil)
            let calls = await endpoint.calls
            try #require(calls.count == 2)
            #expect(calls[0].url == "https://a.invalid/Users/u1/Items/item-7/UserData")
            #expect(calls[0].auth.contains("Token=\"TOK-A\""))
            #expect(calls[0].ticks == 65_000_000)
            #expect(calls[1].url == "https://a.invalid/Users/u1/Items/item-7/UserData")
            #expect(calls[1].auth.contains("Token=\"TOK-A-NEW\""))
            #expect(calls[1].ticks == 10_000_000)
        } else if reason == "remove" {
            let freshB = try servers.openPlayback(server: serverB, itemID: "item-7", client: endpoint.client())
            #expect(await consumeProgress(servers: servers, shelf: shelf, server: serverB, itemID: "item-7", playback: freshB, seconds: 2.0) == .sent)
            #expect(shelf.entry(serverID: serverA.id, id: "item-7")?.seconds == 7)
            #expect(shelf.entry(serverID: serverB.id, id: "item-7")?.seconds == 2)
            let calls = await endpoint.calls
            try #require(calls.count == 2)
            #expect(calls[0].url == "https://a.invalid/Users/u1/Items/item-7/UserData")
            #expect(calls[0].auth.contains("Token=\"TOK-A\""))
            #expect(calls[0].ticks == 65_000_000)
            #expect(calls[1].url == "https://b.invalid/Users/u1/Items/item-7/UserData")
            #expect(calls[1].auth.contains("Token=\"TOK-B\""))
            #expect(calls[1].ticks == 20_000_000)
        } else {
            await servers.finishProgressReports()
            let freshStore = MediaServerStore(directory: dir, tokens: tokens)
            let freshA = try freshStore.openPlayback(server: serverA, itemID: "item-7", client: endpoint.client())
            #expect(await consumeProgress(servers: freshStore, shelf: shelf, server: serverA, itemID: "item-7", playback: freshA, seconds: 0.0) == .sent)
            #expect(shelf.entry(serverID: serverA.id, id: "item-7")?.seconds == 0)
            #expect(shelf.entry(serverID: serverB.id, id: "item-7") == nil)
            let calls = await endpoint.calls
            try #require(calls.count == 2)
            #expect(calls[0].url == "https://a.invalid/Users/u1/Items/item-7/UserData")
            #expect(calls[0].auth.contains("Token=\"TOK-A\""))
            #expect(calls[0].ticks == 65_000_000)
            #expect(calls[1].url == "https://a.invalid/Users/u1/Items/item-7/UserData")
            #expect(calls[1].auth.contains("Token=\"TOK-A\""))
            #expect(calls[1].ticks == 0)
        }
    }
}
