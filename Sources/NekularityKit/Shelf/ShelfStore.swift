import Foundation
import Observation

/// One comic as the shelf remembers it.
public struct ShelfComic: Codable, Hashable, Identifiable, Sendable {
    public var source: String
    public var id: String
    public var title: String
    public var author: String?
    public var cover: String?

    public init(source: String, id: String, title: String, author: String? = nil, cover: String? = nil) {
        self.source = source
        self.id = id
        self.title = title
        self.author = author
        self.cover = cover
    }

    /// The identity the shelf uses: a comic is one comic per source.
    public var key: String { source + "/" + id }
}

/// Where reading stopped in one comic.
public struct ShelfHistory: Codable, Hashable, Sendable {
    public var source: String
    public var id: String
    public var title: String
    public var author: String?
    public var cover: String?
    /// The chapter's title as the source gave it.
    public var chapter: String?
    /// Stable source identifier, when supplied by the reader.
    public var chapterID: String?
    /// Its index in the chapter list when it was read.
    public var chapterIndex: Int
    public var unitCount: Int? = nil
    public var pageCount: Int? = nil
    /// True when a legacy download supplied pages but no catalog position.
    public var chapterPositionUnknown: Bool? = nil
    /// When the catalog fields above were last confirmed by the source.
    public var catalogUpdatedAt: Int? = nil
    /// The page last seen, nil when unknown.
    public var page: Int?
    /// How far into the chapter reading stopped, 0–100.
    public var percent: Int?
    /// When the chapter was last opened, in seconds.
    public var time: Int
    /// `nil` and "comic" mean reading; "video" means watching. Optional so that
    /// shelves written before the field existed still decode.
    public var kind: String? = nil
    /// Playback position in seconds, for a video.
    public var seconds: Int? = nil
    /// The video's length, for a progress bar. Zero when the source never said.
    public var duration: Int? = nil
    public var lineID: String?
    public var episodeID: String?
    public var serverID: String?

    /// A legacy server poster may include a session in its query. A missing
    /// serverID never authorizes a lookup, even when the old URL is recognizable.
    fileprivate mutating func cleanServerCover() -> Bool {
        guard isVideo, let cover else { return false }
        let decoded = (cover.removingPercentEncoding ?? cover).lowercased()
        let legacy = decoded.contains("/items/") && decoded.contains("/images/primary")
        guard serverID != nil || legacy else { return false }
        guard !isSafePosterReference(cover) else { return false }
        self.cover = nil
        return true
    }

