import ActivityKit
import NekularityKit
import SwiftUI
import WidgetKit

@MainActor final class TideWidgetBridge {
    private typealias Live = Activity<TideDownloadAttributes>
    private typealias State = TideDownloadAttributes.ContentState
    private var sessions: [String: String] = [:]
    private var operations: [String: Task<Void, Never>] = [:]
    private var last: [String: State] = [:]
    private var current: UUID?
    private var activeToken: UUID?
    private var previous: TideSnapshot?
    private var storage: TideSnapshotStore?
    private var suspended = false
    private let marker = URL.applicationSupportDirectory.appending(path: "Nekularity/widget-expiry.json")

    init() {
        storage = TideSnapshot.location.map { TideSnapshotStore(file: $0) }
        for id in Live.activities.map({ $0.id }) { enqueueActivity(id, state: nil, end: true) }
    }

    func attach(_ env: AppModel.Environment) -> UUID {
        let defaults = UserDefaults.standard
        let id = env.profiles.activeID
        let existing = defaults.string(forKey: "tide.widget.profile") == id
            ? defaults.string(forKey: "tide.widget.token").flatMap(UUID.init(uuidString:)) : nil
        let token = existing ?? UUID()
        defaults.set(id, forKey: "tide.widget.profile")
        defaults.set(token.uuidString, forKey: "tide.widget.token")
        activeToken = token
        current = token
        suspended = false
        env.downloads.onActivity = { [weak self] id, done, total, status in
            self?.receive(id, token: token, state: State(done: done, total: total, status: status))
        }
        return token
    }

