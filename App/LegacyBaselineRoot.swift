#if DEBUG
import NekularityKit
import SwiftUI

/// Mount inside the ready environment, where the normal RootView would be mounted.
/// The test drives deeper destinations (including the reader, player and login sheet)
/// through their production controls. Only route inputs and data are fixtures.
struct LegacyBaselineRoot: View {
    static var requestedScreen: String? { ProcessInfo.processInfo.environment["NK_LEGACY_BASELINE"] }
    let screen: String
    let env: AppModel.Environment
    @State private var ready = false
    @State private var problem: String?
    @State private var shelf = ShelfStore()
    @State private var novels = NovelShelfStore()
    @State private var localStore = LocalComicStore(directory: URL.temporaryDirectory.appending(path: "LegacyBaselineLocal"))
    @State private var localComic: LocalComic?
    @State private var service: ServiceRecord?
    @State private var serverStore: MediaServerStore?
    private let server = MediaServer(id: "baseline", kind: .jellyfin, name: "测试片库", baseURL: "http://127.0.0.1:18732", userID: "viewer")
    private let sourceKey = "callback_probe"
    private let provider = "baseline-provider"
    private let providerName = "本地供应商"

    var body: some View {
        Group {
            if let problem { Text(problem).accessibilityIdentifier("legacy.fixture.failure") }
            else if ready {
                destination.environment(shelf).environment(novels)
                    .environment(screen == "local" || screen == "local.reader" ? localStore : env.profile.local)
            }
            else { ProgressView() }
        }
        .task {
            do { try await prepare(); ready = true }
            catch { problem = error.localizedDescription }
        }
    }

    private var accounts: MagpieAccounts { env.sources.magpie }
    private var root: RootView { RootView(magpie: accounts) }
    private var comic: ComicRoute { ComicRoute(source: sourceKey, comic: Comic(id: "1", title: "Probe Comic")) }
    private var source: PluginRecord? { env.sources.library.comicSources.first { $0.key == sourceKey && $0.enabled } }

    @ViewBuilder private var destination: some View {
        switch screen {
        case "discover", "discover.featured", "rex.reading", "rex.watching", "mine", "library", "settings", "airing", "search": root
        case "home.editor": root.sheet(isPresented: .constant(true)) { SourcePickerView { _ in } }
        case "browse": NavigationStack { BrowseView().navigationDestination(for: ComicRoute.self) { ComicDetailView(route: $0) } }
        case "detail", "reader", "comments": NavigationStack { ComicDetailView(route: comic) }
        case "category":
            NavigationStack {
                CategoryBrowser(source: sourceKey).navigationTitle("Callback Probe")
                    .navigationDestination(for: ComicRoute.self) { ComicDetailView(route: $0) }
            }
        case "source.search": root.sheet(isPresented: .constant(true)) { SourceSearchSheet(source: sourceKey, keyword: "probe") }
        case "shelf": NavigationStack { ShelfView() }
        case "source.favorites", "source.detail", "source.settings", "webview.login":
            if let source {
                NavigationStack {
                    if screen == "source.favorites" { SourceFavoritesView(source: source).navigationDestination(for: ComicRoute.self) { ComicDetailView(route: $0) } }
                    else if screen == "source.detail" { SourceDetailView(source: source) }
                    else { SourceSettingsView(source: source) }
                }
            }
        case "local": NavigationStack { LocalComicsView() }
        case "local.reader": if let localComic { NavigationStack { LocalComicReaderView(comic: localComic) } }
        case "calendar": NavigationStack { CalendarView() }
        case "bangumi": NavigationStack { BangumiView() }
        case "bangumi.detail": NavigationStack { BangumiDetailView(subjectID: 1) }.environment(Self.bangumi)
        case "novel": NavigationStack { NovelView() }
        case "novel.reader", "novel.detail", "novel.adapt":
            NavigationStack { NovelDetailView(sourceKey: "novel_probe", novelID: "n1", title: "星塔夜雨") }
        case "video": NavigationStack { VideoView(startsInSources: true) }
        case "video.detail", "video.player":
            NavigationStack { VideoDetailView(route: VideoRoute(key: "video_probe", id: "clip", title: "Probe Clip")) }
        case "media.hub": NavigationStack { MediaHubView() }
        case "media.servers", "media.server.add": NavigationStack { MediaServersView() }
        case "media.browser": if let serverStore { NavigationStack { MediaBrowserView(server: server, deviceID: "baseline") }.environment(serverStore) }
        case "downloads": NavigationStack { DownloadsView() }
        case "settings.sources": NavigationStack { SourcesView(magpie: accounts) }
        case "source.log": root.sheet(isPresented: .constant(true)) { SourceLogView() }
        case "profiles": root.sheet(isPresented: .constant(true)) { ProfilesView(profiles: env.profiles, switchTo: env.switchProfile) }
        case "backup": NavigationStack { BackupView() }
        case "diagnostics": NavigationStack { DiagnosticsView() }
        case "services": NavigationStack { ServicesView() }
        case "service.run", "service.accounts":
            if let service {
                NavigationStack { ServicesView() }.sheet(isPresented: .constant(true)) {
                    if screen == "service.run" { ServiceRunSheet(record: service, methods: [ServiceMethod(name: "ping")]) }
                    else { ServiceAccountsView(record: service) }
                }
            }
        case "magpie.providers": MagpieProvidersView(accounts: accounts)
        case "magpie.signin", "magpie.chat", "magpie.options", "magpie.usage":
            MagpieProvidersView(accounts: accounts).sheet(isPresented: .constant(true)) { providerSheet }
        case "standard.ai": NavigationStack { StandardAIView() }
        case "prompts": root.task { _ = await env.prompts.askChoice(title: "选择章节", options: ["第一章", "第二章"], initialIndex: 0) }
        default: Text("未知截图入口 \(screen)").accessibilityIdentifier("legacy.fixture.failure")
        }
    }

