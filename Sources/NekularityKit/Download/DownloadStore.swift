import CryptoKit
import Foundation
import Observation

/// Chapters kept on disk, so a phone with no connection still has something to
/// read.
///
/// The files are the bytes the source would have served, saved under the source
/// and comic that produced them: a downloaded chapter is not a cache the system
/// may evict, it is a file the user asked for. `ImageLoader` asks this store
/// before the network, which is what makes the reader work offline without the
/// reader knowing anything about downloads.
@MainActor
@Observable
public final class DownloadStore {
    /// Zero-based position in the source catalog at download time, independent
    /// of the pages that happen to be stored on this device.
    public struct ChapterPosition: Codable, Hashable, Sendable {
        public let index: Int
        public let total: Int

        public init?(index: Int, total: Int) {
            guard index >= 0, index < total else { return nil }
            self.index = index
            self.total = total
        }
    }

    /// One chapter on disk. `pages` keeps the remote addresses so a downloaded
    /// chapter can be opened again by the reader, which thinks in addresses.
    public struct Chapter: Codable, Sendable, Identifiable, Hashable {
        public var sourceKey: String
        public var comicID: String
        public var comicTitle: String
        public var chapterID: String
        public var chapterTitle: String
        public var pages: [String]
        /// Paths **relative to the download root**. An absolute path contains the
        /// app's container UUID, which changes on reinstall and between devices,
        /// so a manifest written that way points at a file that no longer exists.
        public var files: [String]
        /// Old archives have no catalog position.
        public var position: ChapterPosition? = nil
        public var positionUpdatedAt: Int? = nil
        var revision: UUID? = nil
        var digests: [Data]? = nil

        public var id: String { DownloadStore.identifier(sourceKey: sourceKey, comicID: comicID, chapterID: chapterID) }
        var folder: String { "\(sourceKey)/\(Self.digest(comicID))/\(revision?.uuidString ?? Self.digest(chapterID))" }

        func matches(_ entry: ShelfHistory) -> Bool {
            guard !entry.isVideo, entry.source == sourceKey, entry.id == comicID else { return false }
            if let saved = entry.chapterID, !saved.isEmpty {
                return saved == chapterID
            }
            if let title = entry.chapter, !title.isEmpty {
                guard title == chapterTitle else { return false }
                guard let position, position.index >= 0, position.index < position.total,
                      entry.chapterPositionUnknown != true else { return false }
                return position.index == entry.chapterIndex
            }
            // A real backup carries only the chapter index. It can match the
            // downloaded chapter only when a valid catalog position exists,
            // never by a guessed title or an unknown index.
            guard let position, position.index >= 0, position.index < position.total,
                  entry.chapterPositionUnknown != true else { return false }
            return entry.chapterIndex >= 0 && position.index == entry.chapterIndex
        }

        public func resumePage(from entry: ShelfHistory?) -> Int? {
            guard let entry, matches(entry) else { return nil }
            return entry.page
        }

        static func digest(_ text: String) -> String {
            // The ids a source issues are arbitrary — they can contain slashes,
            // spaces or a whole URL — so a path is built from a hash, never from
            // the id itself.
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
            return String(hash, radix: 16)
        }
    }

    /// What to keep. `pages` are the addresses the reader would have loaded.
    public struct Request: Sendable, Codable {
        public var sourceKey: String
        public var comicID: String
        public var comicTitle: String
        public var chapterID: String
        public var chapterTitle: String
        public var pages: [String]
        public var position: ChapterPosition?
        public var positionUpdatedAt: Int?

        /// The same identity the store keys chapters by: queued and finished
        /// chapters must not be able to disagree about which one they are.
        public var id: String { DownloadStore.identifier(sourceKey: sourceKey, comicID: comicID, chapterID: chapterID) }

        public init(sourceKey: String, comicID: String, comicTitle: String,
                    chapterID: String, chapterTitle: String, pages: [String], position: ChapterPosition? = nil) {
            self.sourceKey = sourceKey
            self.comicID = comicID
            self.comicTitle = comicTitle
            self.chapterID = chapterID
            self.chapterTitle = chapterTitle
            self.pages = pages
            self.position = position
            self.positionUpdatedAt = position == nil ? nil : Int(Date().timeIntervalSince1970)
        }
    }

