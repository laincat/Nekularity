import Foundation
import NekularityKit

/// Only committed values from this opening. The Kit projection cannot access
/// a live store, credential, file or network client.
@MainActor
enum TidePageLiveData {
    /// Compare entire inputs, including equal-count replacements and errors.
    struct CatalogInput: Equatable {
        let shelf: ShelfStore.CatalogSnapshot
        let novels: NovelShelfStore.CatalogSnapshot
        let watchlist: ProfileStore.WatchlistSnapshot
        let arrivalSnapshot: ShelfArrivalSnapshot
        let arrivalOpening: UUID?
        let searches: [String]
        let downloadsCount: Int
        let localComicsCount: Int
        let localVideosCount: Int
        let enabledSources: Int
        let missing: Set<TidePageCatalog.Missing>
    }

    struct Projection: Equatable {
        let catalog: TidePageCatalog
        let watchlistError: String?
    }

    static func project(from input: CatalogInput) -> Projection {
        let videos: [VideoRoute]?
        let watchlistError: String?
        do {
            videos = try WatchlistSnapshotCodec.decode(input.watchlist)
            watchlistError = nil
        } catch {
            videos = nil
            watchlistError = error.localizedDescription
        }
        let watchlist = videos?.map { (source: $0.key, id: $0.id, title: $0.title, cover: $0.cover) }
        // The declarative source name alone does not opt this opening into
        // reading the calendar cache. Keep upcoming unavailable, not empty.
        var catalog = TidePageCatalog(shelf: input.shelf, novels: input.novels, watchlist: watchlist)
        catalog.missing.formUnion(input.missing)
        catalog.searchQueries = input.searches
        catalog.downloadsCount = input.downloadsCount
        catalog.localComicsCount = input.localComicsCount
        catalog.localVideosCount = input.localVideosCount
        catalog.enabledSources = input.enabledSources
        return Projection(catalog: catalog, watchlistError: watchlistError)
    }

    static func chapterNotice(for work: TidePageWork, input: CatalogInput?) -> TideHomeChapterNotice? {
        guard let input, let opening = input.arrivalOpening else { return nil }
        switch input.arrivalSnapshot.status(for: work, opening: opening) {
        case .unknown: return nil
        case .none: return .noNewChapters
        case .new(let count): return .newChapters(count: count)
        }
    }

    static func officialSnapshot(catalog: TidePageCatalog, input: CatalogInput?,
                                 plugins: [PluginRecord], servers: [MediaServer],
                                 chapterNotice: ((TidePageWork) -> TideHomeChapterNotice?)? = nil) -> TideHomeSnapshot {
        var names: [TideHomeSource: String] = [:]
        for plugin in plugins {
            let kind: TidePageWork.Kind = plugin.isComic ? .comic : (plugin.isNovel ? .novel : .video)
            names[.plugin(kind, plugin.key)] = plugin.name
        }
        for server in servers { names[.server(server.id)] = server.name }
        guard let input else { return TideHomeSnapshot(catalog: catalog, sourceNames: names) }

        var measured: Set<String> = []
        var notices = chapterNotice.map { _ in [TideHomeWorkIdentity: TideHomeChapterNotice]() }
        // Match the projected position, rather than borrowing a denominator
        // from an older visit or treating the catalog's default zero as measured.
        let history = Dictionary(input.shelf.history.map { (($0.isVideo ? "video." : "comic.") + $0.key, $0) },
                                 uniquingKeysWith: { $0.time >= $1.time ? $0 : $1 })
        let novels = Dictionary(input.novels.progress.map { ("novel." + $0.key, $0) },
                                uniquingKeysWith: { $0.updatedAt > $1.updatedAt ? $0 : $1 })
        for work in catalog.works {
            if let notice = chapterNotice?(work) { notices?[TideHomeWorkIdentity(work)] = notice }
            if work.kind == .novel {
                if let saved = novels[work.id], saved.progress.isFinite, work.totalChapters > 0,
                   (0..<work.totalChapters).contains(saved.chapterIndex),
                   saved.chapterIndex > 0 || saved.progress > 0 {
                    measured.insert(work.id)
                }
            } else if let entry = history[work.id] {
                if entry.isVideo {
                    if let seconds = entry.seconds, seconds > 0, let duration = entry.duration, duration > 0 {
                        measured.insert(work.id)
                    }
                } else if entry.chapterPositionUnknown != true {
                    let single = entry.chapterIndex == 0 && entry.chapterID == nil && entry.chapter == "阅读"
                    let hasUnits = entry.unitCount.map { $0 > 0 && (0..<$0).contains(entry.chapterIndex) } ?? false
                    let hasPages = (entry.pageCount ?? 0) > 0 && (entry.page ?? 0) > 0
                    let hasFraction = entry.percent.map { (1...100).contains($0) } ?? false
                    if (single || hasUnits) && (hasPages || hasFraction) { measured.insert(work.id) }
                }
            }
        }
        return TideHomeSnapshot(catalog: catalog, sourceNames: names, measuredProgress: measured,
                                chapterNotices: notices)
    }
}
