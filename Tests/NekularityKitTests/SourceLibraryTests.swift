import Foundation
import Testing
@testable import NekularityKit

/// Installing a source and then listing it is the first thing the app does, and it
/// crosses three layers: the library, Core's runtime and the store. The fake
/// network is only used for downloads, so this runs without a server.
// The library is @MainActor: its initialiser and its properties are isolated.
@MainActor
@Suite("SourceLibrary", .serialized)
struct SourceLibraryTests {
    private let script = """
    class Mini extends ComicSource {
        name = "Mini"; key = "mini"; version = "1.0.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
    }
    """

    private func library(_ root: URL, fetch: @escaping @Sendable (URL) async throws -> Data = { _ in Data() }) throws -> SourceLibrary {
        let jars = CookieJars(file: nil)
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-test/1")
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN",
                                                     defaultUserAgent: "nk-test/1"), host: host)
        return SourceLibrary(core: core, fetch: fetch)
    }

    @Test func installingAScriptListsItAsAComicSource() async throws {
        let lib = try library(URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString))
        let record = try await lib.install(script: script, origin: "test")
        #expect(record.key == "mini")

        await lib.refresh()
        #expect(lib.sources.map(\.key) == ["mini"])
        #expect(lib.comicSources.map(\.key) == ["mini"])
    }

    /// Removing a source leaves the list empty rather than a record Core no longer
    /// knows: the app renders this list directly.
    @Test func failedOrSessionOnlyReloginNeverRevivesRevokedPersistentCookie() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "cookies.json")
        let url = try #require(URL(string: "https://fixture.invalid/"))
        let seed = CookieJars(file: file)
        seed.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=old; Max-Age=3600; Path=/"])
        let first = CookieJars(file: file, writer: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        try first.beginRemoval("comic:A")
        #expect(throws: CocoaError.self) { try first.finishRemoval("comic:A", commit: true) }
        #expect(try Data(contentsOf: file).range(of: Data("old".utf8)) != nil)
        #expect(CookieJars(file: file).header(partition: "comic:A", url: url) == nil)
        let failed = CookieJars(file: file, writer: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        failed.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=new; Max-Age=3600; Path=/"])
        #expect(CookieJars(file: file).header(partition: "comic:A", url: url) == nil)
        let session = CookieJars(file: file, writer: { bytes, target in
            if let text = String(data: bytes, encoding: .utf8), text.contains("sid") {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try bytes.write(to: target, options: .atomic)
        })
        session.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=session; Path=/"])
        #expect(CookieJars(file: file).header(partition: "comic:A", url: url) == nil)
        let renewed = CookieJars(file: file)
        renewed.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=new; Max-Age=3600; Path=/"])
        for _ in 0..<2 { #expect(CookieJars(file: file).header(partition: "comic:A", url: url) == "sid=new") }
        #expect(renewed.restore(source: "A", cookies: []) == 0)
    }

    @Test func failedCommitMarkerStillReleasesPreparingForSameProcessReinstall() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "cookies.json")
        let url = try #require(URL(string: "https://fixture.invalid/"))
        final class Faults: @unchecked Sendable { var cookieFailures = 0; var markerFailures = 0 }
        let faults = Faults()
        let jars = CookieJars(file: file, writer: { data, target in
            if faults.cookieFailures > 0 { faults.cookieFailures -= 1; throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: target, options: .atomic)
        })
        jars.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=old; Max-Age=3600; Path=/"])
        try jars.beginRemoval("comic:A")
        faults.cookieFailures = 1; faults.markerFailures = 2
        jars.markerWriter = { data, target in
            if faults.markerFailures > 0 { faults.markerFailures -= 1; throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: target, options: .atomic)
        }
        #expect(throws: CocoaError.self) { try jars.finishRemoval("comic:A", commit: true) }
        #expect(try Data(contentsOf: file).range(of: Data("old".utf8)) != nil)
        #expect(throws: CocoaError.self) { try jars.finishRemoval("comic:A", commit: false) }
        jars.availability(true, partition: "comic:A")
        jars.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=new; Max-Age=3600; Path=/"])
        faults.markerFailures = 0
        jars.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=newer; Max-Age=3600; Path=/"])
        #expect(jars.header(partition: "comic:A", url: url) == "sid=newer")
        let cold = CookieJars(file: file)
        cold.reconcilePrepared(installed: [])
        #expect(cold.header(partition: "comic:A", url: url) == "sid=newer")
        #expect(CookieJars(file: file).header(partition: "comic:A", url: url) == "sid=newer")
    }

    @Test func previousJarOwnerCannotOverwriteCurrentSessionAfterSwitchBack() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "cookies.json")
        let url = try #require(URL(string: "https://fixture.invalid/"))
        let old = CookieJars(file: file)
        let first = CookieJars(file: file)
        first.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=current; Max-Age=3600; Path=/"])
        let token = first.generation("comic:A")
        #expect(!old.isCurrentOwner() && !old.accepts("comic:A", generation: old.generation("comic:A")))
        old.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=late; Max-Age=3600; Path=/"])
        let late = try #require(HTTPCookie(properties: [.domain: "fixture.invalid", .path: "/", .name: "sid", .value: "late"]))
        #expect(!old.importCookies(partition: "comic:A", [late], generation: token))
        old.availability(false, partition: "comic:A", clear: true)
        old.delete(partition: "comic:A", url: url)
        old.clear(partition: "comic:A")
        let backup = WireCookie(name: "sid", value: "old", domain: "fixture.invalid", path: "/")
        #expect(old.restore(source: "A", cookies: [backup]) == 0)
        #expect(throws: CocoaError.self) { try old.beginRemoval("comic:A") }
        #expect(throws: CocoaError.self) { try old.finishRemoval("comic:A", commit: true) }
        old.reconcilePrepared(installed: [])
        let latest = CookieJars(file: file)
        #expect(latest.header(partition: "comic:A", url: url) == "sid=current")
    }

    @Test func anUnrelatedSaveOrRefreshCannotConsumePreparedCookieRemoval() throws {
        for commit in [false, true] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let file = root.appending(path: "cookies.json")
            let url = try #require(URL(string: "https://fixture.invalid/"))
            let initial = CookieJars(file: file)
            initial.store(partition: "comic:A", url: url, setCookieHeaders: ["sid=a; Max-Age=3600; Path=/"])
            let jars = CookieJars(file: file, writer: { bytes, target in
                if commit, let text = String(data: bytes, encoding: .utf8), !text.contains("comic:A") {
                    throw CocoaError(.fileWriteOutOfSpace)
                }
                try bytes.write(to: target, options: .atomic)
            })
            let generation = jars.generation("comic:A")
            try jars.beginRemoval("comic:A")
            jars.availability(true, partition: "comic:A")
            #expect(jars.header(partition: "comic:A", url: url) == nil)
            jars.store(partition: "comic:B", url: url, setCookieHeaders: ["sid=b; Max-Age=3600; Path=/"])
            #expect(CookieJars(file: file).header(partition: "comic:A", url: url) == "sid=a")
            let coldDuring = CookieJars(file: file)
            coldDuring.store(partition: "comic:C", url: url, setCookieHeaders: ["sid=c; Max-Age=3600; Path=/"])
            #expect(coldDuring.header(partition: "comic:A", url: url) == "sid=a")
            #expect(coldDuring.header(partition: "comic:C", url: url) == "sid=c")
            #expect(throws: CocoaError.self) { try jars.finishRemoval("comic:A", commit: commit) }
            #expect(throws: CocoaError.self) { try jars.finishRemoval("comic:A", commit: !commit) }
            try coldDuring.finishRemoval("comic:A", commit: commit)
            jars.availability(true, partition: "comic:A")
            let late = try #require(HTTPCookie(properties: [.domain: "fixture.invalid", .path: "/", .name: "sid", .value: "late"]))
            #expect(!jars.importCookies(partition: "comic:A", [late], generation: generation))
            let cold = CookieJars(file: file)
            #expect(cold.header(partition: "comic:A", url: url) == (commit ? nil : "sid=a"))
            #expect(cold.header(partition: "comic:B", url: url) == "sid=b")
        }
    }

    @Test func removalWithFailedCookieWriteRejectsLateBrowserAndColdSession() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "cookies.json")
        let url = try #require(URL(string: "https://fixture.invalid/"))
        let partition = CookiePartition.comic("mini")
        let initial = CookieJars(file: file)
        initial.store(partition: partition, url: url, setCookieHeaders: ["sid=synthetic; Max-Age=3600; Path=/"])
        let jars = CookieJars(file: file, writer: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        #expect(jars.header(partition: partition, url: url) != nil)
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars,
                            transport: URLSessionTransport(cookies: jars, defaultUserAgent: "fixture"))
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "fixture"), host: host)
        let lib = SourceLibrary(core: core, cookieJars: jars)
        _ = try await lib.install(script: script, origin: "test")
        let token = jars.generation(partition)
        await #expect(throws: CoreError.self) { try await lib.remove("mini") }
        #expect(CookieJars(file: file).header(partition: partition, url: url) == nil)
        _ = try await lib.install(script: script, origin: "test")
        let late = try #require(HTTPCookie(properties: [.domain: "fixture.invalid", .path: "/", .name: "sid", .value: "late"]))
        #expect(!jars.importCookies(partition: partition, [late], generation: token))
        #expect(jars.header(partition: partition, url: url) == nil)
    }

    @Test func removingASourceEmptiesTheList() async throws {
        let lib = try library(URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString))
        _ = try await lib.install(script: script, origin: "test")
        try await lib.remove("mini")
        await lib.refresh()
        #expect(lib.sources.isEmpty)
    }

    /// Downloading a script installs it with the URL as its origin, which is what a
    /// subscription index records.
    @Test func installingFromAURLUsesTheFetchedBody() async throws {
        let body = script
        let lib = try library(URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)) { url in
            #expect(url.absoluteString == "https://index.test/mini.js")
            return Data(body.utf8)
        }
        let record = try await lib.install(from: URL(string: "https://index.test/mini.js")!)
        #expect(record.key == "mini")
        #expect(record.origin == "https://index.test/mini.js")
    }

    /// A new index entry whose downloaded body declares another installed key
    /// must not update that key. Core's generic install fallback can otherwise
    /// treat the duplicate-key error as permission to replace it.
    @Test func anIndexEntryCannotRedirectIntoAnotherInstalledSource() async throws {
        let other = """
        class Other extends ComicSource {
            name = "Other"; key = "other"; version = "1.0.0"
            search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
        }
        """
        let redirected = script.replacingOccurrences(of: "1.0.0", with: "9.0.0")
        let lib = try library(URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)) { _ in
            Data(redirected.utf8)
        }
        _ = try await lib.install(script: other, origin: "fixture")
        let entry = IndexEntry(name: "Other", key: "other", version: "9.0.0", url: "https://index.test/other.js")
        await #expect(throws: (any Error).self) {
            _ = try await lib.install(entry: entry, indexURL: URL(string: "https://index.test/index.json")!)
        }
        await lib.refresh()
        #expect(lib.sources.map(\.key) == ["other"])
        #expect(lib.sources.first?.version == "1.0.0")
    }

    @Test func indexEntryUpdatesAlreadyInstalledSource() async throws {
        let updated = script.replacingOccurrences(of: "1.0.0", with: "2.0.0")
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let lib = try library(root) { _ in Data(updated.utf8) }
        _ = try await lib.install(script: script, origin: "https://index.test/mini.js")
        let entry = IndexEntry(name: "Mini", key: "mini", version: "2.0.0", url: "https://index.test/mini.js")
        let rec = try await lib.install(entry: entry, indexURL: URL(string: "https://index.test/index.json")!)
        #expect(rec.key == "mini")
        #expect(rec.version == "2.0.0")
        #expect(lib.sources.first?.version == "2.0.0")
    }

    @Test func persistenceFailureRollsBackNewInstall() async throws {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let lib = try library(root)
        lib.recordsWriter = { _ in throw CoreError("disk full") }
        await #expect(throws: (any Error).self) {
            _ = try await lib.install(script: script, origin: "test")
        }
        await lib.refresh()
        #expect(lib.sources.isEmpty)
        #expect(lib.core.host.store.loadRecordsJSON() == nil)
    }

    @Test func persistenceFailureRollsBackReplacementAndMatchesDisk() async throws {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let updated = script.replacingOccurrences(of: "1.0.0", with: "2.0.0")
        let lib = try library(root) { _ in Data(updated.utf8) }
        _ = try await lib.install(script: script, origin: "https://index.test/mini.js")
        lib.recordsWriter = { _ in throw CoreError("disk full") }
        await #expect(throws: (any Error).self) {
            _ = try await lib.install(from: URL(string: "https://index.test/mini.js")!)
        }
        await lib.refresh()
        #expect(lib.sources.map(\.key) == ["mini"])
        #expect(lib.sources.first?.version == "1.0.0")

        let reopened = try library(root)
        await reopened.restore()
        #expect(reopened.sources.map(\.key) == ["mini"])
        #expect(reopened.sources.first?.version == "1.0.0")
    }

    @Test func removePersistenceFailureKeepsSourceDataAndCookies() async throws {
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let lib = try library(root)
        _ = try await lib.install(script: script, origin: "test")
        try lib.core.host.store.saveData(key: "mini", dataKey: "token", json: #""abc""#)
        let url = URL(string: "https://mini.example/page")!
        lib.core.host.cookies.save(partition: CookiePartition.comic("mini"), url: url,
                                   cookies: [WireCookie(name: "sid", value: "keep")])
        lib.recordsWriter = { _ in throw CoreError("disk full") }
        await #expect(throws: (any Error).self) {
            try await lib.remove("mini")
        }
        await lib.refresh()
        #expect(lib.sources.map(\.key) == ["mini"])
        #expect(try lib.core.host.store.loadData(key: "mini", dataKey: "token") == #""abc""#)
        #expect(lib.core.host.cookies.cookies(partition: CookiePartition.comic("mini"), url: url).map(\.value) == ["keep"])
    }

    @Test func concurrentInstallsSerializeAndMatchPersistedRecords() async throws {
        let alpha = """
        class Alpha extends ComicSource {
            name = "Alpha"; key = "alpha"; version = "1.0.0"
            search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
        }
        """
        let beta = """
        class Beta extends ComicSource {
            name = "Beta"; key = "beta"; version = "1.0.0"
            search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
        }
        """
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let lib = try library(root)
        async let first = lib.install(script: alpha, origin: "test")
        async let second = lib.install(script: beta, origin: "test")
        _ = try await (first, second)
        #expect(Set(lib.sources.map(\.key)) == ["alpha", "beta"])

        let reopened = try library(root)
        await reopened.restore()
        #expect(Set(reopened.sources.map(\.key)) == ["alpha", "beta"])
    }

    /// A script that is not a comic source is refused, and nothing is left behind.
    @Test func aBrokenScriptIsRefusedAndNothingIsStored() async throws {
        let lib = try library(URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString))
        await #expect(throws: (any Error).self) {
            _ = try await lib.install(script: "class Nope {", origin: "test")
        }
        await lib.refresh()
        #expect(lib.sources.isEmpty)
    }


