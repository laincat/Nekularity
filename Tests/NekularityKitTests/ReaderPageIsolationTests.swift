import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Reader page identity and archive replacement", .timeLimit(.minutes(1)))
struct ReaderPageIsolationTests {
    private func key(_ chapter: String, url: String = "https://reader.test/shared") -> ImageLoader.Key {
        .init(source: "reader", url: url, comicID: "comic", chapterID: chapter, isThumbnail: false)
    }

    @Test func reusedPageRejectsEarlierChapterAttemptAndClosedReader() throws {
        let a = ReaderPageState.Request(key: key("a"), maxWidth: 64, attempt: 0)
        let b = ReaderPageState.Request(key: key("b"), maxWidth: 64, attempt: 0)
        let retry = ReaderPageState.Request(key: key("b"), maxWidth: 64, attempt: 1)
        let wide = ReaderPageState.Request(key: key("b"), maxWidth: 128, attempt: 1)
        let bytes = ImageIntegrityTests().png(width: 11)
        let image = CGImageBox(try #require(ImageLoader.decode(bytes, limit: .width(64))))
        var page = ReaderPageState()
        let first = page.begin(a)
        page.finish(first, image: image)
        #expect(page.image(for: a) === image && page.image(for: b) == nil)
        let stale = page.begin(a)
        let second = page.begin(b)
        page.finish(stale, image: image)
        #expect(page.image(for: b) == nil)
        page.finish(second, image: nil)
        #expect(page.failed(for: b) && !page.failed(for: retry))
        let next = page.begin(retry)
        page.finish(next, image: image)
        page.finish(second, image: nil)
        #expect(page.image(for: retry) === image && !page.failed(for: retry))
        #expect(page.image(for: wide) == nil)
        let pending = page.begin(wide)
        page.close()
        page.finish(pending, image: image)
        #expect(page.image(for: wide) == nil && !page.failed(for: wide))
        let reopened = page.begin(a)
        page.finish(stale, image: nil)
        #expect(!page.failed(for: a))
        page.finish(reopened, image: image)
        #expect(page.image(for: a)?.image.width == 11)
    }

    private func core(_ root: URL) throws -> CoreClient {
        let cookies = CookieJars(file: nil)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImageIntegrityStub.self]
        let transport = URLSessionTransport(cookies: cookies, defaultUserAgent: "fixture", configuration: configuration)
        let host = CoreHost(store: try SourceStore(root: root), cookies: cookies, transport: transport)
        return try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "fixture"), host: host)
    }

    @Test func cachedPixelsCannotMaskCorruptionOrAReplacementAtTheSameURL() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appending(path: "Downloads")
        let store = DownloadStore(root: dir)
        let loader = ImageLoader.forDownloads(core: try core(root), downloads: store)
        let url = "https://\(UUID().uuidString.lowercased()).test/page.png"
        let page = key("a", url: url)
        let request = DownloadStore.Request(sourceKey: page.source, comicID: "comic", comicTitle: "Book",
                                            chapterID: "a", chapterTitle: "A", pages: [url])
        func write(_ data: Data) async throws -> DownloadStore.Chapter {
            let done = AsyncStream<Void>.makeStream()
            store.onActivity = { _, _, _, status in if status != .running { done.continuation.finish() } }
            defer { store.onActivity = nil }
            store.download(request) { _ in data }
            for await _ in done.stream { break }
            return try #require(store.chapters[request.id])
        }
        let png = ImageIntegrityTests()
        ImageIntegrityStub.serve(url, png.png(width: 16))
        let first = try await write(png.png(width: 8))
        #expect(await store.verifyArchive(first))
        #expect(try await loader.image(page, maxWidth: 64).image.width == 8)
        let file = dir.appending(path: first.files[0])
        // Even a decodable replacement cannot satisfy the committed digest.
        try png.png(width: 9).write(to: file, options: .atomic)
        await #expect(throws: CoreError.self) { try await loader.image(page, maxWidth: 64) }
        await #expect(throws: CoreError.self) { try await loader.image(page, maxWidth: 128) }
        #expect(store.bytes(for: page) == nil)
        #expect(!store.isComplete(first))
        let fresh = try await write(png.png(width: 12))
        #expect(first.revision != fresh.revision)
        #expect(try await loader.image(page, maxWidth: 64).image.width == 12)
        #expect(ImageIntegrityStub.requests(url) == 0)
        try FileManager.default.removeItem(at: dir.appending(path: fresh.files[0]))
        #expect(try await loader.image(page, maxWidth: 64).image.width == 16)
        #expect(ImageIntegrityStub.requests(url) == 1)
        let final = try await write(png.png(width: 14))
        #expect(try await loader.image(page, maxWidth: 64).image.width == 14)
        #expect(ImageIntegrityStub.requests(url) == 1 && store.isComplete(final))
    }

    @Test func legacyArchiveWithoutDigestsCannotHideDamagedOrChangedBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appending(path: "Downloads")
        let page = key("legacy", url: "https://\(UUID().uuidString.lowercased()).test/page.png")
        var chapter = DownloadStore.Chapter(sourceKey: page.source, comicID: "comic", comicTitle: "Book",
                                             chapterID: "legacy", chapterTitle: "Old", pages: [page.url], files: [])
        try FileManager.default.createDirectory(at: dir.appending(path: chapter.folder), withIntermediateDirectories: true)
        chapter.files = [chapter.folder + "/0.img"]
        let file = dir.appending(path: chapter.files[0])
        try JSONEncoder().encode([chapter]).write(to: dir.appending(path: "manifest.json"))
        let png = ImageIntegrityTests()
        try png.png(width: 7).write(to: file)
        let store = DownloadStore(root: dir)
        let loader = ImageLoader.forDownloads(core: try core(root), downloads: store)
        #expect(try await loader.image(page, maxWidth: 64).image.width == 7)
        try Data([0]).write(to: file)
        await #expect(throws: CoreError.self) { try await loader.image(page, maxWidth: 64) }
        try png.png(width: 10).write(to: file)
        #expect(try await loader.image(page, maxWidth: 64).image.width == 10)
        #expect(ImageIntegrityStub.requests(page.url) == 0 && store.isComplete(chapter))
    }

    @Test func cancelledReaderCannotReturnLateOfflinePixels() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = ImageIntegrityTests().png()
        let started = AsyncStream<Void>.makeStream(), resume = AsyncStream<Void>.makeStream()
        let loader = ImageLoader(core: try core(root), offline: { _ in
            started.continuation.finish()
            for await _ in resume.stream { break }
            return bytes
        })
        let page = key("a")
        let task = Task { try await loader.image(page, maxWidth: 64) }
        for await _ in started.stream { break }
        task.cancel()
        resume.continuation.finish()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
