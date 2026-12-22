import NekularityKit
import SwiftUI

/// What the adaptation screen needs from the environment: where projects and
/// rendered panels are written, the non-secret settings file, and the Keychain.
struct NovelAdaptContext: Sendable {
    let store: NovelAdaptStore
    let settings: NovelAdaptSettingsStore
    let keys: any NovelAdaptKeyStore
}

extension EnvironmentValues {
    @Entry var novelAdapt: NovelAdaptContext? = nil
}

/// Novel sources: pick one, browse its popular list or search it, open a book.
struct NovelView: View {
    @Environment(SourceLibrary.self) private var library
    @AppStorage("novelSource") private var sourceKey = ""
    @State private var catalog: NovelCatalogCoordinator?
    @State private var query = ""

    @State private var addingSource = false
    @State private var installRevision = 0

    private var sources: [PluginRecord] { library.novelSources.filter(\.enabled) }

    var body: some View {
        Group {
            if sources.isEmpty {
                ContentUnavailableView {
                    Label("没有可用的小说源", systemImage: "text.book.closed")
                } description: {
                    Text(library.novelSources.isEmpty ? "从脚本链接添加小说源。" : "请在资源库启用小说源，或添加其他来源。")
                } actions: {
                    addSourceButton
                }
            } else if let catalog, catalog.sourceKey == sourceKey, sources.contains(where: { $0.key == sourceKey }) {
                list(catalog)
            } else {
                ProgressView()
            }
        }
        .themedPage()
        .navigationTitle("小说")
        .toolbar {
            if !sources.isEmpty {
                ToolbarItem(placement: .primaryAction) { addSourceButton }
                ToolbarItem(placement: .primaryAction) {
                    Picker("小说源", selection: $sourceKey) {
                        ForEach(sources) { Text($0.name).tag($0.key) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("novel.sourcePicker")
                }
            }
        }
        .sheet(isPresented: $addingSource) {
            NovelSourceImportView { record in
                catalog = nil
                sourceKey = record.key
                installRevision += 1
                addingSource = false
            }
        }
        .searchable(text: $query, prompt: "搜索小说")
        .onSubmit(of: .search) { Task { await catalog?.load(keyword: query) } }
        .onChange(of: query) { _, text in
            // Clearing the field goes back to the popular list.
            if text.isEmpty, catalog?.keyword.isEmpty == false { Task { await catalog?.load() } }
        }
        .task(id: "\(installRevision):\(sourceKey)") { await open() }
        .onChange(of: sources.map(\.key), initial: true) { _, keys in
            if !keys.contains(sourceKey) {
                catalog = nil
                sourceKey = keys.first ?? ""
            }
        }
    }

    private var addSourceButton: some View {
        Button { addingSource = true } label: { Label("添加小说源", systemImage: "plus") }
            .accessibilityIdentifier("novel.addSource")
    }

    private func open() async {
        guard !sourceKey.isEmpty, sources.contains(where: { $0.key == sourceKey }) else { return }
        if let catalog, catalog.sourceKey == sourceKey {
            if catalog.state == .idle { await catalog.load(keyword: catalog.keyword) }
            return
        }
        let made = NovelCatalogCoordinator(sourceKey: sourceKey, client: library.core)
        catalog = made
        query = ""
        await made.load()
    }

    @ViewBuilder
    private func list(_ catalog: NovelCatalogCoordinator) -> some View {
        List {
            if case .failed(let message) = catalog.state {
                Text(message).foregroundStyle(Design.danger).accessibilityIdentifier("novel.error")
                Button("重试") {
                    Task {
                        if catalog.page > 0 { await catalog.loadMore() }
                        else { await catalog.load(keyword: catalog.keyword) }
                    }
                }
            }
            Section(header: Text(catalog.keyword.isEmpty ? "热门" : "“\(catalog.keyword)”的结果")) {
                ForEach(catalog.items) { item in
                    NavigationLink {
                        NovelDetailView(sourceKey: catalog.sourceKey, novelID: item.id, title: item.title)
                    } label: {
                        HStack(spacing: 14) {
                            DiscoverArtwork(comicSource: nil, cover: item.cover, symbol: "text.book.closed", novelSource: catalog.sourceKey)
                                .frame(width: 48, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.system(.headline, design: .serif))
                                if let author = item.author, !author.isEmpty {
                                    Text(author).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .accessibilityIdentifier("novel.item.\(item.id)")
                }
                if catalog.state == .loading {
                    ProgressView()
                } else if catalog.state == .loaded && catalog.hasMore {
                    Button("加载更多") { Task { await catalog.loadMore() } }
                        .accessibilityIdentifier("novel.more")
                } else if catalog.state == .loaded && catalog.items.isEmpty {
                    Text(catalog.keyword.isEmpty ? "该来源暂无热门小说。" : "没有找到相关小说，请换个关键词。")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct NovelSourceImportView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var installing = false
    @State private var failure: String?
    let installed: (PluginRecord) -> Void

    private var scriptURL: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("脚本链接") {
                    TextField("https://…/novel.js", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("novel.scriptURL")
                    Button("安装") {
                        guard let url = scriptURL, !installing else { return }
                        installing = true
                        failure = nil
                        Task {
                            defer { installing = false }
                            do { installed(try await library.installNovel(from: url)) }
                            catch { failure = error.localizedDescription }
                        }
                    }
                    .disabled(scriptURL == nil)
                    .accessibilityIdentifier("novel.installScript")
                    if installing { ProgressView() }
                    if let failure { Text(failure).foregroundStyle(Design.danger) }
                }
            }
            .themedPage()
            .navigationTitle("添加小说源")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .disabled(installing)
            .interactiveDismissDisabled(installing)
        }
    }
}

/// A book's metadata and chapter list, with the adaptation entry.
struct NovelDetailView: View {
    let sourceKey: String
    let novelID: String
    let title: String
    @Environment(SourceLibrary.self) private var library
    @Environment(NovelShelfStore.self) private var shelf
    @Environment(\.tidePresentation) private var presentation
    @State private var reader: NovelReaderCoordinator?
    @State private var shelfNotice: String?
    private var enabled: Bool { library.novelSources.contains { $0.key == sourceKey && $0.enabled } }

    var body: some View {
        Group {
            if !enabled {
                ContentUnavailableView("小说源不可用", systemImage: "text.book.closed", description: Text("请在资源库检查该来源。"))
            } else if let reader {
                content(reader)
            } else {
                ProgressView()
            }
        }
        .themedPage()
        .tideDetailPresentation(presentation)
        .navigationTitle(reader?.detail?.title ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: enabled) {
            guard enabled else { reader = nil; return }
            if let reader, reader.detail != nil { return }
            let made = NovelReaderCoordinator(sourceKey: sourceKey, novelID: novelID, client: library.core, shelf: shelf)
            reader = made
            await made.loadDetail(autoOpenChapter: false)
        }
    }

    @ViewBuilder
    private func content(_ reader: NovelReaderCoordinator) -> some View {
        List {
            if reader.detail == nil {
                if case .failed(let message) = reader.state {
                    Text(message).foregroundStyle(Design.danger).accessibilityIdentifier("novel.error")
                    Button("重试") { Task { await reader.loadDetail(autoOpenChapter: false) } }
                } else { ProgressView("正在读取目录…") }
            }
            if let detail = reader.detail {
                let saved = shelf.readingProgress(source: sourceKey, novelID: detail.id)
                let savedIndex = detail.chapters.firstIndex { $0.id == saved?.chapterID }
                Section {
                    MediaDetailHeader(source: sourceKey, cover: detail.cover,
                                      title: detail.title.isEmpty ? title : detail.title,
                                      titleFont: .system(.largeTitle, design: .serif, weight: .semibold), isNovel: true) {
                        if let author = detail.author, !author.isEmpty { Text("作者：\(author)") }
                        if let status = detail.status, !status.isEmpty {
                            Text("状态：\(status)").font(.caption).foregroundStyle(.secondary)
                        }
                    } action: {
                        if !detail.chapters.isEmpty {
                            NavigationLink {
                                NovelReaderView(reader: reader, index: savedIndex ?? 0,
                                                initialParagraph: savedIndex == nil ? 0 : saved?.paragraphIndex ?? 0)
                            } label: { Label(savedIndex == nil ? "开始阅读" : "继续阅读", systemImage: "book") }
                        }
                    }
                }
                Section {
                    if !detail.tags.isEmpty { Text(detail.tags.joined(separator: " · ")).font(.caption) }
                    Text(detail.summary.flatMap { $0.isEmpty ? nil : $0 } ?? "暂无简介")
                        .font(.callout).accessibilityIdentifier("novel.summary")
                    if saved != nil, savedIndex == nil { Text("上次阅读的章节已不可用，请重新选章。") }
                    Button(reader.isOnShelf ? "移出书架" : "加入书架") {
                        let kept = reader.toggleShelf()
                        shelfNotice = shelf.lastError ?? (kept ? "已加入书架" : "已移出书架")
                    }
                    .accessibilityIdentifier("novel.shelf")
                    if let shelfNotice { Text(shelfNotice).font(.caption).foregroundStyle(.secondary) }
                    NavigationLink {
                        NovelAdaptView(sourceKey: sourceKey, novelID: detail.id, title: detail.title,
                                       chapters: detail.chapters)
                    } label: {
                        Label("改编为漫画", systemImage: "rectangle.3.group")
                    }
                    .disabled(detail.chapters.isEmpty)
                    .accessibilityIdentifier("novel.adapt")
                }
                Section("目录(\(detail.chapters.count) 章)") {
                    if detail.chapters.isEmpty { Text("该来源暂无章节。").foregroundStyle(.secondary) }
                    ForEach(Array(detail.chapters.enumerated()), id: \.element.id) { index, chapter in
                        NavigationLink {
                            NovelReaderView(reader: reader, index: index,
                                            initialParagraph: index == savedIndex ? saved?.paragraphIndex ?? 0 : 0)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(chapter.title.isEmpty ? "第 \(index + 1) 章" : chapter.title)
                                if index == savedIndex { Text("上次阅读").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .accessibilityIdentifier("novel.chapter.\(chapter.id)")
                    }
                }
            }
        }
    }
}

/// Plain paragraphs of one chapter, with previous/next.
struct NovelReaderView: View {
    let reader: NovelReaderCoordinator
    let index: Int
    var initialParagraph = 0
    @Environment(SourceLibrary.self) private var library
    @State private var requestedIndex: Int?
    @State private var opened = false
    @State private var attempt = 0
    private var enabled: Bool { library.novelSources.contains { $0.key == reader.sourceKey && $0.enabled } }

    var body: some View {
        Group {
            if !enabled {
                ContentUnavailableView("小说源不可用", systemImage: "text.book.closed")
            } else if opened, reader.currentChapter != nil {
                NovelChapterScroll(reader: reader) { target in
                    opened = false
                    requestedIndex = target
                    attempt += 1
                }
                .id(reader.currentChapter?.id)
            } else if case .failed(let message) = reader.state {
                ContentUnavailableView {
                    Label("无法读取章节", systemImage: "exclamationmark.triangle")
                } description: { Text(message).accessibilityIdentifier("novel.error") } actions: {
                    Button("重试") { attempt += 1 }
                }
            } else {
                ProgressView()
            }
        }
        .themedPage()
        .navigationTitle(reader.currentChapter?.title ?? "")
        .tideImmersive()
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(enabled)-\(attempt)") {
            guard enabled, !opened else { return }
            await reader.openChapter(at: requestedIndex ?? index,
                                     initialParagraph: requestedIndex == nil ? initialParagraph : 0)
            if !Task.isCancelled { opened = reader.state == .loaded }
        }
        .onDisappear { reader.flushProgress() }
    }
}

private struct NovelChapterScroll: View {
    let reader: NovelReaderCoordinator
    @AppStorage("novelLargeText") private var largeText = false
    @AppStorage("novelBodySize") private var points = 18
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @State private var paragraph: Int?
    @State private var pendingRestoration: Int?
    @State private var userScrolled = false

    let selectChapter: (Int) -> Void

    init(reader: NovelReaderCoordinator, selectChapter: @escaping (Int) -> Void) {
        self.reader = reader
        self.selectChapter = selectChapter
        _pendingRestoration = State(initialValue: reader.currentParagraphIndex > 0 ? reader.currentParagraphIndex : nil)
    }

    var body: some View {
        ScrollViewReader { proxy in
            chapterScroll
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.containerSize.height > 0 && geometry.contentSize.height > 0
                } action: { _, laidOut in
                    guard laidOut, let target = pendingRestoration else { return }
                    pendingRestoration = nil
                    if !userScrolled { proxy.scrollTo(target, anchor: .top) }
                }
        }
    }

    private var chapterScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let chapter = reader.currentChapter {
                    Text(chapter.title).font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
                        .padding(.vertical, 12).accessibilityIdentifier("novel.chapterTitle")
                }
                ForEach(Array(reader.document.paragraphs.enumerated()), id: \.offset) { offset, paragraph in
                    Text(paragraph)
                        .font(.system(size: CGFloat(points + (largeText ? 4 : 0)) * scale, design: .serif))
                        .lineSpacing(7 * scale)
                        .accessibilityIdentifier("novel.paragraph.\(offset)")
                        .id(offset)
                }
                HStack {
                    Button("上一章") { selectChapter(reader.currentChapterIndex - 1) }
                        .disabled(!reader.hasPreviousChapter)
                        .accessibilityIdentifier("novel.previous")
                    Spacer()
                    Button("下一章") { selectChapter(reader.currentChapterIndex + 1) }
                        .disabled(!reader.hasNextChapter)
                        .accessibilityIdentifier("novel.next")
                }
                .controlSize(.large).buttonStyle(.bordered).padding(.top, 8)
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            Menu {
                Picker("正文字号", selection: $points) {
                    ForEach(Array(stride(from: 16, through: 28, by: 2)), id: \.self) { Text("\($0) pt").tag($0) }
                }
                Toggle("放大正文", isOn: $largeText)
            } label: { Label("阅读字号", systemImage: "textformat.size") }
        }
        .safeAreaInset(edge: .bottom) {
            let count = max(1, reader.document.paragraphs.count)
            HStack {
                Text("第 \(reader.currentChapterIndex + 1) / \(reader.chapters.count) 章").font(.caption.monospacedDigit())
                ProgressView(value: Double(min(count, (paragraph ?? 0) + 1)), total: Double(count)).tint(Tide.coral)
                Text("\(points + (largeText ? 4 : 0)) pt").font(.caption.monospacedDigit())
                    .accessibilityIdentifier("novel.effectiveSize")
            }.padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
        }
        .scrollPosition(id: $paragraph, anchor: .top)
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { userScrolled = true }
        }
        .onChange(of: paragraph) { _, position in
            if userScrolled, let position { reader.updateReadingPosition(paragraphIndex: position) }
        }
    }
}
