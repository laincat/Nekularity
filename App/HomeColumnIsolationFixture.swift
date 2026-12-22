#if DEBUG && targetEnvironment(simulator)
import Foundation
import NekularityKit
import Observation
import SwiftUI

/// Only this scene installs the synthetic source. DiscoverView owns the
/// directory lookup, presentation and fetching of the legacy column.
struct HomeColumnIsolationFixture: App {
    static let requested = ProcessInfo.processInfo.environment["NK_HOME_COLUMN_TEST"] == "1"

    var body: some Scene {
        WindowGroup { HomeColumnFixtureRoot() }
    }
}

private struct HomeColumnFixtureRoot: View {
    @State private var session: HomeColumnSession?
    @State private var status = "starting"
    @State private var checks = 0

    var body: some View {
        VStack(spacing: 4) {
            if let session {
                GeometryReader { proxy in
                    DiscoverView(magpie: session.magpie, openLibrary: {})
                        .environment(session.home)
                        .environment(session.profiles)
                        .environment(session.library)
                        .environment(session.shelf)
                        .environment(session.novels)
                        .environment(session.searches)
                        .environment(session.downloads)
                        .environment(session.media)
                        .environment(session.metadata)
                        .environment(session.local)
                        .environment(\.imageLoader, session.images)
                        .environment(\.tideLayout, TideLayout(width: proxy.size.width, height: proxy.size.height))
                        .defaultAppStorage(session.defaults)
                }
                HStack {
                    Button("Install") {
                        status = "installing"
                        Task { @MainActor in
                            do { try await session.install(); status = "installed" }
                            catch { status = "install failed" }
                        }
                    }.disabled(status != "ready").accessibilityIdentifier("column.fixture.install")
                    Button("Inspect") {
                        checks += 1
                        status = "\(checks) " + session.inspect()
                    }.disabled(status == "installing").accessibilityIdentifier("column.fixture.inspect")
                    Button("Clean up") {
                        do {
                            try session.cleanup()
                            self.session = nil
                            status = "cleaned"
                        } catch { status = "cleanup failed" }
                    }.disabled(status == "installing").accessibilityIdentifier("column.fixture.cleanup")
                }.buttonStyle(.bordered)
            }
            Text(verbatim: status).font(.caption.monospaced()).accessibilityIdentifier("column.fixture.status")
            if let session {
                Text(verbatim: session.decodes.summary).font(.caption.monospaced())
                    .accessibilityIdentifier("column.fixture.decodes")
            }
        }
        .task {
            guard status == "starting" else { return }
            do {
                session = try await HomeColumnSession.make()
                status = "ready"
            } catch { status = "setup failed" }
        }
    }
}

@MainActor @Observable private final class ColumnDecodes {
    private var lead = 0
    private var strip = 0
    private var unexpected = 0

    func record(_ key: ImageLoader.Key, base: String, width: Int, height: Int) {
        guard key.source == "columnprobe", key.isThumbnail, width > 0, height > 0 else {
            unexpected += 1
            return
        }
        switch key.url {
        case base + "/lead.png": lead += 1
        case base + "/strip.png": strip += 1
        default: unexpected += 1
        }
    }

    var summary: String { "decoded=\(lead)/\(strip) unknown=\(unexpected)" }
}

@MainActor private final class HomeColumnSession {
    private let root: URL
    private let base: String
    private let original: Data
    let decodes = ColumnDecodes()
    let defaults: UserDefaults
    let profiles: ProfileStore
    let library: SourceLibrary
    let home: HomeLayout
    let shelf: ShelfStore
    let novels: NovelShelfStore
    let searches: SearchHistoryStore
    let downloads: DownloadStore
    let media: VideoLibraryStore
    let metadata: MetadataStore
    let local: LocalComicStore
    let images: ImageLoader
    let magpie: MagpieAccounts