    /// A chapter being written, and how far it got.
    public struct Progress: Sendable, Equatable {
        public var done: Int
        public var total: Int
        public var failure: String?
    }

    public private(set) var chapters: [String: Chapter] = [:]
    /// Why the manifest could not be read, when it could not.
    public private(set) var failure: String?
    public private(set) var progress: [String: Progress] = [:]
    /// The chapters being written right now, so a screen can say whose download
    /// this is. `progress` is keyed by an id that means nothing outside this file.
    public private(set) var active: [String: Request] = [:]

    /// Fetches one page with the reader's own request rules. The store takes a
    /// function rather than the loader so the write path can be driven without a
    /// Core connection in tests.
    public typealias Fetch = @Sendable (ImageLoader.Key) async throws -> Data

    private let root: URL
    /// A download that ended without its chapter. It is kept, not dropped: the
    /// user asked for this chapter, a failure they cannot see is a chapter that
    /// silently never arrives, and retrying needs the same request and fetcher.
    public struct Failure: Sendable, Identifiable {
        public let request: Request
        public let message: String
        public var id: String { request.id }
        /// Absent when the failure was read back after a relaunch: the request and
        /// the reason survive, the closure that produced them does not.
        let fetch: Fetch?
    }

    /// The part of a failure that can be written down.
    private struct StoredFailure: Codable {
        var request: Request
        var message: String
    }

    public private(set) var failures: [String: Failure] = [:]

    /// The fetcher a restored failure retries with. Set once the app has an image
    /// loader; without it a failure from a previous launch is shown but cannot be
    /// retried.
    public var fallbackFetch: Fetch?
    @ObservationIgnored public var onActivity: (@MainActor (String, Int, Int, TideDownloadStatus) -> Void)?

    private var queue: [(request: Request, fetch: Fetch, generation: Int)] = []
    /// Bumped whenever an attempt must stop counting: a removed chapter's write
    /// must not put itself back into the archive when it finishes later.
    private var generation: [String: Int] = [:]
    /// Only a current writer owns its uncommitted folder. A cancelled task
    /// still occupies its slot until the transport actually returns.
    private struct Writer {
        let task: Task<Void, Never>
        var folder: URL?
    }
    @ObservationIgnored private var writers: [String: Writer] = [:]
    @ObservationIgnored private(set) var running = 0
    private var retired = false
    /// Two at a time: a phone on a slow connection gains nothing from more, and
    /// every extra fetch is another way for a site to start refusing.
    private let parallel = 2
    /// Addresses already on disk, so the loader answers without touching a file.
    private var index: [ImageLoader.Key: ArchivedPage] = [:]

    public init(root: URL) {
        self.root = root
        load()
        unreadableManifest = failure != nil
        if !unreadableManifest {
            sweepPartials()
            let stale = failures.keys.filter { id in
                guard let chapter = chapters[id] else { return false }
                return isComplete(chapter)
            }
            if !stale.isEmpty { for id in stale { failures[id] = nil }; saveFailures() }
        }
    }

    /// Length-prefixed tuple: arbitrary IDs cannot collide by containing a delimiter.
    nonisolated public static func identifier(sourceKey: String, comicID: String, chapterID: String) -> String {
        let parts = [sourceKey, comicID, chapterID]
        return "v2:" + parts.map { "\($0.utf8.count):" }.joined() + parts.joined()
    }

    // MARK: - Reading

    public func isDownloaded(sourceKey: String, comicID: String, chapterID: String) -> Bool {
        guard let saved = chapter(sourceKey: sourceKey, comicID: comicID, chapterID: chapterID) else { return false }
        return displayComplete(saved)
    }

    /// Cached integrity result, or a cheap file-presence check before the
    /// background validation finishes. Never hashes pages during view rendering.
    public func displayComplete(_ chapter: Chapter) -> Bool {
        if let known = archiveHealth[chapter.id] { return known }
        guard !chapter.pages.isEmpty, chapter.files.count == chapter.pages.count else { return false }
        return chapter.files.allSatisfy { file in
            let url = root.appending(path: file)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
            return info.isRegularFile == true && (info.fileSize ?? 0) > 0
        }
    }

