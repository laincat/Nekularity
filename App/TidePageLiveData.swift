import Foundation
import NekularityKit

/// Turns the app's existing stores into the read-only snapshot a declarative
/// home page draws. It reads no network and no credentials: only committed
/// snapshots the app already has on this device and profile.
@MainActor
enum TidePageLiveData {
    /// Complete value-comparable input for applied-page catalog projection.
    /// Captures authoritative store snapshots and full search queries so
    /// same-second progress updates, equal-length replacements and same-count
    /// search query changes always refresh without resetting navigation.
    struct CatalogInput: Equatable {
        let shelf: ShelfStore.CatalogSnapshot
        let novels: NovelShelfStore.CatalogSnapshot
        let watchlist: ProfileStore.WatchlistSnapshot
        let searches: [String]
        let downloadsCount: Int
        let localComicsCount: Int
        let localVideosCount: Int
        let enabledSources: Int
    }

    struct Projection: Equatable {
        let catalog: TidePageCatalog
        let watchlistError: String?
    }

    /// Decodes a `WatchlistSnapshot` strictly. Never treats a corrupt snapshot
    /// or decoding error as an empty list, so callers cannot overwrite a
    /// damaged watchlist file or hide schema mismatches.
    static func decodeWatchlist(_ snapshot: ProfileStore.WatchlistSnapshot) throws -> [VideoRoute] {
        if let reason = snapshot.error {
            throw CoreError(reason)
        }
        guard let data = snapshot.data else { return [] }
        do {
            return try JSONDecoder().decode([VideoRoute].self, from: data)
        } catch {
            throw CoreError("待看列表格式无效，未更改原文件。")
        }
    }

    /// Adds one video route to a watchlist snapshot using `JSONValue` so
    /// unknown fields on every other entry in the array stay byte-preserved.
    /// Rejects damaged or schema-mismatched snapshots before any write.
    static func appendingWatchlistRoute(_ route: VideoRoute,
                                        to snapshot: ProfileStore.WatchlistSnapshot) throws -> Data {
        _ = try decodeWatchlist(snapshot)
        var rows: [JSONValue]
        if let data = snapshot.data {
            guard let text = String(data: data, encoding: .utf8),
                  let parsed = try JSONValue.parse(text).array else {
                throw CoreError("待看列表格式无效，未更改原文件。")
            }
            rows = parsed
        } else {
            rows = []
        }
        let targetKey = route.key + "/" + route.id
        let alreadyPresent = rows.contains { row in
            guard case .string(let k)? = row["key"], case .string(let id)? = row["id"] else { return false }
            return k + "/" + id == targetKey
        }
        if !alreadyPresent {
            let encoded = try JSONEncoder().encode(route)
            guard let jsonText = String(data: encoded, encoding: .utf8) else {
                throw CoreError("待看条目编码失败。")
            }
            rows.insert(try JSONValue.parse(jsonText), at: 0)
        }
        return Data(JSONValue.array(rows).jsonText.utf8)
    }

