import Foundation

/// Writes a Core-made restore plan into this client's own stores.
///
/// Core does the reading: `ReadBackup`/`PlanBackup` unwind the archive, its
/// sqlite tables and the source type hashes, so nothing here parses a
/// `.venera` file. This step installs sources through the normal flow and
/// merges the rows, which leaves newer local positions alone.
@MainActor
public struct BackupImporter {
    /// Retry state is private to this import and its original environment.
    /// Keep the fields that failed, never the successfully restored values.
    fileprivate struct Values: Sendable {
        let source: PluginRecord
        let generation: Int
        var fields: OrderedObject
    }

    fileprivate struct ShelfWrites: Sendable {
        var history = Set<ShelfHistory>()
        var folders = Set<String>()
        var favourites: [String: Set<ShelfComic>] = [:]
        var pages = Set<KeptPage>()
    }

    public struct Result: Sendable {
        public var sourcesInstalled = 0
        /// Values written back into their bucket (data or settings).
        public var valuesRestored = 0
        /// "key: reason", so a partial import says what it skipped.
        public var sourcesFailed: [String] = []
        public var historyAdded = 0
        public var favouritesAdded = 0
        public var foldersCreated = 0
        public var searchesAdded = 0
        /// Kept pages restored onto the shelf, and kept pictures this client
        /// could not place (no source, or no page inside).
        public var pagesAdded = 0
        /// Pages already on the shelf, with a local copy at least as new.
        public var pagesAlreadyKept = 0
        /// Kept pictures this restore could not place, and pages it could not
        /// read at all.
        public var picturesSkipped = 0
        public var pagesSkipped = 0
        /// Rows that need a source the backup did not carry a script for.
        public var pendingRows = 0
        /// Cookie rows written into source partitions. Zero unless the import
        /// asked for cookies; the old app had one jar and this client has none.
        public var cookiesAdded = 0
        /// Included in cookiesAdded. Session cookies never go to disk.
        public fileprivate(set) var sessionCookiesAdded = 0
        public fileprivate(set) var valueFailures: [String] = []
        public fileprivate(set) var storageFailures: [String] = []
        public var failures: [String] { sourcesFailed + valueFailures + storageFailures }
        public var canRetry: Bool {
            remaining.sources?.isEmpty == false || !values.isEmpty || shelfWrites != nil
                || remaining.searchHistory?.isEmpty == false || !cookieGenerations.isEmpty || cookieCleanup != nil
        }

        fileprivate var cookieGenerations: [String: Int] = [:]
        fileprivate var cookieCleanup: CookieJars.BackupCleanup?
        fileprivate var owners: [ObjectIdentifier] = []
        fileprivate var remaining = BackupPlan()
        fileprivate var values: [Values] = []
        fileprivate var shelfWrites: ShelfWrites?
    }

    private var declarations: (@MainActor (SourceLibrary, String) async throws -> Set<String>)?
    private var beforeValueWrite: (@MainActor (String, String) throws -> Void)?

    public init() {}

    init(declarations: @escaping @MainActor (SourceLibrary, String) async throws -> Set<String>) {
        self.declarations = declarations
    }

    init(beforeValueWrite: @escaping @MainActor (String, String) throws -> Void) {
        self.beforeValueWrite = beforeValueWrite
    }

    public func apply(
        _ plan: BackupPlan,
        library: SourceLibrary,
        shelf: ShelfStore,
        searches: SearchHistoryStore,
        jars: CookieJars? = nil,
        progress: (@MainActor (String) -> Void)? = nil
    ) async -> Result {
        var out = Result()
        out.owners = [ObjectIdentifier(library), ObjectIdentifier(shelf), ObjectIdentifier(searches)]
        out.pendingRows = plan.pending?.rowCount ?? 0
        return await run(plan, previous: out, library: library, shelf: shelf, searches: searches,
                         jars: jars, progress: progress)
    }

    /// Counts are cumulative. A retry does not reapply the original archive.
    public func retry(_ previous: Result, library: SourceLibrary, shelf: ShelfStore,
                      searches: SearchHistoryStore, jars: CookieJars? = nil,
                      progress: (@MainActor (String) -> Void)? = nil) async -> Result {
        guard previous.canRetry else { return previous }
        guard previous.owners == [ObjectIdentifier(library), ObjectIdentifier(shelf), ObjectIdentifier(searches)] else {
            var refused = previous
            refused.storageFailures = ["环境已更换，未重试。请回到原环境重新选择备份。"]
            return refused
        }
        return await run(previous.remaining, previous: previous, library: library, shelf: shelf,
                         searches: searches, jars: jars, progress: progress)
    }

