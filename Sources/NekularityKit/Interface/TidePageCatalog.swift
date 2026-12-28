import Foundation

/// One real item from the app's local stores, in the shape a declarative page
/// draws. It carries no credentials, request headers or private URLs beyond
/// the cover address the existing library already uses.
public struct TidePageWork: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case comic
        case novel
        case video
    }

    public var id: String
    public var kind: Kind
    /// The raw id inside its source; `id` is prefixed for stable identity.
    public var itemID: String
    public var title: String
    public var subtitle: String?
    public var sourceKey: String
    /// Stable media-server identifier when this work comes from a server
    /// playback record. Nil for normal sources and local items.
    public var serverID: String?
    public var cover: String?
    public var chapter: String?
    public var totalChapters: Int
    public var progress: Double
    public var progressLabel: String?
    public var updatedAt: TimeInterval
    public var isFavorite: Bool
    public var isFollowing: Bool

    public init(id: String, kind: Kind, itemID: String, title: String,
                subtitle: String? = nil, sourceKey: String, serverID: String? = nil,
                cover: String? = nil, chapter: String? = nil, totalChapters: Int = 0,
                progress: Double = 0, progressLabel: String? = nil,
                updatedAt: TimeInterval = 0, isFavorite: Bool = false,
                isFollowing: Bool = false) {
        let normalizedServer = serverID?.isEmpty == false ? serverID : nil
        self.id = id
        self.kind = kind
        self.itemID = itemID
        self.title = title
        self.subtitle = subtitle
        self.sourceKey = sourceKey
        self.serverID = normalizedServer
        // Media-server items never carry server history cover URLs (which may
        // embed tokens or private hosts); artwork resolves via (serverID, itemID).
        self.cover = normalizedServer == nil ? cover : nil
        self.chapter = chapter
        self.totalChapters = totalChapters
        self.progress = min(1, max(0, progress))
        self.progressLabel = progressLabel
        self.updatedAt = updatedAt
        self.isFavorite = normalizedServer == nil && isFavorite
        self.isFollowing = isFollowing
    }

    public var isMediaServer: Bool {
        if let serverID, !serverID.isEmpty { return true }
        return false
    }

    /// Builds a video-history `TidePageWork` using `ShelfHistory.key` so media
    /// server entries stay isolated by `(serverID, itemID)` across renames and
    /// display-name collisions, never carrying server cover URLs or matching
    /// normal source watchlists by display name.
    public static func videoHistory(_ entry: ShelfHistory, isFavorite: Bool,
                                    progressLabel: String? = nil) -> TidePageWork {
        let serverID = entry.serverID?.isEmpty == false ? entry.serverID : nil
        // Real zero is a position; a missing clock may still have a legacy
        // percentage. Neither the label nor that fallback grants resume.
        let fraction: Double
        let label: String?
        if let seconds = entry.seconds, seconds >= 0, let duration = entry.duration, duration > 0 {
            fraction = PlaybackProgress.fraction(position: Double(seconds), duration: Double(duration))
            label = "\(clock(seconds)) / \(clock(duration))"
        } else if let percent = entry.percent, (0...100).contains(percent) {
            fraction = Double(percent) / 100
            label = "\(percent)%"
        } else {
            fraction = 0
            label = nil
        }
        return TidePageWork(
            id: "video." + entry.key,
            kind: .video,
            itemID: entry.id,
            title: entry.title,
            subtitle: entry.chapter,
            sourceKey: entry.source,
            serverID: serverID,
            cover: serverID == nil ? entry.cover : nil,
            progress: fraction,
            progressLabel: progressLabel ?? label,
            updatedAt: TimeInterval(entry.time),
            isFavorite: serverID == nil && isFavorite)
    }

    // Stored seconds are integral. Double(Int.max) rounds up to 2^63 and
    // printf's %d would also truncate large hour counts.
    private static func clock(_ seconds: Int) -> String {
        func padded(_ part: Int) -> String { part < 10 ? "0\(part)" : "\(part)" }
        let hours = seconds / 3600
        let minutes = seconds % 3600 / 60
        let rest = padded(seconds % 60)
        return hours > 0 ? "\(hours):\(padded(minutes)):\(rest)" : "\(minutes):\(rest)"
    }

    public var isCompleted: Bool { progress >= 0.999 }

    /// Merges two records for the same work. A newer record wins for progress
    /// and time, while favourite/following flags and missing metadata are kept
    /// from either side. This is the only merge rule the page data uses.
    public func merged(with other: TidePageWork) -> TidePageWork {
        var next = updatedAt > other.updatedAt ? self : other
        next.serverID = next.serverID ?? serverID ?? other.serverID
        if next.isMediaServer {
            next.isFavorite = false
            next.cover = nil
        } else {
            next.isFavorite = isFavorite || other.isFavorite
            next.cover = next.cover ?? cover ?? other.cover
        }
        next.isFollowing = isFollowing || other.isFollowing
        next.subtitle = next.subtitle ?? subtitle ?? other.subtitle
        // Chapter and label describe the selected position. Do not inherit
        // them from another history entry after progress moved or was reset.
        next.totalChapters = max(totalChapters, other.totalChapters)
        // A later read may intentionally be earlier in the work. Never mix
        // its timestamp and label with a high-water mark from an older row.
        return next
    }

    public var kindTitle: String {
        switch kind {
        case .comic: "漫画"
        case .novel: "小说"
        case .video: "视频"
        }
    }

    public var actionTitle: String {
        if isCompleted { return kind == .video ? "回看" : "重新阅读" }
        if progress > 0 { return kind == .video ? "继续观看" : "继续阅读" }
        return kind == .video ? "开始观看" : "开始阅读"
    }
}

