import CryptoKit
import Foundation
import Testing
@testable import NekularityKit

/// Reading several subscription addresses at once.
///
/// A publication splits its list into a main track, an extended one and MOD
/// entries; a reader gets to fill 1–3 comic addresses plus a video list, so the
/// merge has to be decided by the tracks' order rather than by which document
/// happened to load first. One broken address must never hide the others — that
/// is the difference between a list that is wrong and a list that is empty.
@Suite("Subscription tracks")
struct SubscriptionFeedsTests {
    private let mainURL = "https://index.test/index.json"
    private let extendedURL = "https://index.test/extended.json"
    private let modsURL = "https://index.test/mods.json"

    private func feeds(main: String? = nil, extended: String? = nil, mods: String? = nil) -> [SubscriptionFeed] {
        [main.map { SubscriptionFeed(lane: .main, address: $0) } ?? SubscriptionFeed(lane: .main, address: mainURL),
         extended.map { SubscriptionFeed(lane: .extended, address: $0) } ?? SubscriptionFeed(lane: .extended, address: extendedURL),
         mods.map { SubscriptionFeed(lane: .mod, address: $0) } ?? SubscriptionFeed(lane: .mod, address: modsURL)]
    }

    /// Comic documents only, so `parseVideo` is expected never to run.
    private func loader(_ documents: [String: String], status: [String: String] = [:]) -> SubscriptionIndexLoader {
        SubscriptionIndexLoader(fetch: { url in
            guard let text = documents[url.absoluteString] else { throw CoreError("no such document: \(url)") }
            return Data(text.utf8)
        }, compare: { text, url in
            try fakeCore(text, url: url, status: status)
        }, parseVideo: { _, _ in
            throw CoreError("a comic index must not reach the video parser")
        })
    }

    @Test func mergePrefersMainOverExtendedAndMod() async throws {
        let documents = [
            mainURL: """
            [{"name": "漫画柜", "key": "manga", "version": "2.0.0", "url": "https://s.test/main.js"}]
            """,
            extendedURL: """
            [{"name": "漫画柜旧版", "key": "manga", "version": "1.0.0", "url": "https://s.test/extended.js"},
             {"name": "A漫", "key": "aman", "version": "1.0.0", "url": "https://s.test/aman.js"}]
            """,
            modsURL: """
            [{"name": "漫画柜 MOD", "key": "manga", "version": "9.9.9", "url": "https://s.test/mod.js"},
             {"name": "Hachiraw · MOD", "key": "hachiraw", "version": "1.1.2", "url": "https://s.test/hachiraw.js"}]
            """,
        ]

        let listing = await loader(documents).load(feeds())

        #expect(listing.rows.map(\.key) == ["manga", "aman", "hachiraw"])
        let manga = try #require(listing.rows.first { $0.key == "manga" })
        #expect(manga.lane == .main)
        #expect(manga.version == "2.0.0")
        #expect(manga.url == "https://s.test/main.js")
        #expect(listing.rows.first { $0.key == "aman" }?.lane == .extended)
        #expect(listing.rows.first { $0.key == "hachiraw" }?.lane == .mod)
        #expect(listing.problems.isEmpty)
    }

    @Test func modEntriesStartUncheckedAndMainOnesDoNot() async throws {
        let documents = [
            mainURL: """
            [{"name": "漫画柜", "key": "manga", "version": "1.2.3", "url": "https://s.test/main.js"}]
            """,
            modsURL: """
            [{"name": "Hachiraw · MOD", "key": "hachiraw", "version": "1.1.2", "url": "https://s.test/hachiraw.js"}]
            """,
        ]

        let listing = await loader(documents).load(feeds())

        let mod = try #require(listing.rows.first { $0.key == "hachiraw" })
        #expect(mod.allowsPreselection) // it can be picked, on purpose
        #expect(!mod.isPreselected)
        #expect(!listing.preselected.contains("hachiraw"))

        let main = try #require(listing.rows.first { $0.key == "manga" })
        #expect(main.isPreselected)
        #expect(listing.preselected == ["manga"])
    }

    @Test func selfHostedEntriesAreNeverAutoInstalled() async throws {
        // The address a self-hosted entry carries is an example instance, so a
        // batch install would add a source the reader cannot reach.
        let documents = [
            extendedURL: """
            [{"name": "Lanraragi", "key": "lanraragi", "version": "1.0.0", "url": "https://s.test/lanraragi.js",
              "selfHosted": true},
             {"name": "A漫", "key": "aman", "version": "1.0.0", "url": "https://s.test/aman.js"}]
            """,
        ]

        let listing = await loader(documents).load(feeds(main: "", mods: ""))

        let lanraragi = try #require(listing.rows.first { $0.key == "lanraragi" })
        #expect(lanraragi.selfHosted)
        #expect(lanraragi.isInstallable)
        #expect(!lanraragi.allowsPreselection)
        #expect(!lanraragi.isPreselected)
        #expect(!listing.preselected.contains("lanraragi"))
        #expect(listing.preselected.contains("aman"))
    }