    private func run(_ plan: BackupPlan, previous: Result, library: SourceLibrary, shelf: ShelfStore,
                     searches: SearchHistoryStore, jars: CookieJars?,
                     progress: (@MainActor (String) -> Void)?) async -> Result {
        var out = previous
        out.remaining = BackupPlan()
        out.sourcesFailed = []
        out.storageFailures = []
        out.valueFailures = []
        out.values = []
        // Capture target generations before source installation or declarations
        // suspend. A removed/reinstalled source cannot inherit an old retry.
        var expected = previous.cookieGenerations
        if jars != nil, plan.cookies?.isEmpty == false {
            for key in plan.cookieTargets ?? [] where expected[key] == nil {
                expected[key] = library.core.host.cookies.generation(CookiePartition.comic(key))
            }
        }
        var pending = previous.values
        var failedInstalls: [BackupSource] = []
        var excludedTargets = Set<String>()
        let installedKeys = Set(library.sources.map(\.key))
        if let retrying = previous.remaining.sources {
            for entry in retrying where installedKeys.contains(entry.key) {
                excludedTargets.insert(entry.key)
                out.valueFailures.append("\(entry.key) 已由其他操作安装，未覆盖源数据或登录状态。")
            }
        }
        let installable = (plan.sources ?? []).filter { entry in
            !(entry.script ?? "").isEmpty && !installedKeys.contains(entry.key)
        }
        for (index, entry) in installable.enumerated() {
            guard let script = entry.script, !script.isEmpty else { continue }
            if library.sources.contains(where: { $0.key == entry.key }) { continue }
            progress?("正在安装源 \(index + 1)/\(installable.count):\(entry.key)")
            do {
                let installed = try await library.install(script: script, origin: "backup")
                out.sourcesInstalled += 1
                guard installed.key == entry.key, installed.isComic else {
                    excludedTargets.insert(entry.key)
                    excludedTargets.insert(installed.key)
                    out.valueFailures.append("\(entry.key) 的脚本标识不一致，未恢复源数据或登录状态。")
                    continue
                }
                guard let data = entry.data, data != .null else { continue }
                guard case .object(let fields) = data else {
                    out.valueFailures.append("\(entry.key) 的源数据格式无效，未写入。")
                    continue
                }
                if !fields.entries.isEmpty {
                    let generation = library.core.host.cookies.generation(CookiePartition.comic(entry.key))
                    let source = library.sources.first { $0.key == entry.key && $0.isComic } ?? installed
                    pending.append(Values(source: source, generation: generation, fields: fields))
                }
            } catch {
                out.sourcesFailed.append("\(entry.key) 安装失败，\(error.localizedDescription)")
                failedInstalls.append(entry)
            }
        }
        if !failedInstalls.isEmpty { out.remaining.sources = failedInstalls }
        for values in pending {
            progress?("正在恢复源数据 · \(values.source.key)")
            await restoreValues(values, library: library, result: &out)
        }

        if previous.shelfWrites != nil {
            shelf.flush()
        } else if plan.history?.isEmpty == false || plan.folders?.isEmpty == false || plan.imageFavorites?.isEmpty == false {
            progress?("正在合并阅读历史与收藏")
            mergeShelf(plan, shelf: shelf, result: &out)
        }
        if let writes = out.shelfWrites {
            if shelf.hasPendingWrites {
                out.storageFailures.append("书架尚未写入，阅读历史、收藏夹和收藏页可重试保存。")
            } else {
                out.historyAdded += shelf.history.filter { writes.history.contains($0) }.count
                out.foldersCreated += shelf.folders.filter { writes.folders.contains($0.name) }.count
                for folder in shelf.folders {
                    guard let added = writes.favourites[folder.name] else { continue }
                    out.favouritesAdded += folder.items.filter { added.contains($0) }.count
                }
                out.pagesAdded += shelf.pictures.filter { writes.pages.contains($0) }.count
                out.shelfWrites = nil
            }
        }
        if let queries = plan.searchHistory, !queries.isEmpty {
            let receipt = searches.mergeForBackup(queries)
            out.searchesAdded += receipt.saved
            if !receipt.retry.isEmpty {
                out.remaining.searchHistory = receipt.retry
                out.storageFailures.append("搜索记录未能写入，可重试保存 \(receipt.retry.count) 条。")
            }
        }
        if let jars, !expected.isEmpty || out.cookieCleanup != nil {
            guard jars === library.core.host.cookies else {
                out.storageFailures.append("登录状态的目标环境不匹配，未写入。")
                out.cookieGenerations = expected
                out.remaining.cookies = plan.cookies
                out.remaining.cookieTargets = plan.cookieTargets
                return out
            }
            progress?("正在写入登录状态")
            restoreLogin(plan, jars: jars, expected: expected,
                         present: Set(library.sources.map(\.key)).subtracting(excludedTargets),
                         waiting: Set(failedInstalls.map(\.key)), result: &out)
        } else if !previous.cookieGenerations.isEmpty || previous.cookieCleanup != nil {
            out.remaining.cookies = plan.cookies
            out.remaining.cookieTargets = plan.cookieTargets
            out.storageFailures.append("未勾选恢复登录状态，未重试登录相关项目。")
        }
        return out
    }

