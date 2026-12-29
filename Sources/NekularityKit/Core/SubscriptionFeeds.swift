import Foundation

/// One of the up to three address lists a reader can subscribe to.
///
/// A publication may split its sources into tracks: a curated main list, a wider
/// extended list, and maintained replacements published as MOD entries. This
/// client knows the three tracks and their order; which addresses fill them is
/// the reader's choice, so nothing here names a particular publication.
public enum SubscriptionLane: String, Codable, Sendable, Hashable, CaseIterable, Identifiable {
    case main
    case extended
    case mod

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .main: "主订阅"
        case .extended: "扩展"
        case .mod: "MOD"
        }
    }

    /// Lower wins when the same key is listed in more than one track.
    public var priority: Int {
        switch self {
        case .main: 0
        case .extended: 1
        case .mod: 2
        }
    }

    /// A MOD entry is a third-party maintained replacement of another source, so
    /// it is installed only when the reader says so.
    public var isOptIn: Bool { self == .mod }
}

/// What kind of plugin a subscription lists.
///
/// The two documents do not share a shape: a comic index is a bare JSON array
/// (Venera and vensrc), a video index is an object with `$schema: vcvideo/1`.
/// Installing a video entry into the comic list would put a source the comic
/// screens cannot drive next to the ones they can, so the kind travels with
/// every row and decides which plugin type Core is asked for.
public enum SubscriptionKind: String, Codable, Sendable, Hashable, CaseIterable, Identifiable {
    case comic
    case video

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .comic: "漫画源"
        case .video: "视频源"
        }
    }
}

/// One address the reader typed for one track.
public struct SubscriptionFeed: Sendable, Hashable, Identifiable {
    public var lane: SubscriptionLane
    /// Comic unless the address is a video list.
    public var kind: SubscriptionKind
    /// The address as typed; empty means the reader left this track out.
    public var address: String

    public var id: String { lane.rawValue + "/" + kind.rawValue }

    public init(lane: SubscriptionLane, address: String, kind: SubscriptionKind = .comic) {
        self.lane = lane
        self.kind = kind
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isEmpty: Bool { address.isEmpty }

    /// Where to fetch, or nil when what was typed is not an http(s) address with
    /// a host — a typo should say so instead of being fetched.
    public var url: URL? {
        guard !isEmpty, let url = URL(string: address),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil else { return nil }
        return url
    }
}

/// What a fetched document turned out to be.
public enum SubscriptionDocument: Sendable, Hashable {
    /// A bare JSON array of comic entries.
    case comics
    /// A `vcvideo/1` object, or an array whose entries declare a video kind.
    case video
    /// Something this screen cannot read, and why.
    case unsupported(String)

    /// Decides from the text alone, before any fetch of an installable body.
    ///
    /// `$schema` is checked first because it is the one signal a video index is
    /// required to carry; the array form is recognised from its entries' `kind`,
    /// which is what a collection-shaped list declares.
    public static func classify(_ text: String) -> SubscriptionDocument {
        guard let parsed = try? JSONValue.parse(text) else { return .unsupported("不是 JSON") }
        if case .array(let items) = parsed {
            let kinds = items.compactMap { $0["kind"]?.stringValue?.lowercased() }
            if kinds.contains(where: { $0 == "video-source" || $0 == "video-js" }) { return .video }
            if kinds.contains(where: { $0 == "novel-source" || $0 == "novel-js" }) {
                return .unsupported("这是小说源清单，本页只认漫画索引和 vcvideo")
            }
            return .comics
        }
        if let schema = parsed["$schema"]?.stringValue {
            if schema == VideoIndex.schema { return .video }
            return .unsupported("$schema 是 \(schema)，本页认的是 \(VideoIndex.schema) 或漫画索引数组")
        }
        return .unsupported("既不是 JSON 数组也不是 vcvideo 文档")
    }
}

/// Every track's entries, merged and compared with the installed sources.
public struct SubscriptionListing: Sendable, Hashable {
    /// What one address yielded, so a broken one can be reported without hiding
    /// the others.
    public struct Document: Sendable, Hashable, Identifiable {
        public var lane: SubscriptionLane
        public var kind: SubscriptionKind
        public var address: String
        /// Zero-based position among the addresses read; the interface numbers
        /// it from one.
        public var position: Int
        /// Entries Core accepted, 0 when the document could not be read.
        public var count: Int
        /// Why the whole document could not be read; nil when it parsed.
        public var failure: String?

