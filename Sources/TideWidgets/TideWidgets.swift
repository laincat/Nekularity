import ActivityKit
import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date: Date
    let snapshot: TideSnapshot?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: context.isPreview ? nil : TideSnapshot.load(at: TideSnapshot.location)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        let value = context.isPreview ? nil : TideSnapshot.load(at: TideSnapshot.location, now: now)
        var entries = [Entry(date: now, snapshot: value)]
        if let value { entries.append(Entry(date: value.created.addingTimeInterval(86400), snapshot: nil)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3600))))
    }
}

private extension TideShortcut {
    var label: String {
        switch self {
        case .read: "继续阅读"
        case .watch: "继续观看"
        case .shelf: "书架进度"
        case .downloads: "下载"
        case .home: "打开汐页"
        }
    }
    var symbol: String {
        switch self {
        case .read: "book.pages"
        case .watch: "play.rectangle"
        case .shelf: "books.vertical"
        case .downloads: "arrow.down.circle"
        case .home: "water.waves"
        }
    }
    func progress(_ value: TideSnapshot) -> Int? {
        switch self {
        case .read: value.reading
        case .watch: value.watching
        case .shelf: value.count > 0 ? value.shelf : nil
        default: nil
        }
    }
}

private struct Panel: View {
    @Environment(\.widgetFamily) private var family
    let action: TideShortcut
    let entry: Entry
    private let ink = Color(red: 0.03, green: 0.35, blue: 0.39)
    private var route: TideShortcut { entry.snapshot == nil ? .home : action }
    private var percent: Int? { entry.snapshot.flatMap { action.progress($0) } }
    private var caption: String {
        if let percent { return "\(percent)%" }
        if route == .home { return "打开 App" }
        return action == .shelf ? "去找作品" : "暂无记录"
    }
    private var ring: some View {
        Gauge(value: Double(percent ?? 0), in: 0...100, label: { Image(systemName: route.symbol) },
              currentValueLabel: { Image(systemName: route.symbol) })
            .gaugeStyle(.accessoryCircular).widgetAccentable()
    }
    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label(route.label + " · " + caption, systemImage: route.symbol)
            case .accessoryCircular: ring.accessibilityLabel(route.label + caption)
            case .accessoryRectangular:
                HStack { ring; VStack(alignment: .leading) { Text(route.label).bold(); Text(caption).font(.caption) } }
            default:
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("汐页", systemImage: "water.waves").font(.caption.bold()).widgetAccentable()
                        Spacer()
                        Image(systemName: route.symbol)
                    }.foregroundStyle(.teal)
                    Spacer(minLength: 0)
                    Text(route.label).font(.system(.headline, design: .serif))
                    Text(caption).font(.system(.title, design: .rounded).bold()).minimumScaleFactor(0.65).lineLimit(1)
                    if let percent { ProgressView(value: Double(percent), total: 100).tint(.teal) }
                    if family != .systemSmall, let value = entry.snapshot {
                        if family == .systemLarge {
                            Spacer(minLength: 4)
                            Text("书架 · \(value.count) 部").font(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            ForEach([TideShortcut.read, .watch, .shelf].filter { $0 != action }) { other in
                                Link(destination: other.url(token: value.token)) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Label(other.label, systemImage: other.symbol).font(.caption.bold())
                                        if family == .systemLarge {
                                            Text(other.progress(value).map { "\($0)%" } ?? "暂无记录").font(.title3.monospacedDigit())
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .containerBackground(for: .widget) { LinearGradient(colors: [ink.opacity(0.16), .clear], startPoint: .topLeading, endPoint: .bottomTrailing) }
        .widgetURL(route.url(token: entry.snapshot?.token))
        .privacySensitive()
    }
}

@MainActor private struct ProgressConfiguration {
    let action: TideShortcut
    private func validated(_ entry: Entry) -> Entry {
        guard let token = entry.snapshot?.token else { return entry }
        let latest = TideSnapshot.load(at: TideSnapshot.location)
        return Entry(date: entry.date, snapshot: latest?.token == token ? latest : nil)
    }
    var configuration: some WidgetConfiguration {
        StaticConfiguration(kind: "Tide." + action.rawValue, provider: Provider()) { entry in
            Panel(action: action, entry: validated(entry))
        }
            .configurationDisplayName(Text(action.label))
            .description("查看当前环境的进度，轻点返回汐页。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}

private struct ReadingWidget: Widget {
    var body: some WidgetConfiguration { ProgressConfiguration(action: .read).configuration }
}

private struct WatchingWidget: Widget {
    var body: some WidgetConfiguration { ProgressConfiguration(action: .watch).configuration }
}

private struct ShelfWidget: Widget {
    var body: some WidgetConfiguration { ProgressConfiguration(action: .shelf).configuration }
}

private extension TideDownloadAttributes.ContentState {
    var label: String {
        switch status {
        case .running: "正在下载"
        case .complete: "下载完成"
        case .failed: "下载失败"
        case .cancelled: "下载已取消"
        }
    }
    var fraction: Double { Double(done) / Double(max(1, total)) }
    var icon: String {
        switch status {
        case .running: "arrow.down.circle"
        case .complete: "checkmark.circle"
        case .failed: "exclamationmark.circle"
        case .cancelled: "xmark.circle"
        }
    }
}

private struct DownloadWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TideDownloadAttributes.self) { context in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(context.state.label, systemImage: context.state.icon).bold()
                    Spacer()
                    Text("\(context.state.done) / \(context.state.total) 页").monospacedDigit()
                }
                ProgressView(value: context.state.fraction).tint(.teal)
            }.padding().widgetURL(TideShortcut.downloads.url(token: context.attributes.token))
        } dynamicIsland: { context in
            DynamicIsland(expanded: {
                DynamicIslandExpandedRegion(.leading) { Label("汐页", systemImage: context.state.icon).foregroundStyle(.teal) }
                DynamicIslandExpandedRegion(.trailing) { Text("\(context.state.done)/\(context.state.total) 页").monospacedDigit() }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading) {
                        Text(context.state.label).font(.headline)
                        ProgressView(value: context.state.fraction).tint(.teal)
                    }.padding(.horizontal)
                }
            }, compactLeading: { Image(systemName: context.state.icon).foregroundStyle(.teal) },
               compactTrailing: { Text(context.state.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit() },
               minimal: { Image(systemName: context.state.icon).foregroundStyle(.teal) })
              .widgetURL(TideShortcut.downloads.url(token: context.attributes.token))
        }
    }
}

@main struct TideWidgets: WidgetBundle {
    var body: some Widget {
        ReadingWidget()
        WatchingWidget()
        ShelfWidget()
        DownloadWidget()
    }
}
