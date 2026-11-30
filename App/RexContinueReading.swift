import NekularityKit
import SwiftUI

/// Reading rows for the active profile's home screen. A row's accessibility
/// identifier includes its kind, source and work ID, e.g. `rex.reading.novel.novel_probe.n1`.
struct RexContinueReading: View {
    @Environment(ShelfStore.self) private var comics
    @Environment(NovelShelfStore.self) private var novels
    @Environment(SourceLibrary.self) private var library

    private var recent: [ReadingEntry] {
        let entries = novels.progress.map(ReadingEntry.novel)
            + comics.history.filter { !$0.isVideo }.map(ReadingEntry.comic)
        return Array(entries.sorted { $0.time > $1.time }.prefix(6))
    }

    var body: some View {
        let entries = recent
        if entries.isEmpty {
            Text("还没有阅读记录").foregroundStyle(.secondary)
                .accessibilityIdentifier("rex.reading.empty")
        } else {
            ForEach(entries) { entry in
                let source = entry.source(in: library)
                let reason = source == nil ? "来源已移除" : (source?.enabled == false ? "来源已停用" : nil)
                NavigationLink {
                    ReadingDestination(entry: entry)
                } label: {
                    HStack {
                        Image(systemName: entry.symbol).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title).font(.headline)
                            Text([entry.position, reason].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(reason != nil)
                .accessibilityIdentifier("rex.reading.\(entry.id)")
            }
        }
    }
}

private enum ReadingEntry: Identifiable {
    case novel(NovelReadingProgress)
    case comic(ShelfHistory)

    var id: String {
        switch self {
        case .novel(let n): "novel.\(n.source).\(n.novelID)"
        case .comic(let c): "comic.\(c.source).\(c.id)"
        }
    }
    var title: String {
        switch self { case .novel(let n): n.title; case .comic(let c): c.title }
    }
    var time: Int {
        switch self { case .novel(let n): n.updatedAt; case .comic(let c): c.time }
    }
    var symbol: String {
        switch self { case .novel: "text.book.closed"; case .comic: "book" }
    }
    var position: String {
        switch self {
        case .novel(let n):
            return [n.chapterTitle, "第 \(max(0, min(n.paragraphIndex, Int.max - 1)) + 1) 段"].compactMap { $0 }.joined(separator: " · ")
        case .comic(let c):
            return [c.chapter, c.page.map { "第 \($0) 页" }].compactMap { $0 }.joined(separator: " · ")
        }
    }

    @MainActor func source(in library: SourceLibrary) -> PluginRecord? {
        switch self {
        case .novel(let n): library.novelSources.first { $0.key == n.source }
        case .comic(let c): library.comicSources.first { $0.key == c.source }
        }
    }
}

private struct ReadingDestination: View {
    let entry: ReadingEntry
    @Environment(SourceLibrary.self) private var library
    @Environment(NovelShelfStore.self) private var novels
    @State private var comic: ReaderRoute?
    @State private var novel: NovelReaderCoordinator?
    @State private var chapterIndex = 0
    @State private var paragraph = 0
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if entry.source(in: library)?.enabled != true {
                Text("来源不可用").accessibilityIdentifier("rex.reading.unavailable")
            } else if let comic {
                ReaderView(route: comic)
            } else if let novel {
                NovelReaderView(reader: novel, index: chapterIndex, initialParagraph: paragraph)
            } else if let failure {
                VStack {
                    Text(failure).accessibilityIdentifier("rex.reading.unavailable")
                    Button("重试") { attempt += 1 }.accessibilityIdentifier("rex.reading.retry")
                }
            } else { ProgressView() }
        }
        .task(id: attempt) { await resolve() }
    }

    private func resolve() async {
        guard entry.source(in: library)?.enabled == true, comic == nil, novel == nil else { return }
        failure = nil
        switch entry {
        case .comic(let saved):
            do {
                let detail = try await library.core.details(key: saved.source, comicID: saved.id)
                guard !Task.isCancelled else { return }
                guard let index = saved.resumeChapter(in: detail.chapters) else {
                    failure = "原章节已不可用"
                    return
                }
                comic = ReaderRoute(source: saved.source, comicID: saved.id, comicTitle: saved.title,
                                    author: saved.author, cover: saved.cover, chapters: detail.chapters, index: index)
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        case .novel(let saved):
            let reader = NovelReaderCoordinator(sourceKey: saved.source, novelID: saved.novelID,
                                                client: library.core, shelf: novels)
            await reader.loadDetail(autoOpenChapter: false)
            guard !Task.isCancelled else { return }
            if case .failed(let message) = reader.state { failure = message; return }
            guard let index = reader.chapters.firstIndex(where: { $0.id == saved.chapterID }) else {
                failure = "原章节已不可用"
                return
            }
            chapterIndex = index
            paragraph = saved.paragraphIndex
            novel = reader
        }
    }
}
