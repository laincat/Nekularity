import Foundation

public enum TideHomeLayout: Int, CaseIterable, Hashable, Sendable {
    case poster = 1, deck, waterfall, comic, timeline, magazine, film, calendar
    case spine, ring, album, wall, index, board

    public var number: String { rawValue < 10 ? "0\(rawValue)" : "\(rawValue)" }

    public var title: String {
        switch self {
        case .poster: "电影海报"
        case .deck: "立体叠片"
        case .waterfall: "瀑布流"
        case .comic: "漫画分镜"
        case .timeline: "更新时刻"
        case .magazine: "杂志特刊"
        case .film: "横向胶片"
        case .calendar: "更新日历"
        case .spine: "书脊长廊"
        case .ring: "环形封面廊"
        case .album: "精装画册"
        case .wall: "悬浮留影墙"
        case .index: "极简索引"
        case .board: "连载看板"
        }
    }
}

public enum TideHomeSource: Hashable, Sendable {
    case plugin(TidePageWork.Kind, String)
    case server(String)

    public init(_ work: TidePageWork) {
        if let id = work.serverID, !id.isEmpty { self = .server(id) }
        else { self = .plugin(work.kind, work.sourceKey) }
    }

    public var key: String {
        switch self {
        case .plugin(_, let key), .server(let key): key
        }
    }
}

public struct TideHomeFilter: Hashable, Sendable {
    public enum Collection: CaseIterable, Hashable, Sendable { case all, favorites, recent, following }
    public var kind: TidePageWork.Kind?
    public var source: TideHomeSource?
    public var collection: Collection = .all

    public init(kind: TidePageWork.Kind? = nil, source: TideHomeSource? = nil,
                collection: Collection = .all) {
        self.kind = kind
        self.source = source
        self.collection = collection
    }

    public func contains(_ work: TidePageWork) -> Bool {
        guard kind == nil || kind == work.kind, source == nil || source == TideHomeSource(work) else { return false }
        switch collection {
        case .all: return true
        case .favorites: return work.isFavorite
        case .recent: return work.updatedAt > 0
        case .following: return work.isFollowing
        }
    }
}

/// Local, committed works shared by the layout and search tools. Counts apply to
/// this library only, and a failed input can leave visible rows without a total.
public struct TideHomeSnapshot: Sendable, Equatable {
    public let catalog: TidePageCatalog
    public let sourceNames: [TideHomeSource: String]
    private let measuredProgress: Set<String>
    private let chapterNotices: [TideHomeWorkIdentity: TideHomeChapterNotice]?
    private let alphabeticIndex: [TideHomeIndexRow]
    private let progressIndex: [TideHomeIndexRow]

    public init(catalog: TidePageCatalog, sourceNames: [TideHomeSource: String] = [:],
                measuredProgress: Set<String> = [],
                chapterNotices: [TideHomeWorkIdentity: TideHomeChapterNotice]? = nil) {
        self.catalog = catalog
        self.sourceNames = sourceNames
        self.measuredProgress = measuredProgress
        self.chapterNotices = chapterNotices
        let alphabetic = catalog.works.map { TideHomeIndexRow(work: $0, initial: Self.indexInitial($0.title)) }
            .sorted {
                if $0.initial != $1.initial { return $0.initial < $1.initial }
                let order = $0.work.title.localizedStandardCompare($1.work.title)
                return order == .orderedSame ? $0.work.id < $1.work.id : order == .orderedAscending
            }
        self.alphabeticIndex = alphabetic
        self.progressIndex = alphabetic.sorted {
            let lhs = measuredProgress.contains($0.work.id) ? $0.work.progress : -1
            let rhs = measuredProgress.contains($1.work.id) ? $1.work.progress : -1
            return lhs > rhs
        }
    }

    public func sourceName(_ work: TidePageWork) -> String { sourceName(TideHomeSource(work)) }

    public func sourceName(_ source: TideHomeSource) -> String {
        sourceNames[source] ?? source.key
    }

    public func progress(_ work: TidePageWork) -> Double? {
        measuredProgress.contains(work.id) ? work.progress : nil
    }

    public func hasUnavailableInput(_ filter: TideHomeFilter) -> Bool {
        let source: TidePageSource
        let modules: [TidePageModule]
        switch filter.collection {
        case .all: (source, modules) = (.all, [])
        case .favorites: (source, modules) = (.favorites, [])
        case .recent: (source, modules) = (.history, [])
        case .following: (source, modules) = (.all, [.following])
        }
        let kind: TidePageWork.Kind? = switch filter.source {
        case .plugin(let kind, _): kind
        case .server: .video
        case nil: filter.kind
        }
        return catalog.workPage(for: source, modules: modules, kind: kind, limit: 0).hasUnavailableInput
    }