    /// Keep only recognized poster shapes. A server may use an arbitrary name
    /// for a credential or embed it in an opaque path, fragment or data URL.
    private func isSafePosterReference(_ value: String) -> Bool {
        guard let parts = URLComponents(string: value), parts.user == nil, parts.password == nil,
              parts.fragment == nil else { return false }
        if let scheme = parts.scheme {
            guard ["http", "https"].contains(scheme.lowercased()), parts.host?.isEmpty == false else { return false }
        } else if parts.host != nil { return false }
        let path = parts.percentEncodedPath
        if let segment = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))),
           !segment.isEmpty, segment != ".", segment != "..", path == "/Items/\(segment)/Images/Primary" {
            return parts.percentEncodedQuery == nil || parts.percentEncodedQuery == "maxHeight=480"
        }
        guard parts.query == nil else { return false }
        let file = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let pieces = file.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        return pieces.count == 2 && ["cover", "poster", "primary"].contains(String(pieces[0]))
            && ["jpg", "jpeg", "png", "webp", "avif"].contains(String(pieces[1]))
    }

    public var resumeSeconds: Double? {
        guard isVideo, let seconds, let duration,
              PlaybackProgress.isResumable(position: Double(seconds), duration: Double(duration))
        else { return nil }
        return Double(seconds)
    }

    /// Server names are editable labels. Never infer a missing server ID from a label.
    fileprivate enum Identity: Hashable {
        case source(String, String)
        case server(String, String)
    }

    fileprivate var identity: Identity {
        if isVideo, let serverID { return .server(serverID, id) }
        return .source(source, id)
    }

    /// Lists use a stable key even across server renames. Server keys contain no
    /// slash, so they cannot collide with a legacy source/item key.
    public var key: String {
        switch identity {
        case .source: return source + "/" + id
        case .server(let server, let item):
            let parts = [server, item].map { Data($0.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_") }
            return "server:" + parts.joined(separator: ":")
        }
    }

    public init(
        comic: ShelfComic,
        chapter: String? = nil,
        chapterID: String? = nil,
        chapterIndex: Int = 0,
        page: Int? = nil,
        percent: Int? = nil,
        unitCount: Int? = nil,
        pageCount: Int? = nil,
        catalogUpdatedAt: Int? = nil,
        time: Int = Int(Date().timeIntervalSince1970)
    ) {
        self.source = comic.source
        self.id = comic.id
        self.title = comic.title
        self.author = comic.author
        self.cover = comic.cover
        self.chapter = chapter
        self.chapterID = chapterID
        self.chapterIndex = chapterIndex
        self.unitCount = unitCount
        self.pageCount = pageCount
        self.catalogUpdatedAt = catalogUpdatedAt
        self.page = page
        self.percent = percent
        self.time = time
    }

    /// Resolves modern IDs and legacy title/index records against today's catalog.
    public func resumeChapter(in chapters: [ComicDetails.Chapter]) -> Int? {
        if let chapterID { return chapters.firstIndex { $0.id == chapterID } }
        if chapters.isEmpty {
            return chapterIndex == 0 && (chapter?.isEmpty != false || chapter == "阅读") ? 0 : nil
        }
        guard let chapter, !chapter.isEmpty else {
            return chapters.indices.contains(chapterIndex) ? chapterIndex : nil
        }
        let matches = chapters.indices.filter { chapters[$0].title == chapter }
        return matches.count == 1 ? matches.first : nil
    }

    public var comic: ShelfComic {
        ShelfComic(source: source, id: id, title: title, author: author, cover: cover)
    }

    /// Watching counts as history: one list answers "what did I do on this day",
    /// and a second list for video would make the calendar lie.
    public var isVideo: Bool { kind == "video" }

    /// How far through the video, 0–100, for the same bar a chapter gets.
    public var videoPercent: Int? {
        guard let seconds, let duration, duration > 0 else { return percent }
        return PlaybackProgress.percent(position: Double(seconds), duration: Double(duration))
    }

    public init(
        provider: String,
        videoID: String,
        title: String,
        cover: String? = nil,
        episode: String? = nil,
        lineID: String? = nil,
        episodeID: String? = nil,
        serverID: String? = nil,
        seconds: Int = 0,
        duration: Int = 0,
        time: Int = Int(Date().timeIntervalSince1970)
    ) {
        self.source = provider
        self.id = videoID
        self.title = title
        self.author = nil
        self.cover = cover
        self.lineID = lineID
        self.episodeID = episodeID
        self.serverID = serverID
        self.chapter = episode
        self.chapterIndex = 0
        self.page = nil
        self.percent = PlaybackProgress.percent(position: Double(seconds), duration: Double(duration))
        self.time = time
        self.kind = "video"
        self.seconds = seconds
        self.duration = duration
    }
}

/// A named list of comics.
public struct ShelfFolder: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var items: [ShelfComic]

    public init(name: String, items: [ShelfComic] = []) {
        self.name = name
        self.items = items
    }

    public var id: String { name }
}

/// A page kept from a chapter, as the desktop client stores it: a reference
/// to the source's image, never a downloaded copy.
public struct KeptPage: Codable, Hashable, Identifiable, Sendable {
    public var source: String
    public var comicID: String
    public var comicTitle: String
    public var chapterID: String
    public var chapterIndex: Int
    public var chapterName: String?
    /// 1-based, as the reader counts.
    public var page: Int
    public var url: String
    public var time: Int

    /// One page per source, comic and address.
    public var id: String { source + "/" + comicID + "/" + url }

    private enum CodingKeys: String, CodingKey {
        case source
        case comicID = "comicId"
        case comicTitle
        case chapterID = "chapterId"
        case chapterIndex
        case chapterName
        case page
        case url
        case time
    }

    public init(
        source: String,
        comicID: String,
        comicTitle: String,
        chapterID: String,
        chapterIndex: Int,
        chapterName: String? = nil,
        page: Int,
        url: String,
        time: Int = Int(Date().timeIntervalSince1970)
    ) {
        self.source = source
        self.comicID = comicID
        self.comicTitle = comicTitle
        self.chapterID = chapterID
        self.chapterIndex = chapterIndex
        self.chapterName = chapterName
        self.page = page
        self.url = url
        self.time = time
    }
}

/// Reading history and favourites, kept in one JSON file per profile.
///
/// The shapes match the desktop client's `shelf.json`, so a profile can be
/// read by either. The file is small — history is capped and folders hold a
/// few hundred comics — so it is written whole on the main actor rather than
/// off it: a reader that loses a position because a write was still in
/// flight is worse than a millisecond of writing.
@MainActor
@Observable
public final class ShelfStore {
    /// Where a comic goes when the reader keeps it without choosing.
    public static let defaultFolder = "收藏"
    /// How many reading positions are remembered.
    public static let historyLimit = 500

    public let arrivals = ShelfArrivals()

