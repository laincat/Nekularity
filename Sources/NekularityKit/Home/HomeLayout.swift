import Foundation
import Observation

/// What the home screen shows, and in what order.
///
/// A block is either one of the app's own lists or **a section a source
/// provides** — a source's recommendations, its ranking, its own favourites.
/// That is the difference between a home screen of local records and a home
/// screen that reads what the installed plugins can offer.
public struct HomeBlock: Codable, Sendable, Hashable, Identifiable {
    /// A list the app builds itself.
    public enum Template: String, Codable, Sendable, CaseIterable, Identifiable {
        case history
        case favorites
        case continueWatching
        case upcoming
        case localComics
        case searches
        case downloads
        case localVideos
        case videoSources

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .history: "继续阅读"
            case .favorites: "收藏"
            case .continueWatching: "继续观看"
            case .upcoming: "即将播出"
            case .localComics: "本地漫画"
            case .searches: "最近搜索"
            case .downloads: "已下载"
            case .localVideos: "本机视频"
            case .videoSources: "视频源"
            }
        }

        public var symbol: String {
            switch self {
            case .history: "book"
            case .favorites: "heart"
            case .continueWatching: "play.rectangle.fill"
            case .upcoming: "calendar.badge.clock"
            case .localComics: "folder"
            case .searches: "magnifyingglass"
            case .downloads: "arrow.down.circle"
            case .localVideos: "play.rectangle"
            case .videoSources: "antenna.radiowaves.left.and.right"
            }
        }

        /// How wide a block wants to be. A strip of covers is unreadable at half
        /// a phone, so it takes the full width; the small counters pair up.
        public var isWide: Bool {
            switch self {
            case .history, .searches, .continueWatching, .upcoming, .localComics: true
            case .favorites, .downloads, .localVideos, .videoSources: false
            }
        }
    }

    /// A browse page a source declares, such as "推荐" or "排行".
    ///
    /// `index` is the page's position in the source's own list: the title alone
    /// is not stable across versions of a source, the position is what Core's
    /// `explore` call takes.
    public struct SourceRef: Codable, Sendable, Hashable {
        public var key: String
        public var sourceName: String
        public var index: Int
        public var title: String

        public init(key: String, sourceName: String, index: Int, title: String) {
            self.key = key
            self.sourceName = sourceName
            self.index = index
            self.title = title
        }
    }

    public enum Kind: Codable, Sendable, Hashable {
        case template(Template)
        case source(SourceRef)
    }

    public var kind: Kind
    public var enabled: Bool
    /// How many columns this block spans, when the user has said. `nil` means the
    /// template's own preference, so a block added later still gets a sensible width
    /// instead of whatever the last resize happened to be.
    public var columns: Int?

    public var id: String {
        switch kind {
        case .template(let template): "template:\(template.rawValue)"
        case .source(let ref): "source:\(ref.key)#\(ref.index)"
        }
    }

    public var title: String {
        switch kind {
        case .template(let template): template.title
        case .source(let ref): ref.title
        }
    }

    public var subtitle: String? {
        switch kind {
        case .template: nil
        case .source(let ref): ref.sourceName
        }
    }

    public var symbol: String {
        switch kind {
        case .template(let template): template.symbol
        case .source: "square.stack"
        }
    }

    public var isWide: Bool {
        switch kind {
        case .template(let template): template.isWide
        case .source: true
        }
    }

    public init(template: Template, enabled: Bool = true, columns: Int? = nil) {
        kind = .template(template)
        self.enabled = enabled
        self.columns = columns
    }

    public init(source ref: SourceRef, enabled: Bool = true, columns: Int? = nil) {
        kind = .source(ref)
        self.enabled = enabled
        self.columns = columns
    }

    /// The width this block is drawn at, clamped to what the grid can show.
    public var span: Int { min(2, max(1, columns ?? (isWide ? 2 : 1))) }
}

/// How many columns the home board has at a given width.
///
/// The question is the width available, not the device: folding, split view and Stage
/// Manager all change it, and a model name does not. Two columns on a screen close to
/// tablet width leaves it looking empty and stretches every card too tall.
public enum HomeGrid {
    public static func columns(forWidth width: Double) -> Int {
        switch width {
        case ..<560: 2
        case ..<900: 3
        default: 4
        }
    }

    /// Finds the contiguous columns with the lowest available top edge.
    public static func startColumn(heights: [Double], span: Int) -> Int {
        guard !heights.isEmpty else { return 0 }
        let count = min(max(span, 1), heights.count)
        return (0...(heights.count - count)).min {
            heights[$0..<($0 + count)].max()! < heights[$1..<($1 + count)].max()!
        } ?? 0
    }
}

/// The block arrangement, kept across launches.
@MainActor
@Observable
public final class HomeLayout {
    public private(set) var blocks: [HomeBlock]
    private let defaults: UserDefaults?
    private let file: URL?
    @ObservationIgnored private weak var profiles: ProfileStore?
    private let readable: Bool
    public private(set) var lastError: String?