    @Test func oneBrokenAddressDoesNotHideTheOtherTwo() async throws {
        let documents = [
            mainURL: """
            [{"name": "漫画柜", "key": "manga", "version": "1.2.3", "url": "https://s.test/main.js"}]
            """,
            // extendedURL is absent from the table: the fetch fails, as a 404 does.
            modsURL: """
            [{"name": "Hachiraw · MOD", "key": "hachiraw", "version": "1.1.2", "url": "https://s.test/hachiraw.js"}]
            """,
        ]

        let listing = await loader(documents).load(feeds())

        #expect(listing.rows.map(\.key) == ["manga", "hachiraw"])
        let broken = try #require(listing.documents.first { $0.lane == .extended })
        #expect(broken.isBroken)
        #expect(broken.count == 0)

        let problem = try #require(listing.problems.first)
        #expect(problem.position == 1)
        #expect(problem.lane == .extended)
        #expect(problem.item == nil)
        #expect(problem.message.hasPrefix("第 2 份（扩展）"))
        #expect(problem.message.contains("no such document"))
    }

    @Test func anEntryProblemKeepsItsDocumentAndItemNumber() async throws {
        let documents = [
            mainURL: """
            [{"name": "漫画柜", "key": "manga", "version": "1.2.3", "url": "https://s.test/main.js"},
             {"name": "没有脚本地址", "key": "broken", "version": "1.0.0"}]
            """,
        ]

        let listing = await loader(documents).load(feeds(extended: "", mods: ""))

        // The good entry is still listed; only the second one is skipped.
        #expect(listing.rows.map(\.key) == ["manga"])
        let problem = try #require(listing.problems.first)
        #expect(problem.position == 0)
        #expect(problem.item == 1)
        #expect(problem.key == "broken")
        #expect(problem.message.hasPrefix("第 1 份（主订阅）、第 2 项(broken)"))
    }

    @Test func anAddressThatIsNotHTTPIsReportedWithoutFetching() async throws {
        let fetched = FetchedAddresses()
        let loader = SubscriptionIndexLoader(fetch: { url in
            await fetched.add(url.absoluteString)
            return Data("[]".utf8)
        }, compare: { text, url in try fakeCore(text, url: url) },
           parseVideo: { _, _ in throw CoreError("not a video document") })

        let listing = await loader.load([SubscriptionFeed(lane: .main, address: "ftp://x.test/index.json")])

        let requested = await fetched.isEmpty
        #expect(requested)
        #expect(listing.rows.isEmpty)
        let problem = try #require(listing.problems.first)
        #expect(problem.message.contains("不是 http 或 https 地址"))
    }

    /// A video list stays a video list even when the reader pasted it into a
    /// comic track: what the document says it is wins over the box it came from.
    @Test func aVideoDocumentOnAComicTrackIsStillAddedAsVideo() async throws {
        let videoURL = "https://list.test/vcvideo.json"
        let document = """
        {"$schema": "vcvideo/1", "name": "Probe", "plugins": [
          {"type": "js", "key": "probe_video", "name": "Probe Video", "version": "1.0.0",
           "url": "https://list.test/probe_video.js", "sha256": "abc"}]}
        """
        let loader = SubscriptionIndexLoader(fetch: { _ in Data(document.utf8) },
                                             compare: { _, _ in throw CoreError("comic parser must not see a vcvideo document") },
                                             parseVideo: { _, _ in
            VideoIndex(name: "Probe", plugins: [
                .init(type: "js", key: "probe_video", name: "Probe Video", version: "1.0.0",
                      url: "https://list.test/probe_video.js", sha256: "abc"),
            ])
        })

        let listing = await loader.load([SubscriptionFeed(lane: .main, address: videoURL)])

        let row = try #require(listing.rows.first)
        #expect(row.kind == .video)
        #expect(row.lane == .main)
        #expect(row.pluginType == PluginRecord.videoJSType)
        #expect(row.sha256 == "abc")
        #expect(row.indexURL == videoURL)
        #expect(listing.groups.map(\.title) == ["主订阅 · 视频源（1）"])
    }

