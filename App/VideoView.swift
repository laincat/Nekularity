import NekularityKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// One video provider's search results.
///
/// A video source answers with the same list shape a comic source does, minus
/// chapters: an episode plays, it is not paged through. The provider's own id
/// and key travel together into the detail screen, because a video id is only
/// meaningful to the provider that issued it.
struct VideoRoute: Codable, Hashable, Identifiable {
    let key: String
    let id: String
    let title: String
    var cover: String? = nil
}

@MainActor
@Observable
final class VideoSearchModel {
    var sourceKey = "" {
        didSet {
            guard oldValue != sourceKey else { return }
            generation += 1
            items = []
            next = nil
            failure = nil
            submitted = nil
            loading = false
        }
    }
    private var generation = 0
    private(set) var submitted: String?
    var query = ""
    var items: [VideoPage.Item] = []
    var next: String?
    var loading = false
    var failure: String?

    func search(core: CoreClient, reset: Bool = true, retry: Bool = false) async {
        guard !sourceKey.isEmpty, reset || (!loading && next != nil) else { return }
        if reset {
            if !retry { submitted = query }
            items = []
            next = nil
        }
        generation += 1
        let request = generation
        loading = true
        failure = nil
        defer { if request == generation { loading = false } }
        do {
            let page = try await core.videoSearch(
                key: sourceKey, keyword: submitted ?? query,
                cursor: reset ? "" : (next ?? ""))
            guard request == generation else { return }
            items = reset ? page.items : items + page.items
            next = page.next
            failure = nil
        } catch {
            guard request == generation else { return }
            failure = CoreError.readable(error.localizedDescription)
        }
    }
}

private struct VideoWatchlist: View {
    @Environment(ProfileStore.self) private var profiles
    @State private var error: String?
    private let profile: String
    let route: VideoRoute?
    let sources: [PluginRecord]

    init(profile: String, route: VideoRoute? = nil, sources: [PluginRecord]) {
        self.profile = profile
        self.route = route
        self.sources = sources
    }

    private var currentSnapshot: ProfileStore.WatchlistSnapshot? {
        let snapshot = profiles.watchlistSnapshot
        return snapshot.profile == profile ? snapshot : nil
    }

    var body: some View {
        let snapshot = currentSnapshot
        let decoded: Result<[VideoRoute], Error> = snapshot.map { snap in
            Result { try TidePageLiveData.decodeWatchlist(snap) }
        } ?? .failure(CoreError("当前环境已切换，待看列表不可用。"))
        let items = (try? decoded.get()) ?? []
        let decodeError: String? = {
            if case .failure(let err) = decoded { return err.localizedDescription }
            return nil
        }()

        if let shown = error ?? decodeError { Text(shown).foregroundStyle(Design.danger) }
        if let route {
            let contains = items.contains { $0.key == route.key && $0.id == route.id }
            Button {
                guard let snapshot else {
                    self.error = "当前环境已切换，待看列表未更改。"
                    return
                }
                toggle(route, currentlyKept: contains, expecting: snapshot)
            } label: {
                Label(contains ? "已加入待看 · 移除" : "加入待看", systemImage: contains ? "bookmark.fill" : "bookmark")
            }
            .disabled(decodeError != nil)
            .accessibilityIdentifier("video.watchlist.toggle")
        } else if !items.isEmpty {
            Section("待看") {
                ForEach(items, id: \.self) { item in
                    let available = sources.contains { $0.key == item.key && $0.enabled }
                    NavigationLink { VideoDetailView(route: item) } label: {
                        VStack(alignment: .leading) {
                            Text(item.title)
                            if !available { Text("来源不可用").font(.caption) }
                        }
                    }
                    .disabled(!available)
                    .swipeActions {
                        Button("移出待看", role: .destructive) {
                            guard let snapshot else {
                                self.error = "当前环境已切换，待看列表未更改。"
                                return
                            }
                            remove(item, expecting: snapshot)
                        }
                    }
                }
            }
        }
    }

