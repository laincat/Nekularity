import CryptoKit
import Foundation
import Observation

public enum ShelfArrivalStatus: Hashable, Sendable {
    case unknown
    case none
    case new(count: Int?)
}

/// A value for one opening. No live stores or callbacks reach the page.
public struct ShelfArrivalSnapshot: Hashable, Sendable {
    fileprivate var opening: UUID?
    fileprivate var statuses: [ArrivalWork: ShelfArrivalStatus] = [:]

    public init() {}

    public func status(for work: TidePageWork, opening: UUID) -> ShelfArrivalStatus {
        guard self.opening == opening, work.serverID == nil else { return .unknown }
        return statuses[ArrivalWork(work.kind, work.sourceKey, work.itemID)] ?? .unknown
    }
}

/// Current watchlist rows have source keys only. Server history can never
/// acquire membership through a display name that happens to match one.
struct ArrivalWork: Hashable, Sendable {
    let kind: TidePageWork.Kind
    let source: String
    let item: String

    init(_ kind: TidePageWork.Kind, _ source: String, _ item: String) {
        self.kind = kind
        self.source = source
        self.item = item
    }

    // Remote IDs are opaque. Swift's canonical Unicode equivalence must not
    // merge two byte-distinct source identifiers into one membership.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.source.utf8.elementsEqual(rhs.source.utf8)
            && lhs.item.utf8.elementsEqual(rhs.item.utf8)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(source)
        hasher.combine(item)
    }

    static func digest(_ components: [String]) -> String {
        let key = components.map { Data($0.utf8).base64EncodedString() }.joined(separator: ":")
        return Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }

    var key: String { Self.digest([kind.rawValue, source, item]) }
}

struct ArrivalRequest: Encodable, Sendable {
    let scope: String
    let kind: String
    let item: String
    let state: String
    let action: String
    let detail: String?
    let unit: String?
}

struct ArrivalReply: Decodable, Sendable {
    let state: String
    let count: Int?
    let pending: Bool?

    var status: ShelfArrivalStatus {
        if let count { return count == 0 ? .none : .new(count: count) }
        return pending == true ? .new(count: nil) : .unknown
    }
}

/// Orders accepted commits across openings of the same file. Unrelated
/// libraries and debug shelf filenames never wait for each other's disk I/O.
@MainActor final class ShelfArrivalFiles {
    private var writes: [URL: Task<Void, Never>] = [:]
    private var versions: [URL: UUID] = [:]
    private var closing: [URL: (opening: UUID, task: Task<Void, Never>)] = [:]

    // A reopening must join the producer of future writes, not just the last
    // already submitted disk operation. Keep this separate from the write
    // queue so that the retiring producer can still submit its final commit.
    func previousOpening(_ file: URL) -> Task<Void, Never>? { closing[file]?.task }

    func close(_ file: URL, opening: UUID, finish: @escaping @MainActor () async -> Void) {
        let prior = closing[file]?.task
        let task = Task { @MainActor in
            await prior?.value
            await finish()
            if self.closing[file]?.opening == opening { self.closing[file] = nil }
        }
        closing[file] = (opening, task)
    }

    func pending(_ file: URL) -> Task<Void, Never>? { writes[file] }

    func submit(_ file: URL, operation: @escaping @Sendable () async -> Void) {
        let prior = writes[file]
        let version = UUID()
        versions[file] = version
        writes[file] = Task.detached(priority: .utility) { [weak self] in
            await prior?.value
            await operation()
            await self?.finished(file, version: version)
        }
    }

    private func finished(_ file: URL, version: UUID) {
        guard versions[file] == version else { return }
        versions[file] = nil
        writes[file] = nil
    }
}

@MainActor @Observable
public final class ShelfArrivals {
    public let opening = UUID()
    public var snapshot: ShelfArrivalSnapshot {
        var value = ShelfArrivalSnapshot()
        guard active else { return value }
        value.opening = opening
        for (work, status) in statuses where revision(work) == records[work.key]?.revision {
            value.statuses[work] = status
        }
        return value
    }

