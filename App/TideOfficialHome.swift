import NekularityKit
import SwiftUI

/// The applied, unmodified official text uses this presentation. UI state lives
/// in this view, keyed by the host's actual library opening and never saved to the shelf.
struct TideOfficialHome: View {
    let snapshot: TideHomeSnapshot
    let actions: TidePageActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var state = TideHomeState()
    @FocusState private var searchFocused: Bool
    @Namespace private var dockGlass

    private var dark: Bool { state.layout == .poster }
    private var ink: Color { dark ? .white : Color(red: 0.04, green: 0.13, blue: 0.21) }
    private var motion: Animation? { reduceMotion ? nil : .spring(duration: 0.43, bounce: 0.12) }

    private struct StageScope: Hashable {
        let layout: TideHomeLayout
        let filter: TideHomeFilter
    }

    private var scope: StageScope { StageScope(layout: state.layout, filter: state.filter) }

    private func position(for bound: StageScope) -> Binding<TideHomePosition> {
        Binding(get: { state.position }, set: { value in
            guard scope == bound else { return }
            state.updatePosition { $0 = value }
        })
    }

    var body: some View {
        let matching = snapshot.works(matching: state.filter)
        let unavailable = snapshot.hasUnavailableInput(state.filter)
        GeometryReader { geometry in
            ZStack {
                tideBackdrop.ignoresSafeArea()
                stage(matching, unavailable: unavailable)
                if state.tool == .search {
                    ZStack(alignment: .bottom) {
                        Rectangle().fill(.black.opacity(reduceTransparency ? 0.82 : 0.40))
                            .ignoresSafeArea()
                            .onTapGesture { setTool(.collapsed) }
                            .accessibilityHidden(true)
                        searchResults(maxHeight: max(120, geometry.size.height - 134))
                            .frame(maxWidth: 560)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 70)
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
                VStack {
                    topControls(matchCount: unavailable ? nil : matching.count).tint(ink)
                    Spacer(minLength: 0)
                    bottomControls(width: max(0, geometry.size.width - 40))
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 8)
            }
        }
        .foregroundStyle(ink)
        .onKeyPress(.escape) {
            guard state.tool != .collapsed else { return .ignored }
            setTool(.collapsed)
            return .handled
        }
    }

    private var tideBackdrop: some View {
        LinearGradient(colors: dark
                       ? [Color(red: 0.07, green: 0.18, blue: 0.32), TideHomeStage.night]
                       : [Color(red: 0.82, green: 0.92, blue: 0.98), Color(red: 0.95, green: 0.97, blue: 0.98)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder
    private func stage(_ matching: [TidePageWork], unavailable: Bool) -> some View {
        let visible = Array(matching.prefix(state.position.visibleLimit))
        let total: Int? = unavailable ? nil : matching.count
        let more: (() -> Void)? = visible.count < matching.count ? { showMore() } : nil
        if visible.isEmpty && state.layout != .board {
            emptyStage(unavailable: unavailable)
        } else {
            TideHomeStage(layout: state.layout, snapshot: snapshot, filter: state.filter,
                          works: visible, matching: matching, total: total, actions: actions,
                          position: position(for: scope), showMore: more)
                .id(scope)
                .accessibilityHidden(state.tool == .search)
                .allowsHitTesting(state.tool != .search)
        }
    }

    private func emptyStage(unavailable: Bool) -> some View {
        let title = unavailable ? "部分资料暂不可用" : "没有符合条件的作品"
        let symbol = unavailable ? "exclamationmark.circle" : "rectangle.stack"
        let message = unavailable ? "可以切换筛选或打开书架。" : "这里显示书架收藏、待看和最近打开的作品。"
        return VStack(spacing: 12) {
            ScrollView {
                ContentUnavailableView(title, systemImage: symbol, description: Text(message))
            }
            .defaultScrollAnchor(.center)
            Button("打开书架", action: actions.openLibrary)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("tide.home.empty.library")
        }
        .padding(.top, 58)
        .padding(.bottom, 76)
        .frame(maxWidth: 530)
    }

    private func showMore() { state.updatePosition { $0.visibleLimit += 24 } }

    private func topControls(matchCount: Int?) -> some View {
        HStack(spacing: 0) {
            typeMenu
            Spacer(minLength: 8)
            layoutMenu(matchCount: matchCount)
            Spacer(minLength: 8)
            sourceMenu
        }
    }

    private var typeMenu: some View {
        Menu {
            Button { state.filter.kind = nil } label: {
                filterLabel("全部类型", selected: state.filter.kind == nil)
            }
            ForEach(TidePageWork.Kind.tideHomeKinds, id: \.self) { kind in
                Button { state.filter.kind = kind } label: {
                    filterLabel(kind.homeTitle, selected: state.filter.kind == kind)
                }
                .accessibilityIdentifier("tide.home.kind.\(kind.rawValue)")
            }
        } label: {
            topIcon(state.filter.kind?.homeSymbol ?? "square.grid.2x2", selected: state.filter.kind != nil)
        }
        .accessibilityLabel("作品类型")
        .accessibilityValue(state.filter.kind?.homeTitle ?? "全部类型")
        .accessibilityIdentifier("tide.home.filter.type")
    }

    private func layoutMenu(matchCount: Int?) -> some View {
        Menu {
            Button("编辑界面", systemImage: "slider.horizontal.3", action: actions.openStudio)
                .accessibilityIdentifier("interface.openStudio")
            Section(matchCount.map { "资料库匹配 \($0) 项" } ?? "部分资料暂不可用") {
                ForEach(TideHomeLayout.allCases, id: \.self) { layout in
                    Button { state.layout = layout } label: {
                        filterLabel("\(layout.number) \(layout.title)", selected: layout == state.layout)
                    }
                    .accessibilityIdentifier("tide.home.layout.\(layout.number)")
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.split.2x1")
                Text(state.layout.number).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .modifier(TideHomeGlass(dark: dark))
        }
        .accessibilityLabel("切换首页版式")
        .accessibilityValue(state.layout.title)
        .accessibilityIdentifier("tide.home.layout")
    }

    private var sourceMenu: some View {
        let sources = Set(snapshot.catalog.works.map(TideHomeSource.init))
        let names = Dictionary(grouping: sources, by: snapshot.sourceName)
        let options = sources.sorted {
            let lhs = snapshot.sourceName($0)
            let rhs = snapshot.sourceName($1)
            if lhs != rhs { return lhs.localizedStandardCompare(rhs) == .orderedAscending }
            return $0.orderKey < $1.orderKey
        }
        return Menu {
            ForEach(TideHomeFilter.Collection.allCases, id: \.self) { collection in
                Button {
                    state.filter.source = nil
                    state.filter.collection = collection
                } label: {
                    filterLabel(collection.homeTitle, selected: state.filter.source == nil && state.filter.collection == collection)
                }
            }
            if !options.isEmpty { Divider() }
            ForEach(options, id: \.self) { source in
                let name = snapshot.sourceName(source)
                Button {
                    state.filter.source = source
                    state.filter.collection = .all
                } label: {
                    filterLabel(names[name, default: []].count > 1 ? "\(name) · \(source.disambiguation)" : name,
                                selected: state.filter.source == source)
                }
                .accessibilityIdentifier("tide.home.source.\(source.orderKey)")
            }
        } label: {
            topIcon("sparkles", selected: state.filter.source != nil || state.filter.collection != .all)
        }
        .accessibilityLabel("作品来源或集合")
        .accessibilityValue(state.filter.source.map(snapshot.sourceName) ?? state.filter.collection.homeTitle)
        .accessibilityIdentifier("tide.home.filter.source")
    }

    private func filterLabel(_ title: String, selected: Bool) -> some View {
        Label(title, systemImage: selected ? "checkmark" : "circle")
    }

    private func topIcon(_ symbol: String, selected: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 44, height: 44)
            .overlay(alignment: .topTrailing) {
                if selected {
                    Circle().fill(.tint).frame(width: 7, height: 7).padding(5).accessibilityHidden(true)
                }
            }
            .modifier(TideHomeGlass(dark: dark))
    }

    private func setTool(_ next: TideHomeState.Tool, focus: Bool = false) {
        withAnimation(motion) {
            if next == .collapsed { state.collapse() }
            else { state.toggle(next) }
        }
        searchFocused = focus && state.tool == .search
    }

    private func bottomControls(width: CGFloat) -> some View {
        let pendingSearch = state.tool == .search
        let navigation = state.tool == .navigation
        let available = max(54, width - 68)
        let leftWidth = navigation ? min(224, available) : 54
        let rightWidth = pendingSearch ? min(560, available) : 54
        return GlassEffectContainer(spacing: 12) {
            HStack(spacing: 0) {
                navigationDock(expanded: navigation, width: leftWidth)
                    .glassEffectID("navigation", in: dockGlass)
                Spacer(minLength: 14)
                searchDock(expanded: pendingSearch, width: rightWidth)
                    .glassEffectID("search", in: dockGlass)
            }
        }
    }

    private func navigationDock(expanded: Bool, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button {
                setTool(state.tool == .search ? .collapsed : .navigation)
            } label: {
                Image(systemName: "house").font(.system(size: 19, weight: .semibold))
                    .frame(width: 54, height: 54)
                    .background(expanded ? ink.opacity(0.10) : .clear, in: Capsule())
            }
            .accessibilityLabel("首页导航")
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityIdentifier("tide.home.dock.navigation")
            if expanded {
                dockShortcut("书架", symbol: "books.vertical", action: actions.openLibrary)
                    .accessibilityIdentifier("tide.home.dock.library")
                dockShortcut("足迹", symbol: "clock.arrow.circlepath", action: actions.openActivityTab)
                    .accessibilityIdentifier("tide.home.dock.activity")
                dockShortcut("设置", symbol: "gearshape", action: actions.openSettingsTab)
                    .accessibilityIdentifier("tide.home.dock.settings")
            }
        }
        .frame(width: width, height: 54, alignment: .leading)
        .clipped()
        .modifier(TideHomeGlass(dark: dark))
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { drag in
            guard let step = drag.tideHomeStep(), (step == -1) != expanded else { return }
            setTool(.navigation)
        })
    }

    private func dockShortcut(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            setTool(.collapsed)
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 54)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private func searchDock(expanded: Bool, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button { setTool(.search, focus: true) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .semibold))
                    .frame(width: 54, height: 54)
            }
            .accessibilityLabel(expanded ? "收起即时搜索" : "展开即时搜索")
            .accessibilityIdentifier("tide.search.entry")
            if expanded {
                TextField("搜索资料库", text: $state.query)
                    .foregroundStyle(.white)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit { searchFocused = false }
                    .onKeyPress(.escape) {
                        setTool(.collapsed)
                        return .handled
                    }
                    .onChange(of: state.query) { _, _ in state.searchLimit = 6 }
                    .accessibilityIdentifier("tide.home.search.field")
                if !state.query.isEmpty {
                    Button { state.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 54)
                    }
                    .accessibilityLabel("清空搜索")
                }
            }
        }
        .frame(width: width, height: 54, alignment: expanded ? .leading : .trailing)
        .clipped()
        .foregroundStyle(expanded ? .white : ink)
        .modifier(TideHomeGlass(dark: expanded || dark))
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { drag in
            guard let step = drag.tideHomeStep(), (step == 1) != expanded else { return }
            setTool(.search, focus: true)
        })
    }

    private func searchResults(maxHeight: CGFloat) -> some View {
        let hits = snapshot.search(state.query, kind: state.searchKind)
        let unavailable = snapshot.hasUnavailableInput(TideHomeFilter(kind: state.searchKind))
        return VStack(alignment: .leading, spacing: 2) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    searchKindButton(nil)
                    ForEach(TidePageWork.Kind.tideHomeKinds, id: \.self) { kind in searchKindButton(kind) }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.hidden)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text(unavailable ? "部分资料暂不可用" : "资料库匹配 \(hits.count) 项")
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                        .accessibilityIdentifier("tide.home.search.count")
                    if hits.isEmpty {
                        Text(unavailable ? "暂时无法确认是否有匹配作品" : "没有匹配的作品").font(.body)
                    }
                    ForEach(hits.prefix(state.searchLimit)) { item in
                        Button {
                            if state.locate(item, in: snapshot) { searchFocused = false }
                        } label: {
                            HStack(spacing: 10) {
                                TidePageArtwork(work: item).frame(width: 32, height: 44)
                                    .clipShape(.rect(cornerRadius: 5))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.callout.weight(.semibold))
                                    Text("\(item.kindTitle) · \(snapshot.sourceName(item))").font(.caption)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.turn.down.left").accessibilityHidden(true)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("在当前版式定位")
                        .accessibilityIdentifier("tide.home.search.result.\(item.id)")
                    }
                    if hits.count > state.searchLimit {
                        Button("显示更多") { state.searchLimit += 6 }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("tide.home.search.more")
                    }
                    Button {
                        searchFocused = false
                        setTool(.collapsed)
                        if state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            actions.openSearch()
                        } else {
                            actions.openSearchWith(state.query)
                        }
                    } label: {
                        Label("搜索已安装来源", systemImage: "arrow.up.right").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("tide.home.search.sources")
                }
                .padding(.horizontal, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("tide.home.search.list")
        }
        .foregroundStyle(.white)
        .padding(.vertical, 6)
        .frame(maxHeight: min(420, maxHeight))
        .background(reduceTransparency ? TideHomeStage.night : TideHomeStage.night.opacity(0.92),
                    in: RoundedRectangle(cornerRadius: 24))
        .accessibilityIdentifier("tide.home.search.results")
    }

    private func searchKindButton(_ kind: TidePageWork.Kind?) -> some View {
        Button {
            state.searchKind = kind
            state.searchLimit = 6
        } label: {
            Text(kind?.homeTitle ?? "全部")
                .font(.callout)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(state.searchKind == kind ? Color.white.opacity(0.22) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(state.searchKind == kind ? .isSelected : [])
    }
}

struct TideHomeGlass: ViewModifier {
    let dark: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let solid = dark ? TideHomeStage.night : Color(red: 0.86, green: 0.95, blue: 0.98)
        content
            .background(reduceTransparency ? solid : solid.opacity(dark ? 0.42 : 0.20), in: Capsule())
            .glassEffect(reduceTransparency ? .identity : .regular.interactive(), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(dark ? 0.45 : 0.36), lineWidth: 0.8).allowsHitTesting(false) }
            .contentShape(Capsule())
    }
}

