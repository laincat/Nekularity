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
    public var cover: String?
    public var chapter: String?
    public var totalChapters: Int
    public var progress: Double
    public var progressLabel: String?
    public var updatedAt: TimeInterval
    public var isFavorite: Bool
    public var isFollowing: Bool

    public init(id: String, kind: Kind, itemID: String, title: String,
                subtitle: String? = nil, sourceKey: String, cover: String? = nil,
                chapter: String? = nil, totalChapters: Int = 0,
                progress: Double = 0, progressLabel: String? = nil,
                updatedAt: TimeInterval = 0, isFavorite: Bool = false,
                isFollowing: Bool = false) {
        self.id = id
        self.kind = kind
        self.itemID = itemID
        self.title = title
        self.subtitle = subtitle
        self.sourceKey = sourceKey
        self.cover = cover
        self.chapter = chapter
        self.totalChapters = totalChapters
        self.progress = min(1, max(0, progress))
        self.progressLabel = progressLabel
        self.updatedAt = updatedAt
        self.isFavorite = isFavorite
        self.isFollowing = isFollowing
    }

    public var isCompleted: Bool { progress >= 0.999 }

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
public struct TidePageCatalog: Sendable, Hashable {
    public var works: [TidePageWork]
    public var searchQueries: [String]
    public var upcoming: [String]
    public var downloadsCount: Int
    public var localComicsCount: Int
    public var localVideosCount: Int
    public var enabledSources: Int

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
                      limit: Int = 8) -> [TidePageWork] {
        let cap = min(24, max(1, limit))
        let wanted = Set(modules)
        var out: [TidePageWork] = []
        for work in works where matchesSource(work, source: source) {
            if !wanted.isEmpty && !wanted.contains(where: { matches(work, module: $0) }) {
                continue
            }
            out.append(work)
            if out.count >= cap { break }
        }
        return out
    }

    private func matchesSource(_ work: TidePageWork, source: TidePageSource) -> Bool {
        // A finished work belongs to history only: continue, favourites,
        // library and the mixed "all" source stop offering it.
        switch source {
        case .all:
            return !work.isCompleted
        case .continueReading:
            return work.kind != .video && work.progress > 0 && !work.isCompleted
        case .continueWatching:
            return work.kind == .video && work.progress > 0 && !work.isCompleted
        case .favorites:
            return work.isFavorite && !work.isCompleted
        case .history:
            return work.updatedAt > 0
        case .library:
            return !work.isCompleted && (work.isFavorite || work.progress > 0 || work.updatedAt > 0)
        }
    }

    private func matches(_ work: TidePageWork, module: TidePageModule) -> Bool {
        switch module {
        case .recommend, .updated:
            return true
        case .following:
            return work.isFollowing && !work.isCompleted
        case .favorite:
            return work.isFavorite && !work.isCompleted
        case .history:
            return work.updatedAt > 0
        case .resume:
            return work.progress > 0 && !work.isCompleted
        }
    }
}