/// A failure the feeder can throw. `CoreError.readable` returns a display string, not
/// an `Error`, so it cannot be used here.
struct FeederError: Error {
    let message: String
}

/// Serves a script per call, so one test can install from a URL and then have the
/// next fetch answer differently — which is what an update is.
final class ScriptFeeder: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Result<Data, any Error>]

    init(_ replies: [Result<Data, any Error>]) { self.replies = replies }

    func next(_ url: URL) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !replies.isEmpty else { throw FeederError(message: "no reply left") }
        return try replies.removeFirst().get()
    }
}

@Suite("Reading Core's refusal")
struct ExistingKeyTests {
    /// Both wordings have been seen in Core, and only one of them used to be
    /// understood — which is why updating an installed source failed.
    @Test("the key is read out of either wording Core uses")
    func readsBothWordings() {
        #expect(SourceLibrary.existingKey(in: "js: invalid source: key(mini) already exists") == "mini")
        #expect(SourceLibrary.existingKey(in: "js: source already installed: mini") == "mini")
        #expect(SourceLibrary.existingKey(in: "js: some other failure") == nil)
    }
}

// Serialized on purpose: each case builds a Core runtime, and creating several of
// those at once is how this suite twice wedged CI for ten minutes at a time.
@Suite("Batch source update (the loop)", .serialized)
struct SourceLibraryUpdateAllTests {
    private let script = """
    class Mini extends ComicSource {
        name = "Mini"; key = "mini"; version = "1.0.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
    }
    """

