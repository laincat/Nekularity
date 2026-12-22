import NekularityKit
import Observation
import SwiftUI

/// Search one source.
struct SearchView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(ThemeStore.self) private var themes
    @AppStorage("searchSource") private var sourceKey = ""
    /// The remembered range, written only when the user picks one.
    @AppStorage("searchScope") private var storedScope: SearchModel.Scope = .current
    /// Set by the 全源搜索 entry: that entry promised every source *this time*, and
    /// honouring it by overwriting the remembered preference would quietly move a
    /// user who always searches one source into the all-sources view for good.
    @State private var allSourcesThisVisit: Bool
    private let onSearch: ((String) -> Void)?

    init(startsInAllSources: Bool = false, initialQuery: String = "",
         onSearch: ((String) -> Void)? = nil) {
        self.onSearch = onSearch
        _allSourcesThisVisit = State(initialValue: startsInAllSources)
        _query = State(initialValue: initialQuery)
        _submitted = State(initialValue: SearchKeyword(initialQuery))
    }
    private var scope: SearchModel.Scope { allSourcesThisVisit ? .all : storedScope }
    private var scopeSelection: Binding<SearchModel.Scope> {
        Binding(get: { scope }, set: { allSourcesThisVisit = false; storedScope = $0 })
    }
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var medium = TideSearchKind.comics
    @State private var submitted: SearchKeyword?
    @State private var revision = 0
    @State private var completedRequest: ComicRequest?
    @State private var linkRequest: LinkRequest?
    @State private var linkNotice: String?

    private struct Selection: Equatable {
        let medium: TideSearchKind
        let scope: SearchModel.Scope
        let source: String
        let keys: [String]
    }

    private struct LinkRequest: Equatable {
        let id = UUID()
        let text: String
        let selection: Selection
    }

    private struct ComicRequest: Equatable {
        let keyword: SearchKeyword
        let scope: SearchModel.Scope
        let keys: [String]
        let revision: Int
    }
    @Environment(SearchHistoryStore.self) private var searches
    @State private var model = SearchModel()
    /// A pasted link one of the sources recognised: the comic to open.
    @State private var opened: ComicRoute?

    private var sources: [PluginRecord] { library.comicSources.filter(\.enabled) }

    private var input: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selection: Selection { Selection(medium: medium, scope: scope, source: sourceKey, keys: sources.map(\.key)) }
    private var activeKeyword: SearchKeyword? { submitted?.value == input ? submitted : nil }
    private var comicRequest: ComicRequest? {
        guard medium == .comics, let keyword = activeKeyword else { return nil }
        let keys = scope == .current ? sources.map(\.key).filter { $0 == sourceKey } : sources.map(\.key)
        guard !keys.isEmpty else { return nil }
        return ComicRequest(keyword: keyword, scope: scope, keys: keys, revision: revision)
    }

    var body: some View {
        let comicRequest = comicRequest
        let linkRequest = linkRequest
        return VStack(spacing: 0) {
            if !sources.isEmpty && medium == .comics { scopeBar }
            if !sources.isEmpty || medium != .comics { field }
            if library.sources.contains(where: { $0.enabled && ($0.isVideo || $0.isNovel) }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TideSearchKind.allCases, id: \.self) { kind in
                            Button { medium = kind } label: {
                                Text(kind.rawValue).font(.subheadline.weight(.medium)).padding(.horizontal, 18)
                                    .frame(minHeight: 36).background(.tint.opacity(kind == medium ? 0.17 : 0.04), in: Capsule())
                                    .frame(minHeight: 44)
                            }
                            .accessibilityAddTraits(kind == medium ? .isSelected : [])
                            .accessibilityIdentifier("tide.search." + kind.rawValue)
                        }
                    }.padding(.horizontal, 16)
                }
            }
            if medium == .comics && !sources.isEmpty { filters }
            if let linkNotice {
                Text(linkNotice).font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .accessibilityIdentifier("search.linkNotice")
            }
            if medium != .comics, let keyword = activeKeyword {
                TideSearchResults(kind: medium, keyword: keyword)
            } else if medium != .comics || sources.isEmpty || (!model.loading && !model.searched && model.error == nil && model.hits.isEmpty) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        categoryRoutes
                        if sources.isEmpty && medium == .comics {
                            ContentUnavailableView("没有可用的漫画源", systemImage: "puzzlepiece.extension",
                                                   description: Text("先在“漫画源”里添加并启用一个源。"))
                        } else if !searches.queries.isEmpty {
                            recent
                        }
                    }
                    .padding(16)
                }
            } else {
                results
            }
        }
        .themedPage()
        .navigationTitle("搜索")
        .navigationDestination(item: $opened) { ComicDetailView(route: $0) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !sources.isEmpty && medium == .comics && scope == .current {
                ToolbarItem(placement: .primaryAction) {
                    Picker("漫画源", selection: $sourceKey) {
                        ForEach(sources) { Text($0.name).tag($0.key) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("search.source")
                }
            }
        }
        .onChange(of: sources.map(\.key), initial: true) { _, keys in
            if !keys.contains(sourceKey) { sourceKey = keys.first ?? "" }
        }
        .task(id: sourceKey) { await model.prepare(library.core, source: sourceKey) }
        .onChange(of: query) {
            if submitted?.value != input { submitted = nil }
            if self.linkRequest?.text != input { self.linkRequest = nil; linkNotice = nil }
        }
        .onChange(of: selection) {
            if self.linkRequest?.selection != selection { self.linkRequest = nil; linkNotice = nil }
        }
        .task(id: comicRequest) {
            guard !Task.isCancelled else { return }
            if let comicRequest {
                guard completedRequest != comicRequest else { return }
                completedRequest = nil
                await model.search(library.core, sources: comicRequest.keys,
                                   keyword: comicRequest.keyword, scope: comicRequest.scope)
                if !Task.isCancelled { completedRequest = comicRequest }
                #if DEBUG
                if comicRequest.scope == .current { reportCompletion("comic", input: comicRequest.keyword.value) }
                #endif
            } else { completedRequest = nil; model.clear() }
        }
        .task(id: linkRequest) {
            if let linkRequest {
                await resolve(linkRequest)
                #if DEBUG
                reportCompletion("owner", input: linkRequest.text)
                #endif
            }
        }
        .onDisappear {
            if self.linkRequest != nil { self.linkRequest = nil; linkNotice = nil }
            if comicRequest != nil && completedRequest == nil && model.hits.isEmpty {
                submitted = nil
                model.clear()
            }
        }
    }

    /// Keep both choices visible independently of the back button and source name.
    /// At large text sizes the labels can wrap within equal-width touch targets.
    private var scopeBar: some View {
        HStack(spacing: 4) {
            ForEach(SearchModel.Scope.allCases) { option in
                Button { scopeSelection.wrappedValue = option } label: {
                    Text(option.title).font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.tint.opacity(scope == option ? 0.15 : 0), in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(scope == option ? .isSelected : [])
            }
        }
        .background(themes.active.cardSurface, in: Capsule())
        .accessibilityElement(children: .contain).accessibilityLabel("范围")
        .frame(maxWidth: 520).padding(.horizontal, 16).padding(.top, 4)
    }

    private var categoryRoutes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按类别浏览").font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 225), spacing: 12)], spacing: 12) {
                if !sources.isEmpty {
                    NavigationLink {
                        List(sources) { source in
                            NavigationLink(source.name) {
                                CategoryBrowser(source: source.key).navigationTitle(source.name)
                            }
                        }
                        .navigationTitle("漫画分类").themedPage()
                    } label: { routeLabel("漫画分类", symbol: "square.grid.2x2", detail: "按漫画源浏览分类") }
                }
                NavigationLink { NovelView() } label: {
                    routeLabel("搜索小说", symbol: "text.book.closed", detail: "小说源与书架")
                }
                .accessibilityLabel("搜索小说")
                NavigationLink { VideoView(startsInSources: true) } label: {
                    routeLabel("搜索视频", symbol: "play.rectangle", detail: "在线视频源")
                }
                .accessibilityLabel("搜索视频")
            }
            .buttonStyle(.plain)

        }
    }

    private func routeLabel(_ title: String, symbol: String, detail: String) -> some View {
        CollectionRow(title: title, detail: detail, symbol: symbol)
            .glassCard(padding: 12)
    }

    /// The failed sources by name, for the footer and for the empty state.
    private var failedSourceNames: String {
        model.failedSources
            .map { key in library.sources.first { $0.key == key }?.name ?? key }
            .joined(separator: "、")
    }

    /// Where the keyword is typed.
    @ViewBuilder private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(medium == .comics ? "漫画关键词" : "搜索作品名称或题材", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { start() }
                .accessibilityIdentifier("search.field")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("清除关键词")
                .accessibilityIdentifier("search.clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Design.smallRadius).fill(themes.active.cardSurface))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// The source's own search filters, one choice per group. A merged search
    /// shows none: the groups belong to one source, and choosing for every
    /// source at once would be a different feature.
    @ViewBuilder private var filters: some View {
        if scope == .current, !model.groups.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(model.groups.enumerated()), id: \.offset) { index, group in
                        Menu {
                            ForEach(Array(group.values.enumerated()), id: \.offset) { slot, value in
                                Button {
                                    model.choose(value, group: index)
                                    // Re-run so the choice reaches search.load;
                                    // an empty screen would look like a filter
                                    // that did nothing.
                                    if model.searched && activeKeyword != nil { revision += 1 }
                                } label: {
                                    Text(model.isSelected(value, group: index)
                                         ? "✓ " + groupLabel(group, slot)
                                         : groupLabel(group, slot))
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(group.label)
                                    .foregroundStyle(.secondary)
                                Text(model.choiceLabel(at: index))
                            }
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().stroke(.quaternary))
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder private var results: some View {
        if let error = model.error, model.hits.isEmpty {
            let offline = ScreenState.of(error) == .offline
            StatePanel(state: offline ? .offline : .error,
                       title: offline ? "这台设备现在没有网络" : "搜索失败",
                       message: offline ? "下载好的章节仍可阅读。连上网络后重试。" : error,
                       actions: .one("重试") { revision += 1 },
                       identifier: "search.error")
        } else if model.hits.isEmpty {
            if model.loading {
                // The results keep their shape while the sources answer, so the
                // screen does not flash an empty grid first.
                ScrollView {
                    LazyVGrid(columns: ComicCard.columns(for: typeSize), spacing: 16) {
                        ForEach(0..<6, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 6) {
                                SkeletonTile(width: 128, height: 178)
                                SkeletonLines(width: 110, lines: 2)
                            }
                        }
                    }
                    .padding()
                }
                .accessibilityIdentifier("search.loading")
            } else if model.searched {
                // A source that failed is not a source that found nothing. With an
                // empty screen the generic "no results" reads as "the sites have
                // nothing", so the ones that did not answer are named here — the
                // desktop client makes the same distinction.
                if model.failedSources.isEmpty {
                    StatePanel(state: .empty, title: "没有找到「\(model.keyword)」",
                               message: "换一个关键词,或把搜索范围改成全部源。",
                               actions: .one("清空关键词") { query = "" },
                               identifier: "search.empty")
                } else {
                    StatePanel(state: .error, title: "没有结果",
                               message: "未能完成搜索的源:" + failedSourceNames,
                               actions: .one("重试") { revision += 1 },
                               identifier: "search.partial")
                }
            }
        } else {
            ScrollView {
                LazyVGrid(columns: ComicCard.columns(for: typeSize), spacing: 16) {
                    ForEach(model.hits) { hit in
                        NavigationLink {
                            ComicDetailView(route: ComicRoute(source: hit.source, comic: hit.comic))
                        } label: {
                            ComicCard(source: hit.source, comic: hit.comic, showsSource: model.scope == .all)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.hit." + hit.id)
                        .onAppear {
                            if model.error == nil, hit.id == model.hits.last?.id {
                                Task { await model.loadMore(library.core) }
                            }
                        }
                    }
                }
                .padding()
                // Tagged so a case can tell the result grid from the filter
                // chips' own horizontal scroll view at the top of this screen.
                .accessibilityIdentifier("search.results")
                if model.loading { ProgressView().padding() }
                if !model.failedSources.isEmpty {
                    Text("这些源没有返回:" + failedSourceNames)
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                    Button("重新搜索") { revision += 1 }
                }
                if let error = model.error {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    Button("重试下一页") { Task { await model.loadMore(library.core) } }
                        .disabled(model.loading)
                }
            }
        }
    }

    /// What was searched before, newest first; tapping one searches it again.
    private var recent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近搜索").font(.headline)
                Spacer()
                Button("清空") { searches.clear() }.font(.footnote)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 220), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(searches.queries, id: \.self) { word in
                    Button {
                        query = word
                        start()
                    } label: {
                        Text(word).lineLimit(1).font(.callout)
                    }
                    .buttonStyle(.bordered)
                    .contextMenu {
                        Button("删除这条", role: .destructive) { searches.remove(word) }
                    }
                }
            }
        }
    }

    private func start() {
        self.linkRequest = nil
        linkNotice = nil
        if let keyword = SearchKeyword(input) {
            submitted = keyword
            searches.add(keyword.value)
            onSearch?(keyword.value)
            revision += 1
        } else if !input.isEmpty {
            submitted = nil
            linkRequest = LinkRequest(text: input, selection: selection)
            linkNotice = "正在识别链接…"
        }
    }

    #if DEBUG
    // Test-only completion events carry a fixed category and no submitted text.
    private func reportCompletion(_ category: String, input: String) {
        let flags = ProcessInfo.processInfo.environment
        guard AppModel.searchHistoryFile.hasPrefix("privacy-"), let marker = flags["NK_SEARCH_TEST_MARKER"],
              !marker.isEmpty, input.contains(marker), let port = flags["NK_SEARCH_TEST_PORT"].flatMap(UInt16.init),
              let url = URL(string: "http://127.0.0.1:\(port)/privacy-search/client/\(category)") else { return }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        session.dataTask(with: url).resume()
        session.finishTasksAndInvalidate()
    }
    #endif

    private func resolve(_ request: LinkRequest) async {
        let core = library.core
        let text = request.text
        let result = await SearchLinkResult.resolve { try await core.openLink(text) }
        guard !Task.isCancelled, linkRequest == request, input == request.text, selection == request.selection else { return }
        linkRequest = nil
        if case .opened(let target) = result, sources.contains(where: { $0.key == target.key }) {
            linkNotice = nil
            opened = ComicRoute(source: target.key, comic: Comic(id: target.id, title: ""))
        } else {
            linkNotice = result.notice ?? SearchLinkResult.unclaimed.notice
        }
    }
}