/// A snapshot of what the home page can draw, built by the app from its
/// existing stores (shelf, novels, history, video watchlist, searches,
/// downloads and local media). The kit only decides how those records are
/// filtered for a declarative page, which keeps the rules testable.
public struct TidePageRecord: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String?

    public init(id: String, title: String, detail: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
    }
}

public struct TidePageCatalog: Sendable, Hashable {
    /// Counts are local to this snapshot, never remote totals. A failed
    /// input only invalidates queries which depend on that input.
    public enum Missing: Sendable, Hashable, CaseIterable {
        case shelf, novels, watchlist, searches, upcoming, downloads, localComics, localVideos, sources, following
    }

    public struct Page<Item: Sendable & Hashable>: Sendable, Hashable {
        public let items: [Item]
        /// Matching works or records before truncation. For a summary row
        /// this is the quantity it describes, not the number of rows (one).
        public let total: Int?
        /// A missing input can leave partial rows. An unknown authoritative
        /// count alone (e.g. local recommendation fallback) is not a failure.
        public let hasUnavailableInput: Bool
        /// Another slice is available in this same snapshot. Never a remote cursor.
        public let nextOffset: Int?

        init(items: [Item], total: Int?, nextOffset: Int?, hasUnavailableInput: Bool = false) {
            self.items = items
            self.total = total
            self.nextOffset = nextOffset
            self.hasUnavailableInput = hasUnavailableInput
        }
    }

    public var missing: Set<Missing> = []
    private var orderedWorks: [TidePageWork]
    public var works: [TidePageWork] {
        get { orderedWorks }
        set {
            orderedWorks = Self.unique(newValue)
            // Preserve the snapshot verdict only for rows that survived the
            // edit unchanged. An ID alone could match a new playback record.
            nonResumableVideos.formIntersection(orderedWorks)
        }
    }
    private var nonResumableVideos: Set<TidePageWork> = []
    public var searchQueries: [String]
    private var datedRows: [TidePageRecord] = []
    public var upcoming: [String] {
        get { datedRows.map(\.title) }
        set {
            datedRows = newValue.enumerated().map { TidePageRecord(id: "upcoming.\($0.offset)", title: $0.element) }
        }
    }
    public var downloadsCount: Int
    public var localComicsCount: Int
    public var localVideosCount: Int
    public var enabledSources: Int