    /// Bind only after the profile switch commits. Previews and prospective
    /// environments never read or update arrival records.
    public func activateArrivals(library: SourceLibrary, novels: NovelShelfStore, profiles: ProfileStore,
                                 watchlist: @escaping @MainActor (ProfileStore.WatchlistSnapshot) throws -> [(source: String, id: String)]) {
        let root = profiles.activeDirectory.standardizedFileURL.path
        guard !inMemory, url.deletingLastPathComponent().standardizedFileURL.path == root,
              novels.arrivalDirectory?.standardizedFileURL.path == root,
              library.core.host.store.root.standardizedFileURL.path == root else { return }
        arrivals.activate(file: url.appendingPathExtension("arrivals-v1"), library: library, shelf: self,
                          novels: novels, profiles: profiles, watchlist: watchlist)
    }

    public private(set) var history: [ShelfHistory] = []
    public private(set) var folders: [ShelfFolder] = [] {
        didSet { if oldValue != folders { favoritesRevision = UUID() } }
    }

    /// Read on the main actor. Value equality covers order, progress and
    /// metadata, including same-second revisions at the history limit.
    public struct CatalogSnapshot: Hashable, Sendable {
        public let history: [ShelfHistory]
        public let folders: [ShelfFolder]
        fileprivate let owner: UUID
        fileprivate let favoritesRevision: UUID
    }

    private var favoritesRevision = UUID()
    public var catalogSnapshot: CatalogSnapshot {
        CatalogSnapshot(history: history, folders: folders, owner: receiptOwner, favoritesRevision: favoritesRevision)
    }
    /// Pages kept from a chapter, newest first.
    public private(set) var pictures: [KeptPage] = []
    /// Reading page for an individual downloaded chapter whose catalog cannot
    /// safely replace the work's current progress (for example a legacy archive).
    public private(set) var downloadPages: [String: DownloadedProgress] = [:]
    public private(set) var lastError: String?

    private let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    @ObservationIgnored private var batchDepth = 0
    private var dirty = false
    public var hasPendingWrites: Bool { dirty }
    @ObservationIgnored private var progressSaveTask: Task<Void, Never>?
    @ObservationIgnored var progressSaveDelay: Duration = .milliseconds(800)
    @ObservationIgnored private(set) var diskWriteCount = 0
    @ObservationIgnored var fileWriter: ((Data, URL) throws -> Void)?

    public struct DownloadedProgress: Codable, Hashable, Sendable {
        public var chapterID: String
        public var page: Int
        public var pageCount: Int
        public var time: Int
    }

    /// Opens the shelf in a directory, creating the file on first write.
    ///
    /// `filename` exists so an interface test can use its own shelf: a case that
    /// records a playback position then reads it back must not leave that
    /// position in the default `shelf.json`, and must not inherit one from a
    /// previous run. It is a single filename, never a path.
    public convenience init(directory: URL, filename: String = "shelf.json") {
        self.init(directory: directory, filename: filename, fileWriter: nil)
    }

    init(directory: URL, filename: String, fileWriter: ((Data, URL) throws -> Void)?) {
        self.fileWriter = fileWriter
        let name = filename.split(separator: "/").last.map(String.init) ?? "shelf.json"
        self.url = directory.appendingPathComponent(name == ".." ? "shelf.json" : name)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        load()
    }

    /// A shelf that keeps its data in memory, for previews and tests.
    public init() {
        self.url = URL(fileURLWithPath: "/dev/null")
        self.inMemory = true
    }

    private var inMemory = false

    // MARK: Reading

    /// The most recent positions, newest first.
    public func recentHistory(limit: Int = 40) -> [ShelfHistory] {
        Array(history.prefix(max(0, limit)))
    }

    /// A source or local item. A server with the same display name is unrelated.
    public func entry(source: String, id: String) -> ShelfHistory? {
        history.first { $0.identity == .source(source, id) }
    }

    public func entry(serverID: String, id: String) -> ShelfHistory? {
        guard !serverID.isEmpty else { return nil }
        return history.first { $0.identity == .server(serverID, id) }
    }

    public func playbackStart(serverID: String, videoID: String) -> Double? {
        entry(serverID: serverID, id: videoID)?.resumeSeconds
    }

    /// Where to start a video this environment has watched before.
    ///
    /// A finished episode starts from the beginning: resuming two minutes before
    /// the credits is not a favour. nil means "no opinion", so a caller that
    /// knows better (a server's own position) can keep its own guess.
    public func playbackStart(provider: String, videoID: String) -> Double? {
        entry(source: provider, id: videoID)?.resumeSeconds
    }

    public func playbackStart(provider: String, videoID: String, lineID: String, episodeID: String) -> Double? {
        guard let entry = entry(source: provider, id: videoID), entry.lineID == lineID,
              entry.episodeID == episodeID else { return nil }
        return entry.resumeSeconds
    }

    /// The folder holding a comic, if any.
    public func folderHolding(source: String, id: String) -> String? {
        for folder in folders where folder.items.contains(where: { $0.source == source && $0.id == id }) {
            return folder.name
        }
        return nil
    }

    public func folder(named name: String) -> ShelfFolder? {
        folders.first { $0.name == name }
    }