    /// Hash and decode off the main actor, then publish the cached result only
    /// if this exact archive revision is still current.
    @discardableResult
    public func verifyArchive(_ chapter: Chapter) async -> Bool {
        guard !retired, !Task.isCancelled, chapters[chapter.id] == chapter else { return false }
        let root = self.root
        let result = await Task.detached(priority: .utility) {
            Self.completeOnDisk(chapter, root: root)
        }.value
        guard !retired, !Task.isCancelled, chapters[chapter.id] == chapter else { return false }
        archiveHealth[chapter.id] = result
        return result
    }

    nonisolated private static func completeOnDisk(_ chapter: Chapter, root: URL) -> Bool {
        guard !chapter.pages.isEmpty, chapter.files.count == chapter.pages.count else { return false }
        for (offset, file) in chapter.files.enumerated() {
            let url = root.appending(path: file)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, (info.fileSize ?? 0) > 0,
                  let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
            if let hashes = chapter.digests {
                guard hashes.indices.contains(offset), Data(SHA256.hash(data: bytes)) == hashes[offset] else { return false }
            } else if !ImageLoader.isImage(bytes) { return false }
        }
        return true
    }

    /// The downloaded copy of an image, or nil when it has never been kept.
    ///
    /// Read on every page of the reader, so the hot path is a dictionary lookup;
    /// only a hit touches the disk.
    public func bytes(for key: ImageLoader.Key) -> Data? {
        try? index[key]?.read()?.bytes
    }

    /// Snapshot only the lookup on the main actor. ImageLoader checks the
    /// actual bytes off the main actor, even on a decoded cache hit.
    struct ArchivedPage: Sendable, Equatable {
        let file: URL
        let expected: Data?

        func read() throws -> (bytes: Data, digest: Data)? {
            guard let bytes = try? Data(contentsOf: file) else { return nil }
            let digest = Data(SHA256.hash(data: bytes))
            if let expected, digest != expected { throw CoreError("下载页图已损坏，请重新下载。") }
            return (bytes, digest)
        }
    }

    func archivedPage(for key: ImageLoader.Key) -> ArchivedPage? { index[key] }

    private func pageKey(_ chapter: Chapter, _ page: String) -> ImageLoader.Key {
        .init(source: chapter.sourceKey, url: page, comicID: chapter.comicID,
              chapterID: chapter.chapterID, isThumbnail: false)
    }

    private func indexPages(_ chapter: Chapter) {
        for (offset, file) in chapter.files.enumerated() where chapter.pages.indices.contains(offset) {
            // A short digest array is damaged. Only a missing array denotes a legacy archive.
            let digest = chapter.digests.map { $0.indices.contains(offset) ? $0[offset] : Data() }
            index[pageKey(chapter, chapter.pages[offset])] = ArchivedPage(file: root.appending(path: file), expected: digest)
        }
    }

    /// Chapters archived for one comic, in the order they were downloaded.
    public func chapters(sourceKey: String, comicID: String) -> [Chapter] {
        chapters.values
            .filter { $0.sourceKey == sourceKey && $0.comicID == comicID }
            .sorted { $0.chapterTitle < $1.chapterTitle }
    }

    public var totalBytes: Int64 {
        chapters.values.reduce(0) { $0 + bytes(in: $1) }
    }

    /// What one chapter costs on disk, so a row can say it instead of leaving
    /// the whole total to explain four chapters.
    public func bytes(in chapter: Chapter) -> Int64 {
        chapter.files.reduce(0) { sum, file in
            sum + Int64((try? FileManager.default.attributesOfItem(
                atPath: root.appending(path: file).path)[.size] as? Int) ?? 0)
        }
    }

    /// The first archived page, for a row's thumbnail.
    ///
    /// The archive stores page images, not covers: the cover belongs to a
    /// different request and is not kept. A downloaded row therefore shows a
    /// page of what it holds, which is also what it will open.
    public func firstPageData(of chapter: Chapter) -> Data? {
        guard let file = chapter.files.first else { return nil }
        return try? Data(contentsOf: root.appending(path: file))
    }

    // MARK: - Writing

    private var clearRevision = 0
    private var listRequests: [String: UUID] = [:]
    @ObservationIgnored private var legacyValidation: [String: (digest: Data, valid: Bool)] = [:]
    private var archiveHealth: [String: Bool] = [:]
    @ObservationIgnored var failureWriter: ((Data, URL) throws -> Void)?
    private var deletions: [String: Int] = [:]
    private var unreadableManifest = false

