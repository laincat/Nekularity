import Foundation
import Testing
@testable import NekularityKit

@Suite("Media connection checks respect the current session")
@MainActor
struct MediaSessionTests {
    private let server = MediaServer(id: "A", kind: .emby, name: "NAS", baseURL: "https://fixture.invalid", userID: "user")

    private func open(_ root: URL, tokens: MemoryMediaTokenStore) throws -> MediaServerStore {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode([server]).write(to: root.appending(path: "media-servers.json"))
        try tokens.save(id: server.id, token: "VIRTUAL")
        return MediaServerStore(directory: root, tokens: tokens)
    }

    /// The mock deliberately finishes after the supplied interleaving. No clock or network.
    private func delayed(_ status: Int, during: @escaping @MainActor @Sendable () async -> Void) -> MediaServerClient {
        MediaServerClient(deviceID: "test") { _ in
            await during()
            return .init(status: status, body: Data(#"{"Items":[]}"#.utf8))
        }
    }

    @Test func lateSuccessAndFailureCannotRestoreRemovedServer() async throws {
        for status in [200, 500] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = try open(root, tokens: MemoryMediaTokenStore())
            let server = self.server
            await store.test(client: delayed(status) { store.remove(server) }, server: server)
            #expect(store.status[server.id] == nil)
            #expect(store.servers.isEmpty)
        }
    }

    @Test func sameTokenAfterDenialRequiresANewCheck() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root, tokens: MemoryMediaTokenStore())
        let server = self.server
        let original = try #require(store.artworkSession(for: server.id))
        let denied = MediaServerClient(deviceID: "test") { _ in .init(status: 403) }
        await store.test(client: delayed(200) {
            _ = try? await store.artwork(serverID: "A", itemID: "7", client: denied)
        }, server: server)
        #expect(store.artworkSession(for: server.id) == nil)
        #expect(store.status[server.id] == nil)
        let fresh = delayed(200) {}
        await store.test(client: delayed(500) { await store.test(client: fresh, server: server) }, server: server)
        let current = try #require(store.artworkSession(for: server.id))
        #expect(current != original)
        #expect(store.status[server.id] == "已连接 · 0 个媒体库")
    }

    @Test func newestProbeWinsAndOnlyTheLabelMayChange() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tokens = MemoryMediaTokenStore()
        let store = try open(root, tokens: tokens)
        let server = self.server
        let newer = delayed(500) {}
        await store.test(client: delayed(200) {
            store.rename(server, to: "Renamed")
            await store.test(client: newer, server: server)
        }, server: server)
        let failure = try #require(store.status[server.id])
        #expect(failure.contains("500"))
        await store.test(client: delayed(200) { try? tokens.save(id: server.id, token: "CHANGED") }, server: server)
        #expect(store.status[server.id] == failure)
        var wrong = server
        wrong.baseURL = "https://different.invalid"
        await store.test(client: delayed(200) { Issue.record("A stale address was contacted") }, server: wrong)
        #expect(store.status[server.id] == failure)
    }
}