    /// Folder names, with the default one always offered.
    public func folderNames() -> [String] {
        var names = [Self.defaultFolder]
        for folder in folders where !names.contains(folder.name) {
            names.append(folder.name)
        }
        return names
    }

    public var counts: (history: Int, favourites: Int, pictures: Int) {
        (history.count, folders.reduce(0) { $0 + $1.items.count }, pictures.count)
    }

    /// The kept pages, newest first.
    public func keptPages(limit: Int = 60) -> [KeptPage] {
        Array(pictures.prefix(max(0, limit)))
    }

    /// The page to reopen at, given the chapter being opened and how many
    /// pages it has. Nil means "start at the top": a different chapter, or a
    /// page the shelf never got as far as.
    public func resumePage(source: String, id: String, chapterIndex: Int, pageCount: Int) -> Int? {
        guard pageCount > 0,
              let entry = entry(source: source, id: id),
              entry.chapterIndex == chapterIndex,
              let page = entry.page, page > 1, page <= pageCount
        else { return nil }
        return page
    }

    /// Whether this page is already kept, so the reader can show it.
    public func isKept(source: String, comicID: String, url: String) -> Bool {
        pictures.contains { $0.source == source && $0.comicID == comicID && $0.url == url }
    }

    // MARK: Writing

    /// Records a position, moving the comic to the front; one comic appears
    /// once, at its latest chapter.
    /// Records where watching stopped. Called when playback starts and when the
    /// player closes, so an episode opened and abandoned still shows up.
    public func recordVideo(provider: String, videoID: String, title: String, cover: String? = nil,
                            episode: String? = nil, lineID: String? = nil, episodeID: String? = nil,
                            serverID: String? = nil, seconds: Double, duration: Double,
                            episodeIndex: Int = 0, episodeCount: Int? = nil) {
        guard !provider.isEmpty, !videoID.isEmpty,
              let savedSeconds = Int(exactly: seconds.rounded()), savedSeconds >= 0,
              let savedDuration = Int(exactly: duration.rounded()), savedDuration >= 0 else { return }
        var entry = ShelfHistory(provider: provider, videoID: videoID, title: title, cover: cover,
                                 episode: episode, lineID: lineID, episodeID: episodeID, serverID: serverID,
                                 seconds: savedSeconds, duration: savedDuration)
        entry.chapterIndex = episodeIndex
        entry.unitCount = episodeCount
        record(entry)
    }

    public func record(_ entry: ShelfHistory) {
        storePosition(entry)
        if !dirty { arrivals.read(entry) }
    }

    private func storePosition(_ entry: ShelfHistory) {
        guard !entry.source.isEmpty, !entry.id.isEmpty, entry.serverID?.isEmpty != true else {
            lastError = "a reading position needs a source and an id"
            return
        }
        var entry = entry
        _ = entry.cleanServerCover()
        history.removeAll { $0.identity == entry.identity }
        history.insert(entry, at: 0)
        synchronizeDownloadedPage(entry)
        if history.count > Self.historyLimit {
            for dropped in history.dropFirst(Self.historyLimit) where !dropped.isVideo {
                forgetPages(source: dropped.source, id: dropped.id)
            }
            history.removeLast(history.count - Self.historyLimit)
        }
        save()
    }

    /// Groups multiple shelf mutations (such as a backup import) into a single
    /// atomic write when the outermost batch finishes.
    public func performBatch(_ body: () -> Void) {
        batchDepth += 1
        defer {
            batchDepth -= 1
            if batchDepth == 0, dirty {
                writeNow()
            }
        }
        body()
    }

    /// Writes any pending coalesced progress or failed write immediately.
    public func flush() {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        if dirty { writeNow() }
        arrivals.flushAccepted()
    }

    /// Writes how far the reader got, keeping the entry's place in the list:
    /// scrolling is not reading a new chapter. A comic the shelf does not
    /// know is not added. Unchanged positions skip writing, and rapid updates
    /// coalesce onto a single writer until `flush()` or the debounce window.
    @discardableResult
    public func updateProgress(
        source: String,
        id: String,
        chapter: String? = nil,
        chapterIndex: Int? = nil,
        page: Int? = nil,
        percent: Int? = nil
    ) -> Bool {
        guard let index = history.firstIndex(where: { $0.identity == .source(source, id) }) else {
            return false
        }
        var updated = history[index]
        if let chapter { updated.chapter = chapter }
        if let chapterIndex { updated.chapterIndex = chapterIndex }
        if let page { updated.page = max(0, page) }
        if let percent { updated.percent = min(100, max(0, percent)) }
        guard updated != history[index] else {
            return true
        }
        updated.time = Int(Date().timeIntervalSince1970)
        history[index] = updated
        synchronizeDownloadedPage(updated)
        scheduleProgressSave()
        return true
    }

