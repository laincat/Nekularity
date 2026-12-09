import Foundation
import Testing
@testable import NekularityKit

/// Reading several subscription addresses at once.
///
/// A publication splits its list into a main track, an extended one and MOD
/// entries; a reader gets to fill 1–3 addresses, so the merge has to be decided
/// by the tracks' order rather than by which document happened to load first.
/// One broken address must never hide the other two — that is the difference
/// between a list that is wrong and a list that is empty.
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

    private func loader(_ documents: [String: String], status: [String: String] = [:]) -> SubscriptionIndexLoader {
        SubscriptionIndexLoader(fetch: { url in
            guard let text = documents[url.absoluteString] else { throw CoreError("no such document: \(url)") }
            return Data(text.utf8)
        }, compare: { text, url in
            try fakeCore(text, url: url, status: status)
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
        }, compare: { text, url in try fakeCore(text, url: url) })

        let listing = await loader.load([SubscriptionFeed(lane: .main, address: "ftp://x.test/index.json")])

        let requested = await fetched.isEmpty
        #expect(requested)
        #expect(listing.rows.isEmpty)
        let problem = try #require(listing.problems.first)
        #expect(problem.message.contains("不是 http 或 https 地址"))
    }
}

/// Counts the addresses a loader actually fetched, so "not fetched" can be
/// asserted rather than described.
private actor FetchedAddresses {
    private(set) var urls: [String] = []

    func add(_ url: String) { urls.append(url) }

    var isEmpty: Bool { urls.isEmpty }
}

/// What Core does with one document, reduced to the parts the merge reads: rows
/// carry a key and a status, and an entry without a script address is a problem
/// at its own position.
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
