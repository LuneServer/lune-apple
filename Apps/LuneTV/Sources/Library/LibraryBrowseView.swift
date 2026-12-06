import SwiftUI
import LuneKit
import LuneUI

private enum LibraryGridEntry: Identifiable, Sendable, Hashable {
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

    /// The effective score (`RatingSource.effectiveScore`): the first selected source with a value,
    /// else an eligible TMDB fallback. Titles with neither sort last, as on the server.
    func sortRating(_ sources: [RatingSource]) -> Double {
        switch self {
        case let .series(s):
            return RatingSource.effectiveScore(
                selected: sources,
                rating: s.rating,
                ratingVotes: s.ratingVotes,
                externalRatings: s.externalRatings,
                isEpisode: false
            ) ?? 0
        case let .item(i):
            return RatingSource.effectiveScore(
                selected: sources,
                rating: i.rating,
                ratingVotes: i.ratingVotes,
                externalRatings: i.externalRatings,
                isEpisode: i.kind == "episode"
            ) ?? 0
        }
    }

    var sortAddedAt: Date {
        switch self {
        case let .series(s): return s.latestAddedAt
        case let .item(i): return i.createdAt
        }
    }
}

/// 6-column 2:3 poster grid for browsing Movies, TV Shows, Anime, or other libraries
/// with facet-driven Liquid Glass filtering and automatic (infinite-scroll) pagination.
struct LibraryBrowseView: View {
    let library: LibraryDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate

    @State private var facets = LibraryFacets()
    @State private var filterState = LibraryFilterState()
    @State private var entries: [LibraryGridEntry] = []
    @State private var totalItemCount: Int = 0
    @State private var nextOffset: Int = 0
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    /// Bumped on every `reload()` so an in-flight `loadMore()` from a previous
    /// filter/sort can't append stale results to the fresh grid.
    @State private var loadGeneration = 0
    /// Library + filter key of the last load. A refresh with the same key (e.g. the
    /// `libraryRefreshEpoch` bump after playback) is "soft": it refetches as many items as
    /// are already loaded, so the grid keeps its depth and the focused card survives.
    @State private var lastQueryKey: String?

