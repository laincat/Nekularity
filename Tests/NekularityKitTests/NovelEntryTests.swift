import Foundation
import Testing
@testable import NekularityKit

/// A novel provider whose answers are scripted per call, for the catalogue and
/// workbench cases. Every instance is private to one test.
private final class ScriptedNovelProvider: NovelProviderClient, @unchecked Sendable {
    private let lock = NSLock()
    var popularPages: [Int: NovelPage] = [:]
    var searchPages: [String: NovelPage] = [:]
    var chapterHTML: [String: String] = [:]
    /// Calls held until released, keyed by keyword, to stage an out-of-order answer.
    var holds: [String: CheckedContinuation<Void, Never>] = [:]
    var holdKeywords: Set<String> = []
    private(set) var calls: [String] = []

    func record(_ call: String) { lock.withLock { calls.append(call) } }

    func release(_ keyword: String) {
        let waiting = lock.withLock { holds.removeValue(forKey: keyword) }
        waiting?.resume()
    }

    func isHeld(_ keyword: String) -> Bool { lock.withLock { holds[keyword] != nil } }

    func novelPopular(key: String, page: Int) async throws -> NovelPage {
        record("popular:\(page)")
        guard let answer = lock.withLock({ popularPages[page] }) else { throw CoreError("no page \(page)") }
        return answer
    }

    func novelSearch(key: String, keyword: String, page: Int) async throws -> NovelPage {
        record("search:\(keyword):\(page)")
        if lock.withLock({ holdKeywords.contains(keyword) }) {
            await withCheckedContinuation { continuation in
                lock.withLock { holds[keyword] = continuation }
            }
        }
        return lock.withLock { searchPages[keyword] } ?? NovelPage(items: [], maxPage: 1)
    }

    func novelDetail(key: String, id novelID: String) async throws -> NovelDetail {
        record("detail:\(novelID)")
        return NovelDetail(id: novelID, title: "T", chapters: [NovelChapter(id: "ch1", title: "C1")])
    }

    func novelChapter(key: String, novelID: String, chapterID: String) async throws -> NovelChapterContent {
        record("chapter:\(chapterID)")
        return NovelChapterContent(html: lock.withLock { chapterHTML[chapterID] } ?? "<p>x</p>")
    }
}

@MainActor
@Suite("Novel catalogue coordinator")
struct NovelCatalogCoordinatorTests {
    @Test func popularPagingAppendsAndDeduplicates() async {
        let provider = ScriptedNovelProvider()
        provider.popularPages[1] = NovelPage(items: [NovelItem(id: "a", title: "A"), NovelItem(id: "b", title: "B")], maxPage: 2)
        provider.popularPages[2] = NovelPage(items: [NovelItem(id: "b", title: "B"), NovelItem(id: "c", title: "C")], maxPage: 2)
        let catalog = NovelCatalogCoordinator(sourceKey: "s", client: provider)

        await catalog.load()
        #expect(catalog.state == .loaded)
        #expect(catalog.items.map(\.id) == ["a", "b"])
        #expect(catalog.hasMore)

        await catalog.loadMore()
        #expect(catalog.items.map(\.id) == ["a", "b", "c"])
        #expect(catalog.page == 2)
        #expect(!catalog.hasMore)

        // At the last page another request is not sent.
        await catalog.loadMore()
        #expect(provider.calls == ["popular:1", "popular:2"])
    }

    @Test func searchUsesTrimmedKeywordAndEmptyKeywordReturnsToPopular() async {
        let provider = ScriptedNovelProvider()
        provider.popularPages[1] = NovelPage(items: [NovelItem(id: "p", title: "P")], maxPage: 1)
        provider.searchPages["星塔"] = NovelPage(items: [NovelItem(id: "s", title: "S")], maxPage: 1)
        let catalog = NovelCatalogCoordinator(sourceKey: "s", client: provider)

        await catalog.load(keyword: "  星塔 ")
        #expect(catalog.keyword == "星塔")
        #expect(catalog.items.map(\.id) == ["s"])

        await catalog.load(keyword: "   ")
        #expect(catalog.keyword.isEmpty)
        #expect(catalog.items.map(\.id) == ["p"])
        #expect(provider.calls == ["search:星塔:1", "popular:1"])
    }

