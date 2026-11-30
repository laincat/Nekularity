import NekularityKit
import SwiftUI

/// The third tab: everything this app can reach, in one place.
///
/// Two halves, the way the reference app splits it: **sources** (media servers
/// when there are any, then the installed modules) and **what they feed** — a
/// search across every source, the library, video, downloads. The entries are
/// here rather than in the tab bar because the bar holds four, and a fifth would
/// fold the last one into 更多.
struct LibraryView: View {
    let magpie: MagpieAccounts
    @Environment(SourceLibrary.self) private var library
    @Environment(MediaServerStore.self) private var servers
    @Environment(LocalComicStore.self) private var local
    @Environment(VideoLibraryStore.self) private var media
    @Environment(DownloadStore.self) private var downloads
    @Environment(ShelfStore.self) private var shelf

    @State private var allSearch = false
    @State private var watching = false

    private var comics: [PluginRecord] { library.sources.filter { $0.type == "comic" } }
    private var videos: [PluginRecord] { library.sources.filter(\.isVideo) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("媒体服务器") {
                        NavigationLink { MediaServersView() } label: {
                            card {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(servers.servers.isEmpty ? "添加媒体服务器" : "已配置 \(servers.servers.count) 台服务器")
                                        .font(.callout)
                                    Text(servers.servers.isEmpty ? "连接媒体库,与本机内容一起查看。" : "管理地址与登录信息,在媒体库查看内容。")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library.serverSummary")
                    }

                    section("入口") {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                                  spacing: 12) {
                            entry("全源搜索", detail: "\(comics.filter(\.enabled).count) 个源一起搜",
                                  symbol: "magnifyingglass", id: "library.searchAll") {
                                allSearch = true
                            }
                            NavigationLink { ShelfView() } label: {
                                tile("书库", detail: "\(shelf.history.count) 部在读 · \(shelf.folders.flatMap(\.items).count) 部收藏",
                                     symbol: "books.vertical")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.shelf")

                            entry("视频", detail: "\(videos.count) 个源 · \(media.items.count) 个本机",
                                  symbol: "play.rectangle", id: "library.video") {
                                watching = true
                            }
                            NavigationLink { DownloadsView() } label: {
                                tile("下载", detail: "\(downloads.chapters.count) 话已保存",
                                     symbol: "arrow.down.circle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.downloads")

                            NavigationLink { LocalComicsView() } label: {
                                tile("本地漫画",
                                     detail: local.comics.isEmpty
                                        ? "文件夹或 .cbz"
                                        : "\(local.comics.count) 本",
                                     symbol: "folder")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.localComics")

                            NavigationLink { MediaHubView() } label: {
                                tile("媒体库",
                                     detail: media.items.isEmpty && servers.servers.isEmpty
                                        ? "本机与服务器,一起搜"
                                        : "\(media.items.count) 本机 · \(servers.servers.count) 台服务器",
                                     symbol: "square.stack")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.mediaHub")

                            NavigationLink { MediaServersView() } label: {
                                tile("媒体服务器",
                                     detail: servers.servers.isEmpty
                                        ? "Jellyfin / Emby"
                                        : "\(servers.servers.count) 台已连接",
                                     symbol: "externaldrive.badge.wifi")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.servers")
                        }
                    }

                    section("模块") {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                                  spacing: 12) {
                            NavigationLink { SourcesView(magpie: magpie) } label: {
                                tile("漫画源", detail: "\(comics.count) 个 · 安装与设置", symbol: "book.closed")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.comicSources")
                            NavigationLink { NovelView() } label: {
                                tile("小说", detail: "\(library.novelSources.count) 个源 · 浏览与改编", symbol: "text.book.closed")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.novels")
                            NavigationLink { VideoView(startsInSources: true) } label: {
                                tile("视频源", detail: "\(videos.count) 个 · 插件与规则", symbol: "antenna.radiowaves.left.and.right")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.videoSources")
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("资源库")
            .themedPage()
            .navigationDestination(isPresented: $allSearch) { SearchView(startsInAllSources: true) }
            .navigationDestination(isPresented: $watching) { VideoView() }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .glassCard()
    }

    private func entry(_ title: String, detail: String, symbol: String, id: String,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) { tile(title, detail: detail, symbol: symbol) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
    }

    private func tile(_ title: String, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.tint)
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption2).foregroundStyle(.secondary)
        }
        .glassCard()
    }
}