    /// Merges a position from an import without losing a newer local one.
    @discardableResult
    public func merge(_ entry: ShelfHistory) -> Bool {
        guard !entry.source.isEmpty, !entry.id.isEmpty, entry.serverID?.isEmpty != true else { return false }
        if let existing = history.first(where: { $0.identity == entry.identity }),
           existing.time >= entry.time {
            return false
        }
        storePosition(entry)
        return true
    }

    /// Opening a download must not substitute its locally readable chapter for
    /// the catalog. A legacy archive can reuse the known position of the same
    /// chapter; an unrelated legacy chapter must not erase known progress.
    public struct ReadingStart: Equatable, Sendable {
        public let displayed: Int
        public let truncated: Bool
        public init(wanted: Int?, count: Int, previousCount: Int? = nil) {
            displayed = min(max(1, wanted ?? 1), max(1, count))
            truncated = (wanted ?? 0) > count || (previousCount ?? 0) > count
        }
    }

    public func readingStart(source: String, comicID: String, chapterID: String?,
                             matching: ShelfHistory?, count: Int) -> ReadingStart {
        let saved = chapterID.flatMap { downloadPages[pageKey(source, comicID, $0)] }
        let wanted = matching?.page ?? chapterID.flatMap { chapterPage(source: source, comicID: comicID, chapterID: $0) }
        return ReadingStart(wanted: wanted, count: count, previousCount: matching?.pageCount ?? saved?.pageCount)
    }

    public func downloadedPage(for chapter: DownloadStore.Chapter) -> Int? {
        if let page = chapter.resumePage(from: entry(source: chapter.sourceKey, id: chapter.comicID)), page > 0 {
            return page
        }
        return chapterPage(source: chapter.sourceKey, comicID: chapter.comicID, chapterID: chapter.chapterID)
    }

    private func pageKey(_ source: String, _ book: String, _ chapter: String) -> String {
        [source, book, chapter].map { Data($0.utf8).base64EncodedString() }.joined(separator: ":")
    }

    public func chapterPage(source: String, comicID: String, chapterID: String) -> Int? {
        let key = pageKey(source, comicID, chapterID)
        if let saved = downloadPages[key] { return saved.page }
        guard ![source, comicID, chapterID].contains(where: { $0.contains("|") }) else { return nil }
        return downloadPages["\(source)|\(comicID)|\(chapterID)"]?.page
    }

    private func forgetPages(source: String, id: String) {
        let prefix = pageKey(source, id, "")
        let legacy = source + "|" + id + "|"
        downloadPages = downloadPages.filter { !$0.key.hasPrefix(prefix) && !$0.key.hasPrefix(legacy) }
    }

    // Writes are serialized on the main actor. Mirror them in order even if
    // two reads share a timestamp or the reader deliberately turns back.
    private func synchronizeDownloadedPage(_ entry: ShelfHistory) {
        guard !entry.isVideo, let id = entry.chapterID, let page = entry.page, page > 0 else { return }
        guard !id.isEmpty else { return }
        let key = pageKey(entry.source, entry.id, id)
        downloadPages[key] = DownloadedProgress(chapterID: id, page: page,
            pageCount: entry.pageCount ?? page, time: entry.time)
    }

    public func recordDownloadedPage(_ chapter: DownloadStore.Chapter, page: Int, opened: Bool) {
        guard !chapter.pages.isEmpty else { return }
        let existing = entry(source: chapter.sourceKey, id: chapter.comicID)
        guard existing?.isVideo != true else { return }
        let previous = existing
        let sameChapter = previous.map { chapter.matches($0) } ?? false
        let position = chapter.position.flatMap { DownloadStore.ChapterPosition(index: $0.index, total: $0.total) }
        let count = chapter.pages.count
        let page = min(count, max(1, page))
        let now = Int(Date().timeIntervalSince1970)
        if opened, readingStart(source: chapter.sourceKey, comicID: chapter.comicID, chapterID: chapter.chapterID,
                                matching: sameChapter ? existing : nil, count: count).truncated { return }
        defer {
            if opened && !dirty {
                arrivals.read(ArrivalWork(.comic, chapter.sourceKey, chapter.comicID), unit: chapter.chapterID)
            }
        }
        let key = pageKey(chapter.sourceKey, chapter.comicID, chapter.chapterID)
        downloadPages[key] = DownloadedProgress(chapterID: chapter.chapterID, page: page, pageCount: count, time: now)
        guard position != nil || sameChapter || previous == nil || previous?.chapterPositionUnknown == true else {
            if opened { save() } else { scheduleProgressSave() }
            return
        }
        let priorStamp = previous?.catalogUpdatedAt ?? previous?.time ?? 0
        let archiveStamp = chapter.positionUpdatedAt ?? 0
        let trustedCatalog: Bool = {
            guard let position else { return false }
            guard let previous else { return true }
            if previous.chapterPositionUnknown == true || previous.unitCount == nil { return true }
            if previous.unitCount == position.total && (!sameChapter || previous.chapterIndex == position.index) { return true }
            return archiveStamp > priorStamp
        }()
        let comic = previous?.comic ?? ShelfComic(source: chapter.sourceKey, id: chapter.comicID, title: chapter.comicTitle)
        var updated = previous ?? ShelfHistory(comic: comic)
        updated.chapter = chapter.chapterTitle
        updated.chapterID = chapter.chapterID
        updated.page = page
        updated.percent = Int((100 * Double(page) / Double(count)).rounded())
        updated.pageCount = count
        if let position, trustedCatalog {
            updated.chapterIndex = position.index
            updated.unitCount = position.total
            updated.chapterPositionUnknown = nil
            updated.catalogUpdatedAt = max(archiveStamp, priorStamp)
        } else if position == nil && previous == nil {
            updated.chapterPositionUnknown = true
            updated.unitCount = nil
        } else if position == nil && previous?.chapterPositionUnknown == true {
            updated.chapterIndex = 0
            updated.chapterPositionUnknown = true
        }
        if sameChapter {
            updated.time = now
            if let previous, let index = history.firstIndex(of: previous) { history.remove(at: index) }
            history.insert(updated, at: 0)
            if opened { save() } else { scheduleProgressSave() }
        } else if previous == nil || previous?.chapterPositionUnknown == true || (position != nil && trustedCatalog) {
            updated.time = now
            storePosition(updated)
        } else if opened {
            save()
        } else {
            scheduleProgressSave()
        }
    }

