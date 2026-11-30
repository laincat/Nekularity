import NekularityKit
import SwiftUI

struct DiscoverFeaturedView: View {
    @Environment(SourceLibrary.self) private var library
    @State private var picks: [Pick] = []
    @State private var loading = true
    @State private var failure: String?
    @State private var revision = 0

    private struct Request: Equatable {
        let sources: [PluginRecord]
        let revision: Int
    }

    private struct Pick: Identifiable {
        let source: PluginRecord
        let comic: Comic
        var id: [String] { [source.type, source.key, comic.id] }
    }

    private var sources: [PluginRecord] {
        library.sources.filter { $0.enabled && ($0.isComic || $0.isNovel) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let lead = picks.first {
                link(lead) {
                    ZStack(alignment: .bottomLeading) {
                        artwork(lead, height: 208)
                        LinearGradient(colors: [.clear, .black.opacity(0.84)], startPoint: .top, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(lead.source.name).font(.caption.bold())
                            Text(lead.comic.title).font(.system(.largeTitle, design: .serif).bold()).lineLimit(2)
                            Label("查看详情", systemImage: "chevron.right").font(.callout.bold())
                        }.padding().foregroundStyle(.white)
                    }.clipShape(RoundedRectangle(cornerRadius: 20))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(picks.dropFirst()) { pick in
                            link(pick) {
                                PosterTile(source: pick.source.key, cover: pick.comic.cover,
                                           title: pick.comic.title, caption: pick.source.name)
                            }
                        }
                    }
                }
            } else if loading {
                ProgressView()
            } else {
                Text(failure ?? (sources.isEmpty ? "启用漫画源或小说源后，这里会显示推荐作品。" : "当前源暂无推荐作品。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let failure, !loading {
                if !picks.isEmpty { Text(failure).font(.caption).foregroundStyle(.secondary) }
                Button("重新加载精选") { revision += 1 }
                    .accessibilityIdentifier("discover.featured.retry")
            }
        }
        .task(id: Request(sources: sources, revision: revision)) { await load() }
    }

    private func link<Label: View>(_ pick: Pick, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink {
            if pick.source.isNovel {
                NovelDetailView(sourceKey: pick.source.key, novelID: pick.comic.id, title: pick.comic.title)
            } else {
                ComicDetailView(route: ComicRoute(source: pick.source.key, comic: pick.comic))
            }
        } label: { label() }.buttonStyle(.plain)
    }

    private func artwork(_ pick: Pick, height: CGFloat) -> some View {
        Rectangle().fill(.quaternary).frame(height: height).overlay {
            if let url = pick.comic.cover, !url.isEmpty {
                SourceImage(key: .init(source: pick.source.key, url: url, isThumbnail: true), maxPixel: 900)
            } else { Image(systemName: "book.closed").foregroundStyle(.secondary) }
        }.clipped()
    }

    private func load() async {
        let enabled = sources
        picks = []; failure = nil; loading = true
        var seen = Set<[String]>()
        for source in enabled {
            do {
                let comics: [Comic]
                if source.isNovel {
                    comics = try await library.core.novelPopular(key: source.key).items.map {
                        Comic(id: $0.id, title: $0.title, subtitle: $0.author, cover: $0.cover)
                    }
                } else {
                    let pages = try await library.core.explorePages(key: source.key)
                    guard !pages.isEmpty else { continue }
                    comics = try await library.core.explore(key: source.key, index: 0).sections.flatMap(\.comics)
                }
                guard !Task.isCancelled, sources == enabled else { return }
                for comic in comics.prefix(12) where !comic.id.isEmpty && !comic.title.isEmpty {
                    let pick = Pick(source: source, comic: comic)
                    if seen.insert(pick.id).inserted { picks.append(pick) }
                }
            } catch {
                guard !Task.isCancelled, sources == enabled else { return }
                failure = "\(source.name) · \(CoreError.readable(error.localizedDescription))"
            }
        }
        if !Task.isCancelled && sources == enabled { loading = false }
    }
}