    /// Static, credential-free, cover-URL-free catalog used in `interactive: false`
    /// preview mode so editing, rotation and redraws never touch live stores,
    /// UserDefaults, network or media-server artwork.
    public static let previewSample = TidePageCatalog(
        works: [
            TidePageWork(id: "preview.comic.1", kind: .comic, itemID: "1",
                         title: "示例漫画", subtitle: "预览占位",
                         sourceKey: "preview", cover: nil,
                         chapter: "第 3 话", totalChapters: 12,
                         progress: 0.35, progressLabel: "第 3 话 · 35%",
                         updatedAt: 300, isFavorite: true),
            TidePageWork(id: "preview.novel.1", kind: .novel, itemID: "2",
                         title: "示例小说", subtitle: "预览占位",
                         sourceKey: "preview", cover: nil,
                         chapter: "第 8 章", totalChapters: 20,
                         progress: 0.4, progressLabel: "第 8 章 · 40%",
                         updatedAt: 200, isFavorite: true),
            TidePageWork(id: "preview.video.1", kind: .video, itemID: "3",
                         title: "示例视频", subtitle: "第 1 集",
                         sourceKey: "preview", cover: nil,
                         progress: 0.25, progressLabel: "05:00 / 20:00",
                         updatedAt: 100, isFavorite: false)
        ],
        searchQueries: ["示例搜索"],
        upcoming: [],
        downloadsCount: 0,
        localComicsCount: 0,
        localVideosCount: 0,
        enabledSources: 0)

    public init(works: [TidePageWork] = [], searchQueries: [String] = [],
                upcoming: [String] = [], downloadsCount: Int = 0,
                localComicsCount: Int = 0, localVideosCount: Int = 0,
                enabledSources: Int = 0) {
        self.orderedWorks = Self.unique(works)
        self.searchQueries = searchQueries
        self.downloadsCount = downloadsCount
        self.localComicsCount = localComicsCount
        self.localVideosCount = localVideosCount
        self.enabledSources = enabledSources
        self.upcoming = upcoming
    }

    /// Only the host's existing date window, reduced before snapshot comparison.
    /// The provider's YYYY-MM-DD is a calendar day, not a local broadcast time.
    public static func calendarRecords(_ entries: [(info: SeriesInfo, airs: Date)]) -> [TidePageRecord] {
        entries.sorted {
            $0.airs == $1.airs ? $0.info.key < $1.info.key : $0.airs < $1.airs
        }.compactMap { entry in
            let info = entry.info
            guard let episode = info.nextEpisode else { return nil }
            return TidePageRecord(id: info.key,
                                  title: "\(episode.airDate) · \(info.name) · S\(episode.season)E\(episode.number)",
                                  detail: info.source == "tmdb" ? "TMDB" : nil)
        }
    }

