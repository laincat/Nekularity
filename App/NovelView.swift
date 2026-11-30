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
///
/// Deliberately plain: the interface is going to be rewritten, so this screen
/// only has to reach every novel call through the kit (`NovelCatalogCoordinator`
/// over `CoreClient`), not to look finished.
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
                    Text("从脚本链接安装 novel-js 小说源。")
                } actions: {
                    addSourceButton
                }
            } else if let catalog {
                list(catalog)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("小说")
        .toolbar {
            if !sources.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    addSourceButton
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
        .onAppear {
            if !sources.contains(where: { $0.key == sourceKey }) { sourceKey = sources.first?.key ?? "" }
        }
    }

    private var addSourceButton: some View {
        Button { addingSource = true } label: { Label("添加小说源", systemImage: "plus") }
            .accessibilityIdentifier("novel.addSource")
    }

    private func open() async {
        guard !sourceKey.isEmpty, sources.contains(where: { $0.key == sourceKey }) else { return }
        if catalog?.sourceKey == sourceKey { return }
        let made = NovelCatalogCoordinator(sourceKey: sourceKey, client: library.core)
        catalog = made
        query = ""
        await made.load()
    }

    @ViewBuilder
    private func list(_ catalog: NovelCatalogCoordinator) -> some View {
        List {
            if case .failed(let message) = catalog.state {
                Text(message).foregroundStyle(.red).accessibilityIdentifier("novel.error")
            }
            Section(header: Text(catalog.keyword.isEmpty ? "热门" : "“\(catalog.keyword)”的结果")) {
                ForEach(catalog.items) { item in
                    NavigationLink {
                        NovelDetailView(sourceKey: catalog.sourceKey, novelID: item.id, title: item.title)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline)
                            if let author = item.author, !author.isEmpty {
                                Text(author).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("novel.item.\(item.id)")
                }
                if catalog.state == .loading {
                    ProgressView()
                } else if catalog.hasMore {
                    Button("加载更多") { Task { await catalog.loadMore() } }
                        .accessibilityIdentifier("novel.more")
                } else if catalog.state == .loaded && catalog.items.isEmpty {
                    Text("没有结果").foregroundStyle(.secondary)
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
                    if let failure { Text(failure).foregroundStyle(.red) }
                }
            }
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
    @State private var reader: NovelReaderCoordinator?

    var body: some View {
        Group {
            if let reader {
                content(reader)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(reader?.detail?.title ?? title)
        .task {
            guard reader == nil else { return }
            let made = NovelReaderCoordinator(sourceKey: sourceKey, novelID: novelID, client: library.core, shelf: shelf)
            reader = made
            await made.loadDetail(autoOpenChapter: false)
        }
    }

    @ViewBuilder
    private func content(_ reader: NovelReaderCoordinator) -> some View {
        List {
            if case .failed(let message) = reader.state {
                Text(message).foregroundStyle(.red).accessibilityIdentifier("novel.error")
            }
            if let detail = reader.detail {
                Section {
                    if let author = detail.author, !author.isEmpty { Text("作者:\(author)") }
                    if let status = detail.status, !status.isEmpty { Text("状态:\(status)") }
                    if !detail.tags.isEmpty { Text(detail.tags.joined(separator: " · ")).font(.caption) }
                    if let summary = detail.summary, !summary.isEmpty {
                        Text(summary).font(.callout).accessibilityIdentifier("novel.summary")
                    }
                    Button(reader.isOnShelf ? "移出书架" : "加入书架") { _ = reader.toggleShelf() }
                        .accessibilityIdentifier("novel.shelf")
                    NavigationLink {
                        NovelAdaptView(sourceKey: sourceKey, novelID: detail.id, title: detail.title,
                                       chapters: detail.chapters)
                    } label: {
                        Label("改编为漫画", systemImage: "rectangle.3.group")
                    }
                    .accessibilityIdentifier("novel.adapt")
                }
                Section("目录(\(detail.chapters.count) 章)") {
                    ForEach(Array(detail.chapters.enumerated()), id: \.element.id) { index, chapter in
                        NavigationLink {
                            NovelReaderView(reader: reader, index: index)
                        } label: {
                            Text(chapter.title.isEmpty ? "第 \(index + 1) 章" : chapter.title)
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
    @State private var opened = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if opened, reader.currentChapter != nil {
                NovelChapterScroll(reader: reader)
                    .id(reader.currentChapter?.id)
                    .overlay { if reader.state == .loading { ProgressView() } }
            } else if case .failed(let message) = reader.state {
                Text(message).accessibilityIdentifier("novel.error")
                Button("重试") { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(reader.currentChapter?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard !opened else { return }
            await reader.openChapter(at: index, initialParagraph: initialParagraph)
            opened = reader.state == .loaded
        }
        .onDisappear { reader.flushProgress() }
    }
}

private struct NovelChapterScroll: View {
    let reader: NovelReaderCoordinator
    @State private var paragraph: Int?
    @State private var userScrolled = false

    init(reader: NovelReaderCoordinator) {
        self.reader = reader
        _paragraph = State(initialValue: reader.currentParagraphIndex > 0 ? reader.currentParagraphIndex : nil)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if case .failed(let message) = reader.state {
                    Text(message).foregroundStyle(.red).accessibilityIdentifier("novel.error")
                }
                if let chapter = reader.currentChapter {
                    Text(chapter.title).font(.title3.bold()).accessibilityIdentifier("novel.chapterTitle")
                }
                ForEach(Array(reader.document.paragraphs.enumerated()), id: \.offset) { offset, paragraph in
                    Text(paragraph)
                        .font(.body)
                        .accessibilityIdentifier("novel.paragraph.\(offset)")
                        .id(offset)
                }
                HStack {
                    Button("上一章") { Task { await reader.openPreviousChapter() } }
                        .disabled(!reader.hasPreviousChapter)
                        .accessibilityIdentifier("novel.previous")
                    Spacer()
                    Button("下一章") { Task { await reader.openNextChapter() } }
                        .disabled(!reader.hasNextChapter)
                        .accessibilityIdentifier("novel.next")
                }
                .padding(.top, 8)
            }
            .scrollTargetLayout()
            .padding(16)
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