        public var id: Int { position }
        public var isBroken: Bool { failure != nil }
    }

    public struct Row: Sendable, Hashable, Identifiable {
        public var name: String
        public var key: String
        public var version: String
        public var url: String
        public var description: String?
        /// A comic entry's declared floor; for a video entry, the index's
        /// `minCoreVersion`. Shown, not enforced: Core refuses what it cannot run.
        public var minAppVersion: String?
        /// "new", "update", "installed", "other", "conflict" (a source with this
        /// key is installed as another plugin type) or "too-new".
        public var status: String
        public var installedVersion: String?
        public var kind: SubscriptionKind
        /// The plugin type Core is asked for: "comic", "video-js", "kazumi-rule"…
        /// Empty when this client has no way to install the entry.
        public var pluginType: String
        /// The index's digest for the body, when it declares one.
        public var sha256: String?
        /// The track this row survived merging from.
        public var lane: SubscriptionLane
        /// The source runs on its own instance; the address in the list is only
        /// an example.
        public var selfHosted: Bool
        /// The document this row came from, so an install records the right origin.
        public var indexURL: String

        public var id: String { key }

        public var entry: IndexEntry {
            IndexEntry(name: name, key: key, version: version, url: url, description: description,
                       minAppVersion: minAppVersion)
        }

        /// There is a script to fetch and a reason to fetch it.
        public var isInstallable: Bool { (status == "new" || status == "update") && !pluginType.isEmpty }

        /// A checkbox may offer this row. A self-hosted source never installs by
        /// itself: its listed address is an example instance, so only a reader who
        /// knows their own can add it.
        public var allowsPreselection: Bool { isInstallable && !selfHosted }

        /// Checked when the list appears: everything but MOD, which is picked on
        /// purpose.
        public var isPreselected: Bool { allowsPreselection && !lane.isOptIn }
    }

    /// One entry — or one whole document — that could not be read.
    public struct Problem: Sendable, Hashable, Identifiable {
        /// Zero-based document position.
        public var position: Int
        public var lane: SubscriptionLane
        public var kind: SubscriptionKind
        /// Zero-based entry position inside the document; nil when the whole
        /// document failed.
        public var item: Int?
        public var key: String?
        public var reason: String

        public var id: String { "\(position)-\(item.map(String.init) ?? "doc")-\(key ?? "")" }

        /// "第 1 份（主订阅）、第 3 项(abc)：…"
        public var message: String {
            var text = "第 \(position + 1) 份（\(lane.title)\(kind == .video ? " · 视频" : "")）"
            if let item { text += "、第 \(item + 1) 项" }
            if let key, !key.isEmpty { text += "(\(key))" }
            return text + "：\(reason)"
        }
    }

    /// Rows of one track and one kind, for a grouped list.
    public struct Group: Sendable, Hashable, Identifiable {
        public var lane: SubscriptionLane
        public var kind: SubscriptionKind
        public var rows: [Row]

        public var id: String { lane.rawValue + "/" + kind.rawValue }

        public var title: String {
            kind == .video ? "\(lane.title) · 视频源（\(rows.count)）" : "\(lane.title)（\(rows.count)）"
        }
    }

    public var rows: [Row]
    public var problems: [Problem]
    public var documents: [Document]

    public init(rows: [Row] = [], problems: [Problem] = [], documents: [Document] = []) {
        self.rows = rows
        self.problems = problems
        self.documents = documents
    }

    /// The keys a freshly loaded list starts with checked.
    public var preselected: Set<String> { Set(rows.filter(\.isPreselected).map(\.key)) }

    public var isEmpty: Bool { rows.isEmpty && problems.isEmpty && documents.isEmpty }

