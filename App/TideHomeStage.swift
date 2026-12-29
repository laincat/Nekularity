import NekularityKit
import SwiftUI

struct TideHomeStage: View {
    let layout: TideHomeLayout
    let snapshot: TideHomeSnapshot
    let filter: TideHomeFilter
    let works: [TidePageWork]
    let matching: [TidePageWork]
    let total: Int?
    let actions: TidePageActions
    @Binding var position: TideHomePosition
    let showMore: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) var typeSize
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.18)))
    var horizontalDrag: CGFloat = 0
    @State var browseViewport = CGRect.null
    @State var unknownBoardPresented = false
    @State var unknownBoardFocus: String?
    @State var unknownBoardOpen: TidePageWork?

    static let night = Color(red: 0.033, green: 0.071, blue: 0.113)

    init(layout: TideHomeLayout, snapshot: TideHomeSnapshot, filter: TideHomeFilter,
         works: [TidePageWork], matching: [TidePageWork], total: Int?, actions: TidePageActions,
         position: Binding<TideHomePosition>, showMore: (() -> Void)?) {
        self.layout = layout
        self.snapshot = snapshot
        self.filter = filter
        self.works = works
        self.matching = matching
        self.total = total
        self.actions = actions
        self._position = position
        self.showMore = showMore
    }

    var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.24) }
    var selectedIndex: Int { works.firstIndex { $0.id == position.selected } ?? 0 }
    var selected: TidePageWork? { works.indices.contains(selectedIndex) ? works[selectedIndex] : nil }

    var body: some View {
        if layout == .board {
            serialBoard
        } else if let selected {
            switch layout {
            case .poster: poster(selected)
            case .deck: coverDeck(selected)
            case .waterfall, .comic, .timeline, .magazine, .film, .calendar: browse(selected)
            case .spine: spineShelf(selected)
            case .ring: coverRing(selected)
            case .album: albumSpread(selected)
            case .wall: photoWall(selected)
            case .index: workIndex(selected)
            case .board: EmptyView()
            }
        }
    }

    private func poster(_ work: TidePageWork) -> some View {
        GeometryReader { geometry in
            Button { actions.openWork(work) } label: {
                ZStack(alignment: .bottom) {
                    TidePageArtwork(work: work)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .id(work.id)
                        .transition(.opacity)
                    LinearGradient(stops: [.init(color: .clear, location: 0.27),
                                           .init(color: Self.night.opacity(0.15), location: 0.50),
                                           .init(color: Self.night, location: 0.78)],
                                   startPoint: .top, endPoint: .bottom)
                        .accessibilityHidden(true)
                    caption(work, dark: true, prominent: !typeSize.isAccessibilitySize)
                        .padding(.horizontal, 22)
                        .padding(.bottom, min(84, max(62, geometry.size.height * 0.12)))
                        .padding(.top, 58)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(work.title)
            .accessibilityHint("打开作品")
            .accessibilityIdentifier("tide.home.poster")
            .accessibilityValue(posterAccessibilityValue(work))
            .modifier(TideHomeWorkActions(work: work, actions: actions))
            .highPriorityGesture(DragGesture(minimumDistance: 12).onEnded { drag in
                if let step = drag.tideHomeStep() { cycle(step) }
            })
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: cycle(1)
                case .decrement: cycle(-1)
                @unknown default: break
                }
            }
            .onKeyPress(.leftArrow) { cycle(-1); return .handled }
            .onKeyPress(.rightArrow) { cycle(1); return .handled }
            .overlay(alignment: .bottom) {
                if let showMore, selectedIndex == works.count - 1 {
                    Button("显示更多", action: showMore)
                        .buttonStyle(.bordered)
                        .tint(.white)
                        .frame(minHeight: 44)
                        .padding(.bottom, 8)
                        .accessibilityIdentifier("tide.home.poster.more")
                }
            }
        }
        .foregroundStyle(.white)
        .background(Self.night)
    }

    private func posterAccessibilityValue(_ work: TidePageWork) -> String {
        guard let index = matching.firstIndex(where: { $0.id == work.id }) else { return detail(work) }
        let place = total.map { "第 \(index + 1) 项，共 \($0) 项" } ?? "第 \(index + 1) 项"
        return "\(detail(work))，\(place)"
    }

    func detail(_ work: TidePageWork) -> String {
        work.progressLabel ?? work.chapter ?? work.subtitle ?? "\(work.kindTitle) · \(snapshot.sourceName(work))"
    }

    func caption(_ work: TidePageWork, dark: Bool = false, prominent: Bool = false) -> some View {
        VStack(spacing: prominent ? 8 : 4) {
            Text(work.title)
                .font(.system(prominent ? .largeTitle : .title2, design: .serif).weight(.semibold))
                .lineLimit(2)
            Text(detail(work))
                .font(prominent ? .subheadline : .caption)
                .foregroundStyle(dark ? Color.white.opacity(0.82) : Color(red: 0.22, green: 0.32, blue: 0.40))
                .lineLimit(2)
            if let progress = snapshot.progress(work) {
                ProgressView(value: progress)
                    .tint(dark ? .white : Color(red: 0.05, green: 0.38, blue: 0.58))
                    .frame(maxWidth: 112)
                    .accessibilityLabel("作品进度")
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    func open(_ work: TidePageWork) {
        position.selected = work.id
        actions.openWork(work)
    }

    func select(_ work: TidePageWork) {
        withAnimation(motion) { position.selected = work.id }
    }

    func cycle(_ step: Int) {
        withAnimation(motion) { position.cycle(step, in: matching) }
    }

    func selectDeckCard(at index: Int) {
        withAnimation(motion) { position.select(at: index, in: matching) }
    }

    func move(_ step: Int) {
        let next = selectedIndex + step
        if works.indices.contains(next) { select(works[next]) }
        else if next >= works.count, step > 0 { showMore?() }
    }
}

struct TideHomeWorkActions: ViewModifier {
    let work: TidePageWork
    let actions: TidePageActions

    func body(content: Content) -> some View {
        content
            .contextMenu { workActions }
            .accessibilityActions { workActions }
    }

    @ViewBuilder private var workActions: some View {
        if work.updatedAt > 0 {
            Button(work.kind == .video ? "从播放记录继续" : "从阅读记录继续", systemImage: "play.fill") {
                actions.continueWork(work)
            }
            .accessibilityIdentifier("tide.continue.\(work.id)")
        }
        if !work.isMediaServer {
            Button(work.isFavorite ? "取消收藏" : "收藏", systemImage: work.isFavorite ? "heart.slash" : "heart") {
                actions.toggleFavorite(work)
            }
            .accessibilityIdentifier("tide.favorite.\(work.id)")
        }
    }
}