    @Test func staleSearchAnswerIsDropped() async throws {
        let provider = ScriptedNovelProvider()
        provider.holdKeywords = ["old"]
        provider.searchPages["old"] = NovelPage(items: [NovelItem(id: "old", title: "Old")], maxPage: 1)
        provider.searchPages["new"] = NovelPage(items: [NovelItem(id: "new", title: "New")], maxPage: 1)
        let catalog = NovelCatalogCoordinator(sourceKey: "s", client: provider)

        let first = Task { await catalog.load(keyword: "old") }
        for _ in 0..<200 where !provider.isHeld("old") { try await Task.sleep(for: .milliseconds(5)) }
        #expect(provider.isHeld("old"))
        await catalog.load(keyword: "new")
        provider.release("old")
        await first.value

        // The older answer arrived last and must not replace the newer one.
        #expect(catalog.keyword == "new")
        #expect(catalog.items.map(\.id) == ["new"])
        #expect(catalog.state == .loaded)
    }

    @Test func failureIsReportedInWords() async {
        let provider = ScriptedNovelProvider()
        let catalog = NovelCatalogCoordinator(sourceKey: "s", client: provider)
        await catalog.load()
        guard case .failed(let message) = catalog.state else {
            Issue.record("expected failure, got \(catalog.state)")
            return
        }
        #expect(!message.isEmpty)
        #expect(catalog.items.isEmpty)
    }
}

@Suite("Novel adapt settings and keys")
struct NovelAdaptSettingsTests {
    @Test func settingsFileNeverHoldsAKeyAndRoundTrips() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "nk-adapt-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NovelAdaptSettingsStore(directory: dir)
        var settings = NovelAdaptSettings()
        settings.textBaseURL = "http://127.0.0.1:1/v1"
        settings.textModel = "m"
        settings.imageProvider = .gemini
        settings.imageModel = "img"
        try store.save(settings)

        #expect(store.load() == settings)
        let raw = try String(contentsOf: store.url, encoding: .utf8)
        #expect(!raw.lowercased().contains("apikey"))
        #expect(!raw.contains("sk-"))
    }

    @Test func damagedOrPartialFileFallsBackPerField() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "nk-adapt-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = NovelAdaptSettingsStore(directory: dir)
        try Data(#"{"textModel":"kept","imageProvider":"nope"}"#.utf8).write(to: store.url)
        let loaded = store.load()
        #expect(loaded.textModel == "kept")
        #expect(loaded.imageProvider == NovelAdaptSettings().imageProvider)

        try Data("not json".utf8).write(to: store.url)
        #expect(store.load() == NovelAdaptSettings())
    }

    @Test func configsRequireKeyAndModelAndTrimInputs() throws {
        var settings = NovelAdaptSettings(textModel: "  ", imageModel: "img")
        let noModel = settings
        #expect(throws: NovelAdaptSettingsError.self) { try noModel.textConfig(apiKey: "k") }
        settings.textModel = " gpt "
        let noKey = settings
        #expect(throws: NovelAdaptSettingsError.self) { try noKey.textConfig(apiKey: "  ") }

        let text = try settings.textConfig(apiKey: " k ")
        #expect(text.apiKey == "k")
        #expect(text.model == "gpt")
        #expect(text.baseURL == nil)
        #expect(text.jsonMode == true)
        #expect(text.partition == StandardAI.partition)

        settings.textProtocol = .messages
        #expect(try settings.textConfig(apiKey: "k").jsonMode == nil)

        settings.imageBaseURL = " http://127.0.0.1:9/v1 "
        let image = try settings.imageConfig(apiKey: "ik")
        #expect(image.baseURL == "http://127.0.0.1:9/v1")
        #expect(image.size == nil)
        #expect(image.partition == StandardAI.partition)
    }

    @Test func memoryKeyStoreRefusesEmptyAndSeparatesKinds() throws {
        let keys = MemoryNovelAdaptKeyStore()
        #expect(throws: NovelAdaptSettingsError.self) { try keys.save(.text, key: "  ") }
        try keys.save(.text, key: " t ")
        #expect(try keys.load(.text) == "t")
        #expect(try keys.load(.image) == nil)
        try keys.remove(.text)
        #expect(try keys.load(.text) == nil)
    }

    @Test func projectIDMatchesDesktopShapeAndHasNoPathSeparators() {
        // Same formula as the desktop's adapt.ProjectID: ascii prefix + first 8
        // bytes of sha256("source\0novel"). The hash was computed outside Swift.
        #expect(NovelAdaptStore.projectID(sourceKey: "demo_novel", novelID: "n1")
                == "proj_demo_novel_n1_1743a2d2be0b87c6")
        let odd = NovelAdaptStore.projectID(sourceKey: "源", novelID: "../x")
        #expect(odd == "proj_x_23076fafd4c4a1c4")
        #expect(!odd.contains("/"))
        #expect(NovelAdaptStore.projectID(sourceKey: "", novelID: "").hasPrefix("proj_novel_"))
    }
}

