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
}
