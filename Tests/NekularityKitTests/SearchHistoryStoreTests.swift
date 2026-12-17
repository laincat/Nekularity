import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite struct SearchHistoryStoreTests {
    func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "searches-\(UUID().uuidString)")
    }

    @Test func newestFirstAndCaseInsensitiveRepeats() {
        let store = SearchHistoryStore(directory: directory())
        for query in ["海贼王", "one piece", "  海贼王  "] {
            store.add(query)
        }
        #expect(store.queries == ["海贼王", "one piece"])

        store.add("ONE PIECE")
        #expect(store.queries == ["ONE PIECE", "海贼王"])
    }

    @Test func blankQueriesAreIgnored() {
        let store = SearchHistoryStore(directory: directory())
        store.add("   ")
        store.add("")
        #expect(store.queries.isEmpty)
    }

    @Test func linkSubmissionsDoNotPersistTheirQueryParameters() throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SearchHistoryStore(directory: dir)
        store.add("  keyword  ")
        for link in ["https://nk-owned.example/comic/owned?token=a.b", "nk-foreign.example/comic/1?token=c.d"] {
            #expect(SearchKeyword(link) == nil)
            store.add(link)
        }
        #expect(SearchHistoryStore(directory: dir).queries == ["keyword"])
        let contents = try String(contentsOf: dir.appending(path: "searches.json"), encoding: .utf8)
        #expect(!contents.contains("token"))
    }

    @Test func legacyAndImportedLinksAreFilteredWithoutChangingKeywordsOrder() throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "searches.json")
        let old = #"{"queries":["Dr.STONE","nk-owned.example./comic/owned?tag=nk-privacy-synthetic","海贼王","[::1]:18731/p?tag=nk-privacy-synthetic","dr.stone","localhost:18731/p"]}"#
        try Data(old.utf8).write(to: file)
        let store = SearchHistoryStore(directory: dir)
        #expect(store.queries == ["Dr.STONE", "海贼王"])
        // Loading filters for use/export but does not clobber the original file.
        #expect(try String(contentsOf: file, encoding: .utf8) == old)
        #expect(store.merge(["https://nk-owned.example/x?tag=a.b", "新词", "dr.stone", "one piece", "localhost:1/p"]) == 2)
        #expect(store.queries == ["Dr.STONE", "海贼王", "新词", "one piece"])
        let restarted = SearchHistoryStore(directory: dir)
        #expect(restarted.queries == store.queries)
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("privacy"))
    }

    @Test func mergeKeepsCapacityAndSkipsInvalidEntries() {
        let store = SearchHistoryStore(directory: directory())
        store.add("local")
        let imported = (0..<(SearchHistoryStore.limit + 8)).map { "word-\($0)" }
            + ["https://private.example/a?token=secret", "[::1]:18731/p?token=secret"]
        #expect(store.merge(imported) == SearchHistoryStore.limit - 1)
        #expect(store.queries.count == SearchHistoryStore.limit)
        #expect(store.queries.first == "local")
        #expect(store.queries[1] == "word-0")
        #expect(store.queries.last == "word-\(SearchHistoryStore.limit - 2)")
    }

    @Test func listIsCapped() {
        let store = SearchHistoryStore(directory: directory())
        for i in 0..<(SearchHistoryStore.limit + 5) {
            store.add("q\(i)")
        }
        #expect(store.queries.count == SearchHistoryStore.limit)
        #expect(store.queries.first == "q\(SearchHistoryStore.limit + 4)")
    }

    @Test func mergeKeepsLocalQueriesFirst() {
        let store = SearchHistoryStore(directory: directory())
        store.add("本地")
        let added = store.merge(["旧的", "更旧的", "本地"])
        #expect(added == 2)
        #expect(store.queries == ["本地", "旧的", "更旧的"])
    }

    @Test func removeClearAndReload() {
        let dir = directory()
        let store = SearchHistoryStore(directory: dir)
        store.add("a")
        store.add("b")
        store.remove("A")
        #expect(store.queries == ["b"])

        let again = SearchHistoryStore(directory: dir)
        #expect(again.queries == ["b"])
        again.clear()
        #expect(SearchHistoryStore(directory: dir).queries.isEmpty)
    }

    @Test func brokenFileIsReported() throws {
        let dir = directory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: dir.appending(path: "searches.json"))
        let store = SearchHistoryStore(directory: dir)
        #expect(store.queries.isEmpty)
        #expect(store.lastError != nil)
    }
}
