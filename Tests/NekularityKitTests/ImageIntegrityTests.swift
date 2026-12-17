import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import NekularityKit

/// A private transport for these tests: the fixture body is keyed by the full
/// URL, so parallel suites cannot overwrite one another's bytes the way a single
/// shared static body can.
final class ImageIntegrityStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bodies: [String: Data] = [:]
    nonisolated(unsafe) private static var counts: [String: Int] = [:]

    static func serve(_ url: String, _ body: Data) {
        lock.lock(); defer { lock.unlock() }
        bodies[url] = body
    }

    static func requests(_ url: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[url] ?? 0
    }

    private static func body(_ url: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        counts[url, default: 0] += 1
        return bodies[url]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let data = Self.body(url.absoluteString) ?? Data("missing fixture".utf8)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "image/png"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Real Core runs the source's JavaScript callbacks; the transport only replaces
/// HTTP. No shared Core, source store or simulator state is used.
@MainActor
@Suite("Image integrity", .serialized)
struct ImageIntegrityTests {
    func png(width: Int = 8, height: Int = 8) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private func inverted(_ data: Data) -> Data {
        Data(data.map { 255 - $0 })
    }

    private func environment(script: String) async throws -> (ImageLoader, CoreClient, String, URL) {
        try await environment { _ in script }
    }

    private func environment(scriptForHost: (String) -> String) async throws -> (ImageLoader, CoreClient, String, URL) {
        let suffix = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let host = "image-integrity-\(suffix).test"
        let root = FileManager.default.temporaryDirectory
            .appending(path: "image-integrity-\(UUID().uuidString)")
        let jars = CookieJars(file: nil)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImageIntegrityStub.self]
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-image-test/1",
                                            timeout: 5, configuration: configuration)
        let coreHost = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN",
                                                     defaultUserAgent: "nk-image-test/1"), host: coreHost)
        _ = try await core.installComicSource(scriptForHost(host), origin: "test")
        return (ImageLoader(core: core), core, host, root)
    }

    private func key(_ host: String, _ path: String, source: String) -> ImageLoader.Key {
        ImageLoader.Key(source: source, url: "https://\(host)/\(path)",
                        comicID: "comic", chapterID: "chapter", isThumbnail: false)
    }

    private func source(key: String, transform: Bool = false, fallback: String? = nil,
                        modify: Bool = false) -> String {
        let callback = transform ? """
        ,
            onResponse: (data) => {
                const a = new Uint8Array(data)
                for (let i = 0; i < a.length; i++) a[i] = 255 - a[i]
                return a.buffer
            }
        """ : ""
        let failure = fallback.map { """
        ,
            onLoadFailed: () => ({url: "\($0)"})
        """ } ?? ""
        let modifyField = modify ? #", modifyImage: "let modifyImage = (image) => image.copyAndRotate90()""# : ""
        return """
        class Integrity\(key) extends ComicSource {
            name = "Integrity \(key)"
            key = "\(key)"
            version = "1.0.0"
            search = { load: async () => ({comics: [], maxPage: 1}) }
            comic = {
                loadInfo: async (id) => ({id: id, title: "Integrity", chapters: {}}),
                onImageLoad: (url) => ({url: url\(callback)\(failure)\(modifyField)})
            }
        }
        """
    }

    private func waitForDownload(_ store: DownloadStore, _ id: String, failure: Bool) async -> Bool {
        for _ in 0..<300 {
            if failure ? store.failures[id] != nil : store.chapters[id] != nil { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return failure ? store.failures[id] != nil : store.chapters[id] != nil
    }

    /// The regression: raw saves the bytes after onResponse, but the offline
    /// reader used to feed those already-final bytes back into onResponse. The
    /// inverse transform turned a valid PNG into garbage on the second pass.
    @Test func offlineBytesAreNotPassedThroughOnResponseAgain() async throws {
        let original = png()
        let served = inverted(original)
        let (loader, core, host, root) = try await environment(script: source(key: "integrity_offline", transform: true))
        defer { try? FileManager.default.removeItem(at: root) }
        let url = "https://\(host)/scrambled.png"
        ImageIntegrityStub.serve(url, served)
        let page = ImageLoader.Key(source: "integrity_offline", url: url,
                                   comicID: "comic", chapterID: "chapter", isThumbnail: false)

        // Online: the transform runs once and the reader decodes the result.
        let online = try await loader.image(page, maxWidth: 64)
        #expect(online.image.width == 8)
        // The same online path's saved bytes are the readable PNG.
        let saved = try await loader.raw(page)
        #expect(saved == original)

        let downloads = DownloadStore(root: root.appending(path: "downloads"))
        let request = DownloadStore.Request(sourceKey: "integrity_offline", comicID: "comic",
                                            comicTitle: "Integrity", chapterID: "chapter",
                                            chapterTitle: "Chapter", pages: [url])
        downloads.download(request) { key in try await loader.raw(key) }
        #expect(await waitForDownload(downloads, request.id, failure: false))
        #expect(downloads.bytes(for: page) == original)

        // Offline: the archive is asked first. If onResponse runs again, the
        // valid PNG becomes non-decodable and this call throws.
        ImageIntegrityStub.serve(url, Data("the network must not be used".utf8))
        let before = ImageIntegrityStub.requests(url)
        let offline = ImageLoader.forDownloads(core: core, downloads: downloads)
        let image = try await offline.image(page, maxWidth: 64)
        #expect(image.image.width > 0)
        #expect(ImageIntegrityStub.requests(url) == before, "offline read touched the network")
    }

    /// Offline reading skips onResponse, not the decoded pixel pass: a source
    /// that rotates pages still gets its modifyImage callback after the archive
    /// is decoded.
    @Test func offlineStillRunsModifyImageAfterDecode() async throws {
        let original = png(width: 8, height: 4)
        let (loader, core, host, root) = try await environment(
            script: source(key: "integrity_modify", modify: true))
        defer { try? FileManager.default.removeItem(at: root) }
        let url = "https://\(host)/rotate.png"
        ImageIntegrityStub.serve(url, original)
        let page = ImageLoader.Key(source: "integrity_modify", url: url,
                                   comicID: "comic", chapterID: "chapter", isThumbnail: false)
        #expect(try await loader.raw(page) == original)

        let downloads = DownloadStore(root: root.appending(path: "downloads"))
        let request = DownloadStore.Request(sourceKey: "integrity_modify", comicID: "comic",
                                            comicTitle: "Integrity", chapterID: "chapter",
                                            chapterTitle: "Chapter", pages: [url])
        downloads.download(request) { key in try await loader.raw(key) }
        #expect(await waitForDownload(downloads, request.id, failure: false))

        let offline = ImageLoader.forDownloads(core: core, downloads: downloads)
        let image = try await offline.image(page, maxWidth: 64)
        #expect(image.image.width == 4)
        #expect(image.image.height == 8)
    }

    /// A valid response is not altered by the new check.
    @Test func rawKeepsValidImageBytesUnchanged() async throws {
        let original = png(width: 16, height: 12)
        let (loader, _, host, root) = try await environment(script: source(key: "integrity_valid"))
        defer { try? FileManager.default.removeItem(at: root) }
        let url = "https://\(host)/plain.png"
        ImageIntegrityStub.serve(url, original)
        let page = ImageLoader.Key(source: "integrity_valid", url: url,
                                   comicID: "comic", chapterID: "chapter", isThumbnail: false)
        #expect(try await loader.raw(page) == original)
    }

    /// The validation pass must accept the other common page format too: a
    /// thumbnail decode is not PNG-only.
    @Test func rawAcceptsJPEGBytes() async throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: 12, height: 9, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 12, height: 9))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        let jpeg = data as Data
        #expect(ImageLoader.isImage(jpeg))

        let (loader, _, host, root) = try await environment(script: source(key: "integrity_jpeg"))
        defer { try? FileManager.default.removeItem(at: root) }
        let url = "https://\(host)/page.jpg"
        ImageIntegrityStub.serve(url, jpeg)
        let page = ImageLoader.Key(source: "integrity_jpeg", url: url,
                                   comicID: "comic", chapterID: "chapter", isThumbnail: false)
        #expect(try await loader.raw(page) == jpeg)
    }

    /// HTTP 200 garbage is a failed page, not a completed download. With no
    /// onLoadFailed the store keeps a retryable failure; after the server recovers
    /// the same request succeeds.
    @Test func garbageIsRejectedAndRetrySucceedsAfterRecovery() async throws {
        let good = png()
        let (loader, _, host, root) = try await environment(script: source(key: "integrity_retry"))
        defer { try? FileManager.default.removeItem(at: root) }
        let url = "https://\(host)/page.png"
        ImageIntegrityStub.serve(url, Data("not a decodable image".utf8))
        let page = ImageLoader.Key(source: "integrity_retry", url: url,
                                   comicID: "comic", chapterID: "chapter", isThumbnail: false)

        await #expect(throws: Error.self) { try await loader.raw(page) }

        let downloads = DownloadStore(root: root.appending(path: "downloads"))
        let request = DownloadStore.Request(sourceKey: "integrity_retry", comicID: "comic",
                                            comicTitle: "Integrity", chapterID: "chapter",
                                            chapterTitle: "Chapter", pages: [url])
        downloads.download(request) { key in try await loader.raw(key) }
        #expect(await waitForDownload(downloads, request.id, failure: true))
        #expect(downloads.chapters[request.id] == nil)

        ImageIntegrityStub.serve(url, good)
        downloads.retry(request.id)
        #expect(await waitForDownload(downloads, request.id, failure: false))
        #expect(downloads.bytes(for: page) == good)
    }

    @Test func catalogIsCommittedOnceAndOlderConfirmationsCannotReorderIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        let bytes = png()
        for id in ["a", "b"] {
            let job = DownloadStore.Request(sourceKey: "s", comicID: "book", comicTitle: "Title", chapterID: id, chapterTitle: id, pages: [id])
            store.download(job) { _ in bytes }
            try #require(await waitForDownload(store, job.id, failure: false))
        }
        var calls = 0
        store.manifestWriter = { data, file in calls += 1; try data.write(to: file, options: .atomic) }
        try store.refreshCatalog(source: "s", book: "book", ids: ["b", "a"], confirmedAt: 200)
        try store.refreshCatalog(source: "s", book: "book", ids: ["a", "b"], confirmedAt: 100)
        #expect(calls == 1)
        let cold = DownloadStore(root: root)
        #expect(cold.chapters[DownloadStore.identifier(sourceKey: "s", comicID: "book", chapterID: "a")]?.position?.index == 1)
        #expect(cold.chapters[DownloadStore.identifier(sourceKey: "s", comicID: "book", chapterID: "b")]?.position?.index == 0)
    }

    @Test func shortListAndCorruptPNGDoNotDestroySevenReadablePages() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadStore(root: dir)
        let pages = (1...8).map { "p\($0)" }
        let bodies = Dictionary(uniqueKeysWithValues: pages.enumerated().map { ($0.element, png(width: $0.offset + 8)) })
        let fetch: DownloadStore.Fetch = { key in bodies[key.url]! }
        var request = DownloadStore.Request(sourceKey: "test", comicID: "1", comicTitle: "Synthetic", chapterID: "A", chapterTitle: "A", pages: pages)
        let id = request.id
        store.manifestWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        store.download(request, fetch: fetch)
        try #require(await waitForDownload(store, id, failure: true))
        #expect(store.chapters[id] == nil)
        store.manifestWriter = nil
        store.retry(id)
        try #require(await waitForDownload(store, id, failure: false))
        let old = try #require(store.chapters[id])
        let last = dir.appending(path: old.files[7])
        try Data("bad".utf8).write(to: last, options: .atomic)
        #expect(!store.isComplete(old))
        try FileManager.default.removeItem(at: last)
        request.pages = [pages[0]]
        store.download(request, fetch: fetch)
        #expect(store.active.isEmpty && store.failure != nil)
        for (file, url) in zip(old.files, pages).prefix(7) {
            #expect(try Data(contentsOf: dir.appending(path: file)) == bodies[url])
        }
        request.pages = pages
        store.download(request, fetch: fetch)
        for _ in 0..<300 {
            if store.running == 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let cold = DownloadStore(root: dir)
        let fresh = try #require(cold.chapters[id])
        #expect(cold.isComplete(fresh) && fresh.files.count == 8 && fresh.revision != old.revision)
        for (file, url) in zip(fresh.files, pages) {
            let data = try Data(contentsOf: dir.appending(path: file))
            #expect(ImageLoader.isImage(data) && data == bodies[url])
        }
    }

    @Test func lateLoopbackArtworkCannotRepopulateRemovedSource() async throws {
        let server = try AnswerServer()
        let port = try server.start()
        defer { server.stop() }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = "http://127.0.0.1:\(port)/cover.png"
        let endpoint = try #require(URL(string: url))
        func setup(_ name: String) throws -> (SourceLibrary, ImageLoader, CookieJars) {
            let jars = CookieJars(file: nil)
            let host = CoreHost(store: try SourceStore(root: root.appending(path: name)), cookies: jars,
                                transport: URLSessionTransport(cookies: jars, defaultUserAgent: "fixture"))
            let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "fixture"), host: host)
            return (SourceLibrary(core: core, cookieJars: jars), ImageLoader(core: core), jars)
        }
        let (library, loader, jars) = try setup("A")
        let (second, other, otherJars) = try setup("B")
        let script = source(key: "art_one")
        _ = try await library.install(script: script, origin: "test")
        _ = try await library.install(script: source(key: "art_two"), origin: "test")
        _ = try await second.install(script: script, origin: "test")
        let one = ImageLoader.Key(source: "art_one", url: url, isThumbnail: true)
        let two = ImageLoader.Key(source: "art_two", url: url, isThumbnail: true)
        server.configure(png(width: 8), hold: true)
        let pending = Task { try await loader.image(one, maxPixel: 60) }
        for _ in 0..<300 {
            if server.requests == 1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(server.requests == 1)
        let redirect = TaskState(limit: 1000, partition: "comic:art_one", useCookies: true, manualHeaders: [:],
                                 manualCookie: nil, cookies: jars, origin: endpoint)
        try await library.remove("art_one")
        server.release(png(width: 8))
        do { _ = try await pending.value; Issue.record("Removed cover returned") } catch {}
        _ = try await library.install(script: script, origin: "test")
        let response = try #require(HTTPURLResponse(url: endpoint, statusCode: 302, httpVersion: nil,
                                                     headerFields: ["Set-Cookie": "synthetic=late; Path=/"]))
        redirect.storeHopCookies(from: endpoint, response: response)
        #expect(jars.header(partition: "comic:art_one", url: endpoint) == nil)
        server.configure(png(width: 12))
        let fresh = try await loader.image(one, maxPixel: 60)
        #expect(fresh.image.width == 12)
        #expect(otherJars.header(partition: "comic:art_one", url: endpoint) == nil)
        server.configure(png(width: 16))
        let peer = try await loader.image(two, maxPixel: 60)
        let isolated = try await other.image(one, maxPixel: 60)
        #expect(peer.image.width == 16 && isolated.image.width == 16)
        try await library.setEnabled("art_one", false)
        let before = server.requests
        do { _ = try await loader.image(one, maxPixel: 60); Issue.record("Disabled source reached cache") } catch {}
        _ = try await loader.image(two, maxPixel: 60)
        #expect(server.requests == before)
    }

    @Test func artworkKeepsRuntimeKindsAndCookiePartitionsSeparate() async throws {
        let novel = ImageLoader.Key(novelSource: "shared", url: "https://fixture.invalid/cover.png")
        let comic = ImageLoader.Key(source: "shared", url: "https://fixture.invalid/cover.png", isThumbnail: true)
        let video = ImageLoader.Key(videoPosterSource: "shared", url: "https://fixture.invalid/cover.png")
        let server = ImageLoader.Key(serverID: "server-1", url: "https://fixture.invalid/cover.png")
        #expect(novel.partition == CookiePartition.comic("shared"))
        #expect(novel.cachePartition != comic.cachePartition && novel.cachePartition != video.cachePartition)
        #expect(video.partition == CookiePartition.video("shared"))
        #expect(server.partition == "server:server-1")
        let comicRecord = PluginRecord(type: PluginRecord.comicType, key: "shared", name: "C", version: "1",
                                       origin: nil, indexUrl: nil, enabled: true, attribution: nil, warnings: nil)
        let novelRecord = PluginRecord(type: PluginRecord.novelJSType, key: "shared", name: "N", version: "1",
                                       origin: nil, indexUrl: nil, enabled: true, attribution: nil, warnings: nil)
        #expect(comic.permitsNetwork(in: [comicRecord]) && !novel.permitsNetwork(in: [comicRecord]))
        #expect(novel.permitsNetwork(in: [novelRecord]))
        #expect(!comic.permitsNetwork(in: [novelRecord]))
        var disabledNovel = novelRecord
        disabledNovel.enabled = false
        #expect(!novel.permitsNetwork(in: [disabledNovel, comicRecord]))
        #expect(!novel.permitsNetwork(in: []))
        #expect(!novel.permitsNetwork(in: [PluginRecord(type: novelRecord.type, key: "shared",
            name: "N", version: "1", origin: nil, indexUrl: nil, enabled: false, attribution: nil, warnings: nil)]))
        #expect(!video.permitsNetwork(in: [novelRecord]) && !server.permitsNetwork(in: [comicRecord]))
        let (_, core, _, root) = try await environment { _ in source(key: "integrity_art") }
        defer { try? FileManager.default.removeItem(at: root) }
        let unsafe = ImageLoader.Key(novelSource: "integrity_art", url: "file:///private/cover.png")
        do { _ = try await unsafe.request(core: core); Issue.record("File artwork reached a transport") }
        catch {}
    }

    /// A bad first address is followed through Core's onLoadFailed to a good
    /// mirror, and the mirror's valid bytes are saved unchanged.
    @Test func rawFollowsOnLoadFailedToAValidMirror() async throws {
        let good = png(width: 12, height: 9)
        let (loader, _, host, root) = try await environment { host in
            let mirror = "https://\(host)/mirror.png"
            return source(key: "integrity_mirror", fallback: mirror)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let bad = "https://\(host)/bad.png"
        let mirror = "https://\(host)/mirror.png"
        ImageIntegrityStub.serve(bad, Data("bad".utf8))
        ImageIntegrityStub.serve(mirror, good)
        let page = ImageLoader.Key(source: "integrity_mirror", url: bad,
                                   comicID: "comic", chapterID: "chapter", isThumbnail: false)
        #expect(try await loader.raw(page) == good)
        #expect(ImageIntegrityStub.requests(bad) == 1)
        #expect(ImageIntegrityStub.requests(mirror) == 1)
    }
}