/// The workbench over the real gomobile Core, with loopback-shaped HTTP answered
/// by `AdaptTransportStub` (per-test host, never reset globally).
@MainActor
@Suite("Novel adapt workbench", .serialized)
struct NovelAdaptWorkbenchTests {
    private static let png = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
        0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
        0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
        0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
        0x44, 0xAE, 0x42, 0x60, 0x82,
    ])

    private func makeCore() throws -> (CoreClient, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-bench-core-\(UUID().uuidString)")
        let jars = CookieJars(file: nil)
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [AdaptTransportStub.self]
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-bench/1", configuration: session)
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(
            config: CoreConfig(appVersion: SourceAPI.level, locale: "zh_CN", defaultUserAgent: "nk-bench/1"),
            host: host)
        return (core, root)
    }

    @Test func missingKeyIsReportedWithoutCallingCore() async throws {
        let provider = ScriptedNovelProvider()
        let dir = FileManager.default.temporaryDirectory.appending(path: "nk-bench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (core, root) = try makeCore()
        defer { try? FileManager.default.removeItem(at: root) }
        let bench = NovelAdaptWorkbench(
            sourceKey: "s", novelID: "n1", title: "T", provider: provider, client: core,
            store: NovelAdaptStore(directory: dir), settingsStore: NovelAdaptSettingsStore(directory: dir),
            keys: MemoryNovelAdaptKeyStore())
        bench.settings.textModel = "m"
        let result = await bench.adapt(chapter: NovelChapter(id: "ch1", title: "C1"))
        #expect(result == nil)
        #expect(bench.message == "还没有保存文本模型的密钥")
        #expect(provider.calls.isEmpty)
        #expect(!bench.busy)
    }

    @Test func pauseResumeRenderAndPersistAcrossReopen() async throws {
        let hostName = "bench-\(UUID().uuidString.lowercased()).test"
        let (core, root) = try makeCore()
        defer { try? FileManager.default.removeItem(at: root) }
        let textKey = "sk-bench-text-secret"
        let imageKey = "img-bench-secret"
        let pngB64 = Self.png.base64EncodedString()

        AdaptTransportStub.register(host: hostName) { request, _ in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/chat/completions") {
                let content = #"{"scenes":[{"setting":"雨夜","panels":[{"shot":"wide","action":"推门","characters":["文"],"prompt":"rain"}]}],"newCharacters":[{"name":"文"}]}"#
                let encoded = String(decoding: try! JSONEncoder().encode(content), as: UTF8.self)
                let body = #"{"choices":[{"message":{"content":\#(encoded)}}],"usage":{"prompt_tokens":5,"completion_tokens":5,"total_tokens":10}}"#
                return .init(status: 200, body: Data(body.utf8))
            }
            if path.hasSuffix("/images/generations") {
                return .init(status: 200, body: Data(#"{"data":[{"b64_json":"\#(pngB64)"}]}"#.utf8))
            }
            return .init(status: 404, body: Data())
        }

        let provider = ScriptedNovelProvider()
        // Two 1300-character paragraphs: Core's 2400-character default makes two chunks.
        provider.chapterHTML["ch1"] = "<p>" + String(repeating: "夜雨敲窗。", count: 260) + "</p><p>"
            + String(repeating: "塔灯摇曳。", count: 260) + "</p>"
        let dir = FileManager.default.temporaryDirectory.appending(path: "nk-bench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = MemoryNovelAdaptKeyStore()
        let settingsStore = NovelAdaptSettingsStore(directory: dir)

        @MainActor func open() -> NovelAdaptWorkbench {
            NovelAdaptWorkbench(
                sourceKey: "novel_probe", novelID: "n1", title: "星塔", provider: provider, client: core,
                store: NovelAdaptStore(directory: dir.appending(path: "NovelAdapt")),
                settingsStore: settingsStore, keys: keys)
        }

        let bench = open()
        bench.settings.textBaseURL = "https://\(hostName)/v1"
        bench.settings.textModel = "fixture-model"
        bench.settings.imageProvider = .openai
        bench.settings.imageBaseURL = "https://\(hostName)/v1"
        bench.settings.imageModel = "fixture-image"
        bench.saveKey(.text, key: textKey)
        bench.saveKey(.image, key: imageKey)
        #expect(bench.hasKey(.text) && bench.hasKey(.image))

        let chapter = NovelChapter(id: "ch1", title: "第一章")
        // One call allowed: stops after chunk 1 with a checkpoint.
        let first = try #require(await bench.adapt(chapter: chapter, callLimit: 1))
        #expect(!first.completed)
        #expect(first.parsedErrorCode == .budgetExceeded)
        #expect(bench.coordinator.checkpoint(for: "ch1")?.completedChunks == 1)
        #expect(bench.coordinator.checkpoint(for: "ch1")?.totalChunks == 2)
        #expect(bench.message != nil)

        // A reopened workbench (as after leaving the screen) still sees the checkpoint.
        let reopened = open()
        #expect(reopened.settings.textModel == "fixture-model")
        #expect(reopened.coordinator.checkpoint(for: "ch1")?.completedChunks == 1)

        // Raising the cap continues from chunk 2 only.
        let before = AdaptTransportStub.requests(host: hostName).count
        let second = try #require(await reopened.adapt(chapter: chapter, callLimit: 0))
        #expect(second.completed)
        #expect(AdaptTransportStub.requests(host: hostName).count - before == 1)
        #expect(reopened.coordinator.checkpoint(for: "ch1") == nil)
        let storyboard = try #require(reopened.coordinator.storyboard(for: "ch1"))
        #expect(storyboard.panelCount == 2)

        let rendered = try #require(await reopened.renderAll(chapterID: "ch1"))
        #expect(rendered.completed)
        #expect(rendered.result.rendered == 2)
        let sceneID = storyboard.scenes[0].id
        let panelID = storyboard.scenes[0].panels[0].id
        #expect(reopened.coordinator.panelImageData(chapterID: "ch1", sceneID: sceneID, panelID: panelID) == Self.png)
        let fileURL = try #require(reopened.coordinator.panelImageURL(chapterID: "ch1", sceneID: sceneID, panelID: panelID))
        #expect(fileURL.path.hasPrefix(dir.appending(path: "NovelAdapt").standardizedFileURL.path))

        // Panels survive another reopen; a forced single-panel render calls the image API once more.
        let third = open()
        #expect(third.coordinator.storyboard(for: "ch1")?.donePanelCount == 2)
        let imagesBefore = AdaptTransportStub.requests(host: hostName).filter { $0.url.path.hasSuffix("/images/generations") }.count
        let again = try #require(await third.renderPanel(chapterID: "ch1", sceneID: sceneID, panelID: panelID, force: true))
        #expect(!again.skipped)
        let imagesAfter = AdaptTransportStub.requests(host: hostName).filter { $0.url.path.hasSuffix("/images/generations") }.count
        #expect(imagesAfter == imagesBefore + 1)

        // The keys were sent as headers and never landed in any file.
        let sent = AdaptTransportStub.requests(host: hostName)
        func authorization(_ headers: [String: String]) -> String? {
            headers.first { $0.key.lowercased() == "authorization" }?.value
        }
        #expect(sent.contains { authorization($0.headers) == "Bearer \(textKey)" })
        #expect(sent.contains { authorization($0.headers) == "Bearer \(imageKey)" })
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        for file in files where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let bytes = (try? Data(contentsOf: file)) ?? Data()
            let text = String(decoding: bytes, as: UTF8.self)
            #expect(!text.contains(textKey), "text key in \(file.lastPathComponent)")
            #expect(!text.contains(imageKey), "image key in \(file.lastPathComponent)")
        }

        // Reset removes images and storyboard and leaves an empty project.
        third.reset()
        #expect(third.coordinator.storyboard(for: "ch1") == nil)
        #expect(third.coordinator.panelImageURL(chapterID: "ch1", sceneID: sceneID, panelID: panelID) == nil)
        #expect(third.coordinator.project?.title == "星塔")
    }
}
