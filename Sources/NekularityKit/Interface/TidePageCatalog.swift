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
        let percent = entry.videoPercent ?? 0
        return TidePageWork(
            id: "video." + entry.key,
            kind: .video,
            itemID: entry.id,
            title: entry.title,
            subtitle: entry.chapter,
            sourceKey: entry.source,
            serverID: serverID,
            cover: serverID == nil ? entry.cover : nil,
            progress: Double(percent) / 100,
            progressLabel: progressLabel,
            updatedAt: TimeInterval(entry.time),
            isFavorite: serverID == nil && isFavorite)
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
        next.chapter = next.chapter ?? chapter ?? other.chapter
        next.progressLabel = next.progressLabel ?? progressLabel ?? other.progressLabel
        next.totalChapters = max(totalChapters, other.totalChapters)
        if other.updatedAt >= updatedAt {
            next.progress = max(progress, other.progress)
        }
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
    public var works: [TidePageWork]
    public var searchQueries: [String]
    public var upcoming: [String]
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
        self.works = works
        self.searchQueries = searchQueries
        self.upcoming = upcoming
        self.downloadsCount = downloadsCount
        self.localComicsCount = localComicsCount
        self.localVideosCount = localVideosCount
        self.enabledSources = enabledSources
    }

    /// Filters real works for one component. Modules are a union; an empty
    /// module list means every work from the source. Completed works are left
    /// out of "continue" sources, because a finished title belongs in history.
    public func works(for source: TidePageSource, modules: [TidePageModule],
                      limit: Int = 8, sort: TideSort = .recent) -> [TidePageWork] {
        let cap = min(24, max(1, limit))
        let wanted = Set(modules)
        var out = works.filter { work in
            guard matchesSource(work, source: source) else { return false }
            return wanted.isEmpty || wanted.contains(where: { matches(work, module: $0) })
        }
        switch sort {
        case .recent:
            break
        case .progress:
            out.sort { $0.progress > $1.progress }
        case .title:
            out.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return Array(out.prefix(cap))
    }

    /// Non-work records exposed by the existing app stores. They are still
    /// read-only snapshots and never become arbitrary queries.
    public func records(for source: TidePageSource, limit: Int = 24) -> [TidePageRecord] {
        let cap = min(100, max(1, limit))
        switch source {
        case .searches:
            return Array(searchQueries.prefix(cap).enumerated()).map {
                TidePageRecord(id: "search.\($0.offset)", title: $0.element)
            }
        case .downloads:
            return [TidePageRecord(id: "downloads", title: "已下载", detail: "\(downloadsCount) 话")]
        case .localComics:
            return [TidePageRecord(id: "localComics", title: "本地漫画", detail: "\(localComicsCount) 部")]
        case .localVideos:
            return [TidePageRecord(id: "localVideos", title: "本机视频", detail: "\(localVideosCount) 个")]
        case .upcoming:
            return Array(upcoming.prefix(cap).enumerated()).map {
                TidePageRecord(id: "upcoming.\($0.offset)", title: $0.element)
            }
        case .sources:
            return [TidePageRecord(id: "sources", title: "已启用内容源", detail: "\(enabledSources) 个")]
        default:
            return []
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
            return work.kind == .video && work.progress > 0 && !work.isCompleted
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
            return work.progress > 0 && !work.isCompleted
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
