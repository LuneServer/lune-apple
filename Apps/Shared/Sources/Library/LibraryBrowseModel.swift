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

    /// The title as the server sorts it.
    var sortTitleKey: [UInt8] {
        switch self {
        case let .series(s): return LibraryOrder.titleKey(s.title, isFilm: false)
        case let .item(i): return LibraryOrder.titleKey(i.title, isFilm: true)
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

    /// Whether the server would list this before `other` when sorting by `sort`.
    func goesBefore(_ other: LibraryBrowseEntry, sort: LibrarySortOption, ratingSource: RatingSource) -> Bool {
        switch sort {
        case .title: break
        case .recent:
            if sortAddedAt != other.sortAddedAt { return sortAddedAt > other.sortAddedAt }
        case .year:
            if sortYear != other.sortYear { return sortYear > other.sortYear }
        case .rating:
            let (mine, theirs) = (sortRating(ratingSource), other.sortRating(ratingSource))
            if mine != theirs { return mine > theirs }
        }
        return LibraryOrder.goesBefore(sortTitleKey, other.sortTitleKey)
    }
}

/// Library grid loading with infinite scroll, used by the tvOS and iOS `LibraryBrowseView`s:
/// - series (which the server lists whole) and the first page of films are fetched together and
///   merged in the server's order; films loaded later only add to the end;
/// - `loadMore()` keeps paging until a page adds a visible card (a page of titles that are all
///   filtered out would otherwise stall the grid, since no new card's `onAppear` fires);
/// - `loadGeneration` discards in-flight pages after a filter / sort reload;
/// - a refresh with an unchanged library + filter key (the `libraryRefreshEpoch` bump after
///   playback) is *soft*: it refetches as many titles as are loaded so the grid keeps its depth,
///   also when paging or a jump loads more while it is on its way;
/// - after a filter or sort change the old titles stay, dimmed (`isReplacing`), until the new ones
///   are here, so the focused control on Apple TV keeps its place.
@MainActor
@Observable
final class LibraryBrowseModel {
    let library: LibraryDTO

    private(set) var entries: [LibraryBrowseEntry] = []
    private(set) var facets = LibraryFacets()
    private(set) var isLoading = true
    private(set) var isLoadingMore = false
    /// The last page didn't load; scrolling back to the end tries again.
    private(set) var loadMoreFailed = false
    /// What's on screen belongs to the filter or sort before this one.
    private(set) var isReplacing = false
    private(set) var errorMessage: String?
    private(set) var hasMoreItems = false
    /// For the A–Z strip: only when sorted by title, with enough titles to be worth jumping in.
    private(set) var letters: TitleLetters?
    /// The letter whose titles are being fetched.
    private(set) var loadingLetter: String?

    @ObservationIgnored private var seriesList: [LibraryBrowseEntry] = []
    @ObservationIgnored private var films: [LibraryBrowseEntry] = []
    /// The viewer's favorites, for servers that don't filter by them (up to v0.10.2).
    @ObservationIgnored private var favorites: Favorites?
    @ObservationIgnored private var query = MediaListQuery()
    @ObservationIgnored private var sort = LibrarySortOption.title
    @ObservationIgnored private var ratingSource = RatingSource.imdb
    @ObservationIgnored private var nextOffset = 0
    @ObservationIgnored private var loadGeneration = 0
    /// Moves on when a jump takes over from the page being loaded.
    @ObservationIgnored private var pageGeneration = 0
    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var loadedEpoch = 0
    @ObservationIgnored private var loadedAt = Date.distantPast

    let pageSize = 60
    /// Fewer titles than this need no strip (the web's `LETTERS_FROM`).
    private static let lettersFrom = 24
    /// Coming back to the page within this long shows what it had.
    private static let freshSeconds: TimeInterval = 60
    /// Start fetching the next page once a card this close to the end appears (a couple of rows:
    /// 12 on the 6-column tvOS grid, 18 on the adaptive touch grid).
    let prefetchThreshold: Int

    private struct Favorites: Sendable {
        let itemIDs: Set<String>
        let seriesTitles: Set<String>
    }

    init(library: LibraryDTO, prefetchThreshold: Int) {
        self.library = library
        self.prefetchThreshold = prefetchThreshold
    }

    /// Cards whose `onAppear` should fetch the next page.
    var prefetchIDs: Set<String> {
        Set(entries.suffix(prefetchThreshold).map(\.id))
    }

    private var kind: String { library.kind.lowercased() }

    func loadFacets(client: LuneClient) async {
        if let fetched = try? await client.libraryFacets(libraryID: library.id) {
            facets = fetched
        }
    }

    /// Reloads for a filter / sort / epoch change. Same key as last time = soft refresh, and
    /// nothing at all when it was loaded a moment ago, unless `force`d.
    func refresh(
        client: LuneClient,
        filter: LibraryFilterState,
        ratingSource: RatingSource,
        epoch: Int,
        force: Bool = false
    ) async {
        let key = "\(library.id)|\(filter.hashValue)|\(ratingSource.rawValue)"
        let isSoft = key == loadedKey && !entries.isEmpty
        if isSoft, !force, epoch == loadedEpoch, Date().timeIntervalSince(loadedAt) < Self.freshSeconds {
            // The filter was changed and changed back before the other one loaded.
            loadGeneration += 1
            pageGeneration += 1
            loadingLetter = nil
            isLoading = false
            isReplacing = false
            isLoadingMore = false
            // Already said when that refresh failed.
            errorMessage = nil
            return
        }

        loadGeneration += 1
        let generation = loadGeneration
        if !isSoft {
            pageGeneration += 1
            isLoadingMore = false
            loadingLetter = nil
        }
        loadMoreFailed = false
        errorMessage = nil
        isReplacing = !isSoft && !entries.isEmpty
        if entries.isEmpty { isLoading = true }

        let wantsSeries = kind == "shows" || (kind == "anime" && filter.animeScope != .films)
        let wantsFilms = kind != "shows" && !(kind == "anime" && filter.animeScope == .series)
        let seriesQuery = seriesQuery(filter)
        let filmQuery = filmQuery(filter)
        // An old server pays no attention to the favorites filter: its long pages are searched instead.
        let firstCount = filter.onlyFavorites ? PagedList.maxPageSize : pageSize
        let count = isSoft ? max(firstCount, nextOffset) : firstCount

        do {
            async let favoritesTask = filter.onlyFavorites ? Self.favorites(client) : nil
            async let seriesTask = wantsSeries ? client.seriesList(query: seriesQuery) : nil
            async let filmsTask = wantsFilms ? Self.films(client, query: filmQuery, from: 0, count: count) : nil
            var (favorites, series, page) = try await (favoritesTask, seriesTask, filmsTask)
            guard generation == loadGeneration else { return }
            // More was loaded meanwhile: catch up with it first, or those titles would go again.
            var reached = page?.items.count ?? 0
            while isSoft, let loaded = page, reached < min(nextOffset, loaded.total) {
                let rest = try await Self.films(client, query: filmQuery, from: reached, count: nextOffset - reached)
                guard generation == loadGeneration else { return }
                guard !rest.items.isEmpty else { break }
                reached += rest.items.count
                let known = Set(loaded.items.map(\.id))
                page = ListItemsResponse(
                    items: loaded.items + rest.items.filter { !known.contains($0.id) }, total: rest.total,
                    limit: loaded.limit, offset: loaded.offset, letters: loaded.letters
                )
            }

            self.favorites = favorites
            self.query = filmQuery
            self.sort = filter.sort
            self.ratingSource = ratingSource
            seriesList = (series?.series ?? [])
                .filter { favorites?.seriesTitles.contains($0.title.lowercased()) ?? true }
                .map { .series($0) }
            films = visible(page?.items ?? [])
            nextOffset = reached
            hasMoreItems = page.map { nextOffset < $0.total && !$0.items.isEmpty } ?? false
            letters = TitleLetters(
                series: series?.letters, films: page?.letters, wantsSeries: wantsSeries, wantsFilms: wantsFilms
            ).flatMap { $0.titleCount >= Self.lettersFrom && $0.present.count > 1 ? $0 : nil }
            merge()

            loadedKey = key
            loadedEpoch = epoch
            loadedAt = Date()
            isReplacing = false
            isLoading = false
            // Hardly anything matched so far: the grid would never scroll to its end.
            if entries.count < prefetchThreshold, hasMoreItems { await loadMore(client: client) }
        } catch {
            guard generation == loadGeneration else { return }
            // Left the page: the next visit starts over.
            guard !error.isCancellation else { return }
            errorMessage = error.plainMessage
            if !isSoft {
                // The old titles don't match the filter: say what went wrong instead.
                entries = []
                seriesList = []
                films = []
                hasMoreItems = false
                letters = nil
                loadedKey = nil
            }
            isReplacing = false
            isLoading = false
        }
    }

    /// Called from each card's `onAppear`; fetches the next page near the end of the grid.
    func loadMoreIfNeeded(after entry: LibraryBrowseEntry, client: LuneClient) async {
        guard let index = entries.firstIndex(of: entry), index >= entries.count - prefetchThreshold else { return }
        await loadMore(client: client)
    }

    func loadMore(client: LuneClient) async {
        guard hasMoreItems, !isLoadingMore, !isLoading, !isReplacing else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let generation = pageGeneration
        let before = entries.count
        do {
            while hasMoreItems, entries.count == before {
                let count = favorites == nil ? pageSize : PagedList.maxPageSize
                let start = nextOffset
                try await append(Self.films(client, query: query, from: start, count: count), from: start, generation: generation)
                guard generation == pageGeneration else { return }
            }
        } catch {
            guard generation == pageGeneration else { return }
            loadMoreFailed = !error.isCancellation
        }
        isLoadingMore = false
    }

    /// Loads as far as `letter` and returns its first title; nil when it couldn't (`loadMoreFailed`),
    /// or when something newer took over.
    func firstEntry(of letter: String, client: LuneClient) async -> LibraryBrowseEntry.ID? {
        guard let letters, !isReplacing, !isLoading else { return nil }
        let needed = letters.filmsNeeded(for: letter)
        if nextOffset < needed, hasMoreItems {
            pageGeneration += 1
            let generation = pageGeneration
            isLoadingMore = true
            loadMoreFailed = false
            loadingLetter = letter
            defer {
                if generation == pageGeneration {
                    isLoadingMore = false
                    loadingLetter = nil
                }
            }
            do {
                // A page more than needed, so the letter's first row isn't the last one.
                let start = nextOffset
                let count = needed - start + pageSize
                try await append(Self.films(client, query: query, from: start, count: count), from: start, generation: generation)
            } catch {
                if generation == pageGeneration { loadMoreFailed = !error.isCancellation }
                return nil
            }
            guard generation == pageGeneration, !Task.isCancelled else { return nil }
        }
        // A refresh may have moved the letters meanwhile.
        let current = self.letters ?? letters
        let first = [
            current.seriesOffset(letter).flatMap { seriesList.indices.contains($0) ? seriesList[$0] : nil },
            current.filmOffset(letter).flatMap { films.indices.contains($0) ? films[$0] : nil },
        ].compactMap { $0 }
        return first.min { $0.goesBefore($1, sort: sort, ratingSource: ratingSource) }?.id
    }

    private func append(_ page: ListItemsResponse, from start: Int, generation: Int) {
        // A refresh that found fewer titles leaves a gap before this page: it is asked for again.
        guard generation == pageGeneration, start <= nextOffset else { return }
        nextOffset = max(nextOffset, start + page.items.count)
        hasMoreItems = nextOffset < page.total && !page.items.isEmpty
        let existing = Set(films.map(\.id))
        films += visible(page.items).filter { !existing.contains($0.id) }
        merge()
    }

    private func merge() {
        let merged = LibraryOrder.merge(seriesList, films, secondIsComplete: !hasMoreItems) {
            $0.goesBefore($1, sort: sort, ratingSource: ratingSource)
        }
        if merged != entries { entries = merged }
    }

    private func visible(_ items: [MediaItemSummaryDTO]) -> [LibraryBrowseEntry] {
        items
            // Servers up to v0.10.2 list episodes too; their series stands for them.
            .filter { $0.kind != "episode" && favorites?.itemIDs.contains($0.id) ?? true }
            .map { .item($0) }
    }

    // MARK: - Requests

    private static func films(
        _ client: LuneClient, query: MediaListQuery, from offset: Int, count: Int
    ) async throws -> ListItemsResponse {
        try await PagedList.items(from: offset, count: count) { start, limit in
            var page = query
            page.offset = start
            page.limit = limit
            if start > 0 { page.letters = nil }
            return try await client.items(query: page)
        }
    }

    private static func favorites(_ client: LuneClient) async throws -> Favorites {
        let all = try await PagedList.items(count: .max) { try await client.favorites(limit: $1, offset: $0) }.items
        return Favorites(
            itemIDs: Set(all.map(\.id)),
            seriesTitles: Set(all.compactMap { $0.seriesTitle?.lowercased() })
        )
    }

    private func seriesQuery(_ filter: LibraryFilterState) -> SeriesListQuery {
        SeriesListQuery(
            libraryID: library.id,
            genre: filter.genre,
            contentRating: filter.contentRating,
            minRating: filter.minRating.map(Double.init),
            year: filter.year,
            decade: filter.decade,
            watched: filter.watched == .all ? nil : filter.watched.rawValue,
            favorite: filter.onlyFavorites,
            letters: filter.sort == .title,
            sort: filter.sort.rawValue
        )
    }

    private func filmQuery(_ filter: LibraryFilterState) -> MediaListQuery {
        MediaListQuery(
            libraryID: library.id,
            // Older servers know this one, so an anime library's episodes stay out of its pages there too.
            kind: kind == "anime" ? "movie" : nil,
            genre: filter.genre,
            contentRating: filter.contentRating,
            minRating: filter.minRating.map(Double.init),
            year: filter.year,
            decade: filter.decade,
            watched: filter.watched == .all ? nil : filter.watched.rawValue,
            favorite: filter.onlyFavorites,
            standalone: kind == "anime" ? nil : true,
            letters: filter.sort == .title,
            sort: filter.sort.rawValue
        )
    }
}