    struct Ticket: Sendable {
        let work: ArrivalWork
        let revision: String
        let id = UUID()
    }

    private struct Record: Codable, Equatable, Sendable {
        let revision: String
        let state: String
    }

    typealias Watchlist = @MainActor (ProfileStore.WatchlistSnapshot) throws -> [(source: String, id: String)]
    private enum Phase { case idle, active, closing, closed }
    private var phase = Phase.idle
    private var active: Bool { phase == .active }
    private var canCommit: Bool { active || phase == .closing }
    private var statuses: [ArrivalWork: ShelfArrivalStatus] = [:]
    @ObservationIgnored private var watchlistUnavailable = false
    @ObservationIgnored private var records: [String: Record] = [:]
    @ObservationIgnored private var members: [ArrivalWork: UUID] = [:]
    @ObservationIgnored private var latest: [ArrivalWork: UUID] = [:]
    @ObservationIgnored private var tails: [ArrivalWork: Task<Void, Never>] = [:]
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var files: ShelfArrivalFiles?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var removedDuringLoad: Set<String> = []
    @ObservationIgnored var fileWriter: (@Sendable (Data, URL) throws -> Void)?
    // Deterministic ordering probe for tests. The real reducer still runs.
    @ObservationIgnored var beforeReduction: (@MainActor () async -> Void)?
    @ObservationIgnored private var scope = ""
    @ObservationIgnored private var decodeWatchlist: Watchlist?
    @ObservationIgnored private var library: SourceLibrary?
    @ObservationIgnored private var flushing: Task<Void, Never>?

    /// Only an actual, committed opening acquires the writer. ProfileStore
    /// retires it before publishing a different watchlist opening.
    func activate(file: URL, library: SourceLibrary, shelf: ShelfStore, novels: NovelShelfStore,
                  profiles: ProfileStore, watchlist: @escaping Watchlist) {
        guard phase == .idle, CoreClient.supportsShelfArrivals else { return }
        profiles.arrivals?.retire()
        self.file = file
        // The iOS container path may move between app launches.
        scope = ArrivalWork.digest([profiles.activeID, file.lastPathComponent])
        self.library = library
        self.decodeWatchlist = watchlist
        profiles.arrivals = self
        novels.arrivals = self
        library.core.arrivals = self
        files = profiles.arrivalFiles
        let previousOpening = profiles.arrivalFiles.previousOpening(file)
        let prior = profiles.arrivalFiles.pending(file)
        let load = Task.detached(priority: .utility) { () -> [String: Record]? in
            await previousOpening?.value
            await prior?.value
            do {
                return try JSONDecoder().decode([String: Record].self, from: Data(contentsOf: file))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return [:]
            } catch {
                return nil
            }
        }
        phase = .active
        comics(shelf.folders)
        books(novels.items)
        videos(profiles.watchlistSnapshot)
        let history = shelf.history, progress = novels.progress
        let initialKeys = watchlistUnavailable ? nil : Set(members.keys.map(\.key))
        loading = Task { @MainActor [weak self] in
            let restored = await load.value
            guard let self, self.canCommit else { return }
            self.loading = nil
            guard let restored else { self.discard(); return }
            self.records = restored.filter {
                initialKeys?.contains($0.key) != false && !self.removedDuringLoad.contains($0.key)
            }
            self.removedDuringLoad.removeAll()
            if self.records.count != restored.count { self.persist() }
            self.pruneIfComplete()
            guard self.active else { return }
            for work in self.members.keys where self.records[work.key] != nil {
                self.enqueue(work, action: "inspect")
            }
            // Reconcile progress committed just before termination.
            for row in history where self.records[ArrivalWork(row.isVideo ? .video : .comic, row.source, row.id).key] != nil {
                self.read(row)
            }
            for row in progress where self.records[ArrivalWork(.novel, row.source, row.novelID).key] != nil {
                self.read(row)
            }
        }
    }