    public func forgetHistory(source: String, id: String) {
        let before = history.count
        let pages = downloadPages.count
        forgetPages(source: source, id: id)
        history.removeAll { $0.identity == .source(source, id) }
        guard history.count != before || pages != downloadPages.count else { return }
        save()
    }

    public func forgetHistory(serverID: String, id: String) {
        guard !serverID.isEmpty else { return }
        let before = history.count
        history.removeAll { $0.identity == .server(serverID, id) }
        if history.count != before { save() }
    }

    private func checkSelection(_ expected: CatalogSnapshot) throws {
        guard expected.owner == receiptOwner, expected.favoritesRevision == favoritesRevision else {
            throw CoreError("收藏已更新或环境已切换，请刷新后重试。")
        }
        guard batchDepth == 0 else { throw CoreError("书架仍在批量写入，请稍后重试。") }
    }

    /// Set membership explicitly. Only the favorites portion must still match:
    /// a new reading position is preserved and committed along with this edit.
    @discardableResult
    public func setFavorite(_ comic: ShelfComic, kept: Bool, expecting expected: CatalogSnapshot) throws -> CatalogSnapshot {
        try checkSelection(expected)
        guard !comic.source.isEmpty, !comic.id.isEmpty else { throw CoreError("缺少收藏来源或作品标识。") }
        let present = folderHolding(source: comic.source, id: comic.id) != nil
        if present == kept {
            if dirty { try replaceFavorites(with: folders) }
        } else if kept {
            try insertFavorite(comic, into: Self.defaultFolder, at: nil)
        } else {
            _ = try removeFromAllFolders([comic])
        }
        return catalogSnapshot
    }

    /// Keeps a comic in a folder, creating the folder. Returns whether it was
    /// new there.
    @discardableResult
    public func add(_ comic: ShelfComic, to folderName: String = ShelfStore.defaultFolder, at position: Int? = nil) -> Bool {
        do { return try insertFavorite(comic, into: folderName, at: position) }
        catch { lastError = "未能保存书架变更：\(error.localizedDescription)"; return false }
    }

    @discardableResult
    private func insertFavorite(_ comic: ShelfComic, into folderName: String, at position: Int?) throws -> Bool {
        let name = folderName.isEmpty ? Self.defaultFolder : folderName
        var updated = folders
        if let index = updated.firstIndex(where: { $0.name == name }) {
            if updated[index].items.contains(where: { $0.key == comic.key }) { return false }
            let count = updated[index].items.count
            updated[index].items.insert(comic, at: min(count, max(0, position ?? count)))
        } else {
            updated.append(ShelfFolder(name: name, items: [comic]))
        }
        try replaceFavorites(with: updated)
        removals[name]?.invalidate(comic.key)
        lastError = nil
        return true
    }

    public func remove(_ comic: ShelfComic, from folderName: String? = nil) {
        let name = folderName ?? folderHolding(source: comic.source, id: comic.id) ?? Self.defaultFolder
        guard let index = folders.firstIndex(where: { $0.name == name }) else { return }
        var updated = folders
        let before = updated[index].items.count
        updated[index].items.removeAll { $0.key == comic.key }
        guard updated[index].items.count != before else { return }
        do { try replaceFavorites(with: updated) }
        catch { lastError = "未能保存书架变更：\(error.localizedDescription)" }
    }

