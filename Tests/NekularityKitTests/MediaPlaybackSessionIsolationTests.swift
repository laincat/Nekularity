import Foundation
import Testing
@testable import NekularityKit

/// Verifies the consumer-level media playback session isolation contract
/// combining MediaServerStore (`isCurrentPlayback` / ordered `reportProgress`)
/// with ShelfStore history recording (mirroring MediaServersView, MediaHubView,
/// and RexContinueWatching without touching product files).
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
        let shelf = ShelfStore(file: dir.appending(path: "shelf.json"))
        return (servers, shelf)
    }

    /// Mirrors the App consumer callback: gate shelf write on `isCurrentPlayback`
    /// and forward progress through `reportProgress`.
    private func consumeProgress(servers: MediaServerStore, shelf: ShelfStore,
                                 playback: MediaServerStore.Playback, seconds: Double) async -> MediaServerStore.ProgressResult {
        let report = await servers.reportProgress(playback, seconds: seconds).value
        if servers.isCurrentPlayback(playback) {
            shelf.record(source: playback.server.id, id: playback.itemID,
                         title: "探测片", chapter: "第 1 集",
                         page: Int(seconds.rounded(.down)), total: 10,
                         cover: "", media: .video,
                         episode: playback.itemID, serverID: playback.server.id)
        }
        return report
    }

    @Test(arguments: ["remove", "replace", "retire"])
    func invalidatedSessionWritesNeitherServerNorShelfWhileFreshSessionSucceeds(_ reason: String) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tokens = MemoryMediaTokenStore()
        let (servers, shelf) = try makeStores(dir, tokens: tokens)
        let endpoint = RecordingEndpoint()

        let old = try servers.openPlayback(server: serverA, itemID: "item-7", client: endpoint.client())
        #expect(await consumeProgress(servers: servers, shelf: shelf, playback: old, seconds: 6.5) == .sent)
        #expect(shelf.history.first(where: { $0.serverID == serverA.id && $0.id == "item-7" })?.page == 6)

        // Invalidate the old playback session.
        switch reason {
        case "remove": servers.remove(serverA)
        case "replace": try tokens.save(id: serverA.id, token: "TOK-A-NEW")
        default: servers.retireProgressReports()
        }

        // Late callback from invalidated session must NOT hit server OR overwrite ShelfStore.
        let late = await consumeProgress(servers: servers, shelf: shelf, playback: old, seconds: 9.0)
        #expect(late == .discarded)
        #expect(!servers.isCurrentPlayback(old))
        #expect(shelf.history.first(where: { $0.serverID == serverA.id && $0.id == "item-7" })?.page == 6)

        // Positive control: a fresh session (same server after token replace, or sibling server B)
        // writes cleanly to the right server and ShelfStore.
        if reason == "replace" {
            let freshA = try servers.openPlayback(server: serverA, itemID: "item-7", client: endpoint.client())
            #expect(await consumeProgress(servers: servers, shelf: shelf, playback: freshA, seconds: 1.0) == .sent)
            #expect(shelf.history.first(where: { $0.serverID == serverA.id && $0.id == "item-7" })?.page == 1)
            let calls = await endpoint.calls
            #expect(calls.count == 2)
            #expect(calls.last?.auth.contains("TOK-A-NEW") == true)
            #expect(calls.last?.ticks == 10_000_000)
        } else if reason == "remove" {
            let freshB = try servers.openPlayback(server: serverB, itemID: "item-7", client: endpoint.client())
            #expect(await consumeProgress(servers: servers, shelf: shelf, playback: freshB, seconds: 2.0) == .sent)
            #expect(shelf.history.first(where: { $0.serverID == serverB.id && $0.id == "item-7" })?.page == 2)
            let calls = await endpoint.calls
            #expect(calls.count == 2)
            #expect(calls.last?.url.hasPrefix("https://b.invalid/") == true)
            #expect(calls.last?.auth.contains("TOK-B") == true)
        } else {
            await servers.finishProgressReports()
            let freshStore = MediaServerStore(directory: dir, tokens: tokens)
            let freshA = try freshStore.openPlayback(server: serverA, itemID: "item-7", client: endpoint.client())
            #expect(await consumeProgress(servers: freshStore, shelf: shelf, playback: freshA, seconds: 0.0) == .sent)
            #expect(shelf.history.first(where: { $0.serverID == serverA.id && $0.id == "item-7" })?.page == 0)
            let calls = await endpoint.calls
            #expect(calls.count == 2)
            #expect(calls.last?.ticks == 0)
        }
    }
}
