import NekularityKit
import SwiftUI

/// The semantic callbacks a rendered page may trigger. The document can only
/// name the whitelisted `TideAction` cases; the host decides what they do.
struct TidePageActions {
    var openWork: (TidePageWork) -> Void = { _ in }
    var continueWork: (TidePageWork) -> Void = { _ in }
    var toggleFavorite: (TidePageWork) -> Void = { _ in }
    var openSelected: () -> Void = {}
    var continueSelected: () -> Void = {}
    var openSearch: () -> Void = {}
    var openSearchWith: (String) -> Void = { _ in }
    var openLibrary: () -> Void = {}
    var openHistory: () -> Void = {}
    var openStudio: () -> Void = {}
    var openDownloads: () -> Void = {}
    var openLocalComics: () -> Void = {}
    var openLocalVideos: () -> Void = {}
    var openSources: () -> Void = {}
    var goToPage: (Int) -> Void = { _ in }
    var openActivityTab: () -> Void = {}
    var openSettingsTab: () -> Void = {}
}

extension TidePageWork {
    var tideWork: TideWork {
        switch kind {
        case .comic:
            .comic(ShelfComic(source: sourceKey, id: itemID, title: title,
                              author: subtitle, cover: cover))
        case .novel:
            .novel(NovelShelfItem(source: sourceKey, novelID: itemID, title: title,
                                  author: subtitle, cover: cover, totalChapters: totalChapters))
        case .video:
            .video(VideoRoute(key: sourceKey, id: itemID, title: title, cover: cover))
        }
    }
}

struct TidePageDestination: View {
    let work: TidePageWork
    var resume: Bool = false

    @Environment(ShelfStore.self) private var shelf: ShelfStore?
    @Environment(NovelShelfStore.self) private var novels: NovelShelfStore?

    @ViewBuilder var body: some View {
        if work.kind == .video, let serverID = work.serverID, !serverID.isEmpty {
            if let saved = shelf?.entry(serverID: serverID, id: work.itemID) {
                RexContinueWatching(historyEntry: saved).padding()
            } else {
                ContentUnavailableView("媒体服务器记录不可用", systemImage: "server.rack",
                                       description: Text("找不到这条服务器播放记录，或对应服务器已移除。"))
            }
        } else if resume {
            switch work.kind {
            case .comic:
                if let saved = shelf?.entry(source: work.sourceKey, id: work.itemID), !saved.isVideo {
                    ReadingDestination(entry: .comic(saved))
                } else {
                    work.tideWork.destination
                }
            case .novel:
                if let saved = novels?.readingProgress(source: work.sourceKey, novelID: work.itemID) {
                    ReadingDestination(entry: .novel(saved))
                } else {
                    work.tideWork.destination
                }
            case .video:
                if let saved = shelf?.entry(source: work.sourceKey, id: work.itemID), saved.isVideo {
                    VideoDetailView(route: VideoRoute(key: work.sourceKey, id: work.itemID,
                                                      title: work.title, cover: work.cover),
                                    resume: saved)
                } else {
                    work.tideWork.destination
                }
            }
        } else {
            work.tideWork.destination
        }
    }
}

private struct TidePreviewModeKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var tidePreviewMode: Bool {
        get { self[TidePreviewModeKey.self] }
        set { self[TidePreviewModeKey.self] = newValue }
    }
}

struct TidePageArtwork: View {
    let work: TidePageWork
    @Environment(\.tidePreviewMode) private var isPreview

    private var symbol: String {
        switch work.kind {
        case .comic: "book.closed"
        case .novel: "text.book.closed"
        case .video: "film"
        }
    }

    var body: some View {
        if isPreview {
            // Preview mode renders a pure static placeholder with zero network,
            // ImageLoader or MediaServerArtwork activity.
            Rectangle()
                .fill(.secondary.opacity(0.15))
                .overlay {
                    Image(systemName: symbol)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .clipped()
                .accessibilityHidden(true)
        } else {
            switch work.kind {
            case .comic:
                DiscoverArtwork(comicSource: work.sourceKey, cover: work.cover,
                                symbol: "book.closed", maxPixel: 600)
            case .novel:
                DiscoverArtwork(comicSource: nil, cover: work.cover,
                                symbol: "text.book.closed", novelSource: work.sourceKey, maxPixel: 600)
            case .video:
                if let serverID = work.serverID, !serverID.isEmpty {
                    MediaServerArtwork(serverID: serverID, itemID: work.itemID)
                } else {
                    DiscoverArtwork(comicSource: nil, cover: work.cover,
                                    symbol: "film", videoSource: work.sourceKey, maxPixel: 600)
                }
            }
        }
    }
}

@MainActor
private func runTideAction(_ action: TideAction, actions: TidePageActions) {
    switch action.kind {
    case .openSelected: actions.openSelected()
    case .continueSelected: actions.continueSelected()
    case .openSearch: actions.openSearch()
    case .openLibrary: actions.openLibrary()
    case .openHistory: actions.openHistory()
    case .openStudio: actions.openStudio()
    case .openDownloads: actions.openDownloads()
    case .openLocalComics: actions.openLocalComics()
    case .openLocalVideos: actions.openLocalVideos()
    case .openSources: actions.openSources()
    case .goToPage: if let page = action.page { actions.goToPage(page) }
    case .openInterface: break
    case .none: break
    }
}

@MainActor
private func runWorkAction(_ action: TideAction, work: TidePageWork, actions: TidePageActions) {
    switch action.kind {
    case .continueSelected: actions.continueWork(work)
    case .openSelected: actions.openWork(work)
    default: runTideAction(action, actions: actions)
    }
}

/// Shares the home snapshot and destinations between the applied official
/// homepage and the declarative renderer used by custom texts and previews.
struct TidePageRenderer: View {
    let document: TidePageDocument
    var interactive = true
    var actions = TidePageActions()
    /// Runs a main-layer sandbox script. The closure decides what is allowed;
    /// the renderer only shows the value or the reason it could not run.
    var scriptRunner: ((String, [String], String?) -> TideScriptSandbox.Outcome)? = nil
    private let nativeOfficialHome: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.tideTabVisibility) private var tabVisibility
    @Environment(ShelfStore.self) private var shelf: ShelfStore?
    @Environment(NovelShelfStore.self) private var novels: NovelShelfStore?
    @Environment(SearchHistoryStore.self) private var searches: SearchHistoryStore?
    @Environment(DownloadStore.self) private var downloads: DownloadStore?
    @Environment(LocalComicStore.self) private var local: LocalComicStore?
    @Environment(VideoLibraryStore.self) private var media: VideoLibraryStore?
    @Environment(SourceLibrary.self) private var library: SourceLibrary?
    @Environment(ProfileStore.self) private var profiles: ProfileStore?
    @Environment(MediaServerStore.self) private var mediaServers: MediaServerStore?

