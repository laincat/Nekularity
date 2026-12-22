import Foundation
import Testing
@testable import NekularityKit

@Suite("Server artwork credentials stay at the network boundary")
@MainActor
struct MediaArtworkPrivacyTests {
    private let marker = "FIXTURE_TOKEN_798"

    private func oldShelf(in root: URL) throws -> Data {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let data = Data("""
        {"history":[
        {"source":"NAS","id":"7","title":"Series","serverID":"A","kind":"video","chapterIndex":1,"time":30,"seconds":31,"duration":100,"cover":"https://fixture.invalid/Items/7/Images/Primary?maxHeight=480&api_key=\(marker)"},
        {"source":"Legacy","id":"8","title":"Old","kind":"video","chapterIndex":0,"time":29,"cover":"https://fixture.invalid/Items/8/Images/Primary?API%5FKEY=\(marker)"},
        {"source":"Stream","id":"9","title":"Normal","kind":"video","chapterIndex":0,"time":27,"cover":"https://cdn.invalid/a?size=4"},
        {"source":"Book","id":"10","title":"Comic","chapterIndex":0,"time":26,"page":3,"cover":"book.jpg"}],
        "folders":[{"name":"Books","items":[]}]}
        """.utf8)
        try data.write(to: root.appending(path: "shelf.json"))
        return data
    }

