import Foundation
import Observation
import LuneKit

enum LibraryBrowseEntry: Identifiable, Sendable, Hashable {
    case series(SeriesSummaryDTO)
    case item(MediaItemSummaryDTO)

    var id: String {
        switch self {
        case let .series(s): return "series:\(s.id)"
        case let .item(i): return "item:\(i.id)"
        }
    }

    var sortTitle: String {
        switch self {
        case let .series(s): return s.title
        case let .item(i): return i.title
        }
    }

    var sortYear: Int {
        switch self {
        case let .series(s): return s.year ?? 0
        case let .item(i): return i.year ?? 0
        }
    }

    /// The score from the user's primary rating source. Titles without one sort last, as on the
    /// server; the TMDB fallback is for display only, never for filtering or sorting.
    func sortRating(_ source: RatingSource) -> Double {
        switch self {
        case let .series(s): return source.score(rating: s.rating, externalRatings: s.externalRatings) ?? 0
        case let .item(i): return source.score(rating: i.rating, externalRatings: i.externalRatings) ?? 0
        }
    }

    var sortAddedAt: Date {
        switch self {
        case let .series(s): return s.latestAddedAt
        case let .item(i): return i.createdAt
        }
    }
}

/// Library grid loading with infinite scroll, used by the tvOS and iOS `LibraryBrowseView`s:
/// - favorites, series and the first items page are fetched concurrently;
/// - `loadMore()` keeps paging until a page adds a visible card (pages of filtered-out episodes
///   would otherwise stall the grid, since no new card's `onAppear` fires);
/// - `loadGeneration` discards in-flight pages after a filter / sort reload;
/// - a refresh with an unchanged library + filter key (the `libraryRefreshEpoch` bump after
///   playback) is *soft*: it refetches as many items as are loaded so the grid keeps its depth.
@MainActor
@Observable
final class LibraryBrowseModel {
    let library: LibraryDTO

    private(set) var entries: [LibraryBrowseEntry] = []
    private(set) var facets = LibraryFacets()
    private(set) var isLoading = true
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var totalItemCount = 0
    @ObservationIgnored private var nextOffset = 0
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var lastQueryKey: String?

    let pageSize = 60
    /// Server maximum for `GET /api/v1/items?limit=`.
    private let maxPageSize = 200
    /// Start fetching the next page once a card this close to the end appears (a couple of rows:
    /// 12 on the 6-column tvOS grid, 18 on the adaptive touch grid).
    let prefetchThreshold: Int

    init(library: LibraryDTO, prefetchThreshold: Int) {
        self.library = library
        self.prefetchThreshold = prefetchThreshold
    }

    /// Cards whose `onAppear` should fetch the next page.
    var prefetchIDs: Set<String> {
        Set(entries.suffix(prefetchThreshold).map(\.id))
    }

    private var kind: String { library.kind.lowercased() }

    func hasMoreItems(filter: LibraryFilterState) -> Bool {
        guard kind != "shows" else { return false }
        if kind == "anime" && filter.animeScope == .series { return false }
        return nextOffset < totalItemCount && !filter.onlyFavorites
    }

    func loadFacets(client: LuneClient) async {
        if let fetched = try? await client.libraryFacets(libraryID: library.id) {
            facets = fetched
        }
    }

    /// Reloads for a filter / sort / epoch change. Same key as last time = soft refresh.
    func refresh(client: LuneClient, filter: LibraryFilterState, ratingSource: RatingSource) async {
        let queryKey = "\(library.id)|\(filter.hashValue)|\(ratingSource.rawValue)"
        let isSoft = queryKey == lastQueryKey && !entries.isEmpty
        lastQueryKey = queryKey
        let limit = isSoft ? min(maxPageSize, max(pageSize, nextOffset)) : pageSize
        await reload(client: client, filter: filter, ratingSource: ratingSource, firstPageLimit: limit)
    }

    private func reload(client: LuneClient, filter: LibraryFilterState, ratingSource: RatingSource, firstPageLimit: Int) async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoadingMore = false
        if entries.isEmpty { isLoading = true }
        errorMessage = nil

        let wantsSeries = kind == "shows" || (kind == "anime" && filter.animeScope != .films)
        let wantsItems = kind != "shows" && !(kind == "anime" && filter.animeScope == .series)
        let seriesQuery = seriesQuery(filter)
        let itemsQuery = itemsQuery(filter, offset: 0, limit: firstPageLimit)
        let onlyFavorites = filter.onlyFavorites

