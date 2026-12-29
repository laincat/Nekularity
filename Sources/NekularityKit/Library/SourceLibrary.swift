import Foundation
import Observation

/// Installed comic sources and the indexes they come from.
///
/// Every change to the installed set runs through a serialized commit path that
/// writes `plugins.json` before cleaning up side state and rolls Core back if
/// persistence fails, so memory and disk never diverge into a half-updated state.
@MainActor @Observable
public final class SourceLibrary {
    public private(set) var sources: [PluginRecord] = []
    /// Restore failures from the last launch: key → error.
    public private(set) var restoreFailures: [String: String] = [:]

    @ObservationIgnored public let core: CoreClient
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> Data
    @ObservationIgnored private let subscriptionOwner = UUID()
    @ObservationIgnored private var mutating = false
    @ObservationIgnored private var mutationWaiters: [CheckedContinuation<Void, Never>] = []
    /// Optional persistence override for tests simulating disk write failures.
    @ObservationIgnored var recordsWriter: (@Sendable (String) throws -> Void)?
    /// Inject a bridge failure during rollback in tests. The mutation lock also
    /// protects this queue, so no later writer can commit a rejected insert.
    @ObservationIgnored var undoInsert: (@Sendable (String) async throws -> Void)?
    @ObservationIgnored private var pendingRemovals: Set<String> = []

    /// `fetch` downloads index and script files. It is separate from the
    /// source transport: these requests carry no source cookies.
    /// The jars sources' cookies live in. Optional so a test can build a library
    /// without storage; a backup restore is the only thing that writes to them
    /// from here, and it does nothing when they are absent.
    public let cookieJars: CookieJars?

    public init(core: CoreClient, fetch: SubscriptionIndexLoader.Fetch? = nil, cookieJars: CookieJars? = nil) {
        self.core = core
        self.fetch = fetch ?? Self.makePlainFetch()
        self.cookieJars = cookieJars
    }

    public var comicSources: [PluginRecord] { sources.filter(\.isComic) }
    public var novelSources: [PluginRecord] { sources.filter(\.isNovel) }
    public var videoSources: [PluginRecord] { sources.filter(\.isVideo) }

    /// Restores persisted sources. Call once at launch.
    public func restore() async {
        try? await withMutation {
            if let json = core.host.store.loadRecordsJSON() {
                restoreFailures = (try? await core.restore(recordsJSON: json)) ?? [:]
            }
            await reloadSources()
        }
    }

    private func availability(_ record: PluginRecord, enabled: Bool, clear: Bool = false) {
        let partition = record.isVideo ? CookiePartition.video(record.key) : CookiePartition.comic(record.key)
        core.host.transport.sourceAvailability(enabled, partition: partition, clear: clear)
    }

    public func refresh() async {
        // Never publish Core's provisional records while a writer is saving or rolling back.
        try? await withMutation { await reloadSources() }
    }

    private func reloadSources() async {
        guard let records = try? await core.plugins() else { return }
        let installed = Set(records.map { $0.isVideo ? CookiePartition.video($0.key) : CookiePartition.comic($0.key) })
        core.host.cookies.reconcilePrepared(installed: installed)
        for record in records { availability(record, enabled: record.enabled) }
        sources = records
    }

    /// Installs a script given as text (paste or file import).
    @discardableResult
    public func install(script: String, origin: String) async throws -> PluginRecord {
        try await install(type: PluginRecord.comicType, script: script, origin: origin)
    }

    /// Installs a script of an explicit Core plugin type (`comic`, `novel-js`,
    /// `video-js`, `kazumi-rule`).
    @discardableResult
    public func install(type: String, script: String, origin: String, sha256: String = "") async throws -> PluginRecord {
        try await commitInstall(mode: .script(type: type, sha256: sha256), body: script, origin: origin, indexURL: "")
    }

    /// Installs a `novel-js` script given as text.
    @discardableResult
    public func installNovel(script: String, origin: String, sha256: String = "") async throws -> PluginRecord {
        try await install(type: PluginRecord.novelJSType, script: script, origin: origin, sha256: sha256)
    }

