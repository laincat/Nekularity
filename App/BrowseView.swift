import NekularityKit
import Observation
import SwiftUI

/// Browse a source's own sections (its `explore` list) without searching.
///
/// The source decides what a browse looks like: one list with pages, several
/// titled parts, or a mix. All of them arrive as sections of comics, so this
/// screen shows sections and rows and lets the model do the rest.
struct BrowseView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(HomeLayout.self) private var home: HomeLayout?
    @AppStorage("searchSource") private var sourceKey = ""
    @State private var model = BrowseModel()
    @Environment(\.dynamicTypeSize) private var typeSize

    private var sources: [PluginRecord] { library.comicSources.filter(\.enabled) }
    private var selection: PluginRecord? { sources.first { $0.key == sourceKey } }

    var body: some View {
        let selected = selection
        Group {
            if sources.isEmpty {
                ContentUnavailableView("没有可用的漫画源", systemImage: "puzzlepiece.extension",
                                       description: Text("先在“漫画源”里添加并启用一个源。"))
            } else if selected == nil || model.selection != selected {
                ProgressView()
            } else {
                content
            }
        }
        .themedPage()
        .navigationTitle("浏览")
        .toolbar {
            if !sources.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Picker("漫画源", selection: $sourceKey) {
                        ForEach(sources) { Text($0.name).tag($0.key) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .onChange(of: sources.map(\.key), initial: true) { _, keys in
            if !keys.contains(sourceKey) { sourceKey = keys.first ?? "" }
        }
        .task(id: selected) { [selected] in
            await openSource(selected)
        }
        .refreshable { await openSource(selected, refresh: true) }
    }

    private func openSource(_ selected: PluginRecord?, refresh: Bool = false) async {
        // An initial task for an empty preference can start after onChange
        // has already picked the first source. Never borrow that later key.
        guard !Task.isCancelled, selection == selected else { return }
        guard let source = selected else { model.clear(); return }
        if model.selection == source {
            if !refresh, model.error != nil || model.showCategory { return }
            if model.catalog == .needsCategory {
                await model.resumeCategory(library.core, refresh: refresh)
                return
            }
            if !refresh, model.result != nil || (model.catalog == .ready && model.pages.isEmpty) { return }
            if !model.pages.isEmpty { await model.reload(library.core); return }
        }
        let lookup = home?.beginCatalog(source: source, library: library)
        await model.open(library.core, source: source) { pages in
            guard let lookup, !Task.isCancelled, sourceKey == source.key, sources.contains(source) else { return }
            home?.receive(pages, for: lookup)
        }
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            if model.pages.count > 1 || model.hasCategory {
                browseTabs
                Divider()
            }
            // A source's category page is its own thing next to its browses:
            // the same value pickers and pages, but chosen rather than listed.
            if model.showCategory {
                CategoryBrowser(source: model.source).id(model.source)
            } else {
                browseBody(model)
            }
        }
    }

    /// One chip per browse the source offers.
    private var browseTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if model.hasCategory {
                    Button {
                        Task { await model.showCategoryPage(library.core) }
                    } label: {
                        tabLabel("分类", selected: model.showCategory)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.showCategory ? .isSelected : [])
                }
                ForEach(Array(model.pages.enumerated()), id: \.offset) { i, page in
                    Button {
                        Task { await model.select(library.core, index: i) }
                    } label: {
                        tabLabel(page.title.isEmpty ? "浏览 \(i + 1)" : page.title,
                                 selected: !model.showCategory && i == model.index)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(!model.showCategory && i == model.index ? .isSelected : [])
                }
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
    }

    private func tabLabel(_ title: String, selected: Bool) -> some View {
        CatalogFilterLabel(title: title, selected: selected)
    }

    @ViewBuilder private func browseBody(_ model: BrowseModel) -> some View {
        if model.loading && model.result == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.error, model.result == nil {
            ContentUnavailableView {
                Label("加载失败", systemImage: "exclamationmark.triangle")
            } description: { Text(error) } actions: {
                Button("重试") { [selected = model.selection] in
                    Task { await openSource(selected, refresh: true) }
                }
            }
        } else if model.catalog == .ready && model.pages.isEmpty {
            ContentUnavailableView("这个源没有分类浏览", systemImage: "square.grid.2x2")
        } else if let result = model.result {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if result.sections.allSatisfy({ $0.comics.isEmpty }) {
                        ContentUnavailableView("这个分类没有内容", systemImage: "tray")
                    }
                    ForEach(Array(result.sections.enumerated()), id: \.offset) { _, section in
                        Section {
                            LazyVGrid(columns: ComicCard.columns(for: typeSize), alignment: .leading, spacing: 16) {
                                ForEach(section.comics) { comic in
                                    NavigationLink {
                                        ComicDetailView(route: ComicRoute(source: model.source, comic: comic))
                                    } label: { ComicCard(source: model.source, comic: comic) }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        } header: {
                            if !section.title.isEmpty {
                                Text(section.title)
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal).padding(.vertical, 8)
                            }
                        }
                    }
                    if model.loading { ProgressView().frame(maxWidth: .infinity) }
                    if result.maxPage > 0 || !result.next.isEmpty { pager(result) }
                }
                .padding(.bottom, 24)
            }
        }
    }

    /// Pages, for a browse that pages instead of listing everything. A browse
    /// that pages by cursor has no total to show, so it says how many pages have
    /// been read instead of inventing one.
    private func pager(_ result: ExploreResult) -> some View {
        HStack {
            if result.next.isEmpty {
                Text("第 \(model.page) / \(result.maxPage) 页").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("第 \(model.page) 批").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            // A cursor browse cannot go back: the tokens are not kept, and the
            // source only ever hands out the next one.
            if result.next.isEmpty {
                Button("上一页") { Task { await model.loadPage(library.core, page: model.page - 1) } }
                    .disabled(model.page <= 1 || model.loading)
            }
            if result.next.isEmpty {
                Button("下一页") { Task { await model.loadPage(library.core, page: model.page + 1) } }
                    .disabled(model.page >= result.maxPage || model.loading)
            } else {
                Button("下一页") { Task { await model.nextPage(library.core) } }
                    .disabled(model.loading)
            }
        }
        .padding(.horizontal).padding(.vertical, 12)
    }
}

/// One comic in a browse list.
struct BrowseRow: View {
    let source: String
    let comic: Comic

    var body: some View {
        HStack(spacing: 12) {
            SourceImage(key: .init(source: source, url: comic.cover ?? "", isThumbnail: true), maxPixel: 180)
                .frame(width: 56, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(comic.title).font(.subheadline).lineLimit(2)
                if let sub = comic.subtitle, !sub.isEmpty {
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal).padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The browses of one source, and what the chosen one returned.
@MainActor @Observable
final class BrowseModel {
    private(set) var selection: PluginRecord?
    var source: String { selection?.key ?? "" }
    enum Catalog { case pending, needsCategory, ready }
    private(set) var catalog = Catalog.pending
    private(set) var pages: [ExplorePage] = []
    private(set) var index = 0
    private(set) var result: ExploreResult?
    /// Whether the source declares a category page at all.
    private(set) var hasCategory = false
    /// True while the category page is showing instead of a browse.
    private(set) var showCategory = false
    private(set) var page = 1
    private(set) var loading = false
    private(set) var error: String?

    /// Bumped by each new source or browse, so a slow answer for an old one
    /// is dropped instead of showing under the new tab.
    private var generation = 0
    // Selecting a page supersedes the default page, but the catalog still
    // owns its category lookup until a new lookup or source replaces it.
    private var categoryOwner: Int?
    private var requestedPage = 1
    private var requestedCursor = ""

    func clear() {
        generation += 1
        categoryOwner = nil
        selection = nil
        catalog = .pending
        pages = []
        index = 0
        result = nil
        page = 1
        requestedPage = 1
        requestedCursor = ""
        error = nil
        hasCategory = false
        showCategory = false
        loading = false
    }

    /// A source identity alone is not a completed catalog. Both metadata calls
    /// can return after cancellation, including after a same-source re-entry.
    func open(_ core: CoreClient, source: PluginRecord, received: @MainActor ([ExplorePage]) -> Void) async {
        guard !Task.isCancelled else { return }
        clear()
        guard !source.key.isEmpty else { return }
        let gen = generation
        selection = source
        loading = true
        defer { if gen == generation { loading = false } }
        do {
            let pages = try await core.explorePages(key: source.key)
            guard gen == generation, !Task.isCancelled else { return }
            self.pages = pages
            catalog = .needsCategory
            received(pages)
            guard gen == generation else { return }
            await resumeCategory(core)
        } catch {
            guard gen == generation, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    /// The directory and its HomeLayout delivery are already complete. A new
    /// appearance can finish the optional category lookup without replaying them.
    func resumeCategory(_ core: CoreClient, refresh: Bool = false) async {
        guard !Task.isCancelled, catalog == .needsCategory else { return }
        generation += 1
        let gen = generation
        categoryOwner = gen
        error = nil
        loading = true
        defer {
            if categoryOwner == gen { categoryOwner = nil }
            if gen == generation { loading = false }
        }
        let category: CategoryPage?
        do {
            category = try await core.categoryPage(key: source)
        } catch {
            guard categoryOwner == gen, !Task.isCancelled else { return }
            if isCancellation(error) {
                if gen == generation, result == nil { self.error = error.localizedDescription }
                return
            }
            // Sources without a usable optional category still offer explores.
            category = nil
        }
        guard categoryOwner == gen, !Task.isCancelled else { return }
        hasCategory = category != nil
        catalog = .ready
        guard gen == generation else { return }
        guard !pages.isEmpty else {
            showCategory = hasCategory
            return
        }
        guard refresh || result == nil else { return }
        await load(core, index: index, page: requestedPage, generation: gen, cursor: requestedCursor)
    }

    private func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? CoreError)?.isCancelled == true
    }

    /// Switches to the category page; a browse tab switches back.
    func showCategoryPage(_ core: CoreClient) async {
        guard !Task.isCancelled, hasCategory else { return }
        showCategory = true
    }

    /// Chooses another browse of the same source.
    func select(_ core: CoreClient, index: Int) async {
        guard !Task.isCancelled else { return }
        showCategory = false
        guard pages.indices.contains(index), index != self.index || result == nil else { return }
        result = nil
        generation += 1
        await load(core, index: index, page: 1, generation: generation)
    }

    /// Moves to another page of a numbered browse.
    func loadPage(_ core: CoreClient, page: Int) async {
        guard !Task.isCancelled, let result, result.maxPage > 0, (1...result.maxPage).contains(page), page != self.page else { return }
        generation += 1
        await load(core, index: index, page: page, generation: generation, cursor: "")
    }

    /// Asks a cursor browse for the page after this one.
    func nextPage(_ core: CoreClient) async {
        guard !Task.isCancelled, let result, !result.next.isEmpty else { return }
        generation += 1
        await load(core, index: index, page: page + 1, generation: generation, cursor: result.next)
    }

    /// Reads the chosen browse again, as pull-to-refresh asks.
    func reload(_ core: CoreClient) async {
        guard !Task.isCancelled, !pages.isEmpty else { return }
        generation += 1
        await load(core, index: index, page: requestedPage, generation: generation, cursor: requestedCursor)
    }

    private func load(_ core: CoreClient, index: Int, page: Int, generation gen: Int, cursor: String = "") async {
        defer { if gen == generation { loading = false } }
        guard gen == generation, !Task.isCancelled else { return }
        loading = true
        error = nil
        self.index = index
        // Keep the displayed page's refresh target while paging. Only an
        // empty tab needs the pending target to resume an interrupted load.
        if result == nil {
            requestedPage = page
            requestedCursor = cursor
        }
        do {
            let result = try await core.explore(key: source, index: index, page: page, cursor: cursor)
            guard gen == generation, !Task.isCancelled else { return }
            self.result = result
            self.page = page
        } catch {
            guard gen == generation, !Task.isCancelled else { return }
            // A Core-side cancellation may arrive without cancelling the view task.
            if isCancellation(error), self.result != nil { return }
            self.error = error.localizedDescription
            self.result = nil
        }
        requestedPage = page
        requestedCursor = cursor
    }
}