        do {
            async let favoritesTask: [MediaItemSummaryDTO]? = onlyFavorites ? client.favorites(limit: 200).items : nil
            async let seriesTask: [SeriesSummaryDTO]? = wantsSeries ? client.series(query: seriesQuery) : nil
            async let itemsTask: ListItemsResponse? = wantsItems ? client.items(query: itemsQuery) : nil
            let favs = try await favoritesTask
            let fetchedSeries = try await seriesTask
            let itemsResponse = try await itemsTask
            guard generation == loadGeneration else { return }

            let favoriteItemIDs = favs.map { Set($0.map(\.id)) }
            let favoriteSeriesTitles = favs.map { Set($0.compactMap { $0.seriesTitle?.lowercased() }) }
            totalItemCount = 0
            nextOffset = 0

            switch kind {
            case "shows":
                entries = filterSeries(fetchedSeries ?? [], favoriteTitles: favoriteSeriesTitles).map { .series($0) }
            case "anime":
                var combined: [LibraryBrowseEntry] = []
                if let fetchedSeries {
                    combined += filterSeries(fetchedSeries, favoriteTitles: favoriteSeriesTitles).map { .series($0) }
                }
                if let response = itemsResponse {
                    totalItemCount = response.total
                    nextOffset = response.items.count
                    let films = response.items.filter { $0.kind != "episode" }
                    combined += filterItems(films, favoriteIDs: favoriteItemIDs).map { .item($0) }
                }
                entries = sortMerged(combined, sort: filter.sort, ratingSource: ratingSource)
            default:
                if let response = itemsResponse {
                    totalItemCount = response.total
                    nextOffset = response.items.count
                    let nonEpisodes = response.items.filter { $0.kind != "episode" }
                    entries = filterItems(nonEpisodes, favoriteIDs: favoriteItemIDs).map { .item($0) }
                } else {
                    entries = []
                }
            }
        } catch {
            guard generation == loadGeneration else { return }
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
        if generation == loadGeneration { isLoading = false }
    }

    /// Called from each card's `onAppear`; fetches the next page near the end of the grid.
    func loadMoreIfNeeded(after entry: LibraryBrowseEntry, client: LuneClient, filter: LibraryFilterState) async {
        guard let index = entries.firstIndex(of: entry), index >= entries.count - prefetchThreshold else { return }
        await loadMore(client: client, filter: filter)
    }

    private func loadMore(client: LuneClient, filter: LibraryFilterState) async {
        guard hasMoreItems(filter: filter), !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        let generation = loadGeneration
        do {
            while hasMoreItems(filter: filter) {
                let response = try await client.items(query: itemsQuery(filter, offset: nextOffset, limit: pageSize))
                guard generation == loadGeneration else { return }
                totalItemCount = response.total
                nextOffset += response.items.count
                let existing = Set(entries.map(\.id))
                let unique = response.items
                    .filter { $0.kind != "episode" }
                    .map { LibraryBrowseEntry.item($0) }
                    .filter { !existing.contains($0.id) }
                entries.append(contentsOf: unique)
                if !unique.isEmpty || response.items.isEmpty { break }
            }
        } catch {
            // Keep the grid; the next card that appears retries.
        }
        if generation == loadGeneration { isLoadingMore = false }
    }

    // MARK: - Queries

    private func seriesQuery(_ filter: LibraryFilterState) -> SeriesListQuery {
        SeriesListQuery(
            libraryID: library.id,
            genre: filter.genre,
            contentRating: filter.contentRating,
            minRating: filter.minRating.map(Double.init),
            year: filter.year,
            decade: filter.decade,
            watched: filter.watched == .all ? nil : filter.watched.rawValue,
            sort: filter.sort.rawValue
        )
    }

    private func itemsQuery(_ filter: LibraryFilterState, offset: Int, limit: Int) -> MediaListQuery {
        MediaListQuery(
            libraryID: library.id,
            genre: filter.genre,
            contentRating: filter.contentRating,
            minRating: filter.minRating.map(Double.init),
            year: filter.year,
            decade: filter.decade,
            watched: filter.watched == .all ? nil : filter.watched.rawValue,
            sort: filter.sort.rawValue,
            limit: limit,
            offset: offset
        )
    }

    private func filterSeries(_ list: [SeriesSummaryDTO], favoriteTitles: Set<String>?) -> [SeriesSummaryDTO] {
        guard let favoriteTitles else { return list }
        return list.filter { favoriteTitles.contains($0.title.lowercased()) }
    }

    private func filterItems(_ list: [MediaItemSummaryDTO], favoriteIDs: Set<String>?) -> [MediaItemSummaryDTO] {
        guard let favoriteIDs else { return list }
        return list.filter { favoriteIDs.contains($0.id) }
    }

    private func sortMerged(_ list: [LibraryBrowseEntry], sort: LibrarySortOption, ratingSource: RatingSource) -> [LibraryBrowseEntry] {
        switch sort {
        case .title:
            return list.sorted { $0.sortTitle.localizedCaseInsensitiveCompare($1.sortTitle) == .orderedAscending }
        case .recent:
            return list.sorted { $0.sortAddedAt > $1.sortAddedAt }
        case .year:
            return list.sorted { $0.sortYear > $1.sortYear }
        case .rating:
            return list.sorted { $0.sortRating(ratingSource) > $1.sortRating(ratingSource) }
        }
    }
}