/// The label of one value. A source may send fewer labels than values, so the
/// value itself is the fallback rather than an empty menu entry.
private func groupLabel(_ group: SearchOptionGroup, _ index: Int) -> String {
    group.labels.indices.contains(index) ? group.labels[index] : (group.values.indices.contains(index) ? group.values[index] : "")
}

struct ComicRoute: Hashable {
    let source: String
    let comic: Comic
    /// Set when the route comes from a kept page, so the detail screen can
    /// offer the chapter that page belongs to.
    var chapterID: String? = nil
}

/// Search results, either one source paged or every source's first page.
@MainActor @Observable
final class SearchModel {
    struct Hit: Identifiable, Hashable {
        let source: String
        let comic: Comic
        var id: String { source + "/" + comic.id }
    }

    /// Which sources a search covers.
    enum Scope: String, CaseIterable, Identifiable {
        case current
        case all
        var id: String { rawValue }
        var title: String { self == .current ? "当前源" : "全部源" }
    }

    var hits: [Hit] = []
    var loading = false
    var searched = false
    var error: String?
    private(set) var scope: Scope = .current
    private(set) var keyword = ""
    /// Sources that failed in a merged search, for the footer.
    private(set) var failedSources: [String] = []
    /// The source being paged; empty for a merged search.
    private(set) var source = ""
    private var paging = SearchPaging()
    /// Whether the source being read pages with a cursor; decided once per
    /// search by its own declaration.
    private var declaresCursor = false
    /// Which search is the current one. A request that started earlier must not
    /// write into the screen after a newer search took over: its results belong
    /// to a keyword the user has already replaced.
    private let generation = SearchGeneration()

