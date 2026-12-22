import Foundation
import Observation
import LuneKit

// Lists of titles that load more as they scroll: a genre, person or studio (`DiscoverListModel`)
// and My List (`MarkedTitlesModel`). Used by both apps; each only draws them.

/// Every title across the libraries that matches a genre, person or studio: series first, then films.
@MainActor
@Observable
final class DiscoverListModel {
    private(set) var entries: [LibraryBrowseEntry] = []
    private(set) var isLoading = true
    private(set) var isLoadingMore = false
    private(set) var loadMoreFailed = false
    /// What's on screen is in the order before this one.
    private(set) var isReplacing = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var nextOffset: Int?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var request: (kind: LuneClient.LocalDiscoverKind, value: String, sort: String)?

    private static let pageSize = 60
    private static let prefetchThreshold = 18

    var hasMore: Bool { nextOffset != nil }

    /// Loads the list for `key`; coming back to a loaded page keeps it as it was.
    func load(
        kind: DiscoverFilterKind, value: String, sort: LibrarySortOption,
        key: String, client: LuneClient
    ) async {
        guard key != loadedKey else { return }
        generation += 1
        let current = generation
        let clientKind: LuneClient.LocalDiscoverKind = switch kind {
        case .genre: .genre
        case .person: .person
        case .studio: .studio
        }
        request = (clientKind, value, sort.rawValue)
        errorMessage = nil
        isLoadingMore = false
        loadMoreFailed = false
        isReplacing = !entries.isEmpty
        isLoading = entries.isEmpty
        do {
            let page = try await client.discoverLocal(kind: clientKind, value: value, sort: sort.rawValue, limit: Self.pageSize)
            guard current == generation else { return }
            entries = page.series.map { .series($0) } + page.items.map { .item($0) }
            nextOffset = page.nextOffset
            loadedKey = key
            isReplacing = false
            isLoading = false
            if entries.count < Self.prefetchThreshold { await loadMore(client: client) }
        } catch {
            guard current == generation, !error.isCancellation else { return }
            errorMessage = error.plainMessage
            entries = []
            nextOffset = nil
            isReplacing = false
            isLoading = false
        }
    }

    func loadMoreIfNeeded(after entry: LibraryBrowseEntry, client: LuneClient) async {
        guard hasMore, entries.suffix(Self.prefetchThreshold).contains(where: { $0.id == entry.id }) else { return }
        await loadMore(client: client)
    }

    func loadMore(client: LuneClient) async {
        guard let request, nextOffset != nil, !isLoadingMore, !isLoading, !isReplacing else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let current = generation
        let before = entries.count
        do {
            // An older server also lists episodes, so a whole page can turn out to hold nothing to show.
            while let offset = nextOffset, entries.count == before {
                let page = try await client.discoverLocal(
                    kind: request.kind, value: request.value, sort: request.sort, limit: PagedList.maxPageSize, offset: offset
                )
                guard current == generation else { return }
                let existing = Set(entries.map(\.id))
                entries += page.items.map { .item($0) }.filter { !existing.contains($0.id) }
                nextOffset = page.nextOffset
            }
        } catch {
            guard current == generation else { return }
            loadMoreFailed = !error.isCancellation
        }
        isLoadingMore = false
    }
}

/// The viewer's Watchlist or Favorites.
@MainActor
@Observable
final class MarkedTitlesModel {
    enum List: String, CaseIterable, Sendable {
        case watchlist
        case favorites

        var label: String { self == .watchlist ? "Watchlist" : "Favorites" }
    }

    let list: List
    private(set) var items: [MediaItemSummaryDTO] = []
    /// How many titles the whole list holds, loaded or not.
    private(set) var total = 0
    private(set) var isLoading = true
    private(set) var isLoadingMore = false
    private(set) var loadMoreFailed = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var generation = 0
    /// Titles the server has passed on so far, removed ones included.
    @ObservationIgnored private var nextOffset = 0

    private static let pageSize = 60
    private static let prefetchThreshold = 18

    var hasMore: Bool { nextOffset < total }

    init(_ list: List) {
        self.list = list
    }

    /// (Re)loads the titles on screen, however many those are. What was there stays if it fails.
    func load(client: LuneClient) async {
        generation += 1
        let current = generation
        isLoadingMore = false
        loadMoreFailed = false
        errorMessage = nil
        isLoading = items.isEmpty
        do {
            let page = try await fetch(client, from: 0, count: max(Self.pageSize, nextOffset))
            guard current == generation else { return }
            if page.items != items { items = page.items }
            nextOffset = page.items.count
            total = page.items.isEmpty ? 0 : page.total
        } catch {
            guard current == generation, !error.isCancellation else { return }
            errorMessage = error.plainMessage
        }
        isLoading = false
    }

    func loadMoreIfNeeded(after item: MediaItemSummaryDTO, client: LuneClient) async {
        guard hasMore, items.suffix(Self.prefetchThreshold).contains(where: { $0.id == item.id }) else { return }
        await loadMore(client: client)
    }

    func loadMore(client: LuneClient) async {
        guard hasMore, !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let current = generation
        do {
            let page = try await fetch(client, from: nextOffset, count: Self.pageSize)
            guard current == generation else { return }
            let existing = Set(items.map(\.id))
            items += page.items.filter { !existing.contains($0.id) }
            nextOffset += page.items.count
            total = page.items.isEmpty ? nextOffset : page.total
        } catch {
            guard current == generation else { return }
            loadMoreFailed = !error.isCancellation
        }
        isLoadingMore = false
    }

    func remove(_ item: MediaItemSummaryDTO, client: LuneClient, router: AppRouter) async {
        do {
            switch list {
            case .watchlist: try await client.removeFromWatchlist(itemID: item.id)
            case .favorites: try await client.removeFromFavorites(itemID: item.id)
            }
        } catch {
            router.showFailure("Couldn\u{2019}t remove \(item.title).", error)
            return
        }
        if items.contains(where: { $0.id == item.id }) {
            items.removeAll { $0.id == item.id }
            nextOffset = max(0, nextOffset - 1)
            total = max(0, total - 1)
        }
        router.notifyLibraryMutation()
    }

    private func fetch(_ client: LuneClient, from offset: Int, count: Int) async throws -> ListItemsResponse {
        let list = list
        return try await PagedList.items(from: offset, count: count) { start, limit in
            switch list {
            case .watchlist: try await client.watchlist(limit: limit, offset: start)
            case .favorites: try await client.favorites(limit: limit, offset: start)
            }
        }
    }
}