    @State private var pageID: String?
    @State private var opened: OpenDestination?
    @State private var displayedInput: TidePageLiveData.CatalogInput?
    @State private var projection: TidePageLiveData.Projection?
    @State private var favoriteError: String?

    private struct OpenDestination: Identifiable {
        let id = UUID()
        let work: TidePageWork
        let resume: Bool
    }

    private struct LibraryScope: Hashable {
        let profile: String?
        let shelf: ObjectIdentifier?
        let novels: ObjectIdentifier?
        let arrivalOpening: UUID?
    }

    private func libraryScope(arrivalOpening: UUID?) -> LibraryScope {
        LibraryScope(profile: profiles?.activeID, shelf: shelf.map { ObjectIdentifier($0) },
                     novels: novels.map { ObjectIdentifier($0) }, arrivalOpening: arrivalOpening)
    }

    init(document: TidePageDocument, interactive: Bool = true,
         actions: TidePageActions = TidePageActions(),
         scriptRunner: ((String, [String], String?) -> TideScriptSandbox.Outcome)? = nil,
         nativeOfficialHome: Bool = false) {
        self.document = document
        self.interactive = interactive
        self.actions = actions
        self.scriptRunner = scriptRunner
        self.nativeOfficialHome = nativeOfficialHome
        let start = document.pages.isEmpty ? ""
            : document.pages[min(max(document.startPage, 0), document.pages.count - 1)].id
        _pageID = State(initialValue: start)
    }

    private var policy: TideRenderPolicy { TideRenderPolicy(interactive: interactive) }

    private var theme: TidePageTheme { TidePageTheme(document: document) }

    private var liveInput: TidePageLiveData.CatalogInput? {
        guard policy.allowsLiveCatalog, let shelf, let novels, let profiles else { return nil }
        var missing: Set<TidePageCatalog.Missing> = []
        if shelf.lastError != nil { missing.insert(.shelf) }
        if novels.lastError != nil { missing.insert(.novels) }
        if searches == nil || searches?.lastError != nil { missing.insert(.searches) }
        if downloads == nil || downloads?.failure != nil { missing.insert(.downloads) }
        if local == nil || local?.failure != nil { missing.insert(.localComics) }
        if media == nil || media?.failure != nil { missing.insert(.localVideos) }
        if library?.restoreFailures.isEmpty != true { missing.insert(.sources) }
        let arrivals = nativeOfficialHome ? shelf.arrivals : nil
        return TidePageLiveData.CatalogInput(
            shelf: shelf.catalogSnapshot,
            novels: novels.catalogSnapshot,
            watchlist: profiles.watchlistSnapshot,
            arrivalSnapshot: arrivals?.snapshot ?? ShelfArrivalSnapshot(),
            arrivalOpening: arrivals?.opening,
            searches: searches?.queries ?? [],
            downloadsCount: downloads?.chapters.count ?? 0,
            localComicsCount: local?.comics.count ?? 0,
            localVideosCount: media?.items.count ?? 0,
            enabledSources: library?.sources.filter(\.enabled).count ?? 0,
            missing: missing)
    }

    private func currentProjection(_ input: TidePageLiveData.CatalogInput?) -> TidePageLiveData.Projection {
        guard policy.allowsLiveCatalog else { return .init(catalog: .previewSample, watchlistError: nil) }
        guard let input else {
            var unavailable = TidePageCatalog()
            unavailable.missing = Set(TidePageCatalog.Missing.allCases)
            return .init(catalog: unavailable, watchlistError: nil)
        }
        if displayedInput == input, let projection { return projection }
        return TidePageLiveData.project(from: input)
    }

    private var startIndex: Int {
        min(max(document.startPage, 0), max(0, document.pages.count - 1))
    }

    private var activeIndex: Int {
        guard let pageID else { return startIndex }
        return document.pages.firstIndex { $0.id == pageID } ?? startIndex
    }