    /// The current source's filter groups, and the value chosen for each. One
    /// value per group is what search.load takes; an empty choice leaves the
    /// source's own default in place.
    private(set) var groups: [SearchOptionGroup] = []
    private(set) var choices: [String] = []
    private(set) var optionSource = ""

    /// Reads the groups and starts from the source's defaults. Kept separate
    /// from search() so the filter row can appear before the first keyword.
    func prepare(_ core: CoreClient, source key: String) async {
        guard !key.isEmpty else { return }
        guard key != optionSource || groups.isEmpty else { return }
        optionSource = key
        groups = []
        choices = []
        guard let list = try? await core.searchOptions(key: key) else { return }
        guard optionSource == key else { return } // the user moved on meanwhile
        groups = list
        choices = list.map(\.defaultSearchValue)
    }

    /// The chosen value of one group, or "" when it has none.
    func choice(at index: Int) -> String {
        choices.indices.contains(index) ? choices[index] : ""
    }

    /// What to draw on the chip: the chosen value's label, or the raw value.
    func choiceLabel(at index: Int) -> String {
        guard groups.indices.contains(index) else { return "" }
        let group = groups[index]
        let value = choice(at: index)
        if group.isMultiSelect {
            let selected = SearchOptionGroup.decodeSelections(value)
            return selected.isEmpty ? "未选择" : "已选 \(selected.count) 项"
        }
        if let slot = group.values.firstIndex(of: value) { return groupLabel(group, slot) }
        return value.isEmpty ? "默认" : value
    }

