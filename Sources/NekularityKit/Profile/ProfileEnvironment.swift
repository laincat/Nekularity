import Foundation

/// The project files, settings and credentials used for novel adaptation.
public struct NovelAdaptContext: Sendable {
    public let store: NovelAdaptStore
    public let settings: NovelAdaptSettingsStore
    public let keys: any NovelAdaptKeyStore
}

/// The stores and account namespace captured when a shell opens a profile.
@MainActor
public struct ProfileEnvironment {
    public static let defaultSupport = URL.applicationSupportDirectory
        .appending(path: "Nekularity", directoryHint: .isDirectory)

    public let root: URL
    let keychainService: String
    public let standardAI: StandardAIProfile
    public let cookies: CookieJars
    public let shelf: ShelfStore
    public let novelShelf: NovelShelfStore
    public let novelAdapt: NovelAdaptContext
    public let searches: SearchHistoryStore
    public let downloads: DownloadStore
    public let media: VideoLibraryStore
    public let servers: MediaServerStore
    public let local: LocalComicStore
    public let glossary: TagGlossaryStore
    public let home: HomeLayout
    /// Canonical interface text, drafts, versions and seven-day diff history.
    public let interfaces: TideInterfaceStore
    public let intros: IntroStore

    public init(profiles: ProfileStore, shelfFilename: String = "shelf.json", legacyHome: UserDefaults? = nil) {
        root = profiles.activeDirectory
        keychainService = profiles.keychainService(for: profiles.activeID)
        standardAI = StandardAIProfile(root: root, service: keychainService, opening: UUID())
        cookies = CookieJars(file: root.appending(path: "cookies.json"))
        shelf = ShelfStore(directory: root, filename: shelfFilename)
        novelShelf = NovelShelfStore(directory: root)
        novelAdapt = NovelAdaptContext(
            store: NovelAdaptStore(directory: root.appending(path: "NovelAdapt", directoryHint: .isDirectory)),
            settings: NovelAdaptSettingsStore(directory: root),
            keys: KeychainNovelAdaptKeyStore(service: keychainService + ".adapt"))
        searches = SearchHistoryStore(directory: root)
        downloads = DownloadStore(root: root.appending(path: "Downloads", directoryHint: .isDirectory))
        media = VideoLibraryStore(directory: root.appending(path: "Media", directoryHint: .isDirectory))
        servers = MediaServerStore(directory: root, tokens: KeychainMediaTokenStore(service: keychainService + ".media"))
        local = LocalComicStore(directory: root)
        glossary = TagGlossaryStore(directory: root)
        // Constructing a shell or inspecting an archive must not displace the
        // displayed writer. The host calls home.activate() on actual opening.
        home = HomeLayout(directory: root, profiles: profiles, legacy: legacyHome)
        let interfaceLaunch = TideInterfaceLaunch.fromEnvironment()
        interfaces = TideInterfaceStore(
            directory: root.appending(path: interfaceLaunch.directoryName, directoryHint: .isDirectory),
            launch: interfaceLaunch)
        intros = IntroStore(directory: root)
    }
}

/// Core and the services that share this profile's cookies, transport and downloads.
@MainActor
public struct SourceEnvironment {
    public let library: SourceLibrary
    public let images: ImageLoader
    public let magpie: MagpieAccounts
    public let services: ServiceStore
    public let metadata: MetadataStore
    public let bangumi: BangumiStore

    public static var userAgent: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(os.majorVersion)_\(os.minorVersion)"
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(version) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(os.majorVersion).0 Mobile/15E148 Safari/604.1"
    }

    public init(profile: ProfileEnvironment, ui: (any SourceUI)?) async throws {
        let root = profile.root
        let store = try SourceStore(root: root)
        let cookies = profile.cookies
        let ua = Self.userAgent
        let transport = URLSessionTransport(cookies: cookies, defaultUserAgent: ua)
        let host = CoreHost(store: store, cookies: cookies, transport: transport, log: { level, title, content in
            #if DEBUG
            print("[\(level)] \(title): \(content)")
            #endif
        })
        let config = CoreConfig(appVersion: SourceAPI.level, locale: Locale.current.identifier, defaultUserAgent: ua,
                                memoryLimitBytes: 256 << 20)
        let core = try await Task.detached { try CoreClient(config: config, host: host) }.value
        host.ui = ui
        library = SourceLibrary(core: core, cookieJars: cookies)
        await library.restore()
        let service = profile.keychainService
        let keychain = KeychainMagpieAuthStore(service: service)
        let magpieDir = root.appending(path: "Magpie", directoryHint: .isDirectory)
        magpie = MagpieAccounts(
            packages: MagpiePackageStore(directory: magpieDir), auth: keychain,
            options: MagpieOptionStore(directory: magpieDir),
            makeRunner: { provider, files in
                let runner = try MagpieRunner(core: CoreMagpie(host: host, stream: CoreStreamHost(transport: transport)),
                                              store: keychain)
                try runner.install(provider: provider, files: files)
                return runner
            },
            makeCore: { try CoreMagpie(host: host, stream: CoreStreamHost(transport: transport)) })
        images = ImageLoader.forDownloads(core: core, downloads: profile.downloads)
        services = ServiceStore(directory: root.appending(path: "Services", directoryHint: .isDirectory), host: host,
                                accounts: KeychainServiceAccounts(service: service + ".services"))
        let bridge = services.makeBridge()
        metadata = MetadataStore(directory: root, keys: KeychainMetadataKeyStore(service: service + ".tmdb"),
                                 serviceBridge: bridge)
        bangumi = BangumiStore(tokens: KeychainBangumiTokenStore(service: service + ".bangumi"), serviceBridge: bridge)
    }
}
