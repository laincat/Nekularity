import NekularityKit
import SwiftUI

extension TideHomeStage {
    func workIndex(_ work: TidePageWork) -> some View {
        let byProgress = position.indexByProgress
        let ordered = snapshot.indexRows(matching: filter, byProgress: byProgress)
        let target = position.scrollAnchor
        let limit = indexWindow(ordered, target: target)
        let visible = Array(ordered.prefix(limit))
        return VStack(spacing: 4) {
            indexToolbar(ordered)
            if !byProgress {
                Text("来源更新时间暂不可用").font(.caption).foregroundStyle(Self.blueInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            TideHomeVerticalScroll(offset: indexOffset(byProgress), target: target,
                                   waitForVisibility: true, onReveal: {}) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, row in
                        VStack(alignment: .leading, spacing: 0) {
                            if !byProgress && (index == 0 || visible[index - 1].initial != row.initial) {
                                Text(row.initial).font(.caption.bold())
                                    .foregroundStyle(Self.blueInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(Self.blueInk.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                                    .accessibilityAddTraits(.isHeader)
                            }
                            workButton(row.work) {
                                HStack(spacing: 8) {
                                    tileRow(row.work, imageWidth: 38)
                                    if let progress = snapshot.progress(row.work) {
                                        Text(progress.formatted(.percent.precision(.fractionLength(0))))
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(Self.blueInk)
                                    }
                                }
                            }
                            Divider()
                        }
                        .id(row.id)
                    }
                    if let showMore { Button("显示更多", action: showMore).frame(minHeight: 44) }
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { browseViewport = $0 }
            .id(byProgress)
            if !typeSize.isAccessibilitySize { caption(work) }
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, 17)
        .padding(.top, 61)
        .padding(.bottom, 73)
        .frame(maxWidth: .infinity)
    }

    private func indexWindow(_ ordered: [TideHomeIndexRow], target: String?) -> Int {
        guard let target, let index = ordered.firstIndex(where: { $0.id == target }) else { return position.visibleLimit }
        return max(position.visibleLimit, (index / 24 + 1) * 24)
    }

    private func indexOffset(_ mode: Bool) -> Binding<Double> {
        Binding(get: { position.indexOffsets[mode] ?? 0 }, set: { position.indexOffsets[mode] = $0 })
    }

    private func indexToolbar(_ ordered: [TideHomeIndexRow]) -> some View {
        let initials = Set(ordered.map(\.initial)).sorted()
        let mode = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 8))
        return mode {
            HStack(spacing: 3) {
                indexSort("按更新", byProgress: false)
                indexSort("按进度", byProgress: true)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(initials, id: \.self) { letter in
                        Button { position.scrollAnchor = TideHomeSnapshot.indexTarget(initial: letter, in: ordered) } label: {
                            Text(letter).font(.callout.bold()).frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(Self.blueInk)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("跳至 \(letter)")
                        .accessibilityIdentifier("tide.home.index.initial.\(letter)")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func indexSort(_ title: String, byProgress: Bool) -> some View {
        let active = position.indexByProgress == byProgress
        return Button { position.indexByProgress = byProgress } label: {
            Text(title).font(.caption.weight(.semibold)).padding(.horizontal, 9).frame(minHeight: 44)
                .foregroundStyle(active ? .white : Self.night)
                .background(active ? Self.blueInk : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(byProgress ? "tide.home.index.progress" : "tide.home.index.updated")
    }

    var serialBoard: some View {
        let current = position.boardColumn
        let board = snapshot.board(matching: filter)
        let unknown = board.unclassified
        let currentWorks = board.lanes[current] ?? []
        let selectedWork = currentWorks.first { $0.id == position.lanes[boardID(current)] } ?? currentWorks.first
        let lanes = TideHomeBoardLane.allCases
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("\(current.title) \(current.rawValue + 1) / \(lanes.count)").font(.subheadline.bold())
                    .accessibilityIdentifier("tide.home.board.position")
                Spacer(minLength: 0)
                stepButton(-1, label: "前一栏", disabled: current == lanes.first) { changeBoard(-1) }
                stepButton(1, label: "后一栏", disabled: current == lanes.last) { changeBoard(1) }
            }
            .padding(.horizontal, 17)
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 34)
                let fraction: CGFloat = typeSize.isAccessibilitySize ? 0.96 : 0.79
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 9) {
                        ForEach(lanes, id: \.self) { lane in
                            boardLane(lane, rows: board.lanes[lane] ?? [],
                                      hasUnknownChapterNotices: board.hasUnknownChapterNotices)
                                .frame(width: width * fraction, height: geometry.size.height)
                                .accessibilityHidden(lane != current)
                                .id(lane)
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.leading, 17, for: .scrollContent)
                .contentMargins(.trailing, 17 + width * (1 - fraction), for: .scrollContent)
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                // Equal lane strides and the trailing inset make the last
                // lane align at the scroll limit. On re-entry, place the
                // saved lane in view before the ID binding receives updates.
                .defaultScrollAnchor(UnitPoint(x: CGFloat(current.rawValue) / CGFloat(lanes.count - 1), y: 0),
                                     for: .initialOffset)
                .scrollPosition(id: boardSelection, anchor: .leading)
            }
            if !unknown.isEmpty {
                Button { unknownBoardPresented = true } label: {
                    Text("查看状态未确认的作品").font(.caption.weight(.semibold)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("tide.home.board.unknown")
            }
            if let selectedWork, !typeSize.isAccessibilitySize { caption(selectedWork).padding(.horizontal, 16) }
        }
        .padding(.top, 58)
        .padding(.bottom, 69)
        .sheet(isPresented: $unknownBoardPresented, onDismiss: {
            unknownBoardFocus = nil
            if let item = unknownBoardOpen { unknownBoardOpen = nil; open(item) }
        }) {
            unknownBoard(unknown)
        }
        .onChange(of: position.scrollAnchor, initial: true) { _, id in
            guard let id, let item = matching.first(where: { $0.id == id }) else { return }
            let membership = snapshot.boardLanes(item)
            if let lane = membership.contains(current) ? current : membership.first {
                position.boardColumn = lane
                position.lanes[boardID(lane)] = id
            } else {
                unknownBoardFocus = id
                unknownBoardPresented = true
                position.scrollAnchor = nil
            }
        }
    }

    private var boardSelection: Binding<TideHomeBoardLane?> {
        Binding(get: { position.boardColumn }, set: { value in
            if let value { position.boardColumn = value }
        })
    }

    private func boardID(_ lane: TideHomeBoardLane) -> String { "board.\(lane.rawValue)" }

    private func changeBoard(_ step: Int) {
        guard let lane = TideHomeBoardLane(rawValue: position.boardColumn.rawValue + step) else { return }
        withAnimation(motion) { position.boardColumn = lane }
    }

    private func boardLane(_ lane: TideHomeBoardLane, rows: [TidePageWork],
                           hasUnknownChapterNotices: Bool) -> some View {
        let target = position.scrollAnchor.flatMap { id in
            position.boardColumn == lane && rows.contains { $0.id == id } ? id : nil
        }
        let index = target.flatMap { id in rows.firstIndex { $0.id == id } } ?? 0
        let limit = max(position.visibleLimit, (index / 24 + 1) * 24)
        let unsupported = lane == .completed || lane == .following && snapshot.catalog.missing.contains(.following)
        let offset = Binding(get: { position.boardOffsets[lane] ?? 0 }, set: { position.boardOffsets[lane] = $0 })
        return VStack(alignment: .leading, spacing: 5) {
            Text(boardHeading(lane, count: rows.count, unsupported: unsupported,
                              hasUnknownChapterNotices: hasUnknownChapterNotices))
                .font(.subheadline.bold()).foregroundStyle(Self.blueInk)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tide.home.board.heading.\(lane.rawValue + 1)")
            if lane == .updated, hasUnknownChapterNotices, !rows.isEmpty {
                Text("部分作品的新更状态未知").font(.caption).foregroundStyle(Self.blueInk)
            }
            TideHomeVerticalScroll(offset: offset, target: target, onReveal: {
                position.visibleLimit = limit
                position.scrollAnchor = nil
            }) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if rows.isEmpty {
                        Text(boardEmptyMessage(lane, unsupported: unsupported,
                                               hasUnknownChapterNotices: hasUnknownChapterNotices))
                            .font(.caption).foregroundStyle(Self.blueInk).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(rows.prefix(limit)) { item in boardCard(item, lane: lane).id(item.id) }
                    if rows.count > limit {
                        Button("显示更多") { position.visibleLimit += 24 }.frame(minHeight: 44)
                    }
                }
            }
            .accessibilityIdentifier("tide.home.board.lane.\(lane.rawValue + 1)")
        }
        .padding(8)
        .background(Color(red: 0.91, green: 0.96, blue: 0.98), in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.white) }
    }

    private func boardHeading(_ lane: TideHomeBoardLane, count: Int, unsupported: Bool,
                              hasUnknownChapterNotices: Bool) -> String {
        if lane == .updated {
            if !hasUnknownChapterNotices { return "新更 \(count)" }
            return count > 0 ? "新更 · 已确认 \(count) 部" : lane.title
        }
        return total == nil || unsupported ? lane.title : "\(lane.title) \(count)"
    }

    private func boardEmptyMessage(_ lane: TideHomeBoardLane, unsupported: Bool,
                                   hasUnknownChapterNotices: Bool) -> String {
        if lane == .updated { return hasUnknownChapterNotices ? "新更状态暂不可用" : "暂无新更" }
        if lane == .completed { return "全作完成状态暂不可用" }
        if unsupported { return "追更状态暂不可用" }
        return total == nil ? "部分资料暂不可用" : "暂无作品"
    }

    private func boardCard(_ work: TidePageWork, lane: TideHomeBoardLane) -> some View {
        let key = boardID(lane)
        let expanded = position.lanes[key] == work.id
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(motion) {
                    position.selected = work.id
                    position.lanes[key] = expanded ? nil : work.id
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        tileRow(work, imageWidth: 34)
                        if !typeSize.isAccessibilitySize, let progress = snapshot.progress(work) {
                            Text(progress.formatted(.percent.precision(.fractionLength(0))))
                                .font(.caption2.bold().monospacedDigit()).foregroundStyle(Self.blueInk)
                        }
                    }
                    if lane == .updated, let notice = chapterNoticeText(work) {
                        Text(notice).font(.caption.weight(.semibold)).foregroundStyle(Self.blueInk)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Self.blueInk.opacity(0.09), in: Capsule())
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityIdentifier("tide.home.board.\(lane == .updated ? "arrival" : "card").\(work.id)")
            if let progress = snapshot.progress(work) {
                ProgressView(value: progress).tint(Self.blueInk).accessibilityLabel("作品进度")
            }
            if expanded {
                let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                    : AnyLayout(HStackLayout(spacing: 4))
                line {
                    Text("排期未知").font(.caption).foregroundStyle(Self.blueInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    resumeButton(work)
                }
            }
        }
        .padding(7)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Self.blueInk.opacity(expanded ? 0.43 : 0)) }
    }

    private func chapterNoticeText(_ work: TidePageWork) -> String? {
        guard case .newChapters(let count)? = snapshot.chapterNotice(for: work) else { return nil }
        let unit = switch work.kind {
        case .comic: "话"
        case .novel: "章"
        case .video: "集"
        }
        if let count, count > 0 { return "新增 \(count) \(unit)" }
        return "有新\(unit)"
    }

    private func unknownBoard(_ rows: [TidePageWork]) -> some View {
        let index = unknownBoardFocus.flatMap { id in rows.firstIndex { $0.id == id } } ?? 0
        let limit = max(position.visibleLimit, (index / 24 + 1) * 24)
        return NavigationStack {
            TideHomeVerticalScroll(offset: .constant(0), target: unknownBoardFocus, onReveal: {
                position.visibleLimit = limit
                unknownBoardFocus = nil
            }) {
                LazyVStack(spacing: 3) {
                    ForEach(rows.prefix(limit)) { item in
                        Button {
                            unknownBoardOpen = item
                            unknownBoardPresented = false
                        } label: { tileRow(item, imageWidth: 38) }
                        .buttonStyle(.plain)
                        .id(item.id)
                        Divider()
                    }
                    if rows.count > limit {
                        Button("显示更多") { position.visibleLimit += 24 }.frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, 16)
            }
            .navigationTitle("状态未确认")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { unknownBoardPresented = false }
                }
            }
        }
    }
}
