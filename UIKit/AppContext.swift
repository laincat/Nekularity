import Foundation
import NekularityKit

/// Everything a UIKit screen needs from the kit, assembled once and handed down.
///
/// SwiftUI reads these stores out of the environment. That mechanism belongs to
/// SwiftUI, so this shell carries one context in each screen's initialiser
/// instead: no screen reaches for a global, and a test can hand a screen a context
/// rooted somewhere else.
///
/// The support directory is the one the SwiftUI app uses as well. The two shells
/// are two apps during the migration, so their containers are separate anyway —
/// but the paths inside them are the same, which is what lets the same theme,
/// shelf file and settings follow a screen across.
///
/// The Core-backed part of the graph (`library`, `images`, `prompts`, `magpie`,
/// `services`, `metadata`, `bangumi`) is *not* built here yet, on purpose. Building
/// it means a second copy of the transport, cookie-jar, keychain and Magpie wiring
/// that `AppModel.start()` already contains, and a second copy of that wiring is
/// exactly how two shells end up reading different cookie partitions — the failure
/// this repository has already paid for once. Those properties are declared so the
/// surface is fixed; P1 lifts the graph into one place and fills them in. Nothing
/// P0 draws needs a source, so nothing here is missing at run time.
@MainActor
final class AppContext {
    let support: URL
    let themes: ThemeStore
    /// Reading history and favourites.
    let shelf: ShelfStore
    /// Novel bookshelf entries and chapter reading progress.
    let novelShelf: NovelShelfStore
    /// Keywords the reader searched for.
    let searches: SearchHistoryStore
    let downloads: DownloadStore
    let media: VideoLibraryStore
    let servers: MediaServerStore
    /// Comics imported from this device.
    let local: LocalComicStore
    /// Chinese names for the English tags sources report.
    let glossary: TagGlossaryStore
    let home: HomeLayout
    let intros: IntroStore
    /// The signed-in environment this graph belongs to.
    let profiles: ProfileStore

    /// Filled by P1: a `SourceLibrary` needs a `CoreClient`, and Core is built
    /// asynchronously from the active profile's store.
    private(set) var library: SourceLibrary?

    /// The support directory both shells use, so a screen that moves over finds
    /// the same files.
    static let defaultSupport = URL.applicationSupportDirectory
        .appending(path: "Nekularity", directoryHint: .isDirectory)

    init(support: URL = AppContext.defaultSupport) {
        self.support = support
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // A look is not an account, so the themes stay at the root while everything
        // an environment owns lives under that environment's own directory.
        themes = ThemeStore(directory: support.appending(path: "Themes", directoryHint: .isDirectory))
        let profiles = ProfileStore(support: support)
        self.profiles = profiles
        let root = profiles.activeDirectory
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        shelf = ShelfStore(directory: root)
        novelShelf = NovelShelfStore(directory: root)
        searches = SearchHistoryStore(directory: root)
        // Downloads are asked before the network, so a kept chapter opens with no
        // connection at all.
        downloads = DownloadStore(root: root.appending(path: "Downloads", directoryHint: .isDirectory))
        media = VideoLibraryStore(directory: root.appending(path: "Media", directoryHint: .isDirectory))
        servers = MediaServerStore(
            directory: root,
            tokens: KeychainMediaTokenStore(service: profiles.keychainService(for: profiles.activeID) + ".media"))
        local = LocalComicStore(directory: root)
        glossary = TagGlossaryStore(directory: root)
        home = HomeLayout()
        intros = IntroStore(directory: root)
    }

    /// The stores this shell actually assembled, named for the home screen.
    ///
    /// A count is a cheap way for a person to see that the container is not empty
    /// and that the kit answered — a placeholder screen that only says "hello"
    /// would not tell anyone whether the wiring works.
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
