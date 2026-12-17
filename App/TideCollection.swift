import NekularityKit
import SwiftUI

struct TideCollection: View {
    @Environment(ShelfStore.self) private var shelf
    @Environment(NovelShelfStore.self) private var novels
    @Environment(\.tideLayout) private var layout
    @State private var contentWidth: CGFloat = 0
    @AppStorage private var watchlist: Data

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: layout.gap, alignment: .top), count: layout.columns(contentWidth: contentWidth))
    }
    @State private var selecting = false
    @State private var selected = Set<String>()
    @Environment(ProfileStore.self) private var profiles
    private let profile: String
    @State private var receipts: [Removal] = []
    @State private var retryIDs = Set<String>()
    @State private var issue: String?

    init(profile: String) {
        self.profile = profile
        _watchlist = AppStorage(wrappedValue: Data(), "videoWatchlist.\(profile)")
    }

    private var videos: [VideoRoute] {
        (try? JSONDecoder().decode([VideoRoute].self, from: watchlist)) ?? []
    }

    private struct Removal {
        var comics: [ShelfStore.RemovedFavorite]
        var books: [NovelShelfItem]
        var films: [VideoRoute]
        let bookOrder: [String]
        let filmOrder: [String]
        var ids: Set<String> {
            Set(comics.map { "comic." + $0.workKey })
                .union(books.map { TideWork.novel($0).id })
                .union(films.map { TideWork.video($0).id })
        }
        var count: Int { ids.count }
    }

    var body: some View {
        let works = TideWork.all(shelf, novels, videos)
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("我的书架").font(.title.bold()).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("tide.shelf.title")
                Spacer()
                if !works.isEmpty {
                    Button(selecting ? "取消" : "选择") { selecting.toggle(); selected.removeAll() }
                        .frame(minHeight: 44).accessibilityIdentifier("tide.select")
                }
            }
            TideStatistics(works: works)
            if !receipts.isEmpty {
                HStack {
                    let folders = Set(receipts.flatMap { $0.comics.map(\.folder) }).count
                    let count = Set(receipts.flatMap { $0.ids }).count
                    Text(folders > 1 ? "已移除 \(count) 部，涉及 \(folders) 个收藏夹" : "已移除 \(count) 部")
                        .font(.callout)
                    Spacer()
                    Button("撤销") { restore() }.frame(minHeight: 44).accessibilityIdentifier("tide.undo")
                    Button { receipts = []; issue = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("关闭提示")
                }
            }
            if let error = issue ?? shelf.lastError ?? novels.lastError { Text(error).foregroundStyle(Design.danger) }
            if !retryIDs.isEmpty {
                Button("重试未移除的作品") { selected = retryIDs; removeSelection() }
                    .accessibilityIdentifier("tide.retryRemoval")
            }
            if selecting {
                let ids = Set(works.map(\.id))
                HStack {
                    Button(selected == ids ? "取消全选" : "全选") { selected = selected == ids ? [] : ids }
                        .frame(minHeight: 44).accessibilityIdentifier("tide.all")
                    Spacer()
                    Button("移除所选 (\(selected.count))", role: .destructive) { removeSelection() }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(selected.isEmpty)
                        .accessibilityIdentifier("tide.remove")
                }
            }
            if works.isEmpty {
                NavigationLink { SearchView() } label: {
                    Label("去找作品", systemImage: "magnifyingglass").frame(maxWidth: .infinity, minHeight: 46)
                }.buttonStyle(.bordered)
            } else {
                LazyVGrid(columns: columns, spacing: 24) {
                    ForEach(works) { work in
                        if selecting {
                            let checked = selected.contains(work.id)
                            Button {
                                if checked { selected.remove(work.id) } else { selected.insert(work.id) }
                            } label: {
                                work.poster.overlay(alignment: .topTrailing) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .font(.title2).foregroundStyle(.white).frame(width: 44, height: 44)
                                        .background(.black.opacity(0.55), in: Circle()).padding(4)
                                }
                            }.accessibilityAddTraits(checked ? .isSelected : [])
                                .accessibilityIdentifier("tide.pick." + work.id)
                        } else {
                            NavigationLink { work.destination } label: { work.poster }
                                .accessibilityIdentifier("tide.work." + work.id)
                        }
                    }
                }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        .padding(.bottom, 12)
    }

    private func removeSelection() {
        let comics = shelf.folders.flatMap(\.items).filter { selected.contains(TideWork.comic($0).id) }
        let books = novels.items.filter { selected.contains(TideWork.novel($0).id) }
        let current = videos
        let films = current.filter { selected.contains(TideWork.video($0).id) }
        var receipt = Removal(comics: [], books: [], films: [], bookOrder: novels.items.map(\.key),
                              filmOrder: current.map { TideWork.video($0).id })
        guard profiles.activeID == profile else { return }
        retryIDs.subtract(selected)
        do { receipt.comics = try shelf.removeFromAllFolders(comics) }
        catch { retryIDs.formUnion(comics.map { TideWork.comic($0).id }) }
        if !books.isEmpty {
            do {
                try novels.replaceSelection(with: novels.items.filter { !selected.contains(TideWork.novel($0).id) })
                receipt.books = books
            } catch { retryIDs.formUnion(books.map { TideWork.novel($0).id }) }
        }
        if !films.isEmpty {
            do {
                let data = try JSONEncoder().encode(current.filter { !selected.contains(TideWork.video($0).id) })
                try profiles.commitWatchlist(data, profile: profile)
                receipt.films = films
            } catch { retryIDs.formUnion(films.map { TideWork.video($0).id }) }
        }
        issue = retryIDs.isEmpty ? nil : "本次已移除 \(receipt.count) 部，仍有 \(retryIDs.count) 部未保存。"
        if receipt.count > 0 { receipts.append(receipt) }
        selecting = false
        selected.removeAll()
    }

    private func restore() {
        guard profiles.activeID == profile else { return }
        let requested = Set(receipts.flatMap { $0.ids })
        let present = Set(TideWork.all(shelf, novels, videos).map(\.id))
        var pending: [Removal] = []
        var current = videos
        var errors = Set<String>()
        var order = ShelfUndo.RetryOrder()
        for var item in receipts.reversed() {
            if let error = order.attempt(.comics, { try shelf.restoreFavorites(item.comics); item.comics = [] }) {
                errors.insert(error.localizedDescription)
            }
            if !item.books.isEmpty {
                if order.attempt(.novels, {
                    try novels.replaceSelection(with: ShelfUndo.restore(original: item.bookOrder, removed: item.books,
                        current: novels.items, additionsAtFront: true, key: { $0.key }))
                    item.books = []
                }) != nil { errors.insert("小说书架未能保存") }
            }
            if !item.films.isEmpty {
                if order.attempt(.videos, {
                    let restored = ShelfUndo.restore(original: item.filmOrder, removed: item.films,
                        current: current, additionsAtFront: true, key: { TideWork.video($0).id })
                    try profiles.commitWatchlist(JSONEncoder().encode(restored), profile: profile)
                    current = restored
                    item.films = []
                }) != nil { errors.insert("待看列表未能保存") }
            }
            if item.count > 0 { pending.append(item) }
        }
        receipts = Array(pending.reversed())
        let remaining = Set(receipts.flatMap { $0.ids })
        let done = requested.subtracting(remaining)
        let existing = done.intersection(present).count
        let added = done.subtracting(present).count
        if remaining.isEmpty && existing == 0 { issue = nil }
        else {
            issue = "实际新增 \(added) 部，已存在 \(existing) 部，未保存 \(remaining.count) 部。" + errors.sorted().joined(separator: "、")
        }
        selected.removeAll()
        retryIDs.removeAll()
    }
}