    private func cancelWriter(_ id: String) {
        generation[id, default: 0] += 1
        guard let writer = writers.removeValue(forKey: id) else { return }
        writer.task.cancel()
        if let folder = writer.folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// Permanently disconnect this profile's writers before another store can
    /// open the same root. Finished chapters and saved failures stay on disk.
    public func retire() {
        guard !retired else { return }
        retired = true
        clearRevision += 1
        let ids = Array(active.keys)
        let notify = onActivity
        onActivity = nil
        for id in ids { cancelWriter(id) }
        listRequests.removeAll()
        queue.removeAll()
        active.removeAll()
        progress.removeAll()
        fallbackFetch = nil
        for id in ids { notify?(id, 0, 1, .cancelled) }
    }

    public func forEachInBatch<Element>(_ items: [Element], id: (Element) -> String,
                                        _ operation: @MainActor (Element) async -> Void) async {
        let revision = clearRevision
        let initial = deletions
        for item in items {
            guard !retired, revision == clearRevision, !Task.isCancelled else { break }
            let key = id(item)
            guard initial[key] == deletions[key] else { continue }
            await operation(item)
        }
    }

    /// A page list can arrive after a delete or a newer download.
    public func enqueue(_ request: Request, pages: @MainActor () async throws -> [String],
                        fetch: @escaping Fetch) async throws -> Bool {
        guard !retired, !Task.isCancelled else { throw CancellationError() }
        let nonce = UUID()
        listRequests[request.id] = nonce
        defer { if listRequests[request.id] == nonce { listRequests[request.id] = nil } }
        let token = generation[request.id]
        let clear = clearRevision
        var ready = request
        ready.pages = try await pages()
        try Task.checkCancellation()
        guard listRequests[request.id] == nonce, token == generation[request.id], clear == clearRevision else { throw CancellationError() }
        guard !ready.pages.isEmpty else { return false }
        if let old = chapters[request.id], !isComplete(old), !covers(old, with: ready) {
            throw CoreError("新页图列表不完整，已保留原下载。")
        }
        download(ready, fetch: fetch)
        return true
    }

    private func covers(_ old: Chapter, with request: Request) -> Bool {
        request.pages.count >= old.pages.count && request.pages.starts(with: old.pages)
            && request.pages.allSatisfy { !$0.isEmpty }
    }

    public func download(_ request: Request, fetch: @escaping Fetch) {
        let id = request.id
        // A chapter on disk is finished, whatever this session remembers: after a
        // restart `progress` is empty, and asking for it again would fetch every
        // page a second time. A failed attempt may be retried, or a chapter that
        // never downloaded could never be asked for again.
        guard !retired, !request.pages.isEmpty else { return }
        if let existing = chapters[id], isComplete(existing) {
            // Reuse a complete archive. A renewed catalog is allowed to update
            // its position without touching page files or fetching images.
            if let position = request.position {
                _ = updateCatalogPosition(sourceKey: request.sourceKey, comicID: request.comicID,
                                          chapterID: request.chapterID, position: position,
                                          updatedAt: request.positionUpdatedAt ?? Int(Date().timeIntervalSince1970))
            }
            return
        }
        if let existing = chapters[id], !covers(existing, with: request) {
            failure = "新页图列表无法确认覆盖原章节，已保留原下载。"
            return
        }
        if active[id] != nil || queue.contains(where: { $0.request.id == id }) { return }
        progress[id] = Progress(done: 0, total: request.pages.count, failure: nil)
        let attempt = (generation[id] ?? 0) + 1
        generation[id] = attempt
        queue.append((request, fetch, attempt))
        pump()
    }

    public func remove(sourceKey: String, comicID: String, chapterID: String) {
        guard !retired else { return }
        let id = Self.identifier(sourceKey: sourceKey, comicID: comicID, chapterID: chapterID)
        if let chapter = chapters[id] {
            do { try publish(nil, replacing: chapter) }
            catch { failure = "删除下载清单记录失败，已保留原文件"; return }
        }
        deletions[id, default: 0] += 1
        cancelWriter(id)
        progress[id] = nil
        active[id] = nil
        failures[id] = nil
        saveFailures()
        queue.removeAll { item in
            item.request.id == id
        }
        onActivity?(id, 0, 1, .cancelled)
    }

    /// Runs a failed attempt again with the request and fetcher it kept.
    /// Forgets one failure the user is not going to retry. The chapter itself is
    /// untouched: a failure that outlives its launch must be dismissable on its
    /// own, or the only way to clear one stale row would be to delete the library.
    public func discardFailure(_ id: String) {
        guard !retired, failures.removeValue(forKey: id) != nil else { return }
        saveFailures()
    }

    public func retry(_ id: String) {
        guard !retired, let failure = failures[id] else { return }
        guard let fetch = failure.fetch ?? fallbackFetch else { return }
        download(failure.request, fetch: fetch)
    }

    /// Drops the whole archive. Used by the storage screen, and the only way a
    /// user can get the space back.
    public func removeAll() {
        guard !retired else { return }
        clearRevision += 1
        // Snapshot the keys: remove() mutates the dictionary.
        for id in Array(chapters.keys) {
            remove(sourceKey: chapters[id]!.sourceKey, comicID: chapters[id]!.comicID,
                   chapterID: chapters[id]!.chapterID)
        }
        // A chapter still downloading has no record to remove yet. Left alone it
        // would finish after the user cleared storage and put itself back, and a
        // queued one would start afterwards and do the same.
        var pending = Set(queue.map { $0.request.id })
        pending.formUnion(active.keys)
        for id in pending {
            cancelWriter(id)
            progress[id] = nil
            active[id] = nil
        }
        failures = failures.filter { chapters[$0.key] != nil }
        if !chapters.isEmpty { failure = "部分章节未能删除，已保留原文件" }
        saveFailures()
        queue.removeAll()
        for id in pending { onActivity?(id, 0, 1, .cancelled) }
    }

    private func pump() {
        while !retired, running < parallel, !queue.isEmpty {
            let (request, fetch, attempt) = queue.removeFirst()
            active[request.id] = request
            running += 1
            let task = Task {
                await write(request, fetch: fetch, attempt: attempt)
                running -= 1
                pump()
            }
            writers[request.id] = Writer(task: task)
            onActivity?(request.id, 0, request.pages.count, .running)
        }
    }

    /// The attempt stopped being current: its chapter was removed while the
    /// fetch was in flight.
    private struct AttemptReplaced: Error {}

    private func write(_ request: Request, fetch: @escaping Fetch, attempt: Int) async {
        let id = request.id
        guard !retired, generation[id] == attempt else { return }
        let revision = UUID()
        let relative = "\(request.sourceKey)/\(Chapter.digest(request.comicID))/\(revision.uuidString)"
        let folder = root.appending(path: relative, directoryHint: .isDirectory)
        writers[id]?.folder = folder
        var files: [String] = []
        var saved: [String] = []
        var digests: [Data] = []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (number, page) in request.pages.enumerated() {
                let key = ImageLoader.Key(source: request.sourceKey, url: page,
                                          comicID: request.comicID, chapterID: request.chapterID,
                                          isThumbnail: false)
                if generation[id] != attempt { throw AttemptReplaced() }
                let body = try await fetch(key)
                if generation[id] != attempt { throw AttemptReplaced() }
                try Task.checkCancellation()
                guard !body.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                let file = folder.appending(path: "\(number).img")
                try body.write(to: file, options: .atomic)
                let hash = try await Task.detached {
                    guard try Data(contentsOf: file) == body else { throw CocoaError(.fileReadCorruptFile) }
                    return Data(SHA256.hash(data: body))
                }.value
                guard generation[id] == attempt else { throw AttemptReplaced() }
                digests.append(hash)
                files.append("\(relative)/\(number).img")
                saved.append(page)
                progress[id] = Progress(done: number + 1, total: request.pages.count, failure: nil)
                if number + 1 < request.pages.count { onActivity?(id, number + 1, request.pages.count, .running) }
            }
            if generation[id] != attempt { throw AttemptReplaced() }
            let chapter = Chapter(sourceKey: request.sourceKey, comicID: request.comicID,
                                  comicTitle: request.comicTitle, chapterID: request.chapterID,
                                  chapterTitle: request.chapterTitle, pages: saved, files: files, position: request.position,
                                  positionUpdatedAt: request.positionUpdatedAt, revision: revision, digests: digests)
            guard isComplete(chapter) else { throw CocoaError(.fileReadCorruptFile) }
            try publish(chapter, replacing: chapters[id])
            writers[id] = nil
            failures[id] = nil
            saveFailures()
            progress[id] = Progress(done: saved.count, total: request.pages.count, failure: nil)
            active[id] = nil
            onActivity?(id, saved.count, saved.count, .complete)
        } catch {
            // A revoked attempt has already surrendered its folder. It must
            // never touch the old path or a replacement writer on late return.
            guard !retired, generation[id] == attempt else { return }
            writers[id] = nil
            try? FileManager.default.removeItem(at: folder)
            // Keep the attempt so the screen can name it and offer a retry; a
            // failure the user cannot see is a chapter that silently never
            // arrives.
            // The same wording the detail page uses for a failed load; a raw system
            // message in English would be a second vocabulary for one failure.
            failures[id] = Failure(request: request, message: CoreError.readable(error.localizedDescription),
                                   fetch: fetch)
            saveFailures()
            progress[id] = Progress(done: 0, total: request.pages.count,
                                    failure: CoreError.readable(error.localizedDescription))
            active[id] = nil
            onActivity?(id, saved.count, request.pages.count, error is CancellationError ? .cancelled : .failed)
        }
    }

