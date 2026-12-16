import NekularityKit
import SwiftUI

struct TideCollection: View {
    @Environment(ShelfStore.self) private var shelf
    @Environment(NovelShelfStore.self) private var novels
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.tideWindow) private var window
    @AppStorage private var watchlist: Data

    private var columns: [GridItem] {
        if typeSize.isAccessibilitySize { return [GridItem(.adaptive(minimum: 260), spacing: 20, alignment: .top)] }
        if window.width < 620 { return Array(repeating: GridItem(.flexible(), spacing: 11, alignment: .top), count: 3) }
        return [GridItem(.adaptive(minimum: 142), spacing: 17, alignment: .top)]
    }
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var removed: Removal?

    init(profile: String) {
        _watchlist = AppStorage(wrappedValue: Data(), "videoWatchlist.\(profile)")
    }

    private var videos: [VideoRoute] {
        (try? JSONDecoder().decode([VideoRoute].self, from: watchlist)) ?? []
    }

    private struct Removal {
        let comics: [(String, Int, ShelfComic)]
        let books: [(Int, NovelShelfItem)]
        let films: [(Int, VideoRoute)]
        let count: Int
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
            if let removed {
                HStack {
                    Text("已移除 \(removed.count) 部").font(.callout)
                    Spacer()
                    Button("撤销") { restore(removed) }.frame(minHeight: 44).accessibilityIdentifier("tide.undo")
                    Button { self.removed = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("关闭提示")
                }
            }
            if let error = shelf.lastError ?? novels.lastError { Text(error).foregroundStyle(Design.danger) }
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
        }.padding(.bottom, 12)
    }

    private func removeSelection() {
        var comics: [(String, Int, ShelfComic)] = []
        for folder in shelf.folders {
            for (i, item) in folder.items.enumerated() where selected.contains(TideWork.comic(item).id) {
                comics.append((folder.name, i, item))
            }
        }
        let books = novels.items.enumerated().filter { selected.contains(TideWork.novel($0.element).id) }
        var current = videos
        let films = current.enumerated().filter { selected.contains(TideWork.video($0.element).id) }
        removed = Removal(comics: comics, books: books, films: films, count: selected.count)
        shelf.performBatch { for (folder, _, item) in comics { shelf.remove(item, from: folder) } }
        novels.performBatch { for (_, item) in books { novels.remove(source: item.source, novelID: item.novelID) } }
        if !films.isEmpty {
            current.removeAll { selected.contains(TideWork.video($0).id) }
            if let data = try? JSONEncoder().encode(current) { watchlist = data }
        }
        selecting = false
        selected.removeAll()
    }

    private func restore(_ removal: Removal) {
        shelf.performBatch {
            for (folder, index, item) in removal.comics { shelf.add(item, to: folder, at: index) }
        }
        novels.performBatch {
            for (index, item) in removal.books where !novels.contains(source: item.source, novelID: item.novelID) {
                novels.add(item, at: index)
            }
        }
        if !removal.films.isEmpty {
            var current = videos
            for (index, item) in removal.films where !current.contains(where: { $0.key == item.key && $0.id == item.id }) {
                current.insert(item, at: min(index, current.count))
            }
            if let data = try? JSONEncoder().encode(current) { watchlist = data }
        }
        removed = nil
        selected.removeAll()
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