    @Test func migrationKeepsProgressAndCleansDiskOnce() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try oldShelf(in: root)
        let shelf = ShelfStore(directory: root)
        #expect(shelf.diskWriteCount == 1)
        #expect(shelf.entry(serverID: "A", id: "7")?.cover == nil)
        #expect(shelf.entry(source: "Legacy", id: "8")?.cover == nil)
        #expect(!String(decoding: try JSONEncoder().encode(shelf.history), as: UTF8.self).contains(marker))
        let disk = try Data(contentsOf: root.appending(path: "shelf.json"))
        #expect(!String(decoding: disk, as: UTF8.self).contains(marker))
        let cold = ShelfStore(directory: root)
        #expect(cold.diskWriteCount == 0)
        #expect(cold.history.count == 4)
        #expect(cold.history.first?.title == "Series")
        #expect(cold.playbackStart(serverID: "A", videoID: "7") == 31)
        #expect(cold.entry(source: "Stream", id: "9")?.cover == "https://cdn.invalid/a?size=4")
        #expect(cold.entry(source: "Book", id: "10")?.cover == "book.jpg")
        #expect(cold.entry(source: "Book", id: "10")?.page == 3)
        #expect(cold.folder(named: "Books") != nil)
    }

    @Test func migrationFailureNeverPublishesTheSecretAndCanRetry() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try oldShelf(in: root)
        let shelf = ShelfStore(directory: root, filename: "shelf.json", fileWriter: { _, _ in
            throw CocoaError(.fileWriteNoPermission)
        })
        #expect(shelf.lastError != nil)
        #expect(shelf.hasPendingWrites)
        #expect(try Data(contentsOf: root.appending(path: "shelf.json")) == original)
        #expect(!String(decoding: try JSONEncoder().encode(shelf.history), as: UTF8.self).contains(marker))
        shelf.fileWriter = nil
        shelf.flush()
        #expect(!shelf.hasPendingWrites)
        let clean = try Data(contentsOf: root.appending(path: "shelf.json"))
        #expect(!String(decoding: clean, as: UTF8.self).contains(marker))
        #expect(ShelfStore(directory: root).history == shelf.history)
    }

    @Test func writeMergeAndReopenNeverRestoreCredentialURLs() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        let url = "https://fixture.invalid/poster?api_key=" + marker
        shelf.recordVideo(provider: "NAS", videoID: "7", title: "One", cover: url, serverID: "A", seconds: 11, duration: 100)
        var other = ShelfHistory(provider: "NAS", videoID: "7", title: "Two", serverID: "B", seconds: 22, duration: 100)
        other.cover = "https://fixture.invalid/poster?token=" + marker
        #expect(shelf.merge(other))
        shelf.recordVideo(provider: "NAS", videoID: "8", title: "Safe", cover: "https://cdn.invalid/cover.jpg", serverID: "A", seconds: 33, duration: 100)
        let bytes = try Data(contentsOf: root.appending(path: "shelf.json"))
        #expect(!String(decoding: bytes, as: UTF8.self).contains(marker))
        let reopened = ShelfStore(directory: root)
        #expect(reopened.history == shelf.history)
        #expect(reopened.entry(serverID: "A", id: "8")?.cover == "https://cdn.invalid/cover.jpg")
        #expect(reopened.playbackStart(serverID: "B", videoID: "7") == 22)
    }

    @Test func opaqueServerReferencesAreRemovedBeforePublishingAndOnReload() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let unsafe = ["https://fixture.invalid/cover.jpg?signature=", "https://fixture.invalid/cover.jpg#",
                      "https://fixture.invalid/Items/7/Images/Primary?X-MediaBrowser-Token=",
                      "https://fixture.invalid/Items/7/Images/Primary?authToken=",
                      "https://fixture.invalid/session/", "data:text/plain,", "opaque:"]
        var history = unsafe.enumerated().map { index, prefix in
            ShelfHistory(provider: "NAS", videoID: String(index), title: "Title", cover: prefix + marker,
                         serverID: "A", seconds: 15, duration: 100)
        }
        let safe = "/Items/8/Images/Primary?maxHeight=480"
        history.append(ShelfHistory(provider: "NAS", videoID: "8", title: "Safe", cover: safe, serverID: "A"))
        history.append(ShelfHistory(provider: "stream", videoID: "8", title: "Normal", cover: "https://cdn.invalid/a?signature=public"))
        let file = root.appending(path: "shelf.json")
        let encoded = String(decoding: try JSONEncoder().encode(history), as: UTF8.self)
        try Data("{\"history\":\(encoded),\"folders\":[]}".utf8).write(to: file)
        let shelf = ShelfStore(directory: root)
        #expect(shelf.history.prefix(unsafe.count).allSatisfy { $0.cover == nil && $0.seconds == 15 })
        #expect(shelf.entry(serverID: "A", id: "8")?.cover == safe)
        #expect(shelf.entry(source: "stream", id: "8")?.cover == "https://cdn.invalid/a?signature=public")
        let disk = try Data(contentsOf: file)
        #expect(!String(decoding: disk, as: UTF8.self).contains(marker))
        #expect(ShelfStore(directory: root).history == shelf.history)
    }

    @Test func credentialHeadersCannotFollowCrossOriginRedirects() throws {
        let origin = try #require(URL(string: "https://fixture.invalid/poster"))
        let same = try #require(URL(string: "https://fixture.invalid/alternative"))
        #expect(InsecureIfLocalDelegate.allowsRedirect(from: origin, to: same))
        for raw in ["https://other.invalid/poster", "http://fixture.invalid/poster",
                    "https://fixture.invalid:8080/poster", "https://user@fixture.invalid/poster"] {
            let target = try #require(URL(string: raw))
            #expect(!InsecureIfLocalDelegate.allowsRedirect(from: origin, to: target))
        }
    }

    @Test func imageUsesCurrentServerCredentialsAndDiscardsStaleReplies() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = MediaServer(id: "A", kind: .jellyfin, baseURL: "https://fixture.invalid", userID: "U")
        let tokens = MemoryMediaTokenStore()
        let marker = self.marker
        try tokens.save(id: server.id, token: marker)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode([server]).write(to: root.appending(path: "media-servers.json"))
        let store = MediaServerStore(directory: root, tokens: tokens)
        let client = MediaServerClient(deviceID: "fixture") { request in
            #expect(request.url == "https://fixture.invalid/Items/7/Images/Primary?maxHeight=480")
            #expect(request.headers["X-Emby-Authorization"]?.contains(marker) == true)
            return .init(status: 200, body: Data([1, 2]))
        }
        let bytes = try await store.artwork(serverID: "A", itemID: "7", client: client)
        #expect(bytes == Data([1, 2]))
        let stale = MediaServerClient(deviceID: "fixture") { _ in
            try tokens.save(id: "A", token: "CHANGED")
            return .init(status: 200, body: Data([3]))
        }
        await #expect(throws: CancellationError.self) {
            _ = try await store.artwork(serverID: "A", itemID: "7", client: stale)
        }
        let otherStore = MediaServerStore(directory: root, tokens: MemoryMediaTokenStore())
        #expect(otherStore.artworkSession(for: "A") != store.artworkSession(for: "A"))
        let denied = MediaServerClient(deviceID: "fixture") { _ in .init(status: 401) }
        await #expect(throws: MediaServerError.self) {
            _ = try await store.artwork(serverID: "A", itemID: "7", client: denied)
        }
        #expect(store.artworkSession(for: "A") == nil)
        #expect(otherStore.artworkSession(for: "A") != nil)
        store.remove(server)
        let blocked = MediaServerClient(deviceID: "fixture") { _ in
            Issue.record("Removed server received an artwork request")
            return .init(status: 403)
        }
        await #expect(throws: MediaServerError.self) {
            _ = try await store.artwork(serverID: "A", itemID: "7", client: blocked)
        }
    }
}