    func isSelected(_ value: String, group index: Int) -> Bool {
        guard groups.indices.contains(index) else { return false }
        let choice = choice(at: index)
        return groups[index].isMultiSelect
            ? SearchOptionGroup.decodeSelections(choice).contains(value)
            : choice == value
    }

    func choose(_ value: String, group index: Int) {
        guard choices.indices.contains(index), groups.indices.contains(index) else { return }
        if groups[index].isMultiSelect {
            var selected = SearchOptionGroup.decodeSelections(choices[index])
            if selected.contains(value) { selected.removeAll { $0 == value } }
            else { selected.append(value) }
            choices[index] = SearchOptionGroup.encodeSelections(selected)
        } else {
            choices[index] = value
        }
    }

    /// One value per group, in the source's declared order. Falls back to the
    /// defaults for a source whose groups have not been read yet: search.load
    /// indexes into this array, so a short array would crash the source.
    ///
    /// The result has one entry per group. Empty values are preserved because
    /// a source may explicitly declare an empty option.
    private func optionValues(for key: String, groups list: [SearchOptionGroup]) -> [String] {
        if key == optionSource, choices.count == list.count, !list.isEmpty {
            return choices
        }
        return list.map(\.defaultSearchValue)
    }

    func clear() {
        _ = generation.begin()
        keyword = ""
        source = ""
        hits = []
        failedSources = []
        error = nil
        loading = false
        searched = false
    }

