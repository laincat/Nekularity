import NekularityKit
import SwiftUI

/// Picks a source, then one of the browse pages it declares.
struct SourcePickerView: View {
    let add: (HomeBlock.SourceRef) -> Void
    @Environment(SourceLibrary.self) private var library
    @Environment(HomeLayout.self) private var home: HomeLayout?
    @State private var requestID: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: PluginRecord?
    @State private var pages: [ExplorePage] = []
    @State private var failure: String?
    @State private var loading = false

    private var sources: [PluginRecord] { library.comicSources.filter(\.enabled) }

    var body: some View {
        NavigationStack {
            Group {
                if let chosen {
                    pageList(chosen)
                } else {
                    sourceList
                }
            }
            .themedPage()
            .navigationTitle(chosen?.name ?? "选择源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { requestID = nil; dismiss() } }
                if chosen != nil {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("返回") { requestID = nil; chosen = nil; pages = [] }
                    }
                }
            }
        }
        .onDisappear { requestID = nil }
    }

    private var sourceList: some View {
        List {
            if sources.isEmpty {
                ContentUnavailableView("没有可用的漫画源", systemImage: "puzzlepiece.extension")
            }
            ForEach(sources) { source in
                Button(source.name) { Task { await open(source) } }
            }
        }
    }

    private func pageList(_ source: PluginRecord) -> some View {
        List {
            if loading { ProgressView() }
            if let failure { Text(failure).font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                Button {
                    add(HomeBlock.SourceRef(key: source.key, sourceName: source.name,
                                            index: index, title: page.title))
                    dismiss()
                } label: {
                    HStack {
                        Text(page.title)
                        Spacer()
                        Image(systemName: "plus.circle").foregroundStyle(.tint)
                    }
                }
            }
        }
    }

    private func open(_ source: PluginRecord) async {
        let id = UUID()
        requestID = id
        chosen = source
        loading = true
        failure = nil
        let lookup = home?.beginCatalog(source: source, library: library)
        defer { if requestID == id { loading = false } }
        do {
            let result = try await library.core.explorePages(key: source.key)
            guard !Task.isCancelled, requestID == id, chosen == source, sources.contains(source) else { return }
            if let lookup { home?.receive(result, for: lookup) }
            pages = result
            if pages.isEmpty { failure = "这个源没有声明浏览分区" }
        } catch {
            guard !Task.isCancelled, requestID == id, chosen == source, sources.contains(source) else { return }
            failure = CoreError.readable(error.localizedDescription)
        }
    }
}