    /// Downloads and installs a comic script from url, updating the source when
    /// its key is already installed.
    @discardableResult
    public func install(from url: URL, indexURL: URL? = nil) async throws -> PluginRecord {
        try await install(type: PluginRecord.comicType, from: url, indexURL: indexURL)
    }

    /// Downloads and installs a plugin of an explicit Core type from url,
    /// updating the source when its key is already installed.
    @discardableResult
    public func install(type: String, from url: URL, indexURL: URL? = nil, sha256: String = "") async throws -> PluginRecord {
        let body = try await text(url)
        return try await commitInstall(mode: .url(type: type, sha256: sha256), body: body, origin: url.absoluteString,
                                       indexURL: indexURL?.absoluteString ?? "")
    }

    /// Downloads and installs a `novel-js` script from url, updating an
    /// already-installed source with the same key.
    @discardableResult
    public func installNovel(from url: URL, indexURL: URL? = nil, sha256: String = "") async throws -> PluginRecord {
        try await install(type: PluginRecord.novelJSType, from: url, indexURL: indexURL, sha256: sha256)
    }

    /// Installs or updates the entry of an index.
    @discardableResult
    public func install(entry: IndexEntry, indexURL: URL) async throws -> PluginRecord {
        guard let url = URL(string: entry.url) else { throw CoreError("invalid script URL \(entry.url)") }
        let body = try await text(url)
        return try await commitInstall(mode: .indexEntry(entry, indexURL), body: body,
                                       origin: url.absoluteString, indexURL: indexURL.absoluteString)
    }

    /// Owned by one add sheet. No global cache, persisted index or reference back to the library.
    public struct SubscriptionPage: Sendable {
        public let listing: SubscriptionListing
        fileprivate let owner: UUID
        fileprivate let feeds: [SubscriptionFeed]
        fileprivate let documents: [Int: SubscriptionIndexLoader.Document]
    }

    public func owns(_ page: SubscriptionPage, for feeds: [SubscriptionFeed]) -> Bool {
        page.owner == subscriptionOwner && page.feeds == feeds && core.host.cookies.isCurrentOwner()
    }

    /// An explicit read always fetches. After installation, replay only the same
    /// inputs against committed state, without waiting for any network operation.
    public func subscriptionPage(_ feeds: [SubscriptionFeed], reusing page: SubscriptionPage? = nil) async throws -> SubscriptionPage {
        try Task.checkCancellation()
        guard core.host.cookies.isCurrentOwner() else { throw CancellationError() }
        guard feeds.count <= 4 else { throw CoreError("最多可读取四份订阅") }
        let loader = SubscriptionIndexLoader(fetch: fetch,
            compare: { [core] text, url in try await core.compareComicIndex(text, indexURL: url.absoluteString) },
            parseVideo: { [core] text, url in try await core.parseVideoIndex(text, indexURL: url.absoluteString) })
        let result: (listing: SubscriptionListing, snapshot: [Int: SubscriptionIndexLoader.Document])
        if let page {
            guard owns(page, for: feeds) else { throw CancellationError() }
            result = try await withMutation {
                try Task.checkCancellation()
                return await loader.read(feeds, installed: sources, replay: page.documents)
            }
        } else {
            result = await loader.read(feeds, installed: sources)
        }
        try Task.checkCancellation()
        guard core.host.cookies.isCurrentOwner() else { throw CancellationError() }
        return SubscriptionPage(listing: result.listing, owner: subscriptionOwner, feeds: feeds,
                                documents: page?.documents ?? result.snapshot)
    }