    /// Only one source can be paged; a merged search takes one page each.
    var canPage: Bool { scope == .current && !source.isEmpty }

    func search(_ core: CoreClient, sources: [String], keyword query: SearchKeyword, scope: Scope) async {
        guard !Task.isCancelled else { return }
        let keyword = query.value
        let current = generation.begin()
        self.scope = scope
        self.keyword = keyword
        source = scope == .current ? (sources.first ?? "") : ""
        hits = []
        paging = SearchPaging()
        declaresCursor = false
        error = nil
        searched = false
        failedSources = []
        loading = true
        defer {
            // Only the current search may clear the spinner: an older one
            // finishing late must not hide the newer search's progress.
            if generation.isCurrent(current) { loading = false }
        }

        if scope == .current {
            guard let only = sources.first else { searched = true; return }
            await loadPage(core, source: only, generation: current)
            return
        }

        // Merged: each source's first page, at most three in flight, results
        // kept in the order the sources are installed.
        var collected: [(index: Int, hits: [Hit], failed: Bool)] = []
        var start = 0
        while start < sources.count {
            guard !Task.isCancelled, generation.isCurrent(current) else { return }
            let slice = Array(sources.enumerated())[start..<min(start + 3, sources.count)]
            let part = await withTaskGroup(of: (Int, [Hit], Bool).self) { group in
                for (index, key) in slice {
                    group.addTask {
                        let key = key
                        do {
                            let options = try await core.searchOptions(key: key).map(\.defaultSearchValue)
                            try Task.checkCancellation()
                            let result: ComicPage
                            // The kit decides which entry point the source
                            // declares, so a screen cannot forget the rule.
                            result = try await core.searchPage(key: key, keyword: keyword, page: 1, options: options)
                            return (index, result.comics.map { Hit(source: key, comic: $0) }, false)
                        } catch {
                            return (index, [], true)
                        }
                    }
                }
                var out: [(Int, [Hit], Bool)] = []
                for await item in group { out.append(item) }
                return out
            }
            collected += part.map { (index: $0.0, hits: $0.1, failed: $0.2) }
            start += 3
        }

        // A newer search started while these sources were answering: their
        // results are for a keyword the user has already replaced.
        guard !Task.isCancelled, generation.isCurrent(current) else { return }

        // A source that returned nothing is not a failure; one that threw is.
        for item in collected.sorted(by: { $0.index < $1.index }) {
            if item.failed {
                failedSources.append(sources[item.index])
            }
            hits += item.hits
        }
        searched = true
    }

