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

/// One address the reader typed for one track.
public struct SubscriptionFeed: Sendable, Hashable, Identifiable {
    public var lane: SubscriptionLane
    /// The address as typed; empty means the reader left this track out.
    public var address: String

    public var id: String { lane.rawValue }

    public init(lane: SubscriptionLane, address: String) {
        self.lane = lane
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

/// Every track's entries, merged and compared with the installed sources.
public struct SubscriptionListing: Sendable, Hashable {
    /// What one address yielded, so a broken one can be reported without hiding
    /// the others.
    public struct Document: Sendable, Hashable, Identifiable {
        public var lane: SubscriptionLane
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
        public var minAppVersion: String?
        /// "new", "update", "installed", "other" or "too-new", as Core reports it.
        public var status: String
        public var installedVersion: String?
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
        public var isInstallable: Bool { status == "new" || status == "update" }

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
        /// Zero-based entry position inside the document; nil when the whole
        /// document failed.
        public var item: Int?
        public var key: String?
        public var reason: String

        public var id: String { "\(position)-\(item.map(String.init) ?? "doc")-\(key ?? "")" }

        /// "第 1 份（主订阅）、第 3 项(abc)：…"
        public var message: String {
            var text = "第 \(position + 1) 份（\(lane.title)）"
            if let item { text += "、第 \(item + 1) 项" }
            if let key, !key.isEmpty { text += "(\(key))" }
            return text + "：\(reason)"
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

    /// The tracks that have rows, in priority order, for a grouped list.
    public var lanes: [SubscriptionLane] {
        SubscriptionLane.allCases.filter { lane in rows.contains { $0.lane == lane } }
    }

    public func rows(in lane: SubscriptionLane) -> [Row] { rows.filter { $0.lane == lane } }
}

/// Reads 1–3 index addresses and merges them into one listing.
///
/// Each address is fetched and parsed on its own, so one unreachable address or
/// one broken document still leaves the others usable. Core does the parsing and
/// the comparison with what is installed; the two are injected so this can be
/// tested without a network or a runtime.
public struct SubscriptionIndexLoader: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data
    public typealias Compare = @Sendable (String, URL) async throws -> ComicIndex

    private let fetch: Fetch
    private let compare: Compare

    public init(fetch: @escaping Fetch, compare: @escaping Compare) {
        self.fetch = fetch
        self.compare = compare
    }

    public func load(_ feeds: [SubscriptionFeed]) async -> SubscriptionListing {
        var read: [(feed: SubscriptionFeed, index: ComicIndex, selfHosted: [String: Bool])] = []
        var documents: [SubscriptionListing.Document] = []
        var problems: [SubscriptionListing.Problem] = []

        for (position, feed) in feeds.enumerated() where !feed.isEmpty {
            guard let url = feed.url else {
                let reason = "不是 http 或 https 地址"
                documents.append(SubscriptionListing.Document(lane: feed.lane, address: feed.address,
                                                             position: position, count: 0, failure: reason))
                problems.append(SubscriptionListing.Problem(position: position, lane: feed.lane,
                                                           item: nil, key: nil, reason: reason))
                continue
            }
            do {
                let data = try await fetch(url)
                guard let text = String(data: data, encoding: .utf8) else {
                    throw CoreError("\(url.lastPathComponent) 不是 UTF-8 文本")
                }
                let index = try await compare(text, url)
                documents.append(SubscriptionListing.Document(lane: feed.lane, address: feed.address,
                                                             position: position, count: index.rows.count,
                                                             failure: nil))
                for problem in index.problems ?? [] {
                    problems.append(SubscriptionListing.Problem(position: position, lane: feed.lane,
                                                               item: problem.index, key: problem.key,
                                                               reason: problem.reason))
                }
                read.append((feed, index, Self.selfHostedEntries(text)))
            } catch {
                let reason = CoreError.readable(error.localizedDescription)
                documents.append(SubscriptionListing.Document(lane: feed.lane, address: feed.address,
                                                             position: position, count: 0, failure: reason))
                problems.append(SubscriptionListing.Problem(position: position, lane: feed.lane,
                                                           item: nil, key: nil, reason: reason))
            }
        }

        return SubscriptionListing(rows: Self.merge(read), problems: problems, documents: documents)
    }

    /// One row per key, taken from the highest-priority track that lists it.
    /// Rows keep their order inside a track, and tracks are stacked main →
    /// extended → MOD.
    static func merge(_ read: [(feed: SubscriptionFeed, index: ComicIndex, selfHosted: [String: Bool])])
        -> [SubscriptionListing.Row] {
        var rows: [SubscriptionListing.Row] = []
        var seen: Set<String> = []
        for lane in SubscriptionLane.allCases {
            for document in read where document.feed.lane == lane {
                for row in document.index.rows where !seen.contains(row.key) {
                    seen.insert(row.key)
                    rows.append(SubscriptionListing.Row(
                        name: row.name, key: row.key, version: row.version, url: row.url,
                        description: row.description, minAppVersion: row.minAppVersion,
                        status: row.status, installedVersion: row.installedVersion,
                        lane: lane,
                        selfHosted: document.selfHosted[row.key] ?? false,
                        indexURL: document.feed.url?.absoluteString ?? document.feed.address))
                }
            }
        }
        return rows
    }

    /// Keys whose entry declares `selfHosted: true`.
    ///
    /// Core's comparison keeps only what the client installs, so this one flag is
    /// read from the document itself. Anything that is not a `true` boolean — or
    /// the string "true", which a hand-written list may carry — counts as false.
    static func selfHostedEntries(_ text: String) -> [String: Bool] {
        guard let items = (try? JSONValue.parse(text))?.array else { return [:] }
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
