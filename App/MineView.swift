import NekularityKit
import SwiftUI

/// The active profile's reading and viewing activity, arranged by day.
struct MineView: View {
    @Environment(ShelfStore.self) private var shelf
    @Environment(\.tideTabVisibility) private var tabVisibility
    @Environment(DownloadStore.self) private var downloads
    @Environment(ProfileStore.self) private var profiles

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var selected = Date()

    private var calendar: Calendar { Calendar.current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    profileBar
                    let layout = widthClass == .regular && !typeSize.isAccessibilitySize
                        ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                        : AnyLayout(VStackLayout(spacing: 20))
                    layout {
                        activity
                        collections
                    }
                }
                .padding(16)
            }
            .navigationTitle("足迹")
            .toolbar(tabVisibility, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink("全部记录") {
                        TideResume(reading: true, watching: true, openHistory: {}, timeline: true)
                            .navigationTitle("全部记录")
                    }.accessibilityIdentifier("mine.timeline")
                }
            }
            .themedPage()
            .navigationDestination(for: ComicRoute.self) { ComicDetailView(route: $0) }
        }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("最近读看").font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
            weekStrip
            dayCard
            NavigationLink { CalendarView() } label: {
                CollectionRow(title: "阅读日历", detail: "\(shelf.history.count) 条记录", symbol: "calendar")
                    .glassCard()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mine.calendar")
            heatmap
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var collections: some View {
        VStack(alignment: .leading, spacing: 14) {
            resumeSection("继续阅读") { RexContinueReading() }
            resumeSection("继续观看") { RexContinueWatching() }
            shelfLinks
            watchlist
        }
    }

    private func resumeSection<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
            rows()
        }
        .glassCard()
    }

    /// Keep the library visible while choosing how its content is displayed.
    private var profileBar: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 38, height: 38)
                    .overlay(Image(systemName: "person.crop.circle").foregroundStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(profiles.active.name).font(.subheadline.weight(.semibold))
                    Text("切换界面只改变显示方式，不影响数据、更新和推送。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NavigationLink("切换界面") {
                TideInterfaceStudioView()
                    .toolbar(tabVisibility == .hidden ? .hidden : .visible, for: .tabBar)
            }
            .buttonStyle(Pill())
            .fixedSize(horizontal: true, vertical: true)
            .accessibilityIdentifier("mine.switchInterface")
        }
        .glassCard()
    }

    /// One week, ending today: the strip Rex puts above the day's card.
    private var weekStrip: some View {
        let activeDays = Set(shelf.history.map { calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.time))) })
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                 count: typeSize.isAccessibilitySize ? 3 : 7), spacing: 4) {
            ForEach(week, id: \.self) { day in
                let isSelected = calendar.isDate(day, inSameDayAs: selected)
                let isToday = calendar.isDateInToday(day)
                Button { selected = day } label: {
                    VStack(spacing: 4) {
                        Text(weekday(day)).font(.caption2).foregroundStyle(isToday ? .red : .secondary)
                        Text("\(calendar.component(.day, from: day))").font(.body.weight(isSelected ? .bold : .regular))
                        Circle().fill(.tint).frame(width: 5, height: 5)
                            .opacity(activeDays.contains(day) ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear),
                                in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(day, format: .dateTime.month().day().weekday(.wide)))
                .accessibilityValue(activeDays.contains(day) ? "有记录" : "无记录")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var dayCard: some View {
        let entries = shelf.history.filter { calendar.isDate(Date(timeIntervalSince1970: TimeInterval($0.time)),
                                                             inSameDayAs: selected) }
        let ordered = entries.sorted { $0.time > $1.time }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(calendar.isDateInToday(selected) ? "今天" : title(selected)).font(.headline)
                Spacer()
                Text("\(entries.count) 条记录").font(.caption).foregroundStyle(.secondary)
            }
            if entries.isEmpty {
                Text("这天没有阅读或观看记录").font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(ordered.prefix(5), id: \.key) { entry in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 4) {
                            Image(systemName: entry.isVideo ? "play.circle.fill" : "book.circle.fill")
                                .font(.title3).foregroundStyle(entry.isVideo ? Tide.teal : Tide.coral)
                            Rectangle().fill(.quaternary).frame(width: 2).frame(maxHeight: .infinity)
                        }
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Date(timeIntervalSince1970: TimeInterval(entry.time)), style: .time)
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            if entry.isVideo {
                                RexContinueWatching(historyEntry: entry)
                            } else {
                                NavigationLink { ReadingDestination(entry: .comic(entry)) } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(entry.title).font(.headline)
                                            Text(ReadingEntry.comic(entry).position).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .glassCard()
    }

    /// The last fifteen weeks, one square a day: the same question the day card
    /// answers, asked about months.
    private var heatmap: some View {
        let counts = dayCounts()
        let peak = max(1, counts.values.max() ?? 1)
        let today = calendar.startOfDay(for: Date())
        let records = (0..<105).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .reduce(0) { $0 + (counts[key($1)] ?? 0) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("阅读与观看").font(.headline)
            LazyHGrid(rows: Array(repeating: GridItem(.fixed(10), spacing: 3), count: 7), spacing: 3) {
                ForEach(0..<105, id: \.self) { index in
                    let day = calendar.date(byAdding: .day, value: index - 104, to: calendar.startOfDay(for: Date()))!
                    let count = counts[key(day)] ?? 0
                    RoundedRectangle(cornerRadius: 2)
                        .fill(count == 0 ? AnyShapeStyle(.quaternary)
                              : AnyShapeStyle(Color.accentColor.opacity(0.25 + 0.75 * Double(count) / Double(peak))))
                        .frame(width: 10, height: 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 82)
            .accessibilityHidden(true)
            Text("最近十五周 · \(records) 条记录")
                .font(.caption).foregroundStyle(.secondary)
        }
        .glassCard()
    }

    private var watchlist: some View {
        let items = shelf.folders.flatMap(\.items).prefix(6)
        return VStack(alignment: .leading, spacing: 8) {
            Text("收藏").font(.headline)
            if items.isEmpty {
                Text("收藏夹还是空的").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(items), id: \.key) { comic in
                            NavigationLink(value: ComicRoute(source: comic.source,
                                                            comic: Comic(id: comic.id, title: comic.title,
                                                                         subtitle: comic.author, cover: comic.cover))) {
                                VStack(spacing: 4) {
                                    Group {
                                        if let cover = comic.cover, let url = URL(string: cover) {
                                            SourceImage(key: .init(source: comic.source, url: url.absoluteString,
                                                                   isThumbnail: true), maxPixel: 240)
                                        } else {
                                            Color.secondary.opacity(0.2)
                                        }
                                    }
                                    .frame(width: 72, height: 100)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    Text(comic.title).font(.caption2).lineLimit(1).frame(width: 72)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .glassCard()
    }

    private var shelfLinks: some View {
        VStack(spacing: 0) {
            NavigationLink { ShelfView() } label: {
                Label("书架与收藏夹", systemImage: "books.vertical")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            }
            .buttonStyle(.plain)
            Divider()
            NavigationLink { DownloadsView() } label: {
                Label("下载（\(downloads.chapters.count) 话）", systemImage: "arrow.down.circle")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            }
            .buttonStyle(.plain)
            Divider()
            NavigationLink { BangumiView() } label: {
                Label("Bangumi 追番", systemImage: "tv")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .glassCard()
    }

    // MARK: - Dates

    private var week: [Date] {
        let today = calendar.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    private func weekday(_ day: Date) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return names[calendar.component(.weekday, from: day) - 1]
    }

    private func title(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日"
        return formatter.string(from: day)
    }

    private func key(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: day)
    }

    private func dayCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for entry in shelf.history {
            counts[key(Date(timeIntervalSince1970: TimeInterval(entry.time))), default: 0] += 1
        }
        return counts
    }
}