    public func chapter(sourceKey: String, comicID: String, chapterID: String) -> Chapter? {
        chapters[Self.identifier(sourceKey: sourceKey, comicID: comicID, chapterID: chapterID)]
    }

    /// Whether every recorded page still exists; a complete archive is reused
    /// without downloading images again.
    public func isComplete(_ chapter: Chapter) -> Bool {
        guard !chapter.pages.isEmpty, chapter.files.count == chapter.pages.count else { return false }
        for (offset, file) in chapter.files.enumerated() {
            let url = root.appending(path: file)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  info.isRegularFile == true, (info.fileSize ?? 0) > 0 else { return false }
            guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
            let digest = Data(SHA256.hash(data: bytes))
            if let hashes = chapter.digests {
                guard hashes.indices.contains(offset), digest == hashes[offset] else { return false }
            } else {
                if legacyValidation[file]?.digest != digest { legacyValidation[file] = (digest, ImageLoader.isImage(bytes)) }
                guard legacyValidation[file]?.valid == true else { return false }
            }
        }
        return true
    }

    /// Apply one confirmed catalog in a single manifest transaction. Never
    /// assign a position when duplicate chapter IDs make it ambiguous.
    public func refreshCatalog(source: String, book: String, ids: [String], confirmedAt: Int) throws {
        let positions = Dictionary(grouping: ids.indices, by: { ids[$0] })
        var candidate = chapters
        for (id, chapter) in chapters where chapter.sourceKey == source && chapter.comicID == book {
            guard let indices = positions[chapter.chapterID], indices.count == 1,
                  let position = ChapterPosition(index: indices[0], total: ids.count),
                  confirmedAt >= (chapter.positionUpdatedAt ?? 0),
                  chapter.position != position || chapter.positionUpdatedAt != confirmedAt else { continue }
            candidate[id]?.position = position
            candidate[id]?.positionUpdatedAt = confirmedAt
        }
        guard candidate != chapters else { return }
        try writeManifest(candidate)
        chapters = candidate
    }

