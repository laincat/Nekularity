import Foundation
import NekularityKit
import Observation
import SwiftUI

@main
struct NekularityApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch app.state {
                case .starting:
                    ProgressView("正在启动…")
                case .failed(let message):
                    ContentUnavailableView {
                        Label("启动失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("重试") { Task { await app.start() } }
                    }
                case .ready(let env):
                    RootView(magpie: env.magpie)
                        .environment(env.library)
                        .environment(env.prompts)
                        .environment(env.shelf)
                        .environment(env.novelShelf)
                        .environment(env.searches)
                        .environment(env.downloads)
                        .environment(env.media)
                        .environment(env.servers)
                        .environment(env.metadata)
                        .environment(env.intros)
                        .environment(env.local)
                        .environment(env.glossary)
                        .environment(env.home)
                        .environment(env.profiles)
                        .environment(env.bangumi)
                        .environment(env.services)
                        .environment(\.switchProfile, env.switchProfile)
                        .environment(\.imageLoader, env.images)
                        .environment(\.novelAdapt, env.novelAdapt)
                        .sourcePrompts(env.prompts)
                }
            }
            .environment(app.themes)
            .preferredColorScheme(app.themes.appearance.colorScheme)
            .task { await app.start() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { app.flushShelf() }
            }
        }
    }
}

/// Builds the Core environment once at launch.
@MainActor @Observable
final class AppModel {
    /// UI tests may isolate their history file in Debug; shipping always uses
    /// the profile's own searches.json regardless of process environment.
    static var searchHistoryFile: String {
#if DEBUG
        guard let name = ProcessInfo.processInfo.environment["NK_SEARCH_HISTORY_FILE"],
              name.hasPrefix("privacy-"), name.hasSuffix(".json"), name.utf8.count == 49,
              UUID(uuidString: String(name.dropFirst(8).dropLast(5))) != nil
        else { return "searches.json" }
        return name
#else
        return "searches.json"
#endif
    }
    enum State {
        case starting
        case failed(String)
        case ready(Environment)
    }

    struct Environment {
        let library: SourceLibrary
        let images: ImageLoader
        let prompts: PromptCenter
        /// Reading history and favourites.
        let shelf: ShelfStore
        /// Novel bookshelf entries and chapter reading progress.
        let novelShelf: NovelShelfStore
        /// Novel-to-comic projects, rendered panels and the adaptation keys.
        let novelAdapt: NovelAdaptContext
        /// Keywords the reader searched for.
        let searches: SearchHistoryStore
        /// Installed AI provider packages and their accounts, separate from
        /// comic sources in every way.
        let magpie: MagpieAccounts
        let downloads: DownloadStore
        let media: VideoLibraryStore
        /// Media servers (Jellyfin, Emby, Plex): an account with a library, kept apart
        /// from comic sources and from each other per environment.
        let servers: MediaServerStore
        /// Show metadata (TMDB), cached, so the calendar can say when the next
        /// episode airs instead of guessing.
        let metadata: MetadataStore
        /// Openings the user marked once per show, so the next episode can skip them.
        let intros: IntroStore
        /// Comics imported from this device.
        let local: LocalComicStore
        /// Chinese names for the English tags sources report.
        let glossary: TagGlossaryStore
        let home: HomeLayout
        /// The signed-in environment this whole object graph belongs to.
        let profiles: ProfileStore
        /// Opens another environment. A closure because opening one means
        /// replacing the object graph, which only the app model can do.
        let switchProfile: @MainActor (String) async -> Void
        /// Bangumi: the account's collections, and the air dates the reminder
        /// planner reads. The token is per environment, like every other account.
        let bangumi: BangumiStore
        /// Service packages Core holds for this environment. They live beside
        /// the sources so a profile switch takes them along.
        let services: ServiceStore
    }

    private static let support = URL.applicationSupportDirectory.appending(path: "Nekularity", directoryHint: .isDirectory)
    let themes: ThemeStore

    init() {
        themes = ThemeStore(directory: Self.support.appending(path: "Themes", directoryHint: .isDirectory))
    }

    var state: State = .starting
    private var started = false
    /// Kept so a switch can rebuild the graph; the environment hands it to the
    /// views, but the app model is what opens another one.
    @ObservationIgnored private var profileStore: ProfileStore?