    /// End acceptance synchronously at the committed profile switch. Only
    /// work already queued by finish/read may outlive this opening. No task
    /// here waits for the source requests represented by outstanding tickets.
    func retire() {
        guard active, let files, let file else { return }
        phase = .closing
        statuses.removeAll()
        latest.removeAll()
        decodeWatchlist = nil
        files.close(file, opening: opening) {
            await self.drain()
            self.discard()
        }
    }

    /// Retain the accepted local work through a normal shelf flush. This is
    /// best effort only and does not request additional background runtime.
    func flushAccepted() {
        guard active, flushing == nil else { return }
        flushing = Task { @MainActor in
            await self.drain()
            self.flushing = nil
        }
    }

    private func discard() {
        phase = .closed
        statuses.removeAll()
        latest.removeAll()
        members.removeAll()
        tails.removeAll()
        loading = nil
        removedDuringLoad.removeAll()
        decodeWatchlist = nil
        library = nil
    }

    func comics(_ folders: [ShelfFolder]) {
        guard active else { return }
        replace(.comic, with: Set(folders.flatMap { $0.items.map { ArrivalWork(.comic, $0.source, $0.id) } }))
    }

    func books(_ items: [NovelShelfItem]) {
        guard active else { return }
        replace(.novel, with: Set(items.map { ArrivalWork(.novel, $0.source, $0.novelID) }))
    }

    func videos(_ snapshot: ProfileStore.WatchlistSnapshot) {
        guard active, let decodeWatchlist else { return }
        guard snapshot.error == nil, let rows = try? decodeWatchlist(snapshot) else {
            // Revoke pending requests immediately but keep the last trusted
            // checkpoints until a complete membership snapshot is available.
            watchlistUnavailable = true
            for work in members.keys.filter({ $0.kind == .video }) {
                members[work] = nil
                latest[work] = nil
                tails[work] = nil
                statuses[work] = nil
            }
            return
        }
        let works = Set(rows.map { ArrivalWork(.video, $0.source, $0.id) })
        replace(.video, with: works)
        if watchlistUnavailable {
            watchlistUnavailable = false
            pruneIfComplete()
            for work in works where records[work.key] != nil { enqueue(work, action: "inspect") }
        }
    }

    private func pruneIfComplete() {
        guard !watchlistUnavailable else { return }
        let valid = Set(members.keys.map(\.key))
        if records.keys.contains(where: { !valid.contains($0) }) {
            records = records.filter { valid.contains($0.key) }
            persist()
        }
    }

    private func replace(_ kind: TidePageWork.Kind, with works: Set<ArrivalWork>) {
        let previous = Set(members.keys.filter { $0.kind == kind })
        var changed = false
        for work in previous.subtracting(works) {
            members[work] = nil
            tails[work] = nil
            latest[work] = nil
            statuses[work] = nil
            if loading != nil { removedDuringLoad.insert(work.key) }
            if records.removeValue(forKey: work.key) != nil { changed = true }
        }
        for work in works.subtracting(previous) where !work.source.isEmpty && !work.item.isEmpty {
            members[work] = UUID()
        }
        if changed { persist() }
    }

    private func revision(_ work: ArrivalWork) -> String? {
        guard let record = library?.sources.first(where: { $0.key.utf8.elementsEqual(work.source.utf8) && $0.enabled }),
              (work.kind == .comic && record.isComic) || (work.kind == .novel && record.isNovel)
                || (work.kind == .video && record.isVideo) else { return nil }
        return ArrivalWork.digest([record.type, record.version, record.origin ?? ""])
    }