    /// One removal receipt preserves the actual entry and its original position
    /// in every folder, including different metadata for the same work.
    public struct RemovedFavorite: Sendable {
        public let folder: String
        public var workKey: String { comic.key }
        let index: Int
        let comic: ShelfComic
        let originalKeys: [String]
        let owner: UUID
        let ticket: ShelfUndo.Ticket
    }

    private let receiptOwner = UUID()
    @ObservationIgnored private var removals: [String: ShelfUndo.Tickets] = [:]

    public func removeFromAllFolders(_ comics: [ShelfComic], expecting expected: CatalogSnapshot) throws -> [RemovedFavorite] {
        try checkSelection(expected)
        return try removeFromAllFolders(comics)
    }

    public func removeFromAllFolders(_ comics: [ShelfComic]) throws -> [RemovedFavorite] {
        guard batchDepth == 0 else { throw CoreError("书架仍在批量写入，请稍后重试。") }
        let ticket = ShelfUndo.Ticket()
        let idsBySource = Dictionary(grouping: comics, by: \.source).mapValues { Set($0.map(\.id)) }
        func selected(_ comic: ShelfComic) -> Bool { idsBySource[comic.source]?.contains(comic.id) == true }
        var updated = folders
        var removed: [RemovedFavorite] = []
        for index in folders.indices {
            let folder = folders[index]
            let keys = folder.items.map(\.key)
            for (position, item) in folder.items.enumerated() where selected(item) {
                removed.append(RemovedFavorite(folder: folder.name, index: position, comic: item,
                                                originalKeys: keys, owner: receiptOwner, ticket: ticket))
            }
            updated[index].items.removeAll(where: selected)
        }
        if !removed.isEmpty || dirty {
            try replaceFavorites(with: updated)
            for (name, receipts) in Dictionary(grouping: removed, by: \.folder) {
                removals[name, default: ShelfUndo.Tickets()].record(receipts.map(\.workKey), ticket: ticket)
            }
        }
        return removed
    }

    public func restoreFavorites(_ removed: [RemovedFavorite]) throws {
        guard !removed.isEmpty else { return }
        guard batchDepth == 0 else { throw CoreError("书架仍在批量写入，请稍后重试。") }
        guard removed.allSatisfy({ $0.owner == receiptOwner }) else { throw CoreError("无法跨环境撤销收藏。") }
        var updated = folders
        let folderNames = Set(removed.map(\.folder))
        for name in folderNames {
            guard updated.contains(where: { $0.name == name }) else {
                throw CoreError("收藏夹“\(name)”已删除或重命名，无法撤销到该收藏夹。")
            }
        }
        for name in folderNames {
            let receipts = removed.filter { $0.folder == name }.sorted { $0.index < $1.index }
            guard let folderIndex = updated.firstIndex(where: { $0.name == name }) else { continue }
            let present = Set(updated[folderIndex].items.map(\.key))
            for receipt in receipts where !present.contains(receipt.workKey) {
                guard removals[name]?.accepts(receipt.workKey, ticket: receipt.ticket) == true else {
                    throw CoreError("这条收藏已再次变更，不能撤销旧操作。")
                }
            }
            updated[folderIndex].items = ShelfUndo.restore(original: receipts[0].originalKeys,
                removed: receipts.map(\.comic), current: updated[folderIndex].items,
                additionsAtFront: false, key: { $0.key })
        }
        if updated != folders || dirty { try replaceFavorites(with: updated) }
        for receipt in removed { removals[receipt.folder]?.invalidate(receipt.workKey) }
    }

    /// Moves a comic between folders, reporting whether anything changed.
    @discardableResult
    public func move(_ comic: ShelfComic, from origin: String? = nil, to folderName: String) -> Bool {
        let name = folderName.isEmpty ? Self.defaultFolder : folderName
        guard let sourceName = origin ?? folderHolding(source: comic.source, id: comic.id), sourceName != name,
              let source = folders.firstIndex(where: { $0.name == sourceName }),
              let offset = folders[source].items.firstIndex(where: { $0.source == comic.source && $0.id == comic.id }) else { return false }
        var updated = folders
        let stored = updated[source].items.remove(at: offset)
        if let target = updated.firstIndex(where: { $0.name == name }) {
            guard !updated[target].items.contains(where: { $0.source == stored.source && $0.id == stored.id }) else {
                lastError = "目标收藏夹已有这部作品，已保留两边的收藏。"
                return false
            }
            updated[target].items.append(stored)
        } else { updated.append(ShelfFolder(name: name, items: [stored])) }
        do {
            try replaceFavorites(with: updated)
            removals[name]?.invalidate(stored.key)
            return true
        } catch { lastError = error.localizedDescription; return false }
    }

    public func createFolder(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !folders.contains(where: { $0.name == trimmed }) else { return }
        folders.append(ShelfFolder(name: trimmed))
        save()
    }

