import NekularityKit
import SwiftUI

/// Reading rows for the active profile's home screen. A row's accessibility
/// identifier includes its kind, source and work ID, e.g. `rex.reading.novel.novel_probe.n1`.
struct RexContinueReading: View {
    var featured = false
    var readingEntry: ReadingEntry? = nil
    @Environment(ShelfStore.self) private var comics
    @Environment(NovelShelfStore.self) private var novels
    @Environment(SourceLibrary.self) private var library

    private var recent: [ReadingEntry] {
        let entries = novels.progress.map(ReadingEntry.novel)
            + comics.history.filter { !$0.isVideo }.map(ReadingEntry.comic)
        return Array(entries.sorted { $0.time > $1.time }.prefix(6))
    }

    var body: some View {
        let entries = readingEntry.map { [$0] } ?? recent
        if entries.isEmpty {
            Text("还没有阅读记录").foregroundStyle(.secondary)
                .accessibilityIdentifier("rex.reading.empty")
        } else {
            ResumePages(entries: entries, id: \.id, paged: featured && readingEntry == nil) { entry in
                let source = entry.source(in: library)
                let novelSource = source?.isNovel == true ? entry.sourceKey : nil
                let reason = source == nil ? "来源已移除" : (source?.enabled == false ? "来源已停用" : nil)
                NavigationLink {
                    ReadingDestination(entry: entry)
                } label: {
                    ResumeCard(style: featured ? .reading : .compact, title: entry.title, sourceName: source?.name ?? entry.sourceKey,
                               comicSource: source?.isComic == true ? entry.sourceKey : nil,
                               novelSource: novelSource,
                               cover: reason == nil ? entry.cover : nil, symbol: entry.symbol,
                               position: entry.position, percent: entry.percent, badge: entry.badge,
                               action: reason ?? "继续阅读", actionSymbol: reason == nil ? "book.fill" : "exclamationmark.circle")
                }
                .buttonStyle(.plain)
                .disabled(reason != nil)
                .accessibilityIdentifier("rex.reading.\(entry.id)")
            }
        }
    }
}

/// Draw the aspect-fill crop inside the proposed bounds. An oversized image
/// subview can enlarge its parent button's AX frame even when pixels are clipped.
struct ResumeArtwork: View {
    let image: Image

