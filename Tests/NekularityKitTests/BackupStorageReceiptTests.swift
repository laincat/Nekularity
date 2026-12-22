import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Backup search and cookie commit receipts")
struct BackupStorageReceiptTests {
    private let url = URL(string: "https://fixture.invalid/")!
    private let expires: Int64 = 4_102_444_800_000
    private let script = """
    class ReceiptFixture extends ComicSource {
        name = "Receipt Fixture"
        key = "fixture"
        version = "1.0.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
    }
    """

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    private func library(_ root: URL, jars: CookieJars) throws -> SourceLibrary {
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "fixture")
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "fixture"), host: host)
        return SourceLibrary(core: core, fetch: { _ in Issue.record("Unexpected network"); return Data() }, cookieJars: jars)
    }

    private final class Fault: @unchecked Sendable {
        private let lock = NSLock()
        private var fail = false
        func failNext() { lock.withLock { fail = true } }
        func write(_ data: Data, to target: URL) throws {
            try lock.withLock {
                if fail { fail = false; throw CocoaError(.fileWriteOutOfSpace) }
                try data.write(to: target, options: .atomic)
            }
        }
    }

    @Test func failedSearchImportIsNotVisibleAndRetryUsesCurrentCapacity() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try library(root, jars: CookieJars(file: nil))
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        searches.add("Local")
        let initial = try Data(contentsOf: root.appending(path: "searches.json"))
        var plan = BackupPlan()
        plan.searchHistory = ["local", "https://fixture.invalid/?private", "  Alpha ", "ALPHA"]
            + (1...40).map { "word-\($0)" }
        searches.backupWriter = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        let result = await BackupImporter().apply(plan, library: lib, shelf: shelf, searches: searches)
        #expect(result.canRetry && result.searchesAdded == 0 && !result.storageFailures.isEmpty)
        #expect(searches.queries == ["Local"] && searches.lastError != nil)
        #expect(try Data(contentsOf: root.appending(path: "searches.json")) == initial)
        #expect(SearchHistoryStore(directory: root).queries == ["Local"])
        let failedAgain = await BackupImporter().retry(result, library: lib, shelf: shelf, searches: searches)
        #expect(failedAgain.canRetry && failedAgain.searchesAdded == 0)
        searches.backupWriter = nil
        searches.add("Newer")
        let retry = await BackupImporter().retry(failedAgain, library: lib, shelf: shelf, searches: searches)
        #expect(!retry.canRetry && retry.storageFailures.isEmpty && searches.lastError == nil)
        #expect(retry.searchesAdded == SearchHistoryStore.limit - 2)
        let cold = SearchHistoryStore(directory: root)
        #expect(cold.queries == ["Newer", "Local", "Alpha"] + (1...27).map { "word-\($0)" })
        #expect(!cold.queries.joined().contains("private"))
    }

    @Test func unchangedSearchAndUnselectedCookiesNeverInvokeWriters() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let jars = CookieJars(file: root.appending(path: "cookies.json"), writer: { _, _ in Issue.record("Cookie write") })
        let lib = try library(root, jars: jars)
        try await lib.install(script: script, origin: "test")
        let searches = SearchHistoryStore(directory: root)
        searches.add("Local")
        searches.backupWriter = { _, _ in Issue.record("Search write") }
        var plan = BackupPlan()
        plan.searchHistory = ["LOCAL", "https://fixture.invalid/path"]
        plan.cookies = [BackupCookie(name: "sid", value: "fixture", domain: "fixture.invalid", expires: expires)]
        plan.cookieTargets = ["fixture"]
        let result = await BackupImporter().apply(plan, library: lib, shelf: ShelfStore(), searches: searches)
        #expect(!result.canRetry && result.cookiesAdded == 0 && result.searchesAdded == 0)
        #expect(jars.header(partition: "comic:fixture", url: url) == nil)
        #expect(searches.queries == ["Local"])
    }

    @Test func cookieDataFailurePreservesDiskAndRetriesOnlyTheFailedPartition() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cookies.json")
        let fault = Fault()
        let jars = CookieJars(file: file, writer: { try fault.write($0, to: $1) })
        let lib = try library(root, jars: jars)
        try await lib.install(script: script, origin: "test")
        try await lib.install(script: script.replacingOccurrences(of: "ReceiptFixture", with: "AnotherFixture")
            .replacingOccurrences(of: "\"fixture\"", with: "\"other\""), origin: "test")
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        jars.store(partition: "comic:fixture", url: url, setCookieHeaders: ["sid=before; Max-Age=3600"])
        jars.store(partition: "video:fixture", url: url, setCookieHeaders: ["sid=video; Max-Age=3600"])
        var plan = BackupPlan()
        plan.cookies = [BackupCookie(name: "sid", value: "restored", domain: "fixture.invalid", expires: expires),
                        BackupCookie(name: "session", value: "temporary", domain: "fixture.invalid"),
                        BackupCookie(name: "dead", value: "expired", domain: "fixture.invalid", expires: 1000)]
        plan.cookieTargets = ["fixture", "other"]
        fault.failNext()
        let first = await BackupImporter().apply(plan, library: lib, shelf: shelf, searches: searches, jars: jars)
        #expect(first.canRetry && first.cookiesAdded == 2 && first.sessionCookiesAdded == 1)
        #expect(first.storageFailures.count == 1 && !first.storageFailures.joined().contains("restored"))
        #expect(jars.header(partition: "comic:fixture", url: url) == "sid=before")
        #expect(jars.header(partition: "comic:other", url: url)?.contains("sid=restored") == true)
        let partial = try JSONDecoder().decode([String: [CookieJars.Stored]].self, from: Data(contentsOf: file))
        #expect(partial["comic:fixture"]?.first?.value == "before")
        #expect(partial["comic:other"]?.map(\.value) == ["restored"])
        jars.store(partition: "comic:other", url: url, setCookieHeaders: ["sid=newer; Max-Age=3600"])
        let retry = await BackupImporter().retry(first, library: lib, shelf: shelf, searches: searches, jars: jars)
        #expect(!retry.canRetry && retry.cookiesAdded == 4 && retry.sessionCookiesAdded == 2)
        #expect(jars.header(partition: "comic:fixture", url: url)?.contains("session=temporary") == true)
        let cold = CookieJars(file: file)
        #expect(cold.header(partition: "comic:fixture", url: url) == "sid=restored")
        #expect(cold.header(partition: "comic:other", url: url) == "sid=newer")
        #expect(cold.header(partition: "video:fixture", url: url) == "sid=video")
        #expect(cold.header(partition: "fixture", url: url) == nil)
    }

    @Test func markerFailureKeepsCommittedDataAndRetriesCleanupWithoutRewritingCookies() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cookies.json")
        let fault = Fault()
        let jars = CookieJars(file: file, writer: { try fault.write($0, to: $1) })
        let lib = try library(root, jars: jars)
        try await lib.install(script: script, origin: "test")
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        jars.store(partition: "comic:removed", url: url, setCookieHeaders: ["sid=removed; Max-Age=3600"])
        try jars.beginRemoval("comic:removed")
        fault.failNext()
        #expect(throws: CocoaError.self) { try jars.finishRemoval("comic:removed", commit: true) }
        jars.markerWriter = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        var plan = BackupPlan()
        plan.cookies = [BackupCookie(name: "sid", value: "committed", domain: "fixture.invalid", expires: expires)]
        plan.cookieTargets = ["fixture"]
        let first = await BackupImporter().apply(plan, library: lib, shelf: shelf, searches: searches, jars: jars)
        #expect(first.canRetry && first.cookiesAdded == 1 && !first.storageFailures.isEmpty)
        #expect(jars.header(partition: "comic:fixture", url: url) == "sid=committed")
        let bytes = try Data(contentsOf: file)
        let saved = try JSONDecoder().decode([String: [CookieJars.Stored]].self, from: bytes)
        #expect(saved["comic:fixture"]?.first?.value == "committed" && saved["comic:removed"] == nil)
        // Reopen the exact persisted pair in a second fixture directory so
        // claiming its owner file does not fence off the original retry.
        let copy = root.appending(path: "reopened.json")
        try FileManager.default.copyItem(at: file, to: copy)
        try FileManager.default.copyItem(at: file.appendingPathExtension("revoked"), to: copy.appendingPathExtension("revoked"))
        let duringFailure = CookieJars(file: copy)
        #expect(duringFailure.header(partition: "comic:fixture", url: url) == "sid=committed")
        #expect(duringFailure.header(partition: "comic:removed", url: url) == nil)
        let writes = jars.diskWriteCount
        let failedAgain = await BackupImporter().retry(first, library: lib, shelf: shelf, searches: searches, jars: jars)
        #expect(failedAgain.canRetry && failedAgain.cookiesAdded == 1 && jars.diskWriteCount == writes)
        jars.markerWriter = nil
        let retried = await BackupImporter().retry(failedAgain, library: lib, shelf: shelf, searches: searches, jars: jars)
        #expect(!retried.canRetry && retried.cookiesAdded == 1 && retried.storageFailures.isEmpty)
        #expect(jars.diskWriteCount == writes)
        #expect(try Data(contentsOf: file) == bytes)
        let cold = CookieJars(file: file)
        #expect(cold.header(partition: "comic:fixture", url: url) == "sid=committed")
        #expect(cold.header(partition: "comic:removed", url: url) == nil)
    }

    @Test func oldCleanupCannotRemoveANewerDeletionMarkerOrChangeOtherFiles() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cookies.json")
        let fault = Fault()
        let jars = CookieJars(file: file, writer: { try fault.write($0, to: $1) })
        let retired = "comic:reused"
        jars.store(partition: retired, url: url, setCookieHeaders: ["sid=one; Max-Age=3600"])
        try jars.beginRemoval(retired)
        fault.failNext()
        #expect(throws: CocoaError.self) { try jars.finishRemoval(retired, commit: true) }
        jars.markerWriter = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        let receipt = try jars.restoreForBackup(source: "fixture", cookies: [
            WireCookie(name: "sid", value: "confirmed", domain: "fixture.invalid", expires: expires)
        ], generation: jars.generation("comic:fixture"))
        let stale = try #require(receipt.cleanup)
        jars.markerWriter = nil
        jars.availability(true, partition: retired)
        jars.store(partition: retired, url: url, setCookieHeaders: ["sid=two; Max-Age=3600"])
        try jars.beginRemoval(retired)
        fault.failNext()
        #expect(throws: CocoaError.self) { try jars.finishRemoval(retired, commit: true) }
        let marker = file.appendingPathExtension("revoked")
        let before = try Data(contentsOf: marker)
        let cookies = try Data(contentsOf: file)
        try jars.retryBackupCleanup(stale)
        #expect(try Data(contentsOf: marker) == before)
        #expect(try Data(contentsOf: file) == cookies)
        let cold = CookieJars(file: file)
        #expect(cold.header(partition: retired, url: url) == nil)
        #expect(cold.header(partition: "comic:fixture", url: url) == "sid=confirmed")
        #expect(throws: CancellationError.self) { try jars.retryBackupCleanup(stale) }
    }

    @Test func sessionOnlyRestoreNeverPersistsUnlessReplacingAnExistingPersistentRow() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cookies.json")
        let jars = CookieJars(file: file)
        let session = WireCookie(name: "sid", value: "temporary", domain: "fixture.invalid")
        let first = try jars.restoreForBackup(source: "fixture", cookies: [session], generation: 0)
        #expect(first.accepted == 1 && first.sessions == 1 && jars.diskWriteCount == 0)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        jars.store(partition: "comic:fixture", url: url, setCookieHeaders: ["sid=persistent; Max-Age=3600"])
        #expect(jars.diskWriteCount == 1)
        let replacement = try jars.restoreForBackup(source: "fixture", cookies: [session], generation: 0)
        #expect(replacement.sessions == 1 && jars.diskWriteCount == 2)
        #expect(jars.header(partition: "comic:fixture", url: url) == "sid=temporary")
        #expect(CookieJars(file: file).header(partition: "comic:fixture", url: url) == nil)
    }

    @Test func unselectedRetryDoesNotWriteCookiesAndExpiryIsRechecked() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cookies.json")
        let fault = Fault()
        let jars = CookieJars(file: file, writer: { try fault.write($0, to: $1) })
        let lib = try library(root, jars: jars)
        try await lib.install(script: script, origin: "test")
        let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
        var plan = BackupPlan()
        plan.cookies = [BackupCookie(name: "sid", value: "valid", domain: "fixture.invalid", expires: expires),
                        BackupCookie(name: "dead", value: "never", domain: "fixture.invalid", expires: 1000)]
        plan.cookieTargets = ["fixture", "fixture"]
        fault.failNext()
        let first = await BackupImporter().apply(plan, library: lib, shelf: shelf, searches: searches, jars: jars)
        let skipped = await BackupImporter().retry(first, library: lib, shelf: shelf, searches: searches, jars: nil)
        #expect(skipped.canRetry && skipped.cookiesAdded == 0 && jars.diskWriteCount == 0)
        #expect(jars.header(partition: "comic:fixture", url: url) == nil)
        let retried = await BackupImporter().retry(skipped, library: lib, shelf: shelf, searches: searches, jars: jars)
        #expect(!retried.canRetry && retried.cookiesAdded == 1 && jars.diskWriteCount == 1)
        #expect(CookieJars(file: file).header(partition: "comic:fixture", url: url) == "sid=valid")
    }

    @Test func retryAfterRemovalOrOwnershipChangeNeverReintroducesOldCredentials() async throws {
        for replaceOwner in [false, true] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appending(path: "cookies.json")
            let fault = Fault()
            let jars = CookieJars(file: file, writer: { try fault.write($0, to: $1) })
            let lib = try library(root, jars: jars)
            try await lib.install(script: script, origin: "test")
            let shelf = ShelfStore(directory: root), searches = SearchHistoryStore(directory: root)
            var plan = BackupPlan()
            plan.cookies = [BackupCookie(name: "sid", value: "stale", domain: "fixture.invalid", expires: expires)]
            plan.cookieTargets = ["fixture"]
            fault.failNext()
            let failed = await BackupImporter().apply(plan, library: lib, shelf: shelf, searches: searches, jars: jars)
            #expect(failed.canRetry && failed.cookiesAdded == 0)
            if replaceOwner {
                let other = CookieJars(file: file)
                other.store(partition: "comic:fixture", url: url, setCookieHeaders: ["sid=new; Max-Age=3600"])
            } else {
                try await lib.remove("fixture")
                try await lib.install(script: script, origin: "test")
            }
            let retry = await BackupImporter().retry(failed, library: lib, shelf: shelf, searches: searches, jars: jars)
            #expect(retry.cookiesAdded == 0 && !retry.storageFailures.isEmpty)
            let cold = CookieJars(file: file)
            #expect(cold.header(partition: "comic:fixture", url: url) == (replaceOwner ? "sid=new" : nil))
        }
    }
}