    /// Persist a catalog position for an already downloaded chapter. The
    /// manifest is rolled back if its atomic write fails; files and pages stay put.
    @discardableResult
    public func updateCatalogPosition(sourceKey: String, comicID: String, chapterID: String,
                                      position: ChapterPosition, updatedAt: Int? = nil) -> Bool {
        let id = Self.identifier(sourceKey: sourceKey, comicID: comicID, chapterID: chapterID)
        let stamp = updatedAt ?? Int(Date().timeIntervalSince1970)
        guard !retired, let existing = chapters[id], position.index >= 0, position.index < position.total,
              stamp >= (existing.positionUpdatedAt ?? 0),
              existing.position != position || existing.positionUpdatedAt != stamp else { return false }
        var next = existing
        next.position = position
        next.positionUpdatedAt = stamp
        do { try publish(next, replacing: existing); return true }
        catch { failure = "章节位置保存失败"; return false }
    }

    // MARK: - Persistence

    private func load() {
        loadFailures()
        let manifest = root.appending(path: "manifest.json")
        guard let data = try? Data(contentsOf: manifest) else {
            if FileManager.default.fileExists(atPath: manifest.path) { failure = "下载清单无法读取" }
            return
        }
        guard let list = try? JSONDecoder().decode([Chapter].self, from: data) else {
            // A manifest that will not decode means chapters that exist on disk but
            // are unreachable; saving an empty one next would delete the record of
            // files the user still has.
            _ = StoreRescue.keepCopy(of: manifest)
            failure = "下载清单读不出来,旧数据已另存一份"
            return
        }
        for chapter in list {
            // The manifest says "downloaded"; the disk decides. Files can be gone
            // — cleared by the system, restored from a backup that skipped them,
            // removed outside the app — and a record whose folder is missing would
            // mark the chapter downloaded while every page still came from the
            // network.
            let folder = root.appending(path: chapter.folder, directoryHint: .isDirectory)
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            chapters[chapter.id] = chapter
            indexPages(chapter)
        }
    }

