import NekularityKit
import SwiftUI

extension TideHomeStage {
    func coverDeck(_ work: TidePageWork) -> some View {
        GeometryReader { geometry in
            let width = min(320, geometry.size.width * 0.60, max(80, (geometry.size.height - 175) * 0.64))
            let height = width * 1.50
            VStack(spacing: 14) {
                ZStack(alignment: .top) {
                    ForEach(deckCards, id: \.work.id) { card in
                        let item = card.work
                        let distance = card.offset
                        let magnitude = CGFloat(abs(distance))
                        Button {
                            if distance == 0 { open(item) } else { selectDeckCard(at: card.index) }
                        } label: {
                            TidePageArtwork(work: item)
                                .frame(width: width, height: height)
                                .clipShape(.rect(cornerRadius: 24))
                                .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.48)) }
                                .shadow(color: Self.night.opacity(0.25), radius: distance == 0 ? 22 : 10, y: 13)
                                .contentShape(RoundedRectangle(cornerRadius: 24))
                        }
                        .buttonStyle(.plain)
                        .scaleEffect(1 - magnitude * 0.09)
                        .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(distance) * -10), axis: (0, 1, 0))
                        .rotationEffect(.degrees(reduceMotion ? 0 : Double(distance) * 4))
                        .offset(x: CGFloat(distance) * width * 0.26, y: magnitude * 17)
                        .zIndex(3 - Double(magnitude))
                        .accessibilityLabel(item.title)
                        .accessibilityValue(distance == 0 ? "居中" : "邻片")
                        .accessibilityHint(distance == 0 ? "打开作品" : "移到中间")
                        .accessibilityAddTraits(distance == 0 ? .isSelected : [])
                        .accessibilityIdentifier("tide.home.deck.\(item.id)")
                        .modifier(TideHomeWorkActions(work: item, actions: actions))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 12).onEnded { drag in
                    if let step = drag.tideHomeStep() { cycle(step) }
                })
                .accessibilityScrollAction { edge in
                    if edge == .leading { cycle(-1) }
                    if edge == .trailing { cycle(1) }
                }
                .onKeyPress(.leftArrow) { cycle(-1); return .handled }
                .onKeyPress(.rightArrow) { cycle(1); return .handled }
                caption(work, prominent: !typeSize.isAccessibilitySize)
                if selectedIndex == works.count - 1, let showMore {
                    Button("显示更多", action: showMore).frame(minHeight: 44)
                }
            }
            .padding(.top, 70)
            .padding(.bottom, 71)
        }
        .clipped()
    }

    private var deckCards: [(offset: Int, index: Int, work: TidePageWork)] {
        let center = matching.firstIndex { $0.id == position.selected } ?? 0
        return TideHomeState.deckOffsets(center: center, count: matching.count).compactMap { offset in
            guard let index = TideHomeState.wrappedIndex(offset, from: center, count: matching.count) else { return nil }
            return (offset, index, matching[index])
        }
    }

    func browse(_ work: TidePageWork) -> some View {
        VStack(spacing: 8) {
            TideHomeVerticalScroll(offset: $position.verticalOffset, target: browseTarget,
                                   waitForVisibility: needsCardConfirmation, onReveal: revealBrowseTarget) {
                VStack(alignment: .leading, spacing: 10) {
                    switch layout {
                    case .waterfall: waterfall
                    case .comic: comicPanels
                    case .timeline: timeline
                    case .magazine: magazine
                    case .film: filmReels
                    case .calendar: calendarGrid
                    default: EmptyView()
                    }
                    if let showMore {
                        Button("显示更多", action: showMore)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .frame(maxWidth: 860)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { browseViewport = $0 }
            if layout != .waterfall && !typeSize.isAccessibilitySize {
                caption(work).padding(.horizontal, 18)
            }
        }
        .padding(.top, 65)
        .padding(.bottom, layout == .waterfall ? 0 : 72)
        .contentMargins(.bottom, layout == .waterfall ? 70 : 0, for: .scrollContent)
    }

    private var browseTarget: String? {
        guard let id = position.scrollAnchor else { return nil }
        guard let index = works.firstIndex(where: { $0.id == id }) else { return nil }
        if layout == .film { return filmID(index / 4) }
        if layout == .magazine && index >= 5 { return magazineRowID((index - 5) / briefColumns) }
        return id
    }

    private var needsCardConfirmation: Bool { layout == .magazine || layout == .film || layout == .index }
    private var briefColumns: Int { typeSize.isAccessibilitySize ? 1 : 2 }
    private func magazineRowID(_ row: Int) -> String { "magazine.briefs.\(row)" }

    private func revealBrowseTarget() { position.scrollAnchor = nil }

    private func confirmCardVisible(_ work: TidePageWork) {
        guard position.scrollAnchor == work.id else { return }
        var next = position
        if layout == .film, let index = works.firstIndex(where: { $0.id == work.id }) {
            next.lanes[filmID(index / 4)] = work.id
        } else if layout == .index {
            let rows = snapshot.indexRows(matching: filter, byProgress: position.indexByProgress)
            if let index = rows.firstIndex(where: { $0.id == work.id }) {
                next.visibleLimit = max(next.visibleLimit, (index / 24 + 1) * 24)
            }
        }
        next.scrollAnchor = nil
        position = next
    }

    private var waterfall: some View {
        MasonryLayout(spacing: 14, columns: typeSize.isAccessibilitySize ? 1 : 2) {
            ForEach(works) { item in
                let ratio: CGFloat = switch item.kind {
                case .comic: 0.70
                case .novel: 0.77
                case .video: 0.98
                }
                workButton(item) {
                    VStack(alignment: .leading, spacing: 8) {
                        artwork(item, ratio: ratio, radius: 18)
                            .shadow(color: Self.night.opacity(0.13), radius: 10, y: 6)
                        titleBlock(item).padding(.horizontal, 3)
                    }
                }
                .id(item.id)
            }
        }
    }

    private var comicPanels: some View {
        VStack(spacing: 7) {
            ForEach(0..<((works.count + 5) / 6), id: \.self) { group in
                let first = group * 6
                panel(first, shape: .wide)
                panelPair(first + 1, split: 0.59)
                panelPair(first + 3, split: 0.34)
                panel(first + 5, shape: .wide)
            }
        }
    }

    @ViewBuilder
    private func panelPair(_ index: Int, split: CGFloat) -> some View {
        if works.indices.contains(index + 1) && !typeSize.isAccessibilitySize {
            Color.clear.frame(height: 125)
                .overlay {
                    GeometryReader { geo in
                        HStack(spacing: 5) {
                            panel(index, shape: .left).frame(width: max(1, (geo.size.width - 5) * split))
                            panel(index + 1, shape: .right)
                        }
                    }
                }
        } else {
            panel(index, shape: .wide)
            panel(index + 1, shape: .wide)
        }
    }

    @ViewBuilder
    private func panel(_ index: Int, shape: TidePanelShape.Kind) -> some View {
        if works.indices.contains(index) {
            let item = works[index]
            workButton(item) {
                ZStack(alignment: .bottomLeading) {
                    TidePageArtwork(work: item)
                    LinearGradient(colors: [.clear, Self.night.opacity(0.90)], startPoint: .center, endPoint: .bottom)
                    titleBlock(item, light: true).padding(.horizontal, 12).padding(.bottom, 11)
                }
                .frame(height: typeSize.isAccessibilitySize ? 218 : 125)
                .overlay(alignment: .topLeading) {
                    Text(ordinal(index)).font(.caption.bold().italic())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.white)
                        .padding(9)
                        .accessibilityHidden(true)
                }
                .clipShape(TidePanelShape(kind: shape))
            }
            .id(item.id)
        }
    }

    private var timeline: some View {
        LazyVStack(spacing: 0) {
            Text("更新时间未知")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Self.blueInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(works) { item in
                workButton(item) {
                    HStack(spacing: 10) {
                        Rectangle().fill(Self.blueInk.opacity(0.34)).frame(width: 1)
                            .overlay { Circle().strokeBorder(Self.blueInk, lineWidth: 1.4).frame(width: 6, height: 6) }
                            .frame(width: 50)
                            .accessibilityHidden(true)
                        tileRow(item, imageWidth: 50)
                    }
                }
                .id(item.id)
                Divider()
            }
        }
    }

    private var magazine: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let lead = works.first {
                workButton(lead) {
                    artwork(lead, ratio: 1.76, radius: 14)
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ordinal(0)).font(.caption.bold().italic())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Self.night, in: RoundedRectangle(cornerRadius: 4))
                                    .accessibilityHidden(true)
                                titleBlock(lead, light: true, headline: .system(.title2, design: .serif).weight(.semibold))
                            }
                            .padding(12)
                            .background {
                                LinearGradient(colors: [.clear, Self.night.opacity(0.88)], startPoint: .top, endPoint: .bottom)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .clipShape(.rect(cornerRadius: 14))
                }
                .id(lead.id)
            }
            if works.indices.contains(1) {
                let side = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                side {
                    let feature = works[1]
                    workButton(feature) {
                        VStack(alignment: .leading, spacing: 7) {
                            artwork(feature, ratio: typeSize.isAccessibilitySize ? 1.4 : 0.78, radius: 10)
                            Text(ordinal(1)).font(.caption.bold().italic()).foregroundStyle(Self.blueInk).accessibilityHidden(true)
                            titleBlock(feature)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .id(feature.id)
                    if works.count > 2 {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(2..<min(5, works.count), id: \.self) { index in brief(index) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if works.count > 5 {
                let rowCount = (works.count - 5 + briefColumns - 1) / briefColumns
                LazyVStack(spacing: 7) {
                    ForEach(0..<rowCount, id: \.self) { row in
                        let start = 5 + row * briefColumns
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(start..<min(start + briefColumns, works.count), id: \.self) { index in
                                brief(index).frame(maxWidth: .infinity)
                            }
                            if briefColumns == 2, start + 1 == works.count {
                                Spacer(minLength: 0).frame(maxWidth: .infinity)
                            }
                        }
                        .id(magazineRowID(row))
                    }
                }
            }
        }
    }

    private func brief(_ index: Int) -> some View {
        let item = works[index]
        return VStack(spacing: 3) {
            workButton(item) { tileRow(item, imageWidth: 40, number: ordinal(index)) }
                .id(item.id)
            Divider()
        }
    }

    private var filmReels: some View {
        LazyVStack(spacing: 10) {
            ForEach(0..<((works.count + 3) / 4), id: \.self) { reel in
                filmReel(reel).id(filmID(reel))
            }
        }
    }

    private func filmID(_ index: Int) -> String { "reel.\(index)" }

    private func filmReel(_ reel: Int) -> some View {
        let start = reel * 4
        let items = Array(works[start..<min(works.count, start + 4)])
        let lane = filmID(reel)
        let target = position.scrollAnchor.flatMap { id in items.contains { $0.id == id } ? id : nil }
        let anchor = Binding<String?>(get: { position.lanes[lane] ?? items.first?.id }, set: { next in
            if target == nil, let next, position.lanes[lane] != next { position.lanes[lane] = next }
        })
        let index = items.firstIndex { $0.id == anchor.wrappedValue } ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                Text("卷 \(ordinal(reel))").font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                stepButton(-1, label: "胶卷向前", disabled: index == 0) {
                    withAnimation(motion) { anchor.wrappedValue = items[index - 1].id }
                }
                stepButton(1, label: "胶卷向后", disabled: index + 1 >= items.count) {
                    withAnimation(motion) { anchor.wrappedValue = items[index + 1].id }
                }
            }
            VStack(spacing: 5) {
                TideFilmHoles()
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 7) {
                            ForEach(items) { item in
                                workButton(item) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        artwork(item, ratio: 1.45, radius: 0)
                                        titleBlock(item, light: true).padding(5)
                                    }
                                    .background(.white.opacity(0.05))
                                }
                                .containerRelativeFrame(.horizontal) { width, _ in width * (typeSize.isAccessibilitySize ? 0.76 : 0.45) }
                                .id(item.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 7, for: .scrollContent)
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: anchor, anchor: .center)
                    .accessibilityIdentifier("tide.home.\(lane)")
                    .task(id: target) {
                        guard let target else { return }
                        // The horizontal reel can mount a frame after its vertical
                        // parent reaches it. Reapply the explicit card target.
                        for _ in 0..<4 {
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            proxy.scrollTo(target, anchor: .center)
                            try? await Task.sleep(for: .milliseconds(100))
                        }
                    }
                }
                TideFilmHoles()
            }
            .padding(.vertical, 4)
            .background(Self.night, in: RoundedRectangle(cornerRadius: 7))
            .clipShape(.rect(cornerRadius: 7))
        }
    }

    @ViewBuilder private var calendarGrid: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                calendarDateRail
                calendarCards(columns: 1)
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                calendarDateRail.frame(width: 48, alignment: .topLeading)
                calendarCards(columns: 2).layoutPriority(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var calendarDateRail: some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: "calendar").font(.title2)
            Text("日期未知").font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Self.blueInk)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func calendarCards(columns: Int) -> some View {
        let tracks = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8, alignment: .topLeading), count: columns)
        return LazyVGrid(columns: tracks, spacing: 8) {
            ForEach(works) { item in
                workButton(item) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("时间未知").font(.caption2.weight(.semibold)).foregroundStyle(Self.blueInk)
                        artwork(item, ratio: 1.55, radius: 5)
                        Text(item.title).font(.subheadline.bold()).foregroundStyle(Self.night)
                        Text(detail(item)).font(.caption).foregroundStyle(Self.blueInk)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.84), in: RoundedRectangle(cornerRadius: 10))
                }
                .id(item.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static let blueInk = Color(red: 0.09, green: 0.33, blue: 0.51)

    func ordinal(_ offset: Int) -> String { (offset < 9 ? "0" : "") + String(offset + 1) }

    func artwork(_ work: TidePageWork, ratio: CGFloat, radius: CGFloat) -> some View {
        Rectangle().fill(.clear).aspectRatio(ratio, contentMode: .fit)
            .overlay { TidePageArtwork(work: work) }
            .clipShape(.rect(cornerRadius: radius))
    }

    func workButton<Label: View>(_ work: TidePageWork, @ViewBuilder label: () -> Label) -> some View {
        let confirm = needsCardConfirmation && position.scrollAnchor == work.id
        let viewport = layout == .index ? browseViewport : browseViewport.insetBy(dx: 16, dy: 0)
        return Button { open(work) } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .onGeometryChange(for: Bool.self) { geometry in
                guard confirm, !viewport.isNull else { return false }
                let card = geometry.frame(in: .global)
                let visible = viewport.intersection(card)
                return !visible.isNull && visible.height >= min(card.height * 0.70, 80)
                    && visible.width >= min(card.width * 0.78, viewport.width * 0.78)
            } action: { visible in
                if visible { confirmCardVisible(work) }
            }
            .accessibilityLabel(work.title)
            .accessibilityValue(detail(work))
            .accessibilityHint("打开作品")
            .accessibilityIdentifier("tide.home.work.\(work.id)")
            .modifier(TideHomeWorkActions(work: work, actions: actions))
    }

    func titleBlock(_ work: TidePageWork, light: Bool = false, headline: Font = .subheadline.bold()) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(work.title).font(headline)
            Text(detail(work)).font(.caption)
                .foregroundStyle(light ? Color.white.opacity(0.84) : Self.blueInk)
        }
        .foregroundStyle(light ? Color.white : Self.night)
        .multilineTextAlignment(.leading)
        .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func tileRow(_ work: TidePageWork, imageWidth: CGFloat, number: String? = nil) -> some View {
        HStack(spacing: 9) {
            artwork(work, ratio: 0.84, radius: 7).frame(width: imageWidth)
            VStack(alignment: .leading, spacing: 2) {
                if let number { Text(number).font(.caption.bold().italic()).foregroundStyle(Self.blueInk).accessibilityHidden(true) }
                titleBlock(work)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 61, alignment: .leading)
    }

    func stepButton(_ direction: Int, label: String, disabled: Bool = false,
                    action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.callout.weight(.semibold)).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(label)
    }
}