    func suspendBeforeSwitch() async throws {
        storage = TideSnapshot.location.map { TideSnapshotStore(file: $0) }
        do { try TideSnapshotStore.revokeForSwitch(storage: storage, marker: marker) }
        catch { throw CoreError("暂时无法清除旧环境的小组件进度，请恢复共享权限或待快照过期后重试。") }
        current = nil
        suspended = true
        for id in sessions.values { enqueueActivity(id, state: nil, end: true) }
        sessions.removeAll()
        await finishAll()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func finishAll() async {
        while !operations.isEmpty {
            let tasks = Array(operations.values)
            for task in tasks { await task.value }
        }
    }

    func rollbackSwitch() {
        current = activeToken
        suspended = false
        if let value = previous { previous = nil; publish(value) }
    }

    func clear() {
        current = nil
        activeToken = nil
        previous = nil
        for id in sessions.values { enqueueActivity(id, state: nil, end: true) }
        sessions.removeAll(); last.removeAll()
        try? TideSnapshotStore.revokeForSwitch(storage: storage, marker: marker)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func publish(_ value: TideSnapshot) {
        guard !suspended, current == value.token, let storage else { return }
        if let previous, previous.reading == value.reading, previous.watching == value.watching,
           previous.count == value.count, previous.shelf == value.shelf,
           value.created.timeIntervalSince(previous.created) < 3600 { return }
        do {
            try storage.publish(value, marker: marker)
            previous = value
        } catch { previous = nil }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func receive(_ id: String, token: UUID, state: State) {
        guard current == token else { return }
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
        if state.status != .running {
            last[id] = nil
            if let session = sessions.removeValue(forKey: id) {
                enqueueActivity(session, state: state, end: true)
            }
        } else if let session = sessions[id] {
            guard last[id] != state else { return }
            last[id] = state
            enqueueActivity(session, state: state, end: false)
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            sessions[id] = try? Live.request(attributes: TideDownloadAttributes(token: token), content: content, pushType: nil).id
            last[id] = state
        }
    }
    private func enqueueActivity(_ id: String, state: State?, end: Bool) {
        let prior = operations[id]
        operations[id] = Task { [weak self] in
            await prior?.value
            await Self.deliverActivity(id, state: state, end: end)
            if end { self?.operations[id] = nil }
        }
    }

    @concurrent private static func deliverActivity(_ id: String, state: State?, end: Bool) async {
        // ActivityKit handles stay local to the operation. Only the immutable
        // ID and content cross from the app's main actor.
        guard let activity = Activity<TideDownloadAttributes>.activities.first(where: { $0.id == id }) else { return }
        let content = state.map { ActivityContent(state: $0, staleDate: Date().addingTimeInterval(120)) }
        if end { await activity.end(content, dismissalPolicy: .immediate) }
        else if let content { await activity.update(content) }
    }
}

struct TideWidgetHost: ViewModifier {
    let env: AppModel.Environment
    let bridge: TideWidgetBridge
    let token: UUID
    @Binding var incoming: URL?
    @State private var action: TideShortcut?
    @Environment(\.scenePhase) private var phase
    private let profileID: String

    init(env: AppModel.Environment, bridge: TideWidgetBridge, token: UUID, incoming: Binding<URL?>) {
        self.env = env; self.bridge = bridge; self.token = token; _incoming = incoming
        self.profileID = env.profiles.activeID
    }

    private var reading: ReadingEntry? {
        let novels = env.novelShelf.progress.map(ReadingEntry.novel)
        let comics = env.shelf.history.filter { !$0.isVideo }.map(ReadingEntry.comic)
        return (novels + comics).filter { $0.source(in: env.library)?.enabled == true }.max { $0.time < $1.time }
    }
    private var watching: ShelfHistory? { env.shelf.history.first { $0.isVideo && $0.resumeSeconds != nil } }

    private func snapshot() -> TideSnapshot? {
        let watchlistSnapshot = env.profiles.watchlistSnapshot
        guard env.profiles.activeID == profileID, watchlistSnapshot.profile == profileID else { return nil }
        // If the current profile's watchlist failed to read or decode as [VideoRoute],
        // skip publishing instead of overwriting the widget with a false zero-video count.
        guard let videos = try? WatchlistSnapshotCodec.decode(watchlistSnapshot) else { return nil }
        let works = TideWork.all(env.shelf, env.novelShelf, videos)
        let fractions = works.map { work -> Double in
            switch work {
            case .comic(let item):
                guard let saved = env.shelf.entry(source: item.source, id: item.id), !saved.isVideo else { return 0 }
                return saved.workFraction
            case .novel(let item):
                let saved = env.novelShelf.readingProgress(source: item.source, novelID: item.novelID)
                return ShelfProgress.fraction(index: saved?.chapterIndex ?? 0, count: item.totalChapters, within: saved?.progress ?? 0)
            case .video(let item):
                guard let saved = env.shelf.entry(source: item.key, id: item.id), saved.isVideo else { return 0 }
                return saved.workFraction
            }
        }
        return TideSnapshot(token: token, reading: reading?.percent, watching: watching?.videoPercent,
                            shelf: ShelfProgress.average(fractions), count: works.count)
    }

    private func publishIfCurrent() {
        guard let value = snapshot() else { return }
        bridge.publish(value)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: env.shelf.catalogSnapshot, initial: true) { publishIfCurrent() }
            .onChange(of: env.novelShelf.catalogSnapshot) { publishIfCurrent() }
            .onChange(of: env.library.sources) { publishIfCurrent() }
            .onChange(of: env.profiles.watchlistSnapshot) { publishIfCurrent() }
            .onChange(of: phase) { publishIfCurrent() }
            .onChange(of: incoming, initial: true) {
                guard let url = incoming else { return }
                incoming = nil
                guard let route = TideShortcut.parse(url), route.token == token else { return }
                action = route.action
            }
            .sheet(item: $action) { route in
                NavigationStack {
                    destination(route).toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("关闭") { action = nil } }
                    }
                }
            }
    }

    @ViewBuilder private func destination(_ route: TideShortcut) -> some View {
        switch route {
        case .downloads: DownloadsView()
        case .shelf: ScrollView { TideCollection(profile: env.profiles.activeID).padding() }
        case .read:
            if let reading { ReadingDestination(entry: reading) }
            else { SearchView() }
        case .watch:
            if let entry = watching {
                if entry.serverID == nil, env.library.sources.contains(where: { $0.isVideo && $0.enabled && $0.key == entry.source }) {
                    VideoDetailView(route: VideoRoute(key: entry.source, id: entry.id, title: entry.title), resume: entry)
                } else { RexContinueWatching(historyEntry: entry).padding() }
            } else { VideoView() }
        case .home: EmptyView()
        }
    }
}
