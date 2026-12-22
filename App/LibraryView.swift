import NekularityKit
import SwiftUI
import QuickLookThumbnailing

/// Content and source management for the active profile.
struct LibraryView: View {
    let magpie: MagpieAccounts
    @Environment(SourceLibrary.self) private var library
    @Environment(ProfileStore.self) private var profiles
    @Environment(\.tideLayout) private var layout
    @Environment(\.tideTabVisibility) private var tabVisibility
    @Environment(MediaServerStore.self) private var servers
    @Environment(LocalComicStore.self) private var local
    @Environment(VideoLibraryStore.self) private var media
    @Environment(DownloadStore.self) private var downloads
    @Environment(ShelfStore.self) private var shelf

    @Environment(NovelShelfStore.self) private var novels
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var allSearch = false
    @State private var watching = false

    private var columns: [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 150, maximum: 280), spacing: 12)]
    }

    private var comics: [PluginRecord] { library.comicSources }
    private var videos: [PluginRecord] { library.sources.filter(\.isVideo) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TideCollection(profile: profiles.activeID).id(profiles.activeID)
                    Divider()
                    Text("资源库").font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
                    Button { allSearch = true } label: {
                        CollectionRow(title: "全源搜索", detail: "\(comics.filter(\.enabled).count) 个漫画源", symbol: "magnifyingglass")
                        .glassCard(radius: Design.smallRadius)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.searchAll")

                    section("我的内容") {
                        LazyVGrid(columns: columns, spacing: 12) {
                            NavigationLink { ShelfView() } label: {
                                coverTile("书库", poster: shelfPoster, detail: "\(shelf.history.filter { !$0.isVideo }.count) 部在读 · \(shelf.counts.favourites) 部收藏",
                                     symbol: "books.vertical")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.shelf")

                            Button { watching = true } label: {
                                coverTile("视频", poster: videoPoster, detail: "\(videos.count) 个源 · \(media.items.count) 个本机",
                                          symbol: "play.rectangle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.video")
                            NavigationLink { DownloadsView() } label: {
                                coverTile("下载", poster: downloadPoster, detail: "\(downloads.chapters.count) 话已保存",
                                     symbol: "arrow.down.circle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.downloads")

                            NavigationLink { LocalComicsView() } label: {
                                coverTile("本地漫画", poster: localPoster,
                                     detail: local.comics.isEmpty
                                        ? "文件夹或 .cbz"
                                        : "\(local.comics.count) 本",
                                     symbol: "folder")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.localComics")

                            NavigationLink { MediaHubView() } label: {
                                coverTile("媒体库", poster: mediaPoster,
                                     detail: media.items.isEmpty && servers.servers.isEmpty
                                        ? "本机与服务器,一起搜"
                                        : "\(media.items.count) 本机 · \(servers.servers.count) 台服务器",
                                     symbol: "square.stack")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.mediaHub")

                            NavigationLink { NovelView() } label: {
                                coverTile("小说", poster: novelPoster, detail: "\(novels.items.count) 部收藏 · \(library.novelSources.count) 个源", symbol: "text.book.closed")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.novels")
                        }
                    }

                    section("媒体服务器") {
                        NavigationLink { MediaServersView() } label: {
                            tile(servers.servers.isEmpty ? "添加媒体服务器" : "已配置 \(servers.servers.count) 台服务器",
                                 detail: "管理地址与登录信息", symbol: "server.rack")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library.serverSummary")
                    }

                    section("来源与管理") {
                        VStack(spacing: 8) {
                            NavigationLink { MediaServersView() } label: {
                                tile("媒体服务器",
                                     detail: servers.servers.isEmpty
                                        ? "Jellyfin / Emby"
                                        : "\(servers.servers.count) 台已配置",
                                     symbol: "externaldrive.badge.wifi")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.servers")
                            NavigationLink { SourcesView(magpie: magpie) } label: {
                                tile("漫画源", detail: "\(comics.count) 个 · 安装与设置", symbol: "book.closed")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.comicSources")
                            NavigationLink { VideoView(startsInSources: true) } label: {
                                tile("视频源", detail: "\(videos.count) 个 · 插件与规则", symbol: "antenna.radiowaves.left.and.right")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.videoSources")
                        }
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, layout.inset)
            }
            .navigationTitle("我的书架")
            .toolbar(.hidden, for: .navigationBar)
            .themedPage()
            .toolbar(tabVisibility, for: .tabBar)
            .navigationDestination(isPresented: $allSearch) { SearchView(startsInAllSources: true) }
            .navigationDestination(isPresented: $watching) { VideoView() }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private enum Poster {
        case source(ImageLoader.Key)
        case file(URL)
        case remote(String, String)

        static func cover(source: String, url: String?) -> Poster? {
            guard let url, !url.isEmpty else { return nil }
            return .source(.init(source: source, url: url, isThumbnail: true))
        }
    }

    private var shelfPoster: Poster? {
        shelf.history.lazy.filter { !$0.isVideo }.compactMap { Poster.cover(source: $0.source, url: $0.cover) }.first
            ?? shelf.folders.lazy.flatMap(\.items).compactMap { Poster.cover(source: $0.source, url: $0.cover) }.first
    }

    private var videoPoster: Poster? {
        for entry in shelf.history where entry.isVideo {
            if let serverID = entry.serverID, !serverID.isEmpty {
                return .remote(serverID, entry.id)
            }
            guard let cover = entry.cover, !cover.isEmpty else { continue }
            if videos.contains(where: { $0.key == entry.source && $0.enabled }) {
                return .source(.init(videoPosterSource: entry.source, url: cover))
            }
        }
        return mediaPoster
    }

    private var mediaPoster: Poster? {
        media.items.first.map { .file(media.url(for: $0)) }
    }

    private var novelPoster: Poster? {
        novels.items.lazy.compactMap { item -> Poster? in
            guard let cover = item.cover, !cover.isEmpty else { return nil }
            return .source(.init(novelSource: item.source, url: cover))
        }.first
    }

    private var localPoster: Poster? {
        local.comics.first { !$0.pages.isEmpty }.map { .file(local.pageURL($0, index: 0)) }
    }

    private var downloadPoster: Poster? {
        guard let chapter = downloads.chapters.values.filter({ !$0.pages.isEmpty }).min(by: { $0.id < $1.id }),
              let page = chapter.pages.first else { return nil }
        return .source(.init(source: chapter.sourceKey, url: page, comicID: chapter.comicID,
                             chapterID: chapter.chapterID, isThumbnail: false))
    }

    private func coverTile(_ title: String, poster: Poster?, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Rectangle().fill(.tint.opacity(0.10)).aspectRatio(1.65, contentMode: .fit)
                .overlay {
                    Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary)
                    switch poster {
                    case .source(let key): SourceImage(key: key, maxPixel: 480, allowNetwork: key.isThumbnail)
                    case .file(let url): LibraryFilePoster(url: url)
                    case .remote(let serverID, let itemID):
                        MediaServerArtwork(serverID: serverID, itemID: itemID)
                    case nil: EmptyView()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Design.smallRadius))
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .glassCard(padding: 10)
        .accessibilityElement(children: .combine)
        .contentShape(Rectangle())
    }

    private func tile(_ title: String, detail: String, symbol: String) -> some View {
        CollectionRow(title: title, detail: detail, symbol: symbol)
            .glassCard(padding: 12)
    }
}

struct LibraryFilePoster: View {
    let url: URL
    var resumeArtwork = false
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                if resumeArtwork { ResumeArtwork(image: Image(uiImage: image)) }
                else { Image(uiImage: image).resizable().scaledToFill() }
            }
        }
        .task(id: url) {
            image = nil
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 480, height: 480),
                                                       scale: 1, representationTypes: .thumbnail)
            let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard !Task.isCancelled else { return }
            image = result?.uiImage
        }
    }
}