    static func make() async throws -> HomeColumnSession {
        let environment = ProcessInfo.processInfo.environment
        guard let port = UInt16(environment["NK_HOME_COLUMN_PORT"] ?? ""), port > 1024,
              let route = UUID(uuidString: environment["NK_HOME_COLUMN_ROUTE"] ?? "") else {
            throw CocoaError(.fileReadUnknown)
        }
        let base = "http://127.0.0.1:\(port)/\(route.uuidString)"
        let root = FileManager.default.temporaryDirectory.appending(path: "columns-" + UUID().uuidString, directoryHint: .isDirectory)
        guard let defaults = UserDefaults(suiteName: root.lastPathComponent) else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            let profiles = ProfileStore(support: root, defaults: defaults)
            let cookies = CookieJars(file: nil)
            let transport = URLSessionTransport(cookies: cookies, defaultUserAgent: "column-test")
            let host = CoreHost(store: try SourceStore(root: profiles.activeDirectory), cookies: cookies, transport: transport)
            let core = try await Task.detached {
                try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "column-test"), host: host)
            }.value
            let library = SourceLibrary(core: core, fetch: { _ in throw URLError(.unsupportedURL) }, cookieJars: cookies)
            let session = try HomeColumnSession(root: root, defaults: defaults, profiles: profiles, library: library, base: base)
            let decodes = session.decodes
            await session.images.reportDecodes { key, width, height, _ in
                Task { @MainActor in decodes.record(key, base: base, width: width, height: height) }
            }
            return session
        } catch {
            defaults.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private init(root: URL, defaults: UserDefaults, profiles: ProfileStore, library: SourceLibrary, base: String) throws {
        self.root = root
        self.defaults = defaults
        self.profiles = profiles
        self.library = library
        self.base = base
        let directory = profiles.activeDirectory
        let column = HomeBlock.SourceRef(key: "columnprobe", sourceName: "Column Probe", index: 1, title: "Late catalog")
        // Include every template so the legacy decoder does not append defaults.
        let templates = HomeBlock.Template.allCases.map { HomeBlock(template: $0, enabled: $0 == .favorites) }
        original = try JSONEncoder().encode([HomeBlock(source: column)] + templates)
        defaults.set(original, forKey: "homeBlocksV2")
        home = HomeLayout(directory: directory, profiles: profiles, legacy: defaults)
        shelf = ShelfStore(directory: directory)
        novels = NovelShelfStore(directory: directory)
        searches = SearchHistoryStore(directory: directory)
        downloads = DownloadStore(root: directory.appending(path: "Downloads"))
        media = VideoLibraryStore(directory: directory.appending(path: "Media"))
        metadata = MetadataStore(directory: directory, keys: MemoryMetadataKeyStore())
        local = LocalComicStore(directory: directory)
        images = ImageLoader.forDownloads(core: library.core, downloads: downloads)
        magpie = MagpieAccounts(packages: MagpiePackageStore(directory: directory.appending(path: "Magpie")),
                                auth: MemoryMagpieAuthStore(), makeRunner: { _, _ in throw CancellationError() })
        home.activate()
        guard !profiles.recoveryRequired, library.sources.isEmpty, home.visible == [HomeBlock(template: .favorites)] else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    /// Called only after the UI test has observed the already mounted empty
    /// home. Installing changes SourceLibrary, never the identity of DiscoverView.
    func install() async throws {
        let script = """
        class ColumnProbe extends ComicSource {
            name = "Column Probe"
            key = "columnprobe"
            version = "1.0.0"
            search = {load: async () => ({comics: [], maxPage: 1})}
            explore = [
                {title: "Lead catalog", type: "multiPageComicList", load: async () => {
                    await Network.get("\(base)/lead")
                    return {comics: [{id: "lead", title: "Lead work", cover: "\(base)/lead.png"}], maxPage: 1}
                }},
                {title: "Late catalog", type: "multiPageComicList", load: async () => {
                    await Network.get("\(base)/strip")
                    return {comics: [{id: "strip", title: "Late work", cover: "\(base)/strip.png"}], maxPage: 1}
                }}
            ]
        }
        """
        let source = try await library.install(script: script, origin: "fixture")
        guard library.sources == [source], source.isComic, source.enabled, source.key == "columnprobe",
              source.name == "Column Probe" else { throw CocoaError(.fileReadCorruptFile) }
    }

    func inspect() -> String {
        let ids = home.visible.map(\.id)
        let file = profiles.activeDirectory.appending(path: "home-layout.json")
        guard defaults.data(forKey: "homeBlocksV2") == original, !FileManager.default.fileExists(atPath: file.path),
              home.lastError == nil, library.sources.count == 1 else { return "state changed" }
        let phase: String
        switch ids {
        case ["template:favorites"]: phase = "local"
        case ["source:columnprobe#1", "template:favorites"]: phase = "presented"
        default: return "unexpected columns"
        }
        return phase
    }

    func cleanup() throws {
        magpie.retire()
        defaults.removePersistentDomain(forName: root.lastPathComponent)
        try FileManager.default.removeItem(at: root)
        guard !FileManager.default.fileExists(atPath: root.path),
              defaults.persistentDomain(forName: root.lastPathComponent)?.isEmpty != false else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
#endif