    public func renameFolder(_ name: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != name,
              !folders.contains(where: { $0.name == trimmed }),
              let index = folders.firstIndex(where: { $0.name == name })
        else { return }
        folders[index].name = trimmed
        let tickets = removals.removeValue(forKey: name)
        removals[trimmed] = tickets
        save()
    }

    public func deleteFolder(_ name: String) {
        let before = folders.count
        folders.removeAll { $0.name == name }
        guard folders.count != before else { return }
        removals[name] = nil
        save()
    }

    // MARK: Kept pages

    /// Keeps one page, moving it to the front. Returns false when it was
    /// already there under the same address.
    @discardableResult
    public func keepPage(_ page: KeptPage) -> Bool {
        guard !page.source.isEmpty, !page.comicID.isEmpty, !page.url.isEmpty else {
            lastError = "a kept page needs a source, a comic and an address"
            return false
        }
        let moved = pictures.contains { $0.id == page.id }
        pictures.removeAll { $0.id == page.id }
        pictures.insert(page, at: 0)
        save()
        return !moved
    }

    public func forgetPage(_ page: KeptPage) {
        let before = pictures.count
        pictures.removeAll { $0.id == page.id }
        guard pictures.count != before else { return }
        save()
    }

    /// Merges a page from an import without pushing an older copy over a
    /// newer one.
    @discardableResult
    public func merge(_ page: KeptPage) -> Bool {
        if let existing = pictures.first(where: { $0.id == page.id }), existing.time >= page.time {
            return false
        }
        _ = keepPage(page)
        return true
    }

    // MARK: Storage

    private struct File: Codable {
        var history: [ShelfHistory]
        var folders: [ShelfFolder]
        /// Omitted when empty, so an older desktop build reads this file as
        /// before.
        var pictures: [KeptPage]?
        var downloadPages: [String: DownloadedProgress]?
    }

    private func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            var file = try decoder.decode(File.self, from: data)
            var needsCleanup = false
            for index in file.history.indices {
                if file.history[index].cleanServerCover() { needsCleanup = true }
            }
            // Older versions could append a second row after a rename. Only
            // collapse proven duplicates. Equal timestamps keep the first row.
            var latest: [ShelfHistory.Identity: Int] = [:]
            for (index, row) in file.history.enumerated() {
                guard case .server(let server, _) = row.identity, !server.isEmpty, !row.id.isEmpty else { continue }
                if let prior = latest[row.identity], file.history[prior].time >= row.time { continue }
                latest[row.identity] = index
            }
            history = file.history.enumerated().compactMap { index, row in
                if let winner = latest[row.identity], winner != index { return nil }
                return row
            }
            folders = file.folders
            pictures = file.pictures ?? []
            downloadPages = file.downloadPages ?? [:]
            // Publish only cleaned rows. Atomic failure leaves the original
            // untouched and the in-memory shelf dirty for flush() to retry.
            if needsCleanup { save() }
        } catch {
            // A broken file is reported, not silently replaced: the reader can
            // still see the error and the file stays for repair. It is also copied
            // aside, because the next recorded page would save an empty shelf over
            // it — the loss would come from the save, not from the decode.
            let kept = StoreRescue.keepCopy(of: url)
            lastError = "reading shelf.json: \(error.localizedDescription)"
                + (kept.map { ", 旧数据已另存为 \($0.lastPathComponent)" } ?? "")
        }
    }

    private func save() {
        dirty = true
        if batchDepth > 0 { return }
        writeNow()
    }

    private func scheduleProgressSave() {
        dirty = true
        if batchDepth > 0 { return }
        guard !inMemory else { return }
        progressSaveTask?.cancel()
        let delay = progressSaveDelay
        progressSaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.flush()
        }
    }

    private func writeNow() {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        guard !inMemory else {
            dirty = false
            return
        }
        do {
            try persist(folders)
            dirty = false
            arrivals.comics(folders)
        } catch {
            // Keep dirty set so the next flush() or mutation retries writing.
            dirty = true
        }
    }

    private func replaceFavorites(with updated: [ShelfFolder]) throws {
        if batchDepth > 0 {
            folders = updated
            dirty = true
            return
        }
        // Commit on disk before publishing the new shelf or an undo receipt.
        // On failure neither the existing favorites nor pending progress is lost.
        if !inMemory { try persist(updated) }
        folders = updated
        arrivals.comics(folders)
        progressSaveTask?.cancel()
        progressSaveTask = nil
        dirty = false
    }

    private func persist(_ favorites: [ShelfFolder]) throws {
        do {
            let file = File(history: history, folders: favorites,
                            pictures: pictures.isEmpty ? nil : pictures,
                            downloadPages: downloadPages.isEmpty ? nil : downloadPages)
            let data = try encoder.encode(file)
            if let fileWriter {
                try fileWriter(data, url)
            } else {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
            diskWriteCount += 1
            lastError = nil
        } catch {
            lastError = "writing shelf.json: \(error.localizedDescription)"
            throw error
        }
    }
}