    /// Even a same-version replacement can change the meaning of chapter IDs.
    /// Fence the old source before any late callback can publish its result.
    func sourceChanged(_ source: String, reset: Bool) {
        guard active else { return }
        var changed = false
        for work in members.keys.filter({ $0.source == source }) {
            latest[work] = nil
            members[work] = UUID()
            if reset {
                statuses[work] = nil
                if loading != nil { removedDuringLoad.insert(work.key) }
                if records.removeValue(forKey: work.key) != nil { changed = true }
            }
        }
        if changed { persist() }
    }

    func begin(_ work: ArrivalWork) -> Ticket? {
        guard active, members[work] != nil, let revision = revision(work) else { return nil }
        let ticket = Ticket(work: work, revision: revision)
        latest[work] = ticket.id
        return ticket
    }

    /// Accept at most once, in response order. A later request may supersede
    /// an in-flight request but cannot undo an already accepted baseline.
    func finish(_ ticket: Ticket, detail: String?) {
        guard latest[ticket.work] == ticket.id else { return }
        latest[ticket.work] = nil
        guard !Task.isCancelled, let detail, revision(ticket.work) == ticket.revision else { return }
        enqueue(ticket.work, action: "catalog", detail: detail)
    }

    func read(_ entry: ShelfHistory) {
        guard active, entry.serverID == nil, entry.kind == nil || entry.kind == "comic" || entry.kind == "video" else { return }
        if entry.isVideo {
            guard let seconds = entry.seconds, seconds > 0, let unit = entry.episodeID else { return }
            read(ArrivalWork(.video, entry.source, entry.id), unit: unit)
        } else if let unit = entry.chapterID, (entry.page ?? 0) > 0 {
            read(ArrivalWork(.comic, entry.source, entry.id), unit: unit)
        }
    }

    func read(_ entry: NovelReadingProgress) {
        read(ArrivalWork(.novel, entry.source, entry.novelID), unit: entry.chapterID)
    }

    func read(_ work: ArrivalWork, unit: String) {
        guard !unit.isEmpty else { return }
        enqueue(work, action: "read", unit: unit)
    }

    /// Linearize progress and catalog events without blocking the main actor
    /// during gomobile work. A removed and re-added work gets a new token.
    private func enqueue(_ work: ArrivalWork, action: String, detail: String? = nil, unit: String? = nil) {
        guard active, let membership = members[work], let stamp = revision(work),
              let core = library?.core else { return }
        let previous = tails[work] ?? loading
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            @MainActor func current() -> Bool {
                !Task.isCancelled && self.canCommit && self.members[work] == membership && self.revision(work) == stamp
            }
            guard current() else { return }
            let key = work.key
            let old = self.records[key]
            let state = old?.revision == stamp ? old?.state ?? "" : ""
            if action == "inspect" && state.isEmpty { return }
            let request = ArrivalRequest(scope: ArrivalWork.digest([self.scope, key, stamp]),
                                         kind: work.kind.rawValue, item: work.item, state: state,
                                         action: action, detail: detail, unit: unit)
            if let beforeReduction = self.beforeReduction {
                await beforeReduction()
                guard current() else { return }
            }
            let reply = await core.reduceArrivals(request)
            guard current() else { return }
            guard let reply, !reply.state.isEmpty, (reply.count ?? 0) >= 0 else {
                self.statuses[work] = nil
                return
            }
            let record = Record(revision: stamp, state: reply.state)
            if record != old {
                self.records[key] = record
                self.persist()
            }
            let status = reply.status
            if self.active && self.statuses[work] != status { self.statuses[work] = status }
        }
        tails[work] = task
    }

    func drain() async {
        await loading?.value
        for task in tails.values { await task.value }
        if let file { await files?.pending(file)?.value }
    }

    private func persist() {
        guard canCommit, let file, let files else { return }
        let snapshot = records, writer = fileWriter
        files.submit(file) { [weak self] in
            do {
                let bytes = try JSONEncoder().encode(snapshot)
                if let writer { try writer(bytes, file) }
                else { try bytes.write(to: file, options: .atomic) }
            } catch {
                await self?.discard()
            }
        }
    }
}
