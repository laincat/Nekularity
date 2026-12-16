import NekularityKit
import SwiftUI

struct TidePoster<Art: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(.tint.opacity(0.09)).aspectRatio(0.69, contentMode: .fit)
                .overlay { art() }.clipShape(RoundedRectangle(cornerRadius: 8))
            Text(title).font(.system(.headline, design: .serif)).lineLimit(2)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }.contentShape(Rectangle())
    }
}

enum TideWork: Identifiable {
    case comic(ShelfComic), novel(NovelShelfItem), video(VideoRoute)

    var id: String {
        switch self {
        case .comic(let item): "comic." + item.key
        case .novel(let item): "novel." + item.key
        case .video(let item): "video." + item.key + "/" + item.id
        }
    }

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .comic(let item):
            ComicDetailView(route: ComicRoute(source: item.source, comic: Comic(id: item.id, title: item.title, subtitle: item.author, cover: item.cover)))
        case .video(let item): VideoDetailView(route: item)
        case .novel(let item):
            NovelDetailView(sourceKey: item.source, novelID: item.novelID, title: item.title)
        }
    }

    @MainActor @ViewBuilder var poster: some View {
        switch self {
        case .comic(let item):
            TidePoster(title: item.title, subtitle: item.author ?? "漫画") {
                DiscoverArtwork(comicSource: item.source, cover: item.cover, symbol: "book.closed")
            }
        case .video(let item):
            TidePoster(title: item.title, subtitle: "视频 · " + item.key) {
                DiscoverArtwork(comicSource: nil, cover: item.cover, symbol: "film", videoSource: item.key)
            }
        case .novel(let item):
            TidePoster(title: item.title, subtitle: item.author ?? "小说") {
                DiscoverArtwork(comicSource: nil, cover: item.cover, symbol: "text.book.closed")
            }
        }
    }

    @MainActor static func all(_ shelf: ShelfStore, _ novels: NovelShelfStore, _ videos: [VideoRoute]) -> [Self] {
        var seen = Set<String>()
        return (shelf.folders.flatMap(\.items).map(Self.comic) + novels.items.map(Self.novel) + videos.map(Self.video))
            .filter { seen.insert($0.id).inserted }
    }
}

struct TideShelfPreview: View {
    @Environment(ShelfStore.self) private var shelf
    @Environment(NovelShelfStore.self) private var novels
    @Environment(\.dynamicTypeSize) private var typeSize

    @AppStorage private var watchlist: Data

    init(profile: String) {
        _watchlist = AppStorage(wrappedValue: Data(), "videoWatchlist.\(profile)")
    }

    var body: some View {
        let items = TideWork.all(shelf, novels, (try? JSONDecoder().decode([VideoRoute].self, from: watchlist)) ?? [])
        if items.isEmpty {
            NavigationLink { SearchView() } label: { Label("去找作品", systemImage: "magnifyingglass").frame(minHeight: 44) }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items.prefix(6)) { work in
                        NavigationLink { work.destination } label: {
                            work.poster.frame(width: typeSize.isAccessibilitySize ? 220 : 126)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