    private func runtimeActions(for bound: TidePageLiveData.CatalogInput?, catalog: TidePageCatalog) -> TidePageActions {
        var runtime = actions
        runtime.openWork = { work in
            guard interactive else { return }
            opened = OpenDestination(work: work, resume: false)
        }
        runtime.continueWork = { work in
            guard interactive else { return }
            opened = OpenDestination(work: work, resume: true)
        }
        runtime.toggleFavorite = { work in
            guard interactive else { return }
            toggleFavorite(work, expecting: bound)
        }
        runtime.openSelected = {
            guard interactive, let work = catalog.works.first else { return }
            opened = OpenDestination(work: work, resume: false)
        }
        runtime.continueSelected = {
            guard interactive else { return }
            let work = catalog.works(for: .all, modules: [.resume], limit: 1).first
                ?? catalog.works.first
            guard let work else { return }
            opened = OpenDestination(work: work, resume: true)
        }
        runtime.openSearchWith = { query in
            guard interactive else { return }
            actions.openSearchWith(query)
        }
        if !interactive {
            runtime.openSearch = {}
            runtime.openLibrary = {}
            runtime.openHistory = {}
            runtime.openStudio = {}
            runtime.openDownloads = {}
            runtime.openLocalComics = {}
            runtime.openLocalVideos = {}
            runtime.openSources = {}
            runtime.goToPage = { _ in }
        } else {
            runtime.goToPage = { target in
                guard document.pages.indices.contains(target) else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: document.motion.pageDuration)) {
                    pageID = document.pages[target].id
                }
            }
        }
        return runtime
    }

    var body: some View {
        // The displayed rows, totals and mutation receipts must all describe
        // the same opening, even on the first frame after a profile change.
        let input = liveInput
        let scope = nativeOfficialHome && interactive ? libraryScope(arrivalOpening: input?.arrivalOpening) : nil
        let current = currentProjection(input)
        let runtime = runtimeActions(for: input, catalog: current.catalog)
        GeometryReader { proxy in
            Group {
                if nativeOfficialHome && policy.allowsLiveCatalog {
                    let notice: ((TidePageWork) -> TideHomeChapterNotice?)? =
                        input?.arrivalOpening == nil ? nil : { work in
                            TidePageLiveData.chapterNotice(for: work, input: input)
                        }
                    TideOfficialHome(snapshot: TidePageLiveData.officialSnapshot(
                        catalog: current.catalog, input: input, plugins: library?.sources ?? [],
                        servers: mediaServers?.servers ?? [], chapterNotice: notice), actions: runtime)
                    .id(scope)
                } else if document.pages.isEmpty {
                    TidePageEmptyView(document: document, catalog: current.catalog, actions: runtime,
                                      unavailable: current.catalog.workPage(for: .all, limit: 0).hasUnavailableInput)
                } else if document.pages.count == 1 {
                    pageView(document.pages[startIndex], index: startIndex, size: proxy.size,
                             catalog: current.catalog, runtime: runtime)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else {
                    pageDeck(size: proxy.size, catalog: current.catalog, runtime: runtime)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(theme.background.ignoresSafeArea())
        .environment(\.colorScheme, theme.dark.map { $0 ? .dark : .light } ?? colorScheme)
        .environment(\.tidePresentation, document.presentation ?? TidePresentationSpec())
        .environment(\.tideLiquidPress, TideMotionPolicy.press(document.motion, reduceMotion: reduceMotion))
        .navigationDestination(isPresented: Binding(get: { opened != nil },
                                                   set: { if !$0 { opened = nil } })) {
            if let opened {
                let destination = TidePageDestination(work: opened.work, resume: opened.resume)
                if nativeOfficialHome {
                    destination.toolbar(opened.resume ? .automatic : .visible, for: .navigationBar)
                        .toolbar(tabVisibility, for: .tabBar)
                } else {
                    destination
                }
            }
        }
        .environment(\.tidePreviewMode, !policy.allowsLiveArtwork)
        .overlay(alignment: .bottom) {
            if let banner = favoriteError ?? current.watchlistError {
                HStack(spacing: 8) {
                    Text(banner).font(.caption).foregroundStyle(Design.danger)
                    if favoriteError != nil {
                        Button("关闭") { self.favoriteError = nil }.font(.caption.bold())
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, nativeOfficialHome ? 68 : 12)
                .accessibilityIdentifier("tide.favoriteError")
            }
        }
        .onChange(of: input, initial: true) { _, value in
            displayedInput = value
            projection = value == nil ? nil : current
        }
        .onChange(of: scope) { _, _ in
            opened = nil
            favoriteError = nil
        }
        .onChange(of: document.pages.map(\.id)) { _, ids in
            guard !ids.isEmpty else { return }
            if let pageID, ids.contains(pageID) { return }
            pageID = ids.indices.contains(document.startPage) ? ids[document.startPage] : ids.first
        }
    }

    private func pageView(_ page: TidePageSpec, index: Int, size: CGSize,
                          catalog: TidePageCatalog, runtime: TidePageActions) -> some View {
        TidePageCanvas(document: document, page: page, catalog: catalog,
                       actions: runtime, interactive: interactive,
                       theme: theme, pageIndex: index, reduceMotion: reduceMotion,
                       scriptRunner: policy.allowsScripts ? scriptRunner : nil)
            .frame(width: size.width, height: size.height)
            .transition(TideMotionPolicy.morph(document.motion, reduceMotion: reduceMotion)
                        ? .opacity.combined(with: .scale(scale: 0.985)) : .identity)
    }

    private func toggleFavorite(_ work: TidePageWork, expecting bound: TidePageLiveData.CatalogInput?) {
        guard policy.allowsMutations else { return }
        // Bind the mutation strictly to the immutable snapshot captured when
        // the visible card was rendered, never re-reading fresh state at tap time.
        guard let bound else { return }
        favoriteError = nil
        do {
            switch work.kind {
            case .comic:
                guard let shelf else { return }
                let comic = ShelfComic(source: work.sourceKey, id: work.itemID, title: work.title,
                                       author: work.subtitle, cover: work.cover)
                _ = try shelf.setFavorite(comic, kept: !work.isFavorite, expecting: bound.shelf)
            case .novel:
                guard let novels else { return }
                let item = NovelShelfItem(source: work.sourceKey, novelID: work.itemID,
                                          title: work.title, author: work.subtitle,
                                          cover: work.cover, totalChapters: work.totalChapters)
                _ = try novels.setFavorite(item, kept: !work.isFavorite, expecting: bound.novels)
            case .video:
                guard !work.isMediaServer, let profiles else { return }
                let expected = bound.watchlist
                guard expected.profile == profiles.activeID else {
                    throw CoreError("环境已切换，待看列表未更改。")
                }
                if work.isFavorite {
                    // Use removeWatchlist so unknown JSON fields on other rows stay intact.
                    _ = try profiles.removeWatchlist([work.sourceKey + "/" + work.itemID], expecting: expected)
                } else {
                    let route = VideoRoute(key: work.sourceKey, id: work.itemID,
                                           title: work.title, cover: work.cover)
                    let data = try WatchlistSnapshotCodec.appending(route, to: expected)
                    _ = try profiles.commitWatchlist(data, expecting: expected)
                }
            }
        } catch {
            favoriteError = error.localizedDescription
        }
    }

    @ViewBuilder
    private func pageDeck(size: CGSize, catalog: TidePageCatalog, runtime: TidePageActions) -> some View {
        let mistOn = document.motion.enabled && document.motion.mist && !reduceMotion
        ZStack(alignment: .bottom) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, item in
                        pageView(item, index: index, size: size, catalog: catalog, runtime: runtime)
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .id(item.id)
                            .scrollTransition(.interactive, axis: .vertical) { content, phase in
                                content
                                    .opacity(mistOn ? 1 - Double(min(0.34, abs(phase.value) * 0.34)) : 1)
                                    .blur(radius: mistOn ? CGFloat(min(1, abs(phase.value))) * 5 : 0)
                                    .offset(y: mistOn ? -CGFloat(min(1, abs(phase.value))) * 10 : 0)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $pageID)
            .scrollIndicators(.hidden)
            .background(theme.background)
            TideRibbonIndicator(count: document.pages.count, index: activeIndex,
                                duration: document.motion.pageDuration,
                                enabled: document.motion.enabled && document.motion.ribbon)
                .padding(.bottom, 10)
                .allowsHitTesting(false)
        }
    }

}

struct TidePageCanvas: View {
    let document: TidePageDocument
    let page: TidePageSpec
    let catalog: TidePageCatalog
    let actions: TidePageActions
    let interactive: Bool
    let theme: TidePageTheme
    let pageIndex: Int
    let reduceMotion: Bool
    var scriptRunner: ((String, [String], String?) -> TideScriptSandbox.Outcome)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(page.components.enumerated()), id: \.offset) { _, component in
                render(component)
            }
        }
        .padding(.bottom, document.pages.count > 1 ? 38 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.background)
    }

    private func render(_ component: TideComponent) -> AnyView {
        if component.visible == false { return AnyView(EmptyView()) }
        let look = component.look
        switch component.kind {
        case .header:
            return AnyView(TidePageHeaderView(component: component, document: document,
                                              actions: actions, duration: document.motion.pressDuration))
        case .searchBar:
            return AnyView(TideSearchBarView(component: component, catalog: catalog,
                                             actions: actions, theme: theme,
                                             duration: document.motion.pressDuration))
        case .flipDeck:
            return AnyView(TideFlipDeckView(component: component, document: document,
                                            catalog: catalog, actions: actions,
                                            interactive: interactive, theme: theme,
                                            reduceMotion: reduceMotion)
                .frame(maxWidth: .infinity, maxHeight: .infinity))
        case .stackDeck:
            return AnyView(TideStackDeckView(component: component, document: document,
                                             catalog: catalog, actions: actions,
                                             interactive: interactive, theme: theme,
                                             reduceMotion: reduceMotion)
                .frame(maxWidth: .infinity, maxHeight: .infinity))
        case .posterGrid:
            return AnyView(TidePosterGridView(component: component, document: document,
                                              catalog: catalog, actions: actions,
                                              theme: theme, reduceMotion: reduceMotion)
                .frame(maxWidth: .infinity, maxHeight: .infinity))
        case .quickActions:
            return AnyView(TideQuickActionsView(component: component, actions: actions,
                                                theme: theme,
                                                duration: document.motion.pressDuration))
        case .actionButton:
            return AnyView(TideActionButtonView(component: component, actions: actions,
                                                theme: theme,
                                                duration: document.motion.pressDuration))
        case .text:
            return AnyView(TidePageText(text: component.text ?? "", style: component.style ?? "plain",
                                       fontSize: look?.fontSize, color: look?.color)
                .padding(.horizontal, 20).padding(.vertical, 4)
                .opacity(look?.opacity ?? 1))
        case .spacer:
            return AnyView(Color.clear.frame(height: CGFloat(component.gap ?? 12)))
        case .divider:
            return AnyView(Divider().padding(.horizontal, 20))
        case .vstack:
            return AnyView(VStack(alignment: .leading, spacing: CGFloat(component.gap ?? 10)) {
                ForEach(Array((component.children ?? []).enumerated()), id: \.offset) { _, child in
                    render(child)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4))
        case .hstack:
            return AnyView(HStack(alignment: .center, spacing: CGFloat(component.gap ?? 10)) {
                ForEach(Array((component.children ?? []).enumerated()), id: \.offset) { _, child in
                    render(child)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4))
        case .list:
            return AnyView(TideSimpleListView(component: component, catalog: catalog,
                                              actions: actions, theme: theme))
        case .tagGroup:
            return AnyView(TideTagGroupView(component: component, catalog: catalog,
                                            actions: actions, theme: theme,
                                            duration: document.motion.pressDuration))
        case .progress:
            return AnyView(TideProgressComponentView(component: component, catalog: catalog,
                                                     theme: theme))
        case .toggle:
            return AnyView(TideToggleComponentView(component: component, theme: theme))
        case .imagePlaceholder:
            return AnyView(TideImagePlaceholderView(component: component, theme: theme))
        case .chart:
            return AnyView(TideChartComponentView(component: component, catalog: catalog,
                                                  theme: theme))
        case .scriptValue:
            return AnyView(TideScriptValueView(component: component, runner: scriptRunner))
        case .splitPane:
            return AnyView(HStack(alignment: .top, spacing: CGFloat(component.gap ?? 10)) {
                ForEach(Array((component.children ?? []).enumerated()), id: \.offset) { _, child in
                    render(child).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4))
        }
    }
}

private extension TidePageCatalog {
    func workPage(_ component: TideComponent, defaultLimit: Int) -> Page<TidePageWork> {
        workPage(for: component.source ?? .all, modules: component.modules ?? [],
                 limit: max(1, component.limit ?? defaultLimit), sort: component.sort ?? .recent)
    }
}

struct TideSimpleListView: View {
    let component: TideComponent
    let catalog: TidePageCatalog
    let actions: TidePageActions
    let theme: TidePageTheme

    var body: some View {
        let page = catalog.workPage(component, defaultLimit: 12)
        let records = catalog.recordPage(for: component.source ?? .all, limit: max(1, component.limit ?? 12))
        VStack(alignment: .leading, spacing: 8) {
            if let title = component.title { Text(title).font(.headline) }
            if page.items.isEmpty && records.items.isEmpty {
                Text(page.hasUnavailableInput || records.hasUnavailableInput ? "数据暂不可用" : "当前筛选下没有作品")
                    .font(.caption).foregroundStyle(.secondary)
            } else if page.items.isEmpty {
                ForEach(records.items) { record in
                    HStack {
                        Text(record.title).font(.callout)
                        Spacer()
                        if let detail = record.detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            } else {
                ForEach(page.items) { work in
                    Button { actions.openWork(work) } label: {
                        HStack(spacing: 10) {
                            TidePageArtwork(work: work).frame(width: 42, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(work.title).font(.callout.weight(.semibold)).lineLimit(1)
                                Text(work.progressLabel ?? work.kindTitle)
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 6)
    }
}

struct TideTagGroupView: View {
    let component: TideComponent
    let catalog: TidePageCatalog
    let actions: TidePageActions
    let theme: TidePageTheme
    let duration: Double

    var body: some View {
        let page = catalog.recordPage(for: .searches, limit: component.limit ?? 8)
        let words = page.items.map(\.title)
        VStack(alignment: .leading, spacing: 8) {
            if let title = component.title { Text(title).font(.headline) }
            if words.isEmpty {
                if component.limit != 0 {
                    Text(page.hasUnavailableInput ? "搜索记录暂不可用" : "还没有搜索记录").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                FlowRow(items: words) { word in
                    TideLiquidButton(action: { actions.openSearchWith(word) }, duration: duration) {
                        Text(word).font(.caption).padding(.horizontal, 10).frame(minHeight: 36)
                            .background(theme.surface, in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 6)
    }
}

struct TideProgressComponentView: View {
    let component: TideComponent
    let catalog: TidePageCatalog
    let theme: TidePageTheme

    var body: some View {
        let works = catalog.workPage(component, defaultLimit: 24).items
        let value: Double? = works.isEmpty ? nil : works.map(\.progress).reduce(0, +) / Double(works.count)
        VStack(alignment: .leading, spacing: 8) {
            if let title = component.title { Text(title).font(.headline) }
            ProgressView(value: value ?? 0).tint(theme.accent).accessibilityHidden(value == nil)
            Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—").font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.vertical, 6)
    }
}

struct TideToggleComponentView: View {
    let component: TideComponent
    let theme: TidePageTheme
    @State private var on = false

    var body: some View {
        Toggle(component.title ?? "开关", isOn: $on)
            .padding(.horizontal, 20).padding(.vertical, 6)
            .tint(theme.accent)
    }
}

struct TideImagePlaceholderView: View {
    let component: TideComponent
    let theme: TidePageTheme

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(theme.surface)
            .frame(height: 140)
            .overlay {
                Image(systemName: component.icon ?? "photo")
                    .font(.title2).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.vertical, 6)
            .accessibilityLabel(component.title ?? "图片占位")
    }
}

struct TideChartComponentView: View {
    let component: TideComponent
    let catalog: TidePageCatalog
    let theme: TidePageTheme

    private var works: [TidePageWork] {
        catalog.workPage(component, defaultLimit: 8).items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = component.title { Text(title).font(.headline) }
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(works) { work in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4).fill(theme.accent)
                            .frame(height: max(4, CGFloat(work.progress) * 90))
                        Text(work.title).font(.caption2).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 120, alignment: .bottom)
        }
        .padding(.horizontal, 20).padding(.vertical, 6)
    }
}

/// A node whose value comes from a sandbox script. When the script cannot run —
/// it timed out, it threw, or it used a bridge the reader did not authorize —
/// the node says so instead of showing nothing.
#if DEBUG
@MainActor
private enum TideScriptDebugTrace {
    static let enabled = ProcessInfo.processInfo.environment["NK_INTERFACE_TRACE_RUNS"] == "1"
    static var counts: [String: Int] = [:]
}
#endif

struct TideScriptValueView: View {
    let component: TideComponent
    let runner: ((String, [String], String?) -> TideScriptSandbox.Outcome)?

    @State private var result: String?
    @State private var failure: String?

    private var nodeKey: String { component.id ?? "node" }

    var body: some View {
#if DEBUG
        let traceCount = TideScriptDebugTrace.enabled ? TideScriptDebugTrace.counts[nodeKey, default: 0] : nil
#else
        let traceCount: Int? = nil
#endif
        content
            .padding(.horizontal, 20).padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("interface.script.\(nodeKey)")
            .modifier(DebugRunCountAccessibility(count: traceCount))
            .task(id: component.script) { run() }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let result {
                Text(result).font(.callout)
            } else if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func run() {
        guard let script = component.script, !script.isEmpty else {
            failure = "这个节点没有脚本内容"
            return
        }
        guard let runner else {
            failure = "预览模式不运行脚本"
            return
        }
#if DEBUG
        if TideScriptDebugTrace.enabled {
            TideScriptDebugTrace.counts[nodeKey, default: 0] += 1
        }
#endif
        switch runner(script, component.scriptBridges ?? [], component.id) {
        case .value(let value):
            result = TideScriptSandbox.Outcome.text(of: value)
            failure = nil
        case .refused(let reason):
            result = nil
            failure = reason
        }
    }
}

private struct DebugRunCountAccessibility: ViewModifier {
    let count: Int?
    func body(content: Content) -> some View {
#if DEBUG
        if let count {
            content.accessibilityValue("\(count)")
        } else {
            content
        }
#else
        content
#endif
    }
}

struct TideFavoriteButton: View {
    let work: TidePageWork
    let actions: TidePageActions
    let duration: Double

    var body: some View {
        if !work.isMediaServer {
            TideLiquidButton(action: { actions.toggleFavorite(work) }, duration: duration) {
                Image(systemName: work.isFavorite ? "heart.fill" : "heart")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(work.isFavorite ? Color.red : Color.primary)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.75) }
            }
            .accessibilityIdentifier("tide.favorite." + work.id)
            .accessibilityLabel(work.isFavorite ? "取消收藏" : "收藏")
        }
    }
}

struct TideSearchBarView: View {
    let component: TideComponent
    let catalog: TidePageCatalog
    let actions: TidePageActions
    let theme: TidePageTheme
    let duration: Double

    private var placeholder: String {
        let title = (component.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "搜索作品、小说、视频" : title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TideLiquidButton(action: actions.openSearch, duration: duration) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(placeholder).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .frame(maxWidth: .infinity)
                .background(theme.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
            }
            .accessibilityLabel(placeholder)
            .accessibilityIdentifier("tide.search.entry")
            let words = catalog.searchBarPage(limit: component.limit ?? 3).items.map(\.title)
            if !words.isEmpty {
                FlowRow(items: words) { word in
                    TideLiquidButton(action: { actions.openSearchWith(word) }, duration: duration) {
                        Text(word).font(.caption).lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                            .background(theme.surface.opacity(0.75), in: Capsule())
                    }
                    .accessibilityLabel("搜索 \(word)")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }
}

struct TidePageText: View {
    let text: String
    let style: String
    var fontSize: Double?
    var color: String?

    var body: some View {
        base
            .font(fontSize.map { Font.system(size: $0, design: .serif) } ?? defaultFont)
            .foregroundStyle(color.flatMap { Color(hex: $0) } ?? Color.primary)
    }

    private var defaultFont: Font {
        switch style {
        case "title": return .system(.title2, design: .serif).weight(.bold)
        case "subtitle": return .subheadline
        case "caption": return .caption
        case "serif": return .system(.title3, design: .serif)
        case "accent": return .headline
        default: return .body
        }
    }

    private var base: some View {
        Text(text)
            .font(defaultFont)
            .foregroundStyle(style == "subtitle" || style == "caption" ? Color.secondary : Color.primary)
    }
}

struct TidePageHeaderView: View {
    let component: TideComponent
    let document: TidePageDocument
    let actions: TidePageActions
    let duration: Double

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(component.title ?? document.name)
                    .font(.system(.largeTitle, design: .serif).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = component.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let action = component.action {
                TideLiquidButton(action: { runTideAction(action, actions: actions) }, duration: duration) {
                    Image(systemName: component.icon ?? "slider.horizontal.3")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel(component.title ?? "操作")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }
}

struct TidePageEmptyView: View {
    let document: TidePageDocument
    let catalog: TidePageCatalog
    let actions: TidePageActions

    var unavailable = false

    private var detail: String {
        if unavailable { return "当前数据暂不可用。" }
        if catalog.recordPage(for: .sources, limit: 0).total == 0 && catalog.works.isEmpty
            && catalog.workPage(for: .all, limit: 0).total == 0 {
            return "还没有内容源，也没有本地记录。"
        }
        return "当前筛选下没有作品。"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)
            Text(unavailable ? "暂时无法显示作品" : "这里暂时没有作品")
                .font(.system(.title3, design: .serif).weight(.semibold))
            Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                TideLiquidButton(action: actions.openSearch) {
                    Label("去搜索", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(.tint, in: Capsule())
                        .foregroundStyle(.white)
                }
                TideLiquidButton(action: actions.openLibrary) {
                    Label("打开书架", systemImage: "books.vertical")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
            if let comics = catalog.recordPage(for: .localComics, limit: 0).total,
               let videos = catalog.recordPage(for: .localVideos, limit: 0).total, comics > 0 || videos > 0 {
                Text("本机还有 \(comics) 部漫画、\(videos) 个视频。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
    }
}

struct TideQuickActionsView: View {
    let component: TideComponent
    let actions: TidePageActions
    let theme: TidePageTheme
    let duration: Double

    var body: some View {
        let items = component.actions ?? []
        FlowRow(items: items) { item in
            TideLiquidButton(action: { runTideAction(item.action, actions: actions) },
                             duration: duration) {
                HStack(spacing: 6) {
                    if let icon = item.icon {
                        Image(systemName: icon).font(.footnote.weight(.semibold))
                    }
                    Text(item.title).font(.footnote.weight(.semibold)).lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(theme.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
            }
            .accessibilityLabel(item.title)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

struct TideActionButtonView: View {
    let component: TideComponent
    let actions: TidePageActions
    let theme: TidePageTheme
    let duration: Double

    var body: some View {
        let action = component.action ?? .none
        TideLiquidButton(action: { runTideAction(action, actions: actions) }, duration: duration) {
            HStack(spacing: 6) {
                if let icon = component.icon {
                    Image(systemName: icon).font(.footnote.weight(.semibold))
                }
                Text(component.title ?? "操作").font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .foregroundStyle(theme.accentInk)
            .background(theme.accent, in: Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }
}

// MARK: - 翻选海报（第一屏）

private func deckPosition(_ work: TidePageWork, _ index: Int, _ page: TidePageCatalog.Page<TidePageWork>) -> String {
    let position = "\(index + 1) / \(page.items.count)"
    guard let total = page.total else { return "\(work.kindTitle) · 本组 \(position)" }
    if total > page.items.count { return "\(work.kindTitle) · 本组 \(position) · 共 \(total) 部" }
    return "\(work.kindTitle) · \(position)"
}

struct TideFlipDeckView: View {
    let component: TideComponent
    let document: TidePageDocument
    let catalog: TidePageCatalog
    let actions: TidePageActions
    let interactive: Bool
    let theme: TidePageTheme
    let reduceMotion: Bool

    @State private var index = 0
    @GestureState private var drag: CGSize = .zero

    private var motionOn: Bool { TideMotionPolicy.liquid(document.motion, reduceMotion: reduceMotion) }

    var body: some View {
        let page = catalog.workPage(component, defaultLimit: 8)
        let items = page.items
        if items.isEmpty {
            TidePageEmptyView(document: document, catalog: catalog, actions: actions, unavailable: page.hasUnavailableInput)
        } else {
            GeometryReader { geo in
                let current = min(max(index, 0), items.count - 1)
                let work = items[current]
                let meta = [work.subtitle, work.progressLabel]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                ZStack(alignment: .bottomLeading) {
                    TidePageArtwork(work: work)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .scaleEffect(x: motionOn ? 1 - min(abs(drag.width) / max(1, geo.size.width) * 0.18, 0.08) : 1,
                                     y: 1)
                        .rotation3DEffect(.degrees(motionOn ? Double(drag.width) / 30 : 0),
                                          axis: (x: 0, y: 1, z: 0), perspective: 0.35)
                    LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.18), .black.opacity(0.88)],
                                   startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 8) {
                        Spacer(minLength: 0)
                        Text(deckPosition(work, current, page))
                            .font(.caption.weight(.bold))
                            .tracking(1.6)
                            .foregroundStyle(.white.opacity(0.86))
                        Text(work.title)
                            .font(Tide.displayFont(for: work.title,
                                                   size: min(46, max(30, geo.size.width * 0.105))))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.72)
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("tide.flip.title")
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(2)
                        }
                        if work.progress > 0 {
                            ProgressView(value: work.progress)
                                .progressViewStyle(.linear)
                                .tint(.white)
                                .frame(maxWidth: 220)
                                .accessibilityLabel("进度")
                                .accessibilityValue("\(Int((work.progress * 100).rounded()))%")
                        }
                        HStack(spacing: 12) {
                            TideLiquidButton(action: {
                                runWorkAction(component.action ?? .continueSelected, work: work, actions: actions)
                            }, duration: document.motion.pressDuration) {
                                Label(work.actionTitle, systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .padding(.horizontal, 18)
                                    .frame(minHeight: 48)
                                    .foregroundStyle(.white)
                                    .background(theme.accent, in: Capsule())
                                    .overlay { Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.75) }
                            }
                            .accessibilityLabel("\(work.title)，\(work.actionTitle)")
                            .accessibilityIdentifier("tide.continue." + work.id)
                            Spacer(minLength: 4)
                            TideSplitArrows(canPrevious: items.count > 1, canNext: items.count > 1,
                                            split: document.motion.enabled && document.motion.split,
                                            duration: document.motion.pageDuration) { delta in
                                step(delta, count: items.count)
                            }
                        }
                        if items.count > 1 {
                            HStack(spacing: 10) {
                                ForEach(Array(pickIndexes(current: current, count: items.count).enumerated()),
                                        id: \.offset) { _, pickIndex in
                                    let pick = items[pickIndex]
                                    Button {
                                        withAnimation(motionOn ? .easeOut(duration: document.motion.pageDuration) : nil) {
                                            index = pickIndex
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            TidePageArtwork(work: pick)
                                                .frame(width: 34, height: 46)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(pick.kindTitle).font(.caption2)
                                                    .foregroundStyle(.white.opacity(0.72))
                                                Text(pick.title).font(.caption.weight(.semibold))
                                                    .lineLimit(1)
                                            }
                                        }
                                        .foregroundStyle(.white)
                                        .padding(.vertical, 5)
                                        .padding(.horizontal, 7)
                                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("看 \(pick.title)")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 18)
                }
                .overlay(alignment: .topTrailing) {
                    if component.showFavorite == true {
                        TideFavoriteButton(work: work, actions: actions,
                                           duration: document.motion.pressDuration)
                            .padding(16)
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            let threshold = TideGesturePolicy.threshold(width: geo.size.width,
                                                                         minimum: 44, ratio: 0.16)
                            guard TideGesturePolicy.advances(translation: value.translation.width,
                                                             threshold: threshold) else { return }
                            step(TideGesturePolicy.direction(value.translation.width), count: items.count)
                        }
                )
                .animation(motionOn ? .spring(response: document.motion.pressDuration, dampingFraction: 0.82) : nil,
                           value: drag)
                .onChange(of: items.map(\.id)) { old, new in
                    index = old.indices.contains(index) ? (new.firstIndex(of: old[index]) ?? 0) : 0
                }
            }
        }
    }

    private func step(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        let current = min(max(index, 0), count - 1)
        let next = ((current + delta) % count + count) % count
        withAnimation(motionOn ? .easeOut(duration: document.motion.pageDuration) : nil) {
            index = next
        }
    }

    private func pickIndexes(current: Int, count: Int) -> [Int] {
        guard count > 1 else { return [] }
        var out: [Int] = []
        for offset in 1...min(2, count - 1) {
            let candidate = (current + offset) % count
            if !out.contains(candidate) { out.append(candidate) }
        }
        return out
    }
}

// MARK: - 立体叠片（第二屏）

struct TideStackDeckView: View {
    let component: TideComponent
    let document: TidePageDocument
    let catalog: TidePageCatalog
    let actions: TidePageActions
    let interactive: Bool
    let theme: TidePageTheme
    let reduceMotion: Bool

    @State private var index = 0
    @GestureState private var drag: CGSize = .zero

    private var motionOn: Bool { TideMotionPolicy.liquid(document.motion, reduceMotion: reduceMotion) }

    var body: some View {
        let page = catalog.workPage(component, defaultLimit: 9)
        let items = page.items
        if items.isEmpty {
            TidePageEmptyView(document: document, catalog: catalog, actions: actions, unavailable: page.hasUnavailableInput)
        } else {
            GeometryReader { geo in
                let current = min(max(index, 0), items.count - 1)
                let work = items[current]
                let cardW = max(120, min(geo.size.width * 0.56, geo.size.height * 0.34, 230))
                let cardH = cardW * 40 / 27
                let dragCards = motionOn ? Double(drag.width / max(72, geo.size.width * 0.3)) : 0
                let slots = slots(items: items, current: current)
                VStack(spacing: 0) {
                    ZStack {
                        Circle()
                            .fill(theme.accent.opacity(0.18))
                            .frame(width: cardW * 1.55, height: cardW * 1.55)
                            .blur(radius: 26)
                            .accessibilityHidden(true)
                        ForEach(slots) { slot in
                            let position = Double(slot.delta) - dragCards
                            let distance = abs(position)
                            if distance < 2.35 {
                                Button {
                                    if slot.delta == 0 {
                                        actions.openWork(slot.work)
                                    } else {
                                        select(current + slot.delta, count: items.count)
                                    }
                                } label: {
                                    TideStackCard(work: slot.work, width: cardW, height: cardH,
                                                  selected: slot.delta == 0, distance: distance,
                                                  motionOn: motionOn)
                                }
                                .buttonStyle(.plain)
                                .offset(x: CGFloat(position) * geo.size.width * 0.205,
                                        y: CGFloat(distance) * 6)
                                .scaleEffect(1 - min(distance, 2) * 0.09)
                                .rotation3DEffect(.degrees(motionOn ? -position * 30 : 0),
                                                  axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                                .opacity(distance > 1.55 ? max(0, 1 - (distance - 1.55) * 1.1) : 1)
                                .zIndex(20 - distance)
                                .accessibilityLabel(slot.delta == 0
                                                    ? "\(slot.work.title)，\(slot.work.actionTitle)"
                                                    : "选择 \(slot.work.title)")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    VStack(spacing: 6) {
                        Text(deckPosition(work, current, page))
                            .font(.caption2.weight(.bold))
                            .tracking(1.4)
                            .foregroundStyle(.secondary)
                        Text(work.title)
                            .font(Tide.displayFont(for: work.title,
                                                   size: min(28, max(20, geo.size.width * 0.07))))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .accessibilityAddTraits(.isHeader)
                        let meta = [work.subtitle, work.progressLabel]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        if !meta.isEmpty {
                            Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if work.progress > 0 {
                            ProgressView(value: work.progress)
                                .tint(theme.accent)
                                .frame(maxWidth: 210)
                        }
                        HStack(spacing: 12) {
                            TideSplitArrows(canPrevious: items.count > 1, canNext: items.count > 1,
                                            split: document.motion.enabled && document.motion.split,
                                            duration: document.motion.pageDuration) { delta in
                                select(current + delta, count: items.count)
                            }
                            TideLiquidButton(action: {
                                runWorkAction(component.action ?? .continueSelected, work: work, actions: actions)
                            }, duration: document.motion.pressDuration) {
                                Label(work.actionTitle, systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 44)
                                    .foregroundStyle(theme.accentInk)
                                    .background(theme.accent, in: Capsule())
                            }
                            .accessibilityLabel("\(work.title)，\(work.actionTitle)")
                            .accessibilityIdentifier("tide.continue." + work.id)
                        }
                        .padding(.top, 2)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
                .overlay(alignment: .topTrailing) {
                    if component.showFavorite == true {
                        TideFavoriteButton(work: work, actions: actions,
                                           duration: document.motion.pressDuration)
                            .padding(16)
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            // Reduce Motion removes the animation, not the
                            // selection itself.
                            let threshold = TideGesturePolicy.threshold(width: geo.size.width,
                                                                         minimum: 40, ratio: 0.14)
                            guard TideGesturePolicy.advances(translation: value.translation.width,
                                                             threshold: threshold) else { return }
                            select(current + TideGesturePolicy.direction(value.translation.width),
                                   count: items.count)
                        }
                )
                .animation(motionOn ? .spring(response: document.motion.pageDuration, dampingFraction: 0.78) : nil,
                           value: drag)
                .onChange(of: items.map(\.id)) { old, new in
                    index = old.indices.contains(index) ? (new.firstIndex(of: old[index]) ?? 0) : 0
                }
            }
        }
    }

    private func select(_ target: Int, count: Int) {
        guard count > 0 else { return }
        let next = ((target % count) + count) % count
        withAnimation(motionOn ? .spring(response: document.motion.pressDuration, dampingFraction: 0.8) : nil) {
            index = next
        }
    }

    private struct Slot: Identifiable {
        let id: Int
        let delta: Int
        let work: TidePageWork
    }

    private func slots(items: [TidePageWork], current: Int) -> [Slot] {
        guard items.count > 1 else {
            return items.first.map { [Slot(id: 0, delta: 0, work: $0)] } ?? []
        }
        var seen = Set<Int>()
        var out: [Slot] = []
        for delta in [-2, -1, 0, 1, 2] {
            let raw = current + delta
            let wrapped = ((raw % items.count) + items.count) % items.count
            guard seen.insert(wrapped).inserted else { continue }
            out.append(Slot(id: delta, delta: delta, work: items[wrapped]))
        }
        return out
    }
}

private struct TideStackCard: View {
    let work: TidePageWork
    let width: CGFloat
    let height: CGFloat
    let selected: Bool
    let distance: Double
    let motionOn: Bool

    var body: some View {
        ZStack {
            ForEach((1...5).reversed(), id: \.self) { layer in
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(Color.white.opacity(0.38 + Double(5 - layer) * 0.1))
                    .offset(y: CGFloat(layer) * 1.7)
            }
            TidePageArtwork(work: work)
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.2)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(.white.opacity(selected ? 0.7 : 0.3), lineWidth: 1)
        }
        .shadow(color: .black.opacity(selected ? 0.24 : 0.12),
                radius: selected ? 18 : 10, y: selected ? 10 : 5)
    }
}

// MARK: - 海报网格（沿用六字段卡片样式）

struct TidePosterGridView: View {
    let component: TideComponent
    let document: TidePageDocument
    let catalog: TidePageCatalog
    let actions: TidePageActions
    let theme: TidePageTheme
    let reduceMotion: Bool

    var body: some View {
        let page = catalog.workPage(component, defaultLimit: 12)
        let items = page.items
        if items.isEmpty {
            TidePageEmptyView(document: document, catalog: catalog, actions: actions, unavailable: page.hasUnavailableInput)
        } else {
            let style = component.card ?? TideCardStyle()
            GeometryReader { geo in
                let script = component.cardScript?.trimmingCharacters(in: .whitespacesAndNewlines)
                let plans = script.flatMap { source in
                    try? TideStyleExpression.evaluate(source, type: scriptType, width: geo.size.width)
                }
                if let plans {
                    scriptGrid(items: items, total: page.total, plans: plans, geo: geo)
                } else {
                    standardGrid(items: items, total: page.total, style: style, geo: geo,
                                 note: script?.isEmpty == false
                                     ? "此尺寸样式无效，已回退默认拼贴。" : nil)
                }
            }
        }
    }

    private var scriptType: Int {
        switch component.source {
        case .continueWatching: 1
        case .favorites: 2
        default: 0
        }
    }

    @ViewBuilder
    private func standardGrid(items: [TidePageWork], total: Int?, style: TideCardStyle,
                              geo: GeometryProxy, note: String?) -> some View {
        let horizontal: CGFloat = 20
        let available = max(1, geo.size.width - horizontal * 2)
        let gap = CGFloat(style.gap)
        let span = max(1, min(style.span, style.columns))
        let rowsPerGrid = max(1, style.columns / span)
        let baseCardW = (available - gap * CGFloat(style.columns - 1)) / CGFloat(max(1, style.columns))
        let cardW = baseCardW * CGFloat(span) + gap * CGFloat(span - 1)
        let cardH = cardW / CGFloat(max(0.6, style.ratio))
        let labelH: CGFloat = 42
        let rows = max(1, Int((geo.size.height - 8) / max(1, cardH + labelH + gap)))
        let maxItems = rows * rowsPerGrid
        let visible = Array(items.prefix(maxItems))
        VStack(alignment: .leading, spacing: 6) {
            if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top),
                                     count: rowsPerGrid),
                      spacing: gap) {
                ForEach(visible) { work in
                    ZStack(alignment: .topTrailing) {
                        Button {
                            runWorkAction(component.action ?? .openSelected, work: work, actions: actions)
                        } label: {
                            tideCard(work, style: style, width: cardW, height: cardH,
                                     fields: component.fields ?? TideField.allCases)
                        }
                        .buttonStyle(TideLiquidButtonStyle(duration: document.motion.pressDuration))
                        .accessibilityLabel("\(work.title)，\(work.progressLabel ?? work.kindTitle)")
                        if component.showFavorite == true {
                            TideFavoriteButton(work: work, actions: actions,
                                               duration: document.motion.pressDuration)
                                .padding(4)
                        }
                    }
                }
            }
            quantity(total: total, visible: visible.count)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, horizontal)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func quantity(total: Int?, visible: Int) -> some View {
        if let total, total > visible {
            Text("共 \(total) 部 · 已显示 \(visible) 部")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private struct ScriptEntry: Identifiable {
        let id: String
        let work: TidePageWork
        let style: TideCardStyle
    }

    private func scriptRows(items: [TidePageWork], plans: [TideCardStyle],
                            columns: Int, rows: Int) -> [[ScriptEntry]] {
        guard !plans.isEmpty else { return [] }
        let entries = items.enumerated().map { index, work in
            ScriptEntry(id: work.id, work: work, style: plans[index % plans.count])
        }
        let ranges = TidePageCatalog.visibleRows(spans: entries.map { $0.style.span }, columns: columns, rows: rows)
        return ranges.map { Array(entries[$0]) }
    }

    @ViewBuilder
    private func scriptGrid(items: [TidePageWork], total: Int?, plans: [TideCardStyle],
                            geo: GeometryProxy) -> some View {
        let horizontal: CGFloat = 20
        let available = max(1, geo.size.width - horizontal * 2)
        let columns = max(1, plans.first?.columns ?? 1)
        let gap = CGFloat(plans.first?.gap ?? 10)
        let baseCardW = (available - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let labelH: CGFloat = 42
        let tallest = plans.map { (baseCardW * CGFloat($0.span) + gap * CGFloat($0.span - 1))
            / CGFloat(max(0.6, $0.ratio)) }.max() ?? 120
        let rows = max(1, Int((geo.size.height - 8) / max(1, tallest + labelH + gap)))
        // Multi-column cards consume more than one slot. Count only the
        // packed rows that fit the existing height budget.
        let rowsOut = scriptRows(items: items, plans: plans, columns: columns, rows: rows)
        let visibleCount = rowsOut.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(rowsOut.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: gap) {
                    ForEach(row) { entry in
                        let span = max(1, min(entry.style.span, columns))
                        let width = baseCardW * CGFloat(span) + gap * CGFloat(span - 1)
                        ZStack(alignment: .topTrailing) {
                            Button {
                                runWorkAction(component.action ?? .openSelected,
                                              work: entry.work, actions: actions)
                            } label: {
                                tideCard(entry.work, style: entry.style, width: width,
                                         height: width / CGFloat(max(0.6, entry.style.ratio)),
                                         fields: component.fields ?? TideField.allCases)
                            }
                            .buttonStyle(TideLiquidButtonStyle(duration: document.motion.pressDuration))
                            .accessibilityLabel("\(entry.work.title)，\(entry.work.progressLabel ?? entry.work.kindTitle)")
                            if component.showFavorite == true {
                                TideFavoriteButton(work: entry.work, actions: actions,
                                                   duration: document.motion.pressDuration)
                                    .padding(4)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            quantity(total: total, visible: visibleCount)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, horizontal)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func tideCard(_ work: TidePageWork, style: TideCardStyle,
                          width: CGFloat, height: CGFloat,
                          fields: [TideField]) -> some View {
        let radius = CGFloat(style.radius)
        let showsTitle = fields.contains(.title)
        let showsDetail = fields.contains(.progress) || fields.contains(.chapter)
            || fields.contains(.source) || fields.contains(.kind)
        let detail = [work.progressLabel, work.sourceKey, work.kindTitle]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let label = VStack(alignment: .leading, spacing: 2) {
            if showsTitle { Text(work.title).font(.footnote.weight(.semibold)).lineLimit(1) }
            if showsDetail {
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        if style.text == 0 {
            VStack(alignment: .leading, spacing: 5) {
                if fields.contains(.cover) {
                    TidePageArtwork(work: work)
                        .frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.secondary.opacity(0.14)).frame(width: width, height: height)
                }
                label
            }
            .frame(width: width, alignment: .leading)
        } else {
            ZStack(alignment: style.text == 2 ? .topLeading : .bottomLeading) {
                if fields.contains(.cover) {
                    TidePageArtwork(work: work)
                        .frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.secondary.opacity(0.14)).frame(width: width, height: height)
                }
                LinearGradient(colors: style.text == 2
                               ? [.black.opacity(0.55), .clear]
                               : [.clear, .black.opacity(0.72)],
                               startPoint: .top, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    if showsTitle { Text(work.title).font(.footnote.weight(.semibold)).lineLimit(1) }
                    if showsDetail {
                        Text(detail).font(.caption2).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .padding(8)
            }
            .frame(width: width, height: height)
        }
    }
}