    private func restoreLogin(_ plan: BackupPlan, jars: CookieJars, expected: [String: Int],
                              present: Set<String>, waiting: Set<String>, result out: inout Result) {
        if let cleanup = out.cookieCleanup {
            do {
                try jars.retryBackupCleanup(cleanup)
                out.cookieCleanup = nil
            } catch is CancellationError {
                out.cookieCleanup = nil
                out.storageFailures.append("登录状态存储已更换，未清理旧记录。")
            } catch { /* Report once below if cleanup is still pending. */ }
        }
        out.cookieGenerations = [:]
        let wire = Self.wireCookies(plan.cookies ?? [])
        var seen = Set<String>()
        for key in plan.cookieTargets ?? [] {
            guard seen.insert(key).inserted, let generation = expected[key] else { continue }
            if waiting.contains(key) {
                out.cookieGenerations[key] = generation
                continue
            }
            guard present.contains(key) else {
                out.storageFailures.append("\(key) 来源不可用，未写入登录状态。")
                continue
            }
            do {
                let receipt = try jars.restoreForBackup(source: key, cookies: wire, generation: generation)
                out.cookiesAdded += receipt.accepted
                out.sessionCookiesAdded += receipt.sessions
                // Each complete jar write also attempts all outstanding committed
                // removal markers. A later success can finish earlier cleanup.
                if receipt.wroteSnapshot { out.cookieCleanup = receipt.cleanup }
            } catch is CancellationError {
                out.storageFailures.append("\(key) 的来源或存储已变更，未写入登录状态。")
            } catch {
                out.cookieGenerations[key] = generation
                out.storageFailures.append("\(key) 的登录状态写入失败，可重试。")
            }
        }
        if !out.cookieGenerations.isEmpty {
            out.remaining.cookies = plan.cookies
            out.remaining.cookieTargets = plan.cookieTargets?.filter { out.cookieGenerations[$0] != nil }
        }
        if out.cookieCleanup != nil {
            out.storageFailures.append("登录状态已保存，旧撤销记录清理失败。重试此项不会再次写入已保存的登录状态。")
        }
    }

