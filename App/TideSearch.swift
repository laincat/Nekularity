import NekularityKit
import SwiftUI

enum TideSearchKind: String, CaseIterable {
    case all = "全部", comics = "漫画", novels = "小说", videos = "视频"
}

/// A first-page overview. The comic tab retains source filters, cursors and pasted links.
struct TideSearchResults: View {
    let kind: TideSearchKind
    let keyword: SearchKeyword
    @Environment(SourceLibrary.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var works: [TideWork] = []
    @State private var errors: [String] = []
    @State private var loading = true
    @State private var retry = 0
    @State private var completed: Request?

    private struct Request: Equatable {
        let sources: [PluginRecord]
        let keyword: SearchKeyword
        let kind: TideSearchKind
        let retry: Int
    }

    private var sources: [PluginRecord] {
        library.sources.filter { source in
            guard source.enabled else { return false }
            switch kind {
            case .all: return source.isComic || source.isNovel || source.isVideo
            case .videos: return source.isVideo
            case .novels: return source.isNovel
            case .comics: return source.isComic
            }
        }
    }

    var body: some View {
        let request = Request(sources: sources, keyword: keyword, kind: kind, retry: retry)
        ScrollView {
            LazyVGrid(columns: ComicCard.columns(for: typeSize), spacing: 20) {
                ForEach(works) { work in
                    NavigationLink { work.destination } label: { work.poster }.buttonStyle(.plain)
                        .accessibilityIdentifier("tide.hit." + work.id)
                }
            }.padding(16)
            if loading { ProgressView("正在搜索…") }
            else if works.isEmpty && errors.isEmpty {
                ContentUnavailableView(sources.isEmpty ? "没有启用的来源" : "没有找到「\(keyword.value)」", systemImage: "magnifyingglass")
            }
            if !errors.isEmpty {
                Text("未能完成搜索的源 · " + errors.joined(separator: "、")).font(.callout)
                Button("重试") { retry += 1 }.disabled(loading).frame(minHeight: 44)
            }
        }
        .task(id: request) {
            guard !Task.isCancelled, completed != request else { return }
            completed = nil
            await load()
            if !Task.isCancelled { completed = request }
        }
    }

    private func load() async {
        works = []; errors = []; loading = true
        var seen = Set<String>()
        for source in sources {
            guard !Task.isCancelled else { return }
            do {
                let page = try await matches(source)
                guard !Task.isCancelled else { return }
                works += page.filter { seen.insert($0.id).inserted }
            } catch {
                guard !Task.isCancelled else { return }
                errors.append(source.name)
            }
        }
        loading = false
    }

    private func matches(_ source: PluginRecord) async throws -> [TideWork] {
        let core = library.core
        let keyword = keyword.value
        if source.isNovel {
            return try await core.novelSearch(key: source.key, keyword: keyword).items.map {
                .novel(NovelShelfItem(source: source.key, item: $0))
            }
        }
        if source.isVideo {
            return try await core.videoSearch(key: source.key, keyword: keyword, cursor: "").items.map {
                .video(VideoRoute(key: source.key, id: $0.id, title: $0.title, cover: $0.cover))
            }
        }
        let options = try await core.searchOptions(key: source.key).map(\.defaultSearchValue)
        try Task.checkCancellation()
        return try await core.searchPage(key: source.key, keyword: keyword, page: 1, options: options).comics.map {
            .comic(ShelfComic(source: source.key, id: $0.id, title: $0.title, author: $0.subtitle, cover: $0.cover))
        }
    }
}