    /// Removes chapter folders no manifest record points at.
    ///
    /// A write that is interrupted — the app is killed, the phone runs out of
    /// power — leaves a folder and a few pages behind, and nothing will ever
    /// refer to them again: the manifest is only written once a chapter is
    /// complete. Left alone they are disk space the storage screen cannot even
    /// show, because it lists chapters.
    private func sweepPartials() {
        let manager = FileManager.default
        let kept = Set(chapters.values.map(\.folder))
        guard let sources = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        else { return }
        for source in sources where isDirectory(source) {
            let comics = (try? manager.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for comic in comics where isDirectory(comic) {
                let parts = (try? manager.contentsOfDirectory(at: comic, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
                for part in parts where isDirectory(part) {
                    let relative = "\(source.lastPathComponent)/\(comic.lastPathComponent)/\(part.lastPathComponent)"
                    if !kept.contains(relative) {
                        try? manager.removeItem(at: part)
                    }
                }
                // A comic folder that held only a partial chapter is now empty.
                if ((try? manager.contentsOfDirectory(atPath: comic.path)) ?? []).isEmpty {
                    try? manager.removeItem(at: comic)
                }
            }
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func saveFailures() {
        guard !retired else { return }
        let stored = failures.mapValues { StoredFailure(request: $0.request, message: $0.message) }
        do {
            let data = try JSONEncoder().encode(stored)
            let file = root.appending(path: "failures.json")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if let failureWriter { try failureWriter(data, file) }
            else { try data.write(to: file, options: .atomic) }
        } catch { failure = "下载失败记录未能保存，重新启动后可能无法重试。" }
    }

    /// A failure the user can no longer see is a chapter that silently never
    /// arrives, and closing the app is not a decision to stop caring about it.
    private func loadFailures() {
        let file = root.appending(path: "failures.json")
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode([String: StoredFailure].self, from: data) else { return }
        for (_, item) in stored {
            failures[item.request.id] = Failure(request: item.request, message: item.message, fetch: nil)
        }
    }

    @ObservationIgnored var manifestWriter: ((Data, URL) throws -> Void)?

    private func writeManifest(_ candidate: [String: Chapter]) throws {
        guard !retired else { throw CancellationError() }
        guard !unreadableManifest else { throw CocoaError(.fileReadCorruptFile) }
        let data = try JSONEncoder().encode(candidate.values.sorted { $0.id < $1.id })
        let manifest = root.appending(path: "manifest.json")
        if let manifestWriter { try manifestWriter(data, manifest) }
        else { try data.write(to: manifest, options: .atomic) }
    }

    private func publish(_ next: Chapter?, replacing old: Chapter?) throws {
        guard let id = next?.id ?? old?.id else { return }
        var candidate = chapters
        candidate[id] = next
        try writeManifest(candidate)
        if let old {
            for page in old.pages { index[pageKey(old, page)] = nil }
        }
        if let next { indexPages(next) }
        if old?.revision != next?.revision {
            if let old { archiveHealth[old.id] = nil }
            if let next, next.id != old?.id { archiveHealth[next.id] = nil }
        }
        chapters = candidate
        failure = nil
        if let old, old.folder != next?.folder,
           !candidate.values.contains(where: { $0.folder == old.folder || $0.files.contains { $0.hasPrefix(old.folder + "/") } }) {
            try? FileManager.default.removeItem(at: root.appending(path: old.folder))
        }
    }
}