    private func mergeShelf(_ plan: BackupPlan, shelf: ShelfStore, result out: inout Result) {
        let mapped = Self.keptPages(from: plan)
        out.picturesSkipped = mapped.picturesSkipped
        out.pagesSkipped = mapped.pagesSkipped
        var writes = ShelfWrites()
        shelf.performBatch {
            for item in plan.history ?? [] {
                guard let key = item.sourceKey, !key.isEmpty, !item.id.isEmpty else { continue }
                let comic = ShelfComic(source: key, id: item.id, title: item.title,
                                       author: item.subtitle, cover: item.cover)
                let entry = ShelfHistory(comic: comic,
                                         chapter: nil,
                                         chapterIndex: Int(item.ep),
                                         page: item.page > 0 ? Int(item.page) : nil,
                                         percent: nil,
                                         time: Int(item.time / 1000))
                if shelf.merge(entry) { writes.history.insert(entry) }
            }

            for folder in plan.folders ?? [] {
                let known = shelf.folderNames().contains(folder.name)
                if !known, !folder.name.isEmpty {
                    shelf.createFolder(folder.name)
                    writes.folders.insert(folder.name.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                for item in folder.items {
                    guard let key = item.sourceKey, !key.isEmpty, !item.id.isEmpty else { continue }
                    let comic = ShelfComic(source: key, id: item.id, title: item.name,
                                           author: item.author, cover: item.cover)
                    if shelf.add(comic, to: folder.name) {
                        let name = folder.name.isEmpty ? ShelfStore.defaultFolder : folder.name
                        writes.favourites[name, default: []].insert(comic)
                    }
                }
            }

            // Kept pages are references to the source's images, which this client
            // can store now, so a restore keeps them instead of counting them.
            for entry in mapped.pages {
                if shelf.merge(entry) {
                    writes.pages.insert(entry)
                } else {
                    // Already on the shelf, with a local copy at least as new.
                    out.pagesAlreadyKept += 1
                }
            }
        }

        out.shelfWrites = writes
    }

    /// A successful empty declaration is meaningful. A failed lookup is never
    /// permission to put all fields into the data bucket.
    private func restoreValues(_ values: Values, library: SourceLibrary, result: inout Result) async {
        let key = values.source.key
        let jars = library.core.host.cookies
        func current() -> Bool {
            library.sources.contains(values.source) && jars.isCurrentOwner()
                && jars.generation(CookiePartition.comic(key)) == values.generation
        }
        let declared: Set<String>
        do {
            guard current() else { throw CancellationError() }
            try Task.checkCancellation()
            if let declarations { declared = try await declarations(library, key) }
            else { declared = Set(try await library.core.settings(key: key).map(\.key)) }
            try Task.checkCancellation()
            guard current() else { throw CancellationError() }
        } catch {
            result.valueFailures.append("\(key) 无法确认当前源的设置声明，\(values.fields.entries.count) 项均未写入。")
            result.values.append(values)
            return
        }
        let store = library.core.host.store
        var failed = OrderedObject()
        for (name, value) in values.fields.entries {
            let setting = declared.contains(name)
            do {
                try beforeValueWrite?(key, name)
                if setting { try store.saveSetting(key: key, settingKey: name, json: value.jsonText) }
                else { try store.saveData(key: key, dataKey: name, json: value.jsonText) }
                result.valuesRestored += 1
            } catch {
                failed.entries.append((name, value))
                result.valueFailures.append("\(key) 的\(setting ? "设置" : "数据")项「\(name)」未能写入。")
            }
        }
        if !failed.entries.isEmpty {
            var retry = values
            retry.fields = failed
            result.values.append(retry)
        }
    }

    /// Without targets nothing is written: a restore must not invent a shared jar.
    public nonisolated static func restoreCookies(_ plan: BackupPlan, jars: CookieJars) -> Int {
        guard let cookies = plan.cookies, !cookies.isEmpty else { return 0 }
        guard let targets = plan.cookieTargets, !targets.isEmpty else { return 0 }
        let wire = wireCookies(cookies)
        var written = 0
        for target in targets {
            // The plan names sources; the jar adds the partition prefix itself.
            written += jars.restore(source: target, cookies: wire)
        }
        return written
    }

    private nonisolated static func wireCookies(_ cookies: [BackupCookie]) -> [WireCookie] {
        cookies.map {
            WireCookie(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path,
                       expires: $0.expires, secure: $0.secure, httpOnly: $0.httpOnly)
        }
    }

    /// The kept pages a backup carries, in the official shape:
    /// `episodes[].imageFavorites[].{page,imageKey,eid,ep}`.
    ///
    /// Split out from `apply` so the mapping itself can be tested: it is the
    /// part where a wrong key would silently restore nothing.
    /// `nonisolated` because it reads the plan and returns values: a test can
    /// call it without hopping to the main actor, and so can a background
    /// import.
    public nonisolated static func keptPages(from plan: BackupPlan) -> (pages: [KeptPage], picturesSkipped: Int, pagesSkipped: Int) {
        var pages: [KeptPage] = []
        var picturesSkipped = 0
        var pagesSkipped = 0
        for picture in plan.imageFavorites ?? [] {
            // A picture whose source Core could not resolve is not lost; it
            // stays in the backup and can be restored once the source exists.
            guard let key = picture.sourceKey, !key.isEmpty, !picture.id.isEmpty else {
                picturesSkipped += 1
                pagesSkipped += picture.keptPages
                continue
            }
            var seen = 0
            for episode in picture.episodes?.array ?? [] {
                let chapterID = episode["eid"]?.stringValue ?? ""
                let chapterIndex = Int(episode["ep"]?.stringValue ?? "") ?? 0
                let chapterName = episode["epName"]?.stringValue
                for mark in episode["imageFavorites"]?.array ?? [] {
                    seen += 1
                    guard let url = mark["imageKey"]?.stringValue, !url.isEmpty,
                          let page = Int(mark["page"]?.stringValue ?? "") else {
                        pagesSkipped += 1
                        continue
                    }
                    pages.append(KeptPage(source: key, comicID: picture.id, comicTitle: picture.title,
                                          chapterID: chapterID, chapterIndex: chapterIndex,
                                          chapterName: chapterName, page: page, url: url,
                                          time: Int((picture.time ?? 0) / 1000)))
                }
            }
            if seen == 0 { picturesSkipped += 1 }
        }
        return (pages, picturesSkipped, pagesSkipped)
    }
}