    /// Core has no comparison for a vcvideo index, so the four answers come from
    /// the installed records; a source of another type is a clash, not an update.
    @Test func aVideoEntrysStateComesFromTheInstalledRecords() {
        let plugin = VideoIndex.Plugin(type: "js", key: "probe_video", name: "Probe Video",
                                       version: "1.0.0", url: "https://list.test/probe_video.js")

        #expect(SubscriptionIndexLoader.videoState(plugin, installed: []).status == "new")

        let same = PluginRecord(type: PluginRecord.videoJSType, key: "probe_video", name: "Probe Video",
                                version: "1.0.0", origin: nil, indexUrl: nil, enabled: true,
                                attribution: nil, warnings: nil)
        #expect(SubscriptionIndexLoader.videoState(plugin, installed: [same]).status == "installed")

        let older = PluginRecord(type: PluginRecord.videoJSType, key: "probe_video", name: "Probe Video",
                                 version: "0.9.0", origin: nil, indexUrl: nil, enabled: true,
                                 attribution: nil, warnings: nil)
        let update = SubscriptionIndexLoader.videoState(plugin, installed: [older])
        #expect(update.status == "update")
        #expect(update.installedVersion == "0.9.0")

        let comic = PluginRecord(type: PluginRecord.comicType, key: "probe_video", name: "Probe Video",
                                 version: "1.0.0", origin: nil, indexUrl: nil, enabled: true,
                                 attribution: nil, warnings: nil)
        #expect(SubscriptionIndexLoader.videoState(plugin, installed: [comic]).status == "conflict")
    }

    @Test func aDocumentThisScreenCannotReadSaysWhy() {
        #expect(SubscriptionDocument.classify("{\"$schema\": \"vcvideo/1\", \"name\": \"t\", \"plugins\": []}") == .video)
        #expect(SubscriptionDocument.classify("[]") == .comics)
        #expect(SubscriptionDocument.classify("[{\"key\": \"a\", \"kind\": \"video-source\"}]") == .video)

        guard case .unsupported(let reason) = SubscriptionDocument.classify("{\"$schema\": \"veneracat-source/1-draft\"}") else {
            Issue.record("a collection document is not a comic index or a vcvideo list")
            return
        }
        #expect(reason.contains("veneracat-source"))
        #expect(SubscriptionDocument.classify("not json") == .unsupported("不是 JSON"))
    }
}

/// Counts the addresses a loader actually fetched, so "not fetched" can be
/// asserted rather than described.
private actor FetchedAddresses {
    private(set) var urls: [String] = []

    func add(_ url: String) { urls.append(url) }

    var isEmpty: Bool { urls.isEmpty }
}

/// What Core does with one comic document, reduced to the parts the merge reads:
/// rows carry a key and a status, and an entry without a script address is a
/// problem at its own position.
private func fakeCore(_ text: String, url: URL, status: [String: String] = [:]) throws -> ComicIndex {
    guard let parsed = try? JSONValue.parse(text), let items = parsed.array else {
        throw CoreError("\(url.lastPathComponent) 不是源列表")
    }
    var rows: [ComicIndex.Row] = []
    var problems: [ComicIndex.Problem] = []
    for (position, item) in items.enumerated() {
        guard let key = item["key"]?.stringValue, !key.isEmpty,
              let script = item["url"]?.stringValue, !script.isEmpty else {
            problems.append(ComicIndex.Problem(index: position, key: item["key"]?.stringValue,
                                               reason: "缺少 key 或脚本地址"))
            continue
        }
        rows.append(ComicIndex.Row(name: item["name"]?.stringValue ?? key, key: key,
                                   version: item["version"]?.stringValue ?? "", url: script,
                                   description: item["description"]?.stringValue,
                                   minAppVersion: item["minAppVersion"]?.stringValue,
                                   attribution: nil, status: status[key] ?? "new", installedVersion: nil))
    }
    return ComicIndex(rows: rows, problems: problems)
}

/// Installing what a subscription lists, against the real Core runtime.
///
/// The point is the split, not the parsing: a video entry must land among the
/// video sources and leave the comic list's count alone, and a comic index must
/// never put anything in the video list. A listing that merges and sorts
/// perfectly but installs into the wrong half is worthless.
@MainActor
@Suite("Subscription video sources", .serialized)
struct SubscriptionVideoSourceTests {
    private static let comicScript = """
    class ProbeComic extends ComicSource {
        name = "Probe Comic"; key = "probe_comic"; version = "1.0.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
    }
    """