    private func toggle(_ route: VideoRoute, currentlyKept: Bool,
                        expecting snapshot: ProfileStore.WatchlistSnapshot) {
        do {
            guard profiles.activeID == profile else { throw CoreError("当前环境已切换，待看列表未更改。") }
            if currentlyKept {
                _ = try profiles.removeWatchlist([route.key + "/" + route.id], expecting: snapshot)
            } else {
                let data = try TidePageLiveData.appendingWatchlistRoute(route, to: snapshot)
                _ = try profiles.commitWatchlist(data, expecting: snapshot)
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove(_ item: VideoRoute, expecting snapshot: ProfileStore.WatchlistSnapshot) {
        do {
            guard profiles.activeID == profile else { throw CoreError("当前环境已切换，待看列表未更改。") }
            _ = try profiles.removeWatchlist([item.key + "/" + item.id], expecting: snapshot)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Video, in two places: what is on this device, and what the sources offer.
///
/// The device comes first because it is the half that works with no connection
/// and no account — it is the part of a library the user owns outright.
struct VideoView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case library, sources
        var id: String { rawValue }
        var title: String { self == .library ? "本机" : "在线源" }
    }

    @Environment(SourceLibrary.self) private var library
    @Environment(ProfileStore.self) private var profiles
    @Environment(VideoLibraryStore.self) private var media
    @Environment(ShelfStore.self) private var shelf
    @State private var mode: Mode = .library
    @State private var model = VideoSearchModel()
    @State private var importing = false
    @State private var playing: Playing?
    @State private var note: String?

    init(startsInSources: Bool = false) {
        _mode = State(initialValue: startsInSources ? .sources : .library)
    }

    private var sources: [PluginRecord] {
        library.sources.filter { $0.enabled && $0.isVideo }
    }

    struct Playing: Identifiable {
        let id = UUID()
        /// Where the episode came from: the provider key, or 本地 for a file.
        let provider: String
        let videoID: String
        let title: String
        let episode: String?
        let cover: String?
        let play: VideoPlay
        let start: Double
        let local: VideoLibraryStore.Item?
    }

    var body: some View {
        Group {
            switch mode {
            case .library: libraryTab
            case .sources: sourcesTab
            }
        }
        .themedPage()
        .navigationTitle("视频")
        .safeAreaInset(edge: .top) {
            Picker("来源", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 480)
            .padding(.horizontal)
            .padding(.bottom, 6)
            .accessibilityIdentifier("video.mode")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .video]) { result in
            switch result {
            case .success(let url):
                do {
                    try media.importVideo(from: url)
                } catch {
                    note = error.localizedDescription
                }
            case .failure(let error):
                note = error.localizedDescription
            }
        }
        .sheet(item: $playing) { item in
            VideoPlayerView(title: item.title, play: item.play,
                            provider: item.provider, showTitle: item.title,
                            startPosition: item.start) { position, seconds in
                if let local = item.local {
                    media.update(local, position: position, seconds: seconds)
                }
                // Watching belongs in the same history as reading: the calendar
                // asks one question, so it needs one list.
                shelf.recordVideo(provider: item.provider, videoID: item.videoID, title: item.title,
                                  cover: item.cover, episode: item.episode,
                                  seconds: position, duration: seconds)
            }
        }
        .alert(note ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
            Button("好") { note = nil }
        }
        .onChange(of: sources.map(\.key), initial: true) { _, _ in
            if model.sourceKey.isEmpty || !sources.contains(where: { $0.key == model.sourceKey }) {
                model.sourceKey = sources.first?.key ?? ""
            }
        }
    }

    // MARK: - This device

    private var libraryTab: some View {
        List {
            VideoWatchlist(profile: profiles.activeID, sources: sources)
            if media.items.isEmpty {
                ContentUnavailableView {
                    Label("本机还没有视频", systemImage: "play.rectangle.on.rectangle")
                } description: {
                    Text("把手机里的视频导入进来，这里会记住你看到哪儿。")
                } actions: {
                    Button("导入视频") { importing = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                if let resume = media.resume {
                    Section("继续观看") { row(resume, prominent: true) }
                }
                Section("本机视频") {
                    ForEach(media.items) { item in row(item, prominent: false) }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { importing = true } label: {
                    Label("导入", systemImage: "plus")
                }
                .accessibilityIdentifier("video.import")
            }
        }
    }

    private func row(_ item: VideoLibraryStore.Item, prominent: Bool) -> some View {
        Button {
            let url = media.url(for: item)
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                note = "找不到本机视频，请重新导入。"
                return
            }
            playing = Playing(provider: "本地", videoID: item.id, title: item.title, episode: nil,
                              cover: nil, play: VideoPlay(url: url.absoluteString, format: "mp4"),
                              start: item.position, local: item)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                DiscoverArtwork(comicSource: nil, cover: nil, symbol: "film", localFile: media.url(for: item))
                    .frame(width: 92, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(prominent ? Design.sectionTitle : .headline)
                    if item.seconds > 0 {
                        ProgressView(value: item.progress)
                        HStack {
                            Text(PlaybackProgress.clock(item.position)).font(.caption.monospacedDigit())
                            Spacer()
                            Text(PlaybackProgress.clock(item.seconds)).font(.caption.monospacedDigit())
                        }
                        .foregroundStyle(.secondary)
                    } else {
                        Text("未看").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .swipeActions {
            Button("删除", role: .destructive) { media.remove(item) }
        }
    }

    // MARK: - Sources

    private var sourcesTab: some View {
        Group {
            if sources.isEmpty {
                ContentUnavailableView("没有可用的视频源", systemImage: "play.rectangle",
                                       description: Text("请在资源库添加或启用视频源。"))
            } else {
                VStack(spacing: 0) {
                    field
                    results
                }
            }
        }
    }

    private var field: some View {
        VStack(spacing: 8) {
            Picker("视频源", selection: $model.sourceKey) {
                ForEach(sources) { source in
                    Text(source.name).tag(source.key)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("video.source")
            HStack {
                TextField("搜索影片", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.search)
                    .onSubmit { Task { await model.search(core: library.core) } }
                    .accessibilityIdentifier("video.query")
                Button("搜索") { Task { await model.search(core: library.core) } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("video.search")
            }
        }
        .padding()
    }

    @ViewBuilder
    private var results: some View {
        if let failure = model.failure {
            let offline = ScreenState.of(failure) == .offline
            StatePanel(state: offline ? .offline : .error,
                       title: offline ? "这台设备现在没有网络" : "搜索失败",
                       message: offline ? "视频需要网络。本机视频在「本机」里。" : failure,
                       actions: .one("重试") {
                           Task { await model.search(core: library.core, reset: model.next == nil, retry: true) }
                       },
                       identifier: "video.searchError")
        } else if model.items.isEmpty {
            if model.loading {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(0..<5, id: \.self) { _ in
                            HStack(alignment: .top, spacing: 12) {
                                SkeletonTile(width: 88, height: 116, radius: 6)
                                SkeletonLines(width: 180, lines: 3)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding()
                }
                .accessibilityIdentifier("video.searchLoading")
            } else {
                StatePanel(state: .empty,
                           title: model.submitted == nil ? "搜索该来源" : "没有找到影片",
                           message: model.submitted == nil ? "输入关键词后搜索。" : "换一个关键词或来源试试。",
                           identifier: "video.searchEmpty")
            }
        } else {
            List {
                ForEach(model.items) { item in
                    NavigationLink {
                        VideoDetailView(route: VideoRoute(key: model.sourceKey, id: item.id, title: item.title),
                                        listingCover: item.cover)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            // The poster box stays even when the provider has no
                            // artwork: a list of text-only rows loses the shape
                            // that makes a video list scan-able.
                            DiscoverArtwork(comicSource: nil, cover: item.cover,
                                            symbol: "film", videoSource: model.sourceKey)
                                .frame(width: 88, height: 116)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline)
                                if let subtitle = item.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                                if let tags = item.tags, !tags.isEmpty {
                                    Text(tags.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if model.next?.isEmpty == false {
                    Button("加载更多") { Task { await model.search(core: library.core, reset: false) } }
                }
            }
        }
    }
}

/// One video's lines and episodes.
struct VideoDetailView: View {
    let route: VideoRoute
    var resume: ShelfHistory? = nil
    var listingCover: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(SourceLibrary.self) private var library
    @Environment(ShelfStore.self) private var shelf
    @Environment(ProfileStore.self) private var profiles
    @Environment(\.tidePresentation) private var presentation
    @State private var details: VideoDetails?
    @State private var lineID = ""
    @State private var opening = false
    @State private var playFailure: String?
    @State private var failedEpisode: VideoDetails.Line.Episode?
    @State private var retryFromStart = false
    @State private var failure: String?
    @State private var playing: PendingPlay?
    @State private var resumeNotice: String?
    @State private var attemptedResume = false
    @State private var queuedEpisode: (VideoDetails.Line, VideoDetails.Line.Episode)?

    private var enabled: Bool {
        library.sources.contains { $0.key == route.key && $0.isVideo && $0.enabled }
    }

    var body: some View {
        Group {
            if !enabled {
                ContentUnavailableView("视频源不可用", systemImage: "play.slash")
                    .accessibilityIdentifier("video.failure")
            } else if let failure {
                ContentUnavailableView {
                    Label("打不开", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure).accessibilityIdentifier("video.failure")
                } actions: {
                    Button("重试") { Task { await load() } }
                }
            } else if let details {
                let saved = shelf.entry(source: route.key, id: details.id)
                let savedLine = details.lines.first { $0.id == saved?.lineID }
                let savedEpisode = savedLine?.episodes.first { $0.id == saved?.episodeID }
                List {
                    Section {
                        MediaDetailHeader(source: route.key, cover: poster(for: details),
                                          title: details.title.isEmpty ? route.title : details.title,
                                          titleFont: .system(.title, weight: .black), isVideo: true) {
                            if let tags = details.tags, !tags.isEmpty {
                                Text(tags.joined(separator: " · ")).font(.caption)
                            }
                        } action: {
                            if let line = savedLine, let episode = savedEpisode, let seconds = saved?.resumeSeconds {
                                Button("继续播放 · \(episode.title) · \(PlaybackProgress.clock(seconds))") {
                                    lineID = line.id
                                    Task { await open(details: details, line: line, episode: episode) }
                                }
                                .disabled(opening)
                            } else if let line = details.lines.first(where: { $0.id == lineID }),
                                      let episode = line.episodes.first {
                                Button {
                                    Task { await open(details: details, line: line, episode: episode) }
                                } label: {
                                    Label("播放 · \(episode.title)", systemImage: "play.fill")
                                }
                                .disabled(opening)
                            }
                        }
                    }
                    Section {
                        if let resumeNotice {
                            Text(resumeNotice).font(.callout).foregroundStyle(.secondary)
                                .accessibilityIdentifier("video.resumeNotice")
                        }
                        Text(details.description.flatMap { $0.isEmpty ? nil : $0 } ?? "暂无简介")
                            .font(.callout).foregroundStyle(.secondary)
                        VideoWatchlist(profile: profiles.activeID,
                                       route: VideoRoute(key: route.key, id: route.id, title: route.title, cover: poster(for: details)),
                                       sources: library.sources)
                        if saved?.resumeSeconds != nil, let line = savedLine, let episode = savedEpisode {
                            Button("从头播放") {
                                lineID = line.id
                                Task { await open(details: details, line: line, episode: episode, restart: true) }
                            }
                            .disabled(opening)
                        }
                    }
                    if details.lines.isEmpty {
                        Text("暂无播放线路，可加入待看。").foregroundStyle(.secondary)
                    } else {
                        Section("播放资源") {
                            Picker("线路", selection: $lineID) {
                                ForEach(details.lines) { Text($0.title).tag($0.id) }
                            }
                            .disabled(opening)
                            .onChange(of: lineID) { _, _ in playFailure = nil }
                        }
                    }
                    if let line = details.lines.first(where: { $0.id == lineID }) {
                        Section("选集") {
                            if line.episodes.isEmpty { Text("该线路暂无剧集。").foregroundStyle(.secondary) }
                            if opening { ProgressView("正在获取播放地址…") }
                            if let playFailure, let failedEpisode, line.episodes.contains(failedEpisode) {
                                Label {
                                    Text(playFailure).textSelection(.enabled)
                                        .accessibilityIdentifier("video.failure")
                                } icon: {
                                    Image(systemName: "exclamationmark.triangle")
                                        .foregroundStyle(Design.danger)
                                }
                                Button("重试") { Task { await open(details: details, line: line, episode: failedEpisode, restart: retryFromStart) } }
                            }
                            ForEach(line.episodes) { episode in
                                Button {
                                    Task { await open(details: details, line: line, episode: episode) }
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(episode.title)
                                        if saved?.lineID == line.id, saved?.episodeID == episode.id {
                                            Text("上次观看").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .accessibilityIdentifier("video.episode.\(line.id).\(episode.id)")
                            }
                        }
                        .disabled(opening)
                    }
                }
            } else {
                // Keep the masthead's shape while the provider answers, so the
                // page does not jump from one line of spinner to a full detail.
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        SkeletonTile(width: 118, height: 158, radius: 8)
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonLines(width: 200, lines: 3)
                            SkeletonLines(width: 140, lines: 2)
                        }
                    }
                    ForEach(0..<5, id: \.self) { _ in
                        SkeletonLines(width: 300, lines: 1)
                    }
                    Spacer()
                }
                .padding()
                .accessibilityLabel("正在加载影片详情")
                .accessibilityIdentifier("video.detailLoading")
            }
        }
        .themedPage()
        .tideDetailPresentation(presentation)
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: enabled) {
            if enabled { await load() }
            else { playing = nil; details = nil }
        }
        .sheet(item: $playing, onDismiss: {
            if let (line, episode) = queuedEpisode, let details {
                queuedEpisode = nil
                Task { await open(details: details, line: line, episode: episode, restart: true) }
            } else if resume != nil { dismiss() }
        }) { pending in
            VideoPlayerView(title: pending.episode ?? pending.title, play: pending.play,
                            provider: pending.provider, showTitle: pending.title,
                            startPosition: pending.start, nextEpisode: next(after: pending)) { position, seconds in
                let episodes = details?.lines.first { $0.id == pending.lineID }?.episodes
                let index = episodes?.firstIndex { $0.id == pending.episodeID }
                shelf.recordVideo(provider: pending.provider, videoID: pending.videoID, title: pending.title,
                                  cover: pending.cover, episode: pending.episode,
                                  lineID: pending.lineID, episodeID: pending.episodeID,
                                  seconds: position, duration: seconds,
                                  episodeIndex: index ?? 0, episodeCount: index == nil ? nil : episodes?.count)
            }
        }
    }

    private struct PendingPlay: Identifiable {
        let id = UUID()
        let provider: String
        let videoID: String
        let title: String
        let episode: String?
        let start: Double
        let lineID: String
        let episodeID: String
        let cover: String?
        let play: VideoPlay
    }

    private func load() async {
        guard enabled else { return }
        failure = nil
        do {
            let loaded = try await library.core.videoDetails(key: route.key, id: route.id)
            guard !Task.isCancelled, enabled else { return }
            let savedLine = shelf.entry(source: route.key, id: loaded.id)?.lineID
            lineID = loaded.lines.first { $0.id == savedLine }?.id
                ?? loaded.lines.first { !$0.episodes.isEmpty }?.id ?? loaded.lines.first?.id ?? ""
            details = loaded
            failure = nil
            guard let resume, !attemptedResume else { return }
            attemptedResume = true
            guard loaded.id == resume.id,
                  let line = loaded.lines.first(where: { $0.id == resume.lineID }),
                  let episode = line.episodes.first(where: { $0.id == resume.episodeID }) else {
                resumeNotice = "无法确认上次观看的剧集，请选择剧集。"
                return
            }
            lineID = line.id
            await open(details: loaded, line: line, episode: episode)
        } catch {
            failure = CoreError.readable(error.localizedDescription)
        }
    }

    private func next(after pending: PendingPlay) -> VideoPlayerView.NextEpisode? {
        guard let line = details?.lines.first(where: { $0.id == pending.lineID }),
              let index = line.episodes.firstIndex(where: { $0.id == pending.episodeID }),
              line.episodes.indices.contains(index + 1) else { return nil }
        let episode = line.episodes[index + 1]
        return .init(title: episode.title) { queuedEpisode = (line, episode) }
    }

    private func poster(for details: VideoDetails) -> String? {
        [details.cover, listingCover, route.cover, shelf.entry(source: route.key, id: details.id)?.cover]
            .compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func open(details: VideoDetails, line: VideoDetails.Line,
                      episode: VideoDetails.Line.Episode, restart: Bool = false) async {
        guard enabled, !opening else { return }
        opening = true
        playFailure = nil
        failedEpisode = episode
        retryFromStart = restart
        defer { opening = false }
        do {
            let play = try await library.core.videoPlay(key: route.key, itemID: details.id,
                                                        lineID: line.id, episodeID: episode.id)
            guard !Task.isCancelled, enabled else { return }
            guard play.isPlayable else {
                playFailure = "该资源无法直接播放，请重试或选择其他线路。"
                return
            }
            playing = PendingPlay(provider: route.key, videoID: details.id,
                                  title: details.title, episode: episode.title,
                                  start: restart ? 0 : shelf.playbackStart(provider: route.key, videoID: details.id,
                                                                          lineID: line.id, episodeID: episode.id) ?? 0,
                                  lineID: line.id, episodeID: episode.id,
                                  cover: poster(for: details), play: play)
        } catch {
            playFailure = CoreError.readable(error.localizedDescription)
        }
    }
}