    /// Tracks that have rows, in priority order, for a grouped list.
    public var lanes: [SubscriptionLane] {
        SubscriptionLane.allCases.filter { lane in rows.contains { $0.lane == lane } }
    }

    /// The sections a list is drawn in: each track's comics, then its videos.
    public var groups: [Group] {
        SubscriptionLane.allCases.flatMap { lane in
            SubscriptionKind.allCases.compactMap { kind -> Group? in
                let groupRows = rows.filter { $0.lane == lane && $0.kind == kind }
                return groupRows.isEmpty ? nil : Group(lane: lane, kind: kind, rows: groupRows)
            }
        }
    }

    public func rows(in lane: SubscriptionLane, kind: SubscriptionKind? = nil) -> [Row] {
        rows.filter { $0.lane == lane && (kind == nil || $0.kind == kind) }
    }
}

/// Reads 1–4 index addresses and merges them into one listing.
///
/// Each address is fetched and parsed on its own, so one unreachable address or
/// one broken document still leaves the others usable. Core does the parsing and
/// the comparison with what is installed; the three calls are injected so this
/// can be tested without a network or a runtime.
public struct SubscriptionIndexLoader: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data
    /// Core's `compareComicIndex`.
    public typealias Compare = @Sendable (String, URL) async throws -> ComicIndex
    /// Core's `parseVideoIndex`.
    public typealias ParseVideo = @Sendable (String, URL) async throws -> VideoIndex

    private let fetch: Fetch
    private let compare: Compare
    private let parseVideo: ParseVideo

    public init(fetch: @escaping Fetch, compare: @escaping Compare, parseVideo: @escaping ParseVideo) {
        self.fetch = fetch
        self.compare = compare
        self.parseVideo = parseVideo
    }

    /// `installed` decides a video entry's status, because Core has no
    /// comparison for a vcvideo index — only for a comic one.
    public func load(_ feeds: [SubscriptionFeed], installed: [PluginRecord] = []) async -> SubscriptionListing {
        let result = await read(feeds, installed: installed)
        return result.listing
    }

    /// Preserve the position even when two tracks use the same URL. Failed
    /// documents retain only their display error. Video metadata was already parsed.
    enum Document: Sendable {
        case comic(String, [String: Bool])
        case video([VideoIndex.Plugin], [String: Bool], [SubscriptionListing.Problem])
        case failed(String)
    }