    static func project(from input: CatalogInput) -> Projection {
        let videos: [VideoRoute]
        let watchlistError: String?
        do {
            videos = try decodeWatchlist(input.watchlist)
            watchlistError = nil
        } catch {
            videos = []
            watchlistError = error.localizedDescription
        }
        let videoIDs = Set(videos.map { "video." + $0.key + "/" + $0.id })

        var merged: [String: TidePageWork] = [:]

        func put(_ work: TidePageWork) {
            if let old = merged[work.id] {
                merged[work.id] = old.merged(with: work)
            } else {
                merged[work.id] = work
            }
        }

        // Comics: favorites first (they may have no history yet), then history.
        for folder in input.shelf.folders {
            for item in folder.items {
                put(TidePageWork(id: "comic." + item.key, kind: .comic, itemID: item.id,
                                 title: item.title, subtitle: item.author,
                                 sourceKey: item.source, cover: item.cover,
                                 isFavorite: true))
            }
        }
        for entry in input.shelf.history where !entry.isVideo {
            let fraction = entry.workFraction
            let label: String? = {
                if let chapter = entry.chapter, let page = entry.page, let total = entry.pageCount {
                    return "\(chapter) · \(page)/\(total) 页"
                }
                if let chapter = entry.chapter, let percent = entry.percent {
                    return "\(chapter) · \(percent)%"
                }
                return entry.chapter
            }()
            put(TidePageWork(id: "comic." + entry.source + "/" + entry.id, kind: .comic,
                             itemID: entry.id, title: entry.title, subtitle: entry.author,
                             sourceKey: entry.source, cover: entry.cover,
                             chapter: entry.chapter, totalChapters: entry.unitCount ?? 0,
                             progress: fraction, progressLabel: label,
                             updatedAt: TimeInterval(entry.time),
                             isFavorite: input.shelf.folders.contains { folder in
                                 folder.items.contains { $0.source == entry.source && $0.id == entry.id }
                             }))
        }

        // Novels: bookshelf entries plus reading progress (progress can exist
        // even when the title was removed from the shelf).
        let progressByKey: [String: NovelReadingProgress] = Dictionary(
            input.novels.progress.map { ($0.source + "/" + $0.novelID, $0) },
            uniquingKeysWith: { first, _ in first })
        let itemsByKey: [String: NovelShelfItem] = Dictionary(
            input.novels.items.map { ($0.key, $0) },
            uniquingKeysWith: { first, _ in first })

        for item in input.novels.items {
            let saved = progressByKey[item.key]
            let fraction = ShelfProgress.fraction(index: saved?.chapterIndex ?? 0,
                                                  count: item.totalChapters > 0 ? item.totalChapters : nil,
                                                  within: saved?.progress ?? 0)
            let label: String? = {
                guard let saved else { return nil }
                let chapter = saved.chapterTitle ?? "第 \(saved.chapterIndex + 1) 章"
                return "\(chapter) · \(saved.percent)%"
            }()
            put(TidePageWork(id: "novel." + item.key, kind: .novel, itemID: item.novelID,
                             title: item.title, subtitle: item.author,
                             sourceKey: item.source, cover: item.cover,
                             chapter: saved?.chapterTitle, totalChapters: item.totalChapters,
                             progress: fraction, progressLabel: label,
                             updatedAt: TimeInterval(max(item.updatedAt, saved?.updatedAt ?? 0)),
                             isFavorite: true))
        }
        for progress in input.novels.progress {
            let shelfItem = itemsByKey[progress.source + "/" + progress.novelID]
            let count = shelfItem?.totalChapters ?? 0
            let fraction = ShelfProgress.fraction(index: progress.chapterIndex,
                                                  count: count > 0 ? count : nil,
                                                  within: progress.progress)
            put(TidePageWork(id: "novel." + progress.source + "/" + progress.novelID,
                             kind: .novel, itemID: progress.novelID,
                             title: progress.title, subtitle: progress.author,
                             sourceKey: progress.source, cover: progress.cover,
                             chapter: progress.chapterTitle, totalChapters: count,
                             progress: fraction,
                             progressLabel: "\(progress.chapterTitle ?? "第 \(progress.chapterIndex + 1) 章") · \(progress.percent)%",
                             updatedAt: TimeInterval(progress.updatedAt),
                             isFavorite: shelfItem != nil))
        }

        // Videos: the watchlist and video history share one identity each;
        // media-server records stay isolated by (serverID, itemID).
        for route in videos {
            put(TidePageWork(id: "video." + route.key + "/" + route.id, kind: .video,
                             itemID: route.id, title: route.title, subtitle: nil,
                             sourceKey: route.key, cover: route.cover,
                             isFavorite: true))
        }
        for entry in input.shelf.history where entry.isVideo {
            let label: String? = {
                if let seconds = entry.seconds, let duration = entry.duration, duration > 0 {
                    return "\(Self.clock(seconds)) / \(Self.clock(duration))"
                }
                return entry.videoPercent.map { "\($0)%" }
            }()
            let isWatchlist = entry.serverID == nil && videoIDs.contains("video." + entry.source + "/" + entry.id)
            put(TidePageWork.videoHistory(entry, isFavorite: isWatchlist, progressLabel: label))
        }

        let sorted = merged.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        let catalog = TidePageCatalog(
            works: sorted,
            searchQueries: input.searches,
            upcoming: [],
            downloadsCount: input.downloadsCount,
            localComicsCount: input.localComicsCount,
            localVideosCount: input.localVideosCount,
            enabledSources: input.enabledSources)
        return Projection(catalog: catalog, watchlistError: watchlistError)
    }

    static func catalog(from input: CatalogInput) -> TidePageCatalog {
        project(from: input).catalog
    }

    private static func clock(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let minutes = value / 60
        let rest = value % 60
        return String(format: "%d:%02d", minutes, rest)
    }
}