    public func works(matching filter: TideHomeFilter) -> [TidePageWork] {
        catalog.works.filter(filter.contains)
    }

    public func search(_ text: String, kind: TidePageWork.Kind?) -> [TidePageWork] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return catalog.works.filter { work in
            guard kind == nil || work.kind == kind else { return false }
            let fields = [work.title, work.subtitle ?? "", sourceName(work), work.sourceKey]
            return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
        }
    }
}

public struct TideHomeWorkIdentity: Hashable, Sendable {
    private let kind: TidePageWork.Kind
    private let source: TideHomeSource
    private let itemID: String

    public init(_ work: TidePageWork) {
        kind = work.kind
        source = TideHomeSource(work)
        itemID = work.itemID
    }
}

/// Display evidence supplied for this opening. A missing entry means the home
/// cannot tell whether the work has new chapters or episodes.
public enum TideHomeChapterNotice: Equatable, Sendable {
    case noNewChapters
    case newChapters(count: Int?)
}

public enum TideHomeBoardLane: Int, CaseIterable, Hashable, Sendable {
    case active, following, updated, completed

    public var title: String {
        switch self {
        case .active: "在读"
        case .following: "追更"
        case .updated: "新更"
        case .completed: "已看完"
        }
    }
}

public struct TideHomeBoard: Sendable {
    public let lanes: [TideHomeBoardLane: [TidePageWork]]
    public let unclassified: [TidePageWork]
    public let hasUnknownChapterNotices: Bool
}

public struct TideHomeIndexRow: Sendable, Equatable, Identifiable {
    public let work: TidePageWork
    public let initial: String
    public var id: String { work.id }
}

extension TideHomeSnapshot {
    /// History proves activity. A finished episode or reaching the current
    /// chapter count does not prove completion of the work. This snapshot has
    /// no source-update timestamp or independent whole-work completion verdict.
    public func boardLanes(_ work: TidePageWork) -> [TideHomeBoardLane] {
        var lanes: [TideHomeBoardLane] = []
        if work.updatedAt > 0 && (work.kind != .video || (progress(work) ?? 0) > 0) {
            lanes.append(.active)
        } else if work.isFollowing {
            lanes.append(.following)
        }
        // Favorites in the merged catalog are comic collections, novel shelf
        // membership and the video watchlist. When its read failed, a positive
        // notice from this opening still proves that particular work is on it.
        if !work.isMediaServer, case .newChapters? = chapterNotice(for: work),
           work.isFavorite || hasUnavailableInput(TideHomeFilter(kind: work.kind, collection: .favorites)) {
            lanes.append(.updated)
        }
        return lanes
    }

    public func chapterNotice(for work: TidePageWork) -> TideHomeChapterNotice? {
        chapterNotices?[TideHomeWorkIdentity(work)]
    }

    public func board(matching filter: TideHomeFilter = .init()) -> TideHomeBoard {
        var seen: Set<TideHomeWorkIdentity> = []
        var lanes: [TideHomeBoardLane: [TidePageWork]] = [:]
        var unclassified: [TidePageWork] = []
        var hasUnknownChapterNotices = chapterNotices == nil || hasUnavailableChapterShelf(filter)
        for work in catalog.works where filter.contains(work) && seen.insert(TideHomeWorkIdentity(work)).inserted {
            let membership = boardLanes(work)
            if membership.isEmpty { unclassified.append(work) }
            for lane in membership { lanes[lane, default: []].append(work) }
            if work.isFavorite && chapterNotice(for: work) == nil { hasUnknownChapterNotices = true }
        }
        return TideHomeBoard(lanes: lanes, unclassified: unclassified,
                             hasUnknownChapterNotices: hasUnknownChapterNotices)
    }

    private func hasUnavailableChapterShelf(_ filter: TideHomeFilter) -> Bool {
        switch filter.source {
        case .server: return false
        case .plugin(let kind, _) where filter.kind != nil && filter.kind != kind: return false
        default: break
        }
        let shelf = TideHomeFilter(kind: filter.kind, source: filter.source, collection: .favorites)
        if hasUnavailableInput(shelf) { return true }
        // These two filters can hide otherwise known shelf members when their
        // history or following input is missing. The all-works view doesn't
        // require either of those inputs to count confirmed shelf notices.
        if filter.collection == .following || filter.collection == .recent { return hasUnavailableInput(filter) }
        return false
    }