    @ViewBuilder private var providerSheet: some View {
        switch screen {
        case "magpie.signin": MagpieSignInView(accounts: accounts, provider: provider, providerName: providerName, onSignedIn: {})
        case "magpie.chat": MagpieChatView(accounts: accounts, provider: provider, providerName: providerName)
        case "magpie.options": MagpieOptionsView(accounts: accounts, provider: provider, providerName: providerName)
        default: MagpieUsageView(accounts: accounts, provider: provider, providerName: providerName)
        }
    }

    private func prepare() async throws {
        if ["rex.reading", "shelf", "calendar", "mine"].contains(screen) {
            shelf.record(ShelfHistory(comic: ShelfComic(source: sourceKey, id: "1", title: "Probe Comic"), chapter: "Chapter 1", chapterID: "1", page: 1, percent: 25))
        }
        if screen == "rex.watching" {
            shelf.recordVideo(provider: "video_probe", videoID: "clip", title: "Probe Clip", episode: "Episode 1", lineID: "line1", episodeID: "ep1", seconds: 12, duration: 60)
        }
        if screen == "local" || screen == "local.reader" {
            let folder = URL.temporaryDirectory.appending(path: "本地画册", directoryHint: .isDirectory)
            if let existing = localStore.comics.first(where: { $0.title == "本地画册" && !$0.pages.isEmpty }),
               UIImage(contentsOfFile: localStore.pageURL(existing, index: 0).path) != nil { localComic = existing }
            else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = URL(string: "http://127.0.0.1:18731/visual-cover-1.jpg")!
                let (data, _) = try await URLSession.shared.data(from: url)
                guard UIImage(data: data) != nil else { throw URLError(.cannotDecodeContentData) }
                try data.write(to: folder.appending(path: "1.jpg"), options: .atomic)
                localComic = try await localStore.importComic(at: folder)
            }
        }
        if screen == "media.browser" {
            let tokens = MemoryMediaTokenStore()
            try tokens.save(id: server.id, token: "fixture")
            serverStore = MediaServerStore(directory: URL.temporaryDirectory.appending(path: "LegacyBaselineMedia"), tokens: tokens)
        }
        if screen.hasPrefix("service.") {
            service = try OrderedJSONDecoder.decode(ServiceRecord.self, from: #"{"id":"baseline","name":"本地服务","version":"1.0","origin":"fixture","installed":"2026-01-01","dir":"baseline","permissions":["secrets"]}"#)
        }
        if screen.hasPrefix("magpie.") {
            let accounts = self.accounts, id = provider
            _ = try await Task.detached {
                try accounts.install(provider: id, files: [
                    "package.json": Data(#"{"name":"本地供应商","version":"1.0.0","main":"index.mjs","type":"module"}"#.utf8),
                    "index.mjs": Data(Self.plugin.utf8)
                ])
            }.value
        }
    }

    private static let bangumi = BangumiStore(tokens: MemoryBangumiTokenStore(token: "fixture")) { token in
        BangumiClient(token: token) { request in
            let path = URL(string: request.url)?.path
            let json: String
            switch path {
            case "/v0/subjects/1": json = #"{"id":1,"type":2,"name":"星塔夜雨","summary":"星塔夜雨的动画改编。"}"#
            case "/v0/episodes": json = #"{"total":1,"data":[{"id":1,"type":0,"name":"第一话","sort":1}]}"#
            default: return .init(status: 404)
            }
            return .init(status: 200, body: Data(json.utf8))
        }
    }

    nonisolated private static let plugin = """
    export async function BaselinePlugin() {
      return { auth: {
        provider: 'baseline-provider',
        methods: [{ label: '本地登录', kind: 'key', prompts: [{key:'name', type:'text', message:'账号名'}] }],
        options: [{key:'compact', label:'简洁回复', type:'toggle', default:true}],
        loader: async () => ({baseURL:'http://127.0.0.1/v1', fetch: async () => new Response(JSON.stringify({data:[{id:'本地模型'}]}))}),
        usage: async () => ({plan:'本地测试', windows:[{name:'每周请求', used:25}]})
      } };
    }
    """
}
#endif
