import SwiftUI
import NekularityKit

/// All resume destinations still resolve through the source-aware reader and player.
struct TideResume: View {
    let reading: Bool
    let watching: Bool
    let openHistory: () -> Void
    @Environment(ShelfStore.self) private var shelf
    @Environment(NovelShelfStore.self) private var novels
    @Environment(\.tideLayout) private var layout

    private enum Item: Identifiable {
        case read(ReadingEntry), watch(ShelfHistory)
        var id: String {
            switch self {
            case .read(let entry): entry.id
            case .watch(let entry): "video." + entry.key
            }
        }
        var time: Int {
            switch self {
            case .read(let entry): entry.time
            case .watch(let entry): entry.time
            }
        }
    }

    private var recent: [Item] {
        var result: [Item] = []
        if reading {
            result += novels.progress.map { .read(.novel($0)) }
            result += shelf.history.filter { !$0.isVideo }.map { .read(.comic($0)) }
        }
        if watching { result += shelf.history.filter { $0.resumeSeconds != nil }.map(Item.watch) }
        return Array(result.sorted { $0.time > $1.time }.prefix(12))
    }

    var body: some View {
        let entries = recent
        if !entries.isEmpty {
            HStack {
                Text("继续上次").font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("discover.resume")
                Spacer()
                Button("全部记录", action: openHistory).frame(minHeight: 44)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(entries) { item in
                        Group {
                            switch item {
                            case .read(let entry): RexContinueReading(featured: true, readingEntry: entry)
                            case .watch(let entry): RexContinueWatching(featured: true, historyEntry: entry)
                            }
                        }
                        .containerRelativeFrame(.horizontal) { width, _ in
                            if layout.accessible { return width * 0.9 }
                            if width < 540 { return width * 0.69 }
                            return (width - 28) / 3
                        }
                    }
                }.scrollTargetLayout()
            }.scrollTargetBehavior(.viewAligned)
        }
    }
}