    public static func indexInitial(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let latin = trimmed.applyingTransform(.toLatin, reverse: false) ?? trimmed
        let folded = latin.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        guard let initial = folded.uppercased().first, let ascii = initial.asciiValue,
              (65...90).contains(ascii) else { return "#" }
        return String(initial)
    }

    public func indexRows(matching filter: TideHomeFilter, byProgress: Bool) -> [TideHomeIndexRow] {
        (byProgress ? progressIndex : alphabeticIndex).filter { filter.contains($0.work) }
    }

    public static func indexTarget(initial: String, in rows: [TideHomeIndexRow]) -> String? {
        rows.first { $0.initial == initial }?.id
    }
}

public struct TideHomePosition: Sendable, Equatable {
    public var selected: String?
    public var scrollAnchor: String?
    public var verticalOffset: Double = 0
    public var lanes: [String: String] = [:]
    public var boardColumn: TideHomeBoardLane = .active
    public var boardOffsets: [TideHomeBoardLane: Double] = [:]
    public var indexByProgress = false
    public var indexOffsets: [Bool: Double] = [:]
    public var visibleLimit = 24

    public init() {}

    public mutating func select(at index: Int, in works: [TidePageWork]) {
        guard works.indices.contains(index) else { return }
        selected = works[index].id
        visibleLimit = max(visibleLimit, (index / 24 + 1) * 24)
    }

    public mutating func cycle(_ step: Int, in works: [TidePageWork]) {
        let index = works.firstIndex { $0.id == selected } ?? 0
        guard let next = TideHomeState.wrappedIndex(step, from: index, count: works.count) else { return }
        select(at: next, in: works)
    }
}

/// One writer per mounted library. Children read a position and submit view
/// intents. Nothing here changes a work, shelf membership or a resume record.
public struct TideHomeState: Sendable {
    public enum Tool: Equatable, Sendable { case collapsed, navigation, search }
    public private(set) var tool: Tool = .collapsed
    public var layout: TideHomeLayout = .poster
    public var filter = TideHomeFilter()
    public var query = ""
    public var searchKind: TidePageWork.Kind?
    public var searchLimit = 6

    private struct Scope: Hashable, Sendable {
        let layout: TideHomeLayout
        let filter: TideHomeFilter
    }

    private var positions: [Scope: TideHomePosition] = [:]
    private var scope: Scope { Scope(layout: layout, filter: filter) }
    public var position: TideHomePosition { positions[scope] ?? TideHomePosition() }

    public init() {}

    public mutating func toggle(_ next: Tool) { tool = tool == next ? .collapsed : next }
    public mutating func collapse() { tool = .collapsed }

    public mutating func updatePosition(_ update: (inout TideHomePosition) -> Void) {
        update(&positions[scope, default: TideHomePosition()])
    }

    /// Search includes the whole local snapshot, outside the active filter. If
    /// incompatible, navigate in the all-works scope while retaining the old position.
    @discardableResult
    public mutating func locate(_ work: TidePageWork, in snapshot: TideHomeSnapshot) -> Bool {
        guard snapshot.catalog.works.contains(where: { $0.id == work.id }) else { return false }
        if !filter.contains(work) { filter = TideHomeFilter() }
        let matching = snapshot.works(matching: filter)
        guard let index = matching.firstIndex(where: { $0.id == work.id }) else { return false }
        updatePosition {
            $0.select(at: index, in: matching)
            $0.scrollAnchor = work.id
        }
        collapse()
        return true
    }

    public static func deckOffsets(center: Int, count: Int) -> [Int] {
        guard (0..<max(0, count)).contains(center) else { return [] }
        if count >= 5 { return Array(-2...2) }
        return (-2...2).filter { (0..<count).contains(center + $0) }
    }

    public static func wrappedIndex(_ step: Int, from index: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let remainder = index % count
        let start = remainder < 0 ? remainder + count : remainder
        let offset = step % count
        if offset >= 0 {
            return start >= count - offset ? start - (count - offset) : start + offset
        }
        return start + offset >= 0 ? start + offset : count + (start + offset)
    }

    public static func horizontalStep(width: Double, height: Double, predictedWidth: Double,
                                      threshold: Double = 48) -> Int? {
        guard abs(width) > abs(height) * 1.25, abs(width) >= 18 else { return nil }
        let fast = predictedWidth.sign == width.sign && abs(predictedWidth) >= threshold * 2
        guard abs(width) >= threshold || fast else { return nil }
        return width < 0 ? 1 : -1
    }
}