extension TidePageWork.Kind {
    static var tideHomeKinds: [Self] { [.comic, .novel, .video] }

    var homeTitle: String {
        switch self {
        case .comic: "漫画"
        case .novel: "小说"
        case .video: "视频"
        }
    }

    var homeSymbol: String {
        switch self {
        case .comic: "book.closed"
        case .novel: "text.book.closed"
        case .video: "film"
        }
    }
}

private extension TideHomeSource {
    var orderKey: String {
        switch self {
        case .plugin(let kind, let key): "\(kind.rawValue):\(key)"
        case .server(let id): "server:\(id)"
        }
    }

    var disambiguation: String {
        switch self {
        case .plugin(let kind, let key): "\(kind.homeTitle) · \(key)"
        case .server(let id): "媒体服务器 · \(id)"
        }
    }
}

private extension TideHomeFilter.Collection {
    var homeTitle: String {
        switch self {
        case .all: "全部来源"
        case .favorites: "收藏"
        case .recent: "最近打开"
        case .following: "追更"
        }
    }
}

extension DragGesture.Value {
    func tideHomeStep(threshold: Double = 48) -> Int? {
        TideHomeState.horizontalStep(width: Double(translation.width), height: Double(translation.height),
                                    predictedWidth: Double(predictedEndTranslation.width), threshold: threshold)
    }
}