    private let pageSize = 60
    /// Server maximum for `GET /api/v1/items?limit=`.
    private let maxPageSize = 200
    /// Start fetching the next page once a card within this many entries of the
    /// end scrolls into view (two rows of the 6-column grid).
    private let prefetchThreshold = 12

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    private var hasMoreItems: Bool {
        let kind = library.kind.lowercased()
        guard kind != "shows" else { return false }
        if kind == "anime" && filterState.animeScope == .series { return false }
        return nextOffset < totalItemCount && !filterState.onlyFavorites
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if isLoading && entries.isEmpty {
                VStack(spacing: 20) {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                    Text("Loading \(library.name)…")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else if let errorMessage, entries.isEmpty {
                VStack(spacing: 20) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't Load \(library.name)")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                    LuneSecondaryGlassButton("Try Again", systemImage: "arrow.clockwise") {
                        Task { await reload() }
                    }
                }
                .padding(60)
            } else if entries.isEmpty {
                VStack(spacing: 0) {
                    LibraryFilterBar(
                        libraryKind: library.kind,
                        facets: facets,
                        ratingSource: session.primaryRatingSource,
                        state: $filterState
                    )
                    .padding(.top, 12)

                    Spacer(minLength: 0)

                    VStack(spacing: 20) {
                        LuneHorizonMark(size: 56)
                        Text(filterState.hasActiveFilters ? "No Matching Titles" : "\(library.name) is Empty")
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                        Text(
                            filterState.hasActiveFilters
                                ? "Try adjusting or clearing your active filters."
                                : "Scan this library on your Lune server to populate titles."
                        )
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        if filterState.hasActiveFilters {
                            LuneSecondaryGlassButton("Clear Filters", systemImage: "xmark") {
                                filterState.resetFilters()
                            }
                            .padding(.top, 8)
                        }
                    }
                    .padding(60)

                    Spacer(minLength: 0)
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        LibraryFilterBar(
                            libraryKind: library.kind,
                            facets: facets,
                            ratingSource: session.primaryRatingSource,
                            state: $filterState
                        )
                        .padding(.top, 12)

                        LazyVGrid(columns: columns, spacing: 56) {
                            let prefetchIDs = Set(entries.suffix(prefetchThreshold).map(\.id))
                            ForEach(entries) { entry in
                                card(for: entry)
                                    .onAppear {
                                        if prefetchIDs.contains(entry.id) {
                                            Task { await loadMore() }
                                        }
                                    }
                            }
                        }
                        // Must fit the safe area: see `LuneSpacing.tabRootGridInset`.
                        .padding(.horizontal, LuneSpacing.tabRootGridInset)
                        .padding(.top, 8)

                        // Non-focusable footer: never put a focusable control here that
                        // disables or removes itself while loading, or the Siri Remote
                        // loses focus and the grid appears frozen.
                        if hasMoreItems {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .tint(LuneColor.inkSecondary)
                                    .opacity(isLoadingMore ? 1 : 0)
                                Spacer()
                            }
                            .frame(height: 60)
                            .padding(.top, 12)
                        }
                    }
                    .padding(.bottom, 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .task(id: library.id) {
            await loadFacets()
        }
        .task(id: "\(library.id)|\(filterState.hashValue)|\(session.activeRatingSourcesKey)|\(router.libraryRefreshEpoch)") {
            let queryKey = "\(library.id)|\(filterState.hashValue)|\(session.activeRatingSourcesKey)"
            let isSoftRefresh = queryKey == lastQueryKey && !entries.isEmpty
            lastQueryKey = queryKey
            await reload(firstPageLimit: isSoftRefresh ? min(maxPageSize, max(pageSize, nextOffset)) : pageSize)
        }
    }

    @ViewBuilder
    private func card(for entry: LibraryGridEntry) -> some View {
        switch entry {
        case let .series(series):
            LunePosterCard(
                title: series.title,
                subtitle: LuneShellFormat.cardSubtitle(for: series),
                artworkPath: series.posterURL,
                badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges, sources: session.activeRatingSources)
            ) {
                navigate(.series(libraryID: series.libraryID, title: series.title))
            }

        case let .item(item):
            LunePosterCard(
                title: item.title,
                subtitle: LuneShellFormat.cardSubtitle(for: item),
                artworkPath: item.posterURL,
                badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources)
            ) {
                navigate(.item(id: item.id))
            }
        }
    }

    // MARK: - Queries

    private func loadFacets() async {
        if let fetched = try? await session.client.libraryFacets(libraryID: library.id) {
            facets = fetched
        }
    }

    private func buildSeriesQuery() -> SeriesListQuery {
        SeriesListQuery(
            libraryID: library.id,
            genre: filterState.genre,
            contentRating: filterState.contentRating,
            minRating: filterState.minRating.map(Double.init),
            year: filterState.year,
            watched: filterState.watched == .all ? nil : filterState.watched.rawValue,
            sort: filterState.sort.rawValue
        )
    }

    private func buildItemsQuery(offset: Int, limit: Int? = nil) -> MediaListQuery {
        MediaListQuery(
            libraryID: library.id,
            genre: filterState.genre,
            contentRating: filterState.contentRating,
            minRating: filterState.minRating.map(Double.init),
            year: filterState.year,
            watched: filterState.watched == .all ? nil : filterState.watched.rawValue,
            sort: filterState.sort.rawValue,
            limit: limit ?? pageSize,
            offset: offset
        )
    }

    private func reload(firstPageLimit: Int? = nil) async {
        loadGeneration += 1
        isLoadingMore = false
        isLoading = true
        errorMessage = nil
        nextOffset = 0
        totalItemCount = 0

        let client = session.client
        let kind = library.kind.lowercased()

        let generation = loadGeneration
        let onlyFavorites = filterState.onlyFavorites
        let wantsSeries = kind == "shows" || (kind == "anime" && filterState.animeScope != .films)
        let wantsItems = kind != "shows" && !(kind == "anime" && filterState.animeScope == .series)
        let seriesQuery = buildSeriesQuery()
        let itemsQuery = buildItemsQuery(offset: 0, limit: firstPageLimit)

        do {
            // Favorites, series and the first items page are independent: fetch them together.
            async let favoritesTask: [MediaItemSummaryDTO]? = onlyFavorites
                ? client.favorites(limit: 200).items
                : nil
            async let seriesTask: [SeriesSummaryDTO]? = wantsSeries
                ? client.series(query: seriesQuery)
                : nil
            async let itemsTask: ListItemsResponse? = wantsItems
                ? client.items(query: itemsQuery)
                : nil

            let favs = try await favoritesTask
            let fetchedSeries = try await seriesTask
            let itemsResponse = try await itemsTask
            guard generation == loadGeneration else { return }

            let favoriteItemIDs = favs.map { Set($0.map(\.id)) }
            let favoriteSeriesTitles = favs.map { Set($0.compactMap { $0.seriesTitle?.lowercased() }) }

            switch kind {
            case "shows":
                let filtered = filterSeries(fetchedSeries ?? [], favoriteTitles: favoriteSeriesTitles)
                entries = filtered.map { .series($0) }

            case "anime":
                var combined: [LibraryGridEntry] = []
                if let fetchedSeries {
                    let filtered = filterSeries(fetchedSeries, favoriteTitles: favoriteSeriesTitles)
                    combined.append(contentsOf: filtered.map { .series($0) })
                }
                if let response = itemsResponse {
                    totalItemCount = response.total
                    nextOffset = response.items.count
                    let films = response.items.filter { $0.kind != "episode" }
                    let filtered = filterItems(films, favoriteIDs: favoriteItemIDs)
                    combined.append(contentsOf: filtered.map { .item($0) })
                }
                entries = sortMergedEntries(combined)

            default:
                guard let response = itemsResponse else { break }
                totalItemCount = response.total
                nextOffset = response.items.count
                let nonEpisodes = response.items.filter { $0.kind != "episode" }
                let filtered = filterItems(nonEpisodes, favoriteIDs: favoriteItemIDs)
                entries = filtered.map { .item($0) }
            }
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }

        isLoading = false
    }

    private func loadMore() async {
        guard hasMoreItems, !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        let generation = loadGeneration

        do {
            // Keep paging until something visible is appended: a page made up only
            // of filtered-out episodes/duplicates adds no cards, so no further
            // `onAppear` would fire and scrolling would stall.
            while hasMoreItems {
                let response = try await session.client.items(query: buildItemsQuery(offset: nextOffset))
                guard generation == loadGeneration else { return }
                totalItemCount = response.total
                nextOffset += response.items.count
                let existingIDs = Set(entries.map(\.id))
                let unique = response.items
                    .filter { $0.kind != "episode" }
                    .map { LibraryGridEntry.item($0) }
                    .filter { !existingIDs.contains($0.id) }
                entries.append(contentsOf: unique)
                if !unique.isEmpty || response.items.isEmpty { break }
            }
        } catch {
            // Leave existing grid intact on pagination error; the next card
            // that scrolls into view retries.
        }

        if generation == loadGeneration {
            isLoadingMore = false
        }
    }

    private func filterSeries(_ list: [SeriesSummaryDTO], favoriteTitles: Set<String>?) -> [SeriesSummaryDTO] {
        guard let favoriteTitles else { return list }
        return list.filter { favoriteTitles.contains($0.title.lowercased()) }
    }

    private func filterItems(_ list: [MediaItemSummaryDTO], favoriteIDs: Set<String>?) -> [MediaItemSummaryDTO] {
        guard let favoriteIDs else { return list }
        return list.filter { favoriteIDs.contains($0.id) }
    }

    private func sortMergedEntries(_ list: [LibraryGridEntry]) -> [LibraryGridEntry] {
        switch filterState.sort {
        case .title:
            return list.sorted { $0.sortTitle.localizedCaseInsensitiveCompare($1.sortTitle) == .orderedAscending }
        case .recent:
            return list.sorted { $0.sortAddedAt > $1.sortAddedAt }
        case .year:
            return list.sorted { $0.sortYear > $1.sortYear }
        case .rating:
            let sources = session.activeRatingSources
            return list.sorted { $0.sortRating(sources) > $1.sortRating(sources) }
        }
    }
}
