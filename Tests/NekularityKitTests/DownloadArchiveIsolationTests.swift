import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Offline pages retain their comic identity")
struct DownloadArchiveIsolationTests {
    private let page = "https://fixture.invalid/shared-page.jpg"

    private func fixture(_ comic: String) -> Data {
        ImageIntegrityTests().png(width: comic == "comic-a" ? 8 : 11)
    }

    private func archive() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "download-isolation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var chapters: [DownloadStore.Chapter] = []
        for comic in ["comic-a", "comic-b"] {
            var chapter = DownloadStore.Chapter(sourceKey: "probe", comicID: comic,
                comicTitle: comic, chapterID: "chapter-1", chapterTitle: "Chapter 1",
                pages: [page], files: [])
            let relative = "\(chapter.folder)/0.img"
            let folder = root.appending(path: chapter.folder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try fixture(comic).write(to: root.appending(path: relative))
            chapter.files = [relative]
            chapters.append(chapter)
        }
        try JSONEncoder().encode(chapters).write(to: root.appending(path: "manifest.json"))
        return root
    }

    private func key(_ comic: String, source: String = "probe", chapter: String = "chapter-1") -> ImageLoader.Key {
        .init(source: source, url: page, comicID: comic, chapterID: chapter, isThumbnail: false)
    }

    @Test func sharedAddressDoesNotCrossComicOrSourceBoundaries() throws {
        let root = try archive()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        #expect(store.bytes(for: key("comic-a")) == fixture("comic-a"))
        #expect(store.bytes(for: key("comic-b")) == fixture("comic-b"))
        #expect(store.bytes(for: key("missing")) == nil)
        #expect(store.bytes(for: key("comic-a", source: "another-source")) == nil)
        #expect(store.bytes(for: key("comic-a", chapter: "another-chapter")) == nil)
        #expect(store.bytes(for: .init(source: "probe", url: page, chapterID: "chapter-1", isThumbnail: false)) == nil)
        #expect(store.bytes(for: .init(source: "probe", url: page, comicID: "comic-a", chapterID: "chapter-1", isThumbnail: true)) == nil)
    }

    @Test func legacyCorruptionCannotHideBehindIdenticalModificationDate() throws {
        let root = try archive()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        let chapter = try #require(store.chapters[DownloadStore.identifier(sourceKey: "probe", comicID: "comic-a", chapterID: "chapter-1")])
        let file = root.appending(path: chapter.files[0])
        let stamp = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(store.isComplete(chapter))
        try Data(repeating: 0, count: fixture("comic-a").count).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: try #require(stamp)], ofItemAtPath: file.path)
        #expect(!store.isComplete(chapter))
        #expect(!DownloadStore(root: root).isComplete(chapter))
    }

    @Test func deletingOneComicDoesNotRemoveTheOtherIndexEntry() throws {
        let root = try archive()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        store.remove(sourceKey: "probe", comicID: "comic-a", chapterID: "chapter-1")
        #expect(store.bytes(for: key("comic-a")) == nil)
        #expect(store.bytes(for: key("comic-b")) == fixture("comic-b"))
        #expect(!store.isDownloaded(sourceKey: "probe", comicID: "comic-a", chapterID: "chapter-1"))
        #expect(store.isDownloaded(sourceKey: "probe", comicID: "comic-b", chapterID: "chapter-1"))

        let reopened = DownloadStore(root: root)
        #expect(reopened.bytes(for: key("comic-a")) == nil)
        #expect(reopened.bytes(for: key("comic-b")) == fixture("comic-b"))
        #expect(reopened.chapters.count == 1)
    }
}