    private func newer(_ version: String) -> Data {
        Data(script.replacingOccurrences(of: #"version = "1.0.0""#,
                                         with: "version = \"\(version)\"").utf8)
    }

    @MainActor
    private func library(_ feeder: ScriptFeeder) throws -> SourceLibrary {
        let jars = CookieJars(file: nil)
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-test/1")
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN",
                                                     defaultUserAgent: "nk-test/1"), host: host)
        return SourceLibrary(core: core, fetch: { url in try feeder.next(url) })
    }

    /// Installing from a URL over a key that is already installed replaces it. This
    /// is the other entry point the broken wording check took down: the user pasted a
    /// newer address for a source they already had, and got "already exists".
    @MainActor
    @Test func installingFromAURLReplacesAnExistingKey() async throws {
        let feeder = ScriptFeeder([.success(Data(script.utf8)), .success(newer("2.0.0"))])
        let lib = try library(feeder)
        _ = try await lib.install(from: URL(string: "https://index.test/mini.js")!)
        let replaced = try await lib.install(from: URL(string: "https://index.test/mini.js")!)
        #expect(replaced.key == "mini")
        #expect(replaced.version == "2.0.0")
        await lib.refresh()
        #expect(lib.sources.map(\.key) == ["mini"])
    }

    /// A source pasted as text has no address to update from. Reporting that as a
    /// failure would blame the source for how it was installed.
    @MainActor
    @Test func aSourceWithNoAddressIsSkippedRatherThanFailed() async throws {
        let feeder = ScriptFeeder([])
        let lib = try library(feeder)
        _ = try await lib.install(script: script, origin: "test")
        let results = await lib.updateAll()
        #expect(results.isEmpty)
    }

    @MainActor
    @Test func anUpdateReportsTheVersionsItMovedBetween() async throws {
        let feeder = ScriptFeeder([.success(Data(script.utf8)), .success(newer("1.1.0"))])
        let lib = try library(feeder)
        _ = try await lib.install(from: URL(string: "https://index.test/mini.js")!)
        let results = await lib.updateAll()
        #expect(results.count == 1)
        #expect(results.first?.from == "1.0.0")
        #expect(results.first?.to == "1.1.0")
        #expect(results.first?.error == nil)
    }

    /// A failed fetch becomes one line in the report. Throwing would abandon the
    /// rest of the sources, and the caller shows whatever came back.
    @MainActor
    @Test func aFailedUpdateIsReportedAndKeepsTheSource() async throws {
        let feeder = ScriptFeeder([.success(Data(script.utf8)),
                                   .failure(FeederError(message: "网络不通"))])
        let lib = try library(feeder)
        _ = try await lib.install(from: URL(string: "https://index.test/mini.js")!)
        let results = await lib.updateAll()
        #expect(results.count == 1)
        #expect(results.first?.error != nil)
        #expect(results.first?.from == "1.0.0")
        #expect(results.first?.to == "1.0.0")
        await lib.refresh()
        #expect(lib.sources.map(\.key) == ["mini"])
    }
}
}

@Suite("Batch source update")
struct SourceUpdateSummaryTests {
    private typealias Update = SourceLibrary.SourceUpdate

    @Test("an updated source says which version moved to which")
    func reportsVersions() {
        let text = Update.summary([Update(key: "a", name: "甲", from: "1.0", to: "1.1")])
        #expect(text.contains("已更新 1 个"))
        #expect(text.contains("甲 1.0 → 1.1"))
    }

    @Test("unchanged is not failure, and the two are counted apart")
    func separatesUnchangedFromFailed() {
        let text = Update.summary([
            Update(key: "a", name: "甲", from: "1.0", to: "1.0"),
            Update(key: "b", name: "乙", from: "1.0", to: "1.0", error: "网络不通"),
        ])
        #expect(text.contains("1 个已是最新"))
        #expect(text.contains("失败 1 个:乙:网络不通"))
        #expect(!text.contains("已更新"))
    }

    @Test("nothing to update is said plainly rather than shown as an empty alert")
    func emptyIsSaid() {
        #expect(Update.summary([]) == "没有可从网址更新的源。")
    }
}
