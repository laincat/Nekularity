import Foundation
import Observation

/// One novel source's catalogue: the popular list, or search results, with paging.
///
/// The screen only binds to this; every call goes through `NovelProviderClient`
/// (in the app, `CoreClient`). A later answer for an older request is dropped, so
/// typing a new keyword while the previous search is still running cannot show the
/// old results under the new keyword.
@MainActor
@Observable
public final class NovelCatalogCoordinator {
    public enum State: Sendable, Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    public let sourceKey: String
    /// The keyword the current list answers; empty means the popular list.
    public private(set) var keyword: String = ""
    public private(set) var items: [NovelItem] = []
    public private(set) var page: Int = 0
    /// Zero when the source did not say how many pages there are.
    public private(set) var maxPage: Int = 0
    public private(set) var state: State = .idle

    @ObservationIgnored private let client: any NovelProviderClient
    @ObservationIgnored private var generation: UInt64 = 0

    public init(sourceKey: String, client: any NovelProviderClient) {
        self.sourceKey = sourceKey
        self.client = client
    }

    /// Whether another page can be asked for. A source that reports no page
    /// count gets another page as long as the last one was not empty.
    public var hasMore: Bool {
        guard page > 0 else { return false }
        if maxPage > 0 { return page < maxPage }
        return !items.isEmpty && lastPageCount > 0
    }

    @ObservationIgnored private var lastPageCount = 0

    /// Loads page 1 of the popular list (empty keyword) or of a search.
    public func load(keyword raw: String = "") async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        keyword = trimmed
        items = []
        page = 0
        maxPage = 0
        lastPageCount = 0
        await fetch(page: 1, replacing: true)
    }

    /// Appends the next page of the current list.
    public func loadMore() async {
        guard hasMore, state != .loading else { return }
        await fetch(page: page + 1, replacing: false)
    }

    private func fetch(page number: Int, replacing: Bool) async {
        generation &+= 1
        let mine = generation
        let query = keyword
        state = .loading
        do {
            let result: NovelPage
            if query.isEmpty {
                result = try await client.novelPopular(key: sourceKey, page: number)
            } else {
                result = try await client.novelSearch(key: sourceKey, keyword: query, page: number)
            }
            guard mine == generation else { return }
            if replacing {
                items = result.items
            } else {
                // A source that repeats an item across pages would otherwise
                // give SwiftUI two rows with one identity.
                let seen = Set(items.map(\.id))
                items.append(contentsOf: result.items.filter { !seen.contains($0.id) })
            }
            page = number
            maxPage = result.maxPage
            lastPageCount = result.items.count
            state = .loaded
        } catch let error as CoreError where error.isCancelled {
            if mine == generation { state = items.isEmpty ? .idle : .loaded }
        } catch {
            guard mine == generation else { return }
            let message = (error as? CoreError)?.errorDescription ?? CoreError.readable(error.localizedDescription)
            state = .failed(message)
        }
    }
}