    /// Downloads at most four scripts while the preceding four commit. Only the
    /// writer touches Core. Progress counts settled rows, including failures.
    public func installSubscriptions(_ rows: [SubscriptionListing.Row],
                                     progress: @MainActor (Int, String?) -> Void) async {
        let width = 4
        // Capture provenance before the first suspension. A user may install a
        // different script at the same key and version while a download is in flight.
        let compared = sources
        var pending = rows[...]
        var ready: [Download] = []
        while !pending.isEmpty || !ready.isEmpty {
            guard !Task.isCancelled, core.host.cookies.isCurrentOwner() else { return }
            let window = pending.prefix(width)
            pending = pending.dropFirst(window.count)
            async let next = Self.download(window, fetch: fetch)
            var remaining = ready[...]
            while let first = remaining.first {
                guard !Task.isCancelled, core.host.cookies.isCurrentOwner() else { return }
                // Only fresh comic entries are insert-only in Core. Updates need
                // their own rollback snapshot and videos require a digest and key check.
                let inserts = remaining.prefix { $0.row.kind == .comic && $0.row.status == "new" }
                if !inserts.isEmpty {
                    let results: [String?]
                    do { results = try await commitNewComics(inserts) }
                    catch { results = Array(repeating: CoreError.readable(error.localizedDescription), count: inserts.count) }
                    for (item, error) in zip(inserts, results) { progress(item.position + 1, error) }
                    guard results.count == inserts.count else { return }
                    remaining = remaining.dropFirst(inserts.count)
                } else {
                    do {
                        let row = first.row
                        let script = try first.script.get()
                        let mode: InstallMode = row.kind == .comic ? .indexEntry(row.entry, script.index)
                            : .collectionEntry(type: row.pluginType, expectedKey: row.key, sha256: row.sha256 ?? "")
                        let prior = compared.first { $0.key == row.key }
                        _ = try await commitInstall(mode: mode, body: script.body, origin: script.url.absoluteString,
                                                    indexURL: script.index.absoluteString, selection: (row, prior))
                        progress(first.position + 1, nil)
                    } catch {
                        guard !Task.isCancelled, core.host.cookies.isCurrentOwner() else { return }
                        progress(first.position + 1, CoreError.readable(error.localizedDescription))
                    }
                    remaining = remaining.dropFirst()
                }
            }
            ready = await next
        }
    }

    private struct Download: Sendable {
        let position: Int
        let row: SubscriptionListing.Row
        let script: Result<(url: URL, index: URL, body: String), Error>
    }

