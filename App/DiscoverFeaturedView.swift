import NekularityKit
import SwiftUI

struct DiscoverFeaturedView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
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
            if let lead = picks.first(where: { $0.comic.cover?.isEmpty == false }) ?? picks.first {
                let remaining = picks.filter { $0.id != lead.id }
                link(lead) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) {
                            heroPoster(lead)
                            heroTitle(lead).frame(minWidth: 144, maxWidth: .infinity, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            heroPoster(lead)
                            heroTitle(lead)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.white)
                    .background {
                        artwork(lead).blur(radius: 24).accessibilityHidden(true)
                            .overlay(Color.black.opacity(0.72))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                }
                if picks.count > 1 {
                    if typeSize.isAccessibilitySize {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(remaining) { pick in
                                link(pick) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        if pick.comic.cover?.isEmpty == false {
                                            artwork(pick).aspectRatio(2.2, contentMode: .fit)
                                                .clipShape(RoundedRectangle(cornerRadius: Design.smallRadius))
                                        }
                                        Text(pick.comic.title).font(.headline)
                                        Text(pick.source.name).font(.caption).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .glassCard(padding: 12)
                                }
                            }
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(remaining) { pick in
                                    link(pick) { shelfCover(pick) }
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.viewAligned)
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

    private func shelfCover(_ pick: Pick) -> some View {
        let width: CGFloat = widthClass == .regular ? 148 : 110
        return VStack(alignment: .leading, spacing: 6) {
            artwork(pick).frame(width: width, height: width * 1.4)
                .clipShape(RoundedRectangle(cornerRadius: Design.smallRadius))
            Text(pick.comic.title).font(.system(.headline, design: .serif)).lineLimit(2)
            Text(pick.source.name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: width, alignment: .leading)
    }

    private func artwork(_ pick: Pick) -> some View {
        DiscoverArtwork(comicSource: pick.source.isComic ? pick.source.key : nil, cover: pick.comic.cover,
                        symbol: pick.source.isNovel ? "text.book.closed" : "book.closed")
    }

    private func heroPoster(_ pick: Pick) -> some View {
        artwork(pick).frame(width: 118, height: 168)
            .background(.thinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
    }

    private func heroTitle(_ pick: Pick) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(pick.source.name).font(.caption.bold())
            Text(pick.comic.title).font(.system(.title, design: .serif).bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
            if let subtitle = pick.comic.subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.subheadline).lineLimit(2)
            }
            Label("查看详情", systemImage: "arrow.right")
                .font(.caption.bold()).padding(.vertical, 6).padding(.horizontal, 10)
                .background(.white.opacity(0.16), in: Capsule())
        }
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