    // Only the newest opening can write to a directory, even after A → B → A.
    // The registry holds weak references and no profile contents.
    private struct Writer { weak var owner: HomeLayout? }
    private static var writers: [URL: Writer] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        file = nil
        readable = true
        blocks = defaults.data(forKey: "homeBlocksV2").flatMap(Self.decode) ?? Self.shipped
    }

    /// While building a switch the active directory still points to the old
    /// profile. Read the candidate now and check active ownership at commit.
    public init(directory: URL, profiles: ProfileStore) {
        let url = Self.location(directory)
        defaults = nil
        file = url
        self.profiles = profiles
        let saved = (try? Data(contentsOf: url)).flatMap(Self.decode)
        readable = saved != nil || !FileManager.default.fileExists(atPath: url.path)
        blocks = saved ?? Self.shipped
        if !readable { lastError = "首页布局无法读取，已保留原文件。" }
        Self.writers = Self.writers.filter { $0.value.owner != nil }
        Self.writers[url] = Writer(owner: self)
    }

    private static var shipped: [HomeBlock] { HomeBlock.Template.allCases.map { HomeBlock(template: $0) } }
    private static func location(_ root: URL) -> URL { root.appending(path: "home-layout.json").standardizedFileURL }

    public var visible: [HomeBlock] { blocks.filter(\.enabled) }

    /// Moves the blocks at `from` so they land before `to`.
    ///
    /// Written out rather than taken from SwiftUI's `move(fromOffsets:toOffset:)`:
    /// the kit has no SwiftUI, and a test target linking only the kit failed to
    /// resolve that symbol.
    public func move(from: IndexSet, to: Int) {
        let moving = from.sorted().compactMap { index in
            blocks.indices.contains(index) ? blocks[index] : nil
        }
        guard !moving.isEmpty else { return }
        let removed = from.sorted().reversed().compactMap { index in
            blocks.indices.contains(index) ? index : nil
        }
        var next = blocks
        for index in removed { next.remove(at: index) }
        let destination = max(0, min(next.count, to - from.filter { $0 < to }.count))
        next.insert(contentsOf: moving, at: destination)
        save(next)
    }

    public func move(_ block: HomeBlock, by delta: Int) {
        guard let index = blocks.firstIndex(where: { $0.id == block.id }) else { return }
        let target = index + delta
        guard blocks.indices.contains(target) else { return }
        move(from: IndexSet(integer: index), to: delta > 0 ? target + 1 : target)
    }

    /// Sets how many columns a block spans. `nil` restores its own preference.
    public func setColumns(_ block: HomeBlock, _ columns: Int?) {
        guard let index = blocks.firstIndex(where: { $0.id == block.id }) else { return }
        var next = blocks
        next[index].columns = columns.map { min(2, max(1, $0)) }
        save(next)
    }

    /// Puts the block with `id` where the block with `before` sits, which is what a
    /// drop onto that card means. Dropping a block on itself changes nothing.
    public func moveBlock(_ id: String, before other: String) {
        guard id != other,
              let from = blocks.firstIndex(where: { $0.id == id }),
              let to = blocks.firstIndex(where: { $0.id == other }) else { return }
        var next = blocks
        let block = next.remove(at: from)
        let target = from < to ? to - 1 : to
        next.insert(block, at: max(0, min(next.count, target)))
        save(next)
    }

    /// Puts a block at the end, for a drop past the last card.
    public func moveBlockToEnd(_ id: String) {
        guard let from = blocks.firstIndex(where: { $0.id == id }) else { return }
        var next = blocks
        let block = next.remove(at: from)
        next.append(block)
        save(next)
    }

    public func toggle(_ template: HomeBlock.Template) {
        setEnabled(template, !(blocks.first { $0.id == "template:\(template.rawValue)" }?.enabled ?? false))
    }

    /// Hides or shows a block by identity, whatever kind it is.
    public func setEnabled(_ block: HomeBlock, _ on: Bool) {
        guard let index = blocks.firstIndex(where: { $0.id == block.id }) else { return }
        var next = blocks
        next[index].enabled = on
        save(next)
    }

    public func setEnabled(_ template: HomeBlock.Template, _ on: Bool) {
        let id = "template:\(template.rawValue)"
        if let block = blocks.first(where: { $0.id == id }) {
            setEnabled(block, on)
        } else {
            save(blocks + [HomeBlock(template: template, enabled: on)])
        }
    }

    /// Adds a source section. Adding the same section twice is a no-op rather
    /// than two identical cards.
    public func add(_ ref: HomeBlock.SourceRef) {
        let block = HomeBlock(source: ref)
        guard !blocks.contains(where: { $0.id == block.id }) else { return }
        save(blocks + [block])
    }

    public func remove(_ block: HomeBlock) {
        save(blocks.filter { $0.id != block.id })
    }

    /// Back to the shipped arrangement.
    public func reset() {
        save(Self.shipped)
    }

    private func save(_ next: [HomeBlock]) {
        guard readable else { return }
        do {
            let data = try JSONEncoder().encode(next)
            if let file {
                guard Self.writers[file]?.owner === self, let profiles,
                      Self.location(profiles.activeDirectory) == file, !profiles.recoveryRequired else { return }
                try FileManager.default.createDirectory(at: profiles.activeDirectory, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } else {
                defaults?.set(data, forKey: "homeBlocksV2")
            }
            blocks = next
            lastError = nil
        } catch { lastError = "首页布局未能保存，请重试。" }
    }

    nonisolated private static func decode(_ data: Data) -> [HomeBlock]? {
        guard let saved = try? JSONDecoder().decode([HomeBlock].self, from: data) else { return nil }
        // A template removed in a later version must not resurrect, and a new one
        // must appear; source sections are the user's and are kept as they are.
        var out: [HomeBlock] = []
        var seen = Set<String>()
        for block in saved where !seen.contains(block.id) {
            seen.insert(block.id)
            out.append(block)
        }
        for template in HomeBlock.Template.allCases
        where !seen.contains("template:\(template.rawValue)") {
            out.append(HomeBlock(template: template))
        }
        return out
    }
}