    /// Project committed values only. The host decodes its own watchlist;
    /// nil means unreadable, not an empty list. No Store or credential escapes.
    public init(shelf: ShelfStore.CatalogSnapshot, novels: NovelShelfStore.CatalogSnapshot,
                watchlist: [(source: String, id: String, title: String, cover: String?)]?,
                upcoming: [TidePageRecord]? = nil) {
        var rows: [TidePageWork] = []
        for folder in shelf.folders {
            for item in folder.items {
                rows.append(TidePageWork(id: "comic." + item.key, kind: .comic, itemID: item.id,
                                         title: item.title, subtitle: item.author, sourceKey: item.source,
                                         cover: item.cover, isFavorite: true))
            }
        }
        for entry in shelf.history where !entry.isVideo {
            var label = entry.chapter
            if let chapter = entry.chapter, let page = entry.page, let total = entry.pageCount, total > 0 {
                label = "\(chapter) · \(page)/\(total) 页"
            } else if let chapter = entry.chapter, let percent = entry.percent {
                label = "\(chapter) · \(percent)%"
            }
            rows.append(TidePageWork(id: "comic." + entry.key, kind: .comic, itemID: entry.id,
                                     title: entry.title, subtitle: entry.author, sourceKey: entry.source,
                                     cover: entry.cover, chapter: entry.chapter, totalChapters: entry.unitCount ?? 0,
                                     progress: entry.workFraction, progressLabel: label, updatedAt: TimeInterval(entry.time)))
        }
        // The shelf's updatedAt is a metadata refresh, not reading activity.
        var counts: [String: Int] = [:]
        for item in novels.items {
            counts[item.key] = max(counts[item.key] ?? 0, item.totalChapters)
            rows.append(TidePageWork(id: "novel." + item.key, kind: .novel, itemID: item.novelID,
                                     title: item.title, subtitle: item.author, sourceKey: item.source,
                                     cover: item.cover, totalChapters: item.totalChapters, isFavorite: true))
        }
        for saved in novels.progress {
            let count = counts[saved.key] ?? 0
            let fraction = ShelfProgress.fraction(index: saved.chapterIndex, count: count, within: saved.progress)
            let chapter = saved.chapterTitle ?? "第 \(UInt(max(0, saved.chapterIndex)) + 1) 章"
            rows.append(TidePageWork(id: "novel." + saved.key, kind: .novel, itemID: saved.novelID,
                                     title: saved.title, subtitle: saved.author, sourceKey: saved.source,
                                     cover: saved.cover, chapter: saved.chapterTitle, totalChapters: count,
                                     progress: fraction, progressLabel: "\(chapter) · \(saved.percent)%",
                                     updatedAt: TimeInterval(saved.updatedAt)))
        }
        for item in watchlist ?? [] {
            rows.append(TidePageWork(id: "video." + item.source + "/" + item.id, kind: .video, itemID: item.id,
                                     title: item.title, sourceKey: item.source, cover: item.cover, isFavorite: true))
        }
        var excluded = Set<String>()
        let videos = Dictionary(shelf.history.filter(\.isVideo).map { ($0.key, $0) },
                                uniquingKeysWith: { $0.time >= $1.time ? $0 : $1 })
        for entry in videos.values {
            let video = TidePageWork.videoHistory(entry, isFavorite: false)
            if entry.resumeSeconds == nil { excluded.insert(video.id) }
            rows.append(video)
        }
        self.init(works: rows)
        orderedWorks.sort {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite }
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        datedRows = upcoming ?? []
        if upcoming == nil { missing.insert(.upcoming) }
        nonResumableVideos = Set(orderedWorks.filter { excluded.contains($0.id) })
        if watchlist == nil { missing.insert(.watchlist) }
        missing.insert(.following)
    }

    private static func unique(_ rows: [TidePageWork]) -> [TidePageWork] {
        var positions: [String: Int] = [:]
        var result: [TidePageWork] = []
        for row in rows {
            if let index = positions[row.id] {
                result[index] = result[index].merged(with: row)
            } else {
                positions[row.id] = result.count
                result.append(row)
            }
        }
        return result
    }

    /// Pack the ordered prefix of a script grid into the renderer's existing
    /// row budget. Never skip an oversized next card to fill a previous gap.
    public static func visibleRows(spans: [Int], columns: Int, rows: Int) -> [Range<Int>] {
        guard columns > 0, rows > 0 else { return [] }
        var ranges = [Range<Int>]()
        var start = 0
        var used = 0
        for (index, requested) in spans.enumerated() {
            let span = max(1, min(requested, columns))
            if span > columns - used {
                ranges.append(start..<index)
                guard ranges.count < rows else { return ranges }
                start = index
                used = 0
            }
            used += span
        }
        if start < spans.count { ranges.append(start..<spans.count) }
        return ranges
    }

