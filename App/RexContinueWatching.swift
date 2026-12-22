import NekularityKit
import SwiftUI

struct RexContinueWatching: View {
    var featured = false
    var historyEntry: ShelfHistory? = nil
    @Environment(ShelfStore.self) private var shelf
    @Environment(SourceLibrary.self) private var library
    @Environment(VideoLibraryStore.self) private var media
    @Environment(MediaServerStore.self) private var servers
    @State private var playing: Playback?
    @State private var error: String?

    private struct Playback: Identifiable {
        let id = UUID()
        let entry: ShelfHistory
        let url: String
        let start: Double
        var local: VideoLibraryStore.Item?
        var server: MediaServer?
    }

    private var client: MediaServerClient {
        .live(deviceID: ProcessInfo.processInfo.environment["NK_MEDIA_DEVICE"] ?? "nekularity-ios")
    }

    var body: some View {
        let entries = historyEntry.map { [$0] } ?? Array(shelf.history.lazy.filter { $0.resumeSeconds != nil }.prefix(5))
        VStack(alignment: .leading, spacing: 8) {
            if entries.isEmpty {
                Text("没有看到一半的视频").font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("rex.continueWatching.empty")
            }
            ResumePages(entries: entries, id: \.key, paged: featured && historyEntry == nil) { entry in
                row(entry)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(historyEntry == nil || featured ? "rex.continueWatching.row.\(entry.key)" : "history.video.\(entry.key)")
            }
        }
        .sheet(item: $playing) { item in
            VideoPlayerView(title: item.entry.title, play: VideoPlay(url: item.url, format: "mp4"),
                            provider: item.server?.displayName ?? item.entry.source, showTitle: item.entry.title,
                            startPosition: item.start) { position, duration in
                if let local = item.local { media.update(local, position: position, seconds: duration) }
                if let server = item.server, let token = servers.token(for: server) {
                    Task {
                        try? await client.reportProgress(server: server, token: token, itemID: item.entry.id,
                                                         seconds: position)
                    }
                }
                shelf.recordVideo(provider: item.server?.displayName ?? item.entry.source,
                                  videoID: item.entry.id, title: item.entry.title,
                                  cover: item.server == nil ? item.entry.cover : nil,
                                  episode: item.entry.chapter, serverID: item.server?.id,
                                  seconds: position, duration: duration)
            }
        }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        }
    }

    @ViewBuilder
    private func row(_ entry: ShelfHistory) -> some View {
        if entry.serverID != nil {
            Button { openServer(entry) } label: { label(entry) }
        } else if entry.lineID == nil, entry.episodeID == nil,
                  ["本地", "本机"].contains(entry.source) {
            Button { openLocal(entry) } label: { label(entry) }
        } else if library.sources.contains(where: { $0.key == entry.source && $0.isVideo && $0.enabled }),
                  entry.lineID != nil || !servers.servers.contains(where: { $0.displayName == entry.source }) {
            NavigationLink {
                VideoDetailView(route: VideoRoute(key: entry.source, id: entry.id, title: entry.title), resume: entry)
            } label: { label(entry) }
        } else {
            Button { error = "原视频来源不可用，请在视频源或媒体库中重新选择。" } label: {
                label(entry, unavailable: true)
            }
        }
    }

    private func label(_ entry: ShelfHistory, unavailable: Bool = false) -> some View {
        let server = servers.servers.first { $0.id == entry.serverID }
        let provider = library.sources.first { entry.serverID == nil && $0.isVideo && $0.key == entry.source }
        let clock = PlaybackProgress.clock(Double(entry.seconds ?? 0))
        let isLocal = entry.serverID == nil && entry.lineID == nil && entry.episodeID == nil
            && ["本地", "本机"].contains(entry.source)
        let file = isLocal ? media.items.first(where: { $0.id == entry.id }).map { media.url(for: $0) } : nil
        return ResumeCard(style: featured ? .video : .compact, title: entry.title, sourceName: server?.displayName ?? provider?.name ?? entry.source,
                          comicSource: nil, cover: entry.serverID == nil ? entry.cover : nil, symbol: "film",
                          position: [entry.chapter, clock].compactMap { $0 }.joined(separator: " · "),
                          percent: entry.videoPercent, badge: entry.seconds == nil ? nil : clock,
                          action: unavailable ? "来源不可用" : "继续播放",
                          actionSymbol: unavailable ? "exclamationmark.circle" : "play.fill", localFile: file,
                          videoSource: entry.serverID == nil && !isLocal ? provider?.key : nil,
                          mediaServerID: entry.serverID, mediaItemID: entry.id)
    }

    private func openLocal(_ entry: ShelfHistory) {
        guard let item = media.items.first(where: { $0.id == entry.id }),
              FileManager.default.isReadableFile(atPath: media.url(for: item).path) else {
            error = "找不到本机视频，请重新导入。"
            return
        }
        playing = Playback(entry: entry, url: media.url(for: item).absoluteString,
                           start: entry.resumeSeconds ?? 0, local: item)
    }

    private func openServer(_ entry: ShelfHistory) {
        guard let serverID = entry.serverID, let saved = shelf.entry(serverID: serverID, id: entry.id),
              let server = servers.servers.first(where: { $0.id == serverID }),
              let token = servers.token(for: server) else {
            error = "原媒体服务器不可用，请检查连接和登录状态。"
            return
        }
        do {
            let url = try client.playURL(server: server, token: token, item: MediaItem(id: entry.id, title: entry.title))
            playing = Playback(entry: saved, url: url, start: saved.resumeSeconds ?? 0, server: server)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