    private static let videoScript = """
    class ProbeVideo extends VideoSource {
        name = "Probe Video"; key = "probe_video"; version = "1.0.0"
        async search(keyword, cursor) { return { items: [] } }
        async loadInfo(id) { return new VideoDetails({ title: "Clip", lines: [] }) }
        async loadPlay(itemId, lineId, epId) { return new PlayInfo({ url: "https://video.test/a.m3u8" }) }
    }
    """

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func makeLibrary(bodies: [String: Data]) throws -> SourceLibrary {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: "nk-subs-\(UUID().uuidString)")
        let jars = CookieJars(file: nil)
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-subs-test/1")
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: SourceAPI.level, locale: "zh_CN",
                                                     defaultUserAgent: "nk-subs-test/1"), host: host)
        return SourceLibrary(core: core, fetch: { url in
            guard let body = bodies[url.absoluteString] else { throw CoreError("no such document: \(url)") }
            return body
        })
    }

    @Test func aVideoIndexInstallsIntoVideoSourcesOnly() async throws {
        let indexURL = URL(string: "https://list.test/vcvideo.json")!
        let scriptURL = URL(string: "https://list.test/probe_video.js")!
        let body = Data(Self.videoScript.utf8)
        let document = """
        {"$schema": "vcvideo/1", "name": "Probe 合集", "plugins": [
          {"type": "js", "key": "probe_video", "name": "Probe Video", "version": "1.0.0",
           "url": "\(scriptURL.absoluteString)", "sha256": "\(Self.sha256Hex(body))"}]}
        """
        let bodies = [indexURL.absoluteString: Data(document.utf8), scriptURL.absoluteString: body]
        let lib = try makeLibrary(bodies: bodies)
        // One comic already installed: its count is what must not move.
        _ = try await lib.install(script: Self.comicScript, origin: "fixture")
        await lib.refresh()
        #expect(lib.comicSources.count == 1)
        #expect(lib.videoSources.isEmpty)

        let core = lib.core
        let loader = SubscriptionIndexLoader(
            fetch: { url in bodies[url.absoluteString] ?? Data() },
            compare: { text, url in try await core.compareComicIndex(text, indexURL: url.absoluteString) },
            parseVideo: { text, url in try await core.parseVideoIndex(text, indexURL: url.absoluteString) })
        let feed = SubscriptionFeed(lane: .main, address: indexURL.absoluteString, kind: .video)

        let listing = await loader.load([feed], installed: lib.sources)
        #expect(listing.problems.isEmpty)
        let row = try #require(listing.rows.first)
        #expect(row.kind == .video)
        #expect(row.pluginType == PluginRecord.videoJSType)
        #expect(row.status == "new")
        #expect(row.sha256 == Self.sha256Hex(body))

        // The install the add screen performs for a video row.
        let record = try await lib.install(type: row.pluginType, from: scriptURL,
                                          indexURL: indexURL, sha256: row.sha256 ?? "")
        #expect(record.key == "probe_video")
        await lib.refresh()
        #expect(lib.videoSources.map(\.key) == ["probe_video"])
        #expect(lib.comicSources.map(\.key) == ["probe_comic"])

        // Asking again now sees it as installed, which is what the list shows.
        let after = await loader.load([feed], installed: lib.sources)
        #expect(after.rows.first?.status == "installed")
    }

    @Test func aComicIndexNeverEntersVideoSources() async throws {
        let indexURL = URL(string: "https://list.test/index.json")!
        let scriptURL = URL(string: "https://list.test/probe_comic.js")!
        let document = """
        [{"name": "Probe Comic", "key": "probe_comic", "version": "1.0.0",
          "url": "\(scriptURL.absoluteString)"}]
        """
        let bodies = [indexURL.absoluteString: Data(document.utf8),
                      scriptURL.absoluteString: Data(Self.comicScript.utf8)]
        let lib = try makeLibrary(bodies: bodies)

        let core = lib.core
        let loader = SubscriptionIndexLoader(
            fetch: { url in bodies[url.absoluteString] ?? Data() },
            compare: { text, url in try await core.compareComicIndex(text, indexURL: url.absoluteString) },
            parseVideo: { _, _ in throw CoreError("a comic index must not reach the video parser") })

        let listing = await loader.load([SubscriptionFeed(lane: .main, address: indexURL.absoluteString)])
        let row = try #require(listing.rows.first)
        #expect(row.kind == .comic)
        #expect(row.pluginType == PluginRecord.comicType)

        try await lib.install(entry: row.entry, indexURL: indexURL)
        await lib.refresh()
        #expect(lib.comicSources.map(\.key) == ["probe_comic"])
        #expect(lib.videoSources.isEmpty)
    }
}
