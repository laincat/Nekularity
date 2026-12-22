import NekularityKit
import SwiftUI

/// Vertical scrolling reader for one chapter, with previous/next chapter.
struct ReaderView: View {
    @State var route: ReaderRoute
    @Environment(SourceLibrary.self) private var library
    @Environment(ShelfStore.self) private var shelf
    @Environment(\.dismiss) private var dismiss
    @State private var images: [String] = []
    @State private var error: String?
    @State private var loading = true
    @State private var chapterAttempt = 0
    @State private var chromeHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tidePresentation) private var presentation
    @State private var lastPage = 0
    /// Result of the last "收藏本页", shown briefly in the toolbar.
    @State private var keptNote: String?
    @AppStorage("readerLayout") private var layout: ReaderLayout = .vertical
    @AppStorage("readerRightToLeft") private var rightToLeft = false
    /// Whether reaching the end of a chapter opens the next one. Off by
    /// default: a reader that jumps on its own is a surprise.
    @AppStorage("readerAutoNext") private var autoNext = false
    /// Which page a paged reader shows, by its number in the chapter.
    @State private var pagedNumber = 1
    /// The page to return to once the chapter's images arrive.
    @State private var verticalPage: Int?
    @State private var userScrolled = false
    @State private var displayOnly = false

    init(route: ReaderRoute) { _route = State(initialValue: route) }

    var body: some View {
        GeometryReader { geo in
            if loading || images.isEmpty {
                Color.clear
            } else if layout == .paged {
                paged(geo)
            } else {
                vertical(geo)
            }
        }
        .overlay {
            if loading { ProgressView("正在加载章节") }
            else if let error {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: { Button("重试") { chapterAttempt += 1 } }
            } else if images.isEmpty {
                // A chapter can come back empty without being an error: the source
                // answered, it just has no pages to show. An empty screen would read
                // as a broken reader.
                ContentUnavailableView {
                    Label("这一话没有可读的页面", systemImage: "photo.on.rectangle.angled")
                } description: { Text("源没有返回图片，可以返回选择其他章节。") } actions: {
                    Button("重试") { chapterAttempt += 1 }
                    Button("返回") { dismiss() }
                }
            }
        }
        .themedPage()
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar)
        .tideImmersive()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    keepPage()
                } label: {
                    Label(keptNote ?? "收藏本页", systemImage: "bookmark")
                }
                .disabled(images.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排版", selection: $layout) {
                        ForEach(ReaderLayout.allCases) { Text($0.title).tag($0) }
                    }
                    if layout == .paged {
                        Picker("方向", selection: $rightToLeft) {
                            Text("左→右").tag(false)
                            Text("右→左").tag(true)
                        }
                    }
                    // Paged reading has no "before the end" to observe: the
                    // pages are a TabView, which builds its neighbours ahead.
                    if layout == .vertical {
                        Toggle("自动接续", isOn: $autoNext)
                    }
                } label: {
                    Label("排版", systemImage: "rectangle.split.3x1")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !chromeHidden, !images.isEmpty {
                HStack(spacing: 12) {
                    ProgressView(value: Double(max(1, lastPage)), total: Double(images.count))
                        .tint(Tide.coral).accessibilityHidden(true)
                    Text("第 \(max(1, lastPage)) / \(images.count) 页")
                        .font(.footnote.monospacedDigit()).fixedSize(horizontal: true, vertical: false)
                        .accessibilityIdentifier("reader.pages")
                    if route.isOffline {
                        // "From the device" is the fact that makes a blank network
                        // irrelevant; without it the reader looks like it is about
                        // to fail.
                        Label("已下载", systemImage: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityIdentifier("reader.offline")
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 8)
                .frame(maxWidth: 680)
                .background(.bar)
            }
        }
        .statusBarHidden(chromeHidden)
        .onAppear {
            // An applied page may ask for an immersive reader; the default
            // presentation keeps the existing visible chrome.
            if presentation.reader.mode == .immersive { chromeHidden = true }
        }
        .onTapGesture {
            if !images.isEmpty { withAnimation(reduceMotion ? nil : .default) { chromeHidden.toggle() } }
        }
        .onChange(of: layout) {
            userScrolled = false
            pagedNumber = max(1, lastPage)
            verticalPage = max(0, lastPage - 1)
        }
        .onChange(of: route.index) { shelf.flush() }
        .onDisappear { shelf.flush() }
        .task(id: [route.index, chapterAttempt]) { await load() }
    }

    /// One page under the last: the long strip the app started with.
    @ViewBuilder
    private func vertical(_ geo: GeometryProxy) -> some View {
        let chapter = route
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(images.enumerated()), id: \.offset) { i, url in
                        ReaderPage(key: .init(source: chapter.source, url: url, comicID: chapter.comicID,
                                              chapterID: chapter.chapterID, isThumbnail: false),
                                   width: geo.size.width, number: i + 1)
                            .id(i)
                    }
                    chapterFooter
                    if autoNext {
                        Color.clear.frame(height: 1).onAppear(perform: nextChapterIfPossible)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $verticalPage, anchor: .top)
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting { userScrolled = true }
            }
            .onChange(of: verticalPage) { _, page in
                if chapter == route, userScrolled, let page { recordPage(page + 1) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { restorePosition(proxy) }
            .onScrollGeometryChange(for: CGSize.self) { $0.contentSize } action: { _, _ in
                // Decoding replaces estimated heights. The binding can already
                // point at the first visible row, so use the saved page here.
                restorePosition(proxy)
            }
        }
        .id(route)
    }

    private func restorePosition(_ proxy: ScrollViewProxy) {
        guard !userScrolled, lastPage > 1, images.indices.contains(lastPage - 1) else { return }
        proxy.scrollTo(lastPage - 1, anchor: .top)
    }

    /// One page at a time, swipe to turn. Right-to-left reverses the order so
    /// a swipe from the right edge goes forward, as printed manga reads.
    @ViewBuilder
    private func paged(_ geo: GeometryProxy) -> some View {
        let pages = images
        let chapter = route
        let order = rightToLeft ? Array(pages.indices.reversed()) : Array(pages.indices)
        TabView(selection: $pagedNumber) {
            ForEach(order, id: \.self) { i in
                VStack(spacing: 0) {
                    ReaderPage(key: .init(source: chapter.source, url: pages[i], comicID: chapter.comicID,
                                          chapterID: chapter.chapterID, isThumbnail: false),
                               width: geo.size.width, number: i + 1, pageHeight: geo.size.height)
                        .frame(maxHeight: .infinity, alignment: .center)
                    chapterFooter
                }
                .tag(i + 1)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .id(route)
        .onChange(of: pagedNumber) { old, new in
            guard new != old, chapter == route else { return }
            recordPage(new)
        }
    }

    @ViewBuilder private var chapterFooter: some View {
        if route.archive == nil {
        HStack {
            if ReaderNavigation.canGoPrevious(index: route.index) {
                Button { changeChapter(to: route.index - 1) } label: { Label("上一章", systemImage: "chevron.left") }
            }
            Spacer()
            if ReaderNavigation.canGoNext(index: route.index, chapterCount: route.chapters.count) {
                Button { changeChapter(to: route.index + 1) } label: { Label("下一章", systemImage: "chevron.right").labelStyle(TrailingIcon()) }
                    .buttonStyle(.borderedProminent)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("已是最后一章").font(.caption).foregroundStyle(.secondary)
                    Button { dismiss() } label: { Label("返回", systemImage: "arrow.uturn.backward") }
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20).padding(.vertical, 10)
        }
    }

    /// Opens the next chapter once the reader has scrolled to the end of this
    /// one. A chapter with a single page is not a scroll, so it stays put.
    private func nextChapterIfPossible() {
        guard userScrolled else { return }
        if let next = ReaderNavigation.autoNextIndex(autoNext: autoNext, pageCount: images.count,
                                                     lastPage: lastPage, index: route.index,
                                                     chapterCount: route.chapters.count) {
            changeChapter(to: next)
        }
    }

    private func changeChapter(to index: Int) {
        guard !loading, route.chapters.indices.contains(index) else { return }
        // Never pair the new chapter ID with the previous chapter's URLs.
        images = []
        userScrolled = false
        loading = true
        route.index = index
    }

    /// Writes a page number to the shelf, for the paged reader.
    private func recordPage(_ number: Int) {
        guard !images.isEmpty, number != lastPage else { return }
        lastPage = min(max(1, number), images.count)
        if let archive = route.archive {
            shelf.recordDownloadedPage(archive, page: lastPage, opened: false)
            return
        }
        let percent = min(100, max(0, Int((Double(lastPage) / Double(images.count) * 100).rounded())))
        let comic = ShelfComic(source: route.source, id: route.comicID,
                               title: route.comicTitle.isEmpty ? route.title : route.comicTitle,
                               author: route.author, cover: route.cover)
        if displayOnly || !shelf.updateProgress(source: route.source, id: route.comicID,
                                 chapter: route.title, chapterIndex: route.index,
                                 page: lastPage, percent: percent) {
            displayOnly = false
            shelf.record(ShelfHistory(comic: comic, chapter: route.title, chapterID: route.chapterID,
                                     chapterIndex: route.index, page: lastPage, percent: percent,
                                     unitCount: max(1, route.chapters.count), pageCount: images.count))
        }
    }

    /// Keeps the page at the top of the screen, the one the reader is on.
    private func keepPage() {
        let number = max(1, lastPage)
        guard images.indices.contains(number - 1) else { return }
        // A single-chapter comic has no chapter id; the shelf stores "" for
        // it, the same way an empty chapter name is stored.
        var catalogIndex = route.index
        if let archive = route.archive {
            if let saved = shelf.entry(source: route.source, id: route.comicID),
               saved.chapterID == archive.chapterID, saved.chapterPositionUnknown != true,
               saved.chapterIndex >= 0, saved.chapterIndex < (saved.unitCount ?? 0) {
                catalogIndex = saved.chapterIndex
            } else if let position = archive.position, position.index >= 0, position.index < position.total {
                catalogIndex = position.index
            } else {
                keptNote = "请先联网更新章节目录"
                return
            }
        }
        let page = KeptPage(source: route.source, comicID: route.comicID,
                            comicTitle: route.comicTitle.isEmpty ? route.title : route.comicTitle,
                            chapterID: route.chapterID ?? "", chapterIndex: catalogIndex,
                            chapterName: route.title, page: number, url: images[number - 1])
        let added = shelf.keepPage(page)
        keptNote = added ? "已收藏" : "已经收藏过"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            keptNote = nil
        }
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        loading = true
        chromeHidden = false
        error = nil
        images = []
        lastPage = 0
        userScrolled = false
        let requested = route
        defer { if !Task.isCancelled, route == requested { loading = false } }
        let started = Date()
        do {
            // A downloaded chapter is read from the archive: the page list is in
            // the manifest, and asking the source for it would turn "offline"
            // into "failed" the moment there is no network.
            let pages: [String]
            if let archive = route.archive {
                pages = archive.pages
            } else {
                pages = try await library.core.chapterImages(key: route.source, comicID: route.comicID, chapterID: route.chapterID)
            }
            guard !Task.isCancelled, route == requested, !pages.isEmpty else { return }
            SourceProbe.log("step=chapter source=\(route.source) comic=\(route.comicID)"
                            + " chapter=\(route.chapterID ?? "null") pages=\(pages.count)"
                            + " ms=\(SourceProbe.since(started))")
            let saved = shelf.entry(source: route.source, id: route.comicID)
            let start: ShelfStore.ReadingStart
            if let archive = route.archive {
                start = .init(wanted: shelf.downloadedPage(for: archive), count: pages.count)
            } else {
                let matching = saved?.resumeChapter(in: route.chapters) == route.index ? saved : nil
                start = shelf.readingStart(source: route.source, comicID: route.comicID,
                                           chapterID: route.chapterID, matching: matching, count: pages.count)
            }
            displayOnly = start.truncated
            let page = start.displayed
            images = pages
            verticalPage = page - 1
            pagedNumber = page
            lastPage = page
            guard !displayOnly else { return }
            if let archive = route.archive {
                shelf.recordDownloadedPage(archive, page: page, opened: true)
            } else {
                // Opening a chapter is what the shelf remembers.
                shelf.record(ShelfHistory(
                    comic: ShelfComic(source: route.source, id: route.comicID,
                                      title: route.comicTitle.isEmpty ? route.title : route.comicTitle,
                                      author: route.author, cover: route.cover),
                    chapter: route.title, chapterID: route.chapterID, chapterIndex: route.index,
                    page: page, percent: Int((100 * Double(page) / Double(pages.count)).rounded()),
                    unitCount: max(1, route.chapters.count), pageCount: pages.count,
                    catalogUpdatedAt: route.catalogTime))
            }
        } catch {
            if !Task.isCancelled, route == requested, (error as? CoreError)?.isCancelled != true {
                SourceProbe.failed("chapter", source: route.source, error: error)
                self.error = error.localizedDescription
            }
        }
    }
}

/// How the reader lays a chapter out.
enum ReaderLayout: String, CaseIterable, Identifiable {
    /// One page under the last, scrolled vertically.
    case vertical
    /// One page per screen, swiped sideways.
    case paged

    var id: String { rawValue }
    var title: String { self == .vertical ? "竖向滚动" : "单页翻页" }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

/// One page. Until it loads it reserves a portrait-sized slot, so the
/// scroll position does not jump.
private struct ReaderPage: View {
    let key: ImageLoader.Key
    let width: CGFloat
    let number: Int
    var pageHeight: CGFloat? = nil
    @Environment(\.imageLoader) private var loader
    @Environment(\.displayScale) private var scale
    @State private var page = ReaderPageState()
    @State private var attempt = 0

    var body: some View {
        let request = ReaderPageState.Request(key: key, maxWidth: Int(width * scale), attempt: attempt)
        VStack(spacing: 0) {
            if let image = page.image(for: request)?.image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: width, height: pageHeight ?? (width * CGFloat(image.height) / CGFloat(max(1, image.width))))
                    .accessibilityLabel("第 \(number) 页")
                    .accessibilityIdentifier("reader.page.\(number)")
            } else {
                ZStack {
                    if page.failed(for: request) {
                        Button { attempt += 1 } label: {
                            Label("第 \(number) 页加载失败,点按重试", systemImage: "arrow.clockwise")
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: width, height: width * 1.4)
            }
        }
        .task(id: request) {
            guard !Task.isCancelled else { return }
            let id = page.begin(request)
            let image = try? await loader?.image(request.key, maxWidth: request.maxWidth)
            page.finish(id, image: image)
        }
        .onDisappear { page.close() }
    }
}