    /// Source and media kind intersect; modules form a union. Matching, ordering
    /// and counting happen before the component cap. A zero limit only counts.
    public func workPage(for source: TidePageSource, modules: [TidePageModule] = [],
                         kind: TidePageWork.Kind? = nil, offset: Int = 0,
                         limit: Int = 8, sort: TideSort = .recent) -> Page<TidePageWork> {
        let wanted = Set(modules)
        switch source {
        case .searches, .downloads, .localComics, .localVideos, .sources, .upcoming:
            let records = recordPage(for: source, limit: 0)
            return Page(items: [], total: nil, nextOffset: nil, hasUnavailableInput: records.hasUnavailableInput)
        default: break
        }
        var out = works.filter { work in
            guard kind == nil || work.kind == kind, matchesSource(work, source: source) else { return false }
            return wanted.isEmpty || wanted.contains(where: { matches(work, module: $0) })
        }
        let unavailable = !inputsAvailable(source, modules: wanted, kind: kind)
        let fallback = wanted.contains(.recommend) || wanted.contains(.updated)
        let total = unavailable || fallback ? nil : out.count
        let start = min(out.count, max(0, offset))
        let end = min(out.count, start + min(24, max(0, limit)))
        guard start < end else {
            return Page(items: [], total: total, nextOffset: nil, hasUnavailableInput: unavailable)
        }
        // Swift's stable sort preserves the projection's tie-breaks.
        switch sort {
        case .recent: out.sort { $0.updatedAt > $1.updatedAt }
        case .progress: out.sort { $0.progress > $1.progress }
        case .title: out.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return Page(items: Array(out[start..<end]), total: total, nextOffset: end < out.count ? end : nil,
                    hasUnavailableInput: unavailable)
    }

    private func inputsAvailable(_ source: TidePageSource, modules: Set<TidePageModule>,
                                 kind: TidePageWork.Kind?) -> Bool {
        if modules.contains(.following) && missing.contains(.following) { return false }
        let comics = kind == nil || kind == .comic
        let novels = kind == nil || kind == .novel
        let videos = kind == nil || kind == .video
        switch source {
        case .continueWatching:
            return !videos || (!missing.contains(.shelf) && !(modules.contains(.favorite) && missing.contains(.watchlist)))
        case .continueReading:
            return !(comics && missing.contains(.shelf) || novels && missing.contains(.novels))
        case .all, .library, .favorites, .history:
            if novels && missing.contains(.novels) { return false }
            let mixed = source == .all || source == .library
            let allLocal = mixed && (modules.isEmpty || modules.contains(.recommend) || modules.contains(.updated))
            let needsHistory = source == .history || allLocal || modules.contains(.history) || modules.contains(.resume)
            let needsWatchlist = source == .favorites || allLocal || modules.contains(.favorite)
            if (comics || (videos && needsHistory)) && missing.contains(.shelf) { return false }
            return !videos || !needsWatchlist || !missing.contains(.watchlist)
        default: return false
        }
    }

    public func works(for source: TidePageSource, modules: [TidePageModule],
                      limit: Int = 8, sort: TideSort = .recent) -> [TidePageWork] {
        workPage(for: source, modules: modules, limit: max(1, limit), sort: sort).items
    }

    /// Non-work records exposed by the existing app stores. They are still
    /// read-only snapshots and never become arbitrary queries.
    public func records(for source: TidePageSource, limit: Int = 24) -> [TidePageRecord] {
        recordPage(for: source, limit: max(1, limit)).items
    }

    /// Referenced interfaces may override a node's limit after validation.
    /// The search bar still has the same 0...6 budget as a literal node.
    public func searchBarPage(limit: Int = 3) -> Page<TidePageRecord> {
        let page = recordPage(for: .searches, limit: min(6, limit))
        return Page(items: page.items, total: page.total, nextOffset: nil,
                    hasUnavailableInput: page.hasUnavailableInput)
    }

    public func recordPage(for source: TidePageSource, offset: Int = 0,
                           limit: Int = 24) -> Page<TidePageRecord> {
        let cap = min(100, max(0, limit))
        func rows(_ count: Int, _ input: Missing, item: (Int) -> TidePageRecord) -> Page<TidePageRecord> {
            guard !missing.contains(input) else {
                return Page(items: [], total: nil, nextOffset: nil, hasUnavailableInput: true)
            }
            let start = min(count, max(0, offset))
            let end = min(count, start + cap)
            return Page(items: (start..<end).map(item), total: count,
                        nextOffset: cap > 0 && end < count ? end : nil)
        }
        func summary(_ title: String, _ count: Int, _ unit: String, _ input: Missing) -> Page<TidePageRecord> {
            let total = missing.contains(input) || count < 0 ? nil : count
            let item = TidePageRecord(id: source.rawValue, title: title,
                                      detail: total.map { "\($0) \(unit)" } ?? "暂不可用")
            return Page(items: offset <= 0 && cap > 0 ? [item] : [], total: total, nextOffset: nil,
                        hasUnavailableInput: total == nil)
        }
        switch source {
        case .searches:
            return rows(searchQueries.count, .searches) { TidePageRecord(id: "search.\($0)", title: searchQueries[$0]) }
        case .upcoming: return rows(datedRows.count, .upcoming) { datedRows[$0] }
        case .downloads: return summary("已下载", downloadsCount, "话", .downloads)
        case .localComics: return summary("本地漫画", localComicsCount, "部", .localComics)
        case .localVideos: return summary("本机视频", localVideosCount, "个", .localVideos)
        case .sources: return summary("已启用内容源", enabledSources, "个", .sources)
        default: return Page(items: [], total: nil, nextOffset: nil)
        }
    }

    private func matchesSource(_ work: TidePageWork, source: TidePageSource) -> Bool {
        // Only the continue sources hide a finished work. Catching up is not
        // the same as finishing, and a finished work must never be removed
        // from favourites, the library or the mixed source.
        switch source {
        case .all:
            return true
        case .continueReading:
            return work.kind != .video && work.progress > 0 && !work.isCompleted
        case .continueWatching:
            return work.kind == .video && canResume(work)
        case .favorites:
            return work.isFavorite
        case .history:
            return work.updatedAt > 0
        case .library:
            return work.isFavorite || work.progress > 0 || work.updatedAt > 0
        case .searches, .downloads, .localComics, .localVideos, .upcoming, .sources:
            return false
        }
    }

    private func canResume(_ work: TidePageWork) -> Bool {
        work.progress > 0 && !work.isCompleted && !nonResumableVideos.contains(work)
    }

    private func matches(_ work: TidePageWork, module: TidePageModule) -> Bool {
        switch module {
        case .recommend, .updated:
            return true
        case .following:
            return work.isFollowing
        case .favorite:
            return work.isFavorite
        case .history:
            return work.updatedAt > 0
        case .resume:
            return canResume(work)
        }
    }
}

/// Runtime side-effect boundary between preview (`interactive: false`) and
/// applied (`interactive: true`) rendering. In preview mode, scripts, network
/// artwork fetches, live-store reads and write mutations are all disabled while
/// capability diagnostics remain visible.
public struct TideRenderPolicy: Sendable, Hashable {
    public let interactive: Bool

    public init(interactive: Bool) {
        self.interactive = interactive
    }

    public var allowsScripts: Bool { interactive }
    public var allowsLiveArtwork: Bool { interactive }
    public var allowsLiveCatalog: Bool { interactive }
    public var allowsMutations: Bool { interactive }
    public var showsDiagnostics: Bool { true }
}