    private nonisolated static func download(_ rows: ArraySlice<SubscriptionListing.Row>,
                                             fetch: @escaping SubscriptionIndexLoader.Fetch) async -> [Download] {
        await withTaskGroup(of: Download.self) { group in
            for position in rows.indices {
                let row = rows[position]
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        guard row.isInstallable, !row.key.isEmpty else { throw CoreError("此项不可安装") }
                        guard let index = URL(string: row.indexURL) else { throw CoreError("订阅地址无效") }
                        guard let url = URL(string: row.url) else { throw CoreError("脚本地址无效") }
                        let data = try await fetch(url)
                        guard let body = String(data: data, encoding: .utf8) else { throw CoreError("脚本不是 UTF-8 文本") }
                        return Download(position: position, row: row, script: .success((url, index, body)))
                    } catch {
                        return Download(position: position, row: row, script: .failure(error))
                    }
                }
            }
            var result: [Download] = []
            for await item in group { result.append(item) }
            return result.sorted { $0.position < $1.position }
        }
    }

    private func commitNewComics(_ items: ArraySlice<Download>) async throws -> [String?] {
        try await withMutation {
            var outcomes: [String?] = []
            var inserted: [(offset: Int, key: String)] = []
            for item in items {
                guard !Task.isCancelled, core.host.cookies.isCurrentOwner() else { break }
                do {
                    let script = try item.script.get()
                    if let digest = item.row.sha256, !digest.isEmpty {
                        let bytes = Data(script.body.utf8)
                        try await core.verifySourceArtifact(.init(url: item.row.url, sha256: digest, bytes: Int64(bytes.count)),
                                                            data: bytes)
                        guard !Task.isCancelled, core.host.cookies.isCurrentOwner() else { break }
                    }
                    // This Core operation rejects a taken key, including one installed
                    // since comparison. Never turn a duplicate into a replacement.
                    let record = try await core.installComicEntry(item.row.entry, body: script.body, indexURL: script.index)
                    inserted.append((outcomes.count, record.key))
                    outcomes.append(nil)
                } catch {
                    if Task.isCancelled { break }
                    outcomes.append(CoreError.readable(error.localizedDescription))
                }
            }
            // A failed atomic write leaves the previous file intact. Unwind the
            // newest insert and retry the shorter prefix without rerunning scripts.
            // Even a cancelled task must finish saving or undo every accepted row.
            while let last = inserted.last {
                do {
                    try await persistRecords(requireOwner: true)
                    await reloadSources()
                    break
                } catch {
                    outcomes[last.offset] = CoreError.readable(error.localizedDescription)
                    inserted.removeLast()
                    pendingRemovals.insert(last.key)
                    do { try await finishRemovals() }
                    catch {
                        // Nothing in the unsaved prefix can be acknowledged if Core
                        // still contains the rejected tail. Keep the last disk image.
                        for item in inserted {
                            pendingRemovals.insert(item.key)
                            outcomes[item.offset] = CoreError.readable(error.localizedDescription)
                        }
                        outcomes[last.offset] = CoreError.readable(error.localizedDescription)
                        break
                    }
                }
            }
            return outcomes
        }
    }

    /// Parses a shared source collection JSON document through Core using the
    /// client's declared capabilities (including `novel-source.js`).
    public func parseCollection(
        _ data: String,
        sourceURL: URL,
        platform: String = "ios",
        capabilities: [String] = SourceCollection.defaultCapabilities
    ) async throws -> SourceCollectionCheck {
        try await core.parseSourceCollection(
            data,
            sourceURL: sourceURL.absoluteString,
            platform: platform,
            capabilities: capabilities
        )
    }

    /// Downloads and parses a shared source collection from `url`.
    public func loadCollection(
        _ url: URL,
        platform: String = "ios",
        capabilities: [String] = SourceCollection.defaultCapabilities
    ) async throws -> SourceCollectionCheck {
        try await parseCollection(try await text(url), sourceURL: url, platform: platform, capabilities: capabilities)
    }

    /// Downloads, verifies and installs one compatible entry from a shared
    /// source collection (including `novel-source.js` entries).
    @discardableResult
    public func install(
        collectionEntry entry: SourceCollection.Entry,
        from collectionURL: URL,
        platform: String = "ios",
        capabilities: [String] = SourceCollection.defaultCapabilities
    ) async throws -> PluginRecord {
        let compat = entry.compatibility(platform: platform, capabilities: capabilities)
        guard compat.compatible else {
            throw CoreError("collection entry \(entry.id) is incompatible: missing \(compat.missing.joined(separator: ", "))")
        }
        guard entry.status != "planned", let artifact = entry.artifact else {
            throw CoreError("collection entry \(entry.id) has no installable artifact")
        }
        guard let pluginType = entry.pluginType else {
            throw CoreError("collection entry \(entry.id) uses unsupported kind \(entry.kind)")
        }
        guard let artifactURL = URL(string: artifact.url) else {
            throw CoreError("invalid artifact URL \(artifact.url)")
        }
        let data = try await fetch(artifactURL)
        try await core.verifySourceArtifact(artifact, data: data)
        guard let body = String(data: data, encoding: .utf8) else {
            throw CoreError("\(artifactURL.lastPathComponent) is not UTF-8 text")
        }
        return try await commitInstall(
            mode: .collectionEntry(type: pluginType, expectedKey: entry.key, sha256: artifact.sha256),
            body: body,
            origin: artifactURL.absoluteString,
            indexURL: collectionURL.absoluteString
        )
    }

    private enum InstallMode {
        case script(type: String, sha256: String)
        case url(type: String, sha256: String)
        case indexEntry(IndexEntry, URL)
        case collectionEntry(type: String, expectedKey: String?, sha256: String)
    }

    /// Serialized single-item path, also used for subscription updates and video entries.
    private func commitInstall(mode: InstallMode, body: String, origin: String, indexURL: String,
                               selection: (row: SubscriptionListing.Row, prior: PluginRecord?)? = nil) async throws -> PluginRecord {
        try await withMutation {
            let installed = try await core.plugins()
            if let (selection, prior) = selection {
                let current = installed.first { $0.key == selection.key }
                let changed = CoreError("来源已变化，请重新读取订阅")
                if selection.status == "new" {
                    guard current == nil else { throw changed }
                } else {
                    guard let current, let prior, current.type == selection.pluginType,
                          current.version == selection.installedVersion,
                          current.indexUrl == prior.indexUrl, current.origin == prior.origin else { throw changed }
                    if selection.kind == .comic, let source = current.indexUrl, !source.isEmpty, source != indexURL {
                        throw changed
                    }
                }
            }
            let existingKeys = Set(installed.map(\.key))
            let previousRecordsJSON = try await core.recordsJSON()
            if selection != nil {
                try Task.checkCancellation()
                guard core.host.cookies.isCurrentOwner() else { throw CancellationError() }
            }
            let rec: PluginRecord
            switch mode {
            case .script(let type, let sha256):
                rec = try await core.installPlugin(type: type, body: body, origin: origin, indexURL: indexURL, sha256: sha256)
            case .url(let type, let sha256):
                do {
                    rec = try await core.installPlugin(type: type, body: body, origin: origin, indexURL: indexURL, sha256: sha256)
                } catch let error as CoreError {
                    guard let key = Self.existingKey(in: error.message),
                          existingKeys.contains(key) else { throw error }
                    rec = try await core.replace(key: key, type: type, body: body, origin: origin, indexURL: indexURL, sha256: sha256)
                }
            case .indexEntry(let entry, let index):
                if existingKeys.contains(entry.key) {
                    rec = try await core.replace(key: entry.key, type: PluginRecord.comicType, body: body, origin: origin,
                                                 indexURL: index.absoluteString, sha256: selection?.row.sha256 ?? "")
                } else {
                    // Core validates the script's executed identity against the index key.
                    rec = try await core.installComicEntry(entry, body: body, indexURL: index)
                }
            case .collectionEntry(let type, let expectedKey, let sha256):
                if let expectedKey, !expectedKey.isEmpty {
                    if existingKeys.contains(expectedKey) {
                        rec = try await core.replace(key: expectedKey, type: type, body: body, origin: origin,
                                                     indexURL: indexURL, sha256: sha256)
                    } else {
                        let installed = try await core.installPlugin(type: type, body: body, origin: origin,
                                                                     indexURL: indexURL, sha256: sha256)
                        if installed.key != expectedKey {
                            await rollbackInstall(key: installed.key, existedBefore: false,
                                                  previousRecordsJSON: previousRecordsJSON)
                            await reloadSources()
                            throw CoreError("plugin: the script declares a different key (\(installed.key), expected \(expectedKey))")
                        }
                        rec = installed
                    }
                } else {
                    do {
                        rec = try await core.installPlugin(type: type, body: body, origin: origin,
                                                           indexURL: indexURL, sha256: sha256)
                    } catch let error as CoreError {
                        guard let key = Self.existingKey(in: error.message),
                              existingKeys.contains(key) else { throw error }
                        rec = try await core.replace(key: key, type: type, body: body, origin: origin,
                                                     indexURL: indexURL, sha256: sha256)
                    }
                }
            }
            do {
                try await persistRecords(requireOwner: selection != nil)
            } catch {
                await rollbackInstall(key: rec.key, existedBefore: existingKeys.contains(rec.key),
                                      previousRecordsJSON: previousRecordsJSON)
                await reloadSources()
                throw error
            }
            await reloadSources()
            return rec
        }
    }

    /// The key Core names when it refuses to install a source it already has.
    nonisolated static func existingKey(in message: String) -> String? {
        if let start = message.range(of: "key(") {
            let rest = message[start.upperBound...]
            if let close = rest.firstIndex(of: ")") {
                let key = String(rest[rest.startIndex..<close]).trimmingCharacters(in: .whitespaces)
                if !key.isEmpty { return key }
            }
        }
        if let start = message.range(of: "already installed: ") {
            let key = message[start.upperBound...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { return key }
        }
        return nil
    }

    /// What one source's update attempt did.
    ///
    /// A batch update has three outcomes worth telling apart: the version moved,
    /// it did not, or the attempt failed. Folding "unchanged" into "failed" is how
    /// a working batch looks broken.
    public struct SourceUpdate: Sendable, Identifiable {
        public var key: String
        public var name: String
        public var from: String
        public var to: String
        public var error: String?

        public var id: String { key }
        public var changed: Bool { error == nil && !to.isEmpty && to != from }

        /// One sentence for the alert, because a batch result that needs scrolling
        /// to be understood is a batch result nobody reads.
        public static func summary(_ results: [SourceUpdate]) -> String {
            let updated = results.filter(\.changed)
            let failed = results.filter { $0.error != nil }
            if results.isEmpty { return "没有可从网址更新的源。" }
            var lines: [String] = []
            if !updated.isEmpty {
                lines.append("已更新 \(updated.count) 个:" + updated.map { "\($0.name) \($0.from) → \($0.to)" }.joined(separator: "、"))
            }
            let same = results.count - updated.count - failed.count
            if same > 0 { lines.append("\(same) 个已是最新。") }
            if !failed.isEmpty {
                lines.append("失败 \(failed.count) 个:" + failed.map { "\($0.name):\($0.error ?? "")" }.joined(separator: ";"))
            }
            return lines.joined(separator: "\n")
        }
    }

    /// Updates every source that came from a URL, and reports each outcome.
    ///
    /// Sources installed from pasted text have nowhere to update *from*, so they
    /// are skipped rather than reported as failures — that would be the app
    /// blaming a source for a fact about how it was installed.
    public func updateAll(progress: (@MainActor (_ done: Int, _ total: Int, _ name: String) -> Void)? = nil) async -> [SourceUpdate] {
        var results: [SourceUpdate] = []
        let snapshot = (try? await core.plugins()) ?? sources
        let candidates = snapshot.filter { source in
            guard let origin = source.origin, let url = URL(string: origin) else { return false }
            return url.scheme?.hasPrefix("http") == true
        }
        for (index, source) in candidates.enumerated() {
            guard let origin = source.origin, let url = URL(string: origin),
                  url.scheme?.hasPrefix("http") == true else { continue }
            progress?(index, candidates.count, source.name)
            let before = source.version
            do {
                let rec = try await install(type: source.type, from: url, indexURL: source.indexUrl.flatMap(URL.init(string:)))
                results.append(SourceUpdate(key: rec.key, name: rec.name, from: before, to: rec.version))
            } catch {
                results.append(SourceUpdate(key: source.key, name: source.name, from: before, to: before,
                                            error: CoreError.readable(error.localizedDescription)))
            }
        }
        await refresh()
        progress?(candidates.count, candidates.count, "")
        return results
    }

    public func remove(_ key: String) async throws {
        try await withMutation {
            let previousRecordsJSON = try await core.recordsJSON()
            let removed = try await core.plugins().first(where: { $0.key == key })
            let partition = removed?.isVideo == true ? CookiePartition.video(key) : CookiePartition.comic(key)
            do { try core.host.cookies.beginRemoval(partition) }
            catch {
                if let removed { availability(removed, enabled: removed.enabled) }
                throw CoreError("旧会话未能完成清理，请重试删除来源。")
            }
            core.host.transport.sourceAvailability(false, partition: partition)
            do { try await core.remove(key: key) }
            catch {
                try core.host.cookies.finishRemoval(partition, commit: false)
                if let removed { availability(removed, enabled: removed.enabled) }
                throw error
            }
            do {
                try await persistRecords()
            } catch {
                if let single = Self.recordJSON(for: key, in: previousRecordsJSON) {
                    _ = try? await core.restore(recordsJSON: single)
                }
                try core.host.cookies.finishRemoval(partition, commit: false)
                await reloadSources()
                throw error
            }
            sources.removeAll { $0.key == key }
            let cleanup = Result { try core.host.cookies.finishRemoval(partition, commit: true) }
            try core.host.store.removeSource(key: key)
            await reloadSources()
            if case .failure = cleanup { throw CoreError("来源已移除，旧会话已隔离，清理文件将在下次保存时重试。") }
        }
    }

    public func setEnabled(_ key: String, _ on: Bool) async throws {
        try await withMutation {
            let record = (try? await core.plugins())?.first(where: { $0.key == key })
            let previousEnabled = record?.enabled
            try await core.setEnabled(key: key, on)
            do {
                try await persistRecords()
            } catch {
                if let previousEnabled {
                    try? await core.setEnabled(key: key, previousEnabled)
                }
                await reloadSources()
                throw error
            }
            if let record { availability(record, enabled: on) }
            await reloadSources()
        }
    }

    /// Downloads an index.json and compares it with the installed sources.
    public func loadIndex(_ url: URL) async throws -> ComicIndex {
        try await core.compareComicIndex(try await text(url), indexURL: url.absoluteString)
    }

    // MARK: Helpers

    private func withMutation<T>(_ body: @MainActor () async throws -> T) async throws -> T {
        if mutating {
            await withCheckedContinuation { continuation in
                mutationWaiters.append(continuation)
            }
        }
        mutating = true
        defer {
            if mutationWaiters.isEmpty {
                mutating = false
            } else {
                let next = mutationWaiters.removeFirst()
                next.resume()
            }
        }
        try await finishRemovals()
        return try await body()
    }

    /// Core can report a missing key after an earlier removal took effect. Only
    /// proven absence permits another write or a publication of the registry.
    private func finishRemovals() async throws {
        for key in pendingRemovals {
            do {
                if let undoInsert { try await undoInsert(key) }
                else { try await core.remove(key: key) }
            } catch {
                guard let records = try? await core.plugins(), !records.contains(where: { $0.key == key }) else {
                    throw CoreError("未能撤销未保存的来源，请重试或重新打开资料库")
                }
            }
            pendingRemovals.remove(key)
        }
    }

    private func persistRecords(requireOwner: Bool = false) async throws {
        let json = try await core.recordsJSON()
        if requireOwner, !core.host.cookies.isCurrentOwner() { throw CancellationError() }
        if let recordsWriter {
            try recordsWriter(json)
        } else {
            try core.host.store.saveRecordsJSON(json)
        }
    }

    private func rollbackInstall(key: String, existedBefore: Bool, previousRecordsJSON: String) async {
        try? await core.remove(key: key)
        if existedBefore, let single = Self.recordJSON(for: key, in: previousRecordsJSON) {
            _ = try? await core.restore(recordsJSON: single)
        }
    }

    nonisolated static func recordJSON(for key: String, in recordsJSON: String) -> String? {
        guard let parsed = try? JSONValue.parse(recordsJSON),
              let items = parsed.array,
              let matched = items.first(where: { $0["key"]?.stringValue == key }) else {
            return nil
        }
        return JSONValue.array([matched]).jsonText
    }

    private func text(_ url: URL) async throws -> String {
        let data = try await fetch(url)
        guard let s = String(data: data, encoding: .utf8) else { throw CoreError("\(url.lastPathComponent) is not UTF-8 text") }
        return s
    }

    /// GET over a session with no cookies: 4 MiB limit, http(s) only.
    ///
    /// The limit is enforced while the body arrives, through the same transport
    /// the sources use: a `Data` that is only measured after it has been buffered
    /// has already spent the memory the limit exists to protect.
    public nonisolated static let plainFetch: @Sendable (URL) async throws -> Data = { url in
        try await makePlainFetch()(url)
    }

    /// A library owns its pool. Never share a source session, credentials or a cache across profiles.
    nonisolated static func makePlainFetch() -> SubscriptionIndexLoader.Fetch {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        let transport = URLSessionTransport(cookies: CookieJars(file: nil), defaultUserAgent: "Nekularity/1.0",
                                            configuration: config)
        transport.maxBodyBytes = 4 << 20
        let ids = DownloadIDs()
        return { url in
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { throw CoreError("only http and https URLs") }
            let response = try await transport.send(.init(id: await ids.next(), method: "GET", url: url, headers: [:],
                                                          body: nil, useCookies: false, partition: "index"))
            guard (200..<300).contains(response.status) else {
                throw CoreError("download failed: HTTP \(response.status)")
            }
            return response.body
        }
    }

    private actor DownloadIDs {
        private var last: Int64 = 0
        func next() -> Int64 { last += 1; return last }
    }
}