    /// Next page of the one source being read. Merged searches never page.
    func loadMore(_ core: CoreClient) async {
        guard canPage, !loading, paging.next != nil else { return }
        await loadPage(core, source: source, generation: generation.currentToken)
    }

    private func loadPage(_ core: CoreClient, source key: String, generation current: Int) async {
        loading = true
        defer {
            if generation.isCurrent(current) { loading = false }
        }
        error = nil
        let started = Date()
        guard let step = paging.next else {
            loading = false
            searched = true
            return
        }
        do {
            // One value per search group, in the source's order: what the
            // filter row has chosen, or the source's defaults.
            let declared = try await core.searchOptions(key: key)
            guard generation.isCurrent(current) else { return }
            let options = optionValues(for: key, groups: declared)
            // The source's declaration decides how it pages, and only the
            // first request of a search asks: changing mid-search would skip
            // or repeat a page. A source that declares both is asked for page
            // numbers, which is what the desktop client does — a cursor entry
            // there only maps the token back onto a page.
            if paging.mode == nil {
                let byPage = await core.hasComic(key: key, path: "search.load")
                let cursor = byPage ? false : await core.hasComic(key: key, path: "search.loadNext")
                guard generation.isCurrent(current) else { return }
                declaresCursor = cursor
            }
            let result: ComicPage
            if paging.mode == .cursor || (paging.mode == nil && declaresCursor) {
                result = try await core.searchNext(key: key, keyword: keyword, cursor: step.cursor, options: options)
            } else {
                result = try await core.search(key: key, keyword: keyword, page: step.page, options: options)
            }
            // Another search started while this one was answering; its results
            // would belong to a keyword that is no longer on screen.
            guard !Task.isCancelled, generation.isCurrent(current) else { return }
            // Sources repeat items across pages; keep the first.
            let seen = Set(hits.map(\.id))
            hits += result.comics.map { Hit(source: key, comic: $0) }.filter { !seen.contains($0.id) }
            paging.record(result, declaresCursor: declaresCursor)
            SourceProbe.log("step=search source=\(key) keyword=\(keyword) results=\(result.comics.count)"
                            + " kept=\(hits.count) page=\(step.page) ms=\(SourceProbe.since(started))")
        } catch {
            guard !Task.isCancelled, generation.isCurrent(current) else { return }
            if (error as? CoreError)?.isCancelled != true {
                SourceProbe.failed("search", source: key, error: error)
                self.error = error.localizedDescription
            }
        }
        searched = true
    }
}

struct ComicCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    static func columns(for typeSize: DynamicTypeSize) -> [GridItem] {
        if typeSize.isAccessibilitySize { return [GridItem(.flexible())] }
        return [GridItem(.adaptive(minimum: 128, maximum: 210), spacing: 12, alignment: .topLeading)]
    }

    let source: String
    let comic: Comic
    /// A merged search mixes sources, so each card says which one it came from.
    var showsSource = false

    @Environment(SourceLibrary.self) private var library

    private var sourceLabel: String {
        library.sources.first { $0.key == source }?.name ?? source
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // A source may omit its cover. The box stays, with the source's
            // symbol in it: an artwork-less card is still a card, and the grid
            // keeps its rows aligned instead of collapsing three tiles into text.
            DiscoverArtwork(comicSource: source, cover: comic.cover, symbol: "book.closed")
                .aspectRatio(typeSize.isAccessibilitySize ? 2.2 : 0.72, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Design.smallRadius, style: .continuous))
            Text(comic.title).font(.system(.headline, design: .serif)).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if let sub = comic.subtitle, !sub.isEmpty {
                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if showsSource {
                Text(sourceLabel).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