    func read(_ feeds: [SubscriptionFeed], installed: [PluginRecord], replay: [Int: Document]? = nil)
        async -> (listing: SubscriptionListing, snapshot: [Int: Document]) {
        var snapshot: [Int: Document] = [:]
        var comics: [(feed: SubscriptionFeed, index: ComicIndex, selfHosted: [String: Bool])] = []
        var videos: [(feed: SubscriptionFeed, plugins: [VideoIndex.Plugin], selfHosted: [String: Bool])] = []
        var documents: [SubscriptionListing.Document] = []
        var problems: [SubscriptionListing.Problem] = []

        for (position, feed) in feeds.enumerated() where !feed.isEmpty {
            if Task.isCancelled { break }
            func fail(_ reason: String) {
                snapshot[position] = .failed(reason)
                documents.append(SubscriptionListing.Document(lane: feed.lane, kind: feed.kind, address: feed.address,
                                                             position: position, count: 0, failure: reason))
                problems.append(SubscriptionListing.Problem(position: position, lane: feed.lane, kind: feed.kind,
                                                           item: nil, key: nil, reason: reason))
            }
            guard let url = feed.url else {
                fail("不是 http 或 https 地址")
                continue
            }
            do {
                let document: Document
                if let replay {
                    // A missing slot must never fall back to a network request.
                    guard let cached = replay[position] else { throw CoreError("请重新读取订阅") }
                    document = cached
                } else {
                    let data = try await fetch(url)
                    try Task.checkCancellation()
                    guard data.count <= 4 << 20 else { throw CoreError("订阅文件超过 4 MiB") }
                    guard let text = String(data: data, encoding: .utf8) else {
                        throw CoreError("\(url.lastPathComponent) 不是 UTF-8 文本")
                    }
                    switch SubscriptionDocument.classify(text) {
                    case .unsupported(let reason): document = .failed(reason)
                    case .comics: document = .comic(text, Self.selfHostedEntries(text))
                    case .video:
                        let found = try await Self.videoPlugins(text, url: url, parseVideo: parseVideo)
                        let issues = found.problems.map { problem in
                            SubscriptionListing.Problem(position: position, lane: feed.lane, kind: .video,
                                                        item: problem.item, key: problem.key, reason: problem.reason)
                        }
                        document = .video(found.plugins, Self.selfHostedEntries(text), issues)
                    }
                }
                snapshot[position] = document
                switch document {
                case .failed(let reason): fail(reason)
                case .comic(let text, let flags):
                    let index = try await compare(text, url)
                    documents.append(SubscriptionListing.Document(lane: feed.lane, kind: .comic, address: feed.address,
                                                                 position: position, count: index.rows.count,
                                                                 failure: nil))
                    for problem in index.problems ?? [] {
                        problems.append(SubscriptionListing.Problem(position: position, lane: feed.lane, kind: .comic,
                                                                   item: problem.index, key: problem.key,
                                                                   reason: problem.reason))
                    }
                    comics.append((feed, index, flags))
                case .video(let plugins, let flags, let issues):
                    documents.append(SubscriptionListing.Document(lane: feed.lane, kind: .video, address: feed.address,
                                                                 position: position, count: plugins.count, failure: nil))
                    problems.append(contentsOf: issues)
                    videos.append((feed, plugins, flags))
                }
            } catch {
                fail(CoreError.readable(error.localizedDescription))
            }
        }

        let listing = SubscriptionListing(rows: Self.merge(comics: comics, videos: videos, installed: installed),
                                          problems: problems, documents: documents)
        return (listing, snapshot)
    }

    /// One row per (kind, key), taken from the highest-priority track that lists
    /// it. Rows keep their order inside a track, and tracks are stacked main →
    /// extended → MOD.
    ///
    /// Comics and videos are merged separately: the same key can be a comic in
    /// one list and a video in another, and they are different plugins.
    static func merge(comics: [(feed: SubscriptionFeed, index: ComicIndex, selfHosted: [String: Bool])],
                      videos: [(feed: SubscriptionFeed, plugins: [VideoIndex.Plugin], selfHosted: [String: Bool])],
                      installed: [PluginRecord]) -> [SubscriptionListing.Row] {
        var rows: [SubscriptionListing.Row] = []
        var seen: Set<String> = []
        for lane in SubscriptionLane.allCases {
            for document in comics where document.feed.lane == lane {
                for row in document.index.rows {
                    let identity = SubscriptionKind.comic.rawValue + ":" + row.key
                    guard !seen.contains(identity) else { continue }
                    seen.insert(identity)
                    rows.append(SubscriptionListing.Row(
                        name: row.name, key: row.key, version: row.version, url: row.url,
                        description: row.description, minAppVersion: row.minAppVersion,
                        status: row.status, installedVersion: row.installedVersion,
                        kind: .comic, pluginType: PluginRecord.comicType, sha256: nil,
                        lane: lane,
                        selfHosted: document.selfHosted[row.key] ?? false,
                        indexURL: document.feed.url?.absoluteString ?? document.feed.address))
                }
            }
            for document in videos where document.feed.lane == lane {
                for plugin in document.plugins {
                    let identity = SubscriptionKind.video.rawValue + ":" + plugin.key
                    guard !seen.contains(identity) else { continue }
                    seen.insert(identity)
                    let state = Self.videoState(plugin, installed: installed)
                    rows.append(SubscriptionListing.Row(
                        name: plugin.name, key: plugin.key, version: plugin.version, url: plugin.url,
                        description: plugin.description, minAppVersion: plugin.minCoreVersion,
                        status: state.status, installedVersion: state.installedVersion,
                        kind: .video, pluginType: Self.pluginType(forVideoType: plugin.type),
                        sha256: plugin.sha256,
                        lane: lane,
                        selfHosted: document.selfHosted[plugin.key] ?? false,
                        indexURL: document.feed.url?.absoluteString ?? document.feed.address))
                }
            }
        }
        return rows
    }