    func start() async {
        guard !started else { return }
        started = true
        state = .starting
        do {
            let profiles = ProfileStore(support: Self.support)
            profileStore = profiles
            // Everything an environment owns lives under its own directory; the
            // themes stay at the root, because a look is not an account.
            let root = profiles.activeDirectory
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let store = try SourceStore(root: root)
            let cookies = CookieJars(file: root.appending(path: "cookies.json"))
            let ua = Self.userAgent
            let transport = URLSessionTransport(cookies: cookies, defaultUserAgent: ua)
            let host = CoreHost(store: store, cookies: cookies, transport: transport, log: { level, title, content in
                #if DEBUG
                print("[\(level)] \(title): \(content)")
                #endif
            })
            let config = CoreConfig(appVersion: Self.sourceLevel, locale: Locale.current.identifier, defaultUserAgent: ua,
                                    memoryLimitBytes: 256 << 20)
            // Core start-up parses and compiles the prelude; keep it off the
            // main thread.
            let core = try await Task.detached { try CoreClient(config: config, host: host) }.value
            let prompts = PromptCenter(cookies: cookies, userAgent: ua)
            host.ui = prompts
            let library = SourceLibrary(core: core, cookieJars: cookies)
            await library.restore()
            let keychain = KeychainMagpieAuthStore(service: profiles.keychainService(for: profiles.activeID))
            let magpieDir = root.appending(path: "Magpie", directoryHint: .isDirectory)
            let magpie = MagpieAccounts(
                packages: MagpiePackageStore(directory: magpieDir),
                auth: keychain,
                options: MagpieOptionStore(directory: magpieDir),
                makeRunner: { provider, files in
                    // `install` loads the package and then hands Core its
                    // provider, which is the call Core builds the package's
                    // client bridge from. Doing it here rather than on the first
                    // sign-in is what keeps `client.auth` from being missing.
                    //
                    // The chunked transport lets a package's reply arrive as the
                    // server writes it, so a chat is drawn while it is still
                    // being written.
                    let runner = try MagpieRunner(
                        core: CoreMagpie(host: host, stream: CoreStreamHost(transport: transport)),
                        store: keychain)
                    try runner.install(provider: provider, files: files)
                    return runner
                },
                // Archive install needs a Core that is not bound to a package;
                // MagpieAccounts closes it after expanding.
                makeCore: { try CoreMagpie(host: host, stream: CoreStreamHost(transport: transport)) })
            // Downloads are asked before the network, so a kept chapter opens
            // with no connection at all.
            let downloads = DownloadStore(root: root.appending(path: "Downloads", directoryHint: .isDirectory))
            let images = ImageLoader.forDownloads(core: core, downloads: downloads)
            // Only under `NK_SOURCE_PROBE=1`: the live-source run wants the pixel
            // size and byte count of the pages the reader decoded.
            SourceProbe.observeDecodes(images)
            let services = ServiceStore(
                directory: root.appending(path: "Services", directoryHint: .isDirectory),
                host: host,
                accounts: KeychainServiceAccounts(service: profiles.keychainService(for: profiles.activeID) + ".services"))
            let serviceBridge = services.makeBridge()
            state = .ready(Environment(
                library: library,
                images: images,
                prompts: prompts,
                shelf: ShelfStore(directory: root,
                                  filename: ProcessInfo.processInfo.environment["NK_SHELF_FILE"] ?? "shelf.json"),
                novelShelf: NovelShelfStore(directory: root),
                novelAdapt: NovelAdaptContext(
                    store: NovelAdaptStore(directory: root.appending(path: "NovelAdapt", directoryHint: .isDirectory)),
                    settings: NovelAdaptSettingsStore(directory: root),
                    keys: KeychainNovelAdaptKeyStore(
                        service: profiles.keychainService(for: profiles.activeID) + ".adapt")),
                searches: SearchHistoryStore(directory: root, filename: Self.searchHistoryFile),
                magpie: magpie,
                downloads: downloads,
                media: VideoLibraryStore(directory: root.appending(path: "Media", directoryHint: .isDirectory)),
                servers: MediaServerStore(
                    directory: root,
                    tokens: KeychainMediaTokenStore(service: profiles.keychainService(for: profiles.activeID) + ".media")),
                metadata: MetadataStore(
                    directory: root,
                    keys: KeychainMetadataKeyStore(service: profiles.keychainService(for: profiles.activeID) + ".tmdb"),
                    serviceBridge: serviceBridge),
                intros: IntroStore(directory: root),
                local: LocalComicStore(directory: root),
                glossary: TagGlossaryStore(directory: root),
                home: HomeLayout(),
                profiles: profiles,
                switchProfile: { [weak self] id in await self?.switchProfile(to: id) },
                bangumi: BangumiStore(
                    tokens: KeychainBangumiTokenStore(
                        service: profiles.keychainService(for: profiles.activeID) + ".bangumi"),
                    serviceBridge: serviceBridge),
                services: services))
        } catch {
            started = false
            state = .failed(error.localizedDescription)
        }
    }

    /// Opens another environment, rebuilding everything it owns.
    ///
    /// A switch is not a filter over the same objects: Core itself is built from
    /// the environment's source records and its cookie jar, so the client has to
    /// be made again. The old one is dropped by dropping the environment.
    func flushShelf() {
        if case .ready(let env) = state {
            env.shelf.flush()
            env.novelShelf.flush()
            env.novelAdapt.store.flush()
        }
    }

    func switchProfile(to id: String) async {
        guard let profiles = profileStore, profiles.activeID != id,
              profiles.profiles.contains(where: { $0.id == id }), case .ready(let env) = state else { return }
        env.downloads.retire()
        flushShelf()
        profiles.activate(id)
        state = .starting
        started = false
        await start()
    }

    /// The source API level, named once in the kit so a test can check it.
    static let sourceLevel = SourceAPI.level

    /// A Safari-like User-Agent. Sites block unknown agents, and the
    /// verification WebView reports its own.
    static var userAgent: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(os.majorVersion)_\(os.minorVersion)"
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(version) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(os.majorVersion).0 Mobile/15E148 Safari/604.1"
    }
}

extension EnvironmentValues {
    @Entry var imageLoader: ImageLoader? = nil
}
