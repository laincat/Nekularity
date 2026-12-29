import NekularityKit
import SwiftUI

extension TideHomeStage {
    func spineShelf(_ work: TidePageWork) -> some View {
        GeometryReader { geometry in
            let coverWidth = min(190, geometry.size.width * 0.35, max(62, geometry.size.height * 0.24))
            let rackHeight = min(224, max(105, geometry.size.height * 0.32))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 18) {
                        workButton(work) {
                            artwork(work, ratio: 0.69, radius: 14)
                                .frame(width: coverWidth)
                                .background(alignment: .trailing) {
                                    RoundedRectangle(cornerRadius: 10).fill(.white)
                                        .padding(.vertical, 5).offset(x: 5)
                                }
                                .shadow(color: Self.night.opacity(0.25), radius: 14, y: 12)
                        }
                        .accessibilityIdentifier("tide.home.spine.cover")
                        VStack(alignment: .leading, spacing: 10) {
                            titleBlock(work, headline: .system(.title, design: .serif).weight(.semibold))
                            if let progress = snapshot.progress(work) {
                                ProgressView(value: progress).tint(Self.blueInk).frame(maxWidth: 118)
                                    .accessibilityLabel("作品进度")
                            }
                        }
                    }
                    .frame(maxWidth: 630, alignment: .leading)
                    .padding(.horizontal, 7)
                    Spacer(minLength: 10)
                    shelfRack(height: rackHeight)
                    if let showMore, selectedIndex == works.count - 1 {
                        Button("显示更多", action: showMore).frame(minHeight: 44)
                    }
                }
                .frame(minHeight: max(0, geometry.size.height - 158))
                .frame(maxWidth: 780)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.top, 76)
            .padding(.bottom, 78)
        }
    }

    private func shelfRack(height: CGFloat) -> some View {
        let key = "spine.rack"
        let anchor = Binding<String?>(get: { position.lanes[key] }, set: { next in
            if let next { position.lanes[key] = next }
        })
        return VStack(spacing: 0) {
            woodRail
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(Array(works.enumerated()), id: \.element.id) { index, item in
                        let active = item.id == selected?.id
                        Button { select(item) } label: {
                            spineLabel(item, index: index, height: height, active: active)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                        .accessibilityHint("抽出封面")
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("tide.home.spine.\(item.id)")
                        .id(item.id)
                    }
                }
                .scrollTargetLayout()
                .frame(minHeight: height, alignment: .bottom)
                .padding(.horizontal, 14)
            }
            .scrollPosition(id: anchor, anchor: .center)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("tide.home.spine.rack")
            woodRail
        }
        .background(Color(red: 0.91, green: 0.95, blue: 0.97))
        .clipShape(.rect(cornerRadius: 16))
        .shadow(color: Self.night.opacity(0.14), radius: 17, y: 12)
        .onChange(of: position.scrollAnchor, initial: true) { _, target in
            guard let target else { return }
            position.lanes[key] = target
            position.scrollAnchor = nil
        }
    }

    private var woodRail: some View {
        LinearGradient(colors: [Color(red: 0.73, green: 0.58, blue: 0.37), Color(red: 0.49, green: 0.37, blue: 0.22)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: 10)
            .accessibilityHidden(true)
    }

    private func spineLabel(_ item: TidePageWork, index: Int, height: CGFloat, active: Bool) -> some View {
        let pigments = [0.59, 0.98, 0.54, 0.48, 0.76, 0.66]
        let hue = pigments[index % pigments.count]
        let width: CGFloat = (typeSize.isAccessibilitySize ? 54 : 44) + CGFloat(index % 3) * 4
        let bookHeight = height * (0.68 + CGFloat(index % 4) * 0.065)
        let lettering = item.title.prefix(typeSize.isAccessibilitySize ? 3 : 5).map(String.init).joined(separator: "\n")
        return VStack {
            Rectangle().fill(.white.opacity(0.35)).frame(height: 1)
            Spacer(minLength: 1)
            Text(lettering).font(.system(.subheadline, design: .serif).weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .lineLimit(5).minimumScaleFactor(0.64)
            Spacer(minLength: 1)
            Rectangle().fill(.white.opacity(0.35)).frame(height: 1)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 10)
        .padding(.horizontal, 5)
        .frame(width: width, height: bookHeight)
        .background {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.57, brightness: 0.32),
                                    Color(hue: hue, saturation: 0.71, brightness: 0.49),
                                    Color(hue: hue, saturation: 0.69, brightness: 0.28)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .clipShape(.rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(active ? 0.88 : 0.18), lineWidth: active ? 2 : 1)
        }
        .shadow(color: Self.night.opacity(active ? 0.29 : 0.12), radius: active ? 9 : 6, y: 4)
        .offset(y: active ? -11 : 0)
    }

    func coverRing(_ work: TidePageWork) -> some View {
        GeometryReader { geometry in
            let width = min(230, geometry.size.width * 0.43)
            let height = min(width * 2.2, max(78, geometry.size.height * 0.49))
            VStack(spacing: 7) {
                ZStack {
                    Ellipse().fill(Color.white.opacity(0.50))
                        .overlay { Ellipse().strokeBorder(.white.opacity(0.88)) }
                        .frame(width: min(590, geometry.size.width * 0.8), height: height * 0.34)
                        .offset(y: height * 0.49)
                        .accessibilityHidden(true)
                    ForEach(ringItems, id: \.work.id) { entry in
                        ringCard(entry.work, distance: entry.distance, width: width, height: height)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(liveDrag { turnRing($0) })
                .accessibilityScrollAction { edge in
                    if edge == .leading { turnRing(-1) }
                    if edge == .trailing { turnRing(1) }
                }
                .onKeyPress(.leftArrow) { turnRing(-1); return .handled }
                .onKeyPress(.rightArrow) { turnRing(1); return .handled }
                if !typeSize.isAccessibilitySize { caption(work) }
                HStack(spacing: 7) {
                    pagingControls(label: "封面", wraps: true, move: turnRing)
                    if !typeSize.isAccessibilitySize { resumeButton(work) }
                }
            }
            .padding(.top, 64)
            .padding(.bottom, 71)
        }
        .clipped()
    }

    private var ringItems: [(distance: Int, work: TidePageWork)] {
        var used: Set<String> = []
        var items: [(Int, TidePageWork)] = []
        for offset in [0, 1, -1, 2, -2] {
            guard let index = TideHomeState.wrappedIndex(offset, from: selectedIndex, count: works.count) else { continue }
            let work = works[index]
            if used.insert(work.id).inserted { items.append((offset, work)) }
        }
        return items
    }

    private func ringCard(_ work: TidePageWork, distance: Int, width: CGFloat, height: CGFloat) -> some View {
        let drag = reduceMotion ? 0 : min(0.85, max(-0.85, horizontalDrag / max(1, width)))
        let angle = CGFloat(distance) + drag
        let gap = min(2.6, abs(angle))
        let x = sin(angle * 0.68) * width * 1.18
        return Button {
            if distance == 0 { open(work) } else { select(work) }
        } label: {
            TidePageArtwork(work: work)
                .frame(width: width, height: height)
                .clipShape(.rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.78)) }
                .shadow(color: Self.night.opacity(0.23), radius: 15, y: 13)
        }
        .buttonStyle(.plain)
        .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(angle) * -25), axis: (0, 1, 0))
        .scaleEffect(1 - gap * 0.13)
        .offset(x: x, y: gap * 13)
        .zIndex(3 - Double(gap))
        .accessibilityLabel(work.title)
        .accessibilityValue(detail(work))
        .accessibilityHint(distance == 0 ? "打开作品" : "转到中间")
        .accessibilityAddTraits(distance == 0 ? .isSelected : [])
        .accessibilityIdentifier("tide.home.ring.\(work.id)")
        .modifier(TideHomeWorkActions(work: work, actions: actions))
    }

    private func turnRing(_ step: Int) {
        if let showMore, selectedIndex == works.count - 1, step > 0 {
            showMore()
        } else if let next = TideHomeState.wrappedIndex(step, from: selectedIndex, count: works.count) {
            select(works[next])
        }
    }

    func albumSpread(_ work: TidePageWork) -> some View {
        GeometryReader { geometry in
            let width = min(660, max(1, geometry.size.width - 34))
            let placement = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0))
                : AnyLayout(HStackLayout(spacing: 0))
            ScrollView {
                VStack(spacing: 6) {
                    placement {
                        workButton(work) {
                            artwork(work, ratio: typeSize.isAccessibilitySize ? 1.5 : 0.74, radius: 0)
                                .overlay(alignment: .bottomLeading) {
                                    Text("PLATE \(ordinal(selectedIndex))").font(.caption2.weight(.heavy)).tracking(1)
                                        .padding(8).foregroundStyle(.white).shadow(color: .black, radius: 3)
                                        .accessibilityHidden(true)
                                }
                        }
                        .frame(width: typeSize.isAccessibilitySize ? width : width * 0.49)
                        albumPage(work)
                            .frame(minHeight: min(340, width * (typeSize.isAccessibilitySize ? 0.44 : 0.66)))
                    }
                    .frame(width: width)
                    .clipped()
                    .background(Color(red: 0.97, green: 0.92, blue: 0.81), in: RoundedRectangle(cornerRadius: 9))
                    .clipShape(.rect(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color(red: 0.66, green: 0.56, blue: 0.41)) }
                    .shadow(color: Self.night.opacity(0.24), radius: 12, y: 9)
                    pagingControls(label: "画册", wraps: false, move: move)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .padding(.top, 61)
            .padding(.bottom, 74)
        }
    }

    private func albumPage(_ work: TidePageWork) -> some View {
        let fold = reduceMotion ? 0 : min(1, abs(horizontalDrag) / 96)
        return VStack(alignment: .leading, spacing: 9) {
            titleBlock(work, headline: .system(.title2, design: .serif).weight(.semibold))
            if let progress = snapshot.progress(work) { ProgressView(value: progress).tint(Self.blueInk) }
            resumeButton(work)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.leading, 14)
        .padding(.trailing, 9)
        .padding(.vertical, 45)
        .background {
            LinearGradient(colors: [Color(red: 0.88, green: 0.81, blue: 0.66),
                                    Color(red: 0.99, green: 0.96, blue: 0.87),
                                    Color(red: 0.95, green: 0.90, blue: 0.80)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .overlay {
            Rectangle().fill(Color(red: 0.85, green: 0.75, blue: 0.56))
                .opacity(Double(fold) * 0.72)
                .rotation3DEffect(.degrees(Double(fold) * (horizontalDrag < 0 ? -95 : 95)), axis: (0, 1, 0), anchor: .leading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottomTrailing) {
            Button { move(1) } label: {
                Image(systemName: "arrow.turn.down.left")
                    .font(.caption.bold()).frame(width: 48, height: 46)
                    .background {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Self.blueInk.opacity(0.48),
                                                                       style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                            .padding(3)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("翻到下一册")
            .accessibilityHint("可从页角横拖翻页")
            .accessibilityIdentifier("tide.home.album.corner")
            .simultaneousGesture(liveDrag(threshold: 56) { move($0) })
        }
    }

    func photoWall(_ work: TidePageWork) -> some View {
        let group = selectedIndex / 4
        let pages = (matching.count + 3) / 4
        return VStack(spacing: 7) {
            GeometryReader { geometry in
                let maxHeight = max(120, geometry.size.height)
                let width = max(1, min(730, geometry.size.width - 36))
                let start = group * 4
                ScrollView {
                    VStack(spacing: 10) {
                        if typeSize.isAccessibilitySize {
                            ForEach(start..<min(works.count, start + 4), id: \.self) { offset in
                                wallCard(works[offset], slot: offset - start, width: width, height: 190)
                            }
                        } else {
                            wallRow(start: start, width: width, height: max(60, maxHeight * 0.52 - 9), split: 0.57)
                            wallRow(start: start + 2, width: width, height: max(60, maxHeight * 0.48 - 9), split: 0.40)
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    .offset(x: reduceMotion ? 0 : min(32, max(-32, horizontalDrag * 0.25)))
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(group)
                .simultaneousGesture(liveDrag { pickWallGroup(group + $0) })
            }
            if !typeSize.isAccessibilitySize { caption(work) }
            HStack(spacing: 7) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            ForEach(0..<pages, id: \.self) { index in
                                Button { pickWallGroup(index) } label: {
                                    Text(ordinal(index)).font(.caption.bold())
                                        .frame(minWidth: 44, minHeight: 44)
                                        .foregroundStyle(group == index ? .white : Self.night)
                                        .background(group == index ? Self.blueInk : Color.white, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("第 \(index + 1) 组")
                                .accessibilityAddTraits(group == index ? .isSelected : [])
                                .accessibilityIdentifier("tide.home.wall.group.\(index + 1)")
                                .id(index)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: group, initial: true) { _, next in proxy.scrollTo(next, anchor: .center) }
                }
                if !typeSize.isAccessibilitySize { resumeButton(work) }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 17)
        }
        .padding(.top, 64)
        .padding(.bottom, 69)
    }

    @ViewBuilder
    private func wallRow(start: Int, width: CGFloat, height: CGFloat, split: CGFloat) -> some View {
        if works.indices.contains(start) {
            let hasPair = works.indices.contains(start + 1)
            HStack(spacing: 10) {
                wallCard(works[start], slot: start % 4, width: hasPair ? (width - 10) * split : width, height: height)
                if hasPair {
                    wallCard(works[start + 1], slot: (start + 1) % 4, width: (width - 10) * (1 - split), height: height)
                }
            }
        }
    }

    private func wallCard(_ work: TidePageWork, slot: Int, width: CGFloat, height: CGFloat) -> some View {
        let active = work.id == selected?.id
        return Button {
            if active { open(work) }
            else {
                position.lanes["wall.\(selectedIndex / 4)"] = work.id
                select(work)
            }
        } label: {
            TidePageArtwork(work: work)
                .overlay(alignment: .bottomLeading) {
                    titleBlock(work, light: true)
                        .padding(9)
                        .background(LinearGradient(colors: [.clear, Self.night.opacity(0.90)], startPoint: .top, endPoint: .bottom))
                }
                .frame(width: width, height: height)
                .clipShape(.rect(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.white, lineWidth: active ? 2 : 0.7) }
                .shadow(color: Self.night.opacity(active ? 0.25 : 0.13), radius: active ? 9 : 4, y: 4)
        }
        .buttonStyle(.plain)
        .rotationEffect(.degrees(reduceMotion || active ? 0 : (slot == 1 || slot == 2 ? 1.7 : -1.7)))
        .offset(y: reduceMotion || !active ? 0 : -4)
        .accessibilityLabel(work.title)
        .accessibilityHint(active ? "打开作品" : "选中留影")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("tide.home.wall.\(work.id)")
        .modifier(TideHomeWorkActions(work: work, actions: actions))
    }

    private func pickWallGroup(_ group: Int) {
        guard group >= 0, group * 4 < matching.count else { return }
        let members = matching[(group * 4)..<min(matching.count, group * 4 + 4)]
        guard let first = members.first else { return }
        let work = members.first { $0.id == position.lanes["wall.\(group)"] } ?? first
        withAnimation(motion) {
            position.visibleLimit = max(position.visibleLimit, (group / 6 + 1) * 24)
            position.selected = work.id
        }
    }

    func liveDrag(threshold: Double = 48, ended: @escaping (Int) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 13)
            .updating($horizontalDrag) { value, state, _ in
                let drag = value.translation
                if abs(drag.width) > abs(drag.height) * 1.25 { state = drag.width }
            }
            .onEnded { value in
                if let step = value.tideHomeStep(threshold: threshold) { ended(step) }
            }
    }

    private func pagingControls(label: String, wraps: Bool, move: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 3) {
            stepButton(-1, label: "上一\(label)", disabled: !wraps && selectedIndex == 0) { move(-1) }
                .background(.white, in: Circle())
            Text(total.map { "\(ordinal(selectedIndex)) / \($0)" } ?? ordinal(selectedIndex))
                .font(.caption.monospacedDigit()).foregroundStyle(Self.blueInk)
                .accessibilityLabel(total.map { "第 \(selectedIndex + 1) 项，共 \($0) 项" } ?? "第 \(selectedIndex + 1) 项")
                .accessibilityIdentifier("tide.home.\(layout.number).position")
            stepButton(1, label: "下一\(label)", disabled: !wraps && selectedIndex == works.count - 1 && showMore == nil) { move(1) }
                .background(.white, in: Circle())
        }
    }

    func resumeButton(_ work: TidePageWork) -> some View {
        let canContinue = work.updatedAt > 0
        return Button {
            if canContinue { actions.continueWork(work) } else { open(work) }
        } label: {
            Label(canContinue ? "继续" : "打开", systemImage: canContinue ? "play.fill" : "arrow.up.right")
                .font(.callout.bold()).padding(.horizontal, 11).frame(minHeight: 44)
                .foregroundStyle(.white)
                .background(Self.blueInk, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint(work.title)
    }
}
