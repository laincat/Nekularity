import Foundation
import NekularityKit

/// Turns the app's existing stores into the read-only snapshot a declarative
/// home page draws. It reads no network and no credentials: only records the
/// app already has on this device and profile.
@MainActor
enum TidePageLiveData {
    static func catalog(shelf: ShelfStore, novels: NovelShelfStore,
                        searches: SearchHistoryStore, downloads: DownloadStore,
                        local: LocalComicStore, media: VideoLibraryStore,
                        library: SourceLibrary, profileID: String,
                        defaults: UserDefaults = .standard) -> TidePageCatalog {
        let videos: [VideoRoute] = {
            guard let data = defaults.data(forKey: "videoWatchlist." + profileID) else { return [] }
            return (try? JSONDecoder().decode([VideoRoute].self, from: data)) ?? []
        }()
        let videoIDs = Set(videos.map { "video." + $0.key + "/" + $0.id })

        var merged: [String: TidePageWork] = [:]

        func put(_ work: TidePageWork) {
            if let old = merged[work.id] {
                var next = old.updatedAt > work.updatedAt ? old : work
                next.isFavorite = old.isFavorite || work.isFavorite
                next.isFollowing = old.isFollowing || work.isFollowing
                next.cover = next.cover ?? old.cover ?? work.cover
                next.subtitle = next.subtitle ?? old.subtitle ?? work.subtitle
                next.chapter = next.chapter ?? old.chapter ?? work.chapter
                next.progressLabel = next.progressLabel ?? old.progressLabel ?? work.progressLabel
                next.totalChapters = max(old.totalChapters, work.totalChapters)
                // A reading record is more precise than a bare shelf item.
                if work.updatedAt >= old.updatedAt {
                    next.progress = max(old.progress, work.progress)
                }
                merged[work.id] = next
            } else {
                merged[work.id] = work
            }
        }

        // Comics: favorites first (they may have no history yet), then history.
        for folder in shelf.folders {
            for item in folder.items {
                put(TidePageWork(id: "comic." + item.key, kind: .comic, itemID: item.id,
                                 title: item.title, subtitle: item.author,
                                 sourceKey: item.source, cover: item.cover,
                                 isFavorite: true))
            }
        }
        for entry in shelf.history where !entry.isVideo {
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
                             isFavorite: shelf.folders.contains { folder in
                                 folder.items.contains { $0.source == entry.source && $0.id == entry.id }
                             }))
        }

        // Novels: bookshelf entries plus reading progress (progress can exist
        // even when the title was removed from the shelf).
        for item in novels.items {
            let saved = novels.readingProgress(source: item.source, novelID: item.novelID)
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
        for progress in novels.progress {
            let shelfItem = novels.item(source: progress.source, novelID: progress.novelID)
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

        // Videos: the watchlist and video history share one identity each.
        for route in videos {
            put(TidePageWork(id: "video." + route.key + "/" + route.id, kind: .video,
                             itemID: route.id, title: route.title, subtitle: nil,
                             sourceKey: route.key, cover: route.cover,
                             isFavorite: true))
        }
        for entry in shelf.history where entry.isVideo {
            let percent = entry.videoPercent ?? 0
            let label: String? = {
                if let seconds = entry.seconds, let duration = entry.duration, duration > 0 {
                    return "\(Self.clock(seconds)) / \(Self.clock(duration))"
                }
                return entry.videoPercent.map { "\($0)%" }
            }()
            put(TidePageWork(id: "video." + entry.source + "/" + entry.id, kind: .video,
                             itemID: entry.id, title: entry.title, subtitle: entry.chapter,
                             sourceKey: entry.source, cover: entry.cover,
                             progress: Double(percent) / 100, progressLabel: label,
                             updatedAt: TimeInterval(entry.time),
                             isFavorite: videoIDs.contains("video." + entry.source + "/" + entry.id)))
        }

        let sorted = merged.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return TidePageCatalog(
            works: sorted,
            searchQueries: searches.queries,
            upcoming: [],
            downloadsCount: downloads.chapters.count,
            localComicsCount: local.comics.count,
            localVideosCount: media.items.count,
            enabledSources: library.sources.filter(\.enabled).count)
    }

    private static func clock(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let minutes = value / 60
        let rest = value % 60
        return String(format: "%d:%02d", minutes, rest)
    }
}