/// A pixel offset survives a layout/filter switch; a selection from search is
/// an explicit one-shot target. Saving the offset does not change the selection.
struct TideHomeVerticalScroll<Content: View>: View {
    @Binding var offset: Double
    let target: String?
    var waitForVisibility = false
    let onReveal: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var restored = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content() }
                .scrollPosition($scroll)
                .onChange(of: target, initial: true) { _, value in
                    if let value, !waitForVisibility {
                        proxy.scrollTo(value, anchor: .center)
                        onReveal()
                    } else if value == nil && !restored && offset > 0 {
                        scroll.scrollTo(y: CGFloat(offset))
                    }
                    restored = true
                }
                .task(id: waitForVisibility ? target : nil) {
                    guard waitForVisibility, let target else { return }
                    // The loaded window can grow in the same update as the
                    // target. Keep the request until the actual card confirms
                    // visibility, including both axes of a film reel.
                    for _ in 0..<3 {
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(target, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(80))
                    }
                }
                .onScrollGeometryChange(for: Double.self) {
                    Double(max(0, $0.contentOffset.y + $0.contentInsets.top).rounded())
                } action: { _, next in
                    if restored, next != offset { offset = next }
                }
                .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct TidePanelShape: Shape {
    enum Kind { case wide, left, right }
    let kind: Kind

    func path(in rect: CGRect) -> Path {
        let cut: CGFloat = 9
        let corners: [CGPoint] = switch kind {
        case .wide: [.zero, CGPoint(x: rect.maxX, y: 0), CGPoint(x: rect.maxX, y: rect.maxY - cut), CGPoint(x: 0, y: rect.maxY)]
        case .left: [.zero, CGPoint(x: rect.maxX, y: 0), CGPoint(x: rect.maxX - cut, y: rect.maxY), CGPoint(x: 0, y: rect.maxY)]
        case .right: [CGPoint(x: cut, y: 0), CGPoint(x: rect.maxX, y: 0), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: 0, y: rect.maxY)]
        }
        var path = Path()
        path.addLines(corners)
        path.closeSubpath()
        return path
    }
}

private struct TideFilmHoles: View {
    var body: some View {
        Canvas { context, size in
            for x in stride(from: CGFloat(5), to: size.width, by: 12) {
                context.fill(Path(CGRect(x: x, y: 0, width: 5, height: 4)), with: .color(.white.opacity(0.86)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