private struct TideStatistics: View {
    let works: [TideWork]
    @Environment(ShelfStore.self) private var shelf
    @Environment(NovelShelfStore.self) private var novels
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("tide.progressBars") private var bars = false

    private var progress: (reading: Int, watching: Int) {
        var reading: [Double] = [], watching: [Double] = []
        for work in works {
            switch work {
            case .comic(let item):
                let saved = shelf.entry(source: item.source, id: item.id)
                reading.append(saved?.isVideo == false ? saved?.workFraction ?? 0 : 0)
            case .novel(let item):
                let saved = novels.readingProgress(source: item.source, novelID: item.novelID)
                reading.append(ShelfProgress.fraction(index: saved?.chapterIndex ?? 0, count: item.totalChapters, within: saved?.progress ?? 0))
            case .video(let item):
                let saved = shelf.entry(source: item.key, id: item.id)
                watching.append(saved?.isVideo == true ? saved?.workFraction ?? 0 : 0)
            }
        }
        return (ShelfProgress.average(reading), ShelfProgress.average(watching))
    }

    var body: some View {
        let values = progress
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 18))
        Button { bars.toggle() } label: {
            layout {
                if bars {
                    VStack(spacing: 18) {
                        ProgressView(value: Double(values.reading), total: 100).tint(Tide.coral)
                        ProgressView(value: Double(values.watching), total: 100).tint(Tide.teal)
                    }.frame(width: 78, height: 78)
                } else {
                    ZStack {
                        ring(values.reading, Tide.coral)
                        ring(values.watching, Tide.teal).padding(12)
                    }.frame(width: 78, height: 78)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("书架平均进度").font(.subheadline.bold())
                    metric("阅读", values.reading, Tide.coral)
                    metric("观看", values.watching, Tide.teal)
                }
                Spacer(minLength: 0)
                Text(bars ? "切换圆环" : "切换横条").font(.caption.bold()).foregroundStyle(.tint)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain).accessibilityIdentifier("tide.stats")
        .accessibilityLabel(bars ? "切换圆环" : "切换横条")
        .accessibilityValue("阅读 \(values.reading)%，观看 \(values.watching)%")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.19), value: bars)
    }

    private func metric(_ label: String, _ percent: Int, _ color: Color) -> some View {
        HStack { Circle().fill(color).frame(width: 8, height: 8); Text("\(label)  \(percent)%").monospacedDigit() }.font(.caption)
    }

    private func ring(_ percent: Int, _ color: Color) -> some View {
        Circle().stroke(color.opacity(0.16), lineWidth: 6).overlay {
            Circle().trim(from: 0, to: CGFloat(percent) / 100).stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