    /// A video entry's state against what is installed.
    ///
    /// Core compares a comic index for the client; a vcvideo index has no such
    /// call, so the four answers are taken from the installed records here.
    static func videoState(_ plugin: VideoIndex.Plugin, installed: [PluginRecord])
        -> (status: String, installedVersion: String?) {
        guard let record = installed.first(where: { $0.key == plugin.key }) else { return ("new", nil) }
        guard record.type == pluginType(forVideoType: plugin.type) else {
            return ("conflict", record.version)
        }
        return record.version == plugin.version ? ("installed", record.version) : ("update", record.version)
    }

    /// The plugin type Core installs a vcvideo entry as.
    ///
    /// Mirrors Core's `plugin.FromVideoIndex` mapping, which is not exposed over
    /// the bridge: the document says `js`, the registry wants `video-js`.
    static func pluginType(forVideoType type: String) -> String {
        switch type.lowercased() {
        case "js", "video-js", "video-source": PluginRecord.videoJSType
        case "kazumi-rule": PluginRecord.kazumiRuleType
        case "anibaka-rule": "anibaka-rule"
        default: ""
        }
    }

    /// The entries of a video document, whichever of its two shapes it has.
    ///
    /// `vcvideo/1` goes through Core, which validates the whole document and
    /// resolves relative addresses. A bare array keeps only what a video entry
    /// needs, so its problems carry a position like a comic index's do.
    static func videoPlugins(_ text: String, url: URL, parseVideo: ParseVideo) async throws
        -> (plugins: [VideoIndex.Plugin], problems: [(item: Int?, key: String?, reason: String)]) {
        switch SubscriptionDocument.classify(text) {
        case .video:
            if let items = (try? JSONValue.parse(text))?.array {
                var plugins: [VideoIndex.Plugin] = []
                var problems: [(item: Int?, key: String?, reason: String)] = []
                for (position, item) in items.enumerated() {
                    let key = item["key"]?.stringValue ?? ""
                    guard let script = item["url"]?.stringValue, !script.isEmpty,
                          !key.isEmpty, let address = URL(string: script),
                          let scheme = address.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
                        problems.append((position, key.isEmpty ? nil : key, "缺少 key 或 http(s) 脚本地址"))
                        continue
                    }
                    plugins.append(VideoIndex.Plugin(type: item["type"]?.stringValue ?? "js", key: key,
                                                     name: item["name"]?.stringValue ?? key,
                                                     version: item["version"]?.stringValue ?? "",
                                                     url: script,
                                                     sha256: item["sha256"]?.stringValue,
                                                     description: item["description"]?.stringValue))
                }
                return (plugins, problems)
            }
            let index = try await parseVideo(text, url)
            return (index.plugins, [])
        default:
            return ([], [])
        }
    }

    /// Keys whose entry declares `selfHosted: true`.
    ///
    /// Core's comparison keeps only what the client installs, so this one flag is
    /// read from the document itself. Anything that is not a `true` boolean — or
    /// the string "true", which a hand-written list may carry — counts as false.
    static func selfHostedEntries(_ text: String) -> [String: Bool] {
        var items: [JSONValue] = []
        if let array = (try? JSONValue.parse(text))?.array {
            items = array
        } else if let object = try? JSONValue.parse(text) {
            items = object["plugins"]?.array ?? object["entries"]?.array ?? []
        }
        var flags: [String: Bool] = [:]
        for item in items {
            guard let key = item["key"]?.stringValue?.trimmingCharacters(in: .whitespaces),
                  !key.isEmpty else { continue }
            let declared = item["selfHosted"]
            if declared == .bool(true) || declared?.stringValue?.lowercased() == "true" {
                flags[key] = true
            }
        }
        return flags
    }
}
