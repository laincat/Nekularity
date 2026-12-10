import Foundation
import NekularityKit

/// The active profile and the app-wide theme store shared by a scene's screens.
@MainActor
final class AppContext {
    let support: URL
    let themes: ThemeStore
    let profiles: ProfileStore
    let profile: ProfileEnvironment

    var shelf: ShelfStore { profile.shelf }
    var novelShelf: NovelShelfStore { profile.novelShelf }
    var searches: SearchHistoryStore { profile.searches }
    var downloads: DownloadStore { profile.downloads }
    var media: VideoLibraryStore { profile.media }
    var servers: MediaServerStore { profile.servers }
    var local: LocalComicStore { profile.local }
    var glossary: TagGlossaryStore { profile.glossary }
    var home: HomeLayout { profile.home }
    var intros: IntroStore { profile.intros }

    private let ui: (any SourceUI)?
    private var opening: Task<SourceEnvironment, Error>?
    private(set) var sources: SourceEnvironment?
    var library: SourceLibrary? { sources?.library }

    static let defaultSupport = ProfileEnvironment.defaultSupport

    init(support: URL = AppContext.defaultSupport,
         makeUI: (CookieJars, String) -> (any SourceUI)? = { _, _ in nil }) {
        self.support = support
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        themes = ThemeStore(directory: support.appending(path: "Themes", directoryHint: .isDirectory))
        profiles = ProfileStore(support: support)
        try? FileManager.default.createDirectory(at: profiles.activeDirectory, withIntermediateDirectories: true)
        profile = ProfileEnvironment(profiles: profiles)
        ui = makeUI(profile.cookies, SourceEnvironment.userAgent)
    }

    /// Local screens can draw immediately. Source-backed screens await this same startup task.
    func openSources() async throws -> SourceEnvironment {
        if let sources { return sources }
        if let opening { return try await opening.value }
        let task = Task {
            defer { opening = nil }
            let environment = try await SourceEnvironment(profile: profile, ui: ui)
            sources = environment
            return environment
        }
        opening = task
        return try await task.value
    }

    var assembled: [(name: String, detail: String)] {
        [
            ("主题", themes.active.name),
            ("环境", profiles.active.name),
            ("书架", "\(shelf.history.count) 条记录"),
            ("下载", "\(downloads.chapters.count) 章"),
            ("视频库", "\(media.items.count) 部"),
            ("媒体服务器", "\(servers.servers.count) 台"),
            ("本地漫画", "\(local.comics.count) 部"),
        ]
    }
}
