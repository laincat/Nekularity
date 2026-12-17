import NekularityKit
import SwiftUI
import UIKit

/// Chapters kept on this device.
///
/// This is a place to spend disk on purpose and to get it back: which chapters
/// are here, how big they are, and a delete that actually deletes. Downloads are
/// not a cache the system may evict, so they need a screen that says what they
/// cost. Each row shows a page of what it holds, because that is also what
/// opening it will show — the archive keeps pages, not covers.
struct DownloadsView: View {
    @Environment(DownloadStore.self) private var downloads

    private var groups: [(id: String, comic: String, chapters: [DownloadStore.Chapter])] {
        Dictionary(grouping: downloads.chapters.values, by: { "\($0.sourceKey)|\($0.comicID)" })
            .map { id, chapters in
                (id: id, comic: chapters.first?.comicTitle ?? "", chapters: chapters.sorted { $0.chapterTitle < $1.chapterTitle })
            }
            .sorted { ($0.comic, $0.id) < ($1.comic, $1.id) }
    }

    var body: some View {
        Group {
            if downloads.chapters.isEmpty && downloads.failures.isEmpty {
                StatePanel(state: .empty, title: "还没有下载",
                           message: "在漫画详情页的章节上长按即可下载。下载好的章节在这台设备上打开，不需要网络。",
                           identifier: "downloads.empty")
            } else {
                List {
                    if !downloads.failures.isEmpty {
                        // A failed attempt is the one state that used to be invisible:
                        // no chapter record means no row anywhere, so the chapter the
                        // user asked for simply never arrived.
                        Section("没有下载完成") {
                            ForEach(failed) { failure in
                                failedRow(failure)
                                    .swipeActions(edge: .trailing) {
                                        Button("删除", role: .destructive) {
                                            downloads.discardFailure(failure.id)
                                        }
                                    }
                            }
                        }
                    }
                    ForEach(groups, id: \.id) { group in
                        Section {
                            ForEach(group.chapters) { chapter in
                                // A downloaded chapter is readable with no network,
                                // but until now the only way in was back through a
                                // source that needs one. The row is the entry.
                                NavigationLink {
                                    ReaderRouteView(chapter: chapter)
                                } label: {
                                    row(chapter)
                                }
                            }
                        } header: {
                            HStack(spacing: 8) {
                                Text(group.comic)
                                Spacer(minLength: 8)
                                Text(Self.summary(group.chapters, bytes: group.chapters.reduce(Int64(0)) { $0 + downloads.bytes(in: $1) }))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !downloads.chapters.isEmpty {
                        Section {
                            LabeledContent("设备空间", value: Self.size(downloads.totalBytes))
                                .font(.footnote)
                            Label("完整下载的章节可离线打开。", systemImage: "wifi.slash")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .themedPage()
        .safeAreaInset(edge: .top) {
            if let failure = downloads.failure { Text(failure).font(.callout).foregroundStyle(.red).padding(8) }
        }
        .navigationTitle("下载")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Failures are part of what this screen holds now, so a screen with
            // only failures still needs a way to clear them; removeAll covers both.
            if !downloads.chapters.isEmpty || !downloads.failures.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("全部删除", role: .destructive) { downloads.removeAll() }
                }
            }
        }
    }

    /// Failures in a stable order, so a list that changes does not require a tap.
    private var failed: [DownloadStore.Failure] {
        downloads.failures.values.sorted { $0.id < $1.id }
    }

    private func failedRow(_ failure: DownloadStore.Failure) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(failure.request.comicTitle).font(.headline)
            HStack {
                Text(failure.request.chapterTitle)
                Spacer()
                Button("重试") { downloads.retry(failure.id) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("download.retry")
            }
            Text(failure.message).font(.caption).foregroundStyle(Color(.systemRed))
                .textSelection(.enabled)
        }
    }

    private func row(_ chapter: DownloadStore.Chapter) -> some View {
        let id = chapter.id
        let progress = downloads.progress[id]
        return HStack(alignment: .top, spacing: 12) {
            DownloadThumb(chapter: chapter)
            VStack(alignment: .leading, spacing: 4) {
                Text(chapter.chapterTitle).font(.system(.headline, design: .serif))
                HStack(spacing: 6) {
                    if downloads.active[id] == nil && !downloads.displayComplete(chapter) {
                        Text("缺少页图，请在详情页重新下载").foregroundStyle(.orange)
                    } else if let progress, progress.done < progress.total || progress.failure != nil {
                        if let failure = progress.failure {
                            Text(failure).foregroundStyle(Color(.systemRed))
                        } else {
                            Text("正在下载 \(progress.done)/\(progress.total)")
                        }
                    } else {
                        Text("\(chapter.files.count) 页")
                        Text("·")
                        Text("已存 \(Self.size(downloads.bytes(in: chapter)))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .task(id: chapter.id) { await downloads.verifyArchive(chapter) }
        .swipeActions {
            Button("删除", role: .destructive) {
                downloads.remove(sourceKey: chapter.sourceKey, comicID: chapter.comicID,
                                 chapterID: chapter.chapterID)
            }
        }
    }

    /// "3 话 · 42 MB" for a comic's group header.
    private static func summary(_ chapters: [DownloadStore.Chapter], bytes: Int64) -> String {
        "\(chapters.count) 话 · \(size(bytes))"
    }

    private static func size(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

/// The first archived page of a chapter, sized for a row.
///
/// Read on the main screen of a list, so the decode happens off the body and is
/// cached for the life of the row: a chapter page is a full-size photograph and
/// decoding one per redraw would cost more than the row is worth.
private struct DownloadThumb: View {
    let chapter: DownloadStore.Chapter
    @Environment(DownloadStore.self) private var downloads
    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(.secondary.opacity(0.14))
            .frame(width: 46, height: 64)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").font(.caption).foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
            .task(id: chapter.id) {
                guard image == nil, let data = downloads.firstPageData(of: chapter) else { return }
                image = await Self.thumbnail(data)
            }
    }

    private static func thumbnail(_ data: Data) async -> UIImage? {
        guard let full = UIImage(data: data) else { return nil }
        return await full.byPreparingThumbnail(ofSize: CGSize(width: 138, height: 192))
    }
}

/// A downloaded chapter opened on its own.
///
/// The archive supplies the current chapter and its pages, without an online
/// navigation catalog. Its original chapter position is recorded separately.
private struct ReaderRouteView: View {
    let chapter: DownloadStore.Chapter

    var body: some View {
        ReaderView(route: ReaderRoute(source: chapter.sourceKey,
                                     comicID: chapter.comicID,
                                     comicTitle: chapter.comicTitle,
                                     chapters: [], index: 0, archive: chapter))
    }
}
