import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Backup receipts and isolated retries")
struct BackupRestoreFailureTests {
    private let script = """
    class RestoreFixture extends ComicSource {
        name = "Restore Fixture"
        key = "restore_fixture"
        version = "1.0.0"
        settings = { region: { title: "Region", type: "input", default: "1" } }
        search = { load: async () => ({ comics: [], maxPage: 1 }) }
    }
    """
    private let key = "restore_fixture"

    private func makeLibrary(_ directory: URL, jars: CookieJars) throws -> SourceLibrary {
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-fixture")
        let host = CoreHost(store: try SourceStore(root: directory), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "nk-fixture"), host: host)
        return SourceLibrary(core: core, fetch: { _ in Issue.record("Unexpected download"); return Data() }, cookieJars: jars)
    }

    private func sourcePlan() throws -> BackupPlan {
        var plan = BackupPlan()
        let data = try JSONValue.parse(#"{"region":"east","payload":{"z":9007199254740993,"a":false},"flag":true}"#)
        plan.sources = [BackupSource(key: key, script: script, data: data)]
        return plan
    }

    @Test func failedDeclarationWritesNeitherBucketAndRetriesAlreadyInstalledSource() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try makeLibrary(root, jars: CookieJars(file: nil))
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        let importer = BackupImporter(declarations: { _, _ in throw CoreError("PRIVATE_FIXTURE_DETAIL") })
        let first = await importer.apply(try sourcePlan(), library: library, shelf: shelf, searches: searches)
        #expect(first.sourcesInstalled == 1 && first.valuesRestored == 0 && first.canRetry)
        #expect(first.valueFailures.count == 1 && !first.valueFailures.joined().contains("PRIVATE_FIXTURE_DETAIL"))
        let empty = try SourceStore(root: root)
        #expect(try empty.loadData(key: key, dataKey: "region") == nil)
        #expect(try empty.loadSetting(key: key, settingKey: "region") == nil)
        #expect(try empty.loadData(key: key, dataKey: "payload") == nil)
        // The retry uses the source's real declaration, not the failed adapter.
        let recovered = await BackupImporter().retry(first, library: library, shelf: shelf, searches: searches)
        #expect(recovered.valuesRestored == 3 && !recovered.canRetry && recovered.valueFailures.isEmpty)
        #expect(recovered.sourcesInstalled == 1 && library.sources.count == 1)
        let cold = try SourceStore(root: root)
        #expect(try cold.loadSetting(key: key, settingKey: "region") == #""east""#)
        #expect(try cold.loadData(key: key, dataKey: "region") == nil)
        #expect(try cold.loadData(key: key, dataKey: "payload") == #"{"z":9007199254740993,"a":false}"#)
        #expect(try cold.loadSetting(key: key, settingKey: "payload") == nil)
    }

    @Test func successfulEmptyDeclarationAllowsDataButNeverSettings() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try makeLibrary(root, jars: CookieJars(file: nil))
        var plan = try sourcePlan()
        plan.sources?[0].script = script.replacingOccurrences(of: "settings = { region: { title: \"Region\", type: \"input\", default: \"1\" } }", with: "")
        let result = await BackupImporter().apply(plan, library: library, shelf: ShelfStore(), searches: SearchHistoryStore())
        #expect(result.valuesRestored == 3 && !result.canRetry)
        let cold = try SourceStore(root: root)
        #expect(try cold.loadData(key: key, dataKey: "region") == #""east""#)
        #expect(try cold.loadSetting(key: key, settingKey: "region") == nil)
    }

    @Test func retryWritesOnlyFailedFieldsAndNeverReplaysSuccessfulCookiesOrSearches() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let jars = CookieJars(file: nil)
        let library = try makeLibrary(root, jars: jars)
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        var plan = try sourcePlan()
        plan.searchHistory = ["fixture"]
        plan.cookies = [BackupCookie(name: "sid", value: "fixture-old", domain: "fixture.invalid")]
        plan.cookieTargets = [key]
        let failing = BackupImporter(beforeValueWrite: { _, name in
            if name == "region" { throw CocoaError(.fileWriteNoPermission) }
        })
        let first = await failing.apply(plan, library: library, shelf: shelf, searches: searches, jars: jars)
        #expect(first.valuesRestored == 2 && first.valueFailures.count == 1 && first.canRetry)
        #expect(first.cookiesAdded == 1 && first.searchesAdded == 1)
        #expect(first.valueFailures.first?.contains("region") == true)
        let partial = try SourceStore(root: root)
        #expect(try partial.loadSetting(key: key, settingKey: "region") == nil)
        #expect(try partial.loadData(key: key, dataKey: "region") == nil)
        #expect(try partial.loadData(key: key, dataKey: "flag") == "true")
        try library.core.host.store.saveData(key: key, dataKey: "flag", json: "false")
        searches.clear()
        jars.clear(partition: CookiePartition.comic(key))
        let retry = await BackupImporter().retry(first, library: library, shelf: shelf, searches: searches, jars: jars)
        #expect(!retry.canRetry && retry.valuesRestored == 3 && retry.sourcesInstalled == 1)
        #expect(retry.searchesAdded == 1 && searches.queries.isEmpty)
        let cold = try SourceStore(root: root)
        #expect(try cold.loadSetting(key: key, settingKey: "region") == #""east""#)
        #expect(try cold.loadData(key: key, dataKey: "flag") == "false")
        let address = try #require(URL(string: "https://fixture.invalid/"))
        #expect(jars.header(partition: CookiePartition.comic(key), url: address) == nil)
        #expect(jars.header(partition: key, url: address) == nil)
    }

    @Test func existingSourcesAndUnselectedDataRemainUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let jars = CookieJars(file: nil)
        let library = try makeLibrary(root, jars: jars)
        try await library.install(script: script, origin: "local")
        try library.core.host.store.saveSetting(key: key, settingKey: "region", json: #""local""#)
        var plan = try sourcePlan()
        plan.cookieTargets = [key]
        plan.cookies = [BackupCookie(name: "sid", value: "ignored", domain: "fixture.invalid")]
        let importer = BackupImporter(declarations: { _, _ in Issue.record("Read pre-existing source"); return [] })
        let result = await importer.apply(plan, library: library, shelf: ShelfStore(directory: root),
                                          searches: SearchHistoryStore(directory: root), jars: nil)
        #expect(result.sourcesInstalled == 0 && result.valuesRestored == 0 && result.cookiesAdded == 0)
        #expect(!result.canRetry)
        let cold = try SourceStore(root: root)
        #expect(try cold.loadSetting(key: key, settingKey: "region") == #""local""#)
        #expect(try cold.loadData(key: key, dataKey: "flag") == nil)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "shelf.json").path))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "searches.json").path))
        #expect(jars.header(partition: CookiePartition.comic(key), url: URL(string: "https://fixture.invalid")!) == nil)
    }

    @Test func failedInstallDefersOnlyItsCookiesAndRetryCannotCrossProfiles() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let jars = CookieJars(file: nil)
        let library = try makeLibrary(root, jars: jars)
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        var plan = try sourcePlan()
        plan.cookies = [BackupCookie(name: "sid", value: "fixture", domain: "fixture.invalid")]
        plan.cookieTargets = [key]
        library.recordsWriter = { _ in throw CocoaError(.fileWriteOutOfSpace) }
        let first = await BackupImporter().apply(plan, library: library, shelf: shelf, searches: searches, jars: jars)
        #expect(first.canRetry && first.sourcesFailed.count == 1 && first.sourcesInstalled == 0)
        #expect(first.cookiesAdded == 0 && first.valuesRestored == 0)
        let other = root.appending(path: "other")
        let otherJars = CookieJars(file: nil)
        let otherLibrary = try makeLibrary(other, jars: otherJars)
        let refused = await BackupImporter().retry(first, library: otherLibrary, shelf: ShelfStore(directory: other),
                                                   searches: SearchHistoryStore(directory: other), jars: otherJars)
        #expect(!refused.storageFailures.isEmpty && otherLibrary.sources.isEmpty)
        let url = try #require(URL(string: "https://fixture.invalid/"))
        #expect(otherJars.header(partition: CookiePartition.comic(key), url: url) == nil)
        library.recordsWriter = nil
        let retry = await BackupImporter().retry(first, library: library, shelf: shelf, searches: searches, jars: jars)
        #expect(!retry.canRetry && retry.sourcesInstalled == 1 && retry.valuesRestored == 3)
        #expect(retry.cookiesAdded == 1 && jars.header(partition: CookiePartition.comic(key), url: url) == "sid=fixture")
        #expect(jars.header(partition: key, url: url) == nil)
    }

    @Test func changedSourceCannotInheritFieldsFromFailedAttempt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try makeLibrary(root, jars: CookieJars(file: nil))
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        let failing = BackupImporter(declarations: { _, _ in throw CocoaError(.fileReadCorruptFile) })
        let first = await failing.apply(try sourcePlan(), library: library, shelf: shelf, searches: searches)
        try await library.remove(key)
        try await library.install(script: script, origin: "backup")
        let retry = await BackupImporter().retry(first, library: library, shelf: shelf, searches: searches)
        #expect(!retry.valueFailures.isEmpty && retry.valuesRestored == 0)
        let cold = try SourceStore(root: root)
        #expect(try cold.loadSetting(key: key, settingKey: "region") == nil)
        #expect(try cold.loadData(key: key, dataKey: "flag") == nil)
    }

    @Test func failedShelfBatchCountsOnlyAfterFlushAndPreservesNewerPositions() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try makeLibrary(root, jars: CookieJars(file: nil))
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        let local = ShelfHistory(comic: ShelfComic(source: key, id: "newer", title: "Local"), page: 8, time: 99)
        shelf.record(local)
        let plan = try OrderedJSONDecoder.decode(BackupPlan.self, from: #"""
        {"history":[{"sourceKey":"restore_fixture","id":"newer","title":"Old","time":1000,"ep":0,"page":1},
                    {"sourceKey":"restore_fixture","id":"book","title":"Book","time":2000,"ep":0,"page":2}],
         "folders":[{"name":"Saved","items":[{"sourceKey":"restore_fixture","id":"book","name":"Book"}]}],
         "imageFavorites":[{"sourceKey":"restore_fixture","id":"book","title":"Book","episodes":[{"eid":"e","ep":1,"imageFavorites":[{"imageKey":"p","page":2}]}]}],
         "searchHistory":["kept"]}
        """#)
        shelf.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let first = await BackupImporter().apply(plan, library: library, shelf: shelf, searches: searches)
        #expect(first.historyAdded == 0 && first.favouritesAdded == 0 && first.foldersCreated == 0 && first.pagesAdded == 0)
        #expect(first.canRetry && first.searchesAdded == 1 && shelf.hasPendingWrites)
        #expect(ShelfStore(directory: root).history == [local])
        let again = await BackupImporter().retry(first, library: library, shelf: shelf, searches: searches)
        #expect(again.canRetry && again.historyAdded == 0)
        shelf.fileWriter = nil
        let saved = await BackupImporter().retry(again, library: library, shelf: shelf, searches: searches)
        #expect(!saved.canRetry && saved.historyAdded == 1 && saved.favouritesAdded == 1)
        #expect(saved.foldersCreated == 1 && saved.pagesAdded == 1 && saved.searchesAdded == 1)
        let cold = ShelfStore(directory: root)
        #expect(cold.entry(source: key, id: "newer") == local)
        #expect(cold.entry(source: key, id: "book")?.page == 2)
        #expect(cold.folders.first?.items.count == 1 && cold.pictures.count == 1)
    }
}
