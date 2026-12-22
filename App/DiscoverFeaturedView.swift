import NekularityKit
import SwiftUI

struct DiscoverFeaturedView<Resume: View>: View {
    let connect: () -> Void
    let search: () -> Void
    @ViewBuilder let resume: () -> Resume
    @Environment(SourceLibrary.self) private var library
    @Environment(HomeLayout.self) private var home: HomeLayout?
    @Environment(NovelShelfStore.self) private var novels
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.tideLayout) private var window
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var titleScale: CGFloat = 1
    @State private var picks: [Pick] = []
    @State private var loading = true
    @State private var failure: String?
    @State private var revision = 0
    @State private var slide = 0
    @State private var lastRequest: Request?

    private struct Request: Equatable {
        let sources: [PluginRecord]
        let revision: Int
    }

    private struct Pick: Identifiable {
        let source: PluginRecord
        let comic: Comic
        var id: [String] { [source.type, source.key, comic.id] }
        var saved: ShelfComic {
            ShelfComic(source: source.key, id: comic.id, title: comic.title, author: comic.subtitle, cover: comic.cover)
        }
    }

    private var sources: [PluginRecord] {
        library.sources.filter { $0.enabled && ($0.isComic || $0.isNovel) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let covered = picks.filter { $0.comic.cover?.isEmpty == false }
            let slides = Array((covered.isEmpty ? picks : covered).prefix(3))
            if slides.indices.contains(slide) {
                hero(slides[slide], count: slides.count)
            } else {
                TideMasthead {
                    coast
                } content: {
                    Text(sources.isEmpty ? "连接你的内容源" : loading ? "正在加载精选" : "浏览作品")
                        .font(.system(.largeTitle, design: .serif).bold()).accessibilityIdentifier("discover.start")
                    if sources.isEmpty {
                        Button(action: connect) { Label("连接内容源", systemImage: "plus") }
                            .accessibilityIdentifier("discover.connectSources")
                    } else if loading { ProgressView().tint(.white) }
                    else { Button("搜索作品", action: search) }
                }.buttonStyle(.bordered).controlSize(.large)
            }
            VStack(alignment: .leading, spacing: 10) {
                resume()
                if !sources.isEmpty {
                    HStack {
                        Text("编辑精选").font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("discover.featured")
                        Spacer()
                        Button("全部作品", action: search).frame(minHeight: 44)
                    }
                    if picks.isEmpty && !loading { Text(failure ?? "当前源暂无推荐作品。").foregroundStyle(.secondary) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(picks) { pick in
                                link(pick) {
                                    TidePoster(title: pick.comic.title, subtitle: pick.source.name) { artwork(pick) }
                                        .frame(width: typeSize.isAccessibilitySize ? 220 : widthClass == .regular ? 156 : 116)
                                }
                                .accessibilityIdentifier("discover.featured.item.\(pick.id)")
                            }
                        }.scrollTargetLayout()
                    }.scrollTargetBehavior(.viewAligned)
                    if let failure, !loading {
                        if !picks.isEmpty { Text(failure).font(.caption).foregroundStyle(.secondary) }
                        Button("重新加载精选") { revision += 1 }.frame(minHeight: 44)
                            .accessibilityIdentifier("discover.featured.retry")
                    }
                }
            }
            .padding(.horizontal, window.inset)
            .padding(.top, window.hasRail ? 27 : 21)
            .padding(.bottom, 12)
        }
        .task(id: Request(sources: sources, revision: revision)) { await load() }
    }

    @ViewBuilder private var coast: some View {
        if let image = UIImage(named: "TideCoast") {
            GeometryReader { proxy in
                // Match the coast illustration's 72% horizontal focal point.
                let size = proxy.size
                let overflow = max(0, size.height * image.size.width / image.size.height - size.width)
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .offset(x: -0.22 * overflow)
                    .accessibilityLabel("海岸与灯塔").accessibilityIdentifier("tide.coast")
            }
        }
    }

    private func hero(_ pick: Pick, count: Int) -> some View {
        let novelSaved = pick.source.isNovel && novels.contains(source: pick.source.key, novelID: pick.comic.id)
        return TideMasthead {
            if pick.comic.cover?.isEmpty == false { artwork(pick, hero: true).id(pick.id) }
            else { coast }
        } content: {
            HStack(spacing: 10) {
                Rectangle().fill(Color(red: 1, green: 0.72, blue: 0.55)).frame(width: 25, height: 2)
                    .accessibilityHidden(true)
                Text("今日精选   \(slide + 1) / \(count)").tracking(2).font(.caption.bold())
            }
            heroTitle(pick.comic.title)
            Text([pick.source.name, pick.comic.subtitle].compactMap { $0 }.joined(separator: "  ·  "))
                .font(.subheadline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if window.hasRail, let summary = pick.comic.description?.trimmingCharacters(in: .whitespacesAndNewlines),
               !summary.isEmpty {
                Text(summary).font(.subheadline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: 540, alignment: .leading)
                    .padding(.top, 6).padding(.bottom, 14)
                    .accessibilityIdentifier("tide.hero.summary")
            }
            let stacked = typeSize >= .xxLarge || window.width < 360
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                HStack {
                    link(pick) {
                        Label("查看详情", systemImage: "play.fill").font(.subheadline.bold())
                            .padding(.horizontal, 16).frame(minHeight: 46).foregroundStyle(.black).background(.white, in: Capsule())
                    }
                    .accessibilityLabel("\(pick.comic.title) 查看详情").accessibilityIdentifier("tide.hero.detail")
                    if pick.source.isNovel {
                        Button { toggleNovel(pick, saved: novelSaved) } label: {
                            Image(systemName: novelSaved ? "checkmark" : "plus").frame(width: 46, height: 46)
                                .background(.white.opacity(0.22), in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel(novelSaved ? "移出书架" : "加入书架")
                    } else {
                        ComicShelfButton(comic: pick.saved, iconOnly: true, identifier: "tide.hero.favorite")
                            .buttonStyle(.plain).id(pick.id)
                    }
                }
                if !stacked { Spacer(minLength: 0) }
                if count > 1 {
                    HStack(spacing: 0) {
                        ForEach(0..<count, id: \.self) { index in
                            Button { slide = index } label: {
                                Capsule().fill(.white.opacity(slide == index ? 1 : 0.5))
                                    .frame(width: slide == index ? 22 : 7, height: 6)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("第 \(index + 1) 幅")
                                .accessibilityAddTraits(slide == index ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.19), value: slide)
        .simultaneousGesture(DragGesture(minimumDistance: 28).onEnded { value in
            let delta = value.translation
            if abs(delta.width) > abs(delta.height) * 2 { slide = (slide + (delta.width < 0 ? 1 : count - 1)) % count }
        })
    }

    private func heroTitle(_ title: String) -> some View {
        let size = CGFloat(window.heroTitleSize) * titleScale
        return Text(title)
            .font(Tide.displayFont(for: title, size: size))
            .tracking(size * 0.04)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.7)
            .fixedSize(horizontal: false, vertical: true)
            .shadow(color: .black.opacity(0.32), radius: 7, y: 2)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("tide.hero.title")
    }

    private func toggleNovel(_ pick: Pick, saved: Bool) {
        let item = pick.saved
        if saved { novels.remove(source: item.source, novelID: item.id) }
        else { novels.add(NovelShelfItem(source: item.source, novelID: item.id, title: item.title, author: item.author, cover: item.cover)) }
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

    private func artwork(_ pick: Pick, hero: Bool = false) -> some View {
        DiscoverArtwork(comicSource: pick.source.isComic ? pick.source.key : nil, cover: pick.comic.cover,
                        symbol: pick.source.isNovel ? "text.book.closed" : "book.closed",
                        novelSource: pick.source.isNovel ? pick.source.key : nil, maxPixel: 1400,
                        heroWindow: hero && !window.hasRail ? window : nil)
    }

    private func load() async {
        let enabled = sources
        let request = Request(sources: enabled, revision: revision)
        if lastRequest == request && !loading { return }
        lastRequest = request
        picks = []; slide = 0; failure = nil; loading = true
        var seen = Set<[String]>()
        for source in enabled {
            do {
                let comics: [Comic]
                if source.isNovel {
                    comics = try await library.core.novelPopular(key: source.key).items.map {
                        Comic(id: $0.id, title: $0.title, subtitle: $0.author, cover: $0.cover)
                    }
                } else {
                    let lookup = home?.beginCatalog(source: source, library: library)
                    let pages = try await library.core.explorePages(key: source.key)
                    guard !Task.isCancelled, lastRequest == request, revision == request.revision,
                          sources == enabled else { return }
                    if let lookup { home?.receive(pages, for: lookup) }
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
