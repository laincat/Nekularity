import Foundation
import Testing
@testable import NekularityKit

@Suite("Media server history isolation")
@MainActor
struct ShelfServerHistoryTests {
    @Test func sameNameAndItemSurviveRenameDeletionAndReopening() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = ShelfStore(directory: root)
        shelf.recordVideo(provider: "NAS", videoID: "7", title: "One", serverID: "A", seconds: 30, duration: 100)
        let original = try #require(shelf.history.first)
        shelf.recordVideo(provider: "NAS", videoID: "7", title: "Two", serverID: "B", seconds: 60, duration: 100)
        #expect(shelf.history.count == 2)
        #expect(Set(shelf.history.map(\.key)).count == 2)
        #expect(shelf.entry(source: "NAS", id: "7") == nil)
        #expect(shelf.playbackStart(provider: "NAS", videoID: "7") == nil)
        #expect(!shelf.updateProgress(source: "NAS", id: "7", page: 9))
        shelf.forgetHistory(source: "NAS", id: "7")
        let reopened = ShelfStore(directory: root)
        #expect(reopened.entry(serverID: "A", id: "7") == original)
        #expect(reopened.playbackStart(serverID: "A", videoID: "7") == 30)
        #expect(reopened.playbackStart(serverID: "B", videoID: "7") == 60)
        #expect(reopened.playbackStart(serverID: "C", videoID: "7") == nil)
        reopened.recordVideo(provider: "Renamed", videoID: "7", title: "One", serverID: "A", seconds: 42, duration: 100)
        let renamed = ShelfStore(directory: root)
        #expect(renamed.history.map(\.source) == ["Renamed", "NAS"])
        #expect(renamed.history.first?.key == original.key)
        #expect(renamed.playbackStart(serverID: "A", videoID: "7") == 42)
        renamed.forgetHistory(serverID: "B", id: "7")
        let remaining = ShelfStore(directory: root)
        #expect(remaining.entry(serverID: "B", id: "7") == nil)
        #expect(remaining.history.count == 1)
        #expect(remaining.entry(serverID: "A", id: "7")?.seconds == 42)
    }

    @Test func legacyRowsAreNeverAssignedByName() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "shelf.json")
        let bytes = Data(#"""
        {"history":[
          {"source":"NAS","id":"7","title":"Old","chapterIndex":0,"time":30,"kind":"video","seconds":11,"duration":100},
          {"source":"Earlier","id":"7","title":"One","chapterIndex":0,"time":10,"kind":"video","serverID":"A","seconds":13,"duration":100},
          {"source":"NAS","id":"7","title":"One","chapterIndex":0,"time":20,"kind":"video","serverID":"A","seconds":21,"duration":100},
          {"source":"NAS","id":"8","title":"Book","chapterIndex":0,"time":5,"page":3}
        ],"folders":[]}
        """#.utf8)
        try bytes.write(to: url)
        let shelf = ShelfStore(directory: root)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(shelf.history.count == 3)
        #expect(shelf.entry(source: "NAS", id: "7")?.key == "NAS/7")
        #expect(shelf.playbackStart(provider: "NAS", videoID: "7") == 11)
        #expect(shelf.playbackStart(serverID: "A", videoID: "7") == 21)
        #expect(shelf.entry(serverID: "B", id: "7") == nil)
        shelf.recordVideo(provider: "NAS", videoID: "7", title: "Two", serverID: "B", seconds: 39, duration: 100)
        shelf.forgetHistory(serverID: "A", id: "7")
        let cold = ShelfStore(directory: root)
        #expect(cold.history.count == 3)
        #expect(cold.entry(source: "NAS", id: "7")?.serverID == nil)
        #expect(cold.entry(source: "NAS", id: "7")?.seconds == 11)
        #expect(cold.entry(source: "NAS", id: "8")?.page == 3)
        #expect(cold.playbackStart(serverID: "B", videoID: "7") == 39)
        #expect(cold.entry(serverID: "A", id: "7") == nil)
    }

    @Test func mergesAndTrimmingKeepComicPagesAndOtherOrigins() {
        let shelf = ShelfStore()
        let book = ShelfComic(source: "NAS", id: "7", title: "Comic")
        let a = ShelfHistory(provider: "NAS", videoID: "7", title: "One", serverID: "A", seconds: 30, duration: 100, time: 20)
        shelf.record(a)
        shelf.record(ShelfHistory(comic: book, chapterID: "c", page: 2, time: 50))
        var other = a
        other.serverID = "B"
        other.time = 10
        #expect(shelf.merge(other))
        var renamed = a
        renamed.source = "Renamed"
        renamed.time = 19
        #expect(!shelf.merge(renamed))
        #expect(shelf.updateProgress(source: "NAS", id: "7", page: 4))
        #expect(shelf.entry(serverID: "B", id: "7") == other)
        for index in 0..<(ShelfStore.historyLimit - 2) {
            shelf.recordVideo(provider: "v", videoID: String(index), title: "Other", seconds: 10, duration: 100)
        }
        #expect(shelf.entry(serverID: "A", id: "7") == nil)
        #expect(shelf.chapterPage(source: "NAS", comicID: "7", chapterID: "c") == 4)
        shelf.forgetHistory(serverID: "B", id: "7")
        #expect(shelf.chapterPage(source: "NAS", comicID: "7", chapterID: "c") == 4)
        #expect(shelf.entry(source: "NAS", id: "7")?.page == 4)
        shelf.forgetHistory(source: "NAS", id: "7")
        #expect(shelf.chapterPage(source: "NAS", comicID: "7", chapterID: "c") == nil)
    }

    @Test func providerEpisodesAndServerIDsHaveSeparateKeys() {
        let shelf = ShelfStore()
        shelf.recordVideo(provider: "NAS", videoID: "7", title: "Stream", lineID: "L", episodeID: "E", seconds: 15, duration: 100)
        shelf.recordVideo(provider: "NAS", videoID: "7", title: "One", serverID: "A/B", seconds: 70, duration: 100)
        shelf.recordVideo(provider: "NAS", videoID: "B/7", title: "Two", serverID: "A", seconds: 99, duration: 100)
        #expect(Set(shelf.history.map(\.key)).count == 3)
        #expect(shelf.playbackStart(provider: "NAS", videoID: "7", lineID: "L", episodeID: "E") == 15)
        #expect(shelf.playbackStart(serverID: "A/B", videoID: "7") == 70)
        #expect(shelf.playbackStart(serverID: "A", videoID: "B/7") == nil)
        shelf.forgetHistory(source: "NAS", id: "7")
        #expect(shelf.history.count == 2)
        #expect(shelf.entry(serverID: "A", id: "B/7")?.seconds == 99)
    }
}
