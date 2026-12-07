import NekularityKit
import SwiftUI

/// Search results from one source, opened by tapping one of its tags.
///
/// The search text is the source's own: `copy_manga` answers an author tag with
/// "作者:<name>", so the client must not build the query itself. A source that
/// answers with a category parameter is handled by the category browser instead.
struct SourceSearchSheet: View {
    let source: String
    let keyword: String

    @Environment(SourceLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var comics: [Comic] = []
    @State private var pending = true
    @State private var error: String?
    @State private var page = 1
    @State private var maxPage = 0
    @State private var cursor = ""
    @State private var usesCursor = false
    @State private var generation = 0
    @State private var requestedPage = 1
    @State private var requestedCursor = ""

    var body: some View {
        NavigationStack {
            Group {
                if let error {
                    ContentUnavailableView {
                        Label("搜索失败", systemImage: "exclamationmark.triangle")
                    } description: { Text(error) } actions: {
                        Button("重试") { Task { await load(requestedPage, cursor: requestedCursor) } }
                    }
                } else if pending && comics.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        if comics.isEmpty { ContentUnavailableView.search(text: keyword) }
                        LazyVGrid(columns: ComicCard.columns(for: typeSize), spacing: 16) {
                            ForEach(comics) { comic in
                                NavigationLink(value: ComicRoute(source: source, comic: comic)) {
                                    ComicCard(source: source, comic: comic)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if pending { ProgressView() }
                        if page > 1 || maxPage > 1 || !cursor.isEmpty {
                            HStack {
                                if !usesCursor {
                                    Button("上一页") { Task { await load(page - 1, cursor: "") } }
                                        .disabled(pending || page <= 1)
                                    Spacer()
                                    Text("第 \(page) 页").font(.caption2).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("下一页") { Task { await load(page + 1, cursor: "") } }
                                        .disabled(pending || maxPage == 0 || page >= maxPage)
                                } else {
                                    // A cursor source has no page count to show;
                                    // the source only hands out the next token.
                                    Text("第 \(page) 批").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("下一页") { Task { await load(page + 1, cursor: cursor) } }
                                        .disabled(pending || cursor.isEmpty)
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .navigationDestination(for: ComicRoute.self) { ComicDetailView(route: $0) }
            .navigationTitle("\(source) · \(keyword)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { if generation == 0 { await load(1, cursor: "") } }
        }
    }

    private func load(_ wanted: Int, cursor next: String) async {
        let target = max(1, wanted)
        generation += 1
        let ticket = generation
        requestedPage = target
        requestedCursor = next
        pending = true
        error = nil
        do {
            let options = (try? await library.core.searchOptions(key: source))?.map(\.defaultSearchValue) ?? []
            let result: ComicPage
            if next.isEmpty {
                result = try await library.core.searchPage(
                    key: source, keyword: keyword, page: target, options: options)
            } else {
                result = try await library.core.searchNext(
                    key: source, keyword: keyword, cursor: next, options: options)
            }
            guard ticket == generation else { return }
            comics = result.comics
            page = target
            maxPage = result.maxPage ?? 0
            cursor = result.next ?? ""
            usesCursor = !next.isEmpty || !cursor.isEmpty
            pending = false
        } catch {
            guard ticket == generation else { return }
            pending = false
            if (error as? CoreError)?.isCancelled != true {
                self.error = error.localizedDescription
            }
            comics = []
        }
    }
}
