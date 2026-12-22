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
                DiscoverArtwork(comicSource: nil, cover: item.cover, symbol: "text.book.closed", novelSource: item.source)
            }
        }
    }

    @MainActor static func all(_ shelf: ShelfStore, _ novels: NovelShelfStore, _ videos: [VideoRoute]) -> [Self] {
        var seen = Set<String>()
        return (shelf.folders.flatMap(\.items).map(Self.comic) + novels.items.map(Self.novel) + videos.map(Self.video))
            .filter { seen.insert($0.id).inserted }
    }
}

/// A work-level action, shared by detail and the featured carousel. Folder
/// rows use their explicit per-folder action instead.
struct ComicShelfButton: View {
    let comic: ShelfComic
    var iconOnly = false
    let identifier: String
    @Environment(ShelfStore.self) private var shelf
    @State private var removed: [ShelfStore.RemovedFavorite] = []
    @State private var feedback: String?

    private var folderCount: Int {
        shelf.folders.filter { folder in folder.items.contains { $0.source == comic.source && $0.id == comic.id } }.count
    }
    private var removedCount: Int { Set(removed.map(\.folder)).count }
    private var removalMessage: String { "已从 \(removedCount) 个收藏夹移除" }

    var body: some View {
        let count = folderCount
        let title = !removed.isEmpty ? "撤销移除（\(removedCount) 个收藏夹）"
            : count == 0 ? "加入书架" : count == 1 ? "移出书架" : "从 \(count) 个收藏夹移出"
        let symbol = !removed.isEmpty ? "arrow.uturn.backward" : count == 0 ? "plus" : "checkmark"
        Button { change(kept: count > 0) } label: {
            if iconOnly {
                Image(systemName: symbol).frame(width: 46, height: 46)
                    .background(.white.opacity(0.22), in: Circle())
                    .contentShape(Rectangle())
            } else {
                Label(title, systemImage: symbol)
            }
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
        .alert(feedback ?? "", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            if !removed.isEmpty, feedback == removalMessage {
                Button("撤销移除") { change(kept: false) }
            }
            Button("好", role: .cancel) { feedback = nil }
        }
    }

    private func change(kept: Bool) {
        do {
            if !removed.isEmpty {
                try shelf.restoreFavorites(removed)
                removed = []
            } else if kept {
                removed = try shelf.removeFromAllFolders([comic])
                if iconOnly && !removed.isEmpty { feedback = removalMessage }
            } else {
                shelf.add(comic)
                if shelf.lastError != nil { feedback = "未能保存书架。请重试。" }
            }
        } catch {
            feedback = "未能保存书架。请重试。"
        }
    }
}

struct TideShelfPreview: View {
    @Environment(ShelfStore.self) private var shelf
    @Environment(NovelShelfStore.self) private var novels
    @Environment(ProfileStore.self) private var profiles
    @Environment(\.dynamicTypeSize) private var typeSize

    private let profile: String

    init(profile: String) {
        self.profile = profile
    }

    private var decodedVideos: Result<[VideoRoute], Error> {
        let snapshot = profiles.watchlistSnapshot
        guard snapshot.profile == profile else { return .success([]) }
        return Result { try TidePageLiveData.decodeWatchlist(snapshot) }
    }

    var body: some View {
        let videos = (try? decodedVideos.get()) ?? []
        let watchlistError: String? = {
            if case .failure(let error) = decodedVideos { return error.localizedDescription }
            return nil
        }()
        let items = TideWork.all(shelf, novels, videos)
        VStack(alignment: .leading, spacing: 8) {
            if let watchlistError {
                Text(watchlistError).font(.caption).foregroundStyle(Design.danger)
            }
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
}