    var body: some View {
        Canvas { context, size in
            let resolved = context.resolve(image)
            let source = resolved.size
            guard source.width > 0, source.height > 0 else { return }
            let scale = max(size.width / source.width, size.height / source.height)
            let width = source.width * scale
            let height = source.height * scale
            context.draw(resolved, in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                              width: width, height: height))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Source-aware artwork shared by progress rows and the featured shelf.
struct DiscoverArtwork: View {
    /// Comic covers use the plugin’s thumbnail request and cookie partition.
    /// Media posters and novel covers are direct image URLs.
    let comicSource: String?
    let cover: String?
    let symbol: String
    var localFile: URL? = nil
    var videoSource: String? = nil
    var novelSource: String? = nil
    var mediaServerID: String? = nil
    var maxPixel = 400
    var heroWindow: TideLayout? = nil
    var resumeArtwork = false

    @ViewBuilder private func positioned<Art: View>(@ViewBuilder art: () -> Art) -> some View {
        if let heroWindow { TideHeroCrop(window: heroWindow) { art() } }
        else { art() }
    }

    var body: some View {
        Rectangle().fill(.tint.opacity(0.14)).overlay {
            if let cover, !cover.isEmpty {
                if let comicSource {
                    positioned {
                        SourceImage(key: .init(source: comicSource, url: cover, isThumbnail: true),
                                    maxPixel: maxPixel, failureSymbol: symbol, resumeArtwork: resumeArtwork)
                    }
                } else if let videoSource {
                    SourceImage(key: .init(videoPosterSource: videoSource, url: cover),
                                maxPixel: 400, failureSymbol: symbol, resumeArtwork: resumeArtwork)
                } else if let novelSource {
                    SourceImage(key: .init(novelSource: novelSource, url: cover), maxPixel: maxPixel,
                                failureSymbol: symbol, resumeArtwork: resumeArtwork)
                } else if let mediaServerID {
                    SourceImage(key: .init(serverID: mediaServerID, url: cover), maxPixel: maxPixel,
                                failureSymbol: symbol, resumeArtwork: resumeArtwork)
                } else {
                    fallback
                }
            } else if let localFile {
                fallback
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay { LibraryFilePoster(url: localFile, resumeArtwork: resumeArtwork) }
            } else {
                fallback
            }
        }
        .clipped().accessibilityHidden(true)
    }

    private var fallback: some View {
        Image(systemName: symbol).font(.title2).foregroundStyle(.tint)
    }
}

struct ResumePages<Entry, ID: Hashable, Card: View>: View {
    let entries: [Entry]
    let id: KeyPath<Entry, ID>
    let paged: Bool
    @ViewBuilder let card: (Entry) -> Card

    var body: some View {
        if paged {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(entries, id: id) { entry in
                        card(entry)
                            .containerRelativeFrame(.horizontal) { width, _ in
                                width > 680 ? (width - 20) / 3 : min(300, width * 0.74)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        } else {
            ForEach(entries, id: id, content: card)
        }
    }
}

struct ResumeCard: View {
    enum Style { case compact, reading, video }
    let style: Style
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let sourceName: String
    let comicSource: String?
    let cover: String?
    let symbol: String
    let position: String
    let percent: Int?
    let badge: String?
    @Environment(\.tideLayout) private var window
    @ScaledMetric(relativeTo: .title3) private var cardScale: CGFloat = 1
    let action: String
    let actionSymbol: String
    var localFile: URL? = nil
    var videoSource: String? = nil
    var novelSource: String? = nil
    var mediaServerID: String? = nil

    var body: some View {
        // The enclosing Button or NavigationLink owns the action. Give it one
        // label element regardless of the number of text and progress children.
        content
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([sourceName, title, position, action].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityValue(percent.map { "\(min(100, max(0, $0)))%" } ?? "")
    }

    @ViewBuilder private var content: some View {
        switch style {
        case .compact: compactCard
        case .reading, .video:
            VStack(alignment: .leading, spacing: 6) {
                DiscoverArtwork(comicSource: comicSource, cover: cover, symbol: symbol, localFile: localFile,
                                videoSource: videoSource, novelSource: novelSource, mediaServerID: mediaServerID,
                                resumeArtwork: true)
                    .aspectRatio(1.84, contentMode: .fit)
                    .overlay(Tide.shade)
                    .overlay(alignment: .bottomLeading) {
                        if !typeSize.isAccessibilitySize {
                            let size = min(34, max(21, window.width * (window.hasRail ? 0.023 : 0.06)))
                            Text(title).font(Tide.displayFont(for: title, size: CGFloat(size) * cardScale))
                                .foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.75)
                                .padding(.leading, window.hasRail ? 24 : 16).padding(.trailing, 12)
                                .padding(.bottom, badge == nil ? 16 : 36)
                                .accessibilityHidden(true)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let badge {
                            Text(badge).font(.caption2.bold().monospacedDigit()).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6))
                                .padding(10).accessibilityHidden(true)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if let percent {
                            ProgressView(value: Double(min(100, max(0, percent))), total: 100)
                                .tint(style == .video ? Tide.teal : Tide.coral).accessibilityLabel("进度")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(title).font(.subheadline.bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(position).font(.footnote).foregroundStyle(.primary.opacity(0.8))
                if actionSymbol == "exclamationmark.circle" { Text(action).font(.caption) }
            }
        }
    }

    private var compactCard: some View {
        HStack(alignment: .top, spacing: 12) {
            DiscoverArtwork(comicSource: comicSource, cover: cover, symbol: symbol, localFile: localFile,
                            videoSource: videoSource, novelSource: novelSource, mediaServerID: mediaServerID,
                            resumeArtwork: true)
                .frame(width: 68, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 5) {
                Text(sourceName).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(title).font(.headline).lineLimit(2)
                if !position.isEmpty { Text(position).font(.caption).foregroundStyle(.secondary) }
                if let percent {
                    ProgressView(value: Double(min(100, max(0, percent))), total: 100)
                        .accessibilityLabel("进度")
                }
                Label(action, systemImage: actionSymbol)
                    .font(.caption.bold()).foregroundStyle(.tint)
                    .padding(.vertical, 4).padding(.horizontal, 9)
                    .background(.tint.opacity(0.10), in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(.background.opacity(0.76), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

enum ReadingEntry: Identifiable {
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
    var sourceKey: String {
        switch self { case .novel(let n): n.source; case .comic(let c): c.source }
    }
    var cover: String? {
        switch self { case .novel(let n): n.cover; case .comic(let c): c.cover }
    }
    var percent: Int? {
        switch self { case .novel(let n): n.percent; case .comic(let c): c.percent }
    }
    var badge: String? {
        if case .comic(let entry) = self, let page = entry.page, page > 0 {
            if let total = entry.pageCount, total >= page { return "\(page) / \(total)" }
            return "第 \(page) 页"
        }
        return percent.map { "\(min(100, max(0, $0)))%" }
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

struct ReadingDestination: View {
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
