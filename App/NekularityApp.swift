import Foundation
import NekularityKit
import Observation
import SwiftUI

@main
enum NekularityLaunch {
    @MainActor static func main() {
        #if DEBUG && targetEnvironment(simulator)
        if HomeColumnIsolationFixture.requested {
            HomeColumnIsolationFixture.main()
            return
        }
        if TidePermissionPersistenceFixture.requested {
            TidePermissionPersistenceFixture.main()
            return
        }
        if TideWidgetIsolationFixture.requested {
            TideWidgetIsolationFixture.main()
            return
        }
        if TideCollectionIsolationFixture.requested {
            TideCollectionIsolationFixture.main()
            return
        }
        if SourceFixtureCheck.request == "self-test" {
            SourceFixtureSelfTest.main()
            return
        }
        if let mode = SourcePromptFixture.mode, mode == "queue" || mode == "verify" {
            SourcePromptFixture.main()
            return
        }
        if MagpieInteractionFixture.requested {
            MagpieInteractionFixture.main()
            return
        }
        if TidePreviewIsolationFixture.requested {
            TidePreviewIsolationFixture.main()
            return
        }
        if ServiceProfileSwitchFixture.operation != nil {
            ServiceProfileSwitchFixture.main()
            return
        }
        #endif
        NekularityApp.main()
    }
}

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
                        .modifier(TideWidgetHost(env: env, bridge: app.widgets, token: app.widgetToken, incoming: $app.incoming))
                        .environment(env.library)
                        .environment(env.standardAI)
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
                        .environment(env.interfaces)
                        .environment(env.profiles)
                        .environment(env.bangumi)
                        .environment(env.reminders)
                        .environment(env.services)
                        .environment(\.switchProfile, env.switchProfile)
                        .environment(\.imageLoader, env.images)
                        .environment(\.novelAdapt, env.novelAdapt)
                        .sourcePrompts(env.prompts)
                }
            }
            .onOpenURL { url in
                if TideShortcut.parse(url) != nil { app.incoming = url }
            }
            .environment(app.themes)
            .preferredColorScheme(app.themes.appearance.colorScheme)
            .alert("未能切换环境", isPresented: Binding(get: { app.switchError != nil }, set: { if !$0 { app.switchError = nil } })) {
                Button("好") { app.switchError = nil }
            } message: { Text(app.switchError ?? "") }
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
        var magpie: MagpieAccounts
        var standardAI: StandardAIProfile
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
        /// Canonical interface text and which text is applied, kept in this
        /// profile's own directory so interfaces never cross environments.
        let interfaces: TideInterfaceStore
        /// The signed-in environment this whole object graph belongs to.
        let profiles: ProfileStore
        /// Opens another environment. A closure because opening one means
        /// replacing the object graph, which only the app model can do.
        let switchProfile: SwitchProfileAction
        /// Bangumi: the account's collections, and the air dates the reminder
        /// planner reads. The token is per environment, like every other account.
        let bangumi: BangumiStore
        let reminders: AiringReminderSync
        let reminderSource: @MainActor () -> BangumiStore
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
    var switchError: String?
    let widgets = TideWidgetBridge()
    private let reminderOwner = AiringReminderCoordinator(center: AiringReminders(), preferences: AppModel.support)
    var widgetToken = UUID()
    var incoming: URL?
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
            widgets.clear()
            guard !profiles.recoveryRequired else {
                throw CoreError("环境清单存在冲突，尚无可安全打开的环境。请恢复有效清单后重试，原文件已保留。")
            }
            let ready = try await build(profiles, root: profiles.activeDirectory,
                                        service: profiles.keychainService(for: profiles.activeID))
            await widgets.finishAll()
            ready.home.activate()
            activateArrivals(ready)
            bindReminderActions(ready)
            widgetToken = widgets.attach(ready)
            state = .ready(ready)
        } catch {
            started = false
            state = .failed(error.localizedDescription)
        }
    }

    private func build(_ profiles: ProfileStore, root: URL, service: String) async throws -> Environment {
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
#if DEBUG && targetEnvironment(simulator)
            if let request = SourceFixtureCheck.request {
                try await SourceFixtureCheck(request).restore(library, root: root)
            } else {
                await library.restore()
            }
#else
            await library.restore()
#endif
            let magpie = makeMagpie(root: root, service: service, host: host)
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
                accounts: KeychainServiceAccounts(service: service + ".services"))
            let serviceBridge = services.makeBridge()
            return Environment(
                library: library,
                images: images,
                prompts: prompts,
                shelf: ShelfStore(directory: root, filename: ShelfLaunch.filename()),
                novelShelf: NovelShelfStore(directory: root),
                novelAdapt: NovelAdaptContext(
                    store: NovelAdaptStore(directory: root.appending(path: "NovelAdapt", directoryHint: .isDirectory)),
                    settings: NovelAdaptSettingsStore(directory: root),
                    keys: KeychainNovelAdaptKeyStore(
                        service: service + ".adapt")),
                searches: SearchHistoryStore(directory: root, filename: Self.searchHistoryFile),
                magpie: magpie,
                standardAI: StandardAIProfile(root: root, service: service, opening: UUID()),
                downloads: downloads,
                media: VideoLibraryStore(directory: root.appending(path: "Media", directoryHint: .isDirectory)),
                servers: MediaServerStore(
                    directory: root,
                    tokens: KeychainMediaTokenStore(service: service + ".media")),
                metadata: MetadataStore(
                    directory: root,
                    keys: KeychainMetadataKeyStore(service: service + ".tmdb"),
                    serviceBridge: serviceBridge),
                intros: IntroStore(directory: root),
                local: LocalComicStore(directory: root),
                glossary: TagGlossaryStore(directory: root),
                home: HomeLayout(directory: root, profiles: profiles, legacy: .standard),
                interfaces: Self.openInterfaces(in: root),
                profiles: profiles,
                switchProfile: { [weak self, weak services] id, waiting in
                    guard let self, let services else { throw CancellationError() }
                    try await self.switchProfile(to: id, from: services, waiting: waiting)
                },
                bangumi: BangumiStore(
                    tokens: KeychainBangumiTokenStore(
                        service: service + ".bangumi"),
                    serviceBridge: serviceBridge),
                reminders: reminderOwner.prepare(directory: root),
                reminderSource: {
                    BangumiStore(tokens: KeychainBangumiTokenStore(service: service + ".bangumi"),
                                 serviceBridge: serviceBridge)
                },
                services: services)
    }

    private static func openInterfaces(in root: URL) -> TideInterfaceStore {
        let launch = TideInterfaceLaunch.fromEnvironment()
        let homeDefault: TideInterfaceLaunch.HomeDefault
#if DEBUG
        // Debug/fixture runs keep their own baseline, even with beta bundle metadata.
        homeDefault = .original
#else
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        homeDefault = .forReleaseVersion(version)
#endif
        return TideInterfaceStore(
            directory: root.appending(path: launch.directoryName, directoryHint: .isDirectory),
            launch: launch, homeDefault: homeDefault)
    }

    private func activateArrivals(_ ready: Environment) {
        ready.shelf.activateArrivals(library: ready.library, novels: ready.novelShelf, profiles: ready.profiles) {
            try WatchlistSnapshotCodec.decode($0).map { (source: $0.key, id: $0.id) }
        }
    }

    private func bindReminderActions(_ env: Environment) {
        reminderOwner.activate(env.reminders) { [metadata = env.metadata, source = env.reminderSource] in
            try await AiringReminders.plan(metadata: metadata, bangumi: source())
        }
    }

    /// Open fresh runtime handles even on rollback. Preserve the original
    /// profile's service, directory and host without reactivating retired work.
    private func makeMagpie(root: URL, service: String, host: CoreHost) -> MagpieAccounts {
        let keychain = KeychainMagpieAuthStore(service: service)
        let directory = root.appending(path: "Magpie", directoryHint: .isDirectory)
        return MagpieAccounts(
            packages: MagpiePackageStore(directory: directory), auth: keychain,
            options: MagpieOptionStore(directory: directory),
            makeRunner: { provider, files in
                let runner = try MagpieRunner(
                    core: CoreMagpie(host: host, stream: CoreStreamHost(transport: host.transport)), store: keychain)
                try runner.install(provider: provider, files: files)
                return runner
            },
            makeCore: { try CoreMagpie(host: host, stream: CoreStreamHost(transport: host.transport)) })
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

    // Only a return to the same library needs to join its outstanding reports.
    // A different library can open without waiting for the old server's reply.
    @ObservationIgnored private var mediaDrains: [String: Task<Void, Never>] = [:]

    private func switchProfile(to id: String, from services: ServiceStore,
                               waiting: @MainActor (Bool) -> Void) async throws {
        guard let profiles = profileStore, case .ready(let env) = state,
              env.services === services else { throw CancellationError() }
        let original = profiles.activeID
        try await services.prepareForSwitch(valid: {
            guard case .ready(let current) = self.state, current.services === services,
                  profiles.activeID == original, original != id else { return false }
            return profiles.profiles.contains { $0.id == id }
        }, waiting: waiting)
        // No prompt, AI, widget or profile side effect before the write succeeds.
        env.magpie.retire()
        env.prompts.suspendForSwitch()
        env.standardAI.retire()
        state = .starting
        await env.magpie.finishWrites()
        do {
            try await widgets.suspendBeforeSwitch()
            let ready = try await profiles.prepareSwitch(to: id, flush: {
                env.shelf.flush()
                env.novelShelf.flush()
                env.novelAdapt.store.flush()
                if env.shelf.hasPendingWrites || env.novelShelf.hasPendingWrites || env.novelAdapt.store.hasPendingWrites {
                    throw CoreError("当前环境仍有内容未能保存，请重试。")
                }
            }, build: { root, service in
                if let drain = self.mediaDrains[id] {
                    await drain.value
                    try Task.checkCancellation()
                }
                return try await self.build(profiles, root: root, service: service)
            })
            // prepareSwitch has completed its final flush and committed. Invalidate
            // callbacks before yielding or exposing the next environment. A new
            // opening of this ID must join this task before it can retire again.
            env.servers.retireProgressReports()
            mediaDrains[original] = Task { @MainActor [weak self, servers = env.servers] in
                await servers.finishProgressReports()
                self?.mediaDrains[original] = nil
            }
            ready.home.activate()
            activateArrivals(ready)
            bindReminderActions(ready)
            env.downloads.retire()
            env.novelAdapt.store.retire()
            widgets.clear()
            widgetToken = widgets.attach(ready)
            state = .ready(ready)
        } catch {
            widgets.rollbackSwitch()
            env.services.resumeAfterFailedSwitch()
            env.prompts.resumeAfterFailedSwitch()
            // Reopen the previous scope without reactivating its old tasks or views.
            var restored = env
            restored.magpie = makeMagpie(root: profiles.activeDirectory,
                                         service: profiles.keychainService(for: profiles.activeID),
                                         host: env.library.core.host)
            restored.standardAI = StandardAIProfile(root: profiles.activeDirectory,
                                                   service: profiles.keychainService(for: profiles.activeID), opening: UUID())
            state = .ready(restored)
            switchError = error.localizedDescription
        }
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
